// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'session.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$LinkPreview {

 Uri get url; List<String> get removed; String? get lookalike; String? get title; String? get siteName; Uint8List? get image;/// The site's icon, for the card's source row.
 Uint8List? get icon;
/// Create a copy of LinkPreview
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$LinkPreviewCopyWith<LinkPreview> get copyWith => _$LinkPreviewCopyWithImpl<LinkPreview>(this as LinkPreview, _$identity);



@override
bool operator ==(Object other) {
  final _this = this as LinkPreview;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is LinkPreview&&(identical(other.url, _this.url) || other.url == _this.url)&&const DeepCollectionEquality().equals(other.removed, _this.removed)&&(identical(other.lookalike, _this.lookalike) || other.lookalike == _this.lookalike)&&(identical(other.title, _this.title) || other.title == _this.title)&&(identical(other.siteName, _this.siteName) || other.siteName == _this.siteName)&&const DeepCollectionEquality().equals(other.image, _this.image)&&const DeepCollectionEquality().equals(other.icon, _this.icon));
}


@override
int get hashCode {
  final _this = this as LinkPreview;
  return Object.hash(runtimeType,_this.url,const DeepCollectionEquality().hash(_this.removed),_this.lookalike,_this.title,_this.siteName,const DeepCollectionEquality().hash(_this.image),const DeepCollectionEquality().hash(_this.icon));
}

@override
String toString() {
  final _this = this as LinkPreview;
  return 'LinkPreview(url: ${_this.url}, removed: ${_this.removed}, lookalike: ${_this.lookalike}, title: ${_this.title}, siteName: ${_this.siteName}, image: ${_this.image}, icon: ${_this.icon})';
}


}

/// @nodoc
abstract mixin class $LinkPreviewCopyWith<$Res>  {
  factory $LinkPreviewCopyWith(LinkPreview value, $Res Function(LinkPreview) _then) = _$LinkPreviewCopyWithImpl;
@useResult
$Res call({
 Uri url, List<String> removed, String? lookalike, String? title, String? siteName, Uint8List? image, Uint8List? icon
});




}
/// @nodoc
class _$LinkPreviewCopyWithImpl<$Res>
    implements $LinkPreviewCopyWith<$Res> {
  _$LinkPreviewCopyWithImpl(this._self, this._then);

  final LinkPreview _self;
  final $Res Function(LinkPreview) _then;

/// Create a copy of LinkPreview
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? url = null,Object? removed = null,Object? lookalike = freezed,Object? title = freezed,Object? siteName = freezed,Object? image = freezed,Object? icon = freezed,}) {
  return _then(LinkPreview(
url: null == url ? _self.url : url // ignore: cast_nullable_to_non_nullable
as Uri,removed: null == removed ? _self.removed : removed // ignore: cast_nullable_to_non_nullable
as List<String>,lookalike: freezed == lookalike ? _self.lookalike : lookalike // ignore: cast_nullable_to_non_nullable
as String?,title: freezed == title ? _self.title : title // ignore: cast_nullable_to_non_nullable
as String?,siteName: freezed == siteName ? _self.siteName : siteName // ignore: cast_nullable_to_non_nullable
as String?,image: freezed == image ? _self.image : image // ignore: cast_nullable_to_non_nullable
as Uint8List?,icon: freezed == icon ? _self.icon : icon // ignore: cast_nullable_to_non_nullable
as Uint8List?,
  ));
}

}


/// Adds pattern-matching-related methods to [LinkPreview].
extension LinkPreviewPatterns on LinkPreview {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _LinkPreview value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _LinkPreview() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _LinkPreview value)  $default,){
final _that = this;
switch (_that) {
case _LinkPreview():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _LinkPreview value)?  $default,){
final _that = this;
switch (_that) {
case _LinkPreview() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( Uri url,  List<String> removed,  String? lookalike,  String? title,  String? siteName,  Uint8List? image,  Uint8List? icon)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _LinkPreview() when $default != null:
return $default(_that.url,_that.removed,_that.lookalike,_that.title,_that.siteName,_that.image,_that.icon);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( Uri url,  List<String> removed,  String? lookalike,  String? title,  String? siteName,  Uint8List? image,  Uint8List? icon)  $default,) {final _that = this;
switch (_that) {
case _LinkPreview():
return $default(_that.url,_that.removed,_that.lookalike,_that.title,_that.siteName,_that.image,_that.icon);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( Uri url,  List<String> removed,  String? lookalike,  String? title,  String? siteName,  Uint8List? image,  Uint8List? icon)?  $default,) {final _that = this;
switch (_that) {
case _LinkPreview() when $default != null:
return $default(_that.url,_that.removed,_that.lookalike,_that.title,_that.siteName,_that.image,_that.icon);case _:
  return null;

}
}

}

/// @nodoc


class _LinkPreview implements LinkPreview {
  const _LinkPreview({required this.url, required this.removed, this.lookalike, this.title, this.siteName, this.image, this.icon});
  

@override final  Uri url;
@override final  List<String> removed;
@override final  String? lookalike;
@override final  String? title;
@override final  String? siteName;
@override final  Uint8List? image;
/// The site's icon, for the card's source row.
@override final  Uint8List? icon;

/// Create a copy of LinkPreview
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$LinkPreviewCopyWith<_LinkPreview> get copyWith => __$LinkPreviewCopyWithImpl<_LinkPreview>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _LinkPreview&&(identical(other.url, url) || other.url == url)&&const DeepCollectionEquality().equals(other.removed, removed)&&(identical(other.lookalike, lookalike) || other.lookalike == lookalike)&&(identical(other.title, title) || other.title == title)&&(identical(other.siteName, siteName) || other.siteName == siteName)&&const DeepCollectionEquality().equals(other.image, image)&&const DeepCollectionEquality().equals(other.icon, icon));
}


@override
int get hashCode {
    return Object.hash(runtimeType,url,const DeepCollectionEquality().hash(removed),lookalike,title,siteName,const DeepCollectionEquality().hash(image),const DeepCollectionEquality().hash(icon));
}

@override
String toString() {
    return 'LinkPreview(url: $url, removed: $removed, lookalike: $lookalike, title: $title, siteName: $siteName, image: $image, icon: $icon)';
}


}

