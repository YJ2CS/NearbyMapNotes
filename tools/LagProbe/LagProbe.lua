-- LagProbe: read-only performance forensics for "the game stutters".
--
-- What it records into LagProbeDB (WTF/.../SavedVariables/LagProbe.lua, written on /reload or exit):
--   * frame timing straight from the client: every UI frame's wall-clock duration (debugprofilestop),
--     bucketed into a histogram, with the longest spikes kept together with the situation they
--     happened in (zone, combat, world map open, recent events, Lua heap, addon-comm messages/sec,
--     combat-log events/sec);
--   * one sample per second: fps, mean/max frame time, frame count, home/world latency, bandwidth,
--     Lua heap (collectgarbage), addon messages and combat-log events in that second;
--   * the client and graphics facts the numbers have to be read against (build, locale, GPU, gxApi,
--     resolution, renderScale, maxFPS, graphics quality, addon count, loaded addon count);
--   * Lua errors (SCRIPT_ERROR) with their first line, and a count;
--   * optional: a snapshot of Blizzard's own addon profiler (C_AddOnProfiler), including the list of
--     members the client actually exposes, so nothing here has to guess an API name.
--
-- Nothing here writes to the game: no cvar is set, no frame is touched, the profiler is only read
-- (and only enabled if you ask for it with /lagprobe profiler on).
--
-- /lagprobe            start a new session (or print usage if one is running)
-- /lagprobe stop       stop recording and print the summary
-- /lagprobe mark       "it stuttered right now" - tags the current second
-- /lagprobe dump       summary of the last session
-- /lagprobe profiler   read the addon profiler now (on|off switches recording of it)
-- /lagprobe clear      delete every stored session

local ADDON = "LagProbe"
local PREFIX = "|cff33ff99[LagProbe]|r"

local MAX_SAMPLES = 900          -- 15 minutes of one-second rows
local MAX_SESSIONS = 3
local MAX_SPIKES = 120           -- the longest 120 frames survive
local SPIKE_KEEP = 400           -- raw spikes kept before the trim to MAX_SPIKES
local SPIKE_MS = 50              -- a frame this long is a spike (20fps or worse)
local PROF_TICK = 30             -- seconds between profiler / addon-memory snapshots
local TOP_ADDONS = 12

-- upper bounds of the histogram buckets, in milliseconds
local BUCKETS = { 8, 16, 33, 50, 66, 100, 150, 250, 500, 1000 }

-- gaps between consecutive spikes, in seconds: a stutter that repeats on a fixed beat is a timer
-- (OnUpdate/Ticker/GC cycle), not a random hiccup
local GAP_BUCKETS = { 0.5, 1, 1.5, 2, 2.5, 3, 4, 5, 10 }

-- events worth naming in a spike: low frequency, and each one is known to make addons work
local TAG_EVENTS = {
    "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "ZONE_CHANGED", "ZONE_CHANGED_INDOORS",
    "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "ENCOUNTER_START", "ENCOUNTER_END",
    "GROUP_ROSTER_UPDATE", "PLAYER_LEVEL_UP", "MERCHANT_SHOW", "QUEST_ACCEPTED",
    "LOOT_OPENED", "PLAYER_MOUNT_DISPLAY_CHANGED", "AREA_SPIRIT_HEAL",
}
local COUNT_EVENTS = { "CHAT_MSG_ADDON" }

-- Registering this one raises ADDON_ACTION_FORBIDDEN on 12.1.7 ("Frame:RegisterEvent()" is the
-- protected function), and that abort cannot be caught by pcall. It is never registered; the dump
-- records the fact instead of pretending the counter exists.
local BLOCKED_EVENTS = { COMBAT_LOG_EVENT_UNFILTERED = "protected event on this client" }

local CVARS = {
    "gxAdapter", "gxApi", "renderScale", "maxFPS", "maxFPSBackground", "graphicsQuality",
    "raidGraphicsQuality", "graphicsTextureResolution", "graphicsShadowQuality",
    "graphicsViewDistance", "graphicsLiquidDetail", "graphicsParticleDensity",
    "graphicsSSAO", "graphicsComputeEffects", "graphicsRaytracedShadows", "nameplateDistance",
}

LagProbeDB = LagProbeDB or { sessions = {} }
local DB = LagProbeDB
DB.sessions = DB.sessions or {}

-- load marker: proves whether this file ran at all, which build ran, and what it blew up on.
-- Without it a missing session is indistinguishable from an addon that never loaded.
DB.loads = (DB.loads or 0) + 1
DB.lastLoad = { at = date and date("%H:%M:%S") or "?", version = "0.7" }

-- ---------------------------------------------------------------------------------------------
-- small helpers
-- ---------------------------------------------------------------------------------------------

local function Print(msg) print(PREFIX .. " " .. tostring(msg)) end

