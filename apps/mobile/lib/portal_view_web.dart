import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

class PortalView extends StatelessWidget {
  const PortalView({required this.address, super.key});

  final String address;

  @override
  Widget build(BuildContext context) {
    return HtmlElementView.fromTagName(
      key: ValueKey(address),
      tagName: 'iframe',
      onElementCreated: (element) {
        final frame = element as web.HTMLIFrameElement;
        frame.title = 'Ledgerly portal';
        frame.style.border = '0';
        frame.src = address;
      },
    );
  }
}
