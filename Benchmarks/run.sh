#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
PKG="$ROOT/MarkdownBench"
FIXTURES="$ROOT/fixtures"
STAGE_FIXTURES="$(mktemp -d "${TMPDIR:-/tmp}/zerokit-md-fixtures.XXXXXX")"
RAW="$(mktemp -d "${TMPDIR:-/tmp}/zerokit-md-raw.XXXXXX")"
trap 'rm -rf "$STAGE_FIXTURES" "$RAW"' EXIT
LEGEND_APP="${LEGEND_MARKDOWN_APP:-}"
mkdir -p "$FIXTURES"

echo "=== 1. Building release MarkdownBench executables ==="
swift build -c release --package-path "$PKG"

BIN="$PKG/.build/release"
LEGEND_DYLIB="$BIN/libBenchLegendMarkdown.dylib"
clang++ -shared -fobjc-arc -O2 -framework AppKit -framework QuartzCore \
    "$PKG/BenchLegendMarkdownHarness.mm" -o "$LEGEND_DYLIB"

echo "=== 2. Generating deterministic 10 MB & 100 MB synthetic Markdown fixtures ==="
"$BIN/BenchGenFixtures" "$FIXTURES" | tee "$RAW/fixtures.txt"
cp -f "$FIXTURES/synthetic-10mb.md" "$FIXTURES/synthetic-100mb.md" "$STAGE_FIXTURES/"

run_one() {
    local fw="$1"
    local bin="$2"
    local size="$3"
    local md="$STAGE_FIXTURES/synthetic-${size}.md"
    local out="$RAW/${fw}_${size}.json"
    echo "--- Running $fw on $size ---"
    rm -f "$out"
    python3 - "$bin" "$md" "$out" <<'PY'
import subprocess, sys, json, os, time

bin_path, md_path, out_path = sys.argv[1], sys.argv[2], sys.argv[3]
t0 = time.monotonic()
try:
    p = subprocess.run([bin_path, "--file", md_path, "--out", out_path], timeout=45, capture_output=True, text=True)
    if p.returncode != 0 or not os.path.exists(out_path):
        print(f"FAILED rc={p.returncode}: {p.stderr[:400]}")
        with open(out_path, "w") as f:
            json.dump({"error": f"exit {p.returncode}: {p.stderr[:300]}", "elapsedSec": round(time.monotonic() - t0, 2)}, f)
    else:
        data = json.load(open(out_path))
        print(f"OK open={data['coldOpenToFirstFrameMs']:.1f}ms scrub={data['scrubPhase']['fps']:.1f}fps(work_p95={data['scrubPhase']['workP95Ms']:.2f}ms,drop={data['scrubPhase']['droppedFrames']},blank={data['blankFrames']}) resize={data['resizePhase']['fps']:.1f}fps(work_p95={data['resizePhase']['workP95Ms']:.2f}ms,drop={data['resizePhase']['droppedFrames']}) search={data['searchMs']:.1f}ms views={data['nsViewCount']} ram={data['settledFootprintMiB']:.1f}MiB")
except subprocess.TimeoutExpired:
    print("TIMEOUT (>45s — UI hung/stalled!)")
    with open(out_path, "w") as f:
        json.dump({"error": "TIMEOUT (>45s UI hang)", "elapsedSec": 45.0}, f)
PY
    sleep 1
}

