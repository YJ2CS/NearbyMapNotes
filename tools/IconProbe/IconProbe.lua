-- IconProbe: read-only diagnostics for "icons missing on the world map" (NearbyMapNotes #728).
--
-- Records into IconProbeDB (WTF/.../SavedVariables/IconProbe.lua, written on /reload or exit):
--   * the world map's state as it opens and a few seconds later: the map underneath, the game's best
--     map for the player, OpenMap's view, the canvas's map;
--   * the client's map facts around Silvermoon: mapType/parent of 2393/2395/2537/13/947, every
--     rectangle asked between them, and what GetMapChildrenInfo gives for 2537 and 13;
--   * the neighbour rule this project uses, run here on the shown and best maps;
--   * every pin template on the canvas: count, shown/hidden, by uiMapID and by pluginName, samples;
--   * HandyNotes' plugins: enabled, GetNodes2 or not, node counts for 2393/2395/2537/13 and the
--     shown/best maps, a few sample coords;
--   * the quests the client puts on 2393 and 2395 (C_QuestLog / C_TaskQuest).
--
-- Nothing here writes to the game: no SetMapID, no pin acquired, no frame changed.
-- /iconprobe takes a capture now and prints a short summary.

local ADDON = "IconProbe"
local MAX_NODES = 600
local MAX_RUNS = 24

IconProbeDB = IconProbeDB or {}
local DB = IconProbeDB
DB.runs = DB.runs or {}

local function Now() return date and date("%H:%M:%S") or "?" end

-- proof this file ran (and how often), whatever the rest does
DB.load = { at = Now(), count = ((DB.load and DB.load.count) or 0) + 1,
    map = tostring(_G.WorldMapFrame ~= nil) }

local function Safe(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c, d = pcall(fn, ...)
    if ok then return a, b, c, d end
end

local function Addon(name)
    local AceAddon = LibStub and LibStub("AceAddon-3.0", true)
    return AceAddon and AceAddon:GetAddon(name, true)
end

local function Info(id)
    if type(id) ~= "number" then return tostring(id) end
    local info = Safe(C_Map and C_Map.GetMapInfo, id)
    if not info then return id .. "(no info)" end
    return ("%s#%s(t=%s,p=%s)"):format(tostring(info.name), id, tostring(info.mapType),
        tostring(info.parentMapID))
end

local function RectStr(a, b)
    local l, r, t, bb = Safe(C_Map and C_Map.GetMapRectOnMap, a, b)
    if type(l) ~= "number" then return "nil" end
    return ("%.5f/%.5f/%.5f/%.5f"):format(l, r, t, bb)
end

-- ---------------------------------------------------------------------------------------------
-- the client's map facts around the city
-- ---------------------------------------------------------------------------------------------

local BASE = { 2393, 2395, 2537, 13, 947 }     -- Silvermoon, Eversong, Quel'Thalas, EK, world

local function MapFacts(extra)
    local ids, seen = {}, {}
    for _, id in ipairs(BASE) do ids[#ids + 1] = id seen[id] = true end
    for _, id in ipairs(extra or {}) do
        if type(id) == "number" and not seen[id] then ids[#ids + 1] = id seen[id] = true end
    end
    local facts = { maps = {} }
    for _, id in ipairs(ids) do
        local e = { id = id, info = Info(id), rects = {} }
        for _, on in ipairs(ids) do
            if on ~= id then e.rects[tostring(on)] = RectStr(id, on) end
        end
        facts.maps[#facts.maps + 1] = e
    end
    facts.children = {}
    for _, cont in ipairs({ 2537, 13 }) do
        local kids = Safe(C_Map and C_Map.GetMapChildrenInfo, cont, 3, true)
        local out = {}
        if type(kids) == "table" then
            for _, k in ipairs(kids) do if k.mapID then out[#out + 1] = k.mapID end end
        end
        table.sort(out)
        facts.children[#facts.children + 1] = { of = cont, count = #out, ids = out }
    end
    return facts
end

-- ---------------------------------------------------------------------------------------------
-- the neighbour rule this project uses (ZonesOf on the continent, rectangles overlapping)
-- ---------------------------------------------------------------------------------------------

local function ContinentOf(mapID)
    local id, steps = mapID, 0
    while id and id ~= 0 and steps < 10 do
        local info = Safe(C_Map and C_Map.GetMapInfo, id)
        if not info then return nil end
        if info.mapType == 2 then return id end
        id, steps = info.parentMapID, steps + 1
    end
end

local function ZonesOf(cont)
    local out = {}
    local kids = Safe(C_Map and C_Map.GetMapChildrenInfo, cont, 3, true)
    if type(kids) == "table" then
        for _, k in ipairs(kids) do
            if k.mapID and k.mapType == 3 then out[#out + 1] = k.mapID end
        end
    end
    return out
end

local function Neighbours(host)
    local info = Safe(C_Map and C_Map.GetMapInfo, host)
    if not (info and info.mapType == 3) then return {} end
    local cont = ContinentOf(host)
    if not cont then return {} end
    local l, r, t, b = Safe(C_Map.GetMapRectOnMap, host, cont)
    if type(l) ~= "number" then return {} end
    local gw, gh = (r - l) * 0.01, (b - t) * 0.01
    local out = {}
    for _, z in ipairs(ZonesOf(cont)) do
        if z ~= host then
            local zl, zr, zt, zb = Safe(C_Map.GetMapRectOnMap, z, cont)
            if type(zl) == "number" and zl <= r + gw and zr >= l - gw and zt <= b + gh and zb >= t - gh then
                out[#out + 1] = z
            end
        end
    end
    return out
end

-- ---------------------------------------------------------------------------------------------
-- every pin template on the canvas
-- ---------------------------------------------------------------------------------------------

local function PinDump()
    local map = _G.WorldMapFrame
    local canvas = map and (map.pinPools and map) or (map and map.ScrollContainer) or nil
    local out = { shown = map and map.GetMapID and Info(Safe(map.GetMapID, map)) or "nil",
        pools = {} }
    if not canvas then return out end
    local pools = canvas.pinPools
    if type(pools) ~= "table" then return out end
    for template in pairs(pools) do
        local e = { template = tostring(template), total = 0, shown = 0, hidden = 0,
            byMap = {}, byPlugin = {}, samples = {} }
        local ok, iter, state, first = pcall(canvas.EnumeratePinsByTemplate, canvas, template)
        if ok and type(iter) == "function" then
            local n = 0
            for pin in iter, state, first do
                n = n + 1
                if n > 4000 then break end
                e.total = e.total + 1
                local shown = Safe(pin.IsShown, pin)
                if shown ~= false then e.shown = e.shown + 1 else e.hidden = e.hidden + 1 end
                local uiMap = pin.uiMapID
                if not uiMap and pin.GetMapID then uiMap = Safe(pin.GetMapID, pin) end
                local key = tostring(uiMap or pin.mapFile or "?")
                e.byMap[key] = (e.byMap[key] or 0) + 1
                local plugin = pin.pluginName and tostring(pin.pluginName) or "-"
                e.byPlugin[plugin] = (e.byPlugin[plugin] or 0) + 1
                if #e.samples < 4 then
                    local x, y = Safe(pin.GetPosition, pin)
                    e.samples[#e.samples + 1] = { map = key, plugin = plugin, x = x, y = y,
                        coord = pin.coord, shown = shown ~= false }
                end
            end
        end
        out.pools[#out.pools + 1] = e
    end
    table.sort(out.pools, function(a, b) return a.total > b.total end)
    return out
end

-- ---------------------------------------------------------------------------------------------
-- HandyNotes' plugins and their nodes
-- ---------------------------------------------------------------------------------------------

local function PluginCount(plugin, mapID)
    if type(plugin.GetNodes2) ~= "function" then return nil end
    local ok, iter, state, first = pcall(plugin.GetNodes2, plugin, mapID, false)
    if not ok or type(iter) ~= "function" then return nil end
    local n, samples = 0, {}
    pcall(function()
        for coord, uiMapID, icon in iter, state, first do
            n = n + 1
            if n > MAX_NODES then break end
            if #samples < 3 then
                samples[#samples + 1] = { coord = coord, map = uiMapID, icon = tostring(icon) }
            end
        end
    end)
    return { n = n, samples = samples }
end

local function HandyNotesDump(extra)
    local hn = Addon("HandyNotes")
    local out = { loaded = hn ~= nil, plugins = {} }
    if not hn then return out end
    local enabled = hn.db and hn.db.enabledPlugins
    local maps, seen = {}, {}
    for _, id in ipairs({ 2393, 2395, 2537, 13 }) do maps[#maps + 1] = id seen[id] = true end
    for _, id in ipairs(extra or {}) do
        if type(id) == "number" and not seen[id] then maps[#maps + 1] = id seen[id] = true end
    end
    for name, plugin in pairs(hn.plugins or {}) do
        local e = { name = tostring(name), enabled = not (enabled and enabled[name] == false),
            get2 = type(plugin.GetNodes2) == "function", counts = {} }
        for _, id in ipairs(maps) do
            local c = PluginCount(plugin, id)
            if c then e.counts[tostring(id)] = c end
        end
        out.plugins[#out.plugins + 1] = e
    end
    table.sort(out.plugins, function(a, b) return a.name < b.name end)
    return out
end

-- ---------------------------------------------------------------------------------------------
-- the quests the client puts on the two maps
-- ---------------------------------------------------------------------------------------------

local function Quests(mapID)
    local out = { map = mapID, titles = {} }
    local q = Safe(C_QuestLog and C_QuestLog.GetQuestsOnMap, mapID)
    out.onMap = type(q) == "table" and #q or 0
    if type(q) == "table" then
        for i, id in ipairs(q) do
            if i > 8 then break end
            out.titles[#out.titles + 1] = tostring(id) .. ":" ..
                tostring(Safe(C_QuestLog.GetTitleForQuestID, id))
        end
    end
    local t = Safe(C_TaskQuest and C_TaskQuest.GetQuestsOnMap, mapID)
    out.taskQuests = type(t) == "table" and #t or 0
    return out
end

-- ---------------------------------------------------------------------------------------------
-- a capture
-- ---------------------------------------------------------------------------------------------

local function Snapshot(tag)
    local map = _G.WorldMapFrame
    local shown = map and map.GetMapID and Safe(map.GetMapID, map) or nil
    local best = Safe(C_Map and C_Map.GetBestMapForUnit, "player")
    local disp = Safe(MapUtil and MapUtil.GetDisplayableMapForPlayer)
    local api = _G.OpenMapAPI
    local u, v, zoom
    if api and api.GetView then u, v, zoom = Safe(api.GetView) end
    local entry = {
        at = Now(),
        tag = tostring(tag),
        shown = shown and Info(shown) or "nil",
        best = best and Info(best) or "nil",
        displayable = disp and Info(disp) or "nil",
        canvasMap = map and map.ScrollContainer and tostring(map.ScrollContainer.mapID) or "nil",
        zone = tostring(GetZoneText and GetZoneText()),
        sub = tostring(GetSubZoneText and GetSubZoneText()),
        real = tostring(GetRealZoneText and GetRealZoneText()),
        stitched = api and tostring(Safe(api.IsStitched)),
        view = u and ("%.4f,%.4f,%.3f"):format(u, v or 0, zoom or 0) or "nil",
    }
    -- one failing section must not cost the whole capture
    local function part(name, fn, ...)
        local ok, value = pcall(fn, ...)
        entry[name] = ok and value or ("ERROR: " .. tostring(value))
    end
    part("mapFacts", MapFacts, { shown, best })
    part("neighbours", function()
        return { ofShown = shown and { map = shown, ids = Neighbours(shown) } or nil,
            ofBest = (best and best ~= shown) and { map = best, ids = Neighbours(best) } or nil }
    end)
    part("handyNotes", HandyNotesDump, { shown, best })
    part("pins", PinDump)
    part("quests", function() return { Quests(2393), Quests(2395) } end)
    part("regionIcons", function()
        local db = _G.RegionIconsDB
        if type(db) ~= "table" then
            return { loaded = AddonLoaded("RegionIcons"), db = false }
        end
        local off = {}
        for k, v in pairs(db.off or {}) do if v then off[#off + 1] = tostring(k) end end
        table.sort(off)
        return { loaded = true, db = true, enabled = db.enabled ~= false,
            addons = db.addons ~= false, worldmap = db.worldmap ~= false,
            openmap = db.openmap ~= false, off = off }
    end)
    part("addons", function()
        local api = C_AddOns
        local out = {}
        for _, name in ipairs({ "NearbyMapNotes", "RegionIcons", "OpenMap", "HandyNotes",
            "HandyNotes_Midnight", "HandyNotes_MapNotes" }) do
            local loaded = Safe(api and api.IsAddOnLoaded, name)
            out[#out + 1] = ("%s=%s%s"):format(name, tostring(loaded),
                loaded and ("@" .. tostring(Safe(api.GetAddOnMetadata, name, "Version"))) or "")
        end
        return out
    end)
    DB.runs[#DB.runs + 1] = entry
    while #DB.runs > MAX_RUNS do table.remove(DB.runs, 1) end
    DB.last = entry
    return entry
end

-- ---------------------------------------------------------------------------------------------
-- when to capture: as the map opens, and a moment later (OpenMap switches about two seconds in)
-- ---------------------------------------------------------------------------------------------

local hooked = false
local function Capture(tag)
    local ok, err = pcall(Snapshot, tag)
    if not ok then
        DB.errors = DB.errors or {}
        DB.errors[#DB.errors + 1] = Now() .. " " .. tostring(err)
        while #DB.errors > 20 do table.remove(DB.errors, 1) end
    end
end

local function EnsureHook()
    local map = _G.WorldMapFrame
    if hooked or not (map and map.HookScript) then return false end
    hooked = true
    map:HookScript("OnShow", function()
        Capture("show")
        C_Timer.After(0.5, function() Capture("show+0.5") end)
        C_Timer.After(2.5, function() Capture("show+2.5") end)
        C_Timer.After(5.0, function() Capture("show+5.0") end)
    end)
    DB.hooked = Now()
    return true
end

local seen = false
local waiter = CreateFrame("Frame")
waiter:RegisterEvent("PLAYER_LOGIN")
waiter:RegisterEvent("PLAYER_ENTERING_WORLD")
waiter:RegisterEvent("ADDON_LOADED")
waiter:SetScript("OnEvent", function(_, event)
    EnsureHook()
    if not _G.WorldMapFrame then C_Timer.After(1, EnsureHook) end
    -- (/reload fires PLAYER_ENTERING_WORLD, not PLAYER_LOGIN: both count)
    if not seen and (event == "PLAYER_LOGIN" or event == "PLAYER_ENTERING_WORLD") then
        seen = true
        Capture(event)
        print("|cff33ff99IconProbe|r " .. tostring(IconProbeDB.load and IconProbeDB.load.at) ..
            " — open the world map, wait 5 s, then /reload")
    end
end)
if not EnsureHook() then C_Timer.After(1, EnsureHook) end

-- ---------------------------------------------------------------------------------------------
-- /iconprobe
-- ---------------------------------------------------------------------------------------------

SLASH_ICONPROBE1 = "/iconprobe"
SlashCmdList["ICONPROBE"] = function()
    local e = Snapshot("manual")
    print("|cff33ff99" .. ADDON .. "|r " .. Now() .. "  shown=" .. e.shown .. "  best=" .. e.best)
    for _, pool in ipairs(e.pins.pools) do
        if pool.total > 0 then
            print(("  %s: %d pins (%d hidden)"):format(pool.template, pool.total, pool.hidden))
        end
    end
    local hn = e.handyNotes
    print(("  HandyNotes: %s, %d plugins"):format(hn.loaded and "loaded" or "missing", #hn.plugins))
    print("|cff33ff99" .. ADDON .. "|r /reload (or exit) writes WTF/.../SavedVariables/IconProbe.lua")
end
