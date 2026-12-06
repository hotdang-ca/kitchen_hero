import 'package:kitchen_hero_app/src/health/health_status_screen.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

class KitchenHeroApp extends StatelessWidget {
  const KitchenHeroApp({
    required this.transport,
    super.key,
  });

  final KitchenHeroTransport transport;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Kitchen Hero',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2E6F40)),
        useMaterial3: true,
      ),
      home: HealthStatusScreen(transport: transport),
    );
  }
}
