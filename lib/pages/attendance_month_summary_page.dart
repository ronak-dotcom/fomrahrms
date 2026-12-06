import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import 'package:go_router/go_router.dart';

import '../models/user_session.dart';
import '../services/attendance_month_export.dart';
import '../services/supabase_service.dart';
import '../utils/file_export.dart';
import '../theme/app_theme.dart';
import '../theme/mobile_ui.dart';
import '../utils/attendance_cycle.dart';

/// Attendance > Month summary (Ronak, 6 Dec 2026). HR and Management only
/// for now. For a pay cycle: per person, days worked; lates and what each was
/// adjusted against (free / permission minutes / half-day LOP); permissions
/// with dates; half days with the reason; CL / ML / EL with dates; LOP.
/// Tapping a person opens a calendar and their day-by-day detail. The figures
/// come from attendance_month_summary() / attendance_day_detail(), which use
/// the same rules as payroll; the totals are payroll's own.
class AttendanceMonthSummaryPage extends StatefulWidget {
  const AttendanceMonthSummaryPage({super.key});

  @override
  State<AttendanceMonthSummaryPage> createState() => _AttendanceMonthSummaryPageState();
}

const _late = Color(0xFFD97706);
const _lop = Color(0xFFDC2626);
const _leave = Color(0xFF2563EB);
const _half = Color(0xFF7C3AED);
const _perm = Color(0xFF0891B2);
const _ok = Color(0xFF16A34A);

const _mon = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

