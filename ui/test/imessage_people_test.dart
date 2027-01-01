import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/alert_people.dart";
import "package:loom_ui_shell/src/features/people/domain/app_profile.dart";

void main() {
  const AppProfile ada = (contactId: "a", name: "Ada", avatar: "mxc://x/ada");
  const AppProfile bo = (contactId: "b", name: "Bo", avatar: null);

  test("iMessage senders get their contact's name and picture", () async {
    final drawn = <String>[];
    final List<AlertPerson> people = await alertPeople(
      const Profiles(
        IMapConst({
          "tel:+15555550100": ada,
          "mailto:Ada@example.test": ada,
          "tel:+15555550101": bo,
          "@ada:example.test": ada,
          "!local:imessage.loom.localhost": bo,
          "!other:example.test": ada,
        }),
      ),
      (_, profile) async {
        drawn.add(profile.contactId);
        return "/faces/${profile.contactId}.png";
      },
    );
    check(people.toSet()).deepEquals({
      (handle: "!local:imessage.loom.localhost", name: "Bo", face: null),
      (handle: "tel:+15555550100", name: "Ada", face: "/faces/a.png"),
      (handle: "mailto:ada@example.test", name: "Ada", face: "/faces/a.png"),
      (handle: "tel:+15555550101", name: "Bo", face: null),
    });
    // Once for the contact, and never for one without a picture.
    check(drawn).deepEquals(["a"]);
  });

  test("the worker is told who its senders are", () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel("dev.petalnet.loom/imessage_alerts");
    final calls = <MethodCall>[];
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          ..setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return null;
          });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await sendIMessagePeople([
      (handle: "tel:+15555550101", name: "Bo", face: null),
    ]);
    check(calls.single.method).equals("alertsPeople");
    check(calls.single.arguments as Object)
        .isA<Map<Object?, Object?>>()
        .deepEquals({
          "people": [
            {"handle": "tel:+15555550101", "name": "Bo"},
          ],
        });
  });
}
