"""Compile the production session value type and verify the origin migration."""
import pathlib
import subprocess
import tempfile

source = (pathlib.Path(__file__).resolve().parents[2] / 'Providers/SenkoManaged.swift').read_text()
session = source.split('struct SenkoStoredSession:', 1)[1].split('@MainActor', 1)[0]
checks = '''
let old = URL(string: "https://senko-api-staging-production.up.railway.app")!
let current = URL(string: "https://api.senko.computer")!
let original = SenkoStoredSession(accessToken: "test-access", refreshToken: "test-refresh",
    expiresAt: Date(timeIntervalSince1970: 12345), backend: old,
    tokenEndpoint: old.appendingPathComponent("v1/auth/guest/refresh"), clientID: "client", mode: "guest")
let moved = original.forBackend(current)!
precondition(moved.accessToken == original.accessToken && moved.refreshToken == original.refreshToken)
precondition(moved.expiresAt == original.expiresAt && moved.backend == current)
precondition(moved.tokenEndpoint == current.appendingPathComponent("v1/auth/guest/refresh"))
precondition(moved.forBackend(current)?.accessToken == original.accessToken)
precondition(moved.forBackend(old) == nil)
let previous = URL(string: "https://api.usesenko.com")!
let fromPrevious = SenkoStoredSession(accessToken: "test-access", refreshToken: "test-refresh",
    expiresAt: original.expiresAt, backend: previous,
    tokenEndpoint: previous.appendingPathComponent("v1/auth/guest/refresh"), clientID: "client", mode: "guest")
let movedAgain = fromPrevious.forBackend(current)!
precondition(movedAgain.refreshToken == fromPrevious.refreshToken && movedAgain.backend == current)
precondition(movedAgain.tokenEndpoint == current.appendingPathComponent("v1/auth/guest/refresh"))
precondition(movedAgain.forBackend(previous) == nil)
for target in ["https://example.com", "http://api.senko.computer", "https://api.senko.computer.evil.test", "https://api.senko.computer/path"] {
    precondition(original.forBackend(URL(string: target)!) == nil)
}
let oidc = SenkoStoredSession(accessToken: "test-access", refreshToken: "test-refresh", expiresAt: original.expiresAt,
    backend: old, tokenEndpoint: URL(string: "https://identity.example/token")!, clientID: "client")
precondition(oidc.forBackend(current)?.tokenEndpoint == oidc.tokenEndpoint)
print("iOS session migration preserves credentials and rejects unrelated origins.")
'''
with tempfile.TemporaryDirectory(prefix='senko-domain-test-') as tmp:
    main = pathlib.Path(tmp) / 'main.swift'
    main.write_text('import Foundation\nstruct SenkoStoredSession:' + session + checks)
    subprocess.run(['xcrun', 'swift', str(main)], check=True)
