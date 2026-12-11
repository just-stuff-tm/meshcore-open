import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../helpers/snack_bar_builder.dart';
import '../l10n/l10n.dart';
import '../models/app_settings.dart';
import '../models/watch_trail.dart';
import '../services/app_settings_service.dart';
import '../services/watch_trail_service.dart';
import '../widgets/adaptive_app_bar_title.dart';
import '../widgets/mesh_nav_tile.dart';
import '../widgets/mesh_ui.dart';
import '../widgets/sync_progress_overlay.dart';
import 'watch_trail_detail_screen.dart';

String watchTrailDistance(BuildContext context, double meters) {
  final imperial =
      context.read<AppSettingsService>().settings.unitSystem ==
      UnitSystem.imperial;
  final l10n = context.l10n;
  if (imperial) {
    final feet = meters * 3.28084;
    return feet < 1000
        ? '${feet.round()} ft'
        : '${(meters / 1609.34).toStringAsFixed(2)} ${l10n.units_mi}';
  }
  return meters < 1000
      ? '${meters.round()} m'
      : '${(meters / 1000).toStringAsFixed(2)} ${l10n.units_km}';
}

String watchTrailDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes % 60;
  return h > 0 ? '${h}h ${m}m' : '${d.inMinutes}m';
}

String watchTrailDate(BuildContext context, int epoch) {
  if (epoch < 1577836800) return '-';
  final locale = Localizations.localeOf(context).toString();
  return DateFormat.yMMMd(
    locale,
  ).add_jm().format(DateTime.fromMillisecondsSinceEpoch(epoch * 1000));
}

String watchTrailName(BuildContext context, SavedWatchTrail trail) =>
    trail.name.isNotEmpty
    ? trail.name
    : context.l10n.watchTrails_untitled(
        watchTrailDate(context, trail.startEpoch),
      );

