import 'dart:convert';
import 'dart:typed_data';

import 'prefs_manager.dart';

/// Web: points as base64 in preferences.
class WatchTrailPointFiles {
  static const String _prefix = 'watch_trail_points_';

  Future<Uint8List?> read(String key) async {
    final raw = PrefsManager.instance.getString('$_prefix$key');
    return raw == null ? null : base64Decode(raw);
  }

  Future<void> write(String key, Uint8List bytes) =>
      PrefsManager.instance.setString('$_prefix$key', base64Encode(bytes));

  Future<void> delete(String key) =>
      PrefsManager.instance.remove('$_prefix$key');
}
