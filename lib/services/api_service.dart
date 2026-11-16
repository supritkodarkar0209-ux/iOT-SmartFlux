
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class ApiException implements Exception {
  final String message;

  const ApiException(this.message);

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
    final uri = baseUri.resolve(path);

    try {
      debugPrint('SmartFlux GET: $uri');

      final response = await client
          .get(
            uri,
            headers: const {
              'Accept': 'application/json',
            },
          )
          .timeout(const Duration(seconds: 10));

      debugPrint('SmartFlux HTTP status: ${response.statusCode}');
      debugPrint('SmartFlux response: ${response.body}');

      if (response.statusCode < 200 ||
          response.statusCode >= 300) {
        throw ApiException(
          'Request failed with HTTP ${response.statusCode}.',
        );
      }

      return _decodeJson(response.body);
    } on TimeoutException {
      debugPrint('SmartFlux GET timeout: $uri');
      throw const ApiException(
        'Request timed out while contacting the ESP32.',
      );
    } on ApiException {
      rethrow;
    } catch (e) {
      debugPrint('SmartFlux GET error: $e');
      throw ApiException(
        'Could not connect to SmartFlux: $e',
      );
    }
  }

  Future<dynamic> postJson(
    String path,
    Map<String, dynamic> body,
  ) async {
    final uri = baseUri.resolve(path);

    try {
      debugPrint('SmartFlux POST: $uri');

      final response = await client
          .post(
            uri,
            headers: const {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 10));

      debugPrint('SmartFlux HTTP status: ${response.statusCode}');
      debugPrint('SmartFlux response: ${response.body}');

      if (response.statusCode < 200 ||
          response.statusCode >= 300) {
        throw ApiException(
          'Command failed with HTTP ${response.statusCode}.',
        );
      }

      return _decodeJson(response.body);
    } on TimeoutException {
      debugPrint('SmartFlux POST timeout: $uri');
      throw const ApiException(
        'Request timed out while contacting the ESP32.',
      );
    } on ApiException {
      rethrow;
    } catch (e) {
      debugPrint('SmartFlux POST error: $e');
      throw ApiException(
        'Could not send command: $e',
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
