import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../core/api_config.dart';
import '../core/api_exception.dart';

/// All DummyJSON network calls live here.
/// Returns raw Maps; turning them into Contact objects is the repository's job.
class ApiService {
  ApiService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// GET /users?limit=10&skip=0 — one page of users.
  Future<List<Map<String, dynamic>>> fetchUsers({
    int limit = ApiConfig.pageSize,
    int skip = 0,
  }) async {
    final uri = Uri.parse('${ApiConfig.baseUrl}/users?limit=$limit&skip=$skip');
    final json = await _getJson(uri);
    return _usersFrom(json);
  }

  /// GET /users/search?q=...&limit=&skip= — users matching the query text.
  Future<List<Map<String, dynamic>>> searchUsers({
    required String query,
    int limit = ApiConfig.pageSize,
    int skip = 0,
  }) async {
    // Uri.replace encodes q, so spaces and symbols are safe in the URL.
    final uri = Uri.parse('${ApiConfig.baseUrl}/users/search').replace(
      queryParameters: {
        'q': query,
        'limit': '$limit',
        'skip': '$skip',
      },
    );
    final json = await _getJson(uri);
    return _usersFrom(json);
  }

  /// GET /users/{id} — raw details of one user.
  Future<Map<String, dynamic>> fetchContact(int id) async {
    final uri = Uri.parse('${ApiConfig.baseUrl}/users/$id');
    return _getJson(uri);
  }

  /// Both list endpoints wrap their rows in a "users" list.
  List<Map<String, dynamic>> _usersFrom(Map<String, dynamic> json) {
    final users = json['users'];
    if (users is! List) {
      throw const ApiException(
        kind: ApiExceptionKind.parse,
        message: 'Response did not contain a users list.',
      );
    }

    final result = <Map<String, dynamic>>[];
    for (final item in users) {
      if (item is! Map) {
        throw const ApiException(
          kind: ApiExceptionKind.parse,
          message: 'A user row was not a JSON object.',
        );
      }
      result.add(Map<String, dynamic>.from(item));
    }
    return result;
  }

  /// Shared GET + timeout + typed error translation for every call.
  Future<Map<String, dynamic>> _getJson(Uri uri) async {
    try {
      final response = await _client.get(uri).timeout(ApiConfig.timeout);

      // Anything other than 200 is a server-side failure.
      if (response.statusCode != 200) {
        throw ApiException(
          kind: ApiExceptionKind.server,
          message: 'Server replied with ${response.statusCode}.',
          statusCode: response.statusCode,
        );
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map) {
        throw const ApiException(
          kind: ApiExceptionKind.parse,
          message: 'Expected a JSON object.',
        );
      }
      return Map<String, dynamic>.from(decoded);
    } on ApiException {
      // Already typed above — pass it on unchanged.
      rethrow;
    } on SocketException {
      throw const ApiException(
        kind: ApiExceptionKind.network,
        message: 'No internet connection.',
      );
    } on http.ClientException {
      throw const ApiException(
        kind: ApiExceptionKind.network,
        message: 'Network request failed.',
      );
    } on TimeoutException {
      throw ApiException(
        kind: ApiExceptionKind.timeout,
        message:
            'Request took longer than ${ApiConfig.timeout.inSeconds} seconds.',
      );
    } on FormatException {
      throw const ApiException(
        kind: ApiExceptionKind.parse,
        message: 'Server sent invalid JSON.',
      );
    }
  }
}
