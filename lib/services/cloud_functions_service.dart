import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'auth_service.dart';

/// Status classification of a Cloud Function execution.
enum FunctionCallStatus {
  /// The call succeeded and state was updated on the server.
  success,

  /// The call was already processed on the server (idempotent duplicate acknowledged).
  alreadyProcessed,

  /// Transient failure (offline, timeout, connection drop, 503). Retain for retry.
  transientError,

  /// Permanent failure (malformed payload, invalid argument, 400).
  permanentError,
}

/// Structured response from invoking a Firebase Cloud Function.
@immutable
class FunctionCallResult {
  final FunctionCallStatus status;
  final Map<String, dynamic>? data;
  final String? errorMessage;
  final int? statusCode;

  const FunctionCallResult({
    required this.status,
    this.data,
    this.errorMessage,
    this.statusCode,
  });

  /// True if the event was either successfully executed or confirmed as an
  /// idempotent duplicate by the server. In both cases, the event should be
  /// removed from the pending offline queue.
  bool get isConfirmedSuccess =>
      status == FunctionCallStatus.success ||
      status == FunctionCallStatus.alreadyProcessed;
}

/// Abstract transport interface allowing unit tests to simulate Cloud Functions
/// without real network requests or live deployments.
abstract class CallableTransport {
  Future<http.Response> post({
    required Uri uri,
    required Map<String, String> headers,
    required String body,
  });
}

/// Default HTTP transport using package:http.
class HttpCallableTransport implements CallableTransport {
  final http.Client _client;

  HttpCallableTransport([http.Client? client])
      : _client = client ?? http.Client();

  @override
  Future<http.Response> post({
    required Uri uri,
    required Map<String, String> headers,
    required String body,
  }) {
    return _client.post(uri, headers: headers, body: body);
  }
}

/// Client service managing communication with AquaSort Firebase Cloud Functions.
///
/// Features:
/// - Connects to region `asia-south1` for project `aquasort-2b1b9`.
/// - Adheres strictly to the Firebase Callable HTTPS protocol:
///     Request:  `POST https://<region>-<project>.cloudfunctions.net/<functionName>`
///     Headers:  `Content-Type: application/json`, `Authorization: Bearer <token>`
///     Body:     `{"data": {...}}`
///     Response: `{"result": {...}}` or `{"error": {"status": "...", "message": "..."}}`
/// - Idempotency recognition: Correctly interprets duplicate responses (e.g.,
///   alreadyRewarded = true, ALREADY_EXISTS, ALREADY_MIGRATED) as confirmed successes.
/// - Security gating: Disallows historical migration unless explicitly enabled.
class CloudFunctionsService {
  static final CloudFunctionsService instance =
      CloudFunctionsService._internal();

  factory CloudFunctionsService() => instance;

  CloudFunctionsService._internal();

  static const String region = 'asia-south1';
  static const String projectId = 'aquasort-2b1b9';
  static const String baseUrl =
      'https://$region-$projectId.cloudfunctions.net';

  AuthService _auth = AuthService.instance;
  CallableTransport _transport = HttpCallableTransport();

  /// SECURITY POLICY GATE:
  /// Historical level migration remains safely disabled by default until an
  /// approved cryptographic or server-verified trust policy is established.
  static bool isHistoricalMigrationEnabled = false;

  @visibleForTesting
  void setAuthServiceForTesting(AuthService auth) {
    _auth = auth;
  }

  @visibleForTesting
  void setTransportForTesting(CallableTransport transport) {
    _transport = transport;
  }

  /// Invokes a Firebase Callable Function by name with a structured data payload.
  Future<FunctionCallResult> call(
    String functionName,
    Map<String, dynamic> data, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final uri = Uri.parse('$baseUrl/$functionName');

    final headers = <String, String>{
      'Content-Type': 'application/json; charset=utf-8',
    };

    String? token;
    try {
      token = await _auth.getIdToken();
    } catch (e) {
      debugPrint('CloudFunctionsService: Failed to retrieve ID token: $e');
    }

    if (token == null || token.isEmpty) {
      return const FunctionCallResult(
        status: FunctionCallStatus.transientError,
        errorMessage:
            'Authentication token is not available yet. Will retry once authenticated.',
      );
    }

    headers['Authorization'] = 'Bearer $token';

    final body = jsonEncode({'data': data});

    try {
      var response = await _transport
          .post(uri: uri, headers: headers, body: body)
          .timeout(timeout);

      // If token was expired (401), attempt to refresh token once and retry
      if (response.statusCode == 401) {
        try {
          final refreshedToken = await _auth.getIdToken(forceRefresh: true);
          if (refreshedToken != null &&
              refreshedToken.isNotEmpty &&
              refreshedToken != token) {
            headers['Authorization'] = 'Bearer $refreshedToken';
            response = await _transport
                .post(uri: uri, headers: headers, body: body)
                .timeout(timeout);
          }
        } catch (e) {
          debugPrint('CloudFunctionsService: Token refresh retry failed: $e');
        }
      }

      return _parseResponse(functionName, response);
    } on SocketException catch (e) {
      return FunctionCallResult(
        status: FunctionCallStatus.transientError,
        errorMessage: 'Network unavailable: ${e.message}',
      );
    } on TimeoutException {
      return const FunctionCallResult(
        status: FunctionCallStatus.transientError,
        errorMessage: 'Request timed out. Server may be slow.',
      );
    } catch (e) {
      return FunctionCallResult(
        status: FunctionCallStatus.transientError,
        errorMessage: 'Transient transport exception: $e',
      );
    }
  }

