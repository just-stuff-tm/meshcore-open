import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../connector/meshcore_connector.dart';
import '../connector/meshcore_protocol.dart';
import '../connector/pending_command_replies.dart';
import '../models/watch_trail.dart';
import '../storage/watch_trail_store.dart';
import '../utils/app_logger.dart';

/// Phase 2b private tracker (periodic position to a private channel or to
/// your own companion). Design only: off, and nothing in the app transmits.
const bool kWatchTrackerEnabled = false;

enum WatchTrailFavResult { ok, full, notOnFob, failed }

/// Breadcrumb trails of the T-Impulse Plus watch firmware: status and
/// controls, auto-sync of new trails into the app, favourites and upload.
/// Only active when the connected radio reports the `trail` custom var.
class WatchTrailService extends ChangeNotifier {
  WatchTrailService(this._connector, {WatchTrailStore? store})
    : _store = store ?? WatchTrailStore() {
    _connector.addListener(_onConnectorChanged);
  }

  final MeshCoreConnector _connector;
  final WatchTrailStore _store;
  Future<void> _chain = Future<void>.value();

  List<SavedWatchTrail>? _trails;
  WatchTrailStatus? _status;
  List<WatchTrailMeta> _fobTrails = const [];
  bool _probed = false;
  bool _supported = false;
  bool _syncing = false;
  int _syncDone = 0;
  int _syncTotal = 0;
  String? _lastError;
  bool? _showOnMap;
  final Map<String, List<LatLng>> _mapLines = {};
  bool _mapLoading = false;

  bool get supported => _supported && _connector.isConnected;
  WatchTrailStatus? get status => _status;
  List<WatchTrailMeta> get fobTrails => _fobTrails;
  bool get syncing => _syncing;
  double? get syncProgress =>
      _syncing && _syncTotal > 0 ? _syncDone / _syncTotal : null;
  String? get lastError => _lastError;

  /// Whether saved trails are drawn on the main map (default on).
  bool get showOnMap => _showOnMap ??= _store.showOnMap;

  Future<void> setShowOnMap(bool value) async {
    _showOnMap = value;
    notifyListeners();
    await _store.setShowOnMap(value);
  }

  /// Saved trails as map lines, keyed by trail key. Loads lazily and
  /// notifies when the points are in.
  Map<String, List<LatLng>> get mapLines {
    if (!_mapLoading && trails.any((t) => !_mapLines.containsKey(t.key))) {
      unawaited(_loadMapLines());
    }
    return _mapLines;
  }

  Future<void> _loadMapLines() async {
    _mapLoading = true;
    try {
      for (final t in trails) {
        if (_mapLines.containsKey(t.key)) continue;
        final points = await _store.loadPoints(t.key);
        _mapLines[t.key] = [
          for (final p in points) LatLng(p.latitude, p.longitude),
        ];
      }
    } on Object catch (error) {
      appLogger.warn('Trail map load failed: $error', tag: 'Trails');
    } finally {
      _mapLoading = false;
      notifyListeners();
    }
  }

  /// The saved trail the connected fob is backtracking along, if any.
  SavedWatchTrail? get followedTrail {
    final id = _status?.followId ?? 0;
    if (id == 0) return null;
    for (final t in trails) {
      final meta = onFob(t);
      if (meta != null && meta.id == id) return t;
    }
    return null;
  }

  List<SavedWatchTrail> get trails {
    final list = _trails ??= _store.loadIndex();
    return List.unmodifiable(
      list.toList()..sort((a, b) => b.startEpoch.compareTo(a.startEpoch)),
    );
  }

  String get _radioKey {
    final hex = _connector.selfPublicKeyHex;
    return hex.length > 10 ? hex.substring(0, 10) : hex;
  }

  void _onConnectorChanged() {
    if (!_connector.isConnected) {
      if (_probed || _supported) {
        _probed = false;
        _supported = false;
        _status = null;
        _fobTrails = const [];
        notifyListeners();
      }
      return;
    }
    final vars = _connector.currentCustomVars;
    if (_probed || vars == null) return;
    _probed = true;
    if (!vars.containsKey('trail')) return;
    unawaited(_probe());
  }

