/// Shared contract for typed domain and infrastructure HTTP exceptions mapped
/// centrally by `apiMiddleware` to structured `ApiErrorEnvelope` responses.
abstract interface class ApiHttpException implements Exception {
  int get statusCode;
  String get code;
  String get message;
  Map<String, Object?>? get details;
}
