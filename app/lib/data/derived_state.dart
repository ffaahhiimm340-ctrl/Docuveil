import 'dart:async';

import 'package:flutter/widgets.dart';

import '../models/models.dart';
import '../theme/app_colors.dart';
import 'audit_rows.dart' show docTitle;
import 'copy_check.dart';
import 'derived.dart';
import 'safety_center.dart';
import 'sample_data.dart';
import 'sync_service.dart';
import 'vault.dart';
import 'watcher.dart';

/// Everything the screens show that is worked out from the papers: compared
/// papers, renewal dates and alerts. Built once per change, not once per read.
class DerivedSnapshot {
  DerivedSnapshot._(this.sources, this.papers, this.renewals, this.alerts)
    : _byId = {for (final p in papers) p.id: p};

  final List<PaperSource> sources;
  final List<Paper> papers;
  final List<(DateItem, PaperSource, int)> renewals;
  final List<AlertItem> alerts;
  final Map<String, Paper> _byId;

  Paper? paperOrNull(String id) => _byId[id];

  int get urgentCount => alerts.where((a) => a.group == 'urgent').length;

  List<DateItem> get dates => [for (final r in renewals) r.$1];
}

/// The one place alerts, papers and renewal dates are computed.
///
/// Inputs are the vault, files that went missing, the other devices' sync
/// result and the ransomware guard. When any of them changes the snapshot is
/// marked stale and listeners are told (at most once per frame); the next read
/// rebuilds it. A new day also rebuilds it, because renewal dates move.
class Derived extends ChangeNotifier {
  Derived._();

  static final Derived instance = Derived._();

  DerivedSnapshot? _snapshot;
  DateTime _builtOn = DateTime(0);
  bool _bound = false;
  SyncService? _boundSync;
  bool _scheduled = false;

  /// Starts listening to the inputs. Safe to call again; it also follows a
  /// replaced [SyncService.instance] (start-up and tests swap it).
  void bind() {
    if (!_bound) {
      _bound = true;
      Vault.docs.addListener(_inputChanged);
      Watcher.missing.addListener(_inputChanged);
      DecoyGuard.alarm.addListener(_inputChanged);
    }
    final sync = SyncService.instance;
    if (!identical(sync, _boundSync)) {
      _boundSync?.alerts.removeListener(_inputChanged);
      sync.alerts.addListener(_inputChanged);
      _boundSync = sync;
      _snapshot = null;
    }
  }

  void _inputChanged() {
    _snapshot = null;
    // Several inputs often change together (a sync updates docs and alerts):
    // tell the screens once.
    if (_scheduled) return;
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      notifyListeners();
    });
  }

  /// Mark everything stale after a change no listener sees (tests, settings).
  void invalidate() => _inputChanged();

  DerivedSnapshot get snapshot {
    bind();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final cached = _snapshot;
    if (cached != null && _builtOn == today) return cached;
    return _snapshot = _build(now, today);
  }

  DerivedSnapshot _build(DateTime now, DateTime today) {
    _builtOn = today;
    final sources = [
      if (Vault.showSamples) ...SampleData.sources,
      ...sourcesFromVault(Vault.docs.value),
    ];
    final papers = [for (final s in sources) checkPaper(s)];
    final renewals = renewalsFrom(sources, now);
    final alerts = <AlertItem>[
      for (final m in Watcher.missing.value)
        AlertItem(
          group: 'soon',
          tone: Tone.look,
          title: '${docTitle(m.doc.doc.type)} file moved or deleted',
          text: 'It is no longer at ${m.path}. If you moved it, add it again from the new place.',
          paperId: m.doc.copyOf ?? m.doc.doc.id,
          key: '${m.doc.copyOf ?? m.doc.doc.id}|missing|${m.path.toLowerCase()}',
        ),
      if (DecoyGuard.alarm.value != null)
        AlertItem(
          group: 'urgent',
          tone: Tone.bad,
          title: 'Ransomware guard warning',
          text: '${DecoyGuard.alarm.value} Stop syncing and check this computer.',
        ),
      ...syncAlerts(SyncService.instance.alerts.value, SyncService.instance.paperIds),
      ...alertsFrom(papers, renewals),
    ];
    // An alert points at a paper; if that paper is not shown any more (sample
    // papers switched off, a paper replaced) the alert would open the wrong
    // page, so it is shown without a link instead.
    final known = {for (final p in papers) p.id};
    // The same issue can arrive twice (a file listed twice, a copy seen by
    // two sources). Only alerts with the same key, meaning the same paper,
    // kind and detail, are merged: two papers of one type stay separate.
    final seen = <String>{};
    final linked = [
      for (final a in alerts)
        if (a.key == null || seen.add(a.key!))
          a.paperId == null || known.contains(a.paperId) ? a : a.withoutPaper(),
    ];
    return DerivedSnapshot._(sources, papers, renewals, linked);
  }

}

/// Rebuilds the widgets that read [Derived] whenever it changes, without
/// resetting their state (scroll position, filters).
class DerivedScope extends InheritedNotifier<Derived> {
  const DerivedScope({super.key, required Derived super.notifier, required super.child});
}

extension DerivedContext on BuildContext {
  /// The current snapshot, and a rebuild of this widget when it changes.
  DerivedSnapshot get derived {
    dependOnInheritedWidgetOfExactType<DerivedScope>();
    return Derived.instance.snapshot;
  }
}
