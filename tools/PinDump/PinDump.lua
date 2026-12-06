local ADDON, ns = ...

-- PinDump: read-only diagnostics for "HandyNotes / RegionIcons_HandyNotes icons look offset from
-- their real coordinates".
--
-- One snapshot of the open world map, into PinDumpDB.entries:
--   * the shown map, its type/parent chain, the continent, canvas size/scale/zoom;
--   * C_Map.GetMapRectOnMap / GetMapWorldSize of the shown map and of every map a recorded pin
--     belongs to - exactly what RegionIcons' Zones.Place computes with;
--   * every pin of HandyNotes' world map template and of RegionIcons_HandyNotes' template: its
--     node's map and coord, where it is drawn (position, size, scale, center, anchor, texture),
--     and where the client itself says that node is on the shown map
--     (GetWorldPosFromMapPos -> GetMapPosFromWorldPos), with the difference between the two;
--   * the position right after the pin's OnAcquired, before RegionIcons moves it (the
--     source-zone coordinate it was acquired with);
--   * HandyNotes' icon_scale/icon_alpha and RegionIcons' switches.
--
-- Nothing here changes the map: no SetMapID, no pin, no frame of Blizzard's or another addon's.
-- Only plain values go into the saved variables (no frames, no userdata).
--
--   /pindump         full snapshot
--   /pindump zoom    the same, tagged: run it again after zooming the map in/out
--   /pindump here    the map coordinate under the mouse and the nearest icons; hover an icon's
--                    visible centre first, the printed difference is the offset you see
--   /pindump info    one-line summary of the last snapshot
--   /pindump clear   forget everything

local PREFIX = "|cff55d6bePinDump|r"
local MAX_PINS = 400
local MAX_ENTRIES = 40
local KEY_TEMPLATES = {
    HandyNotesWorldMapPinTemplate = "HandyNotes",
    RegionIconsHandyNotesPinTemplate = "RegionIcons_HandyNotes",   -- the addon's name up to 0.2.0
    NearbyNotesPinTemplate = "NearbyNotes",                        -- 0.3.0 preview builds
    NearbyMapNotesPinTemplate = "NearbyMapNotes",                  -- 0.3.0 on
}

local src = setmetatable({}, { __mode = "k" })      -- pin -> { x, y, plugin } right after OnAcquired
local hooked = {}

local function Print(msg) print(PREFIX .. " " .. tostring(msg)) end

local function R(v, digits)
    if type(v) ~= "number" then return nil end
    local m = 10 ^ (digits or 5)
    return math.floor(v * m + 0.5) / m
end

local function Val(v)
    if v == nil then return nil end
    if issecretvalue and issecretvalue(v) then return nil end
    local t = type(v)
    if t == "number" or t == "string" or t == "boolean" then return v end
end

