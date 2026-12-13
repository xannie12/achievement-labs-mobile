# Mobile event-token issuance

The mobile clients can request their own event token after a remembered, on-device Microsoft sign-in. The PC transfer is optional. Existing desktop-profile, older Android browser, PC QR and manual sessions must sign in again on the device to use automatic issuance. An imported token with unknown expiry is preserved until the user requests a fresh one.

## Using it

1. Sign in with Microsoft directly on the device. On iOS choose Xbox iOS and enable Remember sign-in.
2. Keep the app open. The client requests a token after sign-in, on opening if missing or near its issued expiry, and before foreground event actions. Use Settings → Account → Event token → Refresh event token now to force a new request.
3. Report only the result text. Do not share a token, sign-in URL, QR transfer, account export or credential screenshot.

On success, Microsoft has issued an event token with matching user claims and an unexpired NotAfter value. The app saves it in the same protected credential store used by normal sign-in. This does not prove the collector will accept achievement events. The test never submits an achievement, presence heartbeat, telemetry event or event-collector request.

On refusal, the app reports the stage and HTTP status, retains the prior event token, and delays another automatic attempt for ten minutes. Microsoft refresh-token rotation is saved before further exchanges so an unsuccessful Xbox request does not unnecessarily break remembered sign-in. Queue contents are not changed. An event request with a known expired token is stopped locally.

## Exchange and validation

The implementation follows the supplied XAUMobile 4.4.1 Android package: renew the iOS-profile Microsoft grant, sign a device authentication request with a fresh P-256 key, request signed SISU authorization for `http://xboxlive.com` and `http://events.xboxlive.com`, and use XSTS with the SISU user token if SISU omits an authorization token. A read-only Xbox profile request confirms the connected XUID before requesting the event token. Event user-hash/XUID claims, expiry and token formatting are validated before replacement. No token values or raw server error bodies are exposed in diagnostics or CI logs.

New Android sign-ins use the iOS-profile Microsoft client from XAUMobile. Existing Android sessions keep their previous client for renewal; they require a new on-device sign-in for automatic event tokens. iOS uses its Xbox iOS profile. The iOS package contained corroborating service names, endpoints and app strings, but its native Mach-O executable was not decompiled in this environment. Server acceptance is unknown until the user runs the flow on a signed-in mobile device.

## Test coverage

Synthetic transports cover successful issuance, HTTP refusal, wrong account, wrong event identity, missing/expired dates, imported sessions without renewal credentials, refresh rotation, preservation of the old token, and the absence of achievement/presence/collector calls. CI validates native compilation and existing app flows without personal accounts. A real Microsoft-issued mobile token remains a separate user device test.

## Unified QR scanning

In Android 0.6.8 (16) and iOS 0.12.10 (28), the main Scan QR button recognises sign-in/event-token transfers (ALPC1) and saved game queues (ALQ1). Queue codes show a review/import confirmation with the number of games; they never connect an account or start unlocking. Sign in to the same Xbox account first. Existing owner, achievement-edition and active-queue checks still apply. The collector pins both the transfer checksum and QR format so interleaved codes cannot be combined. The dedicated queue scanner remains queue-only.

A user reported successful mobile token issuance on a phone after the original test build. Collector acceptance and behavior on other devices/accounts remain separate checks.
