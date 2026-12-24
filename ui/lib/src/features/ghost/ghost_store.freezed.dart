// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'ghost_store.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$GhostState implements DiagnosticableTreeMixin {

/// Null when off, [ghostForever] for "until turned off", else epoch ms.
 int? get globalUntil;/// Contact ID, or room ID for a group or unlinked chat, to its end time.
 Map<String, int> get chats;/// Room ID to its chat target for the ghosted chats, so code with no
/// address book (a background isolate) still covers every linked route.
 Map<String, String> get rooms;
/// Create a copy of GhostState
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$GhostStateCopyWith<GhostState> get copyWith => _$GhostStateCopyWithImpl<GhostState>(this as GhostState, _$identity);


@override
void debugFillProperties(DiagnosticPropertiesBuilder properties) {
  final _this = this as GhostState;
  properties
    ..add(DiagnosticsProperty('type', 'GhostState'))
    ..add(DiagnosticsProperty('globalUntil', _this.globalUntil))..add(DiagnosticsProperty('chats', _this.chats))..add(DiagnosticsProperty('rooms', _this.rooms));
}

@override
bool operator ==(Object other) {
  final _this = this as GhostState;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is GhostState&&(identical(other.globalUntil, _this.globalUntil) || other.globalUntil == _this.globalUntil)&&const DeepCollectionEquality().equals(other.chats, _this.chats)&&const DeepCollectionEquality().equals(other.rooms, _this.rooms));
}


@override
int get hashCode {
  final _this = this as GhostState;
  return Object.hash(runtimeType,_this.globalUntil,const DeepCollectionEquality().hash(_this.chats),const DeepCollectionEquality().hash(_this.rooms));
}

@override
String toString({ DiagnosticLevel minLevel = DiagnosticLevel.info }) {
  final _this = this as GhostState;
  return 'GhostState(globalUntil: ${_this.globalUntil}, chats: ${_this.chats}, rooms: ${_this.rooms})';
}


}

/// @nodoc
abstract mixin class $GhostStateCopyWith<$Res>  {
  factory $GhostStateCopyWith(GhostState value, $Res Function(GhostState) _then) = _$GhostStateCopyWithImpl;
@useResult
$Res call({
 int? globalUntil, Map<String, int> chats, Map<String, String> rooms
});




}
/// @nodoc
class _$GhostStateCopyWithImpl<$Res>
    implements $GhostStateCopyWith<$Res> {
  _$GhostStateCopyWithImpl(this._self, this._then);

  final GhostState _self;
  final $Res Function(GhostState) _then;

/// Create a copy of GhostState
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? globalUntil = freezed,Object? chats = null,Object? rooms = null,}) {
  return _then(GhostState(
globalUntil: freezed == globalUntil ? _self.globalUntil : globalUntil // ignore: cast_nullable_to_non_nullable
as int?,chats: null == chats ? _self.chats : chats // ignore: cast_nullable_to_non_nullable
as Map<String, int>,rooms: null == rooms ? _self.rooms : rooms // ignore: cast_nullable_to_non_nullable
as Map<String, String>,
  ));
}

}


/// Adds pattern-matching-related methods to [GhostState].
extension GhostStatePatterns on GhostState {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _GhostState value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _GhostState() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _GhostState value)  $default,){
final _that = this;
switch (_that) {
case _GhostState():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _GhostState value)?  $default,){
final _that = this;
switch (_that) {
case _GhostState() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( int? globalUntil,  Map<String, int> chats,  Map<String, String> rooms)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _GhostState() when $default != null:
return $default(_that.globalUntil,_that.chats,_that.rooms);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( int? globalUntil,  Map<String, int> chats,  Map<String, String> rooms)  $default,) {final _that = this;
switch (_that) {
case _GhostState():
return $default(_that.globalUntil,_that.chats,_that.rooms);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( int? globalUntil,  Map<String, int> chats,  Map<String, String> rooms)?  $default,) {final _that = this;
switch (_that) {
case _GhostState() when $default != null:
return $default(_that.globalUntil,_that.chats,_that.rooms);case _:
  return null;

}
}

}

/// @nodoc


class _GhostState extends GhostState with DiagnosticableTreeMixin {
  const _GhostState({this.globalUntil, this.chats = const <String, int>{}, this.rooms = const <String, String>{}}): super._();
  

/// Null when off, [ghostForever] for "until turned off", else epoch ms.
@override final  int? globalUntil;
/// Contact ID, or room ID for a group or unlinked chat, to its end time.
@override@JsonKey() final  Map<String, int> chats;
/// Room ID to its chat target for the ghosted chats, so code with no
/// address book (a background isolate) still covers every linked route.
@override@JsonKey() final  Map<String, String> rooms;

/// Create a copy of GhostState
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$GhostStateCopyWith<_GhostState> get copyWith => __$GhostStateCopyWithImpl<_GhostState>(this, _$identity);


@override
void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    properties
    ..add(DiagnosticsProperty('type', 'GhostState'))
    ..add(DiagnosticsProperty('globalUntil', globalUntil))..add(DiagnosticsProperty('chats', chats))..add(DiagnosticsProperty('rooms', rooms));
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _GhostState&&(identical(other.globalUntil, globalUntil) || other.globalUntil == globalUntil)&&const DeepCollectionEquality().equals(other.chats, chats)&&const DeepCollectionEquality().equals(other.rooms, rooms));
}


@override
int get hashCode {
    return Object.hash(runtimeType,globalUntil,const DeepCollectionEquality().hash(chats),const DeepCollectionEquality().hash(rooms));
}

@override
String toString({ DiagnosticLevel minLevel = DiagnosticLevel.info }) {
    return 'GhostState(globalUntil: $globalUntil, chats: $chats, rooms: $rooms)';
}


}

/// @nodoc
abstract mixin class _$GhostStateCopyWith<$Res> implements $GhostStateCopyWith<$Res> {
  factory _$GhostStateCopyWith(_GhostState value, $Res Function(_GhostState) _then) = __$GhostStateCopyWithImpl;
@override @useResult
$Res call({
 int? globalUntil, Map<String, int> chats, Map<String, String> rooms
});




}
/// @nodoc
class __$GhostStateCopyWithImpl<$Res>
    implements _$GhostStateCopyWith<$Res> {
  __$GhostStateCopyWithImpl(this._self, this._then);

  final _GhostState _self;
  final $Res Function(_GhostState) _then;

/// Create a copy of GhostState
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? globalUntil = freezed,Object? chats = null,Object? rooms = null,}) {
  return _then(_GhostState(
globalUntil: freezed == globalUntil ? _self.globalUntil : globalUntil // ignore: cast_nullable_to_non_nullable
as int?,chats: null == chats ? _self.chats : chats // ignore: cast_nullable_to_non_nullable
as Map<String, int>,rooms: null == rooms ? _self.rooms : rooms // ignore: cast_nullable_to_non_nullable
as Map<String, String>,
  ));
}


}

// dart format on
