#!/usr/bin/env python3
"""Send one plaintext JSON-RPC request to Senko's Android debug server."""
import json
import math
import os
import sys
import urllib.error
import urllib.parse
import urllib.request


def main(argv):
    host = '127.0.0.1:5321'
    timeout = 120.0
    token = os.environ.get('SENKO_DEBUG_TOKEN', '')
    index = 0
    while index < len(argv) and argv[index].startswith('--'):
        flag = argv[index]
        if flag not in ('--host', '--token', '--timeout'):
            raise ValueError('unknown flag ' + flag)
        if index + 1 == len(argv):
            raise ValueError(flag + ' requires a value')
        if flag == '--host':
            host = argv[index + 1]
        elif flag == '--token':
            token = argv[index + 1]
        else:
            timeout = float(argv[index + 1])
            if not math.isfinite(timeout) or timeout <= 0:
                raise ValueError('--timeout must be a positive finite number of seconds')
        index += 2
    if index == len(argv):
        raise ValueError('usage: senko_rpc_android.py [--host HOST:PORT] [--token TOKEN] [--timeout SECONDS] <method> [params-json]')
    # The public CLI accepts a bare authority; never reinterpret it as a URL.
    address = urllib.parse.urlsplit('http://' + host)
    if (not host or any(c.isspace() or ord(c) < 32 for c in host)
            or address.netloc != host or not address.hostname
            or address.username is not None or address.password is not None):
        raise ValueError('--host must be HOST:PORT, without a URL scheme or path')
    address.port  # Validate the port before attempting a connection.
    params = json.loads(argv[index + 1]) if index + 1 < len(argv) else {}
    packet = {'jsonrpc': '2.0', 'id': 1, 'method': argv[index], 'params': params}
    headers = {'Content-Type': 'application/json'}
    if token:
        headers['X-Senko-Token'] = token
    request = urllib.request.Request('http://' + host + '/', json.dumps(packet).encode('utf-8'), headers)
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            result = json.load(response)
    except urllib.error.HTTPError as error:
        with error:
            body = error.read().decode('utf-8', errors='replace')
        if error.code == 401:
            raise ValueError('HTTP 401: supply --token or SENKO_DEBUG_TOKEN; read files/debug_server_token with adb shell run-as com.usesenko.app') from None
        raise ValueError(f'HTTP {error.code}: {body}') from None
    # Keep the envelope, including RPC errors. HTTP success determines exit status.
    print(json.dumps(result, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    try:
        main(sys.argv[1:])
    except (ValueError, OSError, urllib.error.URLError) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
