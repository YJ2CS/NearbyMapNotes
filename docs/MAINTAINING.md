# Maintaining this repository

## Layout

| Path | What it is | Published? |
| --- | --- | --- |
| `NearbyMapNotes/` | the addon itself (`Core.lua`, `Pin.xml`, `.toc`); runs without Region Icons, defers to it when present | **yes** — the only directory that ships |
| `README.md`, `README.zh-CN.md`, `LICENSE` | the public face; both READMEs must stay in sync | **yes** |
| `RegionIcons/` | upstream *Open Maps: Region Icons* v0.1.5 (author: Dinoblankie + Claude, CurseForge 1759351), kept as a **read-only reference**: the neighbour rule and placement in `Zones.lua` are what the addon's own copy of them reproduces | **never** in the repository; bundled in release zips (see LICENSE) |
| `tools/PinDump/` | read-only diagnostic probe and its offline analyser (the issue evidence) | yes (repository only, not in a zip) |
| `tools/MapProbe/` | the earlier probe for the OpenMap map-ID report | yes (repository only, not in a zip) |
| `tools/CompanionTests/` | mock-host test for the addon: both modes, placement, neighbourhood | yes (repository only, not in a zip) |
| `docs/reports/`, `docs/releases/` | write-ups, evidence and release notes | yes |

## Two rules about the upstream copy

1. **Never push `RegionIcons/`** and never ship it in a release zip. It is All Rights Reserved by its author; this repository holds a local copy only so the addon's assumptions can be read next to the code that has to match them. The public repository contains the addon, the tooling, the READMEs and the license — nothing else.
2. **Never edit `RegionIcons/`.** Upstream updates overwrite it, and the addon is designed to work without touching it: a fix in the host belongs in an upstream issue, not in this tree.

## Working on the addon

```bash
luajit -e 'assert(loadfile("NearbyMapNotes/Core.lua"))'
luajit tools/CompanionTests/mock_test.lua        # the addon: both modes, placement, neighbours
luajit tools/PinDump/tests/mock_test.lua          # probe mock suite
```

Behaviour changes must update `README.md` **and** `README.zh-CN.md` in the same commit: the feature list is the only place users see what the addon adds.

`.gitattributes` pins LF for our own files (the addon, the READMEs, `docs/`, `tools/`) and deliberately leaves `RegionIcons/` out, so checking the tree out never rewrites the upstream reference copy.

Attribution discipline: the upstream report of the same MapNotes symptom (openmap-world/openmap#578) was written by **Axejess**, not by this repository's author. Keep the wording "found independently, then saw that report" — do not claim the report was ours, and do not drop the credit.

## Publishing the public snapshot

Public repository: <https://github.com/YJ2CS/NearbyMapNotes> (`main`). It was renamed from
`RegionIcons_HandyNotes` on 2026-12-06, when the addon stopped depending on Region Icons; GitHub
keeps the old URLs redirecting, and the 0.1.0/0.2.0 releases keep their original file names.

```bash
# 1. a clone of the public repository, somewhere outside this tree
git clone https://github.com/YJ2CS/NearbyMapNotes.git C:/temp/regionicons-public

# 2. copy the published paths only (rsync is not bundled with Git for Windows)
rm -rf C:/temp/regionicons-public/NearbyMapNotes
cp -r NearbyMapNotes C:/temp/regionicons-public/
cp README.md README.zh-CN.md LICENSE C:/temp/regionicons-public/

# 3. commit there (never here with a push to that remote: histories differ on purpose)
cd C:/temp/regionicons-public
git status --short          # only the intended files
git add -A
git commit -m "feat: ..."
git push origin main

# 4. verify
git ls-remote origin refs/heads/main
cmp README.md /d/code/wow/OpenMapRegionIcons/README.md
cmp LICENSE  /d/code/wow/OpenMapRegionIcons/LICENSE
diff -r NearbyMapNotes /d/code/wow/OpenMapRegionIcons/NearbyMapNotes
```

The two repositories deliberately do not share history: this one also carries the upstream reference copy, which must not become public.

## Release checklist

- [ ] `luajit` syntax check and the mock suite pass
- [ ] installed copies in every client match the repository (`md5sum`)
- [ ] `.toc` `## Interface` still covers the clients targeted (12.1.7 = `120107`, Forever = `16001`)
- [ ] both READMEs updated, same content
- [ ] public snapshot pushed and verified (step 4 above)

## Releases

The zip is built from `HEAD` with `git archive`, so commit first; it holds the two
addon folders at the top level, ready to unzip into `Interface/AddOns`.

```bash
mkdir -p dist
V=0.2.0
# with Region Icons (works from one unzip) and without (for a CurseForge install)
git archive --format=zip -o dist/OpenMaps_NearbyMapNotes-$V.zip HEAD RegionIcons NearbyMapNotes
git archive --format=zip -o dist/NearbyMapNotes-$V.zip HEAD NearbyMapNotes

# layout: RegionIcons/... and NearbyMapNotes/... at the root, nothing else
uv run python -c "import zipfile,sys;[print(n) for n in zipfile.ZipFile(sys.argv[1]).namelist()[:8]]" dist/OpenMaps_NearbyMapNotes-$V.zip

gh release create v$V dist/OpenMaps_NearbyMapNotes-$V.zip dist/NearbyMapNotes-$V.zip \
  --title "v$V" --notes-file docs/releases/v$V.md

gh release view v$V --json tagName,assets --jq '{tag:.tagName,assets:[.assets[].name]}'
```

Bump `## Version` in `NearbyMapNotes/NearbyMapNotes.toc` in the same
commit as the release notes, and keep the tag, the zip name and that version equal.
`dist/` is ignored; release assets never live in the repository.

Release notes live in `docs/releases/<tag>.md` and must repeat the credit block:
Region Icons is the upstream author's All Rights Reserved work, bundled unmodified
apart from its `## Interface` line.
