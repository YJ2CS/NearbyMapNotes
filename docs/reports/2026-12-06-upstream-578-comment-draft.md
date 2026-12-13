**Status:** draft — not posted. Post to <https://github.com/openmap-world/openmap/issues/578> only after
the renamed addon has been verified in game (see `docs/MAINTAINING.md`, release checklist).

**Context:** issue #578 reports HandyNotes: MapNotes icons disappearing on OpenMap's stitched map while
panning or zooming. The addon this repository publishes grew out of that symptom; the maintainer should
know it exists, that its code may be copied or adapted, and that it no longer depends on Region Icons.

---

Follow-up on the same symptom: I wrote a small addon that draws HandyNotes' and HandyNotes: MapNotes'
icons for the zones touching the one shown — the case in this issue, where MapNotes' pins vanish while
panning or zooming on the stitched map.

It was written to sit next to Region Icons, but it no longer depends on it: the neighbour rule and the
placement are its own copies of what `Zones.lua` does (the continent's zones whose rectangles touch the
shown one; points moved through `C_Map`'s rectangles, or through OpenMap's view on the stitched map,
past the shown map's own 0-1). With Region Icons running it still lets Region Icons run its provider
once per neighbour, so nothing is drawn twice.

The maintainer is welcome to copy or adapt any of it — and it now runs without Region Icons at all,
which may be the more useful shape for upstream: <https://github.com/YJ2CS/NearbyMapNotes>

Two things in it that took the most work, in case they help here:

- the pins need their own template and a refresh that survives the neighbours: HandyNotes'
  `RefreshPlugin` removes every pin named `HandyNotesWorldMapPinTemplate` for the plugin before
  drawing, which is what made MapNotes' icons disappear on each neighbouring pass;
- `SetPassThroughButtons` is protected in combat — leaving it empty is enough, Blizzard's
  `CheckMouseButtonPassthrough` runs right after `OnAcquired`;
- on 12.1.7 MapNotes' waypoint provider asks for `BlizzardWaypointPinTemplate`, which the client no
  longer has, so that provider's neighbouring pass ends in an error; leaving its pass off avoids it.
