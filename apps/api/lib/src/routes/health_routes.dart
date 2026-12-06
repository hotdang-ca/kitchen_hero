import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/http/api_responses.dart';
import 'package:kitchen_hero_api/src/server/api_dependencies.dart';

Response handleLiveness(RequestContext context) {
  final rejected = rejectUnlessMethod(context, HttpMethod.get);
  if (rejected != null) return rejected;

  final dependencies = context.read<ApiDependencies>();
  final status = dependencies.healthService.checkLiveness();
  return Response.json(body: status.toJson());
}

Future<Response> handleReadiness(RequestContext context) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.get);
  if (rejected != null) return rejected;

  final dependencies = context.read<ApiDependencies>();
  final outcome = await dependencies.healthService.checkReadiness();
  if (outcome.isReady) {
    return Response.json(body: outcome.status!.toJson());
  }
  return Response.json(
    statusCode: HttpStatus.serviceUnavailable,
    body: outcome.errorEnvelope!.toJson(),
  );
}
