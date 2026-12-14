-- Mock-host test for NearbyMapNotes/Core.lua:  luajit tools/CompanionTests/mock_test.lua
-- Not loaded by the game.

local function fail(msg) error(msg, 2) end
local function near(a, b, eps) return type(a) == "number" and math.abs(a - b) <= (eps or 1e-6) end

-- ---------------------------------------------------------------------------------------------
-- Client stubs (only what Core.lua touches)
-- ---------------------------------------------------------------------------------------------

local function Vector(x, y) return { x = x, y = y, GetXY = function(self) return self.x, self.y end } end
_G.CreateVector2D = Vector
_G.Enum = { UIMapType = { Continent = 2, Zone = 3 },
    QuestClassification = { Normal = 0, Important = 7, Campaign = 5, Legendary = 6, Meta = 3,
        Recurring = 2, BonusObjective = 8, Threat = 9 } }

_G.MapCanvasPinMixin = {}
function MapCanvasPinMixin:SetPosition(x, y)
    -- the client's own contract: a point is two numbers, anything else is an error
    if type(x) ~= "number" or type(y) ~= "number" then
        error(("SetPosition expects two numbers, got %s and %s"):format(tostring(x), tostring(y)), 2)
    end
    self.x, self.y = x, y
end
function MapCanvasPinMixin:SetSize(w, h) self.w, self.h = w, h end
function MapCanvasPinMixin:SetAlpha(a) self.alpha = a end
function MapCanvasPinMixin:Hide() self.shown = false end
function MapCanvasPinMixin:Show() self.shown = true end
function MapCanvasPinMixin:IsShown() return self.shown ~= false end
function MapCanvasPinMixin:SetScalingLimits(...) self.scalingLimits = { ... } end
function MapCanvasPinMixin:UseFrameLevelType(kind) self.frameLevelType = kind end
function MapCanvasPinMixin:SetMovable(v) self.movable = v end
_G.MapCanvasDataProviderMixin = {}
function MapCanvasDataProviderMixin:GetMap() return self.map end

_G.CreateFromMixins = function(mixin)
    local o = {}
    for k, v in pairs(mixin or {}) do o[k] = v end
    return o
end

local function Frame(name)
    local f = { name = name, scripts = {}, shown = true }
    function f:RegisterEvent() end
    function f:SetScript(k, fn) self.scripts[k] = fn end
    function f:GetScript(k) return self.scripts[k] end
    function f:GetName() return self.name end
    function f:IsShown() return self.shown ~= false end
    return f
end

_G.C_Timer = { After = function() end }
_G.CreateFrame = function(kind, name)
    local f = Frame(name)
    _G.__lastFrame = f
    return f
end
SlashCmdList = {}
_G.SlashCmdList = SlashCmdList

