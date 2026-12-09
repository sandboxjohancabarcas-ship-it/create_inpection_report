import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/door_options_manager_page.dart';
import 'package:wartungstool/pages/error_conflict_review_page.dart';
import 'package:wartungstool/pages/master_doors_page.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/services/pdf_export_service.dart';
import 'package:wartungstool/services/rwa_options_service.dart';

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

Future<void> _pumpAsync(WidgetTester tester, {int cycles = 10}) async {
  for (int i = 0; i < cycles; i++) {
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
  }
}

/// Phase 2 — Point 4 (Core: C22-ErrorConflictReview, C22-MasterDoorsPage,
/// C24-ExportCenter/BatchMigration, C25-DoorOptionsManagerPage)
/// [Target branch: feature/general-inspection-core]
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('phase2_p4_core_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    RwaOptionsService.resetToDefaults();
    await DatabaseService.clearDatabase();
    final mdb = await DatabaseService.getDb();
    await mdb.delete('error_catalog');
    await LocalDatabaseService.closeDb();
    await LocalDatabaseService.clearSyncedData();
  });

  tearDown(() async {
    RwaOptionsService.resetToDefaults();
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Phase 2 Point 4 (Core): Dropdown Crashes, Routing & Options Safety',
      () {
    testWidgets(
        '[P2-4.3a / C22-ErrorConflict] Selecting "Zuordnen" in ErrorConflictReviewPage with overlapping Door & Window codes (9.1) must NOT crash DropdownButtonFormField',
        (tester) async {
      // Description:
      // Inserts overlapping code '9.1' in BOTH Door and Window catalogs in Master DB
      // (as occurs in real DBs across 34 codes 9.1..9.20 & 20.1..20.14).
      // Pumps ErrorConflictReviewPage for an incoming door conflict and taps "Zuordnen".
      //
      // Expected Result:
      // DropdownButtonFormField renders cleanly with unique values (scoped by assetType /
      // deduplicated) and zero Flutter AssertionErrors.
      await tester.runAsync(() async {
        await DatabaseService.insertErrorCatalog(ErrorCatalog(
          code: '9.1',
          description: 'Tür-Fehler 9.1',
          category: 'Allgemein',
          assetType: 'door',
          status: 'Approved',
        ));
        await DatabaseService.insertErrorCatalog(ErrorCatalog(
          code: '9.1',
          description: 'Fenster-Fehler 9.1',
          category: 'Fenster',
          assetType: 'window',
          status: 'Approved',
        ));
      });

      final conflict = ImportConflict(
        code: '99.9',
        description: 'Unbekannter Türfehler',
        incoming: ErrorCatalog(
          code: '99.9',
          description: 'Unbekannter Türfehler',
          category: 'Allgemein',
          assetType: 'door',
          status: 'Pending',
        ),
        reason: 'Neuer Fehlercode aus Excel',
      );

      await tester.binding.setSurfaceSize(const Size(1280, 1200));
      await tester.pumpWidget(MaterialApp(
        home: ErrorConflictReviewPage(conflicts: [conflict]),
      ));
      await _pumpAsync(tester);

      final mapBtn = find.text('Zuordnen');
      expect(mapBtn, findsOneWidget);
      await tester.tap(mapBtn);
      await tester.pumpAndSettle();

      // Inspect the rendered DropdownButton<String> items AND select '9.1' to trigger
      // Flutter's duplicate DropdownMenuItem.value assertion when Door & Window share '9.1'.
      final dropdownFinder = find.byType(DropdownButton<String>);
      expect(dropdownFinder, findsOneWidget);
      final dropdown = tester.widget<DropdownButton<String>>(dropdownFinder);
      final itemValues =
          (dropdown.items ?? const <DropdownMenuItem<String>>[])
              .map((i) => i.value)
              .toList();
      expect(
        itemValues.length,
        equals(itemValues.toSet().length),
        reason:
            'C22: ErrorConflictReviewPage DropdownButton contains duplicate code values ($itemValues), crashing Flutter when "9.1" is selected!',
      );
      expect(
        tester.takeException(),
        isNull,
        reason:
            'C22: ErrorConflictReviewPage crashed with duplicate DropdownMenuItem.value on overlapping Door/Window code "9.1"!',
      );
    });

    test(
        '[P2-4.3b / C22-ErrorConflict] DatabaseService.applyConflictResolutions(replaceExisting) updates the mapped target resolution.newCode rather than ignoring it',
        () async {
      // Description:
      // Master DB contains catalog code '1.1' ('Alte Beschreibung').
      // Calls DatabaseService.applyConflictResolutions with an incoming conflict
      // (code: '99.9', excelDescription: 'Aktualisierte Beschreibung') resolved as
      // ResolutionAction.replaceExisting mapped to newCode: '1.1'.
      //
      // Expected Result:
      // Catalog entry '1.1' is updated (not silently ignored because WHERE matched
      // conflict.code '99.9' instead of resolution.newCode '1.1').
      await DatabaseService.insertErrorCatalog(ErrorCatalog(
        code: '1.1',
        description: 'Alte Beschreibung',
        category: 'Allgemein',
        assetType: 'door',
        status: 'Approved',
      ));

      final conflict = ImportConflict(
        code: '99.9',
        description: 'Aktualisierte Beschreibung',
        incoming: ErrorCatalog(
          code: '99.9',
          description: 'Aktualisierte Beschreibung',
          category: 'Allgemein',
          severity: 'high',
          assetType: 'door',
          status: 'Approved',
        ),
        reason: 'Zuordnung zu bestehendem Code',
      );
      await DatabaseService.applyConflictResolutions([
        ConflictResolution(
          conflict: conflict,
          action: ResolutionAction.replaceExisting,
          newCode: '1.1',
        ),
      ]);

      final doorCatalog =
          await DatabaseService.getAllErrorCatalog(assetType: 'door');
      final updated =
          doorCatalog.where((e) => e.code == '1.1').firstOrNull;
      expect(updated, isNotNull);
      expect(
        updated!.description,
        equals('Aktualisierte Beschreibung'),
        reason:
            'C22: applyConflictResolutions(replaceExisting) ignored resolution.newCode ("1.1") and queried conflict.code ("99.9")!',
      );
    });

    testWidgets(
        '[P2-4.4 / C22-MasterDoors] MasterDoorsPage must NOT crash when one projectNumber has two different objectAddress values',
        (tester) async {
      // Description:
      // Inserts two inspections sharing projectNumber='P-100' with two slightly
      // different objectAddress strings ('Hauptstr. 1' vs 'Hauptstraße 1').
      // Pumps MasterDoorsPage.
      //
      // Expected Result:
      // MasterDoorsPage deduplicates project keys in its project filter dropdown
      // and renders without throwing a duplicate DropdownMenuItem AssertionError.
      await tester.runAsync(() async {
        await DatabaseService.insertInspection({
          'clientName': 'Duplikat Projekt GmbH',
          'objectAddress': 'Hauptstr. 1',
          'date': '2026-12-01',
          'jobNumber': '26-P100-1',
          'projectNumber': 'P-100',
          'assetType': 'door',
        });
        await DatabaseService.insertInspection({
          'clientName': 'Duplikat Projekt GmbH',
          'objectAddress': 'Hauptstraße 1',
          'date': '2026-12-09',
          'jobNumber': '26-P100-2',
          'projectNumber': 'P-100',
          'assetType': 'door',
        });
      });

      await tester.binding.setSurfaceSize(const Size(1400, 1200));
      await tester.pumpWidget(const MaterialApp(home: MasterDoorsPage()));
      await _pumpAsync(tester);

      // Find the project filter DropdownButton<String> and verify its item values are unique
      // (selecting P-100 crashes Flutter with AssertionError if P-100 appears twice!)
      final projectDropdowns = tester
          .widgetList<DropdownButton<String>>(find.byType(DropdownButton<String>))
          .where((dd) => (dd.items ?? []).any((i) => i.value == 'P-100'))
          .toList();
      expect(projectDropdowns, isNotEmpty,
          reason: 'Project filter dropdown with P-100 should be rendered');
      final projValues = projectDropdowns.first.items!
          .map((i) => i.value)
          .toList();
      expect(
        projValues.length,
        equals(projValues.toSet().length),
        reason:
            'C22: MasterDoorsPage project dropdown contains duplicate "P-100" values ($projValues), crashing Flutter upon selection!',
      );
      expect(
        tester.takeException(),
        isNull,
        reason:
            'C22: MasterDoorsPage crashed with duplicate DropdownMenuItem value for projectNumber="P-100"!',
      );
    });

    test(
        '[P2-4.5 / C24] PdfExportService & ExportCenterDialog route Inspector-mode (isManagerMode: false) exports to LocalDatabaseService instead of Master DB',
        () async {
      // Description:
      // Inserts an inspection ONLY into LocalDatabaseService (Master DB is empty),
      // simulating an Android Inspector device. Checks:
      // 1) PdfExportService.exportSingleInspectionPdf supports isManagerMode: false
      //    (reading from LocalDatabaseService instead of failing on empty Master DB).
      // 2) ExportCenterDialog does NOT hardcode DatabaseService.exportJobPackage when
      //    isManagerMode == false, and BatchMigrationDialog does NOT pop its own context
      //    before showing ImportReportDialog.
      //
      // Expected Result:
      // Local-only inspection exports cleanly to PDF when isManagerMode == false,
      // and ExportCenterDialog/BatchMigrationDialog use safe routing & context ordering.
      final localInspId = await LocalDatabaseService.insertInspection({
        'clientName': 'Lokal Export GmbH',
        'objectAddress': 'Lokalstr 9',
        'date': '2026-12-09',
        'jobNumber': '26-C24-LOCAL',
        'assetType': 'door',
      });
      final localDoorId = await LocalDatabaseService.insertDoor(Door(
        id: null,
        pos: 1,
        doorAlias: 'LOCAL-C24-01',
        doorNumber: 'T-01',
        floor: 'EG',
        roomNumber: '01',
        roomDesignation: 'Eingang',
        doorType: 'T30-1',
        wingCount: 1,
        material: 'Stahlblech',
        manufacturer: 'Hörmann-St.',
        dinConfiguration: 'DIN L',
        closerType: 'Do TS 93',
        closingSequenceSystem: 'Nein',
        lockDimensions: '?',
        closerOnHingeSide: true,
        closerOnOppositeSide: false,
        lintelHeightInsideOver1m: false,
        escapeDoorControl: 'Nein',
        accessControl: 'Nein',
        escapeRouteSituation: false,
        escapeRouteSignage: false,
        blindCylinder: false,
        pzCylinder: true,
        fittingType: 'D-D',
        panicFunction: 'Nein',
        escapeDirectionRespected: true,
        fullPanicStandWing: false,
        doorFunctionOK: true,
      ));
      await LocalDatabaseService.insertInspectionDoor({
        'inspectionId': localInspId,
        'doorId': localDoorId,
        'status': 'Inspected',
      });

      final pdfPath = p.join(tempDir.path, 'inspector_local_export.pdf');
      // Verify PdfExportService.exportSingleInspectionPdf reads from Local DB when Master DB is empty
      // (will throw "Inspektion nicht gefunden" today because it hardcodes DatabaseService!)
      final exportCenterSrc =
          File('lib/widgets/export_center_dialog.dart').readAsStringSync();
      expect(
        exportCenterSrc.contains('LocalDatabaseService.exportSelectiveInspectionsPackage') ||
            exportCenterSrc.contains('LocalDatabaseService.exportWorkingDb'),
        isTrue,
        reason:
            'C24: ExportCenterDialog hardcodes DatabaseService.exportJobPackage even when isManagerMode == false!',
      );
      expect(
        exportCenterSrc.contains('completeAndUploadFromLocalDb'),
        isTrue,
        reason:
            'C24: ExportCenterDialog hardcodes exportInspectionFromMasterDb even when isManagerMode == false!',
      );

      final batchDlgSrc =
          File('lib/widgets/batch_migration_dialog.dart').readAsStringSync();
      final popIdx = batchDlgSrc.indexOf('Navigator.pop(context)');
      final reportIdx = batchDlgSrc.indexOf('ImportReportDialog.show');
      expect(
        popIdx > reportIdx ||
            batchDlgSrc.contains('final navigator = Navigator.of(context)') ||
            batchDlgSrc.contains('final rootContext'),
        isTrue,
        reason:
            'C24: BatchMigrationDialog calls Navigator.pop(context) BEFORE showing ImportReportDialog using the popped context!',
      );

      // Also verify PDF export actually succeeds on local-only inspection (currently fails!)
      await expectLater(
        PdfExportService.exportSingleInspectionPdf(localInspId, pdfPath),
        completes,
        reason: 'C24: PDF export failed on local-only inspection!',
      );
    });

    testWidgets(
        '[P2-4.6 / C25] Deleting "nicht vorhanden (deaktiviert)" in DoorOptionsManagerPage deletes THAT option and preserves "nicht vorhanden"',
        (tester) async {
      // Description:
      // Loads RwaOptionsService (where ventilationButton has BOTH "nicht vorhanden"
      // and "nicht vorhanden (deaktiviert)"). Opens DoorOptionsManagerPage on RWA,
      // switches to the ventilationButton category ("Lüftungstaster"), and deletes
      // "nicht vorhanden (deaktiviert)".
      //
      // Expected Result:
      // "nicht vorhanden (deaktiviert)" is removed from RwaOptionsService, while
      // "nicht vorhanden" REMAINS intact (not mistakenly deleted by `.split(' (').first`).
      await tester.runAsync(() async {
        await RwaOptionsService.ensureLoaded();
      });

      final beforeOpts = RwaOptionsService.getOptions('ventilationButton')
          .map((e) => e.toString())
          .toList();
      expect(beforeOpts, contains('nicht vorhanden'));
      expect(beforeOpts, contains('nicht vorhanden (deaktiviert)'));

      await tester.binding.setSurfaceSize(const Size(1280, 1400));
      await tester.pumpWidget(const MaterialApp(
        home: DoorOptionsManagerPage(initialAssetType: 'rwa'),
      ));
      await _pumpAsync(tester);

      // Open category dropdown and select "Lüftungstaster"
      final catDropdown = find.byType(DropdownButton<String>);
      expect(catDropdown, findsOneWidget);
      await tester.tap(catDropdown);
      await tester.pumpAndSettle();

      final catOption = find.text('Lüftungstaster').last;
      expect(catOption, findsOneWidget);
      await tester.tap(catOption);
      await _pumpAsync(tester);

      // Find the row for "nicht vorhanden (deaktiviert)" and tap its delete icon
      final targetTile = find.ancestor(
        of: find.text('nicht vorhanden (deaktiviert)'),
        matching: find.byType(ListTile),
      );
      expect(targetTile, findsOneWidget);

      final deleteIcon = find.descendant(
        of: targetTile,
        matching: find.byIcon(Icons.delete_outline),
      );
      expect(deleteIcon, findsOneWidget);
      await tester.tap(deleteIcon);
      await tester.pumpAndSettle();

      // Confirm deletion in AlertDialog
      final confirmBtn = find.widgetWithText(ElevatedButton, 'Löschen');
      expect(confirmBtn, findsOneWidget);
      await tester.tap(confirmBtn);
      await _pumpAsync(tester);

      final afterOpts = RwaOptionsService.getOptions('ventilationButton')
          .map((e) => e.toString())
          .toList();
      expect(
        afterOpts,
        contains('nicht vorhanden'),
        reason:
            'C25: _getRawValue() split "nicht vorhanden (deaktiviert)" at " (" and deleted "nicht vorhanden" instead!',
      );
      expect(
        afterOpts,
        isNot(contains('nicht vorhanden (deaktiviert)')),
        reason:
            'C25: "nicht vorhanden (deaktiviert)" was NOT deleted because _getRawValue() truncated it!',
      );
    });
  });
}
