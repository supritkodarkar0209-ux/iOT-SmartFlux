import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class ApiException implements Exception {
  final String message;
  final int? statusCode;

  const ApiException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

class ApiService {
  final Uri baseUri;
  final http.Client client;

  ApiService(
    String baseUrl, {
    http.Client? client,
  })  : baseUri = Uri.parse(baseUrl),
        client = client ?? http.Client();

  Future<dynamic> getJson(String path) async {
    return _send('GET', path);
  }

  Future<dynamic> postJson(
    String path,
    Map<String, dynamic> body,
  ) async {
    return _send('POST', path, body: body);
  }

  Future<dynamic> putJson(
    String path,
    Map<String, dynamic> body,
  ) async {
    return _send('PUT', path, body: body);
  }

  Future<dynamic> deleteJson(String path) async {
    return _send('DELETE', path);
  }

  Future<dynamic> _send(
    String method,
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final uri = baseUri.resolve(path);
    final headers = <String, String>{
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json',
    };

    try {
      debugPrint('SmartFlux $method: $uri');

      final Future<http.Response> requestFuture = switch (method) {
        'GET' => client.get(uri, headers: headers),
        'POST' => client.post(uri, headers: headers, body: jsonEncode(body)),
        'PUT' => client.put(uri, headers: headers, body: jsonEncode(body)),
        'DELETE' => client.delete(uri, headers: headers),
        _ => throw ApiException('Unsupported HTTP method: $method'),
      };

      final response = await requestFuture.timeout(const Duration(seconds: 10));

      debugPrint('SmartFlux HTTP status: ${response.statusCode}');

      if (response.statusCode < 200 || response.statusCode >= 300) {
        String detail = 'Request failed with HTTP ${response.statusCode}.';
        try {
          final decoded = jsonDecode(response.body);
          if (decoded is Map<String, dynamic> && decoded['error'] != null) {
            detail = decoded['error'].toString();
          }
        } catch (_) {}
        throw ApiException(detail, statusCode: response.statusCode);
      }

      if (response.body.trim().isEmpty) {
        return <String, dynamic>{};
      }
      return _decodeJson(response.body);
    } on TimeoutException {
      debugPrint('SmartFlux $method timeout: $uri');
      throw const ApiException(
        'Request timed out while contacting SmartFlux.',
      );
    } on ApiException {
      rethrow;
    } catch (e) {
      debugPrint('SmartFlux $method error: $e');
      throw ApiException(
        'Could not connect to SmartFlux: $e',
      );
    }
  }

  dynamic _decodeJson(String body) {
    try {
      return jsonDecode(body);
    } catch (e) {
      debugPrint('SmartFlux JSON decoding error: $e');
      throw const ApiException(
        'The SmartFlux server returned invalid JSON.',
      );
    }
  }

  void dispose() {
    client.close();
  }
}
