import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:spreadsheet_decoder/spreadsheet_decoder.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';
import 'package:wartungstool/models/craftnote_models.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/craftnote_api_service.dart';
import 'package:wartungstool/services/craftnote_credentials_service.dart';
import 'package:wartungstool/services/craftnote_project_cache_service.dart';
import 'package:wartungstool/services/craftnote_sync_service.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/door_options_service.dart';
import 'package:wartungstool/services/excel_data_importer.dart';
import 'package:wartungstool/services/excel_export_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/services/pdf_export_service.dart';
import 'package:wartungstool/services/photo_export_service.dart';
import 'package:wartungstool/utils/building_section_helper.dart';
import 'package:wartungstool/utils/file_export_helper.dart';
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

class _FakeCraftnotePhotoApi extends CraftnoteApiService {
  final List<CraftnoteFile> remoteFiles;
  final List<String> uploadedNames = [];

  _FakeCraftnotePhotoApi({required this.remoteFiles});

  @override
  Future<List<CraftnoteFile>> getProjectFiles(String projectId) async =>
      remoteFiles;

  @override
  Future<CraftnoteFile> uploadFile({
    required String projectId,
    required File file,
    required String fileName,
    String? folderId,
  }) async {
    uploadedNames.add(fileName);
    return CraftnoteFile(
      id: 'up-${uploadedNames.length}',
      name: fileName,
      type: 'IMAGE',
      folderId: folderId,
      size: await file.length(),
    );
  }
}

