import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Backend base URL. Override at build time with --dart-define=API_URL=...
const String apiUrl = String.fromEnvironment(
  'API_URL',
  defaultValue: 'https://dairy-backend-n6uh.onrender.com',
);

/// An error returned by the backend: { error: { code, message, details } }.
class ApiException implements Exception {
  ApiException(this.code, this.message, [this.details]);
  final String code;
  final String message;
  final Map<String, dynamic>? details;

  bool get isNetwork => code == 'network';

  @override
  String toString() => message;
}

/// Thin JSON client. Holds the login token and the signed-in user.
class Api {
  Api._();
  static final Api instance = Api._();

  String? token;
  Map<String, dynamic>? user;

  String get role => (user?['role'] as String?) ?? '';

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    token = prefs.getString('token');
    final u = prefs.getString('user');
    user = u == null ? null : jsonDecode(u) as Map<String, dynamic>;
  }

  Future<void> saveSession(String t, Map<String, dynamic> u) async {
    token = t;
    user = u;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('token', t);
    await prefs.setString('user', jsonEncode(u));
  }

  /// Small one-off device flags (onboarding seen, tips shown).
  Future<bool> flag(String key) async => (await SharedPreferences.getInstance()).getBool('flag_$key') ?? false;
  Future<void> setFlag(String key) async => (await SharedPreferences.getInstance()).setBool('flag_$key', true);

  Future<void> logout() async {
    token = null;
    user = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('token');
    await prefs.remove('user');
  }

  Future<dynamic> get(String path) => _send('GET', path);
  Future<dynamic> post(String path, [Object? body]) => _send('POST', path, body);
  Future<dynamic> put(String path, [Object? body]) => _send('PUT', path, body);
  Future<dynamic> patch(String path, [Object? body]) => _send('PATCH', path, body);
  Future<dynamic> delete(String path) => _send('DELETE', path);

  Future<dynamic> _send(String method, String path, [Object? body]) async {
    final req = http.Request(method, Uri.parse('$apiUrl$path'));
    req.headers['content-type'] = 'application/json';
    if (token != null) req.headers['authorization'] = 'Bearer $token';
    if (body != null) req.body = jsonEncode(body);

    http.Response res;
    try {
      // Free hosting can take ~50 s to wake up, so be patient.
      res = await http.Response.fromStream(
        await req.send().timeout(const Duration(seconds: 70)),
      );
    } catch (_) {
      throw ApiException('network', 'No connection. Check your network and try again.');
    }

    final data = res.body.isEmpty ? null : _tryJson(res.body);
    if (res.statusCode >= 200 && res.statusCode < 300) return data ?? res.body;
    if (data is Map && data['error'] is Map) {
      final e = data['error'] as Map;
      throw ApiException(
        '${e['code']}',
        '${e['message']}',
        e['details'] is Map ? Map<String, dynamic>.from(e['details'] as Map) : null,
      );
    }
    // Rider sync/mark return a result object with ok:false on 409.
    if (data is Map) return data;
    throw ApiException('http_${res.statusCode}', 'Server error (${res.statusCode})');
  }

  dynamic _tryJson(String s) {
    try {
      return jsonDecode(s);
    } catch (_) {
      return null;
    }
  }
}
