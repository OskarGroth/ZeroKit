#!/usr/bin/env python3
from __future__ import annotations
"""
ZeroKit Thin MCP Stdio Server Wrapper (zero external dependencies).

Exposes ZeroKit's headless `--agent-inspect` semantic UI & Metal compositor inspector
to any MCP-compatible coding agent (Claude Code, Codex, Antigravity) over JSON-RPC 2.0 stdio:
  - `zerokit_inspect`: render offscreen Retina frame, dump HitRegions + real NSAccessibility
    hierarchy, execute ordered actions by semantic ID (click, hover, drag, scroll, step, resize, type, key, record),
    optionally return a base64 PNG image block, and assert 120 Hz + zero-occlusion invariants.
  - `zerokit_diagnose_click`: run Z-order / clip-rect ghost-click occlusion diagnosis on any target ID.

Usage in MCP config:
  {
    "command": "python3",
    "args": ["/path/to/ZeroKit/Scripts/zerokit-mcp.py"]
  }
"""

import base64
import json
import os
import plistlib
import subprocess
import sys
import tempfile

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))

VALID_SUBMODES = [
    "feed", "100k", "10mb", "100mb", "stream", "benchmark",
    "liquid", "reflow", "reflow3d", "reflow_ar", "swipe", "shatter", "shatter_window", "sheet",
    "1984", "1997", "2001", "2009", "2007", "2014", "2026",
]


def _resolve_bundle_executable(app_path: str) -> str | None:
    info_plist = os.path.join(app_path, "Contents", "Info.plist")
    macos_dir = os.path.join(app_path, "Contents", "MacOS")
    if os.path.isfile(info_plist):
        try:
            with open(info_plist, "rb") as f:
                info = plistlib.load(f)
            exe_name = info.get("CFBundleExecutable")
            if isinstance(exe_name, str) and exe_name:
                cand = os.path.join(macos_dir, exe_name)
                if os.path.isfile(cand) and os.access(cand, os.X_OK):
                    return cand
        except Exception:
            pass
    if os.path.isdir(macos_dir):
        for name in sorted(os.listdir(macos_dir)):
            cand = os.path.join(macos_dir, name)
            if os.path.isfile(cand) and os.access(cand, os.X_OK):
                return cand
    return None


def _is_trusted_binary(path: str) -> bool:
    real = os.path.realpath(path)
    trusted_roots = [os.path.realpath(REPO_ROOT)]
    env_bin = os.environ.get("ZEROKIT_APP_BINARY")
    if env_bin:
        trusted_roots.append(os.path.realpath(os.path.expanduser(env_bin)))
    extra = os.environ.get("ZEROKIT_TRUSTED_BINARIES", "")
    for item in extra.split(os.pathsep):
        item = item.strip()
        if item:
            trusted_roots.append(os.path.realpath(os.path.expanduser(item)))
    for root in trusted_roots:
        if real == root or real.startswith(root + os.sep):
            return True
    return False


def resolve_binary(override_binary: str | None = None) -> tuple[list[str], int]:
    """Return the requested trusted binary, `ZEROKIT_APP_BINARY`, freshest Showcase binary, or `swift run`."""
    explicit = override_binary or os.environ.get("ZEROKIT_APP_BINARY")
    if explicit:
        expanded = os.path.expanduser(explicit).rstrip(os.sep)
        resolved = expanded
        if os.path.isdir(expanded) and expanded.endswith(".app"):
            bundle_exe = _resolve_bundle_executable(expanded)
            if bundle_exe:
                resolved = bundle_exe
        if override_binary and not _is_trusted_binary(resolved):
            raise PermissionError(
                f"Binary '{override_binary}' is outside trusted roots. "
                "Set ZEROKIT_APP_BINARY or ZEROKIT_TRUSTED_BINARIES to authorize external ZeroKit binaries."
            )
        if os.path.isfile(resolved) and os.access(resolved, os.X_OK):
            return [resolved], 60
        raise FileNotFoundError(f"ZeroKit binary not found or not executable: {resolved}")

    candidates = [
        os.path.join(REPO_ROOT, "ZeroKitShowcase.app", "Contents", "MacOS", "ZeroKitShowcase"),
        os.path.join(REPO_ROOT, ".build", "release", "ZeroKitShowcase"),
        os.path.join(REPO_ROOT, ".build", "debug", "ZeroKitShowcase"),
    ]
    existing = [p for p in candidates if os.path.isfile(p) and os.access(p, os.X_OK)]
    if existing:
        newest = max(existing, key=os.path.getmtime)
        return [newest], 60
    return ["swift", "run", "--package-path", REPO_ROOT, "ZeroKitShowcase"], 180


