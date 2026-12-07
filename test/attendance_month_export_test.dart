import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fomra_hrms/services/attendance_month_export.dart';

Map<String, String> _unzip(List<int> bytes) {
  final a = ZipDecoder().decodeBytes(bytes);
  return {for (final f in a.files) f.name: utf8.decode(f.content as List<int>)};
}

void main() {
  test('month summary workbook: summary and day by day, dates spelled out', () {
    final summary = <Map<String, dynamic>>[
      {
        'employee_id': 'FD-05', 'employee_name': 'Sample', 'department': 'Sales',
        'working_days': 27, 'days_worked': 23, 'days_lost': 6.0, 'days_adjustment': null,
        'lates': 3, 'lates_free': 1, 'lates_adjusted': 1, 'late_minutes_adjusted': 30, 'lates_half_day': 1,
        'permissions': 1, 'permission_minutes': 30, 'half_days': 1,
        'cl_used': 0.5, 'ml_used': 0, 'el_used': 0, 'comp_off_used': 0, 'unpaid_leave': 3.0, 'absent_days': 1,
        'late_dates': [
          {'d': '2026-10-26', 'how': 'free', 'min': 3, 'charged': 0},
          {'d': '2026-11-03', 'how': 'permission', 'min': 17, 'charged': 30},
          {'d': '2026-11-05', 'how': 'half_day_lop', 'min': 8, 'charged': 0},
        ],
        'permission_dates': [{'d': '2026-11-03', 'min': 30, 'over': false}],
        'half_day_dates': [{'d': '2026-11-05', 'why': '½ LOP (late)'}],
        'leave_dates': [{'d': '2026-10-30', 'bucket': 'CL', 'portion': 0.5, 'lop': 0}],
      },
    ];
    final days = {
      'FD-05': [
        {'day': '2026-11-03', 'weekday': 'Tue', 'check_in': '09:47', 'check_out': '18:31', 'day_type': 'present',
         'late_minutes': 17, 'late_treatment': 'permission', 'late_charged_minutes': 30,
         'permission_minutes': 30, 'permission_over': false, 'half_day': false, 'lop': 0},
      ],
    };
    final files = _unzip(AttendanceMonthExport.build(summary: summary, days: days, cycleTitle: 'Nov 2026 cycle', cycleDays: 31));
    final wb = files['xl/workbook.xml']!;
    expect(wb, contains('name="Summary"'));
    expect(wb, contains('name="Day by day"'));
    final s1 = files['xl/worksheets/sheet1.xml']!;
    expect(s1, contains('3 Nov (17 min late, 30 min permission)'));
    expect(s1, contains('5 Nov (8 min late, ½ day LOP)'));
    expect(s1, contains('30 Oct (½ CL)'));
    expect(s1, contains('Days in cycle'));
    expect(s1, isNot(contains('Working days')));
    final s2 = files['xl/worksheets/sheet2.xml']!;
    expect(s2, contains('Late 17 min · 30 min permission adjusted · Permission 30 min'));
    expect(AttendanceMonthExport.fileName(DateTime(2026, 11, 25)), 'Attendance_summary_Nov_2026.xlsx');
  });
}
