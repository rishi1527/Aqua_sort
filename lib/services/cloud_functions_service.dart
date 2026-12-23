import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../config/release_config.dart';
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

/// Structured response from invoking a Cloud Function or offline stub.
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

  bool get isConfirmedSuccess =>
      status == FunctionCallStatus.success ||
      status == FunctionCallStatus.alreadyProcessed;
}

/// Pure-Dart HTTP-shaped response used by offline transport tests without `package:http`.
@immutable
class CallableHttpResponse {
  final String body;
  final int statusCode;
  final Map<String, String> headers;

  const CallableHttpResponse(
    this.body,
    this.statusCode, {
    this.headers = const {},
  });
}

/// Abstract transport interface allowing unit tests to exercise retry,
/// idempotency, and auth-refresh handling without network packages.
abstract class CallableTransport {
  Future<CallableHttpResponse> post({
    required Uri uri,
    required Map<String, String> headers,
    required String body,
  });
}

/// Default Offline V1 transport that never opens sockets or uses `package:http`.
class OfflineCallableTransport implements CallableTransport {
  @override
  Future<CallableHttpResponse> post({
    required Uri uri,
    required Map<String, String> headers,
    required String body,
  }) async {
    return CallableHttpResponse(
      jsonEncode({
        'error': {
          'status': 'UNAVAILABLE',
          'message': 'Online sync is disabled in Offline V1.',
        },
      }),
      503,
    );
  }
}

/// Pure-Dart offline implementation of CloudFunctionsService.
///
/// Production V1 never invokes network endpoints; test suites may inject a
/// mock [CallableTransport] to verify sync queue protocol logic offline.
class CloudFunctionsService {
  static final CloudFunctionsService instance =
      CloudFunctionsService._internal();

  factory CloudFunctionsService() => instance;

  CloudFunctionsService._internal();

  static const String region = 'asia-south1';
  static const String projectId = 'aquasort-2b1b9';
  static const String baseUrl = 'offline://aquasort-v1';

  AuthService _auth = AuthService.instance;
  CallableTransport _transport = OfflineCallableTransport();

  bool get isUsingDefaultHttpTransport => _transport is OfflineCallableTransport;

  static bool isHistoricalMigrationEnabled = false;

  @visibleForTesting
  void setAuthServiceForTesting(AuthService auth) {
    _auth = auth;
  }

  @visibleForTesting
  void setTransportForTesting(CallableTransport transport) {
    _transport = transport;
  }

  Future<FunctionCallResult> call(
    String functionName,
    Map<String, dynamic> data, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (!ReleaseConfig.enableOnlineSync && isUsingDefaultHttpTransport) {
      return const FunctionCallResult(
        status: FunctionCallStatus.transientError,
        errorMessage: 'Online sync is disabled in V1.',
      );
    }

    final uri = Uri(scheme: 'offline', path: '/$functionName');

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

  FunctionCallResult _parseResponse(
    String functionName,
    CallableHttpResponse response,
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

    if (statusCode == 200) {
      final resultData = jsonBody['result'];
      final Map<String, dynamic> dataMap = resultData is Map<String, dynamic>
          ? resultData
          : (jsonBody['data'] is Map<String, dynamic>
              ? jsonBody['data'] as Map<String, dynamic>
              : {});

      final alreadyRewarded = dataMap['alreadyRewarded'] == true;
      final alreadyMigrated = dataMap['message'] == 'ALREADY_MIGRATED';

      if (alreadyRewarded || alreadyMigrated) {
        return FunctionCallResult(
          status: FunctionCallStatus.alreadyProcessed,
          data: dataMap,
          statusCode: statusCode,
        );
      }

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

      if (dataMap['success'] == true ||
          (resultData != null && resultData is Map && resultData.isNotEmpty)) {
        return FunctionCallResult(
          status: FunctionCallStatus.success,
          data: dataMap,
          statusCode: statusCode,
        );
      }

      return FunctionCallResult(
        status: FunctionCallStatus.permanentError,
        data: dataMap,
        errorMessage: 'Response missing verified success confirmation.',
        statusCode: statusCode,
      );
    }

    final errorObj = jsonBody['error'];
    String? statusString;
    String? errorMessage;

    if (errorObj is Map<String, dynamic>) {
      statusString = errorObj['status']?.toString();
      errorMessage = errorObj['message']?.toString();
    } else {
      errorMessage = response.body;
    }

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

    if (statusCode >= 500 || statusString == 'UNAVAILABLE') {
      return FunctionCallResult(
        status: FunctionCallStatus.transientError,
        errorMessage: errorMessage ?? 'Server error ($statusCode)',
        statusCode: statusCode,
      );
    }

    return FunctionCallResult(
      status: FunctionCallStatus.permanentError,
      errorMessage: errorMessage ?? 'Client error ($statusCode)',
      statusCode: statusCode,
    );
  }
}
