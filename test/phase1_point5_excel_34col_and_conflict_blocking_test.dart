import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/door_options_service.dart';
import 'package:wartungstool/services/excel_data_importer.dart';
import 'package:wartungstool/services/excel_export_service.dart';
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

Door _makeDoor({
  required String alias,
  required String number,
  String floor = '2.OG',
  String roomNumber = 'R-204',
  String roomDesignation = 'Besprechungsraum',
  String doorType = 'T30-1',
  String manufacturer = 'Hörmann-St.',
  bool escapeRouteSituation = false,
}) {
  return Door(
    id: null,
    pos: 1,
    doorAlias: alias,
    doorNumber: number,
    floor: floor,
    roomNumber: roomNumber,
    roomDesignation: roomDesignation,
    doorType: doorType,
    approvalNumber: '?',
    manufacturer: manufacturer,
    manufacturerNumber: '?',
    dopNumber: '?',
    manufactureYear: '?',
    wingCount: 1,
    material: 'Stahlblech',
    dinConfiguration: 'DIN L',
    closerType: 'Do TS 93',
    closingSequenceSystem: 'Nein',
    lockDimensions: '?',
    closerOnHingeSide: true,
    closerOnOppositeSide: false,
    lintelHeightInsideOver1m: false,
    escapeDoorControl: 'Nein',
    accessControl: 'Nein',
    escapeRouteSituation: escapeRouteSituation,
    escapeRouteSignage: false,
    blindCylinder: false,
    pzCylinder: true,
    fittingType: 'D-D',
    panicFunction: 'Nein',
    escapeDirectionRespected: true,
    fullPanicStandWing: false,
    doorFunctionOK: true,
  );
}

