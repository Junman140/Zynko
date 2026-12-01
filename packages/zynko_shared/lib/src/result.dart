/// A value returned by an operation that can fail for an expected reason.
sealed class ZynkoResult<T> {
  const ZynkoResult();

  const factory ZynkoResult.success(T value) = ZynkoSuccess<T>;
  const factory ZynkoResult.failure(ZynkoFailure failure) =
      ZynkoFailureResult<T>;

  R fold<R>({
    required R Function(T value) success,
    required R Function(ZynkoFailure failure) failure,
  });
}

final class ZynkoSuccess<T> extends ZynkoResult<T> {
  const ZynkoSuccess(this.value);

  final T value;

  @override
  R fold<R>({
    required R Function(T value) success,
    required R Function(ZynkoFailure failure) failure,
  }) => success(value);
}

final class ZynkoFailureResult<T> extends ZynkoResult<T> {
  const ZynkoFailureResult(this.failure);

  final ZynkoFailure failure;

  @override
  R fold<R>({
    required R Function(T value) success,
    required R Function(ZynkoFailure failure) failure,
  }) => failure(this.failure);
}

/// A safe, user-displayable failure description with a stable machine code.
final class ZynkoFailure {
  const ZynkoFailure({required this.code, required this.message});

  final String code;
  final String message;
}
