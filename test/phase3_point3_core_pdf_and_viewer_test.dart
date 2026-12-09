import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/services/pdf_export_service.dart';
import 'package:wartungstool/widgets/full_screen_photo_viewer.dart';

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

/// Phase 3 — Point 3 (Core: H19 & H28) [Target branch: feature/general-inspection-core]:
/// Verifies Window & RWA PDF export support and FullScreenPhotoGalleryViewer
/// resilience against empty lists and prefixed/corrupt base64 strings.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('phase3_p3_core_pdf_');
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

  group('Phase 3 Point 3 (Core): Multi-Asset PDF Export (H19) & Photo Viewer Safety (H28)', () {
    test(
        '[P3-3.9 / H19-PDF] PdfExportService.exportSingleInspectionPdf exports Window and RWA asset data (NOT an empty Door table)',
        () async {
      // Description:
      // Creates a Window inspection with 1 window ('F-99', 'Büro Nord') and an
      // RWA inspection with 1 RWA system ('RWA-99', 'Treppenhaus West'). Calls
      // PdfExportService.exportSingleInspectionPdf for both and extracts PDF text.
      //
      // Expected Result:
      // - Window PDF text contains 'F-99' and 'Büro Nord'.
      // - RWA PDF text contains 'RWA-99' and 'Treppenhaus West'.
      final winInspId = await DatabaseService.insertInspection({
        'clientName': 'Fenster PDF GmbH',
        'objectAddress': 'Fensterweg 99',
        'date': '2026-12-09',
        'jobNumber': '26-PDF-WIN',
        'assetType': 'window',
      });
      final winId = await DatabaseService.insertWindow(Window(
        windowAlias: 'WIN-PDF-99',
        windowNumber: 'F-99',
        floor: '2.OG',
        roomNumber: '205',
        roomDesignation: 'Büro Nord',
        windowType: 'DKL',
        material: 'Aluminium',
        fittings: 'Schüco',
        wingDimensions: '1400x1100',
        windowFunctionOK: true,
      ));
      await DatabaseService.insertInspectionWindow({
        'inspectionId': winInspId,
        'windowId': winId,
        'status': 'In Ordnung',
      });

      final rwaInspId = await DatabaseService.insertInspection({
        'clientName': 'RWA PDF GmbH',
        'objectAddress': 'Abzugweg 99',
        'date': '2026-12-09',
        'jobNumber': '26-PDF-RWA',
        'assetType': 'rwa',
      });
      final rwaId = await DatabaseService.insertRwaSystem(RwaSystem(
        systemAlias: 'RWA-99',
        projectNumber: 'P-PDF-RWA',
        systemType: 'elektrisch',
        objectAddress: 'Abzugweg 99',
        building: 'Hauptgebäude',
        floor: 'DG',
        room: 'Treppenhaus West',
        systemFunctionOK: true,
      ));
      await DatabaseService.insertInspectionRwa({
        'inspectionId': rwaInspId,
        'rwaSystemId': rwaId,
        'status': 'Completed',
      });

      final winPdfPath = p.join(tempDir.path, 'window_report.pdf');
      final winFile = await PdfExportService.exportSingleInspectionPdf(
        winInspId,
        winPdfPath,
        isManagerMode: true,
      );
      final winDoc = PdfDocument(inputBytes: await winFile.readAsBytes());
      final winText = PdfTextExtractor(winDoc).extractText();
      winDoc.dispose();
      expect(
        winText.contains('F-99') && winText.contains('Büro Nord'),
        isTrue,
        reason:
            'H19: Window PDF export produced an empty Door table without window F-99 / Büro Nord!',
      );

      final rwaPdfPath = p.join(tempDir.path, 'rwa_report.pdf');
      final rwaFile = await PdfExportService.exportSingleInspectionPdf(
        rwaInspId,
        rwaPdfPath,
        isManagerMode: true,
      );
      final rwaDoc = PdfDocument(inputBytes: await rwaFile.readAsBytes());
      final rwaText = PdfTextExtractor(rwaDoc).extractText();
      rwaDoc.dispose();
      expect(
        rwaText.contains('RWA-99') && rwaText.contains('Treppenhaus West'),
        isTrue,
        reason:
            'H19: RWA PDF export produced an empty Door table without RWA-99 / Treppenhaus West!',
      );
    });

    testWidgets(
        '[P3-3.10 / H28-Viewer] FullScreenPhotoGalleryViewer handles empty photo list and corrupt/prefixed base64 without crashing',
        (tester) async {
      // Description:
      // 1) Pumps FullScreenPhotoGalleryViewer with an empty photos list ([]).
      // 2) Pumps FullScreenPhotoGalleryViewer with a corrupt/prefixed base64 entry.
      //
      // Expected Result:
      // Neither case throws RangeError (clamp(0, -1)) or FormatException.
      await tester.pumpWidget(const MaterialApp(
        home: FullScreenPhotoGalleryViewer(
          photos: [],
          initialIndex: 0,
        ),
      ));
      await tester.pump();
      expect(
        tester.takeException(),
        isNull,
        reason:
            'H28: FullScreenPhotoGalleryViewer crashed with RangeError when photos is empty!',
      );

      await tester.pumpWidget(const MaterialApp(
        home: FullScreenPhotoGalleryViewer(
          photos: ['20261209#NOT_VALID_BASE64!!!'],
          initialIndex: 0,
        ),
      ));
      await tester.pump();
      expect(
        tester.takeException(),
        isNull,
        reason:
            'H28: FullScreenPhotoGalleryViewer crashed with FormatException on prefixed/corrupt base64!',
      );
    });
  });
}
