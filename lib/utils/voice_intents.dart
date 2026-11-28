// utils/voice_intents.dart
// Talking to the ardoise: from one spoken sentence to ONE concrete intent.
//
// WHY THIS EXISTS. The microphone already worked (VoiceService.startListening) but it fed
// exactly one screen, and AIOrderParser only understands DRINKS and QUANTITIES. In a shop
// here nobody says "two Guinness". They say:
//   "Jean il prend trois bières à crédit"  → a credit line for Jean
//   "il a payé cinq mille"                 → a 5 000 repayment
//   "rend le casier"                       → a crate comes back
// The mouth existed; the vocabulary did not. This file is the vocabulary.
//
// THREE RULES THAT SHAPE EVERY LINE BELOW
//  1. It UNDERSTANDS, it never transcribes. Recognition is steered by a small known
//     vocabulary — drinks from the catalogue, customer names from the ledger, numbers,
//     units — the same discipline as the photo prompt (backend/utils/aiVisionPrompt.js).
//     Open-ended transcription of Camfranglais in a loud bar would be a guess dressed up
//     as text, and a guess about someone's DEBT is not a guess we get to make.
//  2. It never posts money on a guess. Every result is a DRAFT carrying notes that say
//     what was unclear; the screen confirms it. A misheard sale is a wrong receipt; a
//     misheard credit is an accusation.
//  3. Notes are CODES, not sentences. The screen renders them with t('key') in both
//     languages — no English text is baked into this file.
//
// WHERE THE HONESTY IS DELIBERATE
//  * "tu" means TWO in pidgin and YOU in French, so it is NOT read as a quantity: the
//    operator confirms instead of the code flipping a coin.
//  * An amount below 100 is only read as money when a money word ("francs", "k", "mille")
//    is present — "il a payé deux bières" must not become a 2 FCFA repayment.
//  * A name that is not in the ledger is returned as a folded hint plus an unknownCustomer
//    note, so the screen asks which account it is; it is never auto-created here.
import '../models/drink_model.dart';
import 'ai_order_parser.dart';
import 'order_limits.dart';
import 'text_search.dart';

/// What the sentence is asking for.
enum VoiceIntentType {
  /// Goods leaving the shop against payment now.
  sale,

  /// Goods leaving the shop on the customer's account.
  credit,

  /// The customer hands money over against his running balance.
  repay,

  /// Crates / returnable containers leaving the shop.
  crateOut,

  /// Crates / returnable containers coming back.
  crateBack,

  /// Goods coming back and money going out.
  refund,

  /// Goods arriving into the shop (delivery, restock).
  restock,

  /// "How much does he owe?" — a question, not a movement.
  balance,

  /// Nothing was understood well enough to draft anything.
  unknown,
}

/// What was unclear. Codes, so the UI owns the wording (EN + FR).
enum VoiceIntentNote {
  /// The intent needs a customer and none was said.
  missingCustomer,

  /// A name was heard that is not in the ledger — ask which account it is.
  unknownCustomer,

  /// The intent needs goods and none were understood.
  noDrinks,

  /// Money movement heard without a usable amount.
  missingAmount,

  /// A crate was mentioned without saying whether it leaves or comes back.
  crateDirectionAssumed,

  /// A quantity was heard that cannot be read safely (e.g. "demi-casier").
  quantityNotUnderstood,
}

/// One drafted movement, ready to be shown for confirmation.
class VoiceIntent {
  final VoiceIntentType type;

  /// Exactly what was recognised, kept for the audit trail and for re-reading.
  final String transcript;

  /// Drinks + quantities, in the same shape the till and the AI screen already use.
  final List<VoiceIntentOrderLine> lines;

  /// The customer's real name when it matched the ledger, otherwise a folded hint
  /// (lowercase, accents removed) that the screen must resolve before posting.
  final String? customerName;

  /// Money for a repayment, in the shop's currency, or null when none was heard.
  final int? amount;

  /// How many crates move, for [VoiceIntentType.crateOut] / [VoiceIntentType.crateBack].
  final int? crateCount;

