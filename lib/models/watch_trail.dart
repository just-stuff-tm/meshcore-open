import 'dart:math' as math;
import 'dart:typed_data';

import '../connector/meshcore_protocol.dart';

/// Trail flags reported by the watch firmware.
const int watchTrailFlagPinned = 0x01;
const int watchTrailFlagSynced = 0x02;
const int watchTrailFlagUploaded = 0x04;
const int watchTrailFlagRecording = 0x08;
const int watchTrailFlagPartial = 0x10;

/// Most points the firmware sends or accepts in one frame. 13-byte READ
/// header + 8 x 18 bytes stays under the app's 172-byte frame limit.
const int watchTrailPointsPerFrame = 8;

/// Firmware error code when the fob has no room (4 favourites or full).
const int watchTrailErrFull = 3;

/// One breadcrumb, 18 bytes on the wire (little-endian):
/// epoch u32, lat i32, lon i32 (micro-degrees), alt i16 (m),
/// speed u16 (cm/s), course u16 (0.01 deg, 0xFFFF = unknown).
class WatchTrailPoint {
  static const int wireSize = 18;

  final int epoch;
  final double latitude;
  final double longitude;
  final int altitudeM;
  final int speedCms;
  final int? courseCentiDeg;

  const WatchTrailPoint({
    required this.epoch,
    required this.latitude,
    required this.longitude,
    this.altitudeM = 0,
    this.speedCms = 0,
    this.courseCentiDeg,
  });

  factory WatchTrailPoint.fromBytes(ByteData data, int offset) {
    final course = data.getUint16(offset + 16, Endian.little);
    return WatchTrailPoint(
      epoch: data.getUint32(offset, Endian.little),
      latitude: data.getInt32(offset + 4, Endian.little) / 1e6,
      longitude: data.getInt32(offset + 8, Endian.little) / 1e6,
      altitudeM: data.getInt16(offset + 12, Endian.little),
      speedCms: data.getUint16(offset + 14, Endian.little),
      courseCentiDeg: course == 0xFFFF ? null : course,
    );
  }

  void writeTo(ByteData data, int offset) {
    data.setUint32(offset, epoch, Endian.little);
    data.setInt32(offset + 4, (latitude * 1e6).round(), Endian.little);
    data.setInt32(offset + 8, (longitude * 1e6).round(), Endian.little);
    data.setInt16(offset + 12, altitudeM.clamp(-32768, 32767), Endian.little);
    data.setUint16(offset + 14, speedCms.clamp(0, 65535), Endian.little);
    data.setUint16(offset + 16, courseCentiDeg ?? 0xFFFF, Endian.little);
  }

  double get speedMph => speedCms / 44.704;
  DateTime? get time => epoch > 1577836800
      ? DateTime.fromMillisecondsSinceEpoch(epoch * 1000, isUtc: true)
      : null;
}

Uint8List encodeWatchTrailPoints(List<WatchTrailPoint> points) {
  final out = Uint8List(points.length * WatchTrailPoint.wireSize);
  final data = ByteData.sublistView(out);
  for (var i = 0; i < points.length; i++) {
    points[i].writeTo(data, i * WatchTrailPoint.wireSize);
  }
  return out;
}

List<WatchTrailPoint> decodeWatchTrailPoints(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final n = bytes.length ~/ WatchTrailPoint.wireSize;
  return [
    for (var i = 0; i < n; i++)
      WatchTrailPoint.fromBytes(data, i * WatchTrailPoint.wireSize),
  ];
}

/// A trail as listed by the fob (16-byte LIST entry).
class WatchTrailMeta {
  static const int wireSize = 16;

  final int id;
  final int flags;
  final int startEpoch;
  final int endEpoch;
  final int points;

  const WatchTrailMeta({
    required this.id,
    required this.flags,
    required this.startEpoch,
    required this.endEpoch,
    required this.points,
  });

  factory WatchTrailMeta.fromBytes(ByteData data, int offset) => WatchTrailMeta(
    id: data.getUint16(offset, Endian.little),
    flags: data.getUint8(offset + 2),
    startEpoch: data.getUint32(offset + 4, Endian.little),
    endEpoch: data.getUint32(offset + 8, Endian.little),
    points: data.getUint32(offset + 12, Endian.little),
  );

  bool get pinned => flags & watchTrailFlagPinned != 0;
  bool get synced => flags & watchTrailFlagSynced != 0;
  bool get uploaded => flags & watchTrailFlagUploaded != 0;
  bool get recording => flags & watchTrailFlagRecording != 0;
}

/// STATUS reply.
class WatchTrailStatus {
  final bool recording;
  final bool backtrack;
  final bool buzz;
  final int target; // 0 = retrace, 1 = straight to the start
  final int activeId;
  final int followId;
  final int trailCount;
  final int pins;
  final int usedPoints;
  final int budgetPoints;
  final int maxTrails;
  final int maxPins;

