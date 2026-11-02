// dart format width=80
// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'client.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$HubEvent {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is HubEvent);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'HubEvent()';
}


}

/// @nodoc
class $HubEventCopyWith<$Res>  {
$HubEventCopyWith(HubEvent _, $Res Function(HubEvent) __);
}


/// @nodoc


class HubEvent_Connected extends HubEvent {
  const HubEvent_Connected(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is HubEvent_Connected);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'HubEvent.connected()';
}


}




/// @nodoc


class HubEvent_Disconnected extends HubEvent {
  const HubEvent_Disconnected({required this.reason}): super._();
  

 final  String reason;

/// Create a copy of HubEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$HubEvent_DisconnectedCopyWith<HubEvent_Disconnected> get copyWith => _$HubEvent_DisconnectedCopyWithImpl<HubEvent_Disconnected>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is HubEvent_Disconnected&&(identical(other.reason, reason) || other.reason == reason));
}


@override
int get hashCode => Object.hash(runtimeType,reason);

@override
String toString() {
  return 'HubEvent.disconnected(reason: $reason)';
}


}

/// @nodoc
abstract mixin class $HubEvent_DisconnectedCopyWith<$Res> implements $HubEventCopyWith<$Res> {
  factory $HubEvent_DisconnectedCopyWith(HubEvent_Disconnected value, $Res Function(HubEvent_Disconnected) _then) = _$HubEvent_DisconnectedCopyWithImpl;
@useResult
$Res call({
 String reason
});




}
/// @nodoc
class _$HubEvent_DisconnectedCopyWithImpl<$Res>
    implements $HubEvent_DisconnectedCopyWith<$Res> {
  _$HubEvent_DisconnectedCopyWithImpl(this._self, this._then);

  final HubEvent_Disconnected _self;
  final $Res Function(HubEvent_Disconnected) _then;

/// Create a copy of HubEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? reason = null,}) {
  return _then(HubEvent_Disconnected(
reason: null == reason ? _self.reason : reason // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class HubEvent_StateSync extends HubEvent {
  const HubEvent_StateSync({required this.stateJson}): super._();
  

 final  String stateJson;

/// Create a copy of HubEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$HubEvent_StateSyncCopyWith<HubEvent_StateSync> get copyWith => _$HubEvent_StateSyncCopyWithImpl<HubEvent_StateSync>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is HubEvent_StateSync&&(identical(other.stateJson, stateJson) || other.stateJson == stateJson));
}


@override
int get hashCode => Object.hash(runtimeType,stateJson);

@override
String toString() {
  return 'HubEvent.stateSync(stateJson: $stateJson)';
}


}

/// @nodoc
abstract mixin class $HubEvent_StateSyncCopyWith<$Res> implements $HubEventCopyWith<$Res> {
  factory $HubEvent_StateSyncCopyWith(HubEvent_StateSync value, $Res Function(HubEvent_StateSync) _then) = _$HubEvent_StateSyncCopyWithImpl;
@useResult
$Res call({
 String stateJson
});




}
/// @nodoc
class _$HubEvent_StateSyncCopyWithImpl<$Res>
    implements $HubEvent_StateSyncCopyWith<$Res> {
  _$HubEvent_StateSyncCopyWithImpl(this._self, this._then);

  final HubEvent_StateSync _self;
  final $Res Function(HubEvent_StateSync) _then;

/// Create a copy of HubEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? stateJson = null,}) {
  return _then(HubEvent_StateSync(
stateJson: null == stateJson ? _self.stateJson : stateJson // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class HubEvent_Message extends HubEvent {
  const HubEvent_Message({required this.json}): super._();
  

 final  String json;

/// Create a copy of HubEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$HubEvent_MessageCopyWith<HubEvent_Message> get copyWith => _$HubEvent_MessageCopyWithImpl<HubEvent_Message>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is HubEvent_Message&&(identical(other.json, json) || other.json == json));
}


@override
int get hashCode => Object.hash(runtimeType,json);

@override
String toString() {
  return 'HubEvent.message(json: $json)';
}


}

/// @nodoc
abstract mixin class $HubEvent_MessageCopyWith<$Res> implements $HubEventCopyWith<$Res> {
  factory $HubEvent_MessageCopyWith(HubEvent_Message value, $Res Function(HubEvent_Message) _then) = _$HubEvent_MessageCopyWithImpl;
@useResult
$Res call({
 String json
});




}
/// @nodoc
class _$HubEvent_MessageCopyWithImpl<$Res>
    implements $HubEvent_MessageCopyWith<$Res> {
  _$HubEvent_MessageCopyWithImpl(this._self, this._then);

  final HubEvent_Message _self;
  final $Res Function(HubEvent_Message) _then;

/// Create a copy of HubEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? json = null,}) {
  return _then(HubEvent_Message(
json: null == json ? _self.json : json // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class HubEvent_Thumbnail extends HubEvent {
  const HubEvent_Thumbnail({required this.data}): super._();
  

 final  Uint8List data;

/// Create a copy of HubEvent
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$HubEvent_ThumbnailCopyWith<HubEvent_Thumbnail> get copyWith => _$HubEvent_ThumbnailCopyWithImpl<HubEvent_Thumbnail>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is HubEvent_Thumbnail&&const DeepCollectionEquality().equals(other.data, data));
}


@override
int get hashCode => Object.hash(runtimeType,const DeepCollectionEquality().hash(data));

@override
String toString() {
  return 'HubEvent.thumbnail(data: $data)';
}


}

/// @nodoc
abstract mixin class $HubEvent_ThumbnailCopyWith<$Res> implements $HubEventCopyWith<$Res> {
  factory $HubEvent_ThumbnailCopyWith(HubEvent_Thumbnail value, $Res Function(HubEvent_Thumbnail) _then) = _$HubEvent_ThumbnailCopyWithImpl;
@useResult
$Res call({
 Uint8List data
});




}
/// @nodoc
class _$HubEvent_ThumbnailCopyWithImpl<$Res>
    implements $HubEvent_ThumbnailCopyWith<$Res> {
  _$HubEvent_ThumbnailCopyWithImpl(this._self, this._then);

  final HubEvent_Thumbnail _self;
  final $Res Function(HubEvent_Thumbnail) _then;

/// Create a copy of HubEvent
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? data = null,}) {
  return _then(HubEvent_Thumbnail(
data: null == data ? _self.data : data // ignore: cast_nullable_to_non_nullable
as Uint8List,
  ));
}


}

// dart format on
