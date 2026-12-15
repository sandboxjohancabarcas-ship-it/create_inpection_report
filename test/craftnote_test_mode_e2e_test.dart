import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/craftnote_models.dart';
import 'package:wartungstool/services/craftnote_api_service.dart';
import 'package:wartungstool/services/craftnote_credentials_service.dart';
import 'package:wartungstool/services/craftnote_project_cache_service.dart';
import 'package:wartungstool/services/craftnote_sync_service.dart';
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

void main() {
  late Directory tempDir;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('cn_test_mode_e2e_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);

    // Strictly enforce Test Mode (Sandbox) — NEVER use Production Mode
    await CraftnoteCredentialsService.resetToDefaults();
    CraftnoteCredentialsService.setMockMode(true);
    CraftnoteCredentialsService.setTestMode(true);

    await DatabaseService.clearDatabase();
    await LocalDatabaseService.closeDb();
    final ldb = await LocalDatabaseService.getDb();
    await ldb.delete('inspection_door_errors');
    await ldb.delete('inspection_doors');
    await ldb.delete('inspections');
    await ldb.delete('doors');
    await ldb.delete('craftnote_upload_queue');
  });

  tearDown(() async {
    await CraftnoteCredentialsService.resetToDefaults();
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  group('Craftnote Integration — Strict Test Mode (Sandbox) E2E Tests', () {
    test(
        'Manager exportInspectionFromMasterDb redirects to sandbox testProjectId and syncs photos',
        () async {
      expect(CraftnoteCredentialsService.isTestMode, isTrue);

      final syncService =
          CraftnoteSyncService(apiService: CraftnoteApiService());
      final db = await DatabaseService.getDb();
      await db.insert('doors', {
        'id': 1,
        'doorAlias': 'CN-TM-DOOR-01',
        'doorNumber': 'T-01',
        'floor': 'EG',
        'doorType': 'T30',
      });
      await db.insert('inspections', {
        'inspectionId': 10,
        'clientName': 'UKE Facility Management',
        'objectAddress': 'Martinistraße 52, Hamburg',
        'jobNumber': '26-15440-AB',
        'projectNumber': 'P-001021',
        'orderType': 'Wartung',
      });
      await db.insert('inspection_doors', {
        'id': 100,
        'inspectionId': 10,
        'doorId': 1,
        'status': 'Defective',
      });
      final photoB64 = base64Encode(utf8.encode('TEST_MODE_PHOTO_BYTES'));
      await db.insert('inspection_door_errors', {
        'id': 1000,
        'inspectionDoorId': 100,
        'errorCode': '1.1',
        'quantity': 1,
        'severity': 'high',
        'notes': 'Foto für Testmodus',
        'attachments': photoB64,
      });

      final res = await syncService.exportInspectionFromMasterDb(
        inspectionId: 10,
        craftnoteProjectId: 'CN-PROJ-MOCK-01', // Active prod mock ID -> must redirect!
      );

      expect(res.success, isTrue);
      expect(res.uploadedDbFileId, isNotNull);
      expect(res.uploadedPhotos, equals(1));
      expect(res.message, contains('Testumgebung aktiv'));
      expect(res.message, contains(CraftnoteCredentialsService.testProjectOrderNumber));

      final updated = await DatabaseService.getInspectionById(10);
      // Test Mode sandbox upload must never overwrite Master DB production bindings
      expect(updated?['craftnoteProjectId'], isNull);
      expect(updated?['craftnoteSyncStatus'], equals('none'));
    });

    test(
        'Inspector offline queue -> reconnect retry -> stale entry cleanup in Test Mode',
        () async {
      expect(CraftnoteCredentialsService.isTestMode, isTrue);

      final syncService =
          CraftnoteSyncService(apiService: CraftnoteApiService());
      final ldb = await LocalDatabaseService.getDb();
      await ldb.insert('doors', {
        'id': 2,
        'doorAlias': 'CN-TM-OFFLINE-01',
        'doorNumber': 'T-02',
        'floor': 'UG',
        'doorType': 'T90',
      });
      await ldb.insert('inspections', {
        'inspectionId': 20,
        'clientName': 'Test Mode Offline Client',
        'objectAddress': 'Kellerstraße 5, Hamburg',
        'jobNumber': '26-15440-AB',
        'orderType': 'Wartung',
        'craftnoteSyncStatus': 'downloaded',
      });
      await ldb.insert('inspection_doors', {
        'id': 200,
        'inspectionId': 20,
        'doorId': 2,
        'status': 'Inspected',
      });

      // 1. Offline: enqueues safely pointing to sandbox testProjectId
      syncService.overrideOnlineStatus = false;
      final offlineRes =
          await syncService.completeAndUploadFromLocalDb(inspectionId: 20);
      expect(offlineRes.success, isTrue);
      expect(offlineRes.isQueuedOffline, isTrue);

      final queue1 = await LocalDatabaseService.getPendingCraftnoteUploads();
      expect(queue1.length, equals(1));
      expect(queue1.first.craftnoteProjectId,
          equals(CraftnoteCredentialsService.testProjectId));

      // 2. Second offline save replaces (deduplicates) queue entry for same inspection
      final offlineRes2 =
          await syncService.completeAndUploadFromLocalDb(inspectionId: 20);
      expect(offlineRes2.isQueuedOffline, isTrue);
      final queue2 = await LocalDatabaseService.getPendingCraftnoteUploads();
      expect(queue2.length, equals(1));

      // 3. Reconnect online: direct upload clears stale queue entries & syncs to testProjectId
      syncService.overrideOnlineStatus = true;
      final directRes =
          await syncService.completeAndUploadFromLocalDb(inspectionId: 20);
      expect(directRes.success, isTrue);
      expect(directRes.isQueuedOffline, isFalse);
      expect(directRes.message, contains('Testmodus aktiv'));

      expect(await LocalDatabaseService.getPendingCraftnoteUploads(), isEmpty);
      // Test Mode sandbox upload must never overwrite Local DB production sync status/projectId
      final synced = await LocalDatabaseService.getInspectionById(20);
      expect(synced?['craftnoteSyncStatus'], equals('downloaded'));
      expect(synced?['craftnoteProjectId'], isNull);
    });

    test(
        'Archive guard and Project Cache work safely under Test Mode',
        () async {
      expect(CraftnoteCredentialsService.isTestMode, isTrue);

      final api = CraftnoteApiService();
      final syncService = CraftnoteSyncService(apiService: api);

      // Active vs Archived detection via API
      final active =
          await api.findProjectWithArchiveCheck(orderNumber: '26-15440-AB');
      expect(active.hasActiveProject, isTrue);
      expect(active.isArchived, isFalse);

      final archived =
          await api.findProjectWithArchiveCheck(orderNumber: '26-15613-AB');
      expect(archived.isArchived, isTrue);
      expect(archived.hasActiveProject, isFalse);

      // Archived project import is rejected even in Test Mode
      final archivedImport = await syncService.importProjectJobPackage(
        project: archived.archivedProject!,
        isManagerMode: true,
      );
      expect(archivedImport.success, isFalse);
      expect(archivedImport.message, contains('archiviert'));

      // Project cache lookup works seamlessly in Test Mode
      await CraftnoteProjectCacheService.upsertProjects([
        const CraftnoteProject(
          id: CraftnoteCredentialsService.testProjectId,
          name: CraftnoteCredentialsService.testProjectName,
          orderNumber: CraftnoteCredentialsService.testProjectOrderNumber,
          archived: false,
        ),
      ]);
      final cached = await CraftnoteProjectCacheService.findProject(
        CraftnoteCredentialsService.testProjectOrderNumber,
      );
      expect(cached.hasActiveProject, isTrue);
      expect(cached.activeProject?.id,
          equals(CraftnoteCredentialsService.testProjectId));
    });
  });
}
