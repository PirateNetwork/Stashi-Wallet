import 'dart:async';
import 'dart:io';

import 'package:pirate_wallet/core/swaps/kdf_local_read_rpc.dart';
import 'package:test/test.dart';

const _preview = {'method': 'trade_preimage', 'userpass': 'test-only'};

Future<HttpServer> _listener() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  return server;
}

void main() {
  test(
    'a hung response body expires and a later preview can succeed',
    () async {
      final server = await _listener();
      final entered = Completer<void>();
      var calls = 0;
      server.listen((request) async {
        if (++calls == 1) {
          request.response.bufferOutput = false;
          request.response.write('{');
          await request.response.flush();
          entered.complete();
          return;
        }
        request.response.write('{"result":{"fee":"0.01"}}');
        await request.response.close();
      });
      final timedOut = expectLater(
        readKdfFeePreimage(
          _preview,
          port: server.port,
          timeout: const Duration(milliseconds: 500),
        ),
        throwsA(isA<TimeoutException>()),
      );
      await entered.future;
      await timedOut;
      final result = await readKdfFeePreimage(_preview, port: server.port);
      expect(result['result'], {'fee': '0.01'});
      expect(calls, 2);
    },
  );

  test('structured KDF errors survive HTTP error status', () async {
    final server = await _listener();
    server.listen((request) async {
      request.response.statusCode = HttpStatus.badRequest;
      request.response.write(
        '{"error_type":"VolumeTooLow","error_data":{"threshold":"0.01"}}',
      );
      await request.response.close();
    });
    final result = await readKdfFeePreimage(_preview, port: server.port);
    expect(result['error_type'], 'VolumeTooLow');
    expect(result['error_data'], {'threshold': '0.01'});
  });

  test('a redirect cannot send the local RPC password elsewhere', () async {
    final server = await _listener();
    final redirected = await _listener();
    var redirectCount = 0;
    redirected.listen((request) async {
      redirectCount++;
      await request.response.close();
    });
    server.listen((request) async {
      await request.response.redirect(
        Uri.http('127.0.0.1:${redirected.port}', '/'),
        status: HttpStatus.temporaryRedirect,
      );
    });
    await expectLater(
      readKdfFeePreimage(_preview, port: server.port),
      throwsFormatException,
    );
    expect(redirectCount, 0);
  });
}
