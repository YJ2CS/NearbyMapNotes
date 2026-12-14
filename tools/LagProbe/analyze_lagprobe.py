#!/usr/bin/env python3
"""Summarise a LagProbe SavedVariables file (LagProbeDB) without a game client.

    python analyze_lagprobe.py <SavedVariables/LagProbe.lua> [--top N]

Per session it prints:

  * the client facts the numbers have to be read against: build/locale, GPU, gxApi, resolution,
    renderScale, maxFPS, graphics quality, addon count and loaded addon count;
  * frame timing from the histogram (mean, p50/p95/p99, max, share of frames over 16.7/33/50 ms);
  * stutter: spikes >= 50 ms per minute and the worst ones with the situation they happened in
    (zone, combat, world map open, recent events, heap, addon messages, combat-log events);
  * latency: home/world mean, p95, max, and how many seconds were over 250 ms of world latency;
  * Lua heap start/end/peak, addon comms and combat-log events per second, Lua error count;
  * Blizzard's addon profiler snapshot when it was enabled (members the client exposes, total CPU,
    the addons with the most CPU and memory), plus the addon memory ranking;
  * then a verdict: the candidate causes ranked, each with the numbers behind it, and what to
    measure next. It never claims a cause the recording does not hold.

Read it against what an addon can and cannot see: frame durations, latency, heap, the profiler and
error counts are measured; GPU time, driver stalls and what the server did are not.

Pure standard library. The Lua-table parser is shared with the PinDump analyzer.
"""

import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "PinDump"))

from analyze_pindump import Parser, as_list          # noqa: E402  (path set above)

# ---------------------------------------------------------------------------------------------
# thresholds: every verdict below names the number it used, so these are the only knobs
# ---------------------------------------------------------------------------------------------

FRAME_16 = 16.7          # 60 fps
FRAME_33 = 33.0          # 30 fps
FRAME_50 = 50.0          # 20 fps
SPIKE_MS = 50.0
STUTTER_PER_MIN = 6      # more than one stutter every 10 s is a problem
NET_WORLD_BAD = 250      # world latency counted as bad
NET_WORLD_MEAN = 150
NET_HOME_BAD = 150
ADDON_CPU_SHARE = 10.0   # % of the profiler's total CPU in one addon
ADDON_CPU_TOP5 = 40.0
ERROR_COUNT = 5
ADDON_MSGS_PER_S = 30
CLEU_PER_S = 200
HEAP_MB = 2500
HEAP_GROWTH_KB_PER_MIN = 20000
ADDON_MEM_KB = 200 * 1024   # a single addon holding 200 MB of Lua memory


def load_db(path):
    text = open(path, encoding="utf-8-sig", errors="replace").read()
    start = text.find("LagProbeDB")
    if start < 0:
        raise SystemExit("not a LagProbe SavedVariables file: " + path)
    p = Parser(text)
    p.i = start
    p.key()
    p.expect("=")
    return p.value()


def num(v, default=None):
    return v if isinstance(v, (int, float)) and not isinstance(v, bool) else default


def pct(v):
    return "%.3f%%" % v if isinstance(v, (int, float)) else "?"


def pctl(values, q):
    vals = sorted(v for v in values if isinstance(v, (int, float)))
    if not vals:
        return None
    k = max(0, min(len(vals) - 1, int(round(q / 100.0 * (len(vals) - 1)))))
    return vals[k]


def hist_percentile(hist, buckets, q):
    """Upper bound of the bucket that holds the q-th frame (None without frames)."""
    counts = [num(hist.get(i), 0) for i in range(1, len(buckets) + 2)]
    total = sum(counts)
    if total <= 0:
        return None
    target = q / 100.0 * total
    seen = 0
    for i, c in enumerate(counts):
        seen += c
        if seen >= target:
            return buckets[i] if i < len(buckets) else float("inf")
    return float("inf")