def _normalize_action(action: object) -> object:
    """Expand `from` / `to` points ([x, y] or {"x", "y"}) into the inspector's fromX/fromY/toX/toY."""
    if not isinstance(action, dict):
        return action
    out = {k: v for k, v in action.items() if k not in ("from", "to")}
    for name in ("from", "to"):
        point = action.get(name)
        if isinstance(point, dict):
            point = [point.get("x"), point.get("y")]
        if isinstance(point, (list, tuple)) and len(point) == 2:
            out.setdefault(f"{name}X", point[0])
            out.setdefault(f"{name}Y", point[1])
    return out


def run_inspect(arguments: dict) -> dict:
    try:
        cmd, timeout_s = resolve_binary(arguments.get("binary"))
    except (PermissionError, FileNotFoundError) as exc:
        return {"content": [{"type": "text", "text": str(exc)}], "isError": True}
    cmd = cmd + ["--agent-inspect"]
    if arguments.get("tab"):
        cmd += ["--tab", str(arguments["tab"])]
    if arguments.get("submode"):
        cmd += ["--submode", str(arguments["submode"])]
    if arguments.get("size"):
        cmd += ["--size", str(arguments["size"])]
    if arguments.get("light"):
        cmd.append("--light")
    if arguments.get("view"):
        cmd += ["--view", str(arguments["view"])]
    if arguments.get("extra_args") and isinstance(arguments["extra_args"], list):
        cmd += [str(a) for a in arguments["extra_args"]]

    include_image = bool(arguments.get("include_image"))
    screenshot_path = arguments.get("screenshot")
    temp_png = None
    if include_image and not screenshot_path:
        fd, temp_png = tempfile.mkstemp(prefix="zerokit_mcp_", suffix=".png")
        os.close(fd)
        screenshot_path = temp_png

    if screenshot_path:
        cmd += ["--screenshot", str(screenshot_path)]
    if arguments.get("actions"):
        actions = arguments["actions"]
        if isinstance(actions, list):
            actions = [_normalize_action(a) for a in actions]
        cmd += ["--actions", json.dumps(actions)]
    if arguments.get("assert_invariants"):
        cmd.append("--assert-invariants")

    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout_s, cwd=REPO_ROOT)
    except subprocess.TimeoutExpired:
        if temp_png and os.path.exists(temp_png):
            os.unlink(temp_png)
        return {
            "content": [{"type": "text", "text": f"ZeroKit inspect timed out after {timeout_s}s."}],
            "isError": True,
        }
    except OSError as exc:
        if temp_png and os.path.exists(temp_png):
            os.unlink(temp_png)
        return {
            "content": [{"type": "text", "text": f"Failed to execute ZeroKit inspect binary: {exc}"}],
            "isError": True,
        }

    stdout = proc.stdout.strip()
    stderr = proc.stderr.strip()
    is_error = proc.returncode != 0

    if stdout:
        try:
            json.loads(stdout)
            text = stdout
        except json.JSONDecodeError:
            text = stdout + (f"\n[stderr]\n{stderr}" if stderr else "")
            is_error = True
    else:
        text = stderr or f"ZeroKit inspect exited with code {proc.returncode} and empty output."
        is_error = True

    content: list[dict] = [{"type": "text", "text": text}]
    if not is_error and include_image and screenshot_path and os.path.isfile(screenshot_path):
        try:
            raw = open(screenshot_path, "rb").read()
            if raw:
                b64 = base64.b64encode(raw).decode("ascii")
                content.append({"type": "image", "data": b64, "mimeType": "image/png"})
        except OSError:
            pass
    if temp_png and os.path.exists(temp_png):
        try:
            os.unlink(temp_png)
        except OSError:
            pass

    return {"content": content, "isError": is_error}


