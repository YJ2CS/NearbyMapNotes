-- Mock-host test for NearbyMapNotes/Core.lua:  luajit tests/CompanionTests/mock_test.lua
-- Not loaded by the game.

function fail(msg) error(msg, 2) end
function near(a, b, eps) return type(a) == "number" and math.abs(a - b) <= (eps or 1e-6) end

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

function Frame(name)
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
pinned = {}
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

worldMap = Frame("WorldMapFrame")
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

bestMap = nil                       -- C_Map.GetBestMapForUnit: nil unless a scenario sets it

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
questLineAsked = {}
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
loadedAddons = { HandyNotes = true, HandyNotes_MapNotes = true }
-- MapNotes' settings: with a profile present, MapNotesShownFor answers for a zone outside Quel'Thalas
-- too (that is where ContinentOfMap used to be called and did not exist)
_G.HandyNotes_MapNotesRetailDB = {
    profile = { activate = {}, showZoneEasternKingdom = true },
}
_G.C_AddOns = { IsAddOnLoaded = function(_, name) return loadedAddons[name] == true end }

refreshPluginCalls = 0        -- HandyNotes' shared method: a pass must not go through it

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

ns = {}
assert(loadfile("NearbyMapNotes/Core.lua"))("NearbyMapNotes", ns)
assert(not ns._RegionIconsActive(), "no Region Icons in the first half")
assert(ns.Install(), "Install without Region Icons")
provider = ns._Provider()
assert(provider, "provider registered")
assert(worldMap.provider == provider, "provider handed to the world map")
assert(_G.RegionIconsDB == nil, "nothing written into Region Icons' saved variables")
