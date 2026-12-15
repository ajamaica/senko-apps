# Senko Android debug RPC

The Android debug build serves plaintext JSON-RPC over HTTP on port 5321.
Use the Android client below; the iOS encrypted transport is a different protocol.
The default server listens only on the device's loopback interface.

## Connect over USB

Install and launch a debug build, then forward a local port:

```sh
adb forward tcp:5321 tcp:5321
python3 tools/debug-rpc/senko_rpc_android.py rpc.discover
```

Run these commands from the repository root. `rpc.discover` returns the live
method catalog. Send parameters as a JSON argument:

```sh
python3 tools/debug-rpc/senko_rpc_android.py debug.appInfo '{}'
```

The client defaults to `127.0.0.1:5321`. Supply `--host HOST:PORT` before the
method to change the address. It prints the complete JSON response, including
an RPC error envelope. HTTP or input failures exit with status 1; an HTTP 200
RPC error envelope exits with status 0. Parameters default to `{}`. Standard
input is not read. Options must precede the method. The default socket timeout
is 120 seconds. For longer waits, supply `--timeout SECONDS` before the method,
for example `--timeout 300`. A timeout ends the client's wait; it does not cancel
the server's operation.

## Token authentication

Loopback requests do not require a token. Direct LAN access requires an explicit
server opt-in by the app's developer and a token. The default debug server does
not expose a LAN listener. If a build enables that listener, retrieve its token:

```sh
export SENKO_DEBUG_TOKEN="$(adb shell run-as com.usesenko.app cat files/debug_server_token | tr -d '\r\n')"
python3 tools/debug-rpc/senko_rpc_android.py --host 192.168.1.10:5321 debug.appInfo '{}'
```

`--token TOKEN` overrides `SENKO_DEBUG_TOKEN`; an empty value omits the header.
The client sends `X-Senko-Token`. This HTTP transport does not encrypt traffic;
use USB forwarding for normal development and keep the token private.

## Download the manual and examples

`GET /skill` serves this manual when `Accept: text/markdown` is supplied, and
serves a JSON object containing the manual and clients by default. `GET /skill/examples/python` downloads
the Python client; `GET /skill/examples/curl` downloads curl examples. The
examples require Python 3 or curl, with no extra packages.

These assets are generated from tracked repository files into Android's debug
source set. They are not release assets. The staging task fails if a required
source file is missing instead of silently shipping an unavailable manual.
