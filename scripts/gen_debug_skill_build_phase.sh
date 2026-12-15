#!/bin/sh
# Xcode invokes this entry point from the iOS project directory.
set -eu
repository=$(CDPATH= cd -- "${SRCROOT:?SRCROOT is required}/../.." && pwd)
if [ "${CONFIGURATION:-}" = Debug ]; then
    exec /bin/bash "$repository/scripts/gen_debug_skill.sh"
fi
# Keep the generated file present for Xcode's source discovery while ensuring
# a Release build never embeds the manual or executable client source.
python3 - "$repository/src/ios/Generated/DebugSkillGenerated.swift" <<'PY'
import os
from pathlib import Path
import sys
import tempfile
output = Path(sys.argv[1])
output.parent.mkdir(parents=True, exist_ok=True)
fields = ('skillMarkdownB64', 'clientPythonB64', 'clientNodeB64', 'clientBashB64')
content = ('#if DEBUG\nenum DebugSkillGenerated {\n' + ''.join(
    f'    static let {field} = ""\n' for field in fields) + '}\n#endif\n').encode()
if not output.exists() or output.read_bytes() != content:
    fd, name = tempfile.mkstemp(prefix='.debug-skill-', dir=output.parent)
    try:
        with os.fdopen(fd, 'wb') as stream:
            stream.write(content)
        os.replace(name, output)
    finally:
        if os.path.exists(name):
            os.unlink(name)
PY
