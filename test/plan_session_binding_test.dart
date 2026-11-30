// test/plan_session_binding_test.dart
// THE PLAN FOLLOWS THE SESSION — INCLUDING AFTER A LOGOUT/LOGIN CYCLE.
//
// The reported bug: a Pro shop signed out, a Free shop signed in, the Free shop signed
// out, and the Pro shop's features never came back until the subscription screen was
// opened by hand. The plan was bound from `AuthWrapper`, which is the app's `home`
// route — and every login/logout replaces the route stack
// (`pushAndRemoveUntil(..., (route) => false)`), so that binder was disposed after the
// first sign-in. `PlanProvider` then stayed on its default, which is FREE: a Free user
// looked perfectly correct and a paying one silently lost what they paid for.
//
// Nothing here touches the network: the session key and `setSession` are pure state,
// which is what makes them testable without a login.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:drinks_calculator_fixed/models/subscription_model.dart';
import 'package:drinks_calculator_fixed/providers/auth_provider.dart';
import 'package:drinks_calculator_fixed/providers/plan_provider.dart';
import 'package:drinks_calculator_fixed/utils/plan_gate_logic.dart';
import 'package:drinks_calculator_fixed/widgets/plan_session_binder.dart';

void main() {
  group('planSessionKey', () {
    test('names the company AND the user', () {
      expect(planSessionKey(companyId: 7, userId: '42'), '7:42');
    });

    test('two users of one company are two different sessions', () {
      expect(
        planSessionKey(companyId: 7, userId: '42'),
        isNot(planSessionKey(companyId: 7, userId: '43')),
      );
    });

    test('two companies are different sessions even with the same user id', () {
      expect(
        planSessionKey(companyId: 7, userId: '42'),
        isNot(planSessionKey(companyId: 8, userId: '42')),
      );
    });

    test('nobody signed in is null, never a key', () {
      expect(planSessionKey(companyId: null, userId: null), isNull);
      expect(planSessionKey(companyId: 7, userId: null), isNull);
      expect(planSessionKey(companyId: 7, userId: ''), isNull);
      expect(planSessionKey(companyId: 7, userId: '   '), isNull);
      expect(planSessionKey(companyId: 7, userId: 'temp_id'), isNull,
          reason: 'the placeholder id used while login resolves is not a session');
    });

    test('whitespace around an id cannot invent a second session', () {
      expect(planSessionKey(companyId: 7, userId: ' 42 '), '7:42');
    });
  });

  group('PlanProvider binding', () {
    test('signing out forgets the binding even when no plan had arrived', () {
      final provider = PlanProvider();
      provider.setSession('7:42'); // bound, nothing fetched yet
      expect(provider.sessionKey, '7:42');

      provider.setSession(null); // signed out before the fetch answered

      expect(provider.sessionKey, isNull,
          reason: 'a stale key makes the same user look already bound, so the '
              'fetch that brings their plan would be skipped');
    });

    test('a plan already held is still discarded on sign-out', () {
      final provider = PlanProvider()
        ..seedPlan(const SubscriptionInfo(plan: 'pro', status: 'active'))
        ..setSession('7:42');
      provider.setSession(null);

      expect(provider.sessionKey, isNull);
      expect(provider.plan, 'free');
      expect(provider.isActive, isFalse);
    });
  });

  testWidgets('mounted above the Navigator, it drops a plan when nobody is signed in',
      (tester) async {
    final plan = PlanProvider()
      ..seedPlan(const SubscriptionInfo(plan: 'pro', status: 'active'));
    expect(plan.isActive, isTrue);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: AuthProvider()),
          ChangeNotifierProvider<PlanProvider>.value(value: plan),
        ],
        child: MaterialApp(
          // Exactly where main.dart mounts it: above the Navigator, where no login or
          // logout can replace it.
          builder: (context, child) => PlanSessionBinder(child: child!),
          home: const Scaffold(body: Text('home')),
        ),
      ),
    );
    await tester.pump(); // the post-frame bind

    expect(plan.sessionKey, isNull);
    expect(plan.plan, 'free');
    expect(plan.isActive, isFalse);
    expect(tester.takeException(), isNull);
  });
}
