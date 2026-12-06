# Ledgerly mobile

The Flutter app contains an Android and iOS preview of the Ledgerly client and
accounting firm portals. Both use the same colors, typography, panels, and
status treatments from the web portal, with bottom navigation adapted for phones.

## Run locally

From this directory, use Flutter 3.44.4 or a compatible release. Start an
Android emulator, connect a device, or start an iOS simulator on macOS.

```sh
flutter pub get
flutter run
```

The app opens in the client workspace. Tap the workspace selector and choose
**Summit Accounting** to see the business side, then choose a business to see
its documents, requests, deadlines, and messages. Tap a record to open its
details.

The preview uses bundled sample records. Sign-in, server-enforced workspace
access, uploads, and replies are pending integration with the existing backend.

## Verify

```sh
flutter analyze
flutter test
```
