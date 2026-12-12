import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'portal_theme.dart';
import 'portal_view_native.dart'
    if (dart.library.js_interop) 'portal_view_web.dart';

class ConnectedPortal extends StatelessWidget {
  const ConnectedPortal({required this.address, super.key});

  final String address;

  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse(address);
    final supported =
        kIsWeb ||
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    final validAddress =
        uri != null &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        (uri.scheme == 'https' ||
            (kIsWeb &&
                uri.scheme == 'http' &&
                const {'localhost', '127.0.0.1', '::1'}.contains(uri.host)));
    return MaterialApp(
      title: 'Ledgerly',
      debugShowCheckedModeBanner: false,
      theme: portalTheme(),
      home: Scaffold(
        body: SafeArea(
          child: supported && validAddress
              ? PortalView(address: uri.toString())
              : const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Set LEDGERLY_PORTAL_URL to your Ledgerly portal address on web, Android, or iOS.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
