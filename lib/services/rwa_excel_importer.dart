import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:spreadsheet_decoder/spreadsheet_decoder.dart';
import 'package:sqflite/sqflite.dart' show ConflictAlgorithm;
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/rwa_options_service.dart';
import 'package:wartungstool/utils/building_section_helper.dart';
import 'package:wartungstool/utils/error_status_helper.dart';

class RwaImportResult {
  final int sheetsProcessed;
  final int rwaSystemsImported;
  final int inspectionsCreated;
  final int settingsEvaluated;
  final int errorsLinked;
  final String jobNumber;
  final String clientName;
  final String objectAddress;
  final String buildingSection;
  final String inspectionDate;
  final List<String> warnings;
  final List<String> logs;
  final List<DoorChangeItem> doorChanges;

  RwaImportResult({
    required this.sheetsProcessed,
    required this.rwaSystemsImported,
    required this.inspectionsCreated,
    required this.settingsEvaluated,
    required this.errorsLinked,
    this.jobNumber = '',
    this.clientName = '',
    this.objectAddress = '',
    this.buildingSection = '',
    this.inspectionDate = '',
    required this.warnings,
    required this.logs,
    this.doorChanges = const [],
  });
}

class RwaExcelImporter {
  /// Strictly extracts the job number (Auftragsnummer) from an RWA Excel file name.
  /// Matches German standard format: e.g., 26-14517-AB or 25-12115.
  static String extractJobNumberFromFileName(String fileName) {
    final jobMatch = RegExp(
            r'(?:^|[^0-9A-Za-z])(\d{2}-\d{4,5}(?:-[A-Za-z0-9]+)?)(?=[^0-9A-Za-z-]|$)')
        .firstMatch(fileName);
    return jobMatch != null ? jobMatch.group(1)! : '';
  }

  /// Result Normalization
  static String normalizeResult(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 'OK'; // default fallback if empty
    final lower = trimmed.toLowerCase();

    // Not present
    if (lower == 'n.v' ||
        lower == 'n.v.' ||
        lower == 'nv' ||
        lower == '---' ||
        lower == '--' ||
        lower == '-' ||
        lower == '/' ||
        lower.contains('nicht vorhanden') ||
        lower == 'n.a.') {
      return 'NOT_PRESENT';
    }

    // Explicit OK / negated defect phrases MUST be checked BEFORE 'mangel'/'fehler'
    if (lower == 'i.o.' ||
        lower == 'i.o' ||
        lower == 'io' ||
        lower == 'ok' ||
        lower == 'o.k.' ||
        lower == 'ja' ||
        trimmed == '√' ||
        trimmed == '✓' ||
        lower.contains('kein mangel') ||
        lower.contains('keine mängel') ||
        lower.contains('ohne mangel') ||
        lower.contains('ohne mängel') ||
        lower.contains('mängelfrei') ||
        lower.contains('fehlerfrei') ||
        lower.contains('in ordnung')) {
      return 'OK';
    }

    // Defect
    if (lower == 'x' ||
        lower.contains('mangel') ||
        lower.contains('mängel') ||
        lower.contains('defekt') ||
        lower.contains('nein') ||
        lower.contains('fehler')) {
      return 'DEFECT';
    }

    return 'OK';
  }

  /// Detect whether an annotation is a defect or an ordinary remark
  static bool isDefectAnnotation(String text) {
    if (text.trim().isEmpty || text.trim() == '---' || text.trim() == '-') {
      return false;
    }
    final lower = text.toLowerCase();

    // Explicit non-defect / negated phrases never count as a defect
    if (lower.contains('kein mangel') ||
        lower.contains('keine mängel') ||
        lower.contains('ohne mangel') ||
        lower.contains('ohne mängel') ||
        lower.contains('mängelfrei') ||
        lower.contains('fehlerfrei')) {
      return false;
    }

    final defectKeywords = [
      'störung',
      'defekt',
      'ausfall',
      'auslösen nicht möglich',
      'auslösung nicht möglich',
      'überfällig',
      'abgelaufen',
      'tauschen',
      'austauschen',
      'erneuern',
      'austausch erforderlich',
      'fehlt',
      'fehlend',
      'korrosion',
      'korrodiert',
      'rostig',
      'schwergängig',
      'klemmt',
      'blockiert',
      'schließt nicht',
      'öffnet nicht',
      'undicht',
      'druckabfall',
      'beschädigt',
      'defektes glas',
      'glas defekt',
      'glas gebrochen',
      'glasbruch',
      'scheibe defekt',
      'scheibe gebrochen',
      'abgerissen',
      'ohne funktion',
      'nicht funktionsfähig',
      'mangel',
    ];

    for (final kw in defectKeywords) {
      if (lower.contains(kw)) return true;
    }
    return false;
  }