  Future<void> _probe() async {
    try {
      await refresh();
      _supported = _status != null;
      notifyListeners();
      if (_supported) await syncNew();
    } on Object catch (error) {
      appLogger.warn('Watch trails not available: $error', tag: 'Trails');
    }
  }

  Future<T> _serial<T>(Future<T> Function() op) {
    final run = _chain.then((_) => op());
    _chain = run.then((_) {}, onError: (_) {});
    return run;
  }

  static String _hex(Uint8List f) =>
      f.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ');

  Future<Uint8List> _query(Uint8List frame) async {
    final sub = frame[1];
    appLogger.info('> ${_hex(frame)}', tag: 'Trails', noNotify: true);
    final completer = Completer<Uint8List>();
    final subscription = _connector.receivedFrames.listen((f) {
      if (f.length >= 2 &&
          f[0] == respCodeWatchTrail &&
          f[1] == sub &&
          !completer.isCompleted) {
        completer.complete(f);
      }
    });
    try {
      await _connector.sendFrame(frame, waitForGenericAck: true);
      final reply = await completer.future.timeout(const Duration(seconds: 5));
      appLogger.info('< ${_hex(reply)}', tag: 'Trails', noNotify: true);
      return reply;
    } finally {
      await subscription.cancel();
    }
  }

  Future<void> _command(Uint8List frame) async {
    appLogger.info('> ${_hex(frame)}', tag: 'Trails', noNotify: true);
    try {
      await _connector.sendFrame(frame, waitForGenericAck: true);
      appLogger.info('< OK', tag: 'Trails', noNotify: true);
    } on Object catch (error) {
      appLogger.warn('< $error', tag: 'Trails', noNotify: true);
      rethrow;
    }
  }

  Future<void> refresh() => _serial(() async {
    final status = WatchTrailStatus.parse(
      await _query(buildWatchTrailStatusFrame()),
    );
    final list = <WatchTrailMeta>[];
    var start = 0;
    while (true) {
      final page = WatchTrailListPage.parse(
        await _query(buildWatchTrailListFrame(start)),
      );
      if (page == null || page.entries.isEmpty) break;
      list.addAll(page.entries);
      start += page.entries.length;
      if (start >= page.total) break;
    }
    _status = status;
    _fobTrails = list;
    notifyListeners();
  });

  /// Pulls every trail the fob has not marked synced, saves it, marks it.
  Future<int> syncNew() async {
    if (_syncing) return 0;
    await refresh();
    final pending = _fobTrails.where((m) => !m.synced && m.points > 0).toList();
    if (pending.isEmpty) return 0;
    _syncing = true;
    _syncTotal = pending.fold(0, (sum, m) => sum + m.points);
    _syncDone = 0;
    _lastError = null;
    notifyListeners();
    var pulled = 0;
    try {
      for (final meta in pending) {
        final points = await _pull(meta);
        await _saveFromFob(meta, points);
        if (!meta.recording) {
          await _serial(
            () => _command(buildWatchTrailSyncedFrame(meta.id, true)),
          );
        }
        pulled++;
      }
    } on Object catch (error) {
      _lastError = error.toString();
      appLogger.warn('Trail sync failed: $error', tag: 'Trails');
    } finally {
      _syncing = false;
      notifyListeners();
    }
    await refresh();
    return pulled;
  }

  Future<List<WatchTrailPoint>> _pull(WatchTrailMeta meta) async {
    final points = <WatchTrailPoint>[];
    var offset = 0;
    var total = meta.points;
    while (offset < total) {
      final chunk = await _serial(
        () async => WatchTrailChunk.parse(
          await _query(
            buildWatchTrailReadFrame(meta.id, offset, watchTrailPointsPerFrame),
          ),
        ),
      );
      if (chunk == null || chunk.points.isEmpty) break;
      points.addAll(chunk.points);
      offset += chunk.points.length;
      total = chunk.total;
      _syncDone += chunk.points.length;
      notifyListeners();
    }
    return points;
  }

