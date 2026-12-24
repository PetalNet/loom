// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'members.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// A room's members as the room names them, which is what a mention sends.
/// Anything on screen uses [shownMembersProvider]. A failed fetch is no one,
/// as before: names fall back to what messages say.

@ProviderFor(roomMembers)
final roomMembersProvider = RoomMembersFamily._();

/// A room's members as the room names them, which is what a mention sends.
/// Anything on screen uses [shownMembersProvider]. A failed fetch is no one,
/// as before: names fall back to what messages say.

final class RoomMembersProvider
    extends
        $FunctionalProvider<
          AsyncValue<IList<Typer>>,
          IList<Typer>,
          FutureOr<IList<Typer>>
        >
    with $FutureModifier<IList<Typer>>, $FutureProvider<IList<Typer>> {
  /// A room's members as the room names them, which is what a mention sends.
  /// Anything on screen uses [shownMembersProvider]. A failed fetch is no one,
  /// as before: names fall back to what messages say.
  RoomMembersProvider._({
    required RoomMembersFamily super.from,
    required (LoomSession, String) super.argument,
  }) : super(
         retry: null,
         name: r'roomMembersProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$roomMembersHash();

  @override
  String toString() {
    return r'roomMembersProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $FutureProviderElement<IList<Typer>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<IList<Typer>> create(Ref ref) {
    final argument = this.argument as (LoomSession, String);
    return roomMembers(ref, argument.$1, argument.$2);
  }

  @override
  bool operator ==(Object other) {
    return other is RoomMembersProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$roomMembersHash() => r'7273c739932bbf3aa58341102cbf88b1c05c1a7a';

/// A room's members as the room names them, which is what a mention sends.
/// Anything on screen uses [shownMembersProvider]. A failed fetch is no one,
/// as before: names fall back to what messages say.

final class RoomMembersFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<IList<Typer>>,
          (LoomSession, String)
        > {
  RoomMembersFamily._()
    : super(
        retry: null,
        name: r'roomMembersProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// A room's members as the room names them, which is what a mention sends.
  /// Anything on screen uses [shownMembersProvider]. A failed fetch is no one,
  /// as before: names fall back to what messages say.

  RoomMembersProvider call(LoomSession session, String roomId) =>
      RoomMembersProvider._(argument: (session, roomId), from: this);

  @override
  String toString() => r'roomMembersProvider';
}

/// Everyone in a room, whom its mentions can name. A failed fetch is no one.

@ProviderFor(roomPeople)
final roomPeopleProvider = RoomPeopleFamily._();

/// Everyone in a room, whom its mentions can name. A failed fetch is no one.

final class RoomPeopleProvider
    extends
        $FunctionalProvider<
          AsyncValue<IList<Typer>>,
          IList<Typer>,
          FutureOr<IList<Typer>>
        >
    with $FutureModifier<IList<Typer>>, $FutureProvider<IList<Typer>> {
  /// Everyone in a room, whom its mentions can name. A failed fetch is no one.
  RoomPeopleProvider._({
    required RoomPeopleFamily super.from,
    required (LoomSession, String) super.argument,
  }) : super(
         retry: null,
         name: r'roomPeopleProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$roomPeopleHash();

  @override
  String toString() {
    return r'roomPeopleProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $FutureProviderElement<IList<Typer>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<IList<Typer>> create(Ref ref) {
    final argument = this.argument as (LoomSession, String);
    return roomPeople(ref, argument.$1, argument.$2);
  }

  @override
  bool operator ==(Object other) {
    return other is RoomPeopleProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$roomPeopleHash() => r'3dd579fb8a96d0684db4b1aa319e8d7bc5f67910';

/// Everyone in a room, whom its mentions can name. A failed fetch is no one.

final class RoomPeopleFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<IList<Typer>>,
          (LoomSession, String)
        > {
  RoomPeopleFamily._()
    : super(
        retry: null,
        name: r'roomPeopleProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Everyone in a room, whom its mentions can name. A failed fetch is no one.

  RoomPeopleProvider call(LoomSession session, String roomId) =>
      RoomPeopleProvider._(argument: (session, roomId), from: this);

  @override
  String toString() => r'roomPeopleProvider';
}
