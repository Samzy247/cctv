import 'dart:async';
import 'package:flutter/material.dart';
import '../api.dart';
import 'alerts_screen.dart';
import 'camera_screen.dart';
import 'events_screen.dart';
import 'login_screen.dart';
import 'viewer_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<Map<String, dynamic>> _cameras = [];
  bool _loading = true;
  String? _error;
  Timer? _timer;
  late String _myName = 'Phone-${Api.deviceId!.substring(0, 4)}';

  @override
  void initState() {
    super.initState();
    _refresh(register: true);
    _startTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 6), (_) => _refresh(silent: true));
  }

  Future<void> _refresh({bool register = false, bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      if (register) await Api.registerDevice(_myName, 'viewer');
      final all = await Api.devices();
      _cameras = all.where((d) => d['role'] == 'camera' && d['device_id'] != Api.deviceId).toList();
      _error = null;
    } on ApiException catch (e) {
      if (e.status == 401) {
        await _logout();
        return;
      }
      if (!silent) _error = e.message;
    } catch (e) {
      if (!silent) _error = 'Network error: $e';
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _logout() async {
    _timer?.cancel();
    await Api.logout();
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
        context, MaterialPageRoute(builder: (_) => const LoginScreen()), (_) => false);
  }

  /// Opens a screen and pauses the background list refresh while it is open.
  Future<void> _open(Widget page) async {
    _timer?.cancel();
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (!mounted) return;
    _startTimer();
    _refresh(silent: true);
  }

  Future<Map<String, dynamic>?> _askCamera() {
    final c = TextEditingController(text: 'Camera-${Api.deviceId!.substring(0, 4)}');
    int q = 1;
    return showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Set up camera'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: c,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Camera name'),
              ),
              const SizedBox(height: 16),
              const Text('Video quality'),
              const SizedBox(height: 6),
              SegmentedButton<int>(
                segments: const <ButtonSegment<int>>[
                  ButtonSegment<int>(value: 0, label: Text('Low')),
                  ButtonSegment<int>(value: 1, label: Text('Medium')),
                  ButtonSegment<int>(value: 2, label: Text('High')),
                ],
                selected: {q},
                onSelectionChanged: (s) => setD(() => q = s.first),
              ),
              const SizedBox(height: 6),
              const Text('Low = 480p (saves data), Medium = 720p, High = 1080p',
                  style: TextStyle(fontSize: 12)),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, {'name': c.text.trim(), 'quality': q}),
              child: const Text('Start'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _startCamera() async {
    final cfg = await _askCamera();
    if (cfg == null || (cfg['name'] as String).isEmpty) return;
    final name = cfg['name'] as String;
    try {
      await Api.registerDevice(name, 'camera');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      return;
    }
    _myName = name;
    if (!mounted) return;
    await _open(CameraScreen(quality: cfg['quality'] as int));
    try {
      await Api.registerDevice(_myName, 'viewer');
    } catch (_) {}
    _refresh(silent: true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('My cameras'),
        actions: [
          IconButton(
            tooltip: 'Motion events',
            icon: const Icon(Icons.history),
            onPressed: () => _open(const EventsScreen()),
          ),
          IconButton(
            tooltip: 'Phone alerts',
            icon: const Icon(Icons.notifications_active_outlined),
            onPressed: () => _open(const AlertsScreen()),
          ),
          IconButton(
            tooltip: 'Log out',
            icon: const Icon(Icons.logout),
            onPressed: _logout,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _startCamera,
        icon: const Icon(Icons.videocam),
        label: const Text('Use this phone as camera'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
              : _cameras.isEmpty
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'No cameras yet.\nLog in on another phone with this account and tap "Use this phone as camera".',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: () => _refresh(silent: true),
                      child: ListView(
                        children: [
                          for (final c in _cameras)
                            ListTile(
                              leading: Icon(Icons.circle,
                                  size: 14, color: c['online'] == true ? Colors.green : Colors.grey),
                              title: Text(c['name'] as String),
                              subtitle: Text(c['online'] == true ? 'Online' : 'Offline'),
                              trailing: const Icon(Icons.play_arrow),
                              onTap: () => _open(ViewerScreen(
                                  cameraId: c['device_id'] as String, cameraName: c['name'] as String)),
                            ),
                        ],
                      ),
                    ),
    );
  }
}
