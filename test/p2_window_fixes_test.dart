import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/pages/new_window_page.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/excel_export_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/widgets/editable_dropdown_field.dart';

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

Window _makeWindow(String alias, String number) => Window(
      windowAlias: alias,
      windowNumber: number,
      floor: '1.OG',
      roomNumber: '1.10',
      roomDesignation: 'Konferenz',
      windowType: 'DKR',
      material: 'Alu',
      fittings: 'Roto NT',
      wingDimensions: '1200x1400',
      windowFunctionOK: false,
      notes: 'Prüfnotiz Fenster',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('p2_window_test_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    await DatabaseService.clearDatabase();
    await LocalDatabaseService.closeDb();
    await LocalDatabaseService.clearSyncedData();
    final ldb = await LocalDatabaseService.getDb();
    await ldb.delete('error_catalog');
  });

  tearDown(() async {
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    if (tempDir.existsSync()) {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  group('P2-1: Inspector Window Pending error proposal governance', () {
    test(
        'Inspector creates Pending window catalog proposal -> package export -> Master import -> consolidation remap',
        () async {
      final localInspId = await LocalDatabaseService.insertInspection({
        'clientName': 'Fenster AG',
        'objectAddress': 'Glasweg 5',
        'date': '2026-06-10',
        'jobNumber': '26-88001-WN',
        'assetType': 'window',
      });
      final localWinId = await LocalDatabaseService.insertWindow(
        _makeWindow('WIN-P2-01', 'F-101'),
      );
      final localJunctionId = await LocalDatabaseService.insertInspectionWindow({
        'inspectionId': localInspId,
        'windowId': localWinId,
        'status': 'Completed',
        'notes': 'Defekt aufgenommen',
      });

      final pendingId = await LocalDatabaseService.insertErrorCatalog(
        ErrorCatalog(
          code: 'REQ-WIN-900',
          description: 'Kipp-Schere gebrochen',
          category: 'Beschlag',
          severity: 'high',
          status: 'Pending',
          assetType: 'window',
          requestedBy: 'Inspector',
          requestDate: DateTime(2026, 6, 10),
          sourceInspectionWindowId: localJunctionId,
        ),
      );
      expect(pendingId, greaterThan(0));

      await LocalDatabaseService.insertInspectionWindowError(
        InspectionWindowError(
          inspectionWindowId: localJunctionId,
          errorId: pendingId,
          errorCode: 'REQ-WIN-900',
          quantity: 1,
          severity: 'high',
          notes: 'Kipp-Schere gebrochen',
          resolutionStatus: 'Open',
        ),
      );

      final pkgPath = p.join(tempDir.path, 'window_pending_pkg.db');
      await LocalDatabaseService.exportSelectiveInspectionsPackage(
        [localInspId],
        pkgPath,
      );

      await DatabaseService.importAndMergePackage(pkgPath);

      final pendingList =
          await DatabaseService.getAllErrorCatalog(status: 'Pending');
      expect(pendingList.length, 1);
      final pending = pendingList.first;
      expect(pending.assetType, 'window');
      expect(pending.code, 'REQ-WIN-900');

      await DatabaseService.approveAndRemapPendingError(
        pending.copyWith(
          code: 'W-900',
          description: 'Kipp-Schere gebrochen (freigegeben)',
          category: 'Beschlag',
          severity: 'high',
          status: 'Approved',
        ),
        oldCode: pending.code,
        oldErrorId: pending.errorId,
      );

      expect(await DatabaseService.getAllErrorCatalog(status: 'Pending'),
          isEmpty);
      final approved = await DatabaseService.searchErrorCatalog(
        'W-900',
        assetType: 'window',
      );
      expect(approved.length, 1);
      expect(approved.first.status, 'Approved');
    });
  });

  group('P2-4: Offline Inspector Window Excel Export from LocalDatabaseService', () {
    test(
        'exportSingleWindowInspection(isManagerMode: false) exports local window inspection when Master DB is empty',
        () async {
      await LocalDatabaseService.insertErrorCatalogItems([
        ErrorCatalog(
          code: 'F-20',
          description: 'Rahmendichtung porös',
          category: 'Dichtung',
          assetType: 'window',
          status: 'Approved',
        ),
      ]);

      final localInspId = await LocalDatabaseService.insertInspection({
        'clientName': 'Offline Fensterkunde',
        'objectAddress': 'Lokalstr 9',
        'date': '2026-06-11',
        'jobNumber': '26-88002-WN',
        'assetType': 'window',
      });
      final localWinId = await LocalDatabaseService.insertWindow(
        _makeWindow('WIN-OFF-01', 'F-201'),
      );
      final localJunctionId = await LocalDatabaseService.insertInspectionWindow({
        'inspectionId': localInspId,
        'windowId': localWinId,
        'status': 'Completed',
      });
      await LocalDatabaseService.insertInspectionWindowError(
        InspectionWindowError(
          inspectionWindowId: localJunctionId,
          errorCode: 'F-20',
          quantity: 2,
          severity: 'medium',
          notes: 'Dichtung tauschen',
          resolutionStatus: 'Open',
        ),
      );

      // Confirm Master DB has no inspections at all
      expect(await DatabaseService.getAllInspections(), isEmpty);

      final outPath = p.join(tempDir.path, 'offline_window_export.xlsx');
      final exported = await ExcelExportService.exportSingleWindowInspection(
        localInspId,
        outPath,
        isManagerMode: false,
      );

      expect(exported.existsSync(), isTrue);
      expect(exported.lengthSync(), greaterThan(1000));
    });
  });

  group('P2-3: NewWindowPage read-only lock enforcement', () {
    testWidgets(
        'disables all EditableDropdownFields and Notes field when isReadOnly is true',
        (tester) async {
      late int inspId;
      late Window savedWin;

      await tester.runAsync(() async {
        inspId = await DatabaseService.insertInspection({
          'clientName': 'Locked Window Client',
          'objectAddress': 'Sperrweg 1',
          'date': '2026-06-12',
          'jobNumber': '26-88003-WN',
          'assetType': 'window',
          'isLocked': 1,
        });
        final win = _makeWindow('WIN-LOCK-01', 'F-301');
        final winId = await DatabaseService.insertWindow(win);
        savedWin = win.copyWith(id: winId);
        await DatabaseService.insertInspectionWindow({
          'inspectionId': inspId,
          'windowId': winId,
          'status': 'Completed',
        });
      });

      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(MaterialApp(
        home: NewWindowPage(
          window: savedWin,
          inspectionId: inspId,
          isManagerMode: true,
          isReadOnly: true,
        ),
      ));
      for (int i = 0; i < 20; i++) {
        await tester.runAsync(
            () => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
        if (find.byType(EditableDropdownField).evaluate().length == 7) break;
      }

      final dropdowns = tester
          .widgetList<EditableDropdownField>(find.byType(EditableDropdownField))
          .toList();
      expect(dropdowns.length, 7);
      for (final d in dropdowns) {
        expect(d.enabled, isFalse);
      }

      final notesFinder =
          find.widgetWithText(TextFormField, 'Prüfnotiz Fenster');
      expect(notesFinder, findsOneWidget);
      final notesField = tester.widget<TextFormField>(notesFinder);
      expect(notesField.enabled, isFalse);
    });
  });
}
