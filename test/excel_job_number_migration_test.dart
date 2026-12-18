import 'dart:io';
import 'package:excel/excel.dart' as xl;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/excel_data_importer.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/widgets/excel_job_resolution_dialog.dart';

/// Mirrors BatchMigrationDialog: if Excel import holds back doors for new
/// dropdown options / conflicts (P1-5.2), approves them via
/// DatabaseService.applyDoorConflictResolutions and re-links the inspection.
Future<ExcelImportResult> _importWithManagerConflictApproval(
  File file, {
  ExcelImportPlan? plan,
}) async {
  var result = await ExcelDataImporter.importFromFile(file, plan: plan);
  if (result.hasDoorConflicts) {
    for (final c in result.doorConflicts) {
      c.resolution = c.type == DoorConflictType.newDropdownOption
          ? DoorResolutionAction.addToMasterOptions
          : DoorResolutionAction.acceptIncoming;
    }
    await DatabaseService.applyDoorConflictResolutions(result.doorConflicts);
    result = await ExcelDataImporter.importFromFile(file, plan: plan);
  }
  return result;
}

Future<void> _resetDatabase() async {
  final db = await DatabaseService.getDb();
  await db.delete('inspection_door_errors');
  await db.delete('inspection_doors');
  await db.delete('inspection_window_errors');
  await db.delete('inspection_windows');
  await db.delete('doors');
  await db.delete('windows');
  await db.delete('inspections');

  try {
    final localDb = await LocalDatabaseService.getDb();
    await localDb.delete('inspection_door_errors');
    await localDb.delete('inspection_doors');
    await localDb.delete('doors');
    await localDb.delete('inspections');
  } catch (_) {}
}

