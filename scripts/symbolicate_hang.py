#!/usr/bin/env python3
"""Resolve debug hang stacks with Xcode's atos and an archived app dSYM."""
import argparse
from datetime import datetime
import json
from pathlib import Path
import subprocess
import sys
from urllib.request import Request, urlopen

LOAD_ADDRESS = 0x100000000


def dwarf_binary(path):
    if path.is_file():
        return path
    directory = path / "Contents/Resources/DWARF"
    for name in ("Senko", "SenkoApp"):
        candidate = directory / name
        if candidate.is_file():
            return candidate
    candidates = sorted(directory.glob("*")) if directory.is_dir() else []
    return next((candidate for candidate in candidates if candidate.is_file()), None)


def choose_dsym(explicit):
    if explicit:
        path = Path(explicit).expanduser()
        if not path.exists():
            print(f"explicit --dsym does not exist: {path}", file=sys.stderr)
            return None
        print(f"using dSYM: {path}", file=sys.stderr)
        return dwarf_binary(path)
    archives = Path.home() / "Library/Developer/Xcode/Archives"
    candidates = list(archives.glob("**/Senko*.app.dSYM")) if archives.is_dir() else []
    for path in sorted(candidates, key=lambda item: item.stat().st_mtime, reverse=True):
        binary = dwarf_binary(path)
        if binary:
            print(f"using dSYM: {path}", file=sys.stderr)
            return binary
    print("No Senko dSYM found; pass --dsym to resolve app frames.", file=sys.stderr)
    return None


def number(value, default=0):
    try:
        return int(value, 0) if isinstance(value, str) else int(value)
    except (ValueError, TypeError, OverflowError):
        return default


def fetch_live(args):
    base = f"http://{args.host}:{args.port}"
    parameters = {"last": args.last}
    if args.plain:
        payload = {"jsonrpc": "2.0", "id": 1, "method": "debug.hangDetector.dump", "params": parameters}
        request = Request(base + "/", data=json.dumps(payload).encode(), headers={"Content-Type": "application/json"})
        with urlopen(request, timeout=30) as response:
            return json.load(response)
    if not args.token_file:
        raise ValueError("--live requires --token-file from the Senko pairing client; use --plain only for an explicitly unauthenticated server")
    client = Path(__file__).resolve().parent.parent / "tools/debug-rpc/senko_rpc.py"
    result = subprocess.run([sys.executable, str(client), "--url", base, "--token-file", args.token_file,
                             "call", "debug.hangDetector.dump", "--params", json.dumps(parameters)],
                            capture_output=True, text=True, timeout=90)
    if result.returncode:
        raise ValueError(result.stderr.strip() or "The authenticated debug request failed")
    return json.loads(result.stdout)


def render(payload, dsym):
    if isinstance(payload, list):
        events = payload
    elif isinstance(payload, dict):
        if "error" in payload:
            raise ValueError("Debug RPC failed: " + json.dumps(payload["error"], ensure_ascii=False))
        document = payload.get("result", payload)
        if isinstance(document, list):
            events = document
        elif isinstance(document, dict):
            events = document.get("events", [])
        else:
            raise ValueError("RPC result must contain hang events")
    else:
        raise ValueError("Expected hang events or a JSON object containing them")
    if not isinstance(events, list):
        raise ValueError("events must be an array")
    if not events:
        print("(no hang events)")
        return
    binary = choose_dsym(dsym)
    for event in events:
        if not isinstance(event, dict):
            continue
        frames = event.get("frames", [])
        if not isinstance(frames, list):
            frames = []
        try:
            timestamp = datetime.fromtimestamp(float(event.get("timestamp", 0))).isoformat(timespec="milliseconds")
        except (ValueError, TypeError, OverflowError, OSError):
            timestamp = "unknown"
        duration = event.get("durationMs", 0)
        print(f"=== Hang @ {timestamp}  duration={float(duration):.0f}ms  activity=0x{number(event.get('runLoopActivity')):x}  depth={len(frames)} ===")
        resolved = {}
        if binary:
            app_frames = []
            for index, frame in enumerate(frames):
                if not isinstance(frame, dict):
                    continue
                image = frame.get("image") or frame.get("imageName") or "?"
                if image in ("Senko", "SenkoApp", "Senko.debug.dylib", "SenkoApp.debug.dylib", binary.name):
                    app_frames.append((index, number(frame.get("offset", frame.get("imageOffset")))))
            if app_frames:
                command = ["atos", "-arch", "arm64", "-o", str(binary), "-l", hex(LOAD_ADDRESS)]
                command.extend(hex(LOAD_ADDRESS + offset) for _, offset in app_frames)
                try:
                    result = subprocess.run(command, capture_output=True, text=True, timeout=20)
                    if result.returncode == 0:
                        for (index, _), symbol in zip(app_frames, result.stdout.splitlines()):
                            if symbol.strip():
                                resolved[index] = symbol.strip()
                except (OSError, subprocess.TimeoutExpired):
                    pass
        for index, frame in enumerate(frames):
            if not isinstance(frame, dict):
                continue
            image = frame.get("image") or frame.get("imageName") or "?"
            offset = number(frame.get("offset", frame.get("imageOffset")))
            print(f"  #{index}  {image} + 0x{offset:x}")
            if index in resolved:
                print("      " + resolved[index])
                continue
            if frame.get("symbol"):
                print(f"      {frame['symbol']}  (raw addr {frame.get('address', '?')})")
        print()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("path", nargs="?", help="JSON file containing dump output")
    parser.add_argument("--live", action="store_true", help="Pull live from the iOS debug server")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8321)
    parser.add_argument("--last", type=int, default=20)
    parser.add_argument("--dsym", help="Override dSYM path (default: newest Xcode archive)")
    parser.add_argument("--token-file", help="Credential file created by tools/debug-rpc/senko_rpc.py pair")
    parser.add_argument("--plain", action="store_true", help="Explicitly use legacy unauthenticated JSON-RPC")
    args = parser.parse_args()
    if not args.live and not args.path:
        parser.error("provide a JSON path or --live")
    try:
        payload = fetch_live(args) if args.live else json.loads(Path(args.path).read_text())
        render(payload, args.dsym)
    except (OSError, ValueError, TypeError, subprocess.TimeoutExpired) as error:
        print(f"symbolicate_hang: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
