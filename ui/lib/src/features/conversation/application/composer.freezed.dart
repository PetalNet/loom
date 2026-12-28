// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'composer.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$ComposerState {

/// The red line above the message bar.
 String? get error;/// Picked photos waiting for a caption, in pick order.
 IList<DraftPick> get picks;/// Web and desktop: photos browsed in this chat, newest first.
 IList<XFile> get library; VoiceDraft? get voice; bool get recording;/// Speech is being typed into the field.
 bool get dictating;/// Starting or stopping the microphone, or finding the location.
 bool get capturing;/// Sending attachments, [processed] of [total] done; [retry] offers the
/// ones that failed again.
 bool get uploading; int get processed; int get total; bool get retry;/// The attach panel (stock2b, 5) in the keyboard's place.
 bool get attaching;/// A panel just closed for the keyboard, which is still on its
/// way: its space is kept, so a second tap still hits the toggle.
 bool get handoff;/// The emoji panel in the keyboard's place (stock1, 3). When [reactTo]
/// is set, it picks a reaction for that message instead of typing.
 bool get panel; Event? get reactTo;/// The message the composer replies to (reply bar A1).
 Event? get reply;/// Edit happens in the composer: the bar above the field says what is
/// being edited, the draft holds its text, and send saves it.
 Event? get editing;/// The words last submitted for [editing], while their answer is still
/// to come. Sending those again does nothing; others go out after them.
 String? get savingEdit;
/// Create a copy of ComposerState
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ComposerStateCopyWith<ComposerState> get copyWith => _$ComposerStateCopyWithImpl<ComposerState>(this as ComposerState, _$identity);



@override
bool operator ==(Object other) {
  final _this = this as ComposerState;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ComposerState&&(identical(other.error, _this.error) || other.error == _this.error)&&const DeepCollectionEquality().equals(other.picks, _this.picks)&&const DeepCollectionEquality().equals(other.library, _this.library)&&(identical(other.voice, _this.voice) || other.voice == _this.voice)&&(identical(other.recording, _this.recording) || other.recording == _this.recording)&&(identical(other.dictating, _this.dictating) || other.dictating == _this.dictating)&&(identical(other.capturing, _this.capturing) || other.capturing == _this.capturing)&&(identical(other.uploading, _this.uploading) || other.uploading == _this.uploading)&&(identical(other.processed, _this.processed) || other.processed == _this.processed)&&(identical(other.total, _this.total) || other.total == _this.total)&&(identical(other.retry, _this.retry) || other.retry == _this.retry)&&(identical(other.attaching, _this.attaching) || other.attaching == _this.attaching)&&(identical(other.handoff, _this.handoff) || other.handoff == _this.handoff)&&(identical(other.panel, _this.panel) || other.panel == _this.panel)&&(identical(other.reactTo, _this.reactTo) || other.reactTo == _this.reactTo)&&(identical(other.reply, _this.reply) || other.reply == _this.reply)&&(identical(other.editing, _this.editing) || other.editing == _this.editing)&&(identical(other.savingEdit, _this.savingEdit) || other.savingEdit == _this.savingEdit));
}


@override
int get hashCode {
  final _this = this as ComposerState;
  return Object.hash(runtimeType,_this.error,const DeepCollectionEquality().hash(_this.picks),const DeepCollectionEquality().hash(_this.library),_this.voice,_this.recording,_this.dictating,_this.capturing,_this.uploading,_this.processed,_this.total,_this.retry,_this.attaching,_this.handoff,_this.panel,_this.reactTo,_this.reply,_this.editing,_this.savingEdit);
}

@override
String toString() {
  final _this = this as ComposerState;
  return 'ComposerState(error: ${_this.error}, picks: ${_this.picks}, library: ${_this.library}, voice: ${_this.voice}, recording: ${_this.recording}, dictating: ${_this.dictating}, capturing: ${_this.capturing}, uploading: ${_this.uploading}, processed: ${_this.processed}, total: ${_this.total}, retry: ${_this.retry}, attaching: ${_this.attaching}, handoff: ${_this.handoff}, panel: ${_this.panel}, reactTo: ${_this.reactTo}, reply: ${_this.reply}, editing: ${_this.editing}, savingEdit: ${_this.savingEdit})';
}


}