  /// False when at least one note is present: the operator must look before confirming.
  final bool confident;

  final List<VoiceIntentNote> notes;

  const VoiceIntent({
    required this.type,
    required this.transcript,
    this.lines = const [],
    this.customerName,
    this.amount,
    this.crateCount,
    this.confident = true,
    this.notes = const [],
  });

  /// True when nothing could be understood — the screen should say so, not guess.
  bool get isEmpty => type == VoiceIntentType.unknown;

  /// Does this movement have to be attached to a customer account?
  ///
  /// Delegated to the parser so there is ONE definition of an account-bound intent.
  bool get needsCustomer => VoiceIntentParser._needsCustomer(type);

  @override
  String toString() => 'VoiceIntent($type, lines: $lines, customer: $customerName, '
      'amount: $amount, crates: $crateCount, notes: $notes)';
}

/// Alias kept short inside this file's API: the till calls it a line.
typedef VoiceIntentOrderLine = OrderRequestLine;

class VoiceIntentParser {
  VoiceIntentParser._();

  /// Below this, a bare number is treated as a hear-slip rather than money.
  static const int _minPlausibleAmount = 100;

  /// Spoken numbers. French and English both, because a shop here uses both in one
  /// sentence ("deux Guinness, one crate"). Two deliberate omissions:
  ///  * "a" — an English article, but the French verb ("il A payé"), so it would turn
  ///    every French repayment into "1 franc";
  ///  * "tu" — pidgin two, French "you". A coin flip is not a quantity.
  static const Map<String, int> _wordNumbers = {
    'un': 1, 'une': 1, 'deux': 2, 'trois': 3, 'quatre': 4, 'cinq': 5,
    'six': 6, 'sept': 7, 'huit': 8, 'neuf': 9, 'dix': 10, 'onze': 11,
    'douze': 12, 'treize': 13, 'quatorze': 14, 'quinze': 15, 'seize': 16,
    'vingt': 20, 'trente': 30, 'quarante': 40, 'cinquante': 50,
    'soixante': 60, 'cent': 100, 'cents': 100,
    'one': 1, 'wan': 1, 'two': 2, 'three': 3, 'tri': 3,
    'four': 4, 'five': 5, 'seven': 7, 'eight': 8, 'nine': 9,
    'ten': 10, 'eleven': 11, 'twelve': 12, 'fifteen': 15, 'twenty': 20,
    'dozen': 12, 'paire': 2, 'pair': 2,
  };

  /// Multipliers that turn a small number into money ("cinq mille", "5k").
  static const Map<String, int> _multipliers = {
    'mille': 1000,
    'k': 1000,
    'million': 1000000,
  };

  static const Set<String> _crateWords = {
    'casier', 'casiers', 'crate', 'crates', 'plastique', 'plastiques',
    'bac', 'bacs',
  };

  static const Set<String> _backWords = {
    'rend', 'rends', 'rendre', 'ramene', 'ramenes', 'ramener',
    'retour', 'retourne', 'retournes', 'rapporte', 'rapportes',
    'return', 'returns', 'back', 'restitue',
  };

  static const Set<String> _outWords = {
    'prend', 'prends', 'prendre', 'sort', 'sors', 'sortir',
    'donne', 'donnes', 'livre', 'livres', 'out', 'emmene', 'emporte',
  };

  static const Set<String> _creditWords = {
    'credit', 'credits', 'kredi', 'ardoise', 'ardoises', 'carnet', 'cahier',
  };

  static const Set<String> _repayWords = {
    'paye', 'payes', 'paie', 'paies', 'payer', 'paiement', 'regle',
    'regles', 'reglement', 'rembourse', 'rembourses', 'remboursement',
    'paid', 'pay', 'pays', 'settle', 'settled', 'versement', 'verse',
  };

  static const Set<String> _refundWords = {
    'retour', 'retourne', 'retournes', 'rembourse', 'rembourses',
    'return', 'returns', 'refund', 'annule', 'annulation',
  };