  /// Suggest or match an error catalog code based on setting name and annotation text
  static String matchCatalogCode(String settingName, String text) {
    final sLower = settingName.toLowerCase();
    final tLower = text.toLowerCase();

    if (sLower.contains('feuertaster') || sLower.contains('handauslöser')) {
      if (tLower.contains('korrosion') || tLower.contains('feucht')) {
        return 'RWA-FT-001';
      }
      if (tLower.contains('glas') || tLower.contains('scheibe')) {
        return 'RWA-FT-002';
      }
      return 'RWA-FT-001';
    }
    if (sLower.contains('rauchmelder') || sLower.contains('melder')) {
      if (tLower.contains('verschmutzt') || tLower.contains('staub')) {
        return 'RWA-RM-001';
      }
      if (tLower.contains('überfällig') ||
          tLower.contains('jahr') ||
          tLower.contains('alt')) {
        return 'RWA-RM-002';
      }
      return 'RWA-RM-001';
    }
    if (sLower.contains('notstrom') ||
        sLower.contains('batterie') ||
        sLower.contains('akku')) {
      if (tLower.contains('überfällig') ||
          tLower.contains('tauschen') ||
          tLower.contains('alt') ||
          tLower.contains('jahre')) {
        return 'RWA-AK-001';
      }
      if (tLower.contains('spannung') ||
          tLower.contains('leer') ||
          tLower.contains('tiefentladen')) {
        return 'RWA-AK-002';
      }
      return 'RWA-AK-001';
    }
    if (sLower.contains('co2') || sLower.contains('flasche')) {
      if (tLower.contains('gewicht') ||
          tLower.contains('verlust') ||
          tLower.contains('untergewicht') ||
          tLower.contains('druck')) {
        return 'RWA-CO2-001';
      }
      if (tLower.contains('tüv') || tLower.contains('abgelaufen')) {
        return 'RWA-CO2-002';
      }
      return 'RWA-CO2-001';
    }
    if (sLower.contains('klappe') ||
        sLower.contains('verriegelung') ||
        sLower.contains('antrieb') ||
        sLower.contains('dämpfer')) {
      if (tLower.contains('dichtung') ||
          tLower.contains('porös') ||
          tLower.contains('undicht')) {
        return 'RWA-KL-001';
      }
      if (tLower.contains('schwergängig') ||
          tLower.contains('klemmt') ||
          tLower.contains('schließt') ||
          tLower.contains('verriegel')) {
        return 'RWA-KL-002';
      }
      if (tLower.contains('dämpfer') || tLower.contains('öl')) {
        return 'RWA-DP-001';
      }
      return sLower.contains('verriegelung') ? 'RWA-KL-002' : 'RWA-KL-001';
    }
    if (sLower.contains('zentrale')) {
      if (tLower.contains('störung') ||
          tLower.contains('platine') ||
          tLower.contains('netzteil')) {
        return 'RWA-ZE-001';
      }
      return 'RWA-ZE-001';
    }

    return 'RWA-GEN-001';
  }

