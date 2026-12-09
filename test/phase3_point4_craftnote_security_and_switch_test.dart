import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/craftnote_models.dart';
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

/// Phase 3 — Point 4 (Craftnote: H16, H17, H30) [Target branch: Craftnote-API-Integration]:
/// Verifies confirmation before switching CraftnoteTestModeSwitch to Live Production,
/// header masking for X-CN-CLIENT-ID & short API keys, and path-traversal sanitization
/// + temp file cleanup in CraftnoteSyncService.downloadAndImportPackage.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('phase3_p4_craftnote_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    CraftnoteCredentialsService.setTestMode(true);
    await DatabaseService.clearDatabase();
    await LocalDatabaseService.closeDb();
    await LocalDatabaseService.clearSyncedData();
  });

  tearDown(() async {
    CraftnoteCredentialsService.setTestMode(true);
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Phase 3 Point 4 (Craftnote): Switch Confirmation (H30) & API/Path Security (H16/H17)', () {
    testWidgets(
        '[P3-4.4 / H30-TestSwitch] Toggling CraftnoteTestModeSwitch from Test to Live Production requires confirmation dialog',
        (tester) async {
      // Description:
      // Starts in Test Mode (isTestMode == true), renders CraftnoteTestModeSwitch,
      // and taps the Switch to turn Test Mode OFF (switching to Live Production).
      //
      // Expected Result:
      // A confirmation AlertDialog is displayed AND isTestMode stays TRUE until
      // the user explicitly confirms switching to Live Production!
      CraftnoteCredentialsService.setTestMode(true);

      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: CraftnoteTestModeSwitch(compact: false),
        ),
      ));
      await tester.pumpAndSettle();

      final sw = find.byType(Switch);
      expect(sw, findsOneWidget);
      await tester.tap(sw);
      await tester.pumpAndSettle();

      expect(
        find.byType(AlertDialog),
        findsOneWidget,
        reason:
            'H30: CraftnoteTestModeSwitch switched straight to Live Production on 1 tap without a confirmation dialog!',
      );
      expect(
        CraftnoteCredentialsService.isTestMode,
        isTrue,
        reason:
            'H30: isTestMode flipped to false before user confirmed switching to Live Production!',
      );
    });

    test(
        '[P3-4.5 / H16-H17-Craftnote] CraftnoteApiService masks X-CN-CLIENT-ID & short API keys, and downloadAndImportPackage sanitizes path traversal & cleans temp files',
        () async {
      // Description:
      // 1) Runs a mocked CraftnoteApiService request with a short 6-char API key
      //    ('SECRET') and client ID ('CLIENT-XYZ-999') while capturing print logs.
      // 2) Calls CraftnoteSyncService.downloadAndImportPackage with a malicious
      //    file.name = '../../escaped_evil.db' and verifies no file is written
      //    outside tempDir and no leftover cn_import_* temp file remains.
      //
      // Expected Result:
      // - Printed request logs do NOT contain plaintext 'SECRET' or 'CLIENT-XYZ-999'.
      // - Malicious file.name does NOT escape tempDir and temp download is cleaned up.
      final capturedLogs = <String>[];
      final mockClient = MockClient((request) async {
        return http.Response('{"projects":[]}', 200);
      });

      final api = CraftnoteApiService(
        client: mockClient,
        apiKey: 'SECRET',
        clientId: 'CLIENT-XYZ-999',
        baseUrl: 'https://api.example.invalid',
      );

      await runZoned(
        () async {
          try {
            await api.getMe();
          } catch (_) {}
        },
        zoneSpecification: ZoneSpecification(
          print: (self, parent, zone, line) {
            capturedLogs.add(line);
          },
        ),
      );

      final allLogs = capturedLogs.join('\n');
      expect(
        allLogs.contains('CLIENT-XYZ-999'),
        isFalse,
        reason:
            'H17: CraftnoteApiService._logRequest printed X-CN-CLIENT-ID unmasked!',
      );
      expect(
        allLogs.contains('SECRET'),
        isFalse,
        reason:
            'H17: CraftnoteApiService._logRequest printed short API keys (<= 8 chars) in plaintext!',
      );

      // Part 2: Path traversal + temp cleanup in downloadAndImportPackage
      final downloadMock = MockClient((request) async {
        return http.Response.bytes([1, 2, 3, 4], 200);
      });
      final syncApi = CraftnoteApiService(
        client: downloadMock,
        apiKey: '1234567890abcdef',
        clientId: 'CID-12345678',
        baseUrl: 'https://api.example.invalid',
      );
      final syncService = CraftnoteSyncService(apiService: syncApi);

      final nestedTemp = Directory(p.join(tempDir.path, 'sub1', 'sub2'))
        ..createSync(recursive: true);
      PathProviderPlatform.instance = _TestPathProvider(nestedTemp);

      await syncService.downloadAndImportPackage(
        project: const CraftnoteProject(
          id: 'proj-sec-1',
          name: 'Sec Test',
          orderNumber: '26-SEC-01',
        ),
        file: const CraftnoteFile(
          id: 'file-evil-1',
          name: '../../escaped_evil.db',
        ),
        isManagerMode: false,
      );

      final escapedFile = File(p.join(tempDir.path, 'escaped_evil.db'));
      expect(
        escapedFile.existsSync(),
        isFalse,
        reason:
            'H16: downloadAndImportPackage allowed path traversal via unsanitized file.name ("../../escaped_evil.db")!',
      );

      final leftoverTempFiles = nestedTemp
          .listSync()
          .whereType<File>()
          .where((f) => p.basename(f.path).startsWith('cn_import_'))
          .toList();
      expect(
        leftoverTempFiles,
        isEmpty,
        reason:
            'H16: downloadAndImportPackage leaked temporary downloaded .db file without try/finally cleanup!',
      );
    });
  });
}