  /// Parses the Firebase Callable protocol response.
  FunctionCallResult _parseResponse(
    String functionName,
    http.Response response,
  ) {
    final statusCode = response.statusCode;
    Map<String, dynamic> jsonBody = {};

    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        jsonBody = decoded;
      }
    } catch (_) {
      // Body not JSON
    }

    // 1. Success (HTTP 200 OK)
    if (statusCode == 200) {
      final resultData = jsonBody['result'];
      final Map<String, dynamic> dataMap = resultData is Map<String, dynamic>
          ? resultData
          : (jsonBody['data'] is Map<String, dynamic>
              ? jsonBody['data'] as Map<String, dynamic>
              : {});

      // 1. Check for business-level duplicate flags
      final alreadyRewarded = dataMap['alreadyRewarded'] == true;
      final alreadyMigrated = dataMap['message'] == 'ALREADY_MIGRATED';

      if (alreadyRewarded || alreadyMigrated) {
        return FunctionCallResult(
          status: FunctionCallStatus.alreadyProcessed,
          data: dataMap,
          statusCode: statusCode,
        );
      }

      // 2. Explicit success: false check (HTTP 200 alone must not mean success)
      if (dataMap.containsKey('success') && dataMap['success'] == false) {
        return FunctionCallResult(
          status: FunctionCallStatus.permanentError,
          data: dataMap,
          errorMessage: dataMap['error']?.toString() ??
              dataMap['message']?.toString() ??
              'Server returned success: false',
          statusCode: statusCode,
        );
      }

      // 3. Explicit success confirmation
      if (dataMap['success'] == true ||
          (resultData != null && resultData is Map && resultData.isNotEmpty)) {
        return FunctionCallResult(
          status: FunctionCallStatus.success,
          data: dataMap,
          statusCode: statusCode,
        );
      }

      // 4. Unexpected response structure without success confirmation
      return FunctionCallResult(
        status: FunctionCallStatus.permanentError,
        data: dataMap,
        errorMessage: 'Response missing verified success confirmation.',
        statusCode: statusCode,
      );
    }

    // 2. Error handling according to Firebase Callable spec
    final errorObj = jsonBody['error'];
    String? statusString;
    String? errorMessage;

    if (errorObj is Map<String, dynamic>) {
      statusString = errorObj['status']?.toString();
      errorMessage = errorObj['message']?.toString();
    } else {
      errorMessage = response.body;
    }

    // Idempotent duplicate detection (e.g. ALREADY_EXISTS on daily claim)
    if (statusString == 'ALREADY_EXISTS' ||
        statusCode == 409 ||
        (errorMessage != null &&
            errorMessage.contains('already been claimed'))) {
      return FunctionCallResult(
        status: FunctionCallStatus.alreadyProcessed,
        errorMessage: errorMessage,
        statusCode: statusCode,
      );
    }

    // Unauthenticated / token expired -> treat as transientError so retries are not exhausted
    if (statusCode == 401 ||
        statusString == 'UNAUTHENTICATED' ||
        (errorMessage != null &&
            errorMessage.contains('Player must be authenticated'))) {
      return FunctionCallResult(
        status: FunctionCallStatus.transientError,
        errorMessage: errorMessage ?? 'Unauthenticated or token expired.',
        statusCode: statusCode,
      );
    }

    // Transient server errors (500, 502, 503, 504, UNAVAILABLE)
    if (statusCode >= 500 || statusString == 'UNAVAILABLE') {
      return FunctionCallResult(
        status: FunctionCallStatus.transientError,
        errorMessage: errorMessage ?? 'Server error ($statusCode)',
        statusCode: statusCode,
      );
    }

    // Permanent client errors (400, INVALID_ARGUMENT, FAILED_PRECONDITION, etc.)
    return FunctionCallResult(
      status: FunctionCallStatus.permanentError,
      errorMessage: errorMessage ?? 'Client error ($statusCode)',
      statusCode: statusCode,
    );
  }
}
