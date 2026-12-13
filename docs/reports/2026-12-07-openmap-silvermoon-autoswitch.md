# OpenMap: opening the map in Silvermoon replaces the city map with Eversong (12.1.7, v0.8.16)

Evidence gathered with a read-only probe (`tools/MapProbe`, installed copy under
`_retail_/Interface/AddOns/MapProbe`). Nothing was written to OpenMap's state; the probe only reads
`C_Map.*`, `OpenMap.MapStitch` and the view, and files a text snapshot into its SavedVariables.

## Symptom

Standing in Silvermoon City (uiMap 2393, a child of Eversong Woods 2395), opening the world map shows
the city for about two seconds and then switches itself to Eversong. Zooming in does not bring the city
back (seen at zoom 72.0 as well).

## Timeline (one open, `MapProbeDB.cityLog`, tag in brackets)

```
22:59:16  PLAYER_ENTERING_WORLD     best map = 银月城 2393, player on it
22:59:33  MapCanvas.MapSet 2393     Blizzard opens the city (correct)
22:59:34  snapshots +0..+1.5s       shown = 银月城 2393
22:59:35  MapCanvas.MapSet 2395     OpenMap switches to Eversong (~2 s after the open)
22:59:36  snapshot +3.0s            shown = 永歌森林 2395, best map still 2393
22:59:54  reopen                    MapSet 2393 -> MapSet 2395 within the same second
```

## What PickMap computed at that moment

```
map=2393 u=0.90177 v=0.33948 zoom=32.707 stitched=true autoSwitch=true
chain=947>13>2537>2395                     -- the city is missing
  step1: 东部王国#13 in 947 rect=0.67454/1.07377/0.28170/0.73508 -> cx=0.5692 cy=0.1274
  step2: 奎尔萨拉斯#2537 in 13 rect=0.51500/0.78000/0.00000/0.35500 -> cx=0.2044 cy=0.3590
  step3: 永歌森林#2395 in 2537 rect=-0.03793/0.57208/0.22495/0.83499 -> cx=0.3972 cy=0.2197
  step4: C_Map.GetMapInfoAtPosition(2395, 0.3972, 0.2197) returns 2395 itself -> break
world=3840x2560 canvas=991x601 fitpx=0.234766
pick=2395 (map underneath is 2393)
```

So `ChainAt` never reaches the city: at the view centre the client answers with the zone itself.

## The city's rectangle is fine

- `C_Map.GetMapRectOnMap(2393, 2395)` = `0.36955 / 0.66763 / 0.06240 / 0.36044` (not nil).
- `C_Map.GetMapInfoAtPosition(2395, 0.51, 0.205)` (the rectangle's centre) returns **2393**.
- The failing point `(0.3972, 0.2197)` is inside that rectangle as well, yet returns **2395**.

So the client's position lookup and its rectangle disagree near the rectangle's west edge: the city is
not reported there. Whatever the reason, `ChainAt` loses the city, and `CITY_EDGE` (the 25 % band) is not
involved: the view centre sits at the city's centre in the earlier report (`cx=0.471, cy=0.478`) and the
chain still drops it.

## Why it is user-visible

`C_Map.GetBestMapForUnit("player")` is 2393 throughout. OpenMap replaces a correct map with its parent,
and does so from the view centre of the view it restored, not from where the player stands.

## Suggested fix

```lua
-- PickMap (Map/WorldMap.lua:689): the map the player is on outranks the chain's zone
local best = Safe.Call(C_Map.GetBestMapForUnit, "player")
if best and best ~= pick and Stitchable(best) then pick = best end
```

or, in `ChainAt`, when the point is inside a city's rectangle but `GetMapInfoAtPosition` answers with its
zone, take the city from `GetBestMapForUnit` (or from the rectangle) instead of breaking.

## Reproduction

Stand anywhere inside Silvermoon, open the world map, wait two seconds: 2393 becomes 2395. Probe output
for any opening (tag `open+3.0`) carries the whole decision.