/// @nodoc
abstract mixin class $ComposerStateCopyWith<$Res>  {
  factory $ComposerStateCopyWith(ComposerState value, $Res Function(ComposerState) _then) = _$ComposerStateCopyWithImpl;
@useResult
$Res call({
 String? error, IList<DraftPick> picks, IList<XFile> library, VoiceDraft? voice, bool recording, bool dictating, bool capturing, bool uploading, int processed, int total, bool retry, bool attaching, bool handoff, bool panel, Event? reactTo, Event? reply, Event? editing, String? savingEdit
});


$VoiceDraftCopyWith<$Res>? get voice;$EventCopyWith<$Res>? get reactTo;$EventCopyWith<$Res>? get reply;$EventCopyWith<$Res>? get editing;

}
/// @nodoc
class _$ComposerStateCopyWithImpl<$Res>
    implements $ComposerStateCopyWith<$Res> {
  _$ComposerStateCopyWithImpl(this._self, this._then);

  final ComposerState _self;
  final $Res Function(ComposerState) _then;

/// Create a copy of ComposerState
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? error = freezed,Object? picks = null,Object? library = null,Object? voice = freezed,Object? recording = null,Object? dictating = null,Object? capturing = null,Object? uploading = null,Object? processed = null,Object? total = null,Object? retry = null,Object? attaching = null,Object? handoff = null,Object? panel = null,Object? reactTo = freezed,Object? reply = freezed,Object? editing = freezed,Object? savingEdit = freezed,}) {
  return _then(ComposerState(
error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as String?,picks: null == picks ? _self.picks : picks // ignore: cast_nullable_to_non_nullable
as IList<DraftPick>,library: null == library ? _self.library : library // ignore: cast_nullable_to_non_nullable
as IList<XFile>,voice: freezed == voice ? _self.voice : voice // ignore: cast_nullable_to_non_nullable
as VoiceDraft?,recording: null == recording ? _self.recording : recording // ignore: cast_nullable_to_non_nullable
as bool,dictating: null == dictating ? _self.dictating : dictating // ignore: cast_nullable_to_non_nullable
as bool,capturing: null == capturing ? _self.capturing : capturing // ignore: cast_nullable_to_non_nullable
as bool,uploading: null == uploading ? _self.uploading : uploading // ignore: cast_nullable_to_non_nullable
as bool,processed: null == processed ? _self.processed : processed // ignore: cast_nullable_to_non_nullable
as int,total: null == total ? _self.total : total // ignore: cast_nullable_to_non_nullable
as int,retry: null == retry ? _self.retry : retry // ignore: cast_nullable_to_non_nullable
as bool,attaching: null == attaching ? _self.attaching : attaching // ignore: cast_nullable_to_non_nullable
as bool,handoff: null == handoff ? _self.handoff : handoff // ignore: cast_nullable_to_non_nullable
as bool,panel: null == panel ? _self.panel : panel // ignore: cast_nullable_to_non_nullable
as bool,reactTo: freezed == reactTo ? _self.reactTo : reactTo // ignore: cast_nullable_to_non_nullable
as Event?,reply: freezed == reply ? _self.reply : reply // ignore: cast_nullable_to_non_nullable
as Event?,editing: freezed == editing ? _self.editing : editing // ignore: cast_nullable_to_non_nullable
as Event?,savingEdit: freezed == savingEdit ? _self.savingEdit : savingEdit // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}
/// Create a copy of ComposerState
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$VoiceDraftCopyWith<$Res>? get voice {
    if (_self.voice == null) {
    return null;
  }

  return $VoiceDraftCopyWith<$Res>(_self.voice!, (value) {
    return _then(_self.copyWith(voice: value));
  });
}/// Create a copy of ComposerState
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$EventCopyWith<$Res>? get reactTo {
    if (_self.reactTo == null) {
    return null;
  }

  return $EventCopyWith<$Res>(_self.reactTo!, (value) {
    return _then(_self.copyWith(reactTo: value));
  });
}/// Create a copy of ComposerState
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$EventCopyWith<$Res>? get reply {
    if (_self.reply == null) {
    return null;
  }

  return $EventCopyWith<$Res>(_self.reply!, (value) {
    return _then(_self.copyWith(reply: value));
  });
}/// Create a copy of ComposerState
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$EventCopyWith<$Res>? get editing {
    if (_self.editing == null) {
    return null;
  }

  return $EventCopyWith<$Res>(_self.editing!, (value) {
    return _then(_self.copyWith(editing: value));
  });
}
}


/// Adds pattern-matching-related methods to [ComposerState].
extension ComposerStatePatterns on ComposerState {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _ComposerState value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _ComposerState() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _ComposerState value)  $default,){
final _that = this;
switch (_that) {
case _ComposerState():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _ComposerState value)?  $default,){
final _that = this;
switch (_that) {
case _ComposerState() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String? error,  IList<DraftPick> picks,  IList<XFile> library,  VoiceDraft? voice,  bool recording,  bool dictating,  bool capturing,  bool uploading,  int processed,  int total,  bool retry,  bool attaching,  bool handoff,  bool panel,  Event? reactTo,  Event? reply,  Event? editing,  String? savingEdit)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _ComposerState() when $default != null:
return $default(_that.error,_that.picks,_that.library,_that.voice,_that.recording,_that.dictating,_that.capturing,_that.uploading,_that.processed,_that.total,_that.retry,_that.attaching,_that.handoff,_that.panel,_that.reactTo,_that.reply,_that.editing,_that.savingEdit);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String? error,  IList<DraftPick> picks,  IList<XFile> library,  VoiceDraft? voice,  bool recording,  bool dictating,  bool capturing,  bool uploading,  int processed,  int total,  bool retry,  bool attaching,  bool handoff,  bool panel,  Event? reactTo,  Event? reply,  Event? editing,  String? savingEdit)  $default,) {final _that = this;
switch (_that) {
case _ComposerState():
return $default(_that.error,_that.picks,_that.library,_that.voice,_that.recording,_that.dictating,_that.capturing,_that.uploading,_that.processed,_that.total,_that.retry,_that.attaching,_that.handoff,_that.panel,_that.reactTo,_that.reply,_that.editing,_that.savingEdit);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String? error,  IList<DraftPick> picks,  IList<XFile> library,  VoiceDraft? voice,  bool recording,  bool dictating,  bool capturing,  bool uploading,  int processed,  int total,  bool retry,  bool attaching,  bool handoff,  bool panel,  Event? reactTo,  Event? reply,  Event? editing,  String? savingEdit)?  $default,) {final _that = this;
switch (_that) {
case _ComposerState() when $default != null:
return $default(_that.error,_that.picks,_that.library,_that.voice,_that.recording,_that.dictating,_that.capturing,_that.uploading,_that.processed,_that.total,_that.retry,_that.attaching,_that.handoff,_that.panel,_that.reactTo,_that.reply,_that.editing,_that.savingEdit);case _:
  return null;

}
}

}

