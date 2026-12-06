-- MapProbe: read-only diagnostics for "the world map opens on the wrong map inside an instance".
--
-- Records, into MapProbeDB.entries (and /mapprobe in chat):
--   * every WorldMapFrame:SetMapID call (the map asked for, its name/parent, combat, and the call stack,
--     which names the addon that asked) - the important one: whatever puts Dalaran up shows here;
--   * snapshots right after the map opens (+0 / +0.1 / +0.5 / +1.5 s): the map shown, the game's best map
--     for the player, MapUtil.GetDisplayableMapForPlayer(), the fallback world map, the canvas's map, the
--     player's position on that map, the instance, combat, and what OpenMap says it is showing.
--
-- Nothing here writes to the game: no SetMapID, no pin, no frame of Blizzard's is changed.

local ADDON = "MapProbe"
local MAX_ENTRIES = 240

local f = CreateFrame("Frame")

local function Now() return date and date("%H:%M:%S") or "?" end

local function Info(id)
    if id == nil then return "nil" end
    local ok, info = pcall(C_Map.GetMapInfo, id)
    if not ok or not info then return tostring(id) .. "(no info)" end
    return ("%s#%s(type=%s,parent=%s)"):format(tostring(info.name), tostring(id),
        tostring(info.mapType), tostring(info.parentMapID))
end

local function Best()
    local ok, id = pcall(C_Map.GetBestMapForUnit, "player")
    return ok and id or nil
end

local function Displayable()
    local M = _G.MapUtil
    if not (M and M.GetDisplayableMapForPlayer) then return nil end
    local ok, id = pcall(M.GetDisplayableMapForPlayer)
    return ok and id or nil
end

local function Fallback()
    if not C_Map.GetFallbackWorldMapID then return nil end
    local ok, id = pcall(C_Map.GetFallbackWorldMapID)
    return ok and id or nil
end

local function HasArt(id)
    if not id or not C_Map.MapHasArt then return "?" end
    local ok, v = pcall(C_Map.MapHasArt, id)
    return ok and tostring(v) or "?"
end

local function Shown()
    local map = _G.WorldMapFrame
    if not (map and map.GetMapID) then return nil end
    local ok, id = pcall(map.GetMapID, map)
    return ok and id or nil
end

local function PlayerPos(mapID)
    if not mapID then return nil end
    local ok, pos = pcall(C_Map.GetPlayerMapPosition, mapID, "player")
    if not ok or not pos then return nil end
    local x, y
    if pos.GetXY then x, y = pos:GetXY() else x, y = pos.x, pos.y end
    if type(x) ~= "number" or type(y) ~= "number" then return nil end
    return x, y
end

local function Instance()
    if not GetInstanceInfo then return "?" end
    local ok, name, kind, diffID, diffName, _, _, _, instID = pcall(GetInstanceInfo)
    if not ok then return "?" end
    local inside = "?"
    if IsInInstance then inside = tostring((IsInInstance())) end
    return ("inInstance=%s %s/%s id=%s diff=%s(%s)"):format(inside, tostring(name), tostring(kind),
        tostring(instID), tostring(diffID), tostring(diffName))
end

local function Zones()
    return ("zone=%s real=%s sub=%s"):format(tostring(GetZoneText and GetZoneText()),
        tostring(GetRealZoneText and GetRealZoneText()), tostring(GetSubZoneText and GetSubZoneText()))
end

local function OpenMapState()
    local api = _G.OpenMapAPI
    if type(api) ~= "table" then return "OpenMapAPI=nil" end
    local stitched, showing, view = "?", "?", ""
    if api.IsStitched then local ok, v = pcall(api.IsStitched) if ok then stitched = tostring(v) end end
    if api.Showing then local ok, v = pcall(api.Showing) if ok then showing = tostring(v) end end
    if api.GetView then
        local ok, u, v, zoom = pcall(api.GetView)
        if ok and u then view = (" view=%.4f,%.4f,%.3f"):format(u, v or 0, zoom or 0) end
    end
    return ("OpenMap=%s stitched=%s showing=%s%s"):format(tostring(api.version), stitched, showing, view)
end

local function Store()
    MapProbeDB = MapProbeDB or {}
    MapProbeDB.entries = MapProbeDB.entries or {}
    return MapProbeDB.entries
end

