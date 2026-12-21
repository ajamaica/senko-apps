"""A runtime update must reopen stores larger than the original 16,384-entry limit."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile

from prepare_alpine import prepare


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("runner", type=Path)
    parser.add_argument("--writer", type=Path, help="Previous senko-run binary to create the store")
    args = parser.parse_args()
    runner = args.runner.resolve()
    writer = args.writer.resolve() if args.writer else runner
    with tempfile.TemporaryDirectory(prefix="senko-large-store-") as directory:
        root = Path(directory)
        source = prepare(root, os.environ.get("SENKO_RUNTIME_ALPINE_ARCHIVE"))
        # Cross the old limit without creating thousands of file objects.
        for index in range(16_384):
            (source / "tmp" / str(index)).symlink_to("/root/value")

        command = ["--storage", root / "store", "--rootfs", source, "/bin/sh", "-ec"]
        subprocess.run([writer, *command, "printf retained > /root/value"], check=True, timeout=60)
        # A successful restart must use the committed store, even without the seed.
        source.rename(root / "retired")
        subprocess.run([runner, *command, "printf updated >> /root/value"], check=True, timeout=60)
        value = subprocess.check_output([runner, *command, "cat /tmp/16383"], timeout=60)
        assert value == b"retainedupdated", value
        print("PASS large runtime store survives restart and update")


if __name__ == "__main__":
    main()
