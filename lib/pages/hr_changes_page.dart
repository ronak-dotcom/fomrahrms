import 'package:flutter/material.dart';

import '../services/supabase_service.dart';

/// HR's edits to attendance, leave and pay wait for Management (Ronak, 30
/// Nov 2026). Management sees them here and approves or rejects each;
/// HR sees the same list for what they sent, and can withdraw one still
/// waiting.
class HrChangesPage extends StatefulWidget {
  final bool forManagement;
  const HrChangesPage({super.key, required this.forManagement});

  @override
  State<HrChangesPage> createState() => _HrChangesPageState();
}

class _HrChangesPageState extends State<HrChangesPage> {
  bool _loading = true;
  List<Map<String, dynamic>> _rows = const [];
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final rows = await SupabaseService.fetchChangeRequests(mineOnly: !widget.forManagement);
    if (!mounted) return;
    setState(() {
      _rows = rows;
      _loading = false;
    });
  }

  Future<void> _decide(Map<String, dynamic> r, bool approve) async {
    String note = '';
    if (!approve) {
      final ctrl = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Reject this change?'),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            decoration: const InputDecoration(
                labelText: 'Reason for HR (optional)', border: OutlineInputBorder()),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Reject')),
          ],
        ),
      );
      if (ok != true) return;
      note = ctrl.text.trim();
    }
    final id = r['id'] as String;
    setState(() => _busy.add(id));
    final res = await SupabaseService.decideChangeRequest(id, approve, note: note);
    if (!mounted) return;
    setState(() => _busy.remove(id));
    final failed = res.startsWith('failed');
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(failed
          ? 'Not applied: ${res.replaceFirst(RegExp(r'^failed:\s*'), '')}'
          : approve ? 'Approved and applied.' : 'Rejected. HR has been told.'),
      backgroundColor: failed ? Colors.red.shade700 : null,
    ));
    await _load();
  }

  Future<void> _withdraw(Map<String, dynamic> r) async {
    final err = await SupabaseService.cancelChangeRequest(r['id'] as String);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(err == null ? 'Withdrawn.' : 'Could not withdraw: $err')));
    await _load();
  }

  static String _when(dynamic iso) {
    final d = DateTime.tryParse('${iso ?? ''}')?.toLocal();
    if (d == null) return '';
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    return '${d.day} ${m[d.month - 1]}, $h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
  }

  static const _statusLabel = {
    'pending': 'Waiting for Management',
    'approved': 'Approved',
    'rejected': 'Rejected',
    'cancelled': 'Withdrawn',
    'superseded': 'Replaced by a later change',
    'failed': 'Not applied',
  };

  Color _statusColor(String s) => switch (s) {
        'pending' => Colors.orange.shade800,
        'approved' => Colors.green.shade700,
        'rejected' || 'failed' => Colors.red.shade700,
        _ => Colors.grey.shade600,
      };

  Widget _card(Map<String, dynamic> r) {
    final status = (r['status'] as String?) ?? '';
    final pending = status == 'pending';
    final id = r['id'] as String;
    final reason = ((r['reason'] as String?) ?? '').trim();
    final note = ((r['decision_note'] as String?) ?? '').trim();
    final by = (r['requested_by'] as String?) ?? '';
    final decidedBy = (r['decided_by'] as String?) ?? '';
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: pending ? const Color(0xFFF5D08A) : Colors.grey.shade200),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text((r['summary'] as String?) ?? '',
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          if (reason.isNotEmpty)
            Text('Reason: $reason', style: TextStyle(fontSize: 12.5, color: Colors.grey.shade800)),
          Text(
            [
              if (widget.forManagement && by.isNotEmpty) 'From $by',
              _when(r['requested_at']),
            ].join(' · '),
            style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
          ),
          const SizedBox(height: 6),
          Text(
            [
              _statusLabel[status] ?? status,
              if (!pending && decidedBy.isNotEmpty) 'by $decidedBy',
              if (!pending && r['decided_at'] != null) _when(r['decided_at']),
            ].join(' · ') +
                (note.isNotEmpty ? ' — $note' : ''),
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _statusColor(status)),
          ),
          if (pending) ...[
            const SizedBox(height: 8),
            if (_busy.contains(id))
              const SizedBox(height: 24, width: 24, child: CircularProgressIndicator(strokeWidth: 2))
            else if (widget.forManagement)
              Row(children: [
                ElevatedButton(onPressed: () => _decide(r, true), child: const Text('Approve')),
                const SizedBox(width: 8),
                OutlinedButton(onPressed: () => _decide(r, false), child: const Text('Reject')),
              ])
            else
              OutlinedButton(onPressed: () => _withdraw(r), child: const Text('Withdraw')),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pending = _rows.where((r) => r['status'] == 'pending').toList();
    final done = _rows.where((r) => r['status'] != 'pending').take(40).toList();
    return Scaffold(
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                  children: [
                    Text(
                      widget.forManagement
                          ? 'Changes HR has made to attendance, leave and pay. Nothing '
                              'changes until you approve; approving applies it exactly as HR set it.'
                          : 'Your changes to attendance, leave and pay apply once Management '
                              'approves them. Until then the record stays as it was.',
                      style: const TextStyle(fontSize: 12.5, color: Color(0xFF6B7280)),
                    ),
                    const SizedBox(height: 12),
                    Text('Waiting (${pending.length})',
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    if (pending.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text('Nothing waiting.', style: TextStyle(color: Color(0xFF9CA3AF))),
                      ),
                    for (final r in pending) ...[_card(r), const SizedBox(height: 8)],
                    if (done.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      const Text('Recent',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 8),
                      for (final r in done) ...[_card(r), const SizedBox(height: 8)],
                    ],
                  ],
                ),
              ),
      ),
    );
  }
}
