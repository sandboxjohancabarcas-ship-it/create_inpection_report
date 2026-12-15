import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/craftnote_models.dart';
import 'package:wartungstool/services/craftnote_api_service.dart';
import 'package:wartungstool/services/craftnote_credentials_service.dart';
import 'package:wartungstool/services/craftnote_sync_service.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';

class MockPathProviderPlatform extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  final Directory tempDir = Directory.systemTemp.createTempSync('cn_sync_test_');

  @override
  Future<String?> getTemporaryPath() async => tempDir.path;

  @override
  Future<String?> getApplicationSupportPath() async => tempDir.path;

  @override
  Future<String?> getApplicationDocumentsPath() async => tempDir.path;

  @override
  Future<String?> getDownloadsPath() async => tempDir.path;
}

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    PathProviderPlatform.instance = MockPathProviderPlatform();
  });

  group('CraftnoteSyncService Unit Tests', () {
    late CraftnoteSyncService syncService;

    setUp(() async {
      CraftnoteCredentialsService.resetToDefaults();
      CraftnoteCredentialsService.setMockMode(true);

      // Clean local and main tables
      final localDb = await LocalDatabaseService.getDb();
      await localDb.delete('doors');
      await localDb.delete('inspections');
      await localDb.delete('inspection_doors');
      await localDb.delete('inspection_door_errors');
      await localDb.delete('craftnote_upload_queue');

      final mainDb = await DatabaseService.getDb();
      await mainDb.delete('doors');
      await mainDb.delete('inspections');
      await mainDb.delete('inspection_doors');
      await mainDb.delete('inspection_door_errors');

      syncService = CraftnoteSyncService(
        apiService: CraftnoteApiService(),
      );
    });

    test('hasInternetConnection respects override and mock mode', () async {
      // In mock mode it should default to true
      expect(await syncService.hasInternetConnection(), isTrue);

      // Explicit offline override
      syncService.overrideOnlineStatus = false;
      expect(await syncService.hasInternetConnection(), isFalse);

      // Explicit online override
      syncService.overrideOnlineStatus = true;
      expect(await syncService.hasInternetConnection(), isTrue);
    });

    test('completeAndUploadFromLocalDb enqueues task into offline queue when device is offline', () async {
      CraftnoteCredentialsService.setTestMode(false);
      syncService.overrideOnlineStatus = false;

      // 1. Insert local door & inspection with linked Craftnote project
      final localDb = await LocalDatabaseService.getDb();
      await localDb.insert('doors', {
        'id': 101,
        'doorAlias': 'OFFLINE-DOOR-01',
        'doorNumber': 'T-101',
        'floor': 'EG',
        'roomDesignation': 'Haupteingang',
        'doorType': 'T30',
      });

      await localDb.insert('inspections', {
        'inspectionId': 201,
        'clientName': 'Kunde Offline AG',
        'objectAddress': 'Musterstr. 10, Hamburg',
        'jobNumber': '26-99999-AB',
        'inspectorName': 'Max Prüfer',
        'craftnoteProjectId': 'CN-PROJ-OFFLINE-01',
        'craftnoteSyncStatus': 'downloaded',
      });

      await localDb.insert('inspection_doors', {
        'id': 301,
        'inspectionId': 201,
        'doorId': 101,
        'status': 'Inspected',
        'notes': 'Türprüfung offline erfolgreich',
      });

      // 2. Execute complete and upload in offline state
      final result = await syncService.completeAndUploadFromLocalDb(inspectionId: 201);

      expect(result.success, isTrue);
      expect(result.isQueuedOffline, isTrue);
      expect(result.queueId, isNotNull);
      expect(result.message, contains('Offline-Modus'));

      // 3. Verify SQLite local state
      final pendingQueue = await LocalDatabaseService.getPendingCraftnoteUploads();
      expect(pendingQueue.length, 1);
      expect(pendingQueue.first.craftnoteProjectId, 'CN-PROJ-OFFLINE-01');
      expect(pendingQueue.first.inspectionId, 201);
      expect(File(pendingQueue.first.packageFilePath).existsSync(), isTrue);

      final updatedInsp = await LocalDatabaseService.getInspectionById(201);
      expect(updatedInsp?['craftnoteSyncStatus'], 'queued');
    });

    test('completeAndUploadFromLocalDb uploads directly when device is online', () async {
      CraftnoteCredentialsService.setTestMode(false);
      syncService.overrideOnlineStatus = true;

      // 1. Insert local door & inspection
      final localDb = await LocalDatabaseService.getDb();
      await localDb.insert('doors', {
        'id': 102,
        'doorAlias': 'ONLINE-DOOR-01',
        'doorNumber': 'T-102',
        'floor': '1.OG',
        'doorType': 'T90',
      });

      await localDb.insert('inspections', {
        'inspectionId': 202,
        'clientName': 'Kunde Online GmbH',
        'objectAddress': 'Hauptstr. 5, Berlin',
        'jobNumber': '26-88888-AB',
        'inspectorName': 'Erika Mustermann',
        'craftnoteProjectId': 'CN-PROJ-ONLINE-01',
        'craftnoteSyncStatus': 'downloaded',
      });

      await localDb.insert('inspection_doors', {
        'id': 302,
        'inspectionId': 202,
        'doorId': 102,
        'status': 'Inspected',
      });

      // 2. Execute complete and upload in online state
      final result = await syncService.completeAndUploadFromLocalDb(inspectionId: 202);

      expect(result.success, isTrue);
      expect(result.isQueuedOffline, isFalse);
      expect(result.uploadedDbFileId, isNotNull);
      expect(result.message, contains('erfolgreich'));

      // 3. Verify queue remains empty and inspection status is 'synced'
      final pendingQueue = await LocalDatabaseService.getPendingCraftnoteUploads();
      expect(pendingQueue, isEmpty);

      final updatedInsp = await LocalDatabaseService.getInspectionById(202);
      expect(updatedInsp?['craftnoteSyncStatus'], 'synced');
      expect(updatedInsp?['craftnoteFileId'], result.uploadedDbFileId);
    });

    test('processPendingUploadQueue processes offline queued items when connection restores', () async {
      CraftnoteCredentialsService.setTestMode(false);
      // 1. Manually enqueue an offline item
      final tempDocDir = Directory.systemTemp.createTempSync('queue_test_');
      final dummyPkgFile = File('${tempDocDir.path}/test_pkg.db');
      await dummyPkgFile.writeAsString('DUMMY_SQLITE_PACKAGE');

      final queueId = await LocalDatabaseService.enqueueCraftnoteUpload(
        CraftnoteUploadQueueItem(
          inspectionId: 777,
          craftnoteProjectId: 'CN-PROJ-QUEUE-01',
          packageFilePath: dummyPkgFile.path,
          queuedAt: DateTime.now().toIso8601String(),
        ),
      );
      expect(queueId, greaterThan(0));

      // 2. When still offline, processPendingUploadQueue skips processing
      syncService.overrideOnlineStatus = false;
      var report = await syncService.processPendingUploadQueue();
      expect(report.processed, 0);

      // 3. When online, processPendingUploadQueue uploads and clears queue item
      syncService.overrideOnlineStatus = true;
      report = await syncService.processPendingUploadQueue();

      expect(report.processed, 1);
      expect(report.succeeded, 1);
      expect(report.failed, 0);

      final remainingQueue = await LocalDatabaseService.getPendingCraftnoteUploads();
      expect(remainingQueue, isEmpty);
    });

    test('exportInspectionFromMasterDb creates package and updates Master DB status', () async {
      CraftnoteCredentialsService.setTestMode(false);
      syncService.overrideOnlineStatus = true;

      // 1. Insert door and inspection in Master DB
      final mainDb = await DatabaseService.getDb();
      await mainDb.insert('doors', {
        'id': 501,
        'doorAlias': 'MASTER-DOOR-01',
        'doorNumber': 'T-501',
        'floor': 'EG',
        'doorType': 'T30',
      });

      await mainDb.insert('inspections', {
        'inspectionId': 601,
        'clientName': 'Master Kunde AG',
        'objectAddress': 'Industriestr. 1, Köln',
        'jobNumber': '26-77777-AB',
        'inspectorName': 'Chef',
        'craftnoteSyncStatus': 'none',
      });

      await mainDb.insert('inspection_doors', {
        'id': 701,
        'inspectionId': 601,
        'doorId': 501,
        'status': 'Planned',
      });

      // 2. Export inspection from Master DB
      final result = await syncService.exportInspectionFromMasterDb(
        inspectionId: 601,
        craftnoteProjectId: CraftnoteCredentialsService.testProjectId,
      );

      expect(result.success, isTrue);
      expect(result.uploadedDbFileId, isNotNull);

      // 3. Verify Master DB inspection was updated
      final updatedInsp = await DatabaseService.getInspectionById(601);
      expect(updatedInsp?['craftnoteProjectId'], CraftnoteCredentialsService.testProjectId);
      expect(updatedInsp?['craftnoteSyncStatus'], 'synced');
      expect(updatedInsp?['craftnoteFileId'], result.uploadedDbFileId);
    });

    test('resolveProjectStandardFolders resolves Wartungslisten and Fotomaterial folders', () async {
      final folders = await syncService.resolveProjectStandardFolders('CN-PROJ-TEST-01');

      expect(folders.hasWartungslisten, isTrue);
      expect(folders.wartungslistenFolderId, 'CN-FOLDER-WARTUNGLISTEN');
      expect(folders.hasFotomaterial, isTrue);
      expect(folders.fotomaterialFolderId, 'CN-FOLDER-FOTOMATERIAL');
      expect(folders.formatFolderInfo(), contains('Wartungslisten'));
      expect(folders.formatFolderInfo(), contains('Fotomaterial'));
    });

    test('syncInspectionPhotos extracts defect photos and uploads them with deduplication', () async {
      // 1. Insert door, inspection, inspection_door, and error with photo in Master DB
      final mainDb = await DatabaseService.getDb();
      await mainDb.insert('doors', {
        'id': 801,
        'doorAlias': 'FOTO-DOOR-01',
        'doorNumber': 'T-801',
        'floor': '1.OG',
        'doorType': 'T30',
      });

      await mainDb.insert('inspections', {
        'inspectionId': 901,
        'clientName': 'Foto Kunde GmbH',
        'objectAddress': 'Fotoweg 12, Köln',
        'jobNumber': '26-00251-AN',
        'inspectorName': 'Foto Prüfer',
        'craftnoteSyncStatus': 'none',
      });

      await mainDb.insert('inspection_doors', {
        'id': 1001,
        'inspectionId': 901,
        'doorId': 801,
        'status': 'Inspected',
      });

      // Valid base64 payload for a small dummy jpg
      final dummyBase64 = base64Encode(utf8.encode('DUMMY_PHOTO_BYTES_123'));
      await mainDb.insert('inspection_door_errors', {
        'id': 2001,
        'inspectionDoorId': 1001,
        'errorCode': 'E101',
        'notes': 'Tür schließt nicht dicht',
        'attachments': dummyBase64,
      });

      // 2. Sync photos
      final photoResult = await syncService.syncInspectionPhotos(
        inspectionId: 901,
        craftnoteProjectId: 'CN-PROJ-TEST-01',
        isManagerMode: true,
      );

      expect(photoResult.totalPhotos, 1);
      expect(photoResult.uploadedPhotos, 1);
      expect(photoResult.skippedPhotos, 0);
      expect(photoResult.uploadedFileNames, contains('FOTO-DOOR-01_Fehler_E101_1.jpg'));
    });

    test('exportInspectionFromMasterDb with syncPhotos routes .db to Wartungslisten and synchronizes photos', () async {
      // 1. Setup inspection with photo
      final mainDb = await DatabaseService.getDb();
      await mainDb.insert('doors', {
        'id': 802,
        'doorAlias': 'SYNC-DOOR-02',
        'doorNumber': 'T-802',
        'floor': '2.OG',
        'doorType': 'T90',
      });

      await mainDb.insert('inspections', {
        'inspectionId': 902,
        'clientName': 'Auto Route AG',
        'objectAddress': 'Industriestr. 99, Berlin',
        'jobNumber': '26-00251-AN',
        'inspectorName': 'Chef',
        'craftnoteSyncStatus': 'none',
      });

      await mainDb.insert('inspection_doors', {
        'id': 1002,
        'inspectionId': 902,
        'doorId': 802,
        'status': 'Planned',
      });

      final dummyBase64 = base64Encode(utf8.encode('DUMMY_PHOTO_BYTES_456'));
      await mainDb.insert('inspection_door_errors', {
        'id': 2002,
        'inspectionDoorId': 1002,
        'errorCode': 'E202',
        'notes': 'Dichtung beschädigt',
        'attachments': dummyBase64,
      });

      // 2. Export with syncPhotos: true
      final syncResult = await syncService.exportInspectionFromMasterDb(
        inspectionId: 902,
        craftnoteProjectId: 'CN-PROJ-TEST-01',
        syncPhotos: true,
      );

      expect(syncResult.success, isTrue);
      expect(syncResult.wartungslistenFolderId, 'CN-FOLDER-WARTUNGLISTEN');
      expect(syncResult.fotomaterialFolderId, 'CN-FOLDER-FOTOMATERIAL');
      expect(syncResult.totalPhotos, 1);
      expect(syncResult.uploadedPhotos, 1);
      expect(syncResult.message, contains('Wartungslisten'));
    });

    test('test mode redirects uploads from production project ID to testProjectId', () async {
      CraftnoteCredentialsService.setTestMode(true);

      final mainDb = await DatabaseService.getDb();
      await mainDb.insert('doors', {
        'id': 803,
        'doorAlias': 'PROD-DOOR-01',
        'doorNumber': 'T-803',
      });
      await mainDb.insert('inspections', {
        'inspectionId': 903,
        'clientName': 'Produktiv Kunde',
        'jobNumber': '23-09574-AB',
        'craftnoteSyncStatus': 'none',
      });
      await mainDb.insert('inspection_doors', {
        'id': 1003,
        'inspectionId': 903,
        'doorId': 803,
      });

      final result = await syncService.exportInspectionFromMasterDb(
        inspectionId: 903,
        craftnoteProjectId: 'REAL-PROD-PROJECT-UUID-1234',
        syncPhotos: false,
      );

      expect(result.success, isTrue);
      // Test Mode must redirect to sandbox WITHOUT poisoning Master DB craftnoteProjectId
      final updated = await DatabaseService.getInspectionById(903);
      expect(updated?['craftnoteProjectId'], isNull);
      expect(result.message, contains('Sandbox-Testprojekt'));
    });

    test('production mode allows uploads directly to requested project ID', () async {
      CraftnoteCredentialsService.setTestMode(false);

      final mainDb = await DatabaseService.getDb();
      await mainDb.insert('doors', {
        'id': 804,
        'doorAlias': 'PROD-DOOR-02',
        'doorNumber': 'T-804',
      });
      await mainDb.insert('inspections', {
        'inspectionId': 904,
        'clientName': 'Live Kunde',
        'jobNumber': '24-11111-AB',
        'craftnoteSyncStatus': 'none',
      });
      await mainDb.insert('inspection_doors', {
        'id': 1004,
        'inspectionId': 904,
        'doorId': 804,
      });

      final result = await syncService.exportInspectionFromMasterDb(
        inspectionId: 904,
        craftnoteProjectId: 'PROD-ALLOWED-PROJECT-UUID',
        syncPhotos: false,
      );

      expect(result.success, isTrue);
      final updated = await DatabaseService.getInspectionById(904);
      expect(updated?['craftnoteProjectId'], 'PROD-ALLOWED-PROJECT-UUID');
      expect(result.message, isNot(contains('Sandbox-Testprojekt')));
    });

    test('getProjectDbPackages resolves sqlite packages prioritizing Wartungslisten folder', () async {
      final packages = await syncService.getProjectDbPackages('CN-PROJ-MOCK-01');
      expect(packages.isNotEmpty, isTrue);
      expect(packages.every((p) => p.isSqliteDatabase || p.name.endsWith('.db')), isTrue);
    });

    test('importProjectJobPackage returns error if no package exists in project', () async {
      const emptyProject = CraftnoteProject(
        id: 'CN-EMPTY-PROJ',
        name: 'Empty Project Without DB',
        orderNumber: '99-00000-XX',
      );

      final result = await syncService.importProjectJobPackage(project: emptyProject);
      expect(result.success, isFalse);
      expect(result.message, contains('kein Wartungspaket (.db) gefunden'));
    });

    test('importProjectJobPackage in test mode checks sandbox test project if target project has no package', () async {
      CraftnoteCredentialsService.setTestMode(true);
      const emptyProjectWithKnownOrder = CraftnoteProject(
        id: 'CN-EMPTY-PROJ',
        name: 'Empty Target Project',
        orderNumber: '26-15440-AB',
      );

      final result = await syncService.importProjectJobPackage(
        project: emptyProjectWithKnownOrder,
        isManagerMode: true,
      );
      expect(result.success, isTrue);
      expect(result.message, contains('Prüfergebnis erfolgreich aus Craftnote importiert'));
    });

    test('completeAndUploadFromLocalDb resolves project by orderNumber, routes to Wartungslisten and Fotomaterial, and enforces test mode sandbox guard', () async {
      syncService.overrideOnlineStatus = true;
      CraftnoteCredentialsService.setTestMode(true);

      final localDb = await LocalDatabaseService.getDb();
      await localDb.insert('doors', {
        'id': 105,
        'doorAlias': 'INSP-DOOR-01',
        'doorNumber': 'T-105',
        'floor': 'EG',
        'doorType': 'T30',
      });

      // Inspection with live job number matching mock project CN-PROJ-MOCK-01 (orderNumber: 26-15440-AB)
      await localDb.insert('inspections', {
        'inspectionId': 205,
        'clientName': 'Universitätsklinikum Hamburg',
        'jobNumber': '26-15440-AB',
        'inspectorName': 'Tom Prüfer',
        'craftnoteSyncStatus': 'inProgress',
      });

      await localDb.insert('inspection_doors', {
        'id': 305,
        'inspectionId': 205,
        'doorId': 105,
        'status': 'Inspected',
      });

      // Insert defect error with a photo in base64
      final dummyBase64 = base64Encode(utf8.encode('DUMMY_PHOTO_BYTES_INSP_123'));
      await localDb.insert('inspection_door_errors', {
        'id': 405,
        'inspectionDoorId': 305,
        'errorCode': 'E501',
        'notes': 'Schließer defekt',
        'attachments': dummyBase64,
      });

      final result = await syncService.completeAndUploadFromLocalDb(inspectionId: 205);

      expect(result.success, isTrue);
      expect(result.isQueuedOffline, isFalse);
      expect(result.uploadedDbFileId, isNotNull);
      // Feedback contains project name and orderNumber from search
      expect(result.message, contains('Universitätsklinikum Hamburg Haus 4'));
      expect(result.message, contains('26-15440-AB'));
      // Sandbox protection notice present in test mode
      expect(result.message, contains('Sandbox-Testprojekt'));
      expect(result.message, contains('26-00251-AN'));
      // Folders resolved
      expect(result.wartungslistenFolderId, 'CN-FOLDER-WARTUNGLISTEN');
      expect(result.fotomaterialFolderId, 'CN-FOLDER-FOTOMATERIAL');
      // Photo uploaded to Fotomaterial
      expect(result.uploadedPhotos, 1);

      // Test Mode sandbox upload must NOT overwrite Local DB production sync status or projectId
      final updatedInsp = await LocalDatabaseService.getInspectionById(205);
      expect(updatedInsp?['craftnoteSyncStatus'], 'inProgress');
      expect(updatedInsp?['craftnoteProjectId'], isNull);
    });

    test('completeAndUploadFromLocalDb in production mode uploads directly to found project ID', () async {
      syncService.overrideOnlineStatus = true;
      CraftnoteCredentialsService.setTestMode(false);

      final localDb = await LocalDatabaseService.getDb();
      await localDb.insert('doors', {
        'id': 106,
        'doorAlias': 'PROD-INSP-DOOR-01',
        'doorNumber': 'T-106',
        'floor': '1.OG',
        'doorType': 'T90',
      });

      // Inspection matching CN-PROJ-MOCK-02 (orderNumber: 25-13966-AB)
      await localDb.insert('inspections', {
        'inspectionId': 206,
        'clientName': 'Polizeipräsidium',
        'jobNumber': '25-13966-AB',
        'inspectorName': 'Chefprüfer',
        'craftnoteSyncStatus': 'inProgress',
      });

      await localDb.insert('inspection_doors', {
        'id': 306,
        'inspectionId': 206,
        'doorId': 106,
        'status': 'Inspected',
      });

      final result = await syncService.completeAndUploadFromLocalDb(inspectionId: 206);

      expect(result.success, isTrue);
      expect(result.isQueuedOffline, isFalse);
      expect(result.message, isNot(contains('Sandbox-Testprojekt')));
      expect(result.message, contains('Polizeipräsidium Carl-Cohn-Straße'));

      final updatedInsp = await LocalDatabaseService.getInspectionById(206);
      expect(updatedInsp?['craftnoteSyncStatus'], 'synced');
      expect(updatedInsp?['craftnoteProjectId'], 'CN-PROJ-MOCK-02');
    });

    test('completeAndUploadFromLocalDb rejects upload if target project is archived', () async {
      syncService.overrideOnlineStatus = true;
      CraftnoteCredentialsService.setTestMode(false);

      final localDb = await LocalDatabaseService.getDb();
      await localDb.insert('doors', {
        'id': 107,
        'doorAlias': 'ARCHIVED-DOOR-01',
        'doorNumber': 'T-107',
        'floor': 'Keller',
        'doorType': 'T30',
      });

      // Inspection matching archived project 26-15613-AB (CN-PROJ-MOCK-ARCHIVED-01)
      await localDb.insert('inspections', {
        'inspectionId': 207,
        'clientName': 'W Ellernreihe',
        'jobNumber': '26-15613-AB',
        'inspectorName': 'Prüfer Archiv',
        'craftnoteSyncStatus': 'inProgress',
      });

      await localDb.insert('inspection_doors', {
        'id': 307,
        'inspectionId': 207,
        'doorId': 107,
        'status': 'Inspected',
      });

      final result = await syncService.completeAndUploadFromLocalDb(inspectionId: 207);

      expect(result.success, isFalse);
      expect(result.message, contains('bereits archiviert'));
      expect(result.message, contains('26-15613-AB'));
    });

    test('importProjectJobPackage rejects import if project is marked as archived', () async {
      const archivedProject = CraftnoteProject(
        id: 'CN-PROJ-MOCK-ARCHIVED-01',
        name: 'W Ellernreihe 135 (Archiviert)',
        orderNumber: '26-15613-AB',
        archived: true,
      );

      final resultInspector = await syncService.importProjectJobPackage(
        project: archivedProject,
        isManagerMode: false,
      );
      expect(resultInspector.success, isFalse);
      expect(resultInspector.message, contains('bereits archiviert'));

      final resultManager = await syncService.importProjectJobPackage(
        project: archivedProject,
        isManagerMode: true,
      );
      expect(resultManager.success, isFalse);
      expect(resultManager.message, contains('bereits archiviert'));
    });

    test('completeAndUploadFromLocalDb clears existing offline queue item for same inspection after direct online upload', () async {
      CraftnoteCredentialsService.setTestMode(false);

      final localDb = await LocalDatabaseService.getDb();
      await localDb.insert('doors', {
        'id': 110,
        'doorAlias': 'QUEUE-CLEAR-DOOR-01',
        'doorNumber': 'T-110',
        'floor': 'EG',
        'doorType': 'T30',
      });
      await localDb.insert('inspections', {
        'inspectionId': 210,
        'clientName': 'Universitätsklinikum Hamburg',
        'jobNumber': '26-15440-AB',
        'inspectorName': 'Techniker',
        'craftnoteSyncStatus': 'inProgress',
      });
      await localDb.insert('inspection_doors', {
        'id': 310,
        'inspectionId': 210,
        'doorId': 110,
        'status': 'Inspected',
      });

      // 1. Offline attempt enqueues orderNumber because craftnoteProjectId is null
      syncService.overrideOnlineStatus = false;
      final offlineRes =
          await syncService.completeAndUploadFromLocalDb(inspectionId: 210);
      expect(offlineRes.success, isTrue);
      expect(offlineRes.isQueuedOffline, isTrue);

      var queue = await LocalDatabaseService.getPendingCraftnoteUploads();
      expect(queue.length, 1);
      expect(queue.first.craftnoteProjectId, '26-15440-AB');

      // 2. Subsequent direct online upload succeeds and must clear the queue item
      syncService.overrideOnlineStatus = true;
      final onlineRes =
          await syncService.completeAndUploadFromLocalDb(inspectionId: 210);
      expect(onlineRes.success, isTrue);
      expect(onlineRes.isQueuedOffline, isFalse);

      queue = await LocalDatabaseService.getPendingCraftnoteUploads();
      expect(queue, isEmpty);

      final updatedInsp = await LocalDatabaseService.getInspectionById(210);
      expect(updatedInsp?['craftnoteSyncStatus'], 'synced');
      expect(updatedInsp?['craftnoteProjectId'], 'CN-PROJ-MOCK-01');
    });

    test('enqueueCraftnoteUpload replaces duplicate pending entries for the same inspectionId', () async {
      final tempDir = Directory.systemTemp.createTempSync('queue_dedup_');
      final pkg1 = File('${tempDir.path}/pkg1.db')..writeAsStringSync('PKG1');
      final pkg2 = File('${tempDir.path}/pkg2.db')..writeAsStringSync('PKG2');

      await LocalDatabaseService.enqueueCraftnoteUpload(
        CraftnoteUploadQueueItem(
          inspectionId: 555,
          craftnoteProjectId: '26-15686-AB',
          packageFilePath: pkg1.path,
          queuedAt: '2026-12-01T14:00:00.000',
        ),
      );
      await LocalDatabaseService.enqueueCraftnoteUpload(
        CraftnoteUploadQueueItem(
          inspectionId: 555,
          craftnoteProjectId: '26-15686-AB',
          packageFilePath: pkg2.path,
          queuedAt: '2026-12-01T14:47:29.591',
        ),
      );

      final pending = await LocalDatabaseService.getPendingCraftnoteUploads();
      expect(pending.length, 1);
      expect(pending.first.packageFilePath, pkg2.path);
    });

    test('processPendingUploadQueue resolves non-UUID orderNumber to Craftnote project UUID before uploading', () async {
      CraftnoteCredentialsService.setMockMode(false);
      CraftnoteCredentialsService.setTestMode(false);

      const resolvedUuid = '11111111-2222-3333-4444-555555555555';
      final requestedPaths = <String>[];

      final mockClient = MockClient((request) async {
        requestedPaths.add('${request.method} ${request.url.path}');

        // Never allow uploading directly to orderNumber
        if (request.url.path.contains('26-15686-AB')) {
          return http.Response(
            jsonEncode({
              'code': 'document_not_found_error',
              'description':
                  'No document could be found for projects/26-15686-AB.',
            }),
            404,
          );
        }

        if (request.method == 'GET' && request.url.path.endsWith('/projects')) {
          return http.Response(
            jsonEncode({
              'projects': [
                {
                  'id': resolvedUuid,
                  'name': 'Objekt 26-15686-AB',
                  'orderNumber': '26-15686-AB',
                  'archived': false,
                },
              ],
            }),
            200,
          );
        }

        if (request.method == 'GET' &&
            request.url.path.endsWith('/projects/$resolvedUuid/files')) {
          return http.Response(
            jsonEncode({
              'files': [
                {
                  'id': 'FOLDER-WL-1',
                  'name': 'Wartungslisten',
                  'type': 'FOLDER',
                },
              ],
            }),
            200,
          );
        }

        if (request.method == 'GET' &&
            request.url.path.endsWith('/projects/$resolvedUuid')) {
          return http.Response(
            jsonEncode({
              'id': resolvedUuid,
              'name': 'Resolved Project',
              'orderNumber': '26-15686-AB',
              'archived': false,
            }),
            200,
          );
        }

        if (request.method == 'POST' &&
            request.url.path.endsWith('/projects/$resolvedUuid/files')) {
          return http.Response(
            jsonEncode({
              'id': 'FILE-UPLOADED-UUID',
              'name': '26-15686-AB_paket_ergebnis.db',
              'type': 'DOCUMENT',
            }),
            201,
          );
        }

        if (request.method == 'POST' &&
            request.url.path.endsWith('/projects/$resolvedUuid/messages')) {
          return http.Response('{}', 200);
        }

        return http.Response('Not found', 404);
      });

      final localDb = await LocalDatabaseService.getDb();
      await localDb.insert('inspections', {
        'inspectionId': 7,
        'clientName': 'Kunde',
        'jobNumber': '26-15686-AB',
        'craftnoteSyncStatus': 'queued',
      });

      final tempDir = Directory.systemTemp.createTempSync('queue_resolve_');
      final dummyPkg = File('${tempDir.path}/26-15686-AB_paket_ergebnis.db')
        ..writeAsStringSync('SQLITE_BYTES');

      await LocalDatabaseService.enqueueCraftnoteUpload(
        CraftnoteUploadQueueItem(
          inspectionId: 7,
          craftnoteProjectId: '26-15686-AB',
          packageFilePath: dummyPkg.path,
          queuedAt: '2026-12-01T14:47:29.591',
        ),
      );

      final httpSyncService = CraftnoteSyncService(
        apiService: CraftnoteApiService(
          client: mockClient,
          apiKey: 'test-key',
          clientId: 'test-client',
          baseUrl: 'https://example.test/api/v1',
        ),
        overrideOnlineStatus: true,
      );

      final report = await httpSyncService.processPendingUploadQueue();

      expect(report.processed, 1);
      expect(report.succeeded, 1);
      expect(report.failed, 0);
      expect(report.cleanedUp, 0);
      expect(
        requestedPaths.any((p) => p.contains('26-15686-AB')),
        isFalse,
      );
      expect(
        requestedPaths
            .any((p) => p == 'POST /api/v1/projects/$resolvedUuid/files'),
        isTrue,
      );

      final remaining = await LocalDatabaseService.getPendingCraftnoteUploads();
      expect(remaining, isEmpty);

      final updatedInsp = await LocalDatabaseService.getInspectionById(7);
      expect(updatedInsp?['craftnoteProjectId'], resolvedUuid);
      expect(updatedInsp?['craftnoteSyncStatus'], 'synced');
    });

    test('processPendingUploadQueue self-heals and removes stale queue item when inspection was already synced afterwards', () async {
      CraftnoteCredentialsService.setMockMode(false);
      CraftnoteCredentialsService.setTestMode(false);

      int httpCalls = 0;
      final mockClient = MockClient((request) async {
        httpCalls++;
        return http.Response('Should not be called', 500);
      });

      final localDb = await LocalDatabaseService.getDb();
      await localDb.insert('inspections', {
        'inspectionId': 7,
        'clientName': 'Kunde',
        'jobNumber': '26-15686-AB',
        'craftnoteProjectId': '11111111-2222-3333-4444-555555555555',
        'craftnoteSyncStatus': 'synced',
        'craftnoteLastSyncTime': '2026-12-02T07:03:53.884',
      });

      await LocalDatabaseService.enqueueCraftnoteUpload(
        CraftnoteUploadQueueItem(
          inspectionId: 7,
          craftnoteProjectId: '26-15686-AB',
          packageFilePath: '/nonexistent/old_file.db',
          queuedAt: '2026-12-01T14:47:29.591',
        ),
      );

      final httpSyncService = CraftnoteSyncService(
        apiService: CraftnoteApiService(
          client: mockClient,
          apiKey: 'test-key',
          clientId: 'test-client',
          baseUrl: 'https://example.test/api/v1',
        ),
        overrideOnlineStatus: true,
      );

      final report = await httpSyncService.processPendingUploadQueue();

      expect(report.processed, 1);
      expect(report.cleanedUp, 1);
      expect(report.succeeded, 0);
      expect(report.failed, 0);
      expect(report.hasChanges, isTrue);
      expect(httpCalls, 0);

      final remaining = await LocalDatabaseService.getPendingCraftnoteUploads();
      expect(remaining, isEmpty);
    });

    test('processPendingUploadQueue fails cleanly without sending 404 file upload when orderNumber is not found', () async {
      CraftnoteCredentialsService.setMockMode(false);
      CraftnoteCredentialsService.setTestMode(false);

      final requestedPaths = <String>[];
      final mockClient = MockClient((request) async {
        requestedPaths.add('${request.method} ${request.url.path}');
        if (request.method == 'GET' && request.url.path.endsWith('/projects')) {
          return http.Response(jsonEncode({'projects': []}), 200);
        }
        return http.Response('Unexpected call', 500);
      });

      final tempDir = Directory.systemTemp.createTempSync('queue_notfound_');
      final dummyPkg = File('${tempDir.path}/26-99999-XX.db')
        ..writeAsStringSync('SQLITE_BYTES');

      await LocalDatabaseService.enqueueCraftnoteUpload(
        CraftnoteUploadQueueItem(
          inspectionId: 99,
          craftnoteProjectId: '26-99999-XX',
          packageFilePath: dummyPkg.path,
          queuedAt: '2026-12-01T14:47:29.591',
        ),
      );

      final httpSyncService = CraftnoteSyncService(
        apiService: CraftnoteApiService(
          client: mockClient,
          apiKey: 'test-key',
          clientId: 'test-client',
          baseUrl: 'https://example.test/api/v1',
        ),
        overrideOnlineStatus: true,
      );

      final report = await httpSyncService.processPendingUploadQueue();

      expect(report.processed, 1);
      expect(report.failed, 1);
      expect(report.succeeded, 0);
      expect(
        report.errorMessages.first,
        contains('Kein passendes aktives Projekt'),
      );
      expect(
        requestedPaths.any((p) => p.startsWith('POST ')),
        isFalse,
      );
    });
  });
}
