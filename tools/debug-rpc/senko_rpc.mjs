#!/usr/bin/env node
// Standalone Senko debug RPC v1 client. Uses only Node built-ins.
import { createHash, createHmac, createPublicKey, diffieHellman, generateKeyPairSync, randomBytes, timingSafeEqual } from 'node:crypto';
import { readFileSync, mkdirSync, openSync, closeSync, writeFileSync, renameSync, unlinkSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import http from 'node:http';
import https from 'node:https';
import { parseArgs } from 'node:util';
import { pathToFileURL } from 'node:url';

const LIMIT = 64 * 1024 * 1024;
class ClientError extends Error {}
function requireValue(ok, message = 'Invalid protocol response') {
  if (!ok) throw new ClientError(message);
}
const object = value => value !== null && typeof value === 'object' && !Array.isArray(value);
function hex(value, count) {
  requireValue(typeof value === 'string' && new RegExp(`^[0-9a-fA-F]{${count * 2}}$`).test(value));
  return Buffer.from(value, 'hex');
}
function base64(value) {
  requireValue(typeof value === 'string');
  const bytes = Buffer.from(value, 'base64');
  requireValue(bytes.toString('base64') === value);
  return bytes;
}
const mac = (key, ...parts) => createHmac('sha256', key).update(Buffer.concat(parts.map(x => typeof x === 'string' ? Buffer.from(x) : x))).digest();
function integer(value, count) {
  const bytes = Buffer.alloc(count);
  if (count === 8) bytes.writeBigUInt64BE(BigInt(value));
  else bytes.writeUInt32BE(value);
  return bytes;
}
function crypt(key, nonce, input) {
  const result = Buffer.alloc(input.length);
  for (let start = 0; start < input.length; start += 32) {
    const block = mac(key, nonce, integer(start / 32, 4));
    for (let i = 0; i < Math.min(32, input.length - start); i++) result[start + i] = input[start + i] ^ block[i];
  }
  return result;
}
function endpoint(value) {
  const url = new URL(value);
  requireValue(['http:', 'https:'].includes(url.protocol) && !url.username && !url.password && url.pathname === '/' && !url.search && !url.hash && url.port !== '0',
    'Use an HTTP(S) origin without credentials or a path');
  return [url, `${url.protocol}//${url.hostname}:${url.port || (url.protocol === 'https:' ? 443 : 80)}`];
}
function exchange(url, path, payload, timeout) {
  const body = Buffer.from(JSON.stringify(payload));
  requireValue(body.length <= LIMIT, 'Request exceeds 64 MiB');
  return new Promise((accept, reject) => {
    // Direct HTTP(S): no redirect following and no environment proxy credentials.
    const request = (url.protocol === 'https:' ? https : http).request(new URL(path, url), {
      method: 'POST', headers: { 'Content-Type': 'application/json', Accept: 'application/json', 'Content-Length': body.length },
    }, response => {
      const chunks = [];
      let length = 0;
      response.on('error', reject);
      response.on('data', chunk => {
        length += chunk.length;
        if (length > LIMIT) request.destroy(new ClientError('Response exceeds 64 MiB'));
        else chunks.push(chunk);
      });
      response.on('end', () => {
        try {
          requireValue(response.statusCode === 200, `HTTP ${response.statusCode}; check pairing, clock and server availability`);
          const data = new TextDecoder('utf-8', { fatal: true }).decode(Buffer.concat(chunks));
          const result = JSON.parse(data);
          requireValue(object(result));
          accept(result);
        } catch (error) { reject(error); }
      });
    });
    const timer = setTimeout(() => request.destroy(new ClientError('Request timed out')), timeout * 1000);
    request.on('close', () => clearTimeout(timer));
    request.on('error', reject);
    request.end(body);
  });
}
export function seal(key, payload) {
  const nonce = randomBytes(16);
  const stamp = Math.floor(Date.now() / 1000);
  const token = createHash('sha256').update(key).digest().subarray(0, 4);
  const ct = crypt(mac(key, 'senko-dbg-v1|enc-req', nonce), nonce, Buffer.from(JSON.stringify(payload)));
  const tag = mac(mac(key, 'senko-dbg-v1|mac', nonce), 'v1', token, integer(stamp, 8), nonce, ct);
  return [{ v: 1, tok: token.toString('hex'), ts: stamp, nonce: nonce.toString('hex'), ct: ct.toString('base64'), tag: tag.toString('hex') }, nonce];
}
export function opened(key, nonce, response, id) {
  requireValue(response.v === 1);
  requireValue(timingSafeEqual(hex(response.nonce, 16), nonce), 'Response nonce mismatch');
  const ct = base64(response.ct);
  const tag = mac(mac(key, 'senko-dbg-v1|mac', nonce), 'resp', nonce, ct);
  requireValue(timingSafeEqual(hex(response.tag, 32), tag), 'Response authentication failed');
  const plaintext = crypt(mac(key, 'senko-dbg-v1|enc-resp', nonce), nonce, ct);
  const result = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(plaintext));
  requireValue(object(result) && result.jsonrpc === '2.0' && result.id === id, 'Invalid JSON-RPC response identity');
  requireValue(Object.hasOwn(result, 'result') !== Object.hasOwn(result, 'error'), 'Invalid JSON-RPC result');
  return result;
}
function saveToken(path, record) {
  path = resolve(path);
  mkdirSync(dirname(path), { recursive: true, mode: 0o700 });
  const temporary = `${path}.${randomBytes(16).toString('hex')}.tmp`;
  const fd = openSync(temporary, 'wx', 0o600);
  try {
    try { writeFileSync(fd, JSON.stringify(record) + '\n'); }
    finally { closeSync(fd); }
    renameSync(temporary, path);
  } finally {
    try { unlinkSync(temporary); } catch (error) { if (error.code !== 'ENOENT') throw error; }
  }
}
async function pair(options, url, origin) {
  const name = options.name ?? 'senko-reference-client';
  requireValue(name.trim().length > 0, 'Client name cannot be empty');
  const request = { client_name: name };
  let keys, publicBytes;
  if (options.plain) {
    requireValue(url.hostname === '[::1]' || /^127\.(?:\d{1,3}\.){2}\d{1,3}$/.test(url.hostname),
      '--plain requires a literal loopback IP; use wrapped pairing for LAN');
    request.plain = true;
  } else {
    keys = generateKeyPairSync('x25519');
    publicBytes = Buffer.from(keys.publicKey.export({ format: 'jwk' }).x, 'base64url');
    request.pub = publicBytes.toString('base64');
    console.error('Pairing fingerprint: ' + createHash('sha256').update(publicBytes).digest('hex').slice(0, 8));
  }
  const response = await exchange(url, '/pair', request, options.timeout);
  requireValue(Number.isFinite(response.expires) && response.expires > 0);
  let key;
  if (options.plain) key = hex(response.token, 32);
  else {
    const peer = base64(response.pub);
    requireValue(peer.length === 32);
    const publicKey = createPublicKey({ format: 'jwk', key: { kty: 'OKP', crv: 'X25519', x: peer.toString('base64url') } });
    const shared = diffieHellman({ privateKey: keys.privateKey, publicKey });
    const pad = mac(mac(shared, 'senko-dbg-pair', publicBytes, peer), 'senko-dbg-wrap');
    key = hex(response.token_ct, 32).map((byte, index) => byte ^ pad[index]);
  }
  saveToken(options['token-file'], { origin, token: key.toString('hex'), expires: response.expires });
  console.log(JSON.stringify({ paired: true, expires: response.expires }));
}
async function main() {
  const { values, positionals } = parseArgs({ allowPositionals: true, options: {
    url: { type: 'string', default: 'http://127.0.0.1:8321' }, 'token-file': { type: 'string' },
    timeout: { type: 'string', default: '70' }, name: { type: 'string' }, plain: { type: 'boolean' },
    params: { type: 'string' }, help: { type: 'boolean' },
  } });
  if (values.help) {
    console.log('senko_rpc.mjs --url URL --token-file FILE [--timeout SECONDS] pair [--name NAME] [--plain]\nsenko_rpc.mjs --url URL --token-file FILE call METHOD [--params JSON_OBJECT]');
    return 0;
  }
  values.timeout = Number(values.timeout);
  requireValue(values.timeout > 0 && values.timeout <= 300, 'Timeout must be greater than zero and at most 300 seconds');
  requireValue(values['token-file'], '--token-file is required');
  const [url, origin] = endpoint(values.url);
  if (positionals[0] === 'pair' && positionals.length === 1) {
    requireValue(values.params === undefined, '--params is only valid with call');
    await pair(values, url, origin);
    return 0;
  }
  requireValue(positionals[0] === 'call' && positionals.length === 2 && values.plain === undefined && values.name === undefined,
    'Use pair or call METHOD; see --help');
  const params = JSON.parse(values.params ?? '{}');
  requireValue(object(params), 'Params must be a JSON object');
  const record = JSON.parse(readFileSync(values['token-file'], 'utf8'));
  requireValue(object(record) && record.origin === origin, 'Token file belongs to a different server origin');
  const key = hex(record.token, 32);
  const id = randomBytes(16).toString('hex');
  const [request, nonce] = seal(key, { jsonrpc: '2.0', id, method: positionals[1], params });
  const result = opened(key, nonce, await exchange(url, '/', request, values.timeout), id);
  console.log(JSON.stringify(result));
  return Object.hasOwn(result, 'error') ? 1 : 0;
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().then(code => { process.exitCode = code; }).catch(error => {
    console.error('senko-rpc: ' + (error instanceof ClientError ? error.message : 'transport, credential or response decoding failed'));
    process.exitCode = 2;
  });
}
