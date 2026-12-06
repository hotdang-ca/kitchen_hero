import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:kitchen_hero_app/src/app/kitchen_hero_app.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';

/// In-memory transport fake at the Seam 2 API/WebSocket boundary.
class InMemoryKitchenHeroTransport implements KitchenHeroTransport {
  InMemoryKitchenHeroTransport.healthy({
    required ReadinessStatus readiness,
    LivenessStatus? liveness,
  })  : _readiness = readiness,
        _liveness = liveness ??
            LivenessStatus(
              status: 'ok',
              service: readiness.service,
              timestampUtc: readiness.timestampUtc,
            ),
        _readinessError = null;

  InMemoryKitchenHeroTransport.unavailable(ApiException exception)
      : _readiness = null,
        _liveness = LivenessStatus(
          status: 'ok',
          service: 'kitchen_hero_api',
          timestampUtc: DateTime.utc(2026, 12, 6, 12),
        ),
        _readinessError = exception;

  InMemoryKitchenHeroTransport.unreachable({
    String message = 'Connection refused',
  })  : _readiness = null,
        _liveness = null,
        _readinessError = ApiException(
          statusCode: 0,
          error: ApiError(
            code: 'network_error',
            message: message,
          ),
        );

  LivenessStatus? _liveness;
  ReadinessStatus? _readiness;
  ApiException? _readinessError;
  bool disposed = false;

  void setHealthy(ReadinessStatus readiness) {
    _readiness = readiness;
    _liveness = LivenessStatus(
      status: 'ok',
      service: readiness.service,
      timestampUtc: readiness.timestampUtc,
    );
    _readinessError = null;
  }

  void setUnavailable(ApiException exception) {
    _readiness = null;
    _readinessError = exception;
  }

  void setUnreachable({String message = 'Connection refused'}) {
    _readiness = null;
    _liveness = null;
    _readinessError = ApiException(
      statusCode: 0,
      error: ApiError(code: 'network_error', message: message),
    );
  }

  @override
  Future<LivenessStatus> checkLiveness() async {
    final liveness = _liveness;
    if (liveness != null) {
      return liveness;
    }
    throw _readinessError ??
        const ApiException(
          statusCode: 0,
          error: ApiError(
            code: 'network_error',
            message: 'Server unreachable',
          ),
        );
  }

  @override
  Future<ReadinessStatus> checkReadiness() async {
    if (_readinessError != null) {
      throw _readinessError!;
    }
    return _readiness!;
  }

  @override
  void dispose() {
    disposed = true;
  }
}

/// Seam 2 canonical Flutter widget/flow harness pumping the real app shell
/// wired to [InMemoryKitchenHeroTransport].
class AppTestHarness {
  AppTestHarness({
    required this.transport,
  });

  final InMemoryKitchenHeroTransport transport;

  Future<void> pumpApp(
    WidgetTester tester, {
    Size viewportSize = const Size(1280, 800),
  }) async {
    tester.view.physicalSize = viewportSize;
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(KitchenHeroApp(transport: transport));
  }
}
