import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/rwa_inspection_page.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/services/rwa_options_service.dart';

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

/// Phase 2 — Point 2 (RWA: C20-RWA) [Target branch: feature/smoke-ventilation-inspection]:
/// Verifies that a Manager is NOT locked out of editing a locked RWA inspection.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('phase2_p2_rwa_lock_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    RwaOptionsService.resetToDefaults();
    await RwaOptionsService.ensureLoaded();
    await DatabaseService.clearDatabase();
    await LocalDatabaseService.closeDb();
    await LocalDatabaseService.clearSyncedData();
  });

  tearDown(() async {
    RwaOptionsService.resetToDefaults();
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Phase 2 Point 2 (RWA): Manager Access on Locked RWA (C20)', () {
    testWidgets(
        '[P2-2.6 / C20-RWA] Manager can edit and save a locked (isLocked=1) RWA inspection in RwaInspectionPage',
        (tester) async {
      // Description:
      // Creates a LOCKED (isLocked = 1) RWA inspection in Master DB and opens
      // RwaInspectionPage with isManagerMode: true, isReadOnly: false.
      //
      // Expected Result:
      // Consistent with Doors, Windows, and InspectionYearUtils.isEditable(isManagerMode: true),
      // the Manager must NOT be locked out: the Save button ('Speichern') must be
      // enabled (onPressed != null) and no Inspector read-only lockout banner shown.
      late int inspId;
      late int rwaId;
      await tester.runAsync(() async {
        inspId = await DatabaseService.insertInspection({
          'clientName': 'RWA Lock Kunde',
          'objectAddress': 'RWA-Lockstr 1',
          'date': '2026-12-09',
          'jobNumber': '26-C20-RWA',
          'assetType': 'rwa',
          'isLocked': 1,
        });
        rwaId = await DatabaseService.insertRwaSystem(RwaSystem(
          systemAlias: 'RWA-C20-01',
          projectNumber: 'P-C20',
          systemType: 'elektrisch',
          objectAddress: 'RWA-Lockstr 1',
        ));
        await DatabaseService.insertInspectionRwa({
          'inspectionId': inspId,
          'rwaSystemId': rwaId,
          'status': 'Completed',
        });
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1400));
      await tester.pumpWidget(MaterialApp(
        home: RwaInspectionPage(
          rwaSystemId: rwaId,
          inspectionId: inspId,
          isManagerMode: true,
          isReadOnly: false,
        ),
      ));
      await _pumpAsync(tester);

      final saveBtnFinder = find.widgetWithText(ElevatedButton, 'Speichern');
      expect(
        saveBtnFinder,
        findsOneWidget,
        reason:
            'C20: RwaInspectionPage locked out the Manager on a locked RWA inspection (replaced Speichern with Schreibgeschützt)',
      );
      final saveBtn = tester.widget<ElevatedButton>(saveBtnFinder);
      expect(saveBtn.onPressed, isNotNull,
          reason: 'C20: Manager Save button must be enabled on locked RWA inspection');
    });
  });
}