/// @nodoc
abstract mixin class _$LinkPreviewCopyWith<$Res> implements $LinkPreviewCopyWith<$Res> {
  factory _$LinkPreviewCopyWith(_LinkPreview value, $Res Function(_LinkPreview) _then) = __$LinkPreviewCopyWithImpl;
@override @useResult
$Res call({
 Uri url, List<String> removed, String? lookalike, String? title, String? siteName, Uint8List? image, Uint8List? icon
});




}
/// @nodoc
class __$LinkPreviewCopyWithImpl<$Res>
    implements _$LinkPreviewCopyWith<$Res> {
  __$LinkPreviewCopyWithImpl(this._self, this._then);

  final _LinkPreview _self;
  final $Res Function(_LinkPreview) _then;

/// Create a copy of LinkPreview
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? url = null,Object? removed = null,Object? lookalike = freezed,Object? title = freezed,Object? siteName = freezed,Object? image = freezed,Object? icon = freezed,}) {
  return _then(_LinkPreview(
url: null == url ? _self.url : url // ignore: cast_nullable_to_non_nullable
as Uri,removed: null == removed ? _self.removed : removed // ignore: cast_nullable_to_non_nullable
as List<String>,lookalike: freezed == lookalike ? _self.lookalike : lookalike // ignore: cast_nullable_to_non_nullable
as String?,title: freezed == title ? _self.title : title // ignore: cast_nullable_to_non_nullable
as String?,siteName: freezed == siteName ? _self.siteName : siteName // ignore: cast_nullable_to_non_nullable
as String?,image: freezed == image ? _self.image : image // ignore: cast_nullable_to_non_nullable
as Uint8List?,icon: freezed == icon ? _self.icon : icon // ignore: cast_nullable_to_non_nullable
as Uint8List?,
  ));
}


}

/// @nodoc
mixin _$Endpoint {

 String get roomId; Network get network; String get handle;
/// Create a copy of Endpoint
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EndpointCopyWith<Endpoint> get copyWith => _$EndpointCopyWithImpl<Endpoint>(this as Endpoint, _$identity);



@override
bool operator ==(Object other) {
  final _this = this as Endpoint;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is Endpoint&&(identical(other.roomId, _this.roomId) || other.roomId == _this.roomId)&&(identical(other.network, _this.network) || other.network == _this.network)&&(identical(other.handle, _this.handle) || other.handle == _this.handle));
}


@override
int get hashCode {
  final _this = this as Endpoint;
  return Object.hash(runtimeType,_this.roomId,_this.network,_this.handle);
}

@override
String toString() {
  final _this = this as Endpoint;
  return 'Endpoint(roomId: ${_this.roomId}, network: ${_this.network}, handle: ${_this.handle})';
}


}

/// @nodoc
abstract mixin class $EndpointCopyWith<$Res>  {
  factory $EndpointCopyWith(Endpoint value, $Res Function(Endpoint) _then) = _$EndpointCopyWithImpl;
@useResult
$Res call({
 String roomId, Network network, String handle
});




}
/// @nodoc
class _$EndpointCopyWithImpl<$Res>
    implements $EndpointCopyWith<$Res> {
  _$EndpointCopyWithImpl(this._self, this._then);

  final Endpoint _self;
  final $Res Function(Endpoint) _then;

/// Create a copy of Endpoint
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? roomId = null,Object? network = null,Object? handle = null,}) {
  return _then(Endpoint(
roomId: null == roomId ? _self.roomId : roomId // ignore: cast_nullable_to_non_nullable
as String,network: null == network ? _self.network : network // ignore: cast_nullable_to_non_nullable
as Network,handle: null == handle ? _self.handle : handle // ignore: cast_nullable_to_non_nullable
as String,
  ));
}

}


/// Adds pattern-matching-related methods to [Endpoint].
extension EndpointPatterns on Endpoint {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _Endpoint value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _Endpoint() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _Endpoint value)  $default,){
final _that = this;
switch (_that) {
case _Endpoint():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _Endpoint value)?  $default,){
final _that = this;
switch (_that) {
case _Endpoint() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String roomId,  Network network,  String handle)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _Endpoint() when $default != null:
return $default(_that.roomId,_that.network,_that.handle);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String roomId,  Network network,  String handle)  $default,) {final _that = this;
switch (_that) {
case _Endpoint():
return $default(_that.roomId,_that.network,_that.handle);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String roomId,  Network network,  String handle)?  $default,) {final _that = this;
switch (_that) {
case _Endpoint() when $default != null:
return $default(_that.roomId,_that.network,_that.handle);case _:
  return null;

}
}

}

/// @nodoc


class _Endpoint implements Endpoint {
  const _Endpoint({required this.roomId, required this.network, required this.handle});
  

@override final  String roomId;
@override final  Network network;
@override final  String handle;

/// Create a copy of Endpoint
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$EndpointCopyWith<_Endpoint> get copyWith => __$EndpointCopyWithImpl<_Endpoint>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _Endpoint&&(identical(other.roomId, roomId) || other.roomId == roomId)&&(identical(other.network, network) || other.network == network)&&(identical(other.handle, handle) || other.handle == handle));
}


@override
int get hashCode {
    return Object.hash(runtimeType,roomId,network,handle);
}

@override
String toString() {
    return 'Endpoint(roomId: $roomId, network: $network, handle: $handle)';
}


}

/// @nodoc
abstract mixin class _$EndpointCopyWith<$Res> implements $EndpointCopyWith<$Res> {
  factory _$EndpointCopyWith(_Endpoint value, $Res Function(_Endpoint) _then) = __$EndpointCopyWithImpl;
@override @useResult
$Res call({
 String roomId, Network network, String handle
});




}
/// @nodoc
class __$EndpointCopyWithImpl<$Res>
    implements _$EndpointCopyWith<$Res> {
  __$EndpointCopyWithImpl(this._self, this._then);

  final _Endpoint _self;
  final $Res Function(_Endpoint) _then;

/// Create a copy of Endpoint
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? roomId = null,Object? network = null,Object? handle = null,}) {
  return _then(_Endpoint(
roomId: null == roomId ? _self.roomId : roomId // ignore: cast_nullable_to_non_nullable
as String,network: null == network ? _self.network : network // ignore: cast_nullable_to_non_nullable
as Network,handle: null == handle ? _self.handle : handle // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc
mixin _$Contact {

 String get id; String get name; List<Endpoint> get routes; Kind get kind;/// Whether this is an agent, by the user's mark or a rule (#439).
 bool get agent;
/// Create a copy of Contact
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ContactCopyWith<Contact> get copyWith => _$ContactCopyWithImpl<Contact>(this as Contact, _$identity);



@override
bool operator ==(Object other) {
  final _this = this as Contact;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is Contact&&(identical(other.id, _this.id) || other.id == _this.id)&&(identical(other.name, _this.name) || other.name == _this.name)&&const DeepCollectionEquality().equals(other.routes, _this.routes)&&(identical(other.kind, _this.kind) || other.kind == _this.kind)&&(identical(other.agent, _this.agent) || other.agent == _this.agent));
}


@override
int get hashCode {
  final _this = this as Contact;
  return Object.hash(runtimeType,_this.id,_this.name,const DeepCollectionEquality().hash(_this.routes),_this.kind,_this.agent);
}

@override
String toString() {
  final _this = this as Contact;
  return 'Contact(id: ${_this.id}, name: ${_this.name}, routes: ${_this.routes}, kind: ${_this.kind}, agent: ${_this.agent})';
}


}

/// @nodoc
abstract mixin class $ContactCopyWith<$Res>  {
  factory $ContactCopyWith(Contact value, $Res Function(Contact) _then) = _$ContactCopyWithImpl;
@useResult
$Res call({
 String id, String name, List<Endpoint> routes, Kind kind, bool agent
});




}
/// @nodoc
class _$ContactCopyWithImpl<$Res>
    implements $ContactCopyWith<$Res> {
  _$ContactCopyWithImpl(this._self, this._then);

  final Contact _self;
  final $Res Function(Contact) _then;

/// Create a copy of Contact
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = null,Object? name = null,Object? routes = null,Object? kind = null,Object? agent = null,}) {
  return _then(Contact(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,routes: null == routes ? _self.routes : routes // ignore: cast_nullable_to_non_nullable
as List<Endpoint>,kind: null == kind ? _self.kind : kind // ignore: cast_nullable_to_non_nullable
as Kind,agent: null == agent ? _self.agent : agent // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}

}


/// Adds pattern-matching-related methods to [Contact].
extension ContactPatterns on Contact {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _Contact value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _Contact() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _Contact value)  $default,){
final _that = this;
switch (_that) {
case _Contact():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _Contact value)?  $default,){
final _that = this;
switch (_that) {
case _Contact() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String id,  String name,  List<Endpoint> routes,  Kind kind,  bool agent)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _Contact() when $default != null:
return $default(_that.id,_that.name,_that.routes,_that.kind,_that.agent);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String id,  String name,  List<Endpoint> routes,  Kind kind,  bool agent)  $default,) {final _that = this;
switch (_that) {
case _Contact():
return $default(_that.id,_that.name,_that.routes,_that.kind,_that.agent);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String id,  String name,  List<Endpoint> routes,  Kind kind,  bool agent)?  $default,) {final _that = this;
switch (_that) {
case _Contact() when $default != null:
return $default(_that.id,_that.name,_that.routes,_that.kind,_that.agent);case _:
  return null;

}
}

}

