import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:kitchen_hero_api/kitchen_hero_api.dart';

late ApiDependencies _dependencies;

Future<void> init(InternetAddress ip, int port) async {
  final config = ApiConfig.fromEnvironment(Platform.environment);
  _dependencies = await ApiDependencies.bootstrap(config);
}

Future<HttpServer> run(Handler handler, InternetAddress ip, int port) {
  final wired = handler.use(provider<ApiDependencies>((_) => _dependencies));
  return serve(wired, ip, port);
}
