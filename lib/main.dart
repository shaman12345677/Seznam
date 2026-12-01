import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'state/app_state.dart';
import 'theme/app_theme.dart';
import 'ui/home_screen.dart';
import 'ui/unlock_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Desktop uses FFI SQLite; iOS/Android use the native sqflite plugin.
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }

  runApp(
    ChangeNotifierProvider(
      create: (_) => AppState(),
      child: const SeznamApp(),
    ),
  );
}

class SeznamApp extends StatelessWidget {
  const SeznamApp({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return MaterialApp(
      title: 'Seznam',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(state.colorPalette),
      darkTheme: AppTheme.dark(state.colorPalette),
      themeMode: state.themeMode,
      home: Builder(
        builder: (context) {
          // Only the initial prefs boot — never swap away UnlockScreen during
          // password/biometric attempts (that recreated the screen and
          // re-triggered Touch ID in a loop).
          if (state.booting) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }
          return state.unlocked ? const HomeScreen() : const UnlockScreen();
        },
      ),
    );
  }
}