  static const Set<String> _restockWords = {
    'recu', 'recois', 'reception', 'receptionne', 'receptionnes',
    'livraison', 'livraisons', 'approvisionnement', 'approvisionne',
    'delivery', 'delivered', 'received', 'entree', 'entrees',
  };

  static const Set<String> _balanceWords = {
    'solde', 'soldes', 'balance', 'dette', 'dettes',
  };

  /// Amounts below [_minPlausibleAmount] are only believed when one of these is said.
  static const Set<String> _moneyWords = {
    'franc', 'francs', 'fcfa', 'cfa', 'f', 'sous', 'argent', 'cash',
    'mille', 'k', 'billets', 'billet',
  };

  /// Words that are never part of a drink name or a customer name.
  static const Set<String> _skipWords = {
    'il', 'elle', 'ils', 'elles', 'je', 'j', 'on', 'nous', 'vous',
    'a', 'ai', 'as', 'ont', 'est', 'ete', 'va', 'vais', 'vas', 'vont',
    'de', 'des', 'du', 'le', 'la', 'les', 'l', 'd', 'au', 'aux',
    'mon', 'ma', 'mes', 'son', 'sa', 'ses', 'leur', 'leurs',
    'ce', 'cet', 'cette', 'ces', 'c', 's', 'pour', 'sur', 'dans',
    'combien', 'doit', 'dois', 'doivent', 'how', 'much', 'owe', 'owes',
    'prend', 'prends', 'prendre', 'sort', 'sors', 'sortir',
    'paye', 'payes', 'paie', 'paies', 'payer', 'regle', 'regles',
    'fait', 'fais', 'faire', 'met', 'mets', 'mettre',
    'the', 'of', 'for', 'me', 'my', 'his', 'her', 'their', 'to', 'he',
    'she', 'they', 'i', 'we', 'you', 'is', 'are', 'was', 'want', 'give',
    'now', 'today', 'please', 'ok', 'okay', 'merci', 'bonjour', 'salut',
  };

  /// Conjunctions: kept as separators (parseOrderLines splits on "and"), never names.
  static const Set<String> _separators = {
    'et', 'puis', 'avec', 'aussi', 'and', 'plus', 'then', 'also',
  };

