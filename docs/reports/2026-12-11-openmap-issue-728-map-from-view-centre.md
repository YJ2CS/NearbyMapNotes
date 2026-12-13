### Game version

Retail

### Report code

`OMP1|2393|0.90177|0.33948|32.71|947>13>2537>2395` — the probe's compact capture (below). This is about which map is underneath, not about a spot on it, so there is no Report-a-problem code for it.

### What's wrong?

Standing in Silvermoon (uiMap 2393, a child of Eversong Woods 2395), the world map opens on the city correctly and then **replaces it with Eversong about two seconds later**. Zooming does not bring it back (still 2395 at zoom 72). Measured on 12.1.7 / v0.8.16 with a read-only probe (source and raw captures at the bottom; nothing in OpenMap's state was changed).

This first showed up in #517 (the arrow sitting off in Silvermoon, same session) — it is the root cause of that.

Also reported separately as #578, as HandyNotes' MapNotes icons vanishing in the city while panning or zooming the stitched map: once the map underneath is the zone instead of the city, the city's own pins have no map to sit on. Whether that report has the same trigger is worth checking, but the symptom matches.

## The short version

The map underneath is chosen from **where the view centre points**, never from where the player stands. For Silvermoon the client's position lookup and its own rectangle disagree near the rectangle's west edge, so the chain never reaches the city, and OpenMap then uses the zone it found to **overwrite a map that was already correct**.

## Two bugs stacked

**1. The client contradicts itself (retail side).** `ChainAt` (`OpenMap/Map/Stitch.lua:385`; `ChainAtRaw` at `:437` in the v0.8.18 release branch) asks `C_Map.GetMapInfoAtPosition(2395, x, y)` — "which map owns this point". Three data points from the same session:

| query point, in Eversong's coordinates | where it is on the city's rectangle | client answers |
| --- | --- | --- |
| `(0.51, 0.205)` | 47.1 % / 47.8 % — the middle | `2393 银月城` |
| `(0.3972, 0.2197)` | 9.3 % / 52.8 % — inside it, near the west edge | `2395 永歌森林` |
| `C_Map.GetMapRectOnMap(2393, 2395)` → `0.36955 / 0.66763 / 0.06240 / 0.36044` | — | contains both points |

The rectangle says the point is in the city, the lookup says it is the zone. `ChainAt` trusts the lookup, hits `if not info or info.mapID == mapID then break`, and the chain ends at `947>13>2537>2395` — **the city never becomes a candidate**.

This is not `CITY_EDGE`: `ns.MapCityZones` (`OpenMap/Data/Forever/Banners.lua:43`) holds the six old capitals only, so the 25 % band never runs for 2393. Had the lookup answered 2393, the city would simply have been added.

**2. OpenMap then overwrites the correct answer.** `PickMap` (`OpenMap/Map/WorldMap.lua:689`) only considers "what the chain contains, zoomed far enough in" — it never looks at the player:

```lua
local function PickMap(u, v, zoom, current)
	local chain = S.ChainAt(u, v)
	local pick = WORLD
	for _, mapID in ipairs(chain) do
		local need = (mapID == current) and LEAVE or ENTER
		if mapID ~= WORLD and Stitchable(mapID) and zoom >= FitZoom(mapID) * need then pick = mapID end
	end
	return pick
end
```

Meanwhile `C_Map.GetBestMapForUnit("player")` returns **2393 the whole session** — the map Blizzard opened was right. So:

```
Blizzard opens 2393 (correct)  ->  2 s later PickMap computes 2395  ->  the correct map is demoted to the zone
```

The zoom was not the limiting factor either: at the captured canvas (991 × 601) the city's fit zoom works out to ≈ 32.7, and the recorded zoom is 32.707 — the view was framed for the city, and 2393 clears `ENTER` (0.9 × 32.7 = 29.4) with room to spare at the 72.0 the report ends on. Only its absence from the chain kept it out.

## Why it looks random, and zoom-dependent

The trigger is **the view centre**, not the player:

- view centre over the city's west band → client answers 2395 → demoted;
- view centre over the middle of the rectangle → client answers 2393 → city kept;
- panning or zooming moves the view centre → the state flips.

Zoom itself is not the cause (72.0 still shows 2395); it just moves the centre around.

## Timeline (one map open, player in Silvermoon)

```
22:59:16  PLAYER_ENTERING_WORLD   best map = 银月城 2393
22:59:33  MapCanvas.MapSet 2393   Blizzard opens the city - correct
22:59:34  +0 .. +1.5 s            shown = 银月城 2393
22:59:35  MapCanvas.MapSet 2395   OpenMap switches it to Eversong
22:59:36  +3.0 s                  shown = 永歌森林 2395, best map still 2393
```

What `PickMap` computed two seconds after the open:

```
map=2393 u=0.90177 v=0.33948 zoom=32.707 stitched=true autoSwitch=true
chain=947>13>2537>2395            <- the city is not in the chain
  step3: 永歌森林#2395 in 2537 rect=-0.03793/0.57208/0.22495/0.83499 -> cx=0.3972 cy=0.2197
  step4: C_Map.GetMapInfoAtPosition(2395, 0.3972, 0.2197) returns 2395 itself -> break
pick=2395 (map underneath is 2393)
```

## Suggested fixes

```lua
-- PickMap: the map the player is on outranks whatever the chain's zone is
local best = Safe.Call(C_Map.GetBestMapForUnit, "player")
if best and best ~= pick and Stitchable(best) then pick = best end
```

or, in `ChainAt`, when the point is inside a city's rectangle but `GetMapInfoAtPosition` answers with its zone, take the city from `C_Map.GetBestMapForUnit` (or from the rectangle) instead of breaking.

The rectangle/lookup mismatch itself is on the client side: reporting it separately to Blizzard would be worthwhile if you want the root-cause fix rather than a defensive one.

## Not fixed in current main or v0.8.18

Checked today against `main` and `release/v0.8.18` (PR #727): `PickMap` is byte-for-byte the same and contains no `GetBestMapForUnit`; `WorldMap.lua` is not among that PR's files. `ChainAtRaw` still breaks the same way — the v0.8.18 shape work corrects rectangles for lands drawn at their own scale, not this step.

## Repro

Stand anywhere inside Silvermoon, open the world map, wait two seconds.

<details>
<summary>Probe source — MapProbe.lua (read-only: it only reads C_Map.* and OpenMap's view)</summary>

```lua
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
local StoreCity                   -- the map hooks file a capture with it (defined below)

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
        C_Timer.After(0.6, function() pcall(StoreCity, "SetMapID " .. tostring(mapID)) end)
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
        C_Timer.After(1.2, function() pcall(StoreCity, "open+1.2") end)
        C_Timer.After(3.0, function() pcall(StoreCity, "open+3.0") end)
        C_Timer.After(5.0, function() pcall(StoreCity, "open+5.0") end)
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

-- Why the map underneath is the zone rather than the city: OpenMap's own decision, step by step -
-- ChainAt's walk (which map each step gives, the rect it reads, the point inside it, and where it
-- stops), then the zoom each map of the chain needs (FitZoom x ENTER/LEAVE, WorldMap.lua:82) and what
-- PickMap would answer now. Read-only: nothing here sets a map or touches a frame.
local ENTER, LEAVE = 0.9, 0.7         -- WorldMap.lua:82
local WORLD_MAP = 947

local collecting                  -- set while a capture gathers the lines instead of printing them
local function Out(line)
    if collecting then collecting[#collecting + 1] = line return end
    print("|cff33ff99OMP|r " .. line)
end

local function Num(x, fmt)
    if type(x) ~= "number" then return "nil" end
    return (fmt or "%.5f"):format(x)
end

local function RectStr(l, r, t, b)
    if type(l) ~= "number" then return "nil" end
    return ("%.5f/%.5f/%.5f/%.5f"):format(l, r, t, b)
end

-- ChainAt (Stitch.lua:385), with every step said out loud
local function Walk(u, v, cityZones)
    local chain, notes = { WORLD_MAP }, {}
    local mapID, x, y = WORLD_MAP, u, v
    for step = 1, 4 do
        local ok, info = pcall(C_Map.GetMapInfoAtPosition, mapID, x, y)
        if not ok or not info then
            notes[#notes + 1] = ("step%d in %s: no map at %.5f/%.5f -> break"):format(step, mapID, x, y)
            break
        end
        if info.mapID == mapID then
            notes[#notes + 1] = ("step%d: GetMapInfoAtPosition(%s) is itself -> break"):format(step, mapID)
            break
        end
        if info.mapType ~= 2 and info.mapType ~= 3 then
            notes[#notes + 1] = ("step%d: %s#%s type=%s (not continent/zone) -> break"):format(
                step, tostring(info.name), info.mapID, tostring(info.mapType))
            break
        end
        local okl, l, r, t, b = pcall(C_Map.GetMapRectOnMap, info.mapID, mapID)
        if not okl or type(l) ~= "number" or r <= l or b <= t then
            notes[#notes + 1] = ("step%d: rect(%s,%s)=%s -> break (city never enters the chain)"):format(
                step, info.mapID, mapID, okl and RectStr(l, r, t, b) or "error")
            break
        end
        local cx, cy = (x - l) / (r - l), (y - t) / (b - t)
        notes[#notes + 1] = ("step%d: %s#%s in %s rect=%s -> cx=%.4f cy=%.4f"):format(
            step, tostring(info.name), info.mapID, mapID, RectStr(l, r, t, b), cx, cy)
        local zone = cityZones and cityZones[info.mapID]
        if zone then
            local okz, zl, zr, zt, zb = pcall(C_Map.GetMapRectOnMap, zone, mapID)
            local zr2 = okz and type(zl) == "number" and RectStr(zl, zr, zt, zb) or "nil"
            notes[#notes + 1] = ("   city: zone %s rect=%s, edge margin=%.3f (CITY_EDGE 0.25)"):format(
                zone, zr2, math.min(cx, 1 - cx, cy, 1 - cy))
            if okz and type(zl) == "number" and zr > zl and zb > zt
                and (math.min(cx, 1 - cx) < 0.25 or math.min(cy, 1 - cy) < 0.25) then
                notes[#notes + 1] = "   -> break at CITY_EDGE (the point is in the outer quarter band)"
                break
            end
        end
        mapID, x, y = info.mapID, cx, cy
        chain[#chain + 1] = mapID
    end
    return chain, notes
end

local function CityBody()
    local ns = _G.OpenMap
    local S = ns and ns.MapStitch
    local mod = ns and ns.GetModule and ns:GetModule("worldmap")
    if not (S and mod) then Out("OpenMap or its MapStitch module is not loaded") return end

    local api = _G.OpenMapAPI
    local u, v, zoom
    if mod.ViewNow then u, v, zoom = mod.ViewNow() end
    if not u and api and api.GetView then u, v, zoom = api.GetView() end
    local mapID = Shown()
    local stitched = mod.IsStitched and mod.IsStitched()
    local auto = mod.db and mod.db.autoSwitch
    Out(("map=%s u=%s v=%s zoom=%s stitched=%s autoSwitch=%s"):format(
        tostring(mapID), Num(u), Num(v), Num(zoom, "%.3f"), tostring(stitched), tostring(auto)))
    if not (type(u) == "number" and type(zoom) == "number") then
        Out("no view yet: open the world map, then /mapprobe city")
        return
    end

    local chain, notes = Walk(u, v, ns.MapCityZones)
    local ids = {}
    for i, id in ipairs(chain) do ids[i] = tostring(id) end
    Out("chain=" .. table.concat(ids, ">"))
    for _, line in ipairs(notes) do Out("  " .. line) end

    -- the zoom each map of the chain needs, as WorldMap.lua's FitZoom computes it
    local sc = _G.WorldMapFrame and _G.WorldMapFrame.ScrollContainer
    local W, H = S.Size()
    if not (sc and W and H) then Out("no canvas yet (map not laid out)") return end
    local cw, ch = sc:GetWidth(), sc:GetHeight()
    local fitpx = math.min(cw / W, ch / H)
    Out(("world=%sx%s canvas=%.0fx%.0f fitpx=%.6f"):format(Num(W, "%.0f"), Num(H, "%.0f"), cw, ch, fitpx))

    local pick = WORLD_MAP
    for _, id in ipairs(chain) do
        local l, r, t, b = S.Rect(id)
        local fit
        if l and r > l and b > t then
            fit = math.min(cw / ((r - l) * W), ch / ((b - t) * H)) / fitpx
        end
        local need = (id == mapID) and LEAVE or ENTER
        local ok = fit and zoom >= fit * need
        if id ~= WORLD_MAP and fit and ok then pick = id end
        Out(("  %s S.Rect=%s fit=%s need=%s(%s) -> %s"):format(
            tostring(id), RectStr(l, r, t, b), Num(fit, "%.2f"), Num(fit and fit * need, "%.2f"),
            tostring(need), ok and "eligible" or "no"))
    end
    Out(("pick=%s (map underneath is %s)  OMP1|%s|%s|%s|%s|%s"):format(
        tostring(pick), tostring(mapID), tostring(mapID), Num(u), Num(v), Num(zoom, "%.2f"),
        table.concat(ids, ">")))
end

-- the same report, gathered as lines (printed by /mapprobe city, or kept in SavedVariables)
local function CityLines()
    collecting = {}
    pcall(CityBody)
    local lines = collecting
    collecting = nil
    return lines or {}
end

local function CityReport()
    local lines = CityLines()
    for _, line in ipairs(lines) do print("|cff33ff99OMP|r " .. line) end
    return lines
end

-- kept for the next login: SavedVariables are written on /reload or logout, so open the map, then
-- /reload, and the newest captures are in WTF/.../SavedVariables/MapProbe.lua (MapProbeDB.cityLog)
function StoreCity(tag)
    local lines = CityLines()
    if #lines < 3 then return end                 -- (no view yet, or OpenMap missing: nothing to file)
    MapProbeDB = MapProbeDB or {}
    local log = MapProbeDB.cityLog or {}
    MapProbeDB.cityLog = log
    log[#log + 1] = { at = Now(), tag = tostring(tag), text = table.concat(lines, "\n"),
        compact = lines[#lines] or "" }
    while #log > 12 do table.remove(log, 1) end
    MapProbeDB.city = log[#log]
end

SLASH_MAPPROBE1 = "/mapprobe"
SlashCmdList.MAPPROBE = function(msg)
    msg = (msg or ""):lower()
    if msg:find("city") then
        CityReport()
        pcall(StoreCity, "manual")
        return
    end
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
```

</details>

<details>
<summary>Raw captures — MapProbeDB.cityLog, 12 entries from the open above</summary>

```text
[22:59:34  ·  open+1.2]
map=2393 u=0.90177 v=0.33948 zoom=32.707 stitched=true autoSwitch=true
chain=947>13>2537>2395
  step1: 东部王国#13 in 947 rect=0.67454/1.07377/0.28170/0.73508 -> cx=0.5692 cy=0.1274
  step2: 奎尔萨拉斯#2537 in 13 rect=0.51500/0.78000/0.00000/0.35500 -> cx=0.2044 cy=0.3590
  step3: 永歌森林#2395 in 2537 rect=-0.03793/0.57208/0.22495/0.83499 -> cx=0.3972 cy=0.2197
  step4: GetMapInfoAtPosition(2395) is itself -> break
world=3840x2560 canvas=991x601 fitpx=0.234766
  947 S.Rect=0.00000/1.00000/0.00000/1.00000 fit=1.00 need=0.90(0.9) -> eligible
  13 S.Rect=0.67454/1.07377/0.28170/0.73508 fit=2.21 need=1.99(0.9) -> eligible
  2537 S.Rect=0.86055/1.00861/0.27996/0.44812 fit=5.95 need=5.35(0.9) -> eligible
  2395 S.Rect=0.85493/0.94525/0.31779/0.42037 fit=9.75 need=8.77(0.9) -> eligible
pick=2395 (map underneath is 2393)  OMP1|2393|0.90177|0.33948|32.71|947>13>2537>2395

[22:59:36  ·  SetMapID 2395]
map=2395 u=0.90177 v=0.33948 zoom=32.707 stitched=true autoSwitch=true
chain=947>13>2537>2395
  step1: 东部王国#13 in 947 rect=0.67454/1.07377/0.28170/0.73508 -> cx=0.5692 cy=0.1274
  step2: 奎尔萨拉斯#2537 in 13 rect=0.51500/0.78000/0.00000/0.35500 -> cx=0.2044 cy=0.3590
  step3: 永歌森林#2395 in 2537 rect=-0.03793/0.57208/0.22495/0.83499 -> cx=0.3972 cy=0.2197
  step4: GetMapInfoAtPosition(2395) is itself -> break
world=3840x2560 canvas=991x601 fitpx=0.234766
  947 S.Rect=0.00000/1.00000/0.00000/1.00000 fit=1.00 need=0.90(0.9) -> eligible
  13 S.Rect=0.67454/1.07377/0.28170/0.73508 fit=2.21 need=1.99(0.9) -> eligible
  2537 S.Rect=0.86055/1.00861/0.27996/0.44812 fit=5.95 need=5.35(0.9) -> eligible
  2395 S.Rect=0.85493/0.94525/0.31779/0.42037 fit=9.75 need=6.82(0.7) -> eligible
pick=2395 (map underneath is 2395)  OMP1|2395|0.90177|0.33948|32.71|947>13>2537>2395

[22:59:36  ·  open+3.0]
map=2395 u=0.90177 v=0.33948 zoom=32.707 stitched=true autoSwitch=true
chain=947>13>2537>2395
  step1: 东部王国#13 in 947 rect=0.67454/1.07377/0.28170/0.73508 -> cx=0.5692 cy=0.1274
  step2: 奎尔萨拉斯#2537 in 13 rect=0.51500/0.78000/0.00000/0.35500 -> cx=0.2044 cy=0.3590
  step3: 永歌森林#2395 in 2537 rect=-0.03793/0.57208/0.22495/0.83499 -> cx=0.3972 cy=0.2197
  step4: GetMapInfoAtPosition(2395) is itself -> break
world=3840x2560 canvas=991x601 fitpx=0.234766
  947 S.Rect=0.00000/1.00000/0.00000/1.00000 fit=1.00 need=0.90(0.9) -> eligible
  13 S.Rect=0.67454/1.07377/0.28170/0.73508 fit=2.21 need=1.99(0.9) -> eligible
  2537 S.Rect=0.86055/1.00861/0.27996/0.44812 fit=5.95 need=5.35(0.9) -> eligible
  2395 S.Rect=0.85493/0.94525/0.31779/0.42037 fit=9.75 need=6.82(0.7) -> eligible
pick=2395 (map underneath is 2395)  OMP1|2395|0.90177|0.33948|32.71|947>13>2537>2395

[22:59:38  ·  open+5.0]
map=2395 u=0.90169 v=0.33737 zoom=72.000 stitched=true autoSwitch=true
chain=947>13>2537>2395
  step1: 东部王国#13 in 947 rect=0.67454/1.07377/0.28170/0.73508 -> cx=0.5689 cy=0.1228
  step2: 奎尔萨拉斯#2537 in 13 rect=0.51500/0.78000/0.00000/0.35500 -> cx=0.2036 cy=0.3459
  step3: 永歌森林#2395 in 2537 rect=-0.03793/0.57208/0.22495/0.83499 -> cx=0.3959 cy=0.1982
  step4: GetMapInfoAtPosition(2395) is itself -> break
world=3840x2560 canvas=991x601 fitpx=0.234766
  947 S.Rect=0.00000/1.00000/0.00000/1.00000 fit=1.00 need=0.90(0.9) -> eligible
  13 S.Rect=0.67454/1.07377/0.28170/0.73508 fit=2.21 need=1.99(0.9) -> eligible
  2537 S.Rect=0.86055/1.00861/0.27996/0.44812 fit=5.95 need=5.35(0.9) -> eligible
  2395 S.Rect=0.85493/0.94525/0.31779/0.42037 fit=9.75 need=6.82(0.7) -> eligible
pick=2395 (map underneath is 2395)  OMP1|2395|0.90169|0.33737|72.00|947>13>2537>2395

[22:59:51  ·  SetMapID 2537]
map=2537 u=0.90179 v=0.34669 zoom=57.600 stitched=true autoSwitch=true
chain=947>13>2537
  step1: 东部王国#13 in 947 rect=0.67454/1.07377/0.28170/0.73508 -> cx=0.5692 cy=0.1433
  step2: 奎尔萨拉斯#2537 in 13 rect=0.51500/0.78000/0.00000/0.35500 -> cx=0.2046 cy=0.4038
  step3: GetMapInfoAtPosition(2537) is itself -> break
world=3840x2560 canvas=991x601 fitpx=0.234766
  947 S.Rect=0.00000/1.00000/0.00000/1.00000 fit=1.00 need=0.90(0.9) -> eligible
  13 S.Rect=0.67454/1.07377/0.28170/0.73508 fit=2.21 need=1.99(0.9) -> eligible
  2537 S.Rect=0.86055/1.00861/0.27996/0.44812 fit=5.95 need=4.16(0.7) -> eligible
pick=2537 (map underneath is 2537)  OMP1|2537|0.90179|0.34669|57.60|947>13>2537

[22:59:55  ·  SetMapID 2395]
map=2395 u=0.90009 v=0.36908 zoom=11.071 stitched=true autoSwitch=true
chain=947>13>2537>2395
  step1: 东部王国#13 in 947 rect=0.67454/1.07377/0.28170/0.73508 -> cx=0.5650 cy=0.1927
  step2: 奎尔萨拉斯#2537 in 13 rect=0.51500/0.78000/0.00000/0.35500 -> cx=0.1885 cy=0.5429
  step3: 永歌森林#2395 in 2537 rect=-0.03793/0.57208/0.22495/0.83499 -> cx=0.3712 cy=0.5212
  step4: GetMapInfoAtPosition(2395) is itself -> break
world=3840x2560 canvas=991x601 fitpx=0.234766
  947 S.Rect=0.00000/1.00000/0.00000/1.00000 fit=1.00 need=0.90(0.9) -> eligible
  13 S.Rect=0.67454/1.07377/0.28170/0.73508 fit=2.21 need=1.99(0.9) -> eligible
  2537 S.Rect=0.86055/1.00861/0.27996/0.44812 fit=5.95 need=5.35(0.9) -> eligible
  2395 S.Rect=0.85493/0.94525/0.31779/0.42037 fit=9.75 need=6.82(0.7) -> eligible
pick=2395 (map underneath is 2395)  OMP1|2395|0.90009|0.36908|11.07|947>13>2537>2395

[22:59:55  ·  SetMapID 2393]
map=2395 u=0.90009 v=0.36908 zoom=11.071 stitched=true autoSwitch=true
chain=947>13>2537>2395
  step1: 东部王国#13 in 947 rect=0.67454/1.07377/0.28170/0.73508 -> cx=0.5650 cy=0.1927
  step2: 奎尔萨拉斯#2537 in 13 rect=0.51500/0.78000/0.00000/0.35500 -> cx=0.1885 cy=0.5429
  step3: 永歌森林#2395 in 2537 rect=-0.03793/0.57208/0.22495/0.83499 -> cx=0.3712 cy=0.5212
  step4: GetMapInfoAtPosition(2395) is itself -> break
world=3840x2560 canvas=991x601 fitpx=0.234766
  947 S.Rect=0.00000/1.00000/0.00000/1.00000 fit=1.00 need=0.90(0.9) -> eligible
  13 S.Rect=0.67454/1.07377/0.28170/0.73508 fit=2.21 need=1.99(0.9) -> eligible
  2537 S.Rect=0.86055/1.00861/0.27996/0.44812 fit=5.95 need=5.35(0.9) -> eligible
  2395 S.Rect=0.85493/0.94525/0.31779/0.42037 fit=9.75 need=6.82(0.7) -> eligible
pick=2395 (map underneath is 2395)  OMP1|2395|0.90009|0.36908|11.07|947>13>2537>2395

[22:59:55  ·  open+1.2]
map=2395 u=0.90009 v=0.36908 zoom=11.071 stitched=true autoSwitch=true
chain=947>13>2537>2395
  step1: 东部王国#13 in 947 rect=0.67454/1.07377/0.28170/0.73508 -> cx=0.5650 cy=0.1927
  step2: 奎尔萨拉斯#2537 in 13 rect=0.51500/0.78000/0.00000/0.35500 -> cx=0.1885 cy=0.5429
  step3: 永歌森林#2395 in 2537 rect=-0.03793/0.57208/0.22495/0.83499 -> cx=0.3712 cy=0.5212
  step4: GetMapInfoAtPosition(2395) is itself -> break
world=3840x2560 canvas=991x601 fitpx=0.234766
  947 S.Rect=0.00000/1.00000/0.00000/1.00000 fit=1.00 need=0.90(0.9) -> eligible
  13 S.Rect=0.67454/1.07377/0.28170/0.73508 fit=2.21 need=1.99(0.9) -> eligible
  2537 S.Rect=0.86055/1.00861/0.27996/0.44812 fit=5.95 need=5.35(0.9) -> eligible
  2395 S.Rect=0.85493/0.94525/0.31779/0.42037 fit=9.75 need=6.82(0.7) -> eligible
pick=2395 (map underneath is 2395)  OMP1|2395|0.90009|0.36908|11.07|947>13>2537>2395

[22:59:57  ·  open+3.0]
map=2395 u=0.90919 v=0.35965 zoom=17.116 stitched=true autoSwitch=true
chain=947>13>2537>2395
  step1: 东部王国#13 in 947 rect=0.67454/1.07377/0.28170/0.73508 -> cx=0.5877 cy=0.1719
  step2: 奎尔萨拉斯#2537 in 13 rect=0.51500/0.78000/0.00000/0.35500 -> cx=0.2745 cy=0.4843
  step3: 永歌森林#2395 in 2537 rect=-0.03793/0.57208/0.22495/0.83499 -> cx=0.5122 cy=0.4252
  step4: GetMapInfoAtPosition(2395) is itself -> break
world=3840x2560 canvas=991x601 fitpx=0.234766
  947 S.Rect=0.00000/1.00000/0.00000/1.00000 fit=1.00 need=0.90(0.9) -> eligible
  13 S.Rect=0.67454/1.07377/0.28170/0.73508 fit=2.21 need=1.99(0.9) -> eligible
  2537 S.Rect=0.86055/1.00861/0.27996/0.44812 fit=5.95 need=5.35(0.9) -> eligible
  2395 S.Rect=0.85493/0.94525/0.31779/0.42037 fit=9.75 need=6.82(0.7) -> eligible
pick=2395 (map underneath is 2395)  OMP1|2395|0.90919|0.35965|17.12|947>13>2537>2395

[22:59:59  ·  open+5.0]
map=2395 u=0.89904 v=0.33877 zoom=72.000 stitched=true autoSwitch=true
chain=947>13>2537
  step1: 东部王国#13 in 947 rect=0.67454/1.07377/0.28170/0.73508 -> cx=0.5623 cy=0.1259
  step2: 奎尔萨拉斯#2537 in 13 rect=0.51500/0.78000/0.00000/0.35500 -> cx=0.1786 cy=0.3546
  step3: GetMapInfoAtPosition(2537) is itself -> break
world=3840x2560 canvas=991x601 fitpx=0.234766
  947 S.Rect=0.00000/1.00000/0.00000/1.00000 fit=1.00 need=0.90(0.9) -> eligible
  13 S.Rect=0.67454/1.07377/0.28170/0.73508 fit=2.21 need=1.99(0.9) -> eligible
  2537 S.Rect=0.86055/1.00861/0.27996/0.44812 fit=5.95 need=5.35(0.9) -> eligible
pick=2537 (map underneath is 2395)  OMP1|2395|0.89904|0.33877|72.00|947>13>2537

[23:00:01  ·  SetMapID 2537]
map=2537 u=0.89466 v=0.34149 zoom=36.438 stitched=true autoSwitch=true
chain=947>13>2537
  step1: 东部王国#13 in 947 rect=0.67454/1.07377/0.28170/0.73508 -> cx=0.5514 cy=0.1319
  step2: 奎尔萨拉斯#2537 in 13 rect=0.51500/0.78000/0.00000/0.35500 -> cx=0.1372 cy=0.3715
  step3: GetMapInfoAtPosition(2537) is itself -> break
world=3840x2560 canvas=991x601 fitpx=0.234766
  947 S.Rect=0.00000/1.00000/0.00000/1.00000 fit=1.00 need=0.90(0.9) -> eligible
  13 S.Rect=0.67454/1.07377/0.28170/0.73508 fit=2.21 need=1.99(0.9) -> eligible
  2537 S.Rect=0.86055/1.00861/0.27996/0.44812 fit=5.95 need=4.16(0.7) -> eligible
pick=2537 (map underneath is 2537)  OMP1|2537|0.89466|0.34149|36.44|947>13>2537

[23:00:13  ·  manual]
map=2537 u=0.89934 v=0.34527 zoom=57.600 stitched=true autoSwitch=true
chain=947>13>2537
  step1: 东部王国#13 in 947 rect=0.67454/1.07377/0.28170/0.73508 -> cx=0.5631 cy=0.1402
  step2: 奎尔萨拉斯#2537 in 13 rect=0.51500/0.78000/0.00000/0.35500 -> cx=0.1815 cy=0.3950
  step3: GetMapInfoAtPosition(2537) is itself -> break
world=3840x2560 canvas=991x601 fitpx=0.234766
  947 S.Rect=0.00000/1.00000/0.00000/1.00000 fit=1.00 need=0.90(0.9) -> eligible
  13 S.Rect=0.67454/1.07377/0.28170/0.73508 fit=2.21 need=1.99(0.9) -> eligible
  2537 S.Rect=0.86055/1.00861/0.27996/0.44812 fit=5.95 need=4.16(0.7) -> eligible
pick=2537 (map underneath is 2537)  OMP1|2537|0.89934|0.34527|57.60|947>13>2537
```

</details>
