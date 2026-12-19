#!/usr/bin/env python3
"""
ZeroKit Thin MCP Stdio Server Wrapper (~120 lines, zero external dependencies).

Exposes ZeroKit's headless `--agent-inspect` semantic UI & Metal compositor inspector
to any MCP-compatible coding agent (Claude Code, Codex, Antigravity) over JSON-RPC 2.0 stdio:
  - `zerokit_inspect`: render offscreen Retina frame, dump HitRegions + NSAccessibility tree,
    execute ordered actions by semantic ID (click, scroll, step, resize), and assert invariants.
  - `zerokit_diagnose_click`: run Z-order / clip-rect ghost-click occlusion diagnosis on any target ID.

Usage in MCP config:
  {
    "command": "python3",
    "args": ["/path/to/ZeroKit/Scripts/zerokit-mcp.py"]
  }
"""

import json
import os
import subprocess
import sys

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))


def resolve_binary() -> list[str]:
    candidates = [
        os.path.join(REPO_ROOT, "ZeroKitShowcase.app", "Contents", "MacOS", "ZeroKitShowcase"),
        os.path.join(REPO_ROOT, ".build", "release", "ZeroKitShowcase"),
        os.path.join(REPO_ROOT, ".build", "debug", "ZeroKitShowcase"),
    ]
    for path in candidates:
        if os.path.isfile(path) and os.access(path, os.X_OK):
            return [path]
    return ["swift", "run", "--package-path", REPO_ROOT, "ZeroKitShowcase"]


def run_inspect(arguments: dict) -> dict:
    cmd = resolve_binary() + ["--agent-inspect"]
    if arguments.get("tab"):
        cmd += ["--tab", str(arguments["tab"])]
    if arguments.get("submode"):
        cmd += ["--submode", str(arguments["submode"])]
    if arguments.get("size"):
        cmd += ["--size", str(arguments["size"])]
    if arguments.get("light"):
        cmd.append("--light")
    if arguments.get("screenshot"):
        cmd += ["--screenshot", str(arguments["screenshot"])]
    if arguments.get("actions"):
        cmd += ["--actions", json.dumps(arguments["actions"])]
    if arguments.get("assert_invariants"):
        cmd.append("--assert-invariants")

    proc = subprocess.run(cmd, capture_output=True, text=True, timeout=60, cwd=REPO_ROOT)
    text = proc.stdout.strip() or proc.stderr.strip()
    return {
        "content": [{"type": "text", "text": text}],
        "isError": proc.returncode != 0,
    }


TOOLS = [
    {
        "name": "zerokit_inspect",
        "description": (
            "Render a ZeroKit tab offscreen at 2x Retina, inspect its semantic HitRegion & "
            "NSAccessibility tree, run deterministic interaction steps (click/scroll/step/resize), "
            "and verify 120 Hz encode & ghost-click invariants."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "tab": {
                    "type": "string",
                    "enum": ["grid", "lists", "glass", "motion", "controls", "text", "timemachine"],
                },
                "submode": {"type": "string"},
                "size": {"type": "string", "description": "Viewport size in pt, e.g. '1280x820'"},
                "light": {"type": "boolean"},
                "screenshot": {"type": "string", "description": "Optional output PNG path"},
                "actions": {
                    "type": "array",
                    "items": {"type": "object"},
                    "description": "Ordered actions: click, scroll, step, resize, diagnose_click",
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
                "tab": {"type": "string"},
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
        except json.JSONDecodeError:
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
                    "serverInfo": {"name": "zerokit-inspect", "version": "1.0.0"},
                },
            })
        elif method == "notifications/initialized":
            continue
        elif method == "tools/list":
            send({"jsonrpc": "2.0", "id": req_id, "result": {"tools": TOOLS}})
        elif method == "tools/call":
            name = params.get("name")
            args = params.get("arguments") or {}
            if name == "zerokit_inspect":
                res = run_inspect(args)
            elif name == "zerokit_diagnose_click":
                res = run_inspect({
                    "tab": args.get("tab", "lists"),
                    "submode": args.get("submode", ""),
                    "size": args.get("size", "1280x820"),
                    "actions": [{"op": "diagnose_click", "id": args["target_id"]}],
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
