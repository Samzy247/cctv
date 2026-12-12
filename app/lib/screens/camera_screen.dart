import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../api.dart';
import '../rtc.dart';

class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key});
  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> {
  final _local = RTCVideoRenderer();
  MediaStream? _stream;
  Map<String, dynamic>? _ice;
  final Map<String, RTCPeerConnection> _peers = {};
  bool _running = true;
  DateTime _lastActivity = DateTime.fromMillisecondsSinceEpoch(0);
  String _status = 'Starting...';

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      await _local.initialize();
      await WakelockPlus.enable();
      _stream = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': {'facingMode': 'environment', 'width': 1280, 'height': 720, 'frameRate': 15},
      });
      _local.srcObject = _stream;
      _ice = await Api.iceConfig();
      if (mounted) setState(() => _status = 'Online - waiting for viewers');
      _loop();
    } catch (e) {
      if (mounted) setState(() => _status = 'Error: $e');
    }
  }

  // Slow poll while idle (also acts as heartbeat), fast poll during a handshake.
  Future<void> _loop() async {
    while (_running) {
      try {
        final signals = await Api.poll();
        for (final s in signals) {
          await _handle(s);
        }
      } catch (_) {}
      final busy = DateTime.now().difference(_lastActivity).inSeconds < 20;
      await Future.delayed(Duration(milliseconds: busy ? 700 : 4000));
    }
  }

  Future<void> _handle(Map<String, dynamic> s) async {
    _lastActivity = DateTime.now();
    final from = s['from_device'] as String;
    final type = s['type'] as String;
    final payload = s['payload'];

    if (type == 'request') {
      await _closePeer(from);
      final pc = await Rtc.create(_ice!);
      _peers[from] = pc;
      for (final t in _stream!.getTracks()) {
        await pc.addTrack(t, _stream!);
      }
      pc.onConnectionState = (st) {
        if (st == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
            st == RTCPeerConnectionState.RTCPeerConnectionStateClosed) {
          _closePeer(from);
        }
        if (mounted) {
          setState(() => _status =
              _peers.isEmpty ? 'Online - waiting for viewers' : 'Streaming to ${_peers.length} viewer(s)');
        }
      };
      final offer = await pc.createOffer({'offerToReceiveAudio': false, 'offerToReceiveVideo': false});
      final desc = await Rtc.gathered(pc, offer);
      await Api.sendSignal(from, 'offer', desc);
    } else if (type == 'answer') {
      final pc = _peers[from];
      if (pc != null && payload is Map) {
        await pc.setRemoteDescription(
            RTCSessionDescription(payload['sdp'] as String, payload['type'] as String));
      }
    } else if (type == 'bye') {
      await _closePeer(from);
    }
  }

  Future<void> _closePeer(String id) async {
    final pc = _peers.remove(id);
    await pc?.close();
  }

  @override
  void dispose() {
    _running = false;
    for (final pc in _peers.values) {
      pc.close();
    }
    _peers.clear();
    for (final t in _stream?.getTracks() ?? <MediaStreamTrack>[]) {
      t.stop();
    }
    _stream?.dispose();
    _local.dispose();
    WakelockPlus.disable();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          RTCVideoView(_local, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover),
          SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: Container(
                margin: const EdgeInsets.all(12),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(20)),
                child: Text(_status, style: const TextStyle(color: Colors.white)),
              ),
            ),
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: Colors.red),
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.stop),
                  label: const Text('Stop camera'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
