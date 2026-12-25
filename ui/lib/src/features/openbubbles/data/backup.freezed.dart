// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'backup.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$Backup implements DiagnosticableTreeMixin {

 List<BackupChat> get chats; int get skipped;
/// Create a copy of Backup
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$BackupCopyWith<Backup> get copyWith => _$BackupCopyWithImpl<Backup>(this as Backup, _$identity);


@override
void debugFillProperties(DiagnosticPropertiesBuilder properties) {
  final _this = this as Backup;
  properties
    ..add(DiagnosticsProperty('type', 'Backup'))
    ..add(DiagnosticsProperty('chats', _this.chats))..add(DiagnosticsProperty('skipped', _this.skipped));
}

@override
bool operator ==(Object other) {
  final _this = this as Backup;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is Backup&&const DeepCollectionEquality().equals(other.chats, _this.chats)&&(identical(other.skipped, _this.skipped) || other.skipped == _this.skipped));
}


@override
int get hashCode {
  final _this = this as Backup;
  return Object.hash(runtimeType,const DeepCollectionEquality().hash(_this.chats),_this.skipped);
}

@override
String toString({ DiagnosticLevel minLevel = DiagnosticLevel.info }) {
  final _this = this as Backup;
  return 'Backup(chats: ${_this.chats}, skipped: ${_this.skipped})';
}


}

/// @nodoc
abstract mixin class $BackupCopyWith<$Res>  {
  factory $BackupCopyWith(Backup value, $Res Function(Backup) _then) = _$BackupCopyWithImpl;
@useResult
$Res call({
 List<BackupChat> chats, int skipped
});




}
/// @nodoc
class _$BackupCopyWithImpl<$Res>
    implements $BackupCopyWith<$Res> {
  _$BackupCopyWithImpl(this._self, this._then);

  final Backup _self;
  final $Res Function(Backup) _then;

/// Create a copy of Backup
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? chats = null,Object? skipped = null,}) {
  return _then(Backup(
chats: null == chats ? _self.chats : chats // ignore: cast_nullable_to_non_nullable
as List<BackupChat>,skipped: null == skipped ? _self.skipped : skipped // ignore: cast_nullable_to_non_nullable
as int,
  ));
}

}


/// Adds pattern-matching-related methods to [Backup].
extension BackupPatterns on Backup {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _Backup value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _Backup() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _Backup value)  $default,){
final _that = this;
switch (_that) {
case _Backup():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _Backup value)?  $default,){
final _that = this;
switch (_that) {
case _Backup() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( List<BackupChat> chats,  int skipped)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _Backup() when $default != null:
return $default(_that.chats,_that.skipped);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( List<BackupChat> chats,  int skipped)  $default,) {final _that = this;
switch (_that) {
case _Backup():
return $default(_that.chats,_that.skipped);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( List<BackupChat> chats,  int skipped)?  $default,) {final _that = this;
switch (_that) {
case _Backup() when $default != null:
return $default(_that.chats,_that.skipped);case _:
  return null;

}
}

}

/// @nodoc


class _Backup with DiagnosticableTreeMixin implements Backup {
  const _Backup({required this.chats, required this.skipped});
  

@override final  List<BackupChat> chats;
@override final  int skipped;

/// Create a copy of Backup
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$BackupCopyWith<_Backup> get copyWith => __$BackupCopyWithImpl<_Backup>(this, _$identity);


@override
void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    properties
    ..add(DiagnosticsProperty('type', 'Backup'))
    ..add(DiagnosticsProperty('chats', chats))..add(DiagnosticsProperty('skipped', skipped));
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _Backup&&const DeepCollectionEquality().equals(other.chats, chats)&&(identical(other.skipped, skipped) || other.skipped == skipped));
}


@override
int get hashCode {
    return Object.hash(runtimeType,const DeepCollectionEquality().hash(chats),skipped);
}

@override
String toString({ DiagnosticLevel minLevel = DiagnosticLevel.info }) {
    return 'Backup(chats: $chats, skipped: $skipped)';
}


}

/// @nodoc
abstract mixin class _$BackupCopyWith<$Res> implements $BackupCopyWith<$Res> {
  factory _$BackupCopyWith(_Backup value, $Res Function(_Backup) _then) = __$BackupCopyWithImpl;
@override @useResult
$Res call({
 List<BackupChat> chats, int skipped
});




}
/// @nodoc
class __$BackupCopyWithImpl<$Res>
    implements _$BackupCopyWith<$Res> {
  __$BackupCopyWithImpl(this._self, this._then);

  final _Backup _self;
  final $Res Function(_Backup) _then;

/// Create a copy of Backup
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? chats = null,Object? skipped = null,}) {
  return _then(_Backup(
chats: null == chats ? _self.chats : chats // ignore: cast_nullable_to_non_nullable
as List<BackupChat>,skipped: null == skipped ? _self.skipped : skipped // ignore: cast_nullable_to_non_nullable
as int,
  ));
}


}

