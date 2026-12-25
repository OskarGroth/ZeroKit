#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$ROOT/.." && pwd)"
PKG="$ROOT/MarkdownBench"
FIXTURES="$ROOT/fixtures"
TRIALS="${BENCH_TRIALS:-3}"
STAGE_FIXTURES="$(mktemp -d "${TMPDIR:-/tmp}/zerokit-md-fixtures.XXXXXX")"
RAW="$(mktemp -d "${TMPDIR:-/tmp}/zerokit-md-raw.XXXXXX")"
trap 'rm -rf "$STAGE_FIXTURES" "$RAW"' EXIT
mkdir -p "$FIXTURES"

echo "=== 1. Building release MarkdownBench executables ==="
swift build -c release --package-path "$PKG"

BIN="$PKG/.build/release"

echo "=== 2. Generating deterministic 10 MB & 100 MB synthetic Markdown fixtures ==="
"$BIN/BenchGenFixtures" "$FIXTURES" | tee "$RAW/fixtures.txt"
cp -f "$FIXTURES/synthetic-10mb.md" "$FIXTURES/synthetic-100mb.md" "$STAGE_FIXTURES/"

echo "=== 3. Running $TRIALS randomized-order trials per size (ZeroKit vs Tuned AppKit vs SwiftUI) ==="
python3 - "$BIN" "$STAGE_FIXTURES" "$RAW" "$TRIALS" "$REPO_ROOT" "$ROOT/RESULTS.md" "$ROOT/results.json" <<'PY'
import json, os, platform, random, statistics, subprocess, sys, time

bin_dir, fixtures_dir, raw_dir, trials, repo_root, md_out, json_out = (
    sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), sys.argv[5], sys.argv[6], sys.argv[7]
)

bins = {
    "zerokit": os.path.join(bin_dir, "BenchZeroKit"),
    "appkit": os.path.join(bin_dir, "BenchAppKit"),
    "swiftui": os.path.join(bin_dir, "BenchSwiftUI"),
}

def bin_size_mib(key):
    p = bins[key]
    return os.path.getsize(p) / (1024 * 1024) if os.path.exists(p) else 0.0

sizes = {k: f"{bin_size_mib(k):.1f} MiB" for k in bins}

def cmd_out(cmd):
    try:
        return subprocess.check_output(cmd, text=True, stderr=subprocess.DEVNULL).strip()
    except Exception:
        return ""

cpu_brand = cmd_out(["sysctl", "-n", "machdep.cpu.brand_string"]) or platform.machine()
mem_bytes = cmd_out(["sysctl", "-n", "hw.memsize"])
mem_gib = int(mem_bytes) // (1024**3) if mem_bytes.isdigit() else 0
macos_ver = platform.mac_ver()[0]
swift_ver = (cmd_out(["swift", "--version"]).splitlines() or ["unknown"])[0]
git_sha = cmd_out(["git", "-C", repo_root, "rev-parse", "--short", "HEAD"]) or "unknown"
git_dirty = bool(cmd_out(["git", "-C", repo_root, "status", "--porcelain"]))
git_label = f"{git_sha}-dirty" if git_dirty else git_sha

import hashlib
def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

fixture_sha256 = {
    sz: sha256_file(os.path.join(fixtures_dir, f"synthetic-{sz}.md"))
    for sz in ["10mb", "100mb"]
}

def display_hz_label():
    try:
        out = subprocess.check_output(["system_profiler", "SPDisplaysDataType"], text=True, timeout=5)
        for line in out.splitlines():
            if "Refresh Rate" in line or "Hz" in line:
                return line.strip()
    except Exception:
        pass
    return "display vsync"

hz_label = display_hz_label()
hw_label = f"{cpu_brand} ({mem_gib} GB), macOS {macos_ver}" if mem_gib else f"{cpu_brand}, macOS {macos_ver}"

seed = 20261225
rng = random.Random(seed)
base_fws = ["zerokit", "appkit", "swiftui"]

def latin_square_schedule(n_trials):
    # Balanced Latin square: each framework occupies positions 0, 1, 2 equally across every 3-trial cycle
    perm = list(base_fws)
    rng.shuffle(perm)
    rows = [[perm[(i + j) % len(perm)] for j in range(len(perm))] for i in range(len(perm))]
    rng.shuffle(rows)
    return [rows[t % len(rows)] for t in range(n_trials)]

trial_schedule = {sz: latin_square_schedule(trials) for sz in ["10mb", "100mb"]}
raw_trials = {"10mb": {k: [] for k in bins}, "100mb": {k: [] for k in bins}}

