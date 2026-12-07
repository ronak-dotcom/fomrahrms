import 'dart:typed_data';

import '../utils/xlsx_writer.dart';

/// Excel file for Attendance > Month summary (Ronak, 6 Dec 2026): sheet 1 is
/// one row per person (the screen's table, with every date written out);
/// sheet 2 is every person's day by day.
class AttendanceMonthExport {
  static const _mon = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  static String _dm(String? iso) {
    final d = DateTime.tryParse(iso ?? '');
    return d == null ? '' : '${d.day} ${_mon[d.month - 1]}';
  }

  static num _n(Map r, String k) => (r[k] as num?) ?? 0;

  static String fileName(DateTime cycleEnd) =>
      'Attendance_summary_${_mon[cycleEnd.month - 1]}_${cycleEnd.year}.xlsx';

  static String _lateText(Map r) => ((r['late_dates'] as List?) ?? const []).map((x) {
        final how = switch (x['how']) {
          'free' => 'free',
          'permission' => '${x['charged']} min permission',
          'half_day_lop' => '½ day LOP',
          _ => '',
        };
        return '${_dm(x['d'] as String?)} (${x['min']} min late, $how)';
      }).join('; ');

  static String _permText(Map r) => ((r['permission_dates'] as List?) ?? const [])
      .map((x) => '${_dm(x['d'] as String?)} (${x['min']} min${x['over'] == true ? ', after allowance' : ''})')
      .join('; ');

  static String _halfText(Map r) => ((r['half_day_dates'] as List?) ?? const [])
      .map((x) => '${_dm(x['d'] as String?)} (${x['why'] ?? ''})')
      .join('; ');

  static String _leaveText(Map r) => ((r['leave_dates'] as List?) ?? const []).map((x) {
        final half = ((x['portion'] as num?) ?? 1) < 1 ? '½ ' : '';
        final unpaid = ((x['lop'] as num?) ?? 0) > 0 ? ', unpaid' : '';
        return '${_dm(x['d'] as String?)} ($half${x['bucket']}$unpaid)';
      }).join('; ');

  static String _dayTags(Map d) {
    final out = <String>[];
    final lm = d['late_minutes'];
    if (lm != null) {
      out.add('Late $lm min');
      out.add(switch (d['late_treatment']) {
        'free' => 'free',
        'permission' => '${d['late_charged_minutes']} min permission adjusted',
        'half_day_lop' => '½ day LOP (allowance used up)',
        _ => '',
      });
    }
    if (d['permission_minutes'] != null) {
      out.add('Permission ${d['permission_minutes']} min${d['permission_over'] == true ? ' (after allowance)' : ''}');
    }
    if (d['leave_bucket'] != null) {
      final half = ((d['leave_portion'] as num?) ?? 1) < 1 ? '½ ' : '';
      final lop = ((d['leave_lop'] as num?) ?? 0) > 0 ? ' (unpaid)' : '';
      out.add('$half${d['leave_bucket']}$lop');
    }
    return out.where((s) => s.isNotEmpty).join(' · ');
  }

  static const _dayType = {
    'present': 'Present',
    'on_duty': 'On duty',
    'leave': 'Leave',
    'absent': 'Absent',
    'off': 'Weekly off',
    'holiday': 'Holiday',
    'not_employed': 'Not employed',
    'upcoming': 'Not yet',
  };

