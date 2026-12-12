import 'package:flutter/material.dart';
import '../api.dart';

class EventsScreen extends StatefulWidget {
  const EventsScreen({super.key});
  @override
  State<EventsScreen> createState() => _EventsScreenState();
}

class _EventsScreenState extends State<EventsScreen> {
  List<Map<String, dynamic>> _events = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      _events = await Api.events();
    } on ApiException catch (e) {
      _error = e.message;
    } catch (e) {
      _error = 'Network error: $e';
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _delete(int id) async {
    try {
      await Api.deleteEvent(id);
      _events.removeWhere((e) => e['id'] == id);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Widget _snapshot(int id, {double? height, BoxFit fit = BoxFit.cover}) {
    return Image.network(
      Api.snapshotUrl(id),
      headers: Api.authHeaders,
      height: height,
      width: double.infinity,
      fit: fit,
      errorBuilder: (_, __, ___) => SizedBox(
        height: height ?? 200,
        child: const Center(child: Text('Snapshot unavailable')),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Motion events'),
        actions: [IconButton(icon: const Icon(Icons.refresh), onPressed: _load)],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
              : _events.isEmpty
                  ? const Center(child: Text('No events yet.'))
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.builder(
                        itemCount: _events.length,
                        itemBuilder: (ctx, i) {
                          final e = _events[i];
                          final id = e['id'] as int;
                          return Card(
                            margin: const EdgeInsets.all(8),
                            clipBehavior: Clip.antiAlias,
                            child: Column(
                              children: [
                                if (e['has_snapshot'] == true)
                                  GestureDetector(
                                    onTap: () => Navigator.push(
                                      context,
                                      MaterialPageRoute(builder: (_) => _FullImage(id: id)),
                                    ),
                                    child: _snapshot(id, height: 200),
                                  ),
                                ListTile(
                                  title: Text('${e['type']} - ${e['device_name'] ?? 'Camera'}'),
                                  subtitle: Text('${e['created_at']} (server time)'),
                                  trailing: IconButton(
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () => _delete(id),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
    );
  }
}

class _FullImage extends StatelessWidget {
  final int id;
  const _FullImage({required this.id});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(),
      body: Center(
        child: InteractiveViewer(
          child: Image.network(
            Api.snapshotUrl(id),
            headers: Api.authHeaders,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) =>
                const Text('Snapshot unavailable', style: TextStyle(color: Colors.white)),
          ),
        ),
      ),
    );
  }
}
