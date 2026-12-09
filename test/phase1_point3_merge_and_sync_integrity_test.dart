import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite/sqflite.dart' show Sqflite;
import 'package:sqflite_common/sqflite_logger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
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

/// Records any SQLite query whose returned row exceeds Android's hard 2 MB
/// CursorWindow ceiling (which crashes on Android with SQLiteBlobTooBigException).
void _recordOversizedCursorWindowRows(
  Object? result,
  String contextLabel,
  List<String> violations,
) {
  const int maxRowBytes = 2 * 1024 * 1024; // Android 2 MB CursorWindow limit
  int measureRow(Iterable<Object?> values) {
    int size = 0;
    for (final v in values) {
      if (v is String) {
        size += v.length;
      } else if (v is List<int>) {
        size += v.length;
      }
    }
    return size;
  }

  if (result is Map && result['rows'] is List) {
    for (final row in (result['rows'] as List)) {
      if (row is List) {
        final size = measureRow(row);
        if (size > maxRowBytes) {
          violations.add('$contextLabel returned $size bytes (> 2 MB CursorWindow limit)');
        }
      }
    }
  } else if (result is List) {
    for (final row in result) {
      if (row is Map) {
        final size = measureRow(row.values);
        if (size > maxRowBytes) {
          violations.add('$contextLabel returned $size bytes (> 2 MB CursorWindow limit)');
        }
      }
    }
  }
}

DatabaseFactory _createAndroidCursorWindowFactory(
  List<String> violations,
  void Function() onQueryObserved,
) {
  return SqfliteDatabaseFactoryLogger(
    databaseFactoryFfi,
    options: SqfliteLoggerOptions(
      type: SqfliteDatabaseFactoryLoggerType.all,
      log: (event) {
        if (event is SqfliteLoggerInvokeEvent && event.method == 'query') {
          onQueryObserved();
          final sql = (event.arguments is Map)
              ? (event.arguments as Map)['sql']?.toString() ?? 'query'
              : 'query';
          _recordOversizedCursorWindowRows(event.result, sql, violations);
        } else if (event is SqfliteLoggerSqlEvent) {
          onQueryObserved();
          _recordOversizedCursorWindowRows(
              event.result, event.sql ?? 'sql', violations);
        }
      },
    ),
  );
}

Door _makeDoor({
  required String alias,
  String? provisionalAlias,
  required String number,
  String manufacturer = 'Hörmann',
  String notes = '',
  bool escapeRouteSituation = false,
  bool escapeDirectionRespected = true,
  bool escapeRouteSignage = false,
}) {
  return Door(
    id: null,
    pos: 1,
    doorAlias: alias,
    provisionalAlias: provisionalAlias,
    doorNumber: number,
    floor: 'EG',
    roomNumber: '01',
    roomDesignation: 'Flur',
    doorType: 'T30-1',
    wingCount: 1,
    material: 'Stahl',
    manufacturer: manufacturer,
    dinConfiguration: 'DIN L',
    closerType: 'TS 93',
    closingSequenceSystem: 'Nein',
    lockDimensions: 'PZ 72/65',
    closerOnHingeSide: true,
    closerOnOppositeSide: false,
    lintelHeightInsideOver1m: false,
    escapeDoorControl: 'Nein',
    accessControl: 'Nein',
    escapeRouteSituation: escapeRouteSituation,
    escapeRouteSignage: escapeRouteSignage,
    blindCylinder: false,
    pzCylinder: true,
    fittingType: 'Drücker',
    panicFunction: 'Nein',
    escapeDirectionRespected: escapeDirectionRespected,
    fullPanicStandWing: false,
    doorFunctionOK: true,
    notes: notes,
  );
}

