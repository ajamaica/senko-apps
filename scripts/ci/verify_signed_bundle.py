#!/usr/bin/env python3
"""Reject unsigned or tampered AABs before exporting production artifacts."""

import os
import re
import subprocess
import sys
import zipfile
from pathlib import Path

bundle = Path(sys.argv[1])
with zipfile.ZipFile(bundle) as archive:
    names = [name.upper() for name in archive.namelist()]
    if not any(
        name.startswith("META-INF/") and name.endswith((".RSA", ".EC", ".DSA"))
        for name in names
    ):
        sys.exit("Release AAB is unsigned: missing signature block")
env = os.environ.copy()
# Self-signed Android upload certificates are expected; do not use -strict,
# which rejects their trust chain even when the bundle signature is valid.
result = subprocess.run(
    [
        "jarsigner",
        "-J-Duser.language=en",
        "-J-Duser.country=US",
        "-verify",
        str(bundle),
    ],
    env=env,
    check=False,
    capture_output=True,
    text=True,
)
if (
    result.returncode
    or "jar verified." not in result.stdout
    or "unsigned entries" in result.stdout
):
    sys.exit("Release AAB signature verification failed")
expected = os.environ.get("SENKO_UPLOAD_CERT_SHA256", "").replace(":", "").upper()
if not re.fullmatch(r"[0-9A-F]{64}", expected):
    sys.exit(
        "Set SENKO_UPLOAD_CERT_SHA256 to the expected upload certificate fingerprint"
    )
certificate = subprocess.run(
    [
        "keytool",
        "-J-Duser.language=en",
        "-J-Duser.country=US",
        "-printcert",
        "-jarfile",
        str(bundle),
    ],
    capture_output=True,
    text=True,
    check=True,
)
fingerprints = re.findall(r"SHA256: ([0-9A-F:]+)", certificate.stdout)
if len(fingerprints) != 1 or fingerprints[0].replace(":", "") != expected:
    sys.exit("Release AAB was signed with an unexpected certificate")
print("Release AAB signature and upload certificate verified.")
