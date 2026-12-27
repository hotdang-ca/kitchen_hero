import 'package:kitchen_hero_app/src/app/kitchen_hero_app.dart';
import 'package:kitchen_hero_app/src/auth/session_storage.dart';
import 'package:kitchen_hero_app/src/transport/http_kitchen_hero_transport.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

const String _apiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'http://localhost:8080',
);

void main() {
  final transport = HttpKitchenHeroTransport(
    baseUrl: Uri.parse(_apiBaseUrl),
    imageCompressor: defaultMediaImageCompressor,
  );
  runApp(
    KitchenHeroApp(
      transport: transport,
      sessionStorage: SecureSessionStorage(),
      imageCompressor: defaultMediaImageCompressor,
    ),
  );
}
