import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:spreadsheet_decoder/spreadsheet_decoder.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/excel_export_service.dart';
import 'package:wartungstool/services/rwa_excel_importer.dart';
import 'package:wartungstool/services/rwa_options_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    RwaOptionsService.setTestMode(true);
  });

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('rwa_export_test_');
    final db = await DatabaseService.getDb();
    await db.delete('inspection_rwa_errors');
    await db.delete('inspection_rwa_settings');
    await db.delete('inspection_rwa');
    await db.delete('rwa_systems');
    await db.delete('inspections');
  });

  tearDown(() async {
    await DatabaseService.closeDb();
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  test('RWA Excel Export produces styled Excel matching Deichstraße 27 reference template', () async {
    // 1. Import the customer reference file to populate DB
    final sampleFile = File(
      'test/test_data/RWA-Anlagen/26-15448-AB P-000623 Deichstraße 27 RWA Kunde.xlsx',
    );
    final importResult = await RwaExcelImporter.importFromFile(sampleFile);
    expect(importResult.inspectionsCreated, greaterThan(0));

    // 2. Fetch the newest inspectionId
    final db = await DatabaseService.getDb();
    final inspections = await db.query(
      'inspections',
      where: 'assetType = ?',
      whereArgs: ['rwa'],
      orderBy: 'date DESC',
    );
    expect(inspections.isNotEmpty, isTrue);
    final inspectionId = inspections.first['inspectionId'] as int;

    // 3. Export to Excel
    final exportPath = '${tempDir.path}/rwa_test_export.xlsx';
    final exportedFile =
        await ExcelExportService.exportSingleInspection(inspectionId, exportPath);

    expect(await exportedFile.exists(), isTrue);
    expect(await exportedFile.length(), greaterThan(2000));

    // 4. Verify logical contents with SpreadsheetDecoder
    final bytes = await exportedFile.readAsBytes();
    final decoder = SpreadsheetDecoder.decodeBytes(bytes);
    expect(decoder.tables.isNotEmpty, isTrue);

    final sheet = decoder.tables.values.first;
    expect(sheet.maxRows, equals(33));

    // Verify exact reference structure rows 1..33
    expect(sheet.rows[0][0]?.toString(), equals('Objekt:'));
    expect(sheet.rows[0][1]?.toString(), contains('Deichstraße 27'));
    expect(sheet.rows[1][0]?.toString(), equals('RWA-System:'));
    expect(sheet.rows[2][0]?.toString(), equals('Zentrale Typ'));
    expect(sheet.rows[3][0]?.toString(), equals('Feuertaster'));
    expect(sheet.rows[4][0]?.toString(), equals('Rauch/Wärmemelder'));
    expect(sheet.rows[5][0]?.toString(), equals('Antriebe'));
    expect(sheet.rows[6][0]?.toString(), equals('Lüftungstaster'));
    expect(sheet.rows[7][0]?.toString(), equals('Notstrombatterie'));
    expect(sheet.rows[8][0]?.toString(), equals('CO2- Flaschen'));
    expect(sheet.rows[9][0]?.toString(), equals('Thermoflasche'));
    expect(sheet.rows[10][0]?.toString(), equals('RWA-Klappen'));
    expect(sheet.rows[11][0]?.toString(), equals('Lüftungsklappen'));
    expect(sheet.rows[12][0]?.toString(), equals('Dämpfer'));

    // Row 16 (index 15): Einrichtung | Ergebnis | Anmerkungen
    expect(sheet.rows[15][0]?.toString(), equals('Einrichtung'));
    expect(sheet.rows[15][1]?.toString(), equals('Ergebnis'));
    expect(sheet.rows[15][2]?.toString(), equals('Anmerkungen'));

    // Row 32 (index 31): Prüfdatum: | Unterschrift Prüfer:
    expect(sheet.rows[31][0]?.toString(), equals('Prüfdatum:'));
    expect(sheet.rows[31][1]?.toString(), equals('Unterschrift Prüfer:'));

    // Row 33 (index 32): German date & inspector name
    expect(sheet.rows[32][0]?.toString(), matches(RegExp(r'^\d{2}\.\d{2}\.\d{4}$')));
    expect(sheet.rows[32][1]?.toString(), isNotEmpty);

    // 5. Verify exact OOXML formatting (merges, borders, fills, fonts, page setup, header)
    final archive = ZipDecoder().decodeBytes(bytes);
    final sheetXml = utf8.decode(
      archive.findFile('xl/worksheets/sheet1.xml')!.content as List<int>,
    );
    final stylesXml = utf8.decode(
      archive.findFile('xl/styles.xml')!.content as List<int>,
    );
    final workbookXml = utf8.decode(
      archive.findFile('xl/workbook.xml')!.content as List<int>,
    );

    // Column widths matching reference (22.22, 9.55, 51.22)
    expect(sheetXml, contains('width="22.22"'));
    expect(sheetXml, contains('width="9.55"'));
    expect(sheetXml, contains('width="51.22"'));

    // Merged ranges B1:C1 .. B15:C15, B32:C32, B33:C33 (17 total)
    for (int r = 1; r <= 15; r++) {
      expect(sheetXml, contains('ref="B$r:C$r"'));
    }
    expect(sheetXml, contains('ref="B32:C32"'));
    expect(sheetXml, contains('ref="B33:C33"'));

    // Row heights matching reference
    expect(sheetXml, contains('ht="30.00"'));
    expect(sheetXml, contains('ht="19.95"'));
    expect(sheetXml, contains('ht="24.00"'));
    expect(sheetXml, contains('ht="15.00"'));
    expect(sheetXml, contains('ht="35.55"'));

    // Styling: Arial font, #D9D9D9 grey fill, thin & medium borders
    expect(stylesXml, contains('Arial'));
    expect(stylesXml.toUpperCase(), contains('D9D9D9'));
    expect(stylesXml, contains('style="thin"'));
    expect(stylesXml, contains('style="medium"'));
    expect(stylesXml, contains('applyBorder="1"'));
    expect(stylesXml, contains('applyFill="1"'));

    // A4 Portrait print setup, print area, and header title
    expect(sheetXml, contains('paperSize="9"'));
    expect(sheetXml, contains('orientation="portrait"'));
    expect(sheetXml, contains('fitToWidth="1"'));
    expect(sheetXml, contains('fitToHeight="1"'));
    expect(sheetXml, contains('Checkliste für Wartung - RWA-Anlagen'));
    expect(workbookXml, contains('_xlnm.Print_Area'));
    expect(workbookXml, contains(r'$A$1:$C$33'));

    // Logo embedded when GottsbergLogo.png is present
    if (File('test/test_data/GottsbergLogo.png').existsSync()) {
      expect(archive.findFile('xl/media/image1.png'), isNotNull);
      expect(archive.findFile('xl/drawings/vmlDrawing1.vml'), isNotNull);
      expect(sheetXml, contains('<legacyDrawingHF r:id="rId1"/>'));
    }

    // 6. Verify exported file can be re-imported cleanly by RwaExcelImporter
    final reimport = await RwaExcelImporter.importFromFile(exportedFile);
    expect(reimport.sheetsProcessed, equals(1));
    expect(reimport.settingsEvaluated, equals(12));
  });
}
