import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:spreadsheet_decoder/spreadsheet_decoder.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/customer_normalizer.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/excel_export_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/services/photo_export_service.dart';
import 'package:wartungstool/utils/building_section_helper.dart';
import 'package:wartungstool/utils/date_format_helper.dart';
import 'package:wartungstool/utils/file_export_helper.dart';
import 'package:wartungstool/utils/inspection_year_utils.dart';
import 'package:wartungstool/utils/photo_name_helper.dart';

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

Door _makeDoor({
  required String doorNumber,
  required String floor,
  required String doorAlias,
  String roomNumber = '',
}) =>
    Door(
      id: null,
      pos: 1,
      doorAlias: doorAlias,
      doorNumber: doorNumber,
      floor: floor,
      roomNumber: roomNumber,
      roomDesignation: 'Büro',
      doorType: 'T30-1',
      wingCount: 1,
      material: 'Stahl',
      manufacturer: 'Hörmann',
      dinConfiguration: 'DIN L',
      closerType: 'TS 5000',
      closingSequenceSystem: 'Nein',
      lockDimensions: '65/72',
      closerOnHingeSide: true,
      closerOnOppositeSide: false,
      accessControl: 'Nein',
      escapeRouteSituation: false,
      escapeRouteSignage: false,
      blindCylinder: false,
      pzCylinder: true,
      fittingType: 'Drücker',
      panicFunction: 'Nein',
      escapeDirectionRespected: true,
      fullPanicStandWing: false,
      doorFunctionOK: true,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('deep_audit_phase_c_');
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

  group('Phase C2: Shared Utilities Regression Tests', () {
    test(
        'CustomerNormalizer sorts floors naturally (KG < UG < EG < 1.OG < 2.OG < 11.OG < DG) and door numbers naturally',
        () {
      final doors = <Door>[
        _makeDoor(doorNumber: 'T10', floor: '11.OG', doorAlias: 'D-11-10'),
        _makeDoor(doorNumber: 'T2', floor: '2.OG', doorAlias: 'D-2-2'),
        _makeDoor(doorNumber: 'T1', floor: 'KG', doorAlias: 'D-KG-1'),
        _makeDoor(doorNumber: 'T1', floor: 'DG', doorAlias: 'D-DG-1'),
        _makeDoor(doorNumber: 'T1', floor: 'EG', doorAlias: 'D-EG-1'),
        _makeDoor(doorNumber: 'T1', floor: '1.OG', doorAlias: 'D-1-1'),
        _makeDoor(doorNumber: 'T10', floor: '2.OG', doorAlias: 'D-2-10'),
        _makeDoor(doorNumber: 'T1', floor: '2.UG', doorAlias: 'D-2UG-1'),
      ];
      doors.sort(CustomerNormalizer.compareDoors);

      expect(
        doors.map((d) => '${d.floor}:${d.doorNumber}').toList(),
        equals([
          '2.UG:T1',
          'KG:T1',
          'EG:T1',
          '1.OG:T1',
          '2.OG:T2',
          '2.OG:T10',
          '11.OG:T10',
          'DG:T1',
        ]),
      );
    });

    test('BuildingSectionHelper ignores German street/building stop-words like Haus am Park',
        () {
      expect(
        BuildingSectionHelper.extractFromAddress('Haus am Park 12, 20000 Hamburg'),
        isEmpty,
      );
      expect(
        BuildingSectionHelper.extractFromAddress('Haus der Wirtschaft 5'),
        isEmpty,
      );
      expect(
        BuildingSectionHelper.extractFromAddress('Musterstr. 1, Haus B'),
        equals('Haus B'),
      );
      expect(
        BuildingSectionHelper.resolve(
            fileName: '26-14517-AB P-000893 Checkliste RWA Gebäude G.xlsx'),
        equals('Gebäude G'),
      );
    });

    test('FileExportHelper SAF content:// write does not throw and sanitizePathComponent trims trailing dots',
        () async {
      // Must return cleanly without throwing FileSystemException on mobile SAF URI
      await FileExportHelper.writeBytesToTargetPath(
        'content://com.android.externalstorage.documents/document/primary%3ATest.db',
        Uint8List.fromList([1, 2, 3]),
        isDesktopOverride: false,
      );

      expect(
        FileExportHelper.sanitizePathComponent('  Muster GmbH...  '),
        equals('Muster_GmbH'),
      );
    });

    test('DateFormatHelper, InspectionYearUtils, and PhotoNameHelper edge cases',
        () {
      expect(
        DateFormatHelper.tryParseFlexible('4.9.2025'),
        equals(DateTime(2025, 9, 4)),
      );
      expect(
        DateFormatHelper.tryParseFlexible('2026-11-20'),
        equals(DateTime(2026, 11, 20)),
      );
      expect(DateFormatHelper.formatDate('4.9.2025'), equals('04.09.2025'));

      expect(InspectionYearUtils.isInspectionLocked('1', '2026-01-01'), isTrue);
      expect(
          InspectionYearUtils.isInspectionLocked('true', '2026-01-01'), isTrue);
      expect(
          InspectionYearUtils.isInspectionLocked('0', '2026-01-01'), isFalse);

      // Empty extension MUST NOT leave a trailing dot
      final nameNoExt = PhotoNameHelper.formatPhotoName(
        doorAlias: '000100-EG-1',
        errorCode: '1.1',
        photoIndex: 1,
        extension: '',
      );
      expect(nameNoExt.endsWith('.'), isFalse);
      expect(nameNoExt, equals('000100-EG-1_Fehler_1.1_1'));
    });
  });

  group('Phase C1: Cross-Asset Client Audit, Door History & Photo Export', () {
    test(
        'exportClientAudit includes Door, Window, and RWA inspections plus Window defect history tab',
        () async {
      final db = await DatabaseService.getDb();

      // 1. Door inspection
      final doorInspId = await db.insert('inspections', {
        'clientName': 'MultiAsset Audit GmbH',
        'objectAddress': 'Auditstr. 1, 20000 Hamburg',
        'buildingSection': 'Haus A',
        'date': '2026-05-01',
        'jobNumber': '26-AUD-D1',
        'projectNumber': 'P-AUD01',
        'assetType': 'door',
      });
      final doorId = await DatabaseService.insertDoor(_makeDoor(
        doorNumber: 'T-01',
        floor: 'EG',
        doorAlias: 'AUD-EG-T01',
        roomNumber: '',
      ));
      final djId = await db.insert('inspection_doors', {
        'inspectionId': doorInspId,
        'doorId': doorId,
        'status': 'HasErrors',
      });
      await db.insert('error_catalog', {
        'code': '1.1',
        'description': 'Türschließer defekt',
        'category': 'Türschließer',
        'assetType': 'door',
        'status': 'Approved',
      });
      await db.insert('error_catalog', {
        'code': 'H-99',
        'description': 'Allgemeiner Hinweis',
        'category': 'Hinweis',
        'assetType': 'door',
        'status': 'Approved',
      });
      await db.insert('inspection_door_errors', {
        'inspectionDoorId': djId,
        'errorCode': '1.1',
        'quantity': 1,
        'severity': 'high',
        'resolutionStatus': 'open',
      });
      await db.insert('inspection_door_errors', {
        'inspectionDoorId': djId,
        'errorCode': 'H-99',
        'quantity': 1,
        'severity': 'medium', // Category-based Hinweis!
        'resolutionStatus': 'open',
      });

      // 2. Window inspection
      final winInspId = await db.insert('inspections', {
        'clientName': 'MultiAsset Audit GmbH',
        'objectAddress': 'Auditstr. 1, 20000 Hamburg',
        'date': '2026-05-02',
        'jobNumber': '26-AUD-W1',
        'projectNumber': 'P-AUD01',
        'assetType': 'window',
      });
      final winId = await DatabaseService.insertWindow(Window(
        windowNumber: '01-001',
        floor: '1.OG',
        roomNumber: '101',
        windowType: 'DKR',
        material: 'Alu',
        windowAlias: 'F-AUD01-01-001',
      ));
      final wjId = await DatabaseService.insertInspectionWindow({
        'inspectionId': winInspId,
        'windowId': winId,
        'status': 'HasErrors',
      });
      await DatabaseService.insertInspectionWindowError(InspectionWindowError(
        inspectionWindowId: wjId,
        errorCode: '9.1',
        quantity: 1,
        severity: 'high',
        notes: 'Fensterbeschlag defekt',
        resolutionStatus: 'Open',
      ));

      // 3. RWA inspection
      final rwaInspId = await db.insert('inspections', {
        'clientName': 'MultiAsset Audit GmbH',
        'objectAddress': 'Auditstr. 1, 20000 Hamburg',
        'date': '2026-05-03',
        'jobNumber': '26-AUD-R1',
        'projectNumber': 'P-AUD01',
        'assetType': 'rwa',
      });
      final rwaId = await DatabaseService.insertRwaSystem(RwaSystem(
        projectNumber: 'P-AUD01',
        systemAlias: 'AUD01-Auditstr1',
        systemType: 'CO2',
        objectAddress: 'Auditstr. 1, 20000 Hamburg',
      ));
      await DatabaseService.insertInspectionRwa(InspectionRwa(
        inspectionId: rwaInspId,
        rwaSystemId: rwaId,
        status: 'Completed',
        notes: '',
      ).toMap());

      // Export Client Audit workbook
      final auditPath = p.join(tempDir.path, 'client_audit.xlsx');
      final auditFile = await ExcelExportService.exportClientAudit(
        'MultiAsset Audit GmbH',
        auditPath,
      );
      expect(auditFile.existsSync(), isTrue);

      final decoder =
          SpreadsheetDecoder.decodeBytes(auditFile.readAsBytesSync());
      final sheetNames = decoder.tables.keys.toList();
      expect(sheetNames.length, greaterThanOrEqualTo(3));
      // Must contain Window defect history tab
      expect(
        sheetNames.any((s) => s.toLowerCase().contains('fenster')),
        isTrue,
        reason: 'Client Audit Excel must include a Fenster defect history tab',
      );

      // Export Door History report and verify category-based Hinweis is excluded & buildingSection shown
      final doorHistData =
          await DatabaseService.getDoorHistoryData(doorId: doorId);
      expect(doorHistData, isNotNull);
      final histPath = p.join(tempDir.path, 'door_history.xlsx');
      final histFile = await ExcelExportService.exportDoorHistoryReport(
        doorHistData!,
        histPath,
      );
      expect(histFile.existsSync(), isTrue);
      final histDecoder =
          SpreadsheetDecoder.decodeBytes(histFile.readAsBytesSync());
      final histSheet = histDecoder.tables.values.first;
      final allText = histSheet.rows
          .expand((r) => r)
          .map((c) => c?.toString() ?? '')
          .join('\n');
      expect(allText, contains('Haus A'));
      expect(allText, contains('1.1'));
      expect(allText, isNot(contains('H-99')),
          reason: 'Category-based Hinweis H-99 must be filtered out of Door History defects');
    });

    test(
        'PhotoExportService detects PNG vs JPEG extensions and handles rwa-anlage assetType + timestamp# prefix',
        () async {
      final db = await DatabaseService.getDb();
      final inspId = await db.insert('inspections', {
        'clientName': 'Photo Export Kunde',
        'objectAddress': 'Fotoweg 5',
        'date': '2026-08-10',
        'jobNumber': '26-PHO-01',
        'assetType': 'rwa-anlage', // variant spelling
      });
      final rwaId = await DatabaseService.insertRwaSystem(RwaSystem(
        projectNumber: 'P-PHO',
        systemAlias: 'PHO-Fotoweg5',
        systemType: 'CO2',
        objectAddress: 'Fotoweg 5',
      ));
      final jId = await DatabaseService.insertInspectionRwa(InspectionRwa(
        inspectionId: inspId,
        rwaSystemId: rwaId,
        status: 'Defects',
        notes: '',
      ).toMap());

      // Minimal valid PNG bytes + minimal JPEG header bytes
      final pngB64 = base64Encode([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG magic
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
      ]);
      final jpgB64 = base64Encode([
        0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, // JPEG magic
        0x49, 0x46, 0x00, 0x01,
      ]);
      await DatabaseService.insertInspectionRwaError(InspectionRwaError(
        inspectionRwaId: jId,
        settingName: 'Feuertaster',
        errorCode: 'RWA-FT-001',
        quantity: 1,
        severity: 'high',
        notes: 'Korrosion',
        attachments: '20260810_120000#$pngB64,20260810_120005#$jpgB64',
      ));

      final exportDir = Directory(p.join(tempDir.path, 'photo_out'));
      final res = await PhotoExportService.exportInspectionPhotos(
        inspectionId: inspId,
        destinationDir: exportDir.path,
        isManagerMode: true,
      );

      expect(res.totalPhotos, equals(2));
      expect(res.failedCount, equals(0));
      final files = Directory(res.outputDirectory)
          .listSync(recursive: true)
          .whereType<File>()
          .map((f) => p.basename(f.path).toLowerCase())
          .toList();
      expect(files.any((f) => f.endsWith('.png')), isTrue,
          reason: 'PNG magic bytes must export with .png extension');
      expect(files.any((f) => f.endsWith('.jpg')), isTrue,
          reason: 'JPEG magic bytes must export with .jpg extension');
    });
  });
}
