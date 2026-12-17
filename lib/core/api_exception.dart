/// The four kinds of failure the API layer can report.
enum ApiExceptionKind { network, timeout, server, parse }

/// Typed error thrown by ApiService; callers switch on [kind].
class ApiException implements Exception {
  const ApiException({
    required this.kind,
    required this.message,
    this.statusCode,
  });

  /// Which group the failure belongs to.
  final ApiExceptionKind kind;

  /// Short human-readable description for logs and error states.
  final String message;

  /// HTTP status code; set only for [ApiExceptionKind.server].
  final int? statusCode;

  @override
  String toString() {
    final status = statusCode == null ? '' : ' (status $statusCode)';
    return 'ApiException(${kind.name}): $message$status';
  }
}
