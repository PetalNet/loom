import "package:flutter/services.dart";

import "../../people/domain/app_profile.dart";
import "../../people/domain/people_book.dart" show mergeKey;
import "contacts.dart" show isLocalRoom;

const _alerts = MethodChannel("dev.petalnet.loom/imessage_alerts");

typedef AlertPerson = ({String handle, String name, String? face});

/// The contacts an iMessage can come from: those with a phone number or
/// email. [face] draws a contact's picture to a file; it is asked once per
/// contact, a few at a time, and only for those who have one.
Future<List<AlertPerson>> alertPeople(
  Profiles profiles,
  Future<String?> Function(String handle, AppProfile profile) face,
) async {
  final byHandle = <String, AppProfile>{
    for (final MapEntry(:key, :value) in profiles.byUser.entries)
      ?(isLocalRoom(key) ? key : mergeKey(key)): value,
  };
  final pictured = <String, (String, AppProfile)>{
    for (final MapEntry(:key, :value) in byHandle.entries)
      if (value.avatar != null) value.contactId: (key, value),
  };
  final faces = <String, String?>{};
  final List<MapEntry<String, (String, AppProfile)>> left = pictured.entries
      .toList();
  while (left.isNotEmpty) {
    final List<MapEntry<String, (String, AppProfile)>> some = left
        .take(4)
        .toList();
    left.removeRange(0, some.length);
    await Future.wait([
      for (final MapEntry(:key, value: (handle, profile)) in some)
        face(handle, profile).then((path) => faces[key] = path),
    ]);
  }
  return [
    for (final MapEntry(:key, :value) in byHandle.entries)
      (handle: key, name: value.name, face: faces[value.contactId]),
  ];
}

/// Tells the iMessage worker who its senders are. It posts notifications from
/// a process of its own, which cannot read the address book.
Future<void> sendIMessagePeople(List<AlertPerson> people) =>
    _alerts.invokeMethod<void>("alertsPeople", {
      "people": [
        for (final p in people)
          {"handle": p.handle, "name": p.name, "face": ?p.face},
      ],
    });
