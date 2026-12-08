import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/excel_data_importer.dart';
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

Window _makeWindow(String alias, String number, {bool ok = true}) => Window(
      windowAlias: alias,
      windowNumber: number,
      floor: 'EG',
      roomNumber: '101',
      roomDesignation: 'Büro',
      windowType: 'DKL',
      material: 'Holz',
      fittings: 'Schüco',
      wingDimensions: '1200x900',
      windowFunctionOK: ok,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('p1_window_test_');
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

  group('P1-1: Master DB importAndMergePackage Full Windows Support', () {
    test(
        'imports windows, statuses, defects, attachments, and counts accurately into Master DB',
        () async {
      await LocalDatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '9.21',
        description: 'Kammergetriebe Austausch',
        category: 'Fensterbeschläge',
        assetType: 'window',
      ));
      final pkgInsp = await LocalDatabaseService.insertInspection({
        'clientName': 'Fenster Master Kunde',
        'objectAddress': 'Alsterufer 12, Hamburg',
        'date': '2026-12-08',
        'jobNumber': '26-WIN-MERGE-01',
        'projectNumber': 'P-WIN-M1',
        'assetType': 'window',
      });
      final w1 = await LocalDatabaseService.insertWindow(
          _makeWindow('WIN-M-01', '01', ok: false));
      final w2 = await LocalDatabaseService.insertWindow(
          _makeWindow('WIN-M-02', '02', ok: true));
      final j1 = await LocalDatabaseService.insertInspectionWindow({
        'inspectionId': pkgInsp,
        'windowId': w1,
        'status': 'HasErrors',
        'notes': 'Getriebe klemmt',
      });
      await LocalDatabaseService.insertInspectionWindow({
        'inspectionId': pkgInsp,
        'windowId': w2,
        'status': 'Inspected',
      });
      await LocalDatabaseService.insertInspectionWindowError(
          InspectionWindowError(
        inspectionWindowId: j1,
        errorCode: '9.21',
        quantity: 1,
        severity: 'high',
        notes: 'Austausch nötig',
        attachments: 'base64_dummy_win_photo',
      ));

      final pkgPath = p.join(tempDir.path, 'win_result_package.db');
      await LocalDatabaseService.exportSelectiveInspectionsPackage(
          [pkgInsp], pkgPath);

      // Merge into Master DB
      final report = await DatabaseService.importAndMergePackage(pkgPath);
      expect(report.assetType, equals('window'));
      expect(report.newWindowsCount, equals(2));
      expect(report.totalErrorsImported, equals(1));
      expect(report.totalAttachmentsImported, equals(1));
      expect(report.doorChanges.length, equals(2));
      expect(report.doorChanges.every((c) => c.assetType == 'window'), isTrue);

      final masterInsps = await DatabaseService.getAllInspections();
      expect(masterInsps.length, equals(1));
      final mInspId = masterInsps.first['inspectionId'] as int;
      final masterWindows =
          await DatabaseService.getWindowsByInspectionId(mInspId);
      expect(masterWindows.length, equals(2));

      final exportData =
          await DatabaseService.getSingleInspectionExportData(mInspId);
      final expWin1 = (exportData['windows'] as List)
          .firstWhere((w) => w['windowAlias'] == 'WIN-M-01');
      final expErrors = expWin1['errors'] as List;
      expect(expErrors.length, equals(1));
      expect(expErrors.first['errorCode'], equals('9.21'));
      expect(expErrors.first['errorDesc'], equals('Kammergetriebe Austausch'));
      expect(expErrors.first['attachments'], equals('base64_dummy_win_photo'));
    });
  });

  group('P1-2: Local DB importAndMergePackage Windows Support (No PK Overwrite)',
      () {
    test('merges Window Job B alongside existing Window Job A cleanly',
        () async {
      final pkgInspB = await LocalDatabaseService.insertInspection({
        'clientName': 'Fenster B',
        'objectAddress': 'B-Weg 2',
        'date': '2026-12-08',
        'jobNumber': 'WIN-JOB-B',
        'assetType': 'window',
      });
      final wB = await LocalDatabaseService.insertWindow(
          _makeWindow('WIN-B-01', 'FB-1'));
      await LocalDatabaseService.insertInspectionWindow({
        'inspectionId': pkgInspB,
        'windowId': wB,
        'status': 'Inspected',
      });
      final pkgBPath = p.join(tempDir.path, 'win_job_b.db');
      await LocalDatabaseService.exportWorkingDb(pkgBPath);

      // Reset Local DB and create Window Job A with same raw IDs = 1
      await LocalDatabaseService.closeDb();
      final wPath = await LocalDatabaseService.getWorkingDbPath();
      if (File(wPath).existsSync()) File(wPath).deleteSync();

      final localInspA = await LocalDatabaseService.insertInspection({
        'clientName': 'Fenster A',
        'objectAddress': 'A-Weg 1',
        'date': '2026-12-07',
        'jobNumber': 'WIN-JOB-A',
        'assetType': 'window',
      });
      final wA = await LocalDatabaseService.insertWindow(
          _makeWindow('WIN-A-01', 'FA-1'));
      await LocalDatabaseService.insertInspectionWindow({
        'inspectionId': localInspA,
        'windowId': wA,
        'status': 'Inspected',
      });

      final report = await LocalDatabaseService.importAndMergePackage(pkgBPath);
      expect(report.assetType, equals('window'));
      expect(report.newWindowsCount, equals(1));

      final allInsps = await LocalDatabaseService.getAllInspections();
      expect(allInsps.length, equals(2));
      final allWins = await LocalDatabaseService.getAllWindows();
      expect(allWins.map((w) => w.windowAlias),
          containsAll(['WIN-A-01', 'WIN-B-01']));
    });
  });

  group('P1-4: Window Phase Consolidation to Erledigt', () {
    test(
        'consolidateJobToErledigt preserves companion windows & defects without orphaning them',
        () async {
      final w1 = await DatabaseService.insertWindow(
          _makeWindow('WIN-CONS-1', '01', ok: true));
      final w2 = await DatabaseService.insertWindow(
          _makeWindow('WIN-CONS-2', '02', ok: false));

      final wartungId = await DatabaseService.insertInspection({
        'clientName': 'Kunde W',
        'objectAddress': 'Straße 1',
        'date': '2026-10-01',
        'jobNumber': '26-WIN-CONS',
        'orderType': 'Wartung',
        'assetType': 'window',
      });
      await DatabaseService.insertInspectionWindow({
        'inspectionId': wartungId,
        'windowId': w1,
        'status': 'Inspected',
      });
      final w2WartungJ = await DatabaseService.insertInspectionWindow({
        'inspectionId': wartungId,
        'windowId': w2,
        'status': 'HasErrors',
      });
      await DatabaseService.insertInspectionWindowError(InspectionWindowError(
        inspectionWindowId: w2WartungJ,
        errorCode: '9.21',
        quantity: 1,
        severity: 'high',
        notes: 'Offen bei Wartung',
        resolutionStatus: 'Open',
      ));

      final reparaturId = await DatabaseService.insertInspection({
        'clientName': 'Kunde W',
        'objectAddress': 'Straße 1',
        'date': '2026-10-01',
        'repairDate': '2026-11-15',
        'jobNumber': '26-WIN-CONS',
        'orderType': 'Reparatur',
        'assetType': 'window',
      });
      final w2RepJ = await DatabaseService.insertInspectionWindow({
        'inspectionId': reparaturId,
        'windowId': w2,
        'status': 'Inspected',
      });
      await DatabaseService.insertInspectionWindowError(InspectionWindowError(
        inspectionWindowId: w2RepJ,
        errorCode: '9.21',
        quantity: 1,
        severity: 'high',
        notes: 'Behoben bei Reparatur',
        resolutionStatus: 'Resolved',
      ));

      final primaryId = await DatabaseService.consolidateJobToErledigt(
        jobNumber: '26-WIN-CONS',
        assetType: 'window',
      );
      expect(primaryId, isNotNull);

      final remainingInsps = await DatabaseService.getAllInspections();
      expect(remainingInsps.length, equals(1));
      expect(remainingInsps.first['orderType'], equals('Erledigt'));

      // Both w1 (moved from companion Wartung) AND w2 (authoritative Reparatur) must remain linked!
      final consolidatedWindows =
          await DatabaseService.getWindowsByInspectionId(primaryId!);
      expect(consolidatedWindows.length, equals(2));
      expect(consolidatedWindows.map((w) => w.windowAlias),
          containsAll(['WIN-CONS-1', 'WIN-CONS-2']));
    });
  });

  group('P1-5: Window Excel Re-Import Idempotency', () {
    test('re-importing same Window Excel workbook does not duplicate windows or errors',
        () async {
      final sampleFile = File(
          'test/test_data/mixed_testData/26-15614-AB P-000748 Rotenhäuser Str. 73, 21107 Hamburg Fenster Altbau final.xlsx');
      if (!sampleFile.existsSync()) return;

      await ExcelDataImporter.importFromFile(sampleFile);
      final db = await DatabaseService.getDb();
      final firstWinJunctions =
          (await db.query('inspection_windows')).length;
      final firstWinErrors =
          (await db.query('inspection_window_errors')).length;
      expect(firstWinJunctions, greaterThan(0));

      // Re-import the exact same workbook
      await ExcelDataImporter.importFromFile(sampleFile);
      final secondWinJunctions =
          (await db.query('inspection_windows')).length;
      final secondWinErrors =
          (await db.query('inspection_window_errors')).length;

      expect(secondWinJunctions, equals(firstWinJunctions));
      expect(secondWinErrors, equals(firstWinErrors));
    });
  });
}