/// @nodoc
mixin _$BackupChat implements DiagnosticableTreeMixin {

 String get id; String get title; List<BackupMessage> get messages;
/// Create a copy of BackupChat
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$BackupChatCopyWith<BackupChat> get copyWith => _$BackupChatCopyWithImpl<BackupChat>(this as BackupChat, _$identity);


@override
void debugFillProperties(DiagnosticPropertiesBuilder properties) {
  final _this = this as BackupChat;
  properties
    ..add(DiagnosticsProperty('type', 'BackupChat'))
    ..add(DiagnosticsProperty('id', _this.id))..add(DiagnosticsProperty('title', _this.title))..add(DiagnosticsProperty('messages', _this.messages));
}

@override
bool operator ==(Object other) {
  final _this = this as BackupChat;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is BackupChat&&(identical(other.id, _this.id) || other.id == _this.id)&&(identical(other.title, _this.title) || other.title == _this.title)&&const DeepCollectionEquality().equals(other.messages, _this.messages));
}


@override
int get hashCode {
  final _this = this as BackupChat;
  return Object.hash(runtimeType,_this.id,_this.title,const DeepCollectionEquality().hash(_this.messages));
}

@override
String toString({ DiagnosticLevel minLevel = DiagnosticLevel.info }) {
  final _this = this as BackupChat;
  return 'BackupChat(id: ${_this.id}, title: ${_this.title}, messages: ${_this.messages})';
}


}

/// @nodoc
abstract mixin class $BackupChatCopyWith<$Res>  {
  factory $BackupChatCopyWith(BackupChat value, $Res Function(BackupChat) _then) = _$BackupChatCopyWithImpl;
@useResult
$Res call({
 String id, String title, List<BackupMessage> messages
});




}
/// @nodoc
class _$BackupChatCopyWithImpl<$Res>
    implements $BackupChatCopyWith<$Res> {
  _$BackupChatCopyWithImpl(this._self, this._then);

  final BackupChat _self;
  final $Res Function(BackupChat) _then;

/// Create a copy of BackupChat
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = null,Object? title = null,Object? messages = null,}) {
  return _then(BackupChat(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,title: null == title ? _self.title : title // ignore: cast_nullable_to_non_nullable
as String,messages: null == messages ? _self.messages : messages // ignore: cast_nullable_to_non_nullable
as List<BackupMessage>,
  ));
}

}


/// Adds pattern-matching-related methods to [BackupChat].
extension BackupChatPatterns on BackupChat {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _BackupChat value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _BackupChat() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _BackupChat value)  $default,){
final _that = this;
switch (_that) {
case _BackupChat():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _BackupChat value)?  $default,){
final _that = this;
switch (_that) {
case _BackupChat() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String id,  String title,  List<BackupMessage> messages)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _BackupChat() when $default != null:
return $default(_that.id,_that.title,_that.messages);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String id,  String title,  List<BackupMessage> messages)  $default,) {final _that = this;
switch (_that) {
case _BackupChat():
return $default(_that.id,_that.title,_that.messages);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String id,  String title,  List<BackupMessage> messages)?  $default,) {final _that = this;
switch (_that) {
case _BackupChat() when $default != null:
return $default(_that.id,_that.title,_that.messages);case _:
  return null;

}
}

}

/// @nodoc


class _BackupChat with DiagnosticableTreeMixin implements BackupChat {
  const _BackupChat({required this.id, required this.title, required this.messages});
  

@override final  String id;
@override final  String title;
@override final  List<BackupMessage> messages;

/// Create a copy of BackupChat
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$BackupChatCopyWith<_BackupChat> get copyWith => __$BackupChatCopyWithImpl<_BackupChat>(this, _$identity);


@override
void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    properties
    ..add(DiagnosticsProperty('type', 'BackupChat'))
    ..add(DiagnosticsProperty('id', id))..add(DiagnosticsProperty('title', title))..add(DiagnosticsProperty('messages', messages));
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _BackupChat&&(identical(other.id, id) || other.id == id)&&(identical(other.title, title) || other.title == title)&&const DeepCollectionEquality().equals(other.messages, messages));
}


@override
int get hashCode {
    return Object.hash(runtimeType,id,title,const DeepCollectionEquality().hash(messages));
}

@override
String toString({ DiagnosticLevel minLevel = DiagnosticLevel.info }) {
    return 'BackupChat(id: $id, title: $title, messages: $messages)';
}


}

