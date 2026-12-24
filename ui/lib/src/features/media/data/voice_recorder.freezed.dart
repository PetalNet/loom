// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'voice_recorder.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$VoiceDraft implements DiagnosticableTreeMixin {

 XFile get file; int get durationMs;/// How loud it was over time, from 0 to 1: the waveform the recorder drew.
/// Null for one recorded in silence, or restored from a draft saved before
/// waveforms were kept.
 List<double>? get bars;
/// Create a copy of VoiceDraft
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$VoiceDraftCopyWith<VoiceDraft> get copyWith => _$VoiceDraftCopyWithImpl<VoiceDraft>(this as VoiceDraft, _$identity);


@override
void debugFillProperties(DiagnosticPropertiesBuilder properties) {
  final _this = this as VoiceDraft;
  properties
    ..add(DiagnosticsProperty('type', 'VoiceDraft'))
    ..add(DiagnosticsProperty('file', _this.file))..add(DiagnosticsProperty('durationMs', _this.durationMs))..add(DiagnosticsProperty('bars', _this.bars));
}

@override
bool operator ==(Object other) {
  final _this = this as VoiceDraft;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is VoiceDraft&&(identical(other.file, _this.file) || other.file == _this.file)&&(identical(other.durationMs, _this.durationMs) || other.durationMs == _this.durationMs)&&const DeepCollectionEquality().equals(other.bars, _this.bars));
}


@override
int get hashCode {
  final _this = this as VoiceDraft;
  return Object.hash(runtimeType,_this.file,_this.durationMs,const DeepCollectionEquality().hash(_this.bars));
}

@override
String toString({ DiagnosticLevel minLevel = DiagnosticLevel.info }) {
  final _this = this as VoiceDraft;
  return 'VoiceDraft(file: ${_this.file}, durationMs: ${_this.durationMs}, bars: ${_this.bars})';
}


}

/// @nodoc
abstract mixin class $VoiceDraftCopyWith<$Res>  {
  factory $VoiceDraftCopyWith(VoiceDraft value, $Res Function(VoiceDraft) _then) = _$VoiceDraftCopyWithImpl;
@useResult
$Res call({
 XFile file, int durationMs, List<double>? bars
});




}
/// @nodoc
class _$VoiceDraftCopyWithImpl<$Res>
    implements $VoiceDraftCopyWith<$Res> {
  _$VoiceDraftCopyWithImpl(this._self, this._then);

  final VoiceDraft _self;
  final $Res Function(VoiceDraft) _then;

/// Create a copy of VoiceDraft
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? file = null,Object? durationMs = null,Object? bars = freezed,}) {
  return _then(VoiceDraft(
file: null == file ? _self.file : file // ignore: cast_nullable_to_non_nullable
as XFile,durationMs: null == durationMs ? _self.durationMs : durationMs // ignore: cast_nullable_to_non_nullable
as int,bars: freezed == bars ? _self.bars : bars // ignore: cast_nullable_to_non_nullable
as List<double>?,
  ));
}

}


/// Adds pattern-matching-related methods to [VoiceDraft].
extension VoiceDraftPatterns on VoiceDraft {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _VoiceDraft value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _VoiceDraft() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _VoiceDraft value)  $default,){
final _that = this;
switch (_that) {
case _VoiceDraft():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _VoiceDraft value)?  $default,){
final _that = this;
switch (_that) {
case _VoiceDraft() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( XFile file,  int durationMs,  List<double>? bars)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _VoiceDraft() when $default != null:
return $default(_that.file,_that.durationMs,_that.bars);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( XFile file,  int durationMs,  List<double>? bars)  $default,) {final _that = this;
switch (_that) {
case _VoiceDraft():
return $default(_that.file,_that.durationMs,_that.bars);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( XFile file,  int durationMs,  List<double>? bars)?  $default,) {final _that = this;
switch (_that) {
case _VoiceDraft() when $default != null:
return $default(_that.file,_that.durationMs,_that.bars);case _:
  return null;

}
}

}

/// @nodoc


class _VoiceDraft with DiagnosticableTreeMixin implements VoiceDraft {
  const _VoiceDraft({required this.file, required this.durationMs, this.bars});
  

@override final  XFile file;
@override final  int durationMs;
/// How loud it was over time, from 0 to 1: the waveform the recorder drew.
/// Null for one recorded in silence, or restored from a draft saved before
/// waveforms were kept.
@override final  List<double>? bars;

/// Create a copy of VoiceDraft
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$VoiceDraftCopyWith<_VoiceDraft> get copyWith => __$VoiceDraftCopyWithImpl<_VoiceDraft>(this, _$identity);


@override
void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    properties
    ..add(DiagnosticsProperty('type', 'VoiceDraft'))
    ..add(DiagnosticsProperty('file', file))..add(DiagnosticsProperty('durationMs', durationMs))..add(DiagnosticsProperty('bars', bars));
}

@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _VoiceDraft&&(identical(other.file, file) || other.file == file)&&(identical(other.durationMs, durationMs) || other.durationMs == durationMs)&&const DeepCollectionEquality().equals(other.bars, bars));
}


@override
int get hashCode {
    return Object.hash(runtimeType,file,durationMs,const DeepCollectionEquality().hash(bars));
}

@override
String toString({ DiagnosticLevel minLevel = DiagnosticLevel.info }) {
    return 'VoiceDraft(file: $file, durationMs: $durationMs, bars: $bars)';
}


}

/// @nodoc
abstract mixin class _$VoiceDraftCopyWith<$Res> implements $VoiceDraftCopyWith<$Res> {
  factory _$VoiceDraftCopyWith(_VoiceDraft value, $Res Function(_VoiceDraft) _then) = __$VoiceDraftCopyWithImpl;
@override @useResult
$Res call({
 XFile file, int durationMs, List<double>? bars
});




}
/// @nodoc
class __$VoiceDraftCopyWithImpl<$Res>
    implements _$VoiceDraftCopyWith<$Res> {
  __$VoiceDraftCopyWithImpl(this._self, this._then);

  final _VoiceDraft _self;
  final $Res Function(_VoiceDraft) _then;

/// Create a copy of VoiceDraft
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? file = null,Object? durationMs = null,Object? bars = freezed,}) {
  return _then(_VoiceDraft(
file: null == file ? _self.file : file // ignore: cast_nullable_to_non_nullable
as XFile,durationMs: null == durationMs ? _self.durationMs : durationMs // ignore: cast_nullable_to_non_nullable
as int,bars: freezed == bars ? _self.bars : bars // ignore: cast_nullable_to_non_nullable
as List<double>?,
  ));
}


}

// dart format on