  Future<void> _saveFromFob(
    WatchTrailMeta meta,
    List<WatchTrailPoint> points,
  ) async {
    final list = _trails ??= _store.loadIndex();
    final key = '$_radioKey-${meta.id}-${meta.startEpoch}';
    final existing = list.where((t) => t.key == key).firstOrNull;
    final trail =
        existing ??
        SavedWatchTrail(
          key: key,
          radioKey: _radioKey,
          fobId: meta.id,
          name: '',
          startEpoch: meta.startEpoch,
          endEpoch: meta.endEpoch,
          pointCount: 0,
          distanceM: 0,
        );
    if (trail.shortName.isEmpty) {
      try {
        final name = parseWatchTrailName(
          await _serial(() => _query(buildWatchTrailNameFrame(meta.id))),
        );
        if (name != null && name.isNotEmpty) {
          trail.shortName = name;
          if (trail.name.isEmpty) trail.name = name;
        }
      } on Object {
        // older firmware has no NAME subcommand
      }
    }
    trail
      ..endEpoch = points.isNotEmpty ? points.last.epoch : meta.endEpoch
      ..pointCount = points.length
      ..distanceM = watchTrailDistanceM(points)
      ..fav = meta.pinned || (existing?.fav ?? false);
    await _store.savePoints(key, points);
    _mapLines.remove(key);
    if (existing == null) list.add(trail);
    await _store.saveIndex(list);
  }

  Future<List<WatchTrailPoint>> loadPoints(SavedWatchTrail trail) =>
      _store.loadPoints(trail.key);

  /// The fob's copy of [trail], if the connected fob still has it.
  WatchTrailMeta? onFob(SavedWatchTrail trail) {
    if (!supported || trail.fobId == 0 || trail.radioKey != _radioKey) {
      return null;
    }
    return _fobTrails
        .where((m) => m.id == trail.fobId && m.startEpoch == trail.startEpoch)
        .firstOrNull;
  }

  /// Sets the app name and the fob's short name. Returns false when the
  /// fob did not take the short name (the app copy is still renamed).
  Future<bool> rename(
    SavedWatchTrail trail,
    String name, {
    String? shortName,
  }) async {
    trail.name = name.trim();
    trail.shortName = watchTrailShortName(shortName ?? trail.name);
    await _store.saveIndex(_trails ??= _store.loadIndex());
    notifyListeners();
    final meta = onFob(trail);
    if (meta == null) return true;
    try {
      await _serial(
        () => _command(buildWatchTrailRenameFrame(meta.id, trail.shortName)),
      );
      return true;
    } on Object catch (error) {
      appLogger.warn('Trail rename on fob failed: $error', tag: 'Trails');
      return false;
    }
  }

  Future<void> deleteLocal(SavedWatchTrail trail) async {
    final list = _trails ??= _store.loadIndex();
    list.removeWhere((t) => t.key == trail.key);
    _mapLines.remove(trail.key);
    await _store.deletePoints(trail.key);
    await _store.saveIndex(list);
    notifyListeners();
  }

  Future<void> deleteOnFob(SavedWatchTrail trail) async {
    final meta = onFob(trail);
    if (meta == null) return;
    await _serial(() => _command(buildWatchTrailDeleteFrame(meta.id)));
    await refresh();
  }

  Future<WatchTrailFavResult> setFav(SavedWatchTrail trail, bool fav) async {
    final meta = onFob(trail);
    if (meta != null) {
      try {
        await _serial(() => _command(buildWatchTrailFavFrame(meta.id, fav)));
      } on FirmwareCommandException catch (e) {
        return e.errCode == watchTrailErrFull
            ? WatchTrailFavResult.full
            : WatchTrailFavResult.failed;
      } on Object {
        return WatchTrailFavResult.failed;
      }
    }
    trail.fav = fav;
    await _store.saveIndex(_trails ??= _store.loadIndex());
    if (meta != null) await refresh();
    notifyListeners();
    return meta != null ? WatchTrailFavResult.ok : WatchTrailFavResult.notOnFob;
  }

