# Shared text utility original evidence

Scope: BPE token counting, image/part estimates, Markdown search text, sentence
splitting, word segmentation and the native CppJieba wrapper. The six original
files have 719 inherited lines; bytes match the fixed native baseline. They
are hashed and compiled opaquely, without displaying original implementation
bodies, comments or private declarations. Parent provenance exceptions remain
separately documented. The originals are now deleted with the independently authored replacements.

Inputs are shared-utilities-ios.md B.10–B.15, owned public callers and model
types, existing black-box text/voice tests, and new complete JSON observations.
The existing vocabulary and dictionaries are unchanged resources; their hashes
are recorded separately and native attribution does not clear their licenses.

The new probes cover Unicode/control characters, the 200-character routing
boundary, token and image estimates, Markdown line/inline rules, sentence
terminators and concurrent long-piece token counts. Timings are reported
separately from frozen outputs. App-qualified types ensure new tests exercise
the application implementation; existing text tests also exercise test-target
compilation. Original outputs must be frozen before replacement.

Five immutable canonical JSON collections contain **718 observations** and
match independently emitted hashes. Both original gates pass 95 tests in nine
suites. All collections were committed before candidate drafts; the final
strict replay ran while drafts remained separate from the application tree.

The corrected replacement focused gate at `33894e2e8` passes all **95 tests**
unchanged. Its first attempt passed 94/95 and identified nine field differences:
internal whitespace is retained in POS tags, and Markdown preserves a CR before
LF. Both are corrected against the frozen originals. Exact differences, complete
failed actual output and xcresult evidence remain.

The 32-request concurrent token probe retains every count. Its original timing
is 42.4347 seconds; the corrected focused replacement records 0.3347 seconds.
These are local Debug observations, not statistical benchmarks or assertions.
The ranked merge queue updates neighboring candidates rather than searching
all pairs after each merge. The canonical public cl100k pattern and MIT notice
are retained, and all existing vocabulary/dictionary bytes remain unchanged.

The after-draft read of a test-support header for target membership is recorded
in `candidate-inputs.json`; it describes a retired loop logger binding, not
current text implementation bodies. Initial drafts were unchanged through
installation; subsequent fixes respond only to frozen-output differences.

The full Debug simulator gate passes **1,155 tests across 118 suites**, including
all 95 focused tests, with zero failures, expected failures or skips. The reviewed
iOS/core trees match the tested commit. Fourteen policy checks and the no-OOXML
scan of 3,675 files pass. The fixed audit retires **720 inherited lines**, including
one bridge import, leaving **4,894 / 243,896 (2.0066%)** across 71 files.

These gates use the bundled resources; missing/corrupt-resource behavior follows
the specification but is not independently established by this matrix. Physical
speech, remote CI and resource/license clearance remain separate boundaries.
