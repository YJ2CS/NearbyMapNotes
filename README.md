# RegionIcons_HandyNotes

**English** · [简体中文](README.zh-CN.md)

A World of Warcraft companion addon that adds HandyNotes and HandyNotes: MapNotes pins from neighboring zones to the world map through Region Icons. It works with OpenMap's stitched world map when Region Icons' OpenMap and addon sources are enabled.

## Background and credits

I hit the same problem myself: with HandyNotes: MapNotes installed, its icons disappear while panning or zooming OpenMap's stitched map. The same behavior had already been reported upstream by **Axejess** in [issue #578](https://github.com/openmap-world/openmap/issues/578), independently of me — I found it in my own game, and only then saw that report, which matched my repro. Since the fix belongs in a HandyNotes adapter rather than in Region Icons, I built this companion as **YJ2CS**.

This work builds on **Open Maps: Region Icons** by **mager1794** on CurseForge (credited as **Dinoblankie + Claude** in the addon manifest). Region Icons provides the neighboring-zone discovery and pin placement. This companion supplies the HandyNotes and MapNotes adapter and uses Region Icons as a separately installed dependency. [Original Region Icons project](https://www.curseforge.com/wow/addons/open-maps-region-icons)

## What I added

- **Neighboring-zone pins through a dedicated provider.** The companion asks HandyNotes for each neighboring zone's icons and hands their placement to Region Icons. HandyNotes continues drawing the current map and continent views.
- **Independent pin lifecycles.** A separate pin template and an isolated refresh keep a MapNotes refresh for one zone from clearing the current map's icons or pins already drawn for other neighbors.
- **HandyNotes appearance and interactions.** Neighboring pins use the HandyNotes profile's size and opacity, cap growth while zooming, and forward hover and click events to the original plugin. Pin creation avoids a protected mouse-passthrough call that could be blocked in combat.
- **MapNotes waypoint compatibility.** The companion skips Region Icons' neighboring-zone pass on MapNotes' current-map waypoint provider by default. That pass could request the missing `BlizzardWaypointPinTemplate` on Retail 12.1.7. The companion preserves explicit source settings and isolates individual HandyNotes plugin errors during refresh.
- **Retail support in both manifests.** Upstream's `.toc` declared only `## Interface: 16001` (WoW Forever). I extended it — in Region Icons' manifest and in the companion's — to `16001, 120100, 120105, 120107`, so neither addon is flagged out of date on Retail 12.x. The client I run and develop on is 12.1.7 (Interface `120107`).

## Downloads

Release zips contain both folders, `RegionIcons/` and `RegionIcons_HandyNotes/`: unzip them into `Interface/AddOns` and the two are ready. `RegionIcons/` is the upstream addon by its own author — see [License](#license). If you keep it installed from CurseForge instead, take `RegionIcons_HandyNotes/` alone; it needs nothing else.

## Installation

1. Install [Open Maps: Region Icons](https://www.curseforge.com/wow/addons/open-maps-region-icons) and [HandyNotes](https://www.curseforge.com/wow/addons/handynotes) for your client. Install [HandyNotes: MapNotes](https://www.curseforge.com/wow/addons/mapnotes) for its map icons.
2. Copy the `RegionIcons_HandyNotes` folder into your client's `Interface/AddOns` directory and enable it. To use the stitched map, install [OpenMap](https://github.com/openmap-world/openmap) and enable the OpenMap and addon sources in Region Icons.
3. Open a zone map. Run `/riconshn` for the companion provider status and the last neighboring-zone pin count. Run `/regionicons sources` to inspect Region Icons' source settings.

## License

All rights reserved — see [LICENSE](LICENSE). The addon may be installed and used in game; copying, modifying or redistributing it needs the copyright holder's written permission. Open Maps: Region Icons is not included here and remains under its own license.
