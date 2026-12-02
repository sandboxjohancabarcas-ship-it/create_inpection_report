import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:spreadsheet_decoder/spreadsheet_decoder.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/gate_options_service.dart';

/// Information about a historical sheet whose object address differs from
/// the workbook's newest/primary sheet (e.g., leftover template sheets).
class GateMismatchedSheetInfo {
  final String fileName;
  final String sheetName;
  final int sheetYear;
  final String sheetObjectAddress;
  final String primarySheetName;
  final String primaryObjectAddress;

  const GateMismatchedSheetInfo({
    required this.fileName,
    required this.sheetName,
    required this.sheetYear,
    required this.sheetObjectAddress,
    required this.primarySheetName,
    required this.primaryObjectAddress,
  });
}

class GateImportResult {
  final int sheetsProcessed;
  final int gateSystemsImported;
  final int inspectionsCreated;
  final int settingsEvaluated;
  final int errorsLinked;
  final String jobNumber;
  final String clientName;
  final String objectAddress;
  final String inspectionDate;
  final List<String> warnings;
  final List<String> logs;
  final List<DoorChangeItem> doorChanges;

  GateImportResult({
    required this.sheetsProcessed,
    required this.gateSystemsImported,
    required this.inspectionsCreated,
    required this.settingsEvaluated,
    required this.errorsLinked,
    this.jobNumber = '',
    this.clientName = '',
    this.objectAddress = '',
    this.inspectionDate = '',
    required this.warnings,
    required this.logs,
    this.doorChanges = const [],
  });
}

class GateExcelImporter {
  /// Strictly extracts the job number (Auftragsnummer) from a Gate Excel file name.
  /// Matches German standard format: e.g., 25-12904-AB or 26-15448.
  static String extractJobNumberFromFileName(String fileName) {
    final jobMatch = RegExp(
            r'(?:^|[^0-9A-Za-z])(\d{2}-\d{4,5}(?:-[A-Za-z0-9]+)?)(?=[^0-9A-Za-z-]|$)')
        .firstMatch(fileName);
    return jobMatch != null ? jobMatch.group(1)! : '';
  }

  /// Detects whether an already-decoded Excel workbook is a Tore (Gate) inspection file.
  static bool isGateWorkbook(String fileName, SpreadsheetDecoder decoder) {
    final lowerName = fileName.toLowerCase();
    if (lowerName.contains('schiebetor') ||
        lowerName.contains('rolltor') ||
        lowerName.contains('rollgittertor') ||
        lowerName.contains('sektionaltor') ||
        lowerName.contains('toranlage')) {
      return true;
    }

    for (final sName in decoder.tables.keys) {
      final table = decoder.tables[sName]!;
      bool hasEinrichtung = false;
      bool hasGateMarker = false;
      bool hasRwaMarker = false;

      final maxR = table.maxRows < 38 ? table.maxRows : 38;
      for (int r = 0; r < maxR; r++) {
        final row = table.rows[r];
        for (final cell in row) {
          final str = cell?.toString().trim().toLowerCase() ?? '';
          if (str.isEmpty) continue;
          if (str.contains('rwa-system')) {
            hasRwaMarker = true;
          }
          if (str == 'einrichtung') {
            hasEinrichtung = true;
          }
          if (str.contains('reinigung der toranlagen') ||
              str.contains('torblatt auf beschädigung') ||
              str.contains('kühlraumschiebetor') ||
              str.contains('schiebetor') ||
              str.contains('rolltor') ||
              str.contains('sektionaltor') ||
              str.contains('sektionen / flügel') ||
              str.contains('sektionen, füllung') ||
              str.contains('lamellen, profile, gitter') ||
              str.contains('torsionsfederwelle') ||
              str.contains('wickelwelle, lagerung') ||
              str.contains('kraftmessung') && str.contains('asr') ||
              str.contains('hersteller / typ / baujahr / herstell-nr')) {
            hasGateMarker = true;
          }
        }
      }

      if (!hasRwaMarker && hasEinrichtung && hasGateMarker) {
        return true;
      }
    }
    return false;
  }

  /// Detects the canonical gate template type (`schiebetor`, `rolltor`, `sektionaltor`)
  /// from sheet content and filename.
  static String detectTemplateType(
      String fileName, SpreadsheetTable table) {
    final lowerName = fileName.toLowerCase();

    final maxR = table.maxRows < 35 ? table.maxRows : 35;
    for (int r = 0; r < maxR; r++) {
      final row = table.rows[r];
      final col0 = row.isNotEmpty ? (row[0]?.toString().trim().toLowerCase() ?? '') : '';
      final col1 = row.length > 1 ? (row[1]?.toString().trim().toLowerCase() ?? '') : '';
      final col2 = row.length > 2 ? (row[2]?.toString().trim().toLowerCase() ?? '') : '';
      final combined = '$col0 $col1 $col2';

      if (col0 == 'sektionen / flügel' ||
          col0 == 'sektionen, füllung' ||
          col0.contains('torsionsfederwelle') ||
          col0 == 'daten:') {
        return GateSystem.templateSektionaltor;
      }
      if (col0 == 'lamellen, profile, gitter' ||
          col0.contains('wickelwelle, lagerung') ||
          col0.contains('sturmhaken, sturmrollen')) {
        return GateSystem.templateRolltor;
      }
      if (col0 == 'reinigung der toranlagen' ||
          col0.contains('torblatt auf beschädigung') ||
          col0.contains('laufflächen in der lauff') ||
          col0.contains('laufflächen in der laufschiene') ||
          combined.contains('schiebetor')) {
        return GateSystem.templateSchiebetor;
      }
    }

    if (lowerName.contains('sektionaltor')) {
      return GateSystem.templateSektionaltor;
    }
    if (lowerName.contains('rolltor') || lowerName.contains('rollgitter')) {
      return GateSystem.templateRolltor;
    }
    return GateSystem.templateSchiebetor;
  }

