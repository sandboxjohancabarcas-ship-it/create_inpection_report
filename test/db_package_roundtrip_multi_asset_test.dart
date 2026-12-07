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

Door _makeDoor({
  required String alias,
  required String number,
  bool ok = true,
}) {
  return Door(
    id: null,
    pos: 1,
    doorAlias: alias,
    doorNumber: number,
    floor: 'EG',
    roomNumber: '01',
    roomDesignation: 'Eingang',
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
    doorFunctionOK: ok,
  );
}

void main() {
  late Directory tempDir;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('db_pkg_multi_asset_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    await DatabaseService.clearDatabase();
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
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  group('Multi-Asset DB Package Import / Export Round-Trip Tests', () {
    test(
        'Doors DB package round-trip: Master export -> Inspector import & safety backup -> defect + photo -> Master merge',
        () async {
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.1',
        description: 'Türschließer defekt',
        category: 'Schließer',
        severity: 'high',
        status: 'Approved',
      ));

      final masterDoorId = await DatabaseService.insertDoor(
          _makeDoor(alias: 'PKG-DOOR-01', number: 'T-10'));
      final masterInspId = await DatabaseService.insertInspection({
        'clientName': 'Paket Test AG',
        'objectAddress': 'Paketstraße 1, Hamburg',
        'buildingSection': 'Block A',
        'date': '07.12.2026',
        'jobNumber': '26-88001-AB',
        'projectNumber': 'P-008801',
        'orderType': 'Wartung',
        'assetType': 'door',
      });
      await DatabaseService.insertInspectionDoor({
        'inspectionId': masterInspId,
        'doorId': masterDoorId,
        'status': 'Pending',
      });

      // 1. Manager exports inspection package (.db)
      final managerPkgPath =
          p.join(tempDir.path, '26-88001-AB_inspektion_paket.db');
      await DatabaseService.exportJobPackage([masterInspId],
          destinationPath: managerPkgPath);
      expect(File(managerPkgPath).existsSync(), isTrue);

      // 2. Inspector imports package with safety backup enabled
      await LocalDatabaseService.insertDoor(
          _makeDoor(alias: 'OLD-LOCAL-DOOR', number: 'OLD-1'));
      await LocalDatabaseService.importWorkingDb(managerPkgPath,
          createAutoBackup: true);

      final localDoors = await LocalDatabaseService.getAllDoors();
      expect(localDoors.length, equals(1));
      expect(localDoors.first.doorAlias, equals('PKG-DOOR-01'));

      // 3. Inspector updates door, records defect + base64 photo, marks Inspected
      final localInsp = (await LocalDatabaseService.getAllInspections()).first;
      final localInspId = localInsp['inspectionId'] as int;
      final localDoorId = localDoors.first.id!;
      final junctions = await LocalDatabaseService.getInspectionDoorsByInspectionId(
          localInspId);
      final localJunctionId = junctions.first['id'] as int;

      const photoB64 =
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
      await LocalDatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: localJunctionId,
        errorId: null,
        errorCode: '1.1',
        quantity: 2,
        severity: 'high',
        notes: 'Schließer vor Ort defekt',
        attachments: photoB64,
      ));
      await LocalDatabaseService.updateInspectionDoorStatus(
        inspectionId: localInspId,
        doorId: localDoorId,
        status: 'Inspected',
      );

      // 4. Inspector exports selective return package
      final returnPkgPath =
          p.join(tempDir.path, '26-88001-AB_paket_ergebnis.db');
      await LocalDatabaseService.exportSelectiveJobPackage(
          [localDoorId], returnPkgPath);
      expect(File(returnPkgPath).existsSync(), isTrue);

      // 5. Manager imports return package into Master DB
      final report = await DatabaseService.importAndMergePackage(returnPkgPath);
      expect(report.totalDoorsProcessed, equals(1));
      expect(report.totalErrorsImported, equals(1));
      expect(report.totalAttachmentsImported, equals(1));

      final masterJunctions =
          await DatabaseService.getInspectionDoorsByInspectionId(masterInspId);
      final masterErrors =
          await DatabaseService.getDetailedErrorsForInspectionDoor(
              masterJunctions.first['id'] as int);
      expect(masterErrors.length, equals(1));
      expect(masterErrors.first['code'], equals('1.1'));
      expect(masterErrors.first['attachments'], equals(photoB64));
    });

    test(
        'Windows DB package export & device checkout preserves windows, defects/Hinweise, and window catalog',
        () async {
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '9.21',
        description: 'Kammergetriebe Austausch',
        category: 'Fensterbeschläge',
        severity: 'high',
        status: 'Approved',
        assetType: 'window',
      ));
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '20.1',
        description: 'Hinweis: Schadhafter Oberflächenschutz',
        category: 'Holzfenster',
        severity: 'low',
        status: 'Approved',
        assetType: 'window',
      ));

      final winId = await DatabaseService.insertWindow(Window(
        windowAlias: 'BARCODE-WIN-01',
        provisionalAlias: 'F-008802-EG-01',
        windowNumber: '00-01',
        floor: 'EG',
        roomNumber: '101',
        roomDesignation: 'Büro',
        windowType: 'DKL',
        material: 'Holz',
        fittings: 'Schüco',
        wingDimensions: '1200x900',
        windowFunctionOK: false,
      ));

      final inspId = await DatabaseService.insertInspection({
        'clientName': 'Fenster Paket GmbH',
        'objectAddress': 'Fensterallee 10, Hamburg',
        'date': '07.12.2026',
        'jobNumber': '26-88002-AB',
        'projectNumber': 'P-008802',
        'orderType': 'Wartung',
        'assetType': 'window',
      });

      final jId = await DatabaseService.insertInspectionWindow({
        'inspectionId': inspId,
        'windowId': winId,
        'status': 'Pending',
      });
      await DatabaseService.insertInspectionWindowError(InspectionWindowError(
        inspectionWindowId: jId,
        errorCode: '9.21',
        quantity: 1,
        severity: 'high',
        notes: 'Getriebe schwergängig',
      ));
      await DatabaseService.insertInspectionWindowError(InspectionWindowError(
        inspectionWindowId: jId,
        errorCode: '20.1',
        quantity: 1,
        severity: 'low',
        notes: 'Hinweis: Lack blättert ab',
      ));

      // Export window job package from Master DB
      final winPkgPath =
          p.join(tempDir.path, '26-88002-AB_window_inspektion_paket.db');
      await DatabaseService.exportJobPackage([inspId],
          destinationPath: winPkgPath);
      expect(File(winPkgPath).existsSync(), isTrue);

      // Clear local DB & import package as Inspector
      await LocalDatabaseService.closeDb();
      await LocalDatabaseService.importWorkingDb(winPkgPath);

      final localWindows = await LocalDatabaseService.getAllWindows();
      expect(localWindows.length, equals(1));
      expect(localWindows.first.windowAlias, equals('BARCODE-WIN-01'));
      expect(localWindows.first.provisionalAlias, equals('F-008802-EG-01'));

      final localWinInspections = await LocalDatabaseService.getAllInspections();
      expect(localWinInspections.length, equals(1));
      expect(localWinInspections.first['assetType'], equals('window'));

      final localWinJunctions =
          await LocalDatabaseService.getInspectionWindowsByInspectionId(
              localWinInspections.first['inspectionId'] as int);
      expect(localWinJunctions.length, equals(1));

      final localWinErrors = await LocalDatabaseService.getInspectionWindowErrors(
          localWinJunctions.first['id'] as int);
      expect(localWinErrors.length, equals(2));
      expect(localWinErrors.any((e) => e.errorCode == '9.21' && !e.isNotice()),
          isTrue);
      expect(localWinErrors.any((e) => e.errorCode == '20.1' && e.isNotice()),
          isTrue);

      final localWinCatalog =
          await LocalDatabaseService.getAllErrorCatalog(assetType: 'window');
      expect(localWinCatalog.map((e) => e.code), containsAll(['9.21', '20.1']));
    });

    test(
        'RWA DB package full round-trip: Master export -> Inspector updates checklist & adds RWA defect -> Master merge',
        () async {
      await DatabaseService.checkAndInitializeRwaCatalog(force: true);

      final rwaId = await DatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'RWA-BC-8803',
        provisionalAlias: '008803-DEICH21-GEBA-TH1',
        projectNumber: 'P-008803',
        systemType: 'elektromotorisch',
        objectAddress: 'Deichstraße 21, Hamburg',
        building: 'Gebäude A',
        floor: 'DG',
        room: 'TH1',
        centralType: 'D+H RZN 4404',
        systemFunctionOK: true,
      ));

      final inspId = await DatabaseService.insertInspection({
        'clientName': 'RWA Paket AG',
        'objectAddress': 'Deichstraße 21, Hamburg',
        'date': '07.12.2026',
        'jobNumber': '26-88003-AB',
        'projectNumber': 'P-008803',
        'orderType': 'Wartung',
        'assetType': 'rwa',
      });

      final masterRwaJId = await DatabaseService.insertInspectionRwa({
        'inspectionId': inspId,
        'rwaSystemId': rwaId,
        'status': 'Pending',
      });
      await DatabaseService.saveRwaInspectionSettings(masterRwaJId, [
        RwaInspectionSetting(
          inspectionRwaId: masterRwaJId,
          settingName: 'Feuertaster',
          result: 'OK',
          rawResult: 'I.O',
        ),
        RwaInspectionSetting(
          inspectionRwaId: masterRwaJId,
          settingName: 'Notstrombatterie',
          result: 'OK',
          rawResult: 'I.O',
          annotation: 'Bj. 2022',
        ),
      ]);

      // 1. Master exports RWA job package
      final rwaPkgPath =
          p.join(tempDir.path, '26-88003-AB_rwa_inspektion_paket.db');
      await DatabaseService.exportJobPackage([inspId],
          destinationPath: rwaPkgPath);
      expect(File(rwaPkgPath).existsSync(), isTrue);

      // 2. Inspector imports RWA package onto device
      await LocalDatabaseService.importWorkingDb(rwaPkgPath);
      final localRwas = await LocalDatabaseService.getAllRwaSystems();
      expect(localRwas.length, equals(1));
      expect(localRwas.first.systemAlias, equals('RWA-BC-8803'));

      final localInsp = (await LocalDatabaseService.getAllInspections()).first;
      final localInspId = localInsp['inspectionId'] as int;
      final localRwaJunctions =
          await LocalDatabaseService.getInspectionRwasByInspectionId(
              localInspId);
      final localRwaJId = localRwaJunctions.first['id'] as int;

      // 3. Inspector marks Feuertaster as DEFECT, records RWA defect, updates system status
      await LocalDatabaseService.saveRwaInspectionSettings(localRwaJId, [
        RwaInspectionSetting(
          inspectionRwaId: localRwaJId,
          settingName: 'Feuertaster',
          result: 'DEFECT',
          rawResult: 'X',
          annotation: 'Gehäuse beschädigt',
        ),
        RwaInspectionSetting(
          inspectionRwaId: localRwaJId,
          settingName: 'Notstrombatterie',
          result: 'OK',
          rawResult: 'I.O',
          annotation: 'Bj. 2022 - Spannung OK',
        ),
      ]);
      await LocalDatabaseService.insertInspectionRwaError(InspectionRwaError(
        inspectionRwaId: localRwaJId,
        settingName: 'Feuertaster',
        errorCode: 'RWA-FT-001',
        quantity: 1,
        severity: 'Major',
        notes: 'Feuertaster korrodiert und Gehäuse gebrochen',
      ));
      await LocalDatabaseService.updateInspectionRwaStatus(
        inspectionId: localInspId,
        rwaSystemId: localRwas.first.id!,
        status: 'Inspected',
      );

      // 4. Inspector exports updated working DB package
      final rwaReturnPath =
          p.join(tempDir.path, '26-88003-AB_rwa_paket_ergebnis.db');
      await LocalDatabaseService.exportWorkingDb(rwaReturnPath);
      expect(File(rwaReturnPath).existsSync(), isTrue);

      // 5. Manager merges RWA result package back into Master DB
      final report = await DatabaseService.importAndMergePackage(rwaReturnPath);
      expect(report.updatedRwaCount + report.newRwaCount, greaterThanOrEqualTo(1));

      final mergedSettings =
          await DatabaseService.getRwaInspectionSettings(masterRwaJId);
      final ftSetting =
          mergedSettings.firstWhere((s) => s.settingName == 'Feuertaster');
      expect(ftSetting.result, equals('DEFECT'));
      expect(ftSetting.annotation, equals('Gehäuse beschädigt'));

      final mergedErrors =
          await DatabaseService.getInspectionRwaErrors(masterRwaJId);
      expect(mergedErrors.length, equals(1));
      expect(mergedErrors.first.errorCode, equals('RWA-FT-001'));
      expect(mergedErrors.first.settingName, equals('Feuertaster'));
    });
  });
}