def share_over(hist, buckets, ms):
    counts = [num(hist.get(i), 0) for i in range(1, len(buckets) + 2)]
    total = sum(counts)
    if total <= 0:
        return 0.0
    over = 0
    for i, c in enumerate(counts):
        bound = buckets[i] if i < len(buckets) else float("inf")
        if bound > ms:
            over += c
    return over / total * 100.0


def sessions(db):
    return [s for s in as_list(db.get("sessions")) if isinstance(s, dict)]


def analyze_session(s, index, top):
    ctx = s.get("ctx") or {}
    cvars = ctx.get("cvars") or {}
    samples = [r for r in as_list(s.get("samples")) if isinstance(r, dict)]
    hist = s.get("hist") or {}
    buckets = [b for b in as_list(hist.get("buckets")) if isinstance(b, (int, float))] or [
        8, 16, 33, 50, 66, 100, 150, 250, 500, 1000]
    agg = s.get("agg") or {}
    frames = num(agg.get("frames"), 0) or 0
    seconds = num(s.get("elapsed"), 0) or 0
    minutes = seconds / 60.0 if seconds else 0.0

    fps = [num(r.get("n")) for r in samples if num(r.get("n")) is not None]
    fps_client = [num(r.get("fps")) for r in samples if num(r.get("fps")) is not None]
    lh = [num(r.get("lh")) for r in samples if num(r.get("lh")) is not None]
    lw = [num(r.get("lw")) for r in samples if num(r.get("lw")) is not None]
    heap = [num(r.get("mem")) for r in samples if num(r.get("mem")) is not None]
    comm = sum(num(r.get("am"), 0) for r in samples)
    cleu = sum(num(r.get("cl"), 0) for r in samples)

    m = {
        "index": index,
        "seconds": seconds,
        "minutes": minutes,
        "frames": frames,
        "reason": s.get("reason"),
        "startedAt": s.get("startedAt"),
        "fps_mean": (sum(fps) / len(fps)) if fps else None,
        "fps_min": min(fps) if fps else None,
        "fps_client_mean": (sum(fps_client) / len(fps_client)) if fps_client else None,
        "ft_mean": (num(agg.get("sum"), 0) or 0) / frames if frames else None,
        "ft_p95": hist_percentile(hist, buckets, 95),
        "ft_p99": hist_percentile(hist, buckets, 99),
        "ft_max": num(agg.get("max")),
        "over_16": share_over(hist, buckets, FRAME_16),
        "over_33": share_over(hist, buckets, FRAME_33),
        "over_50": share_over(hist, buckets, FRAME_50),
        "spikes": num(agg.get("spikes"), 0) or 0,
        "spikes_per_min": ((num(agg.get("spikes"), 0) or 0) / minutes) if minutes else 0.0,
        "lh_mean": (sum(lh) / len(lh)) if lh else None,
        "lh_p95": pctl(lh, 95),
        "lw_mean": (sum(lw) / len(lw)) if lw else None,
        "lw_p95": pctl(lw, 95),
        "lw_max": max(lw) if lw else None,
        "lw_bad_seconds": len([v for v in lw if v >= NET_WORLD_BAD]),
        "heap_start": heap[0] if heap else None,
        "heap_end": heap[-1] if heap else None,
        "heap_peak": max(heap) if heap else None,
        "comm_per_s": (comm / seconds) if seconds else 0.0,
        "cleu_per_s": (cleu / seconds) if seconds else 0.0,
        "errors": num((s.get("errors") or {}).get("count"), 0) or 0,
        "error_msgs": [t for t in as_list((s.get("errors") or {}).get("last")) if isinstance(t, str)],
        "profiler": as_list(s.get("profiler")),
        "memory": as_list(s.get("memory")),
        "marks": [t for t in as_list(s.get("marks")) if isinstance(t, dict)],
        "top_share": None,
        "top5_share": None,
        "top_addons": [],
    }

    mems = [x for x in m["memory"] if isinstance(x, dict)]
    m["mem_total"] = m["mem_listed"] = m["mem_error"] = None
    m["mem_top"] = []
    if mems:
        last = mems[-1]
        m["mem_total"] = num(last.get("total"))
        m["mem_listed"] = num(last.get("listed"))
        m["mem_error"] = last.get("error")
        m["mem_top"] = [x for x in as_list(last.get("top")) if isinstance(x, dict)][:top]

    prof = [p for p in m["profiler"] if isinstance(p, dict)]
    last = prof[-1] if prof else None
    m["metric_key"], m["metric_rows"], m["overall_cpu"] = None, [], None
    if last and last.get("enabled"):
        probe = last.get("probe") or {}
        m["overall_cpu"] = num(probe.get("overall:CPU"))
        ranked = rank_metric_rows(last.get("probeTables"))
        if ranked:
            m["metric_key"], m["metric_rows"] = ranked
    if last and last.get("enabled"):
        total = num(last.get("totalCPU"))
        rows = [r for r in as_list(last.get("addons")) if isinstance(r, dict)]
        rows.sort(key=lambda r: num(r.get("cpu"), 0), reverse=True)
        m["top_addons"] = rows[:top]
        if total and total > 0:
            m["top_share"] = num(rows[0].get("cpu"), 0) / total * 100.0 if rows else None
            m["top5_share"] = sum(num(r.get("cpu"), 0) for r in rows[:5]) / total * 100.0
    return m