TOOLS = [
    {
        "name": "zerokit_inspect",
        "description": (
            "Render any ZeroKit app or tab offscreen at 2x Retina, inspect its semantic HitRegion & "
            "NSAccessibility tree, run deterministic interaction steps (click/hover/drag/scroll/step/resize/type/key/record), "
            "report the semantic changes each step caused, and verify 120 Hz encode & ghost-click invariants."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "binary": {
                    "type": "string",
                    "description": "Optional path to any ZeroKit-powered executable or .app bundle (defaults to ZEROKIT_APP_BINARY or ZeroKitShowcase).",
                },
                "tab": {
                    "type": "string",
                    "description": "Tab or route name (e.g. 'grid', 'lists', 'glass', 'motion', 'controls', 'text', 'timemachine', or custom app route).",
                },
                "submode": {
                    "type": "string",
                    "description": "Optional submode identifier (e.g. '100k', 'liquid', 'reflow', '2026', or custom app submode).",
                },
                "extra_args": {
                    "type": "array",
                    "items": {"type": "string"},
                    "description": "Optional extra CLI arguments forwarded to custom ZeroKit binaries.",
                },
                "size": {"type": "string", "description": "Viewport size in pt, e.g. '1280x820'"},
                "light": {"type": "boolean"},
                "view": {
                    "type": "string",
                    "enum": ["full", "reading", "navigation"],
                    "description": "Output projection verbosity: 'full' (default), 'reading' (compact controls + visible text), or 'navigation' (compact interactive controls only).",
                },
                "screenshot": {"type": "string", "description": "Optional output PNG path"},
                "include_image": {
                    "type": "boolean",
                    "description": "When true, also returns the rendered Retina PNG as an MCP image content block.",
                },
                "actions": {
                    "type": "array",
                    "description": "Ordered interactions to execute before capturing final state.",
                    "items": {
                        "type": "object",
                        "properties": {
                            "op": {
                                "type": "string",
                                "enum": [
                                    "step", "click", "diagnose_click", "hover", "drag", "scroll",
                                    "resize", "type", "key", "record",
                                ],
                            },
                            "id": {
                                "type": "string",
                                "description": "Semantic HitRegion ID (for click/diagnose_click/hover; for drag, starts at the region's center)",
                            },
                            "x": {"type": "number", "description": "Fallback point X in pt (for click/hover)"},
                            "y": {"type": "number", "description": "Fallback point Y in pt (for click/hover)"},
                            "clear": {"type": "boolean", "description": "Move the pointer off the canvas (for hover)"},
                            "from": {
                                "description": "Start point in pt (for drag without `id`, or a record pointer sweep)",
                                "oneOf": [
                                    {"type": "array", "items": {"type": "number"}, "minItems": 2, "maxItems": 2},
                                    {
                                        "type": "object",
                                        "properties": {"x": {"type": "number"}, "y": {"type": "number"}},
                                        "required": ["x", "y"],
                                    },
                                ],
                            },
                            "to": {
                                "description": "End point in pt (for drag, or a record pointer sweep)",
                                "oneOf": [
                                    {"type": "array", "items": {"type": "number"}, "minItems": 2, "maxItems": 2},
                                    {
                                        "type": "object",
                                        "properties": {"x": {"type": "number"}, "y": {"type": "number"}},
                                        "required": ["x", "y"],
                                    },
                                ],
                            },
                            "dx": {"type": "number", "description": "Horizontal delta in pt (for scroll, or drag without `to`)"},
                            "dy": {"type": "number", "description": "Vertical delta in pt (for scroll, or drag without `to`)"},
                            "frames": {"type": "integer", "description": "Frame count (step 1..600, drag 2..600, record 1..1800)"},
                            "dt": {"type": "number", "description": "Timestep in seconds (step default 1/120; drag and record 1/30)"},
                            "dir": {"type": "string", "description": "Output directory for PNG frames (required for record, optional for drag)"},
                            "scale": {"type": "number", "description": "Capture scale 1..3 (for drag/record)"},
                            "width": {"type": "number", "description": "New viewport width in pt (for resize)"},
                            "height": {"type": "number", "description": "New viewport height in pt (for resize)"},
                            "text": {"type": "string", "description": "Text to insert into active editor (for type)"},
                            "key": {
                                "type": "string",
                                "description": "Key name e.g. return/escape/tab/left/home, or a single letter or digit (for key)",
                            },
                            "cmd": {"type": "boolean", "description": "Hold Command modifier (for key)"},
                            "shift": {"type": "boolean", "description": "Hold Shift modifier (for key)"},
                            "option": {"type": "boolean", "description": "Hold Option modifier (for key)"},
                            "control": {"type": "boolean", "description": "Hold Control modifier (for key)"},
                        },
                        "required": ["op"],
                    },
                },
                "assert_invariants": {"type": "boolean"},
            },
        },
    },
    {
        "name": "zerokit_diagnose_click",
        "description": (
            "Check whether a target HitRegion ID is reachable or intercepted by a higher-zOrder "
            "or ancestor-clipped layer in ZeroKit's Metal scene."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "binary": {
                    "type": "string",
                    "description": "Optional path to any ZeroKit-powered executable or .app bundle.",
                },
                "tab": {
                    "type": "string",
                    "description": "Tab or route name.",
                },
                "submode": {"type": "string"},
                "target_id": {"type": "string"},
                "size": {"type": "string"},
            },
            "required": ["target_id"],
        },
    },
]