/// Phase 1 — Point 3 (C1, C4, C5, C6, C7, C8, C9, C10, C11):
/// Comprehensive failing test suite for Master/Local DB sync & merge integrity.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    databaseFactory = databaseFactoryFfi;
    tempDir = Directory.systemTemp.createTempSync('phase1_p3_sync_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    await DatabaseService.clearDatabase();
    final mdb = await DatabaseService.getDb();
    await mdb.delete('inspection_rwa_errors');
    await mdb.delete('inspection_rwa_settings');
    await mdb.delete('inspection_rwa');
    await mdb.delete('rwa_systems');
    await mdb.delete('error_catalog');

    await LocalDatabaseService.closeDb();
    final ldb = await LocalDatabaseService.getDb();
    await ldb.delete('inspection_door_errors');
    await ldb.delete('inspection_doors');
    await ldb.delete('inspection_window_errors');
    await ldb.delete('inspection_windows');
    await ldb.delete('inspection_rwa_errors');
    await ldb.delete('inspection_rwa_settings');
    await ldb.delete('inspection_rwa');
    await ldb.delete('inspections');
    await ldb.delete('doors');
    await ldb.delete('windows');
    await ldb.delete('rwa_systems');
    await ldb.delete('error_catalog');
  });

  tearDown(() async {
    databaseFactory = databaseFactoryFfi;
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Phase 1 Point 3: Cross-Client Merge & Sync Integrity', () {
    test(
        '[P1-3.1 / C1] importAndMergePackage must NOT overwrite Client A door when Client B introduces a new door with the same doorNumber',
        () async {
      // Description:
      // Master DB holds Client A's door (alias '000100-1-EG-01', doorNumber '01',
      // manufacturer 'Hörmann'). An incoming inspector package belongs to Client B
      // and introduces a NEW door (alias '000999-1-EG-01', doorNumber '01',
      // manufacturer 'Schüco').
      //
      // Expected Result:
      // Client A's door remains completely untouched (alias '000100-1-EG-01',
      // manufacturer 'Hörmann'), and Client B's door is inserted as a separate
      // master door (total master doors == 2).
      final inspA = await DatabaseService.insertInspection({
        'clientName': 'Kunde A GmbH',
        'objectAddress': 'A-Weg 1',
        'date': '2026-12-01',
        'jobNumber': '26-10001-AB',
        'projectNumber': 'P-000100',
        'assetType': 'door',
      });
      final doorAId = await DatabaseService.insertDoor(_makeDoor(
        alias: '000100-1-EG-01',
        number: '01',
        manufacturer: 'Hörmann',
      ));
      await DatabaseService.insertInspectionDoor({
        'inspectionId': inspA,
        'doorId': doorAId,
        'status': 'Inspected',
      });

      // Build package for Client B in Local DB
      final pkgInspB = await LocalDatabaseService.insertInspection({
        'clientName': 'Kunde B AG',
        'objectAddress': 'B-Allee 99',
        'date': '2026-12-08',
        'jobNumber': '26-99999-AB',
        'projectNumber': 'P-000999',
        'assetType': 'door',
      });
      final pkgDoorB = await LocalDatabaseService.insertDoor(_makeDoor(
        alias: '000999-1-EG-01',
        number: '01',
        manufacturer: 'Schüco',
      ));
      await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': pkgInspB,
        'doorId': pkgDoorB,
        'status': 'Inspected',
      });

      final pkgPath = p.join(tempDir.path, 'client_b_pkg.db');
      await LocalDatabaseService.exportWorkingDb(pkgPath);

      await DatabaseService.importAndMergePackage(pkgPath);

      final allDoors = await DatabaseService.getAllDoors();
      expect(allDoors.length, equals(2),
          reason: 'C1: Client B door overwrote Client A door instead of inserting a second door');

      final clientADoor = await DatabaseService.getDoorByAlias('000100-1-EG-01');
      final clientBDoor = await DatabaseService.getDoorByAlias('000999-1-EG-01');
      expect(clientADoor, isNotNull,
          reason: 'C1: Client A door alias was overwritten');
      expect(clientADoor!.manufacturer, equals('Hörmann'),
          reason: 'C1: Client A door manufacturer was corrupted');
      expect(clientBDoor, isNotNull);
      expect(clientBDoor!.manufacturer, equals('Schüco'));
    });

    test(
        '[P1-3.2 / C1] importAndMergePackage matches existing Master door via incoming provisionalAlias after barcode scan',
        () async {
      // Description:
      // Master DB contains a door with doorAlias = '000100-1-EG-05' and doorNumber = 'T-05'.
      // On site, the technician scans a physical barcode: doorAlias becomes 'BC-SCAN-999'
      // and the old alias is preserved in provisionalAlias = '000100-1-EG-05' (with
      // doorNumber edited to 'T-05A').
      //
      // Expected Result:
      // Master DB recognizes the door via incoming provisionalAlias and updates the
      // existing row in place (total doors == 1, doorAlias == 'BC-SCAN-999').
      final inspId = await DatabaseService.insertInspection({
        'clientName': 'Barcode Kunde',
        'objectAddress': 'Scanstr 1',
        'date': '2026-12-08',
        'jobNumber': '26-20001-AB',
        'projectNumber': 'P-000200',
        'assetType': 'door',
      });
      final masterDoorId = await DatabaseService.insertDoor(_makeDoor(
        alias: '000100-1-EG-05',
        number: 'T-05',
      ));
      await DatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': masterDoorId,
        'status': 'Pending',
      });

      final pkgInsp = await LocalDatabaseService.insertInspection({
        'clientName': 'Barcode Kunde',
        'objectAddress': 'Scanstr 1',
        'date': '2026-12-08',
        'jobNumber': '26-20001-AB',
        'projectNumber': 'P-000200',
        'assetType': 'door',
      });
      final pkgDoor = await LocalDatabaseService.insertDoor(_makeDoor(
        alias: 'BC-SCAN-999',
        provisionalAlias: '000100-1-EG-05',
        number: 'T-05A',
      ));
      await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': pkgInsp,
        'doorId': pkgDoor,
        'status': 'Inspected',
      });

      final pkgPath = p.join(tempDir.path, 'barcode_scan_pkg.db');
      await LocalDatabaseService.exportWorkingDb(pkgPath);

      await DatabaseService.importAndMergePackage(pkgPath);

      final allDoors = await DatabaseService.getAllDoors();
      expect(allDoors.length, equals(1),
          reason:
              'C1: Master merge did not check incoming provisionalAlias and created a duplicate door');
      expect(allDoors.single.doorAlias, equals('BC-SCAN-999'));
      expect(allDoors.single.provisionalAlias, equals('000100-1-EG-05'));
    });

    test(
        '[P1-3.3 / C4] LocalDatabaseService.downloadJobPackage remaps errorId for Window and RWA errors to local catalog IDs',
        () async {
      // Description:
      // Local DB already has Window ('W-1') at errorId=1 and RWA ('RWA-1') at errorId=2.
      // Master DB has 5 Door catalog entries first (errorIds 1..5), followed by
      // Window ('W-1') at errorId=6 and RWA ('RWA-1') at errorId=7.
      // Runs LocalDatabaseService.downloadJobPackage() for a Window inspection and
      // an RWA inspection referencing Master errorIds 6 and 7.
      //
      // Expected Result:
      // In Local DB, inspection_window_errors.errorId resolves to local errorId=1
      // ('W-1', window) and inspection_rwa_errors.errorId resolves to local errorId=2
      // ('RWA-1', rwa) — NOT stale Master IDs 6 and 7.
      final localWinCatId = await LocalDatabaseService.insertErrorCatalog(
        ErrorCatalog(
          code: 'W-1',
          description: 'Fensterdichtung defekt',
          category: 'Dichtung',
          assetType: 'window',
          status: 'Approved',
        ),
      );
      final localRwaCatId = await LocalDatabaseService.insertErrorCatalog(
        ErrorCatalog(
          code: 'RWA-1',
          description: 'Akku tauschen',
          category: 'Notstrom',
          assetType: 'rwa',
          status: 'Approved',
        ),
      );

      // Populate Master DB so Window & RWA catalog entries get DIFFERENT errorIds
      for (int i = 1; i <= 5; i++) {
        await DatabaseService.insertErrorCatalog(ErrorCatalog(
          code: 'D-$i',
          description: 'Türfehler $i',
          category: 'Tür',
          assetType: 'door',
          status: 'Approved',
        ));
      }
      final masterWinCatId = await DatabaseService.insertErrorCatalog(
        ErrorCatalog(
          code: 'W-1',
          description: 'Fensterdichtung defekt',
          category: 'Dichtung',
          assetType: 'window',
          status: 'Approved',
        ),
      );
      final masterRwaCatId = await DatabaseService.insertErrorCatalog(
        ErrorCatalog(
          code: 'RWA-1',
          description: 'Akku tauschen',
          category: 'Notstrom',
          assetType: 'rwa',
          status: 'Approved',
        ),
      );
      expect(masterWinCatId, isNot(equals(localWinCatId)));
      expect(masterRwaCatId, isNot(equals(localRwaCatId)));

      // Create Window inspection & defect in Master DB
      final winInspId = await DatabaseService.insertInspection({
        'clientName': 'Fenster Kunde',
        'objectAddress': 'Fensterweg 1',
        'date': '2026-12-08',
        'jobNumber': '26-WIN-01',
        'assetType': 'window',
      });
      final winId = await DatabaseService.insertWindow(Window(
        windowAlias: 'WIN-001',
        windowNumber: 'F-01',
        floor: 'EG',
        roomNumber: '101',
        roomDesignation: 'Büro',
        windowType: 'DKL',
        material: 'Holz',
        fittings: 'Schüco',
        wingDimensions: '1200x900',
        windowFunctionOK: false,
      ));
      final winJuncId = await DatabaseService.insertInspectionWindow({
        'inspectionId': winInspId,
        'windowId': winId,
        'status': 'Pending',
      });
      await DatabaseService.insertInspectionWindowError(InspectionWindowError(
        inspectionWindowId: winJuncId,
        errorId: masterWinCatId,
        errorCode: 'W-1',
        quantity: 1,
        severity: 'high',
        notes: 'Fenstermangel',
      ));

      // Create RWA inspection & defect in Master DB
      final rwaInspId = await DatabaseService.insertInspection({
        'clientName': 'RWA Kunde',
        'objectAddress': 'RWA-Weg 1',
        'date': '2026-12-08',
        'jobNumber': '26-RWA-01',
        'assetType': 'rwa',
      });
      final rwaId = await DatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'RWA-001',
        projectNumber: 'P-RWA',
        systemType: 'elektrisch',
        objectAddress: 'RWA-Weg 1',
      ));
      final rwaJuncId = await DatabaseService.insertInspectionRwa({
        'inspectionId': rwaInspId,
        'rwaSystemId': rwaId,
        'status': 'Pending',
      });
      await DatabaseService.insertInspectionRwaError(InspectionRwaError(
        inspectionRwaId: rwaJuncId,
        errorId: masterRwaCatId,
        errorCode: 'RWA-1',
        settingName: 'Notstrom',
        quantity: 1,
        severity: 'high',
        notes: 'RWA-Mangel',
      ));

      await LocalDatabaseService.downloadJobPackage(
          inspectionIds: [winInspId, rwaInspId]);

      final ldb = await LocalDatabaseService.getDb();
      final localWinErrs = await ldb.query('inspection_window_errors');
      final localRwaErrs = await ldb.query('inspection_rwa_errors');

      expect(localWinErrs.single['errorId'], equals(localWinCatId),
          reason:
              'C4: Window errorId was not remapped to local catalog ID after downloadJobPackage');
      expect(localRwaErrs.single['errorId'], equals(localRwaCatId),
          reason:
              'C4: RWA errorId was not remapped to local catalog ID after downloadJobPackage');
    });

    test(
        '[P1-3.4 / C5] LocalDatabaseService.importAndMergePackage reads >2 MB attachments in chunks without triggering Android CursorWindow crash',
        () async {
      // Description:
      // Creates a .db package with a 2.5 MB base64 attachment on Door, Window, and
      // RWA error rows. Then enables the Android 2 MB CursorWindow simulator on
      // databaseFactory and calls LocalDatabaseService.importAndMergePackage(pkgPath).
      //
      // Expected Result:
      // Import succeeds without throwing SQLiteBlobTooBigException (by reading
      // attachments in <=1 MB SUBSTR chunks instead of bare SELECT *) and preserves
      // all 2.5 MB attachment payloads verbatim in Local DB.
      final largePayload = 'A' * (2500 * 1024); // 2.5 MB (> 2 MB Android limit)

      final dInsp = await LocalDatabaseService.insertInspection({
        'clientName': 'Foto Kunde',
        'objectAddress': 'Fotoweg 1',
        'date': '2026-12-08',
        'jobNumber': '26-PHOTO-D',
        'assetType': 'door',
      });
      final dId = await LocalDatabaseService.insertDoor(
          _makeDoor(alias: 'PHOTO-D-1', number: 'T-1'));
      final dJunc = await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': dInsp,
        'doorId': dId,
        'status': 'Inspected',
      });
      await LocalDatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: dJunc,
        errorCode: '1.1',
        quantity: 1,
        severity: 'high',
        notes: 'Großes Foto Tür',
        attachments: largePayload,
      ));

      final wInsp = await LocalDatabaseService.insertInspection({
        'clientName': 'Foto Kunde',
        'objectAddress': 'Fotoweg 1',
        'date': '2026-12-08',
        'jobNumber': '26-PHOTO-W',
        'assetType': 'window',
      });
      final wId = await LocalDatabaseService.insertWindow(Window(
        windowAlias: 'PHOTO-W-1',
        windowNumber: 'F-1',
        floor: 'EG',
        roomNumber: '01',
        roomDesignation: 'Büro',
        windowType: 'DKL',
        material: 'Holz',
        fittings: 'Schüco',
        wingDimensions: '1000x1000',
        windowFunctionOK: false,
      ));
      final wJunc = await LocalDatabaseService.insertInspectionWindow({
        'inspectionId': wInsp,
        'windowId': wId,
        'status': 'Inspected',
      });
      await LocalDatabaseService.insertInspectionWindowError(
          InspectionWindowError(
        inspectionWindowId: wJunc,
        errorCode: 'W-1',
        quantity: 1,
        severity: 'high',
        notes: 'Großes Foto Fenster',
        attachments: largePayload,
      ));

      final rInsp = await LocalDatabaseService.insertInspection({
        'clientName': 'Foto Kunde',
        'objectAddress': 'Fotoweg 1',
        'date': '2026-12-08',
        'jobNumber': '26-PHOTO-R',
        'assetType': 'rwa',
      });
      final rId = await LocalDatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'PHOTO-R-1',
        projectNumber: 'P-PHOTO',
        systemType: 'elektrisch',
        objectAddress: 'Fotoweg 1',
      ));
      final rJunc = await LocalDatabaseService.insertInspectionRwa({
        'inspectionId': rInsp,
        'rwaSystemId': rId,
        'status': 'Defects',
      });
      await LocalDatabaseService.insertInspectionRwaError(InspectionRwaError(
        inspectionRwaId: rJunc,
        errorCode: 'RWA-1',
        settingName: 'Zentrale',
        quantity: 1,
        severity: 'high',
        notes: 'Großes Foto RWA',
        attachments: largePayload,
      ));

      final pkgPath = p.join(tempDir.path, 'large_blob_pkg.db');
      await LocalDatabaseService.exportWorkingDb(pkgPath);

      // Reset local working DB and enable Android 2 MB CursorWindow enforcement
      await LocalDatabaseService.closeDb();
      final workingPath = await LocalDatabaseService.getWorkingDbPath();
      if (File(workingPath).existsSync()) File(workingPath).deleteSync();

      final cursorWindowViolations = <String>[];
      int observedQueries = 0;
      databaseFactory = _createAndroidCursorWindowFactory(
        cursorWindowViolations,
        () => observedQueries++,
      );

      final report = await LocalDatabaseService.importAndMergePackage(pkgPath);
      expect(
        observedQueries,
        greaterThan(0),
        reason:
            'C5: LocalDatabaseService.importAndMergePackage overwrote databaseFactory (line 4679) '
            'and ran bare unchunked packageDb.query("inspection_*_errors") queries without CursorWindow chunking',
      );
      expect(
        cursorWindowViolations,
        isEmpty,
        reason:
            'C5: LocalDatabaseService.importAndMergePackage executed bulk queries returning >2 MB rows '
            '(crashes Android CursorWindow): ${cursorWindowViolations.join("; ")}',
      );
      expect(report.newInspectionsCount, equals(3),
          reason: 'C5: All 3 inspections with >2 MB photos must import cleanly');

      // Verify payloads intact (disable cursor cap for direct length check)
      databaseFactory = databaseFactoryFfi;
      await LocalDatabaseService.closeDb();
      final ldb = await LocalDatabaseService.getDb();
      final dLen = Sqflite.firstIntValue(await ldb.rawQuery(
          'SELECT LENGTH(attachments) FROM inspection_door_errors LIMIT 1'));
      final wLen = Sqflite.firstIntValue(await ldb.rawQuery(
          'SELECT LENGTH(attachments) FROM inspection_window_errors LIMIT 1'));
      final rLen = Sqflite.firstIntValue(await ldb.rawQuery(
          'SELECT LENGTH(attachments) FROM inspection_rwa_errors LIMIT 1'));
      expect(dLen, equals(largePayload.length));
      expect(wLen, equals(largePayload.length));
      expect(rLen, equals(largePayload.length));
    });

    test(
        '[P1-3.5 / C6] Master doors.notes survives Export -> Import sync without being clobbered by empty inspection_doors.notes',
        () async {
      // Description:
      // Inserts a Master Door with permanent doors.notes = 'Permanente Stammdaten-Notiz'
      // and links it to an inspection with inspection_doors.notes = ''.
      // Downloads the job package to Local DB, exports it, and merges it back into
      // Master DB.
      //
      // Expected Result:
      // Master doors.notes remains 'Permanente Stammdaten-Notiz' after the full
      // export -> import round-trip.
      final inspId = await DatabaseService.insertInspection({
        'clientName': 'Notiz Kunde',
        'objectAddress': 'Notizweg 7',
        'date': '2026-12-08',
        'jobNumber': '26-NOTES-01',
        'assetType': 'door',
      });
      final doorId = await DatabaseService.insertDoor(_makeDoor(
        alias: 'NOTES-DOOR-01',
        number: 'T-07',
        notes: 'Permanente Stammdaten-Notiz',
      ));
      await DatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': doorId,
        'status': 'Pending',
        'notes': '', // Empty per-inspection note!
      });

      await LocalDatabaseService.downloadJobPackage(inspectionIds: [inspId]);
      final pkgPath = p.join(tempDir.path, 'notes_roundtrip.db');
      await LocalDatabaseService.exportWorkingDb(pkgPath);

      await DatabaseService.importAndMergePackage(pkgPath);

      final masterDoor = await DatabaseService.getDoorByAlias('NOTES-DOOR-01');
      expect(masterDoor, isNotNull);
      expect(
        masterDoor!.notes,
        equals('Permanente Stammdaten-Notiz'),
        reason:
            'C6: getDoorsByInspectionIds aliased inspection_doors.notes AS notes and clobbered permanent doors.notes',
      );
    });

    test(
        '[P1-3.6 / C7] InspectionDoor, InspectionWindow, and InspectionRwa .fromMap() preserve base64 data-URI attachments containing internal commas',
        () {
      // Description:
      // Calls fromMap() on InspectionDoor, InspectionWindow, and InspectionRwa with
      // two comma-separated data-URI base64 images (`data:image/jpeg;base64,...`).
      //
      // Expected Result:
      // Each model deserializes exactly 2 intact data URIs instead of splitting on
      // the internal comma after `base64,` into 4 corrupted fragments.
      const img1 = 'data:image/jpeg;base64,/9j/4AAQSkZJRg==';
      const img2 = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUg==';
      const combined = '$img1,$img2';

      final doorJunc = InspectionDoor.fromMap({
        'id': 1,
        'inspectionId': 1,
        'doorId': 1,
        'status': 'Inspected',
        'attachments': combined,
      });
      final winJunc = InspectionWindow.fromMap({
        'id': 1,
        'inspectionId': 1,
        'windowId': 1,
        'status': 'Inspected',
        'attachments': combined,
      });
      final rwaJunc = InspectionRwa.fromMap({
        'id': 1,
        'inspectionId': 1,
        'rwaSystemId': 1,
        'status': 'Completed',
        'attachments': combined,
      });

      expect(doorJunc.attachments, equals([img1, img2]),
          reason: 'C7: InspectionDoor.fromMap corrupted data-URI attachments');
      expect(winJunc.attachments, equals([img1, img2]),
          reason: 'C7: InspectionWindow.fromMap corrupted data-URI attachments');
      expect(rwaJunc.attachments, equals([img1, img2]),
          reason: 'C7: InspectionRwa.fromMap corrupted data-URI attachments');
    });

    test(
        '[P1-3.7 / C8] Master importAndMergePackage must never store errorId = 0 when catalog INSERT OR IGNORE collides',
        () async {
      // Description:
      // Creates a legacy-shaped package DB where an error_catalog row has status=NULL
      // (a legacy ALTER TABLE column without NOT NULL), causing Master DB's
      // `INSERT OR IGNORE INTO error_catalog` (where status is NOT NULL) to return 0.
      // Imports that package into Master DB where the error references that catalog row.
      //
      // Expected Result:
      // Master importAndMergePackage must sanitize/handle the catalog insert so no
      // defect row in inspection_door_errors is ever persisted with errorId == 0.
      final pkgPath = p.join(tempDir.path, 'legacy_null_status_catalog.db');
      final pkgDb = await databaseFactoryFfi.openDatabase(
        pkgPath,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, v) async {
            await db.execute('''
              CREATE TABLE inspections (
                inspectionId INTEGER PRIMARY KEY AUTOINCREMENT,
                clientName TEXT, objectAddress TEXT, date TEXT,
                jobNumber TEXT, assetType TEXT
              )
            ''');
            await db.execute('''
              CREATE TABLE doors (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                pos INTEGER, doorAlias TEXT, doorNumber TEXT,
                floor TEXT, roomNumber TEXT, roomDesignation TEXT,
                doorType TEXT, wingCount INTEGER, material TEXT,
                manufacturer TEXT, dinConfiguration TEXT, closerType TEXT,
                closingSequenceSystem TEXT, lockDimensions TEXT,
                closerOnHingeSide INTEGER, closerOnOppositeSide INTEGER,
                lintelHeightInsideOver1m INTEGER, escapeDoorControl TEXT,
                accessControl TEXT, escapeRouteSituation INTEGER,
                escapeRouteSignage INTEGER, blindCylinder INTEGER,
                pzCylinder INTEGER, fittingType TEXT, panicFunction TEXT,
                escapeDirectionRespected INTEGER, fullPanicStandWing INTEGER,
                doorFunctionOK INTEGER
              )
            ''');
            await db.execute('''
              CREATE TABLE inspection_doors (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                inspectionId INTEGER, doorId INTEGER, status TEXT, notes TEXT
              )
            ''');
            await db.execute('''
              CREATE TABLE error_catalog (
                errorId INTEGER PRIMARY KEY AUTOINCREMENT,
                code TEXT, description TEXT, category TEXT,
                status TEXT, assetType TEXT
              )
            ''');
            await db.execute('''
              CREATE TABLE inspection_door_errors (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                inspectionDoorId INTEGER, errorId INTEGER, errorCode TEXT,
                quantity INTEGER, severity TEXT, notes TEXT,
                resolutionStatus TEXT, attachments TEXT
              )
            ''');
          },
        ),
      );

      final pCatId = await pkgDb.insert('error_catalog', {
        'code': '99.1',
        'description': 'Legacy Katalogeintrag',
        'category': 'Sonstiges',
        'status': null, // Triggers NOT NULL conflict on Master INSERT OR IGNORE -> returns 0!
        'assetType': 'door',
      });
      final pInspId = await pkgDb.insert('inspections', {
        'clientName': 'Legacy Kunde',
        'objectAddress': 'Altweg 1',
        'date': '2026-12-08',
        'jobNumber': '26-LEG-01',
        'assetType': 'door',
      });
      final pDoorId = await pkgDb.insert('doors', {
        'pos': 1,
        'doorAlias': 'LEG-DOOR-01',
        'doorNumber': 'T-01',
        'floor': 'EG',
        'roomNumber': '01',
        'roomDesignation': 'Flur',
        'doorType': 'T30-1',
        'wingCount': 1,
        'material': 'Stahl',
        'manufacturer': 'Hörmann',
        'dinConfiguration': 'DIN L',
        'closerType': 'TS 93',
        'closingSequenceSystem': 'Nein',
        'lockDimensions': 'PZ 72/65',
        'closerOnHingeSide': 1,
        'closerOnOppositeSide': 0,
        'lintelHeightInsideOver1m': 0,
        'escapeDoorControl': 'Nein',
        'accessControl': 'Nein',
        'escapeRouteSituation': 0,
        'escapeRouteSignage': 0,
        'blindCylinder': 0,
        'pzCylinder': 1,
        'fittingType': 'Drücker',
        'panicFunction': 'Nein',
        'escapeDirectionRespected': 1,
        'fullPanicStandWing': 0,
        'doorFunctionOK': 0,
      });
      final pJuncId = await pkgDb.insert('inspection_doors', {
        'inspectionId': pInspId,
        'doorId': pDoorId,
        'status': 'Inspected',
        'notes': '',
      });
      await pkgDb.insert('inspection_door_errors', {
        'inspectionDoorId': pJuncId,
        'errorId': pCatId,
        'errorCode': '99.1',
        'quantity': 1,
        'severity': 'high',
        'notes': 'Legacy Defekt',
        'resolutionStatus': 'open',
        'attachments': '',
      });
      await pkgDb.close();

      await DatabaseService.importAndMergePackage(pkgPath);

      final mdb = await DatabaseService.getDb();
      final errs = await mdb.query('inspection_door_errors');
      expect(errs, hasLength(1));
      final storedErrorId = errs.single['errorId'] as int?;
      expect(
        storedErrorId != null && storedErrorId > 0,
        isTrue,
        reason:
            'C8: importAndMergePackage stored broken errorId=$storedErrorId after INSERT OR IGNORE returned 0',
      );
    });

    test(
        '[P1-3.8 / C9] Master importAndMergePackage must NOT unlock or overwrite a locked (isLocked=1) inspection',
        () async {
      // Description:
      // Master DB holds a locked inspection (isLocked=1, jobNumber='26-LOCK-01')
      // with door status 'Passed' and 0 defects. Imports a stale/re-sent .db package
      // for the exact same (jobNumber, buildingSection, assetType) carrying isLocked=0,
      // door status 'Failed', and a defect.
      //
      // Expected Result:
      // The locked inspection remains locked (isLocked == 1), its door junction status
      // remains 'Passed', and no incoming defects overwrite the locked audit record.
      final inspId = await DatabaseService.insertInspection({
        'clientName': 'Audit Kunde',
        'objectAddress': 'Revisionsstr 1',
        'date': '2026-12-01',
        'jobNumber': '26-LOCK-01',
        'buildingSection': '',
        'isLocked': 1,
        'assetType': 'door',
      });
      final doorId = await DatabaseService.insertDoor(
          _makeDoor(alias: 'LOCK-DOOR-01', number: 'T-01'));
      await DatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': doorId,
        'status': 'Passed',
        'notes': 'Abgeschlossen',
      });

      // Stale/unlocked package for the same job
      final pkgInsp = await LocalDatabaseService.insertInspection({
        'clientName': 'Audit Kunde',
        'objectAddress': 'Revisionsstr 1',
        'date': '2026-12-01',
        'jobNumber': '26-LOCK-01',
        'buildingSection': '',
        'isLocked': 0,
        'assetType': 'door',
      });
      final pkgDoor = await LocalDatabaseService.insertDoor(
          _makeDoor(alias: 'LOCK-DOOR-01', number: 'T-01'));
      final pkgJunc = await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': pkgInsp,
        'doorId': pkgDoor,
        'status': 'Failed',
        'notes': 'Überschrieben!',
      });
      await LocalDatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: pkgJunc,
        errorCode: '1.1',
        quantity: 1,
        severity: 'high',
        notes: 'Unzulässiger Nachtrag',
      ));

      final pkgPath = p.join(tempDir.path, 'stale_unlocked_pkg.db');
      await LocalDatabaseService.exportWorkingDb(pkgPath);

      await DatabaseService.importAndMergePackage(pkgPath);

      final lockedInsp = await DatabaseService.getInspectionById(inspId);
      expect(lockedInsp!['isLocked'], equals(1),
          reason: 'C9: Package merge silently unlocked a locked inspection!');

      final junctions =
          await DatabaseService.getInspectionDoorsByInspectionId(inspId);
      expect(junctions.single['status'], equals('Passed'),
          reason: 'C9: Package merge overwrote door status on a locked inspection');
      expect(junctions.single['notes'], equals('Abgeschlossen'));

      final mdb = await DatabaseService.getDb();
      final errs = await mdb.query('inspection_door_errors');
      expect(errs, isEmpty,
          reason: 'C9: Package merge injected defects into a locked inspection');
    });

    test(
        '[P1-3.9 / C10] Master importAndMergePackage detects safety compliance flag changes and blocks overwriting Master door prior to approval',
        () async {
      // Description:
      // Master DB holds a door with ASR A2.3 safety flag escapeRouteSituation = true.
      // An incoming package flips escapeRouteSituation to false on the same door.
      //
      // Expected Result:
      // 1) ImportReport.doorConflicts contains a DoorConflict of type
      //    DoorConflictType.safetyFlagChanged for 'escapeRouteSituation'.
      // 2) Master DB preserves escapeRouteSituation == true until the Manager
      //    explicitly approves the conflict.
      final inspId = await DatabaseService.insertInspection({
        'clientName': 'Safety Kunde',
        'objectAddress': 'Fluchtweg 1',
        'date': '2026-12-01',
        'jobNumber': '26-SAFE-01',
        'assetType': 'door',
      });
      final doorId = await DatabaseService.insertDoor(_makeDoor(
        alias: 'SAFE-DOOR-01',
        number: 'T-01',
        escapeRouteSituation: true,
        escapeDirectionRespected: true,
        escapeRouteSignage: true,
      ));
      await DatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': doorId,
        'status': 'Inspected',
      });

      final pkgInsp = await LocalDatabaseService.insertInspection({
        'clientName': 'Safety Kunde',
        'objectAddress': 'Fluchtweg 1',
        'date': '2026-12-08',
        'jobNumber': '26-SAFE-02',
        'assetType': 'door',
      });
      final pkgDoor = await LocalDatabaseService.insertDoor(_makeDoor(
        alias: 'SAFE-DOOR-01',
        number: 'T-01',
        escapeRouteSituation: false, // Safety-critical downgrade!
        escapeDirectionRespected: true,
        escapeRouteSignage: true,
      ));
      await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': pkgInsp,
        'doorId': pkgDoor,
        'status': 'Inspected',
      });

      final pkgPath = p.join(tempDir.path, 'safety_change_pkg.db');
      await LocalDatabaseService.exportWorkingDb(pkgPath);

      final report = await DatabaseService.importAndMergePackage(pkgPath);

      final hasSafetyConflict = report.doorConflicts.any(
        (c) =>
            c.type == DoorConflictType.safetyFlagChange &&
            c.fieldName == 'escapeRouteSituation',
      );
      expect(hasSafetyConflict, isTrue,
          reason:
              'C10: importAndMergePackage bypassed DoorValidator.detectConflicts and missed ASR A2.3 safety flag change');

      final masterDoor = await DatabaseService.getDoorByAlias('SAFE-DOOR-01');
      expect(masterDoor!.escapeRouteSituation, isTrue,
          reason:
              'C10: importAndMergePackage overwrote Master door safety flag before Manager approval');
    });

    test(
        '[P1-3.10 / C11] DatabaseService.checkAndInitializeCatalog seeds RWA catalog even when Door catalog is already populated',
        () async {
      // Description:
      // Simulates an existing Master DB that already has a non-placeholder Door
      // error catalog entry (e.g., upgraded DB) and 0 RWA catalog entries.
      // Calls DatabaseService.checkAndInitializeCatalog().
      //
      // Expected Result:
      // Even though Door catalog seeding is skipped, checkAndInitializeCatalog()
      // still seeds the RWA error catalog (`assetType == 'rwa'`, count > 0).
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.1',
        description: 'Bereits vorhandener Türfehler',
        category: 'Allgemein',
        assetType: 'door',
        status: 'Approved',
      ));

      await DatabaseService.checkAndInitializeCatalog();

      final rwaCatalog =
          await DatabaseService.getAllErrorCatalog(assetType: 'rwa');
      expect(
        rwaCatalog,
        isNotEmpty,
        reason:
            'C11: checkAndInitializeCatalog returned early after seeding Windows and never called checkAndInitializeRwaCatalog()',
      );
    });
  });
}
