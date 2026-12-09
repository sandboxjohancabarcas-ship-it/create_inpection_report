import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/inspection_windows_page.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';

class _TestPathProvider extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  final Directory dir;
  _TestPathProvider(this.dir);

  @override
  Future<String?> getApplicationSupportPath() async => dir.path;
  @override
  Future<String?> getApplicationDocumentsPath() async => dir.path;
  @override
  Future<String?> getTemporaryPath() async => dir.path;
  @override
  Future<String?> getDownloadsPath() async => dir.path;
}

Future<void> _pumpAsync(WidgetTester tester, {int cycles = 8}) async {
  for (int i = 0; i < cycles; i++) {
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
  }
}

/// Phase 2 — Point 1 (C17) [Target branch: windows-inspection]:
/// Verifies that windows saved via NewWindowPage (status 'In Ordnung' or 'Mängel')
/// are recognized as inspected ("Geprüft") in InspectionWindowsPage.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('phase2_p1_win_status_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    await DatabaseService.clearDatabase();
    await LocalDatabaseService.closeDb();
    await LocalDatabaseService.clearSyncedData();
  });

  tearDown(() async {
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Phase 2 Point 1: Window Inspected Status Recognition (C17)', () {
    testWidgets(
        '[P2-1.1 / C17] Windows saved with status "In Ordnung" or "Mängel" count as Geprüft (100% progress) in InspectionWindowsPage',
        (tester) async {
      // Description:
      // Inserts a Local DB window inspection containing 2 windows with the exact
      // status strings written by NewWindowPage on save/photo ('In Ordnung' and 'Mängel').
      // Pumps InspectionWindowsPage in Inspector mode and inspects the progress summary
      // and filter counts.
      //
      // Expected Result:
      // Both windows count as inspected: progress displays '2 / 2' (100%) and the
      // 'Geprüft' chip shows '(2)' while 'Ungeprüft' shows '(0)' (NOT stuck at 0 / 2).
      late int inspId;
      await tester.runAsync(() async {
        inspId = await LocalDatabaseService.insertInspection({
          'clientName': 'Fenster Test GmbH',
          'objectAddress': 'Glasweg 1',
          'date': '2026-12-09',
          'jobNumber': '26-WIN-C17',
          'assetType': 'window',
          'isLocked': 0,
        });
        final w1 = await LocalDatabaseService.insertWindow(Window(
          windowAlias: 'WIN-C17-01',
          windowNumber: 'F-01',
          floor: 'EG',
          roomNumber: '101',
          roomDesignation: 'Büro 1',
          windowType: 'DKL',
          material: 'Holz',
          fittings: 'Schüco',
          wingDimensions: '1200x900',
          windowFunctionOK: true,
        ));
        final w2 = await LocalDatabaseService.insertWindow(Window(
          windowAlias: 'WIN-C17-02',
          windowNumber: 'F-02',
          floor: 'EG',
          roomNumber: '102',
          roomDesignation: 'Büro 2',
          windowType: 'DKL',
          material: 'Holz',
          fittings: 'Schüco',
          wingDimensions: '1200x900',
          windowFunctionOK: false,
        ));
        await LocalDatabaseService.insertInspectionWindow({
          'inspectionId': inspId,
          'windowId': w1,
          'status': 'In Ordnung',
        });
        await LocalDatabaseService.insertInspectionWindow({
          'inspectionId': inspId,
          'windowId': w2,
          'status': 'Mängel',
        });
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1200));
      await tester.pumpWidget(MaterialApp(
        home: InspectionWindowsPage(
          inspectionId: inspId,
          title: '26-WIN-C17',
          isManagerMode: false,
        ),
      ));
      await _pumpAsync(tester);

      expect(
        find.textContaining('2 von 2 Fenstern geprüft (100%)'),
        findsOneWidget,
        reason:
            'C17: InspectionWindowsPage._isWindowInspected() failed to recognize "In Ordnung" / "Mängel" written by NewWindowPage (stuck at 0 von 2)!',
      );
      expect(
        find.text('Alle geprüft'),
        findsOneWidget,
        reason: 'C17: Saved windows should NOT appear as ungeprüft',
      );
    });
  });
}
