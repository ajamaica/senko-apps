# Managed Senko on iOS

`Info.plist` contains the public HTTPS `SenkoAPIBaseURL`. It is the trusted deployment origin; imported provider URLs cannot change managed routing. No provider or identity secret belongs in the app.

## Backend environments

The app target selects `SENKO_API_BASE_URL` by SDK in both Debug and Release:

- iOS Simulator (`iphonesimulator*`): `https://senko-apple-sandbox-apple-sandbox.up.railway.app`.
- Physical iOS devices: `https://api.senko.computer` by default. Existing verified StoreKit sandbox routing remains unchanged.

Use `ATTESTATION_MODE=report` on the isolated sandbox because Apple App Attest is unavailable in the simulator. Production can use `ATTESTATION_MODE=enforce`; simulator builds must not weaken production attestation. Railway settings are server-side configuration, not embedded app secrets. Backend-specific Keychain identities keep sandbox and production guest credentials separate.

Sandbox billing still applies: successful registration and bootstrap do not grant a subscription. A chat request may return HTTP 402 and show plans until a verified sandbox purchase is delivered. Do not confuse this with an attestation rejection (HTTP 403).

## Guest onboarding

At launch, the app reads `GET /v1/auth/config`. With `{"enabled":true,"mode":"guest"}`, it automatically calls `POST /v1/auth/guest` without a request body if this device has no saved session. The opaque bearer is stored in the dedicated, non-synchronizing, `WhenUnlockedThisDeviceOnly` Keychain item. The app fetches bootstrap and installs the managed models/default group. Welcome offers **Start a conversation**, with custom-provider setup still available separately.

Preparation is shared across launch and account views to avoid simultaneous registrations. If bootstrap fails after registration, Retry keeps the issued account and retries bootstrap. Errors stay visible with a Retry button. The app never asks users for tokens, server URLs or an identity login in guest mode.

Before expiry, the session rotates with `POST /v1/auth/guest/refresh`, authenticated using the current bearer. Concurrent refreshes share one task, and rotated credentials are persisted even if an initiating request is cancelled. A failed/revoked credential requires explicit reconnect; it does not silently create another guest account.

**Disconnect this device** in provider settings calls `DELETE /v1/auth/guest`, cancels managed streams and clears local credentials. A persistent local preference prevents automatic guest creation after disconnect, including after relaunch. **Connect to Senko** explicitly resumes registration. Chats, custom providers and their credentials are preserved.

Bootstrap installs stable `senko-managed/<model-id>` entries and `senko-managed-default`; existing selected defaults are preserved. Managed credentials never enter provider exports, backups, iCloud provider sync or shell credential APIs. The factory resolves the backend exclusively from the signed bundle. Both agent requests and title/subtask responses use streaming chat completions. Managed credentials cannot use raw passthrough, image endpoints, Azure headers, endpoint overrides or redirects. A 401 is retried once before SSE output; accepted streams are never replayed.

The initial bootstrap advertises text model access and no backend web tools. Actions remain in the existing local agent loop with its existing permissions/confirmations.

## Optional OIDC compatibility

The prior OIDC path remains available when the backend supplies enabled HTTPS authorization/token endpoints and an iOS public client ID instead of guest mode. It uses authorization code + PKCE S256, verifies callback state, and uses `senko://auth/callback`. Existing stored OIDC sessions without a `mode` field remain decodable. Guest registration and refresh never contact those identity endpoints.

## Validation

`SenkoTests/SenkoManagedTests` covers guest-mode discovery, opaque-token response decoding, compatibility with existing stored sessions, bootstrap wire format, disabled/insecure identity gating, trusted-origin routing, Codex separation and managed passthrough rejection. Full guest activation additionally requires a deployed guest-enabled backend and configured AI upstream.