for sz in ["10mb", "100mb"]:
    md_path = os.path.join(fixtures_dir, f"synthetic-{sz}.md")
    for t in range(1, trials + 1):
        order = trial_schedule[sz][t - 1]
        for fw in order:
            out_path = os.path.join(raw_dir, f"{fw}_{sz}_t{t}.json")
            if os.path.exists(out_path):
                os.remove(out_path)
            print(f"--- Trial {t}/{trials}: {fw} on {sz} (order={','.join(order)}) ---", flush=True)
            t0 = time.monotonic()
            try:
                p = subprocess.run([bins[fw], "--file", md_path, "--out", out_path], timeout=45, capture_output=True, text=True)
                if p.returncode != 0:
                    rec = {"status": "nonzero_exit", "error": f"exit {p.returncode}: {p.stderr[:240]}", "elapsedSec": round(time.monotonic() - t0, 2)}
                    print(f"  FAILED (exit {p.returncode}): {p.stderr[:160]}", flush=True)
                elif not os.path.exists(out_path):
                    rec = {"status": "missing_output", "error": "missing JSON output", "elapsedSec": round(time.monotonic() - t0, 2)}
                    print("  FAILED: missing JSON output", flush=True)
                else:
                    try:
                        rec = json.load(open(out_path))
                        rec["status"] = "ok"
                        sc = rec["scrubPhase"]
                        rz = rec["resizePhase"]
                        gpu_s = f" scrubGpu={rec['scrubAvgGpuMs']:.2f}ms" if rec.get("scrubAvgGpuMs") else ""
                        pres_s = f" presP95={rec['presentedP95Ms']:.2f}ms" if rec.get("presentedP95Ms") else ""
                        print(f"  OK open={rec['coldOpenToFirstFrameMs']:.1f}ms scrub={sc['fps']:.1f}fps(drops={sc['droppedFrames']},cpuP95={sc.get('cpuWorkP95Ms',0):.2f}ms,wallP95={sc['workP95Ms']:.2f}ms) resize={rz['fps']:.1f}fps(drops={rz['droppedFrames']},cpuP95={rz.get('cpuWorkP95Ms',0):.2f}ms){gpu_s}{pres_s} ram={rec['settledFootprintMiB']:.1f}MiB", flush=True)
                    except Exception as exc:
                        rec = {"status": "malformed_json", "error": f"malformed JSON: {exc}", "elapsedSec": round(time.monotonic() - t0, 2)}
                        print(f"  FAILED: malformed JSON ({exc})", flush=True)
            except subprocess.TimeoutExpired:
                rec = {"status": "timeout", "error": "TIMEOUT (>45s UI hang)", "elapsedSec": 45.0}
                print("  TIMEOUT (>45s UI hang)", flush=True)
            raw_trials[sz][fw].append(rec)
            time.sleep(0.75)

def med(vals):
    return round(statistics.median(vals), 3) if vals else None