  /// Parse an Excel file and import all RWA history and assets into DatabaseService
  static Future<RwaImportResult> importFromFile(
    File excelFile, {
    String? jobNumber,
    String? buildingSection,
  }) async {
    final logs = <String>[];
    final warnings = <String>[];
    int sheetsProcessed = 0;
    int rwaSystemsImported = 0;
    int inspectionsCreated = 0;
    int settingsEvaluated = 0;
    int errorsLinked = 0;

    final fileName = p.basename(excelFile.path);
    logs.add('Starte RWA-Excel-Import für Datei: $fileName');

    // Extract project number from file name (e.g. "P-0442 ...")
    final RegExp projRegExp = RegExp(r'(P-\d+)', caseSensitive: false);
    final RegExpMatch? projMatch = projRegExp.firstMatch(fileName);
    String projectNumber =
        projMatch != null ? projMatch.group(1)!.toUpperCase() : '';

    // Strictly extract job number (Auftragsnummer) from file name (or explicit override)
    final String resolvedJobNumber =
        (jobNumber != null && jobNumber.trim().isNotEmpty)
            ? jobNumber.trim()
            : extractJobNumberFromFileName(fileName);
    if (resolvedJobNumber.isNotEmpty) {
      logs.add('Auftragsnummer aus Dateinamen erkannt: "$resolvedJobNumber"');
    }

    File fileToRead = excelFile;
    File? tempXlsx;
    final ext = p.extension(excelFile.path).toLowerCase();
    if (ext == '.xlsm' || ext == '.xlms') {
      try {
        final tempPath = p.join(
          Directory.systemTemp.path,
          '${p.basenameWithoutExtension(excelFile.path)}_${DateTime.now().millisecondsSinceEpoch}.xlsx',
        );
        tempXlsx = await excelFile.copy(tempPath);
        fileToRead = tempXlsx;
      } catch (e) {
        logs.add('Hinweis: Konvertierung von $ext in .xlsx übersprungen ($e)');
      }
    }

    try {
      final bytes = await fileToRead.readAsBytes();
      final decoder = SpreadsheetDecoder.decodeBytes(bytes);

      // Initialize RWA error catalog in database if not done
      await DatabaseService.checkAndInitializeRwaCatalog();

      // Identify year sheets (e.g. "2019", "2020", "2026", "2025 (2)", "2026_1", "2026_2")
      final yearRegex = RegExp(r'(?:^|[^0-9])(20\d{2})(?:[^0-9]|$)');
      final validSheets = <String, int>{};

      for (final sName in decoder.tables.keys) {
        final match = yearRegex.firstMatch(sName);
        if (match != null) {
          validSheets[sName] = int.parse(match.group(1)!);
        }
      }

      // Sort sheets chronologically (oldest to newest; preserve sheet suffix order within same year)
      final sortedSheetEntries = validSheets.entries.toList()
        ..sort((a, b) {
          final cmp = a.value.compareTo(b.value);
          return cmp != 0 ? cmp : a.key.compareTo(b.key);
        });

      if (sortedSheetEntries.isEmpty) {
        warnings.add('Keine Jahres-Arbeitsblätter in $fileName gefunden.');
        return RwaImportResult(
          sheetsProcessed: 0,
          rwaSystemsImported: 0,
          inspectionsCreated: 0,
          settingsEvaluated: 0,
          errorsLinked: 0,
          jobNumber: resolvedJobNumber,
          warnings: warnings,
          logs: logs,
        );
      }

      // Track distinct RWA systems by alias across sheets (supports multi-system workbooks like 2026_1, 2026_2)
      final Map<String, RwaSystem> systemsByAlias = {};
      final Set<int> touchedSystemIds = {};
      final Set<int> newSystemIds = {};
      final Map<int, int> errorsBySystemId = {};
      String latestClientName = '';
      String latestObjectAddress = '';
      String latestBuildingSection = BuildingSectionHelper.resolve(
        explicitSection: buildingSection,
        fileName: fileName,
      );
      String latestInspectionDate = '';
      final db = await DatabaseService.getDb();
      final rwaCatalogList =
          await DatabaseService.getAllErrorCatalog(assetType: 'rwa');
      final Map<String, int> rwaCatalogIdByCode = {
        for (final c in rwaCatalogList)
          if (c.errorId != null) c.code.trim().toLowerCase(): c.errorId!,
      };

      for (final entry in sortedSheetEntries) {
        final sheetName = entry.key;
        final year = entry.value;
        final table = decoder.tables[sheetName]!;

        if (table.maxRows < 10) continue;

        int einrichtungHeaderRow = -1;
        for (int r = 0; r < table.maxRows; r++) {
          final rCells = table.rows[r];
          if (rCells.isNotEmpty &&
              rCells[0]?.toString().trim() == 'Einrichtung') {
            einrichtungHeaderRow = r;
            break;
          }
        }

        if (einrichtungHeaderRow == -1) {
          warnings
              .add('Blatt "$sheetName": Keine "Einrichtung"-Tabelle gefunden.');
          continue;
        }

        // 1. Parse Object Address & System Properties (rows 0 to einrichtungHeaderRow - 1)
        String objectAddress = '';
        final propMap = <String, List<String>>{};
        String currentKey = '';

        for (int r = 0; r < einrichtungHeaderRow; r++) {
          final rCells = table.rows[r];
          final col0 =
              rCells.isNotEmpty ? rCells[0]?.toString().trim() ?? '' : '';
          final col1 =
              rCells.length > 1 ? rCells[1]?.toString().trim() ?? '' : '';

          if (col0 == 'Objekt:' || col0 == 'Objekt') {
            if (col1.isNotEmpty) objectAddress = col1;
          } else if (col0.isNotEmpty) {
            currentKey = col0;
            propMap.putIfAbsent(currentKey, () => []);
            if (col1.isNotEmpty) propMap[currentKey]!.add(col1);
          } else if (col0.isEmpty && col1.isNotEmpty && currentKey.isNotEmpty) {
            // Multiline value for current property (e.g. CO2 bottle specifications)
            propMap[currentKey]!.add(col1);
          }
        }

        // If projectNumber wasn't in filename, check if address has it or generate default
        if (projectNumber.isEmpty) {
          final match = projRegExp.firstMatch(objectAddress);
          if (match != null) {
            projectNumber = match.group(1)!.toUpperCase();
          } else {
            projectNumber = 'P-RWA';
          }
        }

        // Parse specific fields (stripping '-' export placeholders so they don't pollute master data/options)
        String systemType =
            _cleanRwaProp(_getJoinedProp(propMap, 'RWA-System:'));
        if (systemType.isEmpty) {
          systemType = _cleanRwaProp(_getJoinedProp(propMap, 'RWA-System'));
        }
        if (systemType.isEmpty) systemType = 'elektromotorisch';

        String building = _cleanRwaProp(_getJoinedProp(propMap, 'Gebäude:'));
        if (building.isEmpty) {
          building = _cleanRwaProp(_getJoinedProp(propMap, 'Gebäude'));
        }
        String floor = _cleanRwaProp(_getJoinedProp(propMap, 'Geschoss:'));
        if (floor.isEmpty) {
          floor = _cleanRwaProp(_getJoinedProp(propMap, 'Geschoss'));
        }
        String room = _cleanRwaProp(_getJoinedProp(propMap, 'Raum:'));
        if (room.isEmpty) {
          room = _cleanRwaProp(_getJoinedProp(propMap, 'Raum'));
        }

        // Handle exported 2-line Objekt cell ("Address\nGebäude | Geschoss | Raum") cleanly for roundtrip fidelity
        if (objectAddress.contains('\n')) {
          final objLines = objectAddress
              .split(RegExp(r'\r?\n'))
              .map((l) => l.trim())
              .where((l) => l.isNotEmpty)
              .toList();
          if (objLines.length >= 2 && objLines.last.contains('|')) {
            final pipeParts = objLines.last
                .split('|')
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .toList();
            if (pipeParts.isNotEmpty) {
              objectAddress =
                  objLines.sublist(0, objLines.length - 1).join('\n');
              for (final part in pipeParts) {
                final pLower = part.toLowerCase();
                if (building.isEmpty &&
                    (pLower.startsWith('gebäude') ||
                        pLower.startsWith('haus'))) {
                  building = part;
                } else if (floor.isEmpty &&
                    RegExp(r'^(\d+\.?\s*(?:og|ug)|eg|ug|kg|dg|dach)$',
                            caseSensitive: false)
                        .hasMatch(part)) {
                  floor = part;
                } else if (room.isEmpty) {
                  room = part;
                }
              }
            }
          }
        }

        // If building is in objectAddress (e.g. 'PAE-Labor, Gebäude "G" - Anlage 1 - M-PIC-Ost\nHohe-Schar-Str. 36, 21107 Hamburg')
        if (building.isEmpty) {
          final bMatch = RegExp(r'Gebäude\s+["\x27]?([A-Za-z0-9]+)["\x27]?',
                  caseSensitive: false)
              .firstMatch(objectAddress);
          if (bMatch != null) {
            building = 'Gebäude ${bMatch.group(1)}';
          } else {
            final fMatch =
                RegExp(r'Gebäude\s+([A-Za-z0-9]+)', caseSensitive: false)
                    .firstMatch(fileName);
            if (fMatch != null) building = 'Gebäude ${fMatch.group(1)}';
          }
        }

        if (room.isEmpty) {
          final rMatch = RegExp(r'Anlage[ \t]+\d+?[ \t]*-[ \t]*([^\n\r]+)',
                  caseSensitive: false)
              .firstMatch(objectAddress);
          if (rMatch != null) room = rMatch.group(1)!.trim();
        }

        String centralType =
            _cleanRwaProp(_getJoinedProp(propMap, 'Zentrale Fabrikat / Typ'));
        if (centralType.isEmpty) {
          centralType = _cleanRwaProp(_getJoinedProp(propMap, 'Zentrale Typ'));
        }
        if (centralType.isEmpty) {
          centralType = _cleanRwaProp(_getJoinedProp(propMap, 'Zentrale:'));
        }
        if (centralType.isEmpty) {
          centralType = _cleanRwaProp(_getJoinedProp(propMap, 'Zentrale'));
        }

        String fireButtonSpec =
            _cleanRwaProp(_getJoinedProp(propMap, 'Feuertaster'));
        if (fireButtonSpec.isEmpty) {
          fireButtonSpec =
              _cleanRwaProp(_getJoinedProp(propMap, 'Feuertaster:'));
        }

        String smokeDetectorSpec =
            _cleanRwaProp(_getJoinedProp(propMap, 'Rauch/Wärmemelder'));
        if (smokeDetectorSpec.isEmpty) {
          smokeDetectorSpec =
              _cleanRwaProp(_getJoinedProp(propMap, 'Rauch-/Wärmemelder'));
        }
        if (smokeDetectorSpec.isEmpty) {
          smokeDetectorSpec =
              _cleanRwaProp(_getJoinedProp(propMap, 'Rauchmelder'));
        }
        if (smokeDetectorSpec.isEmpty) {
          smokeDetectorSpec =
              _cleanRwaProp(_getJoinedProp(propMap, 'Rauch-/Wärmemelder:'));
        }

        String actuatorSpec =
            _cleanRwaProp(_getJoinedProp(propMap, 'Antriebe'));
        if (actuatorSpec.isEmpty) {
          actuatorSpec = _cleanRwaProp(_getJoinedProp(propMap, 'Antriebe:'));
        }

        String ventilationButtonSpec =
            _cleanRwaProp(_getJoinedProp(propMap, 'Lüftungstaster'));
        if (ventilationButtonSpec.isEmpty) {
          ventilationButtonSpec =
              _cleanRwaProp(_getJoinedProp(propMap, 'Lüftungstaster:'));
        }

        String emergencyPowerSpec =
            _cleanRwaProp(_getJoinedProp(propMap, 'Notstrombatterie'));
        if (emergencyPowerSpec.isEmpty) {
          emergencyPowerSpec =
              _cleanRwaProp(_getJoinedProp(propMap, 'Notstrombatterie:'));
        }

        String co2BottleSpec =
            _cleanRwaProp(_getJoinedProp(propMap, 'CO2- Flaschen'));
        if (co2BottleSpec.isEmpty) {
          co2BottleSpec =
              _cleanRwaProp(_getJoinedProp(propMap, 'CO2-Flaschen'));
        }
        if (co2BottleSpec.isEmpty) {
          co2BottleSpec =
              _cleanRwaProp(_getJoinedProp(propMap, 'CO2- Flaschen:'));
        }
        if (co2BottleSpec.isEmpty) {
          co2BottleSpec =
              _cleanRwaProp(_getJoinedProp(propMap, 'CO2-Flaschen:'));
        }

        String thermalBottleSpec =
            _cleanRwaProp(_getJoinedProp(propMap, 'Thermoflasche'));
        if (thermalBottleSpec.isEmpty) {
          thermalBottleSpec =
              _cleanRwaProp(_getJoinedProp(propMap, 'Thermoflasche:'));
        }

        String rwaFlapSpec =
            _cleanRwaProp(_getJoinedProp(propMap, 'RWA-Klappen'));
        if (rwaFlapSpec.isEmpty) {
          rwaFlapSpec = _cleanRwaProp(_getJoinedProp(propMap, 'RWA-Klappen:'));
        }

        String ventilationFlapSpec =
            _cleanRwaProp(_getJoinedProp(propMap, 'Lüftungsklappen'));
        if (ventilationFlapSpec.isEmpty) {
          ventilationFlapSpec =
              _cleanRwaProp(_getJoinedProp(propMap, 'Lüftungsklappen:'));
        }

        String damperSpec = _cleanRwaProp(_getJoinedProp(propMap, 'Dämpfer'));
        if (damperSpec.isEmpty) {
          damperSpec = _cleanRwaProp(_getJoinedProp(propMap, 'Dämpfer:'));
        }

        // Learn options into RwaOptionsService
        await _registerOptions(
          systemType: systemType,
          centralType: centralType,
          fireButtonSpec: fireButtonSpec,
          smokeDetectorSpec: smokeDetectorSpec,
          actuatorSpec: actuatorSpec,
          ventilationButtonSpec: ventilationButtonSpec,
          emergencyPowerSpec: emergencyPowerSpec,
          co2BottleSpec: co2BottleSpec,
          thermalBottleSpec: thermalBottleSpec,
          rwaFlapSpec: rwaFlapSpec,
          ventilationFlapSpec: ventilationFlapSpec,
          damperSpec: damperSpec,
        );

        final String sheetBuildingSection = BuildingSectionHelper.resolve(
          explicitSection: buildingSection,
          fileName: fileName,
          objectAddress: objectAddress.isNotEmpty ? objectAddress : building,
        );
        if (sheetBuildingSection.isNotEmpty) {
          latestBuildingSection = sheetBuildingSection;
        }

        // Resolve stable alias per sheet (supports multi-system workbooks like 2026_1, 2026_2)
        String sheetAlias = RwaSystem.generateAlias(
          projectNumber: projectNumber,
          objectAddress: objectAddress,
          building: building,
          floor: floor,
          room: room,
        );
        if (sheetAlias.isEmpty) {
          final suffixMatch = RegExp(r'_(\d+)$').firstMatch(sheetName.trim());
          sheetAlias = suffixMatch != null
              ? await DatabaseService.ensureUniqueRwaAlias(
                  '000000-${suffixMatch.group(1)}')
              : await DatabaseService.ensureUniqueRwaAlias('000000');
        }

        // For multi-system exports with identical location fields (e.g. 2026_1 & 2026_2 with same address),
        // append the sheet system index when another sheet of the SAME year already claimed sheetAlias.
        final sheetIdxMatch = RegExp(r'_(\d+)$').firstMatch(sheetName.trim());
        if (sheetIdxMatch != null &&
            systemsByAlias.containsKey(sheetAlias) &&
            sortedSheetEntries.where((e) => e.value == year).length > 1) {
          final idxNum = int.tryParse(sheetIdxMatch.group(1)!) ?? 1;
          if (idxNum > 1) {
            sheetAlias = '$sheetAlias-$idxNum';
          }
        }

        RwaSystem? sheetRwa = systemsByAlias[sheetAlias];
        int rwaSystemId;
        if (sheetRwa == null) {
          // Reuse existing RWA system if same stable alias already exists in Master DB
          // (preserves scanned physical barcode & links new inspections to same asset)
          final existingRwa =
              await DatabaseService.getRwaSystemByAlias(sheetAlias);
          if (existingRwa != null && existingRwa.id != null) {
            rwaSystemId = existingRwa.id!;
            sheetRwa = existingRwa.copyWith(
              objectAddress: objectAddress.isNotEmpty
                  ? objectAddress
                  : existingRwa.objectAddress,
              building: building.isNotEmpty ? building : existingRwa.building,
              floor: floor.isNotEmpty ? floor : existingRwa.floor,
              room: room.isNotEmpty ? room : existingRwa.room,
              systemType:
                  systemType.isNotEmpty ? systemType : existingRwa.systemType,
              centralType: centralType.isNotEmpty
                  ? centralType
                  : existingRwa.centralType,
              fireButtonSpec: fireButtonSpec.isNotEmpty
                  ? fireButtonSpec
                  : existingRwa.fireButtonSpec,
              smokeDetectorSpec: smokeDetectorSpec.isNotEmpty
                  ? smokeDetectorSpec
                  : existingRwa.smokeDetectorSpec,
              actuatorSpec: actuatorSpec.isNotEmpty
                  ? actuatorSpec
                  : existingRwa.actuatorSpec,
              ventilationButtonSpec: ventilationButtonSpec.isNotEmpty
                  ? ventilationButtonSpec
                  : existingRwa.ventilationButtonSpec,
              emergencyPowerSpec: emergencyPowerSpec.isNotEmpty
                  ? emergencyPowerSpec
                  : existingRwa.emergencyPowerSpec,
              co2BottleSpec: co2BottleSpec.isNotEmpty
                  ? co2BottleSpec
                  : existingRwa.co2BottleSpec,
              thermalBottleSpec: thermalBottleSpec.isNotEmpty
                  ? thermalBottleSpec
                  : existingRwa.thermalBottleSpec,
              rwaFlapSpec: rwaFlapSpec.isNotEmpty
                  ? rwaFlapSpec
                  : existingRwa.rwaFlapSpec,
              ventilationFlapSpec: ventilationFlapSpec.isNotEmpty
                  ? ventilationFlapSpec
                  : existingRwa.ventilationFlapSpec,
              damperSpec:
                  damperSpec.isNotEmpty ? damperSpec : existingRwa.damperSpec,
            );
            await DatabaseService.updateRwaSystem(sheetRwa);
            touchedSystemIds.add(rwaSystemId);
            systemsByAlias[sheetAlias] = sheetRwa;
            logs.add(
                'Bestehende RWA-Anlage wiederverwendet (ID: $rwaSystemId, Alias: "${sheetRwa.displayAlias}", Projekt: $projectNumber)');
          } else {
            final initialRwa = RwaSystem(
              projectNumber: projectNumber,
              systemAlias: sheetAlias,
              provisionalAlias: sheetAlias,
              systemType: systemType,
              objectAddress: objectAddress,
              building: building,
              floor: floor,
              room: room,
              centralType: centralType,
              fireButtonSpec: fireButtonSpec,
              smokeDetectorSpec: smokeDetectorSpec,
              actuatorSpec: actuatorSpec,
              ventilationButtonSpec: ventilationButtonSpec,
              emergencyPowerSpec: emergencyPowerSpec,
              co2BottleSpec: co2BottleSpec,
              thermalBottleSpec: thermalBottleSpec,
              rwaFlapSpec: rwaFlapSpec,
              ventilationFlapSpec: ventilationFlapSpec,
              damperSpec: damperSpec,
              systemFunctionOK: true,
            );

            rwaSystemId = await DatabaseService.insertRwaSystem(initialRwa);
            sheetRwa = initialRwa.copyWith(id: rwaSystemId);
            touchedSystemIds.add(rwaSystemId);
            newSystemIds.add(rwaSystemId);
            systemsByAlias[sheetAlias] = sheetRwa;
            logs.add(
                'RWA-Anlage angelegt (ID: $rwaSystemId, Alias: "$sheetAlias", Projekt: $projectNumber)');
          }
        } else {
          rwaSystemId = sheetRwa.id!;
          // Update specs from subsequent (chronologically newer) sheets including objectAddress & systemType
          sheetRwa = sheetRwa.copyWith(
            objectAddress: objectAddress.isNotEmpty
                ? objectAddress
                : sheetRwa.objectAddress,
            systemType:
                systemType.isNotEmpty ? systemType : sheetRwa.systemType,
            building: building.isNotEmpty ? building : sheetRwa.building,
            floor: floor.isNotEmpty ? floor : sheetRwa.floor,
            room: room.isNotEmpty ? room : sheetRwa.room,
            centralType:
                centralType.isNotEmpty ? centralType : sheetRwa.centralType,
            fireButtonSpec: fireButtonSpec.isNotEmpty
                ? fireButtonSpec
                : sheetRwa.fireButtonSpec,
            smokeDetectorSpec: smokeDetectorSpec.isNotEmpty
                ? smokeDetectorSpec
                : sheetRwa.smokeDetectorSpec,
            actuatorSpec:
                actuatorSpec.isNotEmpty ? actuatorSpec : sheetRwa.actuatorSpec,
            ventilationButtonSpec: ventilationButtonSpec.isNotEmpty
                ? ventilationButtonSpec
                : sheetRwa.ventilationButtonSpec,
            emergencyPowerSpec: emergencyPowerSpec.isNotEmpty
                ? emergencyPowerSpec
                : sheetRwa.emergencyPowerSpec,
            co2BottleSpec: co2BottleSpec.isNotEmpty
                ? co2BottleSpec
                : sheetRwa.co2BottleSpec,
            thermalBottleSpec: thermalBottleSpec.isNotEmpty
                ? thermalBottleSpec
                : sheetRwa.thermalBottleSpec,
            rwaFlapSpec:
                rwaFlapSpec.isNotEmpty ? rwaFlapSpec : sheetRwa.rwaFlapSpec,
            ventilationFlapSpec: ventilationFlapSpec.isNotEmpty
                ? ventilationFlapSpec
                : sheetRwa.ventilationFlapSpec,
            damperSpec:
                damperSpec.isNotEmpty ? damperSpec : sheetRwa.damperSpec,
          );
          await DatabaseService.updateRwaSystem(sheetRwa);
          touchedSystemIds.add(rwaSystemId);
          systemsByAlias[sheetAlias] = sheetRwa;
        }

        // 2. Parse Bottom Metadata: Prüfdatum & Monteur
        DateTime inspectionDate = DateTime(year, 1, 1);
        String technician = 'Unbekannt';

        for (int r = einrichtungHeaderRow + 1; r < table.maxRows; r++) {
          final rCells = table.rows[r];
          final col0 =
              rCells.isNotEmpty ? rCells[0]?.toString().trim() ?? '' : '';

          if (col0.toLowerCase().startsWith('prüfdatum')) {
            if (r + 1 < table.maxRows) {
              final nextR = table.rows[r + 1];
              final dStr =
                  nextR.isNotEmpty ? nextR[0]?.toString().trim() ?? '' : '';
              final parsedD = _parseDate(dStr, year);
              if (parsedD != null) inspectionDate = parsedD;

              final mStr =
                  nextR.length > 1 ? nextR[1]?.toString().trim() ?? '' : '';
              if (mStr.isNotEmpty) technician = mStr;
            }
            break;
          }
        }

        // 3. Idempotently find or create Inspection Header record
        // Never put the technician name in `clientName` — technician belongs in `inspectorName`!
        String resolvedClientName = _getJoinedProp(propMap, 'Kunde:');
        if (resolvedClientName.isEmpty) {
          resolvedClientName = _getJoinedProp(propMap, 'Kunde');
        }
        if (resolvedClientName.isEmpty) {
          resolvedClientName = _getJoinedProp(propMap, 'Auftraggeber:');
        }
        if (resolvedClientName.isEmpty) {
          resolvedClientName = _getJoinedProp(propMap, 'Auftraggeber');
        }
        if (resolvedClientName.isEmpty) {
          resolvedClientName = _getJoinedProp(propMap, 'Eigentümer:');
        }
        if (resolvedClientName.isEmpty) {
          resolvedClientName = _getJoinedProp(propMap, 'Eigentümer');
        }
        if (resolvedClientName.isEmpty) {
          resolvedClientName =
              objectAddress.isNotEmpty ? objectAddress : 'Unbekannt';
        }

        final dateStr =
            '${inspectionDate.year.toString().padLeft(4, '0')}-${inspectionDate.month.toString().padLeft(2, '0')}-${inspectionDate.day.toString().padLeft(2, '0')}';
        final normalizedSection =
            BuildingSectionHelper.normalize(sheetBuildingSection);
        final inspectionData = {
          'projectNumber': projectNumber,
          'jobNumber': resolvedJobNumber,
          'clientName': resolvedClientName,
          'inspectorName': technician,
          'objectAddress': objectAddress,
          'buildingSection': normalizedSection,
          'date': dateStr,
          'orderType': 'Wartung',
          'assetType': 'rwa',
        };

        List<Map<String, dynamic>> existingInspRows = [];
        if (resolvedJobNumber.trim().isNotEmpty) {
          existingInspRows = await db.query(
            'inspections',
            columns: ['inspectionId', 'orderType'],
            where:
                "LOWER(TRIM(jobNumber)) = LOWER(?) AND LOWER(TRIM(COALESCE(buildingSection, ''))) = LOWER(?) AND date = ? AND LOWER(COALESCE(assetType, 'door')) = 'rwa'",
            whereArgs: [resolvedJobNumber.trim(), normalizedSection, dateStr],
            limit: 1,
          );
        } else if (objectAddress.trim().isNotEmpty) {
          existingInspRows = await db.query(
            'inspections',
            columns: ['inspectionId', 'orderType'],
            where:
                "LOWER(TRIM(objectAddress)) = LOWER(?) AND LOWER(TRIM(COALESCE(buildingSection, ''))) = LOWER(?) AND date = ? AND LOWER(COALESCE(assetType, 'door')) = 'rwa'",
            whereArgs: [objectAddress.trim(), normalizedSection, dateStr],
            limit: 1,
          );
        }

        int inspectionId;
        if (existingInspRows.isNotEmpty) {
          inspectionId = existingInspRows.first['inspectionId'] as int;
          final existingOrderType =
              existingInspRows.first['orderType']?.toString().trim() ?? '';
          final updateInspData = Map<String, dynamic>.from(inspectionData);
          // Preserve existing orderType (e.g. 'Reparatur' / 'Erledigt') on re-import
          if (existingOrderType.isNotEmpty) {
            updateInspData['orderType'] = existingOrderType;
          }
          await db.update(
            'inspections',
            updateInspData,
            where: 'inspectionId = ?',
            whereArgs: [inspectionId],
          );
        } else {
          inspectionId = await DatabaseService.insertInspection(inspectionData);
          inspectionsCreated++;
        }
        if (resolvedClientName.isNotEmpty)
          latestClientName = resolvedClientName;
        if (objectAddress.isNotEmpty) latestObjectAddress = objectAddress;
        latestInspectionDate = dateStr;

        // 4 & 5. Parse 12 Einrichtung settings & Anmerkungen and persist atomically per sheet
        bool anyDefectFound = false;
        final List<RwaInspectionSetting> sheetSettings = [];
        final List<Map<String, dynamic>> parsedDefects = [];

        for (int r = einrichtungHeaderRow + 1; r < table.maxRows; r++) {
          final rCells = table.rows[r];
          final col0 =
              rCells.isNotEmpty ? rCells[0]?.toString().trim() ?? '' : '';
          final col1 =
              rCells.length > 1 ? rCells[1]?.toString().trim() ?? '' : '';
          final col2 =
              rCells.length > 2 ? rCells[2]?.toString().trim() ?? '' : '';

          if (col0.toLowerCase().startsWith('prüfdatum')) break;
          if (col0.isEmpty) continue;

          final rawResult = col1;
          final normalized = normalizeResult(rawResult);
          final annotation = (col2 == '---' || col2 == '-') ? '' : col2;

          sheetSettings.add(RwaInspectionSetting(
            inspectionRwaId: 0,
            settingName: col0,
            result: normalized,
            rawResult: rawResult,
            annotation: annotation,
          ));
          settingsEvaluated++;

          // Check if this is a defect either via result == 'DEFECT' or defect keywords in annotation
          final isDefectByResult = normalized == 'DEFECT';
          final isDefectByText = isDefectAnnotation(annotation);

          if (isDefectByResult || isDefectByText) {
            anyDefectFound = true;
            final defectText = annotation.isNotEmpty
                ? annotation
                : 'Mangel bei Überprüfung von "$col0" festgestellt.';
            final errorCode = matchCatalogCode(col0, defectText);
            parsedDefects.add({
              'settingName': col0,
              'errorCode': errorCode,
              'errorId': rwaCatalogIdByCode[errorCode.toLowerCase()],
              'notes': defectText,
            });
          }
        }

        await db.transaction((txn) async {
          final existingJuncRows = await txn.query(
            'inspection_rwa',
            columns: ['id'],
            where: 'inspectionId = ? AND rwaSystemId = ?',
            whereArgs: [inspectionId, rwaSystemId],
            limit: 1,
          );
          int inspectionRwaId;
          final junctionStatus = anyDefectFound ? 'Defects' : 'Completed';
          if (existingJuncRows.isNotEmpty) {
            inspectionRwaId = existingJuncRows.first['id'] as int;
            await txn.update(
              'inspection_rwa',
              {
                'status': junctionStatus,
                'notes': 'Importiert aus Arbeitsblatt "$sheetName"',
              },
              where: 'id = ?',
              whereArgs: [inspectionRwaId],
            );
          } else {
            final inspectionRwa = InspectionRwa(
              inspectionId: inspectionId,
              rwaSystemId: rwaSystemId,
              status: junctionStatus,
              notes: 'Importiert aus Arbeitsblatt "$sheetName"',
            );
            final jMap = inspectionRwa.toMap()..remove('id');
            inspectionRwaId = await txn.insert(
              'inspection_rwa',
              jMap,
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }

          if (sheetSettings.isNotEmpty) {
            await txn.delete(
              'inspection_rwa_settings',
              where: 'inspectionRwaId = ?',
              whereArgs: [inspectionRwaId],
            );
            for (final s in sheetSettings) {
              final sMap = s.copyWith(inspectionRwaId: inspectionRwaId).toMap()
                ..remove('id');
              await txn.insert(
                'inspection_rwa_settings',
                sMap,
                conflictAlgorithm: ConflictAlgorithm.replace,
              );
            }
          }

          for (final def in parsedDefects) {
            final settingName = def['settingName'] as String;
            final errorCode = def['errorCode'] as String;
            final errorId = def['errorId'] as int?;
            final defectText = def['notes'] as String;

            final existingRwaErr = await txn.query(
              'inspection_rwa_errors',
              columns: ['id', 'resolutionStatus', 'attachments'],
              where:
                  'inspectionRwaId = ? AND settingName = ? AND errorCode = ?',
              whereArgs: [inspectionRwaId, settingName, errorCode],
              limit: 1,
            );
            if (existingRwaErr.isNotEmpty) {
              final existingRow = existingRwaErr.first;
              final existingStatus =
                  existingRow['resolutionStatus']?.toString() ?? 'Open';
              final existingAtts = existingRow['attachments']?.toString();
              final updateMap = <String, dynamic>{
                'errorId': errorId,
                'quantity': 1,
                'severity': 'medium',
                'notes': defectText,
                'resolutionStatus': ErrorStatusHelper.isResolved(existingStatus)
                    ? existingStatus
                    : 'Open',
              };
              if (existingAtts != null && existingAtts.isNotEmpty) {
                updateMap['attachments'] = existingAtts;
              }
              await txn.update(
                'inspection_rwa_errors',
                updateMap,
                where: 'id = ?',
                whereArgs: [existingRow['id']],
              );
            } else {
              final rwaError = InspectionRwaError(
                inspectionRwaId: inspectionRwaId,
                settingName: settingName,
                errorId: errorId,
                errorCode: errorCode,
                quantity: 1,
                severity: 'medium',
                notes: defectText,
                resolutionStatus: 'Open',
              );
              final errMap = rwaError.toMap()..remove('id');
              await txn.insert(
                'inspection_rwa_errors',
                errMap,
                conflictAlgorithm: ConflictAlgorithm.replace,
              );
            }
            errorsLinked++;
            errorsBySystemId[rwaSystemId] =
                (errorsBySystemId[rwaSystemId] ?? 0) + 1;
          }

          // Compute systemFunctionOK from the chronologically latest sheet (oldest -> newest)
          sheetRwa = sheetRwa!.copyWith(systemFunctionOK: !anyDefectFound);
          final rwaUpdateMap = sheetRwa!.toMap()..remove('id');
          await txn.update(
            'rwa_systems',
            rwaUpdateMap,
            where: 'id = ?',
            whereArgs: [rwaSystemId],
          );
        });

        systemsByAlias[sheetAlias] = sheetRwa!;
        sheetsProcessed++;
        logs.add(
            'Blatt "$sheetName" verarbeitet: Auftrag "$resolvedJobNumber", Datum $dateStr, Monteur "$technician".');
      }

      rwaSystemsImported = touchedSystemIds.length;

      final List<DoorChangeItem> doorChanges = [];
      for (final sys in systemsByAlias.values) {
        final locationParts = [
          if (sys.building.isNotEmpty) sys.building,
          if (sys.floor.isNotEmpty) sys.floor,
          if (sys.room.isNotEmpty) sys.room,
        ];
        final locationStr = locationParts.join(' / ');
        final sysId = sys.id ?? -1;
        doorChanges.add(DoorChangeItem(
          doorAlias: sys.displayAlias,
          doorNumber: sys.displayAlias,
          roomDesignation: locationStr.isNotEmpty
              ? locationStr
              : 'RWA-Anlage ($projectNumber)',
          floor: sys.floor,
          changeType: newSystemIds.contains(sysId) ? 'new' : 'updated',
          status: sys.systemFunctionOK ? 'Geprüft' : 'Mängel',
          errorCount: errorsBySystemId[sysId] ?? 0,
          assetType: 'rwa',
        ));
      }

      logs.add(
          'Import abgeschlossen: $sheetsProcessed Blätter, $rwaSystemsImported Anlage(n), $inspectionsCreated Prüfungen, $settingsEvaluated Einstellungen, $errorsLinked Mängel.');

      return RwaImportResult(
        sheetsProcessed: sheetsProcessed,
        rwaSystemsImported: rwaSystemsImported,
        inspectionsCreated: inspectionsCreated,
        settingsEvaluated: settingsEvaluated,
        errorsLinked: errorsLinked,
        jobNumber: resolvedJobNumber,
        clientName: latestClientName,
        objectAddress: latestObjectAddress,
        buildingSection: latestBuildingSection,
        inspectionDate: latestInspectionDate,
        warnings: warnings,
        logs: logs,
        doorChanges: doorChanges,
      );
    } finally {
      if (tempXlsx != null && await tempXlsx.exists()) {
        try {
          await tempXlsx.delete();
        } catch (_) {}
      }
    }
  }

  /// Batch import all RWA excel files in a directory
  static Future<List<RwaImportResult>> importDirectory(Directory dir) async {
    final results = <RwaImportResult>[];
    final files = dir.listSync().whereType<File>().where((f) {
      final ext = p.extension(f.path).toLowerCase();
      return ext == '.xlsx' || ext == '.xlsm';
    }).toList();

    for (final file in files) {
      final res = await importFromFile(file);
      results.add(res);
    }
    return results;
  }

  static String _cleanRwaProp(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty ||
        trimmed == '-' ||
        trimmed == '--' ||
        trimmed == '---' ||
        trimmed == '/') {
      return '';
    }
    return trimmed;
  }

