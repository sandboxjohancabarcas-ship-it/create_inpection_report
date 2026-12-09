import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/new_window_page.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/services/window_options_service.dart';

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

// Valid 1x1 transparent PNG in base64
final String _valid1x1PngBase64 = base64Encode(Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]));

/// Phase 3 — Points 2 & 3 (Windows: H25, H24) [Target branch: windows-inspection]:
/// Verifies that informational 'Hinweis' entries do not force a functioning window
/// into defective state, and that deleting the last window photo clears DB attachments.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('phase3_p2_window_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    await WindowOptionsService.ensureLoaded();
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

  group('Phase 3 Points 2 & 3 (Windows): Hinweis Handling (H25) & Last Photo Deletion (H24)', () {
    testWidgets(
        '[P3-2.5 / H25-Window] NewWindowPage does NOT force _windowFunctionOK=false when window only has an informational Hinweis notice',
        (tester) async {
      // Description:
      // Creates a functioning window (windowFunctionOK: true) with 1 recorded
      // informational notice (severity: 'hinweis', code: '0.1'). Opens NewWindowPage.
      //
      // Expected Result:
      // The window function switch remains TRUE (NOT forced to false because
      // _loadOpenDefectCount counted a Hinweis notice as an open defect).
      late int inspId;
      late Window win;
      await tester.runAsync(() async {
        final catId = await LocalDatabaseService.insertErrorCatalog(ErrorCatalog(
          code: '0.1',
          description: 'Hinweis: Rahmen leicht verschmutzt',
          category: 'Hinweis',
          assetType: 'window',
          severity: 'hinweis',
          status: 'Approved',
        ));
        inspId = await LocalDatabaseService.insertInspection({
          'clientName': 'Fenster Hinweis GmbH',
          'objectAddress': 'Glasstr 1',
          'date': '2026-12-09',
          'jobNumber': '26-H25-W',
          'assetType': 'window',
          'isLocked': 0,
        });
        final winId = await LocalDatabaseService.insertWindow(Window(
          windowAlias: 'WIN-H25-01',
          windowNumber: 'F-01',
          floor: 'EG',
          roomNumber: '101',
          roomDesignation: 'Büro',
          windowType: 'DKL',
          material: 'Holz',
          fittings: 'Schüco',
          wingDimensions: '1200x900',
          windowFunctionOK: true,
        ));
        final juncId = await LocalDatabaseService.insertInspectionWindow({
          'inspectionId': inspId,
          'windowId': winId,
          'status': 'In Ordnung',
        });
        await LocalDatabaseService.insertInspectionWindowError(InspectionWindowError(
          inspectionWindowId: juncId,
          errorId: catId,
          errorCode: '0.1',
          quantity: 1,
          severity: 'hinweis',
          notes: 'Hinweis: rein informativ',
          resolutionStatus: 'Open',
        ));
        win = (await LocalDatabaseService.getWindowById(winId))!;
      });

      await tester.binding.setSurfaceSize(const Size(1280, 3200));
      await tester.pumpWidget(MaterialApp(
        home: NewWindowPage(
          window: win,
          inspectionId: inspId,
          isManagerMode: false,
          isReadOnly: false,
        ),
      ));
      await _pumpAsync(tester);

      final functionSwitch =
          find.widgetWithText(SwitchListTile, 'Fenster in Ordnung');
      expect(functionSwitch, findsOneWidget);
      final sw = tester.widget<SwitchListTile>(functionSwitch);
      expect(
        sw.value,
        isTrue,
        reason:
            'H25: NewWindowPage counted an informational Hinweis as an open defect and forced _windowFunctionOK=false!',
      );
    });

    testWidgets(
        '[P3-3.1 / H24-Window] Deleting the last window photo in NewWindowPage clears inspection_windows.attachments in DB',
        (tester) async {
      // Description:
      // Creates a window with 1 existing photo stored in inspection_windows.attachments.
      // Opens NewWindowPage, opens the photo dialog ("Fensterfoto (1)"), taps the
      // delete icon and confirms "Löschen".
      //
      // Expected Result:
      // inspection_windows.attachments in Local DB is cleared to '' (empty), so
      // the deleted photo does NOT reappear on reopen.
      late int inspId;
      late Window win;
      await tester.runAsync(() async {
        inspId = await LocalDatabaseService.insertInspection({
          'clientName': 'Foto Delete GmbH',
          'objectAddress': 'Fotoweg 1',
          'date': '2026-12-09',
          'jobNumber': '26-H24-W',
          'assetType': 'window',
          'isLocked': 0,
        });
        final winId = await LocalDatabaseService.insertWindow(Window(
          windowAlias: 'WIN-H24-01',
          windowNumber: 'F-02',
          floor: 'EG',
          roomNumber: '102',
          roomDesignation: 'Büro',
          windowType: 'DKL',
          material: 'Holz',
          fittings: 'Schüco',
          wingDimensions: '1200x900',
          windowFunctionOK: true,
        ));
        await LocalDatabaseService.insertInspectionWindow({
          'inspectionId': inspId,
          'windowId': winId,
          'status': 'In Ordnung',
          'attachments': _valid1x1PngBase64,
        });
        win = (await LocalDatabaseService.getWindowById(winId))!;
      });

      await tester.binding.setSurfaceSize(const Size(1280, 2400));
      await tester.pumpWidget(MaterialApp(
        home: NewWindowPage(
          window: win,
          inspectionId: inspId,
          isManagerMode: false,
          isReadOnly: false,
        ),
      ));
      await _pumpAsync(tester);

      final photoBtn = find.textContaining('Fensterfoto (1)');
      expect(photoBtn, findsOneWidget);
      await tester.tap(photoBtn);
      await tester.pumpAndSettle();

      final deleteIcon = find.byIcon(Icons.delete);
      expect(deleteIcon, findsAtLeastNWidgets(1));
      await tester.tap(deleteIcon.first);
      await tester.pumpAndSettle();

      final confirmDelete = find.widgetWithText(ElevatedButton, 'Löschen');
      expect(confirmDelete, findsOneWidget);
      await tester.tap(confirmDelete);
      await _pumpAsync(tester);

      final rows = await tester.runAsync(() =>
          LocalDatabaseService.getInspectionWindowsByInspectionId(inspId));
      final savedAttachments = (rows!.single['attachments'] ?? '').toString().trim();
      expect(
        savedAttachments,
        isEmpty,
        reason:
            'H24: Deleting the last window photo passed attachments=null and left the old photo persisted in DB!',
      );
    });
  });
}