/// @nodoc


class _Contact implements Contact {
  const _Contact({required this.id, required this.name, required this.routes, required this.kind, this.agent = false});
  

@override final  String id;
@override final  String name;
@override final  List<Endpoint> routes;
@override final  Kind kind;
/// Whether this is an agent, by the user's mark or a rule (#439).
@override@JsonKey() final  bool agent;

/// Create a copy of Contact
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$ContactCopyWith<_Contact> get copyWith => __$ContactCopyWithImpl<_Contact>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _Contact&&(identical(other.id, id) || other.id == id)&&(identical(other.name, name) || other.name == name)&&const DeepCollectionEquality().equals(other.routes, routes)&&(identical(other.kind, kind) || other.kind == kind)&&(identical(other.agent, agent) || other.agent == agent));
}


@override
int get hashCode {
    return Object.hash(runtimeType,id,name,const DeepCollectionEquality().hash(routes),kind,agent);
}

@override
String toString() {
    return 'Contact(id: $id, name: $name, routes: $routes, kind: $kind, agent: $agent)';
}


}

/// @nodoc
abstract mixin class _$ContactCopyWith<$Res> implements $ContactCopyWith<$Res> {
  factory _$ContactCopyWith(_Contact value, $Res Function(_Contact) _then) = __$ContactCopyWithImpl;
@override @useResult
$Res call({
 String id, String name, List<Endpoint> routes, Kind kind, bool agent
});




}
/// @nodoc
class __$ContactCopyWithImpl<$Res>
    implements _$ContactCopyWith<$Res> {
  __$ContactCopyWithImpl(this._self, this._then);

  final _Contact _self;
  final $Res Function(_Contact) _then;

/// Create a copy of Contact
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? name = null,Object? routes = null,Object? kind = null,Object? agent = null,}) {
  return _then(_Contact(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,routes: null == routes ? _self.routes : routes // ignore: cast_nullable_to_non_nullable
as List<Endpoint>,kind: null == kind ? _self.kind : kind // ignore: cast_nullable_to_non_nullable
as Kind,agent: null == agent ? _self.agent : agent // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}


}

/// @nodoc
mixin _$Event {

 String get id; String get roomId; String get body;/// The server's time, which orders the timeline.
 DateTime get time; Delivery get delivery;/// When it was written, if it waited for a connection before it was sent
/// (#461).
 DateTime? get written;/// Transient SDK upload progress for an outgoing local echo. Even at 100
/// the server may still be processing the message.
 int? get uploadPercent; DateTime? get readAt;/// Who reacted with each key, oldest first.
 Map<String, List<String>> get reactions; MediaInfo? get media; ReplyQuote? get reply;/// Readers whose read receipt sits on this event (their latest read).
 List<ReadReceipt> get readers;/// Set when the bridge rejected this message for good (FAIL_PERMANENT):
/// its reason, shown instead of "Tap to retry".
 String? get rejected;/// This account's reactions by key: sending, sent, delivered, failed or
/// failed_permanent.
 Map<String, String> get myReactions;/// This account's tapbacks by key with their receipt step (#5).
 Map<String, Tapback> get tapbacks;/// The Matrix event ID once the server has it; replies point at it.
 String? get eventId;/// A shared location: its RFC 5870 `geo:` URI.
 String? get geo;/// The sanitized HTML `formatted_body` of a text, notice or emote, drawn
/// instead of [body] when present (#29).
 String? get html;/// Who sent it (a Matrix user ID), their display name and avatar (a media
/// source for `mediaBytes`); groups show the name and avatar.
 String? get sender; String? get senderName; String? get senderAvatar;/// The core's kind: "text", "notice", "emote", "image", "file", "state",
/// "redacted", "utd" and so on; emotes and notices draw differently (#233).
/// A call is "call_voice", "call_video" or "call", and its body is the
/// whole line to show (#254). A room change is "state_join",
/// "state_leave", "state_profile", "state_room" or "state_lock", also with
/// its whole line as the body; it is here only when the user turned room
/// changes on (#241).
 String get kind;/// Whether the sender edited it since sending (#234).
 bool get edited;/// Someone else's message that calls on this account: it mentions the
/// account or the whole room, or the account's push rules highlight it
/// (#239).
 bool get mentionsMe; String? get agentJson; String? get agentParts;/// A poll's answers and votes; [body] is its question (#237).
 Poll? get poll;/// The event ID of the root of the thread this is a reply in (#236).
 String? get threadRoot;/// The thread under this message, when it has replies: how many, who
/// wrote them and the latest. Only a chat's messages have it.
 ThreadSummary? get thread;/// A shared reel, post or story, drawn as a card in place of [media].
 SharedPost? get share;
/// Create a copy of Event
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$EventCopyWith<Event> get copyWith => _$EventCopyWithImpl<Event>(this as Event, _$identity);



@override
bool operator ==(Object other) {
  final _this = this as Event;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is Event&&(identical(other.id, _this.id) || other.id == _this.id)&&(identical(other.roomId, _this.roomId) || other.roomId == _this.roomId)&&(identical(other.body, _this.body) || other.body == _this.body)&&(identical(other.time, _this.time) || other.time == _this.time)&&(identical(other.delivery, _this.delivery) || other.delivery == _this.delivery)&&(identical(other.written, _this.written) || other.written == _this.written)&&(identical(other.uploadPercent, _this.uploadPercent) || other.uploadPercent == _this.uploadPercent)&&(identical(other.readAt, _this.readAt) || other.readAt == _this.readAt)&&const DeepCollectionEquality().equals(other.reactions, _this.reactions)&&(identical(other.media, _this.media) || other.media == _this.media)&&(identical(other.reply, _this.reply) || other.reply == _this.reply)&&const DeepCollectionEquality().equals(other.readers, _this.readers)&&(identical(other.rejected, _this.rejected) || other.rejected == _this.rejected)&&const DeepCollectionEquality().equals(other.myReactions, _this.myReactions)&&const DeepCollectionEquality().equals(other.tapbacks, _this.tapbacks)&&(identical(other.eventId, _this.eventId) || other.eventId == _this.eventId)&&(identical(other.geo, _this.geo) || other.geo == _this.geo)&&(identical(other.html, _this.html) || other.html == _this.html)&&(identical(other.sender, _this.sender) || other.sender == _this.sender)&&(identical(other.senderName, _this.senderName) || other.senderName == _this.senderName)&&(identical(other.senderAvatar, _this.senderAvatar) || other.senderAvatar == _this.senderAvatar)&&(identical(other.kind, _this.kind) || other.kind == _this.kind)&&(identical(other.edited, _this.edited) || other.edited == _this.edited)&&(identical(other.mentionsMe, _this.mentionsMe) || other.mentionsMe == _this.mentionsMe)&&(identical(other.agentJson, _this.agentJson) || other.agentJson == _this.agentJson)&&(identical(other.agentParts, _this.agentParts) || other.agentParts == _this.agentParts)&&(identical(other.poll, _this.poll) || other.poll == _this.poll)&&(identical(other.threadRoot, _this.threadRoot) || other.threadRoot == _this.threadRoot)&&(identical(other.thread, _this.thread) || other.thread == _this.thread)&&(identical(other.share, _this.share) || other.share == _this.share));
}


@override
int get hashCode {
  final _this = this as Event;
  return Object.hashAll([runtimeType,_this.id,_this.roomId,_this.body,_this.time,_this.delivery,_this.written,_this.uploadPercent,_this.readAt,const DeepCollectionEquality().hash(_this.reactions),_this.media,_this.reply,const DeepCollectionEquality().hash(_this.readers),_this.rejected,const DeepCollectionEquality().hash(_this.myReactions),const DeepCollectionEquality().hash(_this.tapbacks),_this.eventId,_this.geo,_this.html,_this.sender,_this.senderName,_this.senderAvatar,_this.kind,_this.edited,_this.mentionsMe,_this.agentJson,_this.agentParts,_this.poll,_this.threadRoot,_this.thread,_this.share]);
}

@override
String toString() {
  final _this = this as Event;
  return 'Event(id: ${_this.id}, roomId: ${_this.roomId}, body: ${_this.body}, time: ${_this.time}, delivery: ${_this.delivery}, written: ${_this.written}, uploadPercent: ${_this.uploadPercent}, readAt: ${_this.readAt}, reactions: ${_this.reactions}, media: ${_this.media}, reply: ${_this.reply}, readers: ${_this.readers}, rejected: ${_this.rejected}, myReactions: ${_this.myReactions}, tapbacks: ${_this.tapbacks}, eventId: ${_this.eventId}, geo: ${_this.geo}, html: ${_this.html}, sender: ${_this.sender}, senderName: ${_this.senderName}, senderAvatar: ${_this.senderAvatar}, kind: ${_this.kind}, edited: ${_this.edited}, mentionsMe: ${_this.mentionsMe}, agentJson: ${_this.agentJson}, agentParts: ${_this.agentParts}, poll: ${_this.poll}, threadRoot: ${_this.threadRoot}, thread: ${_this.thread}, share: ${_this.share})';
}


}

/// @nodoc
abstract mixin class $EventCopyWith<$Res>  {
  factory $EventCopyWith(Event value, $Res Function(Event) _then) = _$EventCopyWithImpl;
@useResult
$Res call({
 String id, String roomId, String body, DateTime time, Delivery delivery, DateTime? written, int? uploadPercent, DateTime? readAt, Map<String, List<String>> reactions, MediaInfo? media, ReplyQuote? reply, List<ReadReceipt> readers, String? rejected, Map<String, String> myReactions, Map<String, Tapback> tapbacks, String? eventId, String? geo, String? html, String? sender, String? senderName, String? senderAvatar, String kind, bool edited, bool mentionsMe, String? agentJson, String? agentParts, Poll? poll, String? threadRoot, ThreadSummary? thread, SharedPost? share
});




}
/// @nodoc
class _$EventCopyWithImpl<$Res>
    implements $EventCopyWith<$Res> {
  _$EventCopyWithImpl(this._self, this._then);

  final Event _self;
  final $Res Function(Event) _then;

/// Create a copy of Event
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = null,Object? roomId = null,Object? body = null,Object? time = null,Object? delivery = null,Object? written = freezed,Object? uploadPercent = freezed,Object? readAt = freezed,Object? reactions = null,Object? media = freezed,Object? reply = freezed,Object? readers = null,Object? rejected = freezed,Object? myReactions = null,Object? tapbacks = null,Object? eventId = freezed,Object? geo = freezed,Object? html = freezed,Object? sender = freezed,Object? senderName = freezed,Object? senderAvatar = freezed,Object? kind = null,Object? edited = null,Object? mentionsMe = null,Object? agentJson = freezed,Object? agentParts = freezed,Object? poll = freezed,Object? threadRoot = freezed,Object? thread = freezed,Object? share = freezed,}) {
  return _then(Event(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,roomId: null == roomId ? _self.roomId : roomId // ignore: cast_nullable_to_non_nullable
as String,body: null == body ? _self.body : body // ignore: cast_nullable_to_non_nullable
as String,time: null == time ? _self.time : time // ignore: cast_nullable_to_non_nullable
as DateTime,delivery: null == delivery ? _self.delivery : delivery // ignore: cast_nullable_to_non_nullable
as Delivery,written: freezed == written ? _self.written : written // ignore: cast_nullable_to_non_nullable
as DateTime?,uploadPercent: freezed == uploadPercent ? _self.uploadPercent : uploadPercent // ignore: cast_nullable_to_non_nullable
as int?,readAt: freezed == readAt ? _self.readAt : readAt // ignore: cast_nullable_to_non_nullable
as DateTime?,reactions: null == reactions ? _self.reactions : reactions // ignore: cast_nullable_to_non_nullable
as Map<String, List<String>>,media: freezed == media ? _self.media : media // ignore: cast_nullable_to_non_nullable
as MediaInfo?,reply: freezed == reply ? _self.reply : reply // ignore: cast_nullable_to_non_nullable
as ReplyQuote?,readers: null == readers ? _self.readers : readers // ignore: cast_nullable_to_non_nullable
as List<ReadReceipt>,rejected: freezed == rejected ? _self.rejected : rejected // ignore: cast_nullable_to_non_nullable
as String?,myReactions: null == myReactions ? _self.myReactions : myReactions // ignore: cast_nullable_to_non_nullable
as Map<String, String>,tapbacks: null == tapbacks ? _self.tapbacks : tapbacks // ignore: cast_nullable_to_non_nullable
as Map<String, Tapback>,eventId: freezed == eventId ? _self.eventId : eventId // ignore: cast_nullable_to_non_nullable
as String?,geo: freezed == geo ? _self.geo : geo // ignore: cast_nullable_to_non_nullable
as String?,html: freezed == html ? _self.html : html // ignore: cast_nullable_to_non_nullable
as String?,sender: freezed == sender ? _self.sender : sender // ignore: cast_nullable_to_non_nullable
as String?,senderName: freezed == senderName ? _self.senderName : senderName // ignore: cast_nullable_to_non_nullable
as String?,senderAvatar: freezed == senderAvatar ? _self.senderAvatar : senderAvatar // ignore: cast_nullable_to_non_nullable
as String?,kind: null == kind ? _self.kind : kind // ignore: cast_nullable_to_non_nullable
as String,edited: null == edited ? _self.edited : edited // ignore: cast_nullable_to_non_nullable
as bool,mentionsMe: null == mentionsMe ? _self.mentionsMe : mentionsMe // ignore: cast_nullable_to_non_nullable
as bool,agentJson: freezed == agentJson ? _self.agentJson : agentJson // ignore: cast_nullable_to_non_nullable
as String?,agentParts: freezed == agentParts ? _self.agentParts : agentParts // ignore: cast_nullable_to_non_nullable
as String?,poll: freezed == poll ? _self.poll : poll // ignore: cast_nullable_to_non_nullable
as Poll?,threadRoot: freezed == threadRoot ? _self.threadRoot : threadRoot // ignore: cast_nullable_to_non_nullable
as String?,thread: freezed == thread ? _self.thread : thread // ignore: cast_nullable_to_non_nullable
as ThreadSummary?,share: freezed == share ? _self.share : share // ignore: cast_nullable_to_non_nullable
as SharedPost?,
  ));
}

}