local function Record(kind, detail, stack)
    local e = Store()
    local entry = { at = Now(), kind = kind, d = detail, stack = stack }
    e[#e + 1] = entry
    while #e > MAX_ENTRIES do table.remove(e, 1) end
    return entry
end

local function Compose()
    local shown, best, disp, fb = Shown(), Best(), Displayable(), Fallback()
    local scMap
    local map = _G.WorldMapFrame
    if map and map.ScrollContainer then
        local ok, v = pcall(function() return map.ScrollContainer.mapID end)
        if ok then scMap = v end
    end
    local px, py = PlayerPos(best)
    return table.concat({
        "shown=" .. Info(shown),
        "artShown=" .. HasArt(shown),
        "canvasMap=" .. tostring(scMap),
        "best=" .. Info(best),
        "artBest=" .. HasArt(best),
        "displayable=" .. Info(disp),
        "fallback=" .. Info(fb),
        "playerPos=" .. (px and ("%.4f,%.4f"):format(px, py) or "nil"),
        "combat=" .. tostring(InCombatLockdown and InCombatLockdown()),
        Instance(),
        Zones(),
        OpenMapState(),
    }, " | ")
end

local function Snap(tag, echo)
    local detail = "[" .. tag .. "] " .. Compose()
    Record("SNAP", detail)
    if echo then print("|cff33ff99" .. ADDON .. "|r " .. detail) end
end

local hooksInstalled = false
local function InstallHooks()
    if hooksInstalled then return end
    local map = _G.WorldMapFrame
    if not map then return end
    hooksInstalled = true

    -- every map switch: the one place that tells who asked for which map
    local okHook = pcall(hooksecurefunc, map, "SetMapID", function(_, mapID)
        local stack = "?"
        if debugstack then
            local ok, s = pcall(debugstack, 3, 14, 3)
            if ok and s then stack = s:gsub("\n", " | "):sub(1, 900) end
        end
        Record("SET", ("SetMapID(%s) -> shown=%s | combat=%s | %s"):format(
            tostring(mapID), Info(Shown()), tostring(InCombatLockdown and InCombatLockdown()), Compose()), stack)
    end)
    if not okHook then Record("NOTE", "could not hook SetMapID") end

    local okChanged = pcall(hooksecurefunc, map, "OnMapChanged", function()
        Record("CHANGED", "OnMapChanged shown=" .. Info(Shown()))
    end)
    if not okChanged then Record("NOTE", "could not hook OnMapChanged") end

    map:HookScript("OnShow", function()
        Record("SHOW", "OnShow " .. Compose())
        C_Timer.After(0, function() Snap("+0", true) end)
        C_Timer.After(0.1, function() Snap("+0.1") end)
        C_Timer.After(0.5, function() Snap("+0.5") end)
        C_Timer.After(1.5, function() Snap("+1.5") end)
        C_Timer.After(3.0, function() Snap("+3.0") end)
        print("|cff33ff99" .. ADDON .. "|r 记录中；/mapprobe 可即时查看，退出游戏或 /reload 后保存到 WTF/.../SavedVariables/MapProbe.lua")
    end)
    map:HookScript("OnHide", function()
        Record("HIDE", "OnHide " .. Compose())
    end)

    if EventRegistry and EventRegistry.RegisterCallback then
        pcall(EventRegistry.RegisterCallback, EventRegistry, "MapCanvas.MapSet", function(_, mapID)
            Record("EVENT", "MapCanvas.MapSet " .. tostring(mapID) .. " -> shown=" .. Info(Shown()))
        end, {})
    end

    Record("NOTE", "hooks installed; OpenMap=" .. OpenMapState())
end

-- the map IDs worth knowing in a Firelands report: the raid, both Dalarans, the world and its fallback
local KNOWN_IDS = { 720, 125, 1014, 41, 947, 946, 2339 }
local function DumpIds()
    print("|cff33ff99" .. ADDON .. "|r known map ids:")
    for _, id in ipairs(KNOWN_IDS) do
        print(("  %s art=%s"):format(Info(id), HasArt(id)))
    end
    print("|cff33ff99" .. ADDON .. "|r player map chain:")
    local id = Best()
    for _ = 1, 6 do
        if not id or id == 0 then break end
        print(("  %s art=%s"):format(Info(id), HasArt(id)))
        local ok, info = pcall(C_Map.GetMapInfo, id)
        id = ok and info and info.parentMapID or 0
    end
    print(("  fallbackWorldMapID=%s displayable=%s"):format(Info(Fallback()), Info(Displayable())))
end

local function RecordIds()
    local out = {}
    for _, id in ipairs(KNOWN_IDS) do
        out[#out + 1] = { id = id, info = Info(id), art = HasArt(id) }
    end
    MapProbeDB = MapProbeDB or {}
    MapProbeDB.ids = out
    MapProbeDB.fallback = tostring(Fallback())
    MapProbeDB.displayable = Info(Displayable())
    local chain, id = {}, Best()
    for _ = 1, 6 do
        if not id or id == 0 then break end
        chain[#chain + 1] = Info(id)
        local ok, info = pcall(C_Map.GetMapInfo, id)
        id = ok and info and info.parentMapID or 0
    end
    MapProbeDB.playerChain = chain
end

local function Dump(n)
    local e = Store()
    n = n or 12
    local first = math.max(1, #e - n + 1)
    print(("|cff33ff99%s|r %d entries, last %d:"):format(ADDON, #e, #e - first + 1))
    for i = first, #e do
        local x = e[i]
        print(("|cffaaaaaa%s|r %s: %s"):format(x.at or "?", x.kind or "?", x.d or ""))
        if x.stack and x.stack ~= "?" then print("    " .. x.stack) end
    end
end

SLASH_MAPPROBE1 = "/mapprobe"
SlashCmdList.MAPPROBE = function(msg)
    msg = (msg or ""):lower()
    if msg:find("clear") then
        local e = Store()
        for i = #e, 1, -1 do e[i] = nil end
        print("|cff33ff99" .. ADDON .. "|r cleared")
        return
    end
    if msg:find("ids") or msg:find("map") and not tonumber(msg) then
        DumpIds()
        return
    end
    local n = tonumber(msg) or 12
    Dump(n)
end

f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:RegisterEvent("ZONE_CHANGED_NEW_AREA")
f:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 == "Blizzard_WorldMap" then InstallHooks() end
        return
    end
    if event == "PLAYER_LOGIN" then
        Store()
        InstallHooks()
        RecordIds()
        print("|cff33ff99" .. ADDON .. "|r loaded (" .. OpenMapState() .. "). Open the world map inside the instance, then /mapprobe or /reload.")
        return
    end
    -- entering a zone / instance
    RecordIds()
    Record("ENTER", event .. " " .. Compose())
    if _G.WorldMapFrame and WorldMapFrame:IsShown() then Snap("enter+0.5") end
end)

-- the map may already exist when this loads
if _G.WorldMapFrame then InstallHooks() end
