import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:wartungstool/services/craftnote_credentials_service.dart';
import 'package:wartungstool/widgets/craftnote_test_mode_switch.dart';

class _TestPathProvider extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  final Directory dir;
  _TestPathProvider(this.dir);

  @override
  Future<String?> getApplicationSupportPath() async => dir.path;
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('cn_switch_test_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    CraftnoteCredentialsService.setTestMode(true);
  });

  tearDown(() {
    CraftnoteCredentialsService.setTestMode(true);
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('CraftnoteTestModeSwitch toggles test mode', (tester) async {
    bool? callbackValue;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CraftnoteTestModeSwitch(
            compact: true,
            onChanged: (val) => callbackValue = val,
          ),
        ),
      ),
    );

    expect(find.text('Test (Sandbox)'), findsOneWidget);
    expect(find.byIcon(Icons.shield), findsOneWidget);
    expect(CraftnoteCredentialsService.isTestMode, isTrue);

    // Tap to toggle from Test -> Live (requires confirmation dialog)
    await tester.tap(find.byType(CraftnoteTestModeSwitch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Produktiv-Modus aktivieren'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();

    expect(CraftnoteCredentialsService.isTestMode, isFalse);
    expect(callbackValue, isFalse);
    expect(find.text('Live (Produktiv)'), findsOneWidget);
    expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);

    // Tap again to switch back
    await tester.tap(find.byType(CraftnoteTestModeSwitch));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();

    expect(CraftnoteCredentialsService.isTestMode, isTrue);
    expect(callbackValue, isTrue);
    expect(find.text('Test (Sandbox)'), findsOneWidget);
  });
}