  /// Reads one spoken sentence into a draft.
  ///
  /// [inventory] lets a drink whose name starts with a digit ("33 Export") survive, and
  /// [customerNames] lets a real account be recognised instead of guessed.
  static VoiceIntent parse(
    String transcript, {
    List<Drink> inventory = const [],
    List<String> customerNames = const [],
  }) {
    final raw = transcript.trim();
    if (raw.isEmpty) {
      return const VoiceIntent(type: VoiceIntentType.unknown, transcript: '');
    }

    final folded = _normalizeNumbers(TextSearch.fold(raw));
    final tokens = _tokens(folded);
    final notes = <VoiceIntentNote>[];

    final heard = parseAmount(folded);
    final moneyish = heard != null &&
        (heard >= _minPlausibleAmount || _hasMoneyWord(tokens));

    final hasCrate = tokens.any(_crateWords.contains);
    final wantsBack = tokens.any(_backWords.contains);
    final wantsOut = tokens.any(_outWords.contains);

    VoiceIntentType type;
    // Restock is checked FIRST: "j'ai reçu vingt casiers de Castel" is goods ARRIVING,
    // even though it mentions crates — reading it as crates leaving would move stock
    // in exactly the wrong direction.
    if (tokens.any(_restockWords.contains)) {
      type = VoiceIntentType.restock;
    } else if (hasCrate) {
      if (wantsBack) {
        type = VoiceIntentType.crateBack;
      } else {
        // A crate with no direction is the commonest sentence of all ("le casier"),
        // so it is drafted as leaving — and flagged, because only the operator knows
        // whether the crate is going out or coming home.
        type = VoiceIntentType.crateOut;
        if (!wantsOut) notes.add(VoiceIntentNote.crateDirectionAssumed);
      }
    } else if (_hasBalanceMarker(tokens)) {
      type = VoiceIntentType.balance;
    } else if (tokens.any(_creditWords.contains)) {

      type = VoiceIntentType.credit;
    } else if (_hasRepayMarker(tokens)) {
      type = VoiceIntentType.repay;
      if (!moneyish) notes.add(VoiceIntentNote.missingAmount);
    } else if (tokens.any(_refundWords.contains)) {
      type = VoiceIntentType.refund;
    } else {
      type = VoiceIntentType.sale;
    }

    // The customer, when the ledger knows him. Longest match wins, so "Jean Paul"
    // beats a customer who is only "Jean".
    final known = _knownCustomer(tokens, customerNames);

    // A name the ledger does NOT know is read only from the words BEFORE the first
    // number: a shop says the name first ("Jean il prend trois bières"), while a word
    // after a quantity is nearly always the drink itself.
    final hint = known == null && _needsCustomer(type) ? _leftoverName(tokens) : null;

    // Drinks: the existing parser does the work, on a sentence with the intent words and
    // the customer's name removed — otherwise "à crédit", or the customer himself, would
    // be read as a drink nobody sells.
    final orderText = _orderText(tokens, known ?? hint, customerNames);
    var lines = AIOrderParser.parseOrderLines(orderText, inventory: inventory);

    // A crate movement counts CRATES, so its quantity is the crate count, not the
    // parser's default 1: "deux casiers de Castel" is two Castel crates.
    int? crateCount;
    if (hasCrate) {
      final crates = _crateCount(tokens);
      crateCount = crates;
      lines = lines
          .map((line) => OrderRequestLine(name: line.name, quantity: crates))
          .toList();
    }

    var customer = known;
    if (_needsCustomer(type) && customer == null) {
      if (hint != null) {
        customer = hint;
        notes.add(VoiceIntentNote.unknownCustomer);
      } else {
        notes.add(VoiceIntentNote.missingCustomer);
      }
    }

    // A balance question moves nothing: leftover words must never become a sale line.
    if (type == VoiceIntentType.balance) lines = const [];

    if (_linesRequired(type) && lines.isEmpty) {
      notes.add(VoiceIntentNote.noDrinks);
    }

    // Nothing understood at all: say so instead of drafting an empty sale.
    if (type == VoiceIntentType.sale && lines.isEmpty) {
      type = VoiceIntentType.unknown;
    }

    return VoiceIntent(
      type: type,
      transcript: raw,
      lines: List<OrderRequestLine>.unmodifiable(lines),
      customerName: customer,
      amount: type == VoiceIntentType.repay && moneyish ? heard : null,
      crateCount: crateCount,
      confident: notes.isEmpty,
      notes: List<VoiceIntentNote>.unmodifiable(notes),
    );
  }

  /// The first usable number in [text], read as money.
  ///
  /// "cinq mille" → 5000 · "mille cinq" → 1500 (the way it is said here) ·
  /// "2 mille 500" → 2500 · "10 000" → 10000 · "5k" → 5000 · "douze" → 12.
  /// Returns null when there is no number at all — never 0, never a guess.
  static int? parseAmount(String text) {
    final tokens = _tokens(_normalizeNumbers(TextSearch.fold(text)));
    if (tokens.isEmpty) return null;

    // "mille cinq" — a thousand, then a hundreds figure (1500, not 1005).
    final leading = _multiplierFor(tokens.first);
    if (leading != null) {
      final rest = tokens.length > 1 ? _plainNumber(tokens[1]) : null;
      return rest == null ? leading : leading + _hundreds(rest);
    }

    // "deux mille" / "deux mille cinq cents".
    for (var i = 0; i < tokens.length - 1; i++) {
      final number = _plainNumber(tokens[i]);
      final multiplier = _multiplierFor(tokens[i + 1]);
      if (number == null || multiplier == null) continue;
      final rest = i + 2 < tokens.length ? _plainNumber(tokens[i + 2]) : null;
      return number * multiplier + (rest == null ? 0 : _hundreds(rest));
    }

    // A plain number: the first one wins, so "payé 5 000" beats a later quantity.
    for (final token in tokens) {
      final number = _plainNumber(token);
      if (number != null) return number;
    }
    return null;
  }

