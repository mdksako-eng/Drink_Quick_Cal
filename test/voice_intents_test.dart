// test/voice_intents_test.dart
// The spoken vocabulary of the ardoise: what a sentence becomes, and — more importantly —
// what it refuses to become. Every "refuses" test below exists because the alternative is
// money written on a guess (a wrong receipt, or an accusation of debt).
import 'package:flutter_test/flutter_test.dart';

import 'package:drinks_calculator_fixed/models/drink_model.dart';
import 'package:drinks_calculator_fixed/utils/voice_intents.dart';

Drink _drink(String id, String name, double price) => Drink(
      id: id,
      name: name,
      price: price,
      category: 'Beer',
      imageUrl: '',
    );

const _customers = ['Jean', 'Jean Paul', 'Marie'];

void main() {
  group('sales and credit', () {
    test('a plain spoken sale keeps the quantity and the drink', () {
      final intent = VoiceIntentParser.parse('deux bières');
      expect(intent.type, VoiceIntentType.sale);
      expect(intent.lines.single.quantity, 2);
      expect(intent.lines.single.name, 'bieres');
      expect(intent.confident, isTrue);
    });

    test('a known customer is recognised by name, not guessed', () {
      final intent = VoiceIntentParser.parse(
        'Jean il prend trois bières à crédit',
        customerNames: _customers,
      );
      expect(intent.type, VoiceIntentType.credit);
      expect(intent.customerName, 'Jean');
      expect(intent.lines.single.quantity, 3);
      expect(intent.notes, isEmpty);
      expect(intent.confident, isTrue);
      // The intent word never survives into a drink name.
      expect(intent.lines.single.name.contains('credit'), isFalse);
    });

    test('the longest customer name wins', () {
      final intent = VoiceIntentParser.parse(
        'jean paul prend deux bières à crédit',
        customerNames: _customers,
      );
      expect(intent.customerName, 'Jean Paul');
      expect(intent.lines.single.quantity, 2);
    });

    test('an unknown name becomes a hint, flagged for the operator', () {
      final intent = VoiceIntentParser.parse('jean prend trois bières à crédit');
      expect(intent.type, VoiceIntentType.credit);
      expect(intent.customerName, 'jean');
      expect(intent.notes, contains(VoiceIntentNote.unknownCustomer));
      expect(intent.confident, isFalse);
    });

    test('credit with no name at all asks for one instead of inventing it', () {
      final intent = VoiceIntentParser.parse('trois bières à crédit');
      expect(intent.type, VoiceIntentType.credit);
      expect(intent.customerName, isNull);
      expect(intent.notes, contains(VoiceIntentNote.missingCustomer));
    });

    test('accents are irrelevant, as everywhere else in the app', () {
      final withAccent = VoiceIntentParser.parse('deux bières à crédit');
      final without = VoiceIntentParser.parse('deux bieres a credit');
      expect(withAccent.type, without.type);
      expect(withAccent.type, VoiceIntentType.credit);
    });

    test('a numeric drink name survives when the catalogue is passed', () {
      final intent = VoiceIntentParser.parse(
        'deux 33 export',
        inventory: [_drink('9', '33 Export', 900)],
      );
      expect(intent.type, VoiceIntentType.sale);
      expect(intent.lines.single.name, '33 export');
      expect(intent.lines.single.quantity, 2);
    });
  });

  group('parseAmount — how money is said here', () {
    test('reads thousands the local way', () {
      expect(VoiceIntentParser.parseAmount('cinq mille'), 5000);
      expect(VoiceIntentParser.parseAmount('deux mille cinq cents'), 2500);
      // "mille cinq" is 1 500 in a shop, not 1 005.
      expect(VoiceIntentParser.parseAmount('mille cinq'), 1500);
      expect(VoiceIntentParser.parseAmount('2 mille 500'), 2500);
    });

    test('reads grouped digits and the k shorthand', () {
      expect(VoiceIntentParser.parseAmount('10 000'), 10000);
      expect(VoiceIntentParser.parseAmount('1.500'), 1500);
      expect(VoiceIntentParser.parseAmount('5k'), 5000);
      expect(VoiceIntentParser.parseAmount('12,500'), 12500);
    });

    test('reads bare numbers in both languages', () {
      expect(VoiceIntentParser.parseAmount('douze'), 12);
      expect(VoiceIntentParser.parseAmount('twelve'), 12);
    });

    test('returns null rather than zero when nothing numeric was said', () {
      expect(VoiceIntentParser.parseAmount('beaucoup'), isNull);
      expect(VoiceIntentParser.parseAmount(''), isNull);
    });

    test('"tu" is not read as two: it is also the French pronoun', () {
      expect(VoiceIntentParser.parseAmount('tu'), isNull);
    });
  });

  group('money is never guessed', () {
    test('a repayment needs a believable amount', () {
      final intent = VoiceIntentParser.parse('il a payé cinq mille');
      expect(intent.type, VoiceIntentType.repay);
      expect(intent.amount, 5000);
      expect(intent.notes, contains(VoiceIntentNote.missingCustomer));
    });

    test('"il a payé deux bières" is not a 2 FCFA repayment', () {
      final intent = VoiceIntentParser.parse('il a payé deux bières');
      expect(intent.type, VoiceIntentType.repay);
      expect(intent.amount, isNull);
      expect(intent.notes, contains(VoiceIntentNote.missingAmount));
    });

    test('a small amount is believed only when francs are named', () {
      expect(VoiceIntentParser.parse('il a payé 50 francs').amount, 50);
      expect(VoiceIntentParser.parse('il a payé cinquante').amount, isNull);
    });

    test('money handed back is a repayment, before it is a refund', () {
      final intent = VoiceIntentParser.parse('rembourse deux mille');
      expect(intent.type, VoiceIntentType.repay);
      expect(intent.amount, 2000);
    });
  });

  group('crates and returnable containers', () {
    test('a crate coming back is a crateBack with no drink line', () {
      final intent = VoiceIntentParser.parse('rend le casier');
      expect(intent.type, VoiceIntentType.crateBack);
      expect(intent.crateCount, 1);
      expect(intent.lines, isEmpty);
      expect(intent.confident, isTrue);
    });

    test('a crate with no direction is drafted as leaving, and flagged', () {
      final intent = VoiceIntentParser.parse('le casier');
      expect(intent.type, VoiceIntentType.crateOut);
      expect(intent.notes, contains(VoiceIntentNote.crateDirectionAssumed));
      expect(intent.confident, isFalse);
    });

    test('the count is the number of CRATES, and it is the line quantity', () {
      final intent = VoiceIntentParser.parse('deux casiers de castel');
      expect(intent.type, VoiceIntentType.crateOut);
      expect(intent.crateCount, 2);
      expect(intent.lines.single.name, 'castel');
      expect(intent.lines.single.quantity, 2);
    });

    test('the crate ceiling is the same 999 as the till', () {
      final intent = VoiceIntentParser.parse('9000 casiers');
      expect(intent.crateCount, 999);
    });

    test('a delivery of crates is stock ARRIVING, not crates leaving', () {
      final intent =
          VoiceIntentParser.parse("j'ai reçu vingt casiers de castel");
      expect(intent.type, VoiceIntentType.restock);
      expect(intent.crateCount, 20);
      expect(intent.lines.single.name, 'castel');
      expect(intent.lines.single.quantity, 20);
    });
  });

  group('refund, restock, balance', () {
    test('goods coming back are a refund with their quantities', () {
      final intent = VoiceIntentParser.parse('il retourne deux bières');
      expect(intent.type, VoiceIntentType.refund);
      expect(intent.lines.single.quantity, 2);
    });

    test('a delivery that is not a crate is still a restock', () {
      final intent =
          VoiceIntentParser.parse("j'ai reçu la livraison de mutzig");
      expect(intent.type, VoiceIntentType.restock);
      expect(intent.lines.single.name, 'mutzig');
    });

    test('a balance question moves nothing — no line is drafted', () {
      final intent = VoiceIntentParser.parse('combien Jean doit',
          customerNames: _customers);
      expect(intent.type, VoiceIntentType.balance);
      expect(intent.customerName, 'Jean');
      expect(intent.lines, isEmpty);
      expect(intent.amount, isNull);
    });

    test('a balance question still needs a customer', () {
      final intent = VoiceIntentParser.parse('combien il doit');
      expect(intent.type, VoiceIntentType.balance);
      expect(intent.notes, contains(VoiceIntentNote.missingCustomer));
    });
  });

  group('nothing understood', () {
    test('empty speech is unknown, not an empty sale', () {
      expect(VoiceIntentParser.parse('').type, VoiceIntentType.unknown);
      expect(VoiceIntentParser.parse('   ').type, VoiceIntentType.unknown);
      expect(VoiceIntentParser.parse('').isEmpty, isTrue);
    });

    test('credit that names no drink says so', () {
      final intent =
          VoiceIntentParser.parse('à crédit', customerNames: _customers);
      expect(intent.notes, contains(VoiceIntentNote.noDrinks));
      expect(intent.confident, isFalse);
    });

    test('needsCustomer marks exactly the account-bound intents', () {
      expect(
        VoiceIntentParser.parse('deux bières à crédit').needsCustomer,
        isTrue,
      );
      expect(VoiceIntentParser.parse('deux bières').needsCustomer, isFalse);
    });
  });
}


