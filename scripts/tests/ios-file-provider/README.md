# File Provider characterization

The original four implementations remain present at the characterization commit.
The implementer did not display their bodies, comments, or private declarations.
The fixtures invoke their public interfaces using native Foundation/FileProvider,
real temporary files, and isolated app-group/manager seams. Opaque compilation
reads are recorded by hash. The owned Rules, Disk, extension, and shared visibility
code provide the caller contract. No real File Provider domain is registered.

`baseline-manifest.json` freezes 75 observations with independent original replays.
Raw captures are compressed; readable expected records normalize only the scratch
root. Item probes fix wall time and verify symlink metadata against lstat. Observer
item/update/deletion lists are compared as sorted identifiers. They do not promise
framework enumeration order. The original snapshot namespace and files are retained
in `upgrade-seed` to check upgrades across the replacement.

Run `python3 scripts/tests/ios-file-provider/run_probe.py DOMAIN --output DIR` for
items, enumeration, retention, upgrade, trace, watch, missing-watch, or dynamic-watch.
Add `--original` to compile the immutable original ref opaquely. Compiler diagnostics
are saved locally; only error headers are printed. Trace fixtures set the timezone
to America/Los_Angeles and replace Date() with a fixed clock. Capture receipts pin
source, fixture, executable, and output hashes.

Watcher signal/domain streams retain exact order and multiplicity. Reconcile log
messages describe transient filesystem events and may coalesce differently. Both
raw streams and every diagnostic delta are preserved. Atomic replacement produces
one final reconcile record instead of two temporary-name records. Tree deletion
also has different diagnostic scheduling; its observable signal sequence matches.
Initial candidates failed missing-root creation and duplicated ancestor signals
on subtree deletion; both were corrected before installation.

The existing extension race test originally rejected filenameCollision when a shell
writer published the destination before exclusive create. This is a valid refusal.
The assertion now accepts that error only in NSFileProviderErrorDomain, along with
the existing domain-qualified noSuchItem and Cocoa write-permission errors. File
content and staging-cleanup assertions are unchanged. The original baseline then
passed 32 integration cases plus one real full-disk case on a disposable APFS image.
Both baseline receipts are retained. No production race behavior was changed.

Observed persisted contract: sync snapshots use the SHA256 of container raw value,
a newline, and recursive/directory mode beneath SenkoConfig/FileProviderSync.
Their filenames are the lowercase hex anchor bytes plus .json; contents are sorted
identifier arrays. Sixteen recent snapshots remain; expired anchors return -1002
without partial notifications. Old snapshot fixtures remain readable after upgrade.
Anchor bytes themselves are opaque and may change; deletion/visibility semantics
must remain stable. Trace rotation preserves the last 131072 bytes only after the
existing file exceeds 262144 bytes, then appends the new timestamped line.

Full validation and remaining scope are recorded in the area validation document.