File _createSyntheticDoorWorkbook({
  required Directory dir,
  required String fileName,
  required List<Map<String, String>> sheets,
}) {
  final workbook = xl.Excel.createExcel();
  final defaultSheet = workbook.getDefaultSheet();

  for (final s in sheets) {
    final sheetName = s['name']!;
    final sheet = workbook[sheetName];
    sheet.appendRow([
      xl.TextCellValue(
        'Kunde: ${s['client'] ?? 'Sprinkenhof'} '
        'Objekt: ${s['object'] ?? 'Musterstraße 10'} '
        'Datum: ${s['date'] ?? '10.10.2026'} '
        'Ansprechpartner: Herr Test '
        'Monteur: Max '
        'Auftragsnummer: ${s['jobNumber'] ?? ''}',
      ),
    ]);
    sheet.appendRow([
      xl.TextCellValue(''),
      xl.TextCellValue(''),
      xl.TextCellValue(''),
      xl.TextCellValue(''),
      xl.TextCellValue(''),
      xl.TextCellValue('Türbeschreibung'),
    ]);
    sheet.appendRow([
      xl.TextCellValue('Pos.'),
      xl.TextCellValue('Tür Nr.'),
      xl.TextCellValue('Etage'),
      xl.TextCellValue('Raum Nr.'),
      xl.TextCellValue('Raumbezeichnung'),
      xl.TextCellValue('Türtyp'),
    ]);
    sheet.appendRow([
      xl.IntCellValue(1),
      xl.TextCellValue('1'),
      xl.TextCellValue('EG'),
      xl.TextCellValue('001'),
      xl.TextCellValue('Flur'),
      xl.TextCellValue('T30-1 RS'),
    ]);
  }

  if (defaultSheet != null && !sheets.any((s) => s['name'] == defaultSheet)) {
    workbook.delete(defaultSheet);
  }

  final file = File(p.join(dir.path, fileName));
  file.writeAsBytesSync(workbook.encode()!);
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tempDir;

  setUpAll(() {
    tempDir = Directory.systemTemp.createTempSync('excel_job_migration_test_');
  });

  tearDownAll(() {
    if (tempDir.existsSync()) {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  setUp(() async {
    await _resetDatabase();
  });

  group('Case 8: Job Number Normalization & Near-Match Helpers', () {
    test(
        'exact match is case-insensitive and trimmed, near-match catches suffix omission',
        () {
      expect(
        ExcelDataImporter.jobNumbersMatchExact('26-15464-AB', '  26-15464-ab '),
        isTrue,
      );
      expect(
        ExcelDataImporter.jobNumbersMatchExact('26-15464-AB', '26-15464'),
        isFalse,
      );
      expect(
        ExcelDataImporter.jobNumbersNearMatch('26-15464-AB', '26-15464'),
        isTrue,
      );
      expect(ExcelDataImporter.normalizeJobNumber('---'), isEmpty);
      expect(ExcelDataImporter.normalizeJobNumber(' 50815 '), equals('50815'));
    });
  });

  group('Real File Regression: Wiesendamm 22 u. 24 (Case 2.1, 2.2, 2.3, 3, 7)',
      () {
    final wiesendammFile = File(
      'test/test_data/Türen/26-15464-AB P-000631 Wiesendamm 22 u. 24 Türen.xlsm',
    );

    test(
        'Case 2.1: analyzeFile discovers all 4 distinct jobs and exact door counts',
        () async {
      expect(wiesendammFile.existsSync(), isTrue);

      final analysis = await ExcelDataImporter.analyzeFile(wiesendammFile);
      expect(analysis.assetType, equals('door'));
      expect(analysis.fileNameJobNumber, equals('26-15464-AB'));
      expect(analysis.projectNumber, equals('P-000631'));
      expect(
          analysis.scenario, equals(ExcelJobMatchScenario.matchedMostRecent));
      expect(analysis.requiresUserDecision, isTrue);
      expect(analysis.matchedSheetNames, equals(['Türlisten 23.09.2026']));
      expect(analysis.sheets.length, equals(4));

      // Verify all 4 sheets in newest-first order with exact internal job numbers & door counts
      expect(analysis.sheets[0].sheetName, equals('Türlisten 23.09.2026'));
      expect(analysis.sheets[0].internalJobNumber, equals('26-15464-AB'));
      expect(analysis.sheets[0].itemCount, equals(137));
      expect(analysis.sheets[0].isMostRecent, isTrue);

      expect(analysis.sheets[1].sheetName, equals('Türlisten 18.09.2025'));
      expect(analysis.sheets[1].internalJobNumber, equals('25-13138-AB'));
      expect(analysis.sheets[1].itemCount, equals(137));

      expect(analysis.sheets[2].sheetName, equals('Türlisten 13.02.2024'));
      expect(analysis.sheets[2].internalJobNumber, equals('23-09574-AB'));
      expect(analysis.sheets[2].itemCount, equals(137));

      expect(analysis.sheets[3].sheetName, equals('Türlisten 03.12.2019'));
      expect(analysis.sheets[3].internalJobNumber, equals('19-00958'));
      expect(analysis.sheets[3].itemCount, equals(279));
    });

    test(
        'Case 2.3 (All Jobs): imports 4 separate inspections with 137 / 137 / 137 / 279 doors (NOT 416)',
        () async {
      final result = await _importWithManagerConflictApproval(
        wiesendammFile,
        plan: const ExcelImportPlan(selectedSheetNames: null),
      );

      expect(result.sheetsProcessed, equals(4));
      expect(
        result.importedJobNumbers,
        equals(['26-15464-AB', '25-13138-AB', '23-09574-AB', '19-00958']),
      );

      final db = await DatabaseService.getDb();
      final inspections = await db.query('inspections', orderBy: 'date DESC');
      expect(inspections.length, equals(4));

      final byJob = {
        for (final i in inspections) i['jobNumber'] as String: i,
      };
      expect(
          byJob.keys,
          containsAll(
              ['26-15464-AB', '25-13138-AB', '23-09574-AB', '19-00958']));

      // Verify 26-15464-AB kept its 2026 metadata and has EXACTLY 137 doors and 0 errors
      final insp2026 = byJob['26-15464-AB']!;
      expect(insp2026['date'], equals('2026-09-23'));
      expect(insp2026['inspectorName'], equals('Friedrich'));
      final doors2026 = await DatabaseService.getInspectionDoorsByInspectionId(
          insp2026['inspectionId'] as int);
      expect(doors2026.length, equals(137));

      // Verify 2025, 2024, 2019 door counts individually
      final doors2025 = await DatabaseService.getInspectionDoorsByInspectionId(
          byJob['25-13138-AB']!['inspectionId'] as int);
      expect(doors2025.length, equals(137));

      final doors2024 = await DatabaseService.getInspectionDoorsByInspectionId(
          byJob['23-09574-AB']!['inspectionId'] as int);
      expect(doors2024.length, equals(137));

      final doors2019 = await DatabaseService.getInspectionDoorsByInspectionId(
          byJob['19-00958']!['inspectionId'] as int);
      expect(doors2019.length, equals(279));
    });

    test(
        'Case 2.3 (Only Filename Job): imports only 26-15464-AB with 137 doors',
        () async {
      final result = await _importWithManagerConflictApproval(
        wiesendammFile,
        plan: const ExcelImportPlan(
          selectedSheetNames: {'Türlisten 23.09.2026'},
        ),
      );

      expect(result.sheetsProcessed, equals(1));
      expect(result.importedJobNumbers, equals(['26-15464-AB']));

      final db = await DatabaseService.getDb();
      final inspections = await db.query('inspections');
      expect(inspections.length, equals(1));
      expect(inspections.first['jobNumber'], equals('26-15464-AB'));
      expect(inspections.first['date'], equals('2026-09-23'));

      final doors = await DatabaseService.getInspectionDoorsByInspectionId(
          inspections.first['inspectionId'] as int);
      expect(doors.length, equals(137));
    });

    test('Case 2.2 (Older Job Match) & Case 7 (Skip Existing DB Jobs)',
        () async {
      // Rename copy to match older 2025 job
      final olderCopy = wiesendammFile.copySync(
        p.join(tempDir.path,
            '25-13138-AB P-000631 Wiesendamm 22 u. 24 Türen.xlsm'),
      );

      final analysis = await ExcelDataImporter.analyzeFile(olderCopy);
      expect(analysis.scenario, equals(ExcelJobMatchScenario.matchedOlder));
      expect(analysis.matchedSheetNames, equals(['Türlisten 18.09.2025']));
      expect(analysis.requiresUserDecision, isTrue);

      // First import ONLY 26-15464-AB into DB
      await ExcelDataImporter.importFromFile(
        wiesendammFile,
        plan: const ExcelImportPlan(
          selectedSheetNames: {'Türlisten 23.09.2026'},
        ),
      );

      // Re-analyze Wiesendamm: 26-15464-AB should be flagged as alreadyExistsInDb
      final analysisAfter = await ExcelDataImporter.analyzeFile(wiesendammFile);
      expect(analysisAfter.fileNameJobAlreadyInDb, isTrue);
      expect(analysisAfter.sheets[0].alreadyExistsInDb, isTrue);
      expect(analysisAfter.sheets[1].alreadyExistsInDb, isFalse);

      // Import all with skipExistingInDb: true -> skips 26-15464-AB and imports only the 3 missing jobs
      final skipRes = await ExcelDataImporter.importFromFile(
        wiesendammFile,
        plan: const ExcelImportPlan(
          selectedSheetNames: null,
          skipExistingInDb: true,
        ),
      );
      expect(skipRes.sheetsProcessed, equals(3));
      expect(
        skipRes.importedJobNumbers,
        equals(['25-13138-AB', '23-09574-AB', '19-00958']),
      );
    });

    test(
        'Case 3 (No job number in filename): classifies as missingFileNameJobNumber',
        () async {
      final noJobCopy = wiesendammFile.copySync(
        p.join(tempDir.path, 'Wiesendamm Türenliste.xlsm'),
      );
      final analysis = await ExcelDataImporter.analyzeFile(noJobCopy);
      expect(analysis.fileNameJobNumber, isEmpty);
      expect(
        analysis.scenario,
        equals(ExcelJobMatchScenario.missingFileNameJobNumber),
      );
      expect(analysis.sheets.length, equals(4));
      expect(analysis.requiresUserDecision, isTrue);
    });
  });

  group(
      'Case 1 (Not Found in File): Hammerbrookstraße Mängelbeseitigung (1.1, 1.2, 1.3)',
      () {
    final hammerbrookFile = File(
      'test/test_data/Türen/26-14640-AB P-000331 Hammerbrookstraße 63-65, Türliste Mängelbeseitigung.xlsm',
    );

    test('analyzeFile detects Case 1 notFoundInFile and suggests Reparatur',
        () async {
      expect(hammerbrookFile.existsSync(), isTrue);

      final analysis = await ExcelDataImporter.analyzeFile(hammerbrookFile);
      expect(analysis.fileNameJobNumber, equals('26-14640-AB'));
      expect(analysis.scenario, equals(ExcelJobMatchScenario.notFoundInFile));
      expect(analysis.suggestedIsReparatur, isTrue);
      expect(analysis.requiresUserDecision, isTrue);
      expect(
        analysis.sheets.map((s) => s.internalJobNumber).toList(),
        equals(['26-14078-AB', '24-11779-AB', '23-09414-AB', '22-05468-AB']),
      );
    });

    test('Option 1.1: skipMigration creates zero DB records', () async {
      final res = await ExcelDataImporter.importFromFile(
        hammerbrookFile,
        plan: ExcelImportPlan.skip(reason: 'Dateiname versehentlich geändert'),
      );
      expect(res.isSkipped, isTrue);
      expect(res.sheetsProcessed, equals(0));
      final inspections = await DatabaseService.getAllInspections();
      expect(inspections, isEmpty);
    });

    test(
        'Option 1.2 (New Wartung ONLY): clones doors from most recent sheet with 0 errors and Pending status',
        () async {
      final analysis = await ExcelDataImporter.analyzeFile(hammerbrookFile);
      final expectedDoorCount = analysis.mostRecentSheet!.itemCount;

      final res = await _importWithManagerConflictApproval(
        hammerbrookFile,
        plan: const ExcelImportPlan(
          selectedSheetNames: {}, // Only newly created inspection
          createNewFromMostRecent: true,
          newInspectionJobNumber: '26-14640-AB',
          newInspectionCloneMode: NewInspectionCloneMode.wartung,
          newInspectionDate: '2026-12-03',
        ),
      );

      expect(res.sheetsProcessed, equals(1));
      expect(res.importedJobNumbers, equals(['26-14640-AB']));
      expect(res.errorsLinked, equals(0));

      final inspections = await DatabaseService.getAllInspections();
      expect(inspections.length, equals(1));
      expect(inspections.first['jobNumber'], equals('26-14640-AB'));
      expect(inspections.first['date'], equals('2026-12-03'));
      expect(inspections.first['orderType'], equals('Wartung'));

      final doors = await DatabaseService.getInspectionDoorsByInspectionId(
          inspections.first['inspectionId'] as int);
      expect(doors.length, equals(expectedDoorCount));
      for (final d in doors) {
        expect(d['status'], equals('Pending'));
        expect((d['notes'] ?? '').toString(), isEmpty);
      }
    });

    test(
        'Option 1.2 (New Reparatur + ALL sheets): creates 5 distinct inspections and keeps Reparatur orderType',
        () async {
      final res = await ExcelDataImporter.importFromFile(
        hammerbrookFile,
        plan: const ExcelImportPlan(
          selectedSheetNames: null, // All existing sheets + new one
          createNewFromMostRecent: true,
          newInspectionJobNumber: '26-14640-AB',
          newInspectionCloneMode: NewInspectionCloneMode.reparatur,
          newInspectionDate: '2026-12-03',
        ),
      );

      expect(res.sheetsProcessed, equals(5));
      expect(
        res.importedJobNumbers,
        equals([
          '26-14640-AB',
          '26-14078-AB',
          '24-11779-AB',
          '23-09414-AB',
          '22-05468-AB',
        ]),
      );

      final newInsp =
          await DatabaseService.findInspectionByJobNumber('26-14640-AB');
      expect(newInsp, isNotNull);
      expect(newInsp!['orderType'], equals('Reparatur'));
      expect(newInsp['date'], equals('2026-12-03'));
    });

    test(
        'Option 1.3 (Replace sheet job number — replaced only & replaced + others)',
        () async {
      // 1.3a: Replace latest sheet only
      final resOnly = await ExcelDataImporter.importFromFile(
        hammerbrookFile,
        plan: const ExcelImportPlan(
          selectedSheetNames: {'Türlisten 15.01.2026'},
          sheetJobNumberOverrides: {'Türlisten 15.01.2026': '26-14640-AB'},
        ),
      );
      expect(resOnly.sheetsProcessed, equals(1));
      expect(resOnly.importedJobNumbers, equals(['26-14640-AB']));

      await _resetDatabase();

      // 1.3b: Replace latest sheet + import all other sheets
      final resAll = await ExcelDataImporter.importFromFile(
        hammerbrookFile,
        plan: const ExcelImportPlan(
          selectedSheetNames: null,
          sheetJobNumberOverrides: {'Türlisten 15.01.2026': '26-14640-AB'},
        ),
      );
      expect(resAll.sheetsProcessed, equals(4));
      expect(
        resAll.importedJobNumbers,
        equals(['26-14640-AB', '24-11779-AB', '23-09414-AB', '22-05468-AB']),
      );
      expect(
        await DatabaseService.findInspectionByJobNumber('26-14078-AB'),
        isNull,
      );
    });
  });

  group('Cases 4, 5, 6, 9: Edge Cases', () {
    test(
        'Case 4: legacy numeric job number (50815) is preserved on Ellernreihe 135',
        () async {
      final ellernreihe = File(
        'test/test_data/Türen/26-15613-AB P-001092 Ellernreihe 135, PK 36 Türenliste.xlsm',
      );
      expect(ellernreihe.existsSync(), isTrue);

      final analysis = await ExcelDataImporter.analyzeFile(ellernreihe);
      expect(
          analysis.sheets.map((s) => s.internalJobNumber), contains('50815'));
    });

    test(
        'Case 4 (Blank sheet job) & Case 5 (Duplicate internal jobs in same file)',
        () async {
      final dupFile = _createSyntheticDoorWorkbook(
        dir: tempDir,
        fileName: '26-99999-AB P-009999 Musterstraße 10 Türen.xlsx',
        sheets: [
          {
            'name': 'Türlisten 10.10.2026',
            'date': '10.10.2026',
            'jobNumber': '26-99999-AB',
          },
          {
            'name': 'Türlisten 10.10.2025',
            'date': '10.10.2025',
            'jobNumber': '26-99999-AB', // Duplicate internal job!
          },
          {
            'name': 'Türlisten 10.10.2024',
            'date': '10.10.2024',
            'jobNumber': '', // Missing internal job!
          },
        ],
      );

      final analysis = await ExcelDataImporter.analyzeFile(dupFile);
      expect(
        analysis.scenario,
        equals(ExcelJobMatchScenario.duplicateInternalJobNumbers),
      );
      expect(analysis.hasDuplicateInternalJobNumbers, isTrue);
      expect(analysis.hasMissingSheetJobNumbers, isTrue);
      expect(analysis.requiresUserDecision, isTrue);

      // Disambiguate with overrides -> 3 distinct inspections created
      final res = await ExcelDataImporter.importFromFile(
        dupFile,
        plan: const ExcelImportPlan(
          selectedSheetNames: null,
          sheetJobNumberOverrides: {
            'Türlisten 10.10.2025': '25-88888-AB',
            'Türlisten 10.10.2024': '24-77777-AB',
          },
        ),
      );
      expect(res.sheetsProcessed, equals(3));
      expect(
        res.importedJobNumbers,
        equals(['26-99999-AB', '25-88888-AB', '24-77777-AB']),
      );
    });

    test(
        'Case 6: Single-sheet exact match auto-proceeds when not yet in DB, prompts when in DB',
        () async {
      final singleSheetFile = File(
        'test/test_data/Türen/26-15493-AB P-002098 An der Alster 45, 20099 Hamburg Türen.xlsm',
      );
      expect(singleSheetFile.existsSync(), isTrue);

      final before = await ExcelDataImporter.analyzeFile(singleSheetFile);
      expect(
          before.scenario, equals(ExcelJobMatchScenario.singleSheetExactMatch));
      expect(before.requiresUserDecision, isFalse);

      await ExcelDataImporter.importFromFile(singleSheetFile);

      final after = await ExcelDataImporter.analyzeFile(singleSheetFile);
      expect(
          after.scenario, equals(ExcelJobMatchScenario.singleSheetExactMatch));
      expect(after.anySheetExistsInDb, isTrue);
      expect(after.requiresUserDecision, isTrue);
    });

    test(
        'Full Folder Audit: every workbook in test/test_data/Türen analyzes and imports all inspections accurately',
        () async {
      final tuerenDir = Directory('test/test_data/Türen');
      expect(tuerenDir.existsSync(), isTrue);

      final files = tuerenDir.listSync().whereType<File>().where((f) {
        final name = p.basename(f.path);
        final ext = p.extension(name).toLowerCase();
        return !name.startsWith('~\$') &&
            (ext == '.xlsm' || ext == '.xlsx' || ext == '.xlms');
      }).toList()
        ..sort((a, b) => a.path.compareTo(b.path));

      expect(files.isNotEmpty, isTrue);

      for (final file in files) {
        await _resetDatabase();
        final fileName = p.basename(file.path);
        final analysis = await ExcelDataImporter.analyzeFile(file);

        expect(analysis.assetType, equals('door'), reason: fileName);
        expect(analysis.sheets, isNotEmpty, reason: fileName);

        final res = await _importWithManagerConflictApproval(
          file,
          plan: const ExcelImportPlan(selectedSheetNames: null),
        );

        final db = await DatabaseService.getDb();
        final inspections = await db.query('inspections', orderBy: 'date DESC');

        final sheetDetails = <String>[];
        for (final s in analysis.sheets) {
          final insp = inspections.firstWhere(
            (i) =>
                (i['jobNumber']?.toString().trim().toLowerCase() ?? '') ==
                s.internalJobNumber.trim().toLowerCase(),
            orElse: () => <String, Object?>{},
          );
          expect(
            insp.isNotEmpty,
            isTrue,
            reason:
                '$fileName: missing DB inspection for sheet "${s.sheetName}" (job="${s.internalJobNumber}")',
          );
          final inspDoors =
              await DatabaseService.getInspectionDoorsByInspectionId(
                  insp['inspectionId'] as int);
          expect(
            inspDoors.length,
            equals(s.itemCount),
            reason:
                '$fileName / ${s.sheetName} (${s.internalJobNumber}): DB door count (${inspDoors.length}) != sheet door count (${s.itemCount})',
          );
          sheetDetails.add(
              '${s.internalJobNumber}(${s.date}: ${inspDoors.length} doors)');
        }

        expect(
          inspections.length,
          equals(analysis.sheets.length),
          reason:
              '$fileName: expected ${analysis.sheets.length} distinct inspections, got ${inspections.length}',
        );

        // ignore: avoid_print
        print(
          '[AUDIT OK] $fileName | fileJob=${analysis.fileNameJobNumber} | scenario=${analysis.scenario.name} | '
          'inspections=${inspections.length} | errors=${res.errorsLinked} | '
          'doorConflicts=${res.doorConflicts.length} | catConflicts=${res.catalogConflicts.length} | '
          'jobs=[${sheetDetails.join(', ')}]',
        );
      }
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('Case 9: File with zero valid inspection sheets returns noValidSheets',
        () async {
      final errorCatalogFile = File('test/test_data/Türliste Errorcodes.xlsm');
      expect(errorCatalogFile.existsSync(), isTrue);

      final analysis = await ExcelDataImporter.analyzeFile(errorCatalogFile);
      expect(analysis.scenario, equals(ExcelJobMatchScenario.noValidSheets));
      expect(analysis.requiresUserDecision, isFalse);
      expect(analysis.sheets, isEmpty);
    });
  });

  group('Widget Tests: ExcelJobResolutionDialog', () {
    testWidgets(
        'Case 1 dialog renders all 3 options and returns Option 1.2 plan',
        (tester) async {
      final analysis = ExcelPreImportAnalysis(
        file: File('26-14640-AB P-000331 Hammerbrookstraße.xlsm'),
        fileName: '26-14640-AB P-000331 Hammerbrookstraße.xlsm',
        assetType: 'door',
        projectNumber: 'P-000331',
        fileNameJobNumber: '26-14640-AB',
        scenario: ExcelJobMatchScenario.notFoundInFile,
        suggestedIsReparatur: true,
        sheets: [
          ExcelSheetInspectionInfo(
            sheetName: 'Türlisten 15.01.2026',
            internalJobNumber: '26-14078-AB',
            date: '2026-01-15',
            parsedDate: DateTime(2026, 1, 15),
            itemCount: 45,
            isMostRecent: true,
          ),
        ],
      );

      ExcelImportPlan? resultPlan;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  resultPlan = await ExcelJobResolutionDialog.show(
                    context,
                    analysis: analysis,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(
          find.text('Auftragsnummer nicht in Datei gefunden'), findsOneWidget);
      expect(find.text('26-14078-AB'), findsOneWidget);
      expect(find.text('1. Migration überspringen'), findsOneWidget);
      expect(find.text('2. Neuen Auftrag aus neuester Inspektion erstellen'),
          findsOneWidget);

      await tester.tap(find.text('Auswahl ausführen'));
      await tester.pumpAndSettle();

      expect(resultPlan, isNotNull);
      expect(resultPlan!.skipMigration, isFalse);
      expect(resultPlan!.createNewFromMostRecent, isTrue);
      expect(resultPlan!.newInspectionJobNumber, equals('26-14640-AB'));
      expect(resultPlan!.newInspectionCloneMode,
          equals(NewInspectionCloneMode.reparatur));
      expect(resultPlan!.selectedSheetNames, isEmpty);
    });

    testWidgets(
        'Case 2 dialog offers only-matched vs all-jobs and batch shortcut',
        (tester) async {
      final analysis = ExcelPreImportAnalysis(
        file: File('26-15464-AB P-000631 Wiesendamm.xlsm'),
        fileName: '26-15464-AB P-000631 Wiesendamm.xlsm',
        assetType: 'door',
        projectNumber: 'P-000631',
        fileNameJobNumber: '26-15464-AB',
        scenario: ExcelJobMatchScenario.matchedMostRecent,
        matchedSheetNames: const ['Türlisten 23.09.2026'],
        sheets: [
          ExcelSheetInspectionInfo(
            sheetName: 'Türlisten 23.09.2026',
            internalJobNumber: '26-15464-AB',
            date: '2026-09-23',
            parsedDate: DateTime(2026, 9, 23),
            itemCount: 137,
            isMostRecent: true,
          ),
          ExcelSheetInspectionInfo(
            sheetName: 'Türlisten 18.09.2025',
            internalJobNumber: '25-13138-AB',
            date: '2025-09-18',
            parsedDate: DateTime(2025, 9, 18),
            itemCount: 137,
          ),
        ],
      );

      ExcelImportPlan? resultPlan;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  resultPlan = await ExcelJobResolutionDialog.show(
                    context,
                    analysis: analysis,
                    hasMoreFilesInBatch: true,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(
          find.text('Nur Auftrag "26-15464-AB" importieren'), findsOneWidget);
      expect(find.text('Alle 2 Inspektionen aus der Datei importieren'),
          findsOneWidget);

      // Select "Alle 2 Inspektionen"
      final allOption =
          find.text('Alle 2 Inspektionen aus der Datei importieren');
      await tester.ensureVisible(allOption);
      await tester.pumpAndSettle();
      await tester.tap(allOption);
      await tester.pumpAndSettle();

      // Enable batch shortcut
      final batchCheckbox = find.text(
          'Diese Auswahl für weitere passende Dateien in diesem Durchlauf anwenden');
      await tester.ensureVisible(batchCheckbox);
      await tester.pumpAndSettle();
      await tester.tap(batchCheckbox);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Auswahl ausführen'));
      await tester.pumpAndSettle();

      expect(resultPlan, isNotNull);
      expect(resultPlan!.selectedSheetNames, isNull);
      expect(
        resultPlan!.batchPreferenceForMatched,
        equals(BatchJobImportPreference.alwaysAllJobsInFile),
      );
    });
  });

  group('Non-Door Exceptions (Windows, RWA-Anlagen, Tore)', () {
    test(
        'Windows: exempt from job resolution and always take job number from filename',
        () async {
      final winFile = File(
        'test/test_data/Fenster/23-08561-AB Tesdorpfstraße 8 Fensterliste Final.xlsx',
      );
      expect(winFile.existsSync(), isTrue);

      final analysis = await ExcelDataImporter.analyzeFile(winFile);
      expect(analysis.assetType, equals('window'));
      expect(analysis.fileNameJobNumber, equals('23-08561-AB'));
      expect(analysis.requiresUserDecision, isFalse);

      final res = await ExcelDataImporter.importFromFile(winFile);
      expect(res.assetType, equals('window'));
      expect(res.jobNumber, equals('23-08561-AB'));
      expect(res.sheetsProcessed, greaterThanOrEqualTo(2));

      final db = await DatabaseService.getDb();
      final winInspections = await db.query(
        'inspections',
        where: "assetType = 'window'",
      );
      expect(winInspections.length, equals(res.sheetsProcessed));
      for (final insp in winInspections) {
        expect(insp['jobNumber'], equals('23-08561-AB'));
      }
    });

    test(
        'RWA-Anlagen: exempt from job resolution and take job number from filename',
        () async {
      final rwaFile = File(
        'test/test_data/RWA-Anlagen/26-14517-AB P-000893 Checkliste RWA-Anlage-1 Gebäude G.xlsx',
      );
      expect(rwaFile.existsSync(), isTrue);

      final analysis = await ExcelDataImporter.analyzeFile(rwaFile);
      expect(analysis.assetType, equals('rwa'));
      expect(analysis.fileNameJobNumber, equals('26-14517-AB'));
      expect(analysis.requiresUserDecision, isFalse);
    });

    test(
        'Tore / Gates / non-door asset types never require job-number resolution dialog',
        () {
      for (final type in ['window', 'rwa', 'tor', 'gate', 'schiebetor']) {
        final analysis = ExcelPreImportAnalysis(
          file: File('25-12904-AB Checkliste Rolltor C 0322.xlsx'),
          fileName: '25-12904-AB Checkliste Rolltor C 0322.xlsx',
          assetType: type,
          fileNameJobNumber: '25-12904-AB',
          scenario: ExcelJobMatchScenario.notFoundInFile,
          hasDuplicateInternalJobNumbers: true,
          hasMissingSheetJobNumbers: true,
        );
        expect(
          analysis.requiresUserDecision,
          isFalse,
          reason:
              'Asset type "$type" must be exempt from interactive job resolution',
        );
      }
    });
  });
}
