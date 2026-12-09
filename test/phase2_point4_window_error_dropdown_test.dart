import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/window_error_management_page.dart';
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

Future<void> _pumpAsync(WidgetTester tester, {int cycles = 8}) async {
  for (int i = 0; i < cycles; i++) {
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
  }
}

/// Phase 2 — Point 4 (Windows: C22-WindowErrorManagement) [Target branch: windows-inspection]:
/// Verifies that WindowErrorManagementPage._showEditDialog normalizes lowercase
/// resolutionStatus ('open') and legacy severity ('Major') without crashing Flutter's
/// DropdownButtonFormField assertion.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('phase2_p4_win_dd_');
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

  group('Phase 2 Point 4 (Windows): Error Edit Dropdown Normalization (C22)',
      () {
    testWidgets(
        '[P2-4.1 / C22-Window] Opening Edit dialog on a window error with status="open" and severity="Major" must NOT crash DropdownButtonFormField',
        (tester) async {
      // Description:
      // Inserts a Window error with lowercase resolutionStatus='open' and legacy
      // severity='Major' (both occur in DB/imports). Pumps WindowErrorManagementPage,
      // opens the card popup menu, and taps "Bearbeiten".
      //
      // Expected Result:
      // The edit AlertDialog opens cleanly with zero Flutter exceptions (no
      // AssertionError: "There should be exactly one item with [DropdownButton]'s value").
      late int inspId;
      late int winId;
      await tester.runAsync(() async {
        final catId = await LocalDatabaseService.insertErrorCatalog(ErrorCatalog(
          code: '9.1',
          description: 'Beschlag defekt',
          category: 'Beschlag',
          assetType: 'window',
          status: 'Approved',
        ));
        inspId = await LocalDatabaseService.insertInspection({
          'clientName': 'Fenster Dropdown GmbH',
          'objectAddress': 'Testweg 9',
          'date': '2026-12-09',
          'jobNumber': '26-C22-WIN',
          'assetType': 'window',
          'isLocked': 0,
        });
        winId = await LocalDatabaseService.insertWindow(Window(
          windowAlias: 'WIN-C22-01',
          windowNumber: 'F-01',
          floor: 'EG',
          roomNumber: '101',
          roomDesignation: 'Büro',
          windowType: 'DKL',
          material: 'Holz',
          fittings: 'Schüco',
          wingDimensions: '1200x900',
          windowFunctionOK: false,
        ));
        final juncId = await LocalDatabaseService.insertInspectionWindow({
          'inspectionId': inspId,
          'windowId': winId,
          'status': 'Inspected',
        });
        await LocalDatabaseService.insertInspectionWindowError(
            InspectionWindowError(
          inspectionWindowId: juncId,
          errorId: catId,
          errorCode: '9.1',
          quantity: 1,
          severity: 'Major', // Legacy capitalized severity!
          notes: 'Legacy Import',
          resolutionStatus: 'open', // Lowercase status!
        ));
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1200));
      await tester.pumpWidget(MaterialApp(
        home: WindowErrorManagementPage(
          windowId: winId,
          windowNumber: 'F-01',
          inspectionId: inspId,
          isManagerMode: false,
        ),
      ));
      await _pumpAsync(tester);

      final menuBtn = find.byType(PopupMenuButton<String>);
      expect(menuBtn, findsOneWidget);
      await tester.tap(menuBtn);
      await tester.pumpAndSettle();

      final editItem = find.text('Bearbeiten');
      expect(editItem, findsOneWidget);
      await tester.tap(editItem);
      await tester.pumpAndSettle();

      expect(
        tester.takeException(),
        isNull,
        reason:
            'C22: WindowErrorManagementPage._showEditDialog threw DropdownButtonFormField AssertionError on status="open"/severity="Major"!',
      );
      expect(find.byType(AlertDialog), findsOneWidget);
    });
  });
}