-- the world map: canvas pins by template, the way Blizzard's pools hold them
local pinned = {}
local function NewPin(pluginName, x, y, icon, scale, alpha, coord, uiMapID, mapFile)
    local pin = CreateFromMixins(_G.NearbyMapNotesPinMixin)
    local texture = { SetTexCoord = function() end, SetVertexColor = function() end,
        SetTexture = function(self, tex) self.tex = tex end }
    function texture:SetAtlas(name) self.atlas = name end
    pin.texture = texture
    -- the glyph layer a quest POI carries inside its ring
    pin.bang = { SetSize = function(self, w, h) self.w, self.h = w, h end,
        SetAtlas = function(self, name) self.atlas = name end,
        Show = function(self) self.shown = true end,
        Hide = function(self) self.shown = false end }
    if pin.OnLoad then pin:OnLoad() end
    pin:OnAcquired(pluginName, x, y, icon, scale, alpha, coord, uiMapID, mapFile)
    pinned[#pinned + 1] = pin
    return pin
end

local worldMap = Frame("WorldMapFrame")
worldMap.mapID = 84
function worldMap:GetMapID() return self.mapID end
function worldMap:AddDataProvider(p) self.provider = p end
function worldMap:AcquirePin(template, ...)
    if template ~= "NearbyMapNotesPinTemplate" then fail("unexpected template " .. tostring(template)) end
    return NewPin(...)
end
function worldMap:EnumeratePinsByTemplate(template)
    local list = self.pinTemplates and self.pinTemplates[template] or {}
    local i = 0
    return function() i = i + 1; return list[i] end
end
function worldMap:RemoveAllPinsByTemplate(template)
    if template ~= "NearbyMapNotesPinTemplate" then fail("unexpected template " .. tostring(template)) end
    for i = #pinned, 1, -1 do pinned[i] = nil end
end
_G.WorldMapFrame = worldMap

-- 84 Stormwind (city, on 13), 37 Elwynn, 36 Westfall touch it; 85 Redridge does not.
-- 88 a city nested in 37 (the Silvermoon/Eversong case): its rectangle is only known on its parent
local maps = {
    [84] = { name = "Stormwind", mapType = 3, parentMapID = 13 },
    [37] = { name = "Elwynn Forest", mapType = 3, parentMapID = 13 },
    [36] = { name = "Westfall", mapType = 3, parentMapID = 13 },
    [85] = { name = "Redridge", mapType = 3, parentMapID = 13 },
    [88] = { name = "Nested City", mapType = 3, parentMapID = 37 },
    [13] = { name = "Eastern Kingdoms", mapType = 2, parentMapID = 0 },
    [999] = { name = "Dungeon", mapType = 4, parentMapID = 0 },
}
local rects = {
    [84] = { 0.40, 0.46, 0.40, 0.46 },
    [37] = { 0.30, 0.60, 0.30, 0.60 },     -- overlaps 84
    [36] = { 0.46, 0.60, 0.40, 0.46 },     -- touches 84 along its right edge
    [85] = { 0.80, 0.90, 0.80, 0.90 },     -- nowhere near it
}
-- (a nested map's rectangle, as the client answers it: on its parent only)
local nestedRects = { [88] = { 0.20, 0.40, 0.20, 0.40 } }
local zoneList = { { mapID = 84, mapType = 3 }, { mapID = 37, mapType = 3 },
                   { mapID = 36, mapType = 3 }, { mapID = 85, mapType = 3 },
                   { mapID = 88, mapType = 3 } }

local bestMap                       -- C_Map.GetBestMapForUnit: nil unless a scenario sets it

-- the client's own area POIs of a map (Blizzard draws them for the shown map only)
C_AreaPoiInfo = {
    GetAreaPOIForMap = function(id) return id == 88 and { 501 } or {} end,
    GetQuestHubsForMap = function(id) return id == 88 and { 601 } or {} end,
    GetAreaPOIInfo = function(_, id)
        if id == 601 then
            return { atlasName = "QuestHubBang", name = "Quest Hub",
                position = { GetXY = function() return 0.4, 0.4 end } }
        end
        if id ~= 501 then return nil end
        return { atlasName = "LorewalkingTest", name = "Lorewalker Apprentice",
            position = { GetXY = function() return 0.5, 0.5 end } }
    end,
}

-- the client's own quest / task / vignette data of a map
C_QuestLog = {
    GetQuestsOnMap = function(id)
        if id ~= 88 then return {} end
        return { { questID = 7001, x = 0.5, y = 0.5 } }        -- the blue "important" one
    end,
    GetTitleForQuestID = function(id) return "Quest " .. tostring(id) end,
    IsComplete = function() return false end,
    GetQuestTagInfo = function() return nil end,
}
-- the client's available quests: not in the log, so its own list (the blue "!" among them)
local questLineAsked = {}
C_QuestLine = {
    RequestQuestLinesForMap = function(id) questLineAsked[id] = true end,
    GetAvailableQuestLines = function(id)
        if id ~= 88 then return {} end
        return {
            { questID = 7003, x = 0.5, y = 0.5, startMapID = 88, isImportant = true, questName = "Blue" },
            { questID = 7004, x = 0.5, y = 0.4, startMapID = 88, inProgress = true },
            { questID = 7005, x = 0.5, y = 0.4, startMapID = 88, isHidden = true },
            { questID = 7006, x = 0.5, y = 0.4, startMapID = 88, isAccountCompleted = true },
            { questID = 7007, x = 0.4, y = 0.5, startMapID = 88, questName = "Yellow" },
            { questID = 7009, x = 0.3, y = 0.5, startMapID = 88, isCampaign = true },
            { questID = 7012, x = 0.6, y = 0.3, startMapID = 88, isDaily = true, questName = "Weekly" },
            { questID = 7013, x = 0.5, y = 0.5, startMapID = 88, questName = "Same giver" },
            { questID = 7008, x = 0.3, y = 0.3, startMapID = 85, questName = "Elsewhere" },
        }
    end,
    GetForceVisibleQuests = function() return {} end,
}
C_Map = {
    GetBestMapForUnit = function() return bestMap end,
    GetMapInfo = function(id) return maps[id] end,
    GetMapChildrenInfo = function(continent, kind)
        if continent ~= 13 or kind ~= 3 then return {} end
        return zoneList
    end,
    GetMapRectOnMap = function(id, onMap)
        if id == 88 and onMap == 37 then
            local r = nestedRects[id]
            return r[1], r[2], r[3], r[4]
        end
        if onMap ~= 13 then return nil end
        local r = rects[id]
        if not r then return nil end
        return r[1], r[2], r[3], r[4]
    end,
    GetWorldPosFromMapPos = function() return nil end,      -- not needed: the rect path answers
    GetMapPosFromWorldPos = function() return nil end,
}

C_VignetteInfo = {
    GetVignettes = function() return { "vignette-1" } end,
    GetVignetteInfo = function(guid)
        if guid ~= "vignette-1" then return nil end
        return { onWorldMap = true, atlasName = "VignetteChest", name = "Chest" }
    end,
    GetVignettePosition = function(guid, id)
        if guid ~= "vignette-1" or id ~= 88 then return nil end
        return { GetXY = function() return 0.5, 0.5 end }
    end,
}

-- addon presence: Region Icons off for the first half, on for the second
_G.RegionIconsDB = nil
local loadedAddons = { HandyNotes = true, HandyNotes_MapNotes = true }
-- MapNotes' settings: with a profile present, MapNotesShownFor answers for a zone outside Quel'Thalas
-- too (that is where ContinentOfMap used to be called and did not exist)
_G.HandyNotes_MapNotesRetailDB = {
    profile = { activate = {}, showZoneEasternKingdom = true },
}
_G.C_AddOns = { IsAddOnLoaded = function(_, name) return loadedAddons[name] == true end }

local refreshPluginCalls = 0        -- HandyNotes' shared method: a pass must not go through it

local function HandyNotes()
    return {
        db = { profile = { icon_scale = 1, icon_alpha = 1, enabledPlugins = { MapNotes = true } } },
        -- three nodes of the map the plugin is asked for: an inside one, a corner, one far off
        plugins = { MapNotes = { GetNodes2 = function(_, id)
            local nodes = { { 50005000, id, "icon", 1, 1 }, { 0, id, "icon", 1, 1 },
                { 90009000, id, "icon", 1, 1 } }
            local i = 0
            return function()
                i = i + 1
                local n = nodes[i]
                if not n then return nil end
                return n[1], n[2], n[3], n[4], n[5]
            end
        end } },
        WorldMapDataProvider = {
            RefreshPlugin = function() refreshPluginCalls = refreshPluginCalls + 1 end,
        },
    }
end
_G.LibStub = function()
    return { GetAddon = function() return HandyNotes() end }
end

-- ---------------------------------------------------------------------------------------------
-- Load the addon
-- ---------------------------------------------------------------------------------------------

local ns = {}
assert(loadfile("NearbyMapNotes/Core.lua"))("NearbyMapNotes", ns)
assert(not ns._RegionIconsActive(), "no Region Icons in the first half")
assert(ns.Install(), "Install without Region Icons")
local provider = ns._Provider()
assert(provider, "provider registered")
assert(worldMap.provider == provider, "provider handed to the world map")
assert(_G.RegionIconsDB == nil, "nothing written into Region Icons' saved variables")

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

local ns2 = {}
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

-- ---------------------------------------------------------------------------------------------
-- 8. the client's other pins of the player's map: area POIs and vignettes, bridged
-- ---------------------------------------------------------------------------------------------

worldMap.mapID = 37
bestMap = 88
pinned = {}
provider:RefreshAllData()

local byCoord = {}
for _, pin in ipairs(pinned) do if pin.coord then byCoord[pin.coord] = pin end end
assert(byCoord.O7003, "the city's important offer is bridged")
assert(byCoord.O7003 and byCoord.O7003.texture.atlas == "UI-QuestPoiImportant-QuestBang",
    "an important offer wears the client's blue \"!\": " .. tostring(byCoord.O7003.texture.atlas))
assert(questLineAsked[88], "the zone's quest lines were asked for")
assert(byCoord.O7007 and byCoord.O7007.texture.atlas == "QuestNormal",
    "an ordinary offer wears the client's yellow \"!\": "
        .. tostring(byCoord.O7007 and byCoord.O7007.texture.atlas))

-- an atlas the client itself drew for a quest is learned and reused, not guessed
worldMap.pinTemplates = { QuestOfferPinTemplate = { { questID = 7007, questIcon = "LearnedBang" } } }
pinned = {}
provider:RefreshAllData()
local learnedPin
for _, pin in ipairs(pinned) do if pin.coord == "O7007" then learnedPin = pin end end
assert(NearbyMapNotesDB.offerAtlas and NearbyMapNotesDB.offerAtlas[7007] == "LearnedBang",
    "the atlas the client drew is remembered")
assert(learnedPin and learnedPin.texture.atlas == "LearnedBang",
    "a remembered atlas is used as-is: " .. tostring(learnedPin and learnedPin.texture.atlas))
worldMap.pinTemplates = nil
NearbyMapNotesDB.offerAtlas = nil
assert(byCoord.O7012 and byCoord.O7012.texture.atlas == "UI-QuestPoiRecurring-QuestBang",
    "a weekly offer wears the client's blue \"!\": " .. tostring(byCoord.O7012 and byCoord.O7012.texture.atlas))
assert(not byCoord.O7013, "two offers of one quest giver give one marker")
for _, id in ipairs({ "O7004", "O7005", "O7006", "O7008", "O7009" }) do
    assert(not byCoord[id], "an offer the client would not draw is skipped: " .. id)
end
assert(byCoord["vignette-1"], "the city's vignette is bridged")
assert(byCoord["vignette-1"].mapFile == "Chest", "the vignette keeps its own name")

-- the quest log: the demoted map's quests come from the log, with the ring the client drew for them
C_QuestLog.GetNumQuestLogEntries = function() return 3 end
C_QuestLog.GetInfo = function(i) return ({ { questID = 7009 }, { questID = 7010 }, { questID = 7011 } })[i] end
C_QuestLog.GetNextWaypointForMap = function(questID, mapID)
    if mapID ~= 88 then return nil end
    if questID == 7009 or questID == 7011 then return 0.5, 0.3 end
end
worldMap.pinTemplates = { QuestPinTemplate = { { questID = 7009, NormalTexture = {
    GetAtlas = function() return "UI-QuestPoiImportant-QuestNumber" end } } } }
pinned = {}
provider:RefreshAllData()
local logged
for _, pin in ipairs(pinned) do if pin.coord == "Q7009" then logged = pin end end
assert(logged, "a quest of the log is placed on the demoted map")
assert(logged.texture.atlas == "UI-QuestPoiImportant-QuestNumber",
    "the log's quest wears the ring the client drew for it: " .. tostring(logged.texture.atlas))
local atPoint = 0
for _, pin in ipairs(pinned) do
    if pin.coord == "Q7010" then fail("a quest with no waypoint on that map is skipped") end
    if pin.coord == "Q7009" or pin.coord == "Q7011" then atPoint = atPoint + 1 end
end
assert(atPoint == 1, "one quest giver gives one pin, not a pile: got " .. atPoint)
worldMap.pinTemplates = nil
NearbyMapNotesDB.questAtlas = nil
pinned = {}

-- something the client already draws at that point of the shown map: ours must not sit on top of it
local qx, qy = ns._Place(88, 0.5, 0.3, 37)
worldMap.EnumerateAllPins = function()
    local listed = { { GetPosition = function() return 0.300, 0.300 end },
        { GetPosition = function() return qx, qy end } }
    local i = 0
    return function() i = i + 1; return listed[i] end
end
print("place", qx, qy)
pinned = {}
provider:RefreshAllData()
for _, pin in ipairs(pinned) do io.write(tostring(pin.coord), " ") end print()
for _, pin in ipairs(pinned) do
    assert(pin.coord ~= "501", "an icon the client already shows is not drawn over (area POI)")
    assert(pin.coord ~= "Q7009", "an icon the client already shows is not drawn over (quest)")
end
-- a pin MapNotes keeps but hides is no reason to drop ours (nothing of the game shows there)
worldMap.EnumerateAllPins = function()
    local listed = { { GetPosition = function() return 0.300, 0.300 end,
        IsShown = function() return false end } }
    local i = 0
    return function() i = i + 1; return listed[i] end
end
pinned = {}
provider:RefreshAllData()
local shownPOI
for _, pin in ipairs(pinned) do if pin.coord == "501" then shownPOI = pin end end
assert(shownPOI, "a hidden pin of the client does not block ours")
worldMap.EnumerateAllPins = nil
pinned = {}

-- the probe writes nothing unless it is switched on for a local test
pinned = {}
provider:RefreshAllData()
assert(NearbyMapNotesDB.probe == nil and (NearbyMapNotesDB.trace or {})[1] == nil,
    "probe off by default: nothing recorded")
NearbyMapNotesDB.probeOn = true
pinned = {}
provider:RefreshAllData()
assert((NearbyMapNotesDB.trace or {})[1] ~= nil, "probe on: a trace entry is written")
NearbyMapNotesDB.probeOn = nil
NearbyMapNotesDB.trace = nil
pinned = {}

-- /nmn blizzard off: none of them
NearbyMapNotesDB.blizzardOff = true
pinned = {}
provider:RefreshAllData()
for _, pin in ipairs(pinned) do
    assert(pin.pluginName ~= "Blizzard", "blizzard pins off: " .. tostring(pin.coord))
end
NearbyMapNotesDB.blizzardOff = nil

-- a redraw with the same nodes reuses the pins already on the canvas instead of re-acquiring them
worldMap.mapID = 84
bestMap = nil
pinned = {}
worldMap.pinTemplates = { NearbyMapNotesPinTemplate = pinned }
local acquiredCount = 0
local origAcquire = worldMap.AcquirePin
worldMap.AcquirePin = function(...) acquiredCount = acquiredCount + 1 return origAcquire(...) end
provider:RefreshAllData()
local firstCount = #pinned
assert(firstCount == 6, "fresh canvas: draws everything, got " .. firstCount)
acquiredCount = 0
provider:RefreshAllData()
assert(acquiredCount == 0, "same nodes: reuses every pin, acquired " .. acquiredCount)
assert(#pinned == firstCount, "no duplicate pins: got " .. #pinned)
-- a pin whose node is no longer asked for is removed, the rest stay
local stale = worldMap:AcquirePin("NearbyMapNotesPinTemplate", "MapNotes", 0.2, 0.2, "icon", 1, 1, 9999, 84, nil)
assert(#pinned == firstCount + 1, "the stale pin is on the canvas")
local removed = 0
worldMap.RemovePin = function(_, pin)
    removed = removed + 1
    for i = #pinned, 1, -1 do if pinned[i] == pin then table.remove(pinned, i) end end
end
provider:RefreshAllData()
assert(removed == 1, "one stale pin removed, got " .. tostring(removed))
assert(#pinned == firstCount, "count back to the drawn set, got " .. #pinned)
worldMap.RemovePin = nil
worldMap.pinTemplates = nil
worldMap.AcquirePin = origAcquire
pinned = {}

-- an unchanged reused pin that is still shown is not shown again
worldMap.mapID = 84
bestMap = nil
pinned = {}
worldMap.pinTemplates = { NearbyMapNotesPinTemplate = pinned }
worldMap.RemovePin = function(_, pin)
    for i = #pinned, 1, -1 do if pinned[i] == pin then table.remove(pinned, i) end end
end
provider:RefreshAllData()
local shownPin
for _, p in ipairs(pinned) do if p:IsShown() then shownPin = p break end end
assert(shownPin, "a shown pin exists after the first refresh")
local showCalls = 0
local origShow = shownPin.Show
shownPin.Show = function(self) showCalls = showCalls + 1 return origShow(self) end
provider:RefreshAllData()
assert(showCalls == 0, "an unchanged reused pin is not shown again, got " .. showCalls)
assert(shownPin:IsShown(), "the reused pin is still shown")
worldMap.RemovePin = nil
worldMap.pinTemplates = nil
pinned = {}

-- one plugin changed: only that plugin's nodes are redrawn, other plugins' pins are left alone
worldMap.mapID = 84
bestMap = nil
pinned = {}
worldMap.pinTemplates = { NearbyMapNotesPinTemplate = pinned }
worldMap.RemovePin = function(_, pin)
    for i = #pinned, 1, -1 do if pinned[i] == pin then table.remove(pinned, i) end end
end
provider:RefreshAllData()
local basePins = #pinned
local otherPin = worldMap:AcquirePin("NearbyMapNotesPinTemplate", "OtherPlugin", 0.11, 0.11, "icon", 1, 1, 77, 84, nil)
local staleMN = worldMap:AcquirePin("NearbyMapNotesPinTemplate", "MapNotes", 0.12, 0.12, "icon", 1, 1, 8888, 84, nil)
local acqCount = 0
local origAcq2 = worldMap.AcquirePin
worldMap.AcquirePin = function(...) acqCount = acqCount + 1 return origAcq2(...) end
local queuedP = {}
local savedAfter2 = _G.C_Timer.After
_G.C_Timer.After = function(_, fn) queuedP[#queuedP + 1] = fn end
ns._RequestRedraw(0.1, "MapNotes")
ns._RequestRedraw(0.1, "MapNotes")
assert(#queuedP == 1, "two plugin requests coalesce, got " .. #queuedP)
queuedP[1]()
_G.C_Timer.After = savedAfter2
worldMap.AcquirePin = origAcq2
assert(acqCount == 0, "the plugin refresh reuses its pins, acquired " .. acqCount)
local hasOther, hasStale = false, false
for _, p in ipairs(pinned) do
    if p == otherPin then hasOther = true end
    if p == staleMN then hasStale = true end
end
assert(hasOther, "another plugin's pin is left alone")
assert(not hasStale, "the changed plugin's stale pin is removed")
assert(#pinned == basePins + 1, "only the other plugin's pin remains extra, got " .. #pinned)
-- a plugin request followed by a full request upgrades to a full redraw
queuedP = {}
_G.C_Timer.After = function(_, fn) queuedP[#queuedP + 1] = fn end
ns._RequestRedraw(0.1, "MapNotes")
ns._RequestRedraw(0.1)
assert(#queuedP == 1, "the upgrade coalesces into the pending callback")
queuedP[1]()
_G.C_Timer.After = savedAfter2
worldMap.RemovePin = nil
worldMap.pinTemplates = nil
pinned = {}

-- the icon scale/alpha are read once per refresh: no LibStub lookup per pin
worldMap.mapID = 84
bestMap = nil
pinned = {}
local libCount = 0
local origLibStub = _G.LibStub
_G.LibStub = function(...) libCount = libCount + 1 return origLibStub(...) end
provider:RefreshAllData()
local firstLib = libCount
libCount = 0
provider:RefreshAllData()
local secondLib = libCount
_G.LibStub = origLibStub
assert(secondLib < firstLib * 2 + 20, "LibStub calls stay flat across a reuse redraw")
assert(secondLib <= 20, "no LibStub lookup per pin: " .. secondLib .. " for " .. #pinned .. " pins")
pinned = {}

-- RequestRedraw: one redraw per burst, and none while the map is closed
worldMap.shown = true
local queued = {}
local savedAfter = _G.C_Timer.After
_G.C_Timer.After = function(_, fn) queued[#queued + 1] = fn end
ns._RequestRedraw(0.1) ns._RequestRedraw(0.1) ns._RequestRedraw(0)
assert(#queued == 1, "three requests coalesce into one, got " .. #queued)
pinned = {}
provider:RefreshAllData()
local baseline = #pinned
assert(baseline > 0, "baseline refresh draws something")
pinned = {}
queued[1]()
assert(#pinned == baseline, "the coalesced redraw drew once: got " .. #pinned .. " of " .. baseline)
queued = {}
worldMap.shown = false
ns._RequestRedraw(0)
assert(#queued == 1, "a request while the map is closed is still scheduled")
queued[1]()
assert(#pinned == baseline, "but it draws nothing while the map is closed")
worldMap.shown = true
_G.C_Timer.After = savedAfter
pinned = {}

print("Companion mock test OK: own passes, Region Icons passes, stitched placement, neighbourhood, "
    .. "a demoted city drawn on its zone, Region Icons' switches obeyed, a node without coordinates, "
    .. "the client's own area POIs, available quests and vignettes bridged once")