  /// Normalizes raw Excel result strings into the 4 canonical Tore statuses:
  /// `OK`, `DEFECT`, `NOT_PRESENT`, `NOT_REQUIRED` (or empty if blank).
  static String normalizeResult(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final lower = trimmed.toLowerCase();

    // Not required / nicht einstellbar (n.e. / n.e)
    if (lower == 'n.e' ||
        lower == 'n.e.' ||
        lower == 'ne' ||
        lower.contains('nicht erforderlich') ||
        lower.contains('nicht einstellbar')) {
      return GateInspectionSetting.resultNotRequired;
    }

    // Not present (n.v. / n.v)
    if (lower == 'n.v' ||
        lower == 'n.v.' ||
        lower == 'nv' ||
        lower == '---' ||
        lower == '--' ||
        lower == '-' ||
        lower == '/' ||
        lower.contains('nicht vorhanden') ||
        lower == 'n.a.') {
      return GateInspectionSetting.resultNotPresent;
    }

    // Defect (X / x)
    if (lower == 'x' ||
        lower.contains('mangel') ||
        lower.contains('defekt') ||
        lower.contains('nein') ||
        lower.contains('fehler')) {
      return GateInspectionSetting.resultDefect;
    }

    // OK (i.O. / I.O / i.o. / i.o / √)
    if (lower == 'i.o.' ||
        lower == 'i.o' ||
        lower == 'io' ||
        lower == 'ok' ||
        lower == 'o.k.' ||
        lower == 'ja' ||
        trimmed == '√' ||
        trimmed == '✓' ||
        lower.contains('keine mängel') ||
        lower.contains('in ordnung')) {
      return GateInspectionSetting.resultOk;
    }

    return GateInspectionSetting.resultOk;
  }

  /// Checks whether a row represents the specific borderline case:
  /// `Totmannsteuerung` marked `x` with note strictly `"Automatik"`.
  /// Per user decision, this is an ordinary technical remark (not a defect).
  static bool isOrdinaryAutomatikTotmannRemark(
      String settingName, String annotation) {
    final sLower = settingName.trim().toLowerCase();
    final aLower = annotation.trim().toLowerCase();
    return sLower.contains('totmann') && aLower == 'automatik';
  }

  /// Classifies whether an annotation text describes a genuine technical defect
  /// rather than an ordinary informational/equipment remark.
  static bool isDefectAnnotation(String text, {String settingName = ''}) {
    final trimmed = text.trim();
    if (trimmed.isEmpty || trimmed == '---' || trimmed == '-') {
      return false;
    }

    if (isOrdinaryAutomatikTotmannRemark(settingName, trimmed)) {
      return false;
    }

    final lower = trimmed.toLowerCase();

    // Known ordinary technical / equipment / measurement annotations
    const ordinaryExact = {
      'zahnriemen',
      'automatik',
      'gurtband',
      '3d lichtvorhang',
      'energiekette',
      'wellenantrieb',
      'tandemrollen',
      'gefettet',
      'kein spiralkabel',
      'keine druckleiste vorhanden',
      'federpaket mit gurtband in seitenprofilen',
    };
    if (ordinaryExact.contains(lower)) return false;

    // Force measurement protocol values (e.g. "Li . 14,9 Mi. 15.0 Re. 15.1 Zeit 0,75")
    if (lower.contains('zeit') &&
        (lower.contains('li') || lower.contains('mi') || lower.contains('re'))) {
      return false;
    }

    const defectKeywords = [
      'nicht auffindbar',
      'keine steuerung',
      'schleifgeräusch',
      'verrostet',
      'rost',
      'durchrostung',
      'korrosion',
      'korosion',
      'lose',
      'silikon',
      'liegt offen',
      'beschädigt',
      'gerissen',
      'abgerissen',
      'keine ls',
      'keine lichtschranke',
      'nur über kupplung',
      'nicht vollständig einsehbar',
      'ohne überwachung',
      'keine überwachung',
      'provisorium',
      'endlage zu hoch',
      'endlage zu tief',
      'verbeult',
      'schließt nicht',
      'öffnet nicht',
      'nicht zu testen',
      'kein stop',
      'läuft weiter',
      'verändert',
      'manipul',
      'selbsttätig wieder auf',
      'kein totmann',
      'defekt',
      'störung',
      'ausfall',
      'fehlt',
      'fehlend',
      'undicht',
      'klemmt',
      'schwergängig',
      'blockiert',
      'mangel',
      'tauschen',
      'erneuern',
      'nicht möglich',
    ];

    for (final kw in defectKeywords) {
      if (lower.contains(kw)) return true;
    }
    return false;
  }

  /// Matches a setting name and defect annotation to one of the 25 consolidated
  /// `TOR-*` catalog codes in `gate_error_catalog.json`.
  static String matchCatalogCode(String settingName, String annotation) {
    final s = settingName.toLowerCase();
    final t = annotation.toLowerCase();

    // 1. Steuerung / Elektrik / Not-Aus (check specific high-priority patterns first)
    if (t.contains('provisorium') || t.contains('blech an kette')) {
      return 'TOR-EL-003';
    }
    if (t.contains('nicht auffindbar') || t.contains('keine steuerung')) {
      return 'TOR-ST-001';
    }
    if (t.contains('kein stop') || t.contains('läuft weiter in auf')) {
      return 'TOR-EL-004';
    }
    if (t.contains('selbsttätig wieder auf') ||
        (s.contains('notabschaltung') && t.contains('not-aus'))) {
      return 'TOR-ST-003';
    }
    if (t.contains('kein totmann') ||
        (s.contains('totmann') && t.contains('verändert'))) {
      return 'TOR-ST-004';
    }
    if (t.contains('relais verändert') ||
        (t.contains('steuerautomatik') && t.contains('verändert'))) {
      return 'TOR-ST-002';
    }
    if (t.contains('endlage')) {
      return 'TOR-ST-005';
    }
    if (t.contains('manipulation') && s.contains('kraftmessung')) {
      return 'TOR-SI-006';
    }
    if (t.contains('zuleitung liegt offen') ||
        (s.contains('kabel') && t.contains('offen'))) {
      return 'TOR-EL-002';
    }
    if (t.contains('kabelführung') || t.contains('silikon')) {
      return 'TOR-EL-001';
    }

    // 2. Sicherheitseinrichtungen
    if (t.contains('keine ls') ||
        (s.contains('lichtschranke') && (t.contains('keine') || t.contains('fehlt')))) {
      return 'TOR-SI-001';
    }
    if (s.contains('kontaktleist') || s.contains('schließkante')) {
      if (t.contains('keine überwachung') || t.contains('überwachung möglich')) {
        return 'TOR-SI-003';
      }
      return 'TOR-SI-002';
    }
    if (s.contains('notentriegelung') || t.contains('kupplung trennbar')) {
      return 'TOR-SI-004';
    }
    if (t.contains('nicht vollständig einsehbar') ||
        t.contains('ohne überwachung')) {
      return 'TOR-SI-005';
    }
    if (s.contains('kraftmessung') || t.contains('asr')) {
      return 'TOR-SI-006';
    }

    // 3. Antrieb / Mechanik / Laufwerk
    if (s.contains('schlupftür') || t.contains('selbsttätig')) {
      return 'TOR-SF-005';
    }
    if (s.contains('bremse') || s.contains('bremswirkung')) {
      return 'TOR-AN-003';
    }
    if (s.contains('torsionsfeder') || s.contains('federwelle')) {
      return 'TOR-AN-004';
    }
    if (s.contains('zahnstange') || s.contains('getriebe')) {
      return 'TOR-AN-002';
    }
    if (t.contains('schleifgeräusch') ||
        s.contains('lauffläche') ||
        s.contains('laufrolle') ||
        s.contains('rollapparat')) {
      return 'TOR-AN-001';
    }
    if (s.contains('scharnier') || t.contains('scharnier') || t.contains('schrauben abgerissen')) {
      return 'TOR-SF-004';
    }
    if (t.contains('zarge') || t.contains('bodenplatte')) {
      return 'TOR-SF-006';
    }
    if (s.contains('führungsschiene')) {
      if (t.contains('verbeult') || t.contains('verformt')) {
        return 'TOR-SF-003';
      }
      return 'TOR-SF-002';
    }
    if (s.contains('torblatt') ||
        s.contains('sektion') ||
        s.contains('lamelle') ||
        t.contains('durchrostung')) {
      return 'TOR-SF-001';
    }

    // Fallback by section/setting keywords
    if (s.contains('elektr') || s.contains('motor') || s.contains('kabel')) {
      return 'TOR-EL-001';
    }
    if (s.contains('steuerung') || s.contains('taster') || s.contains('schalter')) {
      return 'TOR-ST-001';
    }
    if (s.contains('sicherheit') || s.contains('fangvorrichtung')) {
      return 'TOR-SI-005';
    }
    return 'TOR-GEN-001';
  }

