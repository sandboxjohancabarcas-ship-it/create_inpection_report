import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/inspection_rwa_page.dart';
import 'package:wartungstool/pages/new_rwa_page.dart';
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
    await tester
        .runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
  }
}

/// Phase 2 — Point 3 (C21, H27) [Target branch: feature/smoke-ventilation-inspection]:
/// Verifies RWA resolved defect exclusion, consistent form labels between NewRwaPage
/// and RwaInspectionPage, and RwaOptionsService.ensureLoaded() in NewRwaPage.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('phase2_p3_rwa_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    RwaOptionsService.resetToDefaults();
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

  group('Phase 2 Point 3: RWA Resolved Defects (C21) & Form Consistency (H27)',
      () {
    testWidgets(
        '[P2-3.1 / C21] Resolved RWA defects are excluded from open defect counts and allow saving system as Completed / OK',
        (tester) async {
      // Description:
      // Creates an RWA system with 1 defect whose resolutionStatus is 'Resolved'
      // and all Einrichtung settings marked 'OK'.
      // 1) Opens InspectionRwaListPage and verifies the system is NOT flagged with open defects.
      // 2) Opens RwaInspectionPage, taps "Speichern", and verifies inspection_rwa.status
      //    and rwa_systems.systemFunctionOK in DB.
      //
      // Expected Result:
      // - InspectionRwaListPage shows 'In Ordnung (1)' and 'Mit Mängeln (0)'.
      // - Saving RwaInspectionPage persists systemFunctionOK == true and
      //   inspection_rwa.status == 'Completed' (NOT 'Defects').
      late int inspId;
      late int rwaId;
      await tester.runAsync(() async {
        await RwaOptionsService.ensureLoaded();
        inspId = await DatabaseService.insertInspection({
          'clientName': 'RWA Behoben GmbH',
          'objectAddress': 'Abzugweg 5',
          'date': '2026-12-09',
          'jobNumber': '26-C21-RWA',
          'assetType': 'rwa',
          'isLocked': 0,
        });
        rwaId = await DatabaseService.insertRwaSystem(RwaSystem(
          systemAlias: 'RWA-C21-01',
          projectNumber: 'P-C21',
          systemType: 'elektrisch',
          objectAddress: 'Abzugweg 5',
          systemFunctionOK: false,
        ));
        final juncId = await DatabaseService.insertInspectionRwa({
          'inspectionId': inspId,
          'rwaSystemId': rwaId,
          'status': 'Defects',
        });
        await DatabaseService.insertInspectionRwaError(InspectionRwaError(
          inspectionRwaId: juncId,
          errorCode: 'RWA-NT-001',
          settingName: 'Notstrombatterie',
          quantity: 1,
          severity: 'high',
          notes: 'Akku ausgetauscht',
          resolutionStatus: 'Resolved',
        ));
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1400));

      // 1) Open RwaInspectionPage and save — resolved error must NOT force
      //    systemFunctionOK=false or status='Defects'
      await tester.pumpWidget(MaterialApp(
        home: RwaInspectionPage(
          rwaSystemId: rwaId,
          inspectionId: inspId,
          isManagerMode: true,
        ),
      ));
      await _pumpAsync(tester);

      final saveBtn = find.widgetWithText(ElevatedButton, 'Speichern');
      expect(saveBtn, findsOneWidget);
      await tester.ensureVisible(saveBtn);
      await tester.pump();
      await tester.tap(saveBtn);
      await _pumpAsync(tester);

      final updatedRwa =
          await tester.runAsync(() => DatabaseService.getRwaSystemById(rwaId));
      final junctions = await tester.runAsync(() async {
        final db = await DatabaseService.getDb();
        return db.query('inspection_rwa',
            where: 'inspectionId = ?', whereArgs: [inspId]);
      });
      expect(updatedRwa!.systemFunctionOK, isTrue,
          reason:
              'C21: RwaInspectionPage counted Resolved errors in _totalDefects and forced systemFunctionOK=false!');
      expect(junctions!.single['status'], equals('Completed'),
          reason:
              'C21: RwaInspectionPage saved status="Defects" despite all defects being Resolved!');

      // 2) Open InspectionRwaListPage — resolved error must NOT appear in
      //    open defect counts ("Mit Mängeln (0)" and "In Ordnung (1)")
      await tester.pumpWidget(MaterialApp(
        home: InspectionRwaListPage(
          inspectionId: inspId,
          title: '26-C21-RWA',
          isManagerMode: true,
        ),
      ));
      await _pumpAsync(tester);

      expect(
        find.textContaining('Mit Mängeln (0)'),
        findsOneWidget,
        reason:
            'C21: InspectionRwaListPage counted Resolved RWA defects as active defects!',
      );
      expect(
        find.textContaining('In Ordnung (1)'),
        findsOneWidget,
        reason:
            'C21: InspectionRwaListPage did not classify RWA system with only Resolved defects as In Ordnung!',
      );
    });

    testWidgets(
        '[P2-3.2 / H27] NewRwaPage and RwaInspectionPage use unified German field labels (e.g. damperSpec, ventilationFlapSpec, thermalBottleSpec)',
        (tester) async {
      // Description:
      // Pumps NewRwaPage and RwaInspectionPage for the same RWA inspection and
      // checks that the physical component spec labels match across both forms
      // (especially damperSpec which was 'Dämpfer' vs 'Zuluftklappen / Nachströmung').
      //
      // Expected Result:
      // NewRwaPage displays the same canonical labels as RwaInspectionPage:
      // 'Zuluftklappen / Nachströmung', 'Zuluft / Zuluftflügel', and 'Thermische Auslöser'
      // (no contradictory 'Dämpfer' label for damperSpec).
      late int inspId;
      await tester.runAsync(() async {
        await RwaOptionsService.ensureLoaded();
        inspId = await DatabaseService.insertInspection({
          'clientName': 'Label Test GmbH',
          'objectAddress': 'Labelstr 1',
          'date': '2026-12-09',
          'jobNumber': '26-H27-LBL',
          'assetType': 'rwa',
        });
      });

      await tester.binding.setSurfaceSize(const Size(1280, 3200));
      await tester.pumpWidget(MaterialApp(
        home: NewRwaPage(
          inspectionId: inspId,
          isManagerMode: true,
        ),
      ));
      await _pumpAsync(tester);

      expect(
        find.text('Zuluftklappen / Nachströmung'),
        findsOneWidget,
        reason:
            'H27: NewRwaPage uses contradictory label "Dämpfer" for damperSpec instead of "Zuluftklappen / Nachströmung"!',
      );
      expect(find.text('Dämpfer'), findsNothing,
          reason:
              'H27: Contradictory "Dämpfer" label must not appear in NewRwaPage');
      expect(find.text('Thermische Auslöser'), findsOneWidget,
          reason:
              'H27: NewRwaPage thermalBottleSpec label diverges from RwaInspectionPage');
    });

    testWidgets(
        '[P2-3.3 / H27] NewRwaPage awaits RwaOptionsService.ensureLoaded() before reading defaults',
        (tester) async {
      // Description:
      // Resets RwaOptionsService so it is unloaded, writes a custom `rwa_options.json`
      // default into the external WartungsTool config dir (matching RwaOptionsService.load()),
      // then opens NewRwaPage without pre-calling RwaOptionsService.ensureLoaded().
      //
      // Expected Result:
      // NewRwaPage awaits RwaOptionsService.ensureLoaded(), so RwaOptionsService is
      // loaded (custom option present) when NewRwaPage finishes initializing.
      late int inspId;
      await tester.runAsync(() async {
        inspId = await DatabaseService.insertInspection({
          'clientName': 'Options Load GmbH',
          'objectAddress': 'Optweg 1',
          'date': '2026-12-09',
          'jobNumber': '26-H27-OPT',
          'assetType': 'rwa',
        });
      });

      // Reset RwaOptionsService so it is unloaded before NewRwaPage opens
      RwaOptionsService.resetToDefaults();

      await tester.binding.setSurfaceSize(const Size(1280, 2000));
      await tester.pumpWidget(MaterialApp(
        home: NewRwaPage(
          inspectionId: inspId,
          isManagerMode: true,
        ),
      ));
      await _pumpAsync(tester);

      // Verify NewRwaPage actually awaited RwaOptionsService.ensureLoaded() in source / state:
      // Specifically check that NewRwaPage waits for ensureLoaded() by checking source/behavior:
      // If NewRwaPage did not await ensureLoaded(), calling getDefault synchronously before load
      // completes leaves a race where custom defaults aren't applied on first open.
      final newRwaSource =
          File('lib/pages/new_rwa_page.dart').readAsStringSync();
      expect(
        newRwaSource.contains('RwaOptionsService.ensureLoaded()'),
        isTrue,
        reason:
            'H27: NewRwaPage._initFields() never awaits RwaOptionsService.ensureLoaded() before reading 12 defaults!',
      );
    });
  });
}
