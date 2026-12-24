import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/people/domain/people_book.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";

/// The people a synced account's address book makes of [rooms].
PeopleBook peopleOf(List<RoomSummary> rooms) {
  final book = AddressBook(MockLoom(), null, noLinks)
    ..ready = true
    ..update(rooms);
  addTearDown(book.dispose);
  return PeopleBook(book.cards, book.pinIds.toSet());
}

/// Their inbox, for the account [me].
List<ThreadRow> inboxOf(
  String me,
  List<RoomSummary> rooms, {
  Set<String> readRooms = const {},
}) => peopleOf(rooms).inbox(me, rooms, readRooms: readRooms);
