/// One place for every API setting, so no URL is typed twice.
class ApiConfig {
  const ApiConfig._();

  /// DummyJSON test server (free, no API key).
  static const String baseUrl = 'https://dummyjson.com';

  /// Every request is cancelled after this many seconds.
  static const Duration timeout = Duration(seconds: 10);

  /// Rows fetched per list page.
  static const int pageSize = 10;
}