/// Adds pattern-matching-related methods to [Event].
extension EventPatterns on Event {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _Event value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _Event() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _Event value)  $default,){
final _that = this;
switch (_that) {
case _Event():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _Event value)?  $default,){
final _that = this;
switch (_that) {
case _Event() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( String id,  String roomId,  String body,  DateTime time,  Delivery delivery,  DateTime? written,  int? uploadPercent,  DateTime? readAt,  Map<String, List<String>> reactions,  MediaInfo? media,  ReplyQuote? reply,  List<ReadReceipt> readers,  String? rejected,  Map<String, String> myReactions,  Map<String, Tapback> tapbacks,  String? eventId,  String? geo,  String? html,  String? sender,  String? senderName,  String? senderAvatar,  String kind,  bool edited,  bool mentionsMe,  String? agentJson,  String? agentParts,  Poll? poll,  String? threadRoot,  ThreadSummary? thread,  SharedPost? share)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _Event() when $default != null:
return $default(_that.id,_that.roomId,_that.body,_that.time,_that.delivery,_that.written,_that.uploadPercent,_that.readAt,_that.reactions,_that.media,_that.reply,_that.readers,_that.rejected,_that.myReactions,_that.tapbacks,_that.eventId,_that.geo,_that.html,_that.sender,_that.senderName,_that.senderAvatar,_that.kind,_that.edited,_that.mentionsMe,_that.agentJson,_that.agentParts,_that.poll,_that.threadRoot,_that.thread,_that.share);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( String id,  String roomId,  String body,  DateTime time,  Delivery delivery,  DateTime? written,  int? uploadPercent,  DateTime? readAt,  Map<String, List<String>> reactions,  MediaInfo? media,  ReplyQuote? reply,  List<ReadReceipt> readers,  String? rejected,  Map<String, String> myReactions,  Map<String, Tapback> tapbacks,  String? eventId,  String? geo,  String? html,  String? sender,  String? senderName,  String? senderAvatar,  String kind,  bool edited,  bool mentionsMe,  String? agentJson,  String? agentParts,  Poll? poll,  String? threadRoot,  ThreadSummary? thread,  SharedPost? share)  $default,) {final _that = this;
switch (_that) {
case _Event():
return $default(_that.id,_that.roomId,_that.body,_that.time,_that.delivery,_that.written,_that.uploadPercent,_that.readAt,_that.reactions,_that.media,_that.reply,_that.readers,_that.rejected,_that.myReactions,_that.tapbacks,_that.eventId,_that.geo,_that.html,_that.sender,_that.senderName,_that.senderAvatar,_that.kind,_that.edited,_that.mentionsMe,_that.agentJson,_that.agentParts,_that.poll,_that.threadRoot,_that.thread,_that.share);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( String id,  String roomId,  String body,  DateTime time,  Delivery delivery,  DateTime? written,  int? uploadPercent,  DateTime? readAt,  Map<String, List<String>> reactions,  MediaInfo? media,  ReplyQuote? reply,  List<ReadReceipt> readers,  String? rejected,  Map<String, String> myReactions,  Map<String, Tapback> tapbacks,  String? eventId,  String? geo,  String? html,  String? sender,  String? senderName,  String? senderAvatar,  String kind,  bool edited,  bool mentionsMe,  String? agentJson,  String? agentParts,  Poll? poll,  String? threadRoot,  ThreadSummary? thread,  SharedPost? share)?  $default,) {final _that = this;
switch (_that) {
case _Event() when $default != null:
return $default(_that.id,_that.roomId,_that.body,_that.time,_that.delivery,_that.written,_that.uploadPercent,_that.readAt,_that.reactions,_that.media,_that.reply,_that.readers,_that.rejected,_that.myReactions,_that.tapbacks,_that.eventId,_that.geo,_that.html,_that.sender,_that.senderName,_that.senderAvatar,_that.kind,_that.edited,_that.mentionsMe,_that.agentJson,_that.agentParts,_that.poll,_that.threadRoot,_that.thread,_that.share);case _:
  return null;

}
}

}

/// @nodoc


class _Event implements Event {
  const _Event({required this.id, required this.roomId, required this.body, required this.time, required this.delivery, this.written, this.uploadPercent, this.readAt, this.reactions = const <String, List<String>>{}, this.media, this.reply, this.readers = const <ReadReceipt>[], this.rejected, this.myReactions = const <String, String>{}, this.tapbacks = const <String, Tapback>{}, this.eventId, this.geo, this.html, this.sender, this.senderName, this.senderAvatar, this.kind = "text", this.edited = false, this.mentionsMe = false, this.agentJson, this.agentParts, this.poll, this.threadRoot, this.thread, this.share});
  

@override final  String id;
@override final  String roomId;
@override final  String body;
/// The server's time, which orders the timeline.
@override final  DateTime time;
@override final  Delivery delivery;
/// When it was written, if it waited for a connection before it was sent
/// (#461).
@override final  DateTime? written;
/// Transient SDK upload progress for an outgoing local echo. Even at 100
/// the server may still be processing the message.
@override final  int? uploadPercent;
@override final  DateTime? readAt;
/// Who reacted with each key, oldest first.
@override@JsonKey() final  Map<String, List<String>> reactions;
@override final  MediaInfo? media;
@override final  ReplyQuote? reply;
/// Readers whose read receipt sits on this event (their latest read).
@override@JsonKey() final  List<ReadReceipt> readers;
/// Set when the bridge rejected this message for good (FAIL_PERMANENT):
/// its reason, shown instead of "Tap to retry".
@override final  String? rejected;
/// This account's reactions by key: sending, sent, delivered, failed or
/// failed_permanent.
@override@JsonKey() final  Map<String, String> myReactions;
/// This account's tapbacks by key with their receipt step (#5).
@override@JsonKey() final  Map<String, Tapback> tapbacks;
/// The Matrix event ID once the server has it; replies point at it.
@override final  String? eventId;
/// A shared location: its RFC 5870 `geo:` URI.
@override final  String? geo;
/// The sanitized HTML `formatted_body` of a text, notice or emote, drawn
/// instead of [body] when present (#29).
@override final  String? html;
/// Who sent it (a Matrix user ID), their display name and avatar (a media
/// source for `mediaBytes`); groups show the name and avatar.
@override final  String? sender;
@override final  String? senderName;
@override final  String? senderAvatar;
/// The core's kind: "text", "notice", "emote", "image", "file", "state",
/// "redacted", "utd" and so on; emotes and notices draw differently (#233).
/// A call is "call_voice", "call_video" or "call", and its body is the
/// whole line to show (#254). A room change is "state_join",
/// "state_leave", "state_profile", "state_room" or "state_lock", also with
/// its whole line as the body; it is here only when the user turned room
/// changes on (#241).
@override@JsonKey() final  String kind;
/// Whether the sender edited it since sending (#234).
@override@JsonKey() final  bool edited;
/// Someone else's message that calls on this account: it mentions the
/// account or the whole room, or the account's push rules highlight it
/// (#239).
@override@JsonKey() final  bool mentionsMe;
@override final  String? agentJson;
@override final  String? agentParts;
/// A poll's answers and votes; [body] is its question (#237).
@override final  Poll? poll;
/// The event ID of the root of the thread this is a reply in (#236).
@override final  String? threadRoot;
/// The thread under this message, when it has replies: how many, who
/// wrote them and the latest. Only a chat's messages have it.
@override final  ThreadSummary? thread;
/// A shared reel, post or story, drawn as a card in place of [media].
@override final  SharedPost? share;

/// Create a copy of Event
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$EventCopyWith<_Event> get copyWith => __$EventCopyWithImpl<_Event>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _Event&&(identical(other.id, id) || other.id == id)&&(identical(other.roomId, roomId) || other.roomId == roomId)&&(identical(other.body, body) || other.body == body)&&(identical(other.time, time) || other.time == time)&&(identical(other.delivery, delivery) || other.delivery == delivery)&&(identical(other.written, written) || other.written == written)&&(identical(other.uploadPercent, uploadPercent) || other.uploadPercent == uploadPercent)&&(identical(other.readAt, readAt) || other.readAt == readAt)&&const DeepCollectionEquality().equals(other.reactions, reactions)&&(identical(other.media, media) || other.media == media)&&(identical(other.reply, reply) || other.reply == reply)&&const DeepCollectionEquality().equals(other.readers, readers)&&(identical(other.rejected, rejected) || other.rejected == rejected)&&const DeepCollectionEquality().equals(other.myReactions, myReactions)&&const DeepCollectionEquality().equals(other.tapbacks, tapbacks)&&(identical(other.eventId, eventId) || other.eventId == eventId)&&(identical(other.geo, geo) || other.geo == geo)&&(identical(other.html, html) || other.html == html)&&(identical(other.sender, sender) || other.sender == sender)&&(identical(other.senderName, senderName) || other.senderName == senderName)&&(identical(other.senderAvatar, senderAvatar) || other.senderAvatar == senderAvatar)&&(identical(other.kind, kind) || other.kind == kind)&&(identical(other.edited, edited) || other.edited == edited)&&(identical(other.mentionsMe, mentionsMe) || other.mentionsMe == mentionsMe)&&(identical(other.agentJson, agentJson) || other.agentJson == agentJson)&&(identical(other.agentParts, agentParts) || other.agentParts == agentParts)&&(identical(other.poll, poll) || other.poll == poll)&&(identical(other.threadRoot, threadRoot) || other.threadRoot == threadRoot)&&(identical(other.thread, thread) || other.thread == thread)&&(identical(other.share, share) || other.share == share));
}


