-- Mock-host test for PinDump.lua:  luajit tools/PinDump/tests/mock_test.lua
-- Not loaded by the game: PinDump.toc lists PinDump.lua only.

local function scriptError(msg) error(msg, 2) end

local SlashCmdList = {}
-- fixed, not os.time: the snapshot's timestamp is written into the committed sample file, and a run
-- should rewrite that file byte for byte instead of dirtying the working tree every time
_G.time = function() return 1796525818 end

-- ---------------------------------------------------------------------------------------------
-- WoW API stubs
-- ---------------------------------------------------------------------------------------------

local function Vector(x, y)
    return { x = x, y = y, GetXY = function(self) return self.x, self.y end }
end

local function Frame(name)
    local f = { scripts = {}, name = name, shown = true, events = {} }
    function f:RegisterEvent(e) self.events[e] = true end
    function f:SetScript(k, fn) self.scripts[k] = fn end
    function f:GetScript(k) return self.scripts[k] end
    function f:GetName() return self.name end
    function f:IsShown() return self.shown end
    return f
end

local function Region(centerX, centerY)
    local r = { x = 0, y = 0, size = { 12, 12 }, scale = 1, effScale = 1, points = {} }
    function r:GetPosition() return self.x, self.y, nil end
    function r:GetSize() return self.size[1], self.size[2] end
    function r:SetPosition(x, y) self.x, self.y = x, y end
    function r:SetSize(w, h) self.size = { w, h } end
    function r:GetScale() return self.scale end
    function r:GetEffectiveScale() return self.effScale end
    function r:GetCenter() return centerX, centerY end
    function r:GetPoint(i)
        local p = self.points[i or 1]
        if not p then return nil end
        return unpack(p)
    end
    function r:SetPoint(point, relTo, relPoint, dx, dy)
        self.points = { { point, relTo, relPoint, dx, dy } }
    end
    function r:IsShown() return true end
    r.texture = {
        GetSize = function() return 12, 12 end,
        GetTexture = function() return "Interface\\Icons\\INV_Misc_QuestionMark" end,
    }
    return r
end

local canvas = { width = 1000, height = 800, left = 0, top = 0, effScale = 1 }
function canvas:GetWidth() return self.width end
function canvas:GetHeight() return self.height end
function canvas:GetLeft() return self.left end
function canvas:GetTop() return self.top end
function canvas:GetEffectiveScale() return self.effScale end

-- One pin drawn by HandyNotes for the shown map, one drawn by RegionIcons_HandyNotes for a neighbour.
local hnPin = Region(604, -352)
hnPin.x, hnPin.y = 0.604, 0.44
hnPin.size = { 24, 24 }
hnPin.scale = 1.2
hnPin.points = { { "CENTER", canvas, "TOPLEFT", 503.33, -293.33 } }
hnPin.pluginName, hnPin.coord, hnPin.uiMapID, hnPin.mapFile = "HandyNotes_MapNotes", 60404400, 84, nil

local ourPin = Region(500, -400)
ourPin.x, ourPin.y = 0.5, 0.5
ourPin.size = { 12, 12 }
ourPin.scale = 1
ourPin.points = { { "CENTER", canvas, "TOPLEFT", 500, -400 } }
ourPin.pluginName, ourPin.coord, ourPin.uiMapID, ourPin.mapFile = "HandyNotes_MapNotes", 51196779, 37, nil

local map = Frame("WorldMapFrame")
map.pinPools = {
    HandyNotesWorldMapPinTemplate = true,
    RegionIconsHandyNotesPinTemplate = true,
    SomeOtherTemplate = true,
    ErrorTemplate = true,          -- an iterator that never ends: the scan cap must stop it
}
-- as in Blizzard's pools: active objects are a set keyed by the object, enumerated with next()
local byTemplate = {
    HandyNotesWorldMapPinTemplate = { [hnPin] = true },
    RegionIconsHandyNotesPinTemplate = { [ourPin] = true },
    SomeOtherTemplate = { [Region(10, 10)] = true },
}
local endlessPin = Region(0, 0)
function map:GetMapID() return 84 end
function map:GetCanvas() return canvas end
function map:GetCanvasScale() return 0.5 end
function map:GetCanvasZoomPercent() return 1 end
function map:GetGlobalPinScale() return 1 end
function map:GetNormalizedCursorPosition() return 0.62, 0.45 end
function map:EnumeratePinsByTemplate(template)
    if template == "ErrorTemplate" then
        return function() return endlessPin end, nil, nil
    end
    return next, byTemplate[template] or {}, nil      -- generic-for triple, like the real API
