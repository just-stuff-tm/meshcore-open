import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';
import 'package:gpx/gpx.dart';
import 'package:meshcore_open/connector/meshcore_connector.dart';
import 'package:meshcore_open/connector/meshcore_protocol.dart';
import 'package:file_selector/file_selector.dart';

import '../models/watch_trail.dart';
import 'file_save.dart';

class ContactExport {
  final String name;
  final double lat;
  final double lon;
  final String desc;
  final double? ele;
  final String url;
  ContactExport({
    required this.name,
    required this.lat,
    required this.lon,
    required this.desc,
    required this.url,
    this.ele,
  });
}

const int gpxExportFailed = -1;
const int gpxExportSuccess = 1;
const int gpxExportNoContacts = 2;
const int gpxExportCancelled = 3;

class GpxExport {
  final MeshCoreConnector _connector;
  final List<ContactExport> _contacts = [];

  GpxExport(this._connector);

  void _addContact(
    String name,
    double lat,
    double lon,
    String url,
    String desc, [
    double? ele,
  ]) {
    _contacts.add(
      ContactExport(
        name: name.trim(),
        lat: lat,
        lon: lon,
        desc: desc.trim(),
        ele: ele,
        url: url,
      ),
    );
  }

  void addRepeaters() {
    final contacts = _connector.allContacts.where(
      (c) => c.type == advTypeRepeater || c.type == advTypeRoom,
    );
    for (var contact in contacts) {
      if (contact.latitude == null || contact.longitude == null) {
        continue;
      }
      final url = contact.rawPacket != null
          ? "meshcore://${pubKeyToHex(contact.rawPacket!)}"
          : "";
      _addContact(
        contact.name,
        contact.latitude!,
        contact.longitude!,
        url,
        "Type: ${contact.typeLabelRaw}\nPublic Key: ${contact.publicKeyHex}",
      );
    }
  }

  void addContacts() {
    final contacts = _connector.allContacts.where((c) => c.type == advTypeChat);
    for (var contact in contacts) {
      if (contact.latitude == null || contact.longitude == null) {
        continue;
      }
      final url = contact.rawPacket != null
          ? "meshcore://${pubKeyToHex(contact.rawPacket!)}"
          : "";
      _addContact(
        contact.name,
        contact.latitude!,
        contact.longitude!,
        url,
        "Type: ${contact.typeLabelRaw}\nPublic Key: ${contact.publicKeyHex}",
      );
    }
  }

  void addAll() {
    final contacts = _connector.allContacts;
    for (var contact in contacts) {
      if (contact.latitude == null || contact.longitude == null) {
        continue;
      }
      final url = contact.rawPacket != null
          ? "meshcore://${pubKeyToHex(contact.rawPacket!)}"
          : "";
      _addContact(
        contact.name,
        contact.latitude ?? 0.0,
        contact.longitude ?? 0.0,
        url,
        "Type: ${contact.typeLabelRaw}\nPublic Key: ${contact.publicKeyHex}",
      );
    }
  }

  /// The contacts added so far, in export order.
  @visibleForTesting
  List<ContactExport> get contacts => List.unmodifiable(_contacts);

  /// The GPX document for the added contacts.
  @visibleForTesting
  String buildGpx(String name, String description) {
    final gpx = Gpx()
      ..version = '1.1'
      ..creator = 'meshcore-open exporter'
      ..metadata = Metadata(
        name: name,
        desc: description,
        time: DateTime.now().toUtc(),
      );

    gpx.wpts = _contacts
        .map(
          (c) => Wpt(
            lat: c.lat,
            lon: c.lon,
            ele: c.ele,
            name: c.name,
            desc: c.desc,
            extensions: {
              "meshcore": {"url": c.url},
            },
          ),
        )
        .toList();

    // Pretty printing folds whitespace in text; keep text values as written.
    return GpxWriter()
        .asXml(gpx)
        .toXmlString(
          pretty: true,
          preserveWhitespace: (node) => node.childElements.isEmpty,
        );
  }

  Future<int> exportGPX(
    String name,
    String description,
    String filename,
    String shareText,
    String subject, {
    Rect? sharePositionOrigin,
  }) async {
    if (_contacts.isEmpty) {
      debugPrint("No repeaters to export – nothing to share.");
      return gpxExportNoContacts;
    }

    try {
      final timestamp = DateTime.now()
          .toUtc()
          .toIso8601String()
          .replaceAll(':', '-')
          .replaceAll('.', '-')
          .split('T')
          .join('_');
      final saved = await saveTextFile(
        buildGpx(name, description),
        fileName: '$filename$timestamp.gpx',
        mimeType: 'application/gpx+xml',
        typeGroup: const XTypeGroup(label: 'GPX', extensions: ['gpx']),
        shareText: shareText,
        subject: subject,
        sharePositionOrigin: sharePositionOrigin,
      );
      return saved == null ? gpxExportCancelled : gpxExportSuccess;
    } catch (e, stack) {
      debugPrint('Export or share failed: $e\n$stack');
    }
    return gpxExportFailed;
  }
}

/// The GPX document for one watch trail (a single track segment).
String buildWatchTrailGpx(String name, List<WatchTrailPoint> points) {
  final gpx = Gpx()
    ..version = '1.1'
    ..creator = 'meshcore-open exporter'
    ..metadata = Metadata(name: name, time: DateTime.now().toUtc())
    ..trks = [
      Trk(
        name: name,
        trksegs: [
          Trkseg(
            trkpts: [
              for (final p in points)
                Wpt(
                  lat: p.latitude,
                  lon: p.longitude,
                  ele: p.altitudeM.toDouble(),
                  time: p.time,
                ),
            ],
          ),
        ],
      ),
    ];
  return GpxWriter().asXml(gpx).toXmlString(pretty: true);
}

/// Saves a watch trail as GPX the same way as the contact export.
Future<int> exportWatchTrailGpx(
  String name,
  List<WatchTrailPoint> points, {
  Rect? sharePositionOrigin,
}) async {
  if (points.isEmpty) return gpxExportNoContacts;
  try {
    final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');
    final saved = await saveTextFile(
      buildWatchTrailGpx(name, points),
      fileName: '$safe.gpx',
      mimeType: 'application/gpx+xml',
      typeGroup: const XTypeGroup(label: 'GPX', extensions: ['gpx']),
      subject: name,
      sharePositionOrigin: sharePositionOrigin,
    );
    return saved == null ? gpxExportCancelled : gpxExportSuccess;
  } catch (e, stack) {
    debugPrint('Trail export failed: $e\n$stack');
  }
  return gpxExportFailed;
}
