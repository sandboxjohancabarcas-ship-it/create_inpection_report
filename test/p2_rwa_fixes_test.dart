import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/rwa_error_management_page.dart';
import 'package:wartungstool/pages/rwa_inspection_page.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/services/photo_export_service.dart';
import 'package:wartungstool/services/rwa_options_service.dart';
import 'package:wartungstool/widgets/editable_dropdown_field.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    RwaOptionsService.setTestMode(true);
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('p2_rwa_test_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    await DatabaseService.clearDatabase();
    await LocalDatabaseService.closeDb();
    await LocalDatabaseService.clearSyncedData();
    final ldb = await LocalDatabaseService.getDb();
    await ldb.delete('error_catalog');
  });

  tearDown(() async {
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    if (tempDir.existsSync()) {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  group('P2-3: RwaInspectionPage read-only zero-DB-write enforcement', () {
    testWidgets(
        'opening locked/read-only RwaInspectionPage performs zero DB inserts and disables all 12 dropdowns',
        (tester) async {
      late int rwaId;
      late int inspId;

      await tester.runAsync(() async {
        rwaId = await DatabaseService.insertRwaSystem(RwaSystem(
          systemAlias: 'RWA-LOCK-01',
          projectNumber: 'P-9901',
          systemType: 'elektromotorisch',
          objectAddress: 'Sperrstr 10',
        ));
        inspId = await DatabaseService.insertInspection({
          'clientName': 'Gesperrter RWA Kunde',
          'objectAddress': 'Sperrstr 10',
          'date': '2026-06-15',
          'jobNumber': '26-99001-RWA',
          'assetType': 'rwa',
          'isLocked': 1,
        });
      });

      tester.view.physicalSize = const Size(1200, 3600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(MaterialApp(
        home: RwaInspectionPage(
          rwaSystemId: rwaId,
          inspectionId: inspId,
          isManagerMode: true,
          isReadOnly: true,
        ),
      ));

      for (int i = 0; i < 20; i++) {
        await tester.runAsync(
            () => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
        if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
      }

      // Verify ZERO junction or setting rows were written to DB!
      final dbCounts = await tester.runAsync(() async {
        final db = await DatabaseService.getDb();
        final junctions = await db.query('inspection_rwa');
        final settings = await db.query('inspection_rwa_settings');
        return (junctions.length, settings.length);
      });
      expect(dbCounts!.$1, 0);
      expect(dbCounts.$2, 0);

      // Verify all 12 EditableDropdownFields are disabled
      final dropdowns = tester
          .widgetList<EditableDropdownField>(find.byType(EditableDropdownField))
          .toList();
      expect(dropdowns.length, 12);
      for (final d in dropdowns) {
        expect(d.enabled, isFalse);
      }

      expect(find.text('Schreibgeschützt'), findsOneWidget);
    });
  });

  group('P2-1: RwaErrorManagementPage Inspector Pending proposal & resolution toggle',
      () {
    testWidgets(
        'Inspector seeds empty local RWA catalog, proposes Pending RWA error, and toggles resolution status',
        (tester) async {
      late int rwaId;
      late int inspId;
      late int inspRwaId;

      await tester.runAsync(() async {
        rwaId = await LocalDatabaseService.insertRwaSystem(RwaSystem(
          systemAlias: 'RWA-PROP-01',
          projectNumber: 'P-9902',
          systemType: 'pneumatisch',
          objectAddress: 'Vorschlagweg 2',
        ));
        inspId = await LocalDatabaseService.insertInspection({
          'clientName': 'Inspektor RWA Kunde',
          'objectAddress': 'Vorschlagweg 2',
          'date': '2026-06-16',
          'jobNumber': '26-99002-RWA',
          'assetType': 'rwa',
        });
        inspRwaId = await LocalDatabaseService.insertInspectionRwa({
          'inspectionId': inspId,
          'rwaSystemId': rwaId,
          'status': 'InProgress',
        });
      });

      tester.view.physicalSize = const Size(1200, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(MaterialApp(
        home: RwaErrorManagementPage(
          rwaSystemId: rwaId,
          systemAlias: 'RWA-PROP-01',
          inspectionId: inspId,
          inspectionRwaId: inspRwaId,
          initialSettingName: 'CO2-Flaschen',
          isManagerMode: false,
        ),
      ));

      for (int i = 0; i < 30; i++) {
        await tester.runAsync(
            () => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
        if (find.byType(CircularProgressIndicator).evaluate().isEmpty &&
            find.text('Mangel erfassen').evaluate().isNotEmpty) {
          break;
        }
      }

      // Verify local RWA catalog was seeded automatically from rwa_error_catalog.json
      final seeded = await tester.runAsync(
          () => LocalDatabaseService.getAllErrorCatalog(assetType: 'rwa'));
      expect(seeded!.isNotEmpty, isTrue);

      // Open Add Defect dialog and toggle "Neuen RWA-Fehler für Katalog vorschlagen"
      await tester.tap(find.text('Mangel erfassen'));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();

      final textFields = find.byType(TextField);
      expect(textFields, findsNWidgets(4));
      await tester.enterText(textFields.at(0), 'REQ-RWA-TEST-77');
      await tester.enterText(textFields.at(2), 'CO2-Kartusche Druckverlust');
      await tester.enterText(textFields.at(3), 'Manometer im roten Bereich');

      await tester.tap(find.text('Speichern'));
      await tester.pump();
      for (int i = 0; i < 30; i++) {
        await tester.runAsync(
            () => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
        if (find.byType(AlertDialog).evaluate().isEmpty &&
            find.textContaining('REQ-RWA-TEST-77').evaluate().isNotEmpty) {
          break;
        }
      }

      // Verify Pending catalog item + linked InspectionRwaError
      final pending = await tester.runAsync(() =>
          LocalDatabaseService.getAllErrorCatalog(
              status: 'Pending', assetType: 'rwa'));
      expect(pending!.length, 1);
      expect(pending.first.code, 'REQ-RWA-TEST-77');

      var savedErrors = await tester.runAsync(
          () => LocalDatabaseService.getInspectionRwaErrors(inspRwaId));
      expect(savedErrors!.length, 1);
      expect(savedErrors.first.errorId, pending.first.errorId);
      expect(savedErrors.first.resolutionStatus, 'Open');

      // Toggle resolution status to Resolved
      await tester.tap(find.byTooltip('Als Behoben markieren'));
      await tester.pump();
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(
            () => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
        if (find.text('Behoben').evaluate().isNotEmpty) break;
      }

      savedErrors = await tester.runAsync(
          () => LocalDatabaseService.getInspectionRwaErrors(inspRwaId));
      expect(savedErrors!.first.resolutionStatus, 'Resolved');
    });
  });

  group('P2-4: PhotoExportService RWA photo export', () {
    test('exports general RWA junction photos and RWA defect photos', () async {
      final rwaId = await DatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'RWA-FOTO-01',
        projectNumber: 'P-9903',
        systemType: 'elektromotorisch',
        objectAddress: 'Fotoweg 3',
      ));
      final inspId = await DatabaseService.insertInspection({
        'clientName': 'RWA Foto GmbH',
        'objectAddress': 'Fotoweg 3',
        'date': '2026-06-17',
        'jobNumber': '26-99003-RWA',
        'assetType': 'rwa',
      });

      final img1 = 'data:image/jpeg;base64,${base64Encode([0xFF, 0xD8, 0xFF, 0xE0, 0xAA])}';
      final img2 = base64Encode([0xFF, 0xD8, 0xFF, 0xE0, 0xBB]);
      final img3 = 'data:image/png;base64,${base64Encode([0x89, 0x50, 0x4E, 0x47, 0xCC])}';

      final junctionId = await DatabaseService.insertInspectionRwa({
        'inspectionId': inspId,
        'rwaSystemId': rwaId,
        'status': 'Defects',
        'attachments': '20260617_110000#$img1',
      });

      await DatabaseService.insertInspectionRwaError(InspectionRwaError(
        inspectionRwaId: junctionId,
        settingName: 'Notstrombatterie',
        errorCode: 'RWA-AK-001',
        quantity: 1,
        severity: 'high',
        notes: 'Akkus überaltert',
        resolutionStatus: 'Open',
        attachments: '$img2,$img3',
      ));

      final outDir = p.join(tempDir.path, 'rwa_photos_out');
      final res = await PhotoExportService.exportInspectionPhotos(
        inspectionId: inspId,
        destinationDir: outDir,
        isManagerMode: true,
      );

      expect(res.totalPhotos, 3);
      expect(res.exportedFileNames.length, 3);
      expect(res.exportedFileNames.toSet().length, 3);
      for (final name in res.exportedFileNames) {
        final f = File(p.join(outDir, name));
        expect(f.existsSync(), isTrue);
        expect(f.lengthSync(), greaterThan(0));
      }
    });
  });
}
