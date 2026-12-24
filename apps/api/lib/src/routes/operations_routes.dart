import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/src/auth/auth_middleware.dart';
import 'package:kitchen_hero_api/src/http/api_responses.dart';
import 'package:kitchen_hero_api/src/server/api_dependencies.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

const Set<StaffRole> _operationsManagerRoles = <StaffRole>{
  StaffRole.admin,
  StaffRole.manager,
};

/// Handles `GET /api/v1/operations/dashboard` for individual `Manager` and
/// `Admin` sessions (rejecting **Station** tokens and other **Roles**).
Future<Response> handleOperationsDashboard(RequestContext context) async {
  final rejected = rejectUnlessMethod(context, HttpMethod.get);
  if (rejected != null) return rejected;

  return withIndividualRole(
    context,
    _operationsManagerRoles,
    (authenticatedContext, _) async {
      final dependencies = authenticatedContext.read<ApiDependencies>();
      final snapshot =
          await dependencies.operationsDashboardService.getDashboardSnapshot();
      return Response.json(body: snapshot.toJson());
    },
  );
}
