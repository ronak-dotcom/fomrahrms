import 'package:flutter/material.dart';

import '../services/screen_usage.dart';
import '../services/supabase_service.dart';
import '../theme/mobile_ui.dart';

/// Reports > App usage (Ronak, 8 Dec 2026). Management only. Which screens
/// people open most, by role, over the last 7 / 30 / 90 days. Counting
/// started on 8 Dec 2026 (see ScreenUsage).
class AppUsagePage extends StatefulWidget {
  const AppUsagePage({super.key});

  @override
  State<AppUsagePage> createState() => _AppUsagePageState();
}

const _roles = ['All', 'Employee', 'Manager', 'HR', 'Management'];
const _routine = {'/dashboard', '/attendance/check-in', '/attendance/check-out', '/attendance/check-in-out'};
const _bar = Color(0xFF2563EB);
const _muted = Color(0xFF6B7280);

class _AppUsagePageState extends State<AppUsagePage> {
  int _days = 30;
  String _role = 'All';
  bool _showRoutine = false;
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _rows = [];
  List<Map<String, dynamic>> _daily = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final to = DateTime.now();
    final from = to.subtract(Duration(days: _days - 1));
    try {
      final r = await Future.wait([
        SupabaseService.fetchScreenUsage(from, to),
        SupabaseService.fetchScreenUsageDaily(from, to),
      ]);
      _rows = r[0];
      _daily = r[1];
    } catch (e) {
      _error = 'Could not load app usage: $e';
    }
    if (mounted) setState(() => _loading = false);
  }

  static int _n(Object? v) => (v as num?)?.toInt() ?? 0;

  /// One line per screen for the chosen role. Each person has one role, so
  /// people can be added up across roles.
  List<({String screen, int visits, int people, Map<String, int> byRole})> get _screens {
    final m = <String, ({int visits, int people, Map<String, int> byRole})>{};
    for (final r in _rows) {
      final screen = r['screen'] as String;
      final role = r['role'] as String;
      if (_role != 'All' && role != _role) continue;
      if (!_showRoutine && _routine.contains(screen)) continue;
      final cur = m[screen] ?? (visits: 0, people: 0, byRole: <String, int>{});
      cur.byRole[role] = (cur.byRole[role] ?? 0) + _n(r['visits']);
      m[screen] = (
        visits: cur.visits + _n(r['visits']),
        people: cur.people + _n(r['people']),
        byRole: cur.byRole,
      );
    }
    final out = [
      for (final e in m.entries)
        (screen: e.key, visits: e.value.visits, people: e.value.people, byRole: e.value.byRole)
    ]..sort((a, b) => b.visits.compareTo(a.visits));
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final screens = _screens;
    final total = _daily.fold<int>(0, (s, d) => s + _n(d['visits']));
    final avgPeople = _daily.isEmpty
        ? 0
        : (_daily.fold<int>(0, (s, d) => s + _n(d['people'])) / _daily.length).round();
    final maxVisits = screens.isEmpty ? 1 : screens.first.visits;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          for (final d in const [7, 30, 90])
            ChoiceChip(
              label: Text('Last $d days'),
              selected: _days == d,
              onSelected: (_) {
                _days = d;
                _load();
              },
            ),
          IconButton(tooltip: 'Refresh', onPressed: _load, icon: const Icon(Icons.refresh_rounded)),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final r in _roles)
            ChoiceChip(
              label: Text(r),
              selected: _role == r,
              onSelected: (_) => setState(() => _role = r),
            ),
        ]),
        const SizedBox(height: 4),
        Row(mainAxisSize: MainAxisSize.min, children: [
          Switch(value: _showRoutine, onChanged: (v) => setState(() => _showRoutine = v)),
          const SizedBox(width: 8),
          const Flexible(child: Text('Include Home, check-in and check-out')),
        ]),
        const SizedBox(height: 4),
        Row(children: [
          Expanded(child: _tile('$avgPeople', 'People a day (average)')),
          const SizedBox(width: 10),
          Expanded(child: _tile('$total', 'Screens opened (all)')),
        ]),
        const SizedBox(height: 14),
        if (_loading)
          const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
        else if (_error != null)
          MCard(child: Text(_error!, style: const TextStyle(color: Color(0xFFB91C1C))))
        else if (screens.isEmpty)
          const MCard(
            child: Text('Counting started on 8 Dec 2026. Figures appear here as people use the app.',
                style: TextStyle(color: _muted)),
          )
        else
          MCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(children: [
              for (var i = 0; i < screens.length; i++) _row(i + 1, screens[i], maxVisits),
            ]),
          ),
        const SizedBox(height: 10),
        const Text(
          'Each time someone opens a screen counts once; opening the same screen again '
          'straight after does not. Only the screen, the person and the time are recorded.',
          style: TextStyle(fontSize: 12, color: _muted),
        ),
      ],
    );
  }

  Widget _tile(String value, String label) => MCard(
        child: Column(children: [
          Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: _muted)),
        ]),
      );

  Widget _row(int rank, ({String screen, int visits, int people, Map<String, int> byRole}) s, int max) {
    final roles = (s.byRole.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
        .map((e) => '${e.key} ${e.value}')
        .join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 26,
          child: Text('$rank', style: const TextStyle(fontWeight: FontWeight.w700, color: _muted)),
        ),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text(ScreenUsage.label(s.screen),
                    style: const TextStyle(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
              ),
              Text('${s.visits}', style: const TextStyle(fontWeight: FontWeight.w800)),
              SizedBox(
                width: 78,
                child: Text('${s.people} ${s.people == 1 ? 'person' : 'people'}',
                    textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, color: _muted)),
              ),
            ]),
            const SizedBox(height: 5),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: s.visits / max,
                minHeight: 7,
                color: _bar,
                backgroundColor: const Color(0xFFE5E7EB),
              ),
            ),
            if (_role == 'All') ...[
              const SizedBox(height: 4),
              Text(roles, style: const TextStyle(fontSize: 11.5, color: _muted)),
            ],
          ]),
        ),
      ]),
    );
  }
}
