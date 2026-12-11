import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../helpers/snack_bar_builder.dart';
import '../l10n/l10n.dart';
import '../models/watch_trail.dart';
import '../services/map_tile_cache_service.dart';
import '../services/watch_trail_service.dart';
import '../theme/mesh_theme.dart';
import '../utils/gpx_export.dart';
import '../widgets/adaptive_app_bar_title.dart';
import 'watch_trails_screen.dart';

class WatchTrailDetailScreen extends StatefulWidget {
  const WatchTrailDetailScreen({super.key, required this.trailKey});

  final String trailKey;

  @override
  State<WatchTrailDetailScreen> createState() => _WatchTrailDetailScreenState();
}

class _WatchTrailDetailScreenState extends State<WatchTrailDetailScreen> {
  List<WatchTrailPoint>? _points;

  SavedWatchTrail? _trail(WatchTrailService service) {
    for (final t in service.trails) {
      if (t.key == widget.trailKey) return t;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    final service = context.read<WatchTrailService>();
    final trail = _trail(service);
    if (trail != null) {
      service.loadPoints(trail).then((p) {
        if (mounted) setState(() => _points = p);
      });
    }
  }

  void _snack(String text) {
    showDismissibleSnackBar(context, content: Text(text));
  }

  Future<void> _rename(WatchTrailService service, SavedWatchTrail t) async {
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (ctx) => _RenameTrailDialog(trail: t),
    );
    if (result == null) return;
    final ok = await service.rename(t, result.$1, shortName: result.$2);
    if (!ok && mounted) _snack(context.l10n.watchTrails_renameFobFailed);
  }

  Future<void> _fav(WatchTrailService service, SavedWatchTrail t) async {
    final l10n = context.l10n;
    final result = await service.setFav(t, !t.fav);
    switch (result) {
      case WatchTrailFavResult.ok:
        break;
      case WatchTrailFavResult.full:
        _snack(l10n.watchTrails_favFull);
      case WatchTrailFavResult.notOnFob:
        _snack(l10n.watchTrails_favLocalOnly);
      case WatchTrailFavResult.failed:
        _snack(l10n.watchTrails_failed);
    }
  }

