# CliCla — Direct Distribution & Notarization Guide

CliCla ships via **Direct Distribution (DMG)** outside the Mac App Store so it can legitimately request **Full Disk Access** and inspect `~/Library`, `~/.cache`, `LaunchAgents`, and developer toolchains without App Sandbox restrictions.

## One-Time Apple Developer Setup

1. Install your **Developer ID Application** certificate in Keychain Access.
2. Store an App-Specific Password for `notarytool`:
   ```bash
   xcrun notarytool store-credentials "clicla-notary" \
     --apple-id "you@example.com" \
     --team-id "YOUR_TEAM_ID" \
     --password "xxxx-xxxx-xxxx-xxxx"
   ```

## Building a Signed & Notarized Release DMG

```bash
export DEVELOPER_ID_IDENTITY="Developer ID Application: Your Name (YOUR_TEAM_ID)"
export NOTARY_KEYCHAIN_PROFILE="clicla-notary"
./scripts/sign-and-notarize.sh
```

Output: `build/CliCla-1.3.0.dmg` — signed with Hardened Runtime, notarized, and stapled for offline Gatekeeper verification.

## Local Unsigned Build (Development)

```bash
swift test
./scripts/build-dmg.sh
```
