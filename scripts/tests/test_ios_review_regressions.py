#!/usr/bin/env python3
"""Behavioral regressions compiled from the current iOS production methods.

Platform-heavy collaborators are replaced by small deterministic fakes. The
production algorithms are extracted fresh on each run; fixtures contain no
copies of the affected implementations. Requires macOS Swift (Combine/SQLite).
Set SENKO_REGRESSION_SOURCE_ROOT to a clean source checkout to verify red.
Run all cases or selected IDs: python3 scripts/tests/test_ios_review_regressions.py R07 R21
"""
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import http.server
import threading
import json
import time
import os

ROOT = Path(__file__).resolve().parents[2]
SOURCE_ROOT = Path(os.environ.get('SENKO_REGRESSION_SOURCE_ROOT', ROOT))
FIXTURES = Path(__file__).with_name('ios-review')

def source(path):
    return (SOURCE_ROOT / path).read_text()

def between(text, start, end):
    a = text.index(start)
    return text[a:text.index(end, a)]

def slot_substitution():
    lifecycle_path = SOURCE_ROOT / 'src/ios/Agent/Chat/SessionLifecycle.swift'
    lifecycle = lifecycle_path.read_text() if lifecycle_path.exists() else source('src/ios/Agent/Chat/ChatLifecycleSupport.swift')
    slots_end = '\n@MainActor\nfinal class ViewModelCache' if lifecycle_path.exists() else '// MARK: - ViewModel Cache'
    return between(lifecycle, '@MainActor\nfinal class SessionConcurrencyManager', slots_end).replace('Task { @MainActor in self.cancelWait(sessionId: sessionId) }', 'SlotCancellationQueue.enqueue { self.cancelWait(sessionId: sessionId) }').replace('Task { @MainActor in self.cancelWait(ticket: ticket) }', 'SlotCancellationQueue.enqueue { self.cancelWait(ticket: ticket) }').replace('Task { @MainActor in self.cancelAcquisition(ticket) }', 'SlotCancellationQueue.enqueue { self.cancelAcquisition(ticket) }')

def substitutions(ids):
    if set(ids) == {"R21"}:
        return {"SLOTS": slot_substitution(), "VOICE_SETTLE": ""}
    waits = source('src/ios/Agent/Wait/WaitScheduler.swift')
    voice = source('src/ios/Views/SenkoVoiceView.swift')
    capture = source('src/ios/Views/Chat/Voice/VoiceInputPanel.swift')
    transport_path = SOURCE_ROOT / 'src/ios/Providers/Anthropic/OAuthHTTPClient.swift'
    transport = transport_path.read_text() if transport_path.exists() else ''
    replacement = SOURCE_ROOT / 'src/ios/SenkoProviders/Anthropic/AnthropicProvider.swift'
    if replacement.exists():
        anthropic = replacement.read_text()
        helpers = []
        for name in ['parseClaudeVersion', 'modelRejectsTemperature', 'modelUsesAdaptiveThinking', 'modelAcceptsExplicitThinkingDisabled']:
            start = anthropic.index('    static func ' + name + '(')
            end = anthropic.index('\n    }', start) + len('\n    }')
            helpers.append(anthropic[start:end])
        anthropic_helpers = '\n'.join(helpers)
    else:
        anthropic = source('src/ios/Providers/Anthropic/AnthropicProvider.swift')
        anthropic_helpers = between(anthropic, '    static func parseClaudeVersion(', '    /// Applies the per-model temperature policy:')
    return {
        'ANTHROPIC_TRANSPORT': transport.replace('import SwiftAnthropic', '') + '\n' + source('src/ios/SenkoProviders/Diagnostics/LastAPIErrorBody.swift'),
        'ANTHROPIC_MODEL_HELPERS': anthropic_helpers,
        'SLOTS': slot_substitution(),
        'WAIT_MODELS': '\n'.join(source('src/ios/Agent/Wait/' + n + '.swift') for n in ['WaitCommand', 'WaitPlanner', 'WaitStore']),
        'WAIT_PROTOCOLS': between(waits, 'protocol WaitChecker', '/// Keeps senko-wait waits'),
        'WAIT_MUTATIONS': between(waits, '    func cancel(sessionId:', '    /// Background refresh entry point'),
        'VOICE_SEGMENT': between(capture, '    private func handleSegment', '    #if DEBUG\n    /// Stash the VAD merge context').replace('private func handleSegment', 'func handleSegment'),
        'VOICE_SUBSCRIPTIONS': between(voice, '        input.$state.removeDuplicates()', '        if mode == .assistant { makeChat() }').replace('Task { @MainActor [weak self] in', 'CallbackQueue.enqueue { [weak self] in'),
        'VOICE_SETTLE': between(voice, '    private func settleCapture()', '    private func scheduleListening()') if '    private func settleCapture()' in voice else '',
        'VOICE_RECEIVED': between(voice, '    private func receivedTurn()' if '    private func receivedTurn()' in voice else '    func receivedTurn()', '    /// Typed text in a composer bubble.'),
    }

