local addonName, ns = ...

-- RegionIcons_HandyNotes: HandyNotes' icons (every plugin: MapNotes, the expansion notes, travel
-- guides ...) of the zones touching the one you look at, on the surfaces Region Icons covers.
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
-- addon on and off, /regionicons sources lists it, /regionicons source RegionIcons_HandyNotes leaves
-- it out. /riconshn is the status line.

local TEMPLATE = "RegionIconsHandyNotesPinTemplate"
local PREFIX = "|cff55d6beRegion Icons: HandyNotes|r"

local drawn = 0             -- icons the last refresh acquired
local provider, added, takenOver

local function Print(msg) print(PREFIX .. " " .. tostring(msg)) end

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

local function MapInfo(mapID)
    if not (mapID and C_Map and C_Map.GetMapInfo) then return nil end
    local ok, info = pcall(C_Map.GetMapInfo, mapID)
    return ok and info or nil
end

-- ---------------------------------------------------------------------------------------------
-- The pin: HandyNotes' pin, ours (its own template, because HandyNotes' clean-ups go by the name
-- HandyNotesWorldMapPinTemplate and by plugin name, and must not take these with them). Hover,
-- leave and click go to the plugin's own handlers, as HandyNotes calls them: the pin is their self,
-- its mapFile or uiMapID and its coord the node's.
-- ---------------------------------------------------------------------------------------------

RegionIconsHandyNotesPinMixin = CreateFromMixins(MapCanvasPinMixin)

local function PluginOf(pin)
    local hn = HandyNotesAddon()
    return hn and hn.plugins and hn.plugins[pin.pluginName]
end

local function Tell(pin, name, ...)
    local handler = PluginOf(pin)
    local f = handler and handler[name]
    if type(f) == "function" then pcall(f, pin, ...) end
end

function RegionIconsHandyNotesPinMixin:OnLoad()
    if self.UseFrameLevelType then self:UseFrameLevelType("PIN_FRAME_LEVEL_AREA_POI") end
    if self.SetMovable then self:SetMovable(true) end
    -- Without this a pin grows and shrinks with the map's zoom (HandyNotes' own pins are capped too)
    if self.SetScalingLimits then self:SetScalingLimits(1, 1.0, 1.2) end
end

function RegionIconsHandyNotesPinMixin:OnAcquired(pluginName, x, y, iconpath, scale, alpha, coord, uiMapID, mapFile)
    drawn = drawn + 1
    self.pluginName = pluginName
    self.coord = coord
    self.uiMapID = uiMapID
    self.mapFile = mapFile
    self:SetPosition(x, y)

    local profile = HandyNotesProfile()
    local iconScale = (profile and profile.icon_scale) or 1
    local iconAlpha = (profile and profile.icon_alpha) or 1
    local size = 12 * iconScale * (scale or 1)
    self:SetSize(size, size)
    local a = iconAlpha * (alpha or 1)
    self:SetAlpha(math.max(0, math.min(1, a)))

    local t = self.texture
    if not (t and iconpath ~= nil) then return end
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
function RegionIconsHandyNotesPinMixin:SetPassThroughButtons() end

function RegionIconsHandyNotesPinMixin:OnMouseEnter()
    Tell(self, "OnEnter", self.mapFile or self.uiMapID, self.coord)
end

function RegionIconsHandyNotesPinMixin:OnMouseLeave()
    Tell(self, "OnLeave", self.mapFile or self.uiMapID, self.coord)
end

function RegionIconsHandyNotesPinMixin:OnMouseDown(button)
    Tell(self, "OnClick", button, true, self.mapFile or self.uiMapID, self.coord)
end

function RegionIconsHandyNotesPinMixin:OnMouseUp(button)
    Tell(self, "OnClick", button, false, self.mapFile or self.uiMapID, self.coord)
end

-- ---------------------------------------------------------------------------------------------
-- A pass: HandyNotes' provider refreshing one plugin for the map it was asked for
-- ---------------------------------------------------------------------------------------------

-- The map a pass asks: the zone's mapID, its pins acquired in our template and moved by Region Icons
-- (its stand-in does the moving), nothing removed (a plugin's clean-up would take the shown map's
-- pins and the earlier neighbours' with it).
local function StandMap(real, mapID)
    return setmetatable({}, { __index = function(_, k)
        if k == "GetMapID" then return function() return mapID end end
        if k == "AcquirePin" then
            return function(_, _, ...) return real:AcquirePin(TEMPLATE, ...) end
        end
        if k == "RemovePin" or k == "RemoveAllPinsByTemplate" then return function() end end
        local v = real[k]
        if type(v) == "function" then
            return function(_, ...) return v(real, ...) end
        end
        return v
    end })
end

local function Pass(mapID, realMap)
    local hn = HandyNotesProvider()
    if not hn then return end
    local map = StandMap(realMap, mapID)
    local view = setmetatable({ GetMap = function() return map end }, { __index = hn })
    local toldPlugin = false
    for pluginName in pairs(HandyNotesAddon().plugins or {}) do
        local ok, err = pcall(hn.RefreshPlugin, view, pluginName)
        if not ok and not toldPlugin then
            -- HandyNotes guards each plugin this way too; a plugin's error isn't ours to raise
            toldPlugin = true
            Print("a HandyNotes plugin errored while drawing a nearby zone (that plugin is skipped): " .. tostring(err))
        end
    end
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
    -- earlier neighbours' stay.
    function p:RefreshAllData()
        local map = self:GetMap()
        if not map then return end
        local mapID = map:GetMapID()          -- always asked: Region Icons drops a provider that never is
        self:RemoveAllData()
        if not mapID then return end

        local shown = WorldMapFrame and WorldMapFrame.GetMapID and WorldMapFrame:GetMapID()
        if not shown or mapID == shown then
            -- the shown map: HandyNotes draws those pins itself; a new set starts here (passes add to it)
            drawn = 0
            return
        end
        local shownInfo = MapInfo(shown)
        if shownInfo and shownInfo.mapType == 2 then return end    -- a continent: its zone icons stay HandyNotes'
        if not HandyNotesProvider() then return end

        Pass(mapID, map)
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

local function AddonLoaded(name)
    local api = C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns
    if not api and type(IsAddOnLoaded) == "function" then api = { IsAddOnLoaded = IsAddOnLoaded } end
    if not api then return false end
    local ok, loaded = pcall(api.IsAddOnLoaded, name)
    return ok and loaded or false
end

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

SLASH_REGIONICONSHANDYNOTES1 = "/riconshn"
SlashCmdList["REGIONICONSHANDYNOTES"] = function()
    local hn = HandyNotesAddon()
    local plugins = 0
    for _ in pairs((hn and hn.plugins) or {}) do plugins = plugins + 1 end
    Print(("HandyNotes: %s, %d plugins, provider: %s, %d icons for nearby zones last time.")
        :format(hn and "loaded" or "missing", plugins, added and "added" or "not added yet", drawn))
end

-- for the tests
function ns._Drawn() return drawn end
function ns._Provider() return provider end
function ns._Pass(provider, mapID, realMap) return Pass(provider, mapID, realMap) end
