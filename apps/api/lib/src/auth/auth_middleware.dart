import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/auth/auth_exceptions.dart';
import 'package:kitchen_hero_api/src/auth/request_principal.dart';
import 'package:kitchen_hero_api/src/http/api_responses.dart';
import 'package:kitchen_hero_api/src/server/api_dependencies.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

/// Dart Frog middleware that extracts the Bearer token from the Authorization
/// header, verifies it through `AuthService`, and attaches [RequestPrincipal]
/// to the [RequestContext].
Middleware authenticateBearerMiddleware() {
  return (Handler handler) {
    return (RequestContext context) async {
      final token = _extractBearerToken(
        context.request.headers['authorization'],
      );
      if (token == null) {
        return apiHttpExceptionResponse(AuthException.unauthenticated());
      }

      try {
        final dependencies = context.read<ApiDependencies>();
        final principal =
            await dependencies.authService.authenticateBearerToken(token);
        return await handler(
          context.provide<RequestPrincipal>(() => principal),
        );
      } on AuthException catch (error) {
        return apiHttpExceptionResponse(error);
      }
    };
  };
}

/// Dart Frog middleware that strictly requires an [IndividualPrincipal]
/// holding at least one of [allowedRoles]. [StationPrincipal] requests are
/// always rejected with `403 individual_session_required`.
Middleware requireIndividualRoleMiddleware(Set<StaffRole> allowedRoles) {
  return (Handler handler) {
    return (RequestContext context) async {
      final principal = context.read<RequestPrincipal>();
      if (principal is! IndividualPrincipal) {
        return apiHttpExceptionResponse(
          AuthException.individualSessionRequired(),
        );
      }

      if (!principal.staffMember.hasAnyRole(allowedRoles)) {
        return apiHttpExceptionResponse(AuthException.forbidden());
      }

      return handler(context);
    };
  };
}

/// Dart Frog middleware that strictly requires a paired [StationPrincipal].
/// Individual sessions are rejected with `403 station_session_required`.
Middleware requireStationMiddleware() {
  return (Handler handler) {
    return (RequestContext context) async {
      final principal = context.read<RequestPrincipal>();
      if (principal is! StationPrincipal) {
        return apiHttpExceptionResponse(AuthException.stationSessionRequired());
      }
      return handler(context);
    };
  };
}

/// Dart Frog middleware that enforces an attributable acting Staff Member:
/// accepts either an [IndividualPrincipal] or a [StationPrincipal] paired with
/// a matching, verified `X-Acting-Staff-Token` header. Attaches
/// [ActingStaffAttribution] (exposing both `stationId` and
/// `actingStaffMemberId`) and updates [RequestPrincipal] for downstream
/// handlers, rejecting unattributed Station mutations.
Middleware requireActingStaff() {
  return (Handler handler) {
    return (RequestContext context) async {
      final principal = context.read<RequestPrincipal>();
      if (principal is IndividualPrincipal) {
        final attribution = ActingStaffAttribution(
          sessionType: AuthSessionType.individual,
          actingStaffMember: principal.staffMember,
        );
        return handler(
          context.provide<ActingStaffAttribution>(() => attribution),
        );
      }

      if (principal is StationPrincipal) {
        final actingToken =
            context.request.headers[actingStaffTokenHeader]?.trim();
        if (actingToken == null || actingToken.isEmpty) {
          return apiHttpExceptionResponse(AuthException.actingStaffRequired());
        }

        try {
          final dependencies = context.read<ApiDependencies>();
          final actingStaff =
              await dependencies.authService.verifyStationActingToken(
            stationId: principal.stationId,
            actingToken: actingToken,
          );
          final attributedPrincipal = StationPrincipal(
            stationId: principal.stationId,
            station: principal.station,
            actingStaffMember: actingStaff,
          );
          final attribution = ActingStaffAttribution(
            sessionType: AuthSessionType.station,
            stationId: principal.stationId,
            actingStaffMember: actingStaff,
          );
          return await handler(
            context
                .provide<RequestPrincipal>(() => attributedPrincipal)
                .provide<ActingStaffAttribution>(() => attribution),
          );
        } on AuthException catch (error) {
          return apiHttpExceptionResponse(error);
        }
      }

      return apiHttpExceptionResponse(AuthException.unauthenticated());
    };
  };
}

/// Authenticates the Bearer token and invokes [next] with the attached
/// [RequestPrincipal].
Future<Response> withAuthenticatedPrincipal(
  RequestContext context,
  Future<Response> Function(
    RequestContext authenticatedContext,
    RequestPrincipal principal,
  ) next,
) async {
  final handler = authenticateBearerMiddleware()(
    (authenticatedContext) => next(
      authenticatedContext,
      authenticatedContext.read<RequestPrincipal>(),
    ),
  );
  return await handler(context);
}

/// Authenticates the Bearer token and enforces an [IndividualPrincipal] with
/// at least one of [allowedRoles].
Future<Response> withIndividualRole(
  RequestContext context,
  Set<StaffRole> allowedRoles,
  Future<Response> Function(
    RequestContext authenticatedContext,
    IndividualPrincipal principal,
  ) next,
) async {
  final handler = authenticateBearerMiddleware()(
    requireIndividualRoleMiddleware(allowedRoles)(
      (authenticatedContext) => next(
        authenticatedContext,
        authenticatedContext.read<RequestPrincipal>() as IndividualPrincipal,
      ),
    ),
  );
  return await handler(context);
}

/// Authenticates the Bearer token and enforces a paired [StationPrincipal].
Future<Response> withStationPrincipal(
  RequestContext context,
  Future<Response> Function(
    RequestContext authenticatedContext,
    StationPrincipal principal,
  ) next,
) async {
  final handler = authenticateBearerMiddleware()(
    requireStationMiddleware()(
      (authenticatedContext) => next(
        authenticatedContext,
        authenticatedContext.read<RequestPrincipal>() as StationPrincipal,
      ),
    ),
  );
  return await handler(context);
}

/// Authenticates the Bearer token and enforces an attributable acting Staff
/// Member (either an individual session or a paired Station + verified acting
/// PIN token), passing [ActingStaffAttribution] to [next].
Future<Response> withActingStaff(
  RequestContext context,
  Future<Response> Function(
    RequestContext authenticatedContext,
    ActingStaffAttribution attribution,
  ) next,
) async {
  final handler = authenticateBearerMiddleware()(
    requireActingStaff()(
      (authenticatedContext) => next(
        authenticatedContext,
        authenticatedContext.read<ActingStaffAttribution>(),
      ),
    ),
  );
  return await handler(context);
}

String? _extractBearerToken(String? authorizationHeader) {
  if (authorizationHeader == null) return null;
  final trimmed = authorizationHeader.trim();
  if (trimmed.length <= 7) return null;
  final prefix = trimmed.substring(0, 7).toLowerCase();
  if (prefix != 'bearer ') return null;
  final token = trimmed.substring(7).trim();
  return token.isEmpty ? null : token;
}