  static String _getJoinedProp(Map<String, List<String>> map, String key) {
    if (!map.containsKey(key) || map[key]!.isEmpty) return '';
    return map[key]!.join(', ');
  }

  static DateTime? _parseDate(String raw, int fallbackYear) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return DateTime(fallbackYear, 1, 1);

    // 1. Try ISO-8601 native Excel date cell (e.g. "2026-03-15T00:00:00.000" or "2026-03-15")
    final isoParsed = DateTime.tryParse(trimmed);
    if (isoParsed != null) {
      return DateTime(isoParsed.year, isoParsed.month, isoParsed.day);
    }

    // 2. German patterns like DD.MM.YYYY or DD.MM.YY
    final dotPattern = RegExp(r'(\d{1,2})\.(\d{1,2})\.(\d{2,4})');
    final match = dotPattern.firstMatch(trimmed);
    if (match != null) {
      final day = int.parse(match.group(1)!);
      final month = int.parse(match.group(2)!);
      var yr = int.parse(match.group(3)!);
      if (yr < 100) yr += 2000;
      return DateTime(yr, month, day);
    }
    return DateTime(fallbackYear, 1, 1);
  }

  static Future<void> _registerOptions({
    required String systemType,
    required String centralType,
    required String fireButtonSpec,
    required String smokeDetectorSpec,
    required String actuatorSpec,
    required String ventilationButtonSpec,
    required String emergencyPowerSpec,
    required String co2BottleSpec,
    required String thermalBottleSpec,
    required String rwaFlapSpec,
    required String ventilationFlapSpec,
    required String damperSpec,
  }) async {
    Future<void> reg(String key, String raw) async {
      final clean = _cleanRwaProp(raw);
      if (clean.isNotEmpty) {
        await RwaOptionsService.addCustomOption(key, clean);
      }
    }

    await reg('systemType', systemType);
    await reg('centralType', centralType);
    await reg('fireButton', fireButtonSpec);
    await reg('smokeDetector', smokeDetectorSpec);
    await reg('actuator', actuatorSpec);
    await reg('ventilationButton', ventilationButtonSpec);
    await reg('emergencyPower', emergencyPowerSpec);
    await reg('co2Bottles', co2BottleSpec);
    await reg('thermalBottle', thermalBottleSpec);
    await reg('rwaFlaps', rwaFlapSpec);
    await reg('ventilationFlaps', ventilationFlapSpec);
    await reg('dampers', damperSpec);
  }
}
