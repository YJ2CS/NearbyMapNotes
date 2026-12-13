Measurements on 12.1.7 (OpenMap v0.8.16), taken with a read-only probe that only reads `C_Map.*` and OpenMap's own view — nothing in OpenMap's state was changed.

**Timeline** (one map open, player standing in Silvermoon):

```
22:59:16  PLAYER_ENTERING_WORLD   best map = 银月城 2393
22:59:33  MapCanvas.MapSet 2393   Blizzard opens the city - correct
22:59:34  +0 .. +1.5 s            shown = 银月城 2393
22:59:35  MapCanvas.MapSet 2395   OpenMap switches it to Eversong
22:59:36  +3.0 s                  shown = 永歌森林 2395, best map still 2393
```

What `PickMap` (Map/WorldMap.lua:689) computed two seconds after the open:

```
map=2393 u=0.90177 v=0.33948 zoom=32.707 stitched=true autoSwitch=true
chain=947>13>2537>2395            <- the city is not in the chain
  step3: 永歌森林#2395 in 2537 rect=-0.03793/0.57208/0.22495/0.83499 -> cx=0.3972 cy=0.2197
  step4: C_Map.GetMapInfoAtPosition(2395, 0.3972, 0.2197) returns 2395 itself -> break
pick=2395 (map underneath is 2393)
```

The city's rectangle itself is fine:

- `C_Map.GetMapRectOnMap(2393, 2395)` = `0.36955 / 0.66763 / 0.06240 / 0.36044`
- `C_Map.GetMapInfoAtPosition(2395, 0.51, 0.205)` (the rectangle's centre) returns **2393**
- the failing point `(0.3972, 0.2197)` is inside that rectangle too, yet the client answers **2395**

So near the west edge of the city's rectangle the client's position lookup does not report the city, `ChainAt` stops at the zone, and `PickMap` has nothing deeper to choose. `CITY_EDGE` is not the cause: with the view centre at the centre of the city's rectangle (`cx=0.471, cy=0.478`) the city is dropped all the same.

Meanwhile `C_Map.GetBestMapForUnit("player")` is 2393 the whole time, so OpenMap replaces a correct map with its parent. Zooming does not help - it is still 2395 at zoom 72.

Two changes would stop it:

```lua
-- PickMap: the map the player is on outranks whatever the chain's zone is
local best = Safe.Call(C_Map.GetBestMapForUnit, "player")
if best and best ~= pick and Stitchable(best) then pick = best end
```

or, in `ChainAt`, when the point is inside a city's rectangle but `GetMapInfoAtPosition` answers with its zone, take the city from `GetBestMapForUnit` (or from the rectangle) instead of breaking.

Repro: stand in Silvermoon, open the world map, wait two seconds. I can paste the raw probe log if that helps.