/// Phase 1 — Point 5 (C13 + C14):
/// Verifies 34-column Door Excel round-trip column alignment and confirms that
/// conflicted doors are NOT force-inserted or linked into DB before approval.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('phase1_p5_excel_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    DoorOptionsService.reset();
    await DoorOptionsService.ensureLoaded();
    await DatabaseService.clearDatabase();
    await LocalDatabaseService.closeDb();
    await LocalDatabaseService.clearSyncedData();
  });

  tearDown(() async {
    DoorOptionsService.reset();
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group(
      'Phase 1 Point 5: 34-Col Door Excel Import (C13) & Conflict Blocking (C14)',
      () {
    test(
        '[P1-5.1 / C13] Round-tripping an app-exported 34-column Door Excel file preserves doorNumber, floor, roomNumber, roomDesignation, and doorType without column shifting',
        () async {
      // Description:
      // 1) Inserts a door inspection with distinct identity columns:
      //    pos=1, doorAlias='BC-12345', doorNumber='T-101', floor='2. OG',
      //    roomNumber='R-204', roomDesignation='Besprechungsraum', doorType='T30-1'.
      // 2) Exports it using ExcelExportService.exportSingleInspection() (34-column format).
      // 3) Clears the database and imports the exact exported .xlsx file via
      //    ExcelDataImporter.importFromFile().
      //
      // Expected Result:
      // The re-imported door preserves every column accurately:
      // doorNumber == 'T-101', floor == '2. OG', roomNumber == 'R-204',
      // roomDesignation == 'Besprechungsraum', and doorType == 'T30-1'
      // (no 1-column shift from Barcode and no dropped Raumbezeichnung).
      final inspId = await DatabaseService.insertInspection({
        'clientName': 'Roundtrip GmbH',
        'objectAddress': 'Exportweg 12',
        'date': '2026-12-08',
        'jobNumber': '26-55001-AB',
        'projectNumber': 'P-005501',
        'assetType': 'door',
      });
      final doorId = await DatabaseService.insertDoor(_makeDoor(
        alias: 'BC-12345',
        number: 'T-101',
        floor: '2.OG',
        roomNumber: 'R-204',
        roomDesignation: 'Besprechungsraum',
        doorType: 'T30-1',
      ));
      await DatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': doorId,
        'status': 'Passed',
        'notes': '',
      });

      final exportedPath = p.join(
        tempDir.path,
        '26-55001-AB P-005501 Roundtrip Export.xlsx',
      );
      await ExcelExportService.exportSingleInspection(
        inspId,
        exportedPath,
        isManagerMode: true,
      );
      expect(File(exportedPath).existsSync(), isTrue);

      // Clear DB and re-import the exported 34-column workbook
      await DatabaseService.clearDatabase();

      final importResult =
          await ExcelDataImporter.importFromFile(File(exportedPath));
      expect(importResult.hasDoorConflicts, isFalse,
          reason:
              'Clean 34-col round-trip should not fail with unexpected conflicts: ${importResult.doorConflicts}');

      final importedDoors = await DatabaseService.getAllDoors();
      expect(importedDoors, hasLength(1));

      final d = importedDoors.single;
      expect(d.doorAlias, equals('BC-12345'),
          reason: 'C13: Barcode (col 1) must be preserved in doorAlias');
      expect(d.doorNumber, equals('T-101'),
          reason:
              'C13: doorNumber shifted onto Barcode column (col 1 instead of col 2)');
      expect(d.floor, equals('2.OG'),
          reason:
              'C13: floor shifted onto Tür Nr. column (col 2 instead of col 3)');
      expect(d.roomNumber, equals('R-204'),
          reason:
              'C13: roomNumber shifted onto Etage column (col 3 instead of col 4)');
      expect(d.roomDesignation, equals('Besprechungsraum'),
          reason: 'C13: Raumbezeichnung (col 5) was completely dropped');
      expect(d.doorType, equals('T30-1'));
    });

    test(
        '[P1-5.2 / C14] ExcelDataImporter must NOT force-insert or link conflicted doors into doors / inspection_doors prior to Manager approval',
        () async {
      // Description:
      // Generates a real Door Excel workbook containing one NEW door whose `material`
      // uses an unknown custom dropdown option ('Kryptonit-Unbekannt-999'), causing
      // DatabaseService.mergeDoors() to flag a blocking `newDropdownOption` conflict
      // and exclude the door from `mergeResult.cleanDoors`.
      // Clears DB and calls ExcelDataImporter.importFromFile() on this workbook.
      //
      // Expected Result:
      // 1) importResult.hasDoorConflicts is true.
      // 2) Because the door is waiting for Manager approval, it MUST NOT be
      //    inserted into the `doors` table (count == 0) and MUST NOT be linked
      //    in `inspection_doors` (count == 0).
      final seedInspId = await DatabaseService.insertInspection({
        'clientName': 'Konflikt Test GmbH',
        'objectAddress': 'Testbau 1',
        'date': '2026-12-08',
        'jobNumber': '26-77001-AB',
        'projectNumber': 'P-007701',
        'assetType': 'door',
      });
      final conflictedDoor = _makeDoor(
        alias: 'P007701-1-EG-01',
        number: 'T-CONFLICT-01',
      ).copyWith(material: 'Kryptonit-Unbekannt-999');
      final seedDoorId = await DatabaseService.insertDoor(conflictedDoor);
      await DatabaseService.insertInspectionDoor({
        'inspectionId': seedInspId,
        'doorId': seedDoorId,
        'status': 'Passed',
      });

      final xlsxPath = p.join(
        tempDir.path,
        '26-77001-AB P-007701 KonfliktTest.xlsx',
      );
      await ExcelExportService.exportSingleInspection(
        seedInspId,
        xlsxPath,
        isManagerMode: true,
      );

      // Clear DB so the workbook introduces a brand-new conflicted door
      await DatabaseService.clearDatabase();

      final result = await ExcelDataImporter.importFromFile(File(xlsxPath));

      expect(result.hasDoorConflicts, isTrue,
          reason: 'Unknown dropdown option must trigger a door conflict');

      final doorsInDb = await DatabaseService.getAllDoors();
      expect(
        doorsInDb,
        isEmpty,
        reason:
            'C14: ExcelDataImporter force-inserted conflicted door into `doors` despite conflict blocking!',
      );

      final mdb = await DatabaseService.getDb();
      final junctionsInDb = await mdb.query('inspection_doors');
      expect(
        junctionsInDb,
        isEmpty,
        reason:
            'C14: ExcelDataImporter linked conflicted door into `inspection_doors` prior to Manager approval!',
      );
    });
  });
}