Door _makeDoor({
  required String alias,
  required String number,
  int pos = 1,
  String notes = '',
  String floor = '1.OG',
  String accessControl = 'Nein',
  String escapeDoorControl = 'Nein',
}) {
  return Door(
    id: null,
    pos: pos,
    doorAlias: alias,
    doorNumber: number,
    floor: floor,
    roomNumber: '101',
    roomDesignation: 'Besprechungsraum',
    doorType: 'T30-1',
    approvalNumber: '?',
    manufacturer: 'Hörmann-St.',
    manufacturerNumber: '?',
    dopNumber: '?',
    manufactureYear: '?',
    wingCount: 1,
    material: 'Stahlblech',
    dinConfiguration: 'DIN L',
    closerType: 'Do TS 93',
    closingSequenceSystem: 'Nein',
    lockDimensions: '?',
    closerOnHingeSide: true,
    closerOnOppositeSide: false,
    lintelHeightInsideOver1m: false,
    lintelHeightOutsideOver1m: false,
    escapeDoorControl: escapeDoorControl,
    accessControl: accessControl,
    escapeRouteSituation: false,
    escapeRouteSignage: false,
    blindCylinder: false,
    pzCylinder: true,
    fittingType: 'D-D',
    panicFunction: 'Nein',
    escapeDirectionRespected: true,
    fullPanicStandWing: false,
    doorFunctionOK: true,
    notes: notes,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('door_audit_p4_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir);
    CraftnoteCredentialsService.setMockMode(false);
    CraftnoteCredentialsService.setTestMode(false);
    await CraftnoteProjectCacheService.closeDb();
    CraftnoteProjectCacheService.testDbPath =
        p.join(tempDir.path, 'cn_cache_test.db');
    DoorOptionsService.reset();
    await DoorOptionsService.ensureLoaded();
    await DatabaseService.clearDatabase();
    await LocalDatabaseService.closeDb();
    await LocalDatabaseService.clearSyncedData();
  });

  tearDown(() async {
    CraftnoteCredentialsService.setMockMode(false);
    CraftnoteCredentialsService.setTestMode(false);
    await CraftnoteProjectCacheService.closeDb();
    CraftnoteProjectCacheService.testDbPath = null;
    DoorOptionsService.reset();
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    try {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Phase 4: Door Excel, PDF & Photo Import/Export Accuracy', () {
    test(
      '[P4-1.1] Hausverwaltung Door workbook is not misclassified as RWA, parses metadata/lintel heights/umlaut sections, and populates doorChanges',
      () async {
        // Verify BuildingSectionHelper umlaut & BT preservation
        expect(
          BuildingSectionHelper.extractFromFileName(
              '26-10001-AB_Halle_Süd_Türliste.xlsx'),
          equals('Halle Süd'),
        );
        expect(
          BuildingSectionHelper.extractFromAddress('Musterstr. 5, Trakt Süd'),
          equals('Trakt Süd'),
        );
        expect(
          BuildingSectionHelper.extractFromAddress('Werkstraße 9, BT 2'),
          equals('BT 2'),
        );

        // Build a 34-column Door Excel workbook whose filename contains "Verwaltung"
        // (contains substring "rwa"!) and whose metadata has "Objektmanagement GmbH",
        // "Projekt: P-009901", single-digit date "5.3.2026", and lintel heights "0.8m" / "1,4m".
        final excel = Excel.createExcel();
        final sheet = excel['Türlisten 05.03.2026'];
        if (excel.sheets.containsKey('Sheet1')) excel.delete('Sheet1');

        sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0)).value =
            TextCellValue(
          'Kunde: Objektmanagement GmbH | Objekt: Rathausstraße 10, Halle Süd | Datum: 5.3.2026 | Auftragsnr.: 26-99001-AB | Projekt: P-009901',
        );
        sheet
            .cell(CellIndex.indexByColumnRow(columnIndex: 34, rowIndex: 1))
            .value = TextCellValue('Anmerkung');

        final headers = [
          'Pos.',
          'Barcode',
          'Tür Nr.',
          'Etage',
          'Raum Nr.',
          'Raumbezeichnung',
          'Türtyp',
          'Zulassungsnummer',
          'Hersteller',
          'Herstellernummer',
          'DoP-Number',
          'Baujahr',
          'Flügelanzahl',
          'Türmaterial',
          'DIN-Konfiguration',
          'Schließart',
          'Schließfolgeregelung',
          'Schloßmaße',
          'FSA/Antrieb',
          'Türschließer auf Bandseite',
          'Türschließer auf Bandgegenseite',
          'Sturzhöhe auf Bandseite innen über 1m',
          'Sturzhöhe auf Bandgegenseite außen über 1m',
          'Zutrittskontrolle',
          'Fluchttürsteuerung',
          'Fluchtwegsituation',
          'Fluchtwegbeschilderung',
          'Blindzylinder',
          'PZ-Zylinder',
          'Beschlagart',
          'Panikfunktion',
          'Fluchtrichtung eingehalten',
          'Vollpanik (Standflügel)',
          'Tür einschl. Komponenten in ordentlicher Funktion',
          '',
        ];
        for (int c = 0; c < headers.length; c++) {
          sheet
              .cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 2))
              .value = TextCellValue(headers[c]);
        }

        final rowVals = [
          '1',
          'BC-VERW-01',
          'T-10',
          'EG',
          '001',
          'Besprechungsraum',
          'T30-1',
          '?',
          'Hörmann-St.',
          '?',
          '?',
          '?',
          '1',
          'Stahlblech',
          'DIN L',
          'Do TS 93',
          'Nein',
          '?',
          '',
          'X',
          '',
          '0.8m',
          '2m',
          'Nein',
          'Nein',
          '',
          '',
          '',
          'X',
          'D-D',
          'Nein',
          'X',
          '',
          'J',
          'Empfangstür geprüft',
        ];
        for (int c = 0; c < rowVals.length; c++) {
          sheet
              .cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 3))
              .value = TextCellValue(rowVals[c]);
        }

        final xlsxPath = p.join(
          tempDir.path,
          '26-99001-AB_Hausverwaltung_Halle_Süd_Türliste.xlsx',
        );
        await File(xlsxPath).writeAsBytes(excel.save()!);

        final result = await ExcelDataImporter.importFromFile(File(xlsxPath));
        expect(result.assetType, equals('door'),
            reason:
                '"Hausverwaltung" contains substring "rwa" and must NOT be misclassified as RWA');
        expect(result.doorConflicts, isEmpty,
            reason:
                'Unexpected conflicts: ${result.doorConflicts.map((c) => '${c.fieldName}=${c.incomingValue}').toList()}');
        expect(result.doorsImported, equals(1));
        expect(result.clientName, contains('Objektmanagement'),
            reason: 'Client name containing "Objekt" must not be truncated');
        expect(result.inspectionDate, equals('2026-03-05'),
            reason: 'Single-digit date 5.3.2026 must parse to 2026-03-05');
        expect(result.buildingSection, equals('Halle Süd'));
        expect(result.doorChanges, hasLength(1));
        expect(result.doorChanges.single.isProcessed, isTrue);

        final doors = await DatabaseService.getAllDoors();
        expect(doors, hasLength(1));
        expect(doors.single.lintelHeightInsideOver1m, isFalse,
            reason: '"0.8m" is under 1m and must NOT set over-1m flag');
        expect(doors.single.lintelHeightInsideValue, isNull);
        expect(doors.single.lintelHeightOutsideOver1m, isTrue,
            reason: '"2m" is over 1m and must set over-1m flag');
        expect(doors.single.lintelHeightOutsideValue, equals('2m'));

        final insps = await DatabaseService.getAllInspections();
        expect(insps, hasLength(1));
        expect(insps.single['projectNumber'], equals('P-009901'),
            reason: 'Projekt: P-009901 from sheet header must be preserved');
      },
    );

    test(
      '[P4-1.2] Re-importing Door Excel workbook preserves existing defect photos, technician notes, and resolved status',
      () async {
        final catId = await DatabaseService.insertErrorCatalog(ErrorCatalog(
          code: '1.1.1',
          category: 'Türblatt',
          description: 'Dichtung beschädigt',
          severity: 'medium',
          status: 'Approved',
          assetType: 'door',
        ));
        final inspId = await DatabaseService.insertInspection({
          'clientName': 'Reimport GmbH',
          'objectAddress': 'Testweg 7',
          'date': '2026-05-10',
          'jobNumber': '26-99002-AB',
          'projectNumber': 'P-009902',
          'assetType': 'door',
        });
        final doorId = await DatabaseService.insertDoor(
          _makeDoor(
            alias: Door.generateAlias(
              projectNumber: 'P-009902',
              pos: 1,
              floor: '1.OG',
              doorNumber: 'T-01',
            ),
            number: 'T-01',
          ),
        );
        final junctionId = await DatabaseService.insertInspectionDoor({
          'inspectionId': inspId,
          'doorId': doorId,
          'status': 'Failed',
          'notes': 'Wartungshinweis',
        });
        await DatabaseService.insertInspectionDoorError(InspectionDoorError(
          inspectionDoorId: junctionId,
          errorId: catId,
          errorCode: '1.1.1',
          quantity: 1,
          severity: 'medium',
          notes: 'Original Techniker-Notiz',
          resolutionStatus: 'Open',
          attachments: '20260510_120000#${base64Encode([1, 2, 3, 4])}',
        ));

        // Export to Excel while Open so defect column 1.1.1 is present
        final xlsxPath = p.join(
          tempDir.path,
          '26-99002-AB P-009902 Reimport.xlsx',
        );
        await ExcelExportService.exportSingleInspection(inspId, xlsxPath);

        // Now resolve the defect and keep photo + technician note in DB
        final existingErrs =
            await DatabaseService.getErrorsForInspectionDoor(junctionId);
        expect(existingErrs, hasLength(1));
        await DatabaseService.insertInspectionDoorError(
          existingErrs.single.copyWith(resolutionStatus: 'Resolved'),
        );

        // Re-import the Excel workbook over the same inspection
        final reimportResult =
            await ExcelDataImporter.importFromFile(File(xlsxPath));
        expect(reimportResult.doorConflicts, isEmpty,
            reason:
                'Re-import should not raise conflicts: ${reimportResult.doorConflicts.map((c) => '${c.type}:${c.fieldName}=${c.incomingValue}(${c.message})').toList()}');
        expect(reimportResult.doorsImported, equals(1));
        expect(reimportResult.errorsLinked, equals(1));

        final afterErrs =
            await DatabaseService.getErrorsForInspectionDoor(junctionId);
        expect(afterErrs, hasLength(1));
        expect(afterErrs.single.attachments, isNotEmpty,
            reason: 'Excel re-import must NOT wipe existing defect photos');
        expect(afterErrs.single.notes, equals('Original Techniker-Notiz'),
            reason: 'Excel re-import must NOT overwrite technician notes');
        expect(afterErrs.single.resolutionStatus, equals('Resolved'),
            reason: 'Excel re-import must NOT reset Resolved status to Open');
      },
    );

    test(
      '[P4-2.1] Door Excel & PDF exports preserve junctionNotes, exclude resolved & Hinweis from billable totals, and fix header typos',
      () async {
        final openCatId = await DatabaseService.insertErrorCatalog(ErrorCatalog(
          code: '2.1.1',
          category: 'Schließer',
          description: 'Schließer undicht',
          severity: 'high',
          status: 'Approved',
          assetType: 'door',
        ));
        final resolvedCatId =
            await DatabaseService.insertErrorCatalog(ErrorCatalog(
          code: '2.2.2',
          category: 'Band',
          description: 'Schraube locker',
          severity: 'low',
          status: 'Approved',
          assetType: 'door',
        ));
        final hinweisCatId =
            await DatabaseService.insertErrorCatalog(ErrorCatalog(
          code: '0.1',
          category: 'Hinweis',
          description: 'Hinweis: Schlüssel fehlt',
          severity: 'Hinweis',
          status: 'Approved',
          assetType: 'door',
        ));

        final inspId = await DatabaseService.insertInspection({
          'clientName': 'Export Test AG',
          'objectAddress': 'Exportallee 1',
          'date': '2026-06-15',
          'jobNumber': '26-99003-AB',
          'projectNumber': 'P-009903',
          'assetType': 'door',
        });
        final doorId = await DatabaseService.insertDoor(
          _makeDoor(alias: 'BC-EXP-1', number: 'T-55', notes: ''),
        );
        final jId = await DatabaseService.insertInspectionDoor({
          'inspectionId': inspId,
          'doorId': doorId,
          'status': 'Failed',
          'notes': 'Wichtige Vor-Ort-Anmerkung',
        });

        await DatabaseService.insertInspectionDoorError(InspectionDoorError(
          inspectionDoorId: jId,
          errorId: openCatId,
          errorCode: '2.1.1',
          quantity: 2,
          severity: 'high',
          notes: '',
          resolutionStatus: 'Open',
        ));
        await DatabaseService.insertInspectionDoorError(InspectionDoorError(
          inspectionDoorId: jId,
          errorId: resolvedCatId,
          errorCode: '2.2.2',
          quantity: 1,
          severity: 'low',
          notes: '',
          resolutionStatus: 'Behoben',
        ));
        await DatabaseService.insertInspectionDoorError(InspectionDoorError(
          inspectionDoorId: jId,
          errorId: hinweisCatId,
          errorCode: '0.1',
          quantity: 1,
          severity: 'Hinweis',
          notes: '',
          resolutionStatus: 'Open',
        ));

        // 1. Verify Excel export
        final xlsxPath = p.join(tempDir.path, 'door_export.xlsx');
        await ExcelExportService.exportSingleInspection(inspId, xlsxPath);
        final decoder =
            SpreadsheetDecoder.decodeBytes(File(xlsxPath).readAsBytesSync());
        final sheet = decoder.tables.values.first;
        final headerRow =
            sheet.rows[2].map((e) => e?.toString() ?? '').toList();
        final dataRow = sheet.rows[3].map((e) => e?.toString() ?? '').toList();

        // Typos fixed
        expect(headerRow.join(' | '), contains('Fluchttürsteuerung'));
        expect(headerRow.join(' | '), contains('Fluchtwegbeschilderung'));
        expect(headerRow.join(' | '), contains('in ordentlicher Funktion'));

        // Only 2.1.1 (open defect) is in defect columns; 2.2.2 (Behoben) & 0.1 (Hinweis) excluded
        expect(headerRow.any((h) => h.startsWith('2.1.1')), isTrue);
        expect(headerRow.any((h) => h.startsWith('2.2.2')), isFalse,
            reason: 'Resolved defect must not be billed in defect columns');
        expect(headerRow.any((h) => h.startsWith('0.1')), isFalse,
            reason: 'Hinweis must not be billed in defect columns');

        // junctionNotes preserved even though doors.notes == '' + Hinweis surfaced in Anmerkung
        final notesCell = dataRow.last;
        expect(notesCell, contains('Wichtige Vor-Ort-Anmerkung'));
        expect(notesCell, contains('Hinweis'));

        // 2. Verify PDF export
        final pdfPath = p.join(tempDir.path, 'door_export.pdf');
        await PdfExportService.exportSingleInspectionPdf(inspId, pdfPath);
        final doc = PdfDocument(inputBytes: File(pdfPath).readAsBytesSync());
        final pdfText = PdfTextExtractor(doc).extractText();
        doc.dispose();
        final normalizedPdfText = pdfText.replaceAll(RegExp(r'\s+'), ' ');

        expect(normalizedPdfText, contains('Wichtige Vor-Ort-Anmerkung'));
        expect(normalizedPdfText, contains('2.1.1'));
        expect(normalizedPdfText, isNot(contains('2.2.2')),
            reason: 'Resolved defect must not appear as open billable defect');
      },
    );

    test(
      '[P4-2.2] Client Audit supports Local DB and multi-inspection PDF; Door History PDF avoids raw 0/1; FileExportHelper propagates desktop write failure',
      () async {
        // Seed 2 inspections for same client in Local DB
        final insp1 = await LocalDatabaseService.insertInspection({
          'clientName': 'Audit Kunde GmbH',
          'objectAddress': 'Objekt A',
          'date': '2026-01-10',
          'jobNumber': '26-11111-AB',
          'projectNumber': 'P-111',
          'assetType': 'door',
        });
        final insp2 = await LocalDatabaseService.insertInspection({
          'clientName': 'Audit Kunde GmbH',
          'objectAddress': 'Objekt B',
          'date': '2026-02-20',
          'jobNumber': '26-22222-AB',
          'projectNumber': 'P-222',
          'assetType': 'door',
        });
        final d1 = await LocalDatabaseService.insertDoor(
          _makeDoor(alias: 'LOC-1', number: 'T-1', accessControl: 'Nein'),
        );
        await LocalDatabaseService.insertInspectionDoor({
          'inspectionId': insp1,
          'doorId': d1,
          'status': 'Passed',
          'notes': 'Notiz Inspektion 1',
        });
        await LocalDatabaseService.insertInspectionDoor({
          'inspectionId': insp2,
          'doorId': d1,
          'status': 'Passed',
          'notes': 'Notiz Inspektion 2',
        });

        // Client Audit Excel in Inspector (Local DB) mode
        final auditXlsx = p.join(tempDir.path, 'local_audit.xlsx');
        await ExcelExportService.exportClientAudit(
          'Audit Kunde GmbH',
          auditXlsx,
          isManagerMode: false,
        );
        final auditDec =
            SpreadsheetDecoder.decodeBytes(File(auditXlsx).readAsBytesSync());
        final ovRows = auditDec.tables['Übersicht & Kundenstamm']!.rows;
        final ovFlat = ovRows.expand((r) => r).map((e) => '$e').join(' ');
        expect(ovFlat, contains('26-11111-AB'));
        expect(ovFlat, contains('26-22222-AB'));

        // Client Audit PDF includes ALL inspections (not only inspList.first)
        final auditPdf = p.join(tempDir.path, 'local_audit.pdf');
        await PdfExportService.exportClientAuditPdf(
          'Audit Kunde GmbH',
          auditPdf,
          isManagerMode: false,
        );
        final aDoc = PdfDocument(inputBytes: File(auditPdf).readAsBytesSync());
        final aText = PdfTextExtractor(aDoc).extractText();
        aDoc.dispose();
        expect(aText, contains('26-11111-AB'));
        expect(aText, contains('26-22222-AB'));

        // Door History PDF formats accessControl/escapeDoorControl cleanly (not raw 0/1)
        final historyPdf = p.join(tempDir.path, 'door_history.pdf');
        await PdfExportService.exportDoorHistoryPdf({
          'door': {
            ..._makeDoor(alias: 'HIST-1', number: 'T-9').toMap(),
            'accessControl': 0,
            'escapeDoorControl': 1,
          },
          'historyItems': [
            {
              'inspection': {
                'date': '2026-02-20',
                'clientName': 'Audit Kunde GmbH',
                'jobNumber': '26-22222-AB',
                'junctionStatus': 'Passed',
                'notes': '',
                'junctionNotes': 'Historien-Notiz',
              },
              'errors': [],
            }
          ],
        }, historyPdf);
        final hDoc = PdfDocument(inputBytes: File(historyPdf).readAsBytesSync());
        final hText = PdfTextExtractor(hDoc).extractText();
        hDoc.dispose();
        expect(hText, contains('Zutrittskontrolle: Nein'));
        expect(hText, contains('Fluchttürsteuerung: Ja'));
        expect(hText, contains('Historien-Notiz'));

        // FileExportHelper propagates desktop write failure instead of swallowing it
        final badPath = p.join(tempDir.path, 'missing_dir_xyz', 'out.xlsx');
        await expectLater(
          () => FileExportHelper.writeBytesToTargetPath(
            badPath,
            Uint8List.fromList([1, 2, 3]),
            isDesktopOverride: true,
          ),
          throwsA(isA<FileSystemException>()),
        );
      },
    );

    test(
      '[P4-3.1] PhotoExportService deduplicates case-insensitively & against existing files, strips error timestamp# prefix, sanitizes ISO timestamps, and reports failedCount',
      () async {
        // PhotoNameHelper sanitizes colon in ISO timestamp
        final safeGeneral = PhotoNameHelper.formatGeneralDoorPhotoName(
          doorAlias: 'A-1',
          jobNumber: '26-001',
          timestampStr: '2026-12-10T08:30:00',
        );
        expect(safeGeneral.contains(':'), isFalse);

        final inspId = await DatabaseService.insertInspection({
          'clientName': 'Foto GmbH',
          'objectAddress': 'Fotoweg 1',
          'date': '2026-07-01',
          'jobNumber': '26-99004-AB',
          'assetType': 'door',
        });
        final d1 = await DatabaseService.insertDoor(
          _makeDoor(alias: 'Door-A', number: '1'),
        );
        final d2 = await DatabaseService.insertDoor(
          _makeDoor(alias: 'door-a', number: '2'),
        );

        final b64Valid1 = base64Encode([10, 20, 30, 40]);
        final b64Valid2 = base64Encode([50, 60, 70, 80]);

        final j1 = await DatabaseService.insertInspectionDoor({
          'inspectionId': inspId,
          'doorId': d1,
          'status': 'Inspected',
          'attachments': '2026-07-01T10:15:00#$b64Valid1',
        });
        final j2 = await DatabaseService.insertInspectionDoor({
          'inspectionId': inspId,
          'doorId': d2,
          'status': 'Inspected',
          'attachments': '2026-07-01T10:15:00#$b64Valid2',
        });

        // Error photo with timestamp# prefix + one corrupt base64 entry
        await DatabaseService.insertInspectionDoorError(InspectionDoorError(
          inspectionDoorId: j1,
          errorId: 1,
          errorCode: '1.1',
          quantity: 1,
          severity: 'medium',
          notes: '',
          attachments: '20260701_101500#$b64Valid1,NOT_VALID_BASE64!!!',
        ));
        await DatabaseService.insertInspectionDoorError(InspectionDoorError(
          inspectionDoorId: j2,
          errorId: 1,
          errorCode: '1.1',
          quantity: 1,
          severity: 'medium',
          notes: '',
          attachments: b64Valid2,
        ));

        final photoDir = Directory(p.join(tempDir.path, 'photos'))..createSync();
        // Pre-seed an existing file to verify existsSync() dedup
        final preExisting =
            File(p.join(photoDir.path, 'Door-A_Fehler_1.1_1.jpg'))
              ..writeAsBytesSync([99, 99]);

        final res = await PhotoExportService.exportInspectionPhotos(
          inspectionId: inspId,
          destinationDir: photoDir.path,
          isManagerMode: true,
        );

        // 2 general (case-insensitive collision resolved) + 2 valid error photos = 4 exported, 1 corrupt failed
        expect(res.totalPhotos, equals(4));
        expect(res.failedCount, equals(1));
        expect(preExisting.readAsBytesSync(), equals([99, 99]),
            reason: 'Pre-existing file on disk must not be overwritten');
        // Case-insensitive names must all be distinct
        final lowerNames =
            res.exportedFileNames.map((n) => n.toLowerCase()).toSet();
        expect(lowerNames.length, equals(4));
      },
    );

    test(
      '[P4-3.2] CraftnoteProjectCacheService isolates Mock Mode and ranks active exact orderNumber first; syncInspectionPhotos uploads retaken photos with changed byte size',
      () async {
        // 1. Mock Mode must not pollute production SQLite cache
        CraftnoteCredentialsService.setMockMode(true);
        await CraftnoteProjectCacheService.upsertProjects([
          const CraftnoteProject(
            id: 'mock-id-1',
            name: 'Mock Projekt',
            orderNumber: '99-00001-MOCK',
          ),
        ]);
        CraftnoteCredentialsService.setMockMode(false);
        final statsAfterMock =
            await CraftnoteProjectCacheService.getCacheStats();
        expect(statsAfterMock['total'], equals(0));

        // 2. Seed an archived project with matching orderNumber, a substring name match, and an active exact orderNumber match
        await CraftnoteProjectCacheService.upsertProjects([
          const CraftnoteProject(
            id: 'arch-1',
            name: 'Altprojekt',
            orderNumber: '26-50000-AB',
            archived: true,
          ),
          const CraftnoteProject(
            id: 'sub-1',
            name: 'Hinweis zu 26-50000-AB Baustelle',
            orderNumber: '26-99999-ZZ',
            archived: false,
          ),
          const CraftnoteProject(
            id: 'act-1',
            name: 'Aktives Hauptprojekt',
            orderNumber: '26-50000-AB',
            archived: false,
          ),
        ]);

        final found =
            await CraftnoteProjectCacheService.findProject('26-50000-AB');
        expect(found.isArchived, isFalse);
        expect(found.activeProject?.id, equals('act-1'));

        // 3. CraftnoteSyncService.syncInspectionPhotos uploads retaken photo when byte size changed
        final inspId = await DatabaseService.insertInspection({
          'clientName': 'Sync Foto GmbH',
          'objectAddress': 'Syncweg 2',
          'date': '2026-08-01',
          'jobNumber': '26-99005-AB',
          'assetType': 'door',
        });
        final dId = await DatabaseService.insertDoor(
          _makeDoor(alias: 'SYNC-D1', number: '1'),
        );
        final jId = await DatabaseService.insertInspectionDoor({
          'inspectionId': inspId,
          'doorId': dId,
          'status': 'Inspected',
        });

        final unchangedBytes = [1, 2, 3, 4, 5]; // 5 bytes
        final retakenBytes = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]; // 10 bytes
        await DatabaseService.insertInspectionDoorError(InspectionDoorError(
          inspectionDoorId: jId,
          errorId: 1,
          errorCode: '1.1',
          quantity: 1,
          severity: 'medium',
          notes: '',
          attachments:
              '${base64Encode(unchangedBytes)},${base64Encode(retakenBytes)}',
        ));

        final fakeApi = _FakeCraftnotePhotoApi(remoteFiles: [
          const CraftnoteFile(
            id: 'rem-1',
            name: 'SYNC-D1_Fehler_1.1_1.jpg',
            type: 'IMAGE',
            folderId: 'folder-foto',
            size: 5, // Same size -> should skip
          ),
          const CraftnoteFile(
            id: 'rem-2',
            name: 'SYNC-D1_Fehler_1.1_2.jpg',
            type: 'IMAGE',
            folderId: 'folder-foto',
            size: 3, // Different size (local is 10) -> retaken -> must upload!
          ),
        ]);
        final syncService = CraftnoteSyncService(apiService: fakeApi);
        final photoRes = await syncService.syncInspectionPhotos(
          inspectionId: inspId,
          craftnoteProjectId: 'proj-1',
          fotomaterialFolderId: 'folder-foto',
          isManagerMode: true,
        );

        expect(photoRes.skippedFiles, equals(['SYNC-D1_Fehler_1.1_1.jpg']));
        expect(photoRes.uploadedFiles, equals(['SYNC-D1_Fehler_1.1_2.jpg']));
        expect(fakeApi.uploadedNames, equals(['SYNC-D1_Fehler_1.1_2.jpg']));
      },
    );
  });
}