/// @nodoc
abstract mixin class _$BackupChatCopyWith<$Res> implements $BackupChatCopyWith<$Res> {
  factory _$BackupChatCopyWith(_BackupChat value, $Res Function(_BackupChat) _then) = __$BackupChatCopyWithImpl;
@override @useResult
$Res call({
 String id, String title, List<BackupMessage> messages
});




}
/// @nodoc
class __$BackupChatCopyWithImpl<$Res>
    implements _$BackupChatCopyWith<$Res> {
  __$BackupChatCopyWithImpl(this._self, this._then);

  final _BackupChat _self;
  final $Res Function(_BackupChat) _then;

/// Create a copy of BackupChat
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? title = null,Object? messages = null,}) {
  return _then(_BackupChat(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,title: null == title ? _self.title : title // ignore: cast_nullable_to_non_nullable
as String,messages: null == messages ? _self.messages : messages // ignore: cast_nullable_to_non_nullable
as List<BackupMessage>,
  ));
}


}

/// @nodoc
mixin _$BackupMessage implements DiagnosticableTreeMixin {

 String get id; String get sender; String get text; bool get mine; DateTime get time; bool get hasAttachments;/// The ID of the message this one answers.
 String? get replyTo;
/// Create a copy of BackupMessage
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$BackupMessageCopyWith<BackupMessage> get copyWith => _$BackupMessageCopyWithImpl<BackupMessage>(this as BackupMessage, _$identity);


@override
void debugFillProperties(DiagnosticPropertiesBuilder properties) {
  final _this = this as BackupMessage;
  properties
    ..add(DiagnosticsProperty('type', 'BackupMessage'))
    ..add(DiagnosticsProperty('id', _this.id))..add(DiagnosticsProperty('sender', _this.sender))..add(DiagnosticsProperty('text', _this.text))..add(DiagnosticsProperty('mine', _this.mine))..add(DiagnosticsProperty('time', _this.time))..add(DiagnosticsProperty('hasAttachments', _this.hasAttachments))..add(DiagnosticsProperty('replyTo', _this.replyTo));
}

@override
bool operator ==(Object other) {
  final _this = this as BackupMessage;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is BackupMessage&&(identical(other.id, _this.id) || other.id == _this.id)&&(identical(other.sender, _this.sender) || other.sender == _this.sender)&&(identical(other.text, _this.text) || other.text == _this.text)&&(identical(other.mine, _this.mine) || other.mine == _this.mine)&&(identical(other.time, _this.time) || other.time == _this.time)&&(identical(other.hasAttachments, _this.hasAttachments) || other.hasAttachments == _this.hasAttachments)&&(identical(other.replyTo, _this.replyTo) || other.replyTo == _this.replyTo));
}


@override
int get hashCode {
  final _this = this as BackupMessage;
  return Object.hash(runtimeType,_this.id,_this.sender,_this.text,_this.mine,_this.time,_this.hasAttachments,_this.replyTo);
}

@override
String toString({ DiagnosticLevel minLevel = DiagnosticLevel.info }) {
  final _this = this as BackupMessage;
  return 'BackupMessage(id: ${_this.id}, sender: ${_this.sender}, text: ${_this.text}, mine: ${_this.mine}, time: ${_this.time}, hasAttachments: ${_this.hasAttachments}, replyTo: ${_this.replyTo})';
}


}

/// @nodoc
abstract mixin class $BackupMessageCopyWith<$Res>  {
  factory $BackupMessageCopyWith(BackupMessage value, $Res Function(BackupMessage) _then) = _$BackupMessageCopyWithImpl;
@useResult
$Res call({
 String id, String sender, String text, bool mine, DateTime time, bool hasAttachments, String? replyTo
});




}
/// @nodoc
class _$BackupMessageCopyWithImpl<$Res>
    implements $BackupMessageCopyWith<$Res> {
  _$BackupMessageCopyWithImpl(this._self, this._then);

  final BackupMessage _self;
  final $Res Function(BackupMessage) _then;

/// Create a copy of BackupMessage
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = null,Object? sender = null,Object? text = null,Object? mine = null,Object? time = null,Object? hasAttachments = null,Object? replyTo = freezed,}) {
  return _then(BackupMessage(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,sender: null == sender ? _self.sender : sender // ignore: cast_nullable_to_non_nullable
as String,text: null == text ? _self.text : text // ignore: cast_nullable_to_non_nullable
as String,mine: null == mine ? _self.mine : mine // ignore: cast_nullable_to_non_nullable
as bool,time: null == time ? _self.time : time // ignore: cast_nullable_to_non_nullable
as DateTime,hasAttachments: null == hasAttachments ? _self.hasAttachments : hasAttachments // ignore: cast_nullable_to_non_nullable
as bool,replyTo: freezed == replyTo ? _self.replyTo : replyTo // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}

}


/// Adds pattern-matching-related methods to [BackupMessage].
extension BackupMessagePatterns on BackupMessage {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _BackupMessage value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _BackupMessage() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _BackupMessage value)  $default,){
final _that = this;
switch (_that) {
case _BackupMessage():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _BackupMessage value)?  $default,){
final _that = this;
switch (_that) {
case _BackupMessage() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String id,  String sender,  String text,  bool mine,  DateTime time,  bool hasAttachments,  String? replyTo)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _BackupMessage() when $default != null:
return $default(_that.id,_that.sender,_that.text,_that.mine,_that.time,_that.hasAttachments,_that.replyTo);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String id,  String sender,  String text,  bool mine,  DateTime time,  bool hasAttachments,  String? replyTo)  $default,) {final _that = this;
switch (_that) {
case _BackupMessage():
return $default(_that.id,_that.sender,_that.text,_that.mine,_that.time,_that.hasAttachments,_that.replyTo);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String id,  String sender,  String text,  bool mine,  DateTime time,  bool hasAttachments,  String? replyTo)?  $default,) {final _that = this;
switch (_that) {
case _BackupMessage() when $default != null:
return $default(_that.id,_that.sender,_that.text,_that.mine,_that.time,_that.hasAttachments,_that.replyTo);case _:
  return null;

}
}

}

