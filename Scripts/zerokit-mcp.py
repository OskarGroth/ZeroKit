#!/usr/bin/env python3
"""
ZeroKit Thin MCP Stdio Server Wrapper (zero external dependencies).

Exposes ZeroKit's headless `--agent-inspect` semantic UI & Metal compositor inspector
to any MCP-compatible coding agent (Claude Code, Codex, Antigravity) over JSON-RPC 2.0 stdio:
  - `zerokit_inspect`: render offscreen Retina frame, dump HitRegions + real NSAccessibility
    hierarchy, execute ordered actions by semantic ID (click, scroll, step, resize, type, key),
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
import subprocess
import sys
import tempfile

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))

VALID_SUBMODES = [
    "feed", "100k", "10mb", "100mb", "stream", "benchmark",
    "liquid", "reflow", "reflow3d", "reflow_ar", "swipe", "shatter", "shatter_window", "sheet",
    "1984", "1997", "2001", "2009", "2007", "2014", "2026",
]


def resolve_binary() -> tuple[list[str], int]:
    """Return the freshest executable binary by mtime, or fall back to `swift run`."""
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


def run_inspect(arguments: dict) -> dict:
    cmd, timeout_s = resolve_binary()
    cmd = cmd + ["--agent-inspect"]
    if arguments.get("tab"):
        cmd += ["--tab", str(arguments["tab"])]
    if arguments.get("submode"):
        cmd += ["--submode", str(arguments["submode"])]
    if arguments.get("size"):
        cmd += ["--size", str(arguments["size"])]
    if arguments.get("light"):
        cmd.append("--light")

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
        cmd += ["--actions", json.dumps(arguments["actions"])]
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
            "Render a ZeroKit tab offscreen at 2x Retina, inspect its semantic HitRegion & "
            "NSAccessibility tree, run deterministic interaction steps (click/scroll/step/resize/type/key), "
            "and verify 120 Hz encode & ghost-click invariants."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "tab": {
                    "type": "string",
                    "enum": ["grid", "lists", "glass", "motion", "controls", "text", "timemachine"],
                },
                "submode": {"type": "string", "enum": VALID_SUBMODES},
                "size": {"type": "string", "description": "Viewport size in pt, e.g. '1280x820'"},
                "light": {"type": "boolean"},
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
                                "enum": ["step", "click", "diagnose_click", "scroll", "resize", "type", "key"],
                            },
                            "id": {"type": "string", "description": "Semantic HitRegion ID (for click/diagnose_click)"},
                            "x": {"type": "number", "description": "Fallback point X in pt"},
                            "y": {"type": "number", "description": "Fallback point Y in pt"},
                            "dy": {"type": "number", "description": "Vertical scroll delta in pt (for scroll)"},
                            "frames": {"type": "integer", "description": "Frame count 1..600 (for step)"},
                            "dt": {"type": "number", "description": "Timestep in seconds (for step, default 1/120)"},
                            "width": {"type": "number", "description": "New viewport width in pt (for resize)"},
                            "height": {"type": "number", "description": "New viewport height in pt (for resize)"},
                            "text": {"type": "string", "description": "Text to insert into active editor (for type)"},
                            "key": {"type": "string", "description": "Key name e.g. return/escape/tab/backspace (for key)"},
                            "cmd": {"type": "boolean", "description": "Hold Command modifier (for key)"},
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
                "tab": {
                    "type": "string",
                    "enum": ["grid", "lists", "glass", "motion", "controls", "text", "timemachine"],
                },
                "submode": {"type": "string", "enum": VALID_SUBMODES},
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