DateTime? _d(dynamic v) => DateTime.tryParse('${v ?? ''}');
String _dm(DateTime d) => '${d.day} ${_mon[d.month - 1]}';
num _n(Map<String, dynamic> r, String k) => (r[k] as num?) ?? 0;
String _days(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

/// "26, 27, 29 Oct" or "30 Oct, 3 Nov": a list of dates, grouped by month.
String _dateList(Iterable<DateTime> ds) {
  final out = <String>[];
  final list = ds.toList()..sort();
  var i = 0;
  while (i < list.length) {
    final m = list[i].month;
    final same = <int>[];
    while (i < list.length && list[i].month == m) {
      same.add(list[i].day);
      i++;
    }
    out.add('${same.join(', ')} ${_mon[m - 1]}');
  }
  return out.join('; ');
}

class _AttendanceMonthSummaryPageState extends State<AttendanceMonthSummaryPage> {
  DateTime _cycleEnd = attendanceCycleEnd(DateTime.now());
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _rows = const [];
  Map<String, dynamic>? _selected;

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
    try {
      final rows = await SupabaseService.fetchMonthSummary(_cycleEnd);
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _loading = false;
        final id = _selected?['employee_id'];
        _selected = id == null ? null : rows.where((r) => r['employee_id'] == id).firstOrNull;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is PostgrestException ? e.message : '$e';
        _loading = false;
      });
    }
  }

  void _shift(int months) {
    final start = attendanceCycleStart(_cycleEnd);
    final target = months < 0 ? start.subtract(const Duration(days: 1)) : _cycleEnd.add(const Duration(days: 1));
    setState(() => _cycleEnd = attendanceCycleEnd(target));
    _load();
  }

  String get _cycleTitle {
    final s = attendanceCycleStart(_cycleEnd);
    return '${_mon[_cycleEnd.month - 1]} ${_cycleEnd.year} cycle · ${_dm(s)} – ${_dm(_cycleEnd)}';
  }

  bool _exporting = false;

  /// Summary and every person's day by day, freshly read.
  Future<void> _download() async {
    setState(() => _exporting = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final rows = await SupabaseService.fetchMonthSummary(_cycleEnd);
      final days = <String, List<Map<String, dynamic>>>{};
      for (final r in rows) {
        final id = '${r['employee_id']}';
        days[id] = await SupabaseService.fetchAttendanceDayDetail(id, _cycleEnd);
      }
      final bytes = AttendanceMonthExport.build(summary: rows, days: days, cycleTitle: _cycleTitle);
      final name = AttendanceMonthExport.fileName(_cycleEnd);
      await exportBytes(name, bytes, 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
      SupabaseService.logAuditEvent('attendance_month_summary_downloaded',
          targetType: 'attendance', targetId: attendanceCycleLabel(_cycleEnd));
      messenger.showSnackBar(SnackBar(content: Text('$name downloaded.')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(
          backgroundColor: _lop,
          content: Text('Could not make the file: ${e is PostgrestException ? e.message : e}')));
    }
    if (mounted) setState(() => _exporting = false);
  }

  void _open(Map<String, dynamic> r, bool wide) {
    if (wide) {
      setState(() => _selected = r);
      return;
    }
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => Scaffold(
        backgroundColor: const Color(0xFFF6F8FC),
        appBar: AppBar(
          title: const Text('Day by day'),
          backgroundColor: Colors.white,
          foregroundColor: AppTheme.textPrimary,
          elevation: 0,
          scrolledUnderElevation: 0,
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(14),
          child: _PersonDetail(row: r, cycleEnd: _cycleEnd, onChanged: _load),
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 1000;
      final header = Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: 8,
        spacing: 8,
        children: [
          Text(_cycleTitle, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(tooltip: 'Previous cycle', onPressed: () => _shift(-1), icon: const Icon(Icons.chevron_left_rounded)),
            Text('${_mon[_cycleEnd.month - 1]} ${_cycleEnd.year}', style: const TextStyle(fontWeight: FontWeight.w600)),
            IconButton(
              tooltip: 'Next cycle',
              onPressed: _cycleEnd.isBefore(attendanceCycleEnd(DateTime.now())) ? () => _shift(1) : null,
              icon: const Icon(Icons.chevron_right_rounded),
            ),
            IconButton(tooltip: 'Refresh', onPressed: _load, icon: const Icon(Icons.refresh_rounded)),
            const SizedBox(width: 4),
            FilledButton.icon(
              onPressed: _exporting || _loading || _rows.isEmpty ? null : _download,
              icon: _exporting
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.download_rounded, size: 18),
              label: const Text('Excel'),
            ),
          ]),
        ],
      );

      Widget body;
      if (_loading) {
        body = const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()));
      } else if (_error != null) {
        body = Text('Could not load: $_error', style: const TextStyle(color: _lop));
      } else if (_rows.isEmpty) {
        body = const Text('No one is tracked in this cycle.');
      } else {
        body = wide ? _table() : Column(children: [for (final r in _rows) _card(r)]);
      }

      final list = MCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          header,
          const SizedBox(height: 10),
          body,
          const SizedBox(height: 10),
          const Text(
            'Lates: the first 3 each cycle are free; then each takes 30 minutes from the 2-hour '
            'permission allowance; once that is used up, each late is half a day unpaid. '
            'Totals are the payroll figures.',
            style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
          ),
        ]),
      );

      if (!wide) {
        return RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: const EdgeInsets.all(14), children: [list]),
        );
      }
      return Padding(
        padding: const EdgeInsets.all(18),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: SingleChildScrollView(child: list)),
          const SizedBox(width: 16),
          SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: MCard(
                child: _selected == null
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 30),
                        child: Center(
                            child: Text('Click a person to see their days.',
                                style: TextStyle(color: AppTheme.textSecondary))),
                      )
                    : _PersonDetail(
                        key: ValueKey('${_selected!['employee_id']}-$_cycleEnd'),
                        row: _selected!,
                        cycleEnd: _cycleEnd,
                        onChanged: _load),
              ),
            ),
          ),
        ]),
      );
    });
  }

  Widget _lateHow(Map<String, dynamic> r, {double size = 12.5}) {
    final free = _n(r, 'lates_free'), adj = _n(r, 'lates_adjusted'), half = _n(r, 'lates_half_day');
    final mins = _n(r, 'late_minutes_adjusted');
    final parts = <InlineSpan>[];
    void add(String t, Color c) {
      if (parts.isNotEmpty) parts.add(const TextSpan(text: ' · '));
      parts.add(TextSpan(text: t, style: TextStyle(color: c, fontWeight: FontWeight.w600)));
    }

    if (free > 0) add('$free free', AppTheme.textPrimary);
    if (adj > 0) add('$adj × 30 min ($mins min)', _late);
    if (half > 0) add('$half × ½ day', _lop);
    if (parts.isEmpty) return Text('—', style: TextStyle(fontSize: size));
    final decision = r['late_decision'] as String?;
    if (decision != null && decision != 'lop') {
      parts.add(TextSpan(
          text: decision == 'waive' ? '  (waived in Late review)' : '  (charged to $decision in Late review)',
          style: const TextStyle(color: AppTheme.textSecondary)));
    }
    return Text.rich(TextSpan(style: TextStyle(fontSize: size, color: AppTheme.textPrimary), children: parts));
  }

  String _leaveText(Map<String, dynamic> r) {
    final out = <String>[];
    for (final (b, k) in const [('CL', 'cl_used'), ('ML', 'ml_used'), ('EL', 'el_used'), ('Comp off', 'comp_off_used')]) {
      if (_n(r, k) > 0) {
        final dates = ((r['leave_dates'] as List?) ?? const [])
            .where((x) => (x['bucket'] as String? ?? '').contains(b == 'Comp off' ? 'Comp' : b))
            .map((x) => _d(x['d']))
            .whereType<DateTime>();
        out.add('$b ${_days(_n(r, k))} (${_dateList(dates)})');
      }
    }
    return out.isEmpty ? '—' : out.join('\n');
  }

  Widget _table() {
    const head = TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textSecondary);
    DataCell num(String t, {Color? c, bool bold = false}) => DataCell(Align(
        alignment: Alignment.centerRight,
        child: Text(t, style: TextStyle(color: c, fontWeight: bold ? FontWeight.w700 : FontWeight.w400))));
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        headingRowColor: WidgetStateProperty.all(const Color(0xFFF4F6FB)),
        headingTextStyle: head,
        columnSpacing: 16,
        horizontalMargin: 10,
        dataRowMinHeight: 52,
        dataRowMaxHeight: 78,
        showCheckboxColumn: false,
        columns: const [
          DataColumn(label: Text('Employee')),
          DataColumn(label: Text('Worked'), numeric: true),
          DataColumn(label: Text('LOP'), numeric: true),
          DataColumn(label: Text('Late'), numeric: true),
          DataColumn(label: Text('Late adjusted as')),
          DataColumn(label: Text('Permission'), numeric: true),
          DataColumn(label: Text('Half\ndays'), numeric: true),
          DataColumn(label: Text('Unpaid\nleave'), numeric: true),
          DataColumn(label: Text('CL / ML / EL')),
        ],
        rows: [
          for (final r in _rows)
            DataRow(
              selected: _selected?['employee_id'] == r['employee_id'],
              color: WidgetStateProperty.resolveWith(
                  (s) => s.contains(WidgetState.selected) ? const Color(0xFFF2F5FF) : null),
              onSelectChanged: (_) => _open(r, true),
              cells: [
                DataCell(Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${r['employee_name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text('${r['employee_id']} · ${r['department'] ?? ''}',
                        style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary)),
                  ],
                )),
                num('${_days(_n(r, 'days_worked'))}/${_n(r, 'working_days')}'),
                num(r['days_lost'] == null ? '—' : _days(_n(r, 'days_lost')),
                    c: _n(r, 'days_lost') > 0 ? _lop : null, bold: true),
                num('${_n(r, 'lates')}', c: _n(r, 'lates') > 0 ? _late : null, bold: true),
                DataCell(ConstrainedBox(constraints: const BoxConstraints(maxWidth: 200), child: _lateHow(r))),
                num(_n(r, 'permissions') == 0 ? '—' : '${_n(r, 'permissions')} · ${_n(r, 'permission_minutes')} min'),
                num(_n(r, 'half_days') == 0 ? '—' : '${_n(r, 'half_days')}'),
                num(_n(r, 'unpaid_leave') == 0 ? '—' : _days(_n(r, 'unpaid_leave')),
                    c: _n(r, 'unpaid_leave') > 0 ? _lop : null),
                DataCell(Text(_leaveText(r), style: const TextStyle(fontSize: 12.5, color: _leave))),
              ],
            ),
        ],
      ),
    );
  }

  Widget _card(Map<String, dynamic> r) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: MCard(
          onTap: () => _open(r, false),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text('${r['employee_name']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              ),
              const Icon(Icons.chevron_right_rounded, color: AppTheme.textSecondary),
            ]),
            Text(
              'Worked ${_days(_n(r, 'days_worked'))} of ${_n(r, 'working_days')} · '
              'Late ${_n(r, 'lates')} · LOP ${r['days_lost'] == null ? '—' : _days(_n(r, 'days_lost'))}',
              style: const TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
            ),
            if (_n(r, 'lates') > 0) ...[const SizedBox(height: 4), _lateHow(r, size: 12)],
          ]),
        ),
      );
}