run_legendlist() {
    local size="$1"
    local md="$STAGE_FIXTURES/synthetic-${size}.md"
    local out="$RAW/legendlist_${size}.json"
    local bin="$LEGEND_APP/Contents/MacOS/LegendMarkdown"
    if [[ ! -x "$bin" ]]; then
        echo "--- Skipping legendlist on $size (missing $bin) ---"
        return
    fi
    echo "--- Running legendlist (LegendMarkdown.app) on $size ---"
    rm -f "$out"
    python3 - "$bin" "$LEGEND_DYLIB" "$md" "$out" <<'PY'
import subprocess, sys, json, os, time, tempfile, shutil

bin_path, dylib_path, md_path, out_path = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
clean_home = tempfile.mkdtemp(prefix="zerokit-legend-home-")
env = os.environ.copy()
env["HOME"] = clean_home
env["ZEROKIT_LEGEND_BENCH_OUT"] = out_path
env["ZEROKIT_LEGEND_BENCH_FILE"] = md_path
env["DYLD_INSERT_LIBRARIES"] = dylib_path
t0 = time.monotonic()
try:
    p = subprocess.run([bin_path, "-ApplePersistenceIgnoreState", "YES", md_path], env=env, timeout=45, capture_output=True, text=True)
    if p.returncode != 0 or not os.path.exists(out_path):
        print(f"FAILED rc={p.returncode}: {p.stderr[-400:]}")
        with open(out_path, "w") as f:
            json.dump({"error": f"exit {p.returncode}: {p.stderr[-300:]}", "elapsedSec": round(time.monotonic() - t0, 2)}, f)
    else:
        data = json.load(open(out_path))
        print(f"OK open={data['coldOpenToFirstFrameMs']:.1f}ms scrub={data['scrubPhase']['fps']:.1f}fps(work_p95={data['scrubPhase']['workP95Ms']:.2f}ms,drop={data['scrubPhase']['droppedFrames']},blank={data['blankFrames']}) resize={data['resizePhase']['fps']:.1f}fps(work_p95={data['resizePhase']['workP95Ms']:.2f}ms,drop={data['resizePhase']['droppedFrames']}) views={data['nsViewCount']} ram={data['settledFootprintMiB']:.1f}MiB")
except subprocess.TimeoutExpired:
    print("TIMEOUT (>45s — UI hung/stalled!)")
    with open(out_path, "w") as f:
        json.dump({"error": "TIMEOUT (>45s UI hang)", "elapsedSec": 45.0}, f)
finally:
    shutil.rmtree(clean_home, ignore_errors=True)
PY
    sleep 1
}

for size in 10mb 100mb; do
    run_one "zerokit" "$BIN/BenchZeroKit" "$size"
    run_legendlist "$size"
    run_one "appkit" "$BIN/BenchAppKit" "$size"
    run_one "swiftui" "$BIN/BenchSwiftUI" "$size"
done

python3 - "$RAW" "$BIN" "$LEGEND_APP" "$ROOT/RESULTS.md" "$ROOT/results.json" <<'PY'
import sys, json, os, platform, subprocess

raw_dir, bin_dir, legend_app, md_out, json_out = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]

def bin_size_mib(name):
    p = os.path.join(bin_dir, name)
    return os.path.getsize(p) / (1024 * 1024) if os.path.exists(p) else 0.0

def dir_size_mib(path):
    if not os.path.exists(path):
        return 0.0
    total = 0
    for root, _, files in os.walk(path):
        for fn in files:
            fp = os.path.join(root, fn)
            if not os.path.islink(fp):
                total += os.path.getsize(fp)
    return total / (1024 * 1024)

sizes = {
    "zerokit": f"{bin_size_mib('BenchZeroKit'):.1f} MiB",
    "legendlist": f"{dir_size_mib(legend_app):.1f} MiB (.app)",
    "appkit": f"{bin_size_mib('BenchAppKit'):.1f} MiB",
    "swiftui": f"{bin_size_mib('BenchSwiftUI'):.1f} MiB",
}

def sysctl_str(key):
    try:
        return subprocess.check_output(["sysctl", "-n", key], text=True).strip()
    except Exception:
        return ""

