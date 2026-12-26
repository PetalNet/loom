import "dart:async";

import "package:hooks_riverpod/hooks_riverpod.dart"
    show ProviderListenableSelect;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../people/application/address_book.dart" show chatsLeftKey;
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";

part "channels_notice.g.dart";

/// Whether Chats says that chats went to Channels by themselves (#42). It is
/// said once on each device: until it is dismissed, or Loom is next started.
/// The address book finds the first time under [chatsLeftKey].
@riverpod
class ChannelsNotice extends _$ChannelsNotice {
  @override
  bool build(LoomSession session) {
    ref.retainSession(session);
    final bool due = ref.watch(
      controlProvider(session)
          .select((p) => p.local(chatsLeftKey, null) == "due"),
    );
    return due || (stateOrNull ?? false);
  }

  /// It has been on the screen: this is the one time.
  void shown() =>
      unawaited(ref.read(controlProvider(session)).set(chatsLeftKey, "said"));

  void dismiss() {
    shown();
    state = false;
  }
}
