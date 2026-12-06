#!/usr/bin/env python3
"""Summarise a PinDump SavedVariables file (PinDumpDB) without a game client.

    python analyze_pindump.py <SavedVariables/PinDump.lua> [--top N]

What it reports, per snapshot entry:
  * the shown map, canvas size/scale/zoom, HandyNotes icon_scale, RegionIcons switches;
  * pins grouped by owner (HandyNotes / RegionIcons_HandyNotes / others) and plugin;
  * the placement error per pin (`off` = drawn position minus the client's own
    GetWorldPosFromMapPos -> GetMapPosFromWorldPos conversion of the node), in
    normalized units and pixels: mean/max, split by whether the node's map is the
    shown map (identity, expect 0) or a neighbour (the Regions.Place translation);
  * `src` (the coordinate the pin was acquired with, before RegionIcons moved it);
  * `anchor` (pin frame centre minus its normalized position) - a non-zero value here
    means the pin frame itself is not centred on the coordinate;
  * duplicate pins for the same (plugin, node map, coord).

Pure standard library: a small Lua-table parser, no game data needed.
"""

import sys
import math
import statistics


# ---------------------------------------------------------------------------------------------
# Lua table parser (the subset SavedVariables files use)
# ---------------------------------------------------------------------------------------------

class Parser:
    def __init__(self, text):
        self.s = text
        self.i = 0

    def skip(self):
        while self.i < len(self.s):
            c = self.s[self.i]
            if c in " \t\r\n":
                self.i += 1
            elif self.s.startswith("--", self.i):
                j = self.s.find("\n", self.i)
                self.i = len(self.s) if j < 0 else j + 1
            else:
                break

    def expect(self, ch):
        self.skip()
        if self.i >= len(self.s) or self.s[self.i] != ch:
            raise ValueError("expected %r at %d" % (ch, self.i))
        self.i += 1

    def value(self):
        self.skip()
        c = self.s[self.i]
        if c == "{":
            return self.table()
        if c in "\"'":
            return self.string()
        if c.isdigit() or c in "+-":
            return self.number()
        if self.s.startswith("true", self.i):
            self.i += 4
            return True
        if self.s.startswith("false", self.i):
            self.i += 5
            return False
        if self.s.startswith("nil", self.i):
            self.i += 3
            return None
        raise ValueError("unexpected %r at %d" % (c, self.i))

    def string(self):
        q = self.s[self.i]
        self.i += 1
        out = []
        while self.s[self.i] != q:
            c = self.s[self.i]
            if c == "\\":
                self.i += 1
                n = self.s[self.i]
                out.append({"n": "\n", "t": "\t", "r": "\r"}.get(n, n))
            else:
                out.append(c)
            self.i += 1
        self.i += 1
        return "".join(out)

    def number(self):
        start = self.i
        if self.s[self.i] in "+-":
            self.i += 1
        hexa = self.s.startswith("0x", self.i)
        while self.i < len(self.s) and (self.s[self.i].isalnum() or self.s[self.i] in ".+-"):
            self.i += 1
        text = self.s[start:self.i]
        return int(text, 16) if hexa else (float(text) if ("." in text or "e" in text.lower()) else int(text))

    def key(self):
        self.skip()
        if self.s[self.i] == "[":
            self.i += 1
            k = self.value()
            self.expect("]")
            return k
        start = self.i
        while self.i < len(self.s) and (self.s[self.i].isalnum() or self.s[self.i] == "_"):
            self.i += 1
        return self.s[start:self.i]

    def table(self):
        self.expect("{")
        t, arr, n = {}, [], 0
        while True:
            self.skip()
            if self.i >= len(self.s):
                raise ValueError("unterminated table")
            if self.s[self.i] == "}":
                self.i += 1
                break
            # key = value | [k] = value | positional value
            save = self.i
            is_key = False
            try:
                k = self.key()
                self.skip()
                if self.i < len(self.s) and self.s[self.i] == "=":
                    self.i += 1
                    is_key = True
            except ValueError:
                is_key = False
            if not is_key:
                self.i = save
            v = self.value()
            if is_key:
                t[k] = v
            else:
                n += 1
                arr.append(v)
            self.skip()
            if self.i < len(self.s) and self.s[self.i] in ",;":
                self.i += 1
        for idx, v in enumerate(arr, 1):
            t.setdefault(idx, v)
        return t


def load_db(path):
    text = open(path, encoding="utf-8-sig", errors="replace").read()
    start = text.find("PinDumpDB")
    if start < 0:
        raise SystemExit("not a PinDump SavedVariables file: " + path)
    p = Parser(text)
    p.i = start
    p.key()                     # PinDumpDB
    p.expect("=")
    return p.value()


# ---------------------------------------------------------------------------------------------
# Reporting
# ---------------------------------------------------------------------------------------------

def as_list(v):
    """Lua arrays come back as dicts keyed 1..n; give them back in order."""
    if isinstance(v, dict):
        nums = [k for k in v if isinstance(k, (int, float))]
        if nums and len(nums) == len(v):
            return [v[k] for k in sorted(nums)]
        return list(v.values())
    return list(v or [])


