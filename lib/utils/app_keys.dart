// lib/utils/app_keys.dart
// App-wide keys shared by main.dart and the helpers.
//
// navigatorKey lives in main.dart (dialogs from anywhere). This one exists so
// Helpers.showToast can fall back to a Material SnackBar on platforms where
// fluttertoast has no implementation — currently Windows desktop — without
// helpers.dart importing main.dart (which would invert the dependency).
import 'package:flutter/material.dart';

final GlobalKey<ScaffoldMessengerState> scaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>();
