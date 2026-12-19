import 'dart:convert';
import 'dart:isolate';
import 'package:crypto/crypto.dart';
import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'engine.dart';
import 'store.dart';
import 'package:postgres/postgres.dart';

String hashPassword(String password, [String? salt]) {
  salt ??= newId();
  final key = utf8.encode(password);
  final mac = Hmac(sha256, key);
  var block = mac.convert([...utf8.encode(salt), 0, 0, 0, 1]).bytes;
  final out = List<int>.from(block);
  for (var i = 1; i < 210000; i++) {
    block = mac.convert(block).bytes;
    for (var j = 0; j < out.length; j++) {
      out[j] ^= block[j];
    }
  }
  return 'pbkdf2-sha256:210000:$salt:${base64Encode(out)}';
}

bool checkPassword(String password, String hash) {
  final parts = hash.split(':');
  if (parts.length != 4 || parts[0] != 'pbkdf2-sha256' || parts[1] != '210000')
    return false;
  final a = utf8.encode(hashPassword(password, parts[2])),
      b = utf8.encode(hash);
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

Future<String> hashPasswordAsync(String password) =>
    Isolate.run(() => hashPassword(password));
Future<bool> checkPasswordAsync(String password,String hash) =>
    Isolate.run(() => checkPassword(password,hash));

class InvalidLogin implements Exception {}
class LoginLimited implements Exception {}

class Auth {
  final Store store;
  final String secret;
  Auth(this.store, this.secret) {
    if (secret.length < 32)
      throw StateError('JWT_SECRET must contain at least 32 characters.');
  }
  Future<Json?> authenticate(String? header) async {
    if (header == null || !header.startsWith('Bearer ')) return null;
    String id;
    String session;
    try {
      final jwt = JWT.verify(header.substring(7), SecretKey(secret),
          issuer: 'carboniq');
      final payload = jwt.payload as Map;
      id = payload['sub'] as String;
      session = payload['sid'] as String;
    } catch (_) {
      return null;
    }
    final rows = await store.rows(
        'SELECT u.id,u.factory_id,u.email,u.role,u.department,f.name AS factory_name,f.industry FROM users u JOIN factories f ON f.id=u.factory_id JOIN auth_sessions s ON s.user_id=u.id WHERE u.id=@id AND s.id=@sid AND s.expires_at>now() AND u.active=true',
        {'id': id, 'sid': session});
    return rows.isEmpty ? null : rows.first;
  }

  Future<Json> login(Json body) async {
    final email = requiredText(body['email'], 'email').toLowerCase();
    final password = body['password']?.toString() ?? '';
    if (email.length > 254 || password.length > 1024 || password.isEmpty) throw InvalidLogin();
    final key = digest(utf8.encode(email));
    final attempt = await store.rows('''INSERT INTO auth_attempts(key,attempts,window_end)
      VALUES (@key,1,now()+interval '15 minutes') ON CONFLICT(key) DO UPDATE SET
      attempts=CASE WHEN auth_attempts.window_end<=now() THEN 1 ELSE auth_attempts.attempts+1 END,
      window_end=CASE WHEN auth_attempts.window_end<=now() THEN now()+interval '15 minutes' ELSE auth_attempts.window_end END
      RETURNING attempts''', {'key': key});
    if ((attempt.first['attempts'] as int) > 10) throw LoginLimited();
    final rows = await store.rows(
        'SELECT * FROM users WHERE email=@email AND active=true',
        {'email': email});
    final hash = rows.isEmpty
        ? 'pbkdf2-sha256:210000:00000000000000000000000000000000:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA='
        : rows.first['password_hash'] as String;
    final valid = await checkPasswordAsync(password, hash);
    if (rows.isEmpty || !valid) throw InvalidLogin();
    final u = rows.first;
    final sid = newId();
    await store.query("INSERT INTO auth_sessions(id,user_id,expires_at) VALUES (@sid,@uid,now()+interval '2 hours')", {'sid': sid, 'uid': u['id']});
    await store.query('DELETE FROM auth_attempts WHERE key=@key', {'key': key});
    final token = JWT({'sub': u['id'], 'sid': sid}, issuer: 'carboniq')
        .sign(SecretKey(secret), expiresIn: const Duration(hours: 2));
    return {
      'token': token,
      'user': {
        for (final k in ['id', 'factory_id', 'email', 'role', 'department'])
          k: u[k]
      }
    };
  }

  Future<void> logout(String header) async {
    final jwt = JWT.verify(header.substring(7), SecretKey(secret), issuer: 'carboniq');
    await store.query('DELETE FROM auth_sessions WHERE id=@sid', {'sid': (jwt.payload as Map)['sid']});
  }

  Future<void> bootstrap(String email, String password, String factory) async {
    if (password.length < 12)
      throw StateError('BOOTSTRAP_PASSWORD must have at least 12 characters.');
    if ((await store.rows(
            'SELECT id FROM users WHERE email=@e', {'e': email.toLowerCase()}))
        .isNotEmpty) return;
    final f = newId();
    await store.pool.runTx((tx) async {
      await tx.execute(
          Sql.named(
              'INSERT INTO factories(id,name,industry) VALUES (@id,@n,@i)'),
          parameters: {'id': f, 'n': factory, 'i': 'Unspecified'});
      await tx.execute(
          Sql.named(
              'INSERT INTO users(id,factory_id,email,password_hash,role) VALUES (@id,@f,@e,@p,\'admin\')'),
          parameters: {
            'id': newId(),
            'f': f,
            'e': email.toLowerCase(),
            'p': hashPassword(password)
          });
    });
  }
}
