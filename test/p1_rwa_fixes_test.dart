import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/services/rwa_excel_importer.dart';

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
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('p1_rwa_test_');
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

  group('P1-1 & P1-2: Master & Local RWA Package Merge Metrics + No PK Collision',
      () {
    test(
        'Master importAndMergePackage reports RWA error counts, attachments & per-system errorCount',
        () async {
      await LocalDatabaseService.insertErrorCatalog(ErrorCatalog(
        code: 'RWA-FT-001',
        description: 'Feuertaster korrodiert',
        category: 'Feuertaster',
        assetType: 'rwa',
      ));
      final pkgInsp = await LocalDatabaseService.insertInspection({
        'clientName': 'RWA Master Kunde',
        'objectAddress': 'Deichstraße 21',
        'date': '2026-12-08',
        'jobNumber': '26-RWA-M1',
        'assetType': 'rwa',
      });
      final rwaId = await LocalDatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'RWA-M-01',
        projectNumber: 'P-RWA-M1',
        systemType: 'elektrisch',
        objectAddress: 'Deichstraße 21',
      ));
      final jId = await LocalDatabaseService.insertInspectionRwa({
        'inspectionId': pkgInsp,
        'rwaSystemId': rwaId,
        'status': 'Completed',
      });
      await LocalDatabaseService.insertInspectionRwaError(InspectionRwaError(
        inspectionRwaId: jId,
        settingName: 'Feuertaster',
        errorCode: 'RWA-FT-001',
        quantity: 1,
        severity: 'high',
        notes: 'Gehäuse defekt',
        attachments: 'base64_rwa_photo',
      ));

      final pkgPath = p.join(tempDir.path, 'rwa_master_pkg.db');
      await LocalDatabaseService.exportSelectiveInspectionsPackage(
          [pkgInsp], pkgPath);

      final report = await DatabaseService.importAndMergePackage(pkgPath);
      expect(report.assetType, equals('rwa'));
      expect(report.newRwaCount, equals(1));
      expect(report.totalErrorsImported, equals(1));
      expect(report.totalAttachmentsImported, equals(1));
      expect(report.doorChanges.single.assetType, equals('rwa'));
      expect(report.doorChanges.single.errorCount, equals(1));
    });

    test('Local importAndMergePackage merges RWA Job B alongside RWA Job A without PK overwrite',
        () async {
      final pkgInspB = await LocalDatabaseService.insertInspection({
        'clientName': 'RWA B',
        'objectAddress': 'B-Weg 2',
        'date': '2026-12-08',
        'jobNumber': 'RWA-JOB-B',
        'assetType': 'rwa',
      });
      final rwaB = await LocalDatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'RWA-B-01',
        projectNumber: 'PB',
        systemType: 'el',
        objectAddress: 'B-Weg 2',
      ));
      final jB = await LocalDatabaseService.insertInspectionRwa({
        'inspectionId': pkgInspB,
        'rwaSystemId': rwaB,
        'status': 'Completed',
      });
      await LocalDatabaseService.insertInspectionRwaError(InspectionRwaError(
        inspectionRwaId: jB,
        settingName: 'Zentrale',
        errorCode: 'RWA-Z-01',
        quantity: 1,
        severity: 'high',
        notes: 'Akku schwach',
      ));
      final pkgBPath = p.join(tempDir.path, 'rwa_job_b.db');
      await LocalDatabaseService.exportWorkingDb(pkgBPath);

      // Reset Local DB and seed RWA Job A with same raw PKs = 1
      await LocalDatabaseService.closeDb();
      final wPath = await LocalDatabaseService.getWorkingDbPath();
      if (File(wPath).existsSync()) File(wPath).deleteSync();

      final localInspA = await LocalDatabaseService.insertInspection({
        'clientName': 'RWA A',
        'objectAddress': 'A-Weg 1',
        'date': '2026-12-07',
        'jobNumber': 'RWA-JOB-A',
        'assetType': 'rwa',
      });
      final rwaA = await LocalDatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'RWA-A-01',
        projectNumber: 'PA',
        systemType: 'CO2',
        objectAddress: 'A-Weg 1',
      ));
      await LocalDatabaseService.insertInspectionRwa({
        'inspectionId': localInspA,
        'rwaSystemId': rwaA,
        'status': 'Completed',
      });

      final report = await LocalDatabaseService.importAndMergePackage(pkgBPath);
      expect(report.assetType, equals('rwa'));
      expect(report.newRwaCount, equals(1));
      expect(report.totalErrorsImported, equals(1));

      final allInsps = await LocalDatabaseService.getAllInspections();
      expect(allInsps.length, equals(2));
      final allRwas = await LocalDatabaseService.getAllRwaSystems();
      expect(allRwas.map((r) => r.systemAlias),
          containsAll(['RWA-A-01', 'RWA-B-01']));
    });
  });

  group('P1-4: RWA Cloning & Phase Consolidation to Erledigt', () {
    test(
        'createAuftragFromLatestInspection clones RWA systems, settings & open defects in Master & Local DBs',
        () async {
      // Master DB RWA cloning
      final rwaId = await DatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'RWA-CLONE-01',
        projectNumber: 'P-RWA-CL',
        systemType: 'elektrisch',
        objectAddress: 'Cloneweg 5',
      ));
      final insp1 = await DatabaseService.insertInspection({
        'clientName': 'Kunde RWA',
        'projectNumber': 'P-RWA-CL',
        'objectAddress': 'Cloneweg 5',
        'date': '2026-10-01',
        'jobNumber': '26-RWA-01',
        'orderType': 'Wartung',
        'assetType': 'rwa',
      });
      final j1 = await DatabaseService.insertInspectionRwa({
        'inspectionId': insp1,
        'rwaSystemId': rwaId,
        'status': 'Completed',
        'notes': 'Notiz offen',
      });
      await DatabaseService.saveRwaInspectionSettings(j1, [
        RwaInspectionSetting(
          inspectionRwaId: j1,
          settingName: 'Feuertaster',
          result: 'DEFECT',
          rawResult: 'Mangel',
          annotation: 'Defekt',
        ),
      ]);
      await DatabaseService.insertInspectionRwaError(InspectionRwaError(
        inspectionRwaId: j1,
        settingName: 'Feuertaster',
        errorCode: 'RWA-FT-001',
        quantity: 1,
        severity: 'high',
        notes: 'Offener Mangel',
        resolutionStatus: 'Open',
      ));
      await DatabaseService.insertInspectionRwaError(InspectionRwaError(
        inspectionRwaId: j1,
        settingName: 'Zentrale',
        errorCode: 'RWA-Z-001',
        quantity: 1,
        severity: 'low',
        notes: 'Schon behoben',
        resolutionStatus: 'Resolved',
      ));

      final insp2 = await DatabaseService.createAuftragFromLatestInspection(
        clientName: 'Kunde RWA',
        projectNumber: 'P-RWA-CL',
        objectAddress: 'Cloneweg 5',
        jobNumber: '26-RWA-02',
        date: DateTime(2026, 11, 15),
        repairDate: DateTime(2026, 11, 15),
        orderType: 'Reparatur',
        assetType: 'rwa',
        cloneDoors: true,
      );

      final clonedRwas = await DatabaseService.getRwaSystemsByInspectionId(insp2);
      expect(clonedRwas.length, equals(1));
      expect(clonedRwas.single.systemAlias, equals('RWA-CLONE-01'));
      final j2 = (await DatabaseService.getInspectionRwasByInspectionId(insp2))
          .single['id'] as int;
      final clonedErrs = await DatabaseService.getInspectionRwaErrors(j2);
      expect(clonedErrs.length, equals(1));
      expect(clonedErrs.single.errorCode, equals('RWA-FT-001'));
      final clonedSettings = await DatabaseService.getRwaInspectionSettings(j2);
      expect(clonedSettings.length, equals(1));

      // Local DB RWA cloning
      final lRwaId = await LocalDatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'L-RWA-CLONE-01',
        projectNumber: 'P-LRWA',
        systemType: 'elektrisch',
        objectAddress: 'Localweg 1',
      ));
      final lInsp1 = await LocalDatabaseService.insertInspection({
        'clientName': 'Local RWA',
        'projectNumber': 'P-LRWA',
        'objectAddress': 'Localweg 1',
        'date': '2026-10-01',
        'jobNumber': 'L-RWA-01',
        'orderType': 'Wartung',
        'assetType': 'rwa',
      });
      await LocalDatabaseService.insertInspectionRwa({
        'inspectionId': lInsp1,
        'rwaSystemId': lRwaId,
        'status': 'Completed',
      });
      final lInsp2 =
          await LocalDatabaseService.createAuftragFromLatestInspection(
        clientName: 'Local RWA',
        projectNumber: 'P-LRWA',
        objectAddress: 'Localweg 1',
        jobNumber: 'L-RWA-02',
        date: DateTime(2026, 12, 8),
        orderType: 'Wartung',
        assetType: 'rwa',
        cloneDoors: true,
      );
      final lCloned =
          await LocalDatabaseService.getRwaSystemsByInspectionId(lInsp2);
      expect(lCloned.length, equals(1));
    });

    test(
        'consolidateJobToErledigt preserves companion RWA systems, settings & errors',
        () async {
      final r1 = await DatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'RWA-CONS-1',
        projectNumber: 'PC',
        systemType: 'el',
        objectAddress: 'Str 1',
      ));
      final r2 = await DatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'RWA-CONS-2',
        projectNumber: 'PC',
        systemType: 'el',
        objectAddress: 'Str 1',
      ));

      final wartungId = await DatabaseService.insertInspection({
        'clientName': 'Kunde C',
        'objectAddress': 'Str 1',
        'date': '2026-10-01',
        'jobNumber': '26-RWA-CONS',
        'orderType': 'Wartung',
        'assetType': 'rwa',
      });
      await DatabaseService.insertInspectionRwa({
        'inspectionId': wartungId,
        'rwaSystemId': r1,
        'status': 'Completed',
      });
      await DatabaseService.insertInspectionRwa({
        'inspectionId': wartungId,
        'rwaSystemId': r2,
        'status': 'Completed',
      });

      final reparaturId = await DatabaseService.insertInspection({
        'clientName': 'Kunde C',
        'objectAddress': 'Str 1',
        'date': '2026-10-01',
        'repairDate': '2026-11-20',
        'jobNumber': '26-RWA-CONS',
        'orderType': 'Reparatur',
        'assetType': 'rwa',
      });
      await DatabaseService.insertInspectionRwa({
        'inspectionId': reparaturId,
        'rwaSystemId': r2,
        'status': 'Completed',
      });

      final primaryId = await DatabaseService.consolidateJobToErledigt(
        jobNumber: '26-RWA-CONS',
        assetType: 'rwa',
      );
      expect(primaryId, isNotNull);

      final insps = await DatabaseService.getAllInspections();
      expect(insps.length, equals(1));
      expect(insps.first['orderType'], equals('Erledigt'));
      final rwas = await DatabaseService.getRwaSystemsByInspectionId(primaryId!);
      expect(rwas.length, equals(2));
      expect(rwas.map((r) => r.systemAlias),
          containsAll(['RWA-CONS-1', 'RWA-CONS-2']));
    });
  });

  group('P1-5: RwaExcelImporter clientName/inspectorName & Idempotent Re-Import',
      () {
    test(
        'stores technician in inspectorName (not clientName) and re-import does not duplicate rows',
        () async {
      final sampleFile = File(
          'test/test_data/mixed_testData/26-15443-AB P-000623 Deichstraße 21 RWA final.xlsx');
      if (!sampleFile.existsSync()) return;

      final firstResult = await RwaExcelImporter.importFromFile(sampleFile);
      expect(firstResult.sheetsProcessed, greaterThan(0));

      final db = await DatabaseService.getDb();
      final firstInsps = await db.query('inspections');
      final firstJuncs = await db.query('inspection_rwa');
      final firstSettings = await db.query('inspection_rwa_settings');
      final firstErrors = await db.query('inspection_rwa_errors');

      // inspectorName must be populated and clientName must NOT equal technician name when different
      expect(firstInsps.first['inspectorName'], isNotNull);
      expect(
          firstInsps.first['inspectorName'].toString().trim().isNotEmpty, isTrue);
      expect(firstInsps.first['clientName'],
          isNot(equals(firstInsps.first['inspectorName'])));

      // Re-import the exact same RWA file -> zero duplicates!
      await RwaExcelImporter.importFromFile(sampleFile);
      expect((await db.query('inspections')).length, equals(firstInsps.length));
      expect((await db.query('inspection_rwa')).length, equals(firstJuncs.length));
      expect((await db.query('inspection_rwa_settings')).length,
          equals(firstSettings.length));
      expect((await db.query('inspection_rwa_errors')).length,
          equals(firstErrors.length));
    });
  });
}
