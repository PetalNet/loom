import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/conversation/domain/verification_code.dart";

// #443: which messages are sign-in codes. Every service, number and code
// here is made up.
void main() {
  String? code(String body, [CodeSource from = CodeSource.number]) =>
      verificationCode(body, from)?.code;
  String? service(String body) =>
      verificationCode(body, CodeSource.number)?.service;

  test("finds the code in the usual wordings", () {
    check(code("Your Fernhill verification code is 482913.")).equals("482913");
    check(code("482913 is your Fernhill code")).equals("482913");
    check(code("Fernhill: your one-time passcode is 7741")).equals("7741");
    check(code("Use 60421337 to verify your Tidepool account"))
        .equals("60421337");
    check(code("G-482913 is your Tidepool verification code."))
        .equals("482913");
    check(code("Your security code: 482 913")).equals("482913");
    check(code("Your login code is 482-913. Don't share it.")).equals("482913");
    check(code("OTP 55120 valid for 10 minutes")).equals("55120");
    check(code("[Fernhill] Verification code:482913")).equals("482913");
  });

  test("takes the number the message calls its code", () {
    check(
      code(
        "Your Fernhill code is 482913. It expires in 10 minutes. "
        "Questions? Call 555 0142.",
      ),
    ).equals("482913");
    check(code("Order #77120: your confirmation code is 9031")).equals("9031");
  });

  test("leaves ordinary messages alone", () {
    check(code("The door code is 4521, let yourself in")).isNull();
    check(code("Can you verify the 2024 figures?")).isNull();
    check(code("See you at 1030")).isNull();
    check(code("Your code review is at 3")).isNull();
    check(code(r"Your total is $1234.50, verification pending")).isNull();
    check(code("Verification code sent to +15550142")).isNull();
    check(code("Your one-time passcode is 123456789012")).isNull();
    check(code("Your verification code is on its way")).isNull();
  });

  test("takes the number tied to the wording, not the first one after it", () {
    check(code("Your one-time code for card ending 4821 is 773201"))
        .equals("773201");
    check(code("Your account 20931 was charged. Your code is 5512"))
        .equals("5512");
    check(code("Ref: 20931. Your Fernhill verification code is 482913"))
        .equals("482913");
    check(code("Fernhill: 482913. Never share this code.")).equals("482913");
    // Two numbers and nothing to say which: no guess.
    check(code("Verification code sent. Ticket 20931, queue 5512")).isNull();
  });

  test("leaves what people write to each other alone", () {
    // A code for a thing, not an account.
    check(code("Here's your door code: 4821")).isNull();
    check(code("Your locker pin is 4821, see you at the gym")).isNull();
    check(code("The gate access code is 4821")).isNull();
    check(code("the wifi passcode is 48215555")).isNull();
    check(code("Your zip code is 65401, right?")).isNull();
    // Somebody speaking for themselves.
    check(code("Can you log in and check order 5551234 for me?")).isNull();
    check(code("I couldn't sign in, call me on 5550142")).isNull();
    check(code("Did you get your code? I got 2 pins and 1500 points")).isNull();
    check(code("I just got this: your Fernhill verification code is 482913"))
        .isNull();
    // The wording is there, with a number that has nothing to do with it.
    check(code("Please verify the invoice total of 12500 before Friday"))
        .isNull();
    check(code("Did you get your code? It says 1500 points")).isNull();
    check(code("Sign in and look at ticket 5551234")).isNull();
    check(code("Your code review is at 1430")).isNull();
  });

  test("a code for a place is the place's, however it is put", () {
    check(code("Your code for the house is 4821")).isNull();
    check(code("The code to the gym locker: 4821")).isNull();
  });

  test("a chat with a name needs wording about signing in", () {
    String? named(String body) => code(body, CodeSource.named);
    // From somebody with a name these are a friend talking.
    for (final body in [
      "Your code is 4821",
      "Your pin is 4821, don't share it",
      "Your Lakeside code is 4821",
      "The access code is 4821",
      "Your confirmation code is 90314 for Saturday",
      "Use 48215 to log in",
      "Did the verification code come? Bring 1500 with you",
    ]) {
      check(because: body, named(body)).isNull();
    }
    // A sender saved under its own name still sends codes.
    check(named("Your Fernhill verification code is 482913.")).equals("482913");
    check(named("731405 is your Tidepool sign-in code.")).equals("731405");
    check(named("Your one-time passcode is 7741")).equals("7741");
  });

  test("a group, a channel and an invite never hold a code", () {
    const body = "Your Fernhill verification code is 482913.";
    check(code(body, CodeSource.none)).isNull();
    check(CodeSource.of(direct: false, name: "+1 555 0142"))
        .equals(CodeSource.none);
    check(CodeSource.of(direct: true, name: "+1 555 0142"))
        .equals(CodeSource.number);
    check(CodeSource.of(direct: true, name: "Mira")).equals(CodeSource.named);
  });

  test("a sender's name holds nothing that hides or borrows letters", () {
    check(service("[Fern\u202Ehill] Your code is 482913")).isNull();
    check(service("[Fernh\u0456ll] Your code is 482913")).isNull();
    check(service("[Fern\u200Bhill] Your code is 482913")).isNull();
    check(service("[Fernhill] Your code is 482913")).equals("Fernhill");
  });

  test("a name is a name, never a piece of a sentence", () {
    check(service("Your account 20931 was charged. Your code is 5512"))
        .isNull();
    check(service("Your requested code is 482913")).isNull();
    check(service("Your code is 482913. Reply to STOP.")).isNull();
  });

  test("names the service only where the message does", () {
    check(service("Your Fernhill verification code is 482913."))
        .equals("Fernhill");
    check(service("482913 is your Fernhill Bank code")).equals("Fernhill Bank");
    check(service("[Tidepool] Verification code: 482913")).equals("Tidepool");
    check(service("Tidepool: 482913 is your one-time passcode"))
        .equals("Tidepool");
    check(service("Fernhill verification code: 482913")).equals("Fernhill");
    check(service("Use 60421337 to verify your Tidepool account"))
        .equals("Tidepool");
    check(service("Your verification code is 482913")).isNull();
    check(service("482913 is your one-time passcode. Don't share it."))
        .isNull();
  });

  test("a sender with no name is a bare number", () {
    check(unlabeledNumber("+1 (555) 014-2")).isTrue();
    check(unlabeledNumber("55501")).isTrue();
    check(unlabeledNumber("Fernhill")).isFalse();
    check(unlabeledNumber("---")).isFalse();
  });
}