end
_G.WorldMapFrame = map

local mapInfos = {
    [84] = { name = "暴风城", mapType = 3, parentMapID = 37 },
    [37] = { name = "艾尔文森林", mapType = 3, parentMapID = 13 },
    [13] = { name = "东部王国", mapType = 2, parentMapID = 0 },
    [36] = { name = "西部荒野", mapType = 3, parentMapID = 13 },
}

C_Map = {
    GetMapInfo = function(id) return mapInfos[id] end,
    GetMapRectOnMap = function(id, onMap)
        if onMap ~= 13 then return nil end
        if id == 84 then return 0.40, 0.46, 0.40, 0.46 end
        if id == 37 then return 0.30, 0.60, 0.30, 0.60 end
        return nil
    end,
    GetMapWorldSize = function() return 2000, 1600 end,
    GetWorldPosFromMapPos = function(id, v)
        local x, y = v:GetXY()
        return 13, Vector(x * 1000, y * 800)   -- one affine grid for every map: round trip is identity
    end,
    GetMapPosFromWorldPos = function(continent, world, id)
        local n, w = world:GetXY()
        return id, Vector(n / 1000, w / 800)
    end,
}

C_Map.HasUserWaypoint = function() return true end
C_Map.GetUserWaypoint = function() return { uiMapID = 84, position = Vector(0.733, 0.169) } end
C_Map.GetUserWaypointPositionForMap = function() return Vector(0.733, 0.169) end

OpenMapAPI = {
    version = 6,
    IsStitched = function() return true end,
    GetView = function() return 0.5, 0.5, 1 end,
    WorldFromMap = function(_, x, y) return x, y end,
    MapFromWorld = function(_, u, v) return u, v end,
}

Enum = { UIMapType = { Continent = 2, Zone = 3 } }
CreateVector2D = Vector
_G.SlashCmdList = SlashCmdList
local frames = 0
_G.CreateFrame = function(kind, name)
    frames = frames + 1
    local f = Frame(name)
    _G.__lastFrame = f
    return f
end
_G.hooksecurefunc = function(tbl, key, fn)
    local orig = tbl[key]
    tbl[key] = function(...)
        local a, b, c, d = orig(...)
        fn(...)
        return a, b, c, d
    end
end
_G.HandyNotesWorldMapPinMixin = { OnAcquired = function(pin, plugin, x, y) pin.x, pin.y = x, y end }
_G.RegionIconsHandyNotesPinMixin = { OnAcquired = function(pin, plugin, x, y) pin.x, pin.y = x, y end }
_G.LibStub = function()
    return {
        GetAddon = function()
            return {
                db = { profile = { icon_scale = 1.5, icon_alpha = 0.9 } },
                plugins = { a = true, b = true },
                WorldMapDataProvider = {},
            }
        end,
    }
end
_G.RegionIconsDB = { enabled = true, pins = true, worldmap = true, off = { HandyNotes = true, HomeBound = true } }
_G.PinDumpDB = nil

-- ---------------------------------------------------------------------------------------------
-- Load the addon, fire its load event (installs the OnAcquired hooks)
-- ---------------------------------------------------------------------------------------------

assert(loadfile("tools/PinDump/PinDump.lua"))("PinDump", {})
local startup = _G.__lastFrame
assert(startup and startup:GetScript("OnEvent"), "addon did not register an event handler")
startup:GetScript("OnEvent")()
assert(PinDumpDB and PinDumpDB.entries, "PinDumpDB initialised")

-- the hooked mixin now records the source-zone coordinate of every acquisition
_G.HandyNotesWorldMapPinMixin.OnAcquired(hnPin, "HandyNotes_MapNotes", 0.604, 0.44)
_G.RegionIconsHandyNotesPinMixin.OnAcquired(ourPin, "HandyNotes_MapNotes", 0.5119, 0.6779)
ourPin:SetPosition(0.5, 0.5)   -- what RegionIcons' Move does next: the translated spot

-- ---------------------------------------------------------------------------------------------
-- Exercises
-- ---------------------------------------------------------------------------------------------

local function run(msg)
    local ok, err = pcall(SlashCmdList["PINDUMP"], msg)
    if not ok then scriptError("slash '" .. tostring(msg) .. "' failed: " .. tostring(err)) end
end

run("")
run("zoom")
run("here")
run("info")