@override
int get hashCode {
    return Object.hashAll([runtimeType,id,roomId,body,time,delivery,written,uploadPercent,readAt,const DeepCollectionEquality().hash(reactions),media,reply,const DeepCollectionEquality().hash(readers),rejected,const DeepCollectionEquality().hash(myReactions),const DeepCollectionEquality().hash(tapbacks),eventId,geo,html,sender,senderName,senderAvatar,kind,edited,mentionsMe,agentJson,agentParts,poll,threadRoot,thread,share]);
}

@override
String toString() {
    return 'Event(id: $id, roomId: $roomId, body: $body, time: $time, delivery: $delivery, written: $written, uploadPercent: $uploadPercent, readAt: $readAt, reactions: $reactions, media: $media, reply: $reply, readers: $readers, rejected: $rejected, myReactions: $myReactions, tapbacks: $tapbacks, eventId: $eventId, geo: $geo, html: $html, sender: $sender, senderName: $senderName, senderAvatar: $senderAvatar, kind: $kind, edited: $edited, mentionsMe: $mentionsMe, agentJson: $agentJson, agentParts: $agentParts, poll: $poll, threadRoot: $threadRoot, thread: $thread, share: $share)';
}


}

/// @nodoc
abstract mixin class _$EventCopyWith<$Res> implements $EventCopyWith<$Res> {
  factory _$EventCopyWith(_Event value, $Res Function(_Event) _then) = __$EventCopyWithImpl;
@override @useResult
$Res call({
 String id, String roomId, String body, DateTime time, Delivery delivery, DateTime? written, int? uploadPercent, DateTime? readAt, Map<String, List<String>> reactions, MediaInfo? media, ReplyQuote? reply, List<ReadReceipt> readers, String? rejected, Map<String, String> myReactions, Map<String, Tapback> tapbacks, String? eventId, String? geo, String? html, String? sender, String? senderName, String? senderAvatar, String kind, bool edited, bool mentionsMe, String? agentJson, String? agentParts, Poll? poll, String? threadRoot, ThreadSummary? thread, SharedPost? share
});




}
/// @nodoc
class __$EventCopyWithImpl<$Res>
    implements _$EventCopyWith<$Res> {
  __$EventCopyWithImpl(this._self, this._then);

  final _Event _self;
  final $Res Function(_Event) _then;

/// Create a copy of Event
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? roomId = null,Object? body = null,Object? time = null,Object? delivery = null,Object? written = freezed,Object? uploadPercent = freezed,Object? readAt = freezed,Object? reactions = null,Object? media = freezed,Object? reply = freezed,Object? readers = null,Object? rejected = freezed,Object? myReactions = null,Object? tapbacks = null,Object? eventId = freezed,Object? geo = freezed,Object? html = freezed,Object? sender = freezed,Object? senderName = freezed,Object? senderAvatar = freezed,Object? kind = null,Object? edited = null,Object? mentionsMe = null,Object? agentJson = freezed,Object? agentParts = freezed,Object? poll = freezed,Object? threadRoot = freezed,Object? thread = freezed,Object? share = freezed,}) {
  return _then(_Event(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as String,roomId: null == roomId ? _self.roomId : roomId // ignore: cast_nullable_to_non_nullable
as String,body: null == body ? _self.body : body // ignore: cast_nullable_to_non_nullable
as String,time: null == time ? _self.time : time // ignore: cast_nullable_to_non_nullable
as DateTime,delivery: null == delivery ? _self.delivery : delivery // ignore: cast_nullable_to_non_nullable
as Delivery,written: freezed == written ? _self.written : written // ignore: cast_nullable_to_non_nullable
as DateTime?,uploadPercent: freezed == uploadPercent ? _self.uploadPercent : uploadPercent // ignore: cast_nullable_to_non_nullable
as int?,readAt: freezed == readAt ? _self.readAt : readAt // ignore: cast_nullable_to_non_nullable
as DateTime?,reactions: null == reactions ? _self.reactions : reactions // ignore: cast_nullable_to_non_nullable
as Map<String, List<String>>,media: freezed == media ? _self.media : media // ignore: cast_nullable_to_non_nullable
as MediaInfo?,reply: freezed == reply ? _self.reply : reply // ignore: cast_nullable_to_non_nullable
as ReplyQuote?,readers: null == readers ? _self.readers : readers // ignore: cast_nullable_to_non_nullable
as List<ReadReceipt>,rejected: freezed == rejected ? _self.rejected : rejected // ignore: cast_nullable_to_non_nullable
as String?,myReactions: null == myReactions ? _self.myReactions : myReactions // ignore: cast_nullable_to_non_nullable
as Map<String, String>,tapbacks: null == tapbacks ? _self.tapbacks : tapbacks // ignore: cast_nullable_to_non_nullable
as Map<String, Tapback>,eventId: freezed == eventId ? _self.eventId : eventId // ignore: cast_nullable_to_non_nullable
as String?,geo: freezed == geo ? _self.geo : geo // ignore: cast_nullable_to_non_nullable
as String?,html: freezed == html ? _self.html : html // ignore: cast_nullable_to_non_nullable
as String?,sender: freezed == sender ? _self.sender : sender // ignore: cast_nullable_to_non_nullable
as String?,senderName: freezed == senderName ? _self.senderName : senderName // ignore: cast_nullable_to_non_nullable
as String?,senderAvatar: freezed == senderAvatar ? _self.senderAvatar : senderAvatar // ignore: cast_nullable_to_non_nullable
as String?,kind: null == kind ? _self.kind : kind // ignore: cast_nullable_to_non_nullable
as String,edited: null == edited ? _self.edited : edited // ignore: cast_nullable_to_non_nullable
as bool,mentionsMe: null == mentionsMe ? _self.mentionsMe : mentionsMe // ignore: cast_nullable_to_non_nullable
as bool,agentJson: freezed == agentJson ? _self.agentJson : agentJson // ignore: cast_nullable_to_non_nullable
as String?,agentParts: freezed == agentParts ? _self.agentParts : agentParts // ignore: cast_nullable_to_non_nullable
as String?,poll: freezed == poll ? _self.poll : poll // ignore: cast_nullable_to_non_nullable
as Poll?,threadRoot: freezed == threadRoot ? _self.threadRoot : threadRoot // ignore: cast_nullable_to_non_nullable
as String?,thread: freezed == thread ? _self.thread : thread // ignore: cast_nullable_to_non_nullable
as ThreadSummary?,share: freezed == share ? _self.share : share // ignore: cast_nullable_to_non_nullable
as SharedPost?,
  ));
}


}

