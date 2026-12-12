import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../api.dart';
import '../keepalive.dart';
import '../rtc.dart';

class CameraScreen extends StatefulWidget {
  /// 0 = 480p, 1 = 720p, 2 = 1080p
  final int quality;
  const CameraScreen({super.key, this.quality = 1});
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

  // controls
  bool _torch = false;
  bool _dim = false;
  int _orient = 0; // 0 auto, 1 landscape left, 2 landscape right, 3 portrait

  // motion detection
  bool _motionOn = true;
  int _sens = 1; // 0 low, 1 medium, 2 high
  bool _schedOn = false;
  int _fromMin = 22 * 60;
  int _toMin = 6 * 60;
  Timer? _motionTimer;
  List<int>? _prev;
  bool _analysing = false;
  DateTime _lastEvent = DateTime.fromMillisecondsSinceEpoch(0);
  int _eventsSent = 0;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _loadPrefs() async {
    final p = await SharedPreferences.getInstance();
    _motionOn = p.getBool('motion_on') ?? true;
    _sens = p.getInt('motion_sens') ?? 1;
    _schedOn = p.getBool('sched_on') ?? false;
    _fromMin = p.getInt('sched_from') ?? 22 * 60;
    _toMin = p.getInt('sched_to') ?? 6 * 60;
  }

