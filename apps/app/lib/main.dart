import 'package:flutter/foundation.dart';
import 'package:kitchen_hero_app/src/app/kitchen_hero_app.dart';
import 'package:kitchen_hero_app/src/auth/session_storage.dart';
import 'package:kitchen_hero_app/src/transport/http_kitchen_hero_transport.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

const String _configuredApiBaseUrl = String.fromEnvironment('API_BASE_URL');

Uri _resolveApiBaseUrl() {
  final trimmed = _configuredApiBaseUrl.trim();
  if (trimmed.isNotEmpty) {
    return Uri.parse(trimmed);
  }
  if (kIsWeb && kReleaseMode) {
    return Uri.parse(Uri.base.origin);
  }
  return Uri.parse('http://localhost:8080');
}

void main() {
  final transport = HttpKitchenHeroTransport(
    baseUrl: _resolveApiBaseUrl(),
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
