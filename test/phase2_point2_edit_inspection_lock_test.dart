import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/widgets/edit_inspection_dialog.dart';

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

/// Phase 2 — Point 2 (Core: H30-EditInspectionDialog) [Target branch: feature/general-inspection-core]:
/// Verifies that EditInspectionDialog blocks Inspectors from editing locked or
/// metadata-protected inspections.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('phase2_p2_edit_insp_');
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

  group('Phase 2 Point 2 (Core): EditInspectionDialog Lock Guard (H30)', () {
    testWidgets(
        '[P2-2.7 / H30] Inspector cannot save changes in EditInspectionDialog for a locked (isLocked=1) current-year inspection',
        (tester) async {
      // Description:
      // Creates a LOCKED (isLocked = 1) current-year inspection in Local DB.
      // Opens EditInspectionDialog with isManagerMode: false, attempts to change
      // clientName to 'Unbefugt Geändert', and taps "Speichern".
      //
      // Expected Result:
      // EditInspectionDialog must enforce isLocked (and Inspector metadata immutability):
      // the change must NOT be saved to Local DB (`clientName` stays 'Original Kunde').
      late int inspId;
      await tester.runAsync(() async {
        inspId = await LocalDatabaseService.insertInspection({
          'clientName': 'Original Kunde',
          'objectAddress': 'Originalstraße 1',
          'date': '2026-12-09',
          'jobNumber': '26-H30-LOCK',
          'projectNumber': 'P-H30',
          'isLocked': 1,
          'assetType': 'door',
        });
      });

      await tester.binding.setSurfaceSize(const Size(1280, 1200));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: EditInspectionDialog(
            inspectionId: inspId,
            isManagerMode: false,
          ),
        ),
      ));
      await _pumpAsync(tester);

      // Try to edit clientName field and save
      final clientField = find.widgetWithText(TextFormField, 'Original Kunde');
      expect(clientField, findsOneWidget);
      await tester.enterText(clientField, 'Unbefugt Geändert');
      await tester.pump();

      final saveBtn = find.text('Metadaten speichern');
      expect(saveBtn, findsOneWidget);
      await tester.ensureVisible(saveBtn);
      await tester.pump();
      await tester.tap(saveBtn);
      await _pumpAsync(tester);

      final updated = await tester
          .runAsync(() => LocalDatabaseService.getInspectionById(inspId));
      expect(
        updated!['clientName'],
        equals('Original Kunde'),
        reason:
            'H30: EditInspectionDialog allowed Inspector to overwrite a locked (isLocked=1) inspection!',
      );
    });
  });
}