  /// Parses Excel serial dates (e.g. `45912` -> `2025-09-12`), ISO dates, or `DD.MM.YYYY`.
  static String parseExcelDate(dynamic rawValue, int fallbackYear) {
    if (rawValue == null) return '$fallbackYear-01-01';

    if (rawValue is DateTime) {
      return _formatIsoDate(rawValue);
    }

    if (rawValue is num) {
      return _serialToIsoDate(rawValue.toDouble(), fallbackYear);
    }

    final str = rawValue.toString().trim();
    if (str.isEmpty) return '$fallbackYear-01-01';

    // Numeric serial encoded as string (e.g. "45912" or "45912.0")
    final asNum = double.tryParse(str.replaceAll(',', '.'));
    if (asNum != null && asNum > 20000 && asNum < 80000) {
      return _serialToIsoDate(asNum, fallbackYear);
    }

    // ISO date string (YYYY-MM-DD...)
    final isoMatch = RegExp(r'(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(str);
    if (isoMatch != null) {
      final y = int.parse(isoMatch.group(1)!);
      final m = int.parse(isoMatch.group(2)!);
      final d = int.parse(isoMatch.group(3)!);
      return '$y-${m.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}';
    }

    // German date format DD.MM.YYYY or DD.MM.YY
    final deMatch = RegExp(r'(\d{1,2})\.(\d{1,2})\.(\d{2,4})').firstMatch(str);
    if (deMatch != null) {
      final d = int.parse(deMatch.group(1)!);
      final m = int.parse(deMatch.group(2)!);
      int y = int.parse(deMatch.group(3)!);
      if (y < 100) y += 2000;
      return '$y-${m.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}';
    }

    return '$fallbackYear-01-01';
  }

  static String _serialToIsoDate(double serial, int fallbackYear) {
    final days = serial.floor();
    if (days <= 0) return '$fallbackYear-01-01';
    final epoch = DateTime.utc(1899, 12, 30);
    final dt = epoch.add(Duration(days: days));
    return _formatIsoDate(dt);
  }

  static String _formatIsoDate(DateTime dt) {
    return '${dt.year.toString().padLeft(4, '0')}-'
        '${dt.month.toString().padLeft(2, '0')}-'
        '${dt.day.toString().padLeft(2, '0')}';
  }

  /// Extracts a normalized base address (street + postal + city) for comparing
  /// sheets within the same workbook to spot leftover template sheets.
  static String _extractBaseAddress(String fullObjekt) {
    final clean = fullObjekt.trim();
    if (clean.isEmpty) return '';

    // Typical German format: "<Street No>, <5-digit PLZ> <City> ..."
    final plzMatch =
        RegExp(r'^(.+?,?\s*\d{5}\s+[A-Za-zÄÖÜäöüß\-]+)').firstMatch(clean);
    if (plzMatch != null) {
      return plzMatch
          .group(1)!
          .replaceAll(RegExp(r'\s+'), ' ')
          .replaceAll(' ,', ',')
          .trim();
    }

    // Fallback: first comma segment
    return clean.split(',').first.trim();
  }

  static String _normalizeAddressForComparison(String address) {
    return _extractBaseAddress(address)
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9äöüß]'), '');
  }

  /// Splits Row 1 `Objekt:` into (baseAddress, location, gateNumber).
  static ({String baseAddress, String location, String gateNumber})
      _parseObjektField(String rawObjekt, String fileName) {
    final clean = rawObjekt.trim();
    final baseAddress = _extractBaseAddress(clean);
    String remainder = clean;
    if (baseAddress.isNotEmpty &&
        clean.toLowerCase().startsWith(baseAddress.toLowerCase())) {
      remainder = clean.substring(baseAddress.length);
    }
    remainder = remainder
        .replaceFirst(RegExp(r'^[\s,\-]+'), '')
        .replaceAll(RegExp(r'\s*,\s*'), ', ')
        .trim();

    String gateNumber = '';

    // Pattern 1: "Sektionaltor Nr:47" or "Tor Nr. 47" or "Sektionaltor 47"
    final nrMatch = RegExp(
            r'(?:Sektionaltor|Rolltor|Schiebetor|Tor)\s*(?:Nr\.?\s*:?\s*)?([A-Za-z]?\s*\d+[A-Za-z0-9]*)',
            caseSensitive: false)
        .firstMatch('$remainder $fileName');
    if (nrMatch != null) {
      gateNumber = nrMatch.group(1)!.replaceAll(RegExp(r'\s+'), '');
    }

    // Pattern 2: Alphanumeric codes like F0110, F0150, G040, C0322, C400
    if (gateNumber.isEmpty) {
      final codeMatch = RegExp(r'\b([A-Z]\s?\d{3,4})\b').firstMatch(remainder);
      if (codeMatch != null) {
        gateNumber = codeMatch.group(1)!.replaceAll(RegExp(r'\s+'), '');
      }
    }
    if (gateNumber.isEmpty) {
      final fileCodeMatch =
          RegExp(r'\b([A-Z]\s?\d{3,4})\b').firstMatch(fileName);
      if (fileCodeMatch != null) {
        gateNumber = fileCodeMatch.group(1)!.replaceAll(RegExp(r'\s+'), '');
      }
    }

    return (
      baseAddress: baseAddress.isNotEmpty ? baseAddress : clean,
      location: remainder,
      gateNumber: gateNumber,
    );
  }

