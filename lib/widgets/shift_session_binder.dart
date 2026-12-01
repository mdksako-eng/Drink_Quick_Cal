// widgets/shift_session_binder.dart
// A drawer belongs to a SESSION — a user AND a company — not to the device.
//
// THE BUGS THIS EXISTS FOR (both reported from a real till):
//   • a per-staff shift stayed on the screen of another person who signed in after the
//     previous user logged out (the provider is app-lifetime, so it kept the drawer until
//     the shift screen happened to reload it);
//   • a company's shift stayed visible after the device switched to ANOTHER company,
//     until the shift screen was opened.
//
// Mounted above the Navigator (MaterialApp.builder) so no route change can remove it, and
// the plan provider follows the session from the very same place.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/auth_provider.dart';
import '../providers/shift_provider.dart';
import '../utils/plan_gate_logic.dart';

class ShiftSessionBinder extends StatefulWidget {
  /// The app itself, passed straight through — this widget draws nothing.
  final Widget child;

  const ShiftSessionBinder({super.key, required this.child});

  @override
  State<ShiftSessionBinder> createState() => _ShiftSessionBinderState();
}

class _ShiftSessionBinderState extends State<ShiftSessionBinder> {
  AuthProvider? _auth;
  ShiftProvider? _shift;

  /// The session whose drawer is currently held (company + user), so the reset happens
  /// once per session rather than on every notification.
  String? _bound;

  @override
  void initState() {
    super.initState();
    _auth = Provider.of<AuthProvider>(context, listen: false);
    _shift = Provider.of<ShiftProvider>(context, listen: false);
    _auth!.addListener(_onAuthChanged);
    // A session restored before this widget mounted still has to be bound.
    WidgetsBinding.instance.addPostFrameCallback((_) => _bind());
  }

  @override
  void dispose() {
    _auth?.removeListener(_onAuthChanged);
    super.dispose();
  }

  void _onAuthChanged() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _bind());
  }

  void _bind() {
    if (!mounted) return;
    final auth = _auth;
    final shift = _shift;
    if (auth == null || shift == null) return;

    final user = auth.currentUser;
    // The same identity the plan uses: a drawer belongs to company + user.
    final key = planSessionKey(companyId: user?.companyId, userId: user?.id);
    if (key == _bound) return;
    _bound = key;

    // Whatever was held belongs to somebody who has gone: drop it BEFORE the till paints
    // (a chip saying "open" for a shift that is not yours is a lie), then read this
    // session's own drawer.
    shift.reset();
    if (key != null) unawaited(shift.load());
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
