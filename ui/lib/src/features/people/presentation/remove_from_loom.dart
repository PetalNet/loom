import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/confirm_dialog.dart";
import "../../session/domain/session.dart";
import "../application/address_book.dart";

/// Takes [p], saved as [id], out of Loom's contacts after asking. False when
/// the answer was no.
Future<bool> removeFromLoom(
  BuildContext context,
  AddressBook book,
  Contact p,
  String id,
) async {
  final bool sure = await context.confirm(
    title: "Remove from Loom?",
    action: "Remove",
    icon: Symbols.person_remove_rounded,
    note:
        "Removes ${p.name} from your Loom Contacts without deleting your phone contacts or chats.",
  );
  if (!sure || !context.mounted) return false;
  book.store
    ..pin(id, false)
    ..put("saved/$id", false);
  await book.commit();
  return true;
}
