-- ---------------------------------------------------------------------------------------------
-- 1. no Region Icons: the shown map call draws the neighbours itself
-- ---------------------------------------------------------------------------------------------

provider.map = worldMap
provider:RefreshAllData()
assert(#pinned == 6, "two neighbours, three nodes each: got " .. #pinned)
assert(refreshPluginCalls == 0, "a pass draws the nodes itself, never through the shared method")
local fromZone = {}
for _, pin in ipairs(pinned) do fromZone[pin.uiMapID] = (fromZone[pin.uiMapID] or 0) + 1 end
assert(fromZone[37] == 3 and fromZone[36] == 3, "pins from both neighbours")

-- 37 overlaps 84 (0.30..0.60 against 0.40..0.46): (0.5,0.5) -> ((0.45-0.40)/0.06) = 0.8333
-- (0,0) -> edge of 37, (0.30-0.40)/0.06 = -1.667: off the shown map, hidden
-- (0.9,0.9) -> 0.54 -> (0.54-0.40)/0.06 = 2.33: past 0-1, hidden without the stitched map
local byKey = {}
for _, pin in ipairs(pinned) do byKey[pin.uiMapID .. ":" .. tostring(pin.coord)] = pin end

-- 37 overlaps 84 (0.30..0.60 against 0.40..0.46): (0.5,0.5) -> ((0.45-0.40)/0.06) = 0.8333
local inside = byKey["37:50005000"]
assert(inside and near(inside.x, 0.8333, 1e-3) and near(inside.y, 0.8333, 1e-3) and inside:IsShown(),
    ("37's middle placed at %s/%s shown=%s"):format(tostring(inside and inside.x),
        tostring(inside and inside.y), tostring(inside and inside:IsShown())))
-- 36 touches 84 along its right edge: its (0,0) corner is exactly 84's (1,0)
local corner = byKey["36:0"]
assert(corner and near(corner.x, 1) and near(corner.y, 0) and corner:IsShown(),
    ("36's corner placed at %s/%s"):format(tostring(corner and corner.x), tostring(corner and corner.y)))
-- off the shown map: acquired hidden, so HandyNotes' own calls into them still work
assert(byKey["37:0"] and not byKey["37:0"]:IsShown(), "a node off the shown map is acquired hidden")
assert(byKey["37:90009000"] and not byKey["37:90009000"]:IsShown(), "past 0-1 without the stitched map: hidden")
assert(byKey["36:50005000"] and not byKey["36:50005000"]:IsShown(), "a far corner of the touching zone: hidden")
assert(#pinned == 6, "the corner nodes still got pins (HandyNotes keeps calling into them)")

-- the shown map itself is never drawn: HandyNotes does that
pinned = {}
provider:RefreshAllData()
local drewSelf = false
for _, pin in ipairs(pinned) do if pin.uiMapID == 84 then drewSelf = true end end
assert(not drewSelf, "the shown map's own icons stay HandyNotes'")

-- a dungeon (no continent): nothing, and no error
worldMap.mapID = 999
pinned = {}
provider:RefreshAllData()
assert(#pinned == 0, "a dungeon has no neighbours")

-- a continent: every zone on it (its own map carries nothing of theirs)
worldMap.mapID = 13
pinned = {}
provider:RefreshAllData()
assert(#pinned == 15, "a continent draws its zones' pins: got " .. #pinned)

-- ---------------------------------------------------------------------------------------------
-- 2. Region Icons running: it runs the provider per neighbour, and moves the pins itself
-- ---------------------------------------------------------------------------------------------

worldMap.mapID = 84
pinned = {}
loadedAddons.RegionIcons = true
_G.RegionIconsDB = { enabled = true, off = { HomeBound = true } }
assert(ns._RegionIconsActive(), "Region Icons detected")
ns.Install()                                   -- re-runs TakeOver with Region Icons present
assert(_G.RegionIconsDB.off.HandyNotes == true, "HandyNotes' own pass turned off for Region Icons")

provider:RefreshAllData()
assert(#pinned == 6, "with Region Icons the shown-map call draws the neighbours itself: got " .. #pinned)

-- Region Icons' stand-in: GetMapID answers the neighbour, AcquirePin lands on the real map.
-- Its pass draws nothing of ours: Region Icons' own move drops a city nested in the shown zone.
local standIn = {
    GetMapID = function() return 37 end,
    AcquirePin = function(_, _, ...) return worldMap:AcquirePin("NearbyMapNotesPinTemplate", ...) end,
    RemoveAllPinsByTemplate = function() end,
}
provider.map = standIn
provider:RefreshAllData()
assert(#pinned == 6, "Region Icons' pass adds nothing: got " .. #pinned)
provider.map = worldMap

-- ---------------------------------------------------------------------------------------------
-- 3. placement on OpenMap's stitched map: past the shown map's 0-1 is kept
-- ---------------------------------------------------------------------------------------------

ns2 = {}
_G.OpenMapAPI = {
    IsStitched = function() return true end,
    WorldFromMap = function(_, x, y) return x, y end,
    MapFromWorld = function(_, u, v) return u * 4, v * 4 end,   -- 4x: what 0-1 is on the stitched canvas
}
assert(loadfile("NearbyMapNotes/Core.lua"))("NearbyMapNotes", ns2)
assert(ns2._RegionIconsActive(), "Region Icons present in this client too")
_G.RegionIconsDB = nil
loadedAddons.RegionIcons = nil
assert(not ns2._RegionIconsActive(), "Region Icons gone: own passes")
local px, py = ns2._Place(37, 0.5, 0.5, 84)
assert(near(px, 2.0) and near(py, 2.0), ("stitched placement got %s/%s"):format(tostring(px), tostring(py)))
assert(ns2._Place(37, 0.9, 0.9, 84) == nil, "past the reach is dropped")
local ex, ey = ns2._Place(37, 0.0, 0.0, 84)
assert(near(ex, 0) and near(ey, 0), "the far edge of the canvas is kept")
assert(ns2._Place(37, 0.5, 0.5, 37) == 0.5, "a point of the shown map itself stays put")

-- neighbourhood rule
local n = ns2._Neighbours(84)
table.sort(n)
assert(#n == 2 and n[1] == 36 and n[2] == 37, "neighbours of 84: 36 and 37, got " .. #n)
assert(#ns2._Neighbours(999) == 0, "a dungeon has no neighbours")