  const WatchTrailStatus({
    required this.recording,
    required this.backtrack,
    required this.buzz,
    required this.target,
    required this.activeId,
    required this.followId,
    required this.trailCount,
    required this.pins,
    required this.usedPoints,
    required this.budgetPoints,
    required this.maxTrails,
    required this.maxPins,
  });

  static WatchTrailStatus? parse(Uint8List frame) {
    if (frame.length < 22 ||
        frame[0] != respCodeWatchTrail ||
        frame[1] != watchTrailSubStatus) {
      return null;
    }
    final d = ByteData.sublistView(frame);
    return WatchTrailStatus(
      recording: frame[2] != 0,
      backtrack: frame[3] != 0,
      buzz: frame[4] != 0,
      target: frame[5],
      activeId: d.getUint16(6, Endian.little),
      followId: d.getUint16(8, Endian.little),
      trailCount: frame[10],
      pins: frame[11],
      usedPoints: d.getUint32(12, Endian.little),
      budgetPoints: d.getUint32(16, Endian.little),
      maxTrails: frame[20],
      maxPins: frame[21],
    );
  }
}

/// LIST reply: total trails, first index, entries.
class WatchTrailListPage {
  final int total;
  final int start;
  final List<WatchTrailMeta> entries;

  const WatchTrailListPage(this.total, this.start, this.entries);

  static WatchTrailListPage? parse(Uint8List frame) {
    if (frame.length < 5 ||
        frame[0] != respCodeWatchTrail ||
        frame[1] != watchTrailSubList) {
      return null;
    }
    final n = frame[4];
    if (frame.length < 5 + n * WatchTrailMeta.wireSize) return null;
    final d = ByteData.sublistView(frame);
    return WatchTrailListPage(frame[2], frame[3], [
      for (var i = 0; i < n; i++)
        WatchTrailMeta.fromBytes(d, 5 + i * WatchTrailMeta.wireSize),
    ]);
  }
}

/// READ reply: trail id, offset, total points on the fob, points.
class WatchTrailChunk {
  final int id;
  final int offset;
  final int total;
  final List<WatchTrailPoint> points;

  const WatchTrailChunk(this.id, this.offset, this.total, this.points);

  static WatchTrailChunk? parse(Uint8List frame) {
    if (frame.length < 13 ||
        frame[0] != respCodeWatchTrail ||
        frame[1] != watchTrailSubRead) {
      return null;
    }
    final n = frame[12];
    if (frame.length < 13 + n * WatchTrailPoint.wireSize) return null;
    final d = ByteData.sublistView(frame);
    return WatchTrailChunk(
      d.getUint16(2, Endian.little),
      d.getUint32(4, Endian.little),
      d.getUint32(8, Endian.little),
      [
        for (var i = 0; i < n; i++)
          WatchTrailPoint.fromBytes(d, 13 + i * WatchTrailPoint.wireSize),
      ],
    );
  }
}

Uint8List buildWatchTrailFrame(int sub, [List<int> args = const []]) =>
    Uint8List.fromList([cmdWatchTrail, sub, ...args]);

List<int> _u16(int v) => [v & 0xFF, (v >> 8) & 0xFF];
List<int> _u32(int v) => [
  v & 0xFF,
  (v >> 8) & 0xFF,
  (v >> 16) & 0xFF,
  (v >> 24) & 0xFF,
];

Uint8List buildWatchTrailStatusFrame() =>
    buildWatchTrailFrame(watchTrailSubStatus);
Uint8List buildWatchTrailListFrame(int start) =>
    buildWatchTrailFrame(watchTrailSubList, [start]);
Uint8List buildWatchTrailReadFrame(int id, int offset, int max) =>
    buildWatchTrailFrame(watchTrailSubRead, [
      ..._u16(id),
      ..._u32(offset),
      max,
    ]);
Uint8List buildWatchTrailDeleteFrame(int id) =>
    buildWatchTrailFrame(watchTrailSubDelete, _u16(id));
Uint8List buildWatchTrailSyncedFrame(int id, bool synced) =>
    buildWatchTrailFrame(watchTrailSubSynced, [..._u16(id), synced ? 1 : 0]);
Uint8List buildWatchTrailFavFrame(int id, bool fav) =>
    buildWatchTrailFrame(watchTrailSubFav, [..._u16(id), fav ? 1 : 0]);

/// CONTROL: 1 recording, 2 backtrack, 3 buzz, 4 target (0 retrace / 1 start).
Uint8List buildWatchTrailControlFrame(int what, int value) =>
    buildWatchTrailFrame(watchTrailSubControl, [what, value]);
Uint8List buildWatchTrailSelectFrame(int id) =>
    buildWatchTrailFrame(watchTrailSubControl, [5, ..._u16(id)]);
Uint8List buildWatchTrailUploadBeginFrame(int points, int startEpoch) =>
    buildWatchTrailFrame(watchTrailSubUploadBegin, [
      ..._u32(points),
      ..._u32(startEpoch),
    ]);
