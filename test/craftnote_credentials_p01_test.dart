import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:wartungstool/services/craftnote_credentials_service.dart';
import 'package:wartungstool/widgets/craftnote_settings_dialog.dart';

class _TempPathProvider extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  final Directory dir;
  _TempPathProvider(this.dir);

  @override
  Future<String?> getApplicationSupportPath() async => dir.path;

  @override
  Future<String?> getApplicationDocumentsPath() async => dir.path;

  @override
  Future<String?> getTemporaryPath() async => dir.path;
}

void main() {
  late Directory tempDir;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('cn_p01_test_');
    PathProviderPlatform.instance = _TempPathProvider(tempDir);
    await CraftnoteCredentialsService.resetToDefaults();
  });

  tearDown(() async {
    await CraftnoteCredentialsService.resetToDefaults();
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  group('P0-1: Craftnote Build-Mode Defaults, Persistence & Hidden Secrets', () {
    test('Test/Debug builds default to Sandbox Test Mode (isTestMode == true)', () {
      expect(CraftnoteCredentialsService.defaultTestMode, isTrue);
      expect(CraftnoteCredentialsService.isTestMode, isTrue);
    });

    test(
        'saveCredentials persists runtime preferences without writing API key to disk, and loadCredentials restores them',
        () async {
      CraftnoteCredentialsService.setCredentials(
        apiKey: 'SUPER_SECRET_KEY_DO_NOT_WRITE',
        clientId: 'SUPER_SECRET_CLIENT_DO_NOT_WRITE',
        folder: 'CustomFolder',
        isTestMode: false,
      );

      await CraftnoteCredentialsService.saveCredentials(
        folder: 'CustomFolder',
        isTestMode: false,
      );

      final configFile =
          File('${tempDir.path}/WartungsTool/craftnote_config.json');
      expect(await configFile.exists(), isTrue);
      final rawJson = await configFile.readAsString();
      expect(rawJson, isNot(contains('SUPER_SECRET_KEY_DO_NOT_WRITE')));
      expect(rawJson, isNot(contains('SUPER_SECRET_CLIENT_DO_NOT_WRITE')));
      expect(rawJson, contains('CustomFolder'));

      // Reset in-memory state (without deleting disk file) and call loadCredentials()
      CraftnoteCredentialsService.setTestMode(true);
      await CraftnoteCredentialsService.loadCredentials();

      expect(CraftnoteCredentialsService.isLoaded, isTrue);
      expect(CraftnoteCredentialsService.isTestMode, isFalse);
      expect(CraftnoteCredentialsService.folder, equals('CustomFolder'));
    });

    testWidgets(
        'CraftnoteSettingsDialog hides API Key and Client ID from users',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      CraftnoteCredentialsService.setCredentials(
        apiKey: 'HIDDEN_LIVE_API_KEY_12345',
        clientId: 'HIDDEN_LIVE_CLIENT_ID_67890',
        isTestMode: true,
      );

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: CraftnoteSettingsDialog())),
      );
      await tester.pumpAndSettle();

      // Must show protected status banner and NEVER render raw secrets
      expect(find.textContaining('Sicher im Build hinterlegt'), findsOneWidget);
      expect(find.textContaining('HIDDEN_LIVE_API_KEY_12345'), findsNothing);
      expect(find.textContaining('HIDDEN_LIVE_CLIENT_ID_67890'), findsNothing);
      expect(find.textContaining('X-CN-API-KEY'), findsNothing);
    });
  });
}
