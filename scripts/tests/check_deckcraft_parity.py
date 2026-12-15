#!/usr/bin/env python3
"""Report DeckCraft coverage. A registry count alone never certifies desktop parity."""
import argparse
import json
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--require-complete", action="store_true")
args = parser.parse_args()
root = Path(__file__).resolve().parents[2]
data = json.loads((root / "src/shared/core/decks/parity/upstream-features.json").read_text())
rows = data["features"]
assert len({row["id"] for row in rows}) == len(rows), "Duplicate feature IDs"
assert all(row["required"] and row["source"] and row["touchSurface"] for row in rows)
complete = [row for row in rows if row["engine"] in ("tested", "host") and row["ios"] == "verified" and row["android"] == "verified" and row["evidence"]]
print(f"DeckCraft: {len(rows)} baseline rows; {len(complete)} fully verified; {len(rows)-len(complete)} incomplete.")
print("Interactive/frontend inventory audit:", "complete" if data["inventoryAuditComplete"] else "pending")
if args.require_complete and (len(complete) != len(rows) or not data["inventoryAuditComplete"]):
    raise SystemExit("Full desktop parity is not complete.")
