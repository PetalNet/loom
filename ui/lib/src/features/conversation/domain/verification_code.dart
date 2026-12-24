import "../../session/domain/session.dart";

/// A sign-in code found in a message (#443): the digits to copy, and who
/// the message says it is from when it says so plainly.
///
/// A code is a secret. Nothing here, and nothing that handles one, logs it,
/// traces it or sends it anywhere but the clipboard.
typedef VerificationCode = ({String code, String? service});

/// How long a chat whose newest message is a code stays in Recent. After
/// that it waits in the Codes view; it is never deleted, since when a
/// sign-in happened is worth keeping.
const codeShelfLife = Duration(hours: 24);

/// Who a message is from, as far as looking for a code in it goes. The less
/// likely a service is to be writing, the plainer the wording has to be.
enum CodeSource {
  /// A group, a channel or an invite. No service signs anyone in through
  /// one, so a number there is always somebody talking.
  none,

  /// A one-to-one chat with a name: a person, or a sender already saved.
  /// "Your code is 4821" is a friend's locker as easily as a login, so only
  /// wording about signing in counts, with the number tied to it.
  named,

  /// A phone number or short code nobody has named.
  number;

  static CodeSource of({required bool direct, required String name}) => !direct
      ? none
      : unlabeledNumber(name)
      ? number
      : named;
}

// Wording about signing in, which people have no other use for. A bare
// "code" isn't one of them: a friend sending a door code is a chat, and must
// never be tucked away as a login.
final _signIn = RegExp(
  r"\b(?:otp|2fa|one[- ]time|two[- ](?:factor|step)|"
  "(?:verification|security|log[- ]?in|sign[- ]?in|auth|authenti[cz]ation)"
  r"\s+(?:code|pin|passcode|password))\b",
  caseSensitive: false,
);

// Wording a service uses, and a person might about a building or a booking.
final _certain = RegExp(
  r"\b(?:passcode|single[- ]use|"
  "(?:access|confirmation|activation|temporary)"
  r"\s+(?:code|pin|password))\b",
  caseSensitive: false,
);

// Wording a code message shares with people: it counts only with the number
// tied to it ("your code is 4821", never "your code? I got 1500 points").
final _likely = RegExp(
  r"\b(?:(?:code|pin)\b[^!?\n]{0,60}\b(?:expires?|valid\s+for)|"
  r"(?:code|pin)\b[^!?\n]{0,60}(?:\bnever|\bnot|n't)\s+share|"
  r"(?:\bnever|\bnot|n't)\s+share\b[^.!?\n]{0,30}\b(?:code|pin))\b",
  caseSensitive: false,
);

// "your Fernhill code", "your new code", "your code": what stands between
// has to be a name or a word about codes. "your door code" is a door's.
final _yourCode = RegExp(
  r"\byour\s+((?:[^\s.!?,;:]+\s+){0,4}?)(?:code|pin)\b",
  caseSensitive: false,
);
final _named = RegExp("^[A-Z0-9]");
final _digits = RegExp(r"^\d{1,2}-digit$");

// Wording that needs a longer number used the way a code is: "use 60421337
// to verify". "Verify the invoice total of 12500" is not a code.
final _weak = RegExp(
  r"\b(?:verif(?:y|ying|ication)|authenticate|log\s?in|sign\s?in)\b",
  caseSensitive: false,
);

// Codes that open or mark a thing, not an account. People send these.
final _thing = RegExp(
  r"\b(?:door|gate|locker|lock|lockbox|padlock|keypad|garage|alarm|safe|"
  "wi-?fi|building|apartment|entry|bike|promo|discount|coupon|voucher|"
  r"referral|zip|postal|area|dress|tracking)\s+(?:[^\s.!?]+\s+){0,2}"
  r"(?:code|pin|passcode|password)\b|"
  // "your code for the house", "the code to the gate".
  r"\b(?:code|pin|passcode|password)\s+(?:for|to|on|of)\s+"
  r"(?:the|my|our|his|her|their|your)\s+(?:[^\s.!?]+\s+)?"
  "(?:door|gate|lockers?|lock|lockbox|padlock|keypad|garage|alarm|safe|"
  "wi-?fi|building|apartment|flat|house|home|room|office|gym|bike|shed|"
  r"car|cabin|entrance|entry|lobby|lift|elevator)\b",
  caseSensitive: false,
);

// Somebody speaking for themselves. A service says "we", if anything.
final _personal = RegExp(r"\bI\b|\b(?:[Mm][ey]|[Mm]ine)\b(?!\.\w)");