cpu_brand = sysctl_str("machdep.cpu.brand_string") or platform.machine()
mem_bytes = sysctl_str("hw.memsize")
mem_gib = f"{int(mem_bytes) // (1024**3)} GB" if mem_bytes.isdigit() else ""
hw_label = f"{cpu_brand} ({mem_gib}), macOS {platform.mac_ver()[0]}" if mem_gib else f"{cpu_brand}, macOS {platform.mac_ver()[0]}"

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
summary = {"machine": platform.machine(), "cpu": cpu_brand, "ram_gib": int(mem_bytes) // (1024**3) if mem_bytes.isdigit() else 0, "macos": platform.mac_ver()[0], "runs": {}}
lines = [
    "# ZeroKit Synthetic Markdown Benchmark Results (10 MB & 100 MB)",
    "",
    "Deterministic, zero-personal-files benchmark comparing **ZeroKit (1 NSView Metal)**, **AppKit (`NSTableView` + `NSTextField`)**, **SwiftUI (`ScrollView` + `LazyVStack`)**, and optional **LegendList (`LegendMarkdown.app` — React Native macOS + Fabric + `@legendapp/list`, when opted-in via `LEGEND_MARKDOWN_APP`)** opening the exact same seeded synthetic `.md` files from disk.",
    "",
    "- **Phases:** Cold Open → First Frame · 3s Continuous Scrub + `0% ↔ 99.5%` Teleports · 3s Continuous Live Window Drag-Resize (`820pt ↔ 1440pt`) · Full-Buffer Parallel `pageCache` Search · 2s Idle Settled Physical Footprint (`task_vm_info.phys_footprint`).",
    f"- **Machine:** {hw_label} ({hz_label})",
    "- **Methodology & proxy notes:** All three compiled harnesses (`BenchZeroKit`, `BenchAppKit`, `BenchSwiftUI`) index synchronously inside `applicationDidFinishLaunching` and use multi-core `DispatchQueue.concurrentPerform` UTF-8 search. `BenchSwiftUI` uses `ScrollView + LazyVStack` because `SwiftUI.List` over 496k blocks eagerly materializes row descriptors and exceeds 3 GB RAM before Frame 1 on macOS. Blank-frame counts are framework-specific coverage proxies (visible-block coverage in ZeroKit, mounted row geometry in AppKit, native view-hierarchy polling in optional `LegendMarkdown`, and unmeasured `—` in SwiftUI `LazyVStack`).",
    "",
]

frameworks = [
    ("zerokit", "**ZeroKit (Metal)**"),
    ("legendlist", "LegendList (`LegendMarkdown.app`)"),
    ("appkit", "AppKit (`NSTableView`)"),
    ("swiftui", "SwiftUI (`LazyVStack`)"),
]

for sz_key, sz_label in [("10mb", "10 MB Synthetic Markdown"), ("100mb", "100 MB Synthetic Markdown")]:
    lines.append(f"## {sz_label}")
    lines.append("")
    lines.append("| Framework | Cold Open → Frame | Scrub FPS (work p50 / p95 ms) | Scrub Drops | Blank Frames | Resize FPS (work p50 / p95 ms) | Resize Drops | Search (`pageCache`) | Settled RAM | Peak RAM | NSViews | Size |")
    lines.append("| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |")
    summary["runs"][sz_key] = {}
    for fw_key, fw_label in frameworks:
        p = os.path.join(raw_dir, f"{fw_key}_{sz_key}.json")
        if not os.path.exists(p):
            continue
        d = json.load(open(p))
        summary["runs"][sz_key][fw_key] = d
        if "error" in d:
            lines.append(f"| {fw_label} | {d['error']} | — | — | — | — | — | — | — | — | — | {sizes[fw_key]} |")
        else:
            sc = d["scrubPhase"]
            rz = d["resizePhase"]
            search_str = "—" if d.get("searchMs", -1) < 0 else f"{d['searchMs']:.1f} ms ({d['searchMatches']:,})"
            blank_val = d.get("blankFrames", -1)
            blank_str = "—" if blank_val < 0 else f"{blank_val} / {sc['frames']}"
            lines.append(
                f"| {fw_label} | {d['coldOpenToFirstFrameMs']:.1f} ms | "
                f"{sc['fps']:.1f} ({sc['workP50Ms']:.2f} / {sc['workP95Ms']:.2f}) | {sc['droppedFrames']} | {blank_str} | "
                f"{rz['fps']:.1f} ({rz['workP50Ms']:.2f} / {rz['workP95Ms']:.2f}) | {rz['droppedFrames']} | "
                f"{search_str} | "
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