local entries = PinDumpDB and PinDumpDB.entries or {}
assert(#entries == 3, "expected 3 entries, got " .. #entries)

local full = entries[1]
assert(full.tag == "full", "tag")
assert(full.shown == 84 and full.continent == 13, "shown map/continent")
assert(full.hn and full.hn.icon_scale == 1.5, "HandyNotes profile")
assert(full.ri and full.ri.off.HandyNotes == true, "RegionIcons off table")
assert(full.canvas.dispW == 1000 and full.canvas.dispH == 800, "canvas display size")
assert(#full.pins == 2, "two key pins, got " .. #full.pins)
assert(full.rects["84"] and full.rects["37"], "rects recorded")
assert(full.waypoint and full.waypoint.x == 0.733 and full.waypoint.map == 84, "waypoint read")
assert(full.openmap and full.openmap.stitched == true and full.openmap.api == 6, "OpenMap state")
local roundTrip = full.openmap.points.centre.openmap.back
assert(roundTrip.dx == 0 and roundTrip.dy == 0, "OpenMap map->world->map round trip")
assert(full.counts["SomeOtherTemplate"] == 1, "other templates counted")
assert(full.counts["ErrorTemplate"] == 5000, "endless iterator capped, got " .. tostring(full.counts["ErrorTemplate"]))

local hn, ours
for _, p in ipairs(full.pins) do
    if p.owner == "HandyNotes" then hn = p end
    if p.owner == "RegionIcons_HandyNotes" then ours = p end
end
assert(hn and ours, "both pins recorded")

assert(hn.node.x == 0.604 and hn.node.y == 0.44, ("node %s/%s"):format(hn.node.x, hn.node.y))
assert(hn.size[1] == 24 and hn.scale == 1.2, "size/scale")
assert(hn.texture and hn.texture.tex, "texture")
assert(hn.center and hn.center.x == 604 and hn.center.y == -352,
    ("pin center %s/%s"):format(tostring(hn.center and hn.center.x), tostring(hn.center and hn.center.y)))
assert(hn.src and hn.src.x == 0.604, "source coordinate captured")
assert(hn.off and math.abs(hn.off.px) < 1e-6 and math.abs(hn.off.py) < 1e-6, "identity client conversion")

assert(ours.node.x == 0.5119 and ours.node.y == 0.6779, "neighbour node coords")
assert(ours.expect and math.abs(ours.expect.x - 0.5119) < 1e-4 and math.abs(ours.expect.y - 0.6779) < 1e-4,
    ("client conversion of the neighbour node %s/%s"):format(tostring(ours.expect and ours.expect.x), tostring(ours.expect and ours.expect.y)))
assert(ours.off and math.abs(ours.off.px + 11.9) < 0.1 and math.abs(ours.off.py + 142.32) < 0.1,
    ("neighbour placement delta %s/%s"):format(tostring(ours.off and ours.off.px), tostring(ours.off and ours.off.py)))

local here = entries[3]
assert(here.tag == "here" and here.cursor.x == 0.62, "here entry")
assert(#here.nearest == 2, "here nearest pins")
assert(here.nearest[1].coord == 60404400, "nearest pin is the HandyNotes one at the cursor")
assert(here.nearest[1].cursorOff and here.nearest[1].cursorOff.of == "节点坐标", "cursor delta kind")
assert(math.abs(here.nearest[1].cursorOff.dx - 0.016) < 1e-4, "cursor delta dx")

local last = entries[3]
assert(last.tag == "here", "tag")


-- ---------------------------------------------------------------------------------------------
-- Serialise the recorded entries the way the client writes SavedVariables, so the analyzer can be
-- tested without a game client.
-- ---------------------------------------------------------------------------------------------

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
    local parts = {}
    for _, k in ipairs(array) do parts[#parts + 1] = sub .. ser(v[k], sub) end
    for _, k in ipairs(keys) do parts[#parts + 1] = sub .. "[" .. ser(k, sub) .. "] = " .. ser(v[k], sub) end
    if #parts == 0 then return "{}" end
    return "{\n" .. table.concat(parts, ",\n") .. "\n" .. ind .. "}"
end

local out = assert(io.open("tools/PinDump/tests/sample-PinDumpDB.lua", "w"))
out:write("PinDumpDB = " .. ser(PinDumpDB) .. "\n")
out:close()

-- clearing
run("clear")
assert(#PinDumpDB.entries == 0, "clear")
run("info")

print(("PinDump mock test OK: %d entries before clear, %d pins in the full snapshot, %d frames created")
    :format(#entries, #full.pins, frames))
