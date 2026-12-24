// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'transcript.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$SavedTranscript {

 List<Word> get words; bool get complete; Uint8List? get levels;
/// Create a copy of SavedTranscript
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$SavedTranscriptCopyWith<SavedTranscript> get copyWith => _$SavedTranscriptCopyWithImpl<SavedTranscript>(this as SavedTranscript, _$identity);



@override
bool operator ==(Object other) {
  final _this = this as SavedTranscript;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is SavedTranscript&&const DeepCollectionEquality().equals(other.words, _this.words)&&(identical(other.complete, _this.complete) || other.complete == _this.complete)&&const DeepCollectionEquality().equals(other.levels, _this.levels));
}


@override
int get hashCode {
  final _this = this as SavedTranscript;
  return Object.hash(runtimeType,const DeepCollectionEquality().hash(_this.words),_this.complete,const DeepCollectionEquality().hash(_this.levels));
}

@override
String toString() {
  final _this = this as SavedTranscript;
  return 'SavedTranscript(words: ${_this.words}, complete: ${_this.complete}, levels: ${_this.levels})';
}


}

/// @nodoc
abstract mixin class $SavedTranscriptCopyWith<$Res>  {
  factory $SavedTranscriptCopyWith(SavedTranscript value, $Res Function(SavedTranscript) _then) = _$SavedTranscriptCopyWithImpl;
@useResult
$Res call({
 List<Word> words, bool complete, Uint8List? levels
});




}
/// @nodoc
class _$SavedTranscriptCopyWithImpl<$Res>
    implements $SavedTranscriptCopyWith<$Res> {
  _$SavedTranscriptCopyWithImpl(this._self, this._then);

  final SavedTranscript _self;
  final $Res Function(SavedTranscript) _then;

/// Create a copy of SavedTranscript
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? words = null,Object? complete = null,Object? levels = freezed,}) {
  return _then(SavedTranscript(
words: null == words ? _self.words : words // ignore: cast_nullable_to_non_nullable
as List<Word>,complete: null == complete ? _self.complete : complete // ignore: cast_nullable_to_non_nullable
as bool,levels: freezed == levels ? _self.levels : levels // ignore: cast_nullable_to_non_nullable
as Uint8List?,
  ));
}

}


/// Adds pattern-matching-related methods to [SavedTranscript].
extension SavedTranscriptPatterns on SavedTranscript {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _SavedTranscript value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _SavedTranscript() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _SavedTranscript value)  $default,){
final _that = this;
switch (_that) {
case _SavedTranscript():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _SavedTranscript value)?  $default,){
final _that = this;
switch (_that) {
case _SavedTranscript() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( List<Word> words,  bool complete,  Uint8List? levels)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _SavedTranscript() when $default != null:
return $default(_that.words,_that.complete,_that.levels);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( List<Word> words,  bool complete,  Uint8List? levels)  $default,) {final _that = this;
switch (_that) {
case _SavedTranscript():
return $default(_that.words,_that.complete,_that.levels);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( List<Word> words,  bool complete,  Uint8List? levels)?  $default,) {final _that = this;
switch (_that) {
case _SavedTranscript() when $default != null:
return $default(_that.words,_that.complete,_that.levels);case _:
  return null;

}
}

}

/// @nodoc


class _SavedTranscript implements SavedTranscript {
  const _SavedTranscript({required this.words, required this.complete, this.levels});
  

@override final  List<Word> words;
@override final  bool complete;
@override final  Uint8List? levels;

/// Create a copy of SavedTranscript
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$SavedTranscriptCopyWith<_SavedTranscript> get copyWith => __$SavedTranscriptCopyWithImpl<_SavedTranscript>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _SavedTranscript&&const DeepCollectionEquality().equals(other.words, words)&&(identical(other.complete, complete) || other.complete == complete)&&const DeepCollectionEquality().equals(other.levels, levels));
}


@override
int get hashCode {
    return Object.hash(runtimeType,const DeepCollectionEquality().hash(words),complete,const DeepCollectionEquality().hash(levels));
}

@override
String toString() {
    return 'SavedTranscript(words: $words, complete: $complete, levels: $levels)';
}


}

/// @nodoc
abstract mixin class _$SavedTranscriptCopyWith<$Res> implements $SavedTranscriptCopyWith<$Res> {
  factory _$SavedTranscriptCopyWith(_SavedTranscript value, $Res Function(_SavedTranscript) _then) = __$SavedTranscriptCopyWithImpl;
@override @useResult
$Res call({
 List<Word> words, bool complete, Uint8List? levels
});




}
/// @nodoc
class __$SavedTranscriptCopyWithImpl<$Res>
    implements _$SavedTranscriptCopyWith<$Res> {
  __$SavedTranscriptCopyWithImpl(this._self, this._then);

  final _SavedTranscript _self;
  final $Res Function(_SavedTranscript) _then;

/// Create a copy of SavedTranscript
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? words = null,Object? complete = null,Object? levels = freezed,}) {
  return _then(_SavedTranscript(
words: null == words ? _self.words : words // ignore: cast_nullable_to_non_nullable
as List<Word>,complete: null == complete ? _self.complete : complete // ignore: cast_nullable_to_non_nullable
as bool,levels: freezed == levels ? _self.levels : levels // ignore: cast_nullable_to_non_nullable
as Uint8List?,
  ));
}


}

// dart format on
