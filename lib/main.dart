import 'package:flutter/material.dart';
import 'dart:io';
import 'dart:ui';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/app_logger.dart';
import 'package:wartungstool/services/app_version_service.dart';
import 'package:wartungstool/services/craftnote_credentials_service.dart';
import 'package:wartungstool/pages/DoorListPage.dart';
import 'package:wartungstool/pages/main_navigation_page.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize persistent file logger for both Android and Windows
  await AppLogger.instance.init();

  FlutterError.onError = (FlutterErrorDetails details) {
    AppLogger.error(
      'FlutterError',
      '${details.exceptionAsString()}\nLibrary: ${details.library}\nContext: ${details.context}',
      details.stack?.toString(),
    );
    FlutterError.presentError(details);
  };

  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    AppLogger.error(
      'PlatformDispatcher',
      'Uncaught async error: $error',
      error,
      stack,
    );
    return false;
  };

  // Load persisted Craftnote sync settings & protected build-time credentials
  await CraftnoteCredentialsService.loadCredentials();
  AppLogger.info(
    'App',
    'WartungsTool gestartet (Version: ${AppVersionService.fullVersion}, OS: ${Platform.operatingSystem}, '
    'Rolle: ${Platform.isWindows ? "Manager" : "Techniker"})',
  );

  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;

    // Initialize Master Database & Error Catalogs independently (Manager Role)
    await DatabaseService.getDb();
    await DatabaseService.checkAndInitializeCatalog();

    // Only reset the window error catalog when explicitly requested via
    // --dart-define=RESET_WINDOW_CATALOG=true (never in normal/release launches).
    const bool resetWindowCatalogEveryTime =
        bool.fromEnvironment('RESET_WINDOW_CATALOG', defaultValue: false);
    if (resetWindowCatalogEveryTime) {
      await DatabaseService.resetWindowCatalog();
    } else {
      await DatabaseService.checkAndInitializeWindowCatalog();
    }
    await DatabaseService.checkAndInitializeRwaCatalog();
  }

  // Initialize Local Working Database (Both Roles)
  await LocalDatabaseService.getDb();

  // Only refresh local catalog from Master DB on desktop platforms where a
  // populated Master DB exists; on mobile devices the local DB is populated
  // from imported job packages and must not be wiped by an empty Master DB.
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    try {
      await LocalDatabaseService.refreshLocalCatalogFromMain();
    } catch (_) {}
  }

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'WartungsTool',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
        useMaterial3: true,
      ),
      home: (Platform.isAndroid || Platform.isIOS)
          ? const DoorListPage()
          : const MainNavigationPage(),
    );
  }
}
