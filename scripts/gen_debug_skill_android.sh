#!/bin/bash
# Stage the independently authored Android manual and clients for debug builds.
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
exec python3 - "$repo_root" <<'PY'
import os
from pathlib import Path
import sys
import tempfile

root = Path(sys.argv[1])
sources = {
    'SKILL.md': 'docs/debug-rpc/android.md',
    'examples/senko_rpc_android.py': 'tools/debug-rpc/senko_rpc_android.py',
    'examples/curl.md': 'docs/debug-rpc/android-curl.md',
}
try:
    # Validate the complete input set before touching any previous output.
    payloads = {name: (root / source).read_bytes() for name, source in sources.items()}
    destination = root / 'src/android/app/src/debug/assets/debug-skill'
    for name, content in payloads.items():
        target = destination / name
        if target.is_file() and target.read_bytes() == content:
            target.chmod(0o644)
            continue
        target.parent.mkdir(parents=True, exist_ok=True)
        descriptor, temporary = tempfile.mkstemp(prefix='.' + target.name + '.', dir=target.parent)
        try:
            with os.fdopen(descriptor, 'wb') as output:
                output.write(content)
                os.fchmod(output.fileno(), 0o644)
            os.replace(temporary, target)
        finally:
            if os.path.exists(temporary):
                os.unlink(temporary)
except OSError as error:
    print(f'Android debug asset staging failed: {error}', file=sys.stderr)
    sys.exit(1)
PY
