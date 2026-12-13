**Title:** Opening the world map inside Firelands shows Dalaran (12.1.7): the Firelands entry's map ID is resolved by zone name to map 125

## Summary

On client 12.1.7 with OpenMap v0.8.16, opening the world map inside the Firelands raid always ends on **Dalaran (#125)** instead of **Firelands (#367)**. On every open, Blizzard's `WorldMapMixin:OnShow` correctly sets 367 first, and 0.1 s later OpenMap's dungeon branch (`Dungeons.lua:2778`) sets 125.

## Environment

- Client: 12.1.7 (Interface 120107), locale zhCN
- OpenMap: v0.8.16, `OpenMap_Mainline.toc` (`## Interface: 120105`); `Data/Retail/*` generated from build **12.1.5.70448**
- Reproduced out of combat and in combat (identical)
- No Dungeon Journal / NeedRoll addons installed

## Steps to reproduce

1. Enter the Firelands raid (instanceID 720, difficulty 15 / 英雄).
2. Open the world map (M).

## Expected

The Firelands map (uiMapID 367 on this client).

## Actual

The Dalaran map (uiMapID 125, parent 127).

## Evidence

A read-only probe addon hooks `WorldMapFrame:SetMapID` (`hooksecurefunc`) and logs the call stack. The same pair of calls happened on 5 consecutive opens; this is one of them (22:40:08):

```
SET SetMapID(367) -> shown=火焰之地#367(type=4,parent=198)
    stack: [C]: in function 'SetMapID'
           Interface/AddOns/Blizzard_WorldMap/Blizzard_WorldMap.lua:382 (WorldMapMixin:OnShow)
           ...
           [C]: in function 'HandleUserActionToggleSelf'
           Blizzard_WorldMap.lua:1414 in function 'ToggleWorldMap'

SET SetMapID(125) -> shown=达拉然#125(type=4,parent=127)
    stack: [C]: in function 'fn'
           Interface/AddOns/OpenMap/Map/WorldMap.lua:332
           Interface/AddOns/OpenMap/Map/WorldMap.lua:1988 in function 'OpenMap'
           Interface/AddOns/OpenMap/Map/Dungeons.lua:2778
```

Game state at the moment of the second call:

```
best        = 火焰之地#367(type=4,parent=198)
displayable = 火焰之地#367(type=4,parent=198)
fallback    = 艾泽拉斯#947(type=1,parent=946)
instance    = 火焰之地/raid  instanceID=720  difficulty=15 (英雄)
playerPos   = nil   (inside the instance)
```

`C_Map.GetBestMapForUnit("player")` and `MapUtil.GetDisplayableMapForPlayer()` both return 367: the client already knows the correct map. OpenMap then overrides it.

## Root cause

`OpenMap/Map/Dungeons.lua`:

```lua
-- line 94
local function BaseMap(inst)
    local real = GetRealZoneText and inst[1] > 0 and Safe.Call(GetRealZoneText, inst[1])
    local id = (real and real ~= "" and S.InstanceMap(real)) or S.InstanceMap(inst[2])
    ...
```

- `InstanceHere()` (line 2566) matches the instance ID from `GetInstanceInfo()` (720 here) against the first field of `Places.instances`. For most instances that number is also the uiMapID, so the two concepts are conflated without anyone noticing.
- `Data/Retail/Places.lua` line 67 still lists Firelands as map `720` (data built from 12.1.5): `{ 1, 3980.6, -2924.8, { { 720, "Firelands", true, 35, 35 } } }`.
- On this 12.1.7 client Firelands' uiMapID is **367**, not 720. Passing 720 to `GetRealZoneText()` returns a zone name that `S.InstanceMap()` (`Stitch.lua:802`) resolves to **125 (达拉然)** rather than Firelands.
- `DungeonMap()` (line 118) therefore returns 125, and line 2778 runs `S.OpenMap(125)`.

So the visible symptom is the last step of a chain that starts with an instance/map ID mismatch between the shipped data (12.1.5) and the client (12.1.7), plus an unvalidated name lookup.

## Suggested fix

1. Regenerate `Data/Retail` from the 12.1.7 tables, and keep the *instance match key* and the *uiMapID* as separate fields when they differ.
2. Harden `BaseMap()` so a name lookup can never return a map that is not the instance you are in. One option, which also covers renamed/re-numbered instances:

```lua
-- the map the player is actually on, when it is the instance's own map
local best = Safe.Call(C_Map.GetBestMapForUnit, "player")
local info = best and C_Map.GetMapInfo(best)
if info and info.mapType == Enum.UIMapType.Dungeon then return best end
```

(On WoW Forever, dungeon maps don't exist, so `best` is not a Dungeon map and the existing path runs unchanged.)

Alternatively, validate the resolved map before returning it (e.g. require that it is the map the player is standing on for the instance being entered).

## Workaround

OpenMap menu → Dungeons → turn off **"Dungeon maps inside dungeons"** (`OpenMapDB.worldmap.dungeonInside = false`). `Dungeons.lua:2772` then returns early and Blizzard's 367 stays on screen. OpenMap's own in-game hint names exactly this switch.

## Notes

- Not another addon: no other addon calls `SetMapID` anywhere in the trace; the override happens entirely inside OpenMap (`Dungeons.lua:2778` → `WorldMap.lua:1988`).
- Not the combat issue fixed in v0.8.17: the behaviour is identical out of combat.
- I can provide the probe addon and the full `/mapprobe` log if useful.
