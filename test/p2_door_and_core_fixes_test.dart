import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/door.dart';
import 'package:wartungstool/models/error_catalog.dart';
import 'package:wartungstool/models/inspection_door_error.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/services/photo_export_service.dart';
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

Door _makeDoor(String alias, String number) => Door(
      id: null,
      pos: 1,
      doorAlias: alias,
      doorNumber: number,
      floor: 'EG',
      roomNumber: '01',
      roomDesignation: 'Flur',
      doorType: 'T30',
      wingCount: 1,
      material: 'Stahl',
      manufacturer: 'Hörmann',
      dinConfiguration: 'DIN L',
      closerType: 'TS93',
      closingSequenceSystem: 'Keine',
      lockDimensions: 'PZ 72/65',
      closerOnHingeSide: true,
      closerOnOppositeSide: false,
      lintelHeightInsideOver1m: false,
      escapeDoorControl: 'Nein',
      accessControl: 'Nein',
      escapeRouteSituation: false,
      escapeRouteSignage: false,
      blindCylinder: false,
      pzCylinder: true,
      fittingType: 'Drücker',
      panicFunction: 'Nein',
      escapeDirectionRespected: true,
      fullPanicStandWing: false,
      doorFunctionOK: true,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('p2_door_core_test_');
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

  group('P2-2: Asset-scoped error catalog search & category queries', () {
    test(
        'Master searchErrorCatalog and getErrorCatalogByCategory isolate Door, Window, and RWA catalogs',
        () async {
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: 'E-100',
        description: 'Türdichtung defekt',
        category: 'Dichtung',
        assetType: 'door',
        status: 'Approved',
      ));
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: 'E-100',
        description: 'Fensterdichtung defekt',
        category: 'Dichtung',
        assetType: 'window',
        status: 'Approved',
      ));
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: 'E-100',
        description: 'RWA Klappendichtung defekt',
        category: 'Dichtung',
        assetType: 'rwa',
        status: 'Approved',
      ));

      final doorSearch =
          await DatabaseService.searchErrorCatalog('E-100', assetType: 'door');
      expect(doorSearch.length, 1);
      expect(doorSearch.first.description, 'Türdichtung defekt');

      final windowSearch = await DatabaseService.searchErrorCatalog('E-100',
          assetType: 'window');
      expect(windowSearch.length, 1);
      expect(windowSearch.first.description, 'Fensterdichtung defekt');

      final rwaCategory = await DatabaseService.getErrorCatalogByCategory(
          'Dichtung',
          assetType: 'rwa');
      expect(rwaCategory.length, 1);
      expect(rwaCategory.first.description, 'RWA Klappendichtung defekt');
    });

    test('Local getErrorCatalogByCategory filters by assetType', () async {
      await LocalDatabaseService.insertErrorCatalogItems([
        ErrorCatalog(
          code: 'C-01',
          description: 'Türbeschlag locker',
          category: 'Beschlag',
          assetType: 'door',
          status: 'Approved',
        ),
        ErrorCatalog(
          code: 'C-01',
          description: 'Fensterbeschlag locker',
          category: 'Beschlag',
          assetType: 'window',
          status: 'Approved',
        ),
      ]);

      final doorItems = await LocalDatabaseService.getErrorCatalogByCategory(
          'Beschlag',
          assetType: 'door');
      expect(doorItems.length, 1);
      expect(doorItems.first.description, 'Türbeschlag locker');

      final windowItems = await LocalDatabaseService.getErrorCatalogByCategory(
          'Beschlag',
          assetType: 'window');
      expect(windowItems.length, 1);
      expect(windowItems.first.description, 'Fensterbeschlag locker');
    });
  });

  group('P2-4: LocalDatabaseService Door History (Offline Inspector)', () {
    test(
        'returns door specs, timeline, and strictly door-scoped catalog descriptions',
        () async {
      await LocalDatabaseService.insertErrorCatalogItems([
        ErrorCatalog(
          code: 'F-01',
          description: 'Türblatt beschädigt',
          category: 'Türblatt',
          assetType: 'door',
          status: 'Approved',
        ),
        ErrorCatalog(
          code: 'F-01',
          description: 'Fensterglas gerissen',
          category: 'Glas',
          assetType: 'window',
          status: 'Approved',
        ),
      ]);

      final inspId = await LocalDatabaseService.insertInspection({
        'clientName': 'Kunde Offline GmbH',
        'objectAddress': 'Testweg 1',
        'date': '2026-06-01',
        'jobNumber': '26-00999-AN',
        'assetType': 'door',
      });

      final doorId =
          await LocalDatabaseService.insertDoor(_makeDoor('DOOR-QR-101', 'T-101'));

      final junctionId = await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': doorId,
        'status': 'Completed',
        'notes': 'Offline geprüft',
      });

      await LocalDatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: junctionId,
        errorCode: 'F-01',
        quantity: 1,
        severity: 'high',
        notes: 'Kratzer',
        resolutionStatus: 'Open',
      ));

      final aliases = await LocalDatabaseService.getAllDoorAliases();
      expect(aliases, contains('DOOR-QR-101'));

      final history = await LocalDatabaseService.getDoorHistoryData(
          doorAlias: 'DOOR-QR-101');
      expect(history, isNotNull);
      expect((history!['door'] as Door).doorNumber, 'T-101');
      expect(history['totalInspections'], 1);
      expect(history['currentOpenErrors'], 1);
      expect(history['healthStatus'], 'red');

      final items = history['historyItems'] as List<Map<String, dynamic>>;
      final errors = items.first['errors'] as List<Map<String, dynamic>>;
      expect(errors.length, 1);
      expect(errors.first['catalogDescription'], 'Türblatt beschädigt');
    });
  });

  group('P2-4: PhotoExportService data-URI parsing & duplicate filename dedup',
      () {
    test(
        'splitAttachmentEntries preserves data:image/...;base64,<payload> commas',
        () {
      final b64A = base64Encode([0xFF, 0xD8, 0xFF, 0xE0, 0x01]);
      final b64B = base64Encode([0xFF, 0xD8, 0xFF, 0xE0, 0x02]);
      final raw =
          'data:image/jpeg;base64,$b64A,20260601_101500#data:image/png;base64,$b64B,$b64A';

      final entries = PhotoExportService.splitAttachmentEntries(raw);
      expect(entries.length, 3);
      expect(entries[0], 'data:image/jpeg;base64,$b64A');
      expect(entries[1], '20260601_101500#data:image/png;base64,$b64B');
      expect(entries[2], b64A);
    });

    test(
        'exportInspectionPhotos deduplicates identical errorCode photos on same door and decodes data URIs',
        () async {
      final inspId = await DatabaseService.insertInspection({
        'clientName': 'Foto Kunde',
        'objectAddress': 'Fotostr 2',
        'date': '2026-06-02',
        'jobNumber': '26-00555-AN',
        'assetType': 'door',
      });
      final doorId =
          await DatabaseService.insertDoor(_makeDoor('ALIAS-05', 'T-05'));

      final photoBytes1 = [0xFF, 0xD8, 0xFF, 0xE0, 0x11, 0x22];
      final photoBytes2 = [0xFF, 0xD8, 0xFF, 0xE0, 0x33, 0x44];
      final dataUri1 = 'data:image/jpeg;base64,${base64Encode(photoBytes1)}';
      final dataUri2 = 'data:image/jpeg;base64,${base64Encode(photoBytes2)}';

      final junctionId = await DatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': doorId,
        'status': 'Completed',
        'attachments': '20260602_090000#$dataUri1',
      });

      // Two separate defect rows with the SAME errorCode on the same door
      // (e.g. merged from different catalog IDs / packages)
      final db = await DatabaseService.getDb();
      await db.insert('inspection_door_errors', {
        'inspectionDoorId': junctionId,
        'errorId': 101,
        'errorCode': 'E-55',
        'quantity': 1,
        'severity': 'medium',
        'notes': 'Erster Fund',
        'resolutionStatus': 'Open',
        'attachments': dataUri1,
      });
      await db.insert('inspection_door_errors', {
        'inspectionDoorId': junctionId,
        'errorId': 102,
        'errorCode': 'E-55',
        'quantity': 1,
        'severity': 'high',
        'notes': 'Zweiter Fund',
        'resolutionStatus': 'Open',
        'attachments': dataUri2,
      });

      final outDir = p.join(tempDir.path, 'exported_photos');
      final result = await PhotoExportService.exportInspectionPhotos(
        inspectionId: inspId,
        destinationDir: outDir,
        isManagerMode: true,
      );

      // 1 general door photo + 2 defect photos (deduplicated, not overwritten!)
      expect(result.totalPhotos, 3);
      expect(result.exportedFileNames.length, 3);
      expect(result.exportedFileNames.toSet().length, 3);
      for (final fileName in result.exportedFileNames) {
        final file = File(p.join(outDir, fileName));
        expect(file.existsSync(), isTrue);
        expect(file.lengthSync(), greaterThan(0));
      }
    });
  });

  group('P2-3: EditableDropdownField read-only enforcement', () {
    testWidgets(
        'disables TextField, popup menu, and camera button when enabled is false',
        (tester) async {
      bool cameraCalled = false;
      String value = 'Hörmann';

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: EditableDropdownField(
            label: 'Hersteller',
            currentValue: value,
            options: const ['Hörmann', 'Schüco'],
            onChanged: (v) => value = v,
            enabled: false,
            onTakePhoto: () => cameraCalled = true,
          ),
        ),
      ));

      final textField = tester.widget<TextField>(find.byType(TextField));
      expect(textField.enabled, isFalse);

      final popup = tester.widget<PopupMenuButton<String>>(
          find.byType(PopupMenuButton<String>));
      expect(popup.enabled, isFalse);

      await tester.tap(find.byIcon(Icons.camera_alt));
      await tester.pump();
      expect(cameraCalled, isFalse);
    });
  });
}
