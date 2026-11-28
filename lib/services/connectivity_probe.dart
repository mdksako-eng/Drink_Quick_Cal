// services/connectivity_probe.dart
// "Is anything actually reachable right now?" — one question, asked before a request that
// would otherwise hang.
//
// WHY. `connectivity_plus` reports the INTERFACE: with mobile data on and no internet (no
// credit, dead mast, Wi-Fi with no uplink) it still answers "mobile". A screen that trusts
// it starts a request, shows a spinner for the full timeout and then blames something
// generic. Asking the server one cheap question first lets the UI say the true thing in a
// second: "your data is on, but there is no internet".
//
// The rule that interprets the answer lives in utils/connection_status.dart (pure, unit
// tested); this file only performs the request.
import 'package:http/http.dart' as http;

import '../config/api_config.dart';

class ConnectivityProbe {
  ConnectivityProbe._();

  /// Short on purpose: this runs in front of a user action, so it must fail fast.
  static const Duration defaultTimeout = Duration(seconds: 4);

  /// True when the backend answered. Any failure — timeout, socket error, wrong status —
  /// means "not reachable", which is a fact about the internet, not about the device.
  static Future<bool> canReachServer({Duration timeout = defaultTimeout}) async {
    try {
      final response =
          await http.get(Uri.parse(ApiConfig.health)).timeout(timeout);
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }
}