  /// Parses Row 2 (`Hersteller / Typ / Baujahr / Herstell-Nr.:` or `Daten:`)
  /// into structured technical properties.
  static ({
    String manufacturer,
    String gateType,
    String gateCategory,
    String manufactureYear,
    String serialNumber,
    String gateNumberFromRow2,
    String controlType,
  }) _parseRow2Properties(
    String col0,
    String col1,
    String col2,
    String templateType,
  ) {
    String manufacturer = '';
    String gateType = '';
    String gateCategory = GateSystem.defaultCategoryForTemplate(templateType);
    String manufactureYear = '';
    String serialNumber = '';
    String gateNumberFromRow2 = '';
    String controlType = '';

    // Case A: Sektionaltor multiline "Daten:" in B2
    if (col0.toLowerCase().startsWith('daten')) {
      final raw = col1.isNotEmpty ? col1 : col2;
      final lines = raw.split(RegExp(r'[\r\n]+'));
      for (final line in lines) {
        final trimmed = line.trim();
        final lower = trimmed.toLowerCase();
        if (lower.contains('hersteller') && lower.contains('typ')) {
          final colonIdx = trimmed.indexOf(':');
          if (colonIdx != -1) {
            final val = trimmed.substring(colonIdx + 1).trim();
            if (val.isNotEmpty) {
              final parts = val.split(RegExp(r'\s+'));
              manufacturer = parts.first;
              if (parts.length > 1) {
                gateType = parts.sublist(1).join(' ');
              }
            }
          }
        } else if (lower.contains('herstell') && lower.contains('baujahr')) {
          final colonIdx = trimmed.indexOf(':');
          if (colonIdx != -1) {
            final val = trimmed.substring(colonIdx + 1).trim();
            if (val.isNotEmpty) {
              final yearMatch =
                  RegExp(r'\b((?:19|20)\d{2})\b').firstMatch(val);
              if (yearMatch != null) {
                manufactureYear = yearMatch.group(1)!;
              }
              final remaining = val
                  .replaceAll(RegExp(r'\b(?:19|20)\d{2}\b'), '')
                  .replaceAll(RegExp(r'\bBj\.?\s*', caseSensitive: false), '')
                  .trim();
              if (remaining.isNotEmpty) {
                serialNumber = remaining;
              }
            }
          }
        }
      }
      return (
        manufacturer: manufacturer,
        gateType: gateType,
        gateCategory: gateCategory,
        manufactureYear: manufactureYear,
        serialNumber: serialNumber,
        gateNumberFromRow2: gateNumberFromRow2,
        controlType: controlType,
      );
    }

    // Case B: Schiebetor / Rolltor "Hersteller / Typ / Baujahr / Herstell-Nr.:"
    // Note File 1 embeds manufacturer right inside A2 after the colon: "...Herstell-Nr.:EMS"
    String col0Suffix = '';
    final colonIdx = col0.indexOf(':');
    if (colonIdx != -1 && colonIdx + 1 < col0.length) {
      col0Suffix = col0.substring(colonIdx + 1).trim();
    }
    final rawVal = (col2.isNotEmpty ? col2 : col1).trim();

    if (col0Suffix.isNotEmpty) {
      manufacturer = col0Suffix;
    }

    if (rawVal.isNotEmpty) {
      String working = rawVal;

      // Extract control type e.g. "Steuerung CS 300"
      final ctrlMatch = RegExp(r'(Steuerung\s+[A-Za-z0-9\-\s]+)$',
              caseSensitive: false)
          .firstMatch(working);
      if (ctrlMatch != null) {
        controlType = ctrlMatch.group(1)!.trim();
        working = working.substring(0, ctrlMatch.start).trim();
      } else if (working.toLowerCase().contains('automatik')) {
        controlType = 'Automatik';
      }

      // Extract gate category nuance
      if (working.toLowerCase().contains('kühlraumschiebetor')) {
        gateCategory = 'Kühlraumschiebetor';
      } else if (working.toLowerCase().contains('schiebetor') &&
          working.toLowerCase().contains('automatik')) {
        gateCategory = 'Automatik-Schiebetor';
      }

      // Extract Baujahr: "Bj 2009" or standalone 4-digit year 19xx/20xx
      final bjMatch =
          RegExp(r'\bBj\.?\s*((?:19|20)\d{2})\b', caseSensitive: false)
              .firstMatch(working);
      if (bjMatch != null) {
        manufactureYear = bjMatch.group(1)!;
        working = working.replaceRange(bjMatch.start, bjMatch.end, ' ').trim();
      } else {
        final yrMatch = RegExp(r'\b((?:19|20)\d{2})\b').firstMatch(working);
        if (yrMatch != null) {
          manufactureYear = yrMatch.group(1)!;
          working =
              working.replaceRange(yrMatch.start, yrMatch.end, ' ').trim();
        }
      }

      // Extract numeric serial number (5+ digits)
      final serialMatch = RegExp(r'\b(\d{5,})\b').firstMatch(working);
      if (serialMatch != null) {
        serialNumber = serialMatch.group(1)!;
        working = working
            .replaceRange(serialMatch.start, serialMatch.end, ' ')
            .trim();
      }

      // Extract gate number token like G040
      final gateCodeMatch = RegExp(r'\b([A-Z]\d{3,4})\b').firstMatch(working);
      if (gateCodeMatch != null) {
        gateNumberFromRow2 = gateCodeMatch.group(1)!;
        working = working
            .replaceRange(gateCodeMatch.start, gateCodeMatch.end, ' ')
            .trim();
      }

      // Check known manufacturers inside remaining text
      const knownManufacturers = [
        'EFAFLEX',
        'Teckentrup',
        'Gawron',
        'EMS',
        'Günther',
        'BeluTec',
        'Hörmann',
        'ASSA ABLOY',
        'Crawford',
        'Novodoor',
        'Novotecnica',
      ];
      if (manufacturer.isEmpty) {
        for (final m in knownManufacturers) {
          final mReg = RegExp(RegExp.escape(m), caseSensitive: false);
          final mMatch = mReg.firstMatch(working);
          if (mMatch != null) {
            manufacturer = m;
            working = working
                .replaceRange(mMatch.start, mMatch.end, ' ')
                .replaceAll(RegExp(r'\s{2,}'), ' ')
                .trim();
            break;
          }
        }
      }

      working = working.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
      if (working.isNotEmpty) {
        gateType = working;
      }
    }

    return (
      manufacturer: manufacturer,
      gateType: gateType,
      gateCategory: gateCategory,
      manufactureYear: manufactureYear,
      serialNumber: serialNumber,
      gateNumberFromRow2: gateNumberFromRow2,
      controlType: controlType,
    );
  }

