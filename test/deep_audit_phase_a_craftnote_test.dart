import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/craftnote_models.dart';
import 'package:wartungstool/models/models.dart';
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
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('deep_audit_cn_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    CraftnoteProjectCacheService.testDbPath =
        '${tempDir.path}/craftnote_cache_test.db';
    await CraftnoteProjectCacheService.closeDb();
    await DatabaseService.clearDatabase();
    await LocalDatabaseService.closeDb();
    CraftnoteCredentialsService.setCredentials(
      apiKey: 'unit-test-key',
      clientId: 'unit-test-client',
      baseUrl: 'https://example.test/api/v1',
      mockMode: false,
      isTestMode: false,
    );
  });

  tearDown(() async {
    await CraftnoteProjectCacheService.closeDb();
    CraftnoteProjectCacheService.testDbPath = null;
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    if (tempDir.existsSync()) {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    }
  });

  group('Craftnote Security, Cache & Sync Deep Audit Regressions', () {
    test('tool/list_craftnote_projects.dart contains no hardcoded live API keys', () {
      final src = File('tool/list_craftnote_projects.dart').readAsStringSync();
      expect(src.contains('64045d24-397a-407b-b4ae-2ceef59018dd'), isFalse);
      expect(src.contains('d04f732b-6c89-4804-97d8-63a0ea7c1199'), isFalse);
    });

    test('CraftnoteCredentialsService.testModeNotifier updates reactively', () async {
      final observed = <bool>[];
      void listener() => observed.add(CraftnoteCredentialsService.testModeNotifier.value);
      CraftnoteCredentialsService.testModeNotifier.addListener(listener);
      try {
        CraftnoteCredentialsService.setTestMode(true);
        await CraftnoteCredentialsService.saveCredentials(isTestMode: false);
        expect(observed, [true, false]);
      } finally {
        CraftnoteCredentialsService.testModeNotifier.removeListener(listener);
      }
    });

    test('CraftnoteApiService URL-encodes IDs and ranks exact orderNumber matches first', () async {
      final seenUrls = <String>[];
      final mockClient = MockClient((request) async {
        seenUrls.add(request.url.toString());
        if (request.url.path.endsWith('/projects')) {
          return http.Response(
            jsonEncode({
              'projects': [
                {'id': 'p1', 'name': 'Partial', 'orderNumber': '26-1000-AB-EXTRA', 'archived': false},
                {'id': 'p2', 'name': 'Exact', 'orderNumber': '26-1000-AB', 'archived': false},
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({'id': 'a/b', 'name': 'Encoded', 'orderNumber': 'X'}),
          200,
        );
      });

      final api = CraftnoteApiService(
        client: mockClient,
        apiKey: 'k',
        clientId: 'c',
        baseUrl: 'https://example.test/api/v1',
        mockMode: false,
      );

      final found = await api.findProjects(orderNumber: '26-1000-AB', status: 'active');
      expect(found.first.id, 'p2');

      await api.getProjectById('proj/with spaces');
      expect(seenUrls.last, contains('proj%2Fwith%20spaces'));
    });

    test('CraftnoteProjectCacheService marks stale active projects archived on syncActiveProjects', () async {
      await CraftnoteProjectCacheService.upsertProjects([
        const CraftnoteProject(id: 'active-1', name: 'Active', orderNumber: '26-1', archived: false),
        const CraftnoteProject(id: 'stale-2', name: 'Was Active', orderNumber: '26-2', archived: false),
      ]);

      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'projects': [
              {'id': 'active-1', 'name': 'Active', 'orderNumber': '26-1', 'archived': false},
            ],
          }),
          200,
        );
      });

      final api = CraftnoteApiService(
        client: mockClient,
        apiKey: 'k',
        clientId: 'c',
        baseUrl: 'https://example.test/api/v1',
        mockMode: false,
      );

      final synced = await CraftnoteProjectCacheService.syncActiveProjects(apiService: api);
      expect(synced, 1);

      final staleResult = await CraftnoteProjectCacheService.findProject('26-2', apiService: api);
      expect(staleResult.isArchived, isTrue);
      expect(staleResult.archivedProject?.id, 'stale-2');
    });

    test('resolveProjectStandardFolders & getProjectDbPackages rethrow 401 and handle folder cycles', () async {
      final unauthClient = MockClient((_) async => http.Response('Unauthorized', 401));
      final unauthSync = CraftnoteSyncService(
        apiService: CraftnoteApiService(
          client: unauthClient,
          apiKey: 'bad',
          clientId: 'c',
          baseUrl: 'https://example.test/api/v1',
          mockMode: false,
        ),
      );
      await expectLater(
        unauthSync.resolveProjectStandardFolders('proj-1'),
        throwsA(isA<CraftnoteApiException>()),
      );
      await expectLater(
        unauthSync.getProjectDbPackages('proj-1'),
        throwsA(isA<CraftnoteApiException>()),
      );

      // Cyclic folders + exact folder precedence
      final cyclicClient = MockClient((_) async {
        return http.Response(
          jsonEncode({
            'files': [
              {'id': 'f-sub', 'name': 'Alte Wartungslisten', 'type': 'FOLDER', 'folderId': 'f-loop'},
              {'id': 'f-loop', 'name': 'Loop', 'type': 'FOLDER', 'folderId': 'f-sub'},
              {'id': 'f-exact', 'name': 'Wartungslisten', 'type': 'FOLDER'},
            ],
          }),
          200,
        );
      });
      final cyclicSync = CraftnoteSyncService(
        apiService: CraftnoteApiService(
          client: cyclicClient,
          apiKey: 'k',
          clientId: 'c',
          baseUrl: 'https://example.test/api/v1',
          mockMode: false,
        ),
      );
      final folders = await cyclicSync.resolveProjectStandardFolders('proj-1');
      expect(folders.wartungslistenFolderId, 'f-exact');
    });

    test('completeAndUploadFromLocalDb does not enqueue permanent 403 errors into offline queue', () async {
      final inspId = await LocalDatabaseService.insertInspection({
        'clientName': 'Kunde 403',
        'jobNumber': '26-4030-AB',
        'date': '2026-03-01',
        'assetType': 'door',
      });
      final doorId = await LocalDatabaseService.insertDoor(Door.fromMap({
        'doorAlias': 'D-403',
        'doorNumber': 'T1',
      }));
      await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': doorId,
        'status': 'Inspected',
      });

      final mockClient = MockClient((request) async {
        if (request.method == 'GET' && request.url.path.endsWith('/projects')) {
          return http.Response(
            jsonEncode({
              'projects': [
                {'id': '11111111-2222-3333-4444-555555555555', 'name': 'P403', 'orderNumber': '26-4030-AB', 'archived': false},
              ],
            }),
            200,
          );
        }
        if (request.method == 'GET' && request.url.path.endsWith('/files')) {
          return http.Response(jsonEncode({'files': []}), 200);
        }
        if (request.method == 'POST' && request.url.path.endsWith('/files')) {
          return http.Response('Forbidden', 403);
        }
        return http.Response('{}', 200);
      });

      final sync = CraftnoteSyncService(
        apiService: CraftnoteApiService(
          client: mockClient,
          apiKey: 'k',
          clientId: 'c',
          baseUrl: 'https://example.test/api/v1',
          mockMode: false,
        ),
        overrideOnlineStatus: true,
      );

      final result = await sync.completeAndUploadFromLocalDb(
        inspectionId: inspId,
        postChatMessage: false,
      );
      expect(result.success, isFalse);
      expect(result.isQueuedOffline, isFalse);

      final queued = await LocalDatabaseService.getPendingCraftnoteUploads();
      expect(queued, isEmpty);
    });

    test('downloadAndImportPackage in Test Mode does not poison DB with testProjectId', () async {
      CraftnoteCredentialsService.setTestMode(true);
      CraftnoteCredentialsService.setMockMode(true);

      final sync = CraftnoteSyncService(overrideOnlineStatus: true);
      final result = await sync.downloadAndImportPackage(
        project: const CraftnoteProject(
          id: CraftnoteCredentialsService.testProjectId,
          name: CraftnoteCredentialsService.testProjectName,
          orderNumber: CraftnoteCredentialsService.testProjectOrderNumber,
        ),
        file: const CraftnoteFile(
          id: 'CN-FILE-TEST-1',
          name: '26-15440-AB_ergebnis.db',
          type: 'DOCUMENT',
        ),
        isManagerMode: true,
      );
      expect(result.success, isTrue);

      final insps = await DatabaseService.getAllInspections();
      for (final i in insps) {
        expect(i['craftnoteProjectId'], isNot(CraftnoteCredentialsService.testProjectId));
      }
    });
  });
}