def aggregate(trial_list):
    ok = [r for r in trial_list if r.get("status") == "ok"]
    status_counts = {}
    for r in trial_list:
        st = r.get("status", "error")
        status_counts[st] = status_counts.get(st, 0) + 1
    if not ok:
        err = trial_list[-1].get("error", "no data") if trial_list else "no data"
        return {"error": err, "trialsSucceeded": 0, "trialsTotal": len(trial_list), "statusCounts": status_counts}
    def agg_phase(key):
        ps = [r[key] for r in ok]
        active = [p for p in ps if p.get("frames", 0) > 0]
        stalled = len(ps) - len(active)
        if not active:
            return {
                "frames": 0,
                "activeTrials": 0,
                "stalledTrials": stalled,
                "durationSec": med([p["durationSec"] for p in ps]) or 0.0,
                "fps": 0.0,
                "p50Ms": None,
                "p95Ms": None,
                "p99Ms": None,
                "maxMs": None,
                "workP50Ms": med([p["workP50Ms"] for p in ps if p.get("workP50Ms", 0) > 0]),
                "workP95Ms": med([p["workP95Ms"] for p in ps if p.get("workP95Ms", 0) > 0]),
                "workMaxMs": med([p["workMaxMs"] for p in ps if p.get("workMaxMs", 0) > 0]),
                "cpuWorkP50Ms": med([p.get("cpuWorkP50Ms", 0) for p in ps if p.get("cpuWorkP50Ms", 0) > 0]),
                "cpuWorkP95Ms": med([p.get("cpuWorkP95Ms", 0) for p in ps if p.get("cpuWorkP95Ms", 0) > 0]),
                "cpuWorkMaxMs": med([p.get("cpuWorkMaxMs", 0) for p in ps if p.get("cpuWorkMaxMs", 0) > 0]),
                "droppedFrames": int(round(statistics.median([p["droppedFrames"] for p in ps]))),
                "hitchEvents": int(round(statistics.median([p.get("hitchEvents", 0) for p in ps]))),
            }
        return {
            "frames": int(round(statistics.median([p["frames"] for p in active]))),
            "activeTrials": len(active),
            "stalledTrials": stalled,
            "durationSec": med([p["durationSec"] for p in active]),
            "fps": med([p["fps"] for p in active]),
            "p50Ms": med([p["p50Ms"] for p in active]),
            "p95Ms": med([p["p95Ms"] for p in active]),
            "p99Ms": med([p["p99Ms"] for p in active]),
            "maxMs": med([p["maxMs"] for p in active]),
            "workP50Ms": med([p["workP50Ms"] for p in active]),
            "workP95Ms": med([p["workP95Ms"] for p in active]),
            "workMaxMs": med([p["workMaxMs"] for p in active]),
            "cpuWorkP50Ms": med([p.get("cpuWorkP50Ms", 0.0) for p in active]),
            "cpuWorkP95Ms": med([p.get("cpuWorkP95Ms", 0.0) for p in active]),
            "cpuWorkMaxMs": med([p.get("cpuWorkMaxMs", 0.0) for p in active]),
            "droppedFrames": int(round(statistics.median([p["droppedFrames"] for p in active]))),
            "hitchEvents": int(round(statistics.median([p.get("hitchEvents", 0) for p in active]))),
        }
    out = {
        "framework": ok[0]["framework"],
        "trialsSucceeded": len(ok),
        "trialsTotal": len(trial_list),
        "statusCounts": status_counts,
        "fixtureBytes": ok[0]["fixtureBytes"],
        "blockCount": ok[0]["blockCount"],
        "coldOpenToFirstFrameMs": med([r["coldOpenToFirstFrameMs"] for r in ok]),
        "indexMs": med([r["indexMs"] for r in ok]),
        "scrubPhase": agg_phase("scrubPhase"),
        "blankFrames": int(round(statistics.median([r["blankFrames"] for r in ok]))),
        "resizePhase": agg_phase("resizePhase"),
        "searchMatches": ok[0]["searchMatches"],
        "searchMs": med([r["searchMs"] for r in ok]),
        "nsViewCount": int(round(statistics.median([r["nsViewCount"] for r in ok]))),
        "peakFootprintMiB": med([r["peakFootprintMiB"] for r in ok]),
        "settledFootprintMiB": med([r["settledFootprintMiB"] for r in ok]),
    }
    for opt in ["presentedP50Ms", "presentedP95Ms", "presentedP99Ms", "presentedDroppedFrames", "scrubAvgGpuMs", "scrubP95GpuMs", "avgGpuMs", "p95GpuMs"]:
        vals = [r[opt] for r in ok if r.get(opt) is not None]
        if vals:
            out[opt] = int(round(statistics.median(vals))) if "Dropped" in opt else med(vals)
    return out

summary = {
    "machine": platform.machine(),
    "cpu": cpu_brand,
    "ram_gib": mem_gib,
    "macos": macos_ver,
    "swift": swift_ver,
    "git_commit": git_label,
    "git_dirty": git_dirty,
    "display": hz_label,
    "trials": trials,
    "schedule_seed": seed,
    "trial_schedule": trial_schedule,
    "fixture_sha256": fixture_sha256,
    "binary_sizes": sizes,
    "runs": {},
    "raw_trials": raw_trials,
}

lines = [
    "# ZeroKit Synthetic Markdown Benchmark Results (10 MB & 100 MB)",
    "",
    f"Reproducible, **balanced Latin-square {trials}-trial median** end-to-end benchmark comparing **ZeroKit (1 `NSView` Metal)**, **AppKit (Tuned `NSTableView`: manual `layout()`, `usesAutomaticRowHeights = false`, non-animated pixel-aligned height reconciliation, cached `NSAttributedString`)**, and **SwiftUI (`ScrollView` + `LazyVStack`)** opening the exact same seeded synthetic `.md` files (`~497k` blocks at 100 MB) from disk in isolated Release processes.",
    "",
    f"- **Environment:** {hw_label} · {hz_label} · `{swift_ver}` · commit `{git_label}` · Latin-square seed `{seed}`",
    "- **Estimated missed refresh intervals (`Drops`):** `sum(floor(dt/vsync - 0.5))` across every callback interval `>= 1.5 * vsync` (including terminal phase-crossing stalls) so multi-frame stalls are never undercounted as 1 drop.",
    "- **Comparable CPU work (`CPU p50 / p95`):** Measured identically across all three frameworks via Darwin `clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)` (unadjusted main-thread wall time is also persisted in `results.json`).",
    "- **Independent index/search & proxy notes:** ZeroKit uses `Markdown100MBLab` (`mappedIfSafe` + parallel UTF-8 search) while AppKit and SwiftUI use `BenchShared.BenchMarkdownDoc` (`mappedIfSafe` + parallel ASCII search). `Blank Frames` checks viewport coverage proxy in ZeroKit and `rows(in: visibleRect).length == 0` in AppKit (snapshotted at scrub-phase end). ZeroKit GPU avg/p95 covers the rolling 128-frame timing ring snapshotted per phase (scrub GPU shown in table; resize GPU and non-zero `MTLDrawable` presentation percentiles, when reported by the display path, are persisted in `results.json`).",
    "- **Phases:** Cold Open → First Frame · 3s Continuous Scrub + `0% ↔ 99.5%` Teleports · 3s Continuous Live Window Drag-Resize (`820pt ↔ 1440pt`) · Full-Buffer Parallel `pageCache` Search · 2s Idle Settled Physical Footprint (`task_vm_info.phys_footprint`).",
    "",
]