  /// Checks whether a row in the checklist table is a section/category header.
  static bool _isCategoryHeaderRow(
      String col0, String col2, String col3, String templateType) {
    if (col0.isEmpty || col2.isNotEmpty || col3.isNotEmpty) return false;
    final lower = col0.toLowerCase();

    // Standalone checklist items that happen to be blank in some sheets
    if (lower == 'kennzeichnungsschild' || lower.startsWith('kraftmessung')) {
      return false;
    }

    const knownCategories = {
      'reinigung der toranlagen',
      'antrieb und elektrik',
      'funktionsprüfung',
      'sicherheitseinrichtung',
      'sicherheitseinrichtungen',
      'optionale ausstattung / sonstiges',
      'sektionen / flügel',
      'antrieb',
      'steuerung',
    };
    return knownCategories.contains(lower);
  }

  /// Returns a UI category name for a flat Rolltor item so items remain nicely
  /// grouped in the app UI while still exporting identically to the Rolltor sheet.
  static String _inferRolltorCategory(String settingName) {
    final s = settingName.toLowerCase();
    if (s.contains('lamellen') ||
        s.contains('seitenarretierung') ||
        s.contains('panzer') ||
        s.contains('konsolen') && !s.contains('antrieb') ||
        s.contains('führungsschiene') ||
        s.contains('wickelwelle') ||
        s.contains('sturmhaken') ||
        s.contains('schlupftür')) {
      return 'Torblatt & Führung';
    }
    if (s.contains('antrieb') ||
        s.contains('getriebe') ||
        s.contains('schmiermittel') ||
        s.contains('bremswirkung') ||
        s.contains('elektrik') ||
        s.contains('kettenrad') ||
        s.contains('federwelle')) {
      return 'Antrieb & Elektrik';
    }
    if (s.contains('endschalter') ||
        s.contains('motorschutz') ||
        s.contains('drucktaster') ||
        s.contains('fernsteuerung') ||
        s.contains('totmann')) {
      return 'Steuerung';
    }
    return 'Sicherheitseinrichtungen';
  }

