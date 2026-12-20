# Publishing NearbyMapNotes on CurseForge

Account creation has to be the author's own: CurseForge sign-up needs an email address you own, an
email-verification round, and your acceptance of their Terms of Service and the Author Agreement.
Nothing here can or should be done on your behalf, and the password should never pass through this
repository or a chat.

Once the account exists and you are logged in, the rest can be done in the browser — including
driving the project form, which is what this file prepares.

## Status

- Project created: **1855151** — <https://www.curseforge.com/wow/addons/openmap-nearbymapnotes-extension-for-handynotes>
  (preview while unapproved: `<url>/preview`)
- First file uploaded: **10077467**, `NearbyMapNotes-0.3.0.zip`, Release, Retail 12.1.7 + Forever 1.60.1
- Third-party distribution: **allowed** (the author's choice at creation)
- The project and its file are waiting for moderation; nothing is public until approved
- `X-Curse-Project-ID: 1855151` is in the `.toc` from this commit on, so it ships with the next file

## Before you start

- CurseForge authoring runs through Overwolf/Twitch sign-in; use the account you want to own the project.
- New projects and files go through moderation (usually minutes to a day).
- The project must not bundle third-party work you have no permission to redistribute. **Do not upload
  `OpenMaps_NearbyMapNotes-0.3.0.zip`**: it contains *Open Maps: Region Icons*, which is All Rights
  Reserved by its author. Upload **`NearbyMapNotes-0.3.0.zip`** only.

## Project fields

| Field | Value |
| --- | --- |
| Project name | NearbyMapNotes |
| Summary (max 255) | HandyNotes and MapNotes icons from the zones next door: on Blizzard's world map, on OpenMap's stitched map, near zone borders. No extra addon required. |
| Category | AddOns → Map & Minimap |
| Flavors / game versions | Retail (`12.1.7`, Interface `120107`) and Forever (`1.60.1`, Interface `16001`) — both are declared in the `.toc` |
| License | All Rights Reserved (matches `LICENSE`) |
| Links | Source: <https://github.com/YJ2CS/NearbyMapNotes> · Issues: <https://github.com/YJ2CS/NearbyMapNotes/issues> |
| Addon folder in the zip | `NearbyMapNotes/` at the archive root |

## Project description (paste as-is; the editor accepts basic HTML/Markdown)

HandyNotes and HandyNotes: MapNotes put their icons on one map at a time: the zone you are looking at.
The zone over the border stays blank, even the part of it you can see at the map's edge.

**NearbyMapNotes** draws those icons too. Every zone whose map touches the one you have open shows its
HandyNotes pins, tooltips and clicks included — on Blizzard's world map, on OpenMap's stitched map
(where the zones around the map underneath are already on the canvas), and near a zone border on the map.

It needs nothing but HandyNotes and is compatible with [Open Maps: Region Icons](https://www.curseforge.com/wow/addons/open-maps-region-icons):
install it too and you also get its other icon sources (Questie, TomTom, gatherers, RareScanner,
Blizzard's points of interest), its minimap coverage near borders and its continent mode. NearbyMapNotes
keeps drawing the neighbouring-zone HandyNotes pins itself; with Region Icons installed it switches off
Region Icons' own HandyNotes pass (and its MapNotes waypoint pass) so nothing is drawn twice, and honours
Region Icons' switches for this addon.

**Why it exists.** With HandyNotes: MapNotes on OpenMap's stitched map, its icons vanished while panning
or zooming — its own provider clears every pin it owns before drawing the next zone. Reported upstream
in [openmap-world/openmap#578](https://github.com/openmap-world/openmap/issues/578); the pins here live
in a template of their own, so a neighbouring zone's refresh cannot take them away.

**Notes**

- Italian, German, Spanish, Korean, Russian, Portuguese, French and Chinese client names come from the
  game's own tables; there is no text of its own to localise.
- No settings of its own. `/nearbymapnotes` (or `/nmn`) prints the provider state and how many icons the
  last refresh drew.
- It does not change any other addon. With Region Icons installed it switches off a few of that addon's
  own passes in Region Icons' saved variables (`off.HandyNotes`, `off.HandyNotes_MapNotes`, and
  `off.HomeBound` if loaded) and puts nothing else in its place.

**Upgrading.** 0.1.0 and 0.2.0 installed as `RegionIcons_HandyNotes/`; delete that folder before enabling
`NearbyMapNotes/`.

## Upload

1. Project → **Files** → *Upload File*.
2. File: `NearbyMapNotes-0.3.0.zip`. Release type: **Release**.
3. Display name: `0.3.0`. Game versions: Retail 12.1.7 **and** Forever 1.60.1.
4. Changelog: copy the `## What changed` list from `docs/releases/v0.3.0.md`.
5. After the project is approved, add its numeric ID to the `.toc` as
   `## X-Curse-Project-ID: <id>` and ship it in the next file — CurseForge and the CurseBreaker client
   use it to match the folder to the project page.

## After the first release

- Watch the file's comments for reports; the upstream OpenMap issue #578 is the thread for the symptom
  the addon was built around.
- The next release repeats the checklist in `docs/MAINTAINING.md` (tests, clients, both READMEs), then
  rebuilds both zips and uploads only `NearbyMapNotes-<version>.zip`.
