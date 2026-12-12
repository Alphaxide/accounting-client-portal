import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class PortalView extends StatefulWidget {
  const PortalView({required this.address, super.key});

  final String address;

  @override
  State<PortalView> createState() => _PortalViewState();
}

class _PortalViewState extends State<PortalView> {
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
