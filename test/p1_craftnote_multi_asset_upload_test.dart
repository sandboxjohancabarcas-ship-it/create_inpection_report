import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/craftnote_api_service.dart';
import 'package:wartungstool/services/craftnote_credentials_service.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('p1_craftnote_multi_asset_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    CraftnoteCredentialsService.resetToDefaults();
    CraftnoteCredentialsService.setTestMode(true);
    CraftnoteCredentialsService.setMockMode(true);
    await LocalDatabaseService.closeDb();
    await LocalDatabaseService.clearSyncedData();
  });

  tearDown(() async {
    CraftnoteCredentialsService.setMockMode(false);
    CraftnoteCredentialsService.resetToDefaults();
    await LocalDatabaseService.closeDb();
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('P1-3: Craftnote Local Upload for Windows and RWA (Test/Mock Mode)', () {
    test('uploads a Window-only inspection from Local DB without aborting on 0 doors',
        () async {
      final winInspId = await LocalDatabaseService.insertInspection({
        'clientName': 'Fenster Test GmbH',
        'objectAddress': 'Fensterweg 10',
        'date': '2026-12-08',
        'jobNumber': '26-WIN-CN-01',
        'projectNumber': 'P-WIN-01',
        'assetType': 'window',
      });
      final winId = await LocalDatabaseService.insertWindow(Window(
        windowAlias: 'WIN-CN-01',
        windowNumber: 'F-01',
        floor: 'EG',
        roomNumber: '101',
        roomDesignation: 'Büro',
        windowType: 'DKL',
        material: 'Alu',
        fittings: 'Schüco',
        wingDimensions: '1200x900',
        windowFunctionOK: true,
      ));
      await LocalDatabaseService.insertInspectionWindow({
        'inspectionId': winInspId,
        'windowId': winId,
        'status': 'Inspected',
      });

      final syncService = CraftnoteSyncService(
        apiService: CraftnoteApiService(),
        overrideOnlineStatus: true,
      );

      final result = await syncService.completeAndUploadFromLocalDb(
        inspectionId: winInspId,
      );

      expect(result.success, isTrue, reason: result.message);
      expect(result.isQueuedOffline, isFalse);
      // In Test Mode, local DB production sync status/projectId must NOT be overwritten
      final updated = await LocalDatabaseService.getInspectionById(winInspId);
      expect(updated?['craftnoteSyncStatus'], equals('none'));
      expect(updated?['craftnoteProjectId'], isNull);
    });

    test('uploads an RWA-only inspection from Local DB (online and offline queue)',
        () async {
      final rwaInspId = await LocalDatabaseService.insertInspection({
        'clientName': 'RWA Test GmbH',
        'objectAddress': 'RWA-Allee 5',
        'date': '2026-12-08',
        'jobNumber': '26-RWA-CN-01',
        'projectNumber': 'P-RWA-01',
        'assetType': 'rwa',
      });
      final rwaId = await LocalDatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'RWA-CN-01',
        projectNumber: 'P-RWA-01',
        systemType: 'elektromotorisch',
        objectAddress: 'RWA-Allee 5',
      ));
      await LocalDatabaseService.insertInspectionRwa({
        'inspectionId': rwaInspId,
        'rwaSystemId': rwaId,
        'status': 'Completed',
      });

      // 1. Offline queue test
      final offlineSync = CraftnoteSyncService(
        apiService: CraftnoteApiService(),
        overrideOnlineStatus: false,
      );
      final offlineRes = await offlineSync.completeAndUploadFromLocalDb(
        inspectionId: rwaInspId,
      );
      expect(offlineRes.success, isTrue, reason: offlineRes.message);
      expect(offlineRes.isQueuedOffline, isTrue);

      // 2. Online upload test
      final onlineSync = CraftnoteSyncService(
        apiService: CraftnoteApiService(),
        overrideOnlineStatus: true,
      );
      final onlineRes = await onlineSync.completeAndUploadFromLocalDb(
        inspectionId: rwaInspId,
      );
      expect(onlineRes.success, isTrue, reason: onlineRes.message);
      expect(onlineRes.isQueuedOffline, isFalse);
    });
  });
}
