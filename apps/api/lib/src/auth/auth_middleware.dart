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
        return authErrorResponse(AuthException.unauthenticated());
      }

      try {
        final dependencies = context.read<ApiDependencies>();
        final principal =
            await dependencies.authService.authenticateBearerToken(token);
        return await handler(
          context.provide<RequestPrincipal>(() => principal),
        );
      } on AuthException catch (error) {
        return authErrorResponse(error);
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
        return authErrorResponse(AuthException.individualSessionRequired());
      }

      if (!principal.staffMember.hasAnyRole(allowedRoles)) {
        return authErrorResponse(AuthException.forbidden());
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
        return authErrorResponse(AuthException.stationSessionRequired());
      }
      return handler(context);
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

String? _extractBearerToken(String? authorizationHeader) {
  if (authorizationHeader == null) return null;
  final trimmed = authorizationHeader.trim();
  if (trimmed.length <= 7) return null;
  final prefix = trimmed.substring(0, 7).toLowerCase();
  if (prefix != 'bearer ') return null;
  final token = trimmed.substring(7).trim();
  return token.isEmpty ? null : token;
}
