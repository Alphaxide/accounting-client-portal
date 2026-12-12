# Ledgerly mobile

Ledgerly targets Android and iOS. Sign-in, workspace permissions, and data
operations use the same Next.js routes, Rust backend, and Supabase project as
the web portal.

## Chrome testing

Start the [connected portal](../../README.md#run-the-connected-portal), then
run the Flutter app in Chrome from `apps/mobile`. Use the same hostname for
both apps so Chrome sends the existing portal cookies inside the Flutter view.
Replace `3000` if Next.js starts on another port.

```sh
flutter pub get
flutter run -d chrome --web-hostname=127.0.0.1 --dart-define=LEDGERLY_PORTAL_URL=http://127.0.0.1:3000
```

## Android and iOS

Use the HTTPS address of your staging or deployed portal.

```sh
flutter pub get
flutter run --dart-define=LEDGERLY_PORTAL_URL=https://portal.example.com
```

The app keeps portal navigation in the app and opens external HTTPS links in
the device browser. Android uses the system file picker for uploads and
exports. On iOS, use iOS 14.5 or later for in-app export sharing. The existing
sample workspace remains available for offline UI previews.

```sh
flutter run --dart-define=LEDGERLY_PREVIEW=true
flutter analyze
flutter test
```

Verify client and firm sign-in, document uploads, message attachments, archive
exports, and permission changes on an Android device and iPhone before
distributing a build.
