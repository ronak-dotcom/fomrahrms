import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// App usage (Ronak, 8 Dec 2026): notes which screen each signed-in person
/// opens, so Management can see what is used beyond check-in and check-out
/// (Reports > App usage). Only the screen and the time are sent; the server
/// adds who and their role. Nothing typed on a screen is recorded.
class ScreenUsage {
  static final _queue = <Map<String, String>>[];
  static String? _last;
  static Timer? _timer;

  /// Public pages, sign-in and links that carry a token are not recorded.
  static const _skip = [
    '/login', '/onboarding-form', '/pre-offer', '/set-password',
    '/reset-password', '/candidate-application',
  ];

  /// '/management/leave/apply' and '/employee/leave/apply' are the same
  /// screen for different roles: drop the role part so they count together.
  static String? normalize(String path) {
    var p = path.split('?').first;
    if (p.length > 1 && p.endsWith('/')) p = p.substring(0, p.length - 1);
    if (_skip.any((s) => p == s || p.startsWith('$s/'))) return null;
    p = p.replaceFirst(RegExp(r'^/(management|manager|employee|hr|staff)(?=/|$)'), '');
    p = p.replaceFirst('/attendance/hr/', '/attendance/');
    if (p.isEmpty || p == '/' || p == '/home') p = '/dashboard';
    return p;
  }

  static String get _platform {
    if (kIsWeb) return 'web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.android => 'android',
      TargetPlatform.iOS => 'ios',
      _ => defaultTargetPlatform.name,
    };
  }

  /// Called on every route change. Repeats of the same screen count once.
  static void log(String path) {
    final screen = normalize(path);
    if (screen == null || screen == _last) return;
    final SupabaseClient db;
    try {
      db = Supabase.instance.client;
    } catch (_) {
      return;
    }
    if (db.auth.currentSession == null) return;
    _last = screen;
    _queue.add({
      'screen': screen,
      'at': DateTime.now().toUtc().toIso8601String(),
      'platform': _platform,
    });
    if (_queue.length >= 10) {
      flush();
    } else {
      _timer ??= Timer(const Duration(seconds: 30), flush);
    }
  }

  /// Sends what is waiting: every 30 seconds, at 10 screens, and when the
  /// app goes to the background. A failure is dropped quietly; usage
  /// figures are not worth bothering anyone about.
  static Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    if (_queue.isEmpty) return;
    final batch = List<Map<String, String>>.from(_queue);
    _queue.clear();
    try {
      await Supabase.instance.client.rpc('log_screen_views', params: {'p_events': batch});
    } catch (_) {}
  }

  /// Forget the last screen on sign-out, so the next person's first screen
  /// counts.
  static void reset() => _last = null;

  /// Names people know the screens by. Anything not listed is named from
  /// its path.
  static const labels = <String, String>{
    '/dashboard': 'Home',
    '/attendance': 'Attendance',
    '/attendance/check-in': 'Check in',
    '/attendance/check-out': 'Check out',
    '/attendance/check-in-out': 'Check in / out',
    '/my-attendance': 'My attendance',
    '/attendance-leaves': 'My attendance & leave',
    '/attendance-confirmation': 'Attendance confirmation',
    '/attendance-management': 'Attendance records',
    '/attendance-range': 'Attendance by date range',
    '/attendance-month-summary': 'Month summary',
    '/attendance/late-coming': 'Late coming',
    '/attendance/gps-tracking': 'Live location',
    '/attendance/employee-attendance-calendar': 'Attendance calendar',
    '/attendance/employee-records': 'Attendance records',
    '/location-history': 'Location history',
    '/missing-checkouts': 'Missing check-outs',
    '/joiner-attendance': 'New joiners',
    '/late-review': 'Late review',
    '/leave': 'Leave',
    '/my-leave': 'My leave',
    '/leave/apply': 'Apply leave',
    '/leave/permission': 'Apply permission',
    '/permission': 'Apply permission',
    '/leave/compoff': 'Apply comp off',
    '/leave/balance': 'Leave balance',
    '/leave/overview': 'Leave overview',
    '/leave/approvals': 'Leave approvals',
    '/leave/team-approvals': 'Team leave approvals',
    '/leave/staff-portal-approvals': 'Leave approvals',
    '/leave/employee-records': 'Leave records',
    '/leave-management': 'Leave records',
    '/my-team/leave-approvals': 'Team leave approvals',
    '/my-team/records': 'My team',
    '/on-duty': 'On duty',
    '/approvals': 'Approvals',
    '/hr-changes': 'HR changes',
    '/sent-for-approval': 'Sent for approval',
    '/exits': 'Exits',
    '/salary-approvals': 'Salary approvals',
    '/onroll-approvals': 'Confirmations',
    '/kra-approvals': 'KRA approvals',
    '/form-approvals': 'Form approvals',
    '/my-payslips': 'My payslips',
    '/payslips': 'Payslips',
    '/payroll-management': 'Payroll',
    '/salary-master-sheet': 'Salary master sheet',
    '/salary-hike-engine': 'Salary review',
    '/my-profile': 'My profile',
    '/profile': 'My profile',
    '/my-details': 'My details',
    '/my-journey': 'My journey',
    '/notifications': 'Notifications',
    '/employee-management': 'Employees',
    '/employee-management/add': 'Add employee',
    '/employee-management/records': 'Employee records',
    '/employee-management/reporting-managers': 'Reporting managers',
    '/employee-onboarding': 'Joining forms',
    '/interview-process': 'Interviews',
    '/interview-review': 'Interview review',
    '/my-team/interview-review': 'Interview review',
    '/candidate-detail': 'Candidate',
    '/interview-form': 'Interview form',
    '/reports-analytics': 'Reports',
    '/app-usage': 'App usage',
    '/settings': 'Settings',
    '/signin-quotes': 'Sign-in quote',
    '/administration': 'Administration',
    '/location-management': 'Office locations',
    '/app-health': 'App health',
    '/email-logs': 'Email logs',
    '/my-tasks': 'My tasks',
    '/my-tasks/add': 'Add task',
    '/tasks': 'Tasks',
    '/tasks/add': 'Add task',
    '/task-management': 'Tasks',
    '/task-management/add': 'Add task',
    '/lead-management': 'Leads',
    '/lead-management/leads': 'Leads',
    '/maintenance-management': 'Maintenance',
    '/my-maintenance': 'My maintenance requests',
    '/kra': 'KRA',
    '/my-kra': 'My KRA',
    '/kra-management': 'KRA',
    '/appraisal': 'Appraisal',
    '/appraisals': 'Appraisals',
    '/my-team/appraisal-received': 'Appraisals received',
    '/performance-management': 'Performance',
  };

  static String label(String screen) {
    final known = labels[screen];
    if (known != null) return known;
    final last = screen.split('/').where((s) => s.isNotEmpty).lastOrNull ?? screen;
    final words = last.replaceAll('-', ' ');
    return words.isEmpty ? screen : words[0].toUpperCase() + words.substring(1);
  }
}
