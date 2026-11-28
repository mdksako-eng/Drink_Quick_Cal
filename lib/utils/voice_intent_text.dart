// utils/voice_intent_text.dart
// The WORDS for a voice draft — as i18n keys, never as translations.
//
// The parser deliberately speaks in enums (VoiceIntentType / VoiceIntentNote) so the
// wording lives in i18n.dart, in both languages. This file is the only place that knows
// which key belongs to which value.
//
// WHY IT IS A SEPARATE PURE FILE: t() falls back to the KEY ITSELF when a key is
// missing, so a forgotten translation shows the shop "voiceNoteMissingAmount" instead of
// a sentence — silently, and only in the language nobody on the team reads. A switch here
// plus a test that every value maps to a key that really exists is what closes that hole.
import 'voice_intents.dart';

class VoiceIntentText {
  VoiceIntentText._();

  /// The label of what the voice thinks it heard ("Credit (on the tab)").
  static String intentKey(VoiceIntentType type) {
    switch (type) {
      case VoiceIntentType.sale:
        return 'voiceIntentSale';
      case VoiceIntentType.credit:
        return 'voiceIntentCredit';
      case VoiceIntentType.repay:
        return 'voiceIntentRepay';
      case VoiceIntentType.crateOut:
        return 'voiceIntentCrateOut';
      case VoiceIntentType.crateBack:
        return 'voiceIntentCrateBack';
      case VoiceIntentType.refund:
        return 'voiceIntentRefund';
      case VoiceIntentType.restock:
        return 'voiceIntentRestock';
      case VoiceIntentType.balance:
        return 'voiceIntentBalance';
      case VoiceIntentType.unknown:
        return 'voiceIntentUnknown';
    }
  }

  /// The sentence for something that was unclear — the reason the draft is not confident.
  static String noteKey(VoiceIntentNote note) {
    switch (note) {
      case VoiceIntentNote.missingCustomer:
        return 'voiceNoteMissingCustomer';
      case VoiceIntentNote.unknownCustomer:
        return 'voiceNoteUnknownCustomer';
      case VoiceIntentNote.noDrinks:
        return 'voiceNoteNoDrinks';
      case VoiceIntentNote.missingAmount:
        return 'voiceNoteMissingAmount';
      case VoiceIntentNote.crateDirectionAssumed:
        return 'voiceNoteCrateDirectionAssumed';
      case VoiceIntentNote.quantityNotUnderstood:
        return 'voiceNoteQuantityNotUnderstood';
    }
  }

  /// Can this intent be written on the credit ledger (the only kinds it has are
  /// charge and payment)? A sale, a crate movement or a delivery belongs to another
  /// screen, and booking it here would move the wrong number entirely.
  static bool isLedgerIntent(VoiceIntentType type) =>
      type == VoiceIntentType.credit ||
      type == VoiceIntentType.repay ||
      type == VoiceIntentType.balance;
}
