import 'dart:io';

import 'package:test/test.dart';

import 'helpers/api_test_harness.dart';

Directory _resolveRoutesDirectory() {
  for (final candidate in <Directory>[
    Directory('routes'),
    Directory('apps/api/routes'),
  ]) {
    if (candidate.existsSync()) {
      return candidate;
    }
  }
  return Directory('routes');
}

File _resolveHttpTransportFile() {
  for (final candidate in <File>[
    File('apps/app/lib/src/transport/http_kitchen_hero_transport.dart'),
    File('../app/lib/src/transport/http_kitchen_hero_transport.dart'),
  ]) {
    if (candidate.existsSync()) {
      return candidate;
    }
  }
  return File('apps/app/lib/src/transport/http_kitchen_hero_transport.dart');
}

void main() {
  test('ApiTestHarness mounts every Dart Frog route file under routes/', () {
    final routesDir = _resolveRoutesDirectory();
    expect(routesDir.existsSync(), isTrue);

    final discoveredRouteFiles = routesDir
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .map((file) {
      final decodedFilePath = Uri.decodeComponent(file.uri.path);
      final decodedRoutesPath = Uri.decodeComponent(routesDir.uri.path);
      final normalized = decodedFilePath.replaceFirst(decodedRoutesPath, '');
      return normalized.startsWith('/') ? normalized.substring(1) : normalized;
    }).where((relativePath) {
      final basename = relativePath.split('/').last;
      return !basename.startsWith('_');
    }).toSet();

    expect(
      ApiTestHarness.mountedRouteFiles,
      equals(discoveredRouteFiles),
      reason: 'Every non-middleware route file under apps/api/routes/ must be '
          'mounted in ApiTestHarness so Seam 1 tests stay in sync with '
          'dart_frog build.',
    );
  });

  test(
    'HttpKitchenHeroTransport uses shared path constants without raw wire '
    'endpoint literals',
    () {
      final transportFile = _resolveHttpTransportFile();
      expect(transportFile.existsSync(), isTrue);

      final source = transportFile.readAsStringSync();
      final rawPathPattern = RegExp('''['"]/(?:api|ws)/v1(?:/|['"])''');
      final matches = rawPathPattern
          .allMatches(source)
          .map((match) => match.group(0))
          .toList();

      expect(
        matches,
        isEmpty,
        reason: 'Define REST and WebSocket endpoint paths as shared constants '
            'in packages/shared instead of hardcoding /api/v1/... or '
            '/ws/v1/... literals in HttpKitchenHeroTransport.',
      );
    },
  );
}
