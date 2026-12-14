local addonName, ns = ...

-- NearbyMapNotes: HandyNotes' icons (every plugin: MapNotes, the expansion notes, travel guides ...)
-- of the zones touching the one you look at. It needs nothing but HandyNotes: the neighbour rule and
-- the placement are its own (below). Region Icons, when installed, can run it instead.
--
-- Region Icons (RegionIcons) draws every world map provider's icons for the neighbouring zones: it
-- runs the provider's RefreshAllData once per touching zone on a stand-in map whose GetMapID()
-- answers that zone, and moves the pins it acquired onto the shown map (Canvas.lua there). So this
-- addon is one more provider and nothing else: for the map its refresh was asked for, each of
-- HandyNotes' plugins is refreshed and its pins come back in a pin template of our own.
--
-- Why HandyNotes' own provider can't just be handed to Region Icons: that provider clears the pins
-- of the plugin it refreshes (RefreshPlugin removes every pin named HandyNotesWorldMapPinTemplate
-- that belongs to the plugin) before adding that map's. Every pass of a neighbouring zone therefore
-- starts by taking the shown map's pins, and the earlier neighbours', away. MapNotes, the plugin
-- with by far the most pins, is where that shows. Here RemovePin is a no-op during a pass and the
-- pins are ours, so nothing the passes draw undoes an earlier pass or the shown map.
--
-- Region Icons' own pass on HandyNotes' provider is left off (RegionIconsDB.off.HandyNotes, one
-- line, see TakeOver): the two would both draw the neighbours, and that pass is the one that takes
-- the shown map's pins away. Turn it back on with /regionicons source HandyNotes if this addon
-- goes. Every other Region Icons switch still applies: "other addons' world map icons" turns this
-- addon on and off, /regionicons sources lists it, /regionicons source NearbyMapNotes leaves
-- it out. /nearbymapnotes (or /nmn) is the status line.
--
-- Region Icons is optional. With it running, it runs this provider once per neighbouring zone (the
-- way it runs every provider) and moves the pins acquired; without it, the addon does both itself:
-- the same "which zones touch the shown one" rule (its Zones.lua: the continent's zones whose
-- rectangle touches the shown zone's) and the same placement (through the client's rectangles, or
-- OpenMap's view on the stitched map). Nothing else here needs Region Icons.
--
-- A map put up in place of one of your own is covered as well: OpenMap picks the map underneath from
-- the view's centre, so standing in a city it can put the city's zone up (#728, Silvermoon 2393
-- under Eversong 2395). The city's rectangle is only asked for on its parent, which the neighbour
-- rule never asks, so its pins would be missing; here the player's own map is drawn on the shown
-- one like a neighbour's. Which map is underneath stays OpenMap's call: nothing here switches it.

local TEMPLATE = "NearbyMapNotesPinTemplate"
local PREFIX = "|cff55d6beNearbyMapNotes|r"

local handyHooked           -- HandyNotes' own refreshes hooked (once)
local HookMapButtons        -- defined with the switch watcher, called from each refresh
local drawn = 0             -- icons the last refresh acquired
local iconScaleCache, iconAlphaCache   -- HandyNotes' icon size/alpha, read once per refresh
local probeNotes            -- [probe] what one pass acquired, plugin by plugin
local provider, added, takenOver

local function Print(msg) print(PREFIX .. " " .. tostring(msg)) end

-- One redraw per burst, never while the map is closed. HandyNotes reports one change through
-- UpdatePluginMap -> UpdateWorldMapPlugin (both were hooked: two full redraws per message), and
-- WorldMapFrame asks the provider itself when the map opens, so nothing has to run in between.
local redrawPending, redrawPlugins
local function RequestRedraw(delay, pluginName)
    if redrawPending then
        if not redrawPlugins then return end            -- a full redraw is already pending
        if type(pluginName) ~= "string" or pluginName == "" then
            redrawPlugins = nil                         -- upgrade the pending work to a full redraw
        else
            redrawPlugins[pluginName] = true
        end
        return
    end
    redrawPending = true
    redrawPlugins = (type(pluginName) == "string" and pluginName ~= "") and { [pluginName] = true } or nil
    local function run()
        redrawPending = false
        local plugins = redrawPlugins
        redrawPlugins = nil
        if not provider then return end
        if not (WorldMapFrame and WorldMapFrame.IsShown and WorldMapFrame:IsShown()) then return end
        if plugins and provider.RefreshPlugin then
            for name in pairs(plugins) do provider:RefreshPlugin(name) end
        else
            provider:RefreshAllData()
        end
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(delay or 0.1, run)
    else
        run()
    end
end

-- HandyNotes, when it's loaded.
local function HandyNotesAddon()
    local AceAddon = LibStub and LibStub("AceAddon-3.0", true)
    return AceAddon and AceAddon:GetAddon("HandyNotes", true)
end

-- HandyNotes' world map provider, when it's there.
local function HandyNotesProvider()
    local hn = HandyNotesAddon()
    local p = hn and hn.WorldMapDataProvider
    if type(p) == "table" and type(p.RefreshPlugin) == "function" then return p end
end

-- HandyNotes' profile (icon size and alpha), or nil.
local function HandyNotesProfile()
    local hn = HandyNotesAddon()
    return hn and hn.db and hn.db.profile
end

-- C_Map.GetMapInfo behind a pcall, cached: it is asked per zone, per offer and on every parent
-- walk, and the answer for a map does not change while the client is running.
local mapInfos = {}
local function MapInfo(mapID)
    if not mapID then return nil end
    local cached = mapInfos[mapID]
    if cached ~= nil then return cached or nil end
    local info = false
    if C_Map and C_Map.GetMapInfo then
        local ok, v = pcall(C_Map.GetMapInfo, mapID)
        if ok then info = v or false end
    end
    mapInfos[mapID] = info
    return info or nil
end

local function AddonLoaded(name)
    local api = C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns
    if not api and type(IsAddOnLoaded) == "function" then api = { IsAddOnLoaded = IsAddOnLoaded } end
    if not api then return false end
    local ok, loaded = pcall(api.IsAddOnLoaded, name)
    return ok and loaded or false
end

-- ---------------------------------------------------------------------------------------------
-- The neighbourhood: which zones touch the shown one, and where their points land on it
--
-- The same rule Region Icons uses for its own passes (Zones.lua): the zones of the shown zone's
-- continent whose rectangle touches or overlaps the shown zone's. A point is moved through the same
-- rectangles Blizzard lays zone maps out with; on OpenMap's stitched map through its view, past the
-- shown map's own 0-1 too (the stitched view shows the zones round it).
-- ---------------------------------------------------------------------------------------------

local ZONE, CONTINENT = 3, 2        -- Enum.UIMapType
local TOUCH = 0.01                  -- rectangles this close (in the shown zone's widths) touch
local REACH = 2                     -- stitched map: how far past the shown map's 0-1 a point still shows

local function Call(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c, d = pcall(fn, ...)
    if ok then return a, b, c, d end
end

local rects, continents, zonesOn = {}, {}, {}

-- A map's rectangle on another: left, right, top, bottom, or nil (cached).
local function Rect(mapID, onMap)
    local byOn = rects[mapID]
    if not byOn then byOn = {} rects[mapID] = byOn end
    local r = byOn[onMap]
    if r == nil then
        local l, rr, t, b = Call(C_Map and C_Map.GetMapRectOnMap, mapID, onMap)
        r = (l and rr and t and b and rr > l and b > t) and { l, rr, t, b } or false
        byOn[onMap] = r
    end
    if r then return r[1], r[2], r[3], r[4] end
end

-- The continent a map is on, or nil (cached).
local function ContinentOf(mapID)
    if not mapID then return nil end
    local cached = continents[mapID]
    if cached ~= nil then return cached or nil end
    local found, id = false, mapID
    for _ = 1, 10 do
        local info = MapInfo(id)
        if not info then break end
        if info.mapType == CONTINENT then found = id break end
        id = info.parentMapID
        if not id or id == 0 then break end
    end
    continents[mapID] = found
    return found or nil
end

-- Every zone on a continent: { uiMapID, ... } (cached).
local function ZonesOf(continentID)
    local cached = zonesOn[continentID]
    if cached then return cached end
    local out = {}
    local kids = Call(C_Map and C_Map.GetMapChildrenInfo, continentID, ZONE, true)
    if type(kids) == "table" then
        for _, info in ipairs(kids) do
            if info.mapID and info.mapType == ZONE then out[#out + 1] = info.mapID end
        end
    end
    zonesOn[continentID] = out
    return out
end

-- A map's parent, or nil (cached).
local parents = {}
local function ParentOf(mapID)
    local p = parents[mapID]
    if p == nil then
        local info = mapID and MapInfo(mapID)
        p = info and info.parentMapID or false
        parents[mapID] = p
    end
    return p or nil
end

-- The player's own map and the maps between it and host (host excluded), outermost first. OpenMap
-- chooses the map underneath from the view's centre, so standing in a city it can put the city's
-- zone up instead (#728): the city is not a neighbour of its zone by the rectangle rule, because
-- the client answers a nested map's rectangle only for its parent.
local function PlayerMaps(host)
    local best = Call(C_Map and C_Map.GetBestMapForUnit, "player")
    if not (best and best ~= host) then return {} end
    local out, id, steps = {}, best, 0
    while id and id ~= 0 and id ~= host and steps < 10 do
        out[#out + 1] = id
        id = ParentOf(id)
        steps = steps + 1
    end
    if id ~= host then return {} end        -- (not a map under the shown one: nothing to add)
    for i = 1, math.floor(#out / 2) do      -- outermost first: the deeper map's pins are drawn last
        out[i], out[#out - i + 1] = out[#out - i + 1], out[i]
    end
    return out
end

-- The zones touching host: { uiMapID, ... }.
local function Neighbours(host)
    local info = MapInfo(host)
    if not info then return {} end
    -- a continent shows all its zones (its own map carries nothing of theirs)
    if info.mapType == CONTINENT then return ZonesOf(host) end
    if info.mapType ~= ZONE then return {} end
    local continent = ContinentOf(host)
    if not continent then return {} end
    local l, r, t, b = Rect(host, continent)
    if not l then return {} end
    local gw, gh = (r - l) * TOUCH, (b - t) * TOUCH
    local pl, pr, pt, pb = l - gw, r + gw, t - gh, b + gh
    local out = {}
    for _, zone in ipairs(ZonesOf(continent)) do
        if zone ~= host then
            local zl, zr, zt, zb = Rect(zone, continent)
            if zl and zl <= pr and zr >= pl and zt <= pb and zb >= pt then out[#out + 1] = zone end
        end
    end
    return out
end

-- OpenMap's stitched map is up: its view runs past the map underneath.
local stitchedCache
local function Stitched()
    if stitchedCache ~= nil then return stitchedCache end
    local api = _G.OpenMapAPI
    local result = false
    if api and type(api.WorldFromMap) == "function" and type(api.MapFromWorld) == "function" then
        result = Call(api.IsStitched) and true or false
    end
    stitchedCache = result
    return result
end

-- Region Icons, when it is running: it runs this provider once per neighbouring zone and moves the
-- pins acquired, so the addon leaves both to it. Without it, both are done here. The test is Region
-- Icons' own gate for an addon's provider (its Canvas.lua Wanted()): switched on, the stitched or
-- world-map switch for the map at hand, other addons' icons on, this addon not turned off in it.
-- Region Icons loaded but off leaves the passes to this addon.
local function RegionIconsActive()
    local db = _G.RegionIconsDB
    if type(db) ~= "table" then return AddonLoaded("RegionIcons") end
    if db.enabled == false then return false end
    if Stitched() then
        if db.openmap == false then return false end
    elseif db.worldmap == false then
        return false
    end
    if db.addons == false then return false end
    if db.off and db.off.NearbyMapNotes then return false end
    return true
end

-- Region Icons' switch for this addon's icons is off ("other addons' world map icons", or
-- /regionicons source NearbyMapNotes): its off means nothing of ours is drawn.
local function RegionIconsHidesUs()
    local db = _G.RegionIconsDB
    if type(db) ~= "table" then return false end
    if db.addons == false then return true end
    return db.off and db.off.NearbyMapNotes == true or false
end

-- [probe #728] TEMPORARY: what each world map show asked for and drew, into NearbyMapNotesDB
-- (SavedVariables, written on /reload or exit). Remove once #728 is settled. SavedVariables load
-- after this file runs, so everything is written at the first world map refresh, not at load.
NearbyMapNotesDB = NearbyMapNotesDB or {}

local function Deep(v, depth)
    local t = type(v)
    if t ~= "table" then return tostring(v) end
    if depth <= 0 then return "table" end
    local out, n = {}, 0
    for k, val in pairs(v) do
        n = n + 1
        if n > 40 then out[#out + 1] = "..." break end
        out[#out + 1] = tostring(k) .. "=" .. Deep(val, depth - 1)
    end
    table.sort(out)
    return "{" .. table.concat(out, ",") .. "}"
end

local function PluginProbe(plugin, map)
    if type(plugin.GetNodes2) ~= "function" then return "no GetNodes2" end
    local ok, iter, state, first, nodes = pcall(plugin.GetNodes2, plugin, map, false)
    local count, has = 0, false
    if ok and type(iter) == "function" then
        pcall(function()
            for coord in iter, state, first do
                count = count + 1
                if coord == 38107699 then has = true end
                if count > 800 then break end
            end
        end)
    elseif not ok then
        return "error: " .. tostring(iter)
    end
    local keys = 0
    if type(nodes) == "table" then for _ in pairs(nodes) do keys = keys + 1 end end
    return { yielded = count, has38107699 = has, nodes = keys }
end

local function AtlasInfo()
    local api = C_Texture
    if not (api and api.GetAtlasInfo) then return "no C_Texture" end
    local out = {}
    for _, name in ipairs({ "UI-QuestPoiImportant-QuestBang", "importantavailablequesticon",
        "QuestNormal", "poi-hub", "UI-QuestPoiImportant-QuestNumber" }) do
        local ok, info = pcall(api.GetAtlasInfo, name)
        out[#out + 1] = name .. "=" .. (ok and info and "yes" or "no")
    end
    return table.concat(out, " ")
end

local function ProbeOnce()
    local P = { at = type(date) == "function" and date("%H:%M:%S") or "?", build = "b4" }
    NearbyMapNotesDB.probe = P
    local hn0 = HandyNotesAddon()
    local prof = hn0 and hn0.db and hn0.db.profile
    P.addons = ("HandyNotes=%s MapNotes=%s RegionIcons=%s OpenMap=%s"):format(
        tostring(AddonLoaded("HandyNotes")), tostring(AddonLoaded("HandyNotes_MapNotes")),
        tostring(AddonLoaded("RegionIcons")), tostring(AddonLoaded("OpenMap")))
    P.hooked = ("UpdateWorldMap=%s UpdateWorldMapPlugin=%s UpdatePluginMap=%s"):format(
        tostring(hn0 and type(hn0.UpdateWorldMap) == "function"),
        tostring(hn0 and type(hn0.UpdateWorldMapPlugin) == "function"),
        tostring(hn0 and type(hn0.UpdatePluginMap) == "function"))
    do
        local out = {}
        for name in pairs((hn0 and hn0.plugins) or {}) do
            out[#out + 1] = name .. "=" ..
                tostring(prof and prof.enabledPlugins and prof.enabledPlugins[name] ~= false)
        end
        table.sort(out)
        P.enabled = table.concat(out, " ")
    end
    local ri = _G.RegionIconsDB
    P.regionIcons = type(ri) == "table" and Deep(ri, 2) or "none"
    P.stitched = Stitched() and true or false
    local ok, name, points, completed = pcall(GetAchievementInfo, 62104)
    P.ach62104 = ok and { name = tostring(name), completed = tostring(completed) } or "error"
    local ok2, done = pcall(C_QuestLog.IsQuestFlaggedCompleted, 93570)
    P.quest93570 = ok2 and tostring(done) or "error"
    P.plugins = {}
    local hn = HandyNotesAddon()
    if hn then
        for pluginName, plugin in pairs(hn.plugins or {}) do
            P.plugins[#P.plugins + 1] = { name = tostring(pluginName),
                enabled = not (hn.db and hn.db.enabledPlugins and hn.db.enabledPlugins[pluginName] == false),
                on2393 = PluginProbe(plugin, 2393), on2395 = PluginProbe(plugin, 2395) }
        end
    end
    pcall(function()
        local api = C_AreaPoiInfo
        if not api then P.areaPoi = "no api" return end
        local ids = api.GetAreaPOIForMap(2393)
        local out = {}
        for i, id in ipairs(ids or {}) do
            if i > 12 then break end
            local info = api.GetAreaPOIInfo(2393, id)
            local pos = info and info.position
            local x, y
            if pos and type(pos.GetXY) == "function" then x, y = pos:GetXY() end
            out[#out + 1] = ("%s|%s|%s|%s,%s|%s"):format(tostring(id),
                tostring(info and info.name), tostring(info and info.atlasName),
                tostring(x), tostring(y), tostring(info and info.textureIndex))
        end
        P.areaPoi = ("%d ids: "):format(#(ids or {})) .. table.concat(out, " ; ")
    end)
    pcall(function()
        local seen = {}
        for key, value in pairs(_G) do
            if type(key) == "string" and key:find("MapNotes", 1, true) and type(value) == "table" then
                seen[#seen + 1] = key .. (value.profile and "|profile" or "") ..
                    (value.char and "|char" or "")
            end
        end
        table.sort(seen)
        P.mapNotesGlobals = table.concat(seen, " ")
        local db = _G.HandyNotes_MapNotesRetailDB
        if db and db.profile then
            P.mapNotes = "activate=" .. Deep(db.profile.activate, 2) ..
                " showZone=" .. Deep(db.profile.showContinentQuelThalas, 1)
        else
            P.mapNotes = "no db: " .. tostring(db)
        end
    end)
    local ace = LibStub and LibStub("AceAddon-3.0", true)
    local addon = ace and ace:GetAddon("HandyNotes_Midnight", true)
    if addon then
        pcall(function() P.midnightDb = Deep(addon.db, 3) end)
        pcall(function() P.midnightKeys = Deep(addon, 1) end)
    end
end
local probed = false
-- The probe stays off unless it is switched on for a local test (`/nmn probe`): it builds strings and
-- keeps a trace history in the saved variables, which a normal player should not pay for.
local function ProbeOn()
    return type(NearbyMapNotesDB) == "table" and NearbyMapNotesDB.probeOn == true
end

local function Trace(rec)
    if not ProbeOn() then return end
    rec.at = type(date) == "function" and date("%H:%M:%S") or "?"
    local trace = NearbyMapNotesDB.trace or {}
    NearbyMapNotesDB.trace = trace
    trace[#trace + 1] = rec
    while #trace > 240 do table.remove(trace, 1) end
end
local function ruleText(list)
    local out = {}
    for _, id in ipairs(list or {}) do out[#out + 1] = tostring(id) end
    return table.concat(out, ",")
end

-- [probe] pins of one template now on the canvas, by the map they were asked for
local function EachPin(template, fn)
    local map = _G.WorldMapFrame
    local canvas = map and (map.pinPools and map or map.ScrollContainer)
    if not (canvas and canvas.EnumeratePinsByTemplate) then return end
    local ok, iter, state, first = pcall(canvas.EnumeratePinsByTemplate, canvas, template)
    if not ok then return end
    for pin in iter, state, first do fn(pin) end
end

local function PinStats(template)
    local by, total, shown = {}, 0, 0
    EachPin(template, function(pin)
        total = total + 1
        if not (pin.IsShown and not pin:IsShown()) then shown = shown + 1 end
        local id = pin.uiMapID
        if not id and pin.GetMapID then id = Call(pin.GetMapID, pin) end
        id = tostring(id or "?")
        by[id] = (by[id] or 0) + 1
    end)
    local out = {}
    for k, n in pairs(by) do out[#out + 1] = k .. ":" .. n end
    table.sort(out)
    return ("%d[%s] shown=%d hidden=%d"):format(total, table.concat(out, " "), shown, total - shown)
end

-- [probe] one template's pins for a map: "plugin:coord", sorted (to diff the two views)
local function PinList(template, mapID, limit)
    local out = {}
    EachPin(template, function(pin)
        if #out >= (limit or 400) then return end
        local id = pin.uiMapID
        if not id and pin.GetMapID then id = Call(pin.GetMapID, pin) end
        if id == mapID then
            out[#out + 1] = tostring(pin.pluginName or "?") .. ":" .. tostring(pin.coord)
        end
    end)
    table.sort(out)
    return table.concat(out, " ")
end

-- [probe] every pin template on the canvas now, with a few samples (icon/questID)
local function TemplateSamples()
    local map = _G.WorldMapFrame
    local canvas = map and (map.pinPools and map or map.ScrollContainer)
    if not (canvas and canvas.pinPools) then return "no canvas" end
    local out = {}
    for template in pairs(canvas.pinPools) do
        local n, samples = 0, {}
        EachPin(template, function(pin)
            n = n + 1
            if #samples < 5 then
                local x, y = Call(pin.GetPosition, pin)
                samples[#samples + 1] = ("%.3f,%.3f:%s:%s"):format(
                    x or -1, y or -1,
                    tostring(pin.questID or pin.elementID or pin.areaPoiID or ""),
                    tostring(pin.icon or pin.texture or pin.atlas or ""))
            end
        end)
        out[#out + 1] = ("%s n=%d %s"):format(tostring(template), n, table.concat(samples, " "))
    end
    table.sort(out)
    return table.concat(out, " | ")
end

-- [probe] every pin of one template with its scalar fields (who owns the icon, which ID)
local function PinDetails(template, limit)
    local out = {}
    EachPin(template, function(pin)
        if #out >= (limit or 30) then return end
        local x, y = Call(pin.GetPosition, pin)
        local fields, n = {}, 0
        for k, v in pairs(pin) do
            local t = type(v)
            if t == "string" or t == "number" or t == "boolean" then
                n = n + 1
                if n > 25 then break end
                fields[#fields + 1] = tostring(k) .. "=" .. tostring(v)
            end
        end
        table.sort(fields)
        local title = ""
        if type(pin.questID) == "number" then
            title = " title=" .. tostring(Call(C_QuestLog and C_QuestLog.GetTitleForQuestID, pin.questID))
        end
        -- the art the client itself put on this pin: ring, centre glyph, single texture
        local art = {}
        for _, key in ipairs({ "NormalTexture", "Display", "Texture" }) do
            local t = pin[key]
            if t and t.GetAtlas then
                local a = Call(t.GetAtlas, t)
                if a then art[#art + 1] = key .. "=" .. tostring(a) end
            end
        end
        out[#out + 1] = ("(%.3f,%.3f){%s}%s%s"):format(x or -1, y or -1,
            table.concat(fields, ","), title, #art > 0 and (" atlas{" .. table.concat(art, ",") .. "}") or "")
    end)
    return #out > 0 and (template .. ":" .. table.concat(out, " ")) or nil
end

-- [probe] HandyNotes' own on/off state per plugin, as its options page sets it
local function EnabledPlugins()
    local hn = HandyNotesAddon()
    local db = hn and hn.db and hn.db.profile
    if not (db and db.enabledPlugins) then return "no db" end
    local out = {}
    for name in pairs(hn.plugins or {}) do
        out[#out + 1] = name .. "=" .. tostring(db.enabledPlugins[name] ~= false)
    end
    table.sort(out)
    return table.concat(out, " ")
end

-- [probe] the client POIs drawn by us: where, which atlas, shown or not
local function BlizzardPinList(limit)
    local out = {}
    EachPin(TEMPLATE, function(pin)
        if pin.pluginName ~= "Blizzard" then return end
        if #out >= (limit or 12) then return end
        local x, y = Call(pin.GetPosition, pin)
        local atlas = ""
        if pin.texture and pin.texture.GetAtlas then atlas = tostring(Call(pin.texture.GetAtlas, pin.texture)) end
        out[#out + 1] = ("%s@%.3f,%.3f:%s%s"):format(tostring(pin.coord), x or -1, y or -1,
            atlas, (pin.IsShown and not pin:IsShown()) and "(hidden)" or "")
    end)
    return #out > 0 and table.concat(out, " ") or nil
end

-- [probe] size/scale of a template's pins, to compare ours with HandyNotes' and Blizzard's
local function PinSizes(template, limit)
    local out, seen = {}, {}
    EachPin(template, function(pin)
        if #out >= (limit or 12) then return end
        local key = tostring(pin.pluginName or "?") .. "/" .. tostring(pin.uiMapID)
        if seen[key] then return end
        seen[key] = true
        local w = pin.GetWidth and Call(pin.GetWidth, pin) or -1
        local sc = pin.GetScale and Call(pin.GetScale, pin) or -1
        out[#out + 1] = ("%s w=%.1f s=%.2f"):format(key, w or -1, sc or -1)
    end)
    return #out > 0 and (template .. " " .. table.concat(out, " ")) or nil
end

-- [probe] where our HandyNotes_Midnight pins are, and whether they are shown (the city's first)
local function MidnightList(limit)
    local city, rest = {}, {}
    EachPin(TEMPLATE, function(pin)
        if pin.pluginName ~= "HandyNotes_Midnight" then return end
        local x, y = Call(pin.GetPosition, pin)
        local hidden = pin.IsShown and not pin:IsShown()
        local entry = ("%s/%s@%s,%s%s"):format(tostring(pin.coord), tostring(pin.uiMapID),
            x and ("%.4f"):format(x) or "nil", y and ("%.4f"):format(y) or "nil",
            hidden and "(hidden)" or "")
        if pin.uiMapID == 2393 then
            city[#city + 1] = entry
        elseif #rest < (limit or 8) then
            rest[#rest + 1] = entry
        end
    end)
    local out = {}
    for _, e in ipairs(city) do out[#out + 1] = e end
    for _, e in ipairs(rest) do out[#out + 1] = e end
    return #out > 0 and table.concat(out, " ") or nil
end

-- [probe] every 2 s while the map is open: the canvas as it is now (a new refresh restarts it)
local pollGen = 0
local function StartPoll()
    if not ProbeOn() then return end
    pollGen = pollGen + 1
    local gen, left = pollGen, 150
    local function tick()
        if gen ~= pollGen or left <= 0 then return end
        left = left - 1
        local map = _G.WorldMapFrame
        local shown = map and map.GetMapID and Call(map.GetMapID, map)
        local u, v, zoom
        local api = _G.OpenMapAPI
        if api and api.GetView then u, v, zoom = Call(api.GetView) end
        Trace({ tag = "poll", shown = shown, best = Call(C_Map and C_Map.GetBestMapForUnit, "player"),
            canvas = map and map.ScrollContainer and map.ScrollContainer.mapID or nil,
            ours = PinStats(TEMPLATE), handy = PinStats("HandyNotesWorldMapPinTemplate"),
            cityHandy = shown == 2393 and PinList("HandyNotesWorldMapPinTemplate", 2393) or nil,
            cityOurs = shown == 2395 and PinList(TEMPLATE, 2393) or nil,
            midnight = MidnightList(12), stitched = Stitched() and true or nil,
            view = u and ("%.3f,%.3f,%.2f"):format(u, v or 0, zoom or 0) or nil })
        if C_Timer and C_Timer.After then C_Timer.After(2, tick) end
    end
    if C_Timer and C_Timer.After then C_Timer.After(2, tick) end
end

-- Where points of `source` land on the map `host` shows. Built once per (source, host) for a
-- refresh: the old per-point version asked Stitched() (a pcall) and Rect (a string key) for every
-- single node - thousands of pcalls and temporary strings per redraw.
local transforms = {}

local function BuildTransform(source, host)
    if source == host then
        return function(x, y) return x, y end
    end
    -- the source is drawn on host itself (the city on the zone put up in its place): the client's own
    -- rectangle. It is asked for on the parent, the only form it answers for a nested map (OpenMap's
    -- chain reads the same one on the way down, Stitch.lua)
    if ParentOf(source) == host then
        local l, r, t, b = Rect(source, host)
        if l and type(r) == "number" and type(t) == "number" and type(b) == "number" then
            local w, h = r - l, b - t
            return function(x, y)
                local px, py = l + x * w, t + y * h
                if px >= -REACH and px <= 1 + REACH and py >= -REACH and py <= 1 + REACH then
                    return px, py
                end
                return nil
            end
        end
    end
    if Stitched() then
        local wf, mf = OpenMapAPI.WorldFromMap, OpenMapAPI.MapFromWorld
        return function(x, y)
            local u, v = Call(wf, source, x, y)
            if not u then return nil end
            local px, py
            if u and v then px, py = Call(mf, host, u, v) end
            if type(px) == "number" and type(py) == "number"
                and px >= -REACH and px <= 1 + REACH and py >= -REACH and py <= 1 + REACH then
                return px, py
            end
            return nil
        end
    end
    local continent = ContinentOf(host)
    if continent and ContinentOf(source) == continent then
        local sl, sr, st, sb = Rect(source, continent)
        local hl, hr, ht, hb
        if host == continent then hl, hr, ht, hb = 0, 1, 0, 1 else hl, hr, ht, hb = Rect(host, continent) end
        if sl and hl and type(sr) == "number" and type(st) == "number" and type(sb) == "number"
            and type(hr) == "number" and type(ht) == "number" and type(hb) == "number" then
            local sw, sh, hw, hh = sr - sl, sb - st, hr - hl, hb - ht
            return function(x, y)
                local px = (sl + x * sw - hl) / hw
                local py = (st + y * sh - ht) / hh
                if px >= 0 and px <= 1 and py >= 0 and py <= 1 then return px, py end
                return nil
            end
        end
    end
    -- last resort: the client's own conversion
    if CreateVector2D then
        return function(x, y)
            local c, world = Call(C_Map and C_Map.GetWorldPosFromMapPos, source, CreateVector2D(x, y))
            if c and world then
                local _, pos = Call(C_Map and C_Map.GetMapPosFromWorldPos, c, world, host)
                local px, py = pos and Call(pos.GetXY, pos)
                if px and px >= 0 and px <= 1 and py and py >= 0 and py <= 1 then return px, py end
            end
        end
    end
    return function() return nil end
end

local function PlaceTransform(source, host)
    local byHost = transforms[source]
    if not byHost then byHost = {} transforms[source] = byHost end
    local f = byHost[host]
    if not f then
        f = BuildTransform(source, host)
        byHost[host] = f
    end
    return f
end

local function Place(source, x, y, host)
    if type(x) ~= "number" or type(y) ~= "number" or not (source and host) then return nil end
    local px, py = PlaceTransform(source, host)(x, y)
    if px ~= nil then return px, py end
    return nil
end

-- ---------------------------------------------------------------------------------------------
-- The pin: HandyNotes' pin, ours (its own template, because HandyNotes' clean-ups go by the name
-- HandyNotesWorldMapPinTemplate and by plugin name, and must not take these with them). Hover,
-- leave and click go to the plugin's own handlers, as HandyNotes calls them: the pin is their self,
-- its mapFile or uiMapID and its coord the node's.
-- ---------------------------------------------------------------------------------------------

NearbyMapNotesPinMixin = CreateFromMixins(MapCanvasPinMixin)

local function PluginOf(pin)
    local hn = HandyNotesAddon()
    return hn and hn.plugins and hn.plugins[pin.pluginName]
end

local function Tell(pin, name, ...)
    local handler = PluginOf(pin)
    local f = handler and handler[name]
    if type(f) == "function" then pcall(f, pin, ...) end
end

function NearbyMapNotesPinMixin:OnLoad()
    if self.UseFrameLevelType then self:UseFrameLevelType("PIN_FRAME_LEVEL_AREA_POI") end
    if self.SetMovable then self:SetMovable(true) end
    -- Without this a pin grows and shrinks with the map's zoom (HandyNotes' own pins are capped too)
    if self.SetScalingLimits then self:SetScalingLimits(1, 1.0, 1.2) end
end

-- OnAcquired fills a freshly acquired pin. Apply does the work, so a pin that is still on the canvas
-- for the same node is updated in place on the next redraw instead of being released and acquired.
function NearbyMapNotesPinMixin:OnAcquired(pluginName, x, y, iconpath, scale, alpha, coord, uiMapID, mapFile)
    -- a pin coming out of the canvas pool may have been reset by the client: forget the caches
    self.nmnX, self.nmnY, self.nmnSize, self.nmnAlpha, self.nmnIcon, self.nmnShown
        = nil, nil, nil, nil, nil, nil
    self:Apply(pluginName, x, y, iconpath, scale, alpha, coord, uiMapID, mapFile)
end

function NearbyMapNotesPinMixin:Apply(pluginName, x, y, iconpath, scale, alpha, coord, uiMapID, mapFile)
    drawn = drawn + 1
    if probeNotes and pluginName == "HandyNotes_Midnight" then                 -- [probe]
        probeNotes[#probeNotes + 1] = ("%s@%s,%s"):format(tostring(coord),
            tostring(x), tostring(y))
    end
    if self.pluginName ~= pluginName then self.pluginName = pluginName end
    if self.coord ~= coord then self.coord = coord end
    if self.uiMapID ~= uiMapID then self.uiMapID = uiMapID end
    if self.mapFile ~= mapFile then self.mapFile = mapFile end
    -- A node without usable coordinates (a plugin's own data gap, or one it acquires before its map
    -- is known) has nowhere to go: SetPosition takes two numbers. It is kept - HandyNotes goes on
    -- calling into every pin it was handed - and stays hidden. StandMap's `place` tests the same two
    -- types before it moves a point.
    local positioned = type(x) == "number" and type(y) == "number"
    if positioned then
        -- a reused pin usually keeps its point and stays shown: skip the setters when nothing moved
        if self.nmnX ~= x or self.nmnY ~= y then
            self.nmnX, self.nmnY = x, y
            self:SetPosition(x, y)
        end
        -- a pin from the pool may still be hidden (it was for a point off the map when it was last
        -- acquired, or StandMap hid it): shown again only when it is not shown already
        if not self.nmnShown then
            if self.Show then self:Show() end
            self.nmnShown = true
        end
    else
        self:Hide()
        self.nmnShown = false
    end

    -- the scale/alpha come from the refresh (read once there): looking them up here meant a
    -- LibStub + AceAddon lookup per pin, thousands per redraw
    local size = 12 * (iconScaleCache or 1) * (scale or 1)
    if self.nmnSize ~= size then self.nmnSize = size self:SetSize(size, size) end
    local a = math.max(0, math.min(1, (iconAlphaCache or 1) * (alpha or 1)))
    if self.nmnAlpha ~= a then self.nmnAlpha = a self:SetAlpha(a) end

    local t = self.texture
    if not (t and iconpath ~= nil) then return end
    if self.nmnIcon == iconpath then return end
    self.nmnIcon = iconpath
    if type(iconpath) == "string" and iconpath:sub(1, 6) == "atlas:" then
        -- a Blizzard area POI: the client names its icon by atlas, not by texture path
        t:SetTexCoord(0, 1, 0, 1)
        t:SetVertexColor(1, 1, 1, 1)
        -- useAtlasSize=false: the texture follows the pin's 12 * icon_scale size, as HandyNotes' own
        -- pins do; true lets the atlas' own size win and the icon comes out larger than the rest
        if t.SetAtlas then pcall(t.SetAtlas, t, iconpath:sub(7), false) else t:SetTexture(nil) end
        return
    end
    if type(iconpath) == "table" then
        if iconpath.tCoordLeft then
            t:SetTexCoord(iconpath.tCoordLeft, iconpath.tCoordRight, iconpath.tCoordTop, iconpath.tCoordBottom)
        else
            t:SetTexCoord(0, 1, 0, 1)
        end
        if iconpath.r then
            t:SetVertexColor(iconpath.r, iconpath.g, iconpath.b, iconpath.a)
        else
            t:SetVertexColor(1, 1, 1, 1)
        end
        t:SetTexture(iconpath.icon)
    else
        t:SetTexCoord(0, 1, 0, 1)
        t:SetVertexColor(1, 1, 1, 1)
        t:SetTexture(iconpath)
    end
end

-- SetPassThroughButtons is a protected call: doing it in combat is reported as a blocked action
-- (HandyNotes neuters it the same way since 10.1.5). Blizzard's CheckMouseButtonPassthrough runs
-- right after OnAcquired and does the real work anyway.
function NearbyMapNotesPinMixin:SetPassThroughButtons() end

function NearbyMapNotesPinMixin:OnMouseEnter()
    if not PluginOf(self) then
        -- one of the client's own POIs: nothing hands over a tooltip, so show its name here
        if GameTooltip and self.mapFile then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(tostring(self.mapFile))
            GameTooltip:Show()
        end
        return
    end
    Tell(self, "OnEnter", self.mapFile or self.uiMapID, self.coord)
end

function NearbyMapNotesPinMixin:OnMouseLeave()
    if not PluginOf(self) then
        if GameTooltip then GameTooltip:Hide() end
        return
    end
    Tell(self, "OnLeave", self.mapFile or self.uiMapID, self.coord)
end

function NearbyMapNotesPinMixin:OnMouseDown(button)
    Tell(self, "OnClick", button, true, self.mapFile or self.uiMapID, self.coord)
end

function NearbyMapNotesPinMixin:OnMouseUp(button)
    Tell(self, "OnClick", button, false, self.mapFile or self.uiMapID, self.coord)
end

-- ---------------------------------------------------------------------------------------------
-- A pass: HandyNotes' provider refreshing one plugin for the map it was asked for
-- ---------------------------------------------------------------------------------------------

-- The map a pass asks: the zone's mapID, its pins acquired in our template and moved by Region Icons
-- (its stand-in does the moving), nothing removed (a plugin's clean-up would take the shown map's
-- pins and the earlier neighbours' with it).
-- `place`: without Region Icons, this addon places the pins itself: the zone point is moved onto the
-- shown map before the pin is acquired, and a pin off that map is acquired hidden (HandyNotes keeps
-- calling into every pin it was handed, so it can't be dropped here).
-- The map a refresh draws on. When the canvas can list our pins (EnumeratePinsByTemplate), a node
-- that was already drawn keeps its pin and the pin is updated in place; pins whose node is gone are
-- removed when the refresh finishes (RefreshAllData). Only a node never seen on this canvas costs
-- an AcquirePin - a redraw after one plugin changed no longer rebuilds every pin of every zone.
-- The pool is nested by plugin / map / coord, so no key string is built per node per redraw.
local reusePool, reuseGen = nil, 0

local function Sink(real)
    return setmetatable({}, { __index = function(_, k)
        if k == "AcquirePin" then
            return function(_, template, pluginName, x, y, iconpath, scale, alpha, coord, uiMapID, mapFile)
                if reusePool then
                    local byMap = reusePool[pluginName]
                    local slot = byMap and byMap[uiMapID]
                    local pin = slot and slot[coord]
                    if pin and pin.__reuseGen ~= reuseGen then
                        pin.__reuseGen = reuseGen
                        pin:Apply(pluginName, x, y, iconpath, scale, alpha, coord, uiMapID, mapFile)
                        return pin
                    end
                end
                local pin = real:AcquirePin(template, pluginName, x, y, iconpath, scale, alpha, coord, uiMapID, mapFile)
                if pin and reusePool then pin.__reuseGen = reuseGen end
                return pin
            end
        end
        local v = real[k]
        if type(v) == "function" then
            return function(_, ...) return v(real, ...) end
        end
        return v
    end })
end

local function StandMap(real, mapID, place)
    return setmetatable({}, { __index = function(_, k)
        if k == "GetMapID" then return function() return mapID end end
        if k == "AcquirePin" then
            return function(_, _, pluginName, x, y, ...)
                if place and type(x) == "number" and type(y) == "number" then
                    local px, py = place(x, y)
                    if px then return real:AcquirePin(TEMPLATE, pluginName, px, py, ...) end
                    local pin = real:AcquirePin(TEMPLATE, pluginName, x, y, ...)
                    if pin and pin.Hide then pin:Hide() end
                    if pin then pin.nmnShown = false end
                    return pin
                end
                return real:AcquirePin(TEMPLATE, pluginName, x, y, ...)
            end
        end
        if k == "RemovePin" or k == "RemoveAllPinsByTemplate" then return function() end end
        local v = real[k]
        if type(v) == "function" then
            return function(_, ...) return v(real, ...) end
        end
        return v
    end })
end

-- HereBeDragons, HandyNotes' own dependency, for the one translation a node needs: a node that names
-- another map than the one its plugin was asked for is moved into that map's coordinates first.
local function HereBeDragons()
    if type(LibStub) ~= "function" then return nil end
    local ok, hbd = pcall(LibStub, "HereBeDragons-2.0", true)
    return ok and hbd or nil
end

-- HandyNotes' RefreshPlugin is a shared method on its provider, and other addons hook it:
-- HandyNotes_Homestead's hook adds a pixel to every one of its own pins each time it sees a call for
-- "Homestead" (GrowVendorPinSize, "safe only on HNH's own refresh"). Calling it from our passes made
-- its furniture pins grow once per neighbouring zone on every map open. Its body is short and
-- stable (HandyNotes.lua: enabled check, the plugin's node iterator, an optional zone translation,
-- then the pin), so the passes do it themselves and only draw pins.
local function DrawPlugin(view, pluginName, mapID, hbd)
    local hn = HandyNotesAddon()
    local handler = hn and hn.plugins and hn.plugins[pluginName]
    local prof = hn and hn.db and hn.db.profile
    if not handler then return end
    if prof and prof.enabledPlugins and not prof.enabledPlugins[pluginName] then return end
    local get = handler.GetNodes2
    if type(get) ~= "function" then
        -- a plugin still on the legacy GetNodes iterator: only HandyNotes has its mapFile/level
        -- translation, and no plugin that hooks RefreshPlugin uses that iterator
        local p = HandyNotesProvider()
        if p then p.RefreshPlugin(view, pluginName) end
        return
    end
    local map = view.GetMap and view:GetMap()
    if not map then return end
    local iter, state, first = Call(get, handler, mapID, false)
    if type(iter) ~= "function" then return end
    for coord, nodeMap, iconpath, scale, alpha in iter, state, first do
        if type(coord) == "number" then
            local x, y = math.floor(coord / 10000) / 10000, (coord % 10000) / 10000
            if nodeMap and nodeMap ~= mapID and hbd and type(hbd.TranslateZoneCoordinates) == "function" then
                local tx, ty = Call(hbd.TranslateZoneCoordinates, hbd, x, y, nodeMap, mapID)
                if type(tx) == "number" and type(ty) == "number" then x, y = tx, ty end
            end
            if x and y then
                map:AcquirePin(TEMPLATE, pluginName, x, y, iconpath, scale or 1.0, alpha or 1.0,
                    coord, nodeMap or mapID, nil)
            end
        end
    end
end

-- MapNotes' own "hide all icons" switch (the world map button in its corner, middle/right click).
-- It hides MapNotes' layer without telling HandyNotes, so the pins here have to honour it too.
-- MapNotes keeps its settings in a plain AceDB global ("HandyNotes_MapNotesRetailDB", the addon is
-- not an AceAddon); its map button switches profile.activate.HideMapNote on and off
local mapNotesDb
local function MapNotesDb()
    if mapNotesDb ~= nil then return mapNotesDb or nil end
    for key, value in pairs(_G) do
        if type(key) == "string" and key:match("^HandyNotes_MapNotes.*DB$")
            and type(value) == "table" and value.profile then
            mapNotesDb = value
            return value
        end
    end
    mapNotesDb = false
    return nil
end
local function MapNotesProfile()
    local db = MapNotesDb()
    if not db then return nil end
    if type(db.profile) == "table" then return db.profile end
    local profiles = db.profiles
    if type(profiles) ~= "table" then return nil end
    -- the saved table has no "profile": AceDB keeps the active profile's name per character
    local name = type(db.profile) == "string" and db.profile or nil
    if not name and type(db.profileKeys) == "table" then
        local char = UnitName and UnitName("player") and UnitName("player") .. " - " .. GetRealmName()
        name = char and db.profileKeys[char]
    end
    return profiles[name or "Default"] or profiles["Default"]
end
local function MapNotesHidden()
    local p = MapNotesProfile()
    local act = p and p.activate
    return act and act.HideMapNote == true
end

-- Our own switch, for when MapNotes' corner button cannot tell us (it changes state it does not
-- save): /nmn mapnotes toggles the MapNotes pins on the nearby zones.
local function MapNotesOff()
    return NearbyMapNotesDB and NearbyMapNotesDB.mapNotesOff == true
end

-- The client's own pins (area POIs, quests, world quests, vignettes) of the player's map, bridged
-- onto the shown one. On unless switched off: /nmn blizzard.
local function BlizzardOff()
    return NearbyMapNotesDB and NearbyMapNotesDB.blizzardOff == true
end

-- Whether MapNotes draws anything on the map `host`: its map button switches differ by what is on
-- screen -- a zone toggles "showZone<Continent>", a continent "showContinent<Name>", and the city
-- (its "dungeon map" list includes 2393) "activate.DungeonMap". Hiding it on the shown map must hide
-- its pins that are bridged from other maps too (the city's icons on Eversong).
local MN_ZONE_KEYS = {
    [12] = "Kalimdor", [13] = "EasternKingdom", [101] = "Outland", [113] = "Northrend",
    [424] = "Pandaria", [572] = "Draenor", [619] = "BrokenIsles", [905] = "BrokenIsles",
    [875] = "Zandalar", [876] = "KulTiras", [1550] = "Shadowlands", [1978] = "DragonIsles",
    [2274] = "KhazAlgar", [2537] = "QuelThalas",
}
local MN_QUELTHALAS_ZONES = {
    [2395] = true, [2437] = true, [2424] = true, [2405] = true, [2444] = true, [2413] = true,
    [2536] = true, [2576] = true, [2512] = true, [2509] = true, [2599] = true, [2600] = true,
}
local function MapNotesShownFor(host, zone)
    local p = MapNotesProfile()
    if not p then return true end
    local act = p.activate
    if act and act.HideMapNote then return false end
    local info = MapInfo(host)
    if not info then return true end
    if host == 2393 or info.mapType == 4 or info.mapType == 5 then
        -- its "Dungeon Map" group: the city map itself is in it (2393)
        return not (act and act.DungeonMap == false)
    end
    if info.mapType == 3 then
        local name = MN_QUELTHALAS_ZONES[host] and "QuelThalas" or nil
        if not name then
            local cont = ContinentOf(host)
            name = cont and MN_ZONE_KEYS[cont] or nil
        end
        if act and act.ZoneMap == false then return false end
        if name and p["showZone" .. name] == false then return false end
        return true
    end
    if info.mapType == 2 then
        local name = MN_ZONE_KEYS[host]
        if act and act.Continent == false then return false end
        if name and p["showContinent" .. name] == false then return false end
        return true
    end
    if info.mapType == 0 and act and act.CosmosMap == false then return false end
    if info.mapType == 1 and act and act.Azeroth == false then return false end
    return true
end

-- Is the client already showing something at that point of the shown map? (positions are in the
-- shown map's 0..1 space, i.e. after Place)
local OCCUPIED = 0.006

-- points bucketed on a grid of one tolerance cell: Occupied used to scan every visible pin on the
-- canvas for every mark placed (points x pins). A mark only has to look at its 3x3 neighbouring
-- cells, and a point is within tolerance only if its cell is one of them.
local function SeePoint(seen, x, y)
    local grid = seen.grid
    local cx, cy = math.floor(x / OCCUPIED), math.floor(y / OCCUPIED)
    local col = grid[cx]
    if not col then col = {} grid[cx] = col end
    local cell = col[cy]
    if not cell then cell = {} col[cy] = cell end
    cell[#cell + 1] = x
    cell[#cell + 1] = y
end

local function Occupied(seen, px, py)
    local grid = seen and seen.grid
    if not grid then return false end
    local cx, cy = math.floor(px / OCCUPIED), math.floor(py / OCCUPIED)
    for dx = -1, 1 do
        local col = grid[cx + dx]
        if col then
            for dy = -1, 1 do
                local cell = col[cy + dy]
                if cell then
                    for i = 1, #cell, 2 do
                        if math.abs(cell[i] - px) <= OCCUPIED and math.abs(cell[i + 1] - py) <= OCCUPIED then
                            return true
                        end
                    end
                end
            end
        end
    end
    return false
end

-- The client's own area points of interest (portals, vaults, NPCs like a Lorewalker apprentice):
-- Blizzard draws them for the map underneath only, so a city demoted to its zone loses them.
local aoiLog                                                                      -- [probe]
local function DrawAreaPOIs(map, zone, host, seen)
    local api = C_AreaPoiInfo
    if not (api and api.GetAreaPOIForMap and api.GetAreaPOIInfo) then return 0 end
    local ids = Call(api.GetAreaPOIForMap, zone)
    if type(ids) ~= "table" then return 0 end
    local n = 0
    for _, poiID in ipairs(ids) do
        local info = Call(api.GetAreaPOIInfo, zone, poiID)
        local pos = info and info.position
        local x, y
        if pos and type(pos.GetXY) == "function" then x, y = Call(pos.GetXY, pos) end
        if type(x) ~= "number" then x, y = pos and pos.x or (pos and pos[1]), pos and pos.y or (pos and pos[2]) end
        local atlas = info and info.atlasName
        local icon = (type(atlas) == "string" and atlas ~= "") and ("atlas:" .. atlas) or nil
        if not icon and info then
            local fileID = tonumber(info.textureIndex)  -- a POI with a fileID instead of an atlas
            if fileID then icon = fileID end
        end
        local px, py
        if x and y and icon then px, py = Place(zone, x, y, host) end   -- (and: only one value!)
        if px and not Occupied(seen, px, py) then
            -- HandyNotes' own nodes come with a node scale; a Blizzard POI has none. At 2.3 the pin
            -- is 12 * 2.3 ≈ 28 px, the size the client's own AreaPOIPinTemplate uses (measured 25-32
            -- across zooms), a little larger than HandyNotes' 18 px nodes - as the client draws them
            map:AcquirePin(TEMPLATE, "Blizzard", px, py, icon,
                2.3, nil, tostring(poiID), zone, info.name)
            if aoiLog then aoiLog[#aoiLog + 1] = ("%s@%.3f,%.3f:%s/%s"):format(
                tostring(poiID), px, py, tostring(atlas), tostring(info and info.textureIndex)) end -- [probe]
            n = n + 1
        end
    end
    return n
end

-- A vector2 (or a plain { x, y } / { [1], [2] }) as two numbers.
local function XY(pos)
    if type(pos) ~= "table" then return nil end
    local x, y
    if type(pos.GetXY) == "function" then x, y = Call(pos.GetXY, pos) end
    if type(x) ~= "number" then x, y = pos.x or pos[1], pos.y or pos[2] end
    return x, y
end

-- What the canvas already carries, so nothing is drawn twice: the client draws its vignettes for
-- the map underneath itself.
-- The client's own offer pins carry the atlas they draw (QuestOfferPinMixin keeps it in
-- self.questIcon and puts it on QuestOfferPinTemplate.Texture). Learned per quest while that map is
-- shown, a bridged offer wears exactly the same art - no atlas name guessed from a legend table.
local function LearnedOffers()
    local db = _G.NearbyMapNotesDB
    if type(db) ~= "table" then return nil end
    db.offerAtlas = db.offerAtlas or {}
    return db.offerAtlas
end

-- The client's own quest pins carry the ring they draw (POIButton_GetAtlasInfoNormal puts it on
-- NormalTexture). Learned per quest while that map is shown, so a bridged quest wears the same ring
-- the game draws for it - the blue one of an important quest included.
local function LearnedQuests()
    local db = _G.NearbyMapNotesDB
    if type(db) ~= "table" then return nil end
    db.questAtlas = db.questAtlas or {}
    return db.questAtlas
end

local function CanvasSeen(map)
    local seen = { vignette = {}, offer = {}, offerPlaced = {}, grid = {} }
    if map and map.EnumeratePinsByTemplate then
        -- every pin the client (or another addon) already put on this canvas: nothing of ours may be
        -- drawn on top of one. Drawing there duplicated the game's own markers and hid MapNotes'
        -- icons, three times now: the check is by position, so it holds for any pin type.
        local function take(pin)
            -- a pin the client keeps but does not show (MapNotes hides the game's own marker where
            -- it draws its own) is no reason to drop ours: nothing of the game is on screen there
            if pin.IsShown and not pin:IsShown() then return end
            local x, y = Call(pin.GetPosition, pin)
            if type(x) == "number" and type(y) == "number" then SeePoint(seen, x, y) end
        end
        local okAll, iterAll = false, nil
        if map.EnumerateAllPins then okAll, iterAll = pcall(map.EnumerateAllPins, map) end
        if okAll and type(iterAll) == "function" then
            for pin in iterAll do if pin then take(pin) end end
        else
            for _, template in ipairs({ "AreaPOIPinTemplate", "QuestPinTemplate", "QuestOfferPinTemplate",
                "QuestHubPinTemplate", "VignettePinTemplate", "VignettePinPOIButtonTemplate",
                "WorldQuestPinTemplate", "BonusObjectivePinTemplate", "QuestBlobPinTemplate" }) do
                local ok, iter = pcall(map.EnumeratePinsByTemplate, map, template)
                if ok and type(iter) == "function" then
                    for pin in iter do if pin then take(pin) end end
                end
            end
        end
        for _, template in ipairs({ "VignettePinTemplate", "VignettePinPOIButtonTemplate" }) do
            local ok, iter = pcall(map.EnumeratePinsByTemplate, map, template)
            if ok and type(iter) == "function" then
                for pin in iter do
                    if pin and pin.vignetteGUID then seen.vignette[pin.vignetteGUID] = true end
                end
            end
        end
        local learnedQ = LearnedQuests()
        local okQ, iterQ = pcall(map.EnumeratePinsByTemplate, map, "QuestPinTemplate")
        if okQ and type(iterQ) == "function" then
            for pin in iterQ do
                local id = pin and pin.questID
                local ring = pin and pin.NormalTexture and pin.NormalTexture.GetAtlas
                    and pin.NormalTexture:GetAtlas() or nil
                if learnedQ and type(id) == "number" and type(ring) == "string" and ring ~= ""
                    and learnedQ[id] ~= ring then
                    learnedQ[id] = ring
                end
            end
        end
        local learned = LearnedOffers()
        local ok, iter = pcall(map.EnumeratePinsByTemplate, map, "QuestOfferPinTemplate")
        if ok and type(iter) == "function" then
            for pin in iter do
                local id = pin and pin.questID
                local atlas = pin and pin.questIcon
                if type(atlas) ~= "string" and pin and pin.Texture and pin.Texture.GetAtlas then
                    atlas = pin.Texture:GetAtlas()
                end
                if learned and type(id) == "number" and type(atlas) == "string" and atlas ~= ""
                    and learned[id] ~= atlas then
                    learned[id] = atlas
                end
            end
        end
    end
    return seen
end

-- Vignettes: treasures, rares, chests, world events - the client's own map pins, positioned by the
-- same API it uses (C_VignetteInfo.GetVignettePosition), so the atlas and the point are its own.
local function DrawVignettes(map, zone, host, seen)
    local api = C_VignetteInfo
    if not (api and api.GetVignettes and api.GetVignetteInfo and api.GetVignettePosition) then return 0 end
    local guids = Call(api.GetVignettes)
    if type(guids) ~= "table" then return 0 end
    local n = 0
    for _, guid in ipairs(guids) do
        local info = Call(api.GetVignetteInfo, guid)
        local atlas = info and info.atlasName
        if info and info.onWorldMap and not info.mapPin and type(atlas) == "string" and atlas ~= ""
            and not seen.vignette[guid] then
            local x, y = XY(Call(api.GetVignettePosition, guid, zone))
            local px, py
            if x and y then px, py = Place(zone, x, y, host) end
            if px and not Occupied(seen, px, py) then
                map:AcquirePin(TEMPLATE, "Blizzard", px, py, "atlas:" .. atlas,
                    2.3, nil, tostring(guid), zone, info.name)
                if aoiLog then aoiLog[#aoiLog + 1] = ("V%s@%.3f,%.3f"):format(tostring(guid), px, py) end
                n = n + 1
            end
        end
    end
    return n
end

-- The player's own quests on a zone. The client's GetQuestsOnMap answers only for a map it has
-- loaded (the shown one), so the demoted city's quests are not in it; GetNextWaypointForMap answers
-- for any map and is what the client itself asks for a quest, so each quest of the log can be
-- placed on the zone. The ring is the one the client drew for that quest, when it has been seen.
local function QuestRing(questID)
    local learned = LearnedQuests()
    local atlas = learned and learned[questID]
    if type(atlas) == "string" and atlas ~= "" then return "atlas:" .. atlas end
    local E = Enum and Enum.QuestClassification
    local c = Call(C_QuestInfoSystem and C_QuestInfoSystem.GetQuestClassification, questID)
    if E and c == E.Important then return "atlas:UI-QuestPoiImportant-QuestNumber" end
    if E and c == E.Campaign then return "atlas:UI-QuestPoiCampaign-QuestNumber" end
    if E and c == E.Legendary then return "atlas:UI-QuestPoiLegendary-QuestNumber" end
    if E and c == E.Recurring then return "atlas:UI-QuestPoiRecurring-QuestNumber" end
    if E and c == E.Meta then return "atlas:UI-QuestPoiWrapper-QuestNumber" end
    return "atlas:UI-QuestPoi-QuestNumber"
end

local function QuestRank(atlas)
    if atlas:find("Important") then return 6 end
    if atlas:find("Campaign") then return 5 end
    if atlas:find("Legendary") then return 4 end
    if atlas:find("Recurring") then return 3 end
    if atlas:find("Wrapper") then return 2 end
    return 1
end

-- Several quests share one quest giver; the client draws one marker per hub (QuestHubPinMixin) and
-- lists the rest in its tooltip. Drawing every quest put eight rings on the same point, so one pin
-- per point is drawn, the most telling of them (important over campaign over the rest).
-- the quest log is read once per refresh, not once per zone
local questLogCache
local function QuestLogIDs()
    if questLogCache then return questLogCache end
    local api = C_QuestLog
    local out = {}
    if api and api.GetNumQuestLogEntries and api.GetInfo then
        for i = 1, Call(api.GetNumQuestLogEntries) or 0 do
            local info = Call(api.GetInfo, i)
            local questID = info and info.questID
            if type(questID) == "number" then out[#out + 1] = questID end
        end
    end
    questLogCache = out
    return out
end

local function DrawLogQuests(map, zone, host, seen)
    local api = C_QuestLog
    if not (api and api.GetNumQuestLogEntries and api.GetInfo and api.GetNextWaypointForMap) then
        return 0
    end
    local best = {}
    for _, questID in ipairs(QuestLogIDs()) do
        local x, y = Call(api.GetNextWaypointForMap, questID, zone)
        if type(x) == "number" and type(y) == "number" then
            local icon = QuestRing(questID)
            if aoiLog and #aoiLog < 24 then
                -- every quest of the log that lands on this zone, with its classification, so a
                -- point that picked the wrong marker can be explained
                aoiLog[#aoiLog + 1] = ("c%s@%.3f,%.3f:cls%s:%s"):format(tostring(questID), x, y,
                    tostring(Call(C_QuestInfoSystem and C_QuestInfoSystem.GetQuestClassification, questID)),
                    icon)
            end
            local point = ("%s:%.3f,%.3f"):format(tostring(zone), x, y)
            local rank = QuestRank(icon)
            local slot = best[point]
            if not slot or rank > slot.rank then
                best[point] = { rank = rank, id = questID, x = x, y = y, icon = icon,
                    title = Call(api.GetTitleForQuestID, questID) }
            end
        end
    end
    local placed = {}
    for _, pick in pairs(best) do
        local px, py = Place(zone, pick.x, pick.y, host)
        if px then
            local key = ("%.2f,%.2f"):format(px, py)
            local slot = placed[key]
            if not slot or pick.rank > slot.rank then pick.px, pick.py = px, py placed[key] = pick end
        end
    end
    local n = 0
    for key, pick in pairs(placed) do
        local px, py = pick.px, pick.py
        local offered = seen.offerPlaced and seen.offerPlaced[key]
        if not offered and Occupied(seen, px, py) and aoiLog then
            aoiLog[#aoiLog + 1] = ("xQ%s@%.3f,%.3f:occupied"):format(tostring(pick.id), px, py)
        end
        if not offered and not Occupied(seen, px, py) then
            map:AcquirePin(TEMPLATE, "Blizzard", px, py, pick.icon,
                2.3, nil, "Q" .. pick.id, zone, pick.title)
            if aoiLog then aoiLog[#aoiLog + 1] = ("Q%s@%.3f,%.3f:%s"):format(
                tostring(pick.id), px, py, pick.icon) end
            n = n + 1
        end
    end
    return n
end

-- Available quests (the client's QuestOfferDataProvider): the yellow "!" of an ordinary one and the
-- blue "!" of an important one. An offer is not in the quest log, so nothing else lists it; the atlas
-- is the one the client's map legend uses for that classification (MapLegendFrameData.lua).
-- Only the two the client does not already put there: an important one (the blue "!") and an
-- ordinary one (the yellow "!"). The campaign, legendary, meta and daily markers are already drawn
-- by the game (or MapNotes) and a second copy just sits on top of them, so they are left alone.
local function OfferIcon(info)
    -- the atlas the client's own map legend gives an important quest (MapLegendFrameData.lua:
    -- ImportantQuest, TemplateNames QuestPinTemplate/QuestOfferPinTemplate)
    if info.isImportant then return "atlas:UI-QuestPoiImportant-QuestBang" end
    if info.isDaily then return "atlas:UI-QuestPoiRecurring-QuestBang" end     -- the weekly one (blue)
    if info.isCampaign or info.isLegendary or info.isMeta then return nil end
    return "atlas:QuestNormal"
end

-- The client's own filters for an offer it will draw (QuestOfferDataProvider:ShouldAddQuestOffer).
local function OfferShown(info)
    if info.inProgress then return false end
    if info.isHidden then
        local track = C_Minimap and C_Minimap.IsTrackingHiddenQuests
        if not (track and Call(track)) then return false end
    end
    if info.isAccountCompleted then
        local track = C_Minimap and C_Minimap.IsTrackingAccountCompletedQuests
        if not (track and Call(track)) then return false end
    end
    return true
end

-- The map a quest starts on must be the zone itself or one of its child maps (the client asks
-- MapUtil.IsChildMapCached; walking the parents answers the same for a map already known).
local function StartsOn(startMapID, zone)
    if type(startMapID) ~= "number" or startMapID == 0 then return true end
    local id, steps = startMapID, 0
    while id and id ~= 0 and steps < 10 do
        if id == zone then return true end
        local info = MapInfo(id)
        id = info and info.parentMapID
        steps = steps + 1
    end
    return false
end

-- The quest lines of a zone are answered asynchronously after they were asked for (QUESTLINE_UPDATE),
-- so the first look can be empty; asked once per zone, the answer redraws ours.
local askedQuestLines = {}
local function AskQuestLines(zone)
    if askedQuestLines[zone] then return end
    askedQuestLines[zone] = true
    local api = C_QuestLine
    if api and api.RequestQuestLinesForMap then Call(api.RequestQuestLinesForMap, zone) end
end

local function OfferRank(icon)
    if icon:find("Important") then return 20 end
    if icon:find("Campaign") then return 19 end
    if icon:find("Recurring") or icon:find("Legendary") or icon:find("Wrapper") then return 18 end
    return 14
end

local function DrawQuestOffers(map, zone, host, seen)
    local api = C_QuestLine
    if not (api and api.GetAvailableQuestLines) then return 0 end
    AskQuestLines(zone)
    local lists = {}
    local available = Call(api.GetAvailableQuestLines, zone)
    if type(available) == "table" then lists[#lists + 1] = available end
    if api.GetForceVisibleQuests then
        local forced = Call(api.GetForceVisibleQuests, zone)
        if type(forced) == "table" then lists[#lists + 1] = forced end
    end
    -- several quest lines of one quest giver land on the same pixel: one marker there, the most
    -- telling of them, as the client's own hub pin does
    local placed = {}
    for _, list in ipairs(lists) do
        for _, entry in ipairs(list) do
            local info = type(entry) == "table" and entry or nil
            if not info and api.GetQuestLineInfo then
                info = Call(api.GetQuestLineInfo, entry, zone, false)       -- a forced-visible id
            end
            local questID = info and info.questID
            local key = type(questID) == "number" and (tostring(zone) .. ":" .. questID) or nil
            if key and not seen.offer[key] and OfferShown(info)
                and StartsOn(info.startMapID, zone)
                and type(info.x) == "number" and type(info.y) == "number" then
                local learned = LearnedOffers()
                local icon = learned and learned[questID] and ("atlas:" .. learned[questID])
                    or OfferIcon(info)
                local px, py
                if icon then px, py = Place(zone, info.x, info.y, host) end
                if px then
                    seen.offer[key] = true
                    local point = ("%.2f,%.2f"):format(px, py)
                    local rank = OfferRank(icon)
                    local slot = placed[point]
                    if not slot or rank > slot.rank then
                        placed[point] = { rank = rank, id = questID, px = px, py = py, icon = icon,
                            title = info.questName }
                    end
                end
            end
        end
    end
    local n = 0
    for point, pick in pairs(placed) do
        if Occupied(seen, pick.px, pick.py) then
            if aoiLog then aoiLog[#aoiLog + 1] = ("xO%s@%.3f,%.3f:occupied"):format(
                tostring(pick.id), pick.px, pick.py) end
        else
            seen.offerPlaced[point] = true
            map:AcquirePin(TEMPLATE, "Blizzard", pick.px, pick.py, pick.icon,
                2.3, nil, "O" .. pick.id, zone, pick.title)
            if aoiLog then aoiLog[#aoiLog + 1] = ("O%s@%.3f,%.3f:%s"):format(
                tostring(pick.id), pick.px, pick.py, pick.icon) end
            n = n + 1
        end
    end
    return n
end

-- Every Blizzard world map pin of a zone the client would otherwise not draw on the host map.
local function DrawBlizzard(map, zone, host, seen)
    local n = DrawAreaPOIs(map, zone, host, seen)
    n = n + DrawQuestOffers(map, zone, host, seen)
    n = n + DrawLogQuests(map, zone, host, seen)
    n = n + DrawVignettes(map, zone, host, seen)
    return n
end

local function Pass(mapID, realMap, host, place, only)
    local hn = HandyNotesProvider()
    if not hn then return nil end
    local map = StandMap(realMap, mapID, place)
    local view = setmetatable({ GetMap = function() return map end }, { __index = hn })
    local toldPlugin = false
    local before = drawn                                                                 -- [probe]
    local counts, errors = {}, {}                                                       -- [probe]
    probeNotes = ProbeOn() and {} or nil                                                -- [probe]
    local mapNotesHidden = not MapNotesShownFor(host or mapID, mapID) or MapNotesOff()
    local hbd = HereBeDragons()
    local function One(pluginName)
        local got = drawn                                                               -- [probe]
        local ok, err = pcall(DrawPlugin, view, pluginName, mapID, hbd)
        if drawn > got then counts[#counts + 1] = pluginName .. ":" .. (drawn - got) end -- [probe]
        if not ok then
            errors[#errors + 1] = pluginName .. ":" .. tostring(err)                    -- [probe]
            if not toldPlugin then
                -- HandyNotes guards each plugin this way too; a plugin's error isn't ours to raise
                toldPlugin = true
                Print("a HandyNotes plugin errored while drawing a nearby zone (that plugin is skipped): " .. tostring(err))
            end
        end
    end
    if only then
        -- one plugin only (HandyNotes_NotifyUpdate named it): MapNotes' own hide switch still applies
        if not (only == "MapNotes" and mapNotesHidden) then One(only) end
    else
        for pluginName in pairs(HandyNotesAddon().plugins or {}) do
            -- its own map button switched the layer off; HandyNotes does not know about that switch
            if not (pluginName == "MapNotes" and mapNotesHidden) then One(pluginName) end
        end
    end
    local midnight = probeNotes and table.concat(probeNotes, " ") or ""             -- [probe]
    probeNotes = nil                                                                -- [probe]
    return { total = drawn - before, plugins = table.concat(counts, " "),           -- [probe]
        midnight = midnight ~= "" and midnight or nil,                              -- [probe]
        errors = #errors > 0 and table.concat(errors, " | ") or nil }               -- [probe]
end

-- ---------------------------------------------------------------------------------------------
-- The provider
-- ---------------------------------------------------------------------------------------------

local function NewProvider()
    local p = CreateFromMixins(MapCanvasDataProviderMixin)

    -- Ours only: HandyNotes' pins live in another template.
    function p:RemoveAllData()
        local map = self:GetMap()
        if map then map:RemoveAllPinsByTemplate(TEMPLATE) end
    end

    -- Asked for a zone: HandyNotes' plugins of it, acquired on the map it was asked by. Region Icons
    -- runs this once per neighbouring zone on its stand-in map (whose AcquirePin lands the pins on
    -- the shown map, moved; whose RemoveAllData does nothing), so the shown map's own pins and the
    -- earlier neighbours' stay. Without Region Icons the shown-map call does that loop here, and
    -- the pins are moved onto the shown map before they are acquired.
    function p:RefreshAllData()
        stitchedCache = nil              -- the map/view can change between refreshes
        transforms = {}                  -- placement transforms, rebuilt once per refresh
        reusePool = nil                  -- set again once the canvas has been listed
        questLogCache = nil              -- the quest log is read once per refresh
        local prof = HandyNotesProfile()
        iconScaleCache = (prof and prof.icon_scale) or 1
        iconAlphaCache = (prof and prof.icon_alpha) or 1
        if ProbeOn() and not probed then probed = true pcall(ProbeOnce) end     -- [probe]
        HookMapButtons()
        local map = self:GetMap()
        if not map then return end
        local mapID = map:GetMapID()          -- always asked: Region Icons drops a provider that never is
        if not mapID then return end

        local shown = WorldMapFrame and WorldMapFrame.GetMapID and WorldMapFrame:GetMapID()
        if not shown then return end

        if mapID ~= shown then
            -- Only Region Icons asks a provider for another zone. Its pass is not used for our pins:
            -- it moves them with Region Icons' own placement, which drops a city nested in the shown
            -- zone (Zones.Place has no parent-rectangle step) and gives the pins back. The zones are
            -- drawn on the shown map below instead, through ours.
            return
        end

        -- the shown map: HandyNotes draws those pins itself; a new set starts here (passes add to it)
        drawn = 0
        local shownInfo = MapInfo(shown)
        if not HandyNotesProvider() then return end
        if RegionIconsHidesUs() then
            Trace({ tag = "hidden", shown = shown, map = mapID })       -- [probe]
            return                                                      -- its switch for our icons is off
        end

        -- The zones drawn on it: its neighbours, and the player's own map when the map underneath is
        -- not it but one of its ancestors (OpenMap put the zone up in place of the city in view).
        local zones = Neighbours(shown)
        local own = {}
        if shownInfo and shownInfo.mapType == ZONE then
            local listed = {}
            for _, zone in ipairs(zones) do listed[zone] = true end
            for _, zone in ipairs(PlayerMaps(shown)) do
                if not listed[zone] then own[#own + 1] = zone end
            end
        end
        -- the client's own POIs of the player's map (Blizzard: portals, vaults, NPCs): it draws them
        -- only for the map underneath, so they are drawn here like the zones' pins
        local aois, aoiErr = 0, nil                                              -- [probe]
        aoiLog = ProbeOn() and {} or nil                                            -- [probe]
        local blizzard = not BlizzardOff()
        local seen = blizzard and CanvasSeen(map) or nil

        -- what the canvas already holds for our template: reused by node, stale entries removed below
        local pool = nil
        reuseGen = reuseGen + 1
        local gen = reuseGen
        if type(map.EnumeratePinsByTemplate) == "function" then
            local okEnum, iter = pcall(map.EnumeratePinsByTemplate, map, TEMPLATE)
            if okEnum and type(iter) == "function" then
                pool = {}
                for pin in iter do
                    if type(pin) == "table" and pin.pluginName and pin.uiMapID ~= nil and pin.coord ~= nil then
                        local byMap = pool[pin.pluginName]
                        if not byMap then byMap = {} pool[pin.pluginName] = byMap end
                        local slot = byMap[pin.uiMapID]
                        if not slot then slot = {} byMap[pin.uiMapID] = slot end
                        if slot[pin.coord] == nil then slot[pin.coord] = pin end
                    end
                end
            end
        end
        reusePool = pool
        local drawMap = pool and Sink(map) or map
        local function Finish()
            if pool then
                for _, byMap in pairs(pool) do
                    for _, slot in pairs(byMap) do
                        for _, pin in pairs(slot) do
                            if pin.__reuseGen ~= gen then
                                if type(map.RemovePin) == "function" then pcall(map.RemovePin, map, pin)
                                elseif pin.Hide then pin:Hide() end
                            end
                        end
                    end
                end
            end
            reusePool = nil
        end

        for _, zone in ipairs(blizzard and PlayerMaps(shown) or {}) do
            local ok, n = pcall(DrawBlizzard, drawMap, zone, shown, seen)
            if ok then aois = aois + n else aoiErr = tostring(n) end
        end

        local fails, drawnBy = {}, {}                                          -- [probe]
        local function Draw(zone)
            local ok, stats = pcall(Pass, zone, drawMap, shown,
                function(x, y) return Place(zone, x, y, shown) end)
            if not ok then
                fails[#fails + 1] = zone .. ":" .. tostring(stats)
            elseif stats and stats.plugins and stats.plugins ~= "" then
                drawnBy[#drawnBy + 1] = ("%d:%s"):format(zone, stats.plugins)
            end
        end

        -- [probe]
        local function Record(tag, active)
            if not ProbeOn() then return end
            Trace({ tag = tag, shown = shown, map = mapID, active = active and true or false,
                best = Call(C_Map and C_Map.GetBestMapForUnit, "player"),
                zones = ruleText(zones), own = ruleText(own), drawn = drawn, aois = aois, aoiErr = aoiErr,
                plugins = #drawnBy > 0 and table.concat(drawnBy, " | ") or nil,
                enabled = EnabledPlugins(),
                mnAddon = tostring(AddonLoaded("HandyNotes_MapNotes")),
                hide = tostring(MapNotesHidden()),
                mnProfile = tostring(MapNotesProfile() ~= nil) ..
                    " hide=" .. tostring(MapNotesHidden()),
                aoi = aoiLog and table.concat(aoiLog, " ") ~= "" and table.concat(aoiLog, " ") or nil,
                atlases = AtlasInfo(),
                aoiPins = BlizzardPinList(12),
                sizes = table.concat({ PinSizes(TEMPLATE) or "", PinSizes("HandyNotesWorldMapPinTemplate") or "",
                    PinSizes("AreaPOIPinTemplate") or "" }, " | "),
                fails = #fails > 0 and table.concat(fails, " | ") or nil,
                ours = PinStats(TEMPLATE), handy = PinStats("HandyNotesWorldMapPinTemplate"),
                cityHandy = shown == 2393 and PinList("HandyNotesWorldMapPinTemplate", 2393) or nil,
                cityOurs = shown == 2395 and PinList(TEMPLATE, 2393) or nil })
            -- [probe] once Region Icons' passes are done: what the canvas holds, and where the city's
            -- HandyNotes_Midnight pins ended up
            if C_Timer and C_Timer.After then
                local at = shown
                C_Timer.After(0.6, function()
                    Trace({ tag = "after", shown = at, ours = PinStats(TEMPLATE),
                        handy = PinStats("HandyNotesWorldMapPinTemplate"),
                        templates = at == 2393 and TemplateSamples() or nil,
                        pois = at == 2393 and table.concat({
                            PinDetails("AreaPOIPinTemplate", 30) or "",
                            PinDetails("QuestPinTemplate", 10) or "",
                            PinDetails("QuestOfferPinTemplate", 15) or "",
                            PinDetails("QuestHubPinTemplate", 5) or "",
                            PinDetails("VignettePinTemplate", 5) or "",
                        }, " || ") or nil,
                        cityHandy = at == 2393 and PinList("HandyNotesWorldMapPinTemplate", 2393) or nil,
                        cityOurs = at == 2395 and PinList(TEMPLATE, 2393) or nil,
                        midnight = MidnightList(12) })
                end)
            end
            StartPoll()                                                          -- [probe]
        end

        if RegionIconsActive() then
            -- Region Icons runs this provider for each neighbour too, and that pass is ignored above:
            -- every zone is drawn here (its move would drop a city nested in the shown zone)
            for _, zone in ipairs(zones) do Draw(zone) end
            for _, zone in ipairs(own) do Draw(zone) end
            Finish()
            Record("all", true)
            return
        end
        for _, zone in ipairs(zones) do Draw(zone) end
        for _, zone in ipairs(own) do Draw(zone) end
        Finish()
        Record("all", false)
    end

    -- One HandyNotes plugin changed (HandyNotes_NotifyUpdate names it): redraw only that plugin's
    -- pins on the shown map instead of every plugin of every zone. Other plugins' pins are not
    -- touched; this plugin's pins whose node is gone, or that of a plugin now switched off, are
    -- removed.
    function p:RefreshPlugin(pluginName)
        if type(pluginName) ~= "string" or pluginName == "" then return self:RefreshAllData() end
        if not HandyNotesProvider() then return end
        local map = self:GetMap()
        if not map then return end
        local mapID = map:GetMapID()
        local shown = WorldMapFrame and WorldMapFrame.GetMapID and WorldMapFrame:GetMapID()
        if not (mapID and shown and mapID == shown) then return end
        if RegionIconsHidesUs() then return end
        stitchedCache = nil
        transforms = {}
        questLogCache = nil
        local prof = HandyNotesProfile()
        iconScaleCache = (prof and prof.icon_scale) or 1
        iconAlphaCache = (prof and prof.icon_alpha) or 1

        local shownInfo = MapInfo(shown)
        local zones = Neighbours(shown)
        local own = {}
        if shownInfo and shownInfo.mapType == ZONE then
            local listed = {}
            for _, zone in ipairs(zones) do listed[zone] = true end
            for _, zone in ipairs(PlayerMaps(shown)) do
                if not listed[zone] then own[#own + 1] = zone end
            end
        end

        reuseGen = reuseGen + 1
        local gen = reuseGen
        local pool = nil
        if type(map.EnumeratePinsByTemplate) == "function" then
            local okEnum, iter = pcall(map.EnumeratePinsByTemplate, map, TEMPLATE)
            if okEnum and type(iter) == "function" then
                -- only the requested plugin's pins: the rest are not consulted and not removed
                pool = {}
                local byMap = {}
                pool[pluginName] = byMap
                for pin in iter do
                    if type(pin) == "table" and pin.pluginName == pluginName
                        and pin.uiMapID ~= nil and pin.coord ~= nil then
                        local slot = byMap[pin.uiMapID]
                        if not slot then slot = {} byMap[pin.uiMapID] = slot end
                        if slot[pin.coord] == nil then slot[pin.coord] = pin end
                    end
                end
            end
        end
        reusePool = pool
        local drawMap = pool and Sink(map) or map
        local function Draw(zone)
            pcall(Pass, zone, drawMap, shown, function(x, y) return Place(zone, x, y, shown) end, pluginName)
        end
        for _, zone in ipairs(zones) do Draw(zone) end
        for _, zone in ipairs(own) do Draw(zone) end
        if pool then
            local byMap = pool[pluginName]
            if byMap then
                for _, slot in pairs(byMap) do
                    for _, pin in pairs(slot) do
                        if pin.__reuseGen ~= gen then
                            if type(map.RemovePin) == "function" then pcall(map.RemovePin, map, pin)
                            elseif pin.Hide then pin:Hide() end
                        end
                    end
                end
            end
        end
        reusePool = nil
    end

    return p
end

-- Region Icons' own pass on HandyNotes' provider would draw the neighbours a second time, and its
-- clean-up takes the shown map's pins away: it's left off for HandyNotes. One line in Region Icons'
-- saved variables, put back with /regionicons source HandyNotes.
--
-- Addons that draw their map icons themselves instead of acquiring map pins (HomeBound: plain
-- frames on the canvas) can't be moved by that pass: it would draw their neighbouring zones' icons
-- where their own coordinates land on the shown map, so they're left off as well - their provider
-- still draws the shown map by itself.
local SELF_DRAWN = { "HomeBound" }

-- Providers that draw only the shown map's own things (the game's user waypoint), with nothing a nearby
-- zone would add: Region Icons' pass on them has nothing to move, and on 12.1.7 HandyNotes_MapNotes'
-- asks the client for BlizzardWaypointPinTemplate, which it no longer has, so every pass ended in an
-- error. Their pass is switched off once the addon is loaded (the same line /regionicons source writes).
local NOT_PER_ZONE = { "HandyNotes_MapNotes" }

local function MarkNotPerZone()
    local db = _G.RegionIconsDB
    if type(db) ~= "table" then return end
    db.off = db.off or {}
    for _, name in ipairs(NOT_PER_ZONE) do
        if db.off[name] == nil and AddonLoaded(name) then
            db.off[name] = true
            Print(name .. " draws only the shown map's own waypoint, nothing a nearby zone would add: "
                .. "Region Icons' pass on it is left off (RegionIconsDB.off." .. name .. ").")
        end
    end
end

local function TakeOver()
    if takenOver then return end
    local db = _G.RegionIconsDB
    if type(db) ~= "table" then return end
    db.off = db.off or {}
    if db.off.HandyNotes == nil then
        db.off.HandyNotes = true
        Print("HandyNotes' nearby zone icons now come from this addon; Region Icons' own pass on HandyNotes "
            .. "is left off (RegionIconsDB.off.HandyNotes).")
    end
    for _, name in ipairs(SELF_DRAWN) do
        if AddonLoaded(name) and db.off[name] == nil then
            db.off[name] = true
            Print(name .. " draws its map icons itself (no map pins), so Region Icons can't move them onto "
                .. "the shown map: its pass is left off (RegionIconsDB.off." .. name .. ").")
        end
    end
    takenOver = true
end

-- [switches] MapNotes' own hide button and HandyNotes' plugin toggles change without a world map
-- refresh: watch them while the map is open and redraw when one changes
local watchedSwitches
local switchSeen, switchSeenN = {}, 0
-- The boolean switches that change without a world map refresh (MapNotes' button, plugin toggles).
-- Compared as primitives into a reused array each second: no strings, no sort, no allocation.
local function SwitchesChanged()
    local n, changed = 0, false
    local function push(v)
        n = n + 1
        if switchSeen[n] ~= v then switchSeen[n] = v changed = true end
    end
    local hn = HandyNotesAddon()
    local prof = hn and hn.db and hn.db.profile
    local p = MapNotesProfile()
    if p then
        for key, value in pairs(p) do
            if type(value) == "boolean" and (key:find("^show") or key == "activate") then
                push(key) push(value)
            end
        end
        if type(p.activate) == "table" then
            for key, value in pairs(p.activate) do
                if type(value) == "boolean" then push(0) push(key) push(value) end
            end
        end
    end
    if prof and prof.enabledPlugins then
        for name in pairs(hn.plugins or {}) do
            push(name) push(prof.enabledPlugins[name] ~= false)
        end
    end
    if n ~= switchSeenN then changed = true switchSeenN = n end
    return changed
end
-- MapNotes' corner button (Krowi_WorldMapButtons*) writes its switches and never asks HandyNotes to
-- refresh: hook each button's OnClick (added after its own handler) so those clicks redraw ours too
local hookedButtons = {}
HookMapButtons = function()
    for i = 1, 20 do
        local button = _G["Krowi_WorldMapButtons" .. i]
        if button and button.HookScript and not hookedButtons[i] then
            hookedButtons[i] = true
            button:HookScript("OnClick", function(_, mouseButton)
                Trace({ tag = "hook", what = "button" .. i .. ":" .. tostring(mouseButton) })
                RequestRedraw(0)
            end)
        end
    end
end

-- A zone's quest lines are answered asynchronously (QUESTLINE_UPDATE): redraw ours when they land.
local linesHooked
local function WatchQuestLines()
    if linesHooked or not (C_QuestLine and C_QuestLine.GetAvailableQuestLines) then return end
    linesHooked = true
    local frame = CreateFrame("Frame")
    frame:RegisterEvent("QUESTLINE_UPDATE")
    frame:SetScript("OnEvent", function()
        if provider and WorldMapFrame and WorldMapFrame.IsShown and WorldMapFrame:IsShown() then
            RequestRedraw(0)
        end
    end)
end

local function WatchSwitches()
    if watchedSwitches then return end
    watchedSwitches = true
    local function tick()
        if not (WorldMapFrame and WorldMapFrame.IsShown and WorldMapFrame:IsShown()) then
            return                          -- stopped while the map is closed; OnShow starts it again
        end
        if SwitchesChanged() then RequestRedraw(0) end
        C_Timer.After(1, tick)
    end
    local function start()
        if C_Timer and C_Timer.After then C_Timer.After(1, tick) end
    end
    if WorldMapFrame and type(WorldMapFrame.HookScript) == "function" then
        WorldMapFrame:HookScript("OnShow", start)
    end
    if WorldMapFrame and WorldMapFrame.IsShown and WorldMapFrame:IsShown() then
        start()
    end
end

-- Adds the provider to the world map, once it and the client's pin mixins are there (the client's
-- map addon may load after us). Region Icons picks it up either way: at its start, or through its
-- hook of WorldMapFrame:AddDataProvider.
function ns.Install()
    MarkNotPerZone()
    if added then
        TakeOver()
        return true
    end
    if not MapCanvasDataProviderMixin or not MapCanvasPinMixin then return false end
    if not (WorldMapFrame and type(WorldMapFrame.AddDataProvider) == "function") then return false end
    if not HandyNotesProvider() then return false end
    TakeOver()
    provider = provider or NewProvider()
    WorldMapFrame:AddDataProvider(provider)
    added = true
    WatchSwitches()
    WatchQuestLines()
    -- HandyNotes refreshes only its own provider when a plugin is switched on or off; the pins on
    -- the nearby zones are ours, so they must be redrawn then too (a switched-off plugin's icons
    -- must go with the rest, not stay until the map is reopened)
    local hn = HandyNotesAddon()
    if hn and not handyHooked then
        handyHooked = true
        local function redraw(what, pluginName)
            Trace({ tag = "hook", what = what })                              -- [probe]
            -- ours only: a full WorldMapFrame refresh re-runs every provider, and some of them leak
            -- pins (a furniture-seller icon that grows with every toggle). UpdateWorldMapPlugin is
            -- not hooked: its only caller is UpdatePluginMap, which is. UpdatePluginMap names the
            -- plugin that changed, so only that plugin's pins are redrawn.
            RequestRedraw(0.05, what == "UpdatePluginMap" and pluginName or nil)
        end
        if type(hooksecurefunc) == "function" then
            if type(hn.UpdateWorldMap) == "function" then
                hooksecurefunc(hn, "UpdateWorldMap", function() redraw("UpdateWorldMap") end)
            end
            if type(hn.UpdatePluginMap) == "function" then
                hooksecurefunc(hn, "UpdatePluginMap", function(_, _, pluginName)
                    redraw("UpdatePluginMap", pluginName)
                end)
            end
        end
    end
    HookMapButtons()
    return true
end

local function Retry(tries)
    if ns.Install() then return end
    if tries > 0 then C_Timer.After(0.5, function() Retry(tries - 1) end) end
end

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("ADDON_LOADED")
f:SetScript("OnEvent", function()
    -- HandyNotes registers its provider (and plugins theirs) as addons load; the map may follow later
    C_Timer.After(0, function() Retry(20) end)
end)

SLASH_NEARBYMAPNOTES1 = "/nearbymapnotes"
SLASH_NEARBYMAPNOTES2 = "/nmn"
SlashCmdList["NEARBYMAPNOTES"] = function(msg)
    msg = (msg or ""):lower()
    if msg:match("blizzard") then
        NearbyMapNotesDB.blizzardOff = not (NearbyMapNotesDB and NearbyMapNotesDB.blizzardOff)
        if provider then provider:RefreshAllData() end
        Print("Blizzard pins on nearby zones: " .. (NearbyMapNotesDB.blizzardOff and "off" or "on"))
        return
    end
    if msg:match("mapnotes") then
        NearbyMapNotesDB.mapNotesOff = not (NearbyMapNotesDB and NearbyMapNotesDB.mapNotesOff)
        if provider then provider:RefreshAllData() end
        Print("MapNotes pins on nearby zones: " .. (NearbyMapNotesDB.mapNotesOff and "off" or "on"))
        return
    end
    if msg:match("probe") then
        NearbyMapNotesDB.probeOn = not ProbeOn()
        Print("probe (trace / aoi / pois in NearbyMapNotesDB): " .. (ProbeOn() and "on" or "off"))
        if ProbeOn() and provider then provider:RefreshAllData() end
        return
    end
    if msg:match("redraw") then
        if WorldMapFrame and WorldMapFrame.RefreshAllData then WorldMapFrame:RefreshAllData() end
        Print("redrawn.")
        return
    end
    local hn = HandyNotesAddon()
    local plugins = 0
    for _ in pairs((hn and hn.plugins) or {}) do plugins = plugins + 1 end
    Print(("HandyNotes: %s, %d plugins, provider: %s, %s, %d icons for nearby zones last time.")
        :format(hn and "loaded" or "missing", plugins, added and "added" or "not added yet",
            "zones drawn here", drawn))
end

-- for the tests
function ns._Drawn() return drawn end
function ns._Provider() return provider end
function ns._Pass(mapID, realMap, host, place) return Pass(mapID, realMap, host, place) end
function ns._Neighbours(host) return Neighbours(host) end
function ns._Place(source, x, y, host) return Place(source, x, y, host) end
function ns._RegionIconsActive() return RegionIconsActive() end
function ns._RequestRedraw(delay, pluginName) return RequestRedraw(delay, pluginName) end