/// One person: summary, calendar and day-by-day list.
class _PersonDetail extends StatefulWidget {
  final Map<String, dynamic> row;
  final DateTime cycleEnd;
  final Future<void> Function() onChanged;
  const _PersonDetail({super.key, required this.row, required this.cycleEnd, required this.onChanged});

  @override
  State<_PersonDetail> createState() => _PersonDetailState();
}

class _PersonDetailState extends State<_PersonDetail> {
  List<Map<String, dynamic>>? _days0;
  String? _error;

  @override
  void initState() {
    super.initState();
    SupabaseService.fetchAttendanceDayDetail('${widget.row['employee_id']}', widget.cycleEnd).then((d) {
      if (mounted) setState(() => _days0 = d);
    }).catchError((Object e) {
      if (mounted) setState(() => _error = '$e');
    });
  }

  /// Paid/LOP days adjustment for the cycle, the same one as on the salary
  /// master sheet. HR's waits for Management; Management's applies at once.
  Future<void> _adjust() async {
    final r = widget.row;
    final current = (r['days_adjustment_pending'] ?? r['days_adjustment']) as num?;
    final ctrl = TextEditingController(text: current == null ? '' : _days(current));
    final reasonCtrl = TextEditingController(text: (r['days_adjustment_reason'] as String?) ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Adjust days: ${r['employee_name']}'),
        content: SizedBox(
          width: 400,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('LOP this cycle: ${r['days_lost'] == null ? '—' : _days(_n(r, 'days_lost'))} day(s).',
                style: const TextStyle(fontSize: 13)),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(signed: true, decimal: true),
              decoration: const InputDecoration(
                labelText: 'LOP days to add (e.g. 1) or take off (e.g. -1)',
                helperText: 'Half days allowed. 0 removes the adjustment.',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: reasonCtrl,
              decoration: const InputDecoration(labelText: 'Reason', border: OutlineInputBorder()),
            ),
            if (!UserSession.isManagement) ...[
              const SizedBox(height: 8),
              const Text('This applies once Management approves it.',
                  style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary)),
            ],
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(UserSession.isManagement ? 'Apply' : 'Send for approval')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final v = double.tryParse(ctrl.text.trim().replaceAll('+', ''));
    final messenger = ScaffoldMessenger.of(context);
    if (v == null || (v * 2).roundToDouble() != v * 2 || v.abs() > 31) {
      messenger.showSnackBar(const SnackBar(
          backgroundColor: _lop, content: Text('Enter a number of days, in halves (for example 1, 0.5 or -1).')));
      return;
    }
    if (v != 0 && reasonCtrl.text.trim().isEmpty) {
      messenger.showSnackBar(const SnackBar(backgroundColor: _lop, content: Text('A reason is needed.')));
      return;
    }
    final err = await SupabaseService.savePayrollDayAdjustment(
      employeeId: '${r['employee_id']}',
      cycleLabel: attendanceCycleLabel(widget.cycleEnd),
      lopDays: v,
      reason: reasonCtrl.text.trim(),
    );
    messenger.showSnackBar(SnackBar(
      backgroundColor: err == null ? null : _lop,
      content: Text(err != null
          ? 'Could not save: $err'
          : UserSession.isManagement
              ? 'Applied.'
              : 'Sent to Management. Pay changes once they approve.'),
    ));
    if (err == null) await widget.onChanged();
  }

  static Color _dayColor(Map<String, dynamic> d) {
    final t = d['day_type'] as String? ?? '';
    if (t == 'off' || t == 'holiday') return const Color(0xFFF1F5F9);
    if (t == 'not_employed' || t == 'upcoming') return Colors.white;
    if (_n(d, 'lop') > 0) return const Color(0xFFFEE2E2);
    if (d['half_day'] == true) return const Color(0xFFEDE9FE);
    if (t == 'leave') return const Color(0xFFDBEAFE);
    if (d['late_minutes'] != null) return const Color(0xFFFEF3C7);
    if (t == 'present' || t == 'on_duty') return const Color(0xFFDCFCE7);
    return Colors.white;
  }

  Widget _pill(String t, Color c) => Container(
        margin: const EdgeInsets.only(right: 4, top: 3),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(99)),
        child: Text(t, style: TextStyle(fontSize: 11, color: c, fontWeight: FontWeight.w600)),
      );

