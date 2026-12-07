import 'package:flutter/widgets.dart';

import 'connected_portal.dart';
import 'ledgerly_app.dart';

void main() {
  const preview = bool.fromEnvironment('LEDGERLY_PREVIEW');
  const portal = String.fromEnvironment('LEDGERLY_PORTAL_URL');
  runApp(preview ? const LedgerlyApp() : const ConnectedPortal(address: portal));
}
