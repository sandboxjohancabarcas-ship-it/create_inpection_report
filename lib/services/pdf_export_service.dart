import 'dart:io';
import 'dart:math';
import 'dart:ui' show Rect, Size;
import 'package:syncfusion_flutter_pdf/pdf.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/utils/date_format_helper.dart';
import 'package:wartungstool/utils/error_status_helper.dart';

class PdfExportService {
  static String _resolveNotes(dynamic primary, dynamic fallback) {
    final pStr = primary?.toString().trim() ?? '';
    if (pStr.isNotEmpty) return pStr;
    return fallback?.toString().trim() ?? '';
  }

  static bool _isBillableOpenDefect(Map<String, dynamic> e) {
    if (ErrorStatusHelper.isResolved(e['resolutionStatus']?.toString())) {
      return false;
    }
    final code = (e['errorCode'] ?? e['code'] ?? '').toString().trim();
    final desc = (e['errorDesc'] ??
            e['description'] ??
            e['catalogDescription'] ??
            '')
        .toString()
        .trim();
    final cat = (e['errorCat'] ?? e['category'] ?? '').toString().trim();
    final notes = (e['notes'] ?? '').toString().trim();
    if (ErrorStatusHelper.isNotice(
      errorCode: code,
      severity: (e['severity'] ?? '').toString().trim(),
      description: desc,
      category: cat,
      notes: notes,
    )) {
      return false;
    }
    return true;
  }

  static String _formatAccessControl(dynamic val) {
    if (val == null) return 'Nein';
    if (val is bool) return val ? 'Ja' : 'Nein';
    if (val is num) return val == 1 ? 'Ja' : 'Nein';
    final s = val.toString().trim();
    final lower = s.toLowerCase();
    if (s.isEmpty || lower == '0' || lower == 'false' || lower == 'nein') {
      return 'Nein';
    }
    if (lower == '1' || lower == 'true' || lower == 'ja') {
      return 'Ja';
    }
    return s;
  }

  static String _formatEscapeDoorControl(dynamic val) {
    if (val == null) return 'Nein';
    if (val is bool) return val ? 'Ja' : 'Nein';
    if (val is num) return val == 1 ? 'Ja' : 'Nein';
    final s = val.toString().trim();
    final lower = s.toLowerCase();
    if (s.isEmpty || lower == '0' || lower == 'false' || lower == 'nein') {
      return 'Nein';
    }
    if (lower == '1' || lower == 'true' || lower == 'ja') {
      return 'Ja';
    }
    return s;
  }
  static String _boolToStr(dynamic val) {
    if (val == null) return 'Nein';
    if (val is bool) return val ? 'Ja' : 'Nein';
    if (val is num) return val == 1 ? 'Ja' : 'Nein';
    if (val is String) {
      final lower = val.trim().toLowerCase();
      return (lower == '1' || lower == 'true' || lower == 'ja') ? 'Ja' : 'Nein';
    }
    return 'Nein';
  }

  static String _xStr(dynamic val) {
    if (val == null) return '';
    if (val is bool) return val ? 'X' : '';
    if (val is num) return val == 1 ? 'X' : '';
    if (val is String) {
      final lower = val.trim().toLowerCase();
      return (lower == '1' || lower == 'true' || lower == 'ja' || lower == 'x')
          ? 'X'
          : '';
    }
    return '';
  }

  static String _jnStr(dynamic val) {
    if (val == null) return 'N';
    if (val is bool) return val ? 'J' : 'N';
    if (val is num) return val == 1 ? 'J' : 'N';
    if (val is String) {
      final lower = val.trim().toLowerCase();
      return (lower == '1' || lower == 'true' || lower == 'ja' || lower == 'j')
          ? 'J'
          : 'N';
    }
    return 'N';
  }

  static String _formatLintelHeight(dynamic isOver1m, dynamic heightValue) {
    final valStr = heightValue?.toString().trim() ?? '';
    final bool isTrue = (isOver1m == true ||
        isOver1m == 1 ||
        isOver1m == '1' ||
        isOver1m == 'true' ||
        isOver1m == 'Ja' ||
        isOver1m == 'ja');
    if (valStr.isNotEmpty) return valStr;
    if (isTrue) return 'X';
    return '';
  }

  static String _formatFloor(dynamic val) {
    if (val == null) return '';
    final s = val.toString().trim();
    if (s.isEmpty || s == 'null') return '';
    return s
        .replaceAllMapped(
            RegExp(r'^(\d+)\s*\.\s*(OG|UG)', caseSensitive: false),
            (m) => '${m[1]}.${m[2]?.toUpperCase()}')
        .replaceAllMapped(RegExp(r'^(EG|UG|KG|DG)$', caseSensitive: false),
            (m) => m[1]!.toUpperCase());
  }