  static Uint8List build({
    required List<Map<String, dynamic>> summary,
    required Map<String, List<Map<String, dynamic>>> days,
    required String cycleTitle,
    required int cycleDays,
  }) {
    const t = Xlsx.text, n = Xlsx.number, h = Xlsx.header;
    final s = XlsxSheet('Summary')
      ..freezeRows = 3
      ..freezeColumns = 2
      ..landscape = true;
    s.addRow([XlsxCell('Attendance month summary · $cycleTitle', Xlsx.title)]);
    s.addRow([
      const XlsxCell('Paid days are out of all the days in the cycle (Sundays and holidays are paid). '
          'Lates: first 3 free; then 30 min from the 2-hour permission allowance each; '
          'then ½ day LOP each. LOP is the payroll figure.', Xlsx.note)
    ]);
    const heads = [
      'Employee ID', 'Name', 'Department', 'Days in cycle', 'Paid days', 'Working days', 'Days worked', 'LOP (payroll)',
      'HR adjustment', 'Lates', 'Free', 'Adjusted (30 min each)', 'Minutes adjusted', '½ day LOP lates',
      'Late dates', 'Permissions', 'Permission minutes', 'Permission dates', 'Half days', 'Half-day dates',
      'CL', 'ML', 'EL', 'Comp off', 'Unpaid leave', 'Absent days', 'Leave dates',
    ];
    s.addRow([for (final x in heads) XlsxCell(x, h)], height: 30);
    for (final r in summary) {
      s.addRow([
        XlsxCell(r['employee_id'], t),
        XlsxCell(r['employee_name'], t),
        XlsxCell(r['department'], t),
        XlsxCell(cycleDays, n),
        XlsxCell(r['payable_days'], n),
        XlsxCell(_n(r, 'working_days'), n),
        XlsxCell(_n(r, 'days_worked'), n),
        XlsxCell(r['days_lost'], n),
        XlsxCell(r['days_adjustment'], n),
        XlsxCell(_n(r, 'lates'), n),
        XlsxCell(_n(r, 'lates_free'), n),
        XlsxCell(_n(r, 'lates_adjusted'), n),
        XlsxCell(_n(r, 'late_minutes_adjusted'), n),
        XlsxCell(_n(r, 'lates_half_day'), n),
        XlsxCell(_lateText(r), t),
        XlsxCell(_n(r, 'permissions'), n),
        XlsxCell(_n(r, 'permission_minutes'), n),
        XlsxCell(_permText(r), t),
        XlsxCell(_n(r, 'half_days'), n),
        XlsxCell(_halfText(r), t),
        XlsxCell(r['cl_used'], n),
        XlsxCell(r['ml_used'], n),
        XlsxCell(r['el_used'], n),
        XlsxCell(r['comp_off_used'], n),
        XlsxCell(r['unpaid_leave'], n),
        XlsxCell(_n(r, 'absent_days'), n),
        XlsxCell(_leaveText(r), t),
      ]);
    }
    const widths = [11.0, 24.0, 18.0, 9.0, 9.0, 9.0, 9.0, 9.0, 10.0, 7.0, 7.0, 11.0, 10.0, 10.0, 60.0, 11.0, 11.0, 40.0,
      8.0, 40.0, 6.0, 6.0, 6.0, 8.0, 9.0, 9.0, 50.0];
    for (var i = 0; i < widths.length; i++) {
      s.width(i, widths[i]);
    }

    final d = XlsxSheet('Day by day')
      ..freezeRows = 1
      ..freezeColumns = 2;
    d.addRow([
      for (final x in const ['Employee ID', 'Name', 'Date', 'Day', 'In', 'Out', 'Status', 'Details', 'Half day', 'Unpaid'])
        XlsxCell(x, h)
    ]);
    for (final r in summary) {
      for (final x in days[r['employee_id']] ?? const <Map<String, dynamic>>[]) {
        if (x['day_type'] == 'not_employed') continue;
        d.addRow([
          XlsxCell(r['employee_id'], t),
          XlsxCell(r['employee_name'], t),
          XlsxCell(x['day'], t),
          XlsxCell(x['weekday'], t),
          XlsxCell(x['check_in'], t),
          XlsxCell(x['check_out'], t),
          XlsxCell(_dayType[x['day_type']] ?? x['day_type'], t),
          XlsxCell(_dayTags(x), t),
          XlsxCell(x['half_day'] == true ? (x['half_day_reason'] ?? 'Yes') : '', t),
          XlsxCell((x['lop'] as num?) == 0 ? null : x['lop'], n),
        ]);
      }
    }
    const dw = [11.0, 24.0, 11.0, 6.0, 7.0, 7.0, 11.0, 55.0, 14.0, 8.0];
    for (var i = 0; i < dw.length; i++) {
      d.width(i, dw[i]);
    }
    return Xlsx.build([s, d]);
  }
}