  List<Widget> _tags(Map<String, dynamic> d) {
    final out = <Widget>[];
    final t = d['day_type'] as String? ?? '';
    final lm = d['late_minutes'] as num?;
    if (lm != null) {
      out.add(_pill('Late $lm min', _late));
      switch (d['late_treatment']) {
        case 'free':
          out.add(_pill('free', _ok));
        case 'permission':
          out.add(_pill('${d['late_charged_minutes']} min permission adjusted', _perm));
        case 'half_day_lop':
          out.add(_pill('½ day LOP · allowance used up', _lop));
      }
    } else if (d['late_treatment'] == 'waived') {
      out.add(_pill('Late waived', _ok));
    }
    if (d['permission_minutes'] != null) {
      out.add(_pill('Permission ${d['permission_minutes']} min${d['permission_over'] == true ? ' (over allowance)' : ''}', _perm));
    }
    if (d['leave_bucket'] != null) {
      final portion = _n(d, 'leave_portion');
      final lop = _n(d, 'leave_lop');
      out.add(_pill('${portion < 1 ? '½ ' : ''}${d['leave_bucket']}${lop > 0 ? ' · unpaid ${_days(lop)}' : ''}',
          lop > 0 ? _lop : (portion < 1 ? _half : _leave)));
    }
    if (t == 'on_duty') out.add(_pill('On duty', _ok));
    if (t == 'absent') out.add(_pill('Absent · unpaid', _lop));
    if (t == 'off') out.add(_pill('Weekly off', AppTheme.textSecondary));
    if (t == 'holiday') out.add(_pill('Holiday', AppTheme.textSecondary));
    if (t == 'not_employed') out.add(_pill('Not employed', AppTheme.textSecondary));
    if (t == 'upcoming') out.add(_pill('Not yet', AppTheme.textSecondary));
    return out;
  }

