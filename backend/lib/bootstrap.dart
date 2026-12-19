import 'dart:io';
import 'package:postgres/postgres.dart';
import 'store.dart';
import 'auth.dart';
import 'api.dart';

Future<CarbonApi>? _instance;
Future<CarbonApi> getApi() => _instance ??= _start();
Future<CarbonApi> _start() async {
  final env = Platform.environment;
  final url = env['DATABASE_URL'], secret = env['JWT_SECRET'];
  if (url == null || secret == null)
    throw StateError('DATABASE_URL and JWT_SECRET are required.');
  final store = Store(Pool.withUrl(url));
  final auth = Auth(store, secret);
  await store.init();
  if (env['BOOTSTRAP_EMAIL'] != null && env['BOOTSTRAP_PASSWORD'] != null) {
    await auth.bootstrap(env['BOOTSTRAP_EMAIL']!, env['BOOTSTRAP_PASSWORD']!,
        env['FACTORY_NAME'] ?? 'Industrial facility');
  }
  final ml = env['ML_URL'];
  final internal = env['ALLOW_INTERNAL_HTTP'] == 'true' &&
      ml != null &&
      ml == 'http://ml:8000';
  if (ml != null &&
      !internal &&
      !ml.startsWith('https://') &&
      !ml.startsWith('http://127.0.0.1:') &&
      !ml.startsWith('http://localhost:')) {
    throw StateError('Use HTTPS for remote ML service.');
  }
  return CarbonApi(store, auth, mlUrl: ml, mlSecret: env['ML_SECRET']);
}
