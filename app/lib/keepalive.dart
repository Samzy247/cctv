import 'package:flutter/services.dart';

/// Talks to the native KeepAliveService (foreground service) added at build time.
class BackgroundService {
  static const _ch = MethodChannel('cctv/keepalive');

  static Future<void> start(String text) async {
    try {
      await _ch.invokeMethod('notifPermission');
      await _ch.invokeMethod('start', {'text': text});
    } catch (_) {}
  }

  static Future<void> stop() async {
    try {
      await _ch.invokeMethod('stop');
    } catch (_) {}
  }

  static Future<void> batterySettings() async {
    try {
      await _ch.invokeMethod('batterySettings');
    } catch (_) {}
  }
}