  // ── numbers ────────────────────────────────────────────────────────────────────

  /// "10 000" / "5.000" / "10,000" → one run of digits; "5k" → "5 k".
  static String _normalizeNumbers(String value) {
    var out = value;
    for (var pass = 0; pass < 3; pass++) {
      final next = out
          .replaceAllMapped(
              RegExp(r'(\d)[\s\u00A0]+(\d)'), (m) => '${m[1]}${m[2]}')
          .replaceAllMapped(
              RegExp(r'(\d)[.,](\d{3})(?!\d)'), (m) => '${m[1]}${m[2]}')
          .replaceAllMapped(RegExp(r'(\d)(k)\b'), (m) => '${m[1]} ${m[2]}');
      if (next == out) break;
      out = next;
    }
    return out;
  }

  /// A words-or-digits number, without any multiplier applied.
  static int? _plainNumber(String token) {
    final digits = int.tryParse(token);
    if (digits != null) return digits;
    return _wordNumbers[token];
  }

  static int? _multiplierFor(String token) => _multipliers[token];

  /// "cinq cents" is 500, but "mille cinq" is 1500: after a thousand, a small number
  /// means hundreds, the way it is spoken in a shop.
  static int _hundreds(int value) => value < 100 ? value * 100 : value;

  static bool _hasMoneyWord(List<String> tokens) =>
      tokens.any(_moneyWords.contains);

  // ── intent markers ─────────────────────────────────────────────────────────────

  static bool _hasBalanceMarker(List<String> tokens) {
    if (tokens.any(_balanceWords.contains)) return true;
    final asksHowMuch = tokens.contains('combien') || tokens.contains('how');
    final owes =
        tokens.any(const {'doit', 'dois', 'doivent', 'owe', 'owes'}.contains);
    return asksHowMuch && owes;
  }

  static bool _hasRepayMarker(List<String> tokens) {
    if (tokens.any(_repayWords.contains)) return true;
    // "il donne cinq mille" — money handed over, with no goods mentioned.
    final gives =
        tokens.any(const {'donne', 'donnes', 'verser', 'verse'}.contains);
    return gives && _hasMoneyWord(tokens);
  }

  static bool _linesRequired(VoiceIntentType type) => const {
        VoiceIntentType.sale,
        VoiceIntentType.credit,
        VoiceIntentType.refund,
        VoiceIntentType.restock,
      }.contains(type);

  /// One definition of "this movement belongs to an account", used both here and by
  /// [VoiceIntent.needsCustomer] so the parse and the screen can never disagree.
  static bool _needsCustomer(VoiceIntentType type) => const {
        VoiceIntentType.credit,
        VoiceIntentType.repay,
        VoiceIntentType.balance,
      }.contains(type);


  // ── names ──────────────────────────────────────────────────────────────────────

  /// The ledger customer whose name appears in the sentence, longest match first.
  static String? _knownCustomer(
      List<String> tokens, List<String> customerNames) {
    String? best;
    var bestLength = 0;
    for (final name in customerNames) {
      final nameTokens = _tokens(TextSearch.fold(name));
      if (nameTokens.isEmpty || nameTokens.length <= bestLength) continue;
      if (_containsRun(tokens, nameTokens)) {
        best = name;
        bestLength = nameTokens.length;
      }
    }
    return best;
  }

  static bool _containsRun(List<String> haystack, List<String> needle) {
    if (needle.length > haystack.length) return false;
    for (var i = 0; i + needle.length <= haystack.length; i++) {
      var matched = true;
      for (var j = 0; j < needle.length; j++) {
        if (haystack[i + j] != needle[j]) {
          matched = false;
          break;
        }
      }
      if (matched) return true;
    }
    return false;
  }

