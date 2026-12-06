# RegionIcons_HandyNotes

**English** · [简体中文](README.zh-CN.md)

A World of Warcraft companion addon that adds HandyNotes and HandyNotes: MapNotes pins from neighboring zones to the world map through Region Icons. It works with OpenMap's stitched world map when Region Icons' OpenMap and addon sources are enabled.

## Background and credits

I first noticed that HandyNotes: MapNotes icons could disappear while panning or zooming in OpenMap. I reported the behavior on the OpenMap tracker as **Axejess**, then built this companion as **YJ2CS**. [Original compatibility report (#578)](https://github.com/openmap-world/openmap/issues/578)

This work builds on **Open Maps: Region Icons** by **mager1794** on CurseForge (credited as **Dinoblankie + Claude** in the addon manifest). Region Icons provides the neighboring-zone discovery and pin placement. This companion supplies the HandyNotes and MapNotes adapter and uses Region Icons as a separately installed dependency. [Original Region Icons project](https://www.curseforge.com/wow/addons/open-maps-region-icons)

## What I added

- **Neighboring-zone pins through a dedicated provider.** The companion asks HandyNotes for each neighboring zone's icons and hands their placement to Region Icons. HandyNotes continues drawing the current map and continent views.
- **Independent pin lifecycles.** A separate pin template and an isolated refresh keep a MapNotes refresh for one zone from clearing the current map's icons or pins already drawn for other neighbors.
- **HandyNotes appearance and interactions.** Neighboring pins use the HandyNotes profile's size and opacity, cap growth while zooming, and forward hover and click events to the original plugin. Pin creation avoids a protected mouse-passthrough call that could be blocked in combat.
- **MapNotes waypoint compatibility.** The companion skips Region Icons' neighboring-zone pass on MapNotes' current-map waypoint provider by default. That pass could request the missing `BlizzardWaypointPinTemplate` on Retail 12.1.7. The companion preserves explicit source settings and isolates individual HandyNotes plugin errors during refresh.

## Installation

1. Install [Open Maps: Region Icons](https://www.curseforge.com/wow/addons/open-maps-region-icons) and [HandyNotes](https://www.curseforge.com/wow/addons/handynotes) for your client. Install [HandyNotes: MapNotes](https://www.curseforge.com/wow/addons/mapnotes) for its map icons.
2. Copy the `RegionIcons_HandyNotes` folder into your client's `Interface/AddOns` directory and enable it. To use the stitched map, install [OpenMap](https://github.com/openmap-world/openmap) and enable the OpenMap and addon sources in Region Icons.
3. Open a zone map. Run `/riconshn` for the companion provider status and the last neighboring-zone pin count. Run `/regionicons sources` to inspect Region Icons' source settings.

## License

All rights reserved — see [LICENSE](LICENSE). The addon may be installed and used in game; copying, modifying or redistributing it needs the copyright holder's written permission. Open Maps: Region Icons is not included here and remains under its own license.
