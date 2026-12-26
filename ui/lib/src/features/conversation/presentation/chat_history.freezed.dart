// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'chat_history.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$ChatHistoryState {

/// v3 sync hands the timeline only what arrived live, so history comes
/// from back-pagination: on open, then whenever the top is near.
 bool get paging; bool get atStart;/// How many of this person's messages were unread when the chat opened
/// (the SDK's count of others' messages, less those in threads); the pill
/// shows until it is used or the first unread has been on screen (#28).
 int get unread;/// The first unread is built and below the view, so the pill points down.
 bool get unreadBelow;/// The message being fetched from further back than the chat has loaded,
/// as [ChatHistory.openMessage] was given it.
 String? get seeking;/// Which search hit is shown.
 int get match;/// Hits the contact page's search handed to this chat (#256).
 ChatMatches? get found;/// Height of the controls under the timeline (composer, reply bar,
/// drafts, panels). History scrolls on under them and eases out above
/// them (#155, Beeper), so the list reaches past its own box by this
/// much.
 double get under;/// How far the message bar's top is below the controls' top (a send label
/// or an error row can sit above it). Null where there is no bar.
 double? get barTop;
/// Create a copy of ChatHistoryState
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ChatHistoryStateCopyWith<ChatHistoryState> get copyWith => _$ChatHistoryStateCopyWithImpl<ChatHistoryState>(this as ChatHistoryState, _$identity);



@override
bool operator ==(Object other) {
  final _this = this as ChatHistoryState;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ChatHistoryState&&(identical(other.paging, _this.paging) || other.paging == _this.paging)&&(identical(other.atStart, _this.atStart) || other.atStart == _this.atStart)&&(identical(other.unread, _this.unread) || other.unread == _this.unread)&&(identical(other.unreadBelow, _this.unreadBelow) || other.unreadBelow == _this.unreadBelow)&&(identical(other.seeking, _this.seeking) || other.seeking == _this.seeking)&&(identical(other.match, _this.match) || other.match == _this.match)&&(identical(other.found, _this.found) || other.found == _this.found)&&(identical(other.under, _this.under) || other.under == _this.under)&&(identical(other.barTop, _this.barTop) || other.barTop == _this.barTop));
}


@override
int get hashCode {
  final _this = this as ChatHistoryState;
  return Object.hash(runtimeType,_this.paging,_this.atStart,_this.unread,_this.unreadBelow,_this.seeking,_this.match,_this.found,_this.under,_this.barTop);
}

@override
String toString() {
  final _this = this as ChatHistoryState;
  return 'ChatHistoryState(paging: ${_this.paging}, atStart: ${_this.atStart}, unread: ${_this.unread}, unreadBelow: ${_this.unreadBelow}, seeking: ${_this.seeking}, match: ${_this.match}, found: ${_this.found}, under: ${_this.under}, barTop: ${_this.barTop})';
}


}

/// @nodoc
abstract mixin class $ChatHistoryStateCopyWith<$Res>  {
  factory $ChatHistoryStateCopyWith(ChatHistoryState value, $Res Function(ChatHistoryState) _then) = _$ChatHistoryStateCopyWithImpl;
@useResult
$Res call({
 bool paging, bool atStart, int unread, bool unreadBelow, String? seeking, int match, ChatMatches? found, double under, double? barTop
});




}
/// @nodoc
class _$ChatHistoryStateCopyWithImpl<$Res>
    implements $ChatHistoryStateCopyWith<$Res> {
  _$ChatHistoryStateCopyWithImpl(this._self, this._then);

  final ChatHistoryState _self;
  final $Res Function(ChatHistoryState) _then;

/// Create a copy of ChatHistoryState
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? paging = null,Object? atStart = null,Object? unread = null,Object? unreadBelow = null,Object? seeking = freezed,Object? match = null,Object? found = freezed,Object? under = null,Object? barTop = freezed,}) {
  return _then(ChatHistoryState(
paging: null == paging ? _self.paging : paging // ignore: cast_nullable_to_non_nullable
as bool,atStart: null == atStart ? _self.atStart : atStart // ignore: cast_nullable_to_non_nullable
as bool,unread: null == unread ? _self.unread : unread // ignore: cast_nullable_to_non_nullable
as int,unreadBelow: null == unreadBelow ? _self.unreadBelow : unreadBelow // ignore: cast_nullable_to_non_nullable
as bool,seeking: freezed == seeking ? _self.seeking : seeking // ignore: cast_nullable_to_non_nullable
as String?,match: null == match ? _self.match : match // ignore: cast_nullable_to_non_nullable
as int,found: freezed == found ? _self.found : found // ignore: cast_nullable_to_non_nullable
as ChatMatches?,under: null == under ? _self.under : under // ignore: cast_nullable_to_non_nullable
as double,barTop: freezed == barTop ? _self.barTop : barTop // ignore: cast_nullable_to_non_nullable
as double?,
  ));
}

}


