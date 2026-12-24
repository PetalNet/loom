// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'people_book.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$PeopleLinks {

 List<Set<String>> get links; Set<String> get apart;
/// Create a copy of PeopleLinks
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PeopleLinksCopyWith<PeopleLinks> get copyWith => _$PeopleLinksCopyWithImpl<PeopleLinks>(this as PeopleLinks, _$identity);



@override
bool operator ==(Object other) {
  final _this = this as PeopleLinks;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PeopleLinks&&const DeepCollectionEquality().equals(other.links, _this.links)&&const DeepCollectionEquality().equals(other.apart, _this.apart));
}


@override
int get hashCode {
  final _this = this as PeopleLinks;
  return Object.hash(runtimeType,const DeepCollectionEquality().hash(_this.links),const DeepCollectionEquality().hash(_this.apart));
}

@override
String toString() {
  final _this = this as PeopleLinks;
  return 'PeopleLinks(links: ${_this.links}, apart: ${_this.apart})';
}


}

/// @nodoc
abstract mixin class $PeopleLinksCopyWith<$Res>  {
  factory $PeopleLinksCopyWith(PeopleLinks value, $Res Function(PeopleLinks) _then) = _$PeopleLinksCopyWithImpl;
@useResult
$Res call({
 List<Set<String>> links, Set<String> apart
});




}
/// @nodoc
class _$PeopleLinksCopyWithImpl<$Res>
    implements $PeopleLinksCopyWith<$Res> {
  _$PeopleLinksCopyWithImpl(this._self, this._then);

  final PeopleLinks _self;
  final $Res Function(PeopleLinks) _then;

/// Create a copy of PeopleLinks
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? links = null,Object? apart = null,}) {
  return _then(PeopleLinks(
links: null == links ? _self.links : links // ignore: cast_nullable_to_non_nullable
as List<Set<String>>,apart: null == apart ? _self.apart : apart // ignore: cast_nullable_to_non_nullable
as Set<String>,
  ));
}

}


/// Adds pattern-matching-related methods to [PeopleLinks].
extension PeopleLinksPatterns on PeopleLinks {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _PeopleLinks value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _PeopleLinks() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _PeopleLinks value)  $default,){
final _that = this;
switch (_that) {
case _PeopleLinks():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _PeopleLinks value)?  $default,){
final _that = this;
switch (_that) {
case _PeopleLinks() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( List<Set<String>> links,  Set<String> apart)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _PeopleLinks() when $default != null:
return $default(_that.links,_that.apart);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( List<Set<String>> links,  Set<String> apart)  $default,) {final _that = this;
switch (_that) {
case _PeopleLinks():
return $default(_that.links,_that.apart);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( List<Set<String>> links,  Set<String> apart)?  $default,) {final _that = this;
switch (_that) {
case _PeopleLinks() when $default != null:
return $default(_that.links,_that.apart);case _:
  return null;

}
}

}

/// @nodoc


class _PeopleLinks implements PeopleLinks {
  const _PeopleLinks({required this.links, required this.apart});
  

@override final  List<Set<String>> links;
@override final  Set<String> apart;

/// Create a copy of PeopleLinks
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$PeopleLinksCopyWith<_PeopleLinks> get copyWith => __$PeopleLinksCopyWithImpl<_PeopleLinks>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _PeopleLinks&&const DeepCollectionEquality().equals(other.links, links)&&const DeepCollectionEquality().equals(other.apart, apart));
}


@override
int get hashCode {
    return Object.hash(runtimeType,const DeepCollectionEquality().hash(links),const DeepCollectionEquality().hash(apart));
}

@override
String toString() {
    return 'PeopleLinks(links: $links, apart: $apart)';
}


}

/// @nodoc
abstract mixin class _$PeopleLinksCopyWith<$Res> implements $PeopleLinksCopyWith<$Res> {
  factory _$PeopleLinksCopyWith(_PeopleLinks value, $Res Function(_PeopleLinks) _then) = __$PeopleLinksCopyWithImpl;
@override @useResult
$Res call({
 List<Set<String>> links, Set<String> apart
});




}
/// @nodoc
class __$PeopleLinksCopyWithImpl<$Res>
    implements _$PeopleLinksCopyWith<$Res> {
  __$PeopleLinksCopyWithImpl(this._self, this._then);

  final _PeopleLinks _self;
  final $Res Function(_PeopleLinks) _then;

/// Create a copy of PeopleLinks
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? links = null,Object? apart = null,}) {
  return _then(_PeopleLinks(
links: null == links ? _self.links : links // ignore: cast_nullable_to_non_nullable
as List<Set<String>>,apart: null == apart ? _self.apart : apart // ignore: cast_nullable_to_non_nullable
as Set<String>,
  ));
}


}

// dart format on
