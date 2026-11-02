// dart format width=80
// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'pairing.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;
/// @nodoc
mixin _$PairingStepError {





@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PairingStepError);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'PairingStepError()';
}


}

/// @nodoc
class $PairingStepErrorCopyWith<$Res>  {
$PairingStepErrorCopyWith(PairingStepError _, $Res Function(PairingStepError) __);
}


/// @nodoc


class PairingStepError_Locked extends PairingStepError {
  const PairingStepError_Locked({required this.retryAfterS}): super._();
  

 final  BigInt retryAfterS;

/// Create a copy of PairingStepError
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PairingStepError_LockedCopyWith<PairingStepError_Locked> get copyWith => _$PairingStepError_LockedCopyWithImpl<PairingStepError_Locked>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PairingStepError_Locked&&(identical(other.retryAfterS, retryAfterS) || other.retryAfterS == retryAfterS));
}


@override
int get hashCode => Object.hash(runtimeType,retryAfterS);

@override
String toString() {
  return 'PairingStepError.locked(retryAfterS: $retryAfterS)';
}


}

/// @nodoc
abstract mixin class $PairingStepError_LockedCopyWith<$Res> implements $PairingStepErrorCopyWith<$Res> {
  factory $PairingStepError_LockedCopyWith(PairingStepError_Locked value, $Res Function(PairingStepError_Locked) _then) = _$PairingStepError_LockedCopyWithImpl;
@useResult
$Res call({
 BigInt retryAfterS
});




}
/// @nodoc
class _$PairingStepError_LockedCopyWithImpl<$Res>
    implements $PairingStepError_LockedCopyWith<$Res> {
  _$PairingStepError_LockedCopyWithImpl(this._self, this._then);

  final PairingStepError_Locked _self;
  final $Res Function(PairingStepError_Locked) _then;

/// Create a copy of PairingStepError
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? retryAfterS = null,}) {
  return _then(PairingStepError_Locked(
retryAfterS: null == retryAfterS ? _self.retryAfterS : retryAfterS // ignore: cast_nullable_to_non_nullable
as BigInt,
  ));
}


}

/// @nodoc


class PairingStepError_Protocol extends PairingStepError {
  const PairingStepError_Protocol(this.field0): super._();
  

 final  String field0;

/// Create a copy of PairingStepError
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PairingStepError_ProtocolCopyWith<PairingStepError_Protocol> get copyWith => _$PairingStepError_ProtocolCopyWithImpl<PairingStepError_Protocol>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PairingStepError_Protocol&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'PairingStepError.protocol(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $PairingStepError_ProtocolCopyWith<$Res> implements $PairingStepErrorCopyWith<$Res> {
  factory $PairingStepError_ProtocolCopyWith(PairingStepError_Protocol value, $Res Function(PairingStepError_Protocol) _then) = _$PairingStepError_ProtocolCopyWithImpl;
@useResult
$Res call({
 String field0
});




}
/// @nodoc
class _$PairingStepError_ProtocolCopyWithImpl<$Res>
    implements $PairingStepError_ProtocolCopyWith<$Res> {
  _$PairingStepError_ProtocolCopyWithImpl(this._self, this._then);

  final PairingStepError_Protocol _self;
  final $Res Function(PairingStepError_Protocol) _then;

/// Create a copy of PairingStepError
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(PairingStepError_Protocol(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class PairingStepError_WrongConfirm extends PairingStepError {
  const PairingStepError_WrongConfirm(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PairingStepError_WrongConfirm);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'PairingStepError.wrongConfirm()';
}


}




/// @nodoc


class PairingStepError_Crypto extends PairingStepError {
  const PairingStepError_Crypto(this.field0): super._();
  

 final  String field0;

/// Create a copy of PairingStepError
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$PairingStepError_CryptoCopyWith<PairingStepError_Crypto> get copyWith => _$PairingStepError_CryptoCopyWithImpl<PairingStepError_Crypto>(this, _$identity);



@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PairingStepError_Crypto&&(identical(other.field0, field0) || other.field0 == field0));
}


@override
int get hashCode => Object.hash(runtimeType,field0);

@override
String toString() {
  return 'PairingStepError.crypto(field0: $field0)';
}


}

/// @nodoc
abstract mixin class $PairingStepError_CryptoCopyWith<$Res> implements $PairingStepErrorCopyWith<$Res> {
  factory $PairingStepError_CryptoCopyWith(PairingStepError_Crypto value, $Res Function(PairingStepError_Crypto) _then) = _$PairingStepError_CryptoCopyWithImpl;
@useResult
$Res call({
 String field0
});




}
/// @nodoc
class _$PairingStepError_CryptoCopyWithImpl<$Res>
    implements $PairingStepError_CryptoCopyWith<$Res> {
  _$PairingStepError_CryptoCopyWithImpl(this._self, this._then);

  final PairingStepError_Crypto _self;
  final $Res Function(PairingStepError_Crypto) _then;

/// Create a copy of PairingStepError
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') $Res call({Object? field0 = null,}) {
  return _then(PairingStepError_Crypto(
null == field0 ? _self.field0 : field0 // ignore: cast_nullable_to_non_nullable
as String,
  ));
}


}

/// @nodoc


class PairingStepError_NotStarted extends PairingStepError {
  const PairingStepError_NotStarted(): super._();
  






@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is PairingStepError_NotStarted);
}


@override
int get hashCode => runtimeType.hashCode;

@override
String toString() {
  return 'PairingStepError.notStarted()';
}


}




// dart format on