/// Adds pattern-matching-related methods to [ChatHistoryState].
extension ChatHistoryStatePatterns on ChatHistoryState {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _ChatHistoryState value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _ChatHistoryState() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _ChatHistoryState value)  $default,){
final _that = this;
switch (_that) {
case _ChatHistoryState():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _ChatHistoryState value)?  $default,){
final _that = this;
switch (_that) {
case _ChatHistoryState() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( bool paging,  bool atStart,  int unread,  bool unreadBelow,  String? seeking,  int match,  ChatMatches? found,  double under,  double? barTop)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _ChatHistoryState() when $default != null:
return $default(_that.paging,_that.atStart,_that.unread,_that.unreadBelow,_that.seeking,_that.match,_that.found,_that.under,_that.barTop);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( bool paging,  bool atStart,  int unread,  bool unreadBelow,  String? seeking,  int match,  ChatMatches? found,  double under,  double? barTop)  $default,) {final _that = this;
switch (_that) {
case _ChatHistoryState():
return $default(_that.paging,_that.atStart,_that.unread,_that.unreadBelow,_that.seeking,_that.match,_that.found,_that.under,_that.barTop);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( bool paging,  bool atStart,  int unread,  bool unreadBelow,  String? seeking,  int match,  ChatMatches? found,  double under,  double? barTop)?  $default,) {final _that = this;
switch (_that) {
case _ChatHistoryState() when $default != null:
return $default(_that.paging,_that.atStart,_that.unread,_that.unreadBelow,_that.seeking,_that.match,_that.found,_that.under,_that.barTop);case _:
  return null;

}
}

}

/// @nodoc


class _ChatHistoryState extends ChatHistoryState {
  const _ChatHistoryState({this.paging = false, this.atStart = false, this.unread = 0, this.unreadBelow = false, this.seeking, this.match = 0, this.found, this.under = 0, this.barTop}): super._();
  

/// v3 sync hands the timeline only what arrived live, so history comes
/// from back-pagination: on open, then whenever the top is near.
@override@JsonKey() final  bool paging;
@override@JsonKey() final  bool atStart;
/// How many of this person's messages were unread when the chat opened
/// (the SDK's count of others' messages, less those in threads); the pill
/// shows until it is used or the first unread has been on screen (#28).
@override@JsonKey() final  int unread;
/// The first unread is built and below the view, so the pill points down.
@override@JsonKey() final  bool unreadBelow;
/// The message being fetched from further back than the chat has loaded,
/// as [ChatHistory.openMessage] was given it.
@override final  String? seeking;
/// Which search hit is shown.
@override@JsonKey() final  int match;
/// Hits the contact page's search handed to this chat (#256).
@override final  ChatMatches? found;
/// Height of the controls under the timeline (composer, reply bar,
/// drafts, panels). History scrolls on under them and eases out above
/// them (#155, Beeper), so the list reaches past its own box by this
/// much.
@override@JsonKey() final  double under;
/// How far the message bar's top is below the controls' top (a send label
/// or an error row can sit above it). Null where there is no bar.
@override final  double? barTop;

/// Create a copy of ChatHistoryState
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$ChatHistoryStateCopyWith<_ChatHistoryState> get copyWith => __$ChatHistoryStateCopyWithImpl<_ChatHistoryState>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _ChatHistoryState&&(identical(other.paging, paging) || other.paging == paging)&&(identical(other.atStart, atStart) || other.atStart == atStart)&&(identical(other.unread, unread) || other.unread == unread)&&(identical(other.unreadBelow, unreadBelow) || other.unreadBelow == unreadBelow)&&(identical(other.seeking, seeking) || other.seeking == seeking)&&(identical(other.match, match) || other.match == match)&&(identical(other.found, found) || other.found == found)&&(identical(other.under, under) || other.under == under)&&(identical(other.barTop, barTop) || other.barTop == barTop));
}


@override
int get hashCode {
    return Object.hash(runtimeType,paging,atStart,unread,unreadBelow,seeking,match,found,under,barTop);
}

@override
String toString() {
    return 'ChatHistoryState(paging: $paging, atStart: $atStart, unread: $unread, unreadBelow: $unreadBelow, seeking: $seeking, match: $match, found: $found, under: $under, barTop: $barTop)';
}


}

/// @nodoc
abstract mixin class _$ChatHistoryStateCopyWith<$Res> implements $ChatHistoryStateCopyWith<$Res> {
  factory _$ChatHistoryStateCopyWith(_ChatHistoryState value, $Res Function(_ChatHistoryState) _then) = __$ChatHistoryStateCopyWithImpl;
@override @useResult
$Res call({
 bool paging, bool atStart, int unread, bool unreadBelow, String? seeking, int match, ChatMatches? found, double under, double? barTop
});




}
/// @nodoc
class __$ChatHistoryStateCopyWithImpl<$Res>
    implements _$ChatHistoryStateCopyWith<$Res> {
  __$ChatHistoryStateCopyWithImpl(this._self, this._then);

  final _ChatHistoryState _self;
  final $Res Function(_ChatHistoryState) _then;

/// Create a copy of ChatHistoryState
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? paging = null,Object? atStart = null,Object? unread = null,Object? unreadBelow = null,Object? seeking = freezed,Object? match = null,Object? found = freezed,Object? under = null,Object? barTop = freezed,}) {
  return _then(_ChatHistoryState(
paging: null == paging ? _self.paging : paging // ignore: cast_nullable_to_non_nullable
as bool,atStart: null == atStart ? _self.atStart : atStart // ignore: cast_nullable_to_non_nullable
as bool,unread: null == unread ? _self.unread : unread // ignore: cast_nullable_to_non_nullable
as int,unreadBelow: null == unreadBelow ? _self.unreadBelow : unreadBelow // ignore: cast_nullable_to_non_nullable
as bool,seeking: freezed == seeking ? _self.seeking : seeking // ignore: cast_nullable_to_non_nullable
as String?,match: null == match ? _self.match : match // ignore: cast_nullable_to_non_nullable
as int,found: freezed == found ? _self.found : found // ignore: cast_nullable_to_non_nullable
as ChatMatches?,under: null == under ? _self.under : under // ignore: cast_nullable_to_non_nullable
as double,barTop: freezed == barTop ? _self.barTop : barTop // ignore: cast_nullable_to_non_nullable
as double?,
  ));
}


}

// dart format on
