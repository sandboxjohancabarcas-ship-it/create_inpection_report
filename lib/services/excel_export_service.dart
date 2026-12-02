import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:archive/archive.dart';
import 'package:excel/excel.dart';
import 'package:path/path.dart' as p;
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/gate_options_service.dart';
import 'package:wartungstool/utils/date_format_helper.dart';

class ExcelExportService {
  /// Wraps text to a maximum line length at word boundaries.
  static String _wrapText(dynamic val, [int maxLineLength = 40]) {
    if (val == null) return '';
    final s = _cleanText(val);
    if (s.isEmpty || maxLineLength <= 0) return s;

    final paragraphs = s.split('\n');
    final resultParagraphs = <String>[];

    for (final para in paragraphs) {
      final trimmedPara = para.trim();
      if (trimmedPara.isEmpty) {
        resultParagraphs.add('');
        continue;
      }
      if (trimmedPara.length <= maxLineLength) {
        resultParagraphs.add(trimmedPara);
        continue;
      }

      final words = trimmedPara.split(RegExp(r'[ \t]+'));
      final lines = <String>[];
      String currentLine = '';

      for (final word in words) {
        if (currentLine.isEmpty) {
          currentLine = word;
        } else if (currentLine.length + 1 + word.length <= maxLineLength) {
          currentLine += ' $word';
        } else {
          lines.add(currentLine);
          currentLine = word;
        }
      }
      if (currentLine.isNotEmpty) {
        lines.add(currentLine);
      }
      resultParagraphs.add(lines.join('\n'));
    }

    return resultParagraphs.join('\n');
  }

  /// Formats multi-line notes cleanly with proper line breaks, wrapped at a maximum of 80 characters.
  static String _cleanNoteText(dynamic val, [int maxLineLength = 80]) {
    if (val == null) return '';
    String s = val.toString();
    s = s.replaceAll('_x000D_', '\n');
    s = s.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    s = s.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    final lines = s.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
    final cleaned = lines.join('\n');
    return _wrapText(cleaned, maxLineLength);
  }

  /// Cleans raw text strings from Excel/database imports, stripping internal artifacts.
  static String _cleanText(dynamic val) {
    if (val == null) return '';
    String s = val.toString();
    s = s.replaceAll('_x000D_', '\n');
    s = s.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    s = s.replaceAll(RegExp(r'[ \t]+'), ' ');
    s = s.trim();
    if (s == 'null' || s == 'undefined' || s == 'None') return '';
    return s;
  }

  /// Normalizes floor abbreviations (e.g. "1.OG", "2.OG", "EG", "UG", "KG", "DG") keeping them compact without inserted spaces so <=4 char codes fit on one line.
  static String _formatFloor(dynamic val) {
    final s = _cleanText(val);
    if (s.isEmpty) return '';
    return s
        .replaceAllMapped(RegExp(r'^(\d+)\s*\.\s*(OG|UG)', caseSensitive: false), (m) => '${m[1]}.${m[2]?.toUpperCase()}')
        .replaceAllMapped(RegExp(r'^(EG|UG|KG|DG)$', caseSensitive: false), (m) => m[1]!.toUpperCase());
  }

  /// Formats clean checkbox representations ('X' or empty string).
  static String _xStr(dynamic val) {
    if (val == null) return '';
    if (val is bool) return val ? 'X' : '';
    if (val is num) return val == 1 ? 'X' : '';
    if (val is String) {
      final lower = val.trim().toLowerCase();
      return (lower == '1' || lower == 'true' || lower == 'ja' || lower == 'x' || lower == 'j') ? 'X' : '';
    }
    return '';
  }

  /// Formats clean function OK representation ('J' or 'N').
  static String _jnStr(dynamic val) {
    if (val == null) return 'N';
    if (val is bool) return val ? 'J' : 'N';
    if (val is num) return val == 1 ? 'J' : 'N';
    if (val is String) {
      final lower = val.trim().toLowerCase();
      return (lower == '1' || lower == 'true' || lower == 'ja' || lower == 'j' || lower == 'x') ? 'J' : 'N';
    }
    return 'N';
  }

  /// Formats Sturzhöhe values (> 1m):
  /// If property is true in app: returns the meter value from dropdown menu (or 'J' if value is empty).
  /// If property is false/null/0 in app: returns 'N'.
  static String _formatLintelHeight(dynamic isOver1m, dynamic heightValue) {
    final bool isTrue = (isOver1m == true || isOver1m == 1 || isOver1m == '1' || isOver1m == 'true' || isOver1m == 'Ja' || isOver1m == 'ja');
    if (isTrue) {
      final valStr = _cleanText(heightValue);
      return valStr.isNotEmpty ? valStr : 'J';
    }
    return 'N';
  }

  /// Formats access control representation ('Ja', 'Nein', or specific system description).
  static String _formatAccessControl(dynamic val) {
    final s = _cleanText(val);
    if (s.isEmpty || s.toLowerCase() == 'nein' || s == '0' || s.toLowerCase() == 'false') return 'Nein';
    if (s.toLowerCase() == 'ja' || s == '1' || s.toLowerCase() == 'true') return 'Ja';
    return _wrapText(s, 40);
  }

  /// Formats escape door control representation ('Nein', 'Ja ?', or specific system description).
  static String _formatEscapeDoorControl(dynamic val) {
    if (val == null) return 'Nein';
    if (val is bool) return val ? 'Ja ?' : 'Nein';
    final s = _cleanText(val);
    if (s.isEmpty || s.toLowerCase() == 'nein' || s == '0' || s.toLowerCase() == 'false') return 'Nein';
    if (s.toLowerCase() == 'ja' || s == '1' || s.toLowerCase() == 'true') return 'Ja ?';
    return _wrapText(s, 40);
  }

  /// Formats date strings to German format (DD.MM.YYYY) if applicable.
  static String _formatDateValue(dynamic val) {
    final s = _cleanText(val);
    if (s.isEmpty || s == '?' || s == '-') return '';
    final parts = s.split('-');
    if (parts.length == 3 && parts[0].length == 4) {
      return '${parts[2]}.${parts[1]}.${parts[0]}';
    }
    return s;
  }


