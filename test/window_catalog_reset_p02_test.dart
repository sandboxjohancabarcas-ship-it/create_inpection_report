import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/error_catalog.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    await DatabaseService.clearDatabase();
    await LocalDatabaseService.closeDb();
    final ldb = await LocalDatabaseService.getDb();
    await ldb.delete('error_catalog');
  });

  tearDown(() async {
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
  });

  group('P0-2: Window Catalog Persistence, Reset & Test-Error Pruning', () {
    test(
        'Normal startup (checkAndInitializeWindowCatalog) preserves custom window errors',
        () async {
      await DatabaseService.checkAndInitializeWindowCatalog();
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: 'WIN-CUSTOM-01',
        description: 'Benutzerdefinierter Fenstermangel',
        category: 'Fensterbeschläge',
        severity: 'medium',
        assetType: 'window',
      ));

      // Simulate subsequent startup without RESET_WINDOW_CATALOG
      await DatabaseService.checkAndInitializeWindowCatalog();

      final windowCatalog =
          await DatabaseService.getAllErrorCatalog(assetType: 'window');
      expect(windowCatalog.any((e) => e.code == 'WIN-CUSTOM-01'), isTrue);
    });

    test(
        'pruneNonDefaultWindowCatalogErrors deletes only custom/test window errors while preserving standard errorIds and doors',
        () async {
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: 'DOOR-KEEP-01',
        description: 'Türfehler bleibt erhalten',
        category: 'Schließer',
        assetType: 'door',
      ));
      await DatabaseService.checkAndInitializeWindowCatalog(force: true);

      final beforeStd =
          (await DatabaseService.getAllErrorCatalog(assetType: 'window'))
              .first;
      final beforeStdId = beforeStd.errorId;

      // Add test/custom window errors (Approved & Pending)
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: 'WIN-TEST-991',
        description: 'Testfehler Fenster 1',
        category: 'Test',
        assetType: 'window',
      ));
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: 'WIN-TEST-992',
        description: 'Testfehler Fenster 2 (Pending)',
        category: 'Test',
        status: 'Pending',
        assetType: 'window',
      ));

      final removed = await DatabaseService.pruneNonDefaultWindowCatalogErrors();
      expect(removed, equals(2));

      final afterWindow =
          await DatabaseService.getAllErrorCatalog(assetType: 'window');
      expect(afterWindow.any((e) => e.code == 'WIN-TEST-991'), isFalse);
      expect(afterWindow.any((e) => e.code == 'WIN-TEST-992'), isFalse);

      // Standard catalog row preserved its exact errorId (FK-safe!)
      final afterStd = afterWindow.firstWhere((e) => e.code == beforeStd.code);
      expect(afterStd.errorId, equals(beforeStdId));

      // Door catalog completely untouched
      final doors = await DatabaseService.getAllErrorCatalog(assetType: 'door');
      expect(doors.any((e) => e.code == 'DOOR-KEEP-01'), isTrue);
    });

    test(
        'LocalDatabaseService.refreshLocalCatalogFromMain preserves local window catalog when Master DB is empty (Android safety)',
        () async {
      await LocalDatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '9.21',
        description: 'Kammergetriebe Austausch',
        category: 'Fensterbeschläge',
        assetType: 'window',
      ));

      // Master DB has 0 entries (simulates Android device)
      await LocalDatabaseService.refreshLocalCatalogFromMain();

      final localWindows =
          await LocalDatabaseService.getAllErrorCatalog(assetType: 'window');
      expect(localWindows.length, equals(1));
      expect(localWindows.first.code, equals('9.21'));
    });

    test(
        'Unified pruneNonDefaultCatalogErrors & resetCatalogToDefault clean test errors across Door, Window, and RWA independently',
        () async {
      await DatabaseService.checkAndInitializeCatalog(force: true);

      // Seed custom test errors in all 3 catalogs
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: 'TEST-DOOR-999',
        description: 'Testfehler Tür',
        category: 'Test',
        assetType: 'door',
      ));
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: 'TEST-WIN-999',
        description: 'Testfehler Fenster',
        category: 'Test',
        assetType: 'window',
      ));
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: 'TEST-RWA-999',
        description: 'Testfehler RWA',
        category: 'Test',
        assetType: 'rwa',
      ));

      // Prune ONLY RWA: Door & Window test errors must remain
      final rwaRemoved =
          await DatabaseService.pruneNonDefaultCatalogErrors(assetType: 'rwa');
      expect(rwaRemoved, equals(1));
      expect(
          (await DatabaseService.getAllErrorCatalog(assetType: 'rwa'))
              .any((e) => e.code == 'TEST-RWA-999'),
          isFalse);
      expect(
          (await DatabaseService.getAllErrorCatalog(assetType: 'door'))
              .any((e) => e.code == 'TEST-DOOR-999'),
          isTrue);
      expect(
          (await DatabaseService.getAllErrorCatalog(assetType: 'window'))
              .any((e) => e.code == 'TEST-WIN-999'),
          isTrue);

      // Modify a standard Door error description, then run full resetCatalogToDefault(assetType: null)
      final stdDoor =
          (await DatabaseService.getAllErrorCatalog(assetType: 'door')).first;
      final originalDesc = stdDoor.description;
      await DatabaseService.insertErrorCatalog(
          stdDoor.copyWith(description: 'Temporär geändert'));

      final allRemoved =
          await DatabaseService.resetCatalogToDefault(assetType: null);
      expect(allRemoved, equals(2)); // TEST-DOOR-999 + TEST-WIN-999

      final restoredDoor =
          (await DatabaseService.getAllErrorCatalog(assetType: 'door'))
              .firstWhere((e) => e.code == stdDoor.code);
      expect(restoredDoor.description, equals(originalDesc));
      expect(restoredDoor.errorId, equals(stdDoor.errorId));
    });
  });
}
