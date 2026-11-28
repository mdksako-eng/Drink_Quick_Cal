// test/voice_intent_text_test.dart
// Every value the parser can produce must have a sentence the shop can read.
// t() falls back to the KEY itself when a translation is missing, so a forgotten entry
// shows "voiceNoteMissingAmount" on screen — silently. This test is what notices.
import 'package:flutter_test/flutter_test.dart';

import 'package:drinks_calculator_fixed/utils/i18n.dart';
import 'package:drinks_calculator_fixed/utils/voice_intent_text.dart';
import 'package:drinks_calculator_fixed/utils/voice_intents.dart';

void main() {
  group('intent labels', () {
    test('every intent type has a key that really exists', () {
      for (final type in VoiceIntentType.values) {
        final key = VoiceIntentText.intentKey(type);
        expect(key, isNotEmpty);
        expect(t(key), isNot(key), reason: 'missing translation for $key');
      }
    });

    test('intent keys are unique — two intents never share a label', () {
      final keys = VoiceIntentType.values.map(VoiceIntentText.intentKey).toSet();
      expect(keys.length, VoiceIntentType.values.length);
    });
  });

  group('notes', () {
    test('every note has a key that really exists', () {
      for (final note in VoiceIntentNote.values) {
        final key = VoiceIntentText.noteKey(note);
        expect(key, isNotEmpty);
        expect(t(key), isNot(key), reason: 'missing translation for $key');
      }
    });

    test('note keys are unique', () {
      final keys = VoiceIntentNote.values.map(VoiceIntentText.noteKey).toSet();
      expect(keys.length, VoiceIntentNote.values.length);
    });
  });

  group('which intents belong on the ledger', () {
    test('credit, repayment and balance are ledger entries', () {
      expect(VoiceIntentText.isLedgerIntent(VoiceIntentType.credit), isTrue);
      expect(VoiceIntentText.isLedgerIntent(VoiceIntentType.repay), isTrue);
      expect(VoiceIntentText.isLedgerIntent(VoiceIntentType.balance), isTrue);
    });

    test('a sale or a crate movement is NOT — it belongs to another screen', () {
      expect(VoiceIntentText.isLedgerIntent(VoiceIntentType.sale), isFalse);
      expect(VoiceIntentText.isLedgerIntent(VoiceIntentType.crateOut), isFalse);
      expect(VoiceIntentText.isLedgerIntent(VoiceIntentType.crateBack), isFalse);
      expect(VoiceIntentText.isLedgerIntent(VoiceIntentType.restock), isFalse);
      expect(VoiceIntentText.isLedgerIntent(VoiceIntentType.refund), isFalse);
      expect(VoiceIntentText.isLedgerIntent(VoiceIntentType.unknown), isFalse);
    });
  });
}
