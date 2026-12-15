#!/usr/bin/env python3
"""Standalone Senko debug RPC v1 client. See docs/debug-rpc/README.md."""
import argparse
import base64
import hashlib
import hmac
import http.client
import ipaddress
import json
import os
from pathlib import Path
import re
import secrets
import sys
import tempfile
import time
from urllib.parse import urlsplit

LIMIT = 64 * 1024 * 1024


class ClientError(Exception):
    pass


def require(condition, message='Invalid protocol response'):
    if not condition:
        raise ClientError(message)


def unhex(value, length):
    require(isinstance(value, str) and re.fullmatch(r'[0-9a-fA-F]{%d}' % (length * 2), value))
    return bytes.fromhex(value)


def unbase64(value):
    require(isinstance(value, str))
    try:
        result = base64.b64decode(value, validate=True)
    except (ValueError, TypeError):
        raise ClientError('Invalid Base64 response') from None
    require(base64.b64encode(result).decode('ascii') == value)
    return result


def mac(key, *parts):
    return hmac.new(key, b''.join(parts), hashlib.sha256).digest()


def crypt(key, nonce, data):
    output = bytearray(len(data))
    for start in range(0, len(data), 32):
        block = mac(key, nonce, (start // 32).to_bytes(4, 'big'))
        for index, byte in enumerate(data[start:start + 32]):
            output[start + index] = byte ^ block[index]
    return bytes(output)


def endpoint(value):
    try:
        url = urlsplit(value)
        require(url.scheme in ('http', 'https') and url.hostname and url.port != 0
                and not url.username and not url.password and url.path in ('', '/')
                and not url.query and not url.fragment, 'Use an HTTP(S) origin without credentials or a path')
        port = url.port or (443 if url.scheme == 'https' else 80)
    except ValueError:
        raise ClientError('Invalid server URL') from None
    host = url.hostname.lower()
    authority = '[' + host + ']' if ':' in host else host
    return url, f'{url.scheme}://{authority}:{port}'


def exchange(url, path, payload, timeout):
    body = json.dumps(payload, ensure_ascii=False, separators=(',', ':'), allow_nan=False).encode('utf-8')
    require(len(body) <= LIMIT, 'Request exceeds 64 MiB')
    connection_class = http.client.HTTPSConnection if url.scheme == 'https' else http.client.HTTPConnection
    connection = connection_class(url.hostname, url.port, timeout=timeout)
    try:
        connection.request('POST', path, body, {'Content-Type': 'application/json', 'Accept': 'application/json'})
        response = connection.getresponse()
        data = response.read(LIMIT + 1)
        require(len(data) <= LIMIT, 'Response exceeds 64 MiB')
        # http.client never follows redirects or uses environment HTTP proxies.
        require(response.status == 200, f'HTTP {response.status}; check pairing, clock and server availability')
        result = json.loads(data.decode('utf-8'))
        require(isinstance(result, dict))
        return result
    finally:
        connection.close()


def seal(key, request):
    nonce = secrets.token_bytes(16)
    stamp = int(time.time())
    token = hashlib.sha256(key).digest()[:4]
    ciphertext = crypt(mac(key, b'senko-dbg-v1|enc-req', nonce), nonce,
                       json.dumps(request, ensure_ascii=False, separators=(',', ':'), allow_nan=False).encode('utf-8'))
    tag = mac(mac(key, b'senko-dbg-v1|mac', nonce), b'v1', token,
              stamp.to_bytes(8, 'big'), nonce, ciphertext)
    return {'v': 1, 'tok': token.hex(), 'ts': stamp, 'nonce': nonce.hex(),
            'ct': base64.b64encode(ciphertext).decode('ascii'), 'tag': tag.hex()}, nonce


def opened(key, nonce, response, request_id):
    require(type(response.get('v')) is int and response['v'] == 1)
    require(hmac.compare_digest(unhex(response.get('nonce'), 16), nonce), 'Response nonce mismatch')
    ciphertext = unbase64(response.get('ct'))
    expected = mac(mac(key, b'senko-dbg-v1|mac', nonce), b'resp', nonce, ciphertext)
    require(hmac.compare_digest(expected, unhex(response.get('tag'), 32)), 'Response authentication failed')
    plaintext = crypt(mac(key, b'senko-dbg-v1|enc-resp', nonce), nonce, ciphertext)
    result = json.loads(plaintext.decode('utf-8'))
    require(isinstance(result, dict) and result.get('jsonrpc') == '2.0' and result.get('id') == request_id,
            'Invalid JSON-RPC response identity')
    require(('result' in result) != ('error' in result), 'Invalid JSON-RPC result')
    return result


def save_token(path, record):
    path = Path(path).expanduser()
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    fd, temporary = tempfile.mkstemp(prefix='.senko-token-', dir=path.parent)
    try:
        with os.fdopen(fd, 'w', encoding='utf-8') as stream:
            json.dump(record, stream)
            stream.write('\n')
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def pair(args, url, origin):
    request = {'client_name': args.name}
    private = None
    if args.plain:
        try:
            local = ipaddress.ip_address(url.hostname).is_loopback
        except ValueError:
            local = False
        require(local, '--plain requires a literal loopback IP; use wrapped pairing for LAN')
        request['plain'] = True
    else:
        try:
            from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
            from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
        except ImportError:
            raise ClientError('Wrapped pairing requires Python cryptography; install it in your virtual environment, or use the Node client') from None
        private = X25519PrivateKey.generate()
        public = private.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)
        request['pub'] = base64.b64encode(public).decode('ascii')
        print('Pairing fingerprint: ' + hashlib.sha256(public).hexdigest()[:8], file=sys.stderr)
    response = exchange(url, '/pair', request, args.timeout)
    require(type(response.get('expires')) in (int, float) and response['expires'] > 0)
    if private is None:
        key = unhex(response.get('token'), 32)
    else:
        peer = unbase64(response.get('pub'))
        require(len(peer) == 32)
        shared = private.exchange(X25519PublicKey.from_public_bytes(peer))
        pad = mac(mac(shared, b'senko-dbg-pair', public, peer), b'senko-dbg-wrap')
        key = bytes(a ^ b for a, b in zip(unhex(response.get('token_ct'), 32), pad))
    save_token(args.token_file, {'origin': origin, 'token': key.hex(), 'expires': response['expires']})
    print(json.dumps({'paired': True, 'expires': response['expires']}))


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--url', default='http://127.0.0.1:8321')
    parser.add_argument('--token-file', required=True, help='Private credential file, shared by all three clients')
    parser.add_argument('--timeout', type=float, default=70, help='Socket timeout in seconds (default 70)')
    commands = parser.add_subparsers(dest='command', required=True)
    pairing = commands.add_parser('pair')
    pairing.add_argument('--name', default='senko-reference-client')
    pairing.add_argument('--plain', action='store_true', help='Explicitly allow plaintext pairing over literal loopback')
    call = commands.add_parser('call')
    call.add_argument('method')
    call.add_argument('--params', default='{}', help='JSON object')
    args = parser.parse_args(argv)
    require(0 < args.timeout <= 300, 'Timeout must be greater than zero and at most 300 seconds')
    url, origin = endpoint(args.url)
    if args.command == 'pair':
        require(bool(args.name.strip()), 'Client name cannot be empty')
        pair(args, url, origin)
        return 0
    params = json.loads(args.params, parse_constant=lambda _: (_ for _ in ()).throw(ClientError('Non-finite JSON number')))
    require(isinstance(params, dict), 'Params must be a JSON object')
    record = json.loads(Path(args.token_file).expanduser().read_text(encoding='utf-8'))
    require(isinstance(record, dict) and record.get('origin') == origin, 'Token file belongs to a different server origin')
    key = unhex(record.get('token'), 32)
    request_id = secrets.token_hex(16)
    request, nonce = seal(key, {'jsonrpc': '2.0', 'id': request_id, 'method': args.method, 'params': params})
    result = opened(key, nonce, exchange(url, '/', request, args.timeout), request_id)
    print(json.dumps(result, ensure_ascii=False, allow_nan=False))
    return 1 if 'error' in result else 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except ClientError as error:
        print('senko-rpc: ' + str(error), file=sys.stderr)
        sys.exit(2)
    except (OSError, ValueError, TypeError, http.client.HTTPException):
        # Raw transport/JSON errors can contain credentials or response content.
        print('senko-rpc: transport, credential or response decoding failed', file=sys.stderr)
        sys.exit(2)
