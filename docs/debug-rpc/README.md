# Senko debug RPC

Use this interface to inspect a running Debug build and invoke its registered
methods. iOS listens on `127.0.0.1:8321` by default. Keep the app running while
using the client. The HTTP server and this embedded manual are excluded from
iOS Release builds by `DEBUG` compilation conditions.

## Connect and pair

The standalone clients are committed in `tools/debug-rpc/`. A running server
also serves them at `/skill/examples/python`, `/skill/examples/node`, and
`/skill/examples/bash`. Download a client to a file, inspect it, then run it.
Python and Bash need Python 3.9 or later; Node needs Node 20 or later.
Bash embeds the Python client and does not require a checkout. Set
`SENKO_RPC_PYTHON` to select its Python interpreter.

For a simulator on the same Mac, explicitly select loopback pairing:

```sh
python3 senko_rpc.py --token-file ./simulator-token.json pair --plain
python3 senko_rpc.py --token-file ./simulator-token.json call rpc.discover
```

For a USB device, first forward the port:

```sh
iproxy -u DEVICE_UDID 18321:8321
python3 senko_rpc.py --url http://127.0.0.1:18321 --token-file ./device-token.json pair --plain
python3 senko_rpc.py --url http://127.0.0.1:18321 --token-file ./device-token.json call rpc.discover
```

Physical devices require approval in the app. The default client timeout is
70 seconds to allow the 60-second pairing prompt. `--timeout` changes it.

LAN access requires explicitly launching the iOS Debug app with
`-debug.server.allowLAN YES`. Use wrapped pairing over LAN; `--plain` is refused
for non-loopback addresses by both the client and server. Node includes the
necessary cryptography:

```sh
node senko_rpc.mjs --url http://DEVICE_IP:8321 --token-file ./lan-token.json pair --name my-mac
node senko_rpc.mjs --url http://DEVICE_IP:8321 --token-file ./lan-token.json call rpc.discover
```

Compare the eight-character fingerprint printed by the client with the device
prompt before approving. Simulator pairing auto-approves; only use a trusted
local endpoint. Wrapped pairing is also the default on loopback when `--plain`
is omitted. Python/Bash wrapped pairing requires the `cryptography` package;
install it in a virtual environment and use that interpreter. Plain loopback
pairing and subsequent authenticated calls use only Python's standard library.
X25519 uses the supported [Python cryptography API](https://cryptography.io/en/stable/hazmat/primitives/asymmetric/x25519/)
or [Node crypto API](https://nodejs.org/api/crypto.html).

All three clients share the same credential-file format. Files are atomically
written with owner-only access and contain the full secret token. Do not commit
or share them. Each file is bound to the normalized server origin; use a separate
file when switching servers or ports. Pairing again replaces that file. A token's
reported expiry is informational; the server enforces its own idle-expiry rule.

## Invoke methods

Discover the running build's methods with `call rpc.discover`; use its current
descriptors for parameter names and behavior. JSON-RPC method availability can
differ between iOS and Android. Android conventionally uses port 5321; its
integration with these clients is not yet verified.

```sh
python3 senko_rpc.py --token-file ./simulator-token.json call rpc.discover --params '{}'
bash senko_rpc.sh --token-file ./simulator-token.json call rpc.discover
```

`--params` must be a JSON object. Successful calls print the complete JSON-RPC
response. Exit status is 0 for a result, 1 for an authenticated RPC error, and
2 for client, transport or authentication failure. Clients do not retry calls
automatically because a method may have already changed app state. They never
fall back to plaintext RPC or follow HTTP redirects.

The read-only routes `/schema` and `/skill` expose discovery and documentation.
`GET /` or `/skill` with `Accept: text/markdown` returns this manual.

## Protocol v1

Pair with `POST /pair`, sending `client_name` and either `plain: true` over
loopback or `pub`, the Base64 raw 32-byte X25519 public key. Plain pairing returns
a 32-byte hex `token` and numeric `expires`. Wrapped pairing returns Base64
device `pub`, hex `token_ct`, and `expires`. For shared X25519 secret S:

```text
kWrap = HMAC-SHA256(S, "senko-dbg-pair" || clientPub || devicePub)
pad = HMAC-SHA256(kWrap, "senko-dbg-wrap")
K = token_ct XOR pad
```

Use K to authenticate every `POST /` request. `tok` is the first four bytes of
SHA-256(K), hex encoded. `nonce` is a fresh random 16-byte value, hex encoded;
`ts` is an integer Unix timestamp in seconds. The server allows 120 seconds of
clock skew and rejects reused nonces within its replay cache.

```text
kMac = HMAC-SHA256(K, "senko-dbg-v1|mac" || nonce)
kReq = HMAC-SHA256(K, "senko-dbg-v1|enc-req" || nonce)
kResp = HMAC-SHA256(K, "senko-dbg-v1|enc-resp" || nonce)
stream(key)[i] = HMAC-SHA256(key, nonce || bigEndianUInt32(i))
ct = UTF8(JSON-RPC request) XOR concatenated stream(kReq), truncated
tag = HMAC-SHA256(kMac, "v1" || tokBytes || bigEndianUInt64(ts) || nonce || ct)
request = {v: 1, tok: hex, ts: integer, nonce: hex, ct: Base64, tag: hex}
```

The response is `{v: 1, nonce: hex, ct: Base64, tag: hex}`. Its tag is
`HMAC-SHA256(kMac, "resp" || nonce || ct)`. Verify version, matching nonce and
tag before decrypting with `stream(kResp)`. Decrypted responses use JSON-RPC
2.0, retain the request ID and contain exactly one of `result` or `error`.
Requests contain `jsonrpc: "2.0"`, `id`, `method`, and object `params`.

HTTP authentication errors are unencrypted and must not be treated as RPC
results. Re-pair after token revocation or expiry; correct the host/device clocks
for `ts_skew`. A lost response does not prove a method failed to execute.

## Build assets

`scripts/gen_debug_skill.sh` embeds this manual and all three clients from their
tracked paths. Missing individual assets produce empty generated fields, which
the server reports as unavailable. The generator is independent of ignored
developer skill directories. `scripts/update_debug_rpc_bash.py --check` verifies
that the standalone Bash client matches its Python source. After editing Python,
run the script without `--check` to update Bash.