/// @nodoc


class _ComposerState extends ComposerState {
  const _ComposerState({this.error, this.picks = const IListConst<DraftPick>([]), this.library = const IListConst<XFile>([]), this.voice, this.recording = false, this.dictating = false, this.capturing = false, this.uploading = false, this.processed = 0, this.total = 0, this.retry = false, this.attaching = false, this.handoff = false, this.panel = false, this.reactTo, this.reply, this.editing, this.savingEdit}): super._();
  

/// The red line above the message bar.
@override final  String? error;
/// Picked photos waiting for a caption, in pick order.
@override@JsonKey() final  IList<DraftPick> picks;
/// Web and desktop: photos browsed in this chat, newest first.
@override@JsonKey() final  IList<XFile> library;
@override final  VoiceDraft? voice;
@override@JsonKey() final  bool recording;
/// Speech is being typed into the field.
@override@JsonKey() final  bool dictating;
/// Starting or stopping the microphone, or finding the location.
@override@JsonKey() final  bool capturing;
/// Sending attachments, [processed] of [total] done; [retry] offers the
/// ones that failed again.
@override@JsonKey() final  bool uploading;
@override@JsonKey() final  int processed;
@override@JsonKey() final  int total;
@override@JsonKey() final  bool retry;
/// The attach panel (stock2b, 5) in the keyboard's place.
@override@JsonKey() final  bool attaching;
/// A panel just closed for the keyboard, which is still on its
/// way: its space is kept, so a second tap still hits the toggle.
@override@JsonKey() final  bool handoff;
/// The emoji panel in the keyboard's place (stock1, 3). When [reactTo]
/// is set, it picks a reaction for that message instead of typing.
@override@JsonKey() final  bool panel;
@override final  Event? reactTo;
/// The message the composer replies to (reply bar A1).
@override final  Event? reply;
/// Edit happens in the composer: the bar above the field says what is
/// being edited, the draft holds its text, and send saves it.
@override final  Event? editing;
/// The words last submitted for [editing], while their answer is still
/// to come. Sending those again does nothing; others go out after them.
@override final  String? savingEdit;

/// Create a copy of ComposerState
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$ComposerStateCopyWith<_ComposerState> get copyWith => __$ComposerStateCopyWithImpl<_ComposerState>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _ComposerState&&(identical(other.error, error) || other.error == error)&&const DeepCollectionEquality().equals(other.picks, picks)&&const DeepCollectionEquality().equals(other.library, library)&&(identical(other.voice, voice) || other.voice == voice)&&(identical(other.recording, recording) || other.recording == recording)&&(identical(other.dictating, dictating) || other.dictating == dictating)&&(identical(other.capturing, capturing) || other.capturing == capturing)&&(identical(other.uploading, uploading) || other.uploading == uploading)&&(identical(other.processed, processed) || other.processed == processed)&&(identical(other.total, total) || other.total == total)&&(identical(other.retry, retry) || other.retry == retry)&&(identical(other.attaching, attaching) || other.attaching == attaching)&&(identical(other.handoff, handoff) || other.handoff == handoff)&&(identical(other.panel, panel) || other.panel == panel)&&(identical(other.reactTo, reactTo) || other.reactTo == reactTo)&&(identical(other.reply, reply) || other.reply == reply)&&(identical(other.editing, editing) || other.editing == editing)&&(identical(other.savingEdit, savingEdit) || other.savingEdit == savingEdit));
}


