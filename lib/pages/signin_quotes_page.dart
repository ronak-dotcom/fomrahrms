import 'package:flutter/material.dart';

import '../constants/signin_quotes.dart';
import '../services/supabase_service.dart';
import '../theme/app_theme.dart';

/// Settings > Sign-in quote (Ronak, 2 Dec 2026): the line shown on the
/// sign-in screen. It stays until Management types a new one here; no code
/// change needed. Management only (the table's rules allow nobody else to
/// save).
class SigninQuotesPage extends StatefulWidget {
  const SigninQuotesPage({super.key});

  @override
  State<SigninQuotesPage> createState() => _SigninQuotesPageState();
}

class _SigninQuotesPageState extends State<SigninQuotesPage> {
  static const _maxLength = 160;
  final _ctrl = TextEditingController();
  String _saved = '';
  String _updatedBy = '';
  DateTime? _updatedAt;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(() => setState(() {}));
    _load();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final row = await SupabaseService.fetchSigninQuoteRow();
      _saved = (row?['quote'] as String?)?.trim().isNotEmpty == true
          ? (row!['quote'] as String).trim()
          : kDefaultSigninQuote;
      final by = (row?['updated_by'] as String?) ?? '';
      _updatedBy = by == 'default' ? '' : by;
      _updatedAt = DateTime.tryParse('${row?['updated_at'] ?? ''}')?.toLocal();
      _ctrl.text = _saved;
    } catch (e) {
      _error = 'Could not load the quote: $e';
    }
    if (mounted) setState(() => _loading = false);
  }

  bool get _changed => _ctrl.text.trim() != _saved;

  Future<void> _save() async {
    final t = _ctrl.text.trim();
    if (t.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text('Type a line first.'), backgroundColor: Colors.red.shade700));
      return;
    }
    setState(() => _saving = true);
    final err = await SupabaseService.saveSigninQuote(t);
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(err == null
          ? 'Saved. Everyone sees the new line the next time the sign-in screen opens.'
          : 'Could not save: $err'),
      backgroundColor: err == null ? null : Colors.red.shade700,
    ));
    if (err == null) await _load();
  }

  static String _date(DateTime d) {
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day} ${m[d.month - 1]} ${d.year}';
  }

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.of(context).size.width < 700;
    if (_loading) return const Center(child: CircularProgressIndicator());
    final preview = _ctrl.text.trim();
    return SingleChildScrollView(
      padding: EdgeInsets.all(narrow ? 16 : 28),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Sign-in quote',
                style: TextStyle(fontSize: narrow ? 20 : 24, fontWeight: FontWeight.w700, color: AppTheme.primaryBlue)),
            const SizedBox(height: 6),
            Text(
              'The line everyone sees on the sign-in screen. It stays until you change it here.',
              style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: Colors.red.shade700)),
            ],
            const SizedBox(height: 18),
            // How it looks on the sign-in screen.
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0xFFEDF0F8),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(children: [
                const Icon(Icons.all_inclusive_rounded, size: 22, color: Color(0xFFA9BEE0)),
                const SizedBox(height: 8),
                Text(preview.isEmpty ? '—' : preview,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, height: 1.4)),
                const SizedBox(height: 6),
                Text(_changed ? 'Preview (not saved yet)' : 'Showing now',
                    style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600)),
              ]),
            ),
            const SizedBox(height: 18),
            TextField(
              controller: _ctrl,
              maxLines: null,
              maxLength: _maxLength,
              decoration: InputDecoration(
                labelText: 'Quote',
                helperText: _updatedBy.isEmpty
                    ? null
                    : 'Last changed by $_updatedBy${_updatedAt != null ? ' on ${_date(_updatedAt!)}' : ''}',
                border: const OutlineInputBorder(),
              ),
            ),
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
                TextButton(onPressed: _saving ? null : () => _ctrl.text = _saved, child: const Text('Undo')),
            ]),
          ]),
        ),
      ),
    );
  }
}