  /// Parse an Excel workbook and import all Gate (Tore) inspection sheets into DatabaseService.
  ///
  /// When a workbook contains an older sheet whose `Objekt:` address differs from
  /// the newest/primary sheet (e.g., leftover 2020 template sheets), [onMismatchedSheet]
  /// is invoked to ask the user whether to import or skip that sheet. If no callback
  /// is supplied, [importMismatchedSheetsByDefault] decides, and a warning is always logged.
  static Future<GateImportResult> importFromFile(
    File excelFile, {
    String? jobNumber,
    Future<bool> Function(GateMismatchedSheetInfo info)? onMismatchedSheet,
    bool importMismatchedSheetsByDefault = false,
  }) async {
    final logs = <String>[];
    final warnings = <String>[];
    int sheetsProcessed = 0;
    int gateSystemsImported = 0;
    int inspectionsCreated = 0;
    int settingsEvaluated = 0;
    int errorsLinked = 0;
    final doorChanges = <DoorChangeItem>[];

    final fileName = p.basename(excelFile.path);
    logs.add('Starte Tore-Excel-Import für Datei: $fileName');

    // Extract project number (e.g. P-000893)
    final projRegExp = RegExp(r'(P-\d+)', caseSensitive: false);
    final projMatch = projRegExp.firstMatch(fileName);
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

      // Initialize Gate error catalog and options
      await DatabaseService.checkAndInitializeGateCatalog();
      await GateOptionsService.loadOptions();

      // Identify year sheets (e.g. "2025", "2020", "2024 (2)")
      final yearRegex = RegExp(r'\b(20\d{2})\b');
      final validSheets = <String, int>{};

      for (final sName in decoder.tables.keys) {
        final table = decoder.tables[sName]!;
        if (table.maxRows < 8) continue;
        final match = yearRegex.firstMatch(sName);
        if (match != null) {
          validSheets[sName] = int.parse(match.group(1)!);
        }
      }

      // Fallback: if no sheet name contains a year, look for any sheet with "Einrichtung"
      if (validSheets.isEmpty) {
        for (final sName in decoder.tables.keys) {
          final table = decoder.tables[sName]!;
          if (table.maxRows < 8) continue;
          for (int r = 0; r < table.maxRows && r < 10; r++) {
            if (table.rows[r].isNotEmpty &&
                table.rows[r][0]?.toString().trim() == 'Einrichtung') {
              validSheets[sName] = DateTime.now().year;
              break;
            }
          }
        }
      }

      // Sort chronologically (oldest -> newest)
      final sortedSheetEntries = validSheets.entries.toList()
        ..sort((a, b) => a.value.compareTo(b.value));

      if (sortedSheetEntries.isEmpty) {
        warnings.add('Keine gültigen Tore-Prüfblätter in "$fileName" gefunden.');
        return GateImportResult(
          sheetsProcessed: 0,
          gateSystemsImported: 0,
          inspectionsCreated: 0,
          settingsEvaluated: 0,
          errorsLinked: 0,
          jobNumber: resolvedJobNumber,
          warnings: warnings,
          logs: logs,
        );
      }

      // Pre-scan newest/primary sheet's Objekt address to detect leftover template sheets
      final primaryEntry = sortedSheetEntries.last;
      final primaryTable = decoder.tables[primaryEntry.key]!;
      final primaryObjektRaw = _readObjektFromSheet(primaryTable);
      final primaryBaseNorm = _normalizeAddressForComparison(primaryObjektRaw);

      final Map<String, int> importedGateIdByKey = {};
      String latestClientName = '';
      String latestObjectAddress = '';
      String latestInspectionDate = '';

      for (final entry in sortedSheetEntries) {
        final sheetName = entry.key;
        final year = entry.value;
        final table = decoder.tables[sheetName]!;

        if (table.maxRows < 8) continue;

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
          warnings.add(
              'Blatt "$sheetName" ($fileName): Keine "Einrichtung"-Tabelle gefunden.');
          continue;
        }

        final rawObjekt = _readObjektFromSheet(table);
        final sheetBaseNorm = _normalizeAddressForComparison(rawObjekt);
        final bool isAddressMismatch = primaryBaseNorm.isNotEmpty &&
            sheetBaseNorm.isNotEmpty &&
            sheetBaseNorm != primaryBaseNorm;

        if (isAddressMismatch) {
          final info = GateMismatchedSheetInfo(
            fileName: fileName,
            sheetName: sheetName,
            sheetYear: year,
            sheetObjectAddress: rawObjekt,
            primarySheetName: primaryEntry.key,
            primaryObjectAddress: primaryObjektRaw,
          );

          final bool shouldImport = onMismatchedSheet != null
              ? await onMismatchedSheet(info)
              : importMismatchedSheetsByDefault;

          if (!shouldImport) {
            final warnMsg =
                'Warnung ($fileName, Blatt "$sheetName"): Abweichende Objektadresse '
                '"$rawObjekt" (Hauptblatt "${primaryEntry.key}": "$primaryObjektRaw") – '
                'Blatt wurde übersprungen.';
            warnings.add(warnMsg);
            logs.add(warnMsg);
            continue;
          } else {
            final warnMsg =
                'Warnung ($fileName, Blatt "$sheetName"): Abweichende Objektadresse '
                '"$rawObjekt" (Hauptblatt "${primaryEntry.key}": "$primaryObjektRaw") – '
                'Blatt wurde auf Benutzerwunsch importiert.';
            warnings.add(warnMsg);
            logs.add(warnMsg);
          }
        }

        final templateType = detectTemplateType(fileName, table);
        final parsedObjekt = _parseObjektField(rawObjekt, isAddressMismatch ? '' : fileName);

        // Parse Row 2 (or any row between Row 1 and einrichtungHeaderRow)
        String row2Col0 = '';
        String row2Col1 = '';
        String row2Col2 = '';
        for (int r = 1; r < einrichtungHeaderRow; r++) {
          final rCells = table.rows[r];
          final c0 = rCells.isNotEmpty ? (rCells[0]?.toString().trim() ?? '') : '';
          final c1 = rCells.length > 1 ? (rCells[1]?.toString().trim() ?? '') : '';
          final c2 = rCells.length > 2 ? (rCells[2]?.toString().trim() ?? '') : '';
          if (c0.toLowerCase().contains('hersteller') ||
              c0.toLowerCase().startsWith('daten')) {
            row2Col0 = c0;
            row2Col1 = c1;
            row2Col2 = c2;
            break;
          }
        }

        final parsedProps =
            _parseRow2Properties(row2Col0, row2Col1, row2Col2, templateType);

        final effectiveGateNumber = parsedObjekt.gateNumber.isNotEmpty
            ? parsedObjekt.gateNumber
            : parsedProps.gateNumberFromRow2;

        String effectiveProjectNumber = projectNumber;
        if (effectiveProjectNumber.isEmpty) {
          final match = projRegExp.firstMatch(rawObjekt);
          effectiveProjectNumber =
              match != null ? match.group(1)!.toUpperCase() : 'P-TOR';
        }

        // Parse checklist table & footer (Prüfdatum / Unterschrift Prüfer)
        String inspectionDateStr = '$year-01-01';
        String inspectorName = '';
        String currentCategory = '';
        final parsedSettings = <GateInspectionSetting>[];

        // Extra technical properties inferred from ordinary annotations
        String inferredDriveType = '';
        String inferredControlType = parsedProps.controlType;
        String inferredSafetyEquipment = '';
        String inferredOptionalEquipment = '';

        int sortIdx = 0;

        for (int r = einrichtungHeaderRow + 1; r < table.maxRows; r++) {
          final rCells = table.rows[r];
          final col0 =
              rCells.isNotEmpty ? (rCells[0]?.toString().trim() ?? '') : '';
          final col2 =
              rCells.length > 2 ? (rCells[2]?.toString().trim() ?? '') : '';
          final col3 =
              rCells.length > 3 ? (rCells[3]?.toString().trim() ?? '') : '';

          // Check footer row ("Prüfdatum:" | "Unterschrift Prüfer:")
          if (col0.toLowerCase().startsWith('prüfdatum')) {
            if (r + 1 < table.maxRows) {
              final nextRow = table.rows[r + 1];
              final rawDate = nextRow.isNotEmpty ? nextRow[0] : null;
              inspectionDateStr = parseExcelDate(rawDate, year);
              if (nextRow.length > 2 && nextRow[2] != null) {
                inspectorName = nextRow[2].toString().trim();
              } else if (nextRow.length > 3 && nextRow[3] != null) {
                inspectorName = nextRow[3].toString().trim();
              }
            }
            break;
          }

          // Completely empty row
          if (col0.isEmpty && col2.isEmpty && col3.isEmpty) {
            continue;
          }

          // Continuation note row (e.g., File 3 R18: empty col0 & col2, non-empty col3)
          if (col0.isEmpty && col2.isEmpty && col3.isNotEmpty) {
            if (parsedSettings.isNotEmpty) {
              final prev = parsedSettings.removeLast();
              final mergedNote = prev.annotation.isEmpty
                  ? col3
                  : '${prev.annotation} $col3'.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
              parsedSettings.add(prev.copyWith(annotation: mergedNote));
            }
            continue;
          }

          // Blank-col0 row with result & note (e.g., File 1 R30, File 2 R30-R31, File 4 R34-R35)
          if (col0.isEmpty && col2.isNotEmpty) {
            // Skip stray checkmark with no label and no note (e.g., File 5/6 2020 R40)
            if (col3.isEmpty) continue;
            final normRes = normalizeResult(col2);
            final catName = currentCategory.isNotEmpty
                ? currentCategory
                : 'Optionale Ausstattung / Sonstiges';
            parsedSettings.add(GateInspectionSetting(
              inspectionGateId: 0,
              categoryName: catName,
              settingName: 'Zusätzlicher Befund',
              result: normRes,
              rawResult: col2,
              annotation: col3,
              sortOrder: sortIdx++,
            ));
            continue;
          }

          // Category header row
          if (_isCategoryHeaderRow(col0, col2, col3, templateType)) {
            currentCategory = col0;
            continue;
          }

          // Standard checklist item row
          final normRes = normalizeResult(col2);
          final effectiveCategory = currentCategory.isNotEmpty
              ? currentCategory
              : (templateType == GateSystem.templateRolltor
                  ? _inferRolltorCategory(col0)
                  : '');

          // Handle borderline Totmannsteuerung = x / Automatik (ordinary remark, not defect)
          String finalResult = normRes;
          if (isOrdinaryAutomatikTotmannRemark(col0, col3)) {
            finalResult = GateInspectionSetting.resultNotRequired;
            if (inferredControlType.isEmpty) {
              inferredControlType = 'Automatik';
            }
          }

          // Harvest ordinary technical equipment notes into GateSystem properties
          if (col3.isNotEmpty && !isDefectAnnotation(col3, settingName: col0)) {
            final noteLower = col3.toLowerCase();
            if (noteLower.contains('zahnriemen') ||
                noteLower.contains('wellenantrieb') ||
                noteLower.contains('gurtband') ||
                noteLower.contains('federpaket')) {
              if (inferredDriveType.isEmpty) {
                inferredDriveType = col3;
              } else if (!inferredDriveType.contains(col3)) {
                inferredDriveType = '$inferredDriveType, $col3';
              }
            } else if (noteLower.contains('lichtvorhang') ||
                noteLower.contains('lichtschranke')) {
              inferredSafetyEquipment = col3;
            } else if (noteLower.contains('energiekette') ||
                noteLower.contains('tandemrollen')) {
              inferredOptionalEquipment = col3;
            }
          }

          parsedSettings.add(GateInspectionSetting(
            inspectionGateId: 0,
            categoryName: effectiveCategory,
            settingName: col0,
            result: finalResult,
            rawResult: col2,
            annotation: col3,
            sortOrder: sortIdx++,
          ));
        }

        // Learn newly observed property values into GateOptionsService
        await _learnOptions(
          gateCategory: parsedProps.gateCategory,
          manufacturer: parsedProps.manufacturer,
          gateType: parsedProps.gateType,
          manufactureYear: parsedProps.manufactureYear,
          driveType: inferredDriveType,
          controlType: inferredControlType,
          safetyEquipment: inferredSafetyEquipment,
          optionalEquipment: inferredOptionalEquipment,
        );

        // Determine if gate has any real defects in this sheet
        bool hasAnyDefect = false;
        final sheetDefects = <({
          String settingName,
          String errorCode,
          String notes,
        })>[];

        for (final s in parsedSettings) {
          final ordinaryAutomatik =
              isOrdinaryAutomatikTotmannRemark(s.settingName, s.annotation);
          final isMarkedDefect =
              s.result == GateInspectionSetting.resultDefect &&
                  !ordinaryAutomatik;
          final isTextDefect =
              isDefectAnnotation(s.annotation, settingName: s.settingName);

          if (isMarkedDefect || isTextDefect) {
            hasAnyDefect = true;
            final code = matchCatalogCode(s.settingName, s.annotation);
            final noteText = s.annotation.isNotEmpty
                ? s.annotation
                : 'Mangel bei ${s.settingName}';
            sheetDefects.add((
              settingName: s.settingName,
              errorCode: code,
              notes: noteText,
            ));
          }
        }

        // Build deterministic unique alias per gate (separate key for mismatched leftover address)
        final gateKey = isAddressMismatch
            ? 'MISMATCH_${sheetBaseNorm}_$templateType'
            : 'PRIMARY_${effectiveProjectNumber}_${effectiveGateNumber.isNotEmpty ? effectiveGateNumber : p.basenameWithoutExtension(fileName)}';

        final String aliasSuffix = effectiveGateNumber.isNotEmpty
            ? effectiveGateNumber
            : templateType.toUpperCase();
        final String cleanProjForAlias =
            isAddressMismatch ? 'P-ALT' : effectiveProjectNumber;
        final String gateAlias = isAddressMismatch
            ? 'TOR-$cleanProjForAlias-${sheetBaseNorm.substring(0, sheetBaseNorm.length > 12 ? 12 : sheetBaseNorm.length).toUpperCase()}-$year'
            : 'TOR-$cleanProjForAlias-$aliasSuffix'
                .replaceAll(RegExp(r'\s+'), '-');

        final gateObj = GateSystem(
          id: importedGateIdByKey[gateKey],
          gateAlias: gateAlias,
          provisionalAlias: gateAlias,
          projectNumber: effectiveProjectNumber,
          gateNumber: effectiveGateNumber,
          gateCategory: parsedProps.gateCategory,
          templateType: templateType,
          objectAddress: parsedObjekt.baseAddress,
          location: parsedObjekt.location,
          manufacturer: parsedProps.manufacturer,
          gateType: parsedProps.gateType,
          manufactureYear: parsedProps.manufactureYear,
          serialNumber: parsedProps.serialNumber,
          driveType: inferredDriveType,
          controlType: inferredControlType,
          safetyEquipment: inferredSafetyEquipment,
          optionalEquipment: inferredOptionalEquipment,
          gateFunctionOK: !hasAnyDefect,
        );

        int gateSystemId;
        bool isNewGate = false;
        if (importedGateIdByKey.containsKey(gateKey)) {
          gateSystemId = importedGateIdByKey[gateKey]!;
          await DatabaseService.updateGateSystem(
              gateObj.copyWith(id: gateSystemId));
        } else {
          final existingGate =
              await DatabaseService.getGateSystemByAlias(gateAlias);
          if (existingGate != null && existingGate.id != null) {
            gateSystemId = existingGate.id!;
            await DatabaseService.updateGateSystem(
                gateObj.copyWith(id: gateSystemId));
          } else {
            gateSystemId = await DatabaseService.insertGateSystem(gateObj);
            gateSystemsImported++;
            isNewGate = true;
          }
          importedGateIdByKey[gateKey] = gateSystemId;
        }

        // Create / upsert inspection record for this sheet.
        // Mismatched leftover template sheets get a separate job number so they
        // never pollute the primary Auftrag.
        final String jobNumForSheet = isAddressMismatch
            ? 'TOR-ALT-$year-${sheetBaseNorm.substring(0, sheetBaseNorm.length > 8 ? 8 : sheetBaseNorm.length).toUpperCase()}'
            : (resolvedJobNumber.isNotEmpty
                ? (sortedSheetEntries.length > 1 && year != primaryEntry.value
                    ? '$resolvedJobNumber-$year'
                    : resolvedJobNumber)
                : 'TOR-$effectiveProjectNumber-$year');

        final String clientDisplay = parsedObjekt.baseAddress.isNotEmpty
            ? parsedObjekt.baseAddress
            : effectiveProjectNumber;

        final inspPayload = <String, dynamic>{
          'clientName': clientDisplay,
          'objectAddress': parsedObjekt.baseAddress,
          'date': inspectionDateStr,
          'contactPerson': '',
          'inspectorName': inspectorName,
          'jobNumber': jobNumForSheet,
          'projectNumber':
              isAddressMismatch ? 'P-ALT' : effectiveProjectNumber,
          'orderType': 'Wartung',
          'assetType': 'gate',
          'isLocked': 0,
        };

        final existingInspId =
            await DatabaseService.findExistingInspectionId(inspPayload);

        int inspectionId;
        if (existingInspId != null) {
          inspectionId = existingInspId;
        } else {
          inspectionId = await DatabaseService.insertInspection(inspPayload);
          inspectionsCreated++;
        }

        // Create / update inspection_gate junction
        final junctionId = await DatabaseService.insertInspectionGate({
          'inspectionId': inspectionId,
          'gateSystemId': gateSystemId,
          'status': 'Geprüft',
          'notes': '',
          'attachments': '',
          'syncStatus': 'synced',
        });

        // Save checklist settings
        final settingsToSave = parsedSettings
            .map((s) => s.copyWith(inspectionGateId: junctionId))
            .toList();
        await DatabaseService.saveGateInspectionSettings(
            junctionId, settingsToSave);
        settingsEvaluated += settingsToSave.length;

        // Clear previous errors for this junction on re-import and insert fresh matched errors
        final existingErrors =
            await DatabaseService.getInspectionGateErrors(junctionId);
        for (final oldErr in existingErrors) {
          if (oldErr.id != null) {
            await DatabaseService.deleteInspectionGateError(oldErr.id!);
          }
        }

        for (final d in sheetDefects) {
          final severity = await _lookupCatalogSeverity(d.errorCode);
          await DatabaseService.insertInspectionGateError(InspectionGateError(
            inspectionGateId: junctionId,
            settingName: d.settingName,
            errorCode: d.errorCode,
            quantity: 1,
            severity: severity,
            notes: d.notes,
            resolutionStatus: 'Open',
          ));
          errorsLinked++;
        }

        doorChanges.add(DoorChangeItem(
          doorAlias: gateAlias,
          doorNumber: effectiveGateNumber.isNotEmpty
              ? effectiveGateNumber
              : gateAlias,
          roomDesignation: [
            parsedProps.gateCategory,
            if (parsedObjekt.location.isNotEmpty) parsedObjekt.location,
          ].join(' – '),
          floor: parsedObjekt.location,
          changeType: isNewGate ? 'new' : 'updated',
          status: 'Geprüft',
          errorCount: sheetDefects.length,
          assetType: 'gate',
        ));

        sheetsProcessed++;
        latestClientName = clientDisplay;
        latestObjectAddress = parsedObjekt.baseAddress;
        latestInspectionDate = inspectionDateStr;

        logs.add(
            'Blatt "$sheetName" ($templateType): ${settingsToSave.length} Prüfpunkte, '
            '${sheetDefects.length} Mängel, Datum $inspectionDateStr, Prüfer "$inspectorName".');
      }