local function Safe(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c, d, e = pcall(fn, ...)
    if ok then return a, b, c, d, e end
end

local function Val(v)
    if v == nil then return nil end
    if issecretvalue and issecretvalue(v) then return nil end
    local t = type(v)
    if t == "number" or t == "string" or t == "boolean" then return v end
end

local function R(v, digits)
    if type(v) ~= "number" then return nil end
    local m = 10 ^ (digits or 2)
    return math.floor(v * m + 0.5) / m
end

local function Now()
    return date and date("%H:%M:%S") or "?"
end

-- ---------------------------------------------------------------------------------------------
-- client facts
-- ---------------------------------------------------------------------------------------------

-- The client moved the addon list from globals into C_AddOns. Ask both surfaces and record which
-- one answered, so the dump says what this build actually has instead of the probe guessing.
local function Val1(fn, ...)
    local v = Val(Safe(fn, ...))
    if type(v) == "number" or type(v) == "string" then return v end
    return nil
end

local function NumAddons()
    local A = C_AddOns
    if type(A) == "table" and type(A.GetNumAddOns) == "function" then
        local n = Val1(A.GetNumAddOns)
        if type(n) == "number" then return n end
    end
    local n = Val1(GetNumAddOns)
    if type(n) == "number" then return n end
    return nil
end

local function AddonNameAt(i)
    local A = C_AddOns
    if type(A) == "table" and type(A.GetAddOnInfo) == "function" then
        local name = Val1(A.GetAddOnInfo, i)
        if name and name ~= "" then return name end
    end
    local name = Val1(GetAddOnName, i)
    if name and name ~= "" then return name end
    return nil
end

-- index first (what the old global took), then the name (what C_AddOns may want)
local function AddonMemoryAt(i, name)
    local A = C_AddOns
    if type(A) == "table" and type(A.GetAddOnMemoryUsage) == "function" then
        local v = Val1(A.GetAddOnMemoryUsage, i) or (name and Val1(A.GetAddOnMemoryUsage, name))
        if type(v) == "number" then return v end
    end
    if type(GetAddOnMemoryUsage) == "function" then
        local v = Val1(GetAddOnMemoryUsage, i)
        if type(v) == "number" then return v end
    end
    return nil
end

local function RefreshAddonMemory()
    local A = C_AddOns
    if type(A) == "table" and type(A.UpdateAddOnMemoryUsage) == "function" then
        if Safe(A.UpdateAddOnMemoryUsage) ~= false then return true end
    end
    if type(UpdateAddOnMemoryUsage) == "function" then
        if Safe(UpdateAddOnMemoryUsage) ~= false then return true end
    end
    return false
end

local function ApiSurface()
    local out = {
        globals = {
            GetNumAddOns = type(GetNumAddOns), GetAddOnName = type(GetAddOnName),
            GetAddOnMemoryUsage = type(GetAddOnMemoryUsage),
            UpdateAddOnMemoryUsage = type(UpdateAddOnMemoryUsage),
        },
    }
    local A = C_AddOns
    if type(A) == "table" then
        out.c_addons = {
            GetNumAddOns = type(A.GetNumAddOns), GetAddOnInfo = type(A.GetAddOnInfo),
            GetAddOnMemoryUsage = type(A.GetAddOnMemoryUsage),
            UpdateAddOnMemoryUsage = type(A.UpdateAddOnMemoryUsage),
            IsAddOnLoaded = type(A.IsAddOnLoaded),
        }
    end
    return out
end

local function LoadedAddonCount(total)
    local api = C_AddOns or _G
    local isLoaded = api.IsAddOnLoaded or IsAddOnLoaded
    if type(isLoaded) ~= "function" or type(total) ~= "number" then return nil end
    local n = 0
    for i = 1, total do
        local name = AddonNameAt(i)
        if name and Safe(isLoaded, name) then n = n + 1 end
    end
    return n
end

local function Ctx()
    local c = { at = Now() }
    local version, build, _, toc = GetBuildInfo()
    c.version, c.build, c.toc = Val(version), Val(build), Val(toc)
    c.locale = Val(Safe(GetLocale))
    c.addons = NumAddons()
    c.loaded = c.addons and LoadedAddonCount(c.addons) or nil
    c.api = ApiSurface()
    local w = Safe(GetPhysicalScreenResolution)
    if type(w) ~= "number" then
        w, c.screenH = Safe(GetScreenWidth), Safe(GetScreenHeight)
    else
        local _, h = Safe(GetPhysicalScreenResolution)
        c.screenH = h
    end
    c.screenW = w
    c.cvars = {}
    for _, k in ipairs(CVARS) do
        local v = Val(Safe(GetCVar, k))
        if v ~= nil then c.cvars[k] = v end
    end
    local _, instanceType, _, difficultyName = Safe(GetInstanceInfo)
    c.instance = Val(instanceType)
    c.difficulty = Val(difficultyName)
    c.gc = R((Safe(collectgarbage, "count")), 0)
    return c
end

-- ---------------------------------------------------------------------------------------------
-- the addon profiler (Blizzard's own), read-only unless /lagprobe profiler on
-- ---------------------------------------------------------------------------------------------

local function ProfilerMembers(P)
    local names = {}
    if type(P) ~= "table" then return names end
    pcall(function() for k in pairs(P) do names[#names + 1] = tostring(k) end end)
    table.sort(names)
    return names
end

-- 12.1.7 does not expose GetAddOnCPUUsage-style getters: the profiler is a metrics API
-- (GetTopKAddOnsForMetric / GetOverallMetric / GetAddOnMetric). Which metric identifiers it takes
-- is undocumented, so the probe calls it with the plausible ones and stores the raw answers. The
-- dump then says what this build really does instead of the analyzer trusting a guess.
local function ShortVal(v)
    local t = type(v)
    if t == "number" then return R(v, 2) end
    if t == "string" then return v:sub(1, 40) end
    if t ~= "table" then return t end
    local parts, n = {}, 0
    for k, e in pairs(v) do
        if type(k) == "number" then n = math.max(n, k) end
    end
    for i = 1, math.min(n, 6) do
        local e = v[i]
        if type(e) == "table" then
            local keys = {}
            for k in pairs(e) do keys[#keys + 1] = tostring(k) end
            table.sort(keys)
            local shown = {}
            for ki = 1, math.min(#keys, 3) do
                local k = keys[ki]
                local val = e[k]
                if type(val) ~= "table" then
                    shown[#shown + 1] = k .. "=" .. tostring(val):sub(1, 20)
                end
            end
            parts[i] = "{" .. table.concat(shown, ",") .. "}"
        else
            parts[i] = tostring(e):sub(1, 24)
        end
    end
    return ("table#%d[%s]"):format(n, table.concat(parts, ";"))
end

local PROF_KEYS = { "CPU", "Memory", "GC", "Time", "Milliseconds", "cpu", "memory", 0, 1, 2, 3, 4 }

-- The metric API answers in shapes we cannot know in advance; keep the raw rows (bounded) so the
-- analyzer can rank them once the shape is known, next to the compact string for humans.
local function NormalizeAnswer(v)
    if type(v) ~= "table" then return nil end
    local out = {}
    for i = 1, math.min(#v, 12) do
        local e = v[i]
        if type(e) == "table" then
            local row = {}
            for k, val in pairs(e) do
                if type(val) == "number" then row[k] = R(val, 3)
                elseif type(val) == "string" then row[k] = val:sub(1, 40) end
            end
            out[i] = row
        elseif type(e) == "number" or type(e) == "string" then
            out[i] = e
        end
    end
    if #out == 0 then return nil end
    return out
end

local function ProfilerProbe(P, snap)
    snap.probe = {}
    snap.probeTables = {}
    if type(P.GetTicksPerSecond) == "function" then
        snap.ticksPerSecond = Val1(P.GetTicksPerSecond)
    end
    if type(P.GetOverallMetric) == "function" then
        for _, k in ipairs(PROF_KEYS) do
            local ok, a, b = pcall(P.GetOverallMetric, k)
            if ok and (a ~= nil or b ~= nil) then
                snap.probe["overall:" .. tostring(k)] = ShortVal(a ~= nil and a or b)
            end
        end
    end
    if type(P.GetTopKAddOnsForMetric) == "function" then
        for _, k in ipairs(PROF_KEYS) do
            local ok1, a1 = pcall(P.GetTopKAddOnsForMetric, k, 5)
            if ok1 and a1 ~= nil then
                local key = "topk:key,k:" .. tostring(k)
                snap.probe[key] = ShortVal(a1)
                snap.probeTables[key] = NormalizeAnswer(a1)
            end
            local ok2, a2 = pcall(P.GetTopKAddOnsForMetric, 5, k)
            if ok2 and a2 ~= nil then
                local key = "topk:k,key:" .. tostring(k)
                snap.probe[key] = ShortVal(a2)
                snap.probeTables[key] = NormalizeAnswer(a2)
            end
        end
    end
    if type(P.GetAddOnMetric) == "function" then
        local total = NumAddons()
        local first = total and AddonNameAt(1) or nil
        if first then
            for _, k in ipairs(PROF_KEYS) do
                local ok, a, b = pcall(P.GetAddOnMetric, first, k)
                if ok and (a ~= nil or b ~= nil) then
                    snap.probe["addon:name,key:" .. tostring(k)] = ShortVal(a ~= nil and a or b)
                end
                ok, a, b = pcall(P.GetAddOnMetric, 1, k)
                if ok and (a ~= nil or b ~= nil) then
                    snap.probe["addon:index,key:" .. tostring(k)] = ShortVal(a ~= nil and a or b)
                end
            end
        end
    end
end

local function ProfilerSnapshot()
    local P = C_AddOnProfiler
    local snap = { t = Now() }
    snap.api = { present = type(P) == "table" }
    if type(P) ~= "table" then
        -- legacy surface, kept only so the dump says whether it still exists
        snap.legacy = {
            UpdateAddOnCPUUsage = type(UpdateAddOnCPUUsage) == "function",
            GetAddOnCPUUsage = type(GetAddOnCPUUsage) == "function",
        }
        return snap
    end
    snap.api.members = ProfilerMembers(P)
    snap.enabled = Val(Safe(P.IsEnabled))
    if not snap.enabled then return snap end

    ProfilerProbe(P, snap)

    -- the pre-11 getters, if this build still has them
    local nameOf, cpuOf, memOf = P.GetAddOnName, P.GetAddOnCPUUsage, P.GetAddOnMemoryUsage
    if type(cpuOf) == "function" or type(memOf) == "function" then
        snap.totalCPU = Val(Safe(P.GetOverallCPUUsage))
        snap.totalMem = Val(Safe(P.GetOverallMemoryUsage))
        local rows = {}
        local n = NumAddons() or 0
        for i = 1, n do
            local name = Val1(nameOf, i) or AddonNameAt(i)
            local cpu = Val(Safe(cpuOf, i))
            local mem = Val(Safe(memOf, i))
            if name and (cpu or mem) then
                rows[#rows + 1] = { name = name, cpu = R(cpu, 2), mem = R(mem, 1) }
            end
        end
        table.sort(rows, function(a, b) return (a.cpu or 0) > (b.cpu or 0) end)
        local top = {}
        for i = 1, math.min(TOP_ADDONS, #rows) do top[i] = rows[i] end
        snap.addons = top
    end
    return snap
end

local function MemorySnapshot()
    local refreshed = RefreshAddonMemory()
    local n = NumAddons()
    local snap = { t = Now(), refreshed = refreshed, addons = n }
    if not n then
        snap.error = "no addon list API answered"
        return snap
    end
    local rows = {}
    for i = 1, n do
        local name = AddonNameAt(i)
        local mem = name and AddonMemoryAt(i, name) or nil
        if name and mem then rows[#rows + 1] = { name = name, mem = R(mem, 1) } end
    end
    snap.listed = #rows
    if #rows == 0 then
        snap.error = "addon memory API returned nothing"
        return snap
    end
    table.sort(rows, function(a, b) return (a.mem or 0) > (b.mem or 0) end)
    local top, total = {}, 0
    for i = 1, math.min(TOP_ADDONS, #rows) do top[i] = rows[i] end
    for _, r in ipairs(rows) do total = total + (r.mem or 0) end
    snap.top = top
    snap.total = R(total, 1)
    return snap
end

-- ---------------------------------------------------------------------------------------------
-- recording state (live accumulators are never written to SavedVariables)
-- ---------------------------------------------------------------------------------------------

local live = {
    frames = 0, sum = 0, max = 0, spikes = 0,
    addonMsgs = 0, combatLog = 0, tickAcc = 0, profAcc = 0,
    events = {},           -- ring of { name, at } for the current second
}

local rec                        -- the active session table, nil while not recording
local pending                    -- spikes collected this session, trimmed on stop
local lastStop = debugprofilestop and debugprofilestop() or 0
local profEnabled = false        -- read/write of the profiler is opt-in
local profilerSeen               -- last profiler snapshot, printed by /lagprobe profiler

local function LiveReset()
    live.frames, live.sum, live.max, live.spikes = 0, 0, 0, 0
    live.addonMsgs, live.combatLog = 0, 0
    live.events = {}
end

local function RecentEvents()
    local out = {}
    for i, e in ipairs(live.events) do
        out[i] = e.name
        if i >= 6 then break end
    end
    return table.concat(out, ",")
end

local function NewSession()
    local s = {
        started = Safe(time) or 0,
        startedAt = Now(),
        ctx = Ctx(),
        samples = {},
        hist = {},
        gaps = {},
        spikes = {},
        marks = {},
        errors = { count = 0, last = {} },
        profiler = {},
        memory = {},
        elapsed = 0,
        agg = { frames = 0, sum = 0, max = 0, spikes = 0 },
    }
    return s
end

local function Trim(list, keep, lessThan)
    if #list <= keep then return list end
    table.sort(list, lessThan)
    for i = #list, keep + 1, -1 do list[i] = nil end
    return list
end

local function Stop(reason)
    local s = rec
    if not s then return nil end
    rec = nil
    s.stopped = Safe(time) or 0
    s.reason = reason
    -- fold the unfinished second in: the histogram already counted those frames, and a spike in the
    -- last second of a recording (the freeze that made you stop) must not fall out of the totals
    local agg = s.agg
    agg.frames = (agg.frames or 0) + live.frames
    agg.sum = (agg.sum or 0) + live.sum
    if live.max > (agg.max or 0) then agg.max = live.max end
    agg.spikes = (agg.spikes or 0) + live.spikes
    agg.addonMsgs = (agg.addonMsgs or 0) + live.addonMsgs
    agg.combatLog = (agg.combatLog or 0) + live.combatLog
    s.samples.count = #s.samples
    s.hist.buckets = BUCKETS
    s.gaps.buckets = GAP_BUCKETS
    if pending then
        s.spikes = Trim(pending, MAX_SPIKES, function(a, b) return (a.ms or 0) > (b.ms or 0) end)
        s.spikes.count = #s.spikes
        pending = nil
    end
    if s.elapsed > 0 and #s.samples > 0 then
        local ctx = s.ctx or {}
        ctx.endedAt = Now()
    end
    DB.sessions[#DB.sessions + 1] = s
    while #DB.sessions > MAX_SESSIONS do table.remove(DB.sessions, 1) end
    local lastProf = s.profiler[#s.profiler]
    if lastProf and not lastProf.enabled and reason ~= "cleared" then
        Print("提示：本次没开插件分析器，插件 CPU 没有数据。下次记得先 /lagprobe profiler on。")
    end
    LiveReset()
    return s
end

local function Start()
    if rec then return rec end
    profilerSeen = nil
    rec = NewSession()
    pending = {}
    LiveReset()
    live.profAcc, live.tickAcc = 0, 0
    live.lastSpikeMs = nil
    lastStop = debugprofilestop and debugprofilestop() or 0
    return rec
end

-- ---------------------------------------------------------------------------------------------
-- one sample per second
-- ---------------------------------------------------------------------------------------------

local function ZoneID()
    local C = C_Map
    if type(C) ~= "table" or type(C.GetBestMapForUnit) ~= "function" then return nil end
    return Val(Safe(C.GetBestMapForUnit, "player"))
end

local function WorldMapShown()
    local W = _G.WorldMapFrame
    if type(W) ~= "table" and type(W) ~= "userdata" then return nil end
    if type(W.IsShown) ~= "function" then return nil end
    return Safe(W.IsShown, W) and true or false
end

local function ZoneText()
    return Val(Safe(GetZoneText))
end

local function Sample()
    local s = rec
    if not s then return end
    local _, _, lh, lw = Safe(GetNetStats)      -- bandwidthIn, bandwidthOut, latencyHome, latencyWorld
    local frames = live.frames
    local row = {
        t = s.elapsed + 1,
        fps = R(Val(Safe(GetFramerate)) or 0, 1),
        ft = R(frames > 0 and live.sum / frames or 0, 2),
        mx = R(live.max, 2),
        n = frames,
        sp = live.spikes,
        lh = R(Val(lh), 0),
        lw = R(Val(lw), 0),
        mem = R(Val(Safe(collectgarbage, "count")) or 0, 0),
        am = live.addonMsgs,
        cl = live.combatLog,
        z = ZoneID(),
    }
    s.samples[#s.samples + 1] = row
    s.elapsed = row.t

    local agg = s.agg
    agg.frames = agg.frames + frames
    agg.sum = agg.sum + live.sum
    if live.max > agg.max then agg.max = live.max end
    agg.spikes = agg.spikes + live.spikes
    agg.addonMsgs = (agg.addonMsgs or 0) + live.addonMsgs
    agg.combatLog = (agg.combatLog or 0) + live.combatLog
    if live.max >= SPIKE_MS then
        s.spikesBySecond = s.spikesBySecond or {}
        s.spikesBySecond[#s.spikesBySecond + 1] = { t = row.t, mx = R(live.max, 1) }
    end

    live.profAcc = live.profAcc + 1
    if live.profAcc >= PROF_TICK then
        live.profAcc = 0
        local p = ProfilerSnapshot()
        if p then
            s.profiler[#s.profiler + 1] = p
            profilerSeen = p
        end
        local m = MemorySnapshot()
        if m then s.memory[#s.memory + 1] = m end
    end

    LiveReset()
    if #s.samples >= MAX_SAMPLES then
        Stop("full")
        Print(("已录满 %d 秒，停止。用 /lagprobe 重新开始，或 /reload 保存后运行 analyze_lagprobe.py。"):format(MAX_SAMPLES))
    end
end

-- ---------------------------------------------------------------------------------------------
-- frame timing
-- ---------------------------------------------------------------------------------------------

local function CountGap(s, gap)
    local i = 1
    while GAP_BUCKETS[i] and gap > GAP_BUCKETS[i] do i = i + 1 end
    s.gaps[i] = (s.gaps[i] or 0) + 1
    s.gapsRaw = s.gapsRaw or {}
    if #s.gapsRaw < 30 then s.gapsRaw[#s.gapsRaw + 1] = R(gap, 2) end
end

local function CountFrame(s, d)
    local i = 1
    while BUCKETS[i] and d > BUCKETS[i] do i = i + 1 end
    s.hist[i] = (s.hist[i] or 0) + 1
end

local frame = CreateFrame("Frame")
frame:SetScript("OnUpdate", function()
    local now = debugprofilestop and debugprofilestop() or 0
    local d = now - lastStop
    lastStop = now

    local s = rec
    if not s then return end

    live.frames = live.frames + 1
    live.sum = live.sum + d
    if d > live.max then live.max = d end
    CountFrame(s, d)

    if d >= SPIKE_MS then
        live.spikes = live.spikes + 1
        local gap = live.lastSpikeMs and (now - live.lastSpikeMs) / 1000 or nil
        live.lastSpikeMs = now
        if gap then CountGap(s, gap) end
        -- keep the worst SPIKE_KEEP, not the first ones: a session with hundreds of spikes is
        -- exactly the session whose biggest freeze must survive
        if pending then
            local slot
            if #pending < SPIKE_KEEP then
                slot = #pending + 1
            else
                local wi, wv = 1, math.huge
                for i = 1, #pending do
                    local v = pending[i].ms or 0
                    if v < wv then wv, wi = v, i end
                end
                if d > wv then slot = wi end
            end
            if slot then
                pending[slot] = {
                    t = s.elapsed,
                    ms = R(d, 1),
                    z = ZoneText(),
                    zid = ZoneID(),
                    combat = Safe(InCombatLockdown) and true or false,
                    map = WorldMapShown(),
                    mem = R(Val(Safe(collectgarbage, "count")) or 0, 0),
                    ev = RecentEvents(),
                    am = live.addonMsgs,
                    cl = live.combatLog,
                }
            end
        end
    end

    live.tickAcc = live.tickAcc + d
    if live.tickAcc >= 1000 then
        live.tickAcc = live.tickAcc - 1000
        Sample()
    end
end)

-- ---------------------------------------------------------------------------------------------
-- events: name the situation a spike happens in, count the noisy ones
-- ---------------------------------------------------------------------------------------------

local watcher = CreateFrame("Frame")

-- Registering certain events can be refused with ADDON_ACTION_FORBIDDEN, and that is not a Lua
-- error: pcall does not catch it, it aborts the whole execution path (measured: it killed this
-- addon's main chunk at the registration loop). So every event gets its own deferred callback -
-- a refusal then costs that one event and nothing else - and the dump records which ones took.
local function EventValid(e)
    local U = C_EventUtils
    if type(U) == "table" and type(U.IsEventValid) == "function" then
        local ok, v = pcall(U.IsEventValid, e)
        if ok then return v and true or false end
    end
    return nil                     -- no validator on this client: try and let the error be recorded
end

local function RegisterOne(f, e, delay)
    local function run()
        DB.registered = DB.registered or {}
        local valid = EventValid(e)
        if valid == false then
            -- events get removed between patches (AREA_SPIRIT_HEAL is gone on 12.1.7) and
            -- RegisterEvent then raises; say so instead of throwing the whole callback away
            DB.registered[e] = "not registered: unknown event on this client"
            return
        end
        local ok, err = pcall(function() f:RegisterEvent(e) end)
        if ok then
            DB.registered[e] = true
        else
            DB.registered[e] = "not registered: " .. tostring(err):sub(1, 60)
        end
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(delay, run)
    else
        local ok = pcall(run)
        if not ok then
            DB.registered = DB.registered or {}
            DB.registered[e] = "lua error"
        end
    end
end

do
    local delay = 0.5
    for _, e in ipairs(TAG_EVENTS) do
        RegisterOne(watcher, e, delay)
        delay = delay + 0.1
    end
    for _, e in ipairs(COUNT_EVENTS) do
        RegisterOne(watcher, e, delay)
        delay = delay + 2
    end
    DB.registered = DB.registered or {}
    for e, why in pairs(BLOCKED_EVENTS) do
        DB.registered[e] = "not registered: " .. why
    end
end
watcher:SetScript("OnEvent", function(self, event)
    if event == "CHAT_MSG_ADDON" then
        live.addonMsgs = live.addonMsgs + 1
        return
    elseif event == "COMBAT_LOG_EVENT_UNFILTERED" then
        live.combatLog = live.combatLog + 1
        return
    end
    if rec then
        local ring = live.events
        ring[#ring + 1] = { name = event, at = rec.elapsed }
        if #ring > 8 then table.remove(ring, 1) end
    end
end)

local errFrame = CreateFrame("Frame")
pcall(errFrame.RegisterEvent, errFrame, "SCRIPT_ERROR")
errFrame:SetScript("OnEvent", function(self, event, message)
    local s = rec
    if not s then return end
    s.errors.count = s.errors.count + 1
    local last = s.errors.last
    if #last < 8 then
        local text = tostring(message or "?")
        if #text > 140 then text = text:sub(1, 140) .. "..." end
        last[#last + 1] = text
    end
end)

local login = CreateFrame("Frame")
pcall(login.RegisterEvent, login, "PLAYER_LOGIN")
pcall(login.RegisterEvent, login, "PLAYER_LOGOUT")
login:SetScript("OnEvent", function(self, event)
    if event == "PLAYER_LOGOUT" then
        -- SavedVariables are written right after this event: a still-running session has to be
        -- stored now or the whole recording is lost on /reload and on exit
        if rec then
            local ok, err = pcall(Stop, "logout")
            if not ok then DB.lastError = "logout: " .. tostring(err):sub(1, 200) end
        end
        return
    end
    if not rec then
        local ok, err = pcall(function()
            DB.lastError = nil
            Start()
            Print("开始记录（进游戏就自动开始）。玩到卡顿出现后 /lagprobe stop，或 /reload 保存，再运行 analyze_lagprobe.py。")
        end)
        if not ok then DB.lastError = "login: " .. tostring(err):sub(1, 200) end
    end
end)

-- ---------------------------------------------------------------------------------------------
-- reporting
-- ---------------------------------------------------------------------------------------------

local function Pct(n, total)
    if not total or total == 0 then return 0 end
    return n / total * 100
end

local function Summary(s)
    if not s then
        Print("没有记录。先 /lagprobe 开始，玩一会儿，再 /lagprobe stop。")
        return
    end
    local agg = s.agg or {}
    local samples = s.samples or {}
    local hist = s.hist or {}
    local total = agg.frames or 0
    local fpsSum, fpsN, lwMax, lhMax = 0, 0, 0, 0
    for _, r in ipairs(samples) do
        if type(r.fps) == "number" then fpsSum, fpsN = fpsSum + r.fps, fpsN + 1 end
        if type(r.lw) == "number" and r.lw > lwMax then lwMax = r.lw end
        if type(r.lh) == "number" and r.lh > lhMax then lhMax = r.lh end
    end
    local ctx = s.ctx or {}
    Print(("会话 %s（%s 开始，%d 秒，%d 帧）：平均 %.1f fps，平均帧 %.2f ms，最长 %.1f ms"
        ):format(tostring(s.reason or "进行中"), tostring(s.startedAt), s.elapsed or 0, total,
        fpsN > 0 and fpsSum / fpsN or 0, total > 0 and (agg.sum or 0) / total or 0, agg.max or 0))
    Print(("卡顿尖峰(>=%dms)：%d 次；世界延迟峰值 %s ms，本机延迟峰值 %s ms；插件消息 %d 条，战斗日志 %d 条；Lua 错误 %d"
        ):format(SPIKE_MS, agg.spikes or 0, tostring(lwMax), tostring(lhMax),
        (s.agg and s.agg.addonMsgs) or 0, (s.agg and s.agg.combatLog) or 0, (s.errors and s.errors.count) or 0))
    for i, b in ipairs(BUCKETS) do
        local n = hist[i] or 0
        if n > 0 then
            Print(("  <=%4d ms  %6d 帧  %5.1f%%"):format(b, n, Pct(n, total)))
        end
    end
    local over = hist[#BUCKETS + 1] or 0
    if over > 0 then Print(("  >%d ms  %6d 帧  %5.1f%%"):format(BUCKETS[#BUCKETS], over, Pct(over, total))) end
    if ctx.cvars then
        Print(("客户端 %s（build %s），%sx%s，GPU=%s，renderScale=%s，maxFPS=%s，画质=%s，插件 %s 个（已载 %s）"
            ):format(tostring(ctx.version), tostring(ctx.build), tostring(ctx.screenW), tostring(ctx.screenH),
            tostring(ctx.cvars.gxAdapter), tostring(ctx.cvars.renderScale), tostring(ctx.cvars.maxFPS),
            tostring(ctx.cvars.graphicsQuality), tostring(ctx.addons), tostring(ctx.loaded)))
    end
    local lastProf = s.profiler and s.profiler[#s.profiler]
    if lastProf then
        if lastProf.api and lastProf.api.present == false then
            Print("插件分析器：C_AddOnProfiler 不存在（旧客户端），用 /lagprobe profiler 看可用成员。")
        elseif not lastProf.enabled then
            Print("插件分析器：未启用（/lagprobe profiler on 打开后才会记录每个插件的 CPU）。")
        elseif lastProf.addons then
            local parts = {}
            for i, a in ipairs(lastProf.addons) do
                if i > 3 then break end
                parts[#parts + 1] = ("%s %.2fms/%.0fKB"):format(tostring(a.name), a.cpu or 0, a.mem or 0)
            end
            Print(("插件分析器：总 CPU %s ms，占用最高的插件 %s"):format(
                tostring(lastProf.totalCPU), table.concat(parts, "，")))
        else
            local n = 0
            for k in pairs(lastProf.probe or {}) do n = n + 1 end
            Print(("插件分析器：这个客户端是指标 API（%d 项探测有返回），/reload 后看 SavedVariables 里的 probe 字段。"):format(n))
        end
    end
    local lastMem = s.memory and s.memory[#s.memory]
    if lastMem then
        if lastMem.top then
            local parts = {}
            for i, a in ipairs(lastMem.top) do
                if i > 3 then break end
                parts[#parts + 1] = ("%s %.0fKB"):format(tostring(a.name), a.mem or 0)
            end
            Print(("插件内存（%d 个已载，合计 %.0f KB）：%s"):format(
                lastMem.listed or 0, lastMem.total or 0, table.concat(parts, "，")))
        elseif lastMem.error then
            Print("插件内存取不到：" .. tostring(lastMem.error))
        end
    end
    for i, sp in ipairs(s.spikes or {}) do
        if i > 5 then break end
        Print(("  尖峰 %s ms @%ss %s%s%s%s 事件[%s]"):format(tostring(sp.ms), tostring(sp.t),
            tostring(sp.z or "?"), sp.combat and " 战斗中" or "", sp.map and " 地图开" or "",
            sp.mem and (" 内存" .. tostring(sp.mem) .. "KB") or "", tostring(sp.ev or "")))
    end
    if (s.errors and s.errors.count or 0) > 0 then
        Print("Lua 错误：" .. table.concat(s.errors.last or {}, " | "))
    end
    Print("完整数据在 SavedVariables/LagProbe.lua，/reload 后运行 analyze_lagprobe.py 出结论。")
end

-- ---------------------------------------------------------------------------------------------
-- slash commands
-- ---------------------------------------------------------------------------------------------

-- Enabling the profiler: 12.1.7 has no SetEnabled (see the member dump), so it is driven by a
-- setting. Only cvars that already exist are touched, and the one that flips IsEnabled is recorded.
local PROFILER_CVARS = { "addonProfiler", "enableAddOnProfiler", "addonProfiling",
    "scriptProfiling", "addonProfilerEnabled" }

local function ToggleProfiler(on)
    local P = C_AddOnProfiler
    if type(P) ~= "table" then
        Print("这个客户端没有 C_AddOnProfiler。")
        return
    end
    profEnabled = on and true or false
    local ok, err
    if type(P.SetEnabled) == "function" then
        ok, err = pcall(P.SetEnabled, on)
    elseif on then
        for _, name in ipairs(PROFILER_CVARS) do
            if Val(Safe(GetCVar, name)) ~= nil then
                Safe(SetCVar, name, "1")
                if Val(Safe(P.IsEnabled)) then
                    DB.profilerCvar = name
                    break
                end
            end
        end
    end
    local now = Val(Safe(P.IsEnabled))
    Print(("插件分析器：请求 %s，现在 enabled=%s%s%s"):format(tostring(on), tostring(now),
        ok == false and (" (失败: " .. tostring(err) .. ")") or "",
        DB.profilerCvar and (" (cvar " .. DB.profilerCvar .. ")") or ""))
    if now ~= true then
        Print("这个版本没有可编程开关：在 系统→插件 列表里打开性能/CPU 显示即可。")
    end
end

SLASH_LAGPROBE1 = "/lagprobe"
SLASH_LAGPROBE2 = "/lagp"
SlashCmdList["LAGPROBE"] = function(msg)
    msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if msg == "" then
        if rec then
            Summary(rec)
        else
            Start()
            Print("开始记录。玩到卡顿出现，再 /lagprobe stop（或 /reload 保存）。")
        end
    elseif msg == "start" then
        Stop("restart")
        Start()
        Print("开始新会话。")
    elseif msg == "stop" then
        local s = Stop("user")
        Summary(s or DB.sessions[#DB.sessions])
    elseif msg == "mark" then
        local s = rec
        if not s then Print("没有在记录。") return end
        s.marks[#s.marks + 1] = {
            t = s.elapsed, zone = ZoneText(), zid = ZoneID(),
            combat = Safe(InCombatLockdown) and true or false,
            ms = R(live.max, 1), fps = R(Val(Safe(GetFramerate)) or 0, 1),
        }
        Print(("已标记 @%ss（本秒最长帧 %.1f ms）"):format(tostring(s.elapsed), live.max))
    elseif msg == "top" then
        -- the full ranking in chat: a fallback when the SavedVariables file cannot be trusted
        local s = rec or DB.sessions[#DB.sessions]
        if not s then Print("没有记录。") return end
        local agg = s.agg or {}
        local frames = agg.frames or 0
        Print(("帧：%d 帧 / %d 秒，平均 %.2f ms，最长 %.1f ms，尖峰 %d 次"):format(
            frames, s.elapsed or 0, (agg.sum or 0) / math.max(frames, 1),
            agg.max or 0, agg.spikes or 0))
        local gaps = s.gaps
        if gaps and gaps.buckets then
            local total, parts = 0, {}
            for i = 1, #GAP_BUCKETS + 1 do total = total + (gaps[i] or 0) end
            if total > 0 then
                for i = 1, #GAP_BUCKETS + 1 do
                    local c = gaps[i] or 0
                    if c > 0 then
                        local label = GAP_BUCKETS[i] and ("<=%gs"):format(GAP_BUCKETS[i])
                            or (">%gs"):format(GAP_BUCKETS[#GAP_BUCKETS])
                        parts[#parts + 1] = ("%s:%d(%.0f%%)"):format(label, c, c / total * 100)
                    end
                end
                Print("尖峰间隔：" .. table.concat(parts, " "))
            end
        end
        local mem = s.memory and s.memory[#s.memory]
        if mem and mem.top then
            Print(("插件内存（%d 个，合计 %.0f MB），前 10："):format(mem.listed or 0, (mem.total or 0) / 1024))
            for i, a in ipairs(mem.top) do
                if i > 10 then break end
                Print(("  %2d. %-30s %8.0f KB"):format(i, tostring(a.name), a.mem or 0))
            end
        else
            Print("插件内存还没有采样（每 30 秒一次）。")
        end
        local prof = s.profiler and s.profiler[#s.profiler]
        if prof and prof.enabled then
            if prof.addons then
                Print("插件 CPU（分析器），前 10：")
                for i, a in ipairs(prof.addons) do
                    if i > 10 then break end
                    Print(("  %2d. %-30s %8.2f ms"):format(i, tostring(a.name), a.cpu or 0))
                end
            elseif prof.probeTables then
                for key, rows in pairs(prof.probeTables) do
                    if key:find("topk", 1, true) and type(rows) == "table" and rows[1] then
                        Print("客户端指标 " .. key .. "：")
                        local n = 0
                        for _, row in ipairs(rows) do
                            if n >= 10 then break end
                            n = n + 1
                            local cells = {}
                            for k, v in pairs(row) do
                                if type(v) == "number" or type(v) == "string" then
                                    cells[#cells + 1] = tostring(k) .. "=" .. tostring(v)
                                end
                            end
                            table.sort(cells)
                            Print("  " .. table.concat(cells, " "))
                        end
                        break
                    end
                end
            end
        else
            Print("插件 CPU 没有数据：先 /lagprobe profiler on。")
        end
    elseif msg == "dump" then
        Summary(rec or DB.sessions[#DB.sessions])
    elseif msg == "profiler on" then
        ToggleProfiler(true)
    elseif msg == "profiler off" then
        ToggleProfiler(false)
    elseif msg == "profiler" then
        if profEnabled then ToggleProfiler(true) else ToggleProfiler(false) end
    elseif msg == "clear" then
        Stop("cleared")
        for i = #DB.sessions, 1, -1 do DB.sessions[i] = nil end
        Print("已清空所有会话。")
    else
        Print("用法：/lagprobe [start|stop|dump|top|mark|profiler on|profiler off|clear]")
    end
end
