import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/craftnote_models.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/craftnote_api_service.dart';
import 'package:wartungstool/services/craftnote_sync_service.dart';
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

class _FakeDownloadCraftnoteApi extends CraftnoteApiService {
  final String sourceDbPath;
  _FakeDownloadCraftnoteApi(this.sourceDbPath);

  @override
  Future<File> downloadFile(String fileId, String savePath) async {
    return File(sourceDbPath).copy(savePath);
  }
}

Door _makeDoor(String alias, String number) => Door(
      id: null,
      pos: 1,
      doorAlias: alias,
      doorNumber: number,
      floor: 'EG',
      roomNumber: '01',
      roomDesignation: 'Flur',
      doorType: 'T30-1',
      wingCount: 1,
      material: 'Stahl',
      manufacturer: 'Hörmann',
      dinConfiguration: 'DIN L',
      closerType: 'TS 93',
      closingSequenceSystem: 'Nein',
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

/// Phase 1 — Point 4 (C3):
/// Verifies that downloading a Craftnote package in Inspector mode ONLY links the
/// newly imported inspection(s) and does NOT overwrite Craftnote linkage/status
/// on pre-existing local inspections.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('phase1_p4_cn_scope_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    await LocalDatabaseService.closeDb();
    await LocalDatabaseService.clearSyncedData();
  });

  tearDown(() async {
    await LocalDatabaseService.closeDb();
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Phase 1 Point 4: Craftnote Inspector Import Linkage Scope (C3)', () {
    test(
        '[P1-4.1 / C3] downloadAndImportPackage in Inspector mode must NOT overwrite craftnoteProjectId or syncStatus of pre-existing Local Job A',
        () async {
      // Description:
      // 1) Builds a real .db package for Job B (jobNumber='26-JOB-B', project 'proj-B-uuid').
      // 2) Resets Local DB and populates pre-existing Job A (jobNumber='26-JOB-A')
      //    already linked to 'proj-A-uuid' / 'file-A-id' with craftnoteSyncStatus='synced'.
      // 3) Calls CraftnoteSyncService.downloadAndImportPackage(..., isManagerMode: false)
      //    for Job B.
      //
      // Expected Result:
      // - Job B is imported and linked to 'proj-B-uuid' / 'file-B-id' with status 'downloaded'.
      // - Pre-existing Job A MUST retain craftnoteProjectId == 'proj-A-uuid',
      //   craftnoteFileId == 'file-A-id', and craftnoteSyncStatus == 'synced'
      //   so future uploads for Job A cannot be misrouted into Job B's Craftnote project.

      // Step 1: Build Job B package file
      final pkgInspB = await LocalDatabaseService.insertInspection({
        'clientName': 'Kunde B GmbH',
        'objectAddress': 'B-Straße 2',
        'date': '2026-12-08',
        'jobNumber': '26-JOB-B',
        'projectNumber': 'P-000200',
        'assetType': 'door',
      });
      final pkgDoorB = await LocalDatabaseService.insertDoor(
          _makeDoor('P000200-1-EG-01', 'TB-01'));
      await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': pkgInspB,
        'doorId': pkgDoorB,
        'status': 'Pending',
      });
      final pkgBPath = p.join(tempDir.path, 'job_b_craftnote.db');
      await LocalDatabaseService.exportWorkingDb(pkgBPath);

      // Step 2: Reset local DB and insert pre-existing Job A
      await LocalDatabaseService.closeDb();
      final workingPath = await LocalDatabaseService.getWorkingDbPath();
      if (File(workingPath).existsSync()) File(workingPath).deleteSync();

      final localInspA = await LocalDatabaseService.insertInspection({
        'clientName': 'Kunde A GmbH',
        'objectAddress': 'A-Straße 1',
        'date': '2026-12-07',
        'jobNumber': '26-JOB-A',
        'projectNumber': 'P-000100',
        'craftnoteProjectId': 'proj-A-uuid',
        'craftnoteFileId': 'file-A-id',
        'craftnoteSyncStatus': 'synced',
        'craftnoteLastSyncTime': '2026-12-07T15:00:00.000',
        'assetType': 'door',
      });
      final localDoorA = await LocalDatabaseService.insertDoor(
          _makeDoor('P000100-1-EG-01', 'TA-01'));
      await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': localInspA,
        'doorId': localDoorA,
        'status': 'Inspected',
      });

      // Step 3: Download & import Job B from Craftnote in Inspector mode
      final syncService = CraftnoteSyncService(
        apiService: _FakeDownloadCraftnoteApi(pkgBPath),
        overrideOnlineStatus: true,
      );
      final projectB = CraftnoteProject(
        id: 'proj-B-uuid',
        name: '26-JOB-B Kunde B',
        orderNumber: '26-JOB-B',
      );
      final fileB = CraftnoteFile(
        id: 'file-B-id',
        name: '26-JOB-B_Kunde_B.db',
        type: 'DOCUMENT',
      );

      final result = await syncService.downloadAndImportPackage(
        project: projectB,
        file: fileB,
        isManagerMode: false,
      );
      expect(result.success, isTrue, reason: result.message);

      // Verify both inspections exist and Job A was NOT overwritten with Job B's Craftnote IDs
      final allInsps = await LocalDatabaseService.getAllInspections();
      expect(allInsps.length, equals(2));

      final rowA = allInsps.firstWhere((i) => i['jobNumber'] == '26-JOB-A');
      final rowB = allInsps.firstWhere((i) => i['jobNumber'] == '26-JOB-B');

      expect(rowB['craftnoteProjectId'], equals('proj-B-uuid'));
      expect(rowB['craftnoteFileId'], equals('file-B-id'));
      expect(rowB['craftnoteSyncStatus'], equals('downloaded'));

      expect(
        rowA['craftnoteProjectId'],
        equals('proj-A-uuid'),
        reason:
            'C3: downloadAndImportPackage overwrote pre-existing Job A craftnoteProjectId with Job B project UUID!',
      );
      expect(rowA['craftnoteFileId'], equals('file-A-id'),
          reason: 'C3: Job A craftnoteFileId was overwritten');
      expect(rowA['craftnoteSyncStatus'], equals('synced'),
          reason: 'C3: Job A syncStatus was reset to downloaded');
    });
  });
}
