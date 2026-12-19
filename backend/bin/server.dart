import 'dart:io';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:carbon_lens_backend/bootstrap.dart';

Future<void> main() async {
  final api = await getApi();
  final server = await shelf_io.serve(api.handle,
      InternetAddress(Platform.environment['HOST'] ?? '0.0.0.0'),
      int.parse(Platform.environment['PORT'] ?? '8080'));
  print('CarbonIQ API listening on port ${server.port}');
}