      return GateImportResult(
        sheetsProcessed: sheetsProcessed,
        gateSystemsImported: gateSystemsImported,
        inspectionsCreated: inspectionsCreated,
        settingsEvaluated: settingsEvaluated,
        errorsLinked: errorsLinked,
        jobNumber: resolvedJobNumber,
        clientName: latestClientName,
        objectAddress: latestObjectAddress,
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

  static String _readObjektFromSheet(SpreadsheetTable table) {
    final maxR = table.maxRows < 5 ? table.maxRows : 5;
    for (int r = 0; r < maxR; r++) {
      final row = table.rows[r];
      final col0 = row.isNotEmpty ? (row[0]?.toString().trim() ?? '') : '';
      final col1 = row.length > 1 ? (row[1]?.toString().trim() ?? '') : '';
      if (col0.toLowerCase().startsWith('objekt')) {
        if (col1.isNotEmpty) return col1;
        // Fallback if address was placed after colon in col0
        final idx = col0.indexOf(':');
        if (idx != -1 && idx + 1 < col0.length) {
          return col0.substring(idx + 1).trim();
        }
      }
    }
    return '';
  }

  static Future<String> _lookupCatalogSeverity(String errorCode) async {
    try {
      final all = await DatabaseService.getAllErrorCatalog(assetType: 'gate');
      for (final e in all) {
        if (e.code == errorCode) return e.severity;
      }
    } catch (_) {}
    return 'medium';
  }

  static Future<void> _learnOptions({
    required String gateCategory,
    required String manufacturer,
    required String gateType,
    required String manufactureYear,
    required String driveType,
    required String controlType,
    required String safetyEquipment,
    required String optionalEquipment,
  }) async {
    try {
      if (gateCategory.isNotEmpty) {
        await GateOptionsService.addCustomOption('gateCategories', gateCategory);
      }
      if (manufacturer.isNotEmpty) {
        await GateOptionsService.addCustomOption('manufacturers', manufacturer);
      }
      if (gateType.isNotEmpty) {
        await GateOptionsService.addCustomOption('gateTypes', gateType);
      }
      if (manufactureYear.isNotEmpty) {
        await GateOptionsService.addCustomOption(
            'manufactureYears', manufactureYear);
      }
      if (driveType.isNotEmpty) {
        await GateOptionsService.addCustomOption('driveTypes', driveType);
      }
      if (controlType.isNotEmpty) {
        await GateOptionsService.addCustomOption('controlTypes', controlType);
      }
      if (safetyEquipment.isNotEmpty) {
        await GateOptionsService.addCustomOption(
            'safetyEquipment', safetyEquipment);
      }
      if (optionalEquipment.isNotEmpty) {
        await GateOptionsService.addCustomOption(
            'optionalEquipment', optionalEquipment);
      }
    } catch (_) {}
  }
}
