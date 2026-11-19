// lib/utils/helpers.dart
import 'package:flutter/foundation.dart'
    show debugPrint, defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';

import 'app_keys.dart';

class Helpers {
  static void showToast(String message, {bool isError = false}) {
    // fluttertoast has no Windows implementation, so on Windows desktop every
    // confirmation would vanish (and throw MissingPluginException in the
    // console). A SnackBar carries the same text and colours instead. The
    // kIsWeb guard matters: a browser on Windows reports
    // TargetPlatform.windows, but fluttertoast does support web.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      final messenger = scaffoldMessengerKey.currentState;
      if (messenger == null) {
        debugPrint('[toast${isError ? ':error' : ''}] $message');
        return;
      }
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(message),
            backgroundColor: isError ? Colors.red : Colors.green,
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ),
        );
      return;
    }

    Fluttertoast.showToast(
      msg: message,
      toastLength: Toast.LENGTH_SHORT,
      gravity: ToastGravity.BOTTOM,
      timeInSecForIosWeb: 2,
      backgroundColor: isError ? Colors.red : Colors.green,
      textColor: Colors.white,
      fontSize: 16.0,
    );
  }

  static Future<bool> showConfirmationDialog(
    BuildContext context,
    String title,
    String message,
  ) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    return result ?? false;
  }
}
