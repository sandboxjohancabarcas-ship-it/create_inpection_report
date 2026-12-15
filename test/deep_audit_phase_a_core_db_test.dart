import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/catalog_integrity_service.dart';
import 'package:wartungstool/services/customer_normalizer.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/utils/building_section_helper.dart';
import 'package:wartungstool/utils/date_format_helper.dart';
import 'package:wartungstool/utils/error_status_helper.dart';
import 'package:wartungstool/utils/inspection_year_utils.dart';
import 'package:wartungstool/utils/photo_name_helper.dart';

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

Door _makeDoor({
  String? doorAlias,
  String doorNumber = 'T1',
  String floor = 'EG',
  String roomNumber = '101',
  String roomDesignation = 'Flur',
}) {
  return Door.fromMap({
    'doorAlias': doorAlias,
    'doorNumber': doorNumber,
    'floor': floor,
    'roomNumber': roomNumber,
    'roomDesignation': roomDesignation,
  });
}

Window _makeWindow({
  String? windowAlias,
  String windowNumber = 'F1',
  String floor = 'EG',
}) {
  return Window.fromMap({
    'windowAlias': windowAlias,
    'windowNumber': windowNumber,
    'floor': floor,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('deep_audit_core_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    await DatabaseService.clearDatabase();
    await LocalDatabaseService.closeDb();
  });

  tearDown(() async {
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    if (tempDir.existsSync()) {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    }
  });

  group('Core Utils & Services Regressions', () {
    test('DateFormatHelper handles single-digit German dates & tryParseFlexible', () {
      expect(DateFormatHelper.formatDate('5.3.2026'), '05.03.2026');
      expect(DateFormatHelper.tryParseFlexible('2026-03-05'), DateTime(2026, 3, 5));
      expect(DateFormatHelper.tryParseFlexible('05.03.2026'), DateTime(2026, 3, 5));
      expect(DateFormatHelper.tryParseFlexible('5.3.26'), DateTime(2026, 3, 5));
      expect(DateFormatHelper.tryParseFlexible('not-a-date'), isNull);
    });

    test('BuildingSectionHelper ignores German preposition street names like Haus am Park', () {
      expect(BuildingSectionHelper.extractFromAddress('Haus am Park 12'), isEmpty);
      expect(BuildingSectionHelper.extractFromAddress('Haus der Wirtschaft'), isEmpty);
      expect(BuildingSectionHelper.extractFromAddress('Musterstr. 5, Haus B'), 'Haus B');
      expect(BuildingSectionHelper.extractFromAddress('Objekt Block 2'), 'Block 2');
    });

    test('PhotoNameHelper omits trailing dot & preserves commas inside local file paths', () {
      final noExt = PhotoNameHelper.formatPhotoName(
        doorAlias: 'A1',
        errorCode: '1.1',
        photoIndex: 1,
        extension: '',
      );
      expect(noExt.endsWith('.'), isFalse);

      final parts = PhotoNameHelper.splitAttachmentEntries(
        r'C:\Users\Max, Mustermann\photo1.jpg,data:image/jpeg;base64,AAAA',
      );
      expect(parts.length, 2);
      expect(parts[0], r'C:\Users\Max, Mustermann\photo1.jpg');
      expect(parts[1], 'data:image/jpeg;base64,AAAA');
    });

    test('InspectionYearUtils treats string truthy lock values as locked', () {
      expect(InspectionYearUtils.isInspectionLocked('1', '2026-05-01'), isTrue);
      expect(InspectionYearUtils.isInspectionLocked('true', '2026-05-01'), isTrue);
      expect(InspectionYearUtils.isInspectionLocked(0, '2026-05-01'), isFalse);
      expect(
        InspectionYearUtils.isEditable(
          isManagerMode: false,
          dateValue: '2026-05-01',
          isLocked: '1',
        ),
        isFalse,
      );
    });

    test('CustomerNormalizer sorts multi-level UG/OG/DG floors and natural door numbers', () {
      final dUg3 = _makeDoor(doorNumber: 'T1', floor: '3.UG', roomNumber: '1');
      final dUg1 = _makeDoor(doorNumber: 'T1', floor: '1.UG', roomNumber: '1');
      final dEg = _makeDoor(doorNumber: 'T1', floor: 'EG', roomNumber: '1');
      final dOg2 = _makeDoor(doorNumber: 'T2', floor: '2.OG', roomNumber: '1');
      final dOg10 = _makeDoor(doorNumber: 'T10', floor: '10.OG', roomNumber: '1');
      final dDg = _makeDoor(doorNumber: 'T1', floor: 'DG', roomNumber: '1');
      final list = [dDg, dOg10, dEg, dUg1, dUg3, dOg2]
        ..sort(CustomerNormalizer.compareDoors);
      expect(list.map((d) => d.floor).toList(),
          ['3.UG', '1.UG', 'EG', '2.OG', '10.OG', 'DG']);

      final d2 = _makeDoor(doorNumber: 'T2', floor: 'EG', roomNumber: '10');
      final d10 = _makeDoor(doorNumber: 'T10', floor: 'EG', roomNumber: '10');
      expect(CustomerNormalizer.compareDoors(d2, d10), lessThan(0));
    });

    test('ErrorStatusHelper handles Holzfenster notices and asset processing statuses', () {
      expect(ErrorStatusHelper.isAssetProcessed('Geprüft'), isTrue);
      expect(ErrorStatusHelper.isAssetProcessed('Inspected'), isTrue);
      expect(ErrorStatusHelper.isAssetProcessed('Pending'), isFalse);
      expect(ErrorStatusHelper.isAssetProcessed(''), isFalse);
      expect(
        ErrorStatusHelper.isNotice(
          errorCode: '20.5',
          category: 'Holzfenster',
          assetType: 'window',
        ),
        isTrue,
      );
      expect(
        ErrorStatusHelper.isNotice(
          errorCode: '20.5',
          category: 'Türblatt',
          assetType: 'door',
        ),
        isFalse,
      );
      expect(
        ErrorStatusHelper.isNotice(
          errorCode: '5.1',
          category: 'Anmerkung',
        ),
        isTrue,
      );
    });

    test('CatalogIntegrityService proposes RWA alphanumeric codes scoped by assetType', () {
      final catalog = [
        ErrorCatalog(
          code: 'RWA-FT-001',
          description: 'Feuertaster defekt',
          category: 'Feuertaster',
          assetType: 'rwa',
        ),
        ErrorCatalog(
          code: 'RWA-FT-003',
          description: 'Feuertaster Glas fehlt',
          category: 'Feuertaster',
          assetType: 'rwa',
        ),
        ErrorCatalog(
          code: '1.1',
          description: 'Tür Mangel',
          category: 'Feuertaster',
          assetType: 'door',
        ),
      ];
      final next = CatalogIntegrityService.proposeNextCodeForCategory(
        'Feuertaster',
        catalog,
        assetType: 'rwa',
      );
      expect(next, 'RWA-FT-004');
    });
  });

  group('Master & Local DB Integrity Regressions', () {
    test('clearDatabase succeeds cleanly including inspection_rwa_settings', () async {
      await DatabaseService.getDb();
      await DatabaseService.clearDatabase();
      final db = await DatabaseService.getDb();
      final tables = await db.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table' AND name='inspection_rwa_settings'");
      expect(tables, isNotEmpty);
    });

    test('insertDoor updates in-place by doorAlias without orphaning inspection_doors', () async {
      final inspId = await DatabaseService.insertInspection({
        'clientName': 'Kunde A',
        'jobNumber': '26-0001-AB',
        'date': '2026-03-01',
        'assetType': 'door',
      });
      final doorId1 = await DatabaseService.insertDoor(_makeDoor(
        doorAlias: 'ALIAS-001',
        doorNumber: 'T1',
        floor: 'EG',
        roomDesignation: 'Flur',
      ));
      await DatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': doorId1,
        'status': 'Inspected',
      });

      final doorId2 = await DatabaseService.insertDoor(_makeDoor(
        doorAlias: 'ALIAS-001',
        doorNumber: 'T1-NEU',
        floor: '1.OG',
        roomDesignation: 'Büro',
      ));
      expect(doorId2, equals(doorId1));

      final linked = await DatabaseService.getDoorsByInspectionIds([inspId]);
      expect(linked.length, 1);
      expect(linked.first.id, doorId1);
      expect(linked.first.doorNumber, 'T1-NEU');
    });

    test('deleteErrorCatalog refuses deletion when referenced by historical defects', () async {
      final errId = await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '99.1',
        description: 'Referenzierter Testfehler',
        category: 'Test',
        assetType: 'door',
      ));
      final inspId = await DatabaseService.insertInspection({
        'clientName': 'Kunde B',
        'jobNumber': '26-0002-AB',
        'date': '2026-03-01',
        'assetType': 'door',
      });
      final doorId = await DatabaseService.insertDoor(_makeDoor(
        doorAlias: 'REF-001',
        doorNumber: 'T1',
      ));
      final jdId = await DatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': doorId,
        'status': 'Inspected',
      });
      await DatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: jdId,
        errorId: errId,
        errorCode: '99.1',
        quantity: 1,
        severity: 'medium',
        notes: '',
      ));

      await expectLater(
        DatabaseService.deleteErrorCatalog(errId),
        throwsA(isA<StateError>()),
      );
    });

    test('insertErrorCatalog remaps errorCode on code edit & approveAndRemapPendingError does not corrupt official defects', () async {
      final officialId = await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.10',
        description: 'Offizieller Fehler',
        category: 'Türblatt',
        assetType: 'door',
        status: 'Approved',
      ));
      final pendingId = await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.10-P',
        description: 'Provisorischer Fehler',
        category: 'Türblatt',
        assetType: 'door',
        status: 'Pending',
      ));

      final inspId = await DatabaseService.insertInspection({
        'clientName': 'Kunde C',
        'jobNumber': '26-0003-AB',
        'date': '2026-03-01',
        'assetType': 'door',
      });
      final doorId = await DatabaseService.insertDoor(_makeDoor(
        doorAlias: 'MAP-001',
        doorNumber: 'T1',
      ));
      final jdId = await DatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': doorId,
        'status': 'Inspected',
      });
      await DatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: jdId,
        errorId: officialId,
        errorCode: '1.10',
        quantity: 1,
        severity: 'medium',
        notes: '',
      ));
      await DatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: jdId,
        errorId: pendingId,
        errorCode: '1.10-P',
        quantity: 1,
        severity: 'medium',
        notes: '',
      ));

      // Approve pending with new code 1.11
      await DatabaseService.approveAndRemapPendingError(
        ErrorCatalog(
          errorId: pendingId,
          code: '1.11',
          description: 'Provisorischer Fehler',
          category: 'Türblatt',
          assetType: 'door',
          status: 'Approved',
        ),
        oldCode: '1.10-P',
        oldErrorId: pendingId,
      );

      // Edit official code 1.10 -> 1.12
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        errorId: officialId,
        code: '1.12',
        description: 'Offizieller Fehler',
        category: 'Türblatt',
        assetType: 'door',
        status: 'Approved',
      ));

      final db = await DatabaseService.getDb();
      final rows = await db.query('inspection_door_errors',
          where: 'inspectionDoorId = ?', whereArgs: [jdId]);
      final byId = {for (final r in rows) r['errorId'] as int: r['errorCode']};
      expect(byId[officialId], '1.12');
      expect(byId[pendingId], '1.11');
    });

    test('importAndMergePackage respects locked inspections, never auto-consolidates Reparatur, and keeps orderTypes separate', () async {
      // Seed Master with a locked Wartung inspection
      final masterInspId = await DatabaseService.insertInspection({
        'clientName': 'Kunde Lock',
        'jobNumber': '26-1000-AB',
        'projectNumber': 'P-100',
        'date': '2026-03-10',
        'orderType': 'Wartung',
        'assetType': 'door',
        'isLocked': 1,
        'craftnoteProjectId': 'cn-proj-1',
        'craftnoteSyncStatus': 'synced',
      });
      final doorId = await DatabaseService.insertDoor(_makeDoor(
        doorAlias: 'LOCK-D1',
        doorNumber: 'T1',
        roomDesignation: 'Originalraum',
      ));
      await DatabaseService.insertInspectionDoor({
        'inspectionId': masterInspId,
        'doorId': doorId,
        'status': 'Inspected',
        'notes': 'Original-Notiz',
      });

      final pkgPath = p.join(tempDir.path, 'pkg_lock_test.db');
      final pkgDb = await databaseFactory.openDatabase(pkgPath);
      await pkgDb.execute('''
        CREATE TABLE inspections (
          inspectionId INTEGER PRIMARY KEY AUTOINCREMENT,
          clientName TEXT, objectAddress TEXT, buildingSection TEXT,
          jobNumber TEXT, projectNumber TEXT, orderType TEXT, assetType TEXT,
          repairDate TEXT, date TEXT, contactPerson TEXT, inspectorName TEXT,
          isLocked INTEGER DEFAULT 0
        )
      ''');
      await pkgDb.execute('''
        CREATE TABLE doors (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          doorAlias TEXT, provisionalAlias TEXT, doorNumber TEXT,
          floor TEXT, roomNumber TEXT, roomDesignation TEXT, doorType TEXT
        )
      ''');
      await pkgDb.execute('''
        CREATE TABLE inspection_doors (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          inspectionId INTEGER, doorId INTEGER, status TEXT, notes TEXT, attachments TEXT
        )
      ''');
      await pkgDb.execute('''
        CREATE TABLE inspection_door_errors (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          inspectionDoorId INTEGER, errorId INTEGER, errorCode TEXT,
          quantity INTEGER, severity TEXT, notes TEXT, resolutionStatus TEXT, attachments TEXT
        )
      ''');
      await pkgDb.execute('''
        CREATE TABLE error_catalog (
          errorId INTEGER PRIMARY KEY AUTOINCREMENT,
          code TEXT, description TEXT, category TEXT, severity TEXT,
          recommendation TEXT, normReference TEXT, status TEXT, assetType TEXT
        )
      ''');

      await pkgDb.insert('inspections', {
        'inspectionId': 1,
        'clientName': 'MUTATED CLIENT',
        'jobNumber': '26-1000-AB',
        'projectNumber': 'P-100',
        'date': '2026-03-10',
        'orderType': 'Wartung',
        'assetType': 'door',
        'isLocked': 0,
      });
      await pkgDb.insert('inspections', {
        'inspectionId': 2,
        'clientName': 'Kunde Lock',
        'jobNumber': '26-1000-AB',
        'projectNumber': 'P-100',
        'date': '2026-03-20',
        'orderType': 'Reparatur',
        'assetType': 'door',
        'isLocked': 0,
      });
      await pkgDb.insert('doors', {
        'id': 1,
        'doorAlias': 'LOCK-D1',
        'doorNumber': 'T1',
        'roomDesignation': 'GEÄNDERTER RAUM',
      });
      await pkgDb.insert('inspection_doors', {
        'id': 1,
        'inspectionId': 1,
        'doorId': 1,
        'status': 'Defective',
        'notes': 'ÜBERSCHRIEBEN',
      });
      await pkgDb.insert('inspection_doors', {
        'id': 2,
        'inspectionId': 2,
        'doorId': 1,
        'status': 'Inspected',
        'notes': 'Repariert',
      });
      await pkgDb.close();

      await DatabaseService.importAndMergePackage(pkgPath);

      final db = await DatabaseService.getDb();
      final allInsps = await db.query('inspections',
          where: 'jobNumber = ?', whereArgs: ['26-1000-AB']);
      // Must have BOTH Wartung and Reparatur — neither overwritten nor auto-consolidated to Erledigt!
      expect(allInsps.length, 2);
      final wartung = allInsps.firstWhere((r) => r['orderType'] == 'Wartung');
      final reparatur =
          allInsps.firstWhere((r) => r['orderType'] == 'Reparatur');
      expect(wartung['clientName'], 'Kunde Lock');
      expect(wartung['craftnoteProjectId'], 'cn-proj-1');
      expect(reparatur['orderType'], 'Reparatur');

      // Locked Wartung junction must remain intact
      final jRows = await db.query('inspection_doors',
          where: 'inspectionId = ?', whereArgs: [masterInspId]);
      expect(jRows.first['notes'], 'Original-Notiz');
    });

    test('exportDoorsPackage prunes unrelated doors from exported package', () async {
      final inspId = await DatabaseService.insertInspection({
        'clientName': 'Export Kunde',
        'jobNumber': '26-3000-AB',
        'date': '2026-03-01',
        'assetType': 'door',
      });
      final d1 = await DatabaseService.insertDoor(_makeDoor(
        doorAlias: 'EXP-1',
        doorNumber: 'T1',
      ));
      final d2 = await DatabaseService.insertDoor(_makeDoor(
        doorAlias: 'EXP-2',
        doorNumber: 'T2',
      ));
      await DatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': d1,
        'status': 'Inspected',
      });
      await DatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': d2,
        'status': 'Inspected',
      });

      final outPath = p.join(tempDir.path, 'exported_single_door.db');
      await DatabaseService.exportDoorsPackage([d1], destinationPath: outPath);

      final exported = await databaseFactory.openDatabase(outPath);
      final rows = await exported.query('doors');
      await exported.close();
      expect(rows.length, 1);
      expect(rows.first['doorAlias'], 'EXP-1');
    });

    test('LocalDatabaseService safely reads >2.5MB attachments via chunked queries', () async {
      final inspId = await LocalDatabaseService.insertInspection({
        'clientName': 'Chunk Kunde',
        'jobNumber': '26-2000-AB',
        'date': '2026-03-01',
        'assetType': 'window',
      });
      final winId = await LocalDatabaseService.insertWindow(_makeWindow(
        windowAlias: 'WIN-BIG-1',
        windowNumber: 'F1',
      ));
      final hugeAttachment = 'data:image/jpeg;base64,${'A' * (2600 * 1024)}';
      await LocalDatabaseService.insertInspectionWindow({
        'inspectionId': inspId,
        'windowId': winId,
        'status': 'Inspected',
        'attachments': hugeAttachment,
      });

      final rows = await LocalDatabaseService.getInspectionWindowsByInspectionId(
          inspId);
      expect(rows.length, 1);
      expect((rows.first['attachments'] as String).length, hugeAttachment.length);
    });
  });
}
