import 'dart:convert';

import '../models/watch_trail.dart';
import '../utils/app_logger.dart';
import 'prefs_manager.dart';
import 'watch_trail_points_stub.dart'
    if (dart.library.io) 'watch_trail_points_io.dart';

/// Watch trails saved in the app. The index lives in preferences, the points
/// in files (preferences on web). Trails from every radio are kept forever.
class WatchTrailStore {
  static const String _indexKey = 'watch_trails_index';
  final WatchTrailPointFiles _files = WatchTrailPointFiles();

  List<SavedWatchTrail> loadIndex() {
    final raw = PrefsManager.instance.getString(_indexKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return [
        for (final v in decoded)
          if (v is Map<String, dynamic>) SavedWatchTrail.fromJson(v),
      ];
    } on Object catch (error) {
      appLogger.warn('Unreadable watch trail index: $error');
      return [];
    }
  }

  Future<void> saveIndex(List<SavedWatchTrail> trails) => PrefsManager.instance
      .setString(_indexKey, jsonEncode([for (final t in trails) t.toJson()]));

  Future<List<WatchTrailPoint>> loadPoints(String key) async {
    final bytes = await _files.read(key);
    return bytes == null ? [] : decodeWatchTrailPoints(bytes);
  }

  Future<void> savePoints(String key, List<WatchTrailPoint> points) =>
      _files.write(key, encodeWatchTrailPoints(points));

  Future<void> deletePoints(String key) => _files.delete(key);

  static const String _showOnMapKey = 'watch_trails_show_on_map';

  bool get showOnMap => PrefsManager.instance.getBool(_showOnMapKey) ?? true;

  Future<void> setShowOnMap(bool value) =>
      PrefsManager.instance.setBool(_showOnMapKey, value);
}