local function Call(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, a, b, c, d, e = pcall(fn, ...)
    if ok then return a, b, c, d, e end
end

local function Info(id)
    if not id then return nil end
    local info = Call(C_Map.GetMapInfo, id)
    if not info then return { id = id } end
    return { id = id, name = Val(info.name), mapType = Val(info.mapType), parent = Val(info.parentMapID) }
end

local function Ancestors(mapID)
    local out, id, guard = {}, mapID, 0
    while id and id ~= 0 and guard < 12 do
        local info = Call(C_Map.GetMapInfo, id)
        if not info then break end
        out[#out + 1] = { id = id, name = Val(info.name), mapType = Val(info.mapType) }
        id = info.parentMapID
        guard = guard + 1
    end
    return out
end

local function ContinentOf(mapID)
    local continentType = (Enum and Enum.UIMapType and Enum.UIMapType.Continent) or 2
    local id, guard = mapID, 0
    while id and id ~= 0 and guard < 12 do
        local info = Call(C_Map.GetMapInfo, id)
        if not info then return nil end
        if info.mapType == continentType then return id end
        id = info.parentMapID
        guard = guard + 1
    end
end

local function Rect(mapID, onMap)
    if not (mapID and onMap) then return nil end
    local a, b, c, d = Call(C_Map.GetMapRectOnMap, mapID, onMap)
    if type(a) == "number" and type(d) == "number" then
        return { minX = R(a), maxX = R(b), minY = R(c), maxY = R(d) }
    end
end

local function WorldSize(mapID)
    local w, h = Call(C_Map.GetMapWorldSize, mapID)
    if type(w) == "number" then return { w = R(w, 1), h = R(h, 1) } end
end

-- A node key (51196779 as a number, or "51.20, 67.79") as two 0-1 fractions.
local function NodeXY(coord)
    if type(coord) == "number" then
        return R(math.floor(coord / 10000) / 10000), R((coord % 10000) / 10000)
    elseif type(coord) == "string" then
        local ax, ay = coord:match("^%s*([%d%.]+)%s*[,; ]%s*([%d%.]+)%s*$")
        local x, y = tonumber(ax or ""), tonumber(ay or "")
        if x and y then
            if x > 1 or y > 1 then x, y = x / 100, y / 100 end
            return R(x), R(y)
        end
    end
end

-- Where the client itself puts a node of nodeMap on shownMap, as 0-1.
local function ClientPos(nodeMap, x, y, shownMap)
    if not (nodeMap and shownMap and x and y and CreateVector2D) then return end
    local continent, world = Call(C_Map.GetWorldPosFromMapPos, nodeMap, CreateVector2D(x, y))
    if not (continent and world) then return end
    local wx, wy = Call(world.GetXY, world)
    local _, pos = Call(C_Map.GetMapPosFromWorldPos, continent, world, shownMap)
    if not pos then return end
    local px, py = Call(pos.GetXY, pos)
    if type(px) ~= "number" or type(py) ~= "number" then return end
    return R(px), R(py), R(wx, 1), R(wy, 1), continent
end

local function CanvasInfo(map)
    local canvas = Call(map.GetCanvas, map)
    if not canvas then return {} end
    local c = {
        w = R(Call(canvas.GetWidth, canvas), 2),
        h = R(Call(canvas.GetHeight, canvas), 2),
        left = R(Call(canvas.GetLeft, canvas), 2),
        top = R(Call(canvas.GetTop, canvas), 2),
        effScale = R(Call(canvas.GetEffectiveScale, canvas), 5),
        canvasScale = R(Call(map.GetCanvasScale, map), 5),
        zoom = R(Call(map.GetCanvasZoomPercent, map), 5),
        globalPinScale = R(Call(map.GetGlobalPinScale, map), 5),
    }
    if c.w and c.effScale then c.dispW = R(c.w * c.effScale, 2) end
    if c.h and c.effScale then c.dispH = R(c.h * c.effScale, 2) end
    return c
end

-- OpenMap's own map-to-world conversions, against the client's: on the stitched map OpenMap hides
-- Blizzard's waypoint pin and draws its own at ToWorld(mapID, x, y) on its stitched canvas, a
-- different chain from the zone 0-1 positions Blizzard's (and HandyNotes') pins use. A point that
-- does not survive map -> world -> map unchanged, or whose world point differs from
-- GetWorldPosFromMapPos, is where a waypoint pin drifts.
local function PointCheck(mapID, x, y)
    local out = { x = R(x), y = R(y) }
    local c, world = Call(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(x, y))
    if c and world then
        local n, w = Call(world.GetXY, world)
        out.continent, out.n, out.w = c, R(n, 1), R(w, 1)
    end
    if type(OpenMapAPI) == "table" then
        local u, v = Call(OpenMapAPI.WorldFromMap, mapID, x, y)
        if u then
            local bx, by = Call(OpenMapAPI.MapFromWorld, mapID, u, v)
            out.openmap = { u = R(u, 6), v = R(v, 6),
                back = { x = R(bx, 6), y = R(by, 6),
                    dx = R(bx and (bx - x) or nil, 6), dy = R(by and (by - y) or nil, 6) } }
        end
    end
    return out
end

local function WaypointState(shown)
    local out = { has = Call(C_Map.HasUserWaypoint) and true or false }
    local w = Call(C_Map.GetUserWaypoint)
    if type(w) == "table" and type(w.position) == "table" then
        local x, y = Call(w.position.GetXY, w.position)
        out.map, out.x, out.y = Val(w.uiMapID), R(x), R(y)
    end
    local pos = Call(C_Map.GetUserWaypointPositionForMap, shown)
    if pos then
        local px, py = Call(pos.GetXY, pos)
        out.onShown = { x = R(px), y = R(py) }
    end
    if out.map and out.x then out.point = PointCheck(out.map, out.x, out.y) end
    return out
end

local function OpenMapState(shown)
    local loaded = false
    if C_AddOns and C_AddOns.IsAddOnLoaded then
        local ok, v = pcall(C_AddOns.IsAddOnLoaded, "OpenMap")
        loaded = ok and v or false
    elseif type(IsAddOnLoaded) == "function" then
        local ok, v = pcall(IsAddOnLoaded, "OpenMap")
        loaded = ok and v or false
    end
    local out = { loaded = loaded, api = type(OpenMapAPI) == "table" and Val(OpenMapAPI.version) }
    if type(OpenMapAPI) ~= "table" then return out end
    out.stitched = Call(OpenMapAPI.IsStitched) and true or false
    local u, v, zoom = Call(OpenMapAPI.GetView)
    if u then out.view = { u = R(u, 6), v = R(v, 6), zoom = R(zoom, 4) } end
    -- the same point by both chains: the client's world/map math and OpenMap's
    out.points = {
        centre = PointCheck(shown, 0.5, 0.5),
        corner = PointCheck(shown, 0.25, 0.25),
        corner2 = PointCheck(shown, 0.75, 0.75),
    }
    return out
end

local function RegionIconsState()
    local db = _G.RegionIconsDB
    if type(db) ~= "table" then return { loaded = false } end
    local flags = {}
    for _, k in ipairs({ "enabled", "pins", "worldmap", "continent", "addons", "blizzard", "openmap" }) do
        local ok, v = pcall(function() return db[k] end)
        if ok and Val(v) ~= nil then flags[k] = v end
    end
    local off = {}
    if type(db.off) == "table" then
        for k, v in pairs(db.off) do local val = Val(v) if val ~= nil then off[tostring(k)] = val end end
    end
    return { loaded = true, flags = flags, off = off }
end

local function HandyNotesState()
    local AceAddon = _G.LibStub and LibStub("AceAddon-3.0", true)
    local hn = AceAddon and AceAddon:GetAddon("HandyNotes", true)
    if not hn then return { loaded = false } end
    local st = { loaded = true }
    local profile = hn.db and hn.db.profile
    if profile then
        st.icon_scale = R(profile.icon_scale, 4)
        st.icon_alpha = R(profile.icon_alpha, 4)
    end
    local n = 0
    if type(hn.plugins) == "table" then for _ in pairs(hn.plugins) do n = n + 1 end end
    st.plugins = n
    st.provider = hn.WorldMapDataProvider ~= nil
    return st
end

local function PinEntry(pin, template, shown, canvas)
    local e = { template = template, owner = KEY_TEMPLATES[template] }
    e.shown = Call(pin.IsShown, pin) and true or false
    e.plugin = Val(pin.pluginName)
    e.coord = Val(pin.coord)
    e.uiMapID = Val(pin.uiMapID)
    e.mapFile = Val(pin.mapFile)

    local x, y, inset = Call(pin.GetPosition, pin)
    if type(x) == "number" then e.x, e.y, e.inset = R(x), R(y), inset end

    local s = src[pin]
    if s then e.src = { x = R(s.x), y = R(s.y), plugin = Val(s.plugin) } end

    local w, h = Call(pin.GetSize, pin)
    e.size = { R(w, 2), R(h, 2) }
    e.scale = R(Call(pin.GetScale, pin), 5)
    e.effScale = R(Call(pin.GetEffectiveScale, pin), 5)

    local point, relTo, relPoint, ox, oy = Call(pin.GetPoint, pin, 1)
    if point then
        e.point = { point = Val(point), relPoint = Val(relPoint), x = R(ox, 2), y = R(oy, 2),
            rel = Val(relTo and Call(relTo.GetName, relTo)) }
    end

    -- GetCenter is in the same (pin-local) space as the SetPoint offsets, not the canvas's
    -- GetLeft/GetTop space, so it cannot be turned into a normalized position directly: record it
    -- raw, the normalized position is e.x/e.y above.
    local cx, cy = Call(pin.GetCenter, pin)
    if type(cx) == "number" then e.center = { x = R(cx, 2), y = R(cy, 2) } end

    local l, b, rw, rh = Call(pin.GetRect, pin)
    if type(l) == "number" then e.rect = { l = R(l, 2), b = R(b, 2), w = R(rw, 2), h = R(rh, 2) } end

    local t = pin.texture
    if t then
        local tw, th = Call(t.GetSize, t)
        e.texture = { tex = Val(Call(t.GetTexture, t)), w = R(tw, 2), h = R(th, 2) }
    end

    if e.uiMapID and e.coord then
        local nx, ny = NodeXY(e.coord)
        if nx then
            e.node = { x = nx, y = ny }
            local ex, ey, wx, wy, continent = ClientPos(e.uiMapID, nx, ny, shown)
            if ex then
                e.expect = { x = ex, y = ey }
                e.world = { continent = continent, n = wx, w = wy }
                if type(x) == "number" then
                    e.off = { dx = R(x - ex), dy = R(y - ey),
                        px = canvas.dispW and R((x - ex) * canvas.dispW, 2) or nil,
                        py = canvas.dispH and R((y - ey) * canvas.dispH, 2) or nil }
                end
            end
        end
    end
    return e
end

local function Remember(entry)
    PinDumpDB = PinDumpDB or { entries = {} }
    PinDumpDB.entries = PinDumpDB.entries or {}
    PinDumpDB.entries[#PinDumpDB.entries + 1] = entry
    while #PinDumpDB.entries > MAX_ENTRIES do table.remove(PinDumpDB.entries, 1) end
    return #PinDumpDB.entries
end

-- WorldMapFrame:EnumeratePinsByTemplate returns a generic-for triple (next, table, nil) from the
-- pool, not a single closure: iterate it as a triple, and cap the count so a broken iterator can
-- never hang the client again.
local MAX_SCAN = 5000

local function EachPin(map, template, fn)
    local ok, iter, state, control = pcall(map.EnumeratePinsByTemplate, map, template)
    if not ok or type(iter) ~= "function" then return 0 end
    local n = 0
    for pin in iter, state, control do
        n = n + 1
        if fn then fn(pin, template, n) end
        if n >= MAX_SCAN then break end
    end
    return n
end

local function EveryKeyPin(map, fn)
    local pools = map.pinPools
    if type(pools) ~= "table" then return 0, 0 end
    local total, kept = 0, 0
    for template in pairs(pools) do
        local n = EachPin(map, template, function(pin)
            if KEY_TEMPLATES[template] then
                kept = kept + 1
                fn(pin, template)
            end
        end)
        total = total + n
    end
    return total, kept
end

local function Snapshot(tag)
    local map = _G.WorldMapFrame
    if not (map and type(map.GetMapID) == "function") then
        Print("世界地图没有打开。")
        return
    end
    local shown = Call(map.GetMapID, map)
    if not shown then
        Print("拿不到当前地图 ID。")
        return
    end

    local canvas = CanvasInfo(map)
    local entry = {
        t = time(), tag = tag or "full", shown = shown,
        shownInfo = Info(shown), ancestors = Ancestors(shown), continent = ContinentOf(shown),
        canvas = canvas, hn = HandyNotesState(), ri = RegionIconsState(),
        openmap = OpenMapState(shown), waypoint = WaypointState(shown),
        pins = {}, counts = {}, rects = {},
    }
    local cx, cy = Call(map.GetNormalizedCursorPosition, map)
    if type(cx) == "number" then entry.cursor = { x = R(cx), y = R(cy) } end

    local pools = map.pinPools
    if type(pools) == "table" then
        for template in pairs(pools) do
            local n = EachPin(map, template)
            if n > 0 then entry.counts[tostring(template)] = n end
        end
    end

    entry.pins = {}
    local recorded = 0
    local total, keyPins = EveryKeyPin(map, function(pin, template)
        if recorded >= MAX_PINS then return end
        local ok, e = pcall(PinEntry, pin, template, shown, canvas)
        if ok and type(e) == "table" then
            recorded = recorded + 1
            entry.pins[#entry.pins + 1] = e
        end
    end)
    entry.totalPins = total

    -- everything Zones.Place computes with: the shown map and every map a pin came from
    local rects = {}
    entry.rects = {}
    if entry.continent then
        rects[shown] = Rect(shown, entry.continent)
        for _, p in ipairs(entry.pins) do
            local id = p.uiMapID
            if id and rects[id] == nil then rects[id] = Rect(id, entry.continent) end
        end
    end
    for id, r in pairs(rects) do
        local n = tonumber(id)
        entry.rects[tostring(id)] = { info = Info(n), rect = r, worldSize = n and WorldSize(n) or nil }
    end

    local index = Remember(entry)
    Print(("已记录 #%d：地图 %s#%s，本插件 pin %d 个（记录 %d 个），画布 %sx%s，scale %.3f，zoom %.3f"
        ):format(index, tostring(entry.shownInfo and entry.shownInfo.name), tostring(shown),
        keyPins, #entry.pins, tostring(canvas.w), tostring(canvas.h),
        canvas.canvasScale or -1, canvas.zoom or -1))

    local worst, worstP = 0, nil
    for _, p in ipairs(entry.pins) do
        if p.off and p.off.px and p.off.py then
            local d = math.sqrt(p.off.px * p.off.px + p.off.py * p.off.py)
            if d > worst then worst, worstP = d, p end
        end
    end
    if worstP then
        Print(("坐标偏差最大 %.1f px：%s %s coord %s，pin %.4f/%.4f，客户端换算 %.4f/%.4f"
            ):format(worst, tostring(worstP.owner or worstP.template), tostring(worstP.plugin),
            tostring(worstP.coord), worstP.x or -1, worstP.y or -1, worstP.expect.x, worstP.expect.y))
    end
    Print("SavedVariables: PinDumpDB（/reload 或下线后写入）。")
end

local function Here()
    local map = _G.WorldMapFrame
    if not (map and type(map.GetMapID) == "function") then
        Print("世界地图没有打开。")
        return
    end
    local shown = Call(map.GetMapID, map)
    local cx, cy = Call(map.GetNormalizedCursorPosition, map)
    if not (shown and type(cx) == "number") then
        Print("鼠标不在地图上。")
        return
    end

    local canvas = CanvasInfo(map)
    local best = {}
    local pools = map.pinPools
    if type(pools) == "table" then
        for template in pairs(pools) do
            EachPin(map, template, function(pin)
                local x, y = Call(pin.GetPosition, pin)
                if type(x) == "number" and Call(pin.IsShown, pin) then
                    local d = math.sqrt((x - cx) ^ 2 + (y - cy) ^ 2)
                    if d <= 0.05 or KEY_TEMPLATES[template] then
                        best[#best + 1] = { d = d, pin = pin, template = template,
                            over = Call(MouseIsOver, pin) and true or false,
                            art = Call(pin.IsMouseOver, pin) and true or false }
                    end
                end
            end)
        end
    end
    table.sort(best, function(a, b) return a.d < b.d end)

    local entry = { t = time(), tag = "here", shown = shown, shownInfo = Info(shown),
        canvas = canvas, cursor = { x = R(cx), y = R(cy) }, nearest = {},
        hn = HandyNotesState(), ri = RegionIconsState() }
    for i = 1, math.min(#best, 6) do
        local e = PinEntry(best[i].pin, best[i].template, shown, canvas)
        e.distance = R(best[i].d)
        e.underMouse = best[i].over
        e.artUnderMouse = best[i].art
        local target, where
        if e.uiMapID == shown and e.node then
            target, where = e.node, "节点坐标"
        elseif e.expect then
            target, where = e.expect, "客户端换算"
        end
        if target then
            e.cursorOff = { of = where, dx = R(cx - target.x), dy = R(cy - target.y),
                px = canvas.dispW and R((cx - target.x) * canvas.dispW, 2) or nil,
                py = canvas.dispH and R((cy - target.y) * canvas.dispH, 2) or nil }
        end
        entry.nearest[#entry.nearest + 1] = e
    end

    Remember(entry)
    Print(("鼠标 %.2f/%.2f（地图 %s#%s）"):format(cx * 100, cy * 100,
        tostring(entry.shownInfo and entry.shownInfo.name), tostring(shown)))
    for i, e in ipairs(entry.nearest) do
        local line = ("%d) %s %s coord %s：pin %.2f/%.2f"):format(i, tostring(e.owner or e.template),
            tostring(e.plugin), tostring(e.coord), (e.x or 0) * 100, (e.y or 0) * 100)
        if e.cursorOff then
            line = line .. ("，鼠标差 %s %.2f/%.2f（%.0f/%.0f px）"):format(e.cursorOff.of,
                e.cursorOff.dx * 100, e.cursorOff.dy * 100, e.cursorOff.px or 0, e.cursorOff.py or 0)
        end
        Print(line)
    end
end

local function Summary()
    local entries = PinDumpDB and PinDumpDB.entries
    if not entries or #entries == 0 then
        Print("还没有记录，先 /pindump。")
        return
    end
    local e = entries[#entries]
    Print(("最近一条 #%d %s：%s#%s，记录 %d 个 pin，HandyNotes icon_scale=%s"
        ):format(#entries, tostring(e.tag), tostring(e.shownInfo and e.shownInfo.name), tostring(e.shown),
        #(e.pins or {}) + #(e.nearest or {}), tostring(e.hn and e.hn.icon_scale)))
end

local function Hook(mixinName)
    if hooked[mixinName] then return end
    local mixin = _G[mixinName]
    if type(mixin) ~= "table" or type(mixin.OnAcquired) ~= "function" then return end
    hooked[mixinName] = true
    hooksecurefunc(mixin, "OnAcquired", function(pin, plugin, x, y)
        if type(x) == "number" and type(y) == "number" then
            src[pin] = { x = x, y = y, plugin = plugin }
        end
    end)
end

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("ADDON_LOADED")
f:SetScript("OnEvent", function()
    PinDumpDB = PinDumpDB or { entries = {} }
    Hook("HandyNotesWorldMapPinMixin")
    Hook("RegionIconsHandyNotesPinMixin")
end)

SLASH_PINDUMP1 = "/pindump"
SLASH_PINDUMP2 = "/pdump"
SlashCmdList["PINDUMP"] = function(msg)
    msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if msg == "" then Snapshot("full")
    elseif msg == "zoom" then Snapshot("zoom")
    elseif msg == "here" then Here()
    elseif msg == "info" then Summary()
    elseif msg == "clear" then PinDumpDB = { entries = {} }; Print("已清空。")
    else Print("用法：/pindump | /pindump zoom | /pindump here | /pindump info | /pindump clear") end
end
