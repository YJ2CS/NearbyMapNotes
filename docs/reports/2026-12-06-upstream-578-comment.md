Follow-up on the same symptom. I wrote an addon that draws HandyNotes' and HandyNotes: MapNotes' icons for the zones touching the one shown — the case in this issue, where MapNotes' pins vanish while panning or zooming on the stitched map.

It started as a companion to Region Icons, but it no longer depends on it: it finds the touching zones and places their points itself (the continent's zones whose rectangles touch the shown one; points moved through `C_Map`'s rectangles, or through OpenMap's view on the stitched map, past the shown map's own 0-1). When Region Icons is loaded it still lets Region Icons run its provider once per neighbour, so nothing is drawn twice.

**The code is free to copy or adapt** — permission is given for this repository to be reused however is useful here, attribution appreciated but not required. Ready-to-install builds are in the release as well:

- addon only: <https://github.com/YJ2CS/NearbyMapNotes/releases/latest/download/NearbyMapNotes-0.3.0.zip>
- with Region Icons bundled: <https://github.com/YJ2CS/NearbyMapNotes/releases/latest/download/OpenMaps_NearbyMapNotes-0.3.0.zip>

Source, with the mock-host tests used for it: <https://github.com/YJ2CS/NearbyMapNotes>

Three things in it that took the most work, in case they help here:

- the pins need their own template and a refresh that survives the neighbours: HandyNotes' `RefreshPlugin` removes every pin named `HandyNotesWorldMapPinTemplate` for the plugin before drawing, which is what made MapNotes' icons disappear on each neighbouring pass;
- `SetPassThroughButtons` is protected in combat — leaving it empty is enough, Blizzard's `CheckMouseButtonPassthrough` runs right after `OnAcquired`;
- on 12.1.7 MapNotes' waypoint provider asks for `BlizzardWaypointPinTemplate`, which the client no longer has, so that provider's neighbouring pass ends in an error; leaving that provider's pass off avoids it.
