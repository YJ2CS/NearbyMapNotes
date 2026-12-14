-- Mock-host test for LagProbe.lua:  luajit tools/LagProbe/tests/mock_test.lua
-- Not loaded by the game: LagProbe.toc lists LagProbe.lua only.
--
-- The client is faked at the level the probe actually touches: a controllable debugprofilestop
-- (so frame durations are exact), the frames/events, the net/memory/profiler surfaces. It then
-- writes tests/sample-LagProbeDB.lua the same way the client writes SavedVariables, so
-- analyze_lagprobe.py can be exercised without a game client.

local function scriptError(msg) error(msg, 2) end

local SlashCmdList = {}
_G.SlashCmdList = SlashCmdList

-- fixed clock: the sample file must be byte-identical on every run
_G.time = function() return 1796525818 end
_G.date = function() return "12:00:00" end

local log = {}
_G.print = function(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    log[#log + 1] = table.concat(parts, " ")
end

-- ---------------------------------------------------------------------------------------------
-- WoW API stubs
-- ---------------------------------------------------------------------------------------------

local FRAMES = {}
local function Frame(name)
    local f = { scripts = {}, events = {}, name = name }
    function f:RegisterEvent(e) self.events[e] = true end
    function f:SetScript(k, fn) self.scripts[k] = fn end
    function f:GetScript(k) return self.scripts[k] end
    function f:GetName() return self.name end
    FRAMES[#FRAMES + 1] = f
    return f
end
_G.CreateFrame = function(_, name) return Frame(name) end

local clock = 0
_G.debugprofilestop = function() return clock end

local memKB = 512000
_G.collectgarbage = function(what)
    if what == "count" then return memKB end
end

local zone, zoneId, mapShown, combat = "银月城", 2393, false, false
_G.GetZoneText = function() return zone end
_G.C_Map = { GetBestMapForUnit = function() return zoneId end }
_G.WorldMapFrame = { IsShown = function() return mapShown end }
_G.InCombatLockdown = function() return combat end

local fps, latencyHome, latencyWorld = 61.5, 22, 48
_G.GetFramerate = function() return fps end
_G.GetNetStats = function() return 1200, 300, latencyHome, latencyWorld end

_G.GetBuildInfo = function() return "12.1.7", "63534", "Dec  1 2026", 120107 end
_G.GetLocale = function() return "zhCN" end
_G.GetInstanceInfo = function() return "银月城", "none", 0, "普通" end

local cvars = {
    gxAdapter = "NVIDIA GeForce RTX 4070", gxApi = "D3D12",
    renderScale = "1.0", maxFPS = "144", maxFPSBackground = "30",
    graphicsQuality = "7", raidGraphicsQuality = "5",
    graphicsTextureResolution = "3", graphicsShadowQuality = "3",
}
_G.GetCVar = function(k) return cvars[k] end

local NAMES = {
    "WeakAuras", "Plater", "Details", "ElvUI", "HandyNotes", "OpenMap", "NearbyMapNotes",
}
for i = #NAMES + 1, 326 do NAMES[i] = "Filler" .. i end
local loaded = { WeakAuras = true, Plater = true, Details = true, ElvUI = true,
    HandyNotes = true, OpenMap = true, NearbyMapNotes = true }

_G.GetNumAddOns = function() return #NAMES end
_G.GetAddOnName = function(i) return NAMES[i] end
_G.GetAddOnInfo = function(i) return NAMES[i], "|cff33ff99" .. tostring(NAMES[i]) .. "|r" end
local addonMem = { WeakAuras = 62000, Plater = 41000, Details = 96000, ElvUI = 88000 }
_G.UpdateAddOnMemoryUsage = function() end
_G.GetAddOnMemoryUsage = function(i) return addonMem[NAMES[i]] or 120 end
_G.C_AddOns = {
    GetNumAddOns = function() return #NAMES end,
    GetAddOnInfo = _G.GetAddOnInfo,
    IsAddOnLoaded = function(name) return loaded[name] or false end,
    UpdateAddOnMemoryUsage = function() end,
    GetAddOnMemoryUsage = function(i) return addonMem[NAMES[i]] or 120 end,
}

-- 12.1.7 shape: a metrics API, no per-addon getters (see C_AddOnProfiler member dump in the game)
local profEnabled = true
local profCpu = { WeakAuras = 2.4, Plater = 1.1, Details = 0.9, ElvUI = 0.4 }
_G.C_AddOnProfiler = {
    IsEnabled = function() return profEnabled end,
    SetEnabled = function(on) profEnabled = on end,
    GetTicksPerSecond = function() return 8192 end,
    GetOverallMetric = function(key)
        if key == "CPU" then return 17.5 end
    end,
    GetTopKAddOnsForMetric = function(key, k)
        if key == "CPU" then
            return { { name = "WeakAuras", value = 2.4 }, { name = "Plater", value = 1.1 } }
        end
    end,
    GetAddOnMetric = function(which, key)
        if key == "CPU" and type(which) == "string" then return 2.4 end
    end,
}

-- the deferred registration path: run the callback immediately so the test stays synchronous
_G.C_Timer = { After = function(_, fn) fn() end }
-- 12.1.7 has dropped AREA_SPIRIT_HEAL; the probe must skip it and say why
_G.C_EventUtils = { IsEventValid = function(e) return e ~= "AREA_SPIRIT_HEAL" end }

_G.GetPhysicalScreenResolution = function() return 2560, 1440 end
_G.GetScreenWidth = function() return 2560 end
_G.GetScreenHeight = function() return 1440 end

-- ---------------------------------------------------------------------------------------------
-- Load the addon and fire its login event
-- ---------------------------------------------------------------------------------------------

assert(loadfile("tools/LagProbe/LagProbe.lua"))()

local main, watcher, errFrame, login
for _, f in ipairs(FRAMES) do
    if f:GetScript("OnUpdate") then main = f end
    if f.events.CHAT_MSG_ADDON then watcher = f end
    if f.events.SCRIPT_ERROR then errFrame = f end
    if f.events.PLAYER_LOGIN then login = f end
end
assert(main and watcher and errFrame and login, "addon did not create its four frames")
assert(LagProbeDB and LagProbeDB.sessions, "LagProbeDB initialised")

assert(LagProbeDB.registered and LagProbeDB.registered["CHAT_MSG_ADDON"] == true,
    "event registration recorded")
assert(LagProbeDB.registered["PLAYER_ENTERING_WORLD"] == true, "a valid event registered")
assert(tostring(LagProbeDB.registered["AREA_SPIRIT_HEAL"]):find("unknown event", 1, true),
    "the removed event is recorded as not registered, got " ..
        tostring(LagProbeDB.registered["AREA_SPIRIT_HEAL"]))
assert(LagProbeDB.registered["COMBAT_LOG_EVENT_UNFILTERED"]:find("protected", 1, true),
    "the protected event is recorded as not registered, got " ..
        tostring(LagProbeDB.registered["COMBAT_LOG_EVENT_UNFILTERED"]))

local function event(f, name, ...) f:GetScript("OnEvent")(f, name, ...) end
event(login, "PLAYER_LOGIN")

local function step(ms, n)
    for _ = 1, n or 1 do
        clock = clock + ms
        main:GetScript("OnUpdate")()
    end
end

local function slash(msg)
    local ok, err = pcall(SlashCmdList["LAGPROBE"], msg)
    if not ok then scriptError("slash '" .. tostring(msg) .. "' failed: " .. tostring(err)) end
end

-- 125 frames of 8 ms = one second: exactly on the tick boundary
step(8, 125)
local s = LagProbeDB.sessions[#LagProbeDB.sessions]
assert(not s, "the session is only stored on stop")
assert(#log > 0, "the addon printed nothing at login")

-- ---------------------------------------------------------------------------------------------
-- A second with a combat-start stutter, addon chatter and a Lua error
-- ---------------------------------------------------------------------------------------------

event(watcher, "CHAT_MSG_ADDON") event(watcher, "CHAT_MSG_ADDON") event(watcher, "CHAT_MSG_ADDON")

combat = true
event(watcher, "PLAYER_REGEN_DISABLED")
clock = clock + 150                 -- the stutter itself
local before = clock
main:GetScript("OnUpdate")()
assert(clock == before, "clock only moves in step()")

step(8, 124)
memKB = 530000                      -- the heap grew between the two samples
step(8, 1)

-- ---------------------------------------------------------------------------------------------
-- A third second: world map open, latency spikes, a Lua error
-- ---------------------------------------------------------------------------------------------

mapShown, zone, zoneId = true, "永歌森林", 2395
latencyWorld = 780
memKB = 560000
event(errFrame, "SCRIPT_ERROR",
    "Interface/AddOns/WeakAuras/WeakAuras.lua:1234: attempt to index a nil value (field 'db')")
step(8, 124)
slash("mark")
step(8, 1)

slash("stop")

s = LagProbeDB.sessions[#LagProbeDB.sessions]
assert(s and s.reason == "user", "session stored with its stop reason")
assert(#s.samples == 3, "three one-second samples, got " .. #s.samples)

local row1, row2, row3 = s.samples[1], s.samples[2], s.samples[3]
assert(row1.t == 1 and row2.t == 2 and row3.t == 3, "sample timestamps")
assert(row1.n == 125, "125 frames in the first second, got " .. tostring(row1.n))
assert(row1.lh == 22 and row1.lw == 48, ("latency row %s/%s"):format(tostring(row1.lh), tostring(row1.lw)))
assert(row3.lw == 780, "latency spike recorded")
assert(row2.am == 3, "addon message counter, got " .. tostring(row2.am))
assert(row3.z == 2395, "zone id in the sample")

-- the stutter is a spike, with the situation it happened in
assert(#s.spikes >= 1, "the 150 ms frame is a spike")
local sp = s.spikes[1]
assert(sp.ms == 150, "spike duration, got " .. tostring(sp.ms))
assert(sp.combat == true, "spike marked as in-combat")
assert(sp.ev:find("PLAYER_REGEN_DISABLED", 1, true), "spike carries the recent event: " .. tostring(sp.ev))
assert(s.agg.spikes == 1, "one spike in total, got " .. tostring(s.agg.spikes))

-- histogram: index 1 is <= 8 ms, and the 150 ms frame lands in the 150 ms bucket (index 7)
assert(s.hist[1] == 375, "frames <=8ms, got " .. tostring(s.hist[1]))
assert(s.hist[7] == 1, "the 150 ms frame is in the 150 ms bucket, got " .. tostring(s.hist[7]))
assert(s.hist[1] + (s.hist[2] or 0) + (s.hist[3] or 0) + (s.hist[4] or 0) + (s.hist[5] or 0)
    + (s.hist[6] or 0) + (s.hist[7] or 0) + (s.hist[8] or 0) >= s.agg.frames, "histogram covers the frames")

-- Lua errors
assert(s.errors.count == 1, "one Lua error, got " .. tostring(s.errors.count))
assert(s.errors.last[1]:find("WeakAuras", 1, true), "error message kept")

-- client facts
local ctx = s.ctx
assert(ctx.version == "12.1.7" and ctx.build == "63534" and ctx.toc == 120107, "build info")
assert(ctx.cvars.gxAdapter == "NVIDIA GeForce RTX 4070", "GPU")
assert(ctx.cvars.renderScale == "1.0" and ctx.cvars.maxFPS == "144", "graphics cvars")
assert(ctx.addons == 326, "addon count")
assert(ctx.loaded == 7, "loaded addon count, got " .. tostring(ctx.loaded))

-- profiler snapshot: taken at the 30 s mark, so not yet in this short session
assert(#(s.profiler or {}) == 0, "profiler snapshot waits for its 30 s interval")

-- the mark
assert(#s.marks == 1 and s.marks[1].t == 3, "mark recorded")

-- ---------------------------------------------------------------------------------------------
-- Hundreds of spikes: the worst ones survive, not the first ones
-- ---------------------------------------------------------------------------------------------

slash("start")
for i = 1, 250 do
    step(50 + i, 1)                     -- 51 .. 300 ms, increasing
end
slash("stop")
s = LagProbeDB.sessions[#LagProbeDB.sessions]
assert(s.agg.spikes == 250, "250 spikes counted, got " .. tostring(s.agg.spikes))
assert(#s.spikes == 120, "only the worst 120 are kept, got " .. tostring(#s.spikes))
assert(s.spikes[1].ms == 300, "worst first, got " .. tostring(s.spikes[1].ms))
assert(s.spikes[120].ms == 181, "cut-off at the 120th worst, got " .. tostring(s.spikes[120].ms))
local gapBefore = #log
slash("top")
local gapText = table.concat(log, "\n", gapBefore + 1)
assert(gapText:find("尖峰间隔", 1, true),
    "top prints the spike-gap histogram when there are gaps")

-- a stutter that repeats on a fixed beat lands in one gap bucket
slash("start")
for _ = 1, 12 do
    step(8, 250)                        -- 2 s of normal frames
    step(120, 1)                        -- then a 120 ms hitch
end
slash("stop")
s = LagProbeDB.sessions[#LagProbeDB.sessions]
local gapTotal = 0
for _, c in pairs(s.gaps) do if type(c) == "number" then gapTotal = gapTotal + c end end
assert(gapTotal == 11, "gaps between spikes recorded, got " .. tostring(gapTotal))
-- spike frame to spike frame = 250 x 8 ms + 120 ms = 2.12 s -> the >2 s bucket
assert(s.gaps[5] == 11, "the 2.5 s gap bucket holds every 2.12 s hitch, got " .. tostring(s.gaps[5]))
assert(s.gaps.buckets and #s.gaps.buckets == 9, "gap buckets stored with the session")

-- ---------------------------------------------------------------------------------------------
-- A long session: profiler / memory snapshots arrive, then the sample cap stops recording
-- ---------------------------------------------------------------------------------------------

slash("start")
for _ = 1, 30 do step(8, 125) end      -- 30 seconds: reaches the profiler interval
slash("dump")
slash("stop")
s = LagProbeDB.sessions[#LagProbeDB.sessions]
assert(s.reason == "user")
assert(#s.profiler == 1, "one profiler snapshot at 30 s, got " .. tostring(#s.profiler))
assert(#s.memory == 1, "one memory snapshot at 30 s")
local prof = s.profiler[1]
assert(prof.enabled == true, "profiler enabled")
assert(prof.api.members and #prof.api.members > 0, "profiler members enumerated")
local hasTopK = false
for _, m in ipairs(prof.api.members) do if m == "GetTopKAddOnsForMetric" then hasTopK = true end end
assert(hasTopK, "the metric API member is in the dump")
assert(prof.ticksPerSecond == 8192, "ticks per second")
assert(prof.probe and prof.probe["overall:CPU"] == 17.5, "overall metric answered")
assert(prof.probe["topk:key,k:CPU"] and prof.probe["topk:key,k:CPU"]:find("WeakAuras", 1, true),
    "top-K metric answered and names survive: " .. tostring(prof.probe["topk:key,k:CPU"]))
assert(prof.probe["addon:name,key:CPU"] == 2.4, "per-addon metric answered")
local rows = prof.probeTables and prof.probeTables["topk:key,k:CPU"]
assert(rows and rows[1].name == "WeakAuras" and rows[1].value == 2.4, "top-K rows kept for the analyzer")
assert(prof.addons == nil, "the old per-addon getters are absent on this client")
local topBefore = #log
slash("top")
assert(#log > topBefore, "top prints the rankings")
local topText = table.concat(log, "\n", topBefore + 1)
assert(topText:find("插件内存", 1, true) and topText:find("Details", 1, true),
    "top lists addon memory")
assert(topText:find("帧：", 1, true), "top prints the frame summary")
assert(topText:find("WeakAuras", 1, true), "top lists the metric rows")

local mem = s.memory[1]
assert(mem.listed == 326, "memory listed for every addon, got " .. tostring(mem.listed))
assert(mem.top[1].name == "Details" and mem.top[1].mem == 96000, "top memory addon first")
assert(mem.total > 96000, "memory total sums every addon")

-- MAX_SESSIONS: a fourth session evicts the oldest
slash("start") step(8, 125) slash("stop")
slash("start") step(8, 125) slash("stop")
assert(#LagProbeDB.sessions == 3, "sessions capped at 3, got " .. tostring(#LagProbeDB.sessions))

-- MAX_SAMPLES: fill the sample list -> automatic stop with reason "full"
slash("start")
for _ = 1, 900 do step(8, 125) end
local last = LagProbeDB.sessions[#LagProbeDB.sessions]
assert(last.reason == "full", "900 samples stop the session, got " .. tostring(last.reason))
assert(#last.samples == 900, "900 samples, got " .. tostring(#last.samples))

-- PLAYER_LOGOUT stores the running session: SavedVariables are written right after it, so a
-- recording that is never stopped must still reach the file
slash("start")
step(8, 125)
event(login, "PLAYER_LOGOUT")
last = LagProbeDB.sessions[#LagProbeDB.sessions]
assert(last.reason == "logout", "logout stores the running session, got " .. tostring(last.reason))

slash("clear")
assert(#LagProbeDB.sessions == 0, "clear drops every session")
assert(LagProbeDB.loads == 1, "the load marker survives clear, got " .. tostring(LagProbeDB.loads))
assert(LagProbeDB.lastLoad and LagProbeDB.lastLoad.at == "12:00:00", "last load recorded")

-- ---------------------------------------------------------------------------------------------
-- The sample the analyzer is tested against
-- ---------------------------------------------------------------------------------------------

slash("start")
latencyWorld = 780                      -- one bad second, then back to normal
event(watcher, "ZONE_CHANGED_NEW_AREA")
step(8, 120)
step(260, 1)                            -- a 260 ms freeze right after the zone change
step(33, 5)
step(8, 1)                              -- 1 s, with a frame-time wobble
latencyWorld = 48                       -- one bad second, not the whole session
step(8, 125)
combat = false
event(watcher, "PLAYER_REGEN_ENABLED")
zone, zoneId = "银月城", 2393
step(8, 125)
for _ = 1, 4 do event(watcher, "CHAT_MSG_ADDON") end
local tick = 0
while tick < 30 do step(8, 125) tick = tick + 1 end     -- reaches the 30 s profiler snapshot
for _ = 1, 10 do                        -- a stutter on a fixed ~2.2 s beat
    step(8, 250)
    step(160, 1)
end
slash("mark")
slash("stop")

local function ser(v, ind)
    ind = ind or ""
    local t = type(v)
    if t == "number" then
        if v == math.floor(v) and math.abs(v) < 1e15 then return string.format("%d", v) end
        return string.format("%.6f", v)
    elseif t == "string" then
        return '"' .. v:gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
    elseif t == "boolean" then
        return tostring(v)
    elseif t ~= "table" then
        return "nil"
    end
    local sub = ind .. "  "
    local array, keys = {}, {}
    for k in pairs(v) do
        if type(k) == "number" then array[#array + 1] = k else keys[#keys + 1] = k end
    end
    table.sort(array)
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local dense = true
    for i, k in ipairs(array) do if k ~= i then dense = false break end end
    local parts = {}
    for _, k in ipairs(array) do
        -- sparse tables (histogram buckets, gap buckets) must keep their keys or the sample lies
        if dense then
            parts[#parts + 1] = sub .. ser(v[k], sub)
        else
            parts[#parts + 1] = sub .. "[" .. k .. "] = " .. ser(v[k], sub)
        end
    end
    for _, k in ipairs(keys) do
        parts[#parts + 1] = sub .. "[" .. ser(k, sub) .. "] = " .. ser(v[k], sub)
    end
    if #parts == 0 then return "{}" end
    return "{\n" .. table.concat(parts, ",\n") .. "\n" .. ind .. "}"
end

local out = assert(io.open("tools/LagProbe/tests/sample-LagProbeDB.lua", "w"))
out:write("LagProbeDB = " .. ser(LagProbeDB) .. "\n")
out:close()

local framesTotal = 0
for _, ses in ipairs(LagProbeDB.sessions) do framesTotal = framesTotal + (ses.agg.frames or 0) end
io.write(("LagProbe mock test OK: %d %s, %d frames, %d printed lines\n")
    :format(#LagProbeDB.sessions, #LagProbeDB.sessions == 1 and "session" or "sessions", framesTotal, #log))
