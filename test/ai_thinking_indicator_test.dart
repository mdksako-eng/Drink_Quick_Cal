// test/ai_thinking_indicator_test.dart
// The loading state is what a shop stares at while the AI thinks, so the rules that
// matter are small and checkable: it shows the label it was given, it is NOT a spinner,
// it honours the phone's reduced-motion setting, it fits a narrow phone, and it lets go
// of its animation controller when it leaves the tree.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:drinks_calculator_fixed/widgets/ai_thinking_indicator.dart';

Widget _host(Widget child, {bool reduceMotion = false, double? width}) =>
    MaterialApp(
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
          child: Scaffold(
            body: Center(
              child: width == null
                  ? child
                  : SizedBox(width: width, child: child),
            ),
          ),
        ),
      ),
    );

void main() {
  testWidgets('shows the label it was given', (tester) async {
    await tester
        .pumpWidget(_host(const AiThinkingIndicator(label: 'AI is thinking…')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('AI is thinking…'), findsOneWidget);
  });

  testWidgets('is a shimmer, never a CircularProgressIndicator',
      (tester) async {
    await tester
        .pumpWidget(_host(const AiThinkingIndicator(label: 'One moment')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    // The label and its two placeholder lines are all drawn through a shader.
    expect(find.byType(ShaderMask), findsWidgets);
  });

  testWidgets('skeleton lines can be switched off', (tester) async {
    await tester.pumpWidget(_host(
      const AiThinkingIndicator(label: 'No lines', showSkeleton: false),
    ));
    await tester.pump(const Duration(milliseconds: 200));
    // Only the label's mask remains.
    expect(find.byType(ShaderMask), findsOneWidget);
  });

  testWidgets('fits a narrow phone without overflowing', (tester) async {
    await tester.pumpWidget(_host(
      const AiThinkingIndicator(label: 'AI is thinking about your order'),
      width: 260,
    ));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion stops the looping and still shows the label',
      (tester) async {
    await tester.pumpWidget(
      _host(const AiThinkingIndicator(label: 'Static'), reduceMotion: true),
    );
    // Settles only if nothing is looping — which is the assertion.
    await tester.pumpAndSettle();
    expect(find.text('Static'), findsOneWidget);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('lets go of its controller when removed', (tester) async {
    await tester.pumpWidget(_host(const AiThinkingIndicator(label: 'Bye')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(_host(const SizedBox()));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the listening pulse is a mic, not a spinner', (tester) async {
    await tester.pumpWidget(_host(const AiListeningPulse()));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byIcon(Icons.mic), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });
}