def fmt(v, digits=3):
    return ("%." + str(digits) + "f") % v if isinstance(v, float) else str(v)


def lenpx(off):
    if not isinstance(off, dict):
        return None
    px, py = off.get("px"), off.get("py")
    if isinstance(px, (int, float)) and isinstance(py, (int, float)):
        return math.hypot(px, py)
    dx, dy = off.get("dx"), off.get("dy")
    if isinstance(dx, (int, float)) and isinstance(dy, (int, float)):
        return math.hypot(dx, dy)
    return None


def summarize(entry, top):
    name = (entry.get("shownInfo") or {}).get("name")
    canvas = entry.get("canvas") or {}
    print("=" * 96)
    print("entry %s  map %s (%s)  tag=%s" % (
        entry.get("t"), entry.get("shown"), name, entry.get("tag")))
    hn = entry.get("hn") or {}
    print("  HandyNotes: icon_scale=%s alpha=%s plugins=%s" % (
        hn.get("icon_scale"), hn.get("icon_alpha"), hn.get("plugins")))
    print("  canvas: %sx%s scale=%s zoom=%s disp=%sx%s" % (
        canvas.get("w"), canvas.get("h"), canvas.get("canvasScale"), canvas.get("zoom"),
        canvas.get("dispW"), canvas.get("dispH")))
    ri = entry.get("ri") or {}
    if ri.get("off"):
        print("  RegionIcons off: %s" % ", ".join("%s=%s" % kv for kv in sorted(ri["off"].items())))

    rects = entry.get("rects") or {}
    if rects:
        print("  rects on continent %s:" % entry.get("continent"))
        for mid, r in sorted(rects.items(), key=lambda kv: str(kv[0])):
            info = r.get("info") or {}
            print("    %-6s %-22s rect=%s worldSize=%s" % (
                mid, info.get("name"), r.get("rect"), r.get("worldSize")))

    pins = [p for p in as_list(entry.get("pins")) if isinstance(p, dict)]
    nearest = [p for p in as_list(entry.get("nearest")) if isinstance(p, dict)]
    shown = entry.get("shown")

    groups = {}
    for p in pins:
        groups.setdefault((p.get("owner") or p.get("template"), p.get("plugin")), []).append(p)

    for (owner, plugin), group in sorted(groups.items(), key=lambda kv: str(kv[0])):
        print("  --- %s %s: %d pins" % (owner, plugin, len(group)))
        ident = [p for p in group if p.get("uiMapID") == shown]
        neigh = [p for p in group if p.get("uiMapID") != shown]
        for label, part in (("same map", ident), ("neighbour", neigh)):
            vals = [(lenpx(p.get("off")), p) for p in part]
            vals = [(v, p) for v, p in vals if v is not None]
            if not vals:
                continue
            d = [v for v, _ in vals]
            print("      %-9s n=%-3d off px: mean=%.1f max=%.1f" % (
                label, len(d), statistics.fmean(d), max(d)))
            for v, p in sorted(vals, key=lambda t: -t[0])[:top]:
                off = p.get("off") or {}
                print("        %.1fpx  coord=%-10s map=%-4s drawn=%.4f/%.4f expect=%.4f/%.4f src=%s" % (
                    v, p.get("coord"), p.get("uiMapID"), p.get("x") or 0, p.get("y") or 0,
                    (p.get("expect") or {}).get("x") or 0, (p.get("expect") or {}).get("y") or 0,
                    (p.get("src") and ("%.4f/%.4f" % (p["src"].get("x"), p["src"].get("y")))) or "-"))

    # duplicates: same plugin + node map + coord drawn more than once
    seen = {}
    for p in pins:
        key = (p.get("plugin"), p.get("uiMapID"), str(p.get("coord")))
        seen.setdefault(key, []).append(p)
    dubs = {k: v for k, v in seen.items() if len(v) > 1}
    if dubs:
        print("  duplicates (%d):" % len(dubs))
        for key, v in list(dubs.items())[:top]:
            print("    %s x%d at %s" % (key, len(v), ", ".join("%.4f/%.4f" % (p.get("x") or 0, p.get("y") or 0) for p in v)))

    for p in nearest:
        off = p.get("cursorOff")
        if isinstance(off, dict):
            print("  cursor %.4f/%.4f  %s %s coord=%s  delta=%s %.4f/%.4f (%.1f/%.1f px)" % (
                entry.get("cursor", {}).get("x", 0), entry.get("cursor", {}).get("y", 0),
                p.get("owner") or p.get("template"), p.get("plugin"), p.get("coord"),
                off.get("of"), off.get("dx") or 0, off.get("dy") or 0, off.get("px") or 0, off.get("py") or 0))


def main(argv):
    if len(argv) < 2:
        raise SystemExit(__doc__)
    path = argv[1]
    top = 5
    if "--top" in argv:
        top = int(argv[argv.index("--top") + 1])
    db = load_db(path)
    entries = as_list(db.get("entries"))
    if not entries:
        print("PinDumpDB.entries is empty: the snapshot never completed.")
        return 1
    print("entries: %d" % len(entries))
    for e in entries:
        summarize(e, top)
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
