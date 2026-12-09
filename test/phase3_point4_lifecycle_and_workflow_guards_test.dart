import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/widgets/create_project_dialog.dart';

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

Future<void> _pumpAsync(WidgetTester tester, {int cycles = 8}) async {
  for (int i = 0; i < cycles; i++) {
    await tester
        .runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
  }
}

/// Phase 3 — Point 4 (Core: M16 & H30) [Target branch: feature/general-inspection-core]:
/// Verifies PlatformDispatcher.instance.onError logging in main.dart, Inspector
/// standalone project creation in CreateProjectDialog, and confirmation/finally
/// guards in MasterDoorsPage.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('phase3_p4_core_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    await DatabaseService.clearDatabase();
    await LocalDatabaseService.closeDb();
    await LocalDatabaseService.clearSyncedData();
  });

  tearDown(() async {
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group(
      'Phase 3 Point 4 (Core): Lifecycle Error Hook (M16) & Workflow Safety (H30)',
      () {
    test(
        '[P3-4.1 / M16] main.dart hooks PlatformDispatcher.instance.onError to log uncaught async errors',
        () {
      // Description:
      // Checks lib/main.dart for PlatformDispatcher.instance.onError registration
      // forwarding uncaught asynchronous errors to AppLogger.
      //
      // Expected Result:
      // main.dart configures PlatformDispatcher.instance.onError.
      final mainSource = File('lib/main.dart').readAsStringSync();
      expect(
        mainSource.contains('PlatformDispatcher.instance.onError'),
        isTrue,
        reason:
            'M16: lib/main.dart never hooks PlatformDispatcher.instance.onError for uncaught async errors!',
      );
    });

    testWidgets(
        '[P3-4.2 / H30-InspectorNewProject] CreateProjectDialog in Inspector mode (without sourceInspectionId) keeps project/client fields editable for creating a new standalone project even when another inspection exists',
        (tester) async {
      // Description:
      // Seeds an existing inspection in LocalDatabaseService, then opens
      // CreateProjectDialog(isInspectorMode: true, sourceInspectionId: null).
      //
      // Expected Result:
      // Project number, client name, and object address fields remain editable
      // (enabled == true and readOnly == false) instead of locking onto the
      // unrelated first inspection on device!
      await tester.runAsync(() async {
        await LocalDatabaseService.insertInspection({
          'clientName': 'Alter Kunde GmbH',
          'objectAddress': 'Altweg 1',
          'projectNumber': 'P-OLD-999',
          'date': '2026-12-09',
          'jobNumber': '26-OLD-01',
          'assetType': 'door',
        });
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1400));
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: CreateProjectDialog(
            isInspectorMode: true,
            sourceInspectionId: null,
          ),
        ),
      ));
      await _pumpAsync(tester);

      // Find the Kundenname TextFormField
      final clientField = find.byWidgetPredicate((w) {
        if (w is TextField) {
          final label = w.decoration?.labelText ?? '';
          return label.toLowerCase().contains('kunde');
        }
        return false;
      });
      expect(clientField, findsAtLeastNWidgets(1));
      final tf = tester.widget<TextField>(clientField.first);
      expect(
        tf.enabled != false && tf.readOnly == false,
        isTrue,
        reason:
            'H30: CreateProjectDialog locked out Android Inspectors from entering a new standalone client/project whenever any inspection existed on device!',
      );
      expect(
        tf.controller?.text ?? '',
        isEmpty,
        reason:
            'H30: CreateProjectDialog auto-locked onto an unrelated existing inspection even when sourceInspectionId was null!',
      );
    });

    test(
        '[P3-4.3 / H30-MasterConsolidate] MasterDoorsPage confirms before consolidateJobToErledigt and wraps _handlePurgeAll in try/finally',
        () {
      // Description:
      // Inspects MasterDoorsPage to verify:
      // 1) _handlePurgeAll resets _isProcessing = false in a finally block so
      //    exceptions never freeze the UI permanently.
      // 2) Calling consolidateJobToErledigt is guarded by a confirmation dialog
      //    and busy state guard.
      //
      // Expected Result:
      // Both _handlePurgeAll (try/finally) and consolidateJobToErledigt
      // (confirmation showDialog) safety guards are present.
      final src = File('lib/pages/master_doors_page.dart').readAsStringSync();

      final purgeMatch = RegExp(
        r'Future<void> _handlePurgeAll\(\) async \{([\s\S]*?)\n  \}',
      ).firstMatch(src);
      expect(purgeMatch, isNotNull);
      expect(
        purgeMatch!.group(1)!.contains('finally'),
        isTrue,
        reason:
            'H30: MasterDoorsPage._handlePurgeAll lacks try/finally and freezes _isProcessing=true on error!',
      );

      final consolidateIdx = src.indexOf('consolidateJobToErledigt(');
      expect(consolidateIdx, greaterThan(0));
      final windowBefore = src.substring(
        (consolidateIdx - 2500).clamp(0, consolidateIdx),
        consolidateIdx,
      );
      expect(
        windowBefore.contains('showDialog'),
        isTrue,
        reason:
            'H30: MasterDoorsPage executes destructive consolidateJobToErledigt on 1 tap without a confirmation dialog!',
      );
    });
  });
}
