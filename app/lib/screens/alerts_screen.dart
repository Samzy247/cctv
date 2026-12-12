import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../api.dart';

/// Explains how to receive motion notifications through the free ntfy app.
class AlertsScreen extends StatefulWidget {
  const AlertsScreen({super.key});
  @override
  State<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends State<AlertsScreen> {
  String? _topic;
  String _server = 'https://ntfy.sh';
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Api.pushInfo();
      _topic = r['topic'] as String?;
      _server = (r['server'] as String?) ?? _server;
    } on ApiException catch (e) {
      _error = e.message;
    } catch (e) {
      _error = 'Network error: $e';
    }
    if (mounted) setState(() {});
  }

  void _copy(String text) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Phone alerts')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Motion alerts arrive as normal phone notifications through the free "ntfy" app.',
          ),
          const SizedBox(height: 16),
          const Text('1. Install "ntfy" from the Play Store on the phone that should get alerts.'),
          const SizedBox(height: 8),
          const Text('2. In ntfy tap +, "Subscribe to topic", and paste the topic below. Keep the default server.'),
          const SizedBox(height: 8),
          const Text('3. Allow notifications when asked.'),
          const SizedBox(height: 20),
          if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (_topic == null && _error == null) const Center(child: CircularProgressIndicator()),
          if (_topic != null) ...[
            const Text('Your private topic'),
            const SizedBox(height: 6),
            SelectableText(_topic!, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Text('Server: $_server'),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => _copy(_topic!),
              icon: const Icon(Icons.copy),
              label: const Text('Copy topic'),
            ),
            const SizedBox(height: 16),
            const Text(
              'Keep this topic private: anyone who knows it can read your alert messages. '
              'Alerts only contain the camera name; photos stay in this app under "Motion events".',
            ),
          ],
        ],
      ),
    );
  }
}
