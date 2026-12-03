import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// KDF's SDK has no per-request HTTP timeout. A fee preview can be abandoned
/// without changing any order or payment, so own its socket and close it on
/// expiry. The RPC password only goes to the engine's loopback listener.
Future<Map<String, dynamic>> readKdfFeePreimage(
  Map<String, dynamic> payload, {
  required int port,
  Duration timeout = const Duration(seconds: 8),
}) async {
  if (payload['method'] != 'trade_preimage') {
    throw ArgumentError('Only a read-only fee preview is allowed.');
  }
  return _readWithTimeout(payload, port, timeout);
}

/// Status reads can be repeated safely because they never forget the task.
Future<Map<String, dynamic>> readKdfArrrActivationStatus(
  Map<String, dynamic> payload, {
  required int port,
}) {
  if (payload['method'] != 'task::enable_z_coin::status' ||
      (payload['params'] as Map?)?['forget_if_finished'] != false) {
    throw ArgumentError(
      'Only a read-only activation status request is allowed.',
    );
  }
  return _readWithTimeout(payload, port, const Duration(seconds: 8));
}

Future<Map<String, dynamic>> _readWithTimeout(
  Map<String, dynamic> payload,
  int port,
  Duration timeout,
) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 2)
    ..findProxy = (_) => 'DIRECT';
  try {
    return await _read(client, port, payload).timeout(timeout);
  } finally {
    client.close(force: true);
  }
}

Future<Map<String, dynamic>> _read(
  HttpClient client,
  int port,
  Map<String, dynamic> payload,
) async {
  final request = await client.postUrl(Uri.http('127.0.0.1:$port', '/'));
  request.followRedirects = false;
  request.headers.contentType = ContentType.json;
  request.write(jsonEncode(payload));
  final response = await request.close();
  final status = response.statusCode;
  if (status != HttpStatus.ok && (status < 400 || status >= 600)) {
    throw const FormatException('Unexpected local KDF response.');
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response) {
    if (bytes.length + chunk.length > 128 * 1024) {
      throw const FormatException('The local KDF response is too large.');
    }
    bytes.add(chunk);
  }
  final Object? result;
  try {
    result = jsonDecode(utf8.decode(bytes.takeBytes()));
  } on FormatException {
    throw const FormatException('The local KDF response was not JSON.');
  }
  if (result is! Map<String, dynamic> ||
      status != HttpStatus.ok &&
          result['error_type'] == null &&
          result['error'] == null &&
          result['error_data'] == null) {
    throw const FormatException('Invalid local KDF response.');
  }
  return result;
}