# R02 (MCP merge on restore) and R06 (restore around a running session) sliced the
# OpenMinis-derived backup code, which the clean-room rewrite replaced; those scenarios are
# covered by BackupMergeRuleTests and ChatBackupRestoreTests.
CASES = {'R01': 'AnthropicRequestScope', 'R07': 'DurableWaits', 'R19': 'SpokenTurns', 'R21': 'SessionSlots'}

SUPPORT = '''\nfunc require(_ condition: Bool, _ message: String) {
    if !condition { fputs("FAIL: " + message + "\\n", stderr); exit(1) }
}\n'''

class EchoHandler(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get('Content-Length', 0))).decode()
        if self.path.endswith('/slow'): time.sleep(0.25)
        result = json.dumps({'body': body, 'headers': dict(self.headers)}).encode() + b'\n'
        try:
            self.send_response(200)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(result)))
            self.end_headers()
            self.wfile.write(result)
        except (BrokenPipeError, ConnectionResetError): pass
    def log_message(self, *args): pass

def main():
    ids = sys.argv[1:] or list(CASES)
    unknown = set(ids) - CASES.keys()
    if unknown: raise SystemExit('Unknown IDs: ' + ', '.join(sorted(unknown)))
    failures = []
    if 'R01' in ids and (SOURCE_ROOT / 'src/ios/SenkoProviders/Anthropic/AnthropicHTTPClient.swift').exists():
        # Run the real SDK boundary after the old interceptor/registry is deleted.
        runner = SOURCE_ROOT / 'scripts/tests/anthropic-provider/run.py'
        result = subprocess.run([sys.executable, str(runner), '--filter', 'AnthropicTransportCharacterizationTests'])
        if result.returncode: failures.append('R01')
        ids = [issue for issue in ids if issue != 'R01']
    if not ids: return bool(failures)
    replacements = substitutions(ids)
    with tempfile.TemporaryDirectory(prefix='senko-ios-regressions-') as temp:
        for issue in ids:
            text = (FIXTURES / (CASES[issue] + '.swift.in')).read_text()
            text = re.sub(r'@@([A-Z_]+)@@', lambda m: replacements[m[1]], text)
            path = Path(temp) / (CASES[issue] + '.swift')
            path.write_text(text + SUPPORT)
            binary = path.with_suffix('')
            print('=== ' + issue + ' ===', flush=True)
            flags = []
            if replacements['VOICE_SETTLE']:
                flags += ['-D', 'REARM_TRANSLATION_CAPTURE']
            if issue == 'R01' and 'struct Options: Sendable' in replacements['ANTHROPIC_TRANSPORT']:
                flags += ['-D', 'REQUEST_SCOPED_PATCHER']
            if issue == 'R21' and 'async throws -> UUID' in replacements['SLOTS']:
                flags += ['-D', 'TICKETED_SLOTS']
            build = subprocess.run(['swiftc', '-parse-as-library', *flags, str(path), '-o', str(binary)], capture_output=True, text=True)
            if build.returncode:
                with tempfile.NamedTemporaryFile(mode='w', prefix='senko-review-compiler-', suffix='.log', delete=False) as log:
                    log.write(build.stdout + build.stderr)
                print('Full compiler output saved to ' + log.name)
                for line in (build.stdout + build.stderr).splitlines():
                    if '|' not in line and re.search(r':\d+(?::\d+)?: error:', line):
                        print(line)
            if build.returncode:
                failures.append(issue)
                continue
            server = None
            try:
                env = os.environ.copy()
                if issue == 'R01':
                    server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), EchoHandler)
                    threading.Thread(target=server.serve_forever, daemon=True).start()
                    env['SENKO_TEST_HTTP_URL'] = 'http://127.0.0.1:' + str(server.server_port)
                result = subprocess.run([str(binary)], timeout=20, env=env)
                if result.returncode: failures.append(issue)
            except subprocess.TimeoutExpired:
                print('FAIL: test timed out (a queued task did not complete)', flush=True)
                failures.append(issue)
            finally:
                if server:
                    server.shutdown()
                    server.server_close()
    return bool(failures)

if __name__ == '__main__':
    raise SystemExit(main())
