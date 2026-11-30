import 'package:flutter/material.dart';

import '../models/app_user.dart';
import '../services/supabase_service.dart';
import '../services/user_store.dart';

/// HR's weekly report, items 9 and 10 (Ronak, 30 Nov 2026):
///  * Add a day's attendance for someone the app failed, with a reason.
///  * Review the days closed automatically at midnight because nobody
///    checked out: confirm the office end time, or correct it.
/// Adding a day or correcting a time is an HR edit, so it applies once
/// Management approves it. Confirming changes nothing and needs no approval.
class AttendanceFixesPage extends StatefulWidget {
  const AttendanceFixesPage({super.key});

  @override
  State<AttendanceFixesPage> createState() => _AttendanceFixesPageState();
}

class _AttendanceFixesPageState extends State<AttendanceFixesPage> {
  bool _loading = true;
  List<Map<String, dynamic>> _missing = const [];
  List<AppUser> _people = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final missing = await SupabaseService.fetchMissingCheckouts();
    final users = await UserStore.load();
    if (!mounted) return;
    setState(() {
      _missing = missing;
      _people = users.where((u) => u.active && !u.exemptFromAttendance).toList()
        ..sort((a, b) => a.name.compareTo(b.name));
      _loading = false;
    });
  }

  void _say(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg), backgroundColor: error ? Colors.red.shade700 : null));
  }

  static String _hhmm(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  static TimeOfDay? _parse(String? s) {
    final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(s ?? '');
    if (m == null) return null;
    return TimeOfDay(hour: int.parse(m.group(1)!), minute: int.parse(m.group(2)!));
  }

  Future<void> _addDay() async {
    AppUser? who;
    DateTime? day;
    TimeOfDay inT = const TimeOfDay(hour: 9, minute: 30);
    TimeOfDay outT = const TimeOfDay(hour: 18, minute: 30);
    final reasonCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text("Add a day's attendance"),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              DropdownButtonFormField<AppUser>(
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Employee', border: OutlineInputBorder()),
                items: _people
                    .map((u) => DropdownMenuItem(value: u, child: Text('${u.name} (${u.employeeId})')))
                    .toList(),
                onChanged: (v) => setD(() => who = v),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                icon: const Icon(Icons.event, size: 18),
                label: Text(day == null
                    ? 'Choose the date'
                    : '${day!.day.toString().padLeft(2, '0')}/${day!.month.toString().padLeft(2, '0')}/${day!.year}'),
                onPressed: () async {
                  final now = DateTime.now();
                  final d = await showDatePicker(
                    context: ctx,
                    initialDate: now,
                    firstDate: now.subtract(const Duration(days: 90)),
                    lastDate: now,
                  );
                  if (d != null) setD(() => day = d);
                },
              ),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final t = await showTimePicker(context: ctx, initialTime: inT);
                      if (t != null) setD(() => inT = t);
                    },
                    child: Text('In ${_hhmm(inT)}'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final t = await showTimePicker(context: ctx, initialTime: outT);
                      if (t != null) setD(() => outT = t);
                    },
                    child: Text('Out ${_hhmm(outT)}'),
                  ),
                ),
              ]),
              const SizedBox(height: 10),
              TextField(
                controller: reasonCtrl,
                decoration: const InputDecoration(
                    labelText: 'Reason (e.g. app did not open at the site)', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 8),
              const Text('This applies once Management approves it.',
                  style: TextStyle(fontSize: 11.5, color: Color(0xFF6B7280))),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Send for approval')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    if (who == null || day == null || reasonCtrl.text.trim().isEmpty) {
      _say('Choose the employee and date, and give a reason.', error: true);
      return;
    }
    if (_hhmm(outT).compareTo(_hhmm(inT)) <= 0) {
      _say('Check-out has to be after check-in.', error: true);
      return;
    }
    final err = await SupabaseService.addAttendanceDay(
      employeeId: who!.employeeId,
      employeeName: who!.name,
      day: day!,
      checkIn: _hhmm(inT),
      checkOut: _hhmm(outT),
      reason: reasonCtrl.text.trim(),
    );
    if (!mounted) return;
    if (err != null) {
      _say(err, error: true);
    } else {
      _say('Sent to Management. The day is added once they approve.');
    }
  }

  Future<void> _confirm(Map<String, dynamic> r) async {
    final err = await SupabaseService.reviewMissingCheckout(r['id'] as String);
    if (!mounted) return;
    _say(err == null ? 'Confirmed.' : 'Could not save: $err', error: err != null);
    await _load();
  }

  Future<void> _correct(Map<String, dynamic> r) async {
    final t = await showTimePicker(
      context: context,
      initialTime: _parse(r['check_out_time'] as String?) ?? const TimeOfDay(hour: 18, minute: 30),
      helpText: 'Actual check-out time',
    );
    if (t == null || !mounted) return;
    if (_hhmm(t).compareTo((r['check_in_time'] as String?) ?? '') <= 0) {
      _say('Check-out has to be after check-in (${r['check_in_time']}).', error: true);
      return;
    }
    final err = await SupabaseService.reviewMissingCheckout(r['id'] as String,
        correctedCheckOut: _hhmm(t), note: 'Check-out corrected by HR to ${_hhmm(t)}');
    if (!mounted) return;
    _say(err == null ? 'Sent to Management. The time changes once they approve.' : 'Could not save: $err',
        error: err != null);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                  children: [
                    Row(children: [
                      const Expanded(
                        child: Text(
                          "If the app failed someone, add the day for them. It applies once "
                          'Management approves.',
                          style: TextStyle(fontSize: 12.5, color: Color(0xFF6B7280)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        onPressed: _addDay,
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Add a day'),
                      ),
                    ]),
                    const SizedBox(height: 18),
                    Text('Check-out missing (${_missing.length})',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    const Text(
                      'People are reminded at 7 PM. A day still open at midnight is closed at '
                      'the office end time. Confirm it, or correct the time if you know it.',
                      style: TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
                    ),
                    const SizedBox(height: 8),
                    if (_missing.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text('Nothing to review.', style: TextStyle(color: Color(0xFF9CA3AF))),
                      ),
                    for (final r in _missing)
                      Card(
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(color: Colors.grey.shade200),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(children: [
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text('${r['employee_name'] ?? ''} · ${r['date'] ?? ''}',
                                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                                Text('In ${r['check_in_time'] ?? ''} · closed at ${r['check_out_time'] ?? ''}',
                                    style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
                              ]),
                            ),
                            TextButton(onPressed: () => _correct(r), child: const Text('Correct')),
                            const SizedBox(width: 4),
                            OutlinedButton(onPressed: () => _confirm(r), child: const Text('Confirm')),
                          ]),
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}