def send(obj: dict) -> None:
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()


def main() -> None:
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            req = json.loads(line)
        except json.JSONDecodeError as exc:
            send({
                "jsonrpc": "2.0",
                "id": None,
                "error": {"code": -32700, "message": f"Parse error: {exc}"},
            })
            continue
        if not isinstance(req, dict):
            continue
        req_id = req.get("id")
        method = req.get("method")
        params = req.get("params") or {}

        if method == "initialize":
            send({
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "protocolVersion": "2024-11-05",
                    "capabilities": {"tools": {}},
                    "serverInfo": {"name": "zerokit-inspect", "version": "1.1.0"},
                },
            })
        elif method == "notifications/initialized":
            continue
        elif method == "ping":
            send({"jsonrpc": "2.0", "id": req_id, "result": {}})
        elif method == "tools/list":
            send({"jsonrpc": "2.0", "id": req_id, "result": {"tools": TOOLS}})
        elif method == "tools/call":
            name = params.get("name")
            args = params.get("arguments")
            if not isinstance(args, dict):
                args = {}
            if name == "zerokit_inspect":
                res = run_inspect(args)
            elif name == "zerokit_diagnose_click":
                target_id = args.get("target_id")
                if not isinstance(target_id, str) or not target_id.strip():
                    res = {
                        "content": [{"type": "text", "text": "Missing required argument: 'target_id'."}],
                        "isError": True,
                    }
                else:
                    res = run_inspect({
                        "binary": args.get("binary"),
                        "tab": args.get("tab", "lists"),
                        "submode": args.get("submode", ""),
                        "size": args.get("size", "1280x820"),
                        "actions": [{"op": "diagnose_click", "id": target_id}],
                    })
            else:
                res = {"content": [{"type": "text", "text": f"Unknown tool: {name}"}], "isError": True}
            send({"jsonrpc": "2.0", "id": req_id, "result": res})
        elif req_id is not None:
            send({
                "jsonrpc": "2.0",
                "id": req_id,
                "error": {"code": -32601, "message": f"Method not found: {method}"},
            })


if __name__ == "__main__":
    main()