def rank_metric_rows(tables):
    """Pick the first top-K answer that looks like (name, number) rows and return it sorted."""
    for key in sorted(tables or {}):
        rows = tables[key]
        if not isinstance(rows, dict):
            continue
        parsed = []
        for _, row in rows.items():
            if not isinstance(row, dict):
                continue
            name = None
            value = None
            for k, v in row.items():
                if isinstance(v, str) and len(v) >= len(name or ""):
                    name = v
                elif isinstance(v, (int, float)) and not isinstance(v, bool):
                    if value is None or v > value:
                        value = v
            if name and value is not None:
                parsed.append((name, value))
        if len(parsed) >= 2:
            parsed.sort(key=lambda x: x[1], reverse=True)
            return key, parsed
    return None


def report_session(m, s, top):
    ctx = s.get("ctx") or {}
    cvars = ctx.get("cvars") or {}
    print("=" * 96)
    print("session %d: %s  %ss  %s frames  (%s .. %s)" % (
        m["index"], m["reason"] or "?", m["seconds"], m["frames"],
        ctx.get("at"), ctx.get("endedAt")))
    print("  client %s build %s %s  %sx%s  GPU=%s  gxApi=%s" % (
        fmt(ctx.get("version")), fmt(ctx.get("build")), fmt(ctx.get("locale")),
        fmt(ctx.get("screenW"), 0), fmt(ctx.get("screenH"), 0),
        fmt(cvars.get("gxAdapter")), fmt(cvars.get("gxApi"))))
    print("  renderScale=%s maxFPS=%s maxFPSBackground=%s graphicsQuality=%s raid=%s shadows=%s textures=%s" % (
        fmt(cvars.get("renderScale")), fmt(cvars.get("maxFPS")), fmt(cvars.get("maxFPSBackground")),
        fmt(cvars.get("graphicsQuality")), fmt(cvars.get("raidGraphicsQuality")),
        fmt(cvars.get("graphicsShadowQuality")), fmt(cvars.get("graphicsTextureResolution"))))
    print("  addons: %s installed, %s loaded   instance=%s difficulty=%s" % (
        fmt(ctx.get("addons"), 0), fmt(ctx.get("loaded"), 0),
        fmt(ctx.get("instance")), fmt(ctx.get("difficulty"))))
    api = ctx.get("api") or {}
    if api:
        print("  addon list API: globals=%s c_addons=%s" % (api.get("globals"), api.get("c_addons")))

    print("  fps: measured mean %s  min %s   (client GetFramerate mean %s)" % (
        fmt(m["fps_mean"], 1), fmt(m["fps_min"], 1), fmt(m["fps_client_mean"], 1)))
    print("  frames: mean %s ms  p95 %s ms  p99 %s ms  max %s ms" % (
        fmt(m["ft_mean"]), fmt(m["ft_p95"]), fmt(m["ft_p99"]), fmt(m["ft_max"], 1)))
    print("  frames over 16.7ms: %.2f%%   33ms: %.2f%%   50ms: %.2f%%   (histogram bucket bounds)" % (
        m["over_16"], m["over_33"], m["over_50"]))
    print("  stutter: %d spike(s) >= %d ms  (%.1f/min)" % (
        m["spikes"], SPIKE_MS, m["spikes_per_min"]))
    for sp in [x for x in as_list(s.get("spikes")) if isinstance(x, dict)][:top]:
        print("    %6s ms @%ss  %s%s%s  mem=%sKB  events[%s]  addonMsg=%s cleu=%s" % (
            fmt(sp.get("ms"), 1), sp.get("t"), sp.get("z") or "?",
            " 战斗中" if sp.get("combat") else "",
            " 世界地图开" if sp.get("map") else "",
            sp.get("mem"), sp.get("ev") or "", sp.get("am"), sp.get("cl")))

    gaps = s.get("gaps") or {}
    if isinstance(gaps, dict):
        gbuckets = [b for b in as_list(gaps.get("buckets")) if isinstance(b, (int, float))]
        counts = [(i, num(gaps.get(i), 0)) for i in range(1, (len(gbuckets) or 9) + 2)]
        total_gaps = sum(c for _, c in counts)
        if total_gaps:
            parts = []
            for i, c in counts:
                if c:
                    label = ("<=%gs" % gbuckets[i - 1]) if i <= len(gbuckets) else (">%gs" % gbuckets[-1])
                    parts.append("%s: %d (%.0f%%)" % (label, c, c / total_gaps * 100.0))
            print("  spike gaps (%d): %s" % (total_gaps, "  ".join(parts)))

    print("  latency: home mean %s p95 %s  |  world mean %s p95 %s max %s  (%d s over %d ms)" % (
        fmt(m["lh_mean"], 0), fmt(m["lh_p95"], 0), fmt(m["lw_mean"], 0),
        fmt(m["lw_p95"], 0), fmt(m["lw_max"], 0), m["lw_bad_seconds"], NET_WORLD_BAD))
    cleu = "%.1f/s" % m["cleu_per_s"] if m["cleu_per_s"] else "n/a (event not registered)"
    print("  heap: %s -> %s KB  peak %s KB   addon msgs %.1f/s   combat log %s   lua errors %d" % (
        fmt(m["heap_start"], 0), fmt(m["heap_end"], 0), fmt(m["heap_peak"], 0),
        m["comm_per_s"], cleu, m["errors"]))
    for line in m["error_msgs"][:3]:
        print("    error: " + line)

    prof = [p for p in m["profiler"] if isinstance(p, dict)]
    if prof:
        last = prof[-1]
        present = (last.get("api") or {}).get("present")
        members = [x for x in as_list((last.get("api") or {}).get("members")) if isinstance(x, str)]
        print("  addon profiler: present=%s enabled=%s totalCPU=%s members=%s" % (
            present, last.get("enabled"), last.get("totalCPU"), ",".join(members) or "-"))
        if m["top_addons"]:
            print("    top CPU (share of profiler total):")
            for r in m["top_addons"]:
                share = (num(r.get("cpu"), 0) / num(last.get("totalCPU"), 1) * 100.0
                         if num(last.get("totalCPU")) else None)
                print("      %-24s %8.2f ms  %6.1f%%  %8.0f KB" % (
                    r.get("name") or "?", num(r.get("cpu"), 0),
                    share if share is not None else 0.0, num(r.get("mem"), 0)))
        elif not last.get("addons"):
            probe = last.get("probe") or {}
            tables = last.get("probeTables") or {}
            keys = sorted(probe)
            print("    metric API probe: %d key(s) answered, ticksPerSecond=%s" % (
                len(keys), last.get("ticksPerSecond")))
            for k in keys:
                print("      %-24s %s" % (k, probe[k]))
            ranked = rank_metric_rows(tables)
            if ranked:
                key, rows = ranked
                print("    the client's own top-K for %s:" % key)
                for name, value in rows[:top]:
                    print("      %-28s %10.3f" % (name, value))
    else:
        print("  addon profiler: no snapshot in this session (it is read every 30 s; "
              "or /lagprobe profiler on was never run)")

    if m["mem_top"]:
        print("  addon memory: %s of %s addons listed, total %.0f KB (%.0f MB)" % (
            fmt(m["mem_listed"], 0), fmt(num(([x for x in m["memory"] if isinstance(x, dict)][-1] or {}).get("addons")), 0),
            m["mem_total"] or 0, (m["mem_total"] or 0) / 1024.0))
        for r in m["mem_top"]:
            print("      %-28s %9.0f KB" % (r.get("name") or "?", num(r.get("mem"), 0)))
    elif m["mem_error"]:
        print("  addon memory: not available - %s" % m["mem_error"])

    if m["marks"]:
        print("  marks: %d" % len(m["marks"]))
        for mk in m["marks"][:top]:
            print("    @%ss  %s%s  fps=%s  worst frame this second=%s ms" % (
                mk.get("t"), mk.get("zone") or "?", " 战斗中" if mk.get("combat") else "",
                fmt(mk.get("fps"), 1), fmt(mk.get("ms"), 1)))