  Future<void> _send(WatchTrailService service, SavedWatchTrail t) async {
    final l10n = context.l10n;
    final forward = await showDialog<bool>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(l10n.watchTrails_sendToFob),
        children: [
          ListTile(
            leading: const Icon(Icons.arrow_forward),
            title: Text(l10n.watchTrails_sendForward),
            subtitle: Text(l10n.watchTrails_sendForwardSubtitle),
            onTap: () => Navigator.pop(ctx, true),
          ),
          ListTile(
            leading: const Icon(Icons.u_turn_left),
            title: Text(l10n.watchTrails_sendReturn),
            subtitle: Text(l10n.watchTrails_sendReturnSubtitle),
            onTap: () => Navigator.pop(ctx, false),
          ),
        ],
      ),
    );
    if (forward == null) return;
    final result = await service.upload(t, followForward: forward);
    if (!mounted) return;
    _snack(switch (result) {
      null => l10n.watchTrails_sent,
      WatchTrailFavResult.full => l10n.watchTrails_favFull,
      _ => l10n.watchTrails_failed,
    });
  }

  Future<void> _export(SavedWatchTrail t) async {
    final l10n = context.l10n;
    final box = context.findRenderObject() as RenderBox?;
    final origin = box == null
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    final result = await exportWatchTrailGpx(
      watchTrailName(context, t),
      _points ?? const [],
      sharePositionOrigin: origin,
    );
    if (!mounted) return;
    if (result == gpxExportSuccess) {
      _snack(l10n.settings_gpxExportSuccess);
    } else if (result == gpxExportFailed) {
      _snack(l10n.watchTrails_failed);
    }
  }

  Future<void> _guard(Future<void> Function() op) async {
    try {
      await op();
    } on Object {
      if (mounted) _snack(context.l10n.watchTrails_failed);
    }
  }

  Future<void> _delete(WatchTrailService service, SavedWatchTrail t) async {
    final gone = await confirmDeleteWatchTrail(context, service, t);
    if (gone && mounted) Navigator.pop(context);
  }

  Future<void> _continue(WatchTrailService service, SavedWatchTrail t) async {
    try {
      await service.continueRecording(t);
      if (mounted) _snack(context.l10n.watchTrails_continued);
    } on Object {
      if (mounted) _snack(context.l10n.watchTrails_failed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Consumer<WatchTrailService>(
      builder: (context, service, _) {
        final t = _trail(service);
        if (t == null) {
          return Scaffold(
            appBar: AppBar(
              title: AdaptiveAppBarTitle(l10n.watchTrails_title),
              centerTitle: true,
            ),
          );
        }
        final meta = service.onFob(t);
        final connected = service.supported;
        final points = [
          for (final p in _points ?? const <WatchTrailPoint>[])
            LatLng(p.latitude, p.longitude),
        ];
        return Scaffold(
          appBar: AppBar(
            title: AdaptiveAppBarTitle(watchTrailName(context, t)),
            centerTitle: true,
            actions: [
              IconButton(
                tooltip: l10n.watchTrails_fav,
                icon: Icon(t.fav ? Icons.star : Icons.star_border),
                onPressed: () => _fav(service, t),
              ),
              PopupMenuButton<String>(
                onSelected: (v) {
                  switch (v) {
                    case 'rename':
                      _rename(service, t);
                    case 'gpx':
                      _export(t);
                    case 'send':
                      _send(service, t);
                    case 'follow':
                      _guard(() => service.follow(meta!.id));
                    case 'continue':
                      _continue(service, t);
                    case 'delete':
                      _delete(service, t);
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'rename',
                    child: Text(l10n.watchTrails_rename),
                  ),
                  PopupMenuItem(
                    value: 'gpx',
                    enabled: points.isNotEmpty,
                    child: Text(l10n.watchTrails_exportGpx),
                  ),
                  if (connected)
                    PopupMenuItem(
                      value: 'send',
                      enabled: points.length > 1,
                      child: Text(l10n.watchTrails_sendToFob),
                    ),
                  if (connected && meta != null) ...[
                    PopupMenuItem(
                      value: 'follow',
                      child: Text(l10n.watchTrails_followThis),
                    ),
                    if (!meta.recording && !meta.uploaded)
                      PopupMenuItem(
                        value: 'continue',
                        enabled: !service.busy,
                        child: Text(l10n.watchTrails_continue),
                      ),
                  ],
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(l10n.watchTrails_deleteMenu),
                  ),
                ],
              ),
            ],
          ),
          body: Column(
            children: [
              ListTile(
                title: Text(
                  l10n.watchTrails_summary(
                    watchTrailDate(context, t.startEpoch),
                    watchTrailDuration(t.duration),
                    watchTrailDistance(context, t.distanceM),
                    t.pointCount,
                  ),
                ),
              ),
              Expanded(
                child: points.isEmpty
                    ? const Center(child: CircularProgressIndicator())
                    : _TrailMap(points: points),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TrailMap extends StatelessWidget {
  const _TrailMap({required this.points});

  final List<LatLng> points;

  @override
  Widget build(BuildContext context) {
    final tiles = context.read<MapTileCacheService>();
    final color = Theme.of(context).colorScheme.primary;
    final single = points.length < 2;
    return FlutterMap(
      options: MapOptions(
        initialCenter: points.first,
        initialZoom: 16,
        initialCameraFit: single
            ? null
            : CameraFit.coordinates(
                coordinates: points,
                padding: const EdgeInsets.all(32),
                maxZoom: 18,
              ),
      ),
      children: [
        tiles.buildTileLayer(context),
        if (!single)
          PolylineLayer(
            polylines: [
              Polyline(
                points: points,
                strokeWidth: 4,
                color: color,
                borderStrokeWidth: 2,
                borderColor: MapPalette.markerOutline,
              ),
            ],
          ),
        MarkerLayer(
          markers: [
            Marker(
              point: points.first,
              child: const Icon(Icons.trip_origin, color: Colors.green),
            ),
            Marker(
              point: points.last,
              child: const Icon(Icons.flag, color: Colors.red),
            ),
          ],
        ),
      ],
    );
  }
}

class _RenameTrailDialog extends StatefulWidget {
  const _RenameTrailDialog({required this.trail});

  final SavedWatchTrail trail;

  @override
  State<_RenameTrailDialog> createState() => _RenameTrailDialogState();
}

class _RenameTrailDialogState extends State<_RenameTrailDialog> {
  late final TextEditingController _long = TextEditingController(
    text: widget.trail.name,
  );
  late final TextEditingController _short = TextEditingController(
    text: widget.trail.shortName.isNotEmpty
        ? widget.trail.shortName
        : watchTrailShortName(widget.trail.name),
  );
  late bool _shortEdited =
      widget.trail.shortName.isNotEmpty &&
      widget.trail.shortName != watchTrailShortName(widget.trail.name);

  @override
  void dispose() {
    _long.dispose();
    _short.dispose();
    super.dispose();
  }

  void _submit() => Navigator.pop(context, (
    _long.text.trim(),
    watchTrailShortName(_short.text),
  ));

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.watchTrails_rename),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _long,
            autofocus: true,
            maxLength: 60,
            decoration: InputDecoration(labelText: l10n.watchTrails_name),
            onChanged: (v) {
              if (!_shortEdited) _short.text = watchTrailShortName(v);
            },
          ),
          TextField(
            controller: _short,
            maxLength: watchTrailShortNameMax,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[ -~]')),
            ],
            decoration: InputDecoration(
              labelText: l10n.watchTrails_shortName,
              helperText: l10n.watchTrails_shortNameHelper,
            ),
            onChanged: (_) => _shortEdited = true,
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.common_cancel),
        ),
        TextButton(onPressed: _submit, child: Text(l10n.common_save)),
      ],
    );
  }
}
