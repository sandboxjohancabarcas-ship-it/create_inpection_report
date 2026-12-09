import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/inspection_rwa_page.dart';
import 'package:wartungstool/pages/new_rwa_page.dart';
import 'package:wartungstool/pages/rwa_error_management_page.dart';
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

final String _valid1x1PngBase64 = base64Encode(Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]));

/// Phase 3 — Point 3 (RWA: H26, H27, H28) [Target branch: feature/smoke-ventilation-inspection]:
/// Verifies NewRwaPage early dispose safety, preserving custom/legacy RWA errorCode
/// on edit, preserving null isLocked for previous-year RWA inspections, and
/// rendering defect photo thumbnails in RwaErrorManagementPage.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('phase3_p3_rwa_');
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

  group('Phase 3 Point 3 (RWA): Lifecycle (H26), Edit Code & Legacy Lock (H27), Photos (H28)', () {
    testWidgets(
        '[P3-3.5 / H26-RWA] Popping NewRwaPage immediately before async _initFields finishes does NOT throw LateInitializationError',
        (tester) async {
      // Description:
      // Pumps NewRwaPage and immediately unmounts it on the next frame before
      // async _initFields() completes.
      //
      // Expected Result:
      // dispose() completes cleanly without LateInitializationError.
      await tester.pumpWidget(const MaterialApp(
        home: NewRwaPage(
          inspectionId: 99999,
          isManagerMode: true,
        ),
      ));
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pump();
      final disposeException = tester.takeException();
      // Let in-flight DB reads drain cleanly before tearDown closes DB
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 250)));
      await tester.pump();
      final asyncException = tester.takeException();

      expect(
        disposeException ?? asyncException,
        isNull,
        reason:
            'H26: NewRwaPage.dispose() threw LateInitializationError or setState-after-dispose when popped before _initFields() completed!',
      );
    });

    testWidgets(
        '[P3-3.6 / H27-RWA-EditCode] Editing a legacy/custom RWA defect without selecting a different catalog item preserves its original errorCode & errorId',
        (tester) async {
      // Description:
      // Inserts an RWA defect with custom errorCode='LEGACY-77' and errorId=777
      // (not matching any current catalog item). Opens RwaErrorManagementPage,
      // taps Edit on the defect, updates notes, and taps "Speichern".
      //
      // Expected Result:
      // The saved defect keeps errorCode == 'LEGACY-77' and errorId == 777
      // (NOT overwritten with 'RWA-GEN-001' / null!).
      late int inspId;
      late int rwaId;
      late int juncId;
      await tester.runAsync(() async {
        await RwaOptionsService.ensureLoaded();
        await DatabaseService.checkAndInitializeRwaCatalog();
        inspId = await DatabaseService.insertInspection({
          'clientName': 'RWA Edit Code GmbH',
          'objectAddress': 'Abzugstr 1',
          'date': '2026-12-09',
          'jobNumber': '26-H27-EC',
          'assetType': 'rwa',
        });
        rwaId = await DatabaseService.insertRwaSystem(RwaSystem(
          systemAlias: 'RWA-EC-01',
          projectNumber: 'P-EC',
          systemType: 'elektrisch',
          objectAddress: 'Abzugstr 1',
          systemFunctionOK: false,
        ));
        juncId = await DatabaseService.insertInspectionRwa({
          'inspectionId': inspId,
          'rwaSystemId': rwaId,
          'status': 'Defects',
        });
        await DatabaseService.insertInspectionRwaError(InspectionRwaError(
          inspectionRwaId: juncId,
          settingName: 'Notstrombatterie',
          errorId: 777,
          errorCode: 'LEGACY-77',
          quantity: 1,
          severity: 'high',
          notes: 'Alte Notiz',
          resolutionStatus: 'Open',
        ));
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1400));
      await tester.pumpWidget(MaterialApp(
        home: RwaErrorManagementPage(
          rwaSystemId: rwaId,
          systemAlias: 'RWA-EC-01',
          inspectionId: inspId,
          inspectionRwaId: juncId,
          isManagerMode: true,
          isReadOnly: false,
        ),
      ));
      await _pumpAsync(tester);

      final editIcon = find.byIcon(Icons.edit);
      expect(editIcon, findsAtLeastNWidgets(1));
      await tester.tap(editIcon.first);
      await tester.pumpAndSettle();

      final saveBtn = find.widgetWithText(ElevatedButton, 'Speichern');
      expect(saveBtn, findsOneWidget);
      await tester.tap(saveBtn);
      await _pumpAsync(tester);

      final savedErrors = await tester
          .runAsync(() => DatabaseService.getInspectionRwaErrors(juncId));
      expect(savedErrors, hasLength(1));
      expect(
        savedErrors!.single.errorCode,
        equals('LEGACY-77'),
        reason:
            'H27: Editing a custom/legacy RWA defect overwrote errorCode with "RWA-GEN-001"!',
      );
      expect(
        savedErrors.single.errorId,
        equals(777),
        reason: 'H27: Editing a custom/legacy RWA defect wiped its errorId!',
      );
    });

    testWidgets(
        '[P3-3.7 / H27-RWA-LegacyLock] InspectionRwaListPage locks a previous-year RWA inspection whose isLocked is NULL for Inspectors',
        (tester) async {
      // Description:
      // Inserts a previous-year (2024-06-15) RWA inspection into Local DB with
      // isLocked = NULL (legacy row). Opens InspectionRwaListPage in Inspector
      // mode (isManagerMode: false).
      //
      // Expected Result:
      // InspectionRwaListPage treats the previous-year inspection with NULL
      // isLocked as read-only (hides add FAB / shows historical read-only banner),
      // instead of converting NULL -> 0 (explicitly unlocked)!
      late int inspId;
      await tester.runAsync(() async {
        final db = await LocalDatabaseService.getDb();
        inspId = await db.insert('inspections', {
          'clientName': 'Altjahr RWA GmbH',
          'objectAddress': 'Altstr 1',
          'date': '2024-06-15',
          'jobNumber': '24-H27-LOCK',
          'assetType': 'rwa',
          'isLocked': null,
        });
        final rwaId = await LocalDatabaseService.insertRwaSystem(RwaSystem(
          systemAlias: 'RWA-OLD-01',
          projectNumber: 'P-OLD',
          systemType: 'elektrisch',
          objectAddress: 'Altstr 1',
          systemFunctionOK: true,
        ));
        await LocalDatabaseService.insertInspectionRwa({
          'inspectionId': inspId,
          'rwaSystemId': rwaId,
          'status': 'Completed',
        });
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1400));
      await tester.pumpWidget(MaterialApp(
        home: InspectionRwaListPage(
          inspectionId: inspId,
          title: '24-H27-LOCK',
          isManagerMode: false,
        ),
      ));
      await _pumpAsync(tester);

      expect(
        find.textContaining('Lesezugriff'),
        findsOneWidget,
        reason:
            'H27: InspectionRwaListPage coerced legacy isLocked=NULL to 0, bypassing previous-year lock protection!',
      );
    });

    testWidgets(
        '[P3-3.8 / H28-RWA-Photos] RwaErrorManagementPage renders photo thumbnails (Image) for attached defect photos',
        (tester) async {
      // Description:
      // Inserts an RWA defect with 1 valid base64 PNG photo attachment and opens
      // RwaErrorManagementPage (even in read-only mode).
      //
      // Expected Result:
      // At least one Image widget thumbnail is rendered on the defect card so
      // users can see and open attached RWA defect photos.
      late int inspId;
      late int rwaId;
      late int juncId;
      await tester.runAsync(() async {
        await RwaOptionsService.ensureLoaded();
        await DatabaseService.checkAndInitializeRwaCatalog();
        inspId = await DatabaseService.insertInspection({
          'clientName': 'RWA Foto GmbH',
          'objectAddress': 'Fotostr 9',
          'date': '2026-12-09',
          'jobNumber': '26-H28-RWA',
          'assetType': 'rwa',
        });
        rwaId = await DatabaseService.insertRwaSystem(RwaSystem(
          systemAlias: 'RWA-PHOTO-01',
          projectNumber: 'P-PH',
          systemType: 'elektrisch',
          objectAddress: 'Fotostr 9',
          systemFunctionOK: false,
        ));
        juncId = await DatabaseService.insertInspectionRwa({
          'inspectionId': inspId,
          'rwaSystemId': rwaId,
          'status': 'Defects',
        });
        await DatabaseService.insertInspectionRwaError(InspectionRwaError(
          inspectionRwaId: juncId,
          settingName: 'Notstrombatterie',
          errorCode: 'RWA-NT-001',
          quantity: 1,
          severity: 'high',
          notes: 'Mit Fotobeweis',
          resolutionStatus: 'Open',
          attachments: _valid1x1PngBase64,
        ));
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1400));
      await tester.pumpWidget(MaterialApp(
        home: RwaErrorManagementPage(
          rwaSystemId: rwaId,
          systemAlias: 'RWA-PHOTO-01',
          inspectionId: inspId,
          inspectionRwaId: juncId,
          isManagerMode: true,
          isReadOnly: true,
        ),
      ));
      await _pumpAsync(tester);

      expect(
        find.byType(Image),
        findsAtLeastNWidgets(1),
        reason:
            'H28: RwaErrorManagementPage never rendered attached photo thumbnails (only text count)!',
      );
    });
  });
}
