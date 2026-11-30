// widgets/plan_session_binder.dart
// Ties the subscription plan to the session that is actually signed in.
//
// WHY THIS LIVES ABOVE THE NAVIGATOR
//   The plan used to be bound from `AuthWrapper`, which is the app's `home` route.
//   Every login and logout replaces the whole route stack
//   (`pushAndRemoveUntil(..., (route) => false)`), so that route — and its listener —
//   was disposed after the first sign-in. From then on nothing bound the plan:
//   `PlanProvider` sat on its default, which is FREE, so a Free user looked correct
//   and a paying shop lost its Pro features until somebody opened the subscription
//   screen (the only other place that calls `refresh()`).
//
//   Mounted in `MaterialApp.builder`, this widget is above the Navigator: no push
//   and no `pushAndRemoveUntil` can remove it, so every session change is bound —
//   first launch, restored session, logout, and the next person on the till.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/auth_provider.dart';
import '../providers/plan_provider.dart';
import '../utils/plan_gate_logic.dart';

class PlanSessionBinder extends StatefulWidget {
  /// The app itself, passed straight through — this widget draws nothing.
  final Widget child;

  const PlanSessionBinder({super.key, required this.child});

  @override
  State<PlanSessionBinder> createState() => _PlanSessionBinderState();
}

class _PlanSessionBinderState extends State<PlanSessionBinder> {
  AuthProvider? _auth;
  PlanProvider? _plan;

  @override
  void initState() {
    super.initState();
    _auth = Provider.of<AuthProvider>(context, listen: false);
    _plan = Provider.of<PlanProvider>(context, listen: false);
    _auth!.addListener(_onAuthChanged);
    // A session that was already restored before this widget mounted (a warm
    // restart, or the MaterialApp being rebuilt for a language change) still needs
    // binding — but not during a build.
    WidgetsBinding.instance.addPostFrameCallback((_) => _bind());
  }

  @override
  void dispose() {
    _auth?.removeListener(_onAuthChanged);
    super.dispose();
  }

  /// The signed-in session changed (login, logout, a switch of user).
  void _onAuthChanged() {
    if (!mounted) return;
    // Deferred to after the frame so the plan is dropped BEFORE the gate mounts and
    // decides, and so no provider notifies during somebody's build.
    WidgetsBinding.instance.addPostFrameCallback((_) => _bind());
  }

  void _bind() {
    if (!mounted) return;
    final auth = _auth;
    final plan = _plan;
    if (auth == null || plan == null) return;

    final user = auth.currentUser;
    final key = planSessionKey(companyId: user?.companyId, userId: user?.id);

    if (key == null) {
      // 🔒 Signed out: the plan and the administrator bypass are properties of a
      // session, so they are discarded rather than merely hidden.
      plan.setSession(null);
      return;
    }

    final alreadyBound = plan.sessionKey == key;
    plan.setSession(key);
    // setSession clears the bypass with the plan, so it is re-applied for THIS user.
    plan.setIsAdmin(auth.isAdmin);
    // One fetch per session: re-binding the same session (a rebuild, a language
    // change) must not ask the server again.
    if (!alreadyBound) unawaited(plan.refresh());
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
