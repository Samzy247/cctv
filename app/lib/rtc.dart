import 'dart:async';
import 'package:flutter_webrtc/flutter_webrtc.dart';

class Rtc {
  static Future<RTCPeerConnection> create(Map<String, dynamic> ice) {
    return createPeerConnection({
      'iceServers': ice['iceServers'],
      'sdpSemantics': 'unified-plan',
    });
  }

  /// Sets the local description, waits for ICE gathering to finish (so all
  /// candidates are inside the SDP), and returns it. This avoids sending
  /// many separate candidate messages over HTTP polling.
  static Future<Map<String, dynamic>> gathered(
      RTCPeerConnection pc, RTCSessionDescription desc) async {
    final done = Completer<void>();
    pc.onIceGatheringState = (s) {
      if (s == RTCIceGatheringState.RTCIceGatheringStateComplete && !done.isCompleted) {
        done.complete();
      }
    };
    await pc.setLocalDescription(desc);
    await done.future.timeout(const Duration(seconds: 5), onTimeout: () {});
    final d = await pc.getLocalDescription();
    return {'sdp': d!.sdp, 'type': d.type};
  }
}
