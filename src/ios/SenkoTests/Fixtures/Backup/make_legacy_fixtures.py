#!/usr/bin/env python3
"""Derive the legacy `minisbak` golden fixtures from the two packages the
current exporter wrote (`BackupGoldenFixtureGenerator` in
SenkoTests/Characterization/BackupGoldenFixtureTests.swift).

Written from the backup-restore format description (package layout,
`senkobak-enc/1` / `minisbak-enc/1` key hierarchy and member framing), not from
the app's code. Needs the `cryptography` package.

    python3 -I make_legacy_fixtures.py <fixture-dir> <passphrase>

Reads   plain-flat.senkobak, encrypted-wrapped.senkobak
Writes  legacy-wrapped.minisbak    minisbak/1, every member under
                                   `minisbak-<backup_id>/`, deflated, with
                                   directory entries (the old system-zip shape)
        legacy-encrypted.minisbak  minisbak/1 + minisbak-enc/1, flat layout
"""
import base64
import hashlib
import hmac
import io
import json
import os
import struct
import sys
import zipfile

from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF

MAGIC = b"MBK1"
SEGMENT = 4 * 1024 * 1024
PLAINTEXT_MEMBERS = {"manifest.json", "manifest.mac", "rescue.json", "manifest.rescue.json"}
NOT_IN_INTEGRITY = {"manifest.json", "manifest.mac", "manifest.rescue.json"}


def keys(passphrase: str, salt_b64: str, iterations: int, prefix: str) -> dict:
    kek = hashlib.pbkdf2_hmac("sha256", passphrase.encode("utf-8"), base64.b64decode(salt_b64), iterations, 32)

    def sub(label: str) -> bytes:
        return HKDF(algorithm=hashes.SHA256(), length=32, salt=None, info=label.encode()).derive(kek)

    k = {name: sub(f"{prefix}/{name}") for name in ("data", "secrets", "mac", "verify")}
    k["verifier"] = base64.b64encode(hmac.new(k["verify"], f"{prefix}-v1".encode(), hashlib.sha256).digest()[:16]).decode()
    return k


def self_test() -> None:
    """The published vectors for both label prefixes."""
    k = keys("correct horse battery staple", "AAECAwQFBgcICQoLDA0ODw==", 1000, "senkobak")
    assert k["data"].hex() == "0b57a06cf12504d1b7c5cbd4365bc21463e976ccce5f1f9187f6f4f65d5207b2"
    assert k["secrets"].hex() == "fcc0c643ca9c96af95ccf7d33452dabdd6f072d0a1df98baa4be21f11ccc3f28"
    assert k["mac"].hex() == "20e2b25e2ad275546373c714bcaefcd423bf9098d5f808b5ccac997eece31a29"
    assert k["verify"].hex() == "0f3453b563a7e499257fd54d5af7be9855090a1fa41c9e15ba2b235e5ae81e51"
    assert k["verifier"] == "mq8q8uPmy3rv/RHrxHEL/Q=="
    mac = base64.b64encode(hmac.new(k["mac"], b'{"format":"senkobak/1","backup_id":"vector"}', hashlib.sha256).digest())
    assert mac.decode() == "tYTiwI0Xni/ElMe6l1J90tmw+aFhQbeWviZGvOzTaWQ="
    m = keys("correct horse battery staple", "AAECAwQFBgcICQoLDA0ODw==", 1000, "minisbak")
    assert m["data"].hex() == "ae303eafb0a710d3e05d5534afa94cf3fe54f6f84bee1321fa9695e69105f8d3"
    assert m["verifier"] == "OOjvlVxNdfSCOrpE9JMI8A=="
    mac = base64.b64encode(hmac.new(m["mac"], b'{"format":"minisbak/1","backup_id":"vector"}', hashlib.sha256).digest())
    assert mac.decode() == "14yuPzidILM2o72V74e2Nau1bMWeji2FxCXgEWVV3fI="


def decrypt(blob: bytes, key: bytes, path: str) -> bytes:
    assert blob[:4] == MAGIC, path
    out, pos, i = b"", 4, 0
    while pos < len(blob):
        (n,) = struct.unpack(">I", blob[pos:pos + 4])
        seg = blob[pos + 4:pos + 4 + n]
        out += AESGCM(key).decrypt(seg[:12], seg[12:], f"{path}#{i}".encode())
        pos, i = pos + 4 + n, i + 1
    return out