class WatchTrailsScreen extends StatelessWidget {
  const WatchTrailsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Consumer<WatchTrailService>(
      builder: (context, service, _) {
        final trails = service.trails;
        return Scaffold(
          appBar: AppBar(
            title: AdaptiveAppBarTitle(l10n.watchTrails_title),
            centerTitle: true,
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(MeshProgressBar.height),
              child: MeshProgressBar(
                active: service.syncing,
                value: service.syncProgress,
              ),
            ),
            actions: [
              if (service.supported)
                IconButton(
                  tooltip: l10n.watchTrails_syncNow,
                  icon: const Icon(Icons.sync),
                  onPressed: service.syncing ? null : () => _sync(context),
                ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: MeshSettingsTileTheme(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(0, 8, 0, 24),
                children: [
                  if (service.supported && service.status != null) ...[
                    SectionHeader(l10n.watchTrails_status),
                    _StatusCard(service: service),
                  ],
                  if (service.lastError != null)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        l10n.watchTrails_syncFailed(service.lastError!),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  if (kWatchTrackerEnabled) ...[
                    SectionHeader(l10n.watchTrails_trackerTitle),
                    MeshCard(
                      padding: EdgeInsets.zero,
                      child: MeshNavTile(
                        icon: Icons.share_location_outlined,
                        title: l10n.watchTrails_trackerTitle,
                        subtitle: l10n.watchTrails_trackerSubtitle,
                        onTap: null,
                      ),
                    ),
                  ],
                  if (service.supported &&
                      service.fobOnlyTrails.isNotEmpty) ...[
                    SectionHeader(l10n.watchTrails_fobOnly),
                    MeshCard(
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          for (final m in service.fobOnlyTrails)
                            ListTile(
                              leading: Icon(
                                m.recording
                                    ? Icons.fiber_manual_record
                                    : Icons.watch_outlined,
                              ),
                              title: Text(
                                l10n.watchTrails_fobOnlyEntry(m.id, m.points),
                              ),
                              trailing: m.recording
                                  ? null
                                  : IconButton(
                                      tooltip: l10n.watchTrails_deleteOnFob,
                                      icon: const Icon(Icons.delete_outline),
                                      onPressed: () =>
                                          _deleteFobOnly(context, service, m),
                                    ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  SectionHeader(l10n.watchTrails_saved),
                  if (trails.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(l10n.watchTrails_empty),
                    )
                  else
                    MeshCard(
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          for (var i = 0; i < trails.length; i++) ...[
                            if (i > 0) const Divider(height: 1, indent: 16),
                            _TrailTile(service: service, trail: trails[i]),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _sync(BuildContext context) async {
    await context.read<WatchTrailService>().syncNew();
  }

  Future<void> _deleteFobOnly(
    BuildContext context,
    WatchTrailService service,
    WatchTrailMeta meta,
  ) async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(
          l10n.watchTrails_deleteConfirmWhere(
            l10n.watchTrails_deleteOnFob,
            '#${meta.id}',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.common_cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.common_delete),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await service.deleteFobOnly(meta);
    } on Object {
      if (context.mounted) {
        showDismissibleSnackBar(
          context,
          content: Text(l10n.watchTrails_failed),
        );
      }
    }
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.service});

  final WatchTrailService service;

  Future<void> _run(BuildContext context, Future<void> Function() op) async {
    try {
      await op();
    } on Object {
      if (context.mounted) {
        showDismissibleSnackBar(
          context,
          content: Text(context.l10n.watchTrails_failed),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final s = service.status!;
    return MeshCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          SwitchListTile(
            title: Text(l10n.watchTrails_recording),
            subtitle: Text(l10n.watchTrails_recordingSubtitle),
            value: s.recording,
            onChanged: service.busy
                ? null
                : (v) => _run(context, () => service.setControl(1, v ? 1 : 0)),
          ),
          ListTile(
            trailing: OutlinedButton.icon(
              icon: const Icon(Icons.add),
              label: Text(l10n.watchTrails_startNew),
              onPressed: service.busy
                  ? null
                  : () => _run(context, service.startNew),
            ),
          ),
          const Divider(height: 1, indent: 16),
          SwitchListTile(
            title: Text(l10n.watchTrails_backtrack),
            subtitle: Text(
              s.followId != 0
                  ? l10n.watchTrails_following(s.followId)
                  : l10n.watchTrails_backtrackSubtitle,
            ),
            value: s.backtrack,
            onChanged: service.busy
                ? null
                : (v) => _run(context, () => service.setControl(2, v ? 1 : 0)),
          ),
          const Divider(height: 1, indent: 16),
          SwitchListTile(
            title: Text(l10n.watchTrails_buzz),
            subtitle: Text(l10n.watchTrails_buzzSubtitle),
            value: s.buzz,
            onChanged: service.busy
                ? null
                : (v) => _run(context, () => service.setControl(3, v ? 1 : 0)),
          ),
          if (service.clock12h case final clock?) ...[
            const Divider(height: 1, indent: 16),
            SwitchListTile(
              title: Text(l10n.watchTrails_clock12h),
              subtitle: Text(l10n.watchTrails_clock12hSubtitle),
              value: clock,
              onChanged: (v) => _run(context, () => service.setClock12h(v)),
            ),
          ],
          const Divider(height: 1, indent: 16),
          ListTile(
            title: Text(l10n.watchTrails_target),
            trailing: SegmentedButton<int>(
              segments: [
                ButtonSegment(
                  value: 0,
                  label: Text(l10n.watchTrails_targetRetrace),
                ),
                ButtonSegment(
                  value: 1,
                  label: Text(l10n.watchTrails_targetStart),
                ),
              ],
              selected: {s.target},
              onSelectionChanged: service.busy
                  ? null
                  : (v) => _run(context, () => service.setControl(4, v.first)),
            ),
          ),
          const Divider(height: 1, indent: 16),
          ListTile(
            title: Text(
              l10n.watchTrails_storage(
                s.usedPoints,
                s.budgetPoints,
                s.trailCount,
                s.pins,
                s.maxPins,
              ),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

class _TrailTile extends StatelessWidget {
  const _TrailTile({required this.service, required this.trail});

  final WatchTrailService service;
  final SavedWatchTrail trail;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final onFob = service.onFob(trail) != null;
    return ListTile(
      leading: Icon(trail.fav ? Icons.star : Icons.route_outlined),
      title: Text(
        trail.shortName.isNotEmpty && trail.shortName != trail.name
            ? '${watchTrailName(context, trail)} (${trail.shortName})'
            : watchTrailName(context, trail),
      ),
      subtitle: Text(
        l10n.watchTrails_summary(
          watchTrailDate(context, trail.startEpoch),
          watchTrailDuration(trail.duration),
          watchTrailDistance(context, trail.distanceM),
          trail.pointCount,
        ),
      ),
      trailing: onFob
          ? Tooltip(
              message: l10n.watchTrails_onFob,
              child: const Icon(Icons.watch_outlined),
            )
          : null,
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => WatchTrailDetailScreen(trailKey: trail.key),
        ),
      ),
      onLongPress: () => confirmDeleteWatchTrail(context, service, trail),
    );
  }
}

/// Asks where to delete [trail] (app, fob or both), confirms, deletes.
/// Returns true when the app copy is gone.
Future<bool> confirmDeleteWatchTrail(
  BuildContext context,
  WatchTrailService service,
  SavedWatchTrail trail,
) async {
  final l10n = context.l10n;
  final onFob = service.onFob(trail) != null;
  final where = await showDialog<int>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(watchTrailName(context, trail)),
      children: [
        SimpleDialogOption(
          onPressed: () => Navigator.pop(ctx, 1),
          child: Text(l10n.watchTrails_delete),
        ),
        if (onFob) ...[
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 2),
            child: Text(l10n.watchTrails_deleteOnFob),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 3),
            child: Text(l10n.watchTrails_deleteFromBoth),
          ),
        ],
      ],
    ),
  );
  if (where == null || !context.mounted) return false;
  final label = switch (where) {
    1 => l10n.watchTrails_delete,
    2 => l10n.watchTrails_deleteOnFob,
    _ => l10n.watchTrails_deleteFromBoth,
  };
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      content: Text(
        l10n.watchTrails_deleteConfirmWhere(
          label,
          watchTrailName(context, trail),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(l10n.common_cancel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(l10n.common_delete),
        ),
      ],
    ),
  );
  if (ok != true) return false;
  try {
    if (where >= 2) await service.deleteOnFob(trail);
    if (where != 2) await service.deleteLocal(trail);
  } on Object {
    if (context.mounted) {
      showDismissibleSnackBar(context, content: Text(l10n.watchTrails_failed));
    }
    return false;
  }
  return where != 2;
}
