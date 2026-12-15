#!/usr/bin/env python3
"""Build the iOS Rust seed without iSH tools or host symlink extraction.

The data tree stores link targets as regular files. The metadata manifest records
Linux inode types, modes and hardlink groups; Rust reconstructs them on import.
"""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import stat
import tarfile
import zipfile

SHA256 = "f31202c4070c4ef7de9e157e1bd01cb4da3a2150035d74ea5372c5e86f1efac1"
MAX_FILES = 16384
MAX_BYTES = 64 * 1024 * 1024


def canonical(name):
    path = PurePosixPath(name)
    if path.is_absolute() or ".." in path.parts or "\0" in name or len(name.encode()) > 4096:
        raise ValueError(f"Invalid archive path: {name!r}")
    return "/" + "/".join(path.parts)


def build(archive, output):
    if hashlib.sha256(archive.read_bytes()).hexdigest() != SHA256:
        raise ValueError("Expected pinned Alpine 3.21.0 AArch64 archive")
    records, payloads = {}, {}
    with tarfile.open(archive) as tar:
        members = tar.getmembers()
        if len(members) > MAX_FILES or sum(m.size for m in members) > MAX_BYTES:
            raise ValueError("Seed exceeds runtime import bounds")
        by_path = {canonical(m.name): m for m in members}
        if len(by_path) != len(members):
            raise ValueError("Duplicate archive paths")
        for index, (path, member) in enumerate(sorted(by_path.items()), 1):
            parent = PurePosixPath(path).parent
            while str(parent) != "/":
                if str(parent) not in by_path or not by_path[str(parent)].isdir():
                    raise ValueError(f"Non-directory archive ancestor: {path}")
                parent = parent.parent
            if member.isdir():
                kind, data = stat.S_IFDIR, b""
            elif member.isfile():
                kind, data = stat.S_IFREG, tar.extractfile(member).read()
            elif member.issym():
                kind, data = stat.S_IFLNK, member.linkname.encode()
                if not data or b"\0" in data or len(data) > 4096:
                    raise ValueError("Invalid guest symlink")
            elif member.islnk():
                continue  # Resolve forward references after regular files.
            else:
                raise ValueError(f"Unsupported seed member: {path}")
            records[path] = dict(path=path, inode=index, mode=kind | (member.mode & 0o7777),
                                 uid=member.uid, gid=member.gid, rdev=0)
            payloads[path] = data
        pending = {path: m for path, m in by_path.items() if m.islnk()}
        while pending:
            progressed = False
            for path, member in list(pending.items()):
                target = canonical(member.linkname)
                if target not in records:
                    continue
                record = records[target]
                if stat.S_IFMT(record["mode"]) == stat.S_IFDIR:
                    raise ValueError("Directory hardlink in seed")
                records[path] = dict(record, path=path)
                payloads[path] = payloads[target]
                del pending[path]
                progressed = True
            if not progressed:
                raise ValueError("Missing or cyclic seed hardlinks")
    if "/" not in records or not stat.S_ISDIR(records["/"]["mode"]):
        raise ValueError("Seed has no root directory")
    # Alpine minirootfs leaves /dev empty for the host kernel to populate.
    # Our interpreter owns these Linux devices; keep their host payloads plain.
    if "/dev" not in records or not stat.S_ISDIR(records["/dev"]["mode"]):
        raise ValueError("Seed has no device directory")
    inode = max(record["inode"] for record in records.values())
    for offset, (name, minor) in enumerate((("null", 3), ("zero", 5), ("full", 7), ("random", 8), ("urandom", 9)), 1):
        path = "/dev/" + name
        if path in records:
            raise ValueError(f"Unexpected device in pinned archive: {path}")
        records[path] = dict(path=path, inode=inode + offset, mode=stat.S_IFCHR | 0o666, uid=0, gid=0, rdev=0x100 | minor)
        payloads[path] = b""
    manifest = json.dumps(dict(version=3, entries=[records[p] for p in sorted(records)]),
                          sort_keys=True, separators=(",", ":")).encode()
    output.parent.mkdir(parents=True, exist_ok=True)
    temporary = output.with_name(output.name + ".tmp")
    try:
        with zipfile.ZipFile(temporary, "w", compression=zipfile.ZIP_DEFLATED) as zip:
            for path in sorted(records):
                name = "alpine-rootfs/data" + (path if path != "/" else "")
                if stat.S_ISDIR(records[path]["mode"]):
                    name += "/"
                info = zipfile.ZipInfo(name, date_time=(2024, 12, 5, 0, 0, 0))
                info.compress_type = zipfile.ZIP_DEFLATED
                # All non-directory entries are ordinary host files, even guest links.
                info.external_attr = ((stat.S_IFDIR | 0o755) if name.endswith("/") else (stat.S_IFREG | 0o644)) << 16
                zip.writestr(info, payloads[path])
            for name, data in [("metadata.json", manifest), (".arch", b"aarch64\n")]:
                info = zipfile.ZipInfo("alpine-rootfs/" + name, date_time=(2024, 12, 5, 0, 0, 0))
                info.compress_type = zipfile.ZIP_DEFLATED
                info.external_attr = (stat.S_IFREG | 0o644) << 16
                zip.writestr(info, data)
        temporary.replace(output)
    finally:
        temporary.unlink(missing_ok=True)
    print(f"Rust seed: {len(records)} entries, {output.stat().st_size} bytes: {output}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    build(args.archive, args.output)