/// @nodoc


class _BackupMessage with DiagnosticableTreeMixin implements BackupMessage {
  const _BackupMessage({required this.id, required this.sender, required this.text, required this.mine, required this.time, required this.hasAttachments, this.replyTo});
  

@override final  String id;
@override final  String sender;
@override final  String text;
@override final  bool mine;
@override final  DateTime time;
@override final  bool hasAttachments;
/// The ID of the message this one answers.
@override final  String? replyTo;

/// Create a copy of BackupMessage
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$BackupMessageCopyWith<_BackupMessage> get copyWith => __$BackupMessageCopyWithImpl<_BackupMessage>(this, _$identity);


@override
void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    properties
    ..add(DiagnosticsProperty('type', 'BackupMessage'))
    ..add(DiagnosticsProperty('id', id))..add(DiagnosticsProperty('sender', sender))..add(DiagnosticsProperty('text', text))..add(DiagnosticsProperty('mine', mine))..add(DiagnosticsProperty('time', time))..add(DiagnosticsProperty('hasAttachments', hasAttachments))..add(DiagnosticsProperty('replyTo', replyTo));
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _BackupMessage&&(identical(other.id, id) || other.id == id)&&(identical(other.sender, sender) || other.sender == sender)&&(identical(other.text, text) || other.text == text)&&(identical(other.mine, mine) || other.mine == mine)&&(identical(other.time, time) || other.time == time)&&(identical(other.hasAttachments, hasAttachments) || other.hasAttachments == hasAttachments)&&(identical(other.replyTo, replyTo) || other.replyTo == replyTo));
}


@override
int get hashCode {
    return Object.hash(runtimeType,id,sender,text,mine,time,hasAttachments,replyTo);
}

@override
String toString({ DiagnosticLevel minLevel = DiagnosticLevel.info }) {
    return 'BackupMessage(id: $id, sender: $sender, text: $text, mine: $mine, time: $time, hasAttachments: $hasAttachments, replyTo: $replyTo)';
}


}

/// @nodoc
abstract mixin class _$BackupMessageCopyWith<$Res> implements $BackupMessageCopyWith<$Res> {
  factory _$BackupMessageCopyWith(_BackupMessage value, $Res Function(_BackupMessage) _then) = __$BackupMessageCopyWithImpl;
@override @useResult
$Res call({
 String id, String sender, String text, bool mine, DateTime time, bool hasAttachments, String? replyTo
});




}
/// @nodoc
class __$BackupMessageCopyWithImpl<$Res>
    implements _$BackupMessageCopyWith<$Res> {
  __$BackupMessageCopyWithImpl(this._self, this._then);

  final _BackupMessage _self;
  final $Res Function(_BackupMessage) _then;

/// Create a copy of BackupMessage
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? sender = null,Object? text = null,Object? mine = null,Object? time = null,Object? hasAttachments = null,Object? replyTo = freezed,}) {
  return _then(_BackupMessage(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,sender: null == sender ? _self.sender : sender // ignore: cast_nullable_to_non_nullable
as String,text: null == text ? _self.text : text // ignore: cast_nullable_to_non_nullable
as String,mine: null == mine ? _self.mine : mine // ignore: cast_nullable_to_non_nullable
as bool,time: null == time ? _self.time : time // ignore: cast_nullable_to_non_nullable
as DateTime,hasAttachments: null == hasAttachments ? _self.hasAttachments : hasAttachments // ignore: cast_nullable_to_non_nullable
as bool,replyTo: freezed == replyTo ? _self.replyTo : replyTo // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}


}

// dart format on
