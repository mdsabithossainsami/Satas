// Opens .zip files. No other program is needed. Pure Dart.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Unpacks [zip] into [to]. Files that may be run stay so. Throws when the archive is damaged.
void unzip(File zip, Directory to) {
  final b = zip.readAsBytesSync(), d = ByteData.sublistView(b);
  // the list of contents stands at the end
  var e = b.length - 22;
  while (e >= 0 && d.getUint32(e, Endian.little) != 0x06054b50) {
    e--;
  }
  if (e < 0) throw const FormatException('This is not a zip file');
  final n = d.getUint16(e + 10, Endian.little);
  var at = d.getUint32(e + 16, Endian.little);
  final root = to.absolute.path;
  for (var i = 0; i < n; i++) {
    if (d.getUint32(at, Endian.little) != 0x02014b50) throw const FormatException('The zip file is damaged');
    final how = d.getUint16(at + 10, Endian.little), crc = d.getUint32(at + 16, Endian.little), packed = d.getUint32(at + 20, Endian.little), size = d.getUint32(at + 24, Endian.little);
    final nameLen = d.getUint16(at + 28, Endian.little), more = d.getUint16(at + 30, Endian.little) + d.getUint16(at + 32, Endian.little);
    final mode = d.getUint32(at + 38, Endian.little) >> 16, start = d.getUint32(at + 42, Endian.little);
    final name = utf8.decode(b.sublist(at + 46, at + 46 + nameLen), allowMalformed: true);
    at += 46 + nameLen + more;
    if (name.startsWith('/') || name.split(RegExp(r'[\\/]')).contains('..')) throw const FormatException('The zip file wants to write outside its folder');
    if (name.endsWith('/')) {
      Directory('$root/$name').createSync(recursive: true);
      continue;
    }
    final from = start + 30 + d.getUint16(start + 26, Endian.little) + d.getUint16(start + 28, Endian.little);
    final raw = Uint8List.sublistView(b, from, from + packed);
    final data = switch (how) { 0 => raw, 8 => Uint8List.fromList(ZLibDecoder(raw: true).convert(raw)), _ => throw FormatException('The zip file uses a packing Satas does not know ($how)') };
    if (data.length != size || _crc(data) != crc) throw const FormatException('The zip file is damaged');
    final f = File('$root/$name')..parent.createSync(recursive: true);
    f.writeAsBytesSync(data, flush: true);
    if (mode & 0x49 != 0) makeRunnable(f.path);
  }
}

final List<int> _table = [
  for (var n = 0; n < 256; n++)
    () {
      var c = n;
      for (var k = 0; k < 8; k++) {
        c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
      }
      return c;
    }(),
];

int _crc(Uint8List d) {
  var c = 0xFFFFFFFF;
  for (final x in d) {
    c = _table[(c ^ x) & 0xFF] ^ (c >> 8);
  }
  return c ^ 0xFFFFFFFF;
}

/// Lets a file be started as a program.
void makeRunnable(String path) => Process.runSync('/bin/chmod', ['755', path]);

/// Unpacks a .tar.gz / .tar.xz with the tar of macOS. Null when it worked.
Future<String?> untar(String archive, String to) async {
  try {
    final r = await Process.run('/usr/bin/tar', ['-xf', archive, '-C', to, '--no-same-owner']);
    return r.exitCode == 0 ? null : '${r.stderr}'.trim().split('\n').last;
  } catch (e) {
    return '$e';
  }
}
