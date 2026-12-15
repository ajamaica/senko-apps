# Android debug RPC with curl

Use a running debug build and `adb forward tcp:5321 tcp:5321`. Android accepts
plaintext JSON-RPC. A local forwarded request can omit the token:

```sh
curl -sS localhost:5321/ -d '{"jsonrpc":"2.0","id":1,"method":"debug.appInfo","params":{}}'

# Only a build with explicit LAN opt-in accepts direct device connections.
TOKEN="$(adb shell run-as com.usesenko.app cat files/debug_server_token | tr -d '\r\n')"
curl -sS "http://<device-ip>:5321/" -H "X-Senko-Token: $TOKEN" -d '{"jsonrpc":"2.0","id":1,"method":"debug.appInfo","params":{}}'
```

Replace `<device-ip>` with your device's IP address before running that command.
The server accepts the JSON body sent by curl's `-d` option. Keep the token
private and prefer USB forwarding to avoid plaintext traffic over a network.
Download the Markdown manual, its default JSON representation, and the Python
client through the forwarded port:

```sh
curl -sS localhost:5321/skill -H 'Accept: text/markdown'
curl -sS localhost:5321/skill
curl -sS localhost:5321/skill/examples/python
```