  static String _wrapText(dynamic val, [int maxLineLength = 26]) {
    if (val == null) return '';
    final text = val.toString().trim();
    if (text.length <= maxLineLength) return text;

    final paragraphs = text.split('\n');
    final List<String> resultParagraphs = [];

    for (final paragraph in paragraphs) {
      if (paragraph.length <= maxLineLength) {
        resultParagraphs.add(paragraph);
        continue;
      }

      final words = paragraph.split(RegExp(r'\s+'));
      final List<String> lines = [];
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

  /// Exports a single inspection report to a formatted PDF document
  static Future<File> exportSingleInspectionPdf(
    int inspectionId,
    String outputPath, {
    bool isManagerMode = true,
  }) async {
    Map<String, dynamic> data = isManagerMode
        ? await DatabaseService.getSingleInspectionExportData(inspectionId)
        : await LocalDatabaseService.getSingleInspectionExportData(
            inspectionId);
    if (data.isEmpty && isManagerMode) {
      data = await LocalDatabaseService.getSingleInspectionExportData(
          inspectionId);
    }
    if (data.isEmpty) {
      throw Exception('Inspektionsdaten nicht gefunden.');
    }

    final insp = data['inspection'] as Map<String, dynamic>;
    final assetType =
        (insp['assetType']?.toString() ?? 'door').trim().toLowerCase();
    if (assetType == 'window') {
      return _exportWindowInspectionPdf(
        inspectionId: inspectionId,
        insp: insp,
        outputPath: outputPath,
        isManagerMode: isManagerMode,
      );
    }
    if (assetType == 'rwa') {
      return _exportRwaInspectionPdf(
        inspectionId: inspectionId,
        insp: insp,
        outputPath: outputPath,
        isManagerMode: isManagerMode,
      );
    }

    final doors = List<Map<String, dynamic>>.from(
        data['doors'] as List<Map<String, dynamic>>);

    // Sort doors ascending by Pos. (pos)
    doors.sort((a, b) {
      final posA = (a['pos'] as num?)?.toInt() ?? 999999;
      final posB = (b['pos'] as num?)?.toInt() ?? 999999;
      if (posA != posB) return posA.compareTo(posB);
      final numA = (a['doorNumber'] as String? ?? '');
      final numB = (b['doorNumber'] as String? ?? '');
      return numA.compareTo(numB);
    });

    // Collect all distinct open (non-resolved, non-Hinweis) error codes & descriptions across doors
    final Map<String, String> defectMap = {};
    for (final d in doors) {
      final errors = d['errors'] as List<Map<String, dynamic>>? ?? [];
      for (final e in errors) {
        if (!_isBillableOpenDefect(e)) continue;
        final code = (e['errorCode'] ?? e['code'] ?? '').toString();
        final desc = (e['errorDesc'] ?? e['description'] ?? '').toString();
        final key = code.isNotEmpty ? code : desc;
        if (key.isNotEmpty) {
          final label =
              code.isNotEmpty ? (desc.isNotEmpty ? '$code $desc' : code) : desc;
          defectMap[key] = label;
        }
      }
    }
    final sortedDefectKeys = defectMap.keys.toList()..sort();

    final document = PdfDocument();
    document.pageSettings.orientation = PdfPageOrientation.landscape;
    document.pageSettings.margins.all =
        12; // Snug margins maximizing usable landscape printable width
    final page = document.pages.add();
    final pageWidth = page.getClientSize().width;

    final PdfFont titleFont =
        PdfStandardFont(PdfFontFamily.helvetica, 12, style: PdfFontStyle.bold);
    final PdfFont headerFont =
        PdfStandardFont(PdfFontFamily.helvetica, 5.5, style: PdfFontStyle.bold);
    final PdfFont bodyFont = PdfStandardFont(PdfFontFamily.helvetica, 5);

    final centerFormat = PdfStringFormat(
      alignment: PdfTextAlignment.center,
      lineAlignment: PdfVerticalAlignment.middle,
    );
    final leftFormat = PdfStringFormat(
      alignment: PdfTextAlignment.left,
      lineAlignment: PdfVerticalAlignment.middle,
    );
    final noWrapCenterFormat = PdfStringFormat(
      alignment: PdfTextAlignment.center,
      lineAlignment: PdfVerticalAlignment.middle,
      wordWrap: PdfWordWrapType.none,
    );

    // Title
    page.graphics.drawString(
      'INSPEKTIONSBERICHT',
      titleFont,
      brush: PdfSolidBrush(PdfColor(13, 71, 161)),
      bounds: Rect.fromLTWH(0, 0, pageWidth, 16),
    );

    // Metadata Block
    final metaText =
        'Kunde: ${insp['clientName'] ?? ''} | Objekt: ${insp['objectAddress'] ?? ''} | Datum: ${DateFormatHelper.formatDate(insp['date'])} | Auftragsnr.: ${insp['jobNumber'] ?? ''} | Projekt: ${insp['projectNumber'] ?? ''} | Prüfer: ${insp['inspectorName'] ?? ''}';

    page.graphics.drawString(
      metaText,
      PdfStandardFont(PdfFontFamily.helvetica, 7),
      bounds: Rect.fromLTWH(0, 18, pageWidth, 18),
    );

    final totalCols = 34 +
        sortedDefectKeys.length +
        1; // 34 fixed + defects + 1 for Anmerkung
    final notesColIdx = 34 + sortedDefectKeys.length;

    final PdfGrid grid = PdfGrid();
    grid.style.cellPadding =
        PdfPaddings(left: 0.6, right: 0.6, top: 1.2, bottom: 1.2);

    grid.columns.add(count: totalCols);

    // Fixed Headers matching Excel export (0..33)
    final fixedHeaders = [
      'Pos.',
      'Barcode',
      'Tür Nr.',
      'Etage',
      'Raum Nr.',
      'Raumbezeichnung',
      'Türtyp (T30/RS/T90/Panik P/WK/usw.)',
      'Zulassungsnummer',
      'Türhersteller / Türsystem',
      'Herstellernummer',
      'DoP-Nummer (Leistungserklärung)',
      'Baujahr',
      'Flügelanzahl',
      'Türmaterial / Türart',
      'DIN L/R',
      'Türschließer / Automatikantrieb',
      'GSR / EMF / EMR',
      'Schloßmaße',
      'Abnahme FSA / Antrieb',
      'Türschließer auf Bandseite',
      'Türschließer auf Bandgegenseite',
      'Sturzhöhe innen über 1m',
      'Sturzhöhe außen über 1m',
      'Zutrittskontrolle',
      'Fluchttürsteuerung / Türwächter',
      'Fluchtwegsituation',
      'Fluchtwegbeschilderung',
      'Blindzylinder',
      'PZ-Zylinder',
      'Garnitur',
      'Panikfunktion',
      'Fluchtrichtung eingehalten',
      'Vollpanik (Standflügel)',
      'Tür einschl. Komponenten in ordentlicher Funktion',
    ];

    int maxHeaderChars = 20;
    for (final h in fixedHeaders) {
      if (h.length > maxHeaderChars) maxHeaderChars = h.length;
    }

    final wrappedDefectHeaders = <String>[];
    for (final k in sortedDefectKeys) {
      final label = defectMap[k]!;
      final wrapped = _wrapText(label, 26);
      wrappedDefectHeaders.add(wrapped);
      for (final line in wrapped.split('\n')) {
        if (line.trim().length > maxHeaderChars) {
          maxHeaderChars = line.trim().length;
        }
      }
    }

    // Base proportional weights for snug column sizing (matching Excel dynamic widths)
    final Map<int, double> baseColWidths = {
      0: 16.0, // Pos.
      1: 22.0, // Barcode
      2: 22.0, // Tür Nr.
      3: 18.0, // Etage
      4: 16.0, // Raum Nr.
      5: 38.0, // Raumbezeichnung
      6: 24.0, // Türtyp
      7: 22.0, // Zulassung
      8: 24.0, // Hersteller
      9: 18.0, // Herstellernr
      10: 18.0, // DoP-Nr
      11: 16.0, // Baujahr
      12: 12.0, // Flügel
      13: 20.0, // Material
      14: 12.0, // DIN
      15: 22.0, // Schließer
      16: 20.0, // Schließfolge
      17: 18.0, // Schlossmaß
      18: 20.0, // Abnahme FSA
      19: 12.0, // Bandseite
      20: 12.0, // Bandgegenseite
      21: 14.0, // Sturz in >1m
      22: 14.0, // Sturz aus >1m
      23: 18.0, // Zutritt
      24: 18.0, // Fluchttürst.
      25: 12.0, // Fluchtwegsit.
      26: 12.0, // Beschilderung
      27: 12.0, // Blindzyl.
      28: 12.0, // PZ-Zyl.
      29: 18.0, // Beschlag
      30: 18.0, // Panikfkt
      31: 12.0, // Fluchtricht.OK
      32: 12.0, // Vollpanik
      33: 12.0, // Okay
    };

    for (int i = 0; i < sortedDefectKeys.length; i++) {
      final lines = wrappedDefectHeaders[i].split('\n');
      baseColWidths[34 + i] = max(
          12.0,
          lines.length *
              6.5); // Proportional width for multi-line rotated defect header
    }
    baseColWidths[notesColIdx] = 36.0; // Anmerkung

    double totalBaseWidth = 0.0;
    for (int c = 0; c < totalCols; c++) {
      totalBaseWidth += (baseColWidths[c] ?? 16.0);
    }
    final scale = pageWidth / totalBaseWidth;
    for (int c = 0; c < totalCols; c++) {
      grid.columns[c].width = (baseColWidths[c] ?? 16.0) * scale;
    }

    // ── 2 HEADER ROWS (Matching Excel Structure, repeated across pages) ──────
    grid.headers.add(2);
    grid.repeatHeader = true;
    final PdfGridRow categoryRow = grid.headers[0];
    final PdfGridRow colHeaderRow = grid.headers[1];

    final catBg = PdfSolidBrush(PdfColor(31, 73, 125)); // #1F497D Dark Blue
    final catFont =
        PdfStandardFont(PdfFontFamily.helvetica, 5.5, style: PdfFontStyle.bold);
    final catBorderPen = PdfPen(PdfColor(31, 73, 125), width: 0.5);
    final whiteCenterFormat = PdfStringFormat(
      alignment: PdfTextAlignment.center,
      lineAlignment: PdfVerticalAlignment.middle,
    );

    categoryRow.height = 16.0;
    for (int c = 0; c < totalCols; c++) {
      categoryRow.cells[c].style.backgroundBrush = catBg;
      categoryRow.cells[c].style.borders.all = catBorderPen;
      categoryRow.cells[c].style.font = catFont;
      categoryRow.cells[c].style.textBrush =
          PdfSolidBrush(PdfColor(255, 255, 255));
      categoryRow.cells[c].style.stringFormat = whiteCenterFormat;
      categoryRow.cells[c].value = '';
    }

    // Row 1 Grouped Categories (Merged Spans)
    categoryRow.cells[0].columnSpan = 6;
    categoryRow.cells[0].value = 'Grundinformationen';

    categoryRow.cells[6].columnSpan = 12;
    categoryRow.cells[6].value = 'Tür Spezifikationen';

    categoryRow.cells[18].columnSpan = 5;
    categoryRow.cells[18].value = 'Installation';

    categoryRow.cells[23].columnSpan = 10;
    categoryRow.cells[23].value = 'Sicherheit & Zugang';

    // Col 33: Okay (single cell, drawn rotated in endCellLayout)
    categoryRow.cells[33].columnSpan = 1;
    categoryRow.cells[33].value = '';

    if (sortedDefectKeys.isNotEmpty) {
      categoryRow.cells[34].columnSpan = sortedDefectKeys.length;
      categoryRow.cells[34].value =
          'Mängelhinweise [${insp['jobNumber'] ?? ''}]';
    }

    // Notes Col: Anmerkung (single cell, drawn rotated in endCellLayout)
    categoryRow.cells[notesColIdx].columnSpan = 1;
    categoryRow.cells[notesColIdx].value = '';

    // Row 2 Rotated Column Headers Setup
    final dynamicHeaderHeight = (max(75.0, min(140.0, maxHeaderChars * 2.9)));
    colHeaderRow.height = dynamicHeaderHeight;

    final headerBorderPen = PdfPen(PdfColor(0, 0, 0), width: 0.6);
    final fixedHeaderBg = PdfSolidBrush(PdfColor(217, 225, 242)); // #D9E1F2
    final defectHeaderBg = PdfSolidBrush(PdfColor(252, 228, 214)); // #FCE4D6
    final notesHeaderBg = PdfSolidBrush(PdfColor(226, 239, 218)); // #E2EFDA

    final allColumnHeaders = <String>[
      ...fixedHeaders,
      ...wrappedDefectHeaders,
      'Anmerkung',
    ];

    for (int c = 0; c < totalCols; c++) {
      colHeaderRow.cells[c].value =
          ''; // Clean so default layout does not draw horizontal text
      colHeaderRow.cells[c].style.borders.all = headerBorderPen;
      if (c < 34) {
        colHeaderRow.cells[c].style.backgroundBrush = fixedHeaderBg;
      } else if (c < notesColIdx) {
        colHeaderRow.cells[c].style.backgroundBrush = defectHeaderBg;
      } else {
        colHeaderRow.cells[c].style.backgroundBrush = notesHeaderBg;
      }
    }

    // Register custom drawing for 90-degree rotated headers on endCellLayout (drawn on top of cell backgrounds)
    grid.endCellLayout = (Object sender, PdfGridEndCellLayoutArgs args) {
      if (!args.isHeaderRow) return;
      final bounds = args.bounds;
      final cellIdx = args.cellIndex;

      // Category Header Row (height ~16pt) vs Rotated Column Header Row (height >= 75pt)
      if (bounds.height <= 25.0) {
        if (cellIdx == 33) {
          final g = args.graphics;
          g.save();
          g.translateTransform(
              bounds.left + (bounds.width / 2) + 1.8, bounds.bottom - 2.5);
          g.rotateTransform(-90);
          g.drawString(
            'Okay',
            PdfStandardFont(PdfFontFamily.helvetica, 5.0,
                style: PdfFontStyle.bold),
            brush: PdfSolidBrush(PdfColor(255, 255, 255)),
          );
          g.restore();
        } else if (cellIdx == notesColIdx) {
          final g = args.graphics;
          g.save();
          g.translateTransform(
              bounds.left + (bounds.width / 2) + 1.8, bounds.bottom - 2.5);
          g.rotateTransform(-90);
          g.drawString(
            'Anmerkung',
            PdfStandardFont(PdfFontFamily.helvetica, 5.0,
                style: PdfFontStyle.bold),
            brush: PdfSolidBrush(PdfColor(255, 255, 255)),
          );
          g.restore();
        }
      } else {
        if (cellIdx < allColumnHeaders.length) {
          final text = allColumnHeaders[cellIdx];
          final lines = text.split('\n');
          final g = args.graphics;
          final lineSpacing = 5.2;
          final startOffsetX = bounds.left +
              (bounds.width / 2) -
              ((lines.length - 1) * lineSpacing / 2);

          for (int l = 0; l < lines.length; l++) {
            final line = lines[l];
            g.save();
            g.translateTransform(
                startOffsetX + (l * lineSpacing) + 1.8, bounds.bottom - 3.0);
            g.rotateTransform(-90);
            g.drawString(
              line,
              PdfStandardFont(PdfFontFamily.helvetica, 4.4,
                  style: PdfFontStyle.bold),
              brush: PdfSolidBrush(PdfColor(0, 0, 0)),
            );
            g.restore();
          }
        }
      }
    };

    // ── DATA ROWS ──────────────────────────────────────────────────────────
    int posCounter = 1;
    final Map<String, int> defectTotals = {};
    final centerCols = {
      0,
      2,
      3,
      12,
      14,
      19,
      20,
      21,
      22,
      25,
      26,
      27,
      28,
      31,
      32,
      33
    };

    final rowBorderPen =
        PdfPen(PdfColor(217, 217, 217), width: 0.5); // #D9D9D9 thin border
    final evenRowBg = PdfSolidBrush(PdfColor(255, 255, 255)); // #FFFFFF
    final oddRowBg = PdfSolidBrush(PdfColor(248, 250, 252)); // #F8FAFC

    for (int r = 0; r < doors.length; r++) {
      final d = doors[r];
      final PdfGridRow row = grid.rows.add();
      final isEven = (r % 2 == 0);
      final currentBg = isEven ? evenRowBg : oddRowBg;

      final errors = d['errors'] as List<Map<String, dynamic>>? ?? [];
      final Map<String, int> doorDefectQtyMap = {};
      final List<String> noticeParts = [];
      for (final e in errors) {
        final code = (e['errorCode'] ?? e['code'] ?? '').toString().trim();
        final desc = (e['errorDesc'] ?? e['description'] ?? '').toString().trim();
        final cat = (e['errorCat'] ?? e['category'] ?? '').toString().trim();
        final errNotes = (e['notes'] ?? '').toString().trim();
        if (ErrorStatusHelper.isResolved(e['resolutionStatus']?.toString())) {
          continue;
        }
        if (ErrorStatusHelper.isNotice(
          errorCode: code,
          severity: (e['severity'] ?? '').toString().trim(),
          description: desc,
          category: cat,
          notes: errNotes,
        )) {
          final noticeText = desc.isNotEmpty
              ? (code.isNotEmpty ? 'Hinweis ($code): $desc' : 'Hinweis: $desc')
              : (errNotes.isNotEmpty ? 'Hinweis: $errNotes' : '');
          if (noticeText.isNotEmpty) {
            noticeParts.add(noticeText);
          }
          continue;
        }
        final key = code.isNotEmpty ? code : desc;
        final qty = (e['quantity'] as num?)?.toInt() ?? 1;
        if (key.isNotEmpty) {
          doorDefectQtyMap[key] = (doorDefectQtyMap[key] ?? 0) + qty;
        }
      }

      final floorVal = _formatFloor(d['floor']);

      final rowValues = [
        '${d['pos'] ?? posCounter}',
        d['doorAlias']?.toString() ?? '',
        d['doorNumber']?.toString() ?? '',
        floorVal,
        d['roomNumber']?.toString() ?? '',
        d['roomDesignation']?.toString() ?? '',
        d['doorType']?.toString() ?? '',
        d['approvalNumber']?.toString() ?? '?',
        d['manufacturer']?.toString() ?? '',
        d['manufacturerNumber']?.toString() ?? '?',
        d['dopNumber']?.toString() ?? '?',
        d['manufactureYear']?.toString() ?? '?',
        '${d['wingCount'] ?? 1}',
        d['material']?.toString() ?? '',
        d['dinConfiguration']?.toString() ?? '',
        d['closerType']?.toString() ?? '',
        d['closingSequenceSystem']?.toString() ?? '',
        d['lockDimensions']?.toString() ?? '',
        d['fsaDriveAcceptanceDate']?.toString() ?? '?',
        _xStr(d['closerOnHingeSide']),
        _xStr(d['closerOnOppositeSide']),
        _formatLintelHeight(
            d['lintelHeightInsideOver1m'], d['lintelHeightInsideValue']),
        _formatLintelHeight(
            d['lintelHeightOutsideOver1m'], d['lintelHeightOutsideValue']),
        d['accessControl'] == 1 ||
                d['accessControl'] == true ||
                d['accessControl'] == 'Ja'
            ? 'Ja'
            : (d['accessControl'] == 0 ||
                    d['accessControl'] == false ||
                    d['accessControl'] == 'Nein'
                ? 'Nein'
                : (d['accessControl']?.toString() ?? 'Nein')),
        d['escapeDoorControl'] == 1 ||
                d['escapeDoorControl'] == true ||
                d['escapeDoorControl'] == 'Ja'
            ? 'Ja'
            : (d['escapeDoorControl'] == 0 ||
                    d['escapeDoorControl'] == false ||
                    d['escapeDoorControl'] == 'Nein'
                ? 'Nein'
                : (d['escapeDoorControl']?.toString() ?? 'Nein')),
        _xStr(d['escapeRouteSituation']),
        _xStr(d['escapeRouteSignage']),
        _xStr(d['blindCylinder']),
        _xStr(d['pzCylinder']),
        d['fittingType']?.toString() ?? '',
        d['panicFunction']?.toString() ?? '',
        _xStr(d['escapeDirectionRespected']),
        _xStr(d['fullPanicStandWing']),
        _jnStr(d['doorFunctionOK']),
      ];

      for (int c = 0; c < rowValues.length; c++) {
        row.cells[c].value = rowValues[c];
        row.cells[c].style.font = bodyFont;
        row.cells[c].style.backgroundBrush = currentBg;
        row.cells[c].style.borders.all = rowBorderPen;

        if (c == 0 || c == 2 || c == 3) {
          row.cells[c].style.stringFormat = noWrapCenterFormat;
        } else {
          row.cells[c].style.stringFormat =
              centerCols.contains(c) ? centerFormat : leftFormat;
        }
      }

      for (int i = 0; i < sortedDefectKeys.length; i++) {
        final key = sortedDefectKeys[i];
        final colIdx = 34 + i;
        if (doorDefectQtyMap.containsKey(key)) {
          final qty = doorDefectQtyMap[key]!;
          row.cells[colIdx].value = '$qty';
          defectTotals[key] = (defectTotals[key] ?? 0) + qty;
        } else {
          row.cells[colIdx].value = '';
        }
        row.cells[colIdx].style.font = bodyFont;
        row.cells[colIdx].style.stringFormat = centerFormat;
        row.cells[colIdx].style.backgroundBrush = currentBg;
        row.cells[colIdx].style.borders.all = rowBorderPen;
      }

      final List<String> noteParts = [];
      final primaryNote = _resolveNotes(d['junctionNotes'], d['notes']);
      if (primaryNote.isNotEmpty) {
        noteParts.add(primaryNote);
      }
      for (final notice in noticeParts) {
        if (!primaryNote.toLowerCase().contains(notice.toLowerCase())) {
          noteParts.add(notice);
        }
      }
      final doorNotes = noteParts.join('; ');
      row.cells[notesColIdx].value = doorNotes;
      row.cells[notesColIdx].style.font = bodyFont;
      row.cells[notesColIdx].style.stringFormat = leftFormat;
      row.cells[notesColIdx].style.backgroundBrush = currentBg;
      row.cells[notesColIdx].style.borders.all = rowBorderPen;

      posCounter++;
    }

    // ── SUMMARY ROW (Totals) ───────────────────────────────────────────────
    final PdfGridRow summaryRow = grid.rows.add();
    final summaryBorderPen = PdfPen(PdfColor(0, 0, 0), width: 1.0);
    final summaryBg = PdfSolidBrush(PdfColor(226, 239, 218)); // #E2EFDA

    for (int c = 0; c < totalCols; c++) {
      summaryRow.cells[c].style.backgroundBrush = summaryBg;
      summaryRow.cells[c].style.borders.top = summaryBorderPen;
      summaryRow.cells[c].style.borders.bottom = summaryBorderPen;
      summaryRow.cells[c].style.borders.left = rowBorderPen;
      summaryRow.cells[c].style.borders.right = rowBorderPen;
    }

    // Merge columns 0 to 33 for the summary label on this special row
    summaryRow.cells[0].columnSpan = 34;
    summaryRow.cells[0].value = 'Summe für Mängelbeseitigung';
    summaryRow.cells[0].style.font = headerFont;
    summaryRow.cells[0].style.stringFormat = leftFormat;

    for (int i = 0; i < sortedDefectKeys.length; i++) {
      final key = sortedDefectKeys[i];
      final colIdx = 34 + i;
      final total = defectTotals[key] ?? 0;
      summaryRow.cells[colIdx].value = '$total';
      summaryRow.cells[colIdx].style.font = headerFont;
      summaryRow.cells[colIdx].style.stringFormat = centerFormat;
    }

    grid.draw(
      page: page,
      bounds: Rect.fromLTWH(0, 38, pageWidth, page.getClientSize().height - 42),
    );

    final file = File(outputPath);
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    final List<int> bytes = await document.save();
    document.dispose();
    await file.writeAsBytes(bytes);
    return file;
  }

  /// Exports lifetime history of a single door ("Tür-Akte") into a PDF dossier
  static Future<File> exportDoorHistoryPdf(
      Map<String, dynamic> historyData, String outputPath) async {
    final doorObj = historyData['door'];
    final Map<String, dynamic> door = (doorObj is Door)
        ? doorObj.toMap()
        : (doorObj is Map<String, dynamic> ? doorObj : {});

    final historyItems = historyData['historyItems'] as List<dynamic>? ??
        historyData['inspections'] as List<dynamic>? ??
        [];

    final document = PdfDocument();
    final page = document.pages.add();

    final PdfFont titleFont =
        PdfStandardFont(PdfFontFamily.helvetica, 16, style: PdfFontStyle.bold);
    final PdfFont subTitleFont =
        PdfStandardFont(PdfFontFamily.helvetica, 12, style: PdfFontStyle.bold);
    final PdfFont headerFont =
        PdfStandardFont(PdfFontFamily.helvetica, 10, style: PdfFontStyle.bold);
    final PdfFont bodyFont = PdfStandardFont(PdfFontFamily.helvetica, 8);

    // Title
    page.graphics.drawString(
      'TÜR-AKTE (PATIENTEN-DOKUMENTATION)',
      titleFont,
      brush: PdfSolidBrush(PdfColor(13, 71, 161)),
      bounds: Rect.fromLTWH(0, 0, page.getClientSize().width, 25),
    );

    final String alias = (door['doorAlias'] ?? '').toString();
    final String provAlias = (door['provisionalAlias'] ?? alias).toString();
    final String doorNum = (door['doorNumber'] ?? '').toString();

    // Door Info Card with All Door Properties
    final doorSpecsText =
        'Barcode: $alias  |  Alias: $provAlias  |  Türnummer: $doorNum  |  Pos: ${door['pos'] ?? 0}\n'
        'Geschoss: ${_formatFloor(door['floor'])}  |  Raumnr.: ${door['roomNumber'] ?? ''}  |  Raum: ${door['roomDesignation'] ?? ''}\n'
        'Türart: ${door['doorType'] ?? ''}  |  Flügelanzahl: ${door['wingCount'] ?? 1}  |  Material: ${door['material'] ?? ''}  |  Hersteller: ${door['manufacturer'] ?? ''}\n'
        'Zulassungs-Nr.: ${door['approvalNumber'] ?? ''}  |  Hersteller-Nr.: ${door['manufacturerNumber'] ?? ''}  |  DoP-Nr.: ${door['dopNumber'] ?? ''}  |  Baujahr: ${door['manufactureYear'] ?? ''}\n'
        'DIN-Richtung: ${door['dinConfiguration'] ?? ''}  |  Schließertyp: ${door['closerType'] ?? ''}  |  Schließfolgeregler: ${door['closingSequenceSystem'] ?? ''}\n'
        'Schlossmaße: ${door['lockDimensions'] ?? ''}  |  Beschlagart: ${door['fittingType'] ?? ''}  |  Panikfunktion: ${door['panicFunction'] ?? ''}  |  Zutrittskontrolle: ${_formatAccessControl(door['accessControl'])}\n'
        'Türschließer auf Bandseite: ${_boolToStr(door['closerOnHingeSide'])}  |  Türschließer auf Bandgegenseite: ${_boolToStr(door['closerOnOppositeSide'])}  |  Sturzhöhe innen > 1m: ${_formatLintelHeight(door['lintelHeightInsideOver1m'], door['lintelHeightInsideValue'])}  |  Sturzhöhe außen > 1m: ${_formatLintelHeight(door['lintelHeightOutsideOver1m'], door['lintelHeightOutsideValue'])}\n'
        'Abnahme FSA / Antrieb: ${door['fsaDriveAcceptanceDate'] ?? '?'}  |  Fluchttürsteuerung: ${_formatEscapeDoorControl(door['escapeDoorControl'])}  |  Fluchtwegsituation: ${_boolToStr(door['escapeRouteSituation'])}  |  Beschilderung: ${_boolToStr(door['escapeRouteSignage'])}\n'
        'Blindzylinder: ${_boolToStr(door['blindCylinder'])}  |  PZ-Zylinder: ${_boolToStr(door['pzCylinder'])}  |  Fluchtrichtung beachtet: ${_boolToStr(door['escapeDirectionRespected'])}\n'
        'Vollpanik Standflügel: ${_boolToStr(door['fullPanicStandWing'])}  |  Türfunktion OK: ${_boolToStr(door['doorFunctionOK'])}';

    final double pageWidth = page.getClientSize().width;
    final Size measuredSpecs = bodyFont.measureString(
      doorSpecsText,
      layoutArea: Size(pageWidth, 0),
    );
    final double specsHeight = max(125.0, measuredSpecs.height + 12.0);
    final double historyHeadingTop = 30.0 + specsHeight + 8.0;
    final double gridTop = historyHeadingTop + 25.0;

    page.graphics.drawString(
      doorSpecsText,
      bodyFont,
      bounds: Rect.fromLTWH(0, 30, pageWidth, specsHeight),
    );

    page.graphics.drawString(
      'INSPEKTIONSHISTORIE & VERLAUF',
      subTitleFont,
      brush: PdfSolidBrush(PdfColor(27, 94, 32)),
      bounds: Rect.fromLTWH(0, historyHeadingTop, pageWidth, 20),
    );

    final PdfGrid grid = PdfGrid();
    grid.columns.add(count: 6);
    grid.headers.add(1);

    final PdfGridRow headerRow = grid.headers[0];
    headerRow.cells[0].value = 'Datum';
    headerRow.cells[1].value = 'Kunde';
    headerRow.cells[2].value = 'Auftrag';
    headerRow.cells[3].value = 'Status';
    headerRow.cells[4].value = 'Erfasste Mängel';
    headerRow.cells[5].value = 'Notizen';

    for (int i = 0; i < headerRow.cells.count; i++) {
      headerRow.cells[i].style.font = headerFont;
      headerRow.cells[i].style.backgroundBrush =
          PdfSolidBrush(PdfColor(230, 245, 233));
    }

    for (final item in historyItems) {
      final PdfGridRow row = grid.rows.add();
      final insp = item is Map
          ? (item['inspection'] as Map<String, dynamic>? ?? item)
          : <String, dynamic>{};
      final errors =
          item is Map ? (item['errors'] as List<dynamic>? ?? []) : [];
      final errorSummary = errors
          .map((e) {
            if (e is Map) {
              final code = (e['errorCode'] ?? e['code'] ?? '').toString().trim();
              final desc = (e['catalogDescription'] ??
                      e['errorDesc'] ??
                      e['description'] ??
                      '')
                  .toString()
                  .trim();
              final cat = (e['errorCat'] ?? e['category'] ?? '').toString().trim();
              final notes = (e['notes'] ?? '').toString().trim();
              if (ErrorStatusHelper.isNotice(
                errorCode: code,
                severity: (e['severity'] ?? '').toString().trim(),
                description: desc,
                category: cat,
                notes: notes,
              )) {
                return '';
              }
              final base = code.isNotEmpty
                  ? (desc.isNotEmpty ? '$code: $desc' : code)
                  : desc;
              if (base.isEmpty) return '';
              return ErrorStatusHelper.isResolved(
                      e['resolutionStatus']?.toString())
                  ? '$base [Behoben]'
                  : base;
            }
            return '';
          })
          .where((s) => s.isNotEmpty)
          .join('\n');

      row.cells[0].value = DateFormatHelper.formatDate(insp['date']);
      row.cells[1].value = (insp['clientName'] ?? '').toString();
      row.cells[2].value = (insp['jobNumber'] ?? '').toString();
      row.cells[3].value =
          _resolveNotes(insp['junctionStatus'], insp['status']);
      row.cells[4].value =
          errorSummary.isEmpty ? 'Mängelfrei (Grün)' : errorSummary;
      row.cells[5].value =
          _resolveNotes(insp['junctionNotes'], insp['notes']);

      for (int i = 0; i < row.cells.count; i++) {
        row.cells[i].style.font = bodyFont;
      }
    }

    grid.repeatHeader = true;
    grid.draw(
      page: page,
      bounds: Rect.fromLTWH(
        0,
        gridTop,
        pageWidth,
        max(100.0, page.getClientSize().height - gridTop - 10),
      ),
    );

    final file = File(outputPath);
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    final List<int> bytes = await document.save();
    document.dispose();
    await file.writeAsBytes(bytes);
    return file;
  }

  /// Exports a complete multi-inspection Client Audit report to PDF across all
  /// inspections of [clientName] (instead of only the first inspection).
  static Future<File> exportClientAuditPdf(
    String clientName,
    String outputPath, {
    bool isManagerMode = true,
  }) async {
    final clientData = isManagerMode
        ? await DatabaseService.getClientAuditExportData(clientName)
        : await LocalDatabaseService.getClientAuditExportData(clientName);
    final inspections =
        clientData['inspections'] as List<Map<String, dynamic>>? ?? [];
    if (inspections.isEmpty) {
      throw Exception('Keine Inspektionen für diesen Kunden vorhanden.');
    }

    final document = PdfDocument();
    document.pageSettings.orientation = PdfPageOrientation.landscape;
    document.pageSettings.margins.all = 18;
    final page = document.pages.add();
    final pageWidth = page.getClientSize().width;

    final titleFont =
        PdfStandardFont(PdfFontFamily.helvetica, 14, style: PdfFontStyle.bold);
    final sectionFont =
        PdfStandardFont(PdfFontFamily.helvetica, 10, style: PdfFontStyle.bold);
    final headerFont =
        PdfStandardFont(PdfFontFamily.helvetica, 8, style: PdfFontStyle.bold);
    final bodyFont = PdfStandardFont(PdfFontFamily.helvetica, 7.5);

    page.graphics.drawString(
      'KUNDEN-AUDIT BERICHT: $clientName',
      titleFont,
      brush: PdfSolidBrush(PdfColor(13, 71, 161)),
      bounds: Rect.fromLTWH(0, 0, pageWidth, 20),
    );
    page.graphics.drawString(
      'Inspektionen gesamt: ${inspections.length}  |  Erstellt am: ${DateFormatHelper.formatDate(DateTime.now())}',
      bodyFont,
      bounds: Rect.fromLTWH(0, 22, pageWidth, 14),
    );

    // 1. Overview table of ALL client inspections
    final overviewGrid = PdfGrid();
    overviewGrid.columns.add(count: 6);
    overviewGrid.headers.add(1);
    overviewGrid.repeatHeader = true;
    final ovHeaders = [
      'Auftragsnr.',
      'Datum',
      'Objektadresse',
      'Projekt',
      'Türen',
      'Offene Mängel',
    ];
    for (int i = 0; i < ovHeaders.length; i++) {
      overviewGrid.headers[0].cells[i].value = ovHeaders[i];
      overviewGrid.headers[0].cells[i].style.font = headerFont;
      overviewGrid.headers[0].cells[i].style.backgroundBrush =
          PdfSolidBrush(PdfColor(217, 225, 242));
    }

    final List<List<String>> openDefectRows = [];
    for (final inspData in inspections) {
      final insp = inspData['inspection'] as Map<String, dynamic>;
      final doors = inspData['doors'] as List<Map<String, dynamic>>? ?? [];
      int openDefects = 0;
      final dateStr = DateFormatHelper.formatDate(insp['date']);
      final jobStr = (insp['jobNumber'] ?? '').toString();

      for (final d in doors) {
        final errors = d['errors'] as List<Map<String, dynamic>>? ?? [];
        for (final e in errors) {
          if (!_isBillableOpenDefect(e)) continue;
          final qty = (e['quantity'] as num?)?.toInt() ?? 1;
          openDefects += qty;
          openDefectRows.add([
            dateStr,
            jobStr,
            (d['doorNumber'] ?? d['doorAlias'] ?? '').toString(),
            _formatFloor(d['floor']),
            (e['errorCode'] ?? e['code'] ?? '').toString(),
            (e['errorDesc'] ?? e['description'] ?? '').toString(),
            '$qty',
            _resolveNotes(
              e['notes'],
              _resolveNotes(d['junctionNotes'], d['notes']),
            ),
          ]);
        }
      }

      final row = overviewGrid.rows.add();
      row.cells[0].value = jobStr;
      row.cells[1].value = dateStr;
      row.cells[2].value = (insp['objectAddress'] ?? '').toString();
      row.cells[3].value = (insp['projectNumber'] ?? '').toString();
      row.cells[4].value = '${doors.length}';
      row.cells[5].value = '$openDefects';
      for (int i = 0; i < 6; i++) {
        row.cells[i].style.font = bodyFont;
      }
    }

    final overviewLayout = overviewGrid.draw(
      page: page,
      bounds: Rect.fromLTWH(0, 42, pageWidth, page.getClientSize().height - 50),
    );

    // 2. Open Door Defect Ledger across all inspections
    if (openDefectRows.isNotEmpty) {
      PdfPage defectPage = overviewLayout?.page ?? page;
      double startY = (overviewLayout?.bounds.bottom ?? 160) + 18;
      if (startY > defectPage.getClientSize().height - 90) {
        defectPage = document.pages.add();
        startY = 10;
      }

      defectPage.graphics.drawString(
        'OFFENE MÄNGEL (ALLE INSPEKTIONEN)',
        sectionFont,
        brush: PdfSolidBrush(PdfColor(183, 28, 28)),
        bounds: Rect.fromLTWH(0, startY, pageWidth, 16),
      );

      final defectGrid = PdfGrid();
      defectGrid.columns.add(count: 8);
      defectGrid.headers.add(1);
      defectGrid.repeatHeader = true;
      final dHeaders = [
        'Datum',
        'Auftrag',
        'Tür-Nr.',
        'Etage',
        'Code',
        'Mangelbeschreibung',
        'Anz.',
        'Notizen',
      ];
      for (int i = 0; i < dHeaders.length; i++) {
        defectGrid.headers[0].cells[i].value = dHeaders[i];
        defectGrid.headers[0].cells[i].style.font = headerFont;
        defectGrid.headers[0].cells[i].style.backgroundBrush =
            PdfSolidBrush(PdfColor(252, 228, 214));
      }
      for (final vals in openDefectRows) {
        final row = defectGrid.rows.add();
        for (int i = 0; i < vals.length; i++) {
          row.cells[i].value = vals[i];
          row.cells[i].style.font = bodyFont;
        }
      }
      defectGrid.draw(
        page: defectPage,
        bounds: Rect.fromLTWH(
          0,
          startY + 20,
          pageWidth,
          defectPage.getClientSize().height - startY - 26,
        ),
      );
    }

    final file = File(outputPath);
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    final List<int> bytes = await document.save();
    document.dispose();
    await file.writeAsBytes(bytes);
    return file;
  }

  static Future<File> _exportWindowInspectionPdf({
    required int inspectionId,
    required Map<String, dynamic> insp,
    required String outputPath,
    required bool isManagerMode,
  }) async {
    final windows = isManagerMode
        ? await DatabaseService.getWindowsByInspectionIds([inspectionId])
        : await LocalDatabaseService.getWindowsByInspectionIds([inspectionId]);
    final statuses = isManagerMode
        ? await DatabaseService.getWindowInspectionStatuses(inspectionId)
        : await LocalDatabaseService.getWindowInspectionStatuses(inspectionId);
    final junctions = isManagerMode
        ? await DatabaseService.getInspectionWindowsByInspectionId(inspectionId)
        : await LocalDatabaseService.getInspectionWindowsByInspectionId(
            inspectionId);

    final Map<int, List<InspectionWindowError>> errorsByWindowId = {};
    for (final j in junctions) {
      final wId = j['windowId'] as int?;
      final jId = j['id'] as int?;
      if (wId != null && jId != null) {
        errorsByWindowId[wId] = isManagerMode
            ? await DatabaseService.getInspectionWindowErrors(jId)
            : await LocalDatabaseService.getInspectionWindowErrors(jId);
      }
    }

    final PdfDocument document = PdfDocument();
    document.pageSettings.size = PdfPageSize.a4;
    document.pageSettings.orientation = PdfPageOrientation.landscape;
    document.pageSettings.margins.all = 24;

    final PdfPage page = document.pages.add();
    final titleFont =
        PdfStandardFont(PdfFontFamily.helvetica, 14, style: PdfFontStyle.bold);
    final subFont = PdfStandardFont(PdfFontFamily.helvetica, 9);
    final headerFont =
        PdfStandardFont(PdfFontFamily.helvetica, 8, style: PdfFontStyle.bold);
    final bodyFont = PdfStandardFont(PdfFontFamily.helvetica, 8);

    final jobNum = (insp['jobNumber'] ?? '').toString();
    final client = (insp['clientName'] ?? '').toString();
    final address = (insp['objectAddress'] ?? '').toString();
    final dateStr = DateFormatHelper.formatDate(insp['date']);

    page.graphics.drawString(
      'Prüfprotokoll Fenster — Auftrag $jobNum',
      titleFont,
      bounds: Rect.fromLTWH(0, 0, page.getClientSize().width, 20),
    );
    page.graphics.drawString(
      'Kunde: $client  |  Objekt: $address  |  Datum: $dateStr  |  Fenster gesamt: ${windows.length}',
      subFont,
      bounds: Rect.fromLTWH(0, 22, page.getClientSize().width, 16),
    );

    final PdfGrid grid = PdfGrid();
    grid.columns.add(count: 10);
    final headers = [
      'Pos.',
      'Fenster-Nr.',
      'Alias',
      'Etage',
      'Raum',
      'Bezeichnung',
      'Typ',
      'Material',
      'Funktion OK',
      'Status / Mängel',
    ];
    final headerRow = grid.headers.add(1)[0];
    for (int i = 0; i < headers.length; i++) {
      headerRow.cells[i].value = headers[i];
      headerRow.cells[i].style.font = headerFont;
      headerRow.cells[i].style.backgroundBrush =
          PdfSolidBrush(PdfColor(230, 240, 240));
    }

    int pos = 1;
    for (final w in windows) {
      final row = grid.rows.add();
      final errs = w.id != null ? (errorsByWindowId[w.id] ?? []) : [];
      final errSummary = errs
          .map((e) =>
              '${e.errorCode}${e.notes.isNotEmpty ? ': ${e.notes}' : ''}')
          .join('; ');
      final status = (w.id != null ? statuses[w.id] : null) ?? '';

      row.cells[0].value = '$pos';
      row.cells[1].value = w.windowNumber;
      row.cells[2].value = w.windowAlias ?? '';
      row.cells[3].value = w.floor;
      row.cells[4].value = w.roomNumber;
      row.cells[5].value = w.roomDesignation;
      row.cells[6].value = w.windowType;
      row.cells[7].value = w.material;
      row.cells[8].value = w.windowFunctionOK ? 'Ja' : 'Nein';
      row.cells[9].value = errSummary.isNotEmpty
          ? '$status — $errSummary'
          : (status.isNotEmpty
              ? status
              : (w.windowFunctionOK ? 'In Ordnung' : 'Mängel'));
      for (int i = 0; i < row.cells.count; i++) {
        row.cells[i].style.font = bodyFont;
      }
      pos++;
    }

    grid.draw(
      page: page,
      bounds: Rect.fromLTWH(
          0, 44, page.getClientSize().width, page.getClientSize().height - 48),
    );

    final file = File(outputPath);
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    final List<int> bytes = await document.save();
    document.dispose();
    await file.writeAsBytes(bytes);
    return file;
  }

  static Future<File> _exportRwaInspectionPdf({
    required int inspectionId,
    required Map<String, dynamic> insp,
    required String outputPath,
    required bool isManagerMode,
  }) async {
    final systems = isManagerMode
        ? await DatabaseService.getRwaSystemsByInspectionId(inspectionId)
        : await LocalDatabaseService.getRwaSystemsByInspectionId(inspectionId);
    final junctions = isManagerMode
        ? await DatabaseService.getInspectionRwasByInspectionId(inspectionId)
        : await LocalDatabaseService.getInspectionRwasByInspectionId(
            inspectionId);

    final Map<int, List<InspectionRwaError>> errorsByRwaId = {};
    final Map<int, String> statusByRwaId = {};
    for (final j in junctions) {
      final rId = j['rwaSystemId'] as int?;
      final jId = j['id'] as int?;
      if (rId != null) {
        statusByRwaId[rId] = (j['status'] ?? '').toString();
      }
      if (rId != null && jId != null) {
        errorsByRwaId[rId] = isManagerMode
            ? await DatabaseService.getInspectionRwaErrors(jId)
            : await LocalDatabaseService.getInspectionRwaErrors(jId);
      }
    }

    final PdfDocument document = PdfDocument();
    document.pageSettings.size = PdfPageSize.a4;
    document.pageSettings.orientation = PdfPageOrientation.landscape;
    document.pageSettings.margins.all = 24;

    final PdfPage page = document.pages.add();
    final titleFont =
        PdfStandardFont(PdfFontFamily.helvetica, 14, style: PdfFontStyle.bold);
    final subFont = PdfStandardFont(PdfFontFamily.helvetica, 9);
    final headerFont =
        PdfStandardFont(PdfFontFamily.helvetica, 8, style: PdfFontStyle.bold);
    final bodyFont = PdfStandardFont(PdfFontFamily.helvetica, 8);

    final jobNum = (insp['jobNumber'] ?? '').toString();
    final client = (insp['clientName'] ?? '').toString();
    final address = (insp['objectAddress'] ?? '').toString();
    final dateStr = DateFormatHelper.formatDate(insp['date']);

    page.graphics.drawString(
      'Prüfprotokoll RWA-Anlagen — Auftrag $jobNum',
      titleFont,
      bounds: Rect.fromLTWH(0, 0, page.getClientSize().width, 20),
    );
    page.graphics.drawString(
      'Kunde: $client  |  Objekt: $address  |  Datum: $dateStr  |  RWA-Anlagen gesamt: ${systems.length}',
      subFont,
      bounds: Rect.fromLTWH(0, 22, page.getClientSize().width, 16),
    );

    final PdfGrid grid = PdfGrid();
    grid.columns.add(count: 9);
    final headers = [
      'Pos.',
      'Alias',
      'Systemtyp',
      'Zentrale',
      'Gebäude',
      'Etage',
      'Raum',
      'Funktion OK',
      'Status / Mängel',
    ];
    final headerRow = grid.headers.add(1)[0];
    for (int i = 0; i < headers.length; i++) {
      headerRow.cells[i].value = headers[i];
      headerRow.cells[i].style.font = headerFont;
      headerRow.cells[i].style.backgroundBrush =
          PdfSolidBrush(PdfColor(252, 236, 224));
    }

    int pos = 1;
    for (final r in systems) {
      final row = grid.rows.add();
      final errs = r.id != null ? (errorsByRwaId[r.id] ?? []) : [];
      final errSummary = errs
          .map((e) => '${e.errorCode} (${e.settingName}): ${e.notes}')
          .join('; ');
      final status = (r.id != null ? statusByRwaId[r.id] : null) ?? '';

      row.cells[0].value = '$pos';
      row.cells[1].value = r.displayAlias;
      row.cells[2].value = r.systemType;
      row.cells[3].value = r.centralType;
      row.cells[4].value = r.building;
      row.cells[5].value = r.floor;
      row.cells[6].value = r.room;
      row.cells[7].value = r.systemFunctionOK ? 'Ja' : 'Nein';
      row.cells[8].value = errSummary.isNotEmpty
          ? '$status — $errSummary'
          : (status.isNotEmpty
              ? status
              : (r.systemFunctionOK ? 'In Ordnung' : 'Mängel'));
      for (int i = 0; i < row.cells.count; i++) {
        row.cells[i].style.font = bodyFont;
      }
      pos++;
    }

    grid.draw(
      page: page,
      bounds: Rect.fromLTWH(
          0, 44, page.getClientSize().width, page.getClientSize().height - 48),
    );

    final file = File(outputPath);
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    final List<int> bytes = await document.save();
    document.dispose();
    await file.writeAsBytes(bytes);
    return file;
  }
}
