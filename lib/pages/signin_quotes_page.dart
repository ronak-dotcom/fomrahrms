import 'package:flutter/material.dart';

import '../constants/signin_quotes.dart';
import '../services/supabase_service.dart';
import '../theme/app_theme.dart';

/// Settings > Sign-in quotes (Ronak, 2 Dec 2026): the line shown on the
/// sign-in screen, one per month, edited here without a code change.
/// Management only (the table's rules allow nobody else to save).
class SigninQuotesPage extends StatefulWidget {
  const SigninQuotesPage({super.key});

  @override
  State<SigninQuotesPage> createState() => _SigninQuotesPageState();
}

class _SigninQuotesPageState extends State<SigninQuotesPage> {
  static const _maxLength = 160;
  final _ctrls = {for (var m = 1; m <= 12; m++) m: TextEditingController()};
  final Map<int, String> _saved = {};
  final Map<int, String> _updatedBy = {};
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    for (final c in _ctrls.values) {
      c.addListener(() => setState(() {}));
    }
    _load();
  }

  @override
  void dispose() {
    for (final c in _ctrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await SupabaseService.fetchSigninQuotes();
      for (var m = 1; m <= 12; m++) {
        final row = rows.where((r) => (r['month'] as num?)?.toInt() == m).toList();
        final q = row.isEmpty ? kDefaultSigninQuotes[m]! : (row.first['quote'] as String? ?? '');
        _saved[m] = q;
        _ctrls[m]!.text = q;
        final by = row.isEmpty ? '' : (row.first['updated_by'] as String? ?? '');
        _updatedBy[m] = by == 'default' ? '' : by;
      }
    } catch (e) {
      _error = 'Could not load the quotes: $e';
    }
    if (mounted) setState(() => _loading = false);
  }

  bool get _changed => _ctrls.entries.any((e) => e.value.text.trim() != (_saved[e.key] ?? '').trim());

  String? _problem() {
    for (final e in _ctrls.entries) {
      final t = e.value.text.trim();
      if (t.isEmpty) return '${kMonthNames[e.key - 1]} is empty.';
      if (t.length > _maxLength) return '${kMonthNames[e.key - 1]} is longer than $_maxLength characters.';
    }
    return null;
  }

  Future<void> _save() async {
    final problem = _problem();
    if (problem != null) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(problem), backgroundColor: Colors.red.shade700));
      return;
    }
    setState(() => _saving = true);
    final changed = {
      for (final e in _ctrls.entries)
        if (e.value.text.trim() != (_saved[e.key] ?? '').trim()) e.key: e.value.text.trim(),
    };
    final err = await SupabaseService.saveSigninQuotes(changed);
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(err == null ? 'Saved. The sign-in screen shows the new line from the next visit.' : 'Could not save: $err'),
      backgroundColor: err == null ? null : Colors.red.shade700,
    ));
    if (err == null) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.of(context).size.width < 700;
    final thisMonth = DateTime.now().month;
    if (_loading) return const Center(child: CircularProgressIndicator());
    return SingleChildScrollView(
      padding: EdgeInsets.all(narrow ? 16 : 28),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Sign-in quotes',
                style: TextStyle(fontSize: narrow ? 20 : 24, fontWeight: FontWeight.w700, color: AppTheme.primaryBlue)),
            const SizedBox(height: 6),
            Text(
              'The line everyone sees on the sign-in screen. One per month; it changes on the 1st. '
              'Up to $_maxLength characters.',
              style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: Colors.red.shade700)),
            ],
            const SizedBox(height: 18),
            // What the sign-in screen shows now.
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFEDF0F8),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(children: [
                const Icon(Icons.all_inclusive_rounded, size: 22, color: Color(0xFFA9BEE0)),
                const SizedBox(height: 8),
                Text(_ctrls[thisMonth]!.text.trim().isEmpty ? '—' : _ctrls[thisMonth]!.text.trim(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, height: 1.4)),
                const SizedBox(height: 6),
                Text('Showing now (${kMonthNames[thisMonth - 1]})',
                    style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600)),
              ]),
            ),
            const SizedBox(height: 18),
            for (var m = 1; m <= 12; m++) ...[
              TextField(
                controller: _ctrls[m],
                maxLines: null,
                maxLength: _maxLength,
                decoration: InputDecoration(
                  labelText: kMonthNames[m - 1] + (m == thisMonth ? ' (this month)' : ''),
                  helperText: (_updatedBy[m] ?? '').isEmpty ? null : 'Last changed by ${_updatedBy[m]}',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 6),
            ],
            const SizedBox(height: 8),
            Row(children: [
              ElevatedButton.icon(
                onPressed: _saving || !_changed ? null : _save,
                icon: _saving
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.save_rounded, size: 18),
                label: const Text('Save'),
              ),
              const SizedBox(width: 10),
              if (_changed)
                TextButton(onPressed: _saving ? null : _load, child: const Text('Discard changes')),
            ]),
          ]),
        ),
      ),
    );
  }
}