  /// Helper to record cell content and compute sharp, snug column widths and row heights.
  static void _setCell(
    Sheet sheet,
    Map<int, double> colWidths,
    Map<int, int> rowLineCounts, {
    required int col,
    required int row,
    required String text,
    required CellStyle style,
    bool trackWidth = true,
  }) {
    final cell = sheet.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row));
    cell.value = TextCellValue(text);
    cell.cellStyle = style;

    // Minimum column width per column type so multi-digit numbers (like "21", "100", "2.OG") never wrap in Excel UI
    double minColWidth = 1.8;
    if (col == 0) minColWidth = 5.0; // Pos: generous width so numbers like "21", "100", "1000" never wrap in Excel UI
    if (col == 2) minColWidth = 5.5; // Tür Nr: generous width so numbers like "21", "101", "T-01" never wrap
    if (col == 3) minColWidth = 5.0; // Etage: generous width so "2.OG", "1.OG", "EG" never wrap

    if (text.isNotEmpty) {
      final lines = text.split('\n');
      rowLineCounts[row] = max(rowLineCounts[row] ?? 1, lines.length);

      if (trackWidth) {
        for (final line in lines) {
          final len = line.trim().length.toDouble();
          final needed = max(minColWidth, len + 0.5);
          if (needed > (colWidths[col] ?? 0.0)) {
            colWidths[col] = needed;
          }
        }
      }
    } else {
      rowLineCounts[row] = max(rowLineCounts[row] ?? 1, 1);
      if (trackWidth && !colWidths.containsKey(col)) {
        colWidths[col] = minColWidth;
      }
    }
  }

  /// Applies all dynamically computed column widths and row heights to the sheet.
  static void _applyDimensions(
    Sheet sheet,
    Map<int, double> colWidths,
    Map<int, int> rowLineCounts, {
    double defaultRowHeight = 22.0,
    double headerRowHeight = 150.0,
    int headerRowIndex = 2,
    double lineHeightFactor = 16.0,
  }) {
    for (final entry in colWidths.entries) {
      sheet.setColumnWidth(entry.key, entry.value);
    }
    for (final entry in rowLineCounts.entries) {
      final r = entry.key;
      final lines = entry.value;
      if (r == 0) {
        sheet.setRowHeight(r, 25.0);
      } else if (r == 1) {
        sheet.setRowHeight(r, 28.0);
      } else if (r == headerRowIndex) {
        sheet.setRowHeight(r, max(headerRowHeight, lines * 16.0));
      } else {
        sheet.setRowHeight(r, max(defaultRowHeight, lines * lineHeightFactor));
      }
    }
  }

  /// Calibrated standard column widths matching reference templates
  static const Map<int, double> _templateColWidths = {
    0: 11.44,  // Pos.
    1: 18.00,  // Barcode
    2: 11.44,  // Tür Nr.
    3: 11.44,  // Etage
    4: 11.44,  // Raum Nr.
    5: 20.44,  // Raumbezeichnung
    6: 21.44,  // Türtyp (T30/RS/T90/Panik P/Einbruchschutz WK/usw.)
    7: 16.00,  // Zulassungsnummer
    8: 16.00,  // Hersteller
    9: 16.00,  // Herstellernummer
    10: 16.00, // DoP-Number
    11: 11.44, // Baujahr
    12: 14.22, // Flügelanzahl
    13: 21.44, // Türmaterial / Türart
    14: 11.44, // DIN-Konfiguration
    15: 14.22, // Schließart
    16: 14.22, // Gleitschienen, Schließfolgeregelung, Feststellung
    17: 11.44, // Schloßmaße
    18: 14.22, // FSA/Antrieb
    19: 6.55,  // Türschließer auf Bandseite
    20: 6.55,  // Türschließer auf Bandgegenseite
    21: 11.44, // Sturzhöhe auf Bandseite innen über 1m
    22: 11.44, // Sturzhöhe auf Bandgegenseite außen über 1m
    23: 11.44, // Zutrittskontrolle
    24: 11.44, // Fluchtürsteuerung / Türwächter
    25: 6.55,  // Fluchtwegsituation
    26: 6.55,  // Fluchwegbeschilderung vorhanden?
    27: 6.55,  // Blindzylinder
    28: 6.55,  // PZ-Zylinder
    29: 14.22, // Beschlagart
    30: 6.55,  // Panikfunktion B / E / usw.
    31: 6.55,  // Fluchtrichtung eingehalten
    32: 6.55,  // Vollpanik (Standflügel)
    33: 9.11,  // Tür einschl. Komponenten in ordentlicher Funktion
  };

  /// Calibrated standard column widths matching reference templates for windows
  static const Map<int, double> _windowColWidths = {
    0: 11.44, // Fenster Nr.
    1: 8.00,  // Etage
    2: 14.22, // Raum Nr.
    3: 20.44, // Sonstiges
    4: 16.00, // Fenstertyp (Dreh/Drehkipp DIN links/rechts)
    5: 14.22, // Material (Alu/Kunststoff/Holz)
    6: 16.00, // Flügelabmaße (Breite x Höhe Flügeltiefe)
    7: 20.44, // Beschläge (Hersteller ArtikelNr.)
    8: 9.11,  // Fenster in Ordnung
    9: 9.11,  // Raffstore in Ordnung
  };
  static const double _defectColWidth = 5.78;
  static const double _notesColWidth = 52.22;

  /// Exports a single inspection job to a dynamically formatted Excel workbook (.xlsx / .xlsm compatible)
  /// matching the exact layout and visual appearance of the reference master templates.
  static Future<File> exportSingleInspection(int inspectionId, String outputPath) async {
    final data = await DatabaseService.getSingleInspectionExportData(inspectionId);
    if (data.isEmpty) {
      throw Exception('Inspektionsdaten nicht gefunden.');
    }

    final insp = data['inspection'] as Map<String, dynamic>;
    final assetTypeLower = insp['assetType']?.toString().toLowerCase() ?? '';
    final isGate = assetTypeLower == 'gate' ||
        assetTypeLower == 'tor' ||
        assetTypeLower == 'tore' ||
        (data['gateSystems'] != null &&
            (data['gateSystems'] as List).isNotEmpty);
    if (isGate) {
      return exportSingleGateInspection(inspectionId, outputPath, data: data);
    }

    final isRwa = (assetTypeLower == 'rwa') ||
        (data['rwaSystems'] != null && (data['rwaSystems'] as List).isNotEmpty);
    if (isRwa) {
      return exportSingleRwaInspection(inspectionId, outputPath, data: data);
    }

    final isWindow = (insp['assetType']?.toString().toLowerCase() == 'window') ||
        (data['windows'] != null && (data['windows'] as List).isNotEmpty);
    if (isWindow) {
      return exportSingleWindowInspection(inspectionId, outputPath, data: data);
    }

    final excel = Excel.createExcel();
    final doors = List<Map<String, dynamic>>.from(data['doors'] as List<Map<String, dynamic>>);

    // Sort doors ascending by Pos. (pos)
    doors.sort((a, b) {
      final posA = (a['pos'] as num?)?.toInt() ?? 999999;
      final posB = (b['pos'] as num?)?.toInt() ?? 999999;
      if (posA != posB) return posA.compareTo(posB);
      final numA = _cleanText(a['doorNumber']);
      final numB = _cleanText(b['doorNumber']);
      return numA.compareTo(numB);
    });

    final String clientName = _cleanText(insp['clientName']);
    final String dateStr = _formatDateValue(insp['date']);
    final String jobNumber = _cleanText(insp['jobNumber']);
    final String objectAddress = _cleanText(insp['objectAddress']);
    final String projectNumber = _cleanText(insp['projectNumber']);
    final String contactPerson = _cleanText(insp['contactPerson']);
    final String inspectorName = _cleanText(insp['inspectorName']);

    final String sheetName = 'Türlisten ${dateStr.replaceAll('-', '.')}';

    final sheet = excel[sheetName];
    if (excel.sheets.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }

    // Collect all distinct error codes & descriptions across doors in this inspection
    final Map<String, String> defectMap = {}; // Key: errorCode/key -> Value: "[code] [description]"
    for (final d in doors) {
      final errors = d['errors'] as List<Map<String, dynamic>>? ?? [];
      for (final e in errors) {
        final code = _cleanText(e['errorCode'] ?? e['code']);
        final desc = _cleanText(e['errorDesc'] ?? e['description']);
        final key = code.isNotEmpty ? code : desc;
        if (key.isNotEmpty) {
          final label = code.isNotEmpty ? (desc.isNotEmpty ? '$code $desc' : code) : desc;
          defectMap[key] = label;
        }
      }
    }
    final sortedDefectKeys = defectMap.keys.toList()..sort();

    // ── STYLING DEFINITIONS MATCHING TEMPLATES ───────────────────────────
    final borderThin = Border(borderStyle: BorderStyle.Thin, borderColorHex: ExcelColor.fromHexString('#000000'));
    final borderThick = Border(borderStyle: BorderStyle.Medium, borderColorHex: ExcelColor.fromHexString('#000000'));

    final fontBlack = ExcelColor.fromHexString('#000000');
    final fillWhite = ExcelColor.fromHexString('#FFFFFF');
    final fillSoftBlue = ExcelColor.fromHexString('#DCE6F1');
    final fillMediumBlue = ExcelColor.fromHexString('#8EA9DB');
    final fillYellow = ExcelColor.fromHexString('#FFFF00');

    const int fixedColsCount = 34;
    final int totalCols = fixedColsCount + sortedDefectKeys.length + 1;
    final int notesColIdx = fixedColsCount + sortedDefectKeys.length;

    final groupDefinitions = <({int start, int end, String label})>[
      (start: 0, end: 5, label: 'Grundinformationen'),
      (start: 6, end: 17, label: 'Türspezifikationen'),
      (start: 18, end: 22, label: 'Installation'),
      (start: 23, end: 32, label: 'Sicherheit & Zugang'),
      (start: 33, end: 33, label: 'okay'),
      if (sortedDefectKeys.isNotEmpty)
        (start: 34, end: 34 + sortedDefectKeys.length - 1, label: ''),
      (start: notesColIdx, end: notesColIdx, label: 'Anmerkung'),
    ];

    // Helper functions to identify perimeter edges of column groups
    // Groups: A-F (0..5), G-K (6..10), L-S (11..18), T-AA (19..26), AB (27), AC-(last error) (28..28+N-1), Anmerkung (notesColIdx)
    bool isLeftEdge(int col) => groupDefinitions.any((g) => g.start == col);
    bool isRightEdge(int col) => groupDefinitions.any((g) => g.end == col);

    // Row 0 Metadata Style (Dicke Rahmenlinien)
    final metaLeftStyle = CellStyle(
      fontSize: 10,
      fontColorHex: fontBlack,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Bottom,
      topBorder: borderThick,
      bottomBorder: borderThick,
      leftBorder: borderThick,
      rightBorder: borderThick,
    );

    final positionBannerLabelStyle = CellStyle(
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillYellow,
      horizontalAlign: HorizontalAlign.Right,
      verticalAlign: VerticalAlign.Center,
      topBorder: borderThick,
      bottomBorder: borderThick,
      leftBorder: borderThick,
      rightBorder: borderThick,
    );

    final positionNumberStyle = CellStyle(
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillYellow,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      topBorder: borderThick,
      bottomBorder: borderThick,
      leftBorder: borderThick,
      rightBorder: borderThick,
    );

    final blankHeaderStyle = CellStyle(
      topBorder: borderThick,
      bottomBorder: borderThick,
      leftBorder: borderThick,
      rightBorder: borderThick,
    );

    // Row 2 Rotated Column Header Base Style (Centered horizontally with 90° rotation and thick outer borders)
    CellStyle getRotatedHeaderStyle(int col, {ExcelColor? bg}) {
      if (bg != null) {
        return CellStyle(
          fontSize: 12,
          rotation: 90,
          fontColorHex: fontBlack,
          backgroundColorHex: bg,
          horizontalAlign: HorizontalAlign.Center,
          textWrapping: TextWrapping.WrapText,
          topBorder: borderThick,
          bottomBorder: borderThick,
          leftBorder: isLeftEdge(col) ? borderThick : borderThin,
          rightBorder: isRightEdge(col) ? borderThick : borderThin,
        );
      }
      return CellStyle(
        fontSize: 12,
        rotation: 90,
        fontColorHex: fontBlack,
        horizontalAlign: HorizontalAlign.Center,
        textWrapping: TextWrapping.WrapText,
        topBorder: borderThick,
        bottomBorder: borderThick,
        leftBorder: isLeftEdge(col) ? borderThick : borderThin,
        rightBorder: isRightEdge(col) ? borderThick : borderThin,
      );
    }

    final Map<int, double> colWidths = {};
    final Map<int, int> rowLineCounts = {};

    // Apply template column widths
    for (int c = 0; c < fixedColsCount; c++) {
      colWidths[c] = _templateColWidths[c] ?? 11.44;
    }
    for (int i = 0; i < sortedDefectKeys.length; i++) {
      colWidths[fixedColsCount + i] = _defectColWidth;
    }
    colWidths[notesColIdx] = _notesColWidth;

    // ── ROW 0: Header Row 1 (Metadata Line & Yellow Position Banner - Dicke Rahmenlinien) ─────
    for (int c = 0; c < totalCols; c++) {
      _setCell(
        sheet,
        colWidths,
        rowLineCounts,
        col: c,
        row: 0,
        text: '',
        style: blankHeaderStyle,
        trackWidth: false,
      );
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0)).cellStyle = blankHeaderStyle;
    }

    final metaText = 'Kunde: $clientName | Objekt: $objectAddress | Datum: $dateStr | Auftragsnr.: $jobNumber | Projekt: $projectNumber | Kontakt Person vor Ort: $contactPerson | Service Techniker: $inspectorName';
    final int metaMergeEnd = (sortedDefectKeys.isNotEmpty) ? 24 : 32;
    for (int c = 0; c <= metaMergeEnd; c++) {
      _setCell(
        sheet,
        colWidths,
        rowLineCounts,
        col: c,
        row: 0,
        text: (c == 0) ? metaText : '',
        style: metaLeftStyle,
        trackWidth: false,
      );
    }
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0),
      CellIndex.indexByColumnRow(columnIndex: metaMergeEnd, rowIndex: 0),
      customValue: TextCellValue(metaText),
    );
    for (int c = 0; c <= metaMergeEnd; c++) {
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0)).cellStyle = metaLeftStyle;
    }

    if (sortedDefectKeys.isNotEmpty) {
      final bannerLabel = jobNumber.isNotEmpty ? 'Mängelbeseitigung $jobNumber, Position:' : 'Angebot, Position:';
      for (int c = 25; c <= 33; c++) {
        _setCell(
          sheet,
          colWidths,
          rowLineCounts,
          col: c,
          row: 0,
          text: (c == 25) ? bannerLabel : '',
          style: positionBannerLabelStyle,
          trackWidth: false,
        );
      }
      sheet.merge(
        CellIndex.indexByColumnRow(columnIndex: 25, rowIndex: 0),
        CellIndex.indexByColumnRow(columnIndex: 33, rowIndex: 0),
        customValue: TextCellValue(bannerLabel),
      );
      for (int c = 25; c <= 33; c++) {
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0)).cellStyle = positionBannerLabelStyle;
      }

      for (int i = 0; i < sortedDefectKeys.length; i++) {
        final colIdx = fixedColsCount + i;
        _setCell(
          sheet,
          colWidths,
          rowLineCounts,
          col: colIdx,
          row: 0,
          text: '${i + 1}',
          style: positionNumberStyle,
          trackWidth: false,
        );
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: colIdx, rowIndex: 0)).cellStyle = positionNumberStyle;
      }
    }

    // ── ROW 1: Header Row 2 (Group Categories Matching Master Template) ──
    for (final group in groupDefinitions) {
      final style = CellStyle(
        bold: true,
        fontSize: 10,
        fontColorHex: fontBlack,
        horizontalAlign: HorizontalAlign.Center,
        verticalAlign: VerticalAlign.Center,
        topBorder: borderThick,
        bottomBorder: borderThick,
        leftBorder: borderThick,
        rightBorder: borderThick,
      );

      for (int c = group.start; c <= group.end; c++) {
        final isLeft = (c == group.start);
        final text = isLeft ? group.label : ' ';

        _setCell(
          sheet,
          colWidths,
          rowLineCounts,
          col: c,
          row: 1,
          text: text,
          style: style,
          trackWidth: false,
        );
      }

      if (group.end > group.start) {
        sheet.merge(
          CellIndex.indexByColumnRow(columnIndex: group.start, rowIndex: 1),
          CellIndex.indexByColumnRow(columnIndex: group.end, rowIndex: 1),
          customValue: TextCellValue(group.label),
        );
      }

      for (int c = group.start; c <= group.end; c++) {
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 1)).cellStyle = style;
      }
    }

    // ── ROW 2: Header Row 3 (90° Rotated Vertical Column Headers) ────────
    final fixedHeaders = [
      'Pos.',
      'Barcode',
      'Tür Nr.',
      'Etage',
      'Raum Nr.',
      'Raumbezeichnung',
      'Türtyp (T30/RS/T90/Panik P/Einbruchschutz WK/usw.)',
      'Zulassungsnummer',
      'Hersteller',
      'Herstellernummer',
      'DoP-Number',
      'Baujahr',
      'Flügelanzahl',
      'Türmaterial / Türart (Alurohrrahmen RRAL / Stahlrohrrahmen RRST / Holz / Stahlblech / usw.)',
      'DIN-Konfiguration',
      'Schließart',
      'Gleitschienen, Schließfolgeregelung, Feststellung',
      'Schloßmaße',
      'FSA/Antrieb',
      'Türschließer auf Bandseite',
      'Türschließer auf Bandgegenseite',
      'Sturzhöhe auf Bandseite innen über 1m',
      'Sturzhöhe auf Bandgegenseite außen über 1m',
      'Zutrittskontrolle',
      'Fluchtürsteuerung \n Türwächter',
      'Fluchtwegsituation',
      'Fluchwegbeschilderung vorhanden?',
      'Blindzylinder',
      'PZ-Zylinder',
      'Beschlagart',
      'Panikfunktion B / E / usw.',
      'Fluchtrichtung eingehalten',
      'Vollpanik (Standflügel)',
      'Tür einschl. Komponenten in ordendlicher Funktion',
    ];

    for (int col = 0; col < fixedHeaders.length; col++) {
      ExcelColor bg = fillWhite;
      // Light-light blue highlight for alternating columns in Sicherheit & Zugang & okay:
      // Columns 25, 27, 29, 31, 33.
      // Columns 0..24 and 26, 28, 30, 32 are white.
      if (col == 25 || col == 27 || col == 29 || col == 31 || col == 33) {
        bg = fillSoftBlue;
      } else {
        bg = fillWhite;
      }

      final headerStyle = getRotatedHeaderStyle(col, bg: bg);
      _setCell(
        sheet,
        colWidths,
        rowLineCounts,
        col: col,
        row: 2,
        text: fixedHeaders[col],
        style: headerStyle,
        trackWidth: false,
      );
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: 2)).cellStyle = headerStyle;
    }

    // Rotated Defect Headers (Row 2)
    for (int i = 0; i < sortedDefectKeys.length; i++) {
      final colIdx = fixedColsCount + i;
      final defectLabel = defectMap[sortedDefectKeys[i]]!;
      final defectStyle = getRotatedHeaderStyle(colIdx);
      _setCell(
        sheet,
        colWidths,
        rowLineCounts,
        col: colIdx,
        row: 2,
        text: defectLabel,
        style: defectStyle,
        trackWidth: false,
      );
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: colIdx, rowIndex: 2)).cellStyle = defectStyle;
    }

    // Header for Anmerkung column (Row 2 is empty cell under group header)
    final notesHeaderStyle = CellStyle(
      topBorder: borderThick,
      bottomBorder: borderThick,
      leftBorder: borderThick,
      rightBorder: borderThick,
    );
    _setCell(
      sheet,
      colWidths,
      rowLineCounts,
      col: notesColIdx,
      row: 2,
      text: '',
      style: notesHeaderStyle,
      trackWidth: false,
    );
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: notesColIdx, rowIndex: 2)).cellStyle = notesHeaderStyle;

    // Accent column indices matching template soft-blue highlight columns
    final accentCols = <int>{19, 21, 25, 27, 29, 31};

    // ── ROW 3+: Data Rows ────────────────────────────────────────────────
    int rowIndex = 3;
    final Map<String, int> defectColumnTotals = {};
    int posCounter = 1;

    for (int r = 0; r < doors.length; r++) {
      final d = doors[r];
      final errors = d['errors'] as List<Map<String, dynamic>>? ?? [];
      final Map<String, int> doorDefectQtyMap = {};
      for (final e in errors) {
        final code = _cleanText(e['errorCode'] ?? e['code']);
        final desc = _cleanText(e['errorDesc'] ?? e['description']);
        final key = code.isNotEmpty ? code : desc;
        final qty = (e['quantity'] as num?)?.toInt() ?? 1;
        if (key.isNotEmpty) {
          doorDefectQtyMap[key] = (doorDefectQtyMap[key] ?? 0) + qty;
        }
      }

      // Compile door notes including extended properties if present
      final List<String> noteParts = [];
      final userNotes = _cleanNoteText(d['notes'] ?? d['junctionNotes'], 80);
      if (userNotes.isNotEmpty) {
        noteParts.add(userNotes);
      }
      final combinedNotes = noteParts.join('; ');

      final barcodeVal = _cleanText(d['doorAlias']).isNotEmpty ? _cleanText(d['doorAlias']) : _cleanText(d['barcode']);
      final doorNumVal = _cleanText(d['doorNumber']).isNotEmpty ? _cleanText(d['doorNumber']) : barcodeVal;

      final doorValues = [
        '${d['pos'] ?? posCounter}',
        barcodeVal,
        doorNumVal,
        _formatFloor(d['floor']),
        _cleanText(d['roomNumber'].toString().isNotEmpty ? d['roomNumber'] : '-'),
        _wrapText(_cleanText(d['roomDesignation']), 40),
        _wrapText(_cleanText(d['doorType']), 30),
        _cleanText(d['approvalNumber']),
        _wrapText(_cleanText(d['manufacturer']), 30),
        _cleanText(d['manufacturerNumber']),
        _cleanText(d['dopNumber']),
        _cleanText(d['manufactureYear']),
        '${d['wingCount'] ?? 1}',
        _wrapText(_cleanText(d['material']), 30),
        _cleanText(d['dinConfiguration']),
        _wrapText(_cleanText(d['closerType']), 25),
        _wrapText(_cleanText(d['closingSequenceSystem']), 14),
        _wrapText(_cleanText(d['lockDimensions']), 12),
        _formatDateValue(d['fsaDriveAcceptanceDate']),
        _xStr(d['closerOnHingeSide']),
        _xStr(d['closerOnOppositeSide']),
        _formatLintelHeight(d['lintelHeightInsideOver1m'] ?? d['lintelHeightUnder1m'], d['lintelHeightInsideValue'] ?? d['lintelHeightValue']),
        _formatLintelHeight(d['lintelHeightOutsideOver1m'] ?? d['lintelHeightOver1m'], d['lintelHeightOutsideValue']),
        _formatAccessControl(d['accessControl']),
        _formatEscapeDoorControl(d['escapeDoorControl']),
        _xStr(d['escapeRouteSituation']),
        _xStr(d['escapeRouteSignage']),
        _xStr(d['blindCylinder']),
        _xStr(d['pzCylinder']),
        _wrapText(_cleanText(d['fittingType']), 25),
        _wrapText(_cleanText(d['panicFunction']), 25),
        _xStr(d['escapeDirectionRespected']),
        _xStr(d['fullPanicStandWing']),
        _jnStr(d['doorFunctionOK']),
      ];

      final bool isLastDoorRow = (r == doors.length - 1);

      for (int c = 0; c < doorValues.length; c++) {
        ExcelColor cellBg = fillWhite;
        if (accentCols.contains(c)) {
          cellBg = fillSoftBlue;
        } else if (c == 33) {
          // Okay column: light blue background for 'J', light-light blue for 'N'
          final isOk = (doorValues[c] == 'J');
          cellBg = isOk ? fillMediumBlue : fillSoftBlue;
        }

        final cellStyle = CellStyle(
          fontSize: 10,
          fontColorHex: fontBlack,
          backgroundColorHex: cellBg,
          horizontalAlign: HorizontalAlign.Center,
          verticalAlign: VerticalAlign.Center,
          textWrapping: TextWrapping.WrapText,
          topBorder: (r == 0) ? borderThick : borderThin,
          bottomBorder: isLastDoorRow ? borderThick : borderThin,
          leftBorder: isLeftEdge(c) ? borderThick : borderThin,
          rightBorder: isRightEdge(c) ? borderThick : borderThin,
        );

        _setCell(
          sheet,
          colWidths,
          rowLineCounts,
          col: c,
          row: rowIndex,
          text: doorValues[c],
          style: cellStyle,
          trackWidth: false,
        );
      }

      // Defect quantities
      for (int i = 0; i < sortedDefectKeys.length; i++) {
        final key = sortedDefectKeys[i];
        final colIdx = fixedColsCount + i;
        String valText = '';
        if (doorDefectQtyMap.containsKey(key)) {
          final qty = doorDefectQtyMap[key]!;
          valText = '$qty';
          defectColumnTotals[key] = (defectColumnTotals[key] ?? 0) + qty;
        }
        final defectCellStyle = CellStyle(
          fontSize: 10,
          fontColorHex: fontBlack,
          backgroundColorHex: fillWhite,
          horizontalAlign: HorizontalAlign.Center,
          verticalAlign: VerticalAlign.Center,
          textWrapping: TextWrapping.WrapText,
          topBorder: (r == 0) ? borderThick : borderThin,
          bottomBorder: isLastDoorRow ? borderThick : borderThin,
          leftBorder: isLeftEdge(colIdx) ? borderThick : borderThin,
          rightBorder: isRightEdge(colIdx) ? borderThick : borderThin,
        );
        _setCell(
          sheet,
          colWidths,
          rowLineCounts,
          col: colIdx,
          row: rowIndex,
          text: valText,
          style: defectCellStyle,
          trackWidth: false,
        );
      }

      // Anmerkung Cell
      final noteCellStyle = CellStyle(
        fontSize: 10,
        fontColorHex: fontBlack,
        backgroundColorHex: fillWhite,
        horizontalAlign: HorizontalAlign.Center,
        verticalAlign: VerticalAlign.Center,
        textWrapping: TextWrapping.WrapText,
        topBorder: (r == 0) ? borderThick : borderThin,
        bottomBorder: isLastDoorRow ? borderThick : borderThin,
        leftBorder: borderThick,
        rightBorder: borderThick,
      );
      _setCell(
        sheet,
        colWidths,
        rowLineCounts,
        col: notesColIdx,
        row: rowIndex,
        text: combinedNotes,
        style: noteCellStyle,
        trackWidth: false,
      );

      rowIndex++;
      posCounter++;
    }

    // ── BOTTOM SUMMARY ROW: Total Sums ───────────────────────────────────
    for (int c = 0; c < totalCols; c++) {
      ExcelColor bg = fillWhite;
      if (c >= 30 && c <= 33) {
        // Columns 30, 31, 32, 33 are light-light blue
        bg = fillSoftBlue;
      } else if (c >= fixedColsCount && c < notesColIdx) {
        // Dynamic inserted columns of errors are light-light blue
        bg = fillSoftBlue;
      } else {
        // Columns 0..29 and Anmerkung (notesColIdx) are white
        bg = fillWhite;
      }

      final summaryCellStyle = CellStyle(
        bold: true,
        fontSize: 10,
        fontColorHex: fontBlack,
        backgroundColorHex: bg,
        horizontalAlign: (c >= 30 && c <= 33) ? HorizontalAlign.Center : ((c == 0) ? HorizontalAlign.Right : HorizontalAlign.Center),
        verticalAlign: VerticalAlign.Center,
        topBorder: borderThick,
        bottomBorder: borderThick,
        leftBorder: isLeftEdge(c) ? borderThick : borderThin,
        rightBorder: isRightEdge(c) ? borderThick : borderThin,
      );
      _setCell(
        sheet,
        colWidths,
        rowLineCounts,
        col: c,
        row: rowIndex,
        text: '',
        style: summaryCellStyle,
        trackWidth: false,
      );
    }

    // Merge A to AD (columns 0 to 29) in white
    final emptySpanStyle = CellStyle(
      bold: true,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      topBorder: borderThick,
      bottomBorder: borderThick,
      leftBorder: borderThick,
      rightBorder: borderThick,
    );
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIndex),
      CellIndex.indexByColumnRow(columnIndex: 29, rowIndex: rowIndex),
      customValue: TextCellValue(''),
    );
    for (int c = 0; c <= 29; c++) {
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: rowIndex)).cellStyle = emptySpanStyle;
    }

    // Merge AE to AH (columns 30 to 33) with light-light blue background and label "Summe für Mängelbeseitigung"
    final blueSpanStyle = CellStyle(
      bold: true,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillSoftBlue,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      topBorder: borderThick,
      bottomBorder: borderThick,
      leftBorder: borderThick,
      rightBorder: borderThick,
    );
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 30, rowIndex: rowIndex),
      CellIndex.indexByColumnRow(columnIndex: 33, rowIndex: rowIndex),
      customValue: TextCellValue('Summe für Mängelbeseitigung'),
    );
    for (int c = 30; c <= 33; c++) {
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: rowIndex)).cellStyle = blueSpanStyle;
    }

    for (int i = 0; i < sortedDefectKeys.length; i++) {
      final key = sortedDefectKeys[i];
      final colIdx = fixedColsCount + i;
      final total = defectColumnTotals[key] ?? 0;
      final summaryDefectStyle = CellStyle(
        bold: true,
        fontSize: 10,
        fontColorHex: fontBlack,
        backgroundColorHex: fillSoftBlue,
        horizontalAlign: HorizontalAlign.Center,
        verticalAlign: VerticalAlign.Center,
        topBorder: borderThick,
        bottomBorder: borderThick,
        leftBorder: isLeftEdge(colIdx) ? borderThick : borderThin,
        rightBorder: isRightEdge(colIdx) ? borderThick : borderThin,
      );
      _setCell(
        sheet,
        colWidths,
        rowLineCounts,
        col: colIdx,
        row: rowIndex,
        text: '$total',
        style: summaryDefectStyle,
        trackWidth: false,
      );
    }

    // Anmerkung column in summary row (white colored)
    final noteSummaryStyle = CellStyle(
      bold: true,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      topBorder: borderThick,
      bottomBorder: borderThick,
      leftBorder: borderThick,
      rightBorder: borderThick,
    );
    _setCell(
      sheet,
      colWidths,
      rowLineCounts,
      col: notesColIdx,
      row: rowIndex,
      text: '',
      style: noteSummaryStyle,
      trackWidth: false,
    );

    // Apply exact template dimensions
    for (final entry in colWidths.entries) {
      sheet.setColumnWidth(entry.key, entry.value);
    }

    // Row heights:
    // Row 0: 18.75pt
    // Row 1: 52.5pt
    // Row 2: 201.75pt (Header matrix)
    // Data rows: 33.0pt (or taller for multi-line values, ensuring M, N and notes are fully visible)
    sheet.setRowHeight(0, 18.75);
    sheet.setRowHeight(1, 52.50);
    sheet.setRowHeight(2, 201.75);

    for (int r = 3; r < rowIndex; r++) {
      final lines = rowLineCounts[r] ?? 1;
      sheet.setRowHeight(r, max(33.0, lines * 17.0));
    }
    sheet.setRowHeight(rowIndex, 25.0);

    final file = File(outputPath);
    await file.parent.create(recursive: true);
    final rawBytes = excel.save();
    if (rawBytes != null) {
      final finalBytes = _injectPrintHeaderAndLogo(rawBytes, sheetName: sheetName);
      await file.writeAsBytes(finalBytes);
    }
    return file;
  }

  static List<int>? _getLogoBytes() {
    final candidatePaths = [
      'test/test_data/GottsbergLogo.png',
      p.join(Directory.current.path, 'test', 'test_data', 'GottsbergLogo.png'),
    ];
    for (final p in candidatePaths) {
      try {
        final f = File(p);
        if (f.existsSync()) {
          return f.readAsBytesSync();
        }
      } catch (_) {}
    }
    return null;
  }

  static List<int> _injectPrintHeaderAndLogo(
    List<int> xlsxBytes, {
    String sheetName = '',
    String headerTitle = 'Prüfprotokol Türen',
  }) {
    try {
      final archive = ZipDecoder().decodeBytes(xlsxBytes);
      final newArchive = Archive();

      final logoBytes = _getLogoBytes();
      final hasLogo = logoBytes != null && logoBytes.isNotEmpty;

      // 1. Process existing files in archive
      for (final file in archive.files) {
        if (!file.isFile) continue;
        final name = file.name;

        // Clean out any unused empty drawings from package:excel
        if (name.startsWith('xl/drawings/drawing')) {
          continue;
        }

        if (name == '[Content_Types].xml') {
          var xmlStr = utf8.decode(file.content as List<int>);
          xmlStr = xmlStr.replaceAll(
            RegExp(r'<Override[^>]*PartName="/xl/drawings/drawing[^"]*"[^>]*/>'),
            '',
          );
          if (hasLogo && !xmlStr.contains('Extension="vml"')) {
            xmlStr = xmlStr.replaceFirst(
              '</Types>',
              '<Default Extension="vml" ContentType="application/vnd.openxmlformats-officedocument.vmlDrawing"/>'
              '<Default Extension="png" ContentType="image/png"/></Types>',
            );
          }
          final bytes = utf8.encode(xmlStr);
          newArchive.addFile(ArchiveFile(name, bytes.length, bytes));
        } else if (name == 'xl/styles.xml') {
          var xmlStr = utf8.decode(file.content as List<int>);
          // Ensure applyBorder="1" on every <xf> with borderId != "0"
          // and applyFont="1" on every <xf> with fontId != "0"
          xmlStr = xmlStr.replaceAllMapped(
            RegExp(r'<xf\b([^>]*?)(/?)>'),
            (m) {
              var attrs = m.group(1)!;
              final slash = m.group(2)!;
              final borderMatch = RegExp(r'borderId="([1-9]\d*)"').firstMatch(attrs);
              if (borderMatch != null && !attrs.contains('applyBorder=')) {
                attrs += ' applyBorder="1"';
              }
              final fontMatch = RegExp(r'fontId="([1-9]\d*)"').firstMatch(attrs);
              if (fontMatch != null && !attrs.contains('applyFont=')) {
                attrs += ' applyFont="1"';
              }
              return '<xf$attrs$slash>';
            },
          );
          final bytes = utf8.encode(xmlStr);
          newArchive.addFile(ArchiveFile(name, bytes.length, bytes));
        } else if (name == 'xl/worksheets/sheet1.xml') {
          var xmlStr = utf8.decode(file.content as List<int>);

          // Strip any conflicting elements
          xmlStr = xmlStr.replaceAll(RegExp(r'<drawing[^>]*/>'), '');
          xmlStr = xmlStr.replaceAll(RegExp(r'<pageMargins[^>]*/>'), '');
          xmlStr = xmlStr.replaceAll(RegExp(r'<headerFooter[\s\S]*?</headerFooter>'), '');
          xmlStr = xmlStr.replaceAll(RegExp(r'<legacyDrawingHF[^>]*/>'), '');
          xmlStr = xmlStr.replaceAll(RegExp(r'<pageSetup[^>]*/>'), '');

          // Insert sheetPr right before <dimension for fitToPage print scaling
          const sheetPrXml = '<sheetPr><pageSetUpPr fitToPage="1"/></sheetPr>';
          if (xmlStr.contains('<sheetPr>')) {
            xmlStr = xmlStr.replaceFirst('<sheetPr>', '<sheetPr><pageSetUpPr fitToPage="1"/>');
          } else if (xmlStr.contains('<sheetPr/>')) {
            xmlStr = xmlStr.replaceFirst('<sheetPr/>', sheetPrXml);
          } else if (xmlStr.contains('<dimension')) {
            xmlStr = xmlStr.replaceFirst('<dimension', '$sheetPrXml<dimension');
          } else {
            xmlStr = xmlStr.replaceFirstMapped(
              RegExp(r'<worksheet\b[^>]*>'),
              (m) => '${m.group(0)}$sheetPrXml',
            );
          }

          // Freeze panes for Rows 1 to 3 (A4 active cell)
          final freezeXml =
              '<sheetViews><sheetView tabSelected="1" workbookViewId="0"><pane ySplit="3" topLeftCell="A4" activePane="bottomLeft" state="frozen"/><selection pane="bottomLeft" activeCell="A4" sqref="A4"/></sheetView></sheetViews>';
          if (xmlStr.contains('<sheetViews>')) {
            xmlStr = xmlStr.replaceAll(RegExp(r'<sheetViews>[\s\S]*?</sheetViews>'), freezeXml);
          } else if (xmlStr.contains('<sheetFormatPr')) {
            xmlStr = xmlStr.replaceFirst('<sheetFormatPr', '$freezeXml<sheetFormatPr');
          }

          final headerText = hasLogo
              ? '&amp;L&amp;14&amp;&quot;-,Fett&quot;$headerTitle&amp;R&amp;G'
              : '&amp;L&amp;14&amp;&quot;-,Fett&quot;$headerTitle';

          // Landscape Fit-to-1-page-wide setup matching master template
          final printSetupXml =
              '<pageMargins left="0.25" right="0.25" top="0.75" bottom="0.5" header="0.3" footer="0.3"/>'
              '<pageSetup paperSize="8" orientation="landscape" fitToWidth="1" fitToHeight="0"/>'
              '<headerFooter><oddHeader>$headerText</oddHeader><evenHeader>$headerText</evenHeader></headerFooter>'
              '${hasLogo ? '<legacyDrawingHF r:id="rId1"/>' : ''}';

          xmlStr = xmlStr.replaceFirst('</worksheet>', '$printSetupXml</worksheet>');
          final bytes = utf8.encode(xmlStr);
          newArchive.addFile(ArchiveFile(name, bytes.length, bytes));
        } else if (name == 'xl/workbook.xml') {
          var xmlStr = utf8.decode(file.content as List<int>);
          final targetSheet = sheetName.isNotEmpty
              ? sheetName
              : (RegExp(r'<sheet [^>]*name="([^"]+)"').firstMatch(xmlStr)?.group(1) ?? '');
          if (targetSheet.isNotEmpty) {
            final printTitleXml =
                '<definedNames><definedName name="_xlnm.Print_Titles" localSheetId="0">\'$targetSheet\'!\$1:\$3</definedName></definedNames>';
            if (xmlStr.contains('<definedNames/>')) {
              xmlStr = xmlStr.replaceFirst('<definedNames/>', printTitleXml);
            } else if (xmlStr.contains('<definedNames>')) {
              xmlStr = xmlStr.replaceFirst(
                '<definedNames>',
                '<definedNames><definedName name="_xlnm.Print_Titles" localSheetId="0">\'$targetSheet\'!\$1:\$3</definedName>',
              );
            } else if (xmlStr.contains('<calcPr')) {
              xmlStr = xmlStr.replaceFirst('<calcPr', '$printTitleXml<calcPr');
            } else {
              xmlStr = xmlStr.replaceFirst('</workbook>', '$printTitleXml</workbook>');
            }
          }
          final bytes = utf8.encode(xmlStr);
          newArchive.addFile(ArchiveFile(name, bytes.length, bytes));
        } else if (name == 'xl/worksheets/_rels/sheet1.xml.rels') {
          if (hasLogo) {
            final relsXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
                '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
                '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/vmlDrawing" Target="../drawings/vmlDrawing1.vml"/>'
                '</Relationships>';
            final bytes = utf8.encode(relsXml);
            newArchive.addFile(ArchiveFile(name, bytes.length, bytes));
          }
        } else {
          newArchive.addFile(file);
        }
      }

      // 2. Add missing relationships / drawings / media if needed
      if (hasLogo) {
        if (newArchive.findFile('xl/worksheets/_rels/sheet1.xml.rels') == null) {
          final relsXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
              '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
              '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/vmlDrawing" Target="../drawings/vmlDrawing1.vml"/>'
              '</Relationships>';
          final bytes = utf8.encode(relsXml);
          newArchive.addFile(ArchiveFile('xl/worksheets/_rels/sheet1.xml.rels', bytes.length, bytes));
        }

        newArchive.addFile(ArchiveFile('xl/media/image1.png', logoBytes.length, logoBytes));

        final vmlXml = '<xml xmlns:v="urn:schemas-microsoft-com:vml"\n'
            ' xmlns:o="urn:schemas-microsoft-com:office:office"\n'
            ' xmlns:x="urn:schemas-microsoft-com:office:excel">\n'
            ' <o:shapelayout v:ext="edit">\n'
            '  <o:idmap v:ext="edit" data="1"/>\n'
            ' </o:shapelayout><v:shapetype id="_x0000_t75" coordsize="21600,21600" o:spt="75"\n'
            '  o:preferrelative="t" path="m@4@5l@4@11@9@11@9@5xe" filled="f" stroked="f">\n'
            '  <v:stroke joinstyle="miter"/>\n'
            '  <v:formulas>\n'
            '   <v:f eqn="if lineDrawn pixelLineWidth 0"/>\n'
            '   <v:f eqn="sum @0 1 0"/>\n'
            '   <v:f eqn="sum 0 0 @1"/>\n'
            '   <v:f eqn="prod @2 1 2"/>\n'
            '   <v:f eqn="prod @3 21600 pixelWidth"/>\n'
            '   <v:f eqn="prod @3 21600 pixelHeight"/>\n'
            '   <v:f eqn="sum @0 0 1"/>\n'
            '   <v:f eqn="prod @6 1 2"/>\n'
            '   <v:f eqn="prod @7 21600 pixelWidth"/>\n'
            '   <v:f eqn="sum @8 21600 0"/>\n'
            '   <v:f eqn="prod @7 21600 pixelHeight"/>\n'
            '   <v:f eqn="sum @10 21600 0"/>\n'
            '  </v:formulas>\n'
            '  <v:path o:extrusionok="f" gradientshapeok="t" o:connecttype="rect"/>\n'
            '  <o:lock v:ext="edit" aspectratio="t"/>\n'
            ' </v:shapetype><v:shape id="RH" o:spid="_x0000_s1025" type="#_x0000_t75"\n'
            '  style=\'position:absolute;margin-left:0;margin-top:0;width:148.5pt;height:35.25pt;\n'
            '  z-index:1\'>\n'
            '  <v:imagedata o:relid="rId1" o:title="GottsbergLogo"/>\n'
            '  <o:lock v:ext="edit" rotation="t"/>\n'
            ' </v:shape></xml>';
        final vmlBytes = utf8.encode(vmlXml);
        newArchive.addFile(ArchiveFile('xl/drawings/vmlDrawing1.vml', vmlBytes.length, vmlBytes));

        final vmlRelsXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
            '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/image1.png"/>'
            '</Relationships>';
        final vmlRelsBytes = utf8.encode(vmlRelsXml);
        newArchive.addFile(ArchiveFile('xl/drawings/_rels/vmlDrawing1.vml.rels', vmlRelsBytes.length, vmlRelsBytes));
      }

      final encoded = ZipEncoder().encode(newArchive);
      return encoded ?? xlsxBytes;
    } catch (e) {
      print('Warning: Failed to inject print header/logo: $e');
      return xlsxBytes;
    }
  }

  static const List<String> _defaultRwaChecklistItems = [
    'RWA-Klappen',
    'Antriebe',
    'Verriegelung',
    'Beschläge',
    'Feuertaster',
    'Lüftungstaster',
    'Rauch/wärmemelder',
    'Rauchabzugszentrale',
    'Notstrombatterie',
    'Anlage ausgelöst',
    'Anlage geschlossen',
    'Fremdansteuerung',
  ];

  /// Populates a worksheet with a single RWA-Anlage inspection formatted 1:1
  /// after the customer reference template ("Checkliste für Wartung - RWA-Anlagen").
  /// Returns the 1-based index of the last populated row (33 for the standard 12 items).
  static int _populateRwaSheet(
    Sheet sheet,
    Map<String, dynamic> insp,
    Map<String, dynamic> rwa,
  ) {
    final borderThin = Border(
      borderStyle: BorderStyle.Thin,
      borderColorHex: ExcelColor.fromHexString('#000000'),
    );
    final borderMedium = Border(
      borderStyle: BorderStyle.Medium,
      borderColorHex: ExcelColor.fromHexString('#000000'),
    );

    final fontBlack = ExcelColor.fromHexString('#000000');
    final fontRed = ExcelColor.fromHexString('#FF0000');
    final fillWhite = ExcelColor.fromHexString('#FFFFFF');
    // Reference fill: theme="0" tint="-0.15" => #D9D9D9
    final fillGray = ExcelColor.fromHexString('#D9D9D9');
    final arial = getFontFamily(FontFamily.Arial);

    // ── Reference CellStyles ────────────────────────────────────────────────
    // Row 1 ("Objekt:"): seamless box across A1:C1 (no divider between A1 and B1)
    final objLabelStyle = CellStyle(
      fontFamily: arial,
      fontSize: 12,
      bold: true,
      fontColorHex: fontBlack,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Top,
      leftBorder: borderThin,
      topBorder: borderThin,
      bottomBorder: borderThin,
    );
    final objValueLeftStyle = CellStyle(
      fontFamily: arial,
      fontSize: 12,
      fontColorHex: fontBlack,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      topBorder: borderThin,
      bottomBorder: borderThin,
    );
    final objValueRightStyle = CellStyle(
      fontFamily: arial,
      fontSize: 12,
      fontColorHex: fontBlack,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      topBorder: borderThin,
      bottomBorder: borderThin,
      rightBorder: borderThin,
    );

    // Row 2 ("RWA-System:"): grey header strip (#D9D9D9)
    final rwaSysLabelStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      bold: true,
      fontColorHex: fontBlack,
      backgroundColorHex: fillGray,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      leftBorder: borderThin,
      rightBorder: borderThin,
      topBorder: borderThin,
      bottomBorder: borderThin,
    );
    final rwaSysValueLeftStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillGray,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      leftBorder: borderThin,
      topBorder: borderThin,
      bottomBorder: borderThin,
    );
    final rwaSysValueRightStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillGray,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      rightBorder: borderThin,
      topBorder: borderThin,
      bottomBorder: borderThin,
    );

    // Rows 3..14: System property rows (thin grid, merged B:C)
    final propLabelStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      leftBorder: borderThin,
      rightBorder: borderThin,
      topBorder: borderThin,
      bottomBorder: borderThin,
    );
    final propValueLeftStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      leftBorder: borderThin,
      topBorder: borderThin,
      bottomBorder: borderThin,
    );
    final propValueRightStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      rightBorder: borderThin,
      topBorder: borderThin,
      bottomBorder: borderThin,
    );

    // Row 15: Bottom spacer row of top block with MEDIUM bottom border
    final sepRowLabelStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      leftBorder: borderThin,
      rightBorder: borderThin,
      topBorder: borderThin,
      bottomBorder: borderMedium,
    );
    final sepRowLeftStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      leftBorder: borderThin,
      topBorder: borderThin,
      bottomBorder: borderMedium,
    );
    final sepRowRightStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      rightBorder: borderThin,
      topBorder: borderThin,
      bottomBorder: borderMedium,
    );

    // Row 16: Checklist header ("Einrichtung | Ergebnis | Anmerkungen")
    final checklistHeaderStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      bold: true,
      fontColorHex: fontBlack,
      backgroundColorHex: fillGray,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      leftBorder: borderThin,
      rightBorder: borderThin,
      topBorder: borderMedium,
      bottomBorder: borderThin,
    );

    // Rows 17..31: Checklist data & empty rows
    final checklistNameStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      leftBorder: borderThin,
      rightBorder: borderThin,
      topBorder: borderThin,
      bottomBorder: borderThin,
    );
    final checklistResultStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      bold: true,
      fontColorHex: fontBlack,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      leftBorder: borderThin,
      rightBorder: borderThin,
      topBorder: borderThin,
      bottomBorder: borderThin,
    );
    final checklistResultDefectStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      bold: true,
      fontColorHex: fontRed,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      leftBorder: borderThin,
      rightBorder: borderThin,
      topBorder: borderThin,
      bottomBorder: borderThin,
    );
    final checklistNoteStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      leftBorder: borderThin,
      rightBorder: borderThin,
      topBorder: borderThin,
      bottomBorder: borderThin,
    );
    final checklistNoteDefectStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      fontColorHex: fontRed,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      leftBorder: borderThin,
      rightBorder: borderThin,
      topBorder: borderThin,
      bottomBorder: borderThin,
    );
    final checklistEmptyCellStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      leftBorder: borderThin,
      rightBorder: borderThin,
      topBorder: borderThin,
      bottomBorder: borderThin,
    );

    // Footer label row (Row 32): grey #D9D9D9, NO bottom border (joins with Row 33)
    final footerLabelColAStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillGray,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Top,
      leftBorder: borderThin,
      rightBorder: borderThin,
      topBorder: borderThin,
    );
    final footerLabelLeftStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillGray,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Top,
      leftBorder: borderThin,
      topBorder: borderThin,
    );
    final footerLabelRightStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillGray,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Top,
      rightBorder: borderThin,
      topBorder: borderThin,
    );

    // Footer value/signature row (Row 33): white, NO top border (joins with Row 32)
    final footerValueColAStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      leftBorder: borderThin,
      rightBorder: borderThin,
      bottomBorder: borderThin,
    );
    final footerValueLeftStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      leftBorder: borderThin,
      bottomBorder: borderThin,
    );
    final footerValueRightStyle = CellStyle(
      fontFamily: arial,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      rightBorder: borderThin,
      bottomBorder: borderThin,
    );

    int estimateLines(String text, int charsPerLine) {
      if (text.isEmpty) return 1;
      int total = 0;
      for (final line in text.split('\n')) {
        total += max(1, (line.length / charsPerLine).ceil());
      }
      return total;
    }

    void writeMergedBC({
      required int row,
      required String colAText,
      required String colBText,
      required CellStyle styleA,
      required CellStyle styleB,
      required CellStyle styleC,
    }) {
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: row))
        ..value = TextCellValue(colAText)
        ..cellStyle = styleA;
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: row))
        ..value = TextCellValue(colBText)
        ..cellStyle = styleB;
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: row))
        ..value = TextCellValue('')
        ..cellStyle = styleC;

      sheet.merge(
        CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: row),
        CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: row),
        customValue: TextCellValue(colBText),
      );

      // Re-apply left/right border styles on both ends of the merged range
      sheet
          .cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: row))
          .cellStyle = styleB;
      sheet
          .cell(CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: row))
          .cellStyle = styleC;
    }

    // ── Row 1 (index 0): Objekt ─────────────────────────────────────────────
    String objText = _cleanText(rwa['objectAddress']);
    if (objText.isEmpty) {
      objText = _cleanText(insp['objectAddress']);
    }
    final building = _cleanText(rwa['building']);
    final floor = _cleanText(rwa['floor']);
    final room = _cleanText(rwa['room']);
    final locExtras = <String>[];
    if (building.isNotEmpty &&
        !objText.toLowerCase().contains(building.toLowerCase())) {
      locExtras.add(building);
    }
    if (floor.isNotEmpty &&
        !objText.toLowerCase().contains(floor.toLowerCase())) {
      locExtras.add(floor);
    }
    if (room.isNotEmpty &&
        !objText.toLowerCase().contains(room.toLowerCase())) {
      locExtras.add(room);
    }
    if (locExtras.isNotEmpty) {
      objText = objText.isNotEmpty
          ? '$objText\n${locExtras.join(' | ')}'
          : locExtras.join(' | ');
    }

    writeMergedBC(
      row: 0,
      colAText: 'Objekt:',
      colBText: objText,
      styleA: objLabelStyle,
      styleB: objValueLeftStyle,
      styleC: objValueRightStyle,
    );
    sheet.setRowHeight(0, max(30.0, estimateLines(objText, 50) * 16.5));

    // ── Row 2 (index 1): RWA-System ─────────────────────────────────────────
    final systemTypeText = _cleanText(rwa['systemType']).isNotEmpty
        ? _cleanText(rwa['systemType'])
        : 'elektromotorisch';
    writeMergedBC(
      row: 1,
      colAText: 'RWA-System:',
      colBText: systemTypeText,
      styleA: rwaSysLabelStyle,
      styleB: rwaSysValueLeftStyle,
      styleC: rwaSysValueRightStyle,
    );
    sheet.setRowHeight(1, 19.95);

    // ── Rows 3..13 (indices 2..12): 11 System Properties in Reference Order ─
    String specOrDash(dynamic val) {
      final s = _cleanText(val);
      return s.isEmpty ? '-' : s;
    }

    final systemProps = <List<String>>[
      ['Zentrale Typ', specOrDash(rwa['centralType'])],
      ['Feuertaster', specOrDash(rwa['fireButtonSpec'])],
      ['Rauch/Wärmemelder', specOrDash(rwa['smokeDetectorSpec'])],
      ['Antriebe', specOrDash(rwa['actuatorSpec'])],
      ['Lüftungstaster', specOrDash(rwa['ventilationButtonSpec'])],
      ['Notstrombatterie', specOrDash(rwa['emergencyPowerSpec'])],
      ['CO2- Flaschen', specOrDash(rwa['co2BottleSpec'])],
      ['Thermoflasche', specOrDash(rwa['thermalBottleSpec'])],
      ['RWA-Klappen', specOrDash(rwa['rwaFlapSpec'])],
      ['Lüftungsklappen', specOrDash(rwa['ventilationFlapSpec'])],
      ['Dämpfer', specOrDash(rwa['damperSpec'])],
    ];

    int rowIdx = 2;
    for (final prop in systemProps) {
      writeMergedBC(
        row: rowIdx,
        colAText: prop[0],
        colBText: prop[1],
        styleA: propLabelStyle,
        styleB: propValueLeftStyle,
        styleC: propValueRightStyle,
      );
      final lines = estimateLines(prop[1], 55);
      sheet.setRowHeight(rowIdx, max(19.95, lines * 15.0));
      rowIdx++;
    }

    // ── Rows 14 & 15 (indices 13 & 14): 2 Framed Spacer Rows (Row 15 = medium bottom) ─
    writeMergedBC(
      row: rowIdx,
      colAText: '',
      colBText: '',
      styleA: propLabelStyle,
      styleB: propValueLeftStyle,
      styleC: propValueRightStyle,
    );
    sheet.setRowHeight(rowIdx, 19.95);
    rowIdx++;

    writeMergedBC(
      row: rowIdx,
      colAText: '',
      colBText: '',
      styleA: sepRowLabelStyle,
      styleB: sepRowLeftStyle,
      styleC: sepRowRightStyle,
    );
    sheet.setRowHeight(rowIdx, 19.95);
    rowIdx++;

    // ── Row 16 (index 15): Checklist Header (grey #D9D9D9, medium top border) ─
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIdx))
      ..value = TextCellValue('Einrichtung')
      ..cellStyle = checklistHeaderStyle;
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIdx))
      ..value = TextCellValue('Ergebnis')
      ..cellStyle = checklistHeaderStyle;
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: rowIdx))
      ..value = TextCellValue('Anmerkungen')
      ..cellStyle = checklistHeaderStyle;
    sheet.setRowHeight(rowIdx, 24.0);
    rowIdx++;

    // ── Rows 17..28: Checklist Items ────────────────────────────────────────
    final rawSettings = List<Map<String, dynamic>>.from(
        rwa['settings'] as List<dynamic>? ?? []);
    final settings = rawSettings.isNotEmpty
        ? rawSettings
        : _defaultRwaChecklistItems
            .map((name) => <String, dynamic>{
                  'settingName': name,
                  'result': 'OK',
                  'rawResult': 'I.O',
                  'annotation': '',
                })
            .toList();
    final errors =
        List<Map<String, dynamic>>.from(rwa['errors'] as List<dynamic>? ?? []);

    for (final s in settings) {
      final sName = _cleanText(s['settingName']);
      final res = _cleanText(s['result']).toUpperCase();
      final storedRaw = _cleanText(s['rawResult']);
      final displayRes = storedRaw.isNotEmpty
          ? storedRaw
          : (res == 'DEFECT'
              ? 'X'
              : (res == 'NOT_PRESENT' ? 'n.v' : 'I.O'));
      var annotation = _cleanText(s['annotation']);

      final matchingErrors = errors
          .where((e) =>
              _cleanText(e['settingName']).toLowerCase() == sName.toLowerCase())
          .toList();
      if (matchingErrors.isNotEmpty) {
        final errNotes = matchingErrors.map((e) {
          final code = _cleanText(e['errorCode']);
          final note = _cleanText(e['notes']);
          final desc = _cleanText(e['errorDesc']);
          final detail = note.isNotEmpty ? note : desc;
          if (code.isNotEmpty && detail.isNotEmpty) return '$code: $detail';
          return detail.isNotEmpty ? detail : code;
        }).where((t) => t.isNotEmpty).join('; ');
        if (errNotes.isNotEmpty && !annotation.contains(errNotes)) {
          annotation =
              annotation.isNotEmpty ? '$annotation ($errNotes)' : errNotes;
        }
      }

      final isDefect = res == 'DEFECT' ||
          displayRes.toLowerCase() == 'x' ||
          matchingErrors.isNotEmpty;

      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIdx))
        ..value = TextCellValue(sName)
        ..cellStyle = checklistNameStyle;
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIdx))
        ..value = TextCellValue(displayRes)
        ..cellStyle =
            isDefect ? checklistResultDefectStyle : checklistResultStyle;
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: rowIdx))
        ..value = TextCellValue(annotation)
        ..cellStyle = isDefect ? checklistNoteDefectStyle : checklistNoteStyle;

      final lines = max(
        estimateLines(sName, 20),
        estimateLines(annotation, 46),
      );
      sheet.setRowHeight(rowIdx, max(24.0, lines * 15.5));
      rowIdx++;
    }

    // ── Rows 29..31: 3 Empty Framed Checklist Rows (matching reference) ─────
    for (int extra = 0; extra < 3; extra++) {
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIdx))
        ..value = TextCellValue('')
        ..cellStyle = checklistNameStyle;
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIdx))
        ..value = TextCellValue('')
        ..cellStyle = checklistEmptyCellStyle;
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: rowIdx))
        ..value = TextCellValue('')
        ..cellStyle = checklistEmptyCellStyle;
      sheet.setRowHeight(rowIdx, 24.0);
      rowIdx++;
    }

    // ── Row 32: Footer Labels ("Prüfdatum:" | "Unterschrift Prüfer:") ───────
    writeMergedBC(
      row: rowIdx,
      colAText: 'Prüfdatum:',
      colBText: 'Unterschrift Prüfer:',
      styleA: footerLabelColAStyle,
      styleB: footerLabelLeftStyle,
      styleC: footerLabelRightStyle,
    );
    sheet.setRowHeight(rowIdx, 15.0);
    rowIdx++;

    // ── Row 33: Footer Values (German Date | Signature / Inspector Box) ─────
    final formattedDate = _formatDateValue(insp['date']);
    final inspector = _cleanText(insp['inspectorName']).isNotEmpty
        ? _cleanText(insp['inspectorName'])
        : _cleanText(insp['clientName']);

    writeMergedBC(
      row: rowIdx,
      colAText: formattedDate,
      colBText: inspector,
      styleA: footerValueColAStyle,
      styleB: footerValueLeftStyle,
      styleC: footerValueRightStyle,
    );
    sheet.setRowHeight(rowIdx, 35.55);
    rowIdx++;

    // Exact column widths from reference template: A=22.22, B=9.55, C=51.22
    sheet.setColumnWidth(0, 22.22);
    sheet.setColumnWidth(1, 9.55);
    sheet.setColumnWidth(2, 51.22);

    return rowIdx; // 1-based last row count (33 for standard 12 items)
  }

  /// Post-processes an RWA Excel workbook archive to apply exact A4 portrait print
  /// setup, margins, print area, borders/fills flags, and header ("Checkliste für
  /// Wartung - RWA-Anlagen" + company logo) to every RWA worksheet.
  static List<int> _injectRwaPrintSetupAndLogo(
    List<int> xlsxBytes, {
    required List<Map<String, dynamic>> sheetSpecs,
  }) {
    try {
      final archive = ZipDecoder().decodeBytes(xlsxBytes);
      final newArchive = Archive();

      final logoBytes = _getLogoBytes();
      final hasLogo = logoBytes != null && logoBytes.isNotEmpty;

      // Map worksheet XML path -> {index, sheetName, lastRow}
      final Map<String, Map<String, dynamic>> sheetFileMap = {};
      for (int i = 0; i < sheetSpecs.length; i++) {
        sheetFileMap['xl/worksheets/sheet${i + 1}.xml'] = {
          'localSheetId': i,
          'sheetName': sheetSpecs[i]['sheetName'] as String,
          'lastRow': sheetSpecs[i]['lastRow'] as int,
        };
      }

      for (final file in archive.files) {
        if (!file.isFile) continue;
        final name = file.name;

        if (name.startsWith('xl/drawings/drawing')) {
          continue;
        }

        if (name == '[Content_Types].xml') {
          var xmlStr = utf8.decode(file.content as List<int>);
          xmlStr = xmlStr.replaceAll(
            RegExp(r'<Override[^>]*PartName="/xl/drawings/drawing[^"]*"[^>]*/>'),
            '',
          );
          if (hasLogo && !xmlStr.contains('Extension="vml"')) {
            xmlStr = xmlStr.replaceFirst(
              '</Types>',
              '<Default Extension="vml" ContentType="application/vnd.openxmlformats-officedocument.vmlDrawing"/>'
              '<Default Extension="png" ContentType="image/png"/></Types>',
            );
          }
          final bytes = utf8.encode(xmlStr);
          newArchive.addFile(ArchiveFile(name, bytes.length, bytes));
        } else if (name == 'xl/styles.xml') {
          var xmlStr = utf8.decode(file.content as List<int>);
          // Ensure applyBorder, applyFont, applyFill flags are explicitly set
          xmlStr = xmlStr.replaceAllMapped(
            RegExp(r'<xf\b([^>]*?)(/?)>'),
            (m) {
              var attrs = m.group(1)!;
              final slash = m.group(2)!;
              if (RegExp(r'borderId="([1-9]\d*)"').hasMatch(attrs) &&
                  !attrs.contains('applyBorder=')) {
                attrs += ' applyBorder="1"';
              }
              if (RegExp(r'fontId="([1-9]\d*)"').hasMatch(attrs) &&
                  !attrs.contains('applyFont=')) {
                attrs += ' applyFont="1"';
              }
              if (RegExp(r'fillId="([1-9]\d*)"').hasMatch(attrs) &&
                  !attrs.contains('applyFill=')) {
                attrs += ' applyFill="1"';
              }
              return '<xf$attrs$slash>';
            },
          );
          final bytes = utf8.encode(xmlStr);
          newArchive.addFile(ArchiveFile(name, bytes.length, bytes));
        } else if (sheetFileMap.containsKey(name)) {
          var xmlStr = utf8.decode(file.content as List<int>);

          xmlStr = xmlStr.replaceAll(RegExp(r'<drawing[^>]*/>'), '');
          xmlStr = xmlStr.replaceAll(RegExp(r'<pageMargins[^>]*/>'), '');
          xmlStr = xmlStr.replaceAll(
              RegExp(r'<headerFooter[\s\S]*?</headerFooter>'), '');
          xmlStr = xmlStr.replaceAll(RegExp(r'<legacyDrawingHF[^>]*/>'), '');
          xmlStr = xmlStr.replaceAll(RegExp(r'<pageSetup[^>]*/>'), '');

          const sheetPrXml = '<sheetPr><pageSetUpPr fitToPage="1"/></sheetPr>';
          if (xmlStr.contains('<sheetPr>')) {
            xmlStr = xmlStr.replaceFirst(
                '<sheetPr>', '<sheetPr><pageSetUpPr fitToPage="1"/>');
          } else if (xmlStr.contains('<sheetPr/>')) {
            xmlStr = xmlStr.replaceFirst('<sheetPr/>', sheetPrXml);
          } else if (xmlStr.contains('<dimension')) {
            xmlStr = xmlStr.replaceFirst('<dimension', '$sheetPrXml<dimension');
          } else {
            xmlStr = xmlStr.replaceFirstMapped(
              RegExp(r'<worksheet\b[^>]*>'),
              (m) => '${m.group(0)}$sheetPrXml',
            );
          }

          final headerText = hasLogo
              ? '&amp;L&amp;&quot;Arial,Fett&quot;&amp;12Checkliste für Wartung - RWA-Anlagen&amp;R&amp;G'
              : '&amp;L&amp;&quot;Arial,Fett&quot;&amp;12Checkliste für Wartung - RWA-Anlagen';

          // Exact A4 portrait setup & margins from reference RWA template
          final printSetupXml =
              '<pageMargins left="0.98425196850393704" right="0.39370078740157483" '
              'top="0.86614173228346458" bottom="0.39370078740157483" '
              'header="0.31496062992125984" footer="0.15748031496062992"/>'
              '<pageSetup paperSize="9" orientation="portrait" fitToWidth="1" fitToHeight="1"/>'
              '<headerFooter scaleWithDoc="0"><oddHeader>$headerText</oddHeader></headerFooter>'
              '${hasLogo ? '<legacyDrawingHF r:id="rId1"/>' : ''}';

          xmlStr =
              xmlStr.replaceFirst('</worksheet>', '$printSetupXml</worksheet>');
          final bytes = utf8.encode(xmlStr);
          newArchive.addFile(ArchiveFile(name, bytes.length, bytes));
        } else if (name == 'xl/workbook.xml') {
          var xmlStr = utf8.decode(file.content as List<int>);
          final definedNamesBuf = StringBuffer();
          for (int i = 0; i < sheetSpecs.length; i++) {
            final sName =
                (sheetSpecs[i]['sheetName'] as String).replaceAll("'", "''");
            final lastRow = sheetSpecs[i]['lastRow'] as int;
            definedNamesBuf.write(
                '<definedName name="_xlnm.Print_Area" localSheetId="$i">\'$sName\'!\$A\$1:\$C\$$lastRow</definedName>');
          }
          final definedNamesXml = definedNamesBuf.toString();
          if (definedNamesXml.isNotEmpty) {
            final wrapped = '<definedNames>$definedNamesXml</definedNames>';
            if (xmlStr.contains('<definedNames/>')) {
              xmlStr = xmlStr.replaceFirst('<definedNames/>', wrapped);
            } else if (xmlStr.contains('<definedNames>')) {
              xmlStr = xmlStr.replaceFirst(
                  '<definedNames>', '<definedNames>$definedNamesXml');
            } else if (xmlStr.contains('<calcPr')) {
              xmlStr = xmlStr.replaceFirst('<calcPr', '$wrapped<calcPr');
            } else {
              xmlStr =
                  xmlStr.replaceFirst('</workbook>', '$wrapped</workbook>');
            }
          }
          final bytes = utf8.encode(xmlStr);
          newArchive.addFile(ArchiveFile(name, bytes.length, bytes));
        } else if (name.startsWith('xl/worksheets/_rels/sheet') &&
            name.endsWith('.xml.rels')) {
          if (hasLogo) {
            final relsXml =
                '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
                '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
                '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/vmlDrawing" Target="../drawings/vmlDrawing1.vml"/>'
                '</Relationships>';
            final bytes = utf8.encode(relsXml);
            newArchive.addFile(ArchiveFile(name, bytes.length, bytes));
          }
        } else {
          newArchive.addFile(file);
        }
      }

      if (hasLogo) {
        for (int i = 0; i < sheetSpecs.length; i++) {
          final relsPath = 'xl/worksheets/_rels/sheet${i + 1}.xml.rels';
          if (newArchive.findFile(relsPath) == null) {
            final relsXml =
                '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
                '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
                '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/vmlDrawing" Target="../drawings/vmlDrawing1.vml"/>'
                '</Relationships>';
            final bytes = utf8.encode(relsXml);
            newArchive.addFile(ArchiveFile(relsPath, bytes.length, bytes));
          }
        }

        newArchive.addFile(
            ArchiveFile('xl/media/image1.png', logoBytes.length, logoBytes));

        final vmlXml = '<xml xmlns:v="urn:schemas-microsoft-com:vml"\n'
            ' xmlns:o="urn:schemas-microsoft-com:office:office"\n'
            ' xmlns:x="urn:schemas-microsoft-com:office:excel">\n'
            ' <o:shapelayout v:ext="edit">\n'
            '  <o:idmap v:ext="edit" data="1"/>\n'
            ' </o:shapelayout><v:shapetype id="_x0000_t75" coordsize="21600,21600" o:spt="75"\n'
            '  o:preferrelative="t" path="m@4@5l@4@11@9@11@9@5xe" filled="f" stroked="f">\n'
            '  <v:stroke joinstyle="miter"/>\n'
            '  <v:formulas>\n'
            '   <v:f eqn="if lineDrawn pixelLineWidth 0"/>\n'
            '   <v:f eqn="sum @0 1 0"/>\n'
            '   <v:f eqn="sum 0 0 @1"/>\n'
            '   <v:f eqn="prod @2 1 2"/>\n'
            '   <v:f eqn="prod @3 21600 pixelWidth"/>\n'
            '   <v:f eqn="prod @3 21600 pixelHeight"/>\n'
            '   <v:f eqn="sum @0 0 1"/>\n'
            '   <v:f eqn="prod @6 1 2"/>\n'
            '   <v:f eqn="prod @7 21600 pixelWidth"/>\n'
            '   <v:f eqn="sum @8 21600 0"/>\n'
            '   <v:f eqn="prod @7 21600 pixelHeight"/>\n'
            '   <v:f eqn="sum @10 21600 0"/>\n'
            '  </v:formulas>\n'
            '  <v:path o:extrusionok="f" gradientshapeok="t" o:connecttype="rect"/>\n'
            '  <o:lock v:ext="edit" aspectratio="t"/>\n'
            ' </v:shapetype><v:shape id="RH" o:spid="_x0000_s1025" type="#_x0000_t75"\n'
            '  style=\'position:absolute;margin-left:0;margin-top:0;width:144pt;height:31.2pt;\n'
            '  z-index:1\'>\n'
            '  <v:imagedata o:relid="rId1" o:title="GottsbergLogo"/>\n'
            '  <o:lock v:ext="edit" rotation="t"/>\n'
            ' </v:shape></xml>';
        final vmlBytes = utf8.encode(vmlXml);
        newArchive.addFile(
            ArchiveFile('xl/drawings/vmlDrawing1.vml', vmlBytes.length, vmlBytes));

        final vmlRelsXml =
            '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
            '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/image1.png"/>'
            '</Relationships>';
        final vmlRelsBytes = utf8.encode(vmlRelsXml);
        newArchive.addFile(ArchiveFile('xl/drawings/_rels/vmlDrawing1.vml.rels',
            vmlRelsBytes.length, vmlRelsBytes));
      }

      final encoded = ZipEncoder().encode(newArchive);
      return encoded ?? xlsxBytes;
    } catch (e) {
      print('Warning: Failed to inject RWA print setup/logo: $e');
      return xlsxBytes;
    }
  }

  /// Exports a single RWA inspection job to an Excel workbook matching the
  /// exact customer reference template ("Checkliste für Wartung - RWA-Anlagen").
  static Future<File> exportSingleRwaInspection(
    int inspectionId,
    String outputPath, {
    Map<String, dynamic>? data,
  }) async {
    final exportData =
        data ?? await DatabaseService.getSingleInspectionExportData(inspectionId);
    if (exportData.isEmpty) {
      throw Exception('Inspektionsdaten nicht gefunden.');
    }

    final excel = Excel.createExcel();
    final insp = exportData['inspection'] as Map<String, dynamic>;
    final rawRwaSystems = List<Map<String, dynamic>>.from(
        exportData['rwaSystems'] as List<dynamic>? ?? []);
    final rwaSystems = rawRwaSystems.isNotEmpty
        ? rawRwaSystems
        : <Map<String, dynamic>>[
            {'objectAddress': insp['objectAddress'] ?? ''}
          ];

    final String dateStr = _cleanText(insp['date']);
    final String defaultSheetYear = dateStr.isNotEmpty
        ? dateStr.split('-').first
        : DateTime.now().year.toString();

    final defaultSheetName = excel.getDefaultSheet() ?? 'Sheet1';
    final List<Map<String, dynamic>> sheetSpecs = [];

    for (int i = 0; i < rwaSystems.length; i++) {
      final rwa = rwaSystems[i];
      final sheetName = rwaSystems.length == 1
          ? defaultSheetYear
          : '${defaultSheetYear}_${i + 1}';

      if (i == 0 && excel.sheets.containsKey(defaultSheetName)) {
        excel.rename(defaultSheetName, sheetName);
      }
      final sheet = excel[sheetName];
      final lastRow = _populateRwaSheet(sheet, insp, rwa);
      sheetSpecs.add({
        'sheetName': sheetName,
        'lastRow': lastRow,
      });
    }

    final rawBytes = excel.save();
    if (rawBytes == null) {
      throw Exception('Fehler beim Generieren der Excel-Datei.');
    }

    final finalBytes = _injectRwaPrintSetupAndLogo(
      rawBytes,
      sheetSpecs: sheetSpecs,
    );

    final file = File(outputPath);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(finalBytes);
    return file;
  }

  // ═══════════════════════════════════════════════════════════════════════════
  // TORE (GATE SYSTEMS) EXCEL EXPORT — 3 Reference Templates
  // 1. Checkliste für Wartung - Schiebetore
  // 2. Checkliste für Wartung - Roll- und Rollgittertore
  // 3. Checkliste für Wartung - Sektionaltore
  // ═══════════════════════════════════════════════════════════════════════════

  static String _gateHeaderTitleForTemplate(String templateType) {
    switch (templateType.trim().toLowerCase()) {
      case GateSystem.templateRolltor:
        return 'Checkliste für Wartung - Roll- und Rollgittertore';
      case GateSystem.templateSektionaltor:
        return 'Checkliste für Wartung - Sektionaltore';
      case GateSystem.templateSchiebetor:
      default:
        return 'Checkliste für Wartung - Schiebetore';
    }
  }

  /// Populates a single worksheet for a GateSystem matching the exact layout,
  /// borders, shading (#D9D9D9), fonts (Arial 12pt/10pt), merges, and column widths
  /// of the corresponding reference Tore template.
  static int _populateGateSheet(
    Sheet sheet,
    Map<String, dynamic> insp,
    Map<String, dynamic> gate,
  ) {
    final String templateType = GateSystem.resolveTemplateType(
      templateType: _cleanText(gate['templateType']),
      gateCategory: _cleanText(gate['gateCategory']),
    );
    final bool isRolltor = templateType == GateSystem.templateRolltor;
    final bool isSektionaltor = templateType == GateSystem.templateSektionaltor;

    final greyFill = ExcelColor.fromHexString('#D9D9D9');
    final whiteFill = ExcelColor.fromHexString('#FFFFFF');
    final blackColor = ExcelColor.fromHexString('#000000');
    final redColor = ExcelColor.fromHexString('#CC0000');

    final thinBorder =
        Border(borderStyle: BorderStyle.Thin, borderColorHex: blackColor);
    final medBorder =
        Border(borderStyle: BorderStyle.Medium, borderColorHex: blackColor);

    // Row 1: Objekt
    final objLabelStyle = CellStyle(
      fontFamily: 'Arial',
      fontSize: 12,
      bold: true,
      fontColorHex: blackColor,
      backgroundColorHex: whiteFill,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      topBorder: medBorder,
      leftBorder: medBorder,
      bottomBorder: thinBorder,
      rightBorder: thinBorder,
    );
    final objValLeft = CellStyle(
      fontFamily: 'Arial',
      fontSize: 12,
      bold: false,
      fontColorHex: blackColor,
      backgroundColorHex: whiteFill,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      topBorder: medBorder,
      leftBorder: thinBorder,
      bottomBorder: thinBorder,
    );
    final objValMid = CellStyle(
      fontFamily: 'Arial',
      fontSize: 12,
      backgroundColorHex: whiteFill,
      topBorder: medBorder,
      bottomBorder: thinBorder,
    );
    final objValRight = CellStyle(
      fontFamily: 'Arial',
      fontSize: 12,
      backgroundColorHex: whiteFill,
      topBorder: medBorder,
      bottomBorder: thinBorder,
      rightBorder: medBorder,
    );

    // Row 2: Hersteller / Typ / Baujahr / Herstell-Nr.: (or Daten:)
    final propLabelLeft = CellStyle(
      fontFamily: 'Arial',
      fontSize: isSektionaltor ? 12 : 10,
      bold: true,
      fontColorHex: blackColor,
      backgroundColorHex: whiteFill,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      topBorder: thinBorder,
      leftBorder: medBorder,
      bottomBorder: medBorder,
      rightBorder: isSektionaltor ? thinBorder : null,
    );
    final propLabelRight = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      bold: true,
      backgroundColorHex: whiteFill,
      topBorder: thinBorder,
      bottomBorder: medBorder,
      rightBorder: thinBorder,
    );
    final propValLeft = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      bold: !isSektionaltor,
      fontColorHex: blackColor,
      backgroundColorHex: whiteFill,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      topBorder: thinBorder,
      leftBorder: thinBorder,
      bottomBorder: medBorder,
    );
    final propValMid = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      backgroundColorHex: whiteFill,
      topBorder: thinBorder,
      bottomBorder: medBorder,
    );
    final propValRight = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      backgroundColorHex: whiteFill,
      topBorder: thinBorder,
      bottomBorder: medBorder,
      rightBorder: medBorder,
    );

    // Row 3: Table Header ("Einrichtung" | "Ergebnis" | "Anmerkungen")
    final tblHdrA = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      bold: true,
      fontColorHex: blackColor,
      backgroundColorHex: greyFill,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      topBorder: medBorder,
      leftBorder: medBorder,
      bottomBorder: thinBorder,
    );
    final tblHdrB = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      bold: true,
      backgroundColorHex: greyFill,
      topBorder: medBorder,
      bottomBorder: thinBorder,
      rightBorder: thinBorder,
    );
    final tblHdrC = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      bold: true,
      fontColorHex: blackColor,
      backgroundColorHex: greyFill,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      topBorder: medBorder,
      leftBorder: thinBorder,
      bottomBorder: thinBorder,
      rightBorder: thinBorder,
    );
    final tblHdrD = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      bold: true,
      fontColorHex: blackColor,
      backgroundColorHex: greyFill,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      topBorder: medBorder,
      leftBorder: thinBorder,
      bottomBorder: thinBorder,
      rightBorder: medBorder,
    );

    // Category sub-header row (shaded #D9D9D9 across A:B, framed C and D)
    final catHdrA = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      bold: true,
      fontColorHex: blackColor,
      backgroundColorHex: greyFill,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      topBorder: thinBorder,
      leftBorder: medBorder,
      bottomBorder: thinBorder,
    );
    final catHdrB = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      backgroundColorHex: greyFill,
      topBorder: thinBorder,
      bottomBorder: thinBorder,
      rightBorder: thinBorder,
    );
    final catHdrC = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      backgroundColorHex: greyFill,
      topBorder: thinBorder,
      leftBorder: thinBorder,
      bottomBorder: thinBorder,
      rightBorder: thinBorder,
    );
    final catHdrD = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      backgroundColorHex: greyFill,
      topBorder: thinBorder,
      leftBorder: thinBorder,
      bottomBorder: thinBorder,
      rightBorder: medBorder,
    );

    // Checklist data row styles
    final itemNameA = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      bold: false,
      fontColorHex: blackColor,
      backgroundColorHex: whiteFill,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      topBorder: thinBorder,
      leftBorder: medBorder,
      bottomBorder: thinBorder,
    );
    final itemNameBoldA = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      bold: true,
      fontColorHex: blackColor,
      backgroundColorHex: whiteFill,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      topBorder: thinBorder,
      leftBorder: medBorder,
      bottomBorder: thinBorder,
    );
    final itemNameB = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      backgroundColorHex: whiteFill,
      topBorder: thinBorder,
      bottomBorder: thinBorder,
      rightBorder: thinBorder,
    );
    final resOkStyle = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      bold: false,
      fontColorHex: blackColor,
      backgroundColorHex: whiteFill,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      topBorder: thinBorder,
      leftBorder: thinBorder,
      bottomBorder: thinBorder,
      rightBorder: thinBorder,
    );
    final resDefectStyle = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      bold: true,
      fontColorHex: redColor,
      backgroundColorHex: whiteFill,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      topBorder: thinBorder,
      leftBorder: thinBorder,
      bottomBorder: thinBorder,
      rightBorder: thinBorder,
    );
    final noteOkStyle = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      bold: false,
      fontColorHex: blackColor,
      backgroundColorHex: whiteFill,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      topBorder: thinBorder,
      leftBorder: thinBorder,
      bottomBorder: thinBorder,
      rightBorder: medBorder,
    );
    final noteDefectStyle = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      bold: false,
      fontColorHex: redColor,
      backgroundColorHex: whiteFill,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      topBorder: thinBorder,
      leftBorder: thinBorder,
      bottomBorder: thinBorder,
      rightBorder: medBorder,
    );

    // Footer styles ("Prüfdatum:" | "Unterschrift Prüfer:")
    final ftrLblA = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      bold: true,
      fontColorHex: blackColor,
      backgroundColorHex: greyFill,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      topBorder: medBorder,
      leftBorder: medBorder,
      bottomBorder: thinBorder,
    );
    final ftrLblB = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      backgroundColorHex: greyFill,
      topBorder: medBorder,
      bottomBorder: thinBorder,
      rightBorder: thinBorder,
    );
    final ftrLblC = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      bold: true,
      fontColorHex: blackColor,
      backgroundColorHex: greyFill,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      topBorder: medBorder,
      leftBorder: thinBorder,
      bottomBorder: thinBorder,
    );
    final ftrLblD = CellStyle(
      fontFamily: 'Arial',
      fontSize: 10,
      backgroundColorHex: greyFill,
      topBorder: medBorder,
      bottomBorder: thinBorder,
      rightBorder: medBorder,
    );

    final ftrValA = CellStyle(
      fontFamily: 'Arial',
      fontSize: 11,
      bold: false,
      fontColorHex: blackColor,
      backgroundColorHex: whiteFill,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      topBorder: thinBorder,
      leftBorder: medBorder,
      bottomBorder: medBorder,
    );
    final ftrValB = CellStyle(
      fontFamily: 'Arial',
      fontSize: 11,
      backgroundColorHex: whiteFill,
      topBorder: thinBorder,
      bottomBorder: medBorder,
      rightBorder: thinBorder,
    );
    final ftrValC = CellStyle(
      fontFamily: 'Arial',
      fontSize: 11,
      bold: false,
      fontColorHex: blackColor,
      backgroundColorHex: whiteFill,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      topBorder: thinBorder,
      leftBorder: thinBorder,
      bottomBorder: medBorder,
    );
    final ftrValD = CellStyle(
      fontFamily: 'Arial',
      fontSize: 11,
      backgroundColorHex: whiteFill,
      topBorder: thinBorder,
      bottomBorder: medBorder,
      rightBorder: medBorder,
    );

    int estimateLines(String text, int charsPerLine) {
      if (text.isEmpty) return 1;
      int total = 0;
      for (final line in text.split('\n')) {
        total += max(1, (line.length / charsPerLine).ceil());
      }
      return total;
    }

    int rowIdx = 0;

    // ── Row 1 (index 0): Objekt: | B1:D1 merged ────────────────────────────
    final addr = _cleanText(gate['objectAddress']).isNotEmpty
        ? _cleanText(gate['objectAddress'])
        : _cleanText(insp['objectAddress']);
    final loc = _cleanText(gate['location']);
    final gateNo = _cleanText(gate['gateNumber']);
    final objParts = <String>[
      if (addr.isNotEmpty) addr,
      if (loc.isNotEmpty && !addr.toLowerCase().contains(loc.toLowerCase()))
        loc,
      if (gateNo.isNotEmpty &&
          !loc.toLowerCase().contains(gateNo.toLowerCase()) &&
          !addr.toLowerCase().contains(gateNo.toLowerCase()))
        gateNo,
    ];
    final fullObjekt = objParts.join(', ');

    sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIdx))
      ..value = TextCellValue('Objekt:')
      ..cellStyle = objLabelStyle;
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIdx))
      ..value = TextCellValue(fullObjekt)
      ..cellStyle = objValLeft;
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: rowIdx))
      ..value = TextCellValue('')
      ..cellStyle = objValMid;
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: rowIdx))
      ..value = TextCellValue('')
      ..cellStyle = objValRight;
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIdx),
      CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: rowIdx),
    );
    sheet.setRowHeight(
        rowIdx, max(isSektionaltor ? 22.5 : 26.0, estimateLines(fullObjekt, 52) * 18.0));
    rowIdx++;

    // ── Row 2 (index 1): Hersteller / Typ / Baujahr / Herstell-Nr. or Daten: ─
    final mfg = _cleanText(gate['manufacturer']);
    final gType = _cleanText(gate['gateType']);
    final gCat = _cleanText(gate['gateCategory']);
    final year = _cleanText(gate['manufactureYear']);
    final serial = _cleanText(gate['serialNumber']);
    final ctrl = _cleanText(gate['controlType']);

    if (isSektionaltor) {
      final line1 = '- Hersteller / Typ: ${[mfg, gType].where((s) => s.isNotEmpty).join(' ')}'.trimRight();
      final line2 =
          '- Herstell - Nr. / Baujahr: ${[serial, year].where((s) => s.isNotEmpty).join('   ')}'.trimRight();
      final datenText = '$line1\n$line2';

      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIdx))
        ..value = TextCellValue('Daten:')
        ..cellStyle = propLabelLeft;
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIdx))
        ..value = TextCellValue(datenText)
        ..cellStyle = propValLeft;
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: rowIdx))
        ..value = TextCellValue('')
        ..cellStyle = propValMid;
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: rowIdx))
        ..value = TextCellValue('')
        ..cellStyle = propValRight;
      sheet.merge(
        CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIdx),
        CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: rowIdx),
      );
      sheet.setRowHeight(rowIdx, 32.0);
    } else {
      final specParts = <String>[
        if (mfg.isNotEmpty) mfg,
        if (gType.isNotEmpty) gType else if (gCat.isNotEmpty) gCat,
        if (serial.isNotEmpty) serial,
        if (year.isNotEmpty) 'Bj $year',
        if (ctrl.isNotEmpty &&
            !gType.toLowerCase().contains(ctrl.toLowerCase()))
          ctrl,
      ];
      final specSummary = specParts.join(' ');

      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIdx))
        ..value = TextCellValue('Hersteller / Typ / Baujahr / Herstell-Nr.:')
        ..cellStyle = propLabelLeft;
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIdx))
        ..value = TextCellValue('')
        ..cellStyle = propLabelRight;
      sheet.merge(
        CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIdx),
        CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIdx),
      );
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: rowIdx))
        ..value = TextCellValue(specSummary)
        ..cellStyle = propValLeft;
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: rowIdx))
        ..value = TextCellValue('')
        ..cellStyle = propValRight;
      sheet.merge(
        CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: rowIdx),
        CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: rowIdx),
      );
      sheet.setRowHeight(rowIdx, 30.0);
    }
    rowIdx++;

    // ── Row 3 (index 2): Table Header ───────────────────────────────────────
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIdx))
      ..value = TextCellValue('Einrichtung')
      ..cellStyle = tblHdrA;
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIdx))
      ..value = TextCellValue('')
      ..cellStyle = tblHdrB;
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIdx),
      CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIdx),
    );
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: rowIdx))
      ..value = TextCellValue('Ergebnis')
      ..cellStyle = tblHdrC;
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: rowIdx))
      ..value = TextCellValue('Anmerkungen')
      ..cellStyle = tblHdrD;
    sheet.setRowHeight(rowIdx, 17.0);
    rowIdx++;

    // ── Rows 4..N: Checklist Categories & Items ─────────────────────────────
    final rawSettings = List<Map<String, dynamic>>.from(
        gate['settings'] as List<dynamic>? ?? []);
    final errors =
        List<Map<String, dynamic>>.from(gate['errors'] as List<dynamic>? ?? []);

    // Fallback to default template items if no settings stored yet
    final List<Map<String, dynamic>> settings = rawSettings.isNotEmpty
        ? rawSettings
        : [
            for (final sec in GateOptionsService.getChecklistSections(templateType))
              for (final item in sec.items)
                <String, dynamic>{
                  'categoryName': sec.category,
                  'settingName': item,
                  'result': 'OK',
                  'rawResult': 'i.O.',
                  'annotation': '',
                },
          ];

    final double baseItemHeight =
        isSektionaltor ? 16.25 : (isRolltor ? 18.25 : 21.6);
    String lastCategory = '';

    for (final s in settings) {
      final catName = _cleanText(s['categoryName']);
      final sName = _cleanText(s['settingName']);
      final res = _cleanText(s['result']).toUpperCase();
      final storedRaw = _cleanText(s['rawResult']);

      // Emit category header row for Schiebetor & Sektionaltor (Rolltor is flat in reference)
      if (!isRolltor && catName.isNotEmpty && catName != lastCategory) {
        lastCategory = catName;
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIdx))
          ..value = TextCellValue(catName)
          ..cellStyle = catHdrA;
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIdx))
          ..value = TextCellValue('')
          ..cellStyle = catHdrB;
        sheet.merge(
          CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIdx),
          CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIdx),
        );
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: rowIdx))
          ..value = TextCellValue('')
          ..cellStyle = catHdrC;
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: rowIdx))
          ..value = TextCellValue('')
          ..cellStyle = catHdrD;
        sheet.setRowHeight(rowIdx, baseItemHeight);
        rowIdx++;
      }

      final displayRes = storedRaw.isNotEmpty
          ? storedRaw
          : GateInspectionSetting.defaultRawResultFor(res);
      var annotation = _cleanText(s['annotation']);

      final matchingErrors = errors
          .where((e) =>
              _cleanText(e['settingName']).toLowerCase() == sName.toLowerCase())
          .toList();
      if (matchingErrors.isNotEmpty) {
        final errNotes = matchingErrors
            .map((e) {
              final note = _cleanText(e['notes']);
              final desc = _cleanText(e['errorDesc']);
              return note.isNotEmpty ? note : desc;
            })
            .where((t) => t.isNotEmpty)
            .join('; ');
        if (errNotes.isNotEmpty && !annotation.contains(errNotes)) {
          annotation =
              annotation.isNotEmpty ? '$annotation ($errNotes)' : errNotes;
        }
      }

      final isDefect = res == GateInspectionSetting.resultDefect ||
          matchingErrors.isNotEmpty;
      final isBoldItem = sName.toLowerCase().startsWith('kraftmessung') ||
          sName.toLowerCase() == 'kennzeichnungsschild';

      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIdx))
        ..value = TextCellValue(sName)
        ..cellStyle = isBoldItem ? itemNameBoldA : itemNameA;
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIdx))
        ..value = TextCellValue('')
        ..cellStyle = itemNameB;
      sheet.merge(
        CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIdx),
        CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIdx),
      );
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: rowIdx))
        ..value = TextCellValue(displayRes)
        ..cellStyle = isDefect ? resDefectStyle : resOkStyle;
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: rowIdx))
        ..value = TextCellValue(annotation)
        ..cellStyle = isDefect ? noteDefectStyle : noteOkStyle;

      final lines = max(
        estimateLines(sName, 36),
        estimateLines(annotation, 38),
      );
      sheet.setRowHeight(rowIdx, max(baseItemHeight, lines * 14.5));
      rowIdx++;
    }

    // ── Footer Label Row: "Prüfdatum:" (A:B) | "Unterschrift Prüfer:" (C:D) ─
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIdx))
      ..value = TextCellValue('Prüfdatum:')
      ..cellStyle = ftrLblA;
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIdx))
      ..value = TextCellValue('')
      ..cellStyle = ftrLblB;
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIdx),
      CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIdx),
    );
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: rowIdx))
      ..value = TextCellValue('Unterschrift Prüfer:')
      ..cellStyle = ftrLblC;
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: rowIdx))
      ..value = TextCellValue('')
      ..cellStyle = ftrLblD;
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: rowIdx),
      CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: rowIdx),
    );
    sheet.setRowHeight(rowIdx, 14.5);
    rowIdx++;

    // ── Footer Value Row: Date (A:B) | Inspector (C:D) ──────────────────────
    final formattedDate = _formatDateValue(insp['date']);
    final inspector = _cleanText(insp['inspectorName']).isNotEmpty
        ? _cleanText(insp['inspectorName'])
        : _cleanText(insp['clientName']);

    sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIdx))
      ..value = TextCellValue(formattedDate)
      ..cellStyle = ftrValA;
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIdx))
      ..value = TextCellValue('')
      ..cellStyle = ftrValB;
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIdx),
      CellIndex.indexByColumnRow(columnIndex: 1, rowIndex: rowIdx),
    );
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: rowIdx))
      ..value = TextCellValue(inspector)
      ..cellStyle = ftrValC;
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: rowIdx))
      ..value = TextCellValue('')
      ..cellStyle = ftrValD;
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 2, rowIndex: rowIdx),
      CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: rowIdx),
    );
    sheet.setRowHeight(rowIdx, 35.5);
    rowIdx++;

    // Exact reference column widths per template
    if (isRolltor) {
      sheet.setColumnWidth(0, 10.82);
      sheet.setColumnWidth(1, 27.54);
      sheet.setColumnWidth(2, 8.36);
      sheet.setColumnWidth(3, 41.0);
    } else if (isSektionaltor) {
      sheet.setColumnWidth(0, 10.82);
      sheet.setColumnWidth(1, 27.54);
      sheet.setColumnWidth(2, 8.20);
      sheet.setColumnWidth(3, 35.55);
    } else {
      sheet.setColumnWidth(0, 10.85);
      sheet.setColumnWidth(1, 31.60);
      sheet.setColumnWidth(2, 8.90);
      sheet.setColumnWidth(3, 37.0);
    }

    return rowIdx;
  }

  /// Post-processes a Gate (Tore) Excel workbook archive to apply exact A4 portrait
  /// print setup, margins, print area ($A$1:$D$<lastRow>), styles flags, per-sheet
  /// template header title, and company logo (&R&G).
  static List<int> _injectGatePrintSetupAndLogo(
    List<int> xlsxBytes, {
    required List<Map<String, dynamic>> sheetSpecs,
  }) {
    try {
      final archive = ZipDecoder().decodeBytes(xlsxBytes);
      final newArchive = Archive();

      final logoBytes = _getLogoBytes();
      final hasLogo = logoBytes != null && logoBytes.isNotEmpty;

      final Map<String, Map<String, dynamic>> sheetFileMap = {};
      for (int i = 0; i < sheetSpecs.length; i++) {
        sheetFileMap['xl/worksheets/sheet${i + 1}.xml'] = {
          'localSheetId': i,
          'sheetName': sheetSpecs[i]['sheetName'] as String,
          'lastRow': sheetSpecs[i]['lastRow'] as int,
          'headerTitle': sheetSpecs[i]['headerTitle'] as String,
        };
      }

      for (final file in archive.files) {
        if (!file.isFile) continue;
        final name = file.name;

        if (name.startsWith('xl/drawings/drawing')) continue;

        if (name == '[Content_Types].xml') {
          var xmlStr = utf8.decode(file.content as List<int>);
          xmlStr = xmlStr.replaceAll(
            RegExp(r'<Override[^>]*PartName="/xl/drawings/drawing[^"]*"[^>]*/>'),
            '',
          );
          if (hasLogo && !xmlStr.contains('Extension="vml"')) {
            xmlStr = xmlStr.replaceFirst(
              '</Types>',
              '<Default Extension="vml" ContentType="application/vnd.openxmlformats-officedocument.vmlDrawing"/>'
              '<Default Extension="png" ContentType="image/png"/></Types>',
            );
          }
          final bytes = utf8.encode(xmlStr);
          newArchive.addFile(ArchiveFile(name, bytes.length, bytes));
        } else if (name == 'xl/styles.xml') {
          var xmlStr = utf8.decode(file.content as List<int>);
          xmlStr = xmlStr.replaceAllMapped(
            RegExp(r'<xf\b([^>]*?)(/?)>'),
            (m) {
              var attrs = m.group(1)!;
              final slash = m.group(2)!;
              if (RegExp(r'borderId="([1-9]\d*)"').hasMatch(attrs) &&
                  !attrs.contains('applyBorder=')) {
                attrs += ' applyBorder="1"';
              }
              if (RegExp(r'fontId="([1-9]\d*)"').hasMatch(attrs) &&
                  !attrs.contains('applyFont=')) {
                attrs += ' applyFont="1"';
              }
              if (RegExp(r'fillId="([1-9]\d*)"').hasMatch(attrs) &&
                  !attrs.contains('applyFill=')) {
                attrs += ' applyFill="1"';
              }
              return '<xf$attrs$slash>';
            },
          );
          final bytes = utf8.encode(xmlStr);
          newArchive.addFile(ArchiveFile(name, bytes.length, bytes));
        } else if (sheetFileMap.containsKey(name)) {
          final spec = sheetFileMap[name]!;
          final title = spec['headerTitle'] as String;
          var xmlStr = utf8.decode(file.content as List<int>);

          xmlStr = xmlStr.replaceAll(RegExp(r'<drawing[^>]*/>'), '');
          xmlStr = xmlStr.replaceAll(RegExp(r'<pageMargins[^>]*/>'), '');
          xmlStr = xmlStr.replaceAll(
              RegExp(r'<headerFooter[\s\S]*?</headerFooter>'), '');
          xmlStr = xmlStr.replaceAll(RegExp(r'<legacyDrawingHF[^>]*/>'), '');
          xmlStr = xmlStr.replaceAll(RegExp(r'<pageSetup[^>]*/>'), '');

          const sheetPrXml = '<sheetPr><pageSetUpPr fitToPage="1"/></sheetPr>';
          if (xmlStr.contains('<sheetPr>')) {
            xmlStr = xmlStr.replaceFirst(
                '<sheetPr>', '<sheetPr><pageSetUpPr fitToPage="1"/>');
          } else if (xmlStr.contains('<sheetPr/>')) {
            xmlStr = xmlStr.replaceFirst('<sheetPr/>', sheetPrXml);
          } else if (xmlStr.contains('<dimension')) {
            xmlStr = xmlStr.replaceFirst('<dimension', '$sheetPrXml<dimension');
          } else {
            xmlStr = xmlStr.replaceFirstMapped(
              RegExp(r'<worksheet\b[^>]*>'),
              (m) => '${m.group(0)}$sheetPrXml',
            );
          }

          final headerText = hasLogo
              ? '&amp;L&amp;&quot;Arial,Fett&quot;&amp;12$title&amp;R&amp;G'
              : '&amp;L&amp;&quot;Arial,Fett&quot;&amp;12$title';

          final printSetupXml =
              '<pageMargins left="0.98425196850393704" right="0.39370078740157483" '
              'top="0.86614173228346458" bottom="0.39370078740157483" '
              'header="0.31496062992125984" footer="0.15748031496062992"/>'
              '<pageSetup paperSize="9" orientation="portrait" fitToWidth="1" fitToHeight="1"/>'
              '<headerFooter scaleWithDoc="0"><oddHeader>$headerText</oddHeader></headerFooter>'
              '${hasLogo ? '<legacyDrawingHF r:id="rId1"/>' : ''}';

          xmlStr =
              xmlStr.replaceFirst('</worksheet>', '$printSetupXml</worksheet>');
          final bytes = utf8.encode(xmlStr);
          newArchive.addFile(ArchiveFile(name, bytes.length, bytes));
        } else if (name == 'xl/workbook.xml') {
          var xmlStr = utf8.decode(file.content as List<int>);
          final definedNamesBuf = StringBuffer();
          for (int i = 0; i < sheetSpecs.length; i++) {
            final sName =
                (sheetSpecs[i]['sheetName'] as String).replaceAll("'", "''");
            final lastRow = sheetSpecs[i]['lastRow'] as int;
            definedNamesBuf.write(
                '<definedName name="_xlnm.Print_Area" localSheetId="$i">\'$sName\'!\$A\$1:\$D\$$lastRow</definedName>');
          }
          final definedNamesXml = definedNamesBuf.toString();
          if (definedNamesXml.isNotEmpty) {
            final wrapped = '<definedNames>$definedNamesXml</definedNames>';
            if (xmlStr.contains('<definedNames/>')) {
              xmlStr = xmlStr.replaceFirst('<definedNames/>', wrapped);
            } else if (xmlStr.contains('<definedNames>')) {
              xmlStr = xmlStr.replaceFirst(
                  '<definedNames>', '<definedNames>$definedNamesXml');
            } else if (xmlStr.contains('<calcPr')) {
              xmlStr = xmlStr.replaceFirst('<calcPr', '$wrapped<calcPr');
            } else {
              xmlStr =
                  xmlStr.replaceFirst('</workbook>', '$wrapped</workbook>');
            }
          }
          final bytes = utf8.encode(xmlStr);
          newArchive.addFile(ArchiveFile(name, bytes.length, bytes));
        } else if (name.startsWith('xl/worksheets/_rels/sheet') &&
            name.endsWith('.xml.rels')) {
          if (hasLogo) {
            final relsXml =
                '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
                '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
                '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/vmlDrawing" Target="../drawings/vmlDrawing1.vml"/>'
                '</Relationships>';
            final bytes = utf8.encode(relsXml);
            newArchive.addFile(ArchiveFile(name, bytes.length, bytes));
          }
        } else {
          newArchive.addFile(file);
        }
      }

      if (hasLogo) {
        for (int i = 0; i < sheetSpecs.length; i++) {
          final relsPath = 'xl/worksheets/_rels/sheet${i + 1}.xml.rels';
          if (newArchive.findFile(relsPath) == null) {
            final relsXml =
                '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
                '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
                '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/vmlDrawing" Target="../drawings/vmlDrawing1.vml"/>'
                '</Relationships>';
            final bytes = utf8.encode(relsXml);
            newArchive.addFile(ArchiveFile(relsPath, bytes.length, bytes));
          }
        }

        newArchive.addFile(
            ArchiveFile('xl/media/image1.png', logoBytes.length, logoBytes));

        final vmlXml = '<xml xmlns:v="urn:schemas-microsoft-com:vml"\n'
            ' xmlns:o="urn:schemas-microsoft-com:office:office"\n'
            ' xmlns:x="urn:schemas-microsoft-com:office:excel">\n'
            ' <o:shapelayout v:ext="edit">\n'
            '  <o:idmap v:ext="edit" data="1"/>\n'
            ' </o:shapelayout><v:shapetype id="_x0000_t75" coordsize="21600,21600" o:spt="75"\n'
            '  o:preferrelative="t" path="m@4@5l@4@11@9@11@9@5xe" filled="f" stroked="f">\n'
            '  <v:stroke joinstyle="miter"/>\n'
            '  <v:formulas>\n'
            '   <v:f eqn="if lineDrawn pixelLineWidth 0"/>\n'
            '   <v:f eqn="sum @0 1 0"/>\n'
            '   <v:f eqn="sum 0 0 @1"/>\n'
            '   <v:f eqn="prod @2 1 2"/>\n'
            '   <v:f eqn="prod @3 21600 pixelWidth"/>\n'
            '   <v:f eqn="prod @3 21600 pixelHeight"/>\n'
            '   <v:f eqn="sum @0 0 1"/>\n'
            '   <v:f eqn="prod @6 1 2"/>\n'
            '   <v:f eqn="prod @7 21600 pixelWidth"/>\n'
            '   <v:f eqn="sum @8 21600 0"/>\n'
            '   <v:f eqn="prod @7 21600 pixelHeight"/>\n'
            '   <v:f eqn="sum @10 21600 0"/>\n'
            '  </v:formulas>\n'
            '  <v:path o:extrusionok="f" gradientshapeok="t" o:connecttype="rect"/>\n'
            '  <o:lock v:ext="edit" aspectratio="t"/>\n'
            ' </v:shapetype><v:shape id="RH" o:spid="_x0000_s1025" type="#_x0000_t75"\n'
            '  style=\'position:absolute;margin-left:0;margin-top:0;width:144pt;height:31.2pt;\n'
            '  z-index:1\'>\n'
            '  <v:imagedata o:relid="rId1" o:title="GottsbergLogo"/>\n'
            '  <o:lock v:ext="edit" rotation="t"/>\n'
            ' </v:shape></xml>';
        final vmlBytes = utf8.encode(vmlXml);
        newArchive.addFile(
            ArchiveFile('xl/drawings/vmlDrawing1.vml', vmlBytes.length, vmlBytes));

        final vmlRelsXml =
            '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
            '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
            '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/image1.png"/>'
            '</Relationships>';
        final vmlRelsBytes = utf8.encode(vmlRelsXml);
        newArchive.addFile(ArchiveFile('xl/drawings/_rels/vmlDrawing1.vml.rels',
            vmlRelsBytes.length, vmlRelsBytes));
      }

      final encoded = ZipEncoder().encode(newArchive);
      return encoded ?? xlsxBytes;
    } catch (e) {
      print('Warning: Failed to inject Gate print setup/logo: $e');
      return xlsxBytes;
    }
  }

  /// Exports a single Gate (Tore) inspection job to an Excel workbook matching the
  /// exact customer reference template for each gate (Schiebetor, Rolltor, Sektionaltor).
  static Future<File> exportSingleGateInspection(
    int inspectionId,
    String outputPath, {
    Map<String, dynamic>? data,
  }) async {
    await GateOptionsService.ensureLoaded();
    final exportData =
        data ?? await DatabaseService.getSingleInspectionExportData(inspectionId);
    if (exportData.isEmpty) {
      throw Exception('Inspektionsdaten nicht gefunden.');
    }

    final excel = Excel.createExcel();
    final insp = exportData['inspection'] as Map<String, dynamic>;
    final rawGates = List<Map<String, dynamic>>.from(
        exportData['gateSystems'] as List<dynamic>? ?? []);
    final gateSystems = rawGates.isNotEmpty
        ? rawGates
        : <Map<String, dynamic>>[
            {
              'objectAddress': insp['objectAddress'] ?? '',
              'templateType': GateSystem.templateSchiebetor,
            }
          ];

    final String dateStr = _cleanText(insp['date']);
    final String defaultSheetYear = dateStr.isNotEmpty
        ? dateStr.split('-').first
        : DateTime.now().year.toString();

    final defaultSheetName = excel.getDefaultSheet() ?? 'Sheet1';
    final List<Map<String, dynamic>> sheetSpecs = [];
    final Set<String> usedSheetNames = {};

    for (int i = 0; i < gateSystems.length; i++) {
      final gate = gateSystems[i];
      final gateNo = _cleanText(gate['gateNumber'])
          .replaceAll(RegExp(r'[\[\]\*\?\/\\:]'), '')
          .trim();
      String sheetName = gateSystems.length == 1
          ? defaultSheetYear
          : (gateNo.isNotEmpty
              ? '${defaultSheetYear}_$gateNo'
              : '${defaultSheetYear}_${i + 1}');
      if (sheetName.length > 31) {
        sheetName = sheetName.substring(0, 31);
      }
      int dup = 2;
      while (usedSheetNames.contains(sheetName)) {
        final suffix = '_$dup';
        sheetName =
            '${sheetName.substring(0, min(sheetName.length, 31 - suffix.length))}$suffix';
        dup++;
      }
      usedSheetNames.add(sheetName);

      if (i == 0 && excel.sheets.containsKey(defaultSheetName)) {
        excel.rename(defaultSheetName, sheetName);
      }
      final sheet = excel[sheetName];
      final lastRow = _populateGateSheet(sheet, insp, gate);
      final templateType = GateSystem.resolveTemplateType(
        templateType: _cleanText(gate['templateType']),
        gateCategory: _cleanText(gate['gateCategory']),
      );
      sheetSpecs.add({
        'sheetName': sheetName,
        'lastRow': lastRow,
        'headerTitle': _gateHeaderTitleForTemplate(templateType),
      });
    }

    final rawBytes = excel.save();
    if (rawBytes == null) {
      throw Exception('Fehler beim Generieren der Excel-Datei.');
    }

    final finalBytes = _injectGatePrintSetupAndLogo(
      rawBytes,
      sheetSpecs: sheetSpecs,
    );

    final file = File(outputPath);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(finalBytes);
    return file;
  }

  /// Exports a single window inspection job to an Excel workbook matching the template layout.
  static Future<File> exportSingleWindowInspection(
    int inspectionId,
    String outputPath, {
    Map<String, dynamic>? data,
  }) async {
    final exportData = data ?? await DatabaseService.getSingleInspectionExportData(inspectionId);
    if (exportData.isEmpty) {
      throw Exception('Inspektionsdaten nicht gefunden.');
    }

    final excel = Excel.createExcel();
    final insp = exportData['inspection'] as Map<String, dynamic>;
    final windows = List<Map<String, dynamic>>.from(exportData['windows'] as List<Map<String, dynamic>>? ?? []);

    windows.sort((a, b) {
      final posA = (a['pos'] as num?)?.toInt();
      final posB = (b['pos'] as num?)?.toInt();
      if (posA != null && posB != null && posA != posB) {
        return posA.compareTo(posB);
      }
      final numA = _cleanText(a['windowNumber']);
      final numB = _cleanText(b['windowNumber']);
      return numA.compareTo(numB);
    });

    final String clientName = _cleanText(insp['clientName']);
    final String dateStr = _formatDateValue(insp['date']);
    final String jobNumber = _cleanText(insp['jobNumber']);
    final String objectAddress = _cleanText(insp['objectAddress']);
    final String projectNumber = _cleanText(insp['projectNumber']);
    final String contactPerson = _cleanText(insp['contactPerson']);
    final String inspectorName = _cleanText(insp['inspectorName']);

    final String sheetName = dateStr.isNotEmpty
        ? 'Fensterliste ${dateStr.replaceAll('-', '.')}'
        : 'Fensterliste';
    final sheet = excel[sheetName];
    if (excel.sheets.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }

    // Collect all distinct defects across windows in this inspection
    final Map<String, String> defectMap = {};
    for (final w in windows) {
      final errors = w['errors'] as List<Map<String, dynamic>>? ?? [];
      for (final e in errors) {
        final code = _cleanText(e['errorCode'] ?? e['code']);
        final desc = _cleanText(e['errorDesc'] ?? e['description']);
        final key = code.isNotEmpty ? code : desc;
        if (key.isNotEmpty) {
          String label;
          if (code.isNotEmpty && desc.isNotEmpty) {
            if (desc.contains(code)) {
              label = desc;
            } else if (RegExp(r'^\d{6,}$').hasMatch(code)) {
              label = '$desc Art.NR:$code';
            } else {
              label = '$code $desc';
            }
          } else if (desc.isNotEmpty) {
            label = desc;
          } else {
            label = code;
          }
          defectMap[key] = label;
        }
      }
    }
    final sortedDefectKeys = defectMap.keys.toList()..sort();

    // ── STYLING DEFINITIONS MATCHING TEMPLATES ───────────────────────────
    final borderThin = Border(borderStyle: BorderStyle.Thin, borderColorHex: ExcelColor.fromHexString('#000000'));
    final borderThick = Border(borderStyle: BorderStyle.Medium, borderColorHex: ExcelColor.fromHexString('#000000'));

    final fontBlack = ExcelColor.fromHexString('#000000');
    final fillWhite = ExcelColor.fromHexString('#FFFFFF');
    final fillSoftBlue = ExcelColor.fromHexString('#DCE6F1');
    final fillMediumBlue = ExcelColor.fromHexString('#8EA9DB');
    final fillYellow = ExcelColor.fromHexString('#FFFF00');

    const int fixedCols = 10;
    final int totalCols = fixedCols + sortedDefectKeys.length + 1;
    final int notesColIdx = fixedCols + sortedDefectKeys.length;

    final groupDefinitions = <({int start, int end, String label})>[
      (start: 0, end: 3, label: 'Grundinformationen'),
      (start: 4, end: 7, label: 'Fensterspezifikationen'),
      (start: 8, end: 9, label: 'okay'),
      if (sortedDefectKeys.isNotEmpty)
        (start: 10, end: 10 + sortedDefectKeys.length - 1, label: ''),
      (start: notesColIdx, end: notesColIdx, label: 'Anmerkung'),
    ];

    bool isLeftEdge(int col) => groupDefinitions.any((g) => g.start == col);
    bool isRightEdge(int col) => groupDefinitions.any((g) => g.end == col);

    // Row 0 Metadata Style (Dicke Rahmenlinien)
    final metaLeftStyle = CellStyle(
      fontSize: 10,
      fontColorHex: fontBlack,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Bottom,
      topBorder: borderThick,
      bottomBorder: borderThick,
      leftBorder: borderThick,
      rightBorder: borderThick,
    );

    final positionBannerLabelStyle = CellStyle(
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillYellow,
      horizontalAlign: HorizontalAlign.Right,
      verticalAlign: VerticalAlign.Center,
      topBorder: borderThick,
      bottomBorder: borderThick,
      leftBorder: borderThick,
      rightBorder: borderThick,
    );

    final positionNumberStyle = CellStyle(
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillYellow,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      topBorder: borderThick,
      bottomBorder: borderThick,
      leftBorder: borderThick,
      rightBorder: borderThick,
    );

    final blankHeaderStyle = CellStyle(
      topBorder: borderThick,
      bottomBorder: borderThick,
      leftBorder: borderThick,
      rightBorder: borderThick,
    );

    // Row 2 Rotated Column Header Base Style (Centered horizontally with 90° rotation and thick outer borders)
    CellStyle getRotatedHeaderStyle(int col, {ExcelColor? bg}) {
      if (bg != null) {
        return CellStyle(
          fontSize: 12,
          rotation: 90,
          fontColorHex: fontBlack,
          backgroundColorHex: bg,
          horizontalAlign: HorizontalAlign.Center,
          textWrapping: TextWrapping.WrapText,
          topBorder: borderThick,
          bottomBorder: borderThick,
          leftBorder: isLeftEdge(col) ? borderThick : borderThin,
          rightBorder: isRightEdge(col) ? borderThick : borderThin,
        );
      }
      return CellStyle(
        fontSize: 12,
        rotation: 90,
        fontColorHex: fontBlack,
        horizontalAlign: HorizontalAlign.Center,
        textWrapping: TextWrapping.WrapText,
        topBorder: borderThick,
        bottomBorder: borderThick,
        leftBorder: isLeftEdge(col) ? borderThick : borderThin,
        rightBorder: isRightEdge(col) ? borderThick : borderThin,
      );
    }

    final Map<int, double> colWidths = {};
    final Map<int, int> rowLineCounts = {};

    // Apply template column widths
    for (int c = 0; c < fixedCols; c++) {
      colWidths[c] = _windowColWidths[c] ?? 12.0;
    }
    for (int i = 0; i < sortedDefectKeys.length; i++) {
      colWidths[fixedCols + i] = _defectColWidth;
    }
    colWidths[notesColIdx] = _notesColWidth;

    // ── ROW 0: Header Row 1 (Metadata Line & Yellow Position Banner - Dicke Rahmenlinien) ─────
    for (int c = 0; c < totalCols; c++) {
      _setCell(
        sheet,
        colWidths,
        rowLineCounts,
        col: c,
        row: 0,
        text: '',
        style: blankHeaderStyle,
        trackWidth: false,
      );
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0)).cellStyle = blankHeaderStyle;
    }

    final metaText = 'Kunde: $clientName | Objekt: $objectAddress | Datum: $dateStr | Auftragsnr.: $jobNumber | Projekt: $projectNumber | Kontakt Person vor Ort: $contactPerson | Service Techniker: $inspectorName';
    final int metaMergeEnd = (sortedDefectKeys.isNotEmpty) ? 5 : 9;
    for (int c = 0; c <= metaMergeEnd; c++) {
      _setCell(
        sheet,
        colWidths,
        rowLineCounts,
        col: c,
        row: 0,
        text: (c == 0) ? metaText : '',
        style: metaLeftStyle,
        trackWidth: false,
      );
    }
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0),
      CellIndex.indexByColumnRow(columnIndex: metaMergeEnd, rowIndex: 0),
      customValue: TextCellValue(metaText),
    );
    for (int c = 0; c <= metaMergeEnd; c++) {
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0)).cellStyle = metaLeftStyle;
    }

    if (sortedDefectKeys.isNotEmpty) {
      final bannerLabel = jobNumber.isNotEmpty ? 'Mängelbeseitigung $jobNumber, Position:' : 'Angebot, Position:';
      for (int c = 6; c <= 9; c++) {
        _setCell(
          sheet,
          colWidths,
          rowLineCounts,
          col: c,
          row: 0,
          text: (c == 6) ? bannerLabel : '',
          style: positionBannerLabelStyle,
          trackWidth: false,
        );
      }
      sheet.merge(
        CellIndex.indexByColumnRow(columnIndex: 6, rowIndex: 0),
        CellIndex.indexByColumnRow(columnIndex: 9, rowIndex: 0),
        customValue: TextCellValue(bannerLabel),
      );
      for (int c = 6; c <= 9; c++) {
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0)).cellStyle = positionBannerLabelStyle;
      }

      for (int i = 0; i < sortedDefectKeys.length; i++) {
        final colIdx = fixedCols + i;
        _setCell(
          sheet,
          colWidths,
          rowLineCounts,
          col: colIdx,
          row: 0,
          text: '${i + 1}',
          style: positionNumberStyle,
          trackWidth: false,
        );
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: colIdx, rowIndex: 0)).cellStyle = positionNumberStyle;
      }
    }

    // ── ROW 1: Header Row 2 (Group Categories Matching Master Template) ──
    for (final group in groupDefinitions) {
      final style = CellStyle(
        bold: true,
        fontSize: 10,
        fontColorHex: fontBlack,
        horizontalAlign: HorizontalAlign.Center,
        verticalAlign: VerticalAlign.Center,
        topBorder: borderThick,
        bottomBorder: borderThick,
        leftBorder: borderThick,
        rightBorder: borderThick,
      );

      for (int c = group.start; c <= group.end; c++) {
        final isLeft = (c == group.start);
        final text = isLeft ? group.label : ' ';

        _setCell(
          sheet,
          colWidths,
          rowLineCounts,
          col: c,
          row: 1,
          text: text,
          style: style,
          trackWidth: false,
        );
      }

      if (group.end > group.start) {
        sheet.merge(
          CellIndex.indexByColumnRow(columnIndex: group.start, rowIndex: 1),
          CellIndex.indexByColumnRow(columnIndex: group.end, rowIndex: 1),
          customValue: TextCellValue(group.label),
        );
      }

      for (int c = group.start; c <= group.end; c++) {
        sheet.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 1)).cellStyle = style;
      }
    }

    // ── ROW 2: Header Row 3 (90° Rotated Vertical Column Headers) ────────
    final fixedHeaders = [
      'Fenster Nr.',
      'Etage',
      'Raum Nr.',
      'Sonstiges',
      'Fenstertyp\nDreh/Drehkipp\nDIN links/rechts',
      'Material\nAlu/Kunststoff/Holz',
      'Flügelabmaße\nBreite x Höhe\nFlügeltiefe',
      'Beschläge\nHersteller\nArtikelNr.',
      'Fenster in Ordnung',
      'Raffstore in Ordnung',
    ];

    for (int col = 0; col < fixedHeaders.length; col++) {
      ExcelColor bg = fillWhite;
      if (col == 8 || col == 9) {
        bg = fillSoftBlue;
      } else {
        bg = fillWhite;
      }

      final headerStyle = getRotatedHeaderStyle(col, bg: bg);
      _setCell(
        sheet,
        colWidths,
        rowLineCounts,
        col: col,
        row: 2,
        text: fixedHeaders[col],
        style: headerStyle,
        trackWidth: false,
      );
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: 2)).cellStyle = headerStyle;
    }

    // Rotated Defect Headers (Row 2)
    for (int i = 0; i < sortedDefectKeys.length; i++) {
      final colIdx = fixedCols + i;
      final defectLabel = defectMap[sortedDefectKeys[i]]!;
      final defectStyle = getRotatedHeaderStyle(colIdx);
      _setCell(
        sheet,
        colWidths,
        rowLineCounts,
        col: colIdx,
        row: 2,
        text: defectLabel,
        style: defectStyle,
        trackWidth: false,
      );
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: colIdx, rowIndex: 2)).cellStyle = defectStyle;
    }

    // Header for Anmerkung column (Row 2 is empty cell under group header)
    final notesHeaderStyle = CellStyle(
      topBorder: borderThick,
      bottomBorder: borderThick,
      leftBorder: borderThick,
      rightBorder: borderThick,
    );
    _setCell(
      sheet,
      colWidths,
      rowLineCounts,
      col: notesColIdx,
      row: 2,
      text: '',
      style: notesHeaderStyle,
      trackWidth: false,
    );
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: notesColIdx, rowIndex: 2)).cellStyle = notesHeaderStyle;

    // ── ROW 3+: Data Rows ────────────────────────────────────────────────
    int rowIndex = 3;
    final Map<String, int> defectColumnTotals = {};

    for (int r = 0; r < windows.length; r++) {
      final w = windows[r];
      final errors = w['errors'] as List<Map<String, dynamic>>? ?? [];
      final Map<String, int> windowDefectQtyMap = {};
      for (final e in errors) {
        final code = _cleanText(e['errorCode'] ?? e['code']);
        final desc = _cleanText(e['errorDesc'] ?? e['description']);
        final key = code.isNotEmpty ? code : desc;
        final qty = (e['quantity'] as num?)?.toInt() ?? 1;
        if (key.isNotEmpty) {
          windowDefectQtyMap[key] = (windowDefectQtyMap[key] ?? 0) + (qty > 0 ? qty : 1);
        }
      }

      // Compile window notes including junction notes
      final List<String> noteParts = [];
      final jNotes = _cleanNoteText(w['junctionNotes'], 80);
      final wNotes = _cleanNoteText(w['notes'], 80);
      if (jNotes.isNotEmpty) {
        noteParts.add(jNotes);
      }
      if (wNotes.isNotEmpty && wNotes != jNotes) {
        noteParts.add(wNotes);
      }
      final combinedNotes = noteParts.join('; ');

      final windowNumVal = _cleanText(w['windowNumber']);
      final sonstigesVal = _cleanText(w['roomDesignation']).isNotEmpty
          ? _cleanText(w['roomDesignation'])
          : _cleanText(w['sonstiges']);

      final bool isOk = (w['isOK'] == 1 || w['isOK'] == true || w['isOK'] == '1' ||
                         w['windowFunctionOK'] == 1 || w['windowFunctionOK'] == true || w['windowFunctionOK'] == '1');
      final okStr = isOk ? 'J' : 'N';

      final bool hasRaffstore = (w['hasRaffstore'] == 1 || w['hasRaffstore'] == true || w['hasRaffstore'] == '1');
      final bool raffstoreOk = (w['raffstoreOK'] == 1 || w['raffstoreOK'] == true || w['raffstoreOK'] == '1');
      final String raffstoreStr = hasRaffstore ? (raffstoreOk ? 'Ja' : 'Nein') : '';

      final windowValues = [
        windowNumVal,
        _formatFloor(w['floor']),
        _cleanText(w['roomNumber'].toString().isNotEmpty ? w['roomNumber'] : '-'),
        _wrapText(sonstigesVal, 40),
        _wrapText(_cleanText(w['windowType']), 30),
        _wrapText(_cleanText(w['material']), 30),
        _wrapText(_cleanText(w['wingDimensions']), 25),
        _wrapText(_cleanText(w['fittings']), 30),
        okStr,
        raffstoreStr,
      ];

      final bool isLastWindowRow = (r == windows.length - 1);

      for (int c = 0; c < windowValues.length; c++) {
        ExcelColor cellBg = fillWhite;
        if (c == 8) {
          // Fenster in Ordnung: light blue background for 'J', light-light blue for 'N'
          cellBg = (okStr == 'J') ? fillMediumBlue : fillSoftBlue;
        } else if (c == 9) {
          // Raffstore in Ordnung: light blue for 'Ja', light-light blue for 'Nein', white if empty
          if (raffstoreStr == 'Ja' || raffstoreStr == 'J') {
            cellBg = fillMediumBlue;
          } else if (raffstoreStr == 'Nein' || raffstoreStr == 'N') {
            cellBg = fillSoftBlue;
          } else {
            cellBg = fillWhite;
          }
        }

        final cellStyle = CellStyle(
          fontSize: 10,
          fontColorHex: fontBlack,
          backgroundColorHex: cellBg,
          horizontalAlign: HorizontalAlign.Center,
          verticalAlign: VerticalAlign.Center,
          textWrapping: TextWrapping.WrapText,
          topBorder: (r == 0) ? borderThick : borderThin,
          bottomBorder: isLastWindowRow ? borderThick : borderThin,
          leftBorder: isLeftEdge(c) ? borderThick : borderThin,
          rightBorder: isRightEdge(c) ? borderThick : borderThin,
        );

        _setCell(
          sheet,
          colWidths,
          rowLineCounts,
          col: c,
          row: rowIndex,
          text: windowValues[c],
          style: cellStyle,
          trackWidth: false,
        );
      }

      // Defect quantities
      for (int i = 0; i < sortedDefectKeys.length; i++) {
        final key = sortedDefectKeys[i];
        final colIdx = fixedCols + i;
        String valText = '';
        if (windowDefectQtyMap.containsKey(key)) {
          final qty = windowDefectQtyMap[key]!;
          valText = '$qty';
          defectColumnTotals[key] = (defectColumnTotals[key] ?? 0) + qty;
        }
        final defectCellStyle = CellStyle(
          fontSize: 10,
          fontColorHex: fontBlack,
          backgroundColorHex: fillWhite,
          horizontalAlign: HorizontalAlign.Center,
          verticalAlign: VerticalAlign.Center,
          textWrapping: TextWrapping.WrapText,
          topBorder: (r == 0) ? borderThick : borderThin,
          bottomBorder: isLastWindowRow ? borderThick : borderThin,
          leftBorder: isLeftEdge(colIdx) ? borderThick : borderThin,
          rightBorder: isRightEdge(colIdx) ? borderThick : borderThin,
        );
        _setCell(
          sheet,
          colWidths,
          rowLineCounts,
          col: colIdx,
          row: rowIndex,
          text: valText,
          style: defectCellStyle,
          trackWidth: false,
        );
      }

      // Anmerkung Cell
      final noteCellStyle = CellStyle(
        fontSize: 10,
        fontColorHex: fontBlack,
        backgroundColorHex: fillWhite,
        horizontalAlign: HorizontalAlign.Center,
        verticalAlign: VerticalAlign.Center,
        textWrapping: TextWrapping.WrapText,
        topBorder: (r == 0) ? borderThick : borderThin,
        bottomBorder: isLastWindowRow ? borderThick : borderThin,
        leftBorder: borderThick,
        rightBorder: borderThick,
      );
      _setCell(
        sheet,
        colWidths,
        rowLineCounts,
        col: notesColIdx,
        row: rowIndex,
        text: combinedNotes,
        style: noteCellStyle,
        trackWidth: false,
      );

      rowIndex++;
    }

    // ── BOTTOM SUMMARY ROW: Total Sums ───────────────────────────────────
    for (int c = 0; c < totalCols; c++) {
      ExcelColor bg = fillWhite;
      if (c >= 6 && c <= 9) {
        // Columns 6..9 are light-light blue
        bg = fillSoftBlue;
      } else if (c >= fixedCols && c < notesColIdx) {
        // Dynamic inserted columns of errors are light-light blue
        bg = fillSoftBlue;
      } else {
        bg = fillWhite;
      }

      final summaryCellStyle = CellStyle(
        bold: true,
        fontSize: 10,
        fontColorHex: fontBlack,
        backgroundColorHex: bg,
        horizontalAlign: HorizontalAlign.Center,
        verticalAlign: VerticalAlign.Center,
        topBorder: borderThick,
        bottomBorder: borderThick,
        leftBorder: isLeftEdge(c) ? borderThick : borderThin,
        rightBorder: isRightEdge(c) ? borderThick : borderThin,
      );
      _setCell(
        sheet,
        colWidths,
        rowLineCounts,
        col: c,
        row: rowIndex,
        text: '',
        style: summaryCellStyle,
        trackWidth: false,
      );
    }

    // Merge columns 0 to 5 in white
    final emptySpanStyle = CellStyle(
      bold: true,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      topBorder: borderThick,
      bottomBorder: borderThick,
      leftBorder: borderThick,
      rightBorder: borderThick,
    );
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: rowIndex),
      CellIndex.indexByColumnRow(columnIndex: 5, rowIndex: rowIndex),
      customValue: TextCellValue(''),
    );
    for (int c = 0; c <= 5; c++) {
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: rowIndex)).cellStyle = emptySpanStyle;
    }

    // Merge columns 6 to 9 with light-light blue background and label "Summe für Mängelbeseitigung"
    final blueSpanStyle = CellStyle(
      bold: true,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillSoftBlue,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      topBorder: borderThick,
      bottomBorder: borderThick,
      leftBorder: borderThick,
      rightBorder: borderThick,
    );
    sheet.merge(
      CellIndex.indexByColumnRow(columnIndex: 6, rowIndex: rowIndex),
      CellIndex.indexByColumnRow(columnIndex: 9, rowIndex: rowIndex),
      customValue: TextCellValue('Summe für Mängelbeseitigung'),
    );
    for (int c = 6; c <= 9; c++) {
      sheet.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: rowIndex)).cellStyle = blueSpanStyle;
    }

    for (int i = 0; i < sortedDefectKeys.length; i++) {
      final key = sortedDefectKeys[i];
      final colIdx = fixedCols + i;
      final total = defectColumnTotals[key] ?? 0;
      final summaryDefectStyle = CellStyle(
        bold: true,
        fontSize: 10,
        fontColorHex: fontBlack,
        backgroundColorHex: fillSoftBlue,
        horizontalAlign: HorizontalAlign.Center,
        verticalAlign: VerticalAlign.Center,
        topBorder: borderThick,
        bottomBorder: borderThick,
        leftBorder: isLeftEdge(colIdx) ? borderThick : borderThin,
        rightBorder: isRightEdge(colIdx) ? borderThick : borderThin,
      );
      _setCell(
        sheet,
        colWidths,
        rowLineCounts,
        col: colIdx,
        row: rowIndex,
        text: '$total',
        style: summaryDefectStyle,
        trackWidth: false,
      );
    }

    // Anmerkung column in summary row (white colored)
    final noteSummaryStyle = CellStyle(
      bold: true,
      fontSize: 10,
      fontColorHex: fontBlack,
      backgroundColorHex: fillWhite,
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      topBorder: borderThick,
      bottomBorder: borderThick,
      leftBorder: borderThick,
      rightBorder: borderThick,
    );
    _setCell(
      sheet,
      colWidths,
      rowLineCounts,
      col: notesColIdx,
      row: rowIndex,
      text: '',
      style: noteSummaryStyle,
      trackWidth: false,
    );

    // Apply exact template dimensions
    for (final entry in colWidths.entries) {
      sheet.setColumnWidth(entry.key, entry.value);
    }

    sheet.setRowHeight(0, 18.75);
    sheet.setRowHeight(1, 52.50);
    sheet.setRowHeight(2, 201.75);

    for (int r = 3; r < rowIndex; r++) {
      final lines = rowLineCounts[r] ?? 1;
      sheet.setRowHeight(r, max(33.0, lines * 17.0));
    }
    sheet.setRowHeight(rowIndex, 25.0);

    final file = File(outputPath);
    await file.parent.create(recursive: true);
    final rawBytes = excel.save();
    if (rawBytes != null) {
      final finalBytes = _injectPrintHeaderAndLogo(
        rawBytes,
        sheetName: sheetName,
        headerTitle: 'Prüfprotokol Fenster',
      );
      await file.writeAsBytes(finalBytes);
    }
    return file;
  }

  /// Exports complete historical audit data for a client into a multi-tab Excel workbook
  static Future<File> exportClientAudit(String clientName, String outputPath) async {
    final clientData = await DatabaseService.getClientAuditExportData(clientName);
    final inspections = clientData['inspections'] as List<Map<String, dynamic>>? ?? [];

    final excel = Excel.createExcel();

    final borderThin = Border(borderStyle: BorderStyle.Thin, borderColorHex: ExcelColor.fromHexString('#000000'));
    final borderMedium = Border(borderStyle: BorderStyle.Medium, borderColorHex: ExcelColor.fromHexString('#000000'));

    final headerStyle = CellStyle(
      bold: true,
      fontSize: 10,
      fontColorHex: ExcelColor.fromHexString('#FFFFFF'),
      backgroundColorHex: ExcelColor.fromHexString('#1F497D'),
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      topBorder: borderMedium,
      bottomBorder: borderMedium,
      leftBorder: borderThin,
      rightBorder: borderThin,
    );

    final headerRotatedStyle = CellStyle(
      bold: true,
      fontSize: 9,
      rotation: 90,
      fontColorHex: ExcelColor.fromHexString('#FFFFFF'),
      backgroundColorHex: ExcelColor.fromHexString('#1F497D'),
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Bottom,
      topBorder: borderMedium,
      bottomBorder: borderMedium,
      leftBorder: borderThin,
      rightBorder: borderThin,
    );

    final titleStyle = CellStyle(
      bold: true,
      fontSize: 12,
      fontColorHex: ExcelColor.fromHexString('#1F497D'),
      verticalAlign: VerticalAlign.Center,
    );

    final metaStyle = CellStyle(
      fontSize: 10,
      fontColorHex: ExcelColor.fromHexString('#333333'),
      verticalAlign: VerticalAlign.Center,
    );

    final dataCenterEven = CellStyle(
      fontSize: 9,
      fontColorHex: ExcelColor.fromHexString('#000000'),
      backgroundColorHex: ExcelColor.fromHexString('#FFFFFF'),
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      topBorder: borderThin,
      bottomBorder: borderThin,
      leftBorder: borderThin,
      rightBorder: borderThin,
    );

    final dataCenterOdd = CellStyle(
      fontSize: 9,
      fontColorHex: ExcelColor.fromHexString('#000000'),
      backgroundColorHex: ExcelColor.fromHexString('#F8FAFC'),
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      topBorder: borderThin,
      bottomBorder: borderThin,
      leftBorder: borderThin,
      rightBorder: borderThin,
    );

    final dataLeftEven = CellStyle(
      fontSize: 9,
      fontColorHex: ExcelColor.fromHexString('#000000'),
      backgroundColorHex: ExcelColor.fromHexString('#FFFFFF'),
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      topBorder: borderThin,
      bottomBorder: borderThin,
      leftBorder: borderThin,
      rightBorder: borderThin,
    );

    final dataLeftOdd = CellStyle(
      fontSize: 9,
      fontColorHex: ExcelColor.fromHexString('#000000'),
      backgroundColorHex: ExcelColor.fromHexString('#F8FAFC'),
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      topBorder: borderThin,
      bottomBorder: borderThin,
      leftBorder: borderThin,
      rightBorder: borderThin,
    );

    // ── Tab 1: Customer Overview ──────────────────────────────────────────
    final overviewSheet = excel['Übersicht & Kundenstamm'];
    if (excel.sheets.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }

    final Map<int, double> overviewColWidths = {};
    final Map<int, int> overviewRowLineCounts = {};

    overviewSheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0))
      ..value = TextCellValue('KUNDE: ${_cleanText(clientName)}')
      ..cellStyle = titleStyle;
    overviewSheet.setRowHeight(0, 26.0);

    overviewSheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 1))
      ..value = TextCellValue('Gesamtzahl durchgeführter Inspektionen: ${inspections.length}')
      ..cellStyle = metaStyle;

    overviewSheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 2))
      ..value = TextCellValue('Erstellungsdatum des Berichts: ${DateFormatHelper.formatDate(DateTime.now())}')
      ..cellStyle = metaStyle;

    final overviewHeaders = ['Inspektions-ID', 'Auftragsnummer', 'Datum', 'Objektadresse', 'Projektnummer', 'Anzahl Türen'];
    for (int col = 0; col < overviewHeaders.length; col++) {
      _setCell(
        overviewSheet,
        overviewColWidths,
        overviewRowLineCounts,
        col: col,
        row: 4,
        text: overviewHeaders[col],
        style: headerStyle,
        trackWidth: true,
      );
    }

    int rowIdx = 5;
    for (final inspData in inspections) {
      final insp = inspData['inspection'] as Map<String, dynamic>;
      final doors = inspData['doors'] as List<Map<String, dynamic>>;
      final isEven = (rowIdx % 2 == 0);
      final cStyle = isEven ? dataCenterEven : dataCenterOdd;
      final lStyle = isEven ? dataLeftEven : dataLeftOdd;

      _setCell(overviewSheet, overviewColWidths, overviewRowLineCounts, col: 0, row: rowIdx, text: '${insp['inspectionId']}', style: cStyle);
      _setCell(overviewSheet, overviewColWidths, overviewRowLineCounts, col: 1, row: rowIdx, text: _cleanText(insp['jobNumber']), style: cStyle);
      _setCell(overviewSheet, overviewColWidths, overviewRowLineCounts, col: 2, row: rowIdx, text: _formatDateValue(insp['date']), style: cStyle);
      _setCell(overviewSheet, overviewColWidths, overviewRowLineCounts, col: 3, row: rowIdx, text: _wrapText(insp['objectAddress'], 40), style: lStyle);
      _setCell(overviewSheet, overviewColWidths, overviewRowLineCounts, col: 4, row: rowIdx, text: _cleanText(insp['projectNumber']), style: cStyle);
      _setCell(overviewSheet, overviewColWidths, overviewRowLineCounts, col: 5, row: rowIdx, text: '${doors.length}', style: cStyle);
      rowIdx++;
    }

    _applyDimensions(overviewSheet, overviewColWidths, overviewRowLineCounts, defaultRowHeight: 22.0, headerRowHeight: 28.0, headerRowIndex: 4);

    // ── Tab 2: Defect History Ledger with All Door Properties ──────────────
    final defectSheet = excel['Mängelhistorie (Revision)'];
    final Map<int, double> defectColWidths = {};
    final Map<int, int> defectRowLineCounts = {};

    final defectHeaders = [
      'Datum', 'Auftrag', 'Barcode', 'Tür-Nr.', 'Geschoss', 'Raumnr.', 'Raum',
      'Türart', 'Zulassung', 'Hersteller', 'Herstellernr', 'DoP-Nr', 'Baujahr', 'Flügel', 'Material', 'DIN',
      'Schließer', 'Schließfolge', 'Schlossmaß', 'Abnahme FSA', 'Bandseite', 'Bandgegenseite',
      'Sturzhöhe innen', 'Sturzhöhe außen', 'Zutrittskontrolle', 'Fluchttürsteu.', 'Fluchtwegsit.', 'Beschilderung', 'Blindzyl.', 'PZ-Zyl.',
      'Garnitur', 'Panikfkt', 'Fluchtricht.OK', 'VollpanikStand', 'FunktionOK',
      'Mängelcode', 'Kategorie', 'Beschreibung', 'Notizen'
    ];

    for (int col = 0; col < defectHeaders.length; col++) {
      final isRotated = (col >= 7 && col <= 34);
      _setCell(
        defectSheet,
        defectColWidths,
        defectRowLineCounts,
        col: col,
        row: 0,
        text: isRotated ? defectHeaders[col] : _wrapText(defectHeaders[col], 40),
        style: isRotated ? headerRotatedStyle : headerStyle,
        trackWidth: !isRotated,
      );
    }

    int defectRowIdx = 1;
    final leftColsDefect = {2, 3, 5, 6, 7, 9, 14, 16, 17, 18, 30, 35, 36, 37, 38};

    for (final inspData in inspections) {
      final insp = inspData['inspection'] as Map<String, dynamic>;
      final doors = inspData['doors'] as List<Map<String, dynamic>>;
      final date = _formatDateValue(insp['date']);
      final job = _cleanText(insp['jobNumber']);

      for (final d in doors) {
        final alias = _cleanText(d['doorAlias']);
        final doorNum = _cleanText(d['doorNumber']);
        final floor = _formatFloor(d['floor']);
        final roomNum = _cleanText(d['roomNumber']);
        final room = _wrapText(d['roomDesignation'], 40);
        final errors = d['errors'] as List<Map<String, dynamic>>? ?? [];

        for (final e in errors) {
          final isEven = (defectRowIdx % 2 == 0);
          final cStyle = isEven ? dataCenterEven : dataCenterOdd;
          final lStyle = isEven ? dataLeftEven : dataLeftOdd;

          final rowData = [
            date, job, alias, doorNum, floor, roomNum, room,
            _wrapText(d['doorType'], 40), _cleanText(d['approvalNumber'] ?? '?'), _wrapText(d['manufacturer'], 40), _cleanText(d['manufacturerNumber'] ?? '?'), _cleanText(d['dopNumber'] ?? '?'), _cleanText(d['manufactureYear'] ?? '?'),
            '${d['wingCount'] ?? 1}', _wrapText(d['material'], 40), _cleanText(d['dinConfiguration']),
            _wrapText(d['closerType'], 40), _wrapText(d['closingSequenceSystem'], 40), _cleanText(d['lockDimensions']),
            _cleanText(d['fsaDriveAcceptanceDate'] ?? '?'),
            _xStr(d['closerOnHingeSide']), _xStr(d['closerOnOppositeSide']),
            _formatLintelHeight(d['lintelHeightInsideOver1m'], d['lintelHeightInsideValue']),
            _formatLintelHeight(d['lintelHeightOutsideOver1m'], d['lintelHeightOutsideValue']),
            _formatAccessControl(d['accessControl']),
            _formatEscapeDoorControl(d['escapeDoorControl']),
            _xStr(d['escapeRouteSituation']), _xStr(d['escapeRouteSignage']),
            _xStr(d['blindCylinder']), _xStr(d['pzCylinder']),
            _wrapText(d['fittingType'], 40), _wrapText(d['panicFunction'], 40),
            _xStr(d['escapeDirectionRespected']), _xStr(d['fullPanicStandWing']),
            _jnStr(d['doorFunctionOK']),
            _cleanText(e['errorCode'] ?? e['code']),
            _wrapText(e['errorCat'] ?? e['category'], 40),
            _wrapText(e['errorDesc'] ?? e['description'], 40),
            _cleanNoteText(e['notes'] ?? d['notes'], 80),
          ];

          for (int c = 0; c < rowData.length; c++) {
            _setCell(
              defectSheet,
              defectColWidths,
              defectRowLineCounts,
              col: c,
              row: defectRowIdx,
              text: rowData[c],
              style: leftColsDefect.contains(c) ? lStyle : cStyle,
              trackWidth: true,
            );
          }
          defectRowIdx++;
        }
      }
    }

    _applyDimensions(defectSheet, defectColWidths, defectRowLineCounts, defaultRowHeight: 22.0, headerRowHeight: 110.0, headerRowIndex: 0);

    // ── Optional RWA Checklist Tabs (using exact RWA reference layout) ─────
    int rwaTabCounter = 0;
    for (final inspData in inspections) {
      final insp = inspData['inspection'] as Map<String, dynamic>;
      final rwaSystems = List<Map<String, dynamic>>.from(
          inspData['rwaSystems'] as List<dynamic>? ?? []);
      final isRwa = (insp['assetType']?.toString().toLowerCase() == 'rwa') ||
          rwaSystems.isNotEmpty;
      if (!isRwa) continue;

      final systemsToExport = rwaSystems.isNotEmpty
          ? rwaSystems
          : <Map<String, dynamic>>[
              {'objectAddress': insp['objectAddress'] ?? ''}
            ];
      final dateStr = _cleanText(insp['date']);
      final yearStr = dateStr.isNotEmpty
          ? dateStr.split('-').first
          : DateTime.now().year.toString();

      for (final rwa in systemsToExport) {
        rwaTabCounter++;
        final baseName = 'RWA $yearStr';
        final tabName = rwaTabCounter == 1 ? baseName : '${baseName}_$rwaTabCounter';
        final rwaSheet = excel[tabName];
        _populateRwaSheet(rwaSheet, insp, rwa);
      }
    }

    final file = File(outputPath);
    final bytes = excel.save();
    if (bytes != null) {
      await file.writeAsBytes(bytes);
    }
    return file;
  }

  /// Exports lifetime history of a single door ("Tür-Akte") into an Excel workbook
  static Future<File> exportDoorHistoryReport(Map<String, dynamic> historyData, String outputPath) async {
    final doorObj = historyData['door'];
    final Map<String, dynamic> door = (doorObj is Door)
        ? doorObj.toMap()
        : (doorObj is Map<String, dynamic> ? doorObj : {});

    final historyItems = historyData['historyItems'] as List<dynamic>? ?? historyData['inspections'] as List<dynamic>? ?? [];

    final excel = Excel.createExcel();
    final String rawAlias = _cleanText(door['doorAlias'] ?? 'Tür');
    final String safeSheetAlias = rawAlias.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final String sheetName = 'Tür-Akte ${safeSheetAlias.length > 20 ? safeSheetAlias.substring(0, 20) : safeSheetAlias}';

    final sheet = excel[sheetName];
    if (excel.sheets.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }

    final borderThin = Border(borderStyle: BorderStyle.Thin, borderColorHex: ExcelColor.fromHexString('#000000'));
    final borderMedium = Border(borderStyle: BorderStyle.Medium, borderColorHex: ExcelColor.fromHexString('#000000'));

    final headerStyle = CellStyle(
      bold: true,
      fontSize: 10,
      fontColorHex: ExcelColor.fromHexString('#FFFFFF'),
      backgroundColorHex: ExcelColor.fromHexString('#1F497D'),
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      topBorder: borderMedium,
      bottomBorder: borderMedium,
      leftBorder: borderThin,
      rightBorder: borderThin,
    );

    final titleStyle = CellStyle(
      bold: true,
      fontSize: 12,
      fontColorHex: ExcelColor.fromHexString('#1F497D'),
      verticalAlign: VerticalAlign.Center,
    );

    final metaKeyStyle = CellStyle(
      bold: true,
      fontSize: 10,
      fontColorHex: ExcelColor.fromHexString('#1F497D'),
      backgroundColorHex: ExcelColor.fromHexString('#D9E1F2'),
      verticalAlign: VerticalAlign.Center,
      topBorder: borderThin,
      bottomBorder: borderThin,
      leftBorder: borderThin,
      rightBorder: borderThin,
    );

    final metaValStyle = CellStyle(
      fontSize: 10,
      fontColorHex: ExcelColor.fromHexString('#000000'),
      backgroundColorHex: ExcelColor.fromHexString('#FFFFFF'),
      verticalAlign: VerticalAlign.Center,
      topBorder: borderThin,
      bottomBorder: borderThin,
      leftBorder: borderThin,
      rightBorder: borderThin,
    );

    final dataCenterEven = CellStyle(
      fontSize: 9,
      fontColorHex: ExcelColor.fromHexString('#000000'),
      backgroundColorHex: ExcelColor.fromHexString('#FFFFFF'),
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      topBorder: borderThin,
      bottomBorder: borderThin,
      leftBorder: borderThin,
      rightBorder: borderThin,
    );

    final dataCenterOdd = CellStyle(
      fontSize: 9,
      fontColorHex: ExcelColor.fromHexString('#000000'),
      backgroundColorHex: ExcelColor.fromHexString('#F8FAFC'),
      horizontalAlign: HorizontalAlign.Center,
      verticalAlign: VerticalAlign.Center,
      topBorder: borderThin,
      bottomBorder: borderThin,
      leftBorder: borderThin,
      rightBorder: borderThin,
    );

    final dataLeftEven = CellStyle(
      fontSize: 9,
      fontColorHex: ExcelColor.fromHexString('#000000'),
      backgroundColorHex: ExcelColor.fromHexString('#FFFFFF'),
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      topBorder: borderThin,
      bottomBorder: borderThin,
      leftBorder: borderThin,
      rightBorder: borderThin,
    );

    final dataLeftOdd = CellStyle(
      fontSize: 9,
      fontColorHex: ExcelColor.fromHexString('#000000'),
      backgroundColorHex: ExcelColor.fromHexString('#F8FAFC'),
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      topBorder: borderThin,
      bottomBorder: borderThin,
      leftBorder: borderThin,
      rightBorder: borderThin,
    );

    final Map<int, double> colWidths = {};
    final Map<int, int> rowLineCounts = {};

    // ── Section 1: Specs (Key-Value Grid for Door Attributes) ─────────────
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0))
      ..value = TextCellValue('STAMMDATEN TÜR-AKTE')
      ..cellStyle = titleStyle;
    sheet.setRowHeight(0, 26.0);

    final specRows = [
      ['Barcode', _cleanText(door['doorAlias']), 'Türnummer', _cleanText(door['doorNumber']), 'Pos.', '${door['pos'] ?? 0}'],
      ['Geschoss', _formatFloor(door['floor']), 'Raumnummer', _cleanText(door['roomNumber']), 'Raumbezeichnung', _wrapText(door['roomDesignation'], 40)],
      ['Türtyp', _wrapText(door['doorType'], 40), 'Zulassungsnummer', _cleanText(door['approvalNumber'] ?? '?'), 'Hersteller', _wrapText(door['manufacturer'], 40)],
      ['Herstellernummer', _cleanText(door['manufacturerNumber'] ?? '?'), 'DoP-Nummer', _cleanText(door['dopNumber'] ?? '?'), 'Baujahr', _cleanText(door['manufactureYear'] ?? '?')],
      ['Flügelanzahl', '${door['wingCount'] ?? 1}', 'Türmaterial', _wrapText(door['material'], 40), 'DIN-Richtung', _cleanText(door['dinConfiguration'])],
      ['Schließertyp', _wrapText(door['closerType'], 40), 'Schließfolgeregler', _wrapText(door['closingSequenceSystem'], 40), 'Schlossmaße', _cleanText(door['lockDimensions'])],
      ['Abnahme FSA/Antrieb', _cleanText(door['fsaDriveAcceptanceDate'] ?? '?'), 'Sturzhöhe innen > 1m', _formatLintelHeight(door['lintelHeightInsideOver1m'], door['lintelHeightInsideValue']), 'Sturzhöhe außen > 1m', _formatLintelHeight(door['lintelHeightOutsideOver1m'], door['lintelHeightOutsideValue'])],
      ['Türschließer auf Bandseite', _xStr(door['closerOnHingeSide']), 'Türschließer auf Bandgegenseite', _xStr(door['closerOnOppositeSide']), 'Zutrittskontrolle', _formatAccessControl(door['accessControl'])],
      ['Fluchttürsteuerung', _formatEscapeDoorControl(door['escapeDoorControl']), 'Fluchtwegsituation', _xStr(door['escapeRouteSituation']), 'Fluchtwegbeschilderung', _xStr(door['escapeRouteSignage'])],
      ['Blindzylinder', _xStr(door['blindCylinder']), 'PZ-Zylinder', _xStr(door['pzCylinder']), 'Garnitur', _wrapText(door['fittingType'], 40)],
      ['Panikfunktion', _wrapText(door['panicFunction'], 40), 'Fluchtrichtung OK', _xStr(door['escapeDirectionRespected']), 'Vollpanik Standflügel', _xStr(door['fullPanicStandWing'])],
      ['Türfunktion OK', _jnStr(door['doorFunctionOK']), 'Notizen', _cleanNoteText(door['notes'], 80), '', ''],
    ];

    for (int r = 0; r < specRows.length; r++) {
      final row = specRows[r];
      final rIdx = 1 + r;
      for (int c = 0; c < row.length; c++) {
        _setCell(
          sheet,
          colWidths,
          rowLineCounts,
          col: c,
          row: rIdx,
          text: row[c],
          style: (c % 2 == 0) ? metaKeyStyle : metaValStyle,
          trackWidth: true,
        );
      }
    }

    // ── Section 2: Timeline ───────────────────────────────────────────────
    final timelineHeaderRow = 14;
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: timelineHeaderRow))
      ..value = TextCellValue('INSPEKTIONSHISTORIE & MÄNGELPROTOKOLL')
      ..cellStyle = titleStyle;
    sheet.setRowHeight(timelineHeaderRow, 26.0);

    final headers = ['Datum', 'Kunde', 'Objektadresse', 'Auftrag', 'Status', 'Erfasste Mängel', 'Notizen'];
    final headerRowIdx = timelineHeaderRow + 1;
    for (int col = 0; col < headers.length; col++) {
      _setCell(
        sheet,
        colWidths,
        rowLineCounts,
        col: col,
        row: headerRowIdx,
        text: _wrapText(headers[col], 40),
        style: headerStyle,
        trackWidth: true,
      );
    }

    int rowIdx = headerRowIdx + 1;
    for (final item in historyItems) {
      final insp = item is Map ? (item['inspection'] as Map<String, dynamic>? ?? item) : <String, dynamic>{};
      final errors = item is Map ? (item['errors'] as List<dynamic>? ?? []) : [];
      final errorSummary = errors.map((e) {
        if (e is Map) {
          final code = _cleanText(e['errorCode'] ?? e['code']);
          final desc = _cleanText(e['catalogDescription'] ?? e['description']);
          return code.isNotEmpty ? (desc.isNotEmpty ? '$code: $desc' : code) : desc;
        }
        return '';
      }).where((s) => s.isNotEmpty).join('\n');

      final isEven = (rowIdx % 2 == 0);
      final cStyle = isEven ? dataCenterEven : dataCenterOdd;
      final lStyle = isEven ? dataLeftEven : dataLeftOdd;

      _setCell(sheet, colWidths, rowLineCounts, col: 0, row: rowIdx, text: _formatDateValue(insp['date']), style: cStyle);
      _setCell(sheet, colWidths, rowLineCounts, col: 1, row: rowIdx, text: _wrapText(insp['clientName'], 40), style: lStyle);
      _setCell(sheet, colWidths, rowLineCounts, col: 2, row: rowIdx, text: _wrapText(insp['objectAddress'], 40), style: lStyle);
      _setCell(sheet, colWidths, rowLineCounts, col: 3, row: rowIdx, text: _cleanText(insp['jobNumber']), style: cStyle);
      _setCell(sheet, colWidths, rowLineCounts, col: 4, row: rowIdx, text: _cleanText(insp['junctionStatus'] ?? insp['status']), style: cStyle);
      _setCell(sheet, colWidths, rowLineCounts, col: 5, row: rowIdx, text: _wrapText(errorSummary, 40), style: lStyle);
      _setCell(sheet, colWidths, rowLineCounts, col: 6, row: rowIdx, text: _cleanNoteText(insp['junctionNotes'] ?? insp['notes'], 80), style: lStyle);
      rowIdx++;
    }

    _applyDimensions(sheet, colWidths, rowLineCounts, defaultRowHeight: 22.0, headerRowHeight: 28.0, headerRowIndex: headerRowIdx);

    final file = File(outputPath);
    final bytes = excel.save();
    if (bytes != null) {
      await file.writeAsBytes(bytes);
    }
    return file;
  }
}