/// @nodoc
mixin _$ThreadRow {

 Contact get contact; Event get latest; int get unread; bool get pinned; Folder get folder;/// Every room of this row is muted.
 bool get muted;
/// Create a copy of ThreadRow
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$ThreadRowCopyWith<ThreadRow> get copyWith => _$ThreadRowCopyWithImpl<ThreadRow>(this as ThreadRow, _$identity);



@override
bool operator ==(Object other) {
  final _this = this as ThreadRow;
  return identical(this, other) || (other.runtimeType == runtimeType&&other is ThreadRow&&(identical(other.contact, _this.contact) || other.contact == _this.contact)&&(identical(other.latest, _this.latest) || other.latest == _this.latest)&&(identical(other.unread, _this.unread) || other.unread == _this.unread)&&(identical(other.pinned, _this.pinned) || other.pinned == _this.pinned)&&(identical(other.folder, _this.folder) || other.folder == _this.folder)&&(identical(other.muted, _this.muted) || other.muted == _this.muted));
}


@override
int get hashCode {
  final _this = this as ThreadRow;
  return Object.hash(runtimeType,_this.contact,_this.latest,_this.unread,_this.pinned,_this.folder,_this.muted);
}

@override
String toString() {
  final _this = this as ThreadRow;
  return 'ThreadRow(contact: ${_this.contact}, latest: ${_this.latest}, unread: ${_this.unread}, pinned: ${_this.pinned}, folder: ${_this.folder}, muted: ${_this.muted})';
}


}

