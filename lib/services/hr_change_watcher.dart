import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/user_session.dart';

/// The app's one messenger, so a message can be shown whatever screen is open.
final appMessengerKey = GlobalKey<ScaffoldMessengerState>();

/// Tells HR, on any screen, when a change they just saved was held for
/// Management instead of being made (Ronak, 30 Nov 2026: HR's edits to
/// attendance, leave and pay need Management's approval). Without it the
/// screen that saved the change would simply show the old value again.
class HrChangeWatcher {
  static RealtimeChannel? _channel;
  static String _watching = '';

  /// Called on every route change; starts watching once HR is signed in, and
  /// stops when someone else is.
  static void sync() {
    final email = UserSession.email.trim().toLowerCase();
    final shouldWatch = UserSession.loggedIn && UserSession.role == UserRole.hr && email.isNotEmpty;
    if (!shouldWatch) {
      _stop();
      return;
    }
    if (_watching == email && _channel != null) return;
    _stop();
    _watching = email;
    try {
      _channel = Supabase.instance.client
          .channel('hr_change_requests_$email')
          .onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: 'change_requests',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'requested_by_email',
              value: email,
            ),
            callback: (payload) {
              final summary = (payload.newRecord['summary'] as String?) ?? 'Your change';
              appMessengerKey.currentState?.showSnackBar(SnackBar(
                duration: const Duration(seconds: 6),
                content: Text('Sent to Management for approval: $summary. '
                    'It applies once they approve.'),
              ));
            },
          )
          .subscribe();
    } catch (_) {
      _channel = null;
    }
  }

  static void _stop() {
    final c = _channel;
    _channel = null;
    _watching = '';
    if (c != null) {
      try {
        Supabase.instance.client.removeChannel(c);
      } catch (_) {}
    }
  }
}
