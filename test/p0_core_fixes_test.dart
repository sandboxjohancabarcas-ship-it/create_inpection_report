import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/utils/file_export_helper.dart';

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

Door _makeDoor({required String alias, required String number}) {
  return Door(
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
}

Window _makeWindow({required String alias, required String number}) {
  return Window(
    windowAlias: alias,
    windowNumber: number,
    floor: 'EG',
    roomNumber: '102',
    roomDesignation: 'Büro',
    windowType: 'DKL',
    material: 'Holz',
    fittings: 'Schüco',
    wingDimensions: '1200x900',
    windowFunctionOK: true,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('p0_core_fixes_test_');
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
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  group('P0-3: Desktop File Overwrite Safety', () {
    test('writeBytesToTargetPath overwrites non-empty file on desktop',
        () async {
      final filePath = p.join(tempDir.path, 'export_bericht.xlsx');
      final file = File(filePath);
      await file.writeAsBytes(Uint8List.fromList([1, 2, 3, 4]), flush: true);

      final updatedBytes = Uint8List.fromList([9, 8, 7, 6, 5, 4]);
      await FileExportHelper.writeBytesToTargetPath(
        filePath,
        updatedBytes,
        isDesktopOverride: true,
      );

      final actual = await file.readAsBytes();
      expect(actual, equals(updatedBytes));
    });

    test(
        'writeBytesToTargetPath preserves SAF-written non-empty file on mobile',
        () async {
      final filePath = p.join(tempDir.path, 'mobile_saf.xlsx');
      final file = File(filePath);
      final safBytes = Uint8List.fromList([10, 20, 30]);
      await file.writeAsBytes(safBytes, flush: true);

      await FileExportHelper.writeBytesToTargetPath(
        filePath,
        Uint8List.fromList([99, 98, 97]),
        isDesktopOverride: false,
      );

      expect(await file.readAsBytes(), equals(safBytes));

      // Still writes when file does not exist on mobile
      final newMobilePath = p.join(tempDir.path, 'mobile_new.xlsx');
      final newBytes = Uint8List.fromList([42, 43]);
      await FileExportHelper.writeBytesToTargetPath(
        newMobilePath,
        newBytes,
        isDesktopOverride: false,
      );
      expect(await File(newMobilePath).readAsBytes(), equals(newBytes));
    });
  });

  group('P0-5: purgeAllInspections Multi-Asset Integrity', () {
    test(
        'deletes Door, Window, and RWA inspections/junctions/settings/errors while preserving master assets & catalog',
        () async {
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.1',
        description: 'Tür-Mangel',
        category: 'Allgemein',
        assetType: 'door',
      ));

      final doorId = await DatabaseService.insertDoor(
          _makeDoor(alias: 'DOOR-PURGE-01', number: 'T-01'));
      final winId = await DatabaseService.insertWindow(
          _makeWindow(alias: 'WIN-PURGE-01', number: 'F-01'));
      final rwaId = await DatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'RWA-PURGE-01',
        projectNumber: '26-P5',
        systemType: 'elektrisch',
        objectAddress: 'Testweg 1',
      ));

      final doorInspId = await DatabaseService.insertInspection({
        'clientName': 'Kunde A',
        'objectAddress': 'Testweg 1',
        'date': '2026-12-07',
        'jobNumber': 'J-DOOR',
        'assetType': 'door',
      });
      final winInspId = await DatabaseService.insertInspection({
        'clientName': 'Kunde A',
        'objectAddress': 'Testweg 1',
        'date': '2026-12-07',
        'jobNumber': 'J-WIN',
        'assetType': 'window',
      });
      final rwaInspId = await DatabaseService.insertInspection({
        'clientName': 'Kunde A',
        'objectAddress': 'Testweg 1',
        'date': '2026-12-07',
        'jobNumber': 'J-RWA',
        'assetType': 'rwa',
      });

      final djId = await DatabaseService.insertInspectionDoor({
        'inspectionId': doorInspId,
        'doorId': doorId,
        'status': 'Pending',
      });
      await DatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: djId,
        errorCode: '1.1',
        quantity: 1,
        severity: 'medium',
        notes: 'Door err',
        resolutionStatus: 'open',
      ));

      final wjId = await DatabaseService.insertInspectionWindow({
        'inspectionId': winInspId,
        'windowId': winId,
        'status': 'Pending',
      });
      await DatabaseService.insertInspectionWindowError(InspectionWindowError(
        inspectionWindowId: wjId,
        errorCode: '1.1',
        quantity: 1,
        severity: 'medium',
        notes: 'Win err',
        resolutionStatus: 'open',
      ));

      final rjId = await DatabaseService.insertInspectionRwa({
        'inspectionId': rwaInspId,
        'rwaSystemId': rwaId,
        'status': 'Pending',
      });
      await DatabaseService.saveRwaInspectionSettings(rjId, [
        RwaInspectionSetting(
          inspectionRwaId: rjId,
          settingName: 'Feuertaster',
          result: 'Mangel',
        ),
      ]);
      await DatabaseService.insertInspectionRwaError(InspectionRwaError(
        inspectionRwaId: rjId,
        settingName: 'Feuertaster',
        errorCode: '1.1',
        quantity: 1,
        severity: 'high',
        notes: 'RWA err',
      ));

      await DatabaseService.purgeAllInspections();

      final db = await DatabaseService.getDb();
      expect((await db.query('inspections')).length, equals(0));
      expect((await db.query('inspection_doors')).length, equals(0));
      expect((await db.query('inspection_door_errors')).length, equals(0));
      expect((await db.query('inspection_windows')).length, equals(0));
      expect((await db.query('inspection_window_errors')).length, equals(0));
      expect((await db.query('inspection_rwa')).length, equals(0));
      expect((await db.query('inspection_rwa_settings')).length, equals(0));
      expect((await db.query('inspection_rwa_errors')).length, equals(0));

      // Master assets & error catalog MUST be preserved
      expect((await db.query('doors')).length, equals(1));
      expect((await db.query('windows')).length, equals(1));
      expect((await db.query('rwa_systems')).length, equals(1));
      expect((await db.query('error_catalog')).length, equals(1));
    });
  });

  group('P0-6: Strict Per-Asset Error Catalog Independence & Export/Merge Fixes',
      () {
    test(
        'same error code coexists independently across Door, Window, and RWA catalogs in Master & Local DBs',
        () async {
      final doorCatId = await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.1',
        description: 'Tür-spezifischer Mangel 1.1',
        category: 'Türblatt',
        assetType: 'door',
      ));
      final windowCatId = await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.1',
        description: 'Fenster-spezifischer Mangel 1.1',
        category: 'Fensterflügel',
        assetType: 'window',
      ));
      final rwaCatId = await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.1',
        description: 'RWA-spezifischer Mangel 1.1',
        category: 'Zentrale',
        assetType: 'rwa',
      ));

      expect({doorCatId, windowCatId, rwaCatId}.length, equals(3));

      final doorCatalog =
          await DatabaseService.getAllErrorCatalog(assetType: 'door');
      final windowCatalog =
          await DatabaseService.getAllErrorCatalog(assetType: 'window');
      final rwaCatalog =
          await DatabaseService.getAllErrorCatalog(assetType: 'rwa');

      expect(doorCatalog.single.description, equals('Tür-spezifischer Mangel 1.1'));
      expect(windowCatalog.single.description,
          equals('Fenster-spezifischer Mangel 1.1'));
      expect(rwaCatalog.single.description, equals('RWA-spezifischer Mangel 1.1'));

      // Verify LocalDatabaseService also maintains strict per-asset isolation
      await LocalDatabaseService.insertErrorCatalogItems([
        ...doorCatalog,
        ...windowCatalog,
        ...rwaCatalog,
      ]);

      final localDoors =
          await LocalDatabaseService.getAllErrorCatalog(assetType: 'door');
      final localWindows =
          await LocalDatabaseService.getAllErrorCatalog(assetType: 'window');
      final localRwas =
          await LocalDatabaseService.getAllErrorCatalog(assetType: 'rwa');

      expect(localDoors.single.description, equals('Tür-spezifischer Mangel 1.1'));
      expect(localWindows.single.description,
          equals('Fenster-spezifischer Mangel 1.1'));
      expect(localRwas.single.description, equals('RWA-spezifischer Mangel 1.1'));

      // Verify mergeErrorCatalog does not raise cross-asset conflicts for same code
      final mergeRes = await DatabaseService.mergeErrorCatalog([
        ErrorCatalog(
          code: '1.1',
          description: 'Fenster-spezifischer Mangel 1.1',
          category: 'Fensterflügel',
          assetType: 'window',
        ),
        ErrorCatalog(
          code: '2.2',
          description: 'RWA-spezifischer Mangel 2.2',
          category: 'Zentrale',
          assetType: 'rwa',
        ),
        ErrorCatalog(
          code: '2.2',
          description: 'Tür-spezifischer Mangel 2.2',
          category: 'Türblatt',
          assetType: 'door',
        ),
      ]);
      expect(mergeRes.conflicts, isEmpty);
      expect(mergeRes.insertedCount, equals(2));
      expect(mergeRes.duplicateCount, equals(1));
    });

    test(
        'getSingleInspectionExportData isolates asset catalogs, produces zero duplicates, and preserves unmapped errorCode',
        () async {
      final doorCatId = await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.1',
        description: 'Tür-Beschreibung',
        category: 'Türen',
        assetType: 'door',
      ));
      final winCatId = await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.1',
        description: 'Fenster-Beschreibung',
        category: 'Fenster',
        assetType: 'window',
      ));
      final rwaCatId = await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.1',
        description: 'RWA-Beschreibung',
        category: 'RWA',
        assetType: 'rwa',
      ));

      // Create Door, Window, and RWA inspections each with code '1.1' AND an unmapped 'CUSTOM-99'
      final doorId = await DatabaseService.insertDoor(
          _makeDoor(alias: 'D-EXP-1', number: 'T1'));
      final dInsp = await DatabaseService.insertInspection({
        'clientName': 'C',
        'objectAddress': 'A',
        'date': '2026-12-07',
        'jobNumber': 'JD',
        'assetType': 'door',
      });
      final dj = await DatabaseService.insertInspectionDoor({
        'inspectionId': dInsp,
        'doorId': doorId,
        'status': 'Inspected',
      });
      await DatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: dj,
        errorId: doorCatId,
        errorCode: '1.1',
        quantity: 1,
        severity: 'medium',
        notes: 'n1',
      ));
      await DatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: dj,
        errorId: null,
        errorCode: 'CUSTOM-99',
        quantity: 1,
        severity: 'low',
        notes: 'n2',
      ));

      final winId = await DatabaseService.insertWindow(
          _makeWindow(alias: 'W-EXP-1', number: 'F1'));
      final wInsp = await DatabaseService.insertInspection({
        'clientName': 'C',
        'objectAddress': 'A',
        'date': '2026-12-07',
        'jobNumber': 'JW',
        'assetType': 'window',
      });
      final wj = await DatabaseService.insertInspectionWindow({
        'inspectionId': wInsp,
        'windowId': winId,
        'status': 'Inspected',
      });
      await DatabaseService.insertInspectionWindowError(InspectionWindowError(
        inspectionWindowId: wj,
        errorId: winCatId,
        errorCode: '1.1',
        quantity: 1,
        severity: 'medium',
        notes: 'w1',
      ));
      await DatabaseService.insertInspectionWindowError(InspectionWindowError(
        inspectionWindowId: wj,
        errorId: null,
        errorCode: 'CUSTOM-99',
        quantity: 1,
        severity: 'low',
        notes: 'w2',
      ));

      final rwaId = await DatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'R-EXP-1',
        projectNumber: 'JR',
        systemType: 'el',
        objectAddress: 'A',
      ));
      final rInsp = await DatabaseService.insertInspection({
        'clientName': 'C',
        'objectAddress': 'A',
        'date': '2026-12-07',
        'jobNumber': 'JR',
        'assetType': 'rwa',
      });
      final rj = await DatabaseService.insertInspectionRwa({
        'inspectionId': rInsp,
        'rwaSystemId': rwaId,
        'status': 'Inspected',
      });
      await DatabaseService.insertInspectionRwaError(InspectionRwaError(
        inspectionRwaId: rj,
        settingName: 'Zentrale',
        errorId: rwaCatId,
        errorCode: '1.1',
        quantity: 1,
        severity: 'high',
        notes: 'r1',
      ));
      await DatabaseService.insertInspectionRwaError(InspectionRwaError(
        inspectionRwaId: rj,
        settingName: 'Zentrale',
        errorId: null,
        errorCode: 'CUSTOM-99',
        quantity: 1,
        severity: 'low',
        notes: 'r2',
      ));

      // Verify Door export
      final dExport = await DatabaseService.getSingleInspectionExportData(dInsp);
      final dErrors = (dExport['doors'] as List).single['errors'] as List;
      expect(dErrors.length, equals(2));
      final dMapped = dErrors.firstWhere((e) => e['errorCode'] == '1.1');
      final dUnmapped = dErrors.firstWhere((e) => e['errorCode'] == 'CUSTOM-99');
      expect(dMapped['errorDesc'], equals('Tür-Beschreibung'));
      expect(dUnmapped['errorCode'], equals('CUSTOM-99'));

      // Verify Window export
      final wExport = await DatabaseService.getSingleInspectionExportData(wInsp);
      final wErrors = (wExport['windows'] as List).single['errors'] as List;
      expect(wErrors.length, equals(2));
      final wMapped = wErrors.firstWhere((e) => e['errorCode'] == '1.1');
      final wUnmapped = wErrors.firstWhere((e) => e['errorCode'] == 'CUSTOM-99');
      expect(wMapped['errorDesc'], equals('Fenster-Beschreibung'));
      expect(wUnmapped['errorCode'], equals('CUSTOM-99'));

      // Verify RWA export
      final rExport = await DatabaseService.getSingleInspectionExportData(rInsp);
      final rErrors = (rExport['rwaSystems'] as List).single['errors'] as List;
      expect(rErrors.length, equals(2));
      final rMapped = rErrors.firstWhere((e) => e['errorCode'] == '1.1');
      final rUnmapped = rErrors.firstWhere((e) => e['errorCode'] == 'CUSTOM-99');
      expect(rMapped['errorDesc'], equals('RWA-Beschreibung'));
      expect(rUnmapped['errorCode'], equals('CUSTOM-99'));
    });

    test('importAndMergePackage returns assetType == rwa for RWA packages',
        () async {
      // Seed a Door error '1.1' in Master DB first
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.1',
        description: 'Master Tür 1.1',
        category: 'Türen',
        assetType: 'door',
      ));

      // Create an RWA result package in Local DB with its own RWA error '1.1'
      await LocalDatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.1',
        description: 'Paket RWA 1.1',
        category: 'RWA',
        assetType: 'rwa',
      ));
      final rwaId = await LocalDatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'RWA-PKG-01',
        projectNumber: '26-RWA-PKG',
        systemType: 'elektrisch',
        objectAddress: 'Testallee 5',
      ));
      final inspId = await LocalDatabaseService.insertInspection({
        'clientName': 'RWA Kunde',
        'objectAddress': 'Testallee 5',
        'date': '2026-12-07',
        'jobNumber': '26-RWA-PKG',
        'assetType': 'rwa',
      });
      final jId = await LocalDatabaseService.insertInspectionRwa({
        'inspectionId': inspId,
        'rwaSystemId': rwaId,
        'status': 'Inspected',
      });
      await LocalDatabaseService.insertInspectionRwaError(InspectionRwaError(
        inspectionRwaId: jId,
        settingName: 'Zentrale',
        errorCode: '1.1',
        quantity: 1,
        severity: 'high',
        notes: 'RWA Testfehler',
      ));

      final pkgPath = p.join(tempDir.path, 'rwa_result_package.db');
      final workingPath = await LocalDatabaseService.getWorkingDbPath();
      await LocalDatabaseService.closeDb();
      await File(workingPath).copy(pkgPath);

      final report = await DatabaseService.importAndMergePackage(pkgPath);
      expect(report.assetType, equals('rwa'));
      expect(report.newRwaCount, equals(1));

      // Confirm Door '1.1' was NOT overwritten and RWA '1.1' was imported independently
      final door11 =
          (await DatabaseService.getAllErrorCatalog(assetType: 'door'))
              .firstWhere((e) => e.code == '1.1');
      final rwa11 = (await DatabaseService.getAllErrorCatalog(assetType: 'rwa'))
          .firstWhere((e) => e.code == '1.1');
      expect(door11.description, equals('Master Tür 1.1'));
      expect(rwa11.description, equals('Paket RWA 1.1'));
    });
  });
}
