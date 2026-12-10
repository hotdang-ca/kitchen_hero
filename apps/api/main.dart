import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/kitchen_hero_api.dart';

late ApiDependencies _dependencies;

Future<void> init(InternetAddress ip, int port) async {
  final config = ApiConfig.fromEnvironment(Platform.environment);
  _dependencies = await ApiDependencies.bootstrap(
    config,
    startBackgroundScheduler: true,
  );
  stdout.writeln(
    'Kitchen Hero API initialized for "${config.bistroName}" '
    '(${config.bistroTimezone})',
  );
}

Future<HttpServer> run(Handler handler, InternetAddress ip, int port) async {
  final wired = handler.use(provider<ApiDependencies>((_) => _dependencies));
  final server = await serve(wired, ip, port);

  Future<void> shutdown(ProcessSignal signal) async {
    stdout.writeln('Received $signal, shutting down...');
    await server.close(force: true);
    await _dependencies.dispose();
    exit(0);
  }

  ProcessSignal.sigint.watch().listen(shutdown);
  if (!Platform.isWindows) {
    ProcessSignal.sigterm.watch().listen(shutdown);
  }

  return server;
}
