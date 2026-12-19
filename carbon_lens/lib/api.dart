import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;

typedef J = Map<String, dynamic>;

class CarbonClient {
  static const base = String.fromEnvironment('CARBON_API',
      defaultValue: 'http://localhost:8080');
  String? token;
  void Function()? onSessionExpired;
  Future<http.Response> request(String path,
      {String method = 'GET', Object? data}) async {
    final req = http.Request(method, Uri.parse('$base/$path'));
    req.headers['content-type'] = 'application/json';
    final requestToken = token;
    if (requestToken != null && path != 'auth/login') {
      req.headers['authorization'] = 'Bearer $requestToken';
    }
    if (data != null) req.body = jsonEncode(data);
    final response = await http.Response.fromStream(
        await req.send().timeout(const Duration(seconds: 60)));
    if (response.statusCode >= 400) {
      if (response.statusCode == 401 && path != 'auth/login' &&
          requestToken != null && token == requestToken) {
        token = null;
        onSessionExpired?.call();
      }
      String message = response.body;
      try {
        message = (jsonDecode(message)['error'] ?? message).toString();
      } catch (_) {}
      throw Exception(message);
    }
    return response;
  }

  Future<dynamic> call(String path,
      {String method = 'GET', Object? data}) async {
    final r = await request(path, method: method, data: data);
    return jsonDecode(r.body);
  }

  Future<Uint8List> download(String path) async =>
      (await request(path)).bodyBytes;
}
