// LocalSend's heavy work (encryption and the disk) away from the window: several workers side by side, so the app
// stays smooth and a transfer uses more than one processor core.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../core/sha256.dart';

SecurityContext? tlsOf(Uint8List? crt, String key) => crt == null
    ? null
    : (SecurityContext(withTrustedRoots: false)
      ..useCertificateChainBytes(crt)
      ..usePrivateKeyBytes(utf8.encode(key)));

/// One receiving worker. Small questions go to the app and its answer goes back; files are written here.
Future<void> receiveWorker((SendPort, Uint8List?, String, int) a) async {
  final (app, crt, key, port) = a;
  final tls = tlsOf(crt, key);
  final HttpServer server;
  try {
    server = tls != null ? await HttpServer.bindSecure(InternetAddress.anyIPv4, port, tls, shared: true) : await HttpServer.bind(InternetAddress.anyIPv4, port, shared: true);
  } catch (e) {
    app.send(['failed', '$e']);
    return;
  }
  Future<List> ask(List q) async {
    final p = ReceivePort();
    app.send([...q, p.sendPort]);
    return await p.first as List;
  }

  final stop = ReceivePort();
  app.send(['ready', stop.sendPort]);
  stop.listen((_) async {
    stop.close();
    await server.close(force: true);
    Isolate.exit();
  });

  server.listen((r) async {
    Future<void> answer(int status, [String? body]) async {
      r.response.statusCode = status;
      if (body != null) {
        r.response.headers.contentType = ContentType.json;
        r.response.write(body);
      }
      await r.response.close();
    }

    try {
      final ip = r.connectionInfo?.remoteAddress.address ?? '';
      if (!r.uri.path.endsWith('/upload')) {
        if (r.contentLength > 32 << 20) return await answer(413);
        final x = await ask(['ask', r.uri.toString(), ip, await utf8.decodeStream(r)]);
        return await answer(x[0] as int, x[1] as String?);
      }
      final q = r.uri.queryParameters;
      final x = await ask(['file', q['sessionId'], q['fileId'], q['token']]);
      if (x[0] != 200) return await answer(x[0] as int);
      final id = [q['sessionId'], q['fileId']];
      final tmp = File(x[1] as String), size = x[2] as int;
      RandomAccessFile? out;
      var n = 0, told = 0;
      final sw = Stopwatch()..start();
      try {
        tmp.parent.createSync(recursive: true);
        out = await tmp.open(mode: FileMode.write);
        final box = BytesBuilder(copy: false);
        await for (final chunk in r) {
          box.add(chunk);
          n += chunk.length;
          // the sender waits when the disk is slower than the Wi-Fi
          if (box.length >= 1 << 20) await out.writeFrom(box.takeBytes());
          if (sw.elapsedMilliseconds > 120) {
            sw.reset();
            app.send(['got', ...id, n - told]);
            told = n;
          }
        }
        if (box.isNotEmpty) await out.writeFrom(box.takeBytes());
        await out.close();
        out = null;
        if (size > 0 && n != size) throw 'The connection broke before the file was whole';
        final y = await ask(['whole', ...id, n - told]);
        return await answer(y[0] as int);
      } catch (e) {
        await out?.close().catchError((_) {});
        if (tmp.existsSync()) tmp.deleteSync();
        app.send(['broke', ...id, told, '$e']);
        rethrow;
      }
    } catch (_) {
      try {
        await answer(500);
      } catch (_) {}
    }
  }, onError: (_) {});
}

/// Sends files, one after the other, taking the next one from the app each time.
Future<void> sendWorker((SendPort, Uint8List?, String, String, Set<String>) a) async {
  final (app, crt, key, base, prints) = a;
  final c = HttpClient(context: tlsOf(crt, key))
    ..connectionTimeout = const Duration(seconds: 6)
    ..badCertificateCallback = ((cert, _, _) => prints.isEmpty || prints.contains(sha256Hex(cert.der)));
  final inbox = ReceivePort();
  app.send(['next', inbox.sendPort]);
  inbox.listen((m) async {
    if (m == 'stop') {
      inbox.close();
      c.close(force: true);
      return;
    }
    final [int i, String path, int size, String type, String query] = m as List;
    var told = 0;
    try {
      final q = await c.postUrl(Uri.parse('$base/upload?$query'));
      q.headers.contentType = ContentType.parse(type);
      q.contentLength = size;
      q.bufferOutput = false;
      final sw = Stopwatch()..start();
      var n = 0;
      Stream<List<int>> read() async* {
        final f = await File(path).open();
        try {
          while (n < size) {
            final b = await f.read(256 << 10);
            if (b.isEmpty) break;
            n += b.length;
            yield b;
            if (sw.elapsedMilliseconds > 120) {
              sw.reset();
              app.send(['sent', i, n - told]);
              told = n;
            }
          }
        } finally {
          await f.close();
        }
      }

      await q.addStream(read());
      final r = await q.close();
      await r.drain<void>();
      if (r.statusCode != 200) throw 'The other device said ${r.statusCode}';
      app.send(['sent', i, n - told]);
      app.send(['ok', i, inbox.sendPort]);
    } catch (e) {
      app.send(['no', i, told, '$e', inbox.sendPort]);
    }
  });
}
