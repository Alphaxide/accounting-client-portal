# Ledgerly mobile

The Android and iOS apps use the authenticated Ledgerly portal. The same
workspace assignments and database controls apply on the web and in the app.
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