  Future<void> _savePrefs() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('motion_on', _motionOn);
    await p.setInt('motion_sens', _sens);
    await p.setBool('sched_on', _schedOn);
    await p.setInt('sched_from', _fromMin);
    await p.setInt('sched_to', _toMin);
  }

  Future<void> _start() async {
    try {
      await _loadPrefs();
      await _local.initialize();
      await WakelockPlus.enable();
      await BackgroundService.start('Camera is running');

      final qi = widget.quality < 0 ? 0 : (widget.quality > 2 ? 2 : widget.quality);
      final w = [640, 1280, 1920][qi];
      final h = [480, 720, 1080][qi];
      _stream = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': {'facingMode': 'environment', 'width': w, 'height': h, 'frameRate': 15},
      });
      _local.srcObject = _stream;
      try {
        await Helper.setSpeakerphoneOn(true);
      } catch (_) {}
      _ice = await Api.iceConfig();
      if (mounted) setState(() => _status = 'Online - waiting for viewers');
      _motionTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) => _analyse());
      _loop();
    } catch (e) {
      if (mounted) setState(() => _status = 'Error: $e');
    }
  }

  // ---------------- signaling loop ----------------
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
      final offer = await pc.createOffer();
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

  // ---------------- motion detection ----------------
  bool _inSchedule() {
    if (!_schedOn) return true;
    final now = TimeOfDay.now();
    final m = now.hour * 60 + now.minute;
    if (_fromMin <= _toMin) return m >= _fromMin && m < _toMin;
    return m >= _fromMin || m < _toMin; // overnight window
  }

  Future<void> _analyse() async {
    if (_analysing || !_running || _stream == null) return;
    if (!_motionOn || !_inSchedule()) {
      _prev = null;
      return;
    }
    _analysing = true;
    try {
      final tracks = _stream!.getVideoTracks();
      if (tracks.isEmpty) return;
      final buf = await tracks.first.captureFrame();
      final png = buf.asUint8List();

      // downscale to ~80px wide while decoding: cheap to compare
      final codec = await ui.instantiateImageCodec(png, targetWidth: 80);
      final frame = await codec.getNextFrame();
      final im = frame.image;
      final w = im.width;
      final h = im.height;
      final bd = await im.toByteData(format: ui.ImageByteFormat.rawRgba);
      im.dispose();
      codec.dispose();
      if (bd == null) return;

      final px = bd.buffer.asUint8List();
      final gray = List<int>.filled(w * h, 0);
      for (var i = 0; i < gray.length; i++) {
        final o = i * 4;
        gray[i] = (px[o] * 299 + px[o + 1] * 587 + px[o + 2] * 114) ~/ 1000;
      }

      final prev = _prev;
      _prev = gray;
      if (prev == null || prev.length != gray.length) return;

      var changed = 0;
      for (var i = 0; i < gray.length; i++) {
        if ((gray[i] - prev[i]).abs() > 25) changed++;
      }
      const ratios = [0.08, 0.03, 0.012];
      final enoughTimePassed = DateTime.now().difference(_lastEvent).inSeconds >= 20;
      if (changed / gray.length >= ratios[_sens] && enoughTimePassed) {
        _lastEvent = DateTime.now();
        await _sendEvent(png);
      }
    } catch (_) {
      // ignore a bad frame, try again next tick
    } finally {
      _analysing = false;
    }
  }

  Future<Uint8List> _toJpeg(Uint8List png) async {
    final codec = await ui.instantiateImageCodec(png, targetWidth: 640);
    final frame = await codec.getNextFrame();
    final im = frame.image;
    final bd = await im.toByteData(format: ui.ImageByteFormat.rawRgba);
    final w = im.width;
    final h = im.height;
    im.dispose();
    codec.dispose();
    final out = img.Image.fromBytes(width: w, height: h, bytes: bd!.buffer, numChannels: 4);
    return Uint8List.fromList(img.encodeJpg(out, quality: 70));
  }

  Future<void> _sendEvent(Uint8List png) async {
    try {
      final jpg = await _toJpeg(png);
      await Api.createEvent('motion', jpg);
      _eventsSent++;
      if (mounted) setState(() => _status = 'Motion detected - alert sent ($_eventsSent)');
    } catch (_) {}
  }

  // ---------------- controls ----------------
  void _toast(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m), duration: const Duration(seconds: 2)));
  }

  Future<void> _switchCamera() async {
    final tracks = _stream?.getVideoTracks() ?? [];
    if (tracks.isEmpty) return;
    try {
      await Helper.switchCamera(tracks.first);
      _torch = false;
      _prev = null;
      if (mounted) setState(() {});
    } catch (_) {
      _toast('Could not switch camera');
    }
  }

  Future<void> _toggleTorch() async {
    final tracks = _stream?.getVideoTracks() ?? [];
    if (tracks.isEmpty) return;
    try {
      await tracks.first.setTorch(!_torch);
      if (mounted) setState(() => _torch = !_torch);
    } catch (_) {
      _toast('Flashlight not available on this camera');
    }
  }

  Future<void> _cycleOrientation() async {
    _orient = (_orient + 1) % 4;
    final modes = <List<DeviceOrientation>>[
      DeviceOrientation.values,
      [DeviceOrientation.landscapeLeft],
      [DeviceOrientation.landscapeRight],
      [DeviceOrientation.portraitUp],
    ];
    final names = ['Auto rotate', 'Landscape (left)', 'Landscape (right)', 'Portrait'];
    await SystemChrome.setPreferredOrientations(modes[_orient]);
    _toast('Orientation: ${names[_orient]}');
  }

  void _openSettings() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          String fmt(int m) => TimeOfDay(hour: m ~/ 60, minute: m % 60).format(ctx);

          Future<void> pick(bool from) async {
            final cur = from ? _fromMin : _toMin;
            final t = await showTimePicker(
                context: ctx, initialTime: TimeOfDay(hour: cur ~/ 60, minute: cur % 60));
            if (t == null) return;
            setSheet(() {
              if (from) {
                _fromMin = t.hour * 60 + t.minute;
              } else {
                _toMin = t.hour * 60 + t.minute;
              }
            });
            _savePrefs();
          }

          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    title: const Text('Motion alerts'),
                    subtitle: const Text('Saves a snapshot and sends a notification'),
                    value: _motionOn,
                    onChanged: (v) {
                      setSheet(() => _motionOn = v);
                      _prev = null;
                      _savePrefs();
                    },
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: Text('Sensitivity'),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: SegmentedButton<int>(
                      segments: const <ButtonSegment<int>>[
                        ButtonSegment<int>(value: 0, label: Text('Low')),
                        ButtonSegment<int>(value: 1, label: Text('Medium')),
                        ButtonSegment<int>(value: 2, label: Text('High')),
                      ],
                      selected: {_sens},
                      onSelectionChanged: (s) {
                        setSheet(() => _sens = s.first);
                        _savePrefs();
                      },
                    ),
                  ),
                  SwitchListTile(
                    title: const Text('Only between certain hours'),
                    value: _schedOn,
                    onChanged: (v) {
                      setSheet(() => _schedOn = v);
                      _prev = null;
                      _savePrefs();
                    },
                  ),
                  if (_schedOn)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          OutlinedButton(onPressed: () => pick(true), child: Text('From ${fmt(_fromMin)}')),
                          const SizedBox(width: 12),
                          OutlinedButton(onPressed: () => pick(false), child: Text('To ${fmt(_toMin)}')),
                        ],
                      ),
                    ),
                  ListTile(
                    leading: const Icon(Icons.battery_saver),
                    title: const Text('Allow background running'),
                    subtitle: const Text('Opens battery settings. Set this app to unrestricted / not optimised.'),
                    onTap: BackgroundService.batterySettings,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _running = false;
    _motionTimer?.cancel();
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
    BackgroundService.stop();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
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
                padding: const EdgeInsets.all(12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      decoration:
                          BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(30)),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Switch camera',
                            color: Colors.white,
                            icon: const Icon(Icons.cameraswitch),
                            onPressed: _switchCamera,
                          ),
                          IconButton(
                            tooltip: 'Flashlight',
                            color: Colors.white,
                            icon: Icon(_torch ? Icons.flashlight_on : Icons.flashlight_off),
                            onPressed: _toggleTorch,
                          ),
                          IconButton(
                            tooltip: 'Orientation',
                            color: Colors.white,
                            icon: const Icon(Icons.screen_rotation),
                            onPressed: _cycleOrientation,
                          ),
                          IconButton(
                            tooltip: 'Motion & schedule',
                            color: _motionOn ? Colors.lightGreenAccent : Colors.white,
                            icon: const Icon(Icons.sensors),
                            onPressed: _openSettings,
                          ),
                          IconButton(
                            tooltip: 'Dim screen',
                            color: Colors.white,
                            icon: const Icon(Icons.brightness_low),
                            onPressed: () => setState(() => _dim = true),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: Colors.red),
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.stop),
                      label: const Text('Stop camera'),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_dim)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _dim = false),
                child: Container(
                  color: Colors.black,
                  alignment: Alignment.center,
                  child: const Text('Camera is running. Tap to wake.',
                      style: TextStyle(color: Colors.white24)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
