import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'config.dart';

class ApiException implements Exception {
  final String message;
  final int status;
  ApiException(this.message, this.status);
  @override
  String toString() => message;
}

class Api {
  static String? token;
  static String? deviceId;

  static Future<void> init() async {
    final p = await SharedPreferences.getInstance();
    token = p.getString('token');
    deviceId = p.getString('device_id');
    if (deviceId == null) {
      deviceId = const Uuid().v4();
      await p.setString('device_id', deviceId!);
    }
  }

  static Future<void> _saveToken(String t) async {
    final p = await SharedPreferences.getInstance();
    token = t;
    await p.setString('token', t);
  }

  static Map<String, String> get authHeaders => {'X-Token': token ?? ''};

  static String snapshotUrl(int id) => '$apiBase/snapshot_get?id=$id';

  static Future<Map<String, dynamic>> _call(String method, String path,
      {Map<String, dynamic>? body, Map<String, String>? query}) async {
    var uri = Uri.parse('$apiBase/$path');
    if (query != null) uri = uri.replace(queryParameters: query);
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (token != null) 'X-Token': token!,
    };
    final res = method == 'POST'
        ? await http
            .post(uri, headers: headers, body: jsonEncode(body ?? {}))
            .timeout(const Duration(seconds: 25))
        : await http.get(uri, headers: headers).timeout(const Duration(seconds: 25));
    Map<String, dynamic> data;
    try {
      data = jsonDecode(res.body) as Map<String, dynamic>;
    } catch (_) {
      throw ApiException('Bad response from server (${res.statusCode})', res.statusCode);
    }
    if (res.statusCode >= 400) {
      throw ApiException(data['error']?.toString() ?? 'Error ${res.statusCode}', res.statusCode);
    }
    return data;
  }

  static Future<void> register(String email, String password) async {
    final r = await _call('POST', 'register', body: {'email': email, 'password': password});
    await _saveToken(r['token'] as String);
  }

  static Future<void> login(String email, String password) async {
    final r = await _call('POST', 'login', body: {'email': email, 'password': password});
    await _saveToken(r['token'] as String);
  }

  static Future<void> logout() async {
    try {
      await _call('POST', 'logout');
    } catch (_) {}
    final p = await SharedPreferences.getInstance();
    token = null;
    await p.remove('token');
    // new identity so the next account can use this phone
    deviceId = const Uuid().v4();
    await p.setString('device_id', deviceId!);
  }

  static Future<void> registerDevice(String name, String role) async {
    await _call('POST', 'devices_register',
        body: {'device_id': deviceId, 'name': name, 'role': role});
  }

  static Future<List<Map<String, dynamic>>> devices() async {
    final r = await _call('GET', 'devices_list');
    return List<Map<String, dynamic>>.from(r['devices'] as List);
  }

  static Future<Map<String, dynamic>> iceConfig() => _call('GET', 'ice_config');

  static Future<void> sendSignal(String to, String type, Object? payload) async {
    await _call('POST', 'signal_send',
        body: {'from': deviceId, 'to': to, 'type': type, 'payload': payload});
  }

  static Future<List<Map<String, dynamic>>> poll() async {
    final r = await _call('GET', 'signal_poll', query: {'device_id': deviceId!});
    return List<Map<String, dynamic>>.from(r['signals'] as List);
  }

  // ---- Phase 2 ----
  static Future<void> createEvent(String type, Uint8List? jpeg) async {
    await _call('POST', 'event_create', body: {
      'device_id': deviceId,
      'type': type,
      if (jpeg != null) 'snapshot': base64Encode(jpeg),
    });
  }

  static Future<List<Map<String, dynamic>>> events() async {
    final r = await _call('GET', 'events_list');
    return List<Map<String, dynamic>>.from(r['events'] as List);
  }

  static Future<void> deleteEvent(int id) async {
    await _call('POST', 'event_delete', body: {'id': id});
  }

  static Future<Map<String, dynamic>> pushInfo() => _call('GET', 'push_info');
}
