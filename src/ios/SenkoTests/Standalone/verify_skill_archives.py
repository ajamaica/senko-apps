"""Compatibility entry point for the shared skill-archive adapter checks."""
from pathlib import Path
import subprocess
root = Path(__file__).resolve().parents[4]
subprocess.run(["sh", str(root / "scripts/tests/test_skill_archives.sh")], check=True)
