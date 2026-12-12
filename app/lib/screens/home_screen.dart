import 'package:flutter/material.dart';
import '../api.dart';
import 'camera_screen.dart';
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
  late String _myName = 'Phone-${Api.deviceId!.substring(0, 4)}';

  @override
  void initState() {
    super.initState();
    _refresh(register: true);
  }

  Future<void> _refresh({bool register = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (register) await Api.registerDevice(_myName, 'viewer');
      final all = await Api.devices();
      _cameras = all.where((d) => d['role'] == 'camera' && d['device_id'] != Api.deviceId).toList();
    } on ApiException catch (e) {
      if (e.status == 401) {
        await _logout();
        return;
      }
      _error = e.message;
    } catch (e) {
      _error = 'Network error: $e';
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _logout() async {
    await Api.logout();
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
        context, MaterialPageRoute(builder: (_) => const LoginScreen()), (_) => false);
  }

  Future<String?> _askName() {
    final c = TextEditingController(text: 'Camera-${Api.deviceId!.substring(0, 4)}');
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Name this camera'),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Start')),
        ],
      ),
    );
  }

  Future<void> _startCamera() async {
    final name = await _askName();
    if (name == null || name.isEmpty) return;
    try {
      await Api.registerDevice(name, 'camera');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      return;
    }
    _myName = name;
    if (!mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const CameraScreen()));
    try {
      await Api.registerDevice(_myName, 'viewer');
    } catch (_) {}
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('My cameras'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: () => _refresh()),
          IconButton(icon: const Icon(Icons.logout), onPressed: _logout),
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
                      onRefresh: () => _refresh(),
                      child: ListView(
                        children: [
                          for (final c in _cameras)
                            ListTile(
                              leading: Icon(Icons.circle,
                                  size: 14, color: c['online'] == true ? Colors.green : Colors.grey),
                              title: Text(c['name'] as String),
                              subtitle: Text(c['online'] == true ? 'Online' : 'Offline'),
                              trailing: const Icon(Icons.play_arrow),
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => ViewerScreen(
                                      cameraId: c['device_id'] as String, cameraName: c['name'] as String),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
    );
  }
}
