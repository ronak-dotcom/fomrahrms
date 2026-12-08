import 'package:flutter_test/flutter_test.dart';
import 'package:fomra_hrms/services/screen_usage.dart';

void main() {
  test('the same screen counts together across roles', () {
    expect(ScreenUsage.normalize('/management/leave/apply'), '/leave/apply');
    expect(ScreenUsage.normalize('/employee/leave/apply'), '/leave/apply');
    expect(ScreenUsage.normalize('/attendance/hr/check-in'), '/attendance/check-in');
    expect(ScreenUsage.normalize('/employee'), '/dashboard');
    expect(ScreenUsage.normalize('/employee/home'), '/dashboard');
    expect(ScreenUsage.normalize('/employee-management'), '/employee-management');
  });

  test('sign-in and token links are not recorded', () {
    expect(ScreenUsage.normalize('/login'), isNull);
    expect(ScreenUsage.normalize('/set-password/abc123'), isNull);
    expect(ScreenUsage.normalize('/onboarding-form/xyz'), isNull);
  });

  test('labels', () {
    expect(ScreenUsage.label('/leave/permission'), 'Apply permission');
    expect(ScreenUsage.label('/something-new'), 'Something new');
  });
}