def fmt(v, digits=2):
    if isinstance(v, bool) or v is None:
        return "?"
    if isinstance(v, (int, float)):
        return ("%." + str(digits) + "f") % v
    return str(v)


def verdict(m, s):
    """Ranked candidate causes; each one names the numbers it rests on."""
    ctx = s.get("ctx") or {}
    cvars = ctx.get("cvars") or {}
    found = []
    clear = []

    lw_bad = (m["lw_p95"] is not None and m["lw_p95"] >= NET_WORLD_BAD) or \
             (m["lw_mean"] is not None and m["lw_mean"] >= NET_WORLD_MEAN)
    lh_bad = m["lh_p95"] is not None and m["lh_p95"] >= NET_HOME_BAD
    frame_bad = m["ft_p95"] is not None and m["ft_p95"] > FRAME_33
    stutter_bad = m["spikes_per_min"] > STUTTER_PER_MIN
    addon_bad = (m["top_share"] is not None and m["top_share"] >= ADDON_CPU_SHARE) or \
                (m["top5_share"] is not None and m["top5_share"] >= ADDON_CPU_TOP5)
    errors_bad = m["errors"] >= ERROR_COUNT
    comm_bad = m["comm_per_s"] >= ADDON_MSGS_PER_S
    cleu_bad = m["cleu_per_s"] >= CLEU_PER_S
    heap_mb = (m["heap_peak"] or 0) / 1024.0
    heap_growth = None
    if m["heap_start"] and m["heap_end"] and m["minutes"] and m["minutes"] >= 1:
        heap_growth = (m["heap_end"] - m["heap_start"]) / m["minutes"]
    heap_bad = heap_mb >= HEAP_MB or (heap_growth is not None and heap_growth >= HEAP_GROWTH_KB_PER_MIN)

    maxfps = cvars.get("maxFPS")
    try:
        maxfps = float(maxfps)
    except (TypeError, ValueError):
        maxfps = None
    capped = (maxfps is not None and m["fps_mean"] is not None
              and m["fps_mean"] >= maxfps * 0.97 and not frame_bad and not stutter_bad)

    if lw_bad:
        found.append((95, "网络/服务器延迟",
                      "世界延迟 p95 %s ms、均值 %s ms，%d 秒里有 %d 秒 >= %d ms" % (
                          fmt(m["lw_p95"], 0), fmt(m["lw_mean"], 0), m["seconds"],
                          m["lw_bad_seconds"], NET_WORLD_BAD),
                      "这种卡表现为技能/拾取反应慢、帧率不掉。查路由器与运营商，换节点，"
                      "或在同网络下换角色对比；若要排除网络，下一步记录同一分钟的 /dump GetNetStats() 曲线。"))
    elif m["lw_max"] is not None and m["lw_max"] >= 500:
        found.append((92, "网络抖动（偶发高峰）",
                      "世界延迟最大 %s ms，而 p95 只有 %s ms：不是一直慢，是偶尔抽一下" % (
                          fmt(m["lw_max"], 0), fmt(m["lw_p95"], 0)),
                      "偶发高峰通常是本机 Wi-Fi/路由、运营商跳变或服务器侧瞬时卡；"
                      "和尖峰卡顿是否同一秒同时发生，是判断的关键（见上面的尖峰上下文）。"))
    if lh_bad:
        found.append((85, "本机到路由器的延迟",
                      "本机延迟 p95 %s ms（>= %d ms）" % (fmt(m["lh_p95"], 0), NET_HOME_BAD),
                      "本机段就慢：查 Wi-Fi 信号/网线、路由器负载与 QoS，优先有线。"))
    if not addon_bad and m["metric_rows"] and m["overall_cpu"]:
        top_name, top_val = m["metric_rows"][0]
        share = top_val / m["overall_cpu"] * 100.0 if m["overall_cpu"] > 0 else None
        if share is not None and 0 < share <= 100 and share >= ADDON_CPU_SHARE:
            addon_bad = True
            found.append((80, "插件 CPU",
                          "客户端自己的插件指标（%s）：%s 占 %s%%，比值 %s / 总计 %s" % (
                              m["metric_key"], top_name, fmt(share, 1),
                              fmt(top_val, 2), fmt(m["overall_cpu"], 2)),
                          "禁用/替换占用最高的插件，再录一次对比。"))
    if addon_bad and not found:
        names = "，".join("%s %.2fms" % (r.get("name"), num(r.get("cpu"), 0))
                          for r in m["top_addons"][:3])
        found.append((80, "插件 CPU",
                      "分析器：单个插件 %s%%、前五合计 %s%% 的 CPU（%s）" % (
                          fmt(m["top_share"], 1), fmt(m["top5_share"], 1), names or "-"),
                      "禁用/替换占用最高的插件，再录一次对比；WeakAuras 这类先换精简配置。"))
    elif m["profiler"] and not any((p.get("enabled") for p in m["profiler"] if isinstance(p, dict))):
        clear.append("插件 CPU 未测：本会话里 Blizzard 插件分析器没开（/lagprobe profiler on 后再录）。")
    if frame_bad:
        found.append((70, "画面/渲染（画质或 GPU 撑不住）",
                      "帧时间 p95 %s ms（= %.0f fps），%0.1f%% 的帧超过 33 ms；renderScale=%s 画质=%s" % (
                          fmt(m["ft_p95"], 1), 1000.0 / max(m["ft_p95"], 0.001), m["over_33"],
                          fmt(cvars.get("renderScale")), fmt(cvars.get("graphicsQuality"))),
                      "把 renderScale 降到 50%、画质调到 1 再录一次：帧时间明显变好是 GPU 侧，"
                      "几乎不变是 CPU/插件侧。raid/团本画质按同样的办法单独测。"))
    gaps = s.get("gaps") or {}
    gap_peak, gap_label, gap_total = 0, None, 0
    if isinstance(gaps, dict):
        gbuckets = [b for b in as_list(gaps.get("buckets")) if isinstance(b, (int, float))]
        for i in range(1, (len(gbuckets) or 9) + 2):
            c = num(gaps.get(i), 0) or 0
            gap_total += c
            if c > gap_peak:
                gap_peak = c
                gap_label = ("<=%gs" % gbuckets[i - 1]) if i <= len(gbuckets) else (">%gs" % gbuckets[-1])
    if gap_total >= 8 and gap_peak / gap_total >= 0.5:
        found.append((88, "周期性卡顿（定时器指纹）",
                      "%d 个尖峰间隔里有 %d 个（%.0f%%）落在 %s：不是随机卡，是按固定节拍卡" % (
                          gap_total, gap_peak, gap_peak / gap_total * 100.0, gap_label),
                      "固定节拍通常是某个插件的 OnUpdate/C_Timer 回调、或 GC 周期：把怀疑的插件单独禁用，"
                      "同一场景再录一次，看这个间隔桶是否消失。"))

    if stutter_bad:
        found.append((65, "偶发卡顿（尖峰）",
                      "%d 次 >= %d ms 的尖峰，%.1f 次/分钟，最长 %s ms" % (
                          m["spikes"], SPIKE_MS, m["spikes_per_min"], fmt(m["ft_max"], 1)),
                      "看尖峰的事件标签：集中在 PLAYER_REGEN_* / ENCOUNTER_* 是插件在战斗事件里干活，"
                      "集中在 ZONE_* / PLAYER_ENTERING_WORLD 是进图加载，集中在 CHAT_MSG_ADDON 是插件通讯风暴。"))
    if comm_bad:
        found.append((60, "插件通讯量",
                      "%.1f 条/秒 的插件消息（>= %d）" % (m["comm_per_s"], ADDON_MSGS_PER_S),
                      "共享数据/团队框架类插件在频繁广播；用 /etrace 看 CHAT_MSG_ADDON 的来源。"))
    if cleu_bad:
        found.append((55, "战斗日志解析",
                      "%.1f 条/秒 的 COMBAT_LOG_EVENT_UNFILTERED（>= %d）" % (
                          m["cleu_per_s"], CLEU_PER_S),
                      "伤害统计/触发监控在战斗里解析日志；团本战斗段单独录一次，看日志速率和帧时间是否同步。"))
    if errors_bad:
        found.append((50, "Lua 错误风暴",
                      "%d 条 Lua 错误，例如：%s" % (m["errors"], m["error_msgs"][0] if m["error_msgs"] else "?"),
                      "错误每帧触发就等于每帧执行一遍报错路径；用 !BugGrabber/BugSack 找到来源插件修掉。"))
    top_mem = m["mem_top"][0] if m["mem_top"] else None
    if top_mem and num(top_mem.get("mem"), 0) >= ADDON_MEM_KB:
        found.append((75, "单个插件内存",
                      "%s 占 %s MB（阈值 %d MB），前五合计 %s MB" % (
                          top_mem.get("name"), fmt(num(top_mem.get("mem"), 0) / 1024.0, 0),
                          ADDON_MEM_KB // 1024,
                          fmt(sum(num(r.get("mem"), 0) for r in m["mem_top"][:5]) / 1024.0, 0)),
                      "这个插件自己就拿走了这么多 Lua 内存，堆越大 GC 停顿越长；禁用后重录一次对比。"
                      "WeakAuras / ElvUI / 背包与拍卖类插件最常出现这种量级。"))
    elif m["mem_error"]:
        clear.append("插件内存没取到（%s）：先用 /dump C_AddOns.GetNumAddOns() 确认这个版本用什么 API。" % m["mem_error"])

    if heap_bad:
        growth = ("，%s KB/分钟 的增长" % fmt(heap_growth, 0)) if heap_growth is not None else ""
        found.append((45, "内存",
                      "Lua 堆峰值 %s MB%s" % (fmt(heap_mb, 0), growth),
                      "长时间玩后越来越卡是内存/GC 的典型表现；用 addon memory 排名找增长源插件。"))

    if capped:
        clear.append("帧率被 maxFPS=%s 限住（均值 %s），本来就不是性能问题。" % (
            fmt(maxfps, 0), fmt(m["fps_mean"], 1)))
    if not frame_bad and not stutter_bad:
        clear.append("帧时间没有明显问题（p95 %s ms，尖峰 %.1f 次/分钟）：记录区间里没有持续掉帧。" % (
            fmt(m["ft_p95"], 1), m["spikes_per_min"]))
    if not lw_bad and not lh_bad and (m["lw_max"] or 0) < 500:
        clear.append("延迟正常（本机 %s ms / 世界 %s ms，p95）。" % (
            fmt(m["lh_mean"], 0), fmt(m["lw_mean"], 0)))

    return found, clear


