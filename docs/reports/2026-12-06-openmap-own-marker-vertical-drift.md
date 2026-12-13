**Title:** On a stitched zone map OpenMap's own waypoint marker is drawn at y × 1.1356 on Eastern Kingdoms (12.1.7, Stormwind #84)

## Summary

Client 12.1.7, OpenMap v0.8.16, world map on **Stormwind City (#84)** with the stitched map up. A user waypoint is drawn about **20 px below** the point its own coordinate maps to, and the gap grows the further down the map you go. HandyNotes' icons — ordinary Blizzard canvas pins — sit exactly on their coordinates (`0.00 px`).

The waypoint itself is exact: `C_Map.GetUserWaypoint()` returns `map 84, x = 0.733000, y = 0.168700`, the same point as the MapNotes node under it. So this is not rounding.

OpenMap draws the marker in its root/art space (`Anchor(u * W, v * H)`), and on Eastern Kingdoms that space is **1.1356× taller** than the canvas-normalised space every pin's 0..1 coordinate refers to. Screen position therefore comes out as `(x, y × 1.1356)`: zero at the top edge of the map, `y × 0.1356 × height` lower further down.

## Environment

- Client: 12.1.7 (Interface 120107), locale zhCN
- OpenMap: v0.8.16 (`OpenMap_Mainline.toc`); `Data/Retail` generated from build **12.1.5.70448**
- Map in front: Stormwind City **#84**, parent 13 (Eastern Kingdoms); the point is on continent 0 in yards
- Canvas: 1002×668 at scale 1.62903 (display 1276.81×851.21), zoom 1
- Other map addons: HandyNotes (+ MapNotes), RegionIcons, RegionIcons_HandyNotes, MapPinToTom. All of them draw through Blizzard's canvas (`AcquirePin` + `SetPosition`); none resizes or moves the canvas.

## Steps to reproduce

1. Open the world map on Stormwind City (#84) with OpenMap's stitched map up (`OpenMapAPI.IsStitched() == true`).
2. Set a user waypoint exactly on a MapNotes node — here node `73301687` at `0.7330 / 0.1687` (the portal ring). MapPinToTom writes it with `C_Map.SetUserWaypoint`, and the read-back matches.
3. Compare the MapNotes icon with OpenMap's gold waypoint diamond: the diamond is ~20 px lower.

## Expected

The diamond's centre at the waypoint's own position on the shown map: `0.7330 / 0.1687`.

## Actual

The diamond's centre at ≈ `0.7346 / 0.1927`.

## Evidence

A read-only probe addon records, in one snapshot: every pin's canvas position (`pin:GetPosition()`), the client's own conversion of the pin's node (`C_Map.GetWorldPosFromMapPos` → `C_Map.GetMapPosFromWorldPos`), the user waypoint, the canvas geometry and OpenMap's state. Nothing on the map is changed.

| Item | Value |
| --- | --- |
| `C_Map.GetUserWaypoint()` | map 84, x **0.733000**, y **0.168700** |
| `C_Map.GetUserWaypointPositionForMap(84)` | 0.7330 / 0.1687 |
| MapNotes node under it (`73301687`) | 0.7330 / 0.1687 |
| HandyNotes pin position − client conversion | **0.00 / 0.00 px** |
| Diamond centre (cursor on its centre, aim bias removed) | 0.7346 / **0.1927** |
| Predicted by the mechanism: `y × 1.1356` | **0.1916** |
| Difference | 0.0011 (≈0.9 px) |

Measured deltas: `Δx = +0.0016` (≈1.4 px, inside cursor aim noise), `Δy = +0.0240` (**20.4 px**).

Cursor accuracy: a control hover on the icon centre read 2.1 px / 2.9 px off its centre; that bias was subtracted before comparing. Raw hover on the diamond: `0.73249 / 0.18981`.

## Root cause

Two different normalised spaces are in play on the stitched map.

**1. Blizzard canvas pins are drawn at their 0..1 coordinate.** `MapCanvasPinMixin:ApplyPinPosition` puts a pin at `x, y` of the canvas. HandyNotes, RegionIcons(_HandyNotes) and Blizzard's own pins all live there; the probe shows them exactly on the client's conversion.

**2. OpenMap fits a map's art into the map's world rectangle with independent x and y scales:**

```lua
-- Map/Stitch.lua:446-452
local function Place(mapID)
	local aw, ah, layer = ArtSize(mapID)
	local l, r, t, b = S.Rect(mapID)
	if not aw or not l then return end
	return { left = l * W, top = t * H, sx = (r - l) * W / aw, sy = (b - t) * H / ah, layer = layer, mapID = mapID }
end
```

For a city `S.Rect()` comes from the yards ↔ world mapping (`Map/Stitch.lua:335-357`; Eastern Kingdoms' row is `Data/Retail/World.lua:133`). On that continent the mapping is anisotropic relative to the 1002×668 world canvas:

```
|bv| · H / (|bu| · W) = 1.634294843e-05 · 668 / (9.594000637e-06 · 1002) = 1.1356
```

so `sy / sx = 1.1356` and the art is drawn 13.6 % taller than the canvas-normalised space.

**3. OpenMap's own marks are placed in that root/art space, not in the canvas's 0..1 space:**

- waypoint marker — `Map/Nav.lua:425` `RefreshWaypoint()` → `S.AddPin(...)` → `Map/Stitch.lua:940` `pin.anchor = Anchor(u * W, v * H)` with `u, v = mod.ToWorld(mapID, x, y)`;
- player arrow — `Map/Stitch.lua:2484` `S.PlacePlayer()` uses the same `u * W, -v * H` conversion.

Their screen position is therefore `(x, y × sy/sx)` instead of `(x, y)`. The horizontal axis is unaffected (`sx` agrees with the canvas normalisation), which is what the measurement shows.

Magnitude on this map (display height 851.21 px): 19.5 px at `y = 0.1687` (measured 20.4), ≈58 px at `y = 0.5`, ≈115 px at the bottom edge. Always zero at the top edge.

## Suggested fix

Either space is fine, as long as OpenMap's own marks agree with the 0..1 positions the rest of the client — and every other addon — uses.

1. **Place OpenMap's marks in the canvas's normalised space** (smallest change, fixes the marker and the arrow together):

```lua
-- world point -> the shown map's 0..1, then position as Blizzard's canvas does
local hx, hy = mod.FromWorld(map:GetMapID(), u, v)
pin:SetPoint("CENTER", pinRoot, "TOPLEFT", hx * canvasW, -hy * canvasH)
```

2. **Or make the art placement isotropic** (`sx == sy`, centring the art in the rectangle) so root space and canvas space coincide. This also removes the 13.6 % vertical stretch of Eastern Kingdoms art on the stitched map, but a continent's tiles stop being yard-proportional — that looks like a design decision rather than a bug fix.

I would take (1) for the marks.

## Scope: the factor is per continent, and not always in the same direction

`S.Rect()` comes from the yards tables (`Data/Retail/World.lua`), so the same arithmetic applies to every continent — Eastern Kingdoms is just the one whose data sits this far off the canvas aspect. With `W, H = 1002, 668`, the same formula `|bv| · H / (|bu| · W)` gives:

| continent | factor | effect on OpenMap's own marks |
| --- | --- | --- |
| 0 Eastern Kingdoms | **1.1356** | drawn at `y × 1.136`, too low (measured here) |
| 1 Kalimdor | 0.998 | none |
| 530 Outland | 0.776 | drawn at `y × 0.776`, too high |
| 571 Northrend | 0.956 | slightly too high |
| 870 Pandaria | 1.000 | none |
| 1220 Draenor | 1.000 | none |

Only the Eastern Kingdoms row was measured in game (Stormwind). The others are the same formula applied to the shipped tables, and the derivation assumes a zone's art and the world art share an aspect ratio (for Stormwind that held to ≈1 px; a different per-zone art aspect would scale the factor accordingly).

So this is not a Stormwind quirk: on Eastern Kingdoms it affects every zone map, by an amount proportional to `y`.

## How to verify elsewhere

The drift is proportional to `y`, so a point lower on the same map moves further: `Δy = y × 0.1356 × canvas height` ≈ 58 px at `y = 0.5`, ≈ 115 px at the bottom edge, always 0 at the top edge. Setting a waypoint on a note lower down and comparing that note's icon with the marker reproduces it. The same check on a Kalimdor zone should show no drift; on an Outland zone the marker should sit *above* its icon.

## Notes

- Not a coordinate/precision problem: the waypoint is set and read back at the exact node coordinate. MapPinToTom only *prints* one decimal.
- Not the neighbour-region rectangles: HandyNotes pins converted by RegionIcons report `0.00 px` against the client's own conversion on this map.
- Explains the "icons look shifted up (or up-left), worse away from the top-left of the map" report: the art is 13.6 % taller than the space the coordinates live in, so pins drawn from those coordinates sit above the terrain.
- Probe is read-only: positions, the client's conversion, the waypoint, canvas and OpenMap state only; no `SetMapID`, no pins of anyone else's touched.

Filed: https://github.com/openmap-world/openmap/issues/673
