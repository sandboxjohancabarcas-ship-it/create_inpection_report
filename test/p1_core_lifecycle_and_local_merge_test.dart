import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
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

Window _makeWindow(String alias, String number) => Window(
      windowAlias: alias,
      windowNumber: number,
      floor: 'EG',
      roomNumber: '101',
      roomDesignation: 'Büro',
      windowType: 'DKL',
      material: 'Holz',
      fittings: 'Schüco',
      wingDimensions: '1200x900',
      windowFunctionOK: true,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('p1_core_test_');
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
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('P1-2: LocalDatabaseService.importAndMergePackage ID-Remapping Safety',
      () {
    test(
        'merging Job B (inspectionId=1, doorId=1) does NOT overwrite existing Local Job A (inspectionId=1, doorId=1)',
        () async {
      // Build Job B package file first with raw IDs starting at 1
      await LocalDatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.1',
        description: 'Schließer B',
        category: 'Schließer',
        assetType: 'door',
      ));
      final pkgInspB = await LocalDatabaseService.insertInspection({
        'clientName': 'Kunde B',
        'objectAddress': 'B-Straße 2',
        'date': '2026-12-08',
        'jobNumber': 'JOB-B',
        'assetType': 'door',
      });
      final pkgDoorB =
          await LocalDatabaseService.insertDoor(_makeDoor('DOOR-B-01', 'TB-1'));
      final pkgJuncB = await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': pkgInspB,
        'doorId': pkgDoorB,
        'status': 'Inspected',
      });
      await LocalDatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: pkgJuncB,
        errorCode: '1.1',
        quantity: 1,
        severity: 'high',
        notes: 'Defekt an Tür B',
      ));

      final pkgBPath = p.join(tempDir.path, 'job_b_package.db');
      await LocalDatabaseService.exportWorkingDb(pkgBPath);

      // Wipe Local DB and create Job A with the EXACT same raw PKs (inspectionId=1, doorId=1)
      await LocalDatabaseService.closeDb();
      final workingPath = await LocalDatabaseService.getWorkingDbPath();
      if (File(workingPath).existsSync()) File(workingPath).deleteSync();

      await LocalDatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '2.1',
        description: 'Dichtung A',
        category: 'Dichtung',
        assetType: 'door',
      ));
      final localInspA = await LocalDatabaseService.insertInspection({
        'clientName': 'Kunde A',
        'objectAddress': 'A-Straße 1',
        'date': '2026-12-07',
        'jobNumber': 'JOB-A',
        'assetType': 'door',
      });
      final localDoorA =
          await LocalDatabaseService.insertDoor(_makeDoor('DOOR-A-01', 'TA-1'));
      final localJuncA = await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': localInspA,
        'doorId': localDoorA,
        'status': 'Inspected',
      });
      await LocalDatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: localJuncA,
        errorCode: '2.1',
        quantity: 1,
        severity: 'medium',
        notes: 'Defekt an Tür A',
      ));
      expect(localInspA, equals(pkgInspB)); // Raw PK collision guaranteed!

      // Merge Job B into Local DB holding Job A
      final report = await LocalDatabaseService.importAndMergePackage(pkgBPath);
      expect(report.newInspectionsCount, equals(1));
      expect(report.newDoorsCount, equals(1));

      // Both Job A AND Job B must coexist with their doors and defects intact
      final allInsps = await LocalDatabaseService.getAllInspections();
      expect(allInsps.length, equals(2));
      expect(allInsps.map((i) => i['jobNumber']), containsAll(['JOB-A', 'JOB-B']));

      final allDoors = await LocalDatabaseService.getAllDoors();
      expect(allDoors.length, equals(2));
      expect(
          allDoors.map((d) => d.doorAlias), containsAll(['DOOR-A-01', 'DOOR-B-01']));

      final jobARow = allInsps.firstWhere((i) => i['jobNumber'] == 'JOB-A');
      final jobBRow = allInsps.firstWhere((i) => i['jobNumber'] == 'JOB-B');
      final doorsA = await LocalDatabaseService.getDoorsByInspectionId(
          jobARow['inspectionId'] as int);
      final doorsB = await LocalDatabaseService.getDoorsByInspectionId(
          jobBRow['inspectionId'] as int);
      expect(doorsA.single.doorAlias, equals('DOOR-A-01'));
      expect(doorsB.single.doorAlias, equals('DOOR-B-01'));

      final juncB = (await LocalDatabaseService.getInspectionDoorsByInspectionId(
              jobBRow['inspectionId'] as int))
          .single;
      final errsB = await LocalDatabaseService.getErrorsForInspectionDoor(
          juncB['id'] as int);
      expect(errsB.single.errorCode, equals('1.1'));
      expect(errsB.single.notes, equals('Defekt an Tür B'));
    });
  });

  group('P1-3 & P1-4: Multi-Asset Selective Export, Cleanup, Backup & Cloning',
      () {
    test(
        'exportSelectiveInspectionsPackage exports Window and RWA inspections without deleting them',
        () async {
      final winInsp = await LocalDatabaseService.insertInspection({
        'clientName': 'Fenster Kunde',
        'objectAddress': 'Fensterweg 1',
        'date': '2026-12-08',
        'jobNumber': 'J-WIN-EXP',
        'assetType': 'window',
      });
      final winId = await LocalDatabaseService.insertWindow(
          _makeWindow('WIN-EXP-01', 'F-1'));
      final wj = await LocalDatabaseService.insertInspectionWindow({
        'inspectionId': winInsp,
        'windowId': winId,
        'status': 'Inspected',
      });
      await LocalDatabaseService.insertInspectionWindowError(
          InspectionWindowError(
        inspectionWindowId: wj,
        errorCode: '9.21',
        quantity: 1,
        severity: 'high',
        notes: 'Getriebe',
      ));

      final rwaInsp = await LocalDatabaseService.insertInspection({
        'clientName': 'RWA Kunde',
        'objectAddress': 'RWA-Weg 2',
        'date': '2026-12-08',
        'jobNumber': 'J-RWA-EXP',
        'assetType': 'rwa',
      });
      final rwaId = await LocalDatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'RWA-EXP-01',
        projectNumber: 'P-RWA',
        systemType: 'elektrisch',
        objectAddress: 'RWA-Weg 2',
      ));
      final rj = await LocalDatabaseService.insertInspectionRwa({
        'inspectionId': rwaInsp,
        'rwaSystemId': rwaId,
        'status': 'Completed',
      });
      await LocalDatabaseService.insertInspectionRwaError(InspectionRwaError(
        inspectionRwaId: rj,
        settingName: 'Feuertaster',
        errorCode: 'RWA-FT-001',
        quantity: 1,
        severity: 'high',
        notes: 'Korrodiert',
      ));

      // Export ONLY Window inspection
      final winPkgPath = p.join(tempDir.path, 'win_only.db');
      await LocalDatabaseService.exportSelectiveInspectionsPackage(
          [winInsp], winPkgPath);

      final wPkgDb = await openDatabase(winPkgPath, readOnly: true);
      try {
        expect((await wPkgDb.query('inspections')).length, equals(1));
        expect((await wPkgDb.query('windows')).length, equals(1));
        expect((await wPkgDb.query('inspection_window_errors')).length, equals(1));
        expect((await wPkgDb.query('rwa_systems')).length, equals(0));
      } finally {
        await wPkgDb.close();
      }

      // Export ONLY RWA inspection
      final rwaPkgPath = p.join(tempDir.path, 'rwa_only.db');
      await LocalDatabaseService.exportSelectiveInspectionsPackage(
          [rwaInsp], rwaPkgPath);

      final rPkgDb = await openDatabase(rwaPkgPath, readOnly: true);
      try {
        expect((await rPkgDb.query('inspections')).length, equals(1));
        expect((await rPkgDb.query('rwa_systems')).length, equals(1));
        expect((await rPkgDb.query('inspection_rwa_errors')).length, equals(1));
        expect((await rPkgDb.query('windows')).length, equals(0));
      } finally {
        await rPkgDb.close();
      }
    });

    test(
        'createSafetyBackup succeeds on Window-only and RWA-only local DBs (0 doors)',
        () async {
      final winId = await LocalDatabaseService.insertWindow(
          _makeWindow('WIN-BAK-01', 'F-9'));
      expect(winId, greaterThan(0));
      expect(await LocalDatabaseService.hasInspectionsToSave(), isTrue);

      final backup = await LocalDatabaseService.createSafetyBackup(tag: 'win');
      expect(backup, isNotNull);
      expect(backup!.existsSync(), isTrue);
    });

    test(
        'Master deleteInspections & Local purgeExportedData/clearSyncedData remove Window & RWA rows without orphans',
        () async {
      // Master DB test
      final mWinInsp = await DatabaseService.insertInspection({
        'clientName': 'C',
        'objectAddress': 'A',
        'date': '2026-12-08',
        'jobNumber': 'M-DEL-W',
        'assetType': 'window',
      });
      final mWinId = await DatabaseService.insertWindow(
          _makeWindow('M-WIN-DEL', 'FW-1'));
      final mWj = await DatabaseService.insertInspectionWindow({
        'inspectionId': mWinInsp,
        'windowId': mWinId,
        'status': 'Pending',
      });
      await DatabaseService.insertInspectionWindowError(InspectionWindowError(
        inspectionWindowId: mWj,
        errorCode: '9.21',
        quantity: 1,
        severity: 'low',
        notes: 'n',
      ));

      final mRwaInsp = await DatabaseService.insertInspection({
        'clientName': 'C',
        'objectAddress': 'A',
        'date': '2026-12-08',
        'jobNumber': 'M-DEL-R',
        'assetType': 'rwa',
      });
      final mRwaId = await DatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'M-RWA-DEL',
        projectNumber: 'PR',
        systemType: 'el',
        objectAddress: 'A',
      ));
      final mRj = await DatabaseService.insertInspectionRwa({
        'inspectionId': mRwaInsp,
        'rwaSystemId': mRwaId,
        'status': 'Pending',
      });
      await DatabaseService.saveRwaInspectionSettings(mRj, [
        RwaInspectionSetting(
            inspectionRwaId: mRj, settingName: 'Feuertaster', result: 'OK'),
      ]);
      await DatabaseService.insertInspectionRwaError(InspectionRwaError(
        inspectionRwaId: mRj,
        settingName: 'Feuertaster',
        errorCode: 'RWA-FT-001',
        quantity: 1,
        severity: 'low',
        notes: 'n',
      ));

      await DatabaseService.deleteInspections([mWinInsp, mRwaInsp]);
      final mdb = await DatabaseService.getDb();
      expect((await mdb.query('inspections')).length, equals(0));
      expect((await mdb.query('windows')).length, equals(0));
      expect((await mdb.query('inspection_windows')).length, equals(0));
      expect((await mdb.query('inspection_window_errors')).length, equals(0));
      expect((await mdb.query('rwa_systems')).length, equals(0));
      expect((await mdb.query('inspection_rwa')).length, equals(0));
      expect((await mdb.query('inspection_rwa_settings')).length, equals(0));
      expect((await mdb.query('inspection_rwa_errors')).length, equals(0));

      // Local DB purgeExportedData test
      final lRwaInsp = await LocalDatabaseService.insertInspection({
        'clientName': 'C',
        'objectAddress': 'A',
        'date': '2026-12-08',
        'jobNumber': 'L-DEL-R',
        'assetType': 'rwa',
      });
      final lRwaId = await LocalDatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'L-RWA-DEL',
        projectNumber: 'PR',
        systemType: 'el',
        objectAddress: 'A',
      ));
      await LocalDatabaseService.insertInspectionRwa({
        'inspectionId': lRwaInsp,
        'rwaSystemId': lRwaId,
        'status': 'Pending',
      });
      await LocalDatabaseService.purgeExportedData([lRwaInsp]);
      final ldb = await LocalDatabaseService.getDb();
      expect((await ldb.query('inspections')).length, equals(0));
      expect((await ldb.query('rwa_systems')).length, equals(0));
      expect((await ldb.query('inspection_rwa')).length, equals(0));
    });

    test(
        'LocalDatabaseService.createAuftragFromLatestInspection does NOT clone unrelated client doors',
        () async {
      final oldInsp = await LocalDatabaseService.insertInspection({
        'clientName': 'Kunde Alt',
        'projectNumber': 'P-ALT-01',
        'objectAddress': 'Alte Straße 1',
        'date': '2026-10-01',
        'jobNumber': 'J-ALT',
        'assetType': 'door',
      });
      final oldDoor =
          await LocalDatabaseService.insertDoor(_makeDoor('ALT-DOOR-1', 'T-1'));
      await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': oldInsp,
        'doorId': oldDoor,
        'status': 'Inspected',
      });

      final newInspId =
          await LocalDatabaseService.createAuftragFromLatestInspection(
        clientName: 'Kunde Neu',
        projectNumber: 'P-NEU-99',
        objectAddress: 'Neue Allee 99',
        jobNumber: 'J-NEU',
        date: DateTime(2026, 12, 8),
        orderType: 'Wartung',
        assetType: 'door',
        cloneDoors: true,
      );

      final clonedDoors =
          await LocalDatabaseService.getDoorsByInspectionId(newInspId);
      expect(clonedDoors, isEmpty);
    });
  });
}
