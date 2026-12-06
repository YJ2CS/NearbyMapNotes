# RegionIcons_HandyNotes

**English** · [简体中文](README.zh-CN.md)

A World of Warcraft addon that adds HandyNotes and HandyNotes: MapNotes pins from the zones touching the one you look at. It runs on its own, and works alongside **Open Maps: Region Icons** when that is installed; on OpenMap's stitched world map it draws the zones around the one shown, on the same canvas.

## Background and credits

I hit the same problem myself: with HandyNotes: MapNotes installed, its icons disappear while panning or zooming OpenMap's stitched map. The same behavior had already been reported upstream by **Axejess** in [issue #578](https://github.com/openmap-world/openmap/issues/578), independently of me — I found it in my own game, and only then saw that report, which matched my repro. Since the fix belongs in a HandyNotes adapter rather than in Region Icons, I built this companion as **YJ2CS**.

This work builds on **Open Maps: Region Icons** by **mager1794** on CurseForge (credited as **Dinoblankie + Claude** in the addon manifest): the neighbouring-zone rule and the placement are the ones its `Zones.lua` uses, reimplemented here so the addon does not need it installed. When Region Icons is running it runs this addon's provider once per neighbour, as it does for every provider, and the addon leaves both jobs to it. [Original Region Icons project](https://www.curseforge.com/wow/addons/open-maps-region-icons)

## What I added

- **Neighboring-zone pins through a dedicated provider.** The addon asks HandyNotes for each neighboring zone's icons and draws them itself: the zones touching the shown one are the continent's zones whose rectangle touches its own, and their points move through the client's map rectangles (or through OpenMap's view on the stitched map). HandyNotes keeps drawing the current map and continent views.
- **No Region Icons required.** Installed without it, the addon runs the neighbour pass itself; installed with it, the addon steps back and lets Region Icons run its provider per neighbour, so the two never draw the same icon twice.
- **Independent pin lifecycles.** A separate pin template and an isolated refresh keep a MapNotes refresh for one zone from clearing the current map's icons or pins already drawn for other neighbors.
- **HandyNotes appearance and interactions.** Neighboring pins use the HandyNotes profile's size and opacity, cap growth while zooming, and forward hover and click events to the original plugin. Pin creation avoids a protected mouse-passthrough call that could be blocked in combat.
- **MapNotes waypoint compatibility.** The companion skips Region Icons' neighboring-zone pass on MapNotes' current-map waypoint provider by default. That pass could request the missing `BlizzardWaypointPinTemplate` on Retail 12.1.7. The companion preserves explicit source settings and isolates individual HandyNotes plugin errors during refresh.
- **Retail support in both manifests.** Upstream's `.toc` declared only `## Interface: 16001` (WoW Forever). I extended it — in Region Icons' manifest and in the companion's — to `16001, 120100, 120105, 120107`, so neither addon is flagged out of date on Retail 12.x. The client I run and develop on is 12.1.7 (Interface `120107`).

## Region Icons is optional

The addon does not need Region Icons: it draws HandyNotes' and MapNotes' neighbouring-zone icons itself. Installing Region Icons as well adds:

- **its other icon sources** for the neighbouring zones — Questie, TomTom, GatherMate2 and the other HereBeDragons addons, RareScanner, Blizzard's flight points, dungeon entrances and points of interest;
- **the minimap** — the next zone's icons show near a zone border, not only on the world map;
- **the continent mode** — every zone's icons on a continent map (off by default);
- **its switches** — `/regionicons` and `/regionicons sources`: one switch per surface and per source, with this addon listed among the sources, so any of it can be turned off without disabling the addon.

When Region Icons is running, the addon hands it the neighbour passes (it runs every provider once per touching zone and moves the pins it acquires) and leaves Region Icons' own pass on HandyNotes off, so no icon is ever drawn twice. Without it, the addon applies the same rule and the same placement itself. `/riconshn` says which of the two is drawing.

## Downloads

Two zips per release:

| Zip | Contents | Use when |
| --- | --- | --- |
| `OpenMaps_RegionIcons_HandyNotes-X.zip` | `RegionIcons/` **and** `RegionIcons_HandyNotes/` | one unzip into `Interface/AddOns` gives the addon and Region Icons together |
| `RegionIcons_HandyNotes-X.zip` | `RegionIcons_HandyNotes/` only | Region Icons comes from CurseForge already, or is not wanted |

`RegionIcons/` is the upstream addon by its own author — see [License](#license).

## Installation

1. Install [HandyNotes](https://www.curseforge.com/wow/addons/handynotes), plus [HandyNotes: MapNotes](https://www.curseforge.com/wow/addons/mapnotes) for its map icons. [Open Maps: Region Icons](https://www.curseforge.com/wow/addons/open-maps-region-icons) is optional; install it if you want its other sources (Questie, TomTom, rares, Blizzard's points of interest).
2. Copy the `RegionIcons_HandyNotes` folder into your client's `Interface/AddOns` directory and enable it. For the stitched map, install [OpenMap](https://github.com/openmap-world/openmap).
3. Open a zone map. `/riconshn` reports the provider and whether the neighbour passes run here or through Region Icons.

## License

All rights reserved — see [LICENSE](LICENSE). The addon may be installed and used in game; copying, modifying or redistributing it needs the copyright holder's written permission. Open Maps: Region Icons is not included here and remains under its own license.
