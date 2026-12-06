import 'package:flutter_test/flutter_test.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

import 'helpers/app_test_harness.dart';

void main() {
  group('Flutter app shell health status (Seam 2: in-memory transport fake)',
      () {
    testWidgets('displays healthy server readiness with bistro settings',
        (tester) async {
      final harness = AppTestHarness(
        transport: InMemoryKitchenHeroTransport.healthy(
          readiness: ReadinessStatus(
            status: 'ok',
            service: 'kitchen_hero_api',
            bistroName: "Shelly's Indigenous Bistro",
            bistroTimezone: 'America/Winnipeg',
            timestampUtc: DateTime.utc(2026, 12, 6, 16, 30),
            postgres: const DependencyHealth(healthy: true),
            objectStorage: const DependencyHealth(healthy: true),
          ),
        ),
      );

      await harness.pumpApp(tester);
      await tester.pumpAndSettle();

      expect(find.text('Server Healthy'), findsOneWidget);
      expect(find.text("Shelly's Indigenous Bistro"), findsOneWidget);
      expect(find.text('America/Winnipeg'), findsOneWidget);
      expect(find.text('PostgreSQL: Up'), findsOneWidget);
      expect(find.text('Object Storage: Up'), findsOneWidget);
    });

    testWidgets(
      'displays unreachable state on transport error and recovers on retry',
      (tester) async {
        final transport = InMemoryKitchenHeroTransport.unreachable();
        final harness = AppTestHarness(transport: transport);

        await harness.pumpApp(tester);
        await tester.pumpAndSettle();

        expect(find.text('Server Unreachable'), findsOneWidget);
        expect(find.textContaining('Connection refused'), findsOneWidget);

        // Server recovers; Staff Member taps Retry.
        transport.setHealthy(
          ReadinessStatus(
            status: 'ok',
            service: 'kitchen_hero_api',
            bistroName: "Shelly's Indigenous Bistro",
            bistroTimezone: 'America/Winnipeg',
            timestampUtc: DateTime.utc(2026, 12, 6, 16, 35),
            postgres: const DependencyHealth(healthy: true),
            objectStorage: const DependencyHealth(healthy: true),
          ),
        );

        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();

        expect(find.text('Server Healthy'), findsOneWidget);
        expect(find.text("Shelly's Indigenous Bistro"), findsOneWidget);
      },
    );

    testWidgets(
      'displays unreachable state with structured 503 dependency error message',
      (tester) async {
        final transport = InMemoryKitchenHeroTransport.unavailable(
          const ApiException(
            statusCode: 503,
            error: ApiError(
              code: 'service_unavailable',
              message: 'One or more required dependencies are unavailable.',
            ),
          ),
        );
        final harness = AppTestHarness(transport: transport);

        await harness.pumpApp(tester);
        await tester.pumpAndSettle();

        expect(find.text('Server Unreachable'), findsOneWidget);
        expect(
          find.textContaining(
            'One or more required dependencies are unavailable.',
          ),
          findsOneWidget,
        );
      },
    );
  });
}
