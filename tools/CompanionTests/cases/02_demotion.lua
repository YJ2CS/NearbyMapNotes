-- ---------------------------------------------------------------------------------------------
-- 4. OpenMap's demotion (#728): the player's city under the zone that was put up instead
-- ---------------------------------------------------------------------------------------------

_G.OpenMapAPI = nil                     -- Blizzard's rectangles: the parent's is the one asked
loadedAddons.RegionIcons = nil
_G.RegionIconsDB = nil
provider.map = worldMap                 -- (left as Region Icons' stand-in by the test above)
worldMap.mapID = 37
bestMap = 88                            -- standing in the city nested in the shown zone
pinned = {}
provider:RefreshAllData()

local city = 0
local mid
for _, pin in ipairs(pinned) do
    if pin.uiMapID == 88 then
        city = city + 1
        if pin.coord == 50005000 then mid = pin end
    end
end
assert(#pinned == 14, "two neighbours, the city and its Blizzard pins: got " .. #pinned)
assert(city == 8, "the city's own pins and its Blizzard pins are drawn too: got " .. city)
assert(mid and near(mid.x, 0.3) and near(mid.y, 0.3) and mid:IsShown(),
    ("the city's middle placed at %s/%s on the zone"):format(tostring(mid and mid.x), tostring(mid and mid.y)))

-- the client's own POI of the city, at its place on the zone (an `and` chain would drop the second
-- return value of Place: check both numbers)
local poi
for _, pin in ipairs(pinned) do if pin.pluginName == "Blizzard" then poi = pin end end
assert(poi and near(poi.x, 0.3) and near(poi.y, 0.3),
    ("the area POI placed at %s/%s"):format(tostring(poi and poi.x), tostring(poi and poi.y)))

-- the rectangle rule alone never reaches it (its rectangle is only answered on its parent)
local reached = false
for _, z in ipairs(ns2._Neighbours(37)) do if z == 88 then reached = true end end
assert(not reached, "the neighbour rule alone misses the nested city")

-- the map underneath the player: nothing extra, HandyNotes draws it
worldMap.mapID = 88
pinned = {}
provider:RefreshAllData()
assert(#pinned == 0, "shown = the player's map: nothing extra")

-- a best map that is not under the shown one: nothing extra either
worldMap.mapID = 37
bestMap = 85
pinned = {}
provider:RefreshAllData()
assert(#pinned == 6, "the player elsewhere: only the shown map's neighbours, got " .. #pinned)

-- ---------------------------------------------------------------------------------------------
-- 5. the same with Region Icons running: the zones are drawn here, its passes add nothing
-- ---------------------------------------------------------------------------------------------

loadedAddons.RegionIcons = true
_G.RegionIconsDB = { enabled = true, off = {} }
bestMap = 88
pinned = {}
provider:RefreshAllData()
assert(#pinned == 14, "neighbours, the demoted city and its Blizzard pins drawn here: got " .. #pinned)
local city = 0
for _, pin in ipairs(pinned) do if pin.uiMapID == 88 then city = city + 1 end end
assert(city == 8, "the city's pins and its Blizzard pins are among them: got " .. city)

-- ---------------------------------------------------------------------------------------------
-- 6. Region Icons' own switches: off leaves the passes to this addon, its "other addons" off hides it
-- ---------------------------------------------------------------------------------------------

_G.RegionIconsDB = { enabled = false, off = {} }
assert(not ns._RegionIconsActive(), "Region Icons switched off: own passes")
pinned = {}
provider:RefreshAllData()
assert(#pinned == 14, "off: the neighbours, the city and its Blizzard pins drawn here, got " .. #pinned)

_G.RegionIconsDB = { enabled = true, worldmap = false, off = {} }
assert(not ns._RegionIconsActive(), "its world map switched off: own passes")
pinned = {}
provider:RefreshAllData()
assert(#pinned == 14, "world map off: drawn here too, got " .. #pinned)

_G.RegionIconsDB = { enabled = true, addons = false, off = {} }
pinned = {}
provider:RefreshAllData()
assert(#pinned == 0, "other addons' icons off: nothing of ours, got " .. #pinned)

_G.RegionIconsDB = { enabled = true, off = { NearbyMapNotes = true } }
pinned = {}
provider:RefreshAllData()
assert(#pinned == 0, "this addon turned off in Region Icons: nothing, got " .. #pinned)

-- ---------------------------------------------------------------------------------------------
-- 7. a continent shown: every zone on it is drawn (its own map carries nothing of theirs)
-- ---------------------------------------------------------------------------------------------

loadedAddons.RegionIcons = nil
_G.RegionIconsDB = nil
worldMap.mapID = 13
bestMap = nil
pinned = {}
provider:RefreshAllData()
assert(#pinned == 15, "the continent's five zones drawn: got " .. #pinned)
bestMap = nil

-- ---------------------------------------------------------------------------------------------
-- 4. a node whose coordinates are missing: acquired, never positioned, hidden
-- ---------------------------------------------------------------------------------------------

local noCoords = worldMap:AcquirePin("NearbyMapNotesPinTemplate", "MapNotes", nil, nil, "icon", 1, 1, nil, 84, nil)
assert(noCoords, "a node without coordinates still gets its pin")
assert(noCoords.x == nil and noCoords.y == nil, "a node without coordinates is never positioned")
assert(not noCoords:IsShown(), "a node without coordinates is hidden")