Uint8List buildWatchTrailUploadDataFrame(
  int id,
  int offset,
  List<WatchTrailPoint> points,
) => buildWatchTrailFrame(watchTrailSubUploadData, [
  ..._u16(id),
  ..._u32(offset),
  points.length,
  ...encodeWatchTrailPoints(points),
]);
Uint8List buildWatchTrailUploadEndFrame(int id) =>
    buildWatchTrailFrame(watchTrailSubUploadEnd, _u16(id));

/// CONTROL 6: keep recording into trail [id] (points are appended).
Uint8List buildWatchTrailContinueFrame(int id) =>
    buildWatchTrailFrame(watchTrailSubControl, [6, ..._u16(id)]);
Uint8List buildWatchTrailRenameFrame(int id, String shortName) =>
    buildWatchTrailFrame(watchTrailSubRename, [
      ..._u16(id),
      ...watchTrailShortName(shortName).codeUnits,
    ]);
Uint8List buildWatchTrailNameFrame(int id) =>
    buildWatchTrailFrame(watchTrailSubName, _u16(id));

/// The fob's 64 px trail rows hold 10 characters of its ASCII font.
const int watchTrailShortNameMax = 10;

/// [name] cut down to what the fob can show: printable ASCII, trimmed,
/// at most [watchTrailShortNameMax] characters.
String watchTrailShortName(String name) {
  final ascii = String.fromCharCodes(
    name.runes.where((c) => c >= 0x20 && c < 0x7F),
  ).trim();
  return ascii.length > watchTrailShortNameMax
      ? ascii.substring(0, watchTrailShortNameMax).trimRight()
      : ascii;
}

/// NAME reply: `[0xD0][0x0D][id u16][len u8][name]`.
String? parseWatchTrailName(Uint8List frame) {
  if (frame.length < 5 ||
      frame[0] != respCodeWatchTrail ||
      frame[1] != watchTrailSubName) {
    return null;
  }
  final n = frame[4];
  if (frame.length < 5 + n) return null;
  return String.fromCharCodes(frame.sublist(5, 5 + n));
}

/// Great-circle length of [points] in metres.
double watchTrailDistanceM(List<WatchTrailPoint> points) {
  var total = 0.0;
  for (var i = 1; i < points.length; i++) {
    total += _haversineM(points[i - 1], points[i]);
  }
  return total;
}

double _haversineM(WatchTrailPoint a, WatchTrailPoint b) {
  const r = 6371000.0;
  final p1 = a.latitude * math.pi / 180;
  final p2 = b.latitude * math.pi / 180;
  final dp = p2 - p1;
  final dl = (b.longitude - a.longitude) * math.pi / 180;
  final h =
      math.sin(dp / 2) * math.sin(dp / 2) +
      math.cos(p1) * math.cos(p2) * math.sin(dl / 2) * math.sin(dl / 2);
  return 2 * r * math.atan2(math.sqrt(h), math.sqrt(1 - h));
}

/// A trail kept in the app (forever, also after the fob drops it).
class SavedWatchTrail {
  final String key; // unique: "<radio>-<fobId>-<startEpoch>" or "up-<ms>"
  final String radioKey;
  final int fobId; // 0 when it is not on a fob
  String name;
  String shortName; // shown on the fob, <= watchTrailShortNameMax ASCII chars
  final int startEpoch;
  int endEpoch;
  int pointCount;
  double distanceM;
  bool fav;
  final bool fromFob;

  SavedWatchTrail({
    required this.key,
    required this.radioKey,
    required this.fobId,
    required this.name,
    this.shortName = '',
    required this.startEpoch,
    required this.endEpoch,
    required this.pointCount,
    required this.distanceM,
    this.fav = false,
    this.fromFob = true,
  });

  Duration get duration =>
      Duration(seconds: endEpoch > startEpoch ? endEpoch - startEpoch : 0);

  Map<String, dynamic> toJson() => {
    'key': key,
    'radio': radioKey,
    'fobId': fobId,
    'name': name,
    'short': shortName,
    'start': startEpoch,
    'end': endEpoch,
    'points': pointCount,
    'dist': distanceM,
    'fav': fav,
    'fromFob': fromFob,
  };

  factory SavedWatchTrail.fromJson(Map<String, dynamic> j) => SavedWatchTrail(
    key: j['key'] as String,
    radioKey: (j['radio'] as String?) ?? '',
    fobId: (j['fobId'] as num?)?.toInt() ?? 0,
    name: (j['name'] as String?) ?? '',
    shortName: (j['short'] as String?) ?? '',
    startEpoch: (j['start'] as num?)?.toInt() ?? 0,
    endEpoch: (j['end'] as num?)?.toInt() ?? 0,
    pointCount: (j['points'] as num?)?.toInt() ?? 0,
    distanceM: (j['dist'] as num?)?.toDouble() ?? 0,
    fav: (j['fav'] as bool?) ?? false,
    fromFob: (j['fromFob'] as bool?) ?? true,
  );
}