  /// Uploads [trail] as a favourite. The fob backtracks from the last point
  /// to the first, so [followForward] reverses it to lead along the route
  /// in its recorded direction; otherwise it leads back to the start.
  /// Returns null when done, or a [WatchTrailFavResult] on failure.
  Future<WatchTrailFavResult?> upload(
    SavedWatchTrail trail, {
    required bool followForward,
  }) async {
    var points = await _store.loadPoints(trail.key);
    if (points.isEmpty) return WatchTrailFavResult.failed;
    if (followForward) points = points.reversed.toList();
    try {
      final begin = await _serial(
        () => _query(
          buildWatchTrailUploadBeginFrame(points.length, points.first.epoch),
        ),
      );
      if (begin.length < 4) return WatchTrailFavResult.failed;
      final id = ByteData.sublistView(begin).getUint16(2, Endian.little);
      _syncing = true;
      _syncTotal = points.length;
      _syncDone = 0;
      notifyListeners();
      for (var i = 0; i < points.length; i += watchTrailPointsPerFrame) {
        final end = (i + watchTrailPointsPerFrame).clamp(0, points.length);
        await _serial(
          () => _command(
            buildWatchTrailUploadDataFrame(id, i, points.sublist(i, end)),
          ),
        );
        _syncDone = end;
        notifyListeners();
      }
      await _serial(() => _command(buildWatchTrailUploadEndFrame(id)));
      final short = trail.shortName.isNotEmpty
          ? trail.shortName
          : watchTrailShortName(trail.name);
      if (short.isNotEmpty) {
        await _serial(() => _command(buildWatchTrailRenameFrame(id, short)));
      }
    } on FirmwareCommandException catch (e) {
      return e.errCode == watchTrailErrFull
          ? WatchTrailFavResult.full
          : WatchTrailFavResult.failed;
    } on Object catch (error) {
      appLogger.warn('Trail upload failed: $error', tag: 'Trails');
      return WatchTrailFavResult.failed;
    } finally {
      _syncing = false;
      notifyListeners();
    }
    await refresh();
    return null;
  }

  bool _busy = false;

  /// True while a control command is on its way; the screen ignores taps
  /// so a slow reply cannot turn into a second (new) trail.
  bool get busy => _busy;

  Future<void> _control(Future<void> Function() op) async {
    if (_busy) return;
    _busy = true;
    notifyListeners();
    try {
      await op();
    } finally {
      _busy = false;
      notifyListeners();
    }
    await refresh();
  }

  /// what: 1 recording, 2 backtrack, 3 buzz, 4 target (0 retrace / 1 start).
  Future<void> setControl(int what, int value) => _control(
    () => _serial(() => _command(buildWatchTrailControlFrame(what, value))),
  );

  /// Stops any recording and starts a new trail.
  Future<void> startNew() => _control(() async {
    if (_status?.recording ?? false) {
      await _serial(() => _command(buildWatchTrailControlFrame(1, 0)));
    }
    await _serial(() => _command(buildWatchTrailControlFrame(1, 1)));
  });

  /// Keeps recording into [trail] on the fob (new points are appended).
  Future<void> continueRecording(SavedWatchTrail trail) async {
    final meta = onFob(trail);
    if (meta == null) throw StateError('not on the fob');
    await _control(
      () => _serial(() => _command(buildWatchTrailContinueFrame(meta.id))),
    );
  }

  /// Deletes a fob trail that is not saved in the app (e.g. an empty one).
  Future<void> deleteFobOnly(WatchTrailMeta meta) async {
    await _serial(() => _command(buildWatchTrailDeleteFrame(meta.id)));
    await refresh();
  }

  /// Fob trails that have no copy in the app (empty or not synced yet).
  List<WatchTrailMeta> get fobOnlyTrails {
    final saved = {
      for (final t in trails)
        if (t.radioKey == _radioKey) '${t.fobId}-${t.startEpoch}',
    };
    return [
      for (final m in _fobTrails)
        if (!saved.contains('${m.id}-${m.startEpoch}')) m,
    ];
  }

  /// The fob's 12-hour clock setting, or null when the firmware has none.
  bool? get clock12h {
    final v = _connector.currentCustomVars?['clock_12h'];
    return v == null ? null : v == '1';
  }

  Future<void> setClock12h(bool on) async {
    await _serial(() => _connector.setCustomVar('clock_12h:${on ? 1 : 0}'));
    notifyListeners();
  }

  Future<void> follow(int fobId) async {
    await _serial(() => _command(buildWatchTrailSelectFrame(fobId)));
    await refresh();
  }

  @override
  void dispose() {
    _connector.removeListener(_onConnectorChanged);
    super.dispose();
  }
}
