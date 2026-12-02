import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/batch_migration_service.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/excel_data_importer.dart';
import 'package:wartungstool/services/gate_excel_importer.dart';
import 'package:wartungstool/services/gate_options_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    GateOptionsService.setTestMode(true);
  });

  setUp(() async {
    GateOptionsService.resetToDefaults();
    final db = await DatabaseService.getDb();
    await db.delete('inspection_gate_errors');
    await db.delete('inspection_gate_settings');
    await db.delete('inspection_gate');
    await db.delete('gate_systems');
    await db.delete('inspections');
  });

  tearDown(() async {
    await DatabaseService.closeDb();
  });

  group('GateExcelImporter unit logic', () {
    test('normalizes all 4 canonical result statuses including n.e.', () {
      expect(GateExcelImporter.normalizeResult('i.O.'), GateInspectionSetting.resultOk);
      expect(GateExcelImporter.normalizeResult('I.O'), GateInspectionSetting.resultOk);
      expect(GateExcelImporter.normalizeResult('i.o.'), GateInspectionSetting.resultOk);
      expect(GateExcelImporter.normalizeResult('i.o'), GateInspectionSetting.resultOk);
      expect(GateExcelImporter.normalizeResult('√'), GateInspectionSetting.resultOk);
      expect(GateExcelImporter.normalizeResult('X'), GateInspectionSetting.resultDefect);
      expect(GateExcelImporter.normalizeResult('x'), GateInspectionSetting.resultDefect);
      expect(GateExcelImporter.normalizeResult('n.v'), GateInspectionSetting.resultNotPresent);
      expect(GateExcelImporter.normalizeResult('n.v.'), GateInspectionSetting.resultNotPresent);
      expect(GateExcelImporter.normalizeResult('n.e'), GateInspectionSetting.resultNotRequired);
      expect(GateExcelImporter.normalizeResult('n.e.'), GateInspectionSetting.resultNotRequired);
    });

    test('parses Excel date serials and German date strings accurately', () {
      expect(GateExcelImporter.parseExcelDate(45912, 2025), '2025-09-12');
      expect(GateExcelImporter.parseExcelDate('45895', 2025), '2025-08-26');
      expect(GateExcelImporter.parseExcelDate(45896, 2025), '2025-08-27');
      expect(GateExcelImporter.parseExcelDate(45911, 2025), '2025-09-11');
      expect(GateExcelImporter.parseExcelDate(43860, 2020), '2020-01-30');
      expect(GateExcelImporter.parseExcelDate('12.09.2025', 2025), '2025-09-12');
    });

    test('classifies ordinary remarks vs genuine defects per user decisions', () {
      // Borderline user decision: Totmannsteuerung = x / Automatik -> ordinary remark
      expect(
        GateExcelImporter.isOrdinaryAutomatikTotmannRemark(
            'Totmannsteuerung', 'Automatik'),
        isTrue,
      );
      expect(
        GateExcelImporter.isDefectAnnotation('Automatik',
            settingName: 'Totmannsteuerung'),
        isFalse,
      );

      // Genuine ordinary remarks
      expect(GateExcelImporter.isDefectAnnotation('Zahnriemen'), isFalse);
      expect(GateExcelImporter.isDefectAnnotation('3D Lichtvorhang'), isFalse);
      expect(
        GateExcelImporter.isDefectAnnotation(
            'Li . 14,9   Mi.  15.0   Re.   15.1  Zeit 0,75'),
        isFalse,
      );

      // Genuine defect remarks
      expect(
        GateExcelImporter.isDefectAnnotation(
            'Steuerung wurde verändert-kein Totmann',
            settingName: 'Totmannsteuerung'),
        isTrue,
      );
      expect(
        GateExcelImporter.matchCatalogCode(
            'Totmannsteuerung', 'Steuerung wurde verändert-kein Totmann'),
        'TOR-ST-004',
      );
      expect(
        GateExcelImporter.matchCatalogCode('Zustand der Elektrik',
            'Steuerung als Provisorium auf Blech an Kette neben dem Tor'),
        'TOR-EL-003',
      );
      expect(
        GateExcelImporter.matchCatalogCode(
            'Führungsschienen', 'teilweise verbeult'),
        'TOR-SF-003',
      );
    });
  });

  group('Real Tore test_data workbooks import', () {
    test('imports File 1 (Schiebetor F0110) with n.e. status, EMS manufacturer, and 2 defects', () async {
      final file = File(
        'test/test_data/Tore/25-12904-AB P-000893 Hohe-Schaar-Str. 36, 21107 Hamburg , Gebäude F, Rollenprüfstand 2, F 0110 final.xlsx',
      );
      final res = await ExcelDataImporter.importFromFile(file);
      expect(res.assetType, 'gate');
      expect(res.jobNumber, '25-12904-AB');
      expect(res.gatesImported, 1);
      expect(res.inspectionDate, '2025-09-12');
      expect(res.errorsLinked, 2); // Steuerung Nicht auffindbar + Keine Steuerung vorgefunden

      final db = await DatabaseService.getDb();
      final gates = await db.query('gate_systems');
      expect(gates.length, 1);
      expect(gates.first['templateType'], GateSystem.templateSchiebetor);
      expect(gates.first['manufacturer'], 'EMS');
      expect(gates.first['gateNumber'], 'F0110');
      expect(gates.first['driveType'], contains('Zahnriemen'));

      final junctions = await db.query('inspection_gate');
      final settings = await DatabaseService.getGateInspectionSettings(
          junctions.first['id'] as int);
      final neSetting = settings.firstWhere(
        (s) => s.settingName.contains('>0,08'),
      );
      expect(neSetting.result, GateInspectionSetting.resultNotRequired);
      expect(neSetting.rawResult, 'n.e');
    });

    test('imports File 3 (Rolltor C0322) with continuation row and Automatik Totmannsteuerung NOT flagged as defect', () async {
      final file = File(
        'test/test_data/Tore/25-12904-AB P-000893 Hohe-Schaar-Str. 36, 21107 Hamburg Checkliste Rolltor C 0322.xlsx',
      );
      final res = await GateExcelImporter.importFromFile(file);
      expect(res.sheetsProcessed, 1);
      expect(res.inspectionDate, '2025-08-27');
      // Only 1 real defect: Zustand der Elektrik (Provisorium); Totmannsteuerung = Automatik is ordinary remark
      expect(res.errorsLinked, 1);

      final db = await DatabaseService.getDb();
      final gates = await db.query('gate_systems');
      expect(gates.first['templateType'], GateSystem.templateRolltor);
      expect(gates.first['manufacturer'], 'Teckentrup');
      expect(gates.first['manufactureYear'], '2009');
      expect(gates.first['serialNumber'], '885142');

      final junctions = await db.query('inspection_gate');
      final jId = junctions.first['id'] as int;
      final errors = await DatabaseService.getInspectionGateErrors(jId);
      expect(errors.length, 1);
      expect(errors.first.errorCode, 'TOR-EL-003');
      expect(errors.first.notes, contains('neben dem Tor'));

      final settings = await DatabaseService.getGateInspectionSettings(jId);
      final totmann =
          settings.firstWhere((s) => s.settingName == 'Totmannsteuerung');
      expect(totmann.result, isNot(GateInspectionSetting.resultDefect));
      expect(totmann.annotation, 'Automatik');
    });

    test('prompts callback for mismatched 2020 sheet in File 6 (Sektionaltor F0150) and respects skip vs import decision', () async {
      final file = File(
        'test/test_data/Tore/25-12904-AB P-000893 Hohe-Schaar-Str. 36, 21107 Hamburg Gebäude F Sektionaltor F015.xlsx',
      );

      // 1. User chooses SKIP (false)
      final promptedSkip = <GateMismatchedSheetInfo>[];
      final resSkip = await GateExcelImporter.importFromFile(
        file,
        onMismatchedSheet: (info) async {
          promptedSkip.add(info);
          return false;
        },
      );
      expect(promptedSkip.length, 1);
      expect(promptedSkip.first.sheetName, '2020');
      expect(promptedSkip.first.sheetObjectAddress,
          contains('Parkhaus Große Reichenstraße 14'));
      expect(resSkip.sheetsProcessed, 1); // Only 2025
      expect(resSkip.warnings.length, 1);
      expect(resSkip.warnings.first, contains('übersprungen'));

      // Verify File 6 2025 defects include TOR-ST-004 (Totmann verändert)
      final db = await DatabaseService.getDb();
      final jSkip = await db.query('inspection_gate');
      final errsSkip = await DatabaseService.getInspectionGateErrors(
          jSkip.first['id'] as int);
      expect(errsSkip.any((e) => e.errorCode == 'TOR-ST-004'), isTrue);
      expect(errsSkip.any((e) => e.errorCode == 'TOR-ST-003'), isTrue);
      expect(errsSkip.any((e) => e.errorCode == 'TOR-SI-006'), isTrue);

      // Clean DB and retry with user choosing IMPORT (true)
      await db.delete('inspection_gate_errors');
      await db.delete('inspection_gate_settings');
      await db.delete('inspection_gate');
      await db.delete('gate_systems');
      await db.delete('inspections');

      final resImport = await GateExcelImporter.importFromFile(
        file,
        onMismatchedSheet: (_) async => true,
      );
      expect(resImport.sheetsProcessed, 2); // Both 2020 and 2025 imported
      expect(resImport.warnings.length, 1);
      expect(resImport.warnings.first, contains('importiert'));

      final allInspections = await db.query('inspections');
      expect(allInspections.length, 2);
      final allGates = await db.query('gate_systems');
      expect(allGates.length, 2);
    });

    test('batch migrates entire test/test_data/Tore folder cleanly into single Auftrag 25-12904-AB', () async {
      final files = BatchMigrationService.getFilesFromDirectory(
          'test/test_data/Tore');
      expect(files.length, 6);

      final batchRes = await BatchMigrationService.migrateFiles(
        files,
        importMismatchedGateSheetsByDefault: false,
      );

      expect(batchRes.compliantFilesProcessed, 6);
      expect(batchRes.skippedFilesCount, 0);
      expect(batchRes.aggregatedReport.effectiveAssetType, 'gate');
      expect(batchRes.aggregatedReport.newGateCount, 6);
      expect(batchRes.aggregatedReport.warnings.length, 2); // Files 5 & 6 2020 sheets

      final db = await DatabaseService.getDb();
      final inspections =
          await db.query('inspections', where: "assetType = 'gate'");
      // All 6 files share Auftrag 25-12904-AB -> grouped cleanly into 1 inspection
      expect(inspections.length, 1);
      expect(inspections.first['jobNumber'], '25-12904-AB');
      expect(inspections.first['projectNumber'], 'P-000893');

      final gates = await DatabaseService.getGateSystemsByInspectionId(
          inspections.first['inspectionId'] as int);
      expect(gates.length, 6);
    });
  });
}