@override
int get hashCode {
    return Object.hash(runtimeType,error,const DeepCollectionEquality().hash(picks),const DeepCollectionEquality().hash(library),voice,recording,dictating,capturing,uploading,processed,total,retry,attaching,handoff,panel,reactTo,reply,editing,savingEdit);
}

@override
String toString() {
    return 'ComposerState(error: $error, picks: $picks, library: $library, voice: $voice, recording: $recording, dictating: $dictating, capturing: $capturing, uploading: $uploading, processed: $processed, total: $total, retry: $retry, attaching: $attaching, handoff: $handoff, panel: $panel, reactTo: $reactTo, reply: $reply, editing: $editing, savingEdit: $savingEdit)';
}


}

/// @nodoc
abstract mixin class _$ComposerStateCopyWith<$Res> implements $ComposerStateCopyWith<$Res> {
  factory _$ComposerStateCopyWith(_ComposerState value, $Res Function(_ComposerState) _then) = __$ComposerStateCopyWithImpl;
@override @useResult
$Res call({
 String? error, IList<DraftPick> picks, IList<XFile> library, VoiceDraft? voice, bool recording, bool dictating, bool capturing, bool uploading, int processed, int total, bool retry, bool attaching, bool handoff, bool panel, Event? reactTo, Event? reply, Event? editing, String? savingEdit
});


@override $VoiceDraftCopyWith<$Res>? get voice;@override $EventCopyWith<$Res>? get reactTo;@override $EventCopyWith<$Res>? get reply;@override $EventCopyWith<$Res>? get editing;

}
/// @nodoc
class __$ComposerStateCopyWithImpl<$Res>
    implements _$ComposerStateCopyWith<$Res> {
  __$ComposerStateCopyWithImpl(this._self, this._then);

  final _ComposerState _self;
  final $Res Function(_ComposerState) _then;

/// Create a copy of ComposerState
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? error = freezed,Object? picks = null,Object? library = null,Object? voice = freezed,Object? recording = null,Object? dictating = null,Object? capturing = null,Object? uploading = null,Object? processed = null,Object? total = null,Object? retry = null,Object? attaching = null,Object? handoff = null,Object? panel = null,Object? reactTo = freezed,Object? reply = freezed,Object? editing = freezed,Object? savingEdit = freezed,}) {
  return _then(_ComposerState(
error: freezed == error ? _self.error : error // ignore: cast_nullable_to_non_nullable
as String?,picks: null == picks ? _self.picks : picks // ignore: cast_nullable_to_non_nullable
as IList<DraftPick>,library: null == library ? _self.library : library // ignore: cast_nullable_to_non_nullable
as IList<XFile>,voice: freezed == voice ? _self.voice : voice // ignore: cast_nullable_to_non_nullable
as VoiceDraft?,recording: null == recording ? _self.recording : recording // ignore: cast_nullable_to_non_nullable
as bool,dictating: null == dictating ? _self.dictating : dictating // ignore: cast_nullable_to_non_nullable
as bool,capturing: null == capturing ? _self.capturing : capturing // ignore: cast_nullable_to_non_nullable
as bool,uploading: null == uploading ? _self.uploading : uploading // ignore: cast_nullable_to_non_nullable
as bool,processed: null == processed ? _self.processed : processed // ignore: cast_nullable_to_non_nullable
as int,total: null == total ? _self.total : total // ignore: cast_nullable_to_non_nullable
as int,retry: null == retry ? _self.retry : retry // ignore: cast_nullable_to_non_nullable
as bool,attaching: null == attaching ? _self.attaching : attaching // ignore: cast_nullable_to_non_nullable
as bool,handoff: null == handoff ? _self.handoff : handoff // ignore: cast_nullable_to_non_nullable
as bool,panel: null == panel ? _self.panel : panel // ignore: cast_nullable_to_non_nullable
as bool,reactTo: freezed == reactTo ? _self.reactTo : reactTo // ignore: cast_nullable_to_non_nullable
as Event?,reply: freezed == reply ? _self.reply : reply // ignore: cast_nullable_to_non_nullable
as Event?,editing: freezed == editing ? _self.editing : editing // ignore: cast_nullable_to_non_nullable
as Event?,savingEdit: freezed == savingEdit ? _self.savingEdit : savingEdit // ignore: cast_nullable_to_non_nullable
as String?,
  ));
}

/// Create a copy of ComposerState
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$VoiceDraftCopyWith<$Res>? get voice {
    if (_self.voice == null) {
    return null;
  }

  return $VoiceDraftCopyWith<$Res>(_self.voice!, (value) {
    return _then(_self.copyWith(voice: value));
  });
}/// Create a copy of ComposerState
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$EventCopyWith<$Res>? get reactTo {
    if (_self.reactTo == null) {
    return null;
  }

  return $EventCopyWith<$Res>(_self.reactTo!, (value) {
    return _then(_self.copyWith(reactTo: value));
  });
}/// Create a copy of ComposerState
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$EventCopyWith<$Res>? get reply {
    if (_self.reply == null) {
    return null;
  }

  return $EventCopyWith<$Res>(_self.reply!, (value) {
    return _then(_self.copyWith(reply: value));
  });
}/// Create a copy of ComposerState
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$EventCopyWith<$Res>? get editing {
    if (_self.editing == null) {
    return null;
  }

  return $EventCopyWith<$Res>(_self.editing!, (value) {
    return _then(_self.copyWith(editing: value));
  });
}
}

// dart format on
