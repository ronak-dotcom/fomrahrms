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

/// Days in the pay cycle ending [cycleEnd] (30 or 31; 28 or 29 once a year).
/// Salary is per day of the cycle, Sundays and holidays included.
int _cycleDays(DateTime cycleEnd) =>
    DateTime.utc(cycleEnd.year, cycleEnd.month, cycleEnd.day)
        .difference(DateTime.utc(attendanceCycleStart(cycleEnd).year, attendanceCycleStart(cycleEnd).month,
            attendanceCycleStart(cycleEnd).day))
        .inDays +
    1;

/// "26.5/31": days counted out of the days in the cycle (less LOP), or "—"
/// off payroll. The one day count shown (Ronak, 7 Dec 2026: "simple 30 or
/// 31 days").
String _paid(Map<String, dynamic> r, DateTime cycleEnd) =>
    r['payable_days'] == null ? '—' : '${_days(_n(r, 'payable_days'))}/${_cycleDays(cycleEnd)}';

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
      final bytes = AttendanceMonthExport.build(
          summary: rows, days: days, cycleTitle: _cycleTitle, cycleDays: _cycleDays(_cycleEnd));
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
      // A wide window: the calendar needs the room to show each day's details.
      showDialog<void>(
        context: context,
        builder: (ctx) {
          final w = MediaQuery.of(ctx).size.width;
          return Dialog(
            insetPadding: const EdgeInsets.all(24),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: SizedBox(
              width: w > 1100 ? 1040 : w - 48,
              child: Stack(children: [
                SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 20, 22, 22),
                  child: _PersonDetail(row: r, cycleEnd: _cycleEnd, onChanged: _load, big: true),
                ),
                Positioned(
                  top: 6,
                  right: 6,
                  child: IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ),
              ]),
            ),
          );
        },
      ).then((_) {
        if (mounted) setState(() => _selected = null);
      });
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
            'Days: out of the 30 or 31 days in the cycle, Sundays and holidays included, '
            'less LOP. Totals are the payroll figures. Click a person for their calendar.',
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
      return SingleChildScrollView(padding: const EdgeInsets.all(18), child: list);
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
    // A minimum width from the text's length: the column is otherwise sized
    // before the web font loads, and the wider font then got cut off.
    DataCell num(String t, {Color? c, bool bold = false}) => DataCell(ConstrainedBox(
        constraints: BoxConstraints(minWidth: t.length * 8.5 + 6),
        child: Align(
          alignment: Alignment.centerRight,
          child: Text(t, softWrap: false, style: TextStyle(color: c, fontWeight: bold ? FontWeight.w700 : FontWeight.w400)),
        )));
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
          DataColumn(label: Text('Days'), numeric: true),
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
                num(_paid(r, _cycleEnd), bold: true),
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
              'Days ${_paid(r, _cycleEnd).replaceAll('/', ' of ')} · '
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
  /// Desktop window: each day's details inside the calendar. Otherwise
  /// (phones) the calendar shows colours, and tapping a day shows its details.
  final bool big;
  const _PersonDetail(
      {required this.row, required this.cycleEnd, required this.onChanged, this.big = false});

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
          (_paid(r, widget.cycleEnd), 'Days', AppTheme.textPrimary),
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
                FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(v, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: c))),
                Text(l, style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
              ]),
            ),
          ),
      ]),
      const SizedBox(height: 12),
      if (_error != null) Text('Could not load the days: $_error', style: const TextStyle(color: _lop)),
      if (days == null && _error == null) const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
      if (days != null) _calendar(days),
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
    ]);
  }

  // ── Calendar (7 Dec 2026): stronger colours, CL / ML / EL / sandwich apart,
  // half days in two colours, and each day's details inside the day.

  static const _cPresent = Color(0xFFBBF7D0);
  static const _cLate = Color(0xFFFDE68A);
  static const _cLop = Color(0xFFFCA5A5);
  static const _cAbsent = Color(0xFFF87171);
  static const _cCL = Color(0xFF93C5FD);
  static const _cML = Color(0xFFF9A8D4);
  static const _cEL = Color(0xFF5EEAD4);
  static const _cComp = Color(0xFFC4B5FD);
  static const _cSandwich = Color(0xFFFDBA74);
  static const _cOff = Color(0xFFE5E7EB);
  static const _cHoliday = Color(0xFFD1D5DB);

  static const _kLate = Color(0xFFB45309);
  static const _kPerm = Color(0xFF0E7490);
  static const _kLop = Color(0xFFB91C1C);
  static const _kCL = Color(0xFF1D4ED8);
  static const _kML = Color(0xFFBE185D);
  static const _kEL = Color(0xFF0F766E);
  static const _kComp = Color(0xFF6D28D9);
  static const _kFree = Color(0xFF15803D);
  static const _kSandwich = Color(0xFFC2410C);

  static Color _leaveColor(String? bucket) {
    final b = bucket ?? '';
    if (b.contains('ML')) return _cML;
    if (b.contains('EL')) return _cEL;
    if (b.contains('Comp')) return _cComp;
    if (b.contains('LOP')) return _cLop;
    return _cCL;
  }

  static Color _leaveChip(String? bucket) {
    final b = bucket ?? '';
    if (b.contains('ML')) return _kML;
    if (b.contains('EL')) return _kEL;
    if (b.contains('Comp')) return _kComp;
    if (b.contains('LOP')) return _kLop;
    return _kCL;
  }

  /// Minutes between "HH:MM" times, or null.
  static int? _worked(Map d) {
    int? m(String? t) {
      final x = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(t ?? '');
      return x == null ? null : int.parse(x.group(1)!) * 60 + int.parse(x.group(2)!);
    }
    final a = m(d['check_in'] as String?), b = m(d['check_out'] as String?);
    return (a == null || b == null) ? null : b - a;
  }

  /// Worked a full day (7 hours or more) yet a leave is recorded for it.
  static bool _needsCheck(Map d) {
    if (d['leave_bucket'] == null || d['day_type'] != 'present') return false;
    final w = _worked(d);
    return w != null && w >= 7 * 60;
  }

  /// One colour, or two for a half day (top-left / bottom-right).
  static (Color, Color?) _cellColors(Map<String, dynamic> d) {
    final t = d['day_type'] as String? ?? '';
    if (t == 'not_employed') return (const Color(0xFFF9FAFB), null);
    if (t == 'upcoming') return (Colors.white, null);
    if (d['sandwich'] == true) return (_cSandwich, null);
    if (t == 'off') return (_cOff, null);
    if (t == 'holiday') return (_cHoliday, null);
    if (t == 'absent') return (_cAbsent, null);
    final portion = _n(d, 'leave_portion');
    final leaveLop = _n(d, 'leave_lop');
    if (t == 'leave') {
      final c = leaveLop > 0 && leaveLop >= portion ? _cLop : _leaveColor(d['leave_bucket'] as String?);
      return portion < 1 ? (c, _cLop) : (c, null);
    }
    final base = d['late_minutes'] != null ? _cLate : _cPresent;
    if (d['late_treatment'] == 'half_day_lop') return (base, _cLop);
    if (d['leave_bucket'] != null && portion < 1) {
      return (base, leaveLop > 0 ? _cLop : _leaveColor(d['leave_bucket'] as String?));
    }
    if (_n(d, 'lop') > 0) return (_cLop, null);
    return (base, null);
  }

  Widget _chip(String t, Color c) => Container(
        margin: const EdgeInsets.only(right: 3, top: 3),
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
        decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(5)),
        child: Text(t, style: const TextStyle(fontSize: 10.5, color: Colors.white, fontWeight: FontWeight.w700)),
      );

  static String? _kindOf(String? leaveType) {
    final t = (leaveType ?? '').toLowerCase();
    if (t.contains('medical') || t.contains('sick')) return 'ML';
    if (t.contains('earned')) return 'EL';
    if (t.contains('comp')) return 'Comp off';
    if (t.contains('casual')) return 'CL';
    return null;
  }

  /// Short labels for inside a day.
  List<Widget> _chips(Map<String, dynamic> d) {
    final out = <Widget>[];
    final lm = d['late_minutes'] as num?;
    if (lm != null) {
      out.add(_chip('Late ${lm}m', _kLate));
      switch (d['late_treatment']) {
        case 'free':
          out.add(_chip('free', _kFree));
        case 'permission':
          out.add(_chip('${d['late_charged_minutes']}m from allowance', _kPerm));
        case 'half_day_lop':
          out.add(_chip('½ LOP', _kLop));
      }
    } else if (d['late_treatment'] == 'waived') {
      out.add(_chip('Late waived', _kFree));
    }
    if (d['permission_minutes'] != null) {
      out.add(_chip('Permission ${d['permission_minutes']}m${d['permission_over'] == true ? '*' : ''}', _kPerm));
    }
    if (d['leave_bucket'] != null) {
      final portion = _n(d, 'leave_portion');
      var b = '${d['leave_bucket']}';
      // Unpaid leave still says what kind it was (medical, earned, ...).
      if (b == 'LOP') b = _kindOf(d['leave_type'] as String?) ?? 'LOP';
      out.add(_chip('${portion < 1 ? '½ ' : ''}$b', _leaveChip(b)));
      if (_n(d, 'leave_lop') > 0 && b != 'LOP') out.add(_chip('unpaid', _kLop));
    }
    if (d['sandwich'] == true) out.add(_chip('Sandwich', _kSandwich));
    if (d['day_type'] == 'absent') out.add(_chip('Absent · LOP', _kLop));
    if (d['day_type'] == 'on_duty') out.add(_chip('On duty', _kFree));
    return out;
  }

  String _cellText(Map<String, dynamic> d) {
    final t = d['day_type'] as String? ?? '';
    if (d['check_in'] != null) return '${d['check_in']}–${d['check_out'] ?? '…'}';
    if (d['sandwich'] == true) return 'Leave (off day)';
    return switch (t) {
      'off' => 'Weekly off',
      'holiday' => 'Holiday',
      'absent' => 'No check-in, no leave',
      'leave' => '${d['leave_type'] ?? 'Leave'}',
      'on_duty' => 'On duty',
      'not_employed' => 'Not employed',
      _ => '',
    };
  }

  void _showDay(Map<String, dynamic> d) {
    final day = _d(d['day'])!;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${d['weekday']}, ${_dm(day)}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(_cellText(d), style: const TextStyle(color: AppTheme.textSecondary)),
          const SizedBox(height: 8),
          Wrap(children: _tags(d)),
          if (_needsCheck(d)) ...[
            const SizedBox(height: 8),
            const Text('Check: a full day was worked, yet a leave is recorded.',
                style: TextStyle(color: _kLop, fontWeight: FontWeight.w600)),
          ],
          if (_changeable(d)) ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  _change(d);
                },
                icon: const Icon(Icons.edit_calendar_rounded, size: 18),
                label: const Text('Change this day'),
              ),
            ),
          ],
        ]),
      ),
    );
  }

  // ── Change this day (7 Dec 2026) ────────────────────────────────────
  // HR and Management can count a day differently: an absent day as leave
  // or on duty, a late waived, an unpaid leave paid (or the other way), a
  // leave from another balance. change_attendance_day() does it; HR's
  // change waits for Management.

  static bool _changeable(Map d) {
    final t = d['day_type'] as String? ?? '';
    return t == 'absent' || d['late_minutes'] != null || d['leave_bucket'] != null;
  }

  /// The choices for this day: (action, bucket, label, needs portion).
  List<(String, String?, String, bool)> _choices(Map<String, dynamic> d) {
    final out = <(String, String?, String, bool)>[];
    final t = d['day_type'] as String? ?? '';
    if (t == 'absent') {
      for (final (b, l) in const [('CL', 'CL'), ('ML', 'ML'), ('EL', 'EL'), ('COMP', 'Comp off')]) {
        out.add(('leave', b, l, true));
      }
      out.add(('on_duty', null, 'Present / on duty', false));
    }
    if (d['late_minutes'] != null) {
      out.add(('waive_late', null, 'Waive the late', false));
      if (d['late_treatment'] == 'half_day_lop' && d['leave_bucket'] == null) {
        for (final b in const ['CL', 'ML', 'EL']) {
          out.add(('half_for_late', b, '½ $b instead', false));
        }
      }
    }
    if (d['leave_bucket'] != null) {
      final unpaid = _n(d, 'leave_lop') > 0;
      final current = '${d['leave_bucket']}';
      for (final b in const ['CL', 'ML', 'EL']) {
        if (unpaid) {
          out.add(('leave_paid', b, '$b (paid)', false));
        } else if (!current.contains(b)) {
          out.add(('leave_type', b, 'From $b instead', false));
        }
      }
      if (!unpaid) out.add(('leave_unpaid', null, 'Make unpaid', false));
    }
    return out;
  }

  static Color _choiceColor(String action, String? b) => switch (action) {
        'on_duty' || 'waive_late' => _cPresent,
        'leave_unpaid' => _cLop,
        _ => switch (b) { 'ML' => _cML, 'EL' => _cEL, 'COMP' => _cComp, _ => _cCL },
      };

  String _now(Map<String, dynamic> d) {
    final parts = <String>[];
    final t = d['day_type'] as String? ?? '';
    if (t == 'absent') parts.add('Absent · 1 day LOP');
    final lm = d['late_minutes'];
    if (lm != null) {
      parts.add('Late $lm min · ${switch (d['late_treatment']) {
        'free' => 'free',
        'permission' => '${d['late_charged_minutes']} min from allowance',
        'half_day_lop' => '½ day LOP (allowance used up)',
        _ => '',
      }}');
    }
    if (d['leave_bucket'] != null) {
      final b = '${d['leave_bucket']}' == 'LOP' ? (_kindOf(d['leave_type'] as String?) ?? 'Leave') : '${d['leave_bucket']}';
      parts.add('${_n(d, 'leave_portion') < 1 ? '½ ' : ''}$b${_n(d, 'leave_lop') > 0 ? ' · unpaid' : ' · paid'}');
    }
    return parts.join('  ·  ');
  }

  Future<void> _change(Map<String, dynamic> d) async {
    final r = widget.row;
    final day = _d(d['day'])!;
    final choices = _choices(d);
    if (choices.isEmpty) return;
    final balances = await SupabaseService.leaveBalanceOn('${r['employee_id']}', day);
    if (!mounted) return;
    String balanceOf(String? b) {
      if (b == null || b == 'COMP') return '';
      final x = balances[b];
      if (x == null) return '';
      final usable = (x['usable'] as num?) ?? (x['available'] as num?) ?? 0;
      if (b == 'EL' && usable <= 0) return 'none available';
      return '${_days(usable)} left${b == 'CL' ? ' this month' : ''}';
    }

    var picked = choices.first;
    var portion = 'full';
    var scope = 'day';
    final reason = TextEditingController();
    final isMgmt = UserSession.isManagement;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: Text('Change ${d['weekday']}, ${_dm(day)}'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${r['employee_name']} · ${r['employee_id']}${d['check_in'] != null ? ' · in ${d['check_in']}' : ''}',
                    style: const TextStyle(fontSize: 12.5, color: AppTheme.textSecondary)),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: const Color(0xFFFEE2E2), borderRadius: BorderRadius.circular(10)),
                  child: Text('Now: ${_now(d)}', style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
                const SizedBox(height: 12),
                const Text('CHANGE TO', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textSecondary)),
                const SizedBox(height: 6),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final c in choices)
                    InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => setD(() => picked = c),
                      child: Container(
                        width: 200,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: identical(c, picked) ? const Color(0xFFEFF6FF) : Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: identical(c, picked) ? const Color(0xFF1D4ED8) : const Color(0xFFE5E7EB), width: 1.5),
                        ),
                        child: Row(children: [
                          Container(width: 12, height: 12,
                              decoration: BoxDecoration(color: _choiceColor(c.$1, c.$2), borderRadius: BorderRadius.circular(3))),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(c.$3, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                              if (balanceOf(c.$2).isNotEmpty)
                                Text(balanceOf(c.$2), style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary)),
                            ]),
                          ),
                        ]),
                      ),
                    ),
                ]),
                if (picked.$4) ...[
                  const SizedBox(height: 12),
                  const Text('HOW MUCH', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textSecondary)),
                  const SizedBox(height: 6),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'full', label: Text('Full day')),
                      ButtonSegment(value: 'first', label: Text('First half')),
                      ButtonSegment(value: 'second', label: Text('Second half')),
                    ],
                    selected: {portion},
                    onSelectionChanged: (v) => setD(() => portion = v.first),
                  ),
                ],
                if (picked.$1 == 'leave_paid' || picked.$1 == 'leave_unpaid') ...[
                  const SizedBox(height: 12),
                  const Text('APPLY TO', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textSecondary)),
                  const SizedBox(height: 6),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'day', label: Text('This day')),
                      ButtonSegment(value: 'leave', label: Text('The whole leave')),
                    ],
                    selected: {scope},
                    onSelectionChanged: (v) => setD(() => scope = v.first),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: reason,
                  maxLines: 2,
                  decoration: const InputDecoration(labelText: 'Reason', border: OutlineInputBorder()),
                ),
                if (!isMgmt) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: const Color(0xFFFEF3C7), borderRadius: BorderRadius.circular(8)),
                    child: const Text('This goes to Management. The day stays as it is until they approve.',
                        style: TextStyle(fontSize: 12, color: Color(0xFF92400E))),
                  ),
                ],
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(isMgmt ? 'Apply' : 'Send for approval')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (reason.text.trim().isEmpty) {
      messenger.showSnackBar(const SnackBar(backgroundColor: _lop, content: Text('A reason is needed.')));
      return;
    }
    try {
      final half = picked.$1 == 'half_for_late';
      final res = await SupabaseService.changeAttendanceDay(
        employeeId: '${r['employee_id']}',
        day: day,
        action: half ? 'leave' : picked.$1,
        bucket: picked.$2,
        portion: half ? 'first' : portion,
        scope: scope,
        reason: reason.text.trim(),
      );
      messenger.showSnackBar(SnackBar(
          content: Text(res == 'sent'
              ? 'Sent to Management. ${_dm(day)} changes once they approve.'
              : '${_dm(day)} changed.')));
      final fresh = await SupabaseService.fetchAttendanceDayDetail('${r['employee_id']}', widget.cycleEnd);
      if (mounted) setState(() => _days0 = fresh);
      await widget.onChanged();
    } catch (e) {
      messenger.showSnackBar(SnackBar(
          backgroundColor: _lop,
          content: Text('Could not change ${_dm(day)}: ${e is PostgrestException ? e.message : e}')));
    }
  }

  Widget _calendar(List<Map<String, dynamic>> days) {
    final big = widget.big;
    final first = _d(days.first['day'])!;
    final lead = first.weekday - 1; // Monday first
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    Widget cell(Map<String, dynamic> d) {
      final (c1, c2) = _cellColors(d);
      final muted = ['off', 'holiday', 'not_employed', 'upcoming'].contains(d['day_type']);
      final check = _needsCheck(d);
      return GestureDetector(
        onTap: big ? (_changeable(d) ? () => _change(d) : null) : () => _showDay(d),
        child: Container(
          padding: EdgeInsets.all(big ? 7 : 4),
          decoration: BoxDecoration(
            color: c2 == null ? c1 : null,
            gradient: c2 == null
                ? null
                : LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [c1, c1, c2, c2],
                    stops: const [0, 0.5, 0.5, 1]),
            borderRadius: BorderRadius.circular(big ? 9 : 7),
            border: Border.all(color: check ? _kLop : Colors.black.withValues(alpha: 0.06), width: check ? 1.5 : 1),
          ),
          child: big
              ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Text('${_d(d['day'])!.day}',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800,
                            color: muted ? AppTheme.textSecondary : AppTheme.textPrimary)),
                    const Spacer(),
                    if (check)
                      const Text('CHECK', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: _kLop)),
                  ]),
                  Text(_cellText(d), maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 10.5, color: Color(0xFF374151))),
                  Wrap(children: _chips(d)),
                ])
              : Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text('${_d(d['day'])!.day}',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700,
                          color: muted ? AppTheme.textSecondary : AppTheme.textPrimary)),
                  if (check)
                    const Text('!', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: _kLop)),
                ]),
        ),
      );
    }

    final rows = <Widget>[];
    final cells = <Widget?>[for (var i = 0; i < lead; i++) null, for (final d in days) cell(d)];
    for (var i = 0; i < cells.length; i += 7) {
      rows.add(Padding(
        padding: EdgeInsets.only(bottom: big ? 6 : 4),
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var j = 0; j < 7; j++) ...[
              if (j > 0) SizedBox(width: big ? 6 : 4),
              Expanded(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: big ? 82 : 40),
                  child: (i + j < cells.length ? cells[i + j] : null) ?? const SizedBox(),
                ),
              ),
            ],
          ]),
        ),
      ));
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        for (final w in names)
          Expanded(
            child: Center(
              child: Text(big ? w : w.substring(0, 1),
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.textSecondary)),
            ),
          ),
      ]),
      const SizedBox(height: 6),
      ...rows,
      const SizedBox(height: 6),
      Wrap(spacing: 12, runSpacing: 6, children: [
        for (final (c, l) in const [
          (_cPresent, 'Present'),
          (_cLate, 'Late (free / permission)'),
          (_cLop, 'LOP (½ or full)'),
          (_cAbsent, 'Absent'),
          (_cCL, 'CL'),
          (_cML, 'ML'),
          (_cEL, 'EL'),
          (_cComp, 'Comp off'),
          (_cSandwich, 'Sandwich'),
          (_cOff, 'Weekly off'),
          (_cHoliday, 'Holiday'),
        ])
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 13, height: 13, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
            const SizedBox(width: 5),
            Text(l, style: const TextStyle(fontSize: 11.5, color: Color(0xFF374151))),
          ]),
        Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 13,
            height: 13,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(3),
              gradient: const LinearGradient(
                  colors: [_cLate, _cLate, _cCL, _cCL], stops: [0, 0.5, 0.5, 1],
                  begin: Alignment.topLeft, end: Alignment.bottomRight),
            ),
          ),
          const SizedBox(width: 5),
          const Text('Half day (two colours)', style: TextStyle(fontSize: 11.5, color: Color(0xFF374151))),
        ]),
      ]),
      const SizedBox(height: 4),
      Text(
        '* permission after the 2-hour allowance ran out.  '
        '${big ? 'CHECK' : '!'} = a full day worked, yet a leave is recorded.'
        '${big ? '  Click a day to change it.' : '  Tap a day for its details and to change it.'}',
        style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
      ),
    ]);
  }
}
