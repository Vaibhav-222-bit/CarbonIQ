import 'dart:typed_data';
import 'package:dart_frog/dart_frog.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:carbon_lens_backend/bootstrap.dart';

Future<Response> onRequest(RequestContext context) async {
  final request = context.request;
  final incoming = shelf.Request(request.method.value, request.uri,
      headers: request.headers, body: request.bytes());
  final response = await (await getApi()).handle(incoming);
  final bytes = BytesBuilder();
  await for (final chunk in response.read()) {
    bytes.add(chunk);
  }
  return Response.bytes(
      statusCode: response.statusCode,
      headers: response.headers,
      body: bytes.takeBytes());
}