// What ties a number to the wording, strongest first: "code is 4821",
// "code: 4821", "OTP 4821"; then "is 4821", "use 4821", "Fernhill: 4821".
final _calledCode = RegExp(
  r"\b(?:code|otp|pin|passcode|password)\s*(?:(?:is|was)\b|[:=–-])?\s*:?\s*$",
  caseSensitive: false,
);
final _entered = RegExp(
  r"\b(?:use|enter|using|with|type)\s*:?\s*$",
  caseSensitive: false,
);
final _given = RegExp(r"(?:\b(?:is|was)|[:>])\s*$", caseSensitive: false);
final _isYour = RegExp(r"^\s+(?:is|as)\s+(?:your|the)\b", caseSensitive: false);
final _toVerify = RegExp(
  r"^\s+to\s+(?:verify|log|sign|authenticate|confirm|complete|continue|reset|access)\b",
  caseSensitive: false,
);
final _toSignIn = RegExp(
  r"^\s+to\s+(?:verify|log\s?in|sign\s?in|authenticate)\b",
  caseSensitive: false,
);
final _codePrefix = RegExp(r"[A-Za-z]{1,3}-$");

final _run = RegExp(r"\d+");
final _letter = RegExp("[A-Za-z_]");
final _digit = RegExp(r"\d");

bool _yours(String body) => _yourCode.allMatches(body).any((m) {
  final String between = m[1]!.trim();
  if (between.isEmpty) return true;
  return between.split(RegExp(r"\s+")).every((w) {
    final String word = w.toLowerCase();
    return _filler.contains(word) ||
        _about.contains(word) ||
        _digits.hasMatch(word) ||
        _named.hasMatch(w);
  });
});

/// The sign-in code [body] carries, or null when it is an ordinary message:
/// 4 to 8 digits, with wording that says it is a code and that ties the
/// number to it. How plain the wording has to be depends on [from]. Where
/// it could be a person's, the answer is null: a code shown as a message
/// costs a glance, a message folded away as a code hides what somebody said.
VerificationCode? verificationCode(String body, CodeSource from) {
  if (from == CodeSource.none) return null;
  if (body.length > 600 || !_digit.hasMatch(body)) return null;
  if (_personal.hasMatch(body) || _thing.hasMatch(body)) return null;
  final named = from == CodeSource.named;
  final bool signIn = _signIn.hasMatch(body);
  if (named && !signIn) return null;
  final bool certain = signIn || _certain.hasMatch(body);
  final bool strong = certain || _likely.hasMatch(body) || _yours(body);
  if (!strong && !_weak.hasMatch(body)) return null;
  final found = <({int tie, String code})>[];
  final List<RegExpMatch> runs = _run.allMatches(body).toList();
  String at(int i) => i < 0 || i >= body.length ? "" : body[i];
  for (var i = 0; i < runs.length; i++) {
    final RegExpMatch run = runs[i];
    String code = run[0]!;
    int end = run.end;
    // "482 913" and "482-913" are one code written in two halves.
    if (i + 1 < runs.length &&
        (code.length == 3 || code.length == 4) &&
        runs[i + 1].start == end + 1 &&
        (at(end) == " " || at(end) == "-") &&
        runs[i + 1][0]!.length == code.length) {
      code += runs[i + 1][0]!;
      end = runs[i + 1].end;
      i++;
    }
    if (code.length < 4 || code.length > 8) continue;
    if (!strong && code.length < 5) continue;
    if (!_standsAlone(body, run.start, end)) continue;
    final String before = body
        .substring(0, run.start)
        .replaceFirst(_codePrefix, "");
    final String after = body.substring(end);
    final tie = !strong
        ? (_entered.hasMatch(before) || _toSignIn.hasMatch(after) ? 1 : 0)
        : _calledCode.hasMatch(before) || _isYour.hasMatch(after)
        ? 3
        : _entered.hasMatch(before) || _toVerify.hasMatch(after)
        ? 2
        : _given.hasMatch(before)
        ? 1
        : 0;
    found.add((tie: tie, code: code));
  }
  if (found.isEmpty) return null;
  // The number the wording is tied to. With none tied, only a message that
  // is surely a code and holds one number has an answer; a guess between
  // two would put the wrong digits on the clipboard.
  ({String code, int tie}) pick = found.first;
  for (final f in found) {
    if (f.tie > pick.tie) pick = f;
  }
  if (pick.tie == 0 && (named || !certain || found.length > 1)) return null;
  return (code: pick.code, service: _service(body));
}

/// Whether the digits from [start] to [end] are a number of their own, not
/// a piece of a phone number, price, date, version or word.
bool _standsAlone(String body, int start, int end) {
  String at(int i) => i < 0 || i >= body.length ? "" : body[i];
  final String before = at(start - 1);
  final String after = at(end);
  if (_letter.hasMatch(after) || after == "%") return false;
  if ((after == "." || after == "," || after == "-" || after == "/") &&
      _digit.hasMatch(at(end + 1))) {
    return false;
  }
  if (after == " " && _digit.hasMatch(at(end + 1))) return false;
  if (before.isEmpty) return true;
  if (r"$£€#@+/".contains(before)) return false;
  if ((before == "." || before == "," || before == " ") &&
      _digit.hasMatch(at(start - 2))) {
    return false;
  }
  if (before == "-") {
    // "G-482913": a short prefix some services put on their codes.
    int i = start - 2;
    while (i >= 0 && _letter.hasMatch(body[i])) {
      i--;
    }
    final int letters = start - 2 - i;
    return letters >= 1 && letters <= 3 && !_digit.hasMatch(at(i));
  }
  return !_letter.hasMatch(before);
}