def main(argv):
    if len(argv) < 2:
        raise SystemExit(__doc__)
    path = argv[1]
    top = 5
    if "--top" in argv:
        top = int(argv[argv.index("--top") + 1])
    db = load_db(path)
    sess = sessions(db)
    if not sess:
        print("LagProbeDB.sessions is empty: nothing was recorded.")
        return 1

    loads = num(db.get("loads"))
    last_load = db.get("lastLoad") or {}
    last_error = db.get("lastError")
    if loads is None:
        print("addon: no load marker - this file was written by a build older than 0.2")
    else:
        print("addon: LagProbe ran %s time(s), last load %s (v%s)" % (
            fmt(loads, 0), fmt(last_load.get("at")), fmt(last_load.get("version"))))
    if last_error:
        print("  LOAD/RUNTIME ERROR: %s" % last_error)
    registered = db.get("registered")
    if isinstance(registered, dict):
        ok = [e for e, v in registered.items() if v is True]
        blocked = [(e, v) for e, v in registered.items() if isinstance(v, str)]
        print("addon: events registered: %s" % (",".join(sorted(ok)) or "-"))
        for e, why in sorted(blocked):
            print("  NOTE: %s - %s" % (e, why))
        for e in ("CHAT_MSG_ADDON", "COMBAT_LOG_EVENT_UNFILTERED"):
            if e not in registered:
                print("  NOTE: %s never registered (refused before it could record)" % e)
    mtime = os.path.getmtime(path)
    print("file: %s  (written %s)" % (path, time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(mtime))))
    print("sessions: %d (oldest first, at most 3 kept by the addon)\n" % len(sess))
    newest = sess[-1]
    stopped = num(newest.get("stopped"))
    if stopped:
        lag = mtime - stopped
        if lag > 120:
            print("  NOTE: the file was written %d s after the newest session ended - the session "
                  "currently in the game is only stored on /reload or on exit.\n" % lag)
    ranked = []
    for i, s in enumerate(sess, 1):
        m = analyze_session(s, i, top)
        report_session(m, s, top)
        ranked.append((m, s))

    print("=" * 96)
    print("结论")
    m, s = ranked[-1]
    found, clear = verdict(m, s)
    found.sort(key=lambda x: x[0], reverse=True)
    if not found:
        print("  这份记录里没有发现明显的性能问题。")
    for rank, (_, title, evidence, action) in enumerate(found, 1):
        print("  [%d] %s" % (rank, title))
        print("      证据：%s" % evidence)
        print("      下一步：%s" % action)
    for line in clear:
        print("  未发现：%s" % line)
    print("  说明：帧时间、延迟、堆内存、插件分析器、错误数都是实测；GPU 时间、驱动卡顿和服务器"
          "侧发生了什么，插件看不到。要判断 CPU 还是 GPU，改画质再录一次是最可靠的办法。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
