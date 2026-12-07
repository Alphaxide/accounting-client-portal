import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'portal_theme.dart';

class ConnectedPortal extends StatelessWidget {
  const ConnectedPortal({required this.address, super.key});

  final String address;

  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse(address);
    final supported = !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    final validAddress = uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty;
    return MaterialApp(
      title: 'Ledgerly',
      debugShowCheckedModeBanner: false,
      theme: portalTheme(),
      home: Scaffold(
        body: SafeArea(
          child: supported && validAddress
              ? _PortalView(address: uri.toString())
              : const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Ledgerly needs a configured HTTPS portal on Android or iOS.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

class _PortalView extends StatefulWidget {
  const _PortalView({required this.address});

  final String address;

  @override
  State<_PortalView> createState() => _PortalViewState();
}

class _PortalViewState extends State<_PortalView> {
  MethodChannel? _browser;

  void _connect(int id) {
    _browser = MethodChannel('ledgerly/portal/$id');
  }

  @override
  Widget build(BuildContext context) {
    final settings = <String, String>{'url': widget.address};
    const codec = StandardMessageCodec();
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final handled = await _browser?.invokeMethod<bool>('back') ?? false;
        if (!handled && defaultTargetPlatform == TargetPlatform.android) {
          await SystemNavigator.pop();
        }
      },
      child: defaultTargetPlatform == TargetPlatform.android
          ? AndroidView(
              viewType: 'ledgerly/portal',
              creationParams: settings,
              creationParamsCodec: codec,
              onPlatformViewCreated: _connect,
            )
          : UiKitView(
              viewType: 'ledgerly/portal',
              creationParams: settings,
              creationParamsCodec: codec,
              onPlatformViewCreated: _connect,
            ),
    );
  }
}
