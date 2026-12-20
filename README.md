# NearbyMapNotes

**English** · [简体中文](README.zh-CN.md)

A World of Warcraft addon that adds HandyNotes and HandyNotes: MapNotes pins from the zones touching the one you look at. It is compatible with **Open Maps: Region Icons**: it runs on its own, and works alongside Region Icons when that is installed. On OpenMap's stitched world map it draws the zones around the one shown, on the same canvas.

## Background and credits

I hit the same problem myself: with HandyNotes: MapNotes installed, its icons disappear while panning or zooming OpenMap's stitched map. The same behavior had already been reported upstream by **Axejess** in [issue #578](https://github.com/openmap-world/openmap/issues/578), independently of me — I found it in my own game, and only then saw that report, which matched my repro. Since the fix belongs in a HandyNotes adapter rather than in Region Icons, I built this addon as **YJ2CS**.

NearbyMapNotes takes its design from **Open Maps: Region Icons**, published on CurseForge by **mager1794** (credited as **Dinoblankie + Claude** in the addon manifest). The rules for finding neighboring zones and projecting their pins onto the current map come from the upstream `Zones.lua` and related code. Parts of the implementation may be copied directly or adapted from Region Icons. [Original Region Icons project](https://www.curseforge.com/wow/addons/open-maps-region-icons)

**Compatible with Region Icons.** NearbyMapNotes finds neighboring zones and places their HandyNotes pins itself. When Region Icons is loaded, it works alongside it: Region Icons keeps its other icon sources, minimap and continent mode, while its own HandyNotes pass is switched off so nothing is drawn twice.

## What I added

- **Neighboring-zone pins through a dedicated provider.** The addon asks HandyNotes for each neighboring zone's icons and draws them itself: the zones touching the shown one are the continent's zones whose rectangle touches its own, and their points move through the client's map rectangles (or through OpenMap's view on the stitched map). HandyNotes keeps drawing the current map and continent views.
- **Region Icons compatible.** The addon draws the neighbour pins itself whether or not Region Icons is installed. With Region Icons present it turns off Region Icons' own pass on HandyNotes (and on MapNotes' waypoint provider) so nothing is drawn twice, and honours Region Icons' switches for this addon ("other addons' world map icons" / `/regionicons source NearbyMapNotes`).
- **Independent pin lifecycles.** A separate pin template and an isolated refresh keep a MapNotes refresh for one zone from clearing the current map's icons or pins already drawn for other neighbors.
- **Blizzard's own pins, bridged too (the two kinds the client really draws).** The client draws its area points of interest (portals, banks, the Lorewalker's apprentice, innkeepers, quartermasters) and its vignettes (treasures, rares, world events) for the map underneath only, so a city demoted to its zone lost them. The addon draws those two for the player's own map on the shown map, taking the atlas name and the position straight from the client (`C_AreaPoiInfo` / `C_VignetteInfo`), and skips anything the canvas already draws, so nothing doubles. The available-quest markers are bridged as well: the blue "!" of an important one (`importantavailablequesticon`, the atlas the client's own quest-offer provider draws) and the yellow "!" of an ordinary one (`QuestNormal`), from the quest lines it answers for the zone. Campaign, legendary, meta and daily markers are not redrawn - the game already draws them there, and a second copy only sits on top. Markers of quests already in the log, hidden ones and account-completed ones are left to the client, and world-quest markers are not redrawn either. `/nmn blizzard` turns it off.
- **HandyNotes appearance and interactions.** Neighboring pins use the HandyNotes profile's size and opacity, cap growth while zooming, and forward hover and click events to the original plugin. Pin creation avoids a protected mouse-passthrough call that could be blocked in combat.
- **MapNotes waypoint compatibility.** The addon skips Region Icons' neighboring-zone pass on MapNotes' current-map waypoint provider by default. That pass could request the missing `BlizzardWaypointPinTemplate` on Retail 12.1.7. It leaves source settings the user has already set alone, and isolates individual HandyNotes plugin errors during a refresh.
- **Retail support in both manifests.** Upstream's `.toc` declared only `## Interface: 16001` (WoW Forever). I extended it — in Region Icons' manifest and in the addon's — to `16001, 120100, 120105, 120107`, so neither addon is flagged out of date on Retail 12.x. The client I run and develop on is 12.1.7 (Interface `120107`).

## Region Icons compatibility

The addon does not need Region Icons: it draws HandyNotes' and MapNotes' neighbouring-zone icons itself. Installing Region Icons as well adds:

- **its other icon sources** for the neighbouring zones — Questie, TomTom, GatherMate2 and the other HereBeDragons addons, RareScanner, Blizzard's flight points, dungeon entrances and points of interest;
- **the minimap** — the next zone's icons show near a zone border, not only on the world map;
- **the continent mode** — every zone's icons on a continent map (off by default);
- **its switches** — `/regionicons` and `/regionicons sources`: one switch per surface and per source, with this addon listed among the sources, so any of it can be turned off without disabling the addon.

When Region Icons is running, NearbyMapNotes still draws the neighbouring zones itself. It switches off Region Icons' own pass on HandyNotes (and on MapNotes' current-map waypoint provider) so no icon is drawn twice, and honours Region Icons' switches for this addon: "other addons' world map icons" or `/regionicons source NearbyMapNotes` turns it off. Region Icons keeps providing its other sources, the minimap and the continent mode. `/nearbymapnotes` reports the provider state and how many icons the last refresh drew.

## Downloads

CurseForge: <https://www.curseforge.com/wow/addons/openmap-nearbymapnotes-extension-for-handynotes> (project 1855151).

The addon was renamed to **NearbyMapNotes** for v0.3.0. The v0.2.0 release still uses the former name, `RegionIcons_HandyNotes`. [GitHub Releases](https://github.com/YJ2CS/NearbyMapNotes/releases)

| Package | v0.2.0 download | NearbyMapNotes naming |
| --- | --- | --- |
| Addon only | `RegionIcons_HandyNotes-0.2.0.zip` | `NearbyMapNotes-<version>.zip` |
| Bundle with Region Icons | `OpenMaps_RegionIcons_HandyNotes-0.2.0.zip` | `OpenMaps_NearbyMapNotes-<version>.zip` |

Choose the addon-only package for standalone use or to keep your existing Region Icons installation. The bundle also includes the upstream `RegionIcons/` addon. [License](#license)

When upgrading from v0.1.0 or v0.2.0 to NearbyMapNotes, disable or remove the old `RegionIcons_HandyNotes/` addon before enabling `NearbyMapNotes/` to avoid duplicate pins.

## Installation

1. Install [HandyNotes](https://www.curseforge.com/wow/addons/handynotes), plus [HandyNotes: MapNotes](https://www.curseforge.com/wow/addons/mapnotes) for its map icons. [Open Maps: Region Icons](https://www.curseforge.com/wow/addons/open-maps-region-icons) is compatible; install it if you want its other sources (Questie, TomTom, rares, Blizzard's points of interest).
2. Copy the `NearbyMapNotes` folder into your client's `Interface/AddOns` directory and enable it. For the stitched map, install [OpenMap](https://github.com/openmap-world/openmap).
3. Open a zone map. `/nearbymapnotes` reports the provider state and how many icons the last refresh drew.

## License

All rights reserved — see [LICENSE](LICENSE). The addon may be installed and used in game; copying, modifying or redistributing it needs the copyright holder's written permission. Open Maps: Region Icons is not included here and remains under its own license.