const _name = r"[A-Z][\w&'+]*(?:[ .-][A-Z0-9][\w&'+]*){0,2}";
final _bracket = RegExp(r"^\s*[\[<【(]\s*([^\]>】)]{2,30}?)\s*[\]>】)]");
final _prefix = RegExp("^\\s*($_name):\\s");
final _yourName = RegExp(
  r"\byour\s+([^.!?\n\d]{2,40}?)\s+(?:code|pin|otp|passcode|password)\b",
  caseSensitive: false,
);
final _leading = RegExp(
  "^\\s*($_name)\\s+(?:verification|security|login|sign-in|access|"
  r"confirmation|authentication)\s+(?:code|pin)\b",
);
final _target = RegExp(
  "\\b(?:for|to|on|from|into|verify|confirm)\\s+(?:your\\s+)?($_name)(?=\\s+account\\b|[.,;!]|\\s*\$)",
);

// Words that describe a code, not who sent it.
const _filler = {
  "a",
  "an",
  "the",
  "this",
  "your",
  "you",
  "use",
  "do",
  "don't",
  "never",
  "new",
  "code",
  "pin",
  "otp",
  "passcode",
  "password",
  "account",
  "login",
  "log",
  "sign",
  "in",
  "sign-in",
  "log-in",
  "verification",
  "verify",
  "security",
  "one-time",
  "single-use",
  "temporary",
  "confirmation",
  "authentication",
  "access",
  "activation",
  "is",
  "it",
  "anyone",
  "us",
  "continue",
  "proceed",
  "complete",
  "stop",
  "help",
};

// More words that describe a code, between "your" and "code".
const _about = {
  "requested",
  "single",
  "time",
  "one",
  "two-factor",
  "2fa",
  "sms",
  "text",
  "mobile",
  "phone",
  "email",
  "unique",
  "secret",
  "reset",
  "recovery",
  "backup",
  "authorization",
  "auth",
  "id",
};

final _sentence = RegExp(r"[.!?]\s");

// The name may be saved as a contact's, so it holds only what a company's
// name is written with: nothing that hides, reorders or borrows the shape
// of other letters.
final _plain = RegExp(r"^[A-Za-z0-9À-ÖØ-öø-ÿ &'’+.-]+$");

String? _clean(String? raw) {
  if (raw == null) return null;
  final List<String> words = raw.trim().split(RegExp(r"\s+")).toList();
  while (words.isNotEmpty && _filler.contains(words.last.toLowerCase())) {
    words.removeLast();
  }
  while (words.isNotEmpty && _filler.contains(words.first.toLowerCase())) {
    words.removeAt(0);
  }
  final String name = words.join(" ");
  if (name.length < 2 || name.length > 30) return null;
  // A name starts like one. "20931 was charged." is a piece of a sentence.
  if (!_named.hasMatch(name) || !_letter.hasMatch(words.first)) return null;
  if (!_plain.hasMatch(name) || _sentence.hasMatch(name)) return null;
  if (words.any((w) => _filler.contains(w.toLowerCase()))) return null;
  return name;
}

/// Who the message says it is from, only where it says so plainly. This is
/// the sender's own word and is only ever offered as a suggestion.
String? _service(String body) =>
    _clean(_bracket.firstMatch(body)?[1]) ??
    _clean(_prefix.firstMatch(body)?[1]) ??
    _clean(_leading.firstMatch(body)?[1]) ??
    _clean(_yourName.firstMatch(body)?[1]) ??
    _clean(_target.firstMatch(body)?[1]);

/// The code a message carries: only a text someone else sent counts.
VerificationCode? codeOf(Event e, CodeSource from) =>
    e.delivery == Delivery.received && e.media == null && e.geo == null
    ? verificationCode(e.body, from)
    : null;

/// Whether [row]'s newest message is a code that arrived before [cutoff]:
/// such a chat is tucked out of Recent into the Codes view.
bool staleCode(ThreadRow row, DateTime cutoff, CodeSource from) =>
    row.latest.time.isBefore(cutoff) && codeOf(row.latest, from) != null;

final _number = RegExp(r"^[+\d\s().-]+$");

/// Whether [name] is only a phone number or short code: a sender nobody
/// has named yet.
bool unlabeledNumber(String name) =>
    _number.hasMatch(name) && _digit.hasMatch(name);