/// @nodoc
abstract mixin class $ThreadRowCopyWith<$Res>  {
  factory $ThreadRowCopyWith(ThreadRow value, $Res Function(ThreadRow) _then) = _$ThreadRowCopyWithImpl;
@useResult
$Res call({
 Contact contact, Event latest, int unread, bool pinned, Folder folder, bool muted
});


$ContactCopyWith<$Res> get contact;$EventCopyWith<$Res> get latest;

}
/// @nodoc
class _$ThreadRowCopyWithImpl<$Res>
    implements $ThreadRowCopyWith<$Res> {
  _$ThreadRowCopyWithImpl(this._self, this._then);

  final ThreadRow _self;
  final $Res Function(ThreadRow) _then;

/// Create a copy of ThreadRow
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? contact = null,Object? latest = null,Object? unread = null,Object? pinned = null,Object? folder = null,Object? muted = null,}) {
  return _then(ThreadRow(
contact: null == contact ? _self.contact : contact // ignore: cast_nullable_to_non_nullable
as Contact,latest: null == latest ? _self.latest : latest // ignore: cast_nullable_to_non_nullable
as Event,unread: null == unread ? _self.unread : unread // ignore: cast_nullable_to_non_nullable
as int,pinned: null == pinned ? _self.pinned : pinned // ignore: cast_nullable_to_non_nullable
as bool,folder: null == folder ? _self.folder : folder // ignore: cast_nullable_to_non_nullable
as Folder,muted: null == muted ? _self.muted : muted // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}
/// Create a copy of ThreadRow
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$ContactCopyWith<$Res> get contact {
  
  return $ContactCopyWith<$Res>(_self.contact, (value) {
    return _then(_self.copyWith(contact: value));
  });
}/// Create a copy of ThreadRow
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$EventCopyWith<$Res> get latest {
  
  return $EventCopyWith<$Res>(_self.latest, (value) {
    return _then(_self.copyWith(latest: value));
  });
}
}


/// Adds pattern-matching-related methods to [ThreadRow].
extension ThreadRowPatterns on ThreadRow {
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

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _ThreadRow value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _ThreadRow() when $default != null:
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

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _ThreadRow value)  $default,){
final _that = this;
switch (_that) {
case _ThreadRow():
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

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _ThreadRow value)?  $default,){
final _that = this;
switch (_that) {
case _ThreadRow() when $default != null:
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

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( Contact contact,  Event latest,  int unread,  bool pinned,  Folder folder,  bool muted)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _ThreadRow() when $default != null:
return $default(_that.contact,_that.latest,_that.unread,_that.pinned,_that.folder,_that.muted);case _:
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

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( Contact contact,  Event latest,  int unread,  bool pinned,  Folder folder,  bool muted)  $default,) {final _that = this;
switch (_that) {
case _ThreadRow():
return $default(_that.contact,_that.latest,_that.unread,_that.pinned,_that.folder,_that.muted);case _:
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

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( Contact contact,  Event latest,  int unread,  bool pinned,  Folder folder,  bool muted)?  $default,) {final _that = this;
switch (_that) {
case _ThreadRow() when $default != null:
return $default(_that.contact,_that.latest,_that.unread,_that.pinned,_that.folder,_that.muted);case _:
  return null;

}
}

}

/// @nodoc


class _ThreadRow implements ThreadRow {
  const _ThreadRow({required this.contact, required this.latest, required this.unread, required this.pinned, required this.folder, required this.muted});
  

@override final  Contact contact;
@override final  Event latest;
@override final  int unread;
@override final  bool pinned;
@override final  Folder folder;
/// Every room of this row is muted.
@override final  bool muted;

/// Create a copy of ThreadRow
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$ThreadRowCopyWith<_ThreadRow> get copyWith => __$ThreadRowCopyWithImpl<_ThreadRow>(this, _$identity);



@override
bool operator ==(Object other) {
    return identical(this, other) || (other.runtimeType == runtimeType&&other is _ThreadRow&&(identical(other.contact, contact) || other.contact == contact)&&(identical(other.latest, latest) || other.latest == latest)&&(identical(other.unread, unread) || other.unread == unread)&&(identical(other.pinned, pinned) || other.pinned == pinned)&&(identical(other.folder, folder) || other.folder == folder)&&(identical(other.muted, muted) || other.muted == muted));
}


@override
int get hashCode {
    return Object.hash(runtimeType,contact,latest,unread,pinned,folder,muted);
}

@override
String toString() {
    return 'ThreadRow(contact: $contact, latest: $latest, unread: $unread, pinned: $pinned, folder: $folder, muted: $muted)';
}


}

/// @nodoc
abstract mixin class _$ThreadRowCopyWith<$Res> implements $ThreadRowCopyWith<$Res> {
  factory _$ThreadRowCopyWith(_ThreadRow value, $Res Function(_ThreadRow) _then) = __$ThreadRowCopyWithImpl;
@override @useResult
$Res call({
 Contact contact, Event latest, int unread, bool pinned, Folder folder, bool muted
});


@override $ContactCopyWith<$Res> get contact;@override $EventCopyWith<$Res> get latest;

}
/// @nodoc
class __$ThreadRowCopyWithImpl<$Res>
    implements _$ThreadRowCopyWith<$Res> {
  __$ThreadRowCopyWithImpl(this._self, this._then);

  final _ThreadRow _self;
  final $Res Function(_ThreadRow) _then;

/// Create a copy of ThreadRow
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? contact = null,Object? latest = null,Object? unread = null,Object? pinned = null,Object? folder = null,Object? muted = null,}) {
  return _then(_ThreadRow(
contact: null == contact ? _self.contact : contact // ignore: cast_nullable_to_non_nullable
as Contact,latest: null == latest ? _self.latest : latest // ignore: cast_nullable_to_non_nullable
as Event,unread: null == unread ? _self.unread : unread // ignore: cast_nullable_to_non_nullable
as int,pinned: null == pinned ? _self.pinned : pinned // ignore: cast_nullable_to_non_nullable
as bool,folder: null == folder ? _self.folder : folder // ignore: cast_nullable_to_non_nullable
as Folder,muted: null == muted ? _self.muted : muted // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}

/// Create a copy of ThreadRow
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$ContactCopyWith<$Res> get contact {
  
  return $ContactCopyWith<$Res>(_self.contact, (value) {
    return _then(_self.copyWith(contact: value));
  });
}/// Create a copy of ThreadRow
/// with the given fields replaced by the non-null parameter values.
@override
@pragma('vm:prefer-inline')
$EventCopyWith<$Res> get latest {
  
  return $EventCopyWith<$Res>(_self.latest, (value) {
    return _then(_self.copyWith(latest: value));
  });
}
}

// dart format on
