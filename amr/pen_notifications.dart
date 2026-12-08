import 'dart:async';
import 'dart:io';

/// Sends app events to the notification service on this Denial session's bus.
class PenNotifications {
  PenNotifications(this.desktopEntry, this.appName);

  final String desktopEntry;
  final String appName;
  Future<void> _pending = Future<void>.value();
  String _playbackId = '0';

  void post(String category, String title, String body) {
    final desktop = Platform.environment['DENIAL_PORT_DESKTOP'];
    if (desktop == null) return;
    _pending = _pending.then((_) async {
      final playback = category == 'music.playing';
      try {
        final result = await Process.run('$desktop/bin/denial-notify', [
          desktopEntry, category, appName, title, body, playback ? _playbackId : '0',
        ]);
        if (result.exitCode == 0 && playback) {
          _playbackId = result.stdout.toString().trim();
        }
      } on ProcessException {
        // Notification delivery is optional while the desktop is exiting.
      }
    });
  }
}
