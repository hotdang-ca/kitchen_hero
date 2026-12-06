import 'package:kitchen_hero_shared/src/contracts/auth_contracts.dart';
import 'package:kitchen_hero_shared/src/contracts/health_contracts.dart';

/// Shared typed client transport boundary for Kitchen Hero API and real-time
/// operations. Implemented by the live HTTP/WebSocket transport in production
/// and by an in-memory transport fake in Seam 2 Flutter widget/flow tests.
abstract interface class KitchenHeroTransport {
  Future<LivenessStatus> checkLiveness();

  Future<ReadinessStatus> checkReadiness();

  Future<AuthSession> loginIndividual(IndividualLoginRequest request);

  Future<AuthSession> refreshSession(RefreshSessionRequest request);

  Future<void> logout(LogoutRequest request);

  Future<AuthenticatedIdentity> fetchCurrentIdentity({
    required String accessToken,
  });

  void dispose();
}