  /// A name the ledger does not know, taken from the words BEFORE the first number.
  ///
  /// The position rule is the whole trick: "Jean il prend trois bières" mentions the
  /// name first, so everything before "trois" that is not filler is the candidate; a
  /// word after the quantity is the drink, not the customer. Only one to three words
  /// are accepted, because anything longer is a sentence we did not understand — and
  /// the value is folded on purpose: it is a search hint for the screen, never a name
  /// that gets posted.
  static String? _leftoverName(List<String> tokens) {
    var limit = tokens.length;
    for (var i = 0; i < tokens.length; i++) {
      if (_plainNumber(tokens[i]) != null || _multiplierFor(tokens[i]) != null) {
        limit = i;
        break;
      }
    }

    final kept = <String>[];
    for (final token in tokens.take(limit)) {
      if (_skipWords.contains(token)) continue;
      if (_separators.contains(token)) continue;
      if (_crateWords.contains(token)) continue;
      if (_backWords.contains(token)) continue;
      if (_outWords.contains(token)) continue;
      if (_creditWords.contains(token)) continue;
      if (_repayWords.contains(token)) continue;
      if (_refundWords.contains(token)) continue;
      if (_restockWords.contains(token)) continue;
      if (_balanceWords.contains(token)) continue;
      if (_moneyWords.contains(token)) continue;
      if (token.length < 2) continue;
      kept.add(token);
    }

    if (kept.isEmpty || kept.length > 3) return null;
    return kept.join(' ');
  }

  // ── text plumbing ──────────────────────────────────────────────────────────────

  /// The sentence with everything that is not a drink removed, so the order parser
  /// sees "castel" instead of "deux casiers de castel a credit".
  static String _orderText(
      List<String> tokens, String? knownCustomer, List<String> customerNames) {
    final nameWords = <String>{};
    if (knownCustomer != null) {
      nameWords.addAll(_tokens(TextSearch.fold(knownCustomer)));
    }
    // A customer's own name must not survive as a drink, even before it is matched:
    // customers are frequently named after what they sell or drink.
    for (final name in customerNames) {
      nameWords.addAll(_tokens(TextSearch.fold(name)));
    }

    final kept = <String>[];
    for (final token in tokens) {
      if (_separators.contains(token)) {
        kept.add('and');
        continue;
      }
      if (_skipWords.contains(token)) continue;
      if (nameWords.contains(token)) continue;
      if (_crateWords.contains(token)) continue;
      if (_backWords.contains(token)) continue;
      if (_outWords.contains(token)) continue;
      if (_creditWords.contains(token)) continue;
      if (_repayWords.contains(token)) continue;
      if (_refundWords.contains(token)) continue;
      if (_restockWords.contains(token)) continue;
      if (_balanceWords.contains(token)) continue;
      if (_moneyWords.contains(token) && _plainNumber(token) == null) continue;
      if (_multiplierFor(token) != null) continue;
      // AIOrderParser reads English number words and digits only, so a French quantity
      // is converted here ("deux bieres" → "2 bieres") instead of being left as a drink
      // called "deux bieres". It is the same quantity, said the other way round.
      final number = _plainNumber(token);
      if (number != null) {
        kept.add('$number');
        continue;
      }
      kept.add(token);
    }
    return kept.join(' ').trim();
  }

  /// How many crates move: the number nearest the crate word, else the first number.
  static int _crateCount(List<String> tokens) {
    final index = tokens.indexWhere(_crateWords.contains);
    if (index >= 0) {
      for (final offset in const [-1, 1, -2, 2, -3, 3]) {
        final at = index + offset;
        if (at < 0 || at >= tokens.length) continue;
        final number = _plainNumber(tokens[at]);
        if (number != null) return OrderLimits.clampQuantity(number);
      }
    }
    for (final token in tokens) {
      final number = _plainNumber(token);
      if (number != null) return OrderLimits.clampQuantity(number);
    }
    return 1;
  }

  static List<String> _tokens(String text) => text
      .split(RegExp(r'[^a-z0-9]+'))
      .where((token) => token.isNotEmpty)
      .toList();
}




