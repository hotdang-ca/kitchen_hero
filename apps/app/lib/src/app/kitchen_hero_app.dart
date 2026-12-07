import 'package:kitchen_hero_app/src/auth/auth_controller.dart';
import 'package:kitchen_hero_app/src/auth/login_screen.dart';
import 'package:kitchen_hero_app/src/auth/session_storage.dart';
import 'package:kitchen_hero_app/src/shell/adaptive_shell.dart';
import 'package:kitchen_hero_app/src/stations/station_pairing_screen.dart';
import 'package:kitchen_hero_app/src/stations/station_shell.dart';
import 'package:kitchen_hero_shared/kitchen_hero_shared.dart';
import 'package:material_ui/material_ui.dart';

class KitchenHeroApp extends StatefulWidget {
  const KitchenHeroApp({
    required this.transport,
    this.sessionStorage,
    super.key,
  });

  final KitchenHeroTransport transport;
  final SessionStorage? sessionStorage;

  @override
  State<KitchenHeroApp> createState() => _KitchenHeroAppState();
}

class _KitchenHeroAppState extends State<KitchenHeroApp> {
  late final AuthController _authController;

  @override
  void initState() {
    super.initState();
    _authController = AuthController(
      transport: widget.transport,
      sessionStorage: widget.sessionStorage ?? SecureSessionStorage(),
    );
    _authController.restoreSession();
  }

  @override
  void dispose() {
    _authController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Kitchen Hero',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2E6F40)),
        useMaterial3: true,
      ),
      home: ListenableBuilder(
        listenable: _authController,
        builder: (context, _) {
          return switch (_authController.status) {
            AuthStatus.initializing => const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              ),
            AuthStatus.unauthenticated => switch (_authController.entryMode) {
                UnauthenticatedEntryMode.staffLogin => LoginScreen(
                    transport: widget.transport,
                    authController: _authController,
                  ),
                UnauthenticatedEntryMode.stationPairing => StationPairingScreen(
                    transport: widget.transport,
                    authController: _authController,
                  ),
              },
            AuthStatus.authenticated => AdaptiveShell(
                staffMember: _authController.staffMember!,
                onSignOut: _authController.signOut,
                transport: widget.transport,
                accessToken: _authController.session!.accessToken,
              ),
            AuthStatus.stationPaired => StationShell(
                stationSession: _authController.stationSession!,
                transport: widget.transport,
                onRefreshStatus: _authController.verifyStationSession,
              ),
          };
        },
      ),
    );
  }
}
