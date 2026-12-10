import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/auth/auth_middleware.dart';
import 'package:kitchen_hero_api/src/http/api_responses.dart';
import 'package:kitchen_hero_api/src/server/api_dependencies.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

Future<Response> handleAdminStaff(RequestContext context) async {
  return switch (context.request.method) {
    HttpMethod.get => _handleListStaff(context),
    HttpMethod.post => _handleCreateStaff(context),
    _ => apiErrorResponse(
        statusCode: HttpStatus.methodNotAllowed,
        code: ApiErrorCodes.methodNotAllowed,
        message: 'Method ${context.request.method.value} is not allowed.',
      ),
  };
}

Future<Response> _handleListStaff(RequestContext context) async {
  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin, StaffRole.manager},
    (authenticatedContext, _) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final staffMembers = await dependencies.staffService.listStaffMembers();
      return Response.json(
        body: StaffMemberListResponse(staffMembers: staffMembers).toJson(),
      );
    },
  );
}

Future<Response> _handleCreateStaff(RequestContext context) async {
  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, _) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final rawDisplayName = body.json!['displayName'];
      final rawEmail = body.json!['email'];
      final rawPassword = body.json!['password'];
      final rawPin = body.json!['pin'];
      final rawRoles = body.json!['roles'];

      if (rawDisplayName is! String ||
          rawEmail is! String? ||
          rawPassword is! String? ||
          rawPin is! String?) {
        return apiErrorResponse(
          statusCode: HttpStatus.badRequest,
          code: ApiErrorCodes.validationError,
          message: 'Field "displayName" must be a string, and optional fields '
              '"email", "password", and "pin" must be strings when provided.',
        );
      }

      final parsedRoles = _parseRolesList(rawRoles);
      if (parsedRoles.error != null) return parsedRoles.error!;

      final dependencies = authenticatedContext.read<ApiDependencies>();
      final created = await dependencies.staffService.createStaffMember(
        CreateStaffMemberRequest(
          displayName: rawDisplayName,
          email: rawEmail,
          password: rawPassword,
          pin: rawPin,
          roles: parsedRoles.roles!,
        ),
      );
      return Response.json(
        statusCode: HttpStatus.created,
        body: created.toJson(),
      );
    },
  );
}

Future<Response> handleAdminStaffById(
  RequestContext context,
  String staffMemberId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.patch);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, _) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final rawDisplayName = body.json!['displayName'];
      final rawEmail = body.json!['email'];
      final rawRoles = body.json!['roles'];

      if (rawDisplayName is! String || rawEmail is! String?) {
        return apiErrorResponse(
          statusCode: HttpStatus.badRequest,
          code: ApiErrorCodes.validationError,
          message: 'Field "displayName" must be a string, and optional field '
              '"email" must be a string when provided.',
        );
      }

      final parsedRoles = _parseRolesList(rawRoles);
      if (parsedRoles.error != null) return parsedRoles.error!;

      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated = await dependencies.staffService.updateStaffMember(
        staffMemberId: staffMemberId,
        request: UpdateStaffMemberRequest(
          displayName: rawDisplayName,
          email: rawEmail,
          roles: parsedRoles.roles!,
        ),
      );
      return Response.json(body: updated.toJson());
    },
  );
}

Future<Response> handleResetStaffPin(
  RequestContext context,
  String staffMemberId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, _) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final rawPin = body.json!['pin'];
      if (rawPin is! String) {
        return apiErrorResponse(
          statusCode: HttpStatus.badRequest,
          code: ApiErrorCodes.validationError,
          message: 'Field "pin" must be a string.',
        );
      }

      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated = await dependencies.staffService.resetPin(
        staffMemberId: staffMemberId,
        request: ResetStaffPinRequest(pin: rawPin),
      );
      return Response.json(body: updated.toJson());
    },
  );
}

Future<Response> handleResetStaffPassword(
  RequestContext context,
  String staffMemberId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, _) async {
      final body = await readJsonObjectBody(authenticatedContext);
      if (body.error != null) return body.error!;

      final rawPassword = body.json!['password'];
      if (rawPassword is! String) {
        return apiErrorResponse(
          statusCode: HttpStatus.badRequest,
          code: ApiErrorCodes.validationError,
          message: 'Field "password" must be a string.',
        );
      }

      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated = await dependencies.staffService.resetPassword(
        staffMemberId: staffMemberId,
        request: ResetStaffPasswordRequest(password: rawPassword),
      );
      return Response.json(body: updated.toJson());
    },
  );
}

Future<Response> handleDeactivateStaffMember(
  RequestContext context,
  String staffMemberId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, principal) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated = await dependencies.staffService.deactivateStaffMember(
        staffMemberId: staffMemberId,
        actingAdminId: principal.staffMember.id,
      );
      return Response.json(body: updated.toJson());
    },
  );
}

Future<Response> handleReactivateStaffMember(
  RequestContext context,
  String staffMemberId,
) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.post);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    const <StaffRole>{StaffRole.admin},
    (authenticatedContext, _) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final updated = await dependencies.staffService.reactivateStaffMember(
        staffMemberId: staffMemberId,
      );
      return Response.json(body: updated.toJson());
    },
  );
}

({List<StaffRole>? roles, Response? error}) _parseRolesList(Object? rawRoles) {
  if (rawRoles is! List) {
    return (
      roles: null,
      error: apiErrorResponse(
        statusCode: HttpStatus.badRequest,
        code: ApiErrorCodes.validationError,
        message: 'Field "roles" must be a non-empty array of Role names.',
      ),
    );
  }
  final parsed = <StaffRole>[];
  for (final item in rawRoles) {
    if (item is! String) {
      return (
        roles: null,
        error: apiErrorResponse(
          statusCode: HttpStatus.badRequest,
          code: ApiErrorCodes.validationError,
          message: 'Each entry in "roles" must be a valid Role string.',
        ),
      );
    }
    final role = StaffRole.tryFromWireValue(item);
    if (role == null) {
      return (
        roles: null,
        error: apiErrorResponse(
          statusCode: HttpStatus.badRequest,
          code: ApiErrorCodes.validationError,
          message: 'Unknown Role "$item".',
        ),
      );
    }
    parsed.add(role);
  }
  return (roles: parsed, error: null);
}