def encrypt(plain: bytes, key: bytes, path: str) -> bytes:
    out = bytearray(MAGIC)
    for i, start in enumerate(range(0, len(plain), SEGMENT)):
        nonce = os.urandom(12)
        seg = nonce + AESGCM(key).encrypt(nonce, plain[start:start + SEGMENT], f"{path}#{i}".encode())
        out += struct.pack(">I", len(seg)) + seg
    return bytes(out)


def read_members(path: str) -> dict:
    """Package-root-relative member name -> bytes, wrapper directory removed."""
    with zipfile.ZipFile(path) as z:
        files = {i.filename: z.read(i) for i in z.infolist() if not i.is_dir()}
    tops = {n.split("/", 1)[0] for n in files}
    if len(tops) == 1 and all("/" in n for n in files):
        top = tops.pop()
        if f"{top}/manifest.json" in files:
            files = {n[len(top) + 1:]: b for n, b in files.items()}
    return files


def pretty(obj) -> bytes:
    return json.dumps(obj, indent=2, sort_keys=True, ensure_ascii=False, separators=(",", " : ")).encode()


def write_wrapped(out: str, wrapper: str, members: dict) -> None:
    dirs = set()
    for name in members:
        parts = name.split("/")[:-1]
        for i in range(1, len(parts) + 1):
            dirs.add("/".join(parts[:i]))
    with zipfile.ZipFile(out, "w", compression=zipfile.ZIP_DEFLATED) as z:
        z.writestr(zipfile.ZipInfo(f"{wrapper}/"), b"")
        for d in sorted(dirs):
            z.writestr(zipfile.ZipInfo(f"{wrapper}/{d}/"), b"")
        for name in sorted(members):
            z.writestr(f"{wrapper}/{name}", members[name])


def write_flat(out: str, members: dict) -> None:
    with zipfile.ZipFile(out, "w", compression=zipfile.ZIP_STORED) as z:
        for name in sorted(members):
            z.writestr(name, members[name])


def main() -> None:
    self_test()
    folder, passphrase = sys.argv[1], sys.argv[2]

    # 1. minisbak/1, wrapped, deflated. The integrity map does not cover
    #    manifest.json, so only the format string changes.
    plain = read_members(os.path.join(folder, "plain-flat.senkobak"))
    manifest = json.loads(plain["manifest.json"])
    manifest["format"] = "minisbak/1"
    members = dict(plain)
    members["manifest.json"] = pretty(manifest)
    members.pop("manifest.rescue.json", None)
    write_wrapped(os.path.join(folder, "legacy-wrapped.minisbak"), f"minisbak-{manifest['backup_id']}", members)

    # 2. minisbak-enc/1, flat: decrypt the senkobak-enc/1 fixture, re-encrypt
    #    under the `minisbak` labels with a fresh salt, rebuild integrity + MAC.
    enc = read_members(os.path.join(folder, "encrypted-wrapped.senkobak"))
    manifest = json.loads(enc["manifest.json"])
    kdf = manifest["encryption"]["kdf"]
    old = keys(passphrase, kdf["salt"], kdf.get("iterations", 600000), "senkobak")
    salt = base64.b64encode(os.urandom(16)).decode()
    new = keys(passphrase, salt, kdf.get("iterations", 600000), "minisbak")
    out = {}
    for name, data in enc.items():
        if name in PLAINTEXT_MEMBERS:
            if name == "rescue.json":
                out[name] = data
            continue
        assert name.endswith(".enc"), name
        which = "secrets" if name == "secrets.json.enc" else "data"
        out[name] = encrypt(decrypt(data, old[which], name), new[which], name)
    manifest["format"] = "minisbak/1"
    manifest["encryption"]["scheme"] = "minisbak-enc/1"
    manifest["encryption"]["kdf"]["salt"] = salt
    manifest["encryption"]["verifier"] = new["verifier"]
    manifest.pop("manifest_mac", None)
    manifest["integrity"] = {n: hashlib.sha256(b).hexdigest() for n, b in out.items() if n not in NOT_IN_INTEGRITY}
    out["manifest.json"] = pretty(manifest)
    out["manifest.mac"] = base64.b64encode(hmac.new(new["mac"], out["manifest.json"], hashlib.sha256).digest())
    write_flat(os.path.join(folder, "legacy-encrypted.minisbak"), out)
    print("ok")


if __name__ == "__main__":
    main()
