import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import '../api.dart';
import '../rtc.dart';

class ViewerScreen extends StatefulWidget {
  final String cameraId;
  final String cameraName;
  const ViewerScreen({super.key, required this.cameraId, required this.cameraName});
  @override
  State<ViewerScreen> createState() => _ViewerScreenState();
}

class _ViewerScreenState extends State<ViewerScreen> {
  final _remote = RTCVideoRenderer();
  RTCPeerConnection? _pc;
  MediaStream? _mic;
  bool _running = true;
  int _gen = 0;
  bool _live = false;
  bool _talking = false;
  String _status = 'Requesting stream...';

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    _connect();
  }

  Future<void> _connect() async {
    _running = true;
    final gen = ++_gen;
    _live = false;
    _talking = false;
    try {
      await _pc?.close();
      _pc = null;
      if (_remote.textureId == null) await _remote.initialize();

      // microphone for two-way talk (kept muted until the Talk button is on)
      if (_mic == null) {
        try {
          _mic = await navigator.mediaDevices.getUserMedia({'audio': true, 'video': false});
          for (final t in _mic!.getAudioTracks()) {
            t.enabled = false;
          }
        } catch (_) {
          _mic = null; // viewing still works without talk
        }
      }
      try {
        await Helper.setSpeakerphoneOn(true);
      } catch (_) {}

      final ice = await Api.iceConfig();
      await Api.sendSignal(widget.cameraId, 'request', null);
      if (mounted) setState(() => _status = 'Waiting for camera (it checks in every few seconds)...');

      final started = DateTime.now();
      while (_running && gen == _gen && _pc == null) {
        final signals = await Api.poll();
        for (final s in signals) {
          if (s['type'] == 'offer' && s['from_device'] == widget.cameraId && _pc == null) {
            await _onOffer(ice, s['payload'] as Map);
          }
        }
        if (_pc == null && DateTime.now().difference(started).inSeconds > 40) {
          if (mounted) setState(() => _status = 'Camera not responding. Is it running and online?');
          return;
        }
        if (_pc == null) await Future.delayed(const Duration(milliseconds: 700));
      }
    } catch (e) {
      if (mounted) setState(() => _status = 'Error: $e');
    }
  }

  Future<void> _onOffer(Map<String, dynamic> ice, Map payload) async {
    if (mounted) setState(() => _status = 'Connecting...');
    final pc = await Rtc.create(ice);
    _pc = pc;
    pc.onTrack = (RTCTrackEvent e) {
      if (e.streams.isNotEmpty) {
        _remote.srcObject = e.streams[0];
        if (mounted) setState(() {});
      }
    };
    pc.onConnectionState = (st) {
      if (!mounted) return;
      if (st == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        setState(() {
          _live = true;
          _status = 'Live';
        });
      } else if (st == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        setState(() {
          _live = false;
          _status = 'Connection failed (a TURN server may be needed on this network)';
        });
      }
    };
    await pc.setRemoteDescription(
        RTCSessionDescription(payload['sdp'] as String, payload['type'] as String));

    // attach our (muted) mic so the camera can hear us when Talk is on
    final mic = _mic;
    if (mic != null) {
      for (final t in mic.getAudioTracks()) {
        await pc.addTrack(t, mic);
      }
    }

    final answer = await pc.createAnswer();
    final desc = await Rtc.gathered(pc, answer);
    await Api.sendSignal(widget.cameraId, 'answer', desc);
  }

  void _toggleTalk() {
    final mic = _mic;
    if (mic == null) return;
    _talking = !_talking;
    for (final t in mic.getAudioTracks()) {
      t.enabled = _talking;
    }
    setState(() {});
  }

  @override
  void dispose() {
    _running = false;
    Api.sendSignal(widget.cameraId, 'bye', null).catchError((_) {});
    _pc?.close();
    for (final t in _mic?.getTracks() ?? <MediaStreamTrack>[]) {
      t.stop();
    }
    _mic?.dispose();
    _remote.srcObject = null;
    _remote.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.cameraName)),
      backgroundColor: Colors.black,
      body: Column(
        children: [
          Expanded(
            child: _remote.textureId == null
                ? const SizedBox.shrink()
                : RTCVideoView(_remote, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain),
          ),
          Container(
            width: double.infinity,
            color: Colors.black87,
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Icon(Icons.circle, size: 12, color: _live ? Colors.green : Colors.orange),
                const SizedBox(width: 8),
                Expanded(child: Text(_status, style: const TextStyle(color: Colors.white))),
                if (_live)
                  FilledButton.tonalIcon(
                    onPressed: _mic == null ? null : _toggleTalk,
                    icon: Icon(_talking ? Icons.mic : Icons.mic_off),
                    label: Text(_talking ? 'Talking' : 'Talk'),
                  ),
                if (!_live)
                  TextButton(
                    onPressed: () => _connect(),
                    child: const Text('Retry'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
