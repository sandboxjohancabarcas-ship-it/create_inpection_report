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

/// Phase 2 — Point 2 (Windows: C20-Window) [Target branch: windows-inspection]:
/// Verifies Manager lock badge & unlock toggle on InspectionWindowsPage.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('phase2_p2_win_lock_');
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

  group('Phase 2 Point 2 (Windows): Manager Lock Toggle (C20)', () {
    testWidgets(
        '[P2-2.5 / C20-Window] InspectionWindowsPage in Manager mode displays "Gesperrt" for locked inspection and unlocks it on tap',
        (tester) async {
      // Description:
      // Creates a LOCKED (isLocked = 1) Window inspection in Master DB and opens
      // InspectionWindowsPage in Manager mode.
      //
      // Expected Result:
      // 1) AppBar displays 'Gesperrt' (NOT 'Freigegeben') when isLocked == 1.
      // 2) Tapping the lock toggle button unlocks the inspection in Master DB
      //    (isLocked becomes 0).
      late int inspId;
      await tester.runAsync(() async {
        inspId = await DatabaseService.insertInspection({
          'clientName': 'Window Lock Kunde',
          'objectAddress': 'Fensterlock 1',
          'date': '2026-12-09',
          'jobNumber': '26-C20-WIN',
          'assetType': 'window',
          'isLocked': 1,
        });
        final winId = await DatabaseService.insertWindow(Window(
          windowAlias: 'WIN-C20-01',
          windowNumber: 'F-01',
          floor: 'EG',
          roomNumber: '101',
          roomDesignation: 'Büro',
          windowType: 'DKL',
          material: 'Holz',
          fittings: 'Schüco',
          wingDimensions: '1200x900',
          windowFunctionOK: true,
        ));
        await DatabaseService.insertInspectionWindow({
          'inspectionId': inspId,
          'windowId': winId,
          'status': 'Inspected',
        });
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1200));
      await tester.pumpWidget(MaterialApp(
        home: InspectionWindowsPage(
          inspectionId: inspId,
          title: '26-C20-WIN',
          isManagerMode: true,
        ),
      ));
      await _pumpAsync(tester);

      expect(find.text('Gesperrt'), findsOneWidget,
          reason:
              'C20: Manager view showed "Freigegeben" instead of "Gesperrt" for a locked window inspection');

      final lockToggleBtn = find.byWidgetPredicate(
        (w) =>
            w is IconButton &&
            w.icon is Icon &&
            ((w.icon as Icon).icon == Icons.lock ||
                (w.icon as Icon).icon == Icons.lock_open),
      );
      expect(lockToggleBtn, findsOneWidget);
      await tester.tap(lockToggleBtn);
      await _pumpAsync(tester);

      final updated =
          await tester.runAsync(() => DatabaseService.getInspectionById(inspId));
      expect(updated!['isLocked'], equals(0),
          reason:
              'C20: Tapping lock toggle in Manager mode failed to unlock the locked window inspection');
    });
  });
}
