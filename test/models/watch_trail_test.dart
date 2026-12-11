import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshcore_open/connector/meshcore_protocol.dart';
import 'package:meshcore_open/connector/pending_command_replies.dart';
import 'package:meshcore_open/models/watch_trail.dart';
import 'package:meshcore_open/utils/gpx_export.dart';

void main() {
  const a = WatchTrailPoint(
    epoch: 1765400000,
    latitude: 40.793456,
    longitude: -77.860123,
    altitudeM: 360,
    speedCms: 140,
    courseCentiDeg: 9000,
  );
  const b = WatchTrailPoint(
    epoch: 1765400060,
    latitude: 40.794456,
    longitude: -77.860123,
  );

  test('points round-trip through the 18-byte wire format', () {
    final bytes = encodeWatchTrailPoints([a, b]);
    expect(bytes.length, 2 * WatchTrailPoint.wireSize);
    final back = decodeWatchTrailPoints(bytes);
    expect(back[0].epoch, a.epoch);
    expect(back[0].latitude, closeTo(a.latitude, 1e-6));
    expect(back[0].longitude, closeTo(a.longitude, 1e-6));
    expect(back[0].altitudeM, 360);
    expect(back[0].speedCms, 140);
    expect(back[0].courseCentiDeg, 9000);
    expect(back[1].courseCentiDeg, isNull);
  });

  test('status reply parses', () {
    final f = Uint8List(22);
    final d = ByteData.sublistView(f);
    f[0] = respCodeWatchTrail;
    f[1] = watchTrailSubStatus;
    f[2] = 1;
    f[4] = 1;
    f[5] = 1;
    d.setUint16(6, 7, Endian.little);
    d.setUint16(8, 3, Endian.little);
    f[10] = 5;
    f[11] = 2;
    d.setUint32(12, 1234, Endian.little);
    d.setUint32(16, 32768, Endian.little);
    f[20] = 20;
    f[21] = 4;
    final s = WatchTrailStatus.parse(f)!;
    expect(s.recording, isTrue);
    expect(s.backtrack, isFalse);
    expect(s.buzz, isTrue);
    expect(s.target, 1);
    expect(s.activeId, 7);
    expect(s.followId, 3);
    expect(s.trailCount, 5);
    expect(s.pins, 2);
    expect(s.usedPoints, 1234);
    expect(s.budgetPoints, 32768);
    expect(s.maxPins, 4);
    expect(WatchTrailStatus.parse(Uint8List(10)), isNull);
  });

  test('read reply parses a chunk', () {
    final pts = encodeWatchTrailPoints([a, b]);
    final f = Uint8List(13 + pts.length);
    final d = ByteData.sublistView(f);
    f[0] = respCodeWatchTrail;
    f[1] = watchTrailSubRead;
    d.setUint16(2, 9, Endian.little);
    d.setUint32(4, 16, Endian.little);
    d.setUint32(8, 40, Endian.little);
    f[12] = 2;
    f.setRange(13, f.length, pts);
    final c = WatchTrailChunk.parse(f)!;
    expect(c.id, 9);
    expect(c.offset, 16);
    expect(c.total, 40);
    expect(c.points.length, 2);
  });

  test('frames fit the app frame limit and route replies', () {
    final up = buildWatchTrailUploadDataFrame(
      1,
      0,
      List.filled(watchTrailPointsPerFrame, a),
    );
    expect(up.length, lessThanOrEqualTo(maxFrameSize));
    expect(13 + watchTrailPointsPerFrame * 18, lessThanOrEqualTo(maxFrameSize));
    expect(buildWatchTrailSelectFrame(0x0102), [cmdWatchTrail, 7, 5, 2, 1]);
    expect(
      replyCodeForCommand(buildWatchTrailStatusFrame()),
      respCodeWatchTrail,
    );
    expect(
      replyCodeForCommand(buildWatchTrailReadFrame(1, 0, 8)),
      respCodeWatchTrail,
    );
    expect(replyCodeForCommand(buildWatchTrailFavFrame(1, true)), respCodeOk);
    expect(replyCodeForCommand(buildWatchTrailControlFrame(1, 1)), respCodeOk);
  });

  test('distance and GPX', () {
    expect(watchTrailDistanceM([a, b]), closeTo(111.2, 0.5));
    final xml = buildWatchTrailGpx('Walk', [a, b]);
    expect(xml, contains('<trkpt'));
    expect(xml, contains('40.793456'));
  });

  test('saved trail json round-trip', () {
    final t = SavedWatchTrail(
      key: 'k',
      radioKey: 'r',
      fobId: 3,
      name: 'Walk',
      startEpoch: 1,
      endEpoch: 61,
      pointCount: 2,
      distanceM: 111,
      fav: true,
      fromFob: true,
    );
    final back = SavedWatchTrail.fromJson(t.toJson());
    expect(back.name, 'Walk');
    expect(back.fav, isTrue);
    expect(back.duration, const Duration(seconds: 60));
  });

  test('short names, rename/name/continue frames', () {
    expect(watchTrailShortName('  Bald Eagle loop trail  '), 'Bald Eagle');
    expect(watchTrailShortName('Café 🌲 walk'), 'Caf  walk');
    expect(buildWatchTrailRenameFrame(0x0102, 'Ridge'), [
      cmdWatchTrail,
      watchTrailSubRename,
      2,
      1,
      ...'Ridge'.codeUnits,
    ]);
    expect(buildWatchTrailContinueFrame(7), [cmdWatchTrail, 7, 6, 7, 0]);
    expect(
      replyCodeForCommand(buildWatchTrailNameFrame(1)),
      respCodeWatchTrail,
    );
    expect(replyCodeForCommand(buildWatchTrailRenameFrame(1, 'x')), respCodeOk);
    final reply = Uint8List.fromList([
      respCodeWatchTrail,
      watchTrailSubName,
      1,
      0,
      5,
      ...'Ridge'.codeUnits,
    ]);
    expect(parseWatchTrailName(reply), 'Ridge');
  });
}
