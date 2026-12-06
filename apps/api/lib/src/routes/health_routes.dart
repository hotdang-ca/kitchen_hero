import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/server/api_dependencies.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

Response apiErrorResponse({
  required int statusCode,
  required String code,
  required String message,
  Map<String, Object?>? details,
}) {
  final envelope = ApiErrorEnvelope(
    error: ApiError(
      code: code,
      message: message,
      details: details,
    ),
  );
  return Response.json(
    statusCode: statusCode,
    body: envelope.toJson(),
  );
}

Response handleLiveness(RequestContext context) {
  if (context.request.method != HttpMethod.get) {
    return apiErrorResponse(
      statusCode: HttpStatus.methodNotAllowed,
      code: 'method_not_allowed',
      message: 'Method ${context.request.method.value} is not allowed.',
    );
  }

  final dependencies = context.read<ApiDependencies>();
  final status = dependencies.healthService.checkLiveness();
  return Response.json(body: status.toJson());
}

Future<Response> handleReadiness(RequestContext context) async {
  if (context.request.method != HttpMethod.get) {
    return apiErrorResponse(
      statusCode: HttpStatus.methodNotAllowed,
      code: 'method_not_allowed',
      message: 'Method ${context.request.method.value} is not allowed.',
    );
  }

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
