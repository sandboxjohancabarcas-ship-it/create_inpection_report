import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:spreadsheet_decoder/spreadsheet_decoder.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/excel_export_service.dart';
import 'package:wartungstool/services/gate_excel_importer.dart';
import 'package:wartungstool/services/gate_options_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/services/photo_export_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    GateOptionsService.setTestMode(true);
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('gate_export_pkg_test_');
    GateOptionsService.resetToDefaults();

    final db = await DatabaseService.getDb();
    await db.delete('inspection_gate_errors');
    await db.delete('inspection_gate_settings');
    await db.delete('inspection_gate');
    await db.delete('gate_systems');
    await db.delete('inspections');

    final ldb = await LocalDatabaseService.getDb();
    await ldb.delete('inspection_gate_errors');
    await ldb.delete('inspection_gate_settings');
    await ldb.delete('inspection_gate');
    await ldb.delete('gate_systems');
    await ldb.delete('inspections');
  });

  tearDown(() async {
    await DatabaseService.closeDb();
    await LocalDatabaseService.closeDb();
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  test('Gate Excel Export styles all 3 templates (Schiebetor, Rolltor, Sektionaltor) and round-trips cleanly', () async {
    // Import one file of each template into the same Auftrag 25-12904-AB
    final schiebetorFile = File(
      'test/test_data/Tore/25-12904-AB P-000893 Hohe-Schaar-Str. 36, 21107 Hamburg , Gebäude F, Rollenprüfstand 2, F 0110 final.xlsx',
    );
    final rolltorFile = File(
      'test/test_data/Tore/25-12904-AB P-000893 Hohe-Schaar-Str. 36, 21107 Hamburg Checkliste Rolltor C 0322.xlsx',
    );
    final sektionaltorFile = File(
      'test/test_data/Tore/25-12904-AB P-000893 Hohe-Schaar-Str. 36, 21107 Hamburg Gebäude B, Sektionaltor 47.xlsx',
    );

    await GateExcelImporter.importFromFile(schiebetorFile);
    await GateExcelImporter.importFromFile(rolltorFile);
    await GateExcelImporter.importFromFile(sektionaltorFile,
        importMismatchedSheetsByDefault: false);

    final db = await DatabaseService.getDb();
    final inspections =
        await db.query('inspections', where: "assetType = 'gate'");
    expect(inspections.length, 1);
    final inspId = inspections.first['inspectionId'] as int;

    final exportPath = '${tempDir.path}/25-12904-AB_Tore_Export.xlsx';
    final exportedFile =
        await ExcelExportService.exportSingleInspection(inspId, exportPath);
    expect(await exportedFile.exists(), isTrue);

    final bytes = await exportedFile.readAsBytes();
    final decoder = SpreadsheetDecoder.decodeBytes(bytes);
    expect(decoder.tables.length, 3);

    // Check OOXML headers, A4 portrait page setup, shading, and print areas
    final archive = ZipDecoder().decodeBytes(bytes);
    final sheet1Xml = utf8.decode(
        archive.findFile('xl/worksheets/sheet1.xml')!.content as List<int>);
    final sheet2Xml = utf8.decode(
        archive.findFile('xl/worksheets/sheet2.xml')!.content as List<int>);
    final sheet3Xml = utf8.decode(
        archive.findFile('xl/worksheets/sheet3.xml')!.content as List<int>);
    final stylesXml =
        utf8.decode(archive.findFile('xl/styles.xml')!.content as List<int>);
    final workbookXml =
        utf8.decode(archive.findFile('xl/workbook.xml')!.content as List<int>);

    expect(sheet1Xml, contains('Checkliste für Wartung - Schiebetore'));
    expect(
        sheet2Xml, contains('Checkliste für Wartung - Roll- und Rollgittertore'));
    expect(sheet3Xml, contains('Checkliste für Wartung - Sektionaltore'));
    expect(sheet1Xml, contains('paperSize="9"'));
    expect(sheet1Xml, contains('orientation="portrait"'));
    expect(stylesXml, contains('D9D9D9'));
    expect(workbookXml, contains('_xlnm.Print_Area'));
    expect(workbookXml, contains(r'!$A$1:$D$'));

    // Verify Sektionaltor sheet uses "Daten:" in A2
    final sektSheet = decoder.tables.values.elementAt(2);
    expect(sektSheet.rows[0][0]?.toString(), 'Objekt:');
    expect(sektSheet.rows[1][0]?.toString(), 'Daten:');
    expect(sektSheet.rows[2][0]?.toString(), 'Einrichtung');
  });

  test('DB package export, offline inspector edit, Master merge, and photo export round-trip for Tore', () async {
    await DatabaseService.checkAndInitializeGateCatalog();

    // 1. Create Gate inspection in Master DB
    final inspId = await DatabaseService.insertInspection({
      'clientName': 'Muster GmbH',
      'objectAddress': 'Industriestr. 10, 21107 Hamburg',
      'date': '2025-10-01',
      'contactPerson': 'Hr. Test',
      'inspectorName': 'M. Friedrich',
      'jobNumber': '25-99001-AB',
      'projectNumber': 'P-009999',
      'orderType': 'Wartung',
      'assetType': 'gate',
      'isLocked': 0,
    });

    final gateId = await DatabaseService.insertGateSystem(GateSystem(
      gateAlias: 'TOR-P-009999-T1',
      provisionalAlias: 'TOR-P-009999-T1',
      projectNumber: 'P-009999',
      gateNumber: 'T1',
      gateCategory: 'Schiebetor',
      templateType: GateSystem.templateSchiebetor,
      objectAddress: 'Industriestr. 10, 21107 Hamburg',
      location: 'Halle 1',
      manufacturer: 'EMS',
      gateType: 'Automatiktor',
      gateFunctionOK: true,
    ));

    final junctionId = await DatabaseService.insertInspectionGate({
      'inspectionId': inspId,
      'gateSystemId': gateId,
      'status': 'Pending',
      'notes': '',
    });

    await DatabaseService.saveGateInspectionSettings(junctionId, [
      GateInspectionSetting(
        inspectionGateId: junctionId,
        categoryName: 'Funktionsprüfung',
        settingName: 'Schließgeschwindigkeit einstellen',
        result: GateInspectionSetting.resultNotRequired,
        rawResult: 'n.e',
        annotation: 'Nicht einstellbar',
        sortOrder: 0,
      ),
    ]);

    // 2. Export job package (.db) from Master -> Local
    final pkgOut = '${tempDir.path}/gate_job_out.db';
    await DatabaseService.exportJobPackage([inspId], destinationPath: pkgOut);
    expect(await File(pkgOut).exists(), isTrue);

    // Verify Local DB received gate & setting
    final localGates =
        await LocalDatabaseService.getGateSystemsByInspectionId(inspId);
    expect(localGates.length, 1);
    final localJunctions =
        await LocalDatabaseService.getInspectionGatesByInspectionId(inspId);
    final localJId = localJunctions.first['id'] as int;
    final localSettings =
        await LocalDatabaseService.getGateInspectionSettings(localJId);
    expect(localSettings.length, 1);
    expect(localSettings.first.result, GateInspectionSetting.resultNotRequired);

    // 3. Inspector adds a defect with a photo offline
    final fakeJpgBase64 = base64Encode([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]);
    await LocalDatabaseService.insertInspectionGateError(InspectionGateError(
      inspectionGateId: localJId,
      settingName: 'Kontaktleisten',
      errorCode: 'TOR-SI-002',
      quantity: 1,
      severity: 'critical',
      notes: 'Kontaktleiste gerissen',
      resolutionStatus: 'Open',
      attachments: fakeJpgBase64,
    ));

    // Export updated working DB from inspector
    final inspectorPkg = '${tempDir.path}/gate_inspector_result.db';
    await LocalDatabaseService.exportWorkingDb(inspectorPkg);

    // 4. Merge inspector result back into Master DB
    final mergeReport =
        await DatabaseService.importAndMergePackage(inspectorPkg);
    expect(mergeReport.effectiveAssetType, 'gate');
    expect(mergeReport.updatedGateCount, 1);
    expect(mergeReport.totalErrorsImported, 1);
    expect(mergeReport.totalAttachmentsImported, 1);

    // 5. Verify photo export from Master DB
    final photoDir = '${tempDir.path}/exported_photos';
    final photoRes = await PhotoExportService.exportInspectionPhotos(
      inspectionId: inspId,
      destinationDir: photoDir,
      isManagerMode: true,
    );
    expect(photoRes.totalPhotos, 1);
    expect(photoRes.exportedFileNames.first, contains('TOR-SI-002'));
  });
}
