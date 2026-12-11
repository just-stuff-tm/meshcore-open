import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

/// Native: one binary file of 18-byte points per trail.
class WatchTrailPointFiles {
  Future<Directory> _dir() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/watch_trails');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  String _safe(String key) => key.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');

  Future<Uint8List?> read(String key) async {
    final file = File('${(await _dir()).path}/${_safe(key)}.bin');
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  Future<void> write(String key, Uint8List bytes) async {
    final file = File('${(await _dir()).path}/${_safe(key)}.bin');
    await file.writeAsBytes(bytes, flush: true);
  }

  Future<void> delete(String key) async {
    final file = File('${(await _dir()).path}/${_safe(key)}.bin');
    if (await file.exists()) await file.delete();
  }
}
