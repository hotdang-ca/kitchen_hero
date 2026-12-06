import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/auth/auth_exceptions.dart';
import 'package:kitchen_hero_api/src/auth/auth_middleware.dart';
import 'package:kitchen_hero_api/src/http/api_responses.dart';
import 'package:kitchen_hero_api/src/server/api_dependencies.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

Future<Response> handleIndividualLogin(RequestContext context) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  final body = await _readJsonBody(context);
  if (body.error != null) return body.error!;

  final email = body.json!['email'];
  final password = body.json!['password'];
  final deviceLabel = body.json!['deviceLabel'];
  if (email is! String || password is! String || deviceLabel is! String?) {
    return apiErrorResponse(
      statusCode: HttpStatus.badRequest,
      code: ApiErrorCodes.validationError,
      message: 'Fields "email" and "password" must be strings.',
    );
  }

  try {
    final dependencies = context.read<ApiDependencies>();
    final session = await dependencies.authService.loginIndividual(
      IndividualLoginRequest(
        email: email,
        password: password,
        deviceLabel: deviceLabel,
      ),
    );
    return Response.json(body: session.toJson());
  } on AuthException catch (error) {
    return authErrorResponse(error);
  }
}

Future<Response> handleRefreshSession(RequestContext context) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  final body = await _readJsonBody(context);
  if (body.error != null) return body.error!;

  final refreshToken = body.json!['refreshToken'];
  final deviceLabel = body.json!['deviceLabel'];
  if (refreshToken is! String || deviceLabel is! String?) {
    return apiErrorResponse(
      statusCode: HttpStatus.badRequest,
      code: ApiErrorCodes.validationError,
      message: 'Field "refreshToken" must be a string.',
    );
  }

  try {
    final dependencies = context.read<ApiDependencies>();
    final session = await dependencies.authService.refreshSession(
      RefreshSessionRequest(
        refreshToken: refreshToken,
        deviceLabel: deviceLabel,
      ),
    );
    return Response.json(body: session.toJson());
  } on AuthException catch (error) {
    return authErrorResponse(error);
  }
}

Future<Response> handleLogout(RequestContext context) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  final body = await _readJsonBody(context);
  if (body.error != null) return body.error!;

  final refreshToken = body.json!['refreshToken'];
  if (refreshToken is! String) {
    return apiErrorResponse(
      statusCode: HttpStatus.badRequest,
      code: ApiErrorCodes.validationError,
      message: 'Field "refreshToken" must be a string.',
    );
  }

  try {
    final dependencies = context.read<ApiDependencies>();
    await dependencies.authService.logout(
      LogoutRequest(refreshToken: refreshToken),
    );
    return Response(statusCode: HttpStatus.noContent);
  } on AuthException catch (error) {
    return authErrorResponse(error);
  }
}

Future<Response> handleCurrentIdentity(RequestContext context) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.get);
  if (rejected != null) return rejected;

  return withAuthenticatedPrincipal(context, (_, principal) async {
    final staffMember = principal.actingStaffMember;
    if (staffMember == null) {
      return authErrorResponse(
        AuthException.forbidden(
          'No acting Staff Member is associated with this session.',
        ),
      );
    }

    final identity = AuthenticatedIdentity(
      sessionType: principal.sessionType,
      staffMember: staffMember,
    );
    return Response.json(body: identity.toJson());
  });
}

Future<Response> handleAdminBootstrapStatus(RequestContext context) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.get);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, _) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final settings = await dependencies.bistroSettingsStore.getSettings();
      final status = AdminBootstrapStatus(
        canonicalRoles: StaffRole.values,
        bistroName: settings.bistroName,
        bistroTimezone: settings.bistroTimezone,
      );
      return Response.json(body: status.toJson());
    },
  );
}

Future<({Map<String, Object?>? json, Response? error})> _readJsonBody(
  RequestContext context,
) async {
  final raw = await context.request.body();
  if (raw.trim().isEmpty) {
    return (
      json: null,
      error: apiErrorResponse(
        statusCode: HttpStatus.badRequest,
        code: ApiErrorCodes.badRequest,
        message: 'Request body must be a JSON object.',
      ),
    );
  }
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      return (
        json: null,
        error: apiErrorResponse(
          statusCode: HttpStatus.badRequest,
          code: ApiErrorCodes.badRequest,
          message: 'Request body must be a JSON object.',
        ),
      );
    }
    return (json: Map<String, Object?>.from(decoded), error: null);
  } on FormatException {
    return (
      json: null,
      error: apiErrorResponse(
        statusCode: HttpStatus.badRequest,
        code: ApiErrorCodes.badRequest,
        message: 'Request body contains invalid JSON.',
      ),
    );
  }
}
