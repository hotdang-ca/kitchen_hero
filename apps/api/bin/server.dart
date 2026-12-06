import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/kitchen_hero_api.dart';

Future<void> main() async {
  final config = ApiConfig.fromEnvironment(Platform.environment);
  final dependencies = await ApiDependencies.bootstrap(config);
  final handler = createApiHandler(dependencies);

  final server = await serve(
    handler,
    InternetAddress.anyIPv4,
    config.port,
  );
  stdout.writeln(
    'Kitchen Hero API listening on http://${server.address.address}:'
    '${server.port} (${config.bistroName}, ${config.bistroTimezone})',
  );

  Future<void> shutdown(ProcessSignal signal) async {
    stdout.writeln('Received $signal, shutting down...');
    await server.close(force: true);
    await dependencies.dispose();
    exit(0);
  }

  ProcessSignal.sigint.watch().listen(shutdown);
  if (!Platform.isWindows) {
    ProcessSignal.sigterm.watch().listen(shutdown);
  }
}