frameworks = [
    ("zerokit", "**ZeroKit (Metal)**"),
    ("appkit", "AppKit (`NSTableView`, Tuned)"),
    ("swiftui", "SwiftUI (`LazyVStack`)"),
]

def fmt_phase_cpu(p):
    if p.get("activeTrials", 0) == 0:
        return "stalled (0 fps)"
    stall_note = f" ({p['stalledTrials']} stalled)" if p.get("stalledTrials", 0) > 0 else ""
    return f"{p['fps']:.1f} ({p['cpuWorkP50Ms']:.2f} / {p['cpuWorkP95Ms']:.2f}){stall_note}"

for sz_key, sz_label in [("10mb", "10 MB Synthetic Markdown"), ("100mb", "100 MB Synthetic Markdown")]:
    lines.append(f"## {sz_label} ({trials}-Trial Median)")
    lines.append("")
    lines.append("| Framework | Cold Open → Frame | Scrub FPS (CPU p50 / p95 ms) | Scrub Est. Missed VSyncs | Blank Frames | Resize FPS (CPU p50 / p95 ms) | Resize Est. Missed VSyncs | Scrub GPU avg / p95 | Search (`pageCache`) | Settled RAM | Peak RAM | NSViews | Size |")
    lines.append("| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |")
    summary["runs"][sz_key] = {}
    for fw_key, fw_label in frameworks:
        d = aggregate(raw_trials[sz_key][fw_key])
        summary["runs"][sz_key][fw_key] = d
        if "error" in d:
            lines.append(f"| {fw_label} | {d['error']} | — | — | — | — | — | — | — | — | — | — | {sizes[fw_key]} |")
        else:
            sc = d["scrubPhase"]
            rz = d["resizePhase"]
            search_str = "—" if d.get("searchMs", -1) < 0 else f"{d['searchMs']:.1f} ms ({d['searchMatches']:,})"
            blank_val = d.get("blankFrames", -1)
            blank_str = "—" if blank_val < 0 else f"{blank_val} / {sc['frames']}"
            gpu_avg = d.get("scrubAvgGpuMs", d.get("avgGpuMs"))
            gpu_p95 = d.get("scrubP95GpuMs", d.get("p95GpuMs"))
            gpu_str = f"{gpu_avg:.2f} / {gpu_p95:.2f} ms" if (gpu_avg is not None and gpu_p95 is not None) else "—"
            succ = d.get("trialsSucceeded", trials)
            tot = d.get("trialsTotal", trials)
            if succ == tot:
                row_label = fw_label
            else:
                fails = ", ".join(f"{cnt} {k}" for k, cnt in d.get("statusCounts", {}).items() if k != "ok")
                row_label = f"{fw_label} *({succ}/{tot} ok; {fails})*"
            lines.append(
                f"| {row_label} | {d['coldOpenToFirstFrameMs']:.1f} ms | "
                f"{fmt_phase_cpu(sc)} | {sc['droppedFrames']} | {blank_str} | "
                f"{fmt_phase_cpu(rz)} | {rz['droppedFrames']} | "
                f"{gpu_str} | {search_str} | "
                f"{d['settledFootprintMiB']:.1f} MiB | {d['peakFootprintMiB']:.1f} MiB | "
                f"{d['nsViewCount']} | {sizes[fw_key]} |"
            )
    lines.append("")

with open(md_out, "w") as f:
    f.write("\n".join(lines).rstrip() + "\n")
with open(json_out, "w") as f:
    json.dump(summary, f, indent=2)
    f.write("\n")
print(f"\nWrote {md_out} and {json_out}")
PY
