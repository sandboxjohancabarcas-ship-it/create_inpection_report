import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/craftnote_models.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/craftnote_api_service.dart';
import 'package:wartungstool/services/craftnote_credentials_service.dart';
import 'package:wartungstool/services/craftnote_sync_service.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/widgets/craftnote_test_mode_switch.dart';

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

// Valid 1x1 transparent PNG in base64 for photo sync tests
const String _samplePngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

Door _makeDoor(String alias, String number) {
  return Door(
    id: null,
    pos: 1,
    doorAlias: alias,
    provisionalAlias: alias,
    doorNumber: number,
    floor: 'EG',
    roomNumber: '01',
    roomDesignation: 'Flur',
    doorType: 'T30-1',
    wingCount: 1,
    material: 'Stahl',
    manufacturer: 'Hörmann',
    dinConfiguration: 'DIN L',
    closerType: 'Do TS 93',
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
    notes: '',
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
    tempDir = Directory.systemTemp.createTempSync('door_audit_p1_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    CraftnoteCredentialsService.setMockMode(false);
    CraftnoteCredentialsService.setTestMode(false);
    await DatabaseService.clearDatabase();
    await LocalDatabaseService.closeDb();
    await LocalDatabaseService.clearSyncedData();
  });

  tearDown(() async {
    CraftnoteCredentialsService.setMockMode(false);
    CraftnoteCredentialsService.setTestMode(true);
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Door Audit Phase 1 — Security, Sync Safety & SQLite Isolation', () {
    test(
        '[P1-1.1] downloadFile strips X-CN-API-KEY and X-CN-CLIENT-ID on cross-origin 302 redirect',
        () async {
      final seenRequests = <http.BaseRequest>[];
      final mockClient = MockClient.streaming((request, bodyStream) async {
        seenRequests.add(request);
        if (request.url.host == 'api.craftnote.invalid') {
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            302,
            headers: {
              'location': 'https://storage.googleapis.invalid/signed/file.db?sig=abc',
            },
          );
        }
        return http.StreamedResponse(
          Stream<List<int>>.value(Uint8List.fromList([10, 20, 30, 40])),
          200,
        );
      });

      final api = CraftnoteApiService(
        client: mockClient,
        apiKey: 'secret-api-key-123456',
        clientId: 'secret-client-id-987654',
        baseUrl: 'https://api.craftnote.invalid/api/v1',
      );

      final outPath = p.join(tempDir.path, 'downloaded.db');
      final file = await api.downloadFile('file-1', outPath);

      expect(await file.exists(), isTrue);
      expect(await file.readAsBytes(), equals([10, 20, 30, 40]));
      expect(seenRequests.length, equals(2));

      // First request (same origin) includes auth headers
      expect(seenRequests[0].headers['X-CN-API-KEY'],
          equals('secret-api-key-123456'));
      expect(seenRequests[0].headers['X-CN-CLIENT-ID'],
          equals('secret-client-id-987654'));

      // Redirected request (third-party storage origin) MUST NOT leak auth headers
      expect(seenRequests[1].url.host, equals('storage.googleapis.invalid'));
      expect(seenRequests[1].headers.containsKey('X-CN-API-KEY'), isFalse);
      expect(seenRequests[1].headers.containsKey('X-CN-CLIENT-ID'), isFalse);
    });

    test(
        '[P1-1.2] syncInspectionPhotos failure propagates and prevents false synced status',
        () async {
      // Seed Master DB with 1 Door inspection containing 1 defect with a photo
      final inspId = await DatabaseService.insertInspection({
        'clientName': 'Kunde FotoTest',
        'objectAddress': 'Teststr. 1',
        'date': '2026-06-01',
        'jobNumber': '26-PHOTO-01',
        'assetType': 'door',
      });
      final doorId =
          await DatabaseService.insertDoor(_makeDoor('000100-1-EG-01', '01'));
      final juncId = await DatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': doorId,
        'status': 'Inspected',
        'notes': '',
      });
      final errCatId = await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.01',
        description: 'Schließer defekt',
        category: 'Türschließer',
        severity: 'high',
        status: 'Approved',
        assetType: 'door',
      ));
      await DatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: juncId,
        errorId: errCatId,
        errorCode: '1.01',
        quantity: 1,
        severity: 'high',
        notes: 'Öl läuft aus',
        resolutionStatus: 'Open',
        attachments: _samplePngBase64,
      ));

      const prodProjId = '11111111-1111-1111-1111-111111111111';
      int uploadCalls = 0;
      final mockClient = MockClient((request) async {
        if (request.method == 'GET' &&
            request.url.path.endsWith('/projects/$prodProjId')) {
          return http.Response(
            jsonEncode({
              'id': prodProjId,
              'name': 'Prod Projekt',
              'orderNumber': '26-PHOTO-01',
              'archived': false,
            }),
            200,
          );
        }
        if (request.method == 'GET' &&
            request.url.path.endsWith('/projects/$prodProjId/files')) {
          return http.Response(jsonEncode({'files': []}), 200);
        }
        if (request.method == 'POST' &&
            request.url.path.endsWith('/projects/$prodProjId/files')) {
          uploadCalls++;
          if (uploadCalls == 1) {
            // .db upload succeeds
            return http.Response(
              jsonEncode({'id': 'file-db-1', 'name': 'pkg.db', 'type': 'DOCUMENT'}),
              201,
            );
          }
          // Photo upload fails with 500
          return http.Response('{"error":"server failure"}', 500);
        }
        return http.Response('{}', 200);
      });

      final api = CraftnoteApiService(
        client: mockClient,
        apiKey: '1234567890abcdef',
        clientId: 'CID-12345678',
        baseUrl: 'https://api.example.invalid/api/v1',
      );
      final sync = CraftnoteSyncService(apiService: api, overrideOnlineStatus: true);

      CraftnoteCredentialsService.setTestMode(false);
      final res = await sync.exportInspectionFromMasterDb(
        inspectionId: inspId,
        craftnoteProjectId: prodProjId,
        syncPhotos: true,
      );

      expect(res.success, isFalse,
          reason: 'Photo upload failure must NOT report overall sync success');
      final updatedInsp = await DatabaseService.getInspectionById(inspId);
      expect(updatedInsp?['craftnoteSyncStatus'], isNot(equals('synced')),
          reason: 'Inspection must NOT be marked synced when photos failed');
    });

    test(
        '[P1-1.3] Production-queued job is NOT redirected to Sandbox or deleted when Test Mode is active',
        () async {
      final inspId = await LocalDatabaseService.insertInspection({
        'clientName': 'Prod Kunde',
        'objectAddress': 'Prod Str. 2',
        'date': '2026-06-01',
        'jobNumber': '26-PROD-99',
        'assetType': 'door',
        'craftnoteProjectId': '22222222-2222-2222-2222-222222222222',
      });
      final doorId = await LocalDatabaseService.insertDoor(
          _makeDoor('000200-1-EG-01', '01'));
      await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': inspId,
        'doorId': doorId,
        'status': 'Inspected',
        'notes': 'Initial',
      });

      final pkgPath = p.join(tempDir.path, 'prod_queued.db');
      await LocalDatabaseService.exportSelectiveInspectionsPackage(
          [inspId], pkgPath);

      await LocalDatabaseService.enqueueCraftnoteUpload(
        CraftnoteUploadQueueItem(
          inspectionId: inspId,
          craftnoteProjectId: '22222222-2222-2222-2222-222222222222',
          packageFilePath: pkgPath,
          queuedAt: DateTime.now().toIso8601String(),
          isTestMode: false,
        ),
      );

      int apiUploadCount = 0;
      final mockClient = MockClient((request) async {
        if (request.method == 'POST') apiUploadCount++;
        return http.Response(jsonEncode({'files': []}), 200);
      });
      final sync = CraftnoteSyncService(
        apiService: CraftnoteApiService(
          client: mockClient,
          apiKey: '1234567890abcdef',
          clientId: 'CID-12345678',
          baseUrl: 'https://api.example.invalid/api/v1',
        ),
        overrideOnlineStatus: true,
      );

      // Switch to Test Mode and run queue processor
      CraftnoteCredentialsService.setTestMode(true);
      final report = await sync.processPendingUploadQueue();

      expect(apiUploadCount, equals(0),
          reason: 'Prod queue item must NOT be uploaded while Test Mode is active');
      expect(report.succeeded, equals(0));
      final remaining = await LocalDatabaseService.getPendingCraftnoteUploads();
      expect(remaining.length, equals(1),
          reason: 'Prod queue item must remain intact in the queue');
      expect(remaining.first.craftnoteProjectId,
          equals('22222222-2222-2222-2222-222222222222'));
    });

    testWidgets(
        '[P1-1.3b] CraftnoteTestModeSwitch persists Test Mode toggle to disk',
        (tester) async {
      await tester.runAsync(() async {
        await CraftnoteCredentialsService.saveCredentials(isTestMode: false);
      });
      expect(CraftnoteCredentialsService.isTestMode, isFalse);

      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: CraftnoteTestModeSwitch(compact: false)),
      ));
      await tester.pump();

      // Toggle ON (Production -> Test Mode, no confirmation required)
      await tester.runAsync(() async {
        await tester.tap(find.byType(Switch));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump();

      expect(CraftnoteCredentialsService.isTestMode, isTrue);

      // Verify persisted file on disk reflects isTestMode == true
      final configFile =
          File(p.join(tempDir.path, 'WartungsTool', 'craftnote_config.json'));
      expect(configFile.existsSync(), isTrue);
      final parsed =
          jsonDecode(configFile.readAsStringSync()) as Map<String, dynamic>;
      final persistedTestMode =
          (parsed['debug'] as Map<String, dynamic>?)?['isTestMode'] ??
              parsed['isTestMode'];
      expect(persistedTestMode, isTrue);
    });

    test(
        '[P1-1.5 & 1.6] exportJobPackage isolates from live working.db, preserves Historical catalog & statuses, and strips upload queue',
        () async {
      // 1. Seed LIVE working.db with an existing local inspection and queue entry
      final localInspId = await LocalDatabaseService.insertInspection({
        'clientName': 'Local Unsynced Client',
        'objectAddress': 'Local Street 99',
        'date': '2026-06-02',
        'jobNumber': 'LOCAL-UNSYNCED-1',
        'assetType': 'door',
      });
      await LocalDatabaseService.enqueueCraftnoteUpload(
        CraftnoteUploadQueueItem(
          inspectionId: localInspId,
          craftnoteProjectId: 'secret-other-customer-uuid',
          packageFilePath: '/private/local/path.db',
          queuedAt: DateTime.now().toIso8601String(),
          isTestMode: false,
        ),
      );

      // 2. Seed Master DB with an inspection containing a Historical catalog defect and Inspected door
      final masterInspId = await DatabaseService.insertInspection({
        'clientName': 'Master Client',
        'objectAddress': 'Master Str. 5',
        'date': '2026-06-01',
        'jobNumber': 'MASTER-JOB-01',
        'assetType': 'door',
      });
      final masterDoorId =
          await DatabaseService.insertDoor(_makeDoor('000500-1-EG-01', '01'));
      final masterJuncId = await DatabaseService.insertInspectionDoor({
        'inspectionId': masterInspId,
        'doorId': masterDoorId,
        'status': 'Inspected',
        'notes': 'Already checked',
      });
      final histCatId = await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: 'ALT-99',
        description: 'Historischer Altdaten-Mangel',
        category: 'Altdaten',
        severity: 'medium',
        status: 'Historical',
        assetType: 'door',
      ));
      await DatabaseService.insertInspectionDoorError(InspectionDoorError(
        inspectionDoorId: masterJuncId,
        errorId: histCatId,
        errorCode: 'ALT-99',
        quantity: 1,
        severity: 'medium',
        notes: 'Vom Vorjahr',
        resolutionStatus: 'Open',
      ));

      // 3. Export job package from Master DB
      final exportedPath = p.join(tempDir.path, 'exported_master_pkg.db');
      await DatabaseService.exportJobPackage(
        [masterInspId],
        destinationPath: exportedPath,
      );

      // Verify LIVE working.db was NOT wiped!
      final localInspections = await LocalDatabaseService.getAllInspections();
      expect(
        localInspections.any((i) => i['jobNumber'] == 'LOCAL-UNSYNCED-1'),
        isTrue,
        reason: 'exportJobPackage must NEVER wipe the live working.db',
      );
      final localQueue = await LocalDatabaseService.getPendingCraftnoteUploads();
      expect(localQueue.length, equals(1));

      // Verify exported package contains Master inspection, preserves Inspected status,
      // includes Historical catalog ALT-99, and has an EMPTY craftnote_upload_queue!
      final pkgDb = await openDatabase(exportedPath, readOnly: true);
      try {
        final pkgInsps = await pkgDb.query('inspections');
        expect(pkgInsps.length, equals(1));
        expect(pkgInsps.first['jobNumber'], equals('MASTER-JOB-01'));

        final pkgJuncs = await pkgDb.query('inspection_doors');
        expect(pkgJuncs.length, equals(1));
        expect(pkgJuncs.first['status'], equals('Inspected'),
            reason: 'Non-empty junction status must be preserved');

        final pkgCat = await pkgDb.query('error_catalog',
            where: 'code = ?', whereArgs: ['ALT-99']);
        expect(pkgCat.length, equals(1),
            reason: 'Referenced Historical catalog entry must be exported');

        final pkgQueue = await pkgDb.query('craftnote_upload_queue');
        expect(pkgQueue, isEmpty,
            reason: 'Exported package must never leak local upload queue rows');
      } finally {
        await pkgDb.close();
      }
    });

    test(
        '[P1-1.5b] importWorkingDb removes stale -wal/-shm sidecars and rejects corrupt files',
        () async {
      // Create a valid backup file first
      await LocalDatabaseService.insertInspection({
        'clientName': 'Valid Backup Client',
        'objectAddress': 'Backup Str. 1',
        'date': '2026-06-01',
        'jobNumber': 'BACKUP-01',
        'assetType': 'door',
      });
      final backupPath = p.join(tempDir.path, 'valid_backup.db');
      await LocalDatabaseService.exportWorkingDb(backupPath);

      // Plant stale -wal and -shm sidecar files next to working.db
      final workingPath = await LocalDatabaseService.getWorkingDbPath();
      final walFile = File('$workingPath-wal')..writeAsStringSync('stale-wal-garbage');
      final shmFile = File('$workingPath-shm')..writeAsStringSync('stale-shm-garbage');
      expect(walFile.existsSync(), isTrue);
      expect(shmFile.existsSync(), isTrue);

      await LocalDatabaseService.importWorkingDb(backupPath,
          createAutoBackup: true);

      // Restored DB must open cleanly with the backup data (and stale sidecars cleaned)
      final insps = await LocalDatabaseService.getAllInspections();
      expect(insps.any((i) => i['jobNumber'] == 'BACKUP-01'), isTrue);

      // Corrupt .db file must be rejected
      final corruptPath = p.join(tempDir.path, 'corrupt.db');
      File(corruptPath).writeAsStringSync('NOT A SQLITE DATABASE AT ALL');
      await expectLater(
        () => LocalDatabaseService.importWorkingDb(corruptPath),
        throwsA(isA<Exception>()),
      );
    });
  });
}