  Widget _line(String a, String b, {Color? c}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Text(a, style: TextStyle(fontSize: 13, color: c, fontWeight: c != null ? FontWeight.w600 : null))),
          const SizedBox(width: 8),
          Flexible(child: Text(b, textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary))),
        ]),
      );

  Widget _head(String t) => Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 2),
        child: Text(t.toUpperCase(),
            style: const TextStyle(fontSize: 11, letterSpacing: 0.5, fontWeight: FontWeight.w700, color: AppTheme.textSecondary)),
      );

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    final lates = ((r['late_dates'] as List?) ?? const []).cast<Map>();
    final perms = ((r['permission_dates'] as List?) ?? const []).cast<Map>();
    final halfs = ((r['half_day_dates'] as List?) ?? const []).cast<Map>();
    Iterable<DateTime> datesOf(Iterable<Map> xs) => xs.map((x) => _d(x['d'])).whereType<DateTime>();

    final days = _days0;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${r['employee_name']}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      Text('${r['employee_id']} · ${r['department'] ?? ''}',
          style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 6, children: [
        OutlinedButton.icon(
          onPressed: r['days_lost'] == null ? null : _adjust,
          icon: const Icon(Icons.tune_rounded, size: 16),
          label: const Text('Adjust days'),
        ),
        OutlinedButton.icon(
          onPressed: () => context.go(UserSession.role == UserRole.management ? '/management/late-review' : '/late-review'),
          icon: const Icon(Icons.schedule_rounded, size: 16),
          label: const Text('Late review'),
        ),
      ]),
      if (r['days_adjustment'] != null || r['days_adjustment_pending'] != null) ...[
        const SizedBox(height: 6),
        Text(
          [
            if (r['days_adjustment'] != null)
              'Adjusted ${_n(r, 'days_adjustment') > 0 ? '+' : ''}${_days(_n(r, 'days_adjustment'))} LOP day(s)'
                  '${(r['days_adjustment_reason'] as String? ?? '').isNotEmpty ? ' · ${r['days_adjustment_reason']}' : ''}',
            if (r['days_adjustment_pending'] != null)
              'Waiting for Management: ${_n(r, 'days_adjustment_pending') > 0 ? '+' : ''}${_days(_n(r, 'days_adjustment_pending'))}',
          ].join('\n'),
          style: const TextStyle(fontSize: 12, color: _late),
        ),
      ],
      const SizedBox(height: 10),
      Row(children: [
        for (final (v, l, c) in [
          (_days(_n(r, 'days_worked')), 'Worked', AppTheme.textPrimary),
          ('${_n(r, 'lates')}', 'Late', _late),
          (_days(_n(r, 'cl_used') + _n(r, 'ml_used') + _n(r, 'el_used') + _n(r, 'comp_off_used')), 'Leave', _leave),
          (r['days_lost'] == null ? '—' : _days(_n(r, 'days_lost')), 'LOP', _lop),
        ])
          Expanded(
            child: Container(
              margin: const EdgeInsets.only(right: 6),
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(color: const Color(0xFFF8FAFD), borderRadius: BorderRadius.circular(10)),
              child: Column(children: [
                Text(v, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: c)),
                Text(l, style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
              ]),
            ),
          ),
      ]),
      if (days != null) ...[
        const SizedBox(height: 12),
        _calendar(days),
      ],
      _head('Late arrivals (${_n(r, 'lates')})'),
      if (lates.isEmpty) _line('None', ''),
      if (lates.any((x) => x['how'] == 'free'))
        _line('Free', _dateList(datesOf(lates.where((x) => x['how'] == 'free')))),
      for (final x in lates.where((x) => x['how'] == 'permission'))
        _line('${_dm(_d(x['d'])!)} · ${x['min']} min late', '${x['charged']} min permission adjusted', c: _perm),
      if (lates.any((x) => x['how'] == 'half_day_lop'))
        _line('½ day LOP each', _dateList(datesOf(lates.where((x) => x['how'] == 'half_day_lop'))), c: _lop),
      _head('Permission · ${_n(r, 'permission_minutes')} min'),
      if (perms.isEmpty) _line('None', ''),
      for (final x in perms)
        _line(_dm(_d(x['d'])!), '${x['min']} min${x['over'] == true ? ' · after the allowance ran out' : ''}'),
      _head('Leave'),
      _line('CL ${_days(_n(r, 'cl_used'))} · ML ${_days(_n(r, 'ml_used'))} · EL ${_days(_n(r, 'el_used'))}'
          '${_n(r, 'comp_off_used') > 0 ? ' · Comp off ${_days(_n(r, 'comp_off_used'))}' : ''}', ''),
      for (final x in ((r['leave_dates'] as List?) ?? const []).cast<Map>())
        _line(_dm(_d(x['d'])!),
            '${(x['portion'] as num? ?? 1) < 1 ? '½ ' : ''}${x['bucket']}${(x['lop'] as num? ?? 0) > 0 ? ' · unpaid' : ''}'),
      _head('Half days (${halfs.length})'),
      if (halfs.isEmpty) _line('None', ''),
      for (final x in halfs) _line(_dm(_d(x['d'])!), '${x['why'] ?? ''}', c: _half),
      if (_n(r, 'absent_days') > 0) ...[
        _head('Absent without leave'),
        _line(_dateList(days == null ? const [] : days.where((d) => d['day_type'] == 'absent').map((d) => _d(d['day'])!)),
            '${_days(_n(r, 'absent_days'))} day(s) unpaid', c: _lop),
      ],
      _head('Day by day'),
      if (_error != null) Text('Could not load the days: $_error', style: const TextStyle(color: _lop)),
      if (days == null && _error == null) const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
      if (days != null)
        for (final d in days.where((d) => !['not_employed', 'upcoming'].contains(d['day_type'])))
          Container(
            padding: const EdgeInsets.symmetric(vertical: 7),
            decoration: BoxDecoration(
              border: Border(
                bottom: const BorderSide(color: MobileUi.line),
                left: BorderSide(
                    color: _n(d, 'lop') > 0 ? _lop : (d['half_day'] == true ? _half : Colors.transparent), width: 3),
              ),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                width: 52,
                child: Column(children: [
                  Text('${_d(d['day'])!.day}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  Text('${d['weekday']}', style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
                ]),
              ),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (d['check_in'] != null)
                    Text('${d['check_in']} – ${d['check_out'] ?? '…'}', style: const TextStyle(fontSize: 12.5)),
                  Wrap(children: _tags(d)),
                ]),
              ),
            ]),
          ),
    ]);
  }

  Widget _calendar(List<Map<String, dynamic>> days) {
    final first = _d(days.first['day'])!;
    final lead = first.weekday - 1; // Monday first
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        for (final w in const ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
          Expanded(child: Center(child: Text(w, style: const TextStyle(fontSize: 10.5, color: AppTheme.textSecondary)))),
      ]),
      const SizedBox(height: 4),
      GridView.count(
        crossAxisCount: 7,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
        childAspectRatio: 1.25,
        children: [
          for (var i = 0; i < lead; i++) const SizedBox(),
          for (final d in days)
            Container(
              alignment: Alignment.center,
              decoration: BoxDecoration(color: _dayColor(d), borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: MobileUi.line)),
              child: Text('${_d(d['day'])!.day}', style: const TextStyle(fontSize: 11.5)),
            ),
        ],
      ),
      const SizedBox(height: 6),
      Wrap(spacing: 10, runSpacing: 4, children: [
        for (final (c, l) in const [
          (Color(0xFFDCFCE7), 'Present'),
          (Color(0xFFFEF3C7), 'Late (free / permission)'),
          (Color(0xFFEDE9FE), 'Half day'),
          (Color(0xFFDBEAFE), 'Leave'),
          (Color(0xFFFEE2E2), 'LOP'),
          (Color(0xFFF1F5F9), 'Off / holiday'),
        ])
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 10, height: 10, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(2))),
            const SizedBox(width: 4),
            Text(l, style: const TextStyle(fontSize: 10.5, color: AppTheme.textSecondary)),
          ]),
      ]),
    ]);
  }
}
