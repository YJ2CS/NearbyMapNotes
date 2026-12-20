# HandyNotes internals NearbyMapNotes relies on

NearbyMapNotes draws its own pins, but it gets the nodes and plugin callbacks from HandyNotes. Some of
that surface is documented plugin API; some is HandyNotes' own implementation. This file records every
dependency so a change on either side can be checked without reading `Core.lua` end to end, and so the
list can be handed to HandyNotes' maintainers if they make more of it private (the same exercise OpenMap
and Questie did in [openmap-world/openmap#773](https://github.com/openmap-world/openmap/issues/773)).

Line numbers are approximate; the symbol names are stable.

## Public / documented plugin API

| Interface | Where | Why |
| --- | --- | --- |
| `hn.plugins[name].GetNodes2(mapID, false)` | `DrawPlugin` (`Core.lua:943`) | Iterates a plugin's nodes: `coord, mapID, icon, scale, alpha`. The only node source used for modern plugins. |
| `handler.OnEnter(mapFileOrMapID, coord)` | `Tell` from `NearbyMapNotesPinMixin:OnMouseEnter` (`Core.lua:825`) | Hands the hover to the plugin so its tooltip appears. |
| `handler.OnLeave(mapFileOrMapID, coord)` | `Tell` from `OnMouseLeave` (`Core.lua:838`) | Closes the plugin's tooltip. |
| `handler.OnClick(button, isDown, mapFileOrMapID, coord)` | `Tell` from `OnMouseDown` / `OnMouseUp` (`Core.lua:846`, `850`) | Forwards clicks (waypoints, notes, etc.) to the plugin. |
| `hn.db.profile.icon_scale`, `icon_alpha` | `RefreshAllData` / `RefreshPlugin` (`Core.lua:1560`, `1736`) | Pin size and opacity follow HandyNotes' profile. |
| `hn.db.profile.enabledPlugins[name]` | `DrawPlugin`, `SwitchesChanged` | A plugin switched off in HandyNotes is not drawn and its pins are removed. |

## HandyNotes internals (not public API)

| Internal | Where | Why it is needed | If HandyNotes changes it |
| --- | --- | --- | --- |
| `LibStub("AceAddon-3.0"):GetAddon("HandyNotes", true)` | `HandyNotesAddon` (`Core.lua:80`) | Reaches the addon object (`plugins`, `db`, `WorldMapDataProvider`). | The addon cannot enumerate plugins or read settings. |
| `hn.WorldMapDataProvider`, `p.RefreshPlugin` | `HandyNotesProvider` (`Core.lua:86`); fallback in `DrawPlugin` (`Core.lua:948`) | Gate for installation and the legacy `GetNodes` iterator fallback. | Legacy plugins stop drawing; installation waits forever. |
| `hn.plugins[name]` table | `Pass`, `SwitchesChanged`, `DrawPlugin` | Enumerates the loaded plugins and their handlers. | Nothing can be drawn. |
| `hn.UpdateWorldMap`, `hn.UpdatePluginMap` via `hooksecurefunc` | `ns.Install` (`Core.lua:1965`, `1968`) | Redraw our nearby-zone pins when HandyNotes reports a change; the plugin name is used to redraw one plugin only. | Our pins go stale until the map is reopened or `/nmn redraw`. |
| `p:RefreshPlugin(view, pluginName)` (legacy fallback only) | `DrawPlugin` (`Core.lua:948`) | Plugins still on the legacy `GetNodes` iterator need HandyNotes' own mapFile/level translation. | Legacy plugins stop drawing on nearby zones. |
| `RefreshPlugin` cleanup contract (`RemovePin` by template and plugin name) | Comment at the top of `Core.lua`; `StandMap`/`Sink` (`Core.lua:871`) | HandyNotes' own refresh removes every `HandyNotesWorldMapPinTemplate` pin of the plugin; we acquire pins under `NearbyMapNotesPinTemplate` and make `RemovePin` a no-op during passes so neighbours do not clear each other. | If the template/cleanup rule changes, our own-template isolation still holds; if `AcquirePin`/`GetMapID` stop being called on the map object passed as `view:GetMap()`, `StandMap` breaks. |
| `view:GetMap():AcquirePin` / `GetMapID` | `StandMap`, `Sink` (`Core.lua:871-930`) | Runs a plugin against a stand-in map whose `GetMapID()` answers the neighbour's map, without touching the real canvas until placement. | A plugin calling another canvas method on the map would need a proxy entry. |
| `HandyNotes_MapNotes*DB` globals | `MapNotesDb` (`Core.lua:975`) | Reads MapNotes' own switches (`activate.HideMapNote`, `showZone*`, `showContinent*`, `ZoneMap`, `Continent`, `DungeonMap`, `CosmosMap`, `Azeroth`) because MapNotes hides its layer without telling HandyNotes. | MapNotes' corner button would not hide our bridged pins. |
| `Krowi_WorldMapButtons1..20` `OnClick` | `HookMapButtons` (`Core.lua:1883`) | MapNotes' corner button changes its settings without asking HandyNotes to refresh; the hook triggers our redraw. | Toggling MapNotes' button leaves stale nearby pins until the next HandyNotes update. |
| Plugin names `"MapNotes"`, `"HandyNotes_Midnight"` | `NOT_PER_ZONE`, `MapNotesShownFor`, probe code | Special handling for MapNotes' hide switch and probe labels. | Only the special case / probe labels stop matching; normal plugins unaffected. |

## Related Blizzard-side dependencies

These are client APIs, not HandyNotes internals, but they sit next to the above:

- `WorldMapFrame:AddDataProvider(provider)` (`Core.lua:1945`) — public MapCanvas API.
- `map:AcquirePin`, `map:EnumeratePinsByTemplate`, `map:RemovePin`, `map:RemoveAllPinsByTemplate` — MapCanvas API used when drawing on Blizzard's canvas.
- `WorldMapFrame:GetMapID()` — the map underneath the stitched view, used for placement and probes.

## What would remove these dependencies

HandyNotes exposing a read-only per-map node list (plugin name, mapID, coord, icon, scale, alpha) plus the
existing `OnEnter`/`OnLeave`/`OnClick` callbacks would let NearbyMapNotes drop `StandMap`, the
`AcquirePin` interception and the `UpdatePluginMap`/`UpdateWorldMap` hooks. This is the same shape Questie
proposed to OpenMap in #773: data and callbacks in one place, each addon renders its own frames.
