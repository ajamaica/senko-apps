# Anthropic provider characterization

Run on macOS with Xcode's Swift toolchain and the app's resolved SDK checkout:

```sh
python3 scripts/tests/anthropic-provider/run.py --sdk-path /path/to/SwiftAnthropic
```

The runner verifies the SDK revision against the app's Package.resolved and
compiles it in a temporary package without downloading dependencies. It copies
the original provider, agent and HTTP client opaquely, with the current provider
contracts, thinking rules and diagnostics. Replacement-target bodies are never
printed; failures retain a complete log and display only diagnostic headers.

All 17 Anthropic wire/plain characterization tests pass against the original
implementation at aaadd0b07. HTTP fixtures cover plain and agent requests, tool
history, thinking options, stream events, authentication headers, plain image MIME mapping and the
observed keepalive request. In-memory
app boundaries replace account services, consent and logging. The UIKit shim
supports text/tool fixtures only; it does not validate image resizing. The OAuth
identity setting is deliberately empty, so these tests do not exercise the live
subscription identity, account refresh or real provider acceptance. Native build
and subscription smoke checks remain separate requirements.

The A-1 layer prefers replacement adapters in `SenkoProviders/Anthropic`. Use
`--ref 523aff344` to select all three original targets opaquely even after they
are deleted. Retained error policy and shared contracts come from the working
tree. See `docs/cleanroom/ios/anthropic-adapters-validation.md` for scope.

The A-2 foundation adds six transport tests: streamed-body materialization,
sorted encoding, existing tool/cache preservation, thinking merges, tool images
and proxy echo, request-local options in all three modes, and cancellation while
OAuth lookup is pending. Captured forwarded requests retain a 60-second request
timeout; this does not measure elapsed idle behavior. Total: 23 tests.

The A-2 implementation adds active-stream cancellation coverage (24 tests),
replaces the HTTP client/body patcher, and discloses diagnostic source exposure
in `docs/cleanroom/ios/anthropic-transport-validation.md`. Native compilation and
live subscription smoke remain distinct from these host fixtures.
