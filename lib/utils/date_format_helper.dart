import 'package:intl/intl.dart';

class DateFormatHelper {
  /// Formats any date value (DateTime or String in ISO / other formats)
  /// to the standard German Day.Month.Year format (dd.MM.yyyy).
  static String formatDate(dynamic val) {
    if (val == null) return '';
    if (val is DateTime) {
      return DateFormat('dd.MM.yyyy').format(val);
    }
    final s = val.toString().trim();
    if (s.isEmpty || s == '?' || s == '-') return '';

    // If already in dd.MM.yyyy (or d.M.yyyy, with optional trailing time) format
    final deMatch =
        RegExp(r'^(\d{1,2})\.(\d{1,2})\.(\d{4})(?:\b|$)').firstMatch(s);
    if (deMatch != null) {
      final day = deMatch.group(1)!.padLeft(2, '0');
      final month = deMatch.group(2)!.padLeft(2, '0');
      final year = deMatch.group(3)!;
      return '$day.$month.$year';
    }

    // Handle YYYY-MM-DD or YYYY.MM.DD or YYYY/MM/DD
    final isoMatch = RegExp(r'^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})').firstMatch(s);
    if (isoMatch != null) {
      final year = isoMatch.group(1)!;
      final month = isoMatch.group(2)!.padLeft(2, '0');
      final day = isoMatch.group(3)!.padLeft(2, '0');
      return '$day.$month.$year';
    }

    final parsed = DateTime.tryParse(s);
    if (parsed != null) {
      return DateFormat('dd.MM.yyyy').format(parsed);
    }

    return s;
  }

  /// Parses ISO-8601, German `dd.MM.yyyy` / `d.M.yyyy` (with optional time),
  /// or `dd.MM.yy` date values into a [DateTime], returning `null` if invalid.
  static DateTime? tryParseFlexible(dynamic val) {
    if (val == null) return null;
    if (val is DateTime) return val;
    final s = val.toString().trim();
    if (s.isEmpty || s == '?' || s == '-') return null;

    final iso = DateTime.tryParse(s);
    if (iso != null) return iso;

    final de4 = RegExp(r'^(\d{1,2})\.(\d{1,2})\.(\d{4})').firstMatch(s);
    if (de4 != null) {
      final d = int.tryParse(de4.group(1)!);
      final m = int.tryParse(de4.group(2)!);
      final y = int.tryParse(de4.group(3)!);
      if (d != null && m != null && y != null && m >= 1 && m <= 12 && d >= 1 && d <= 31) {
        return DateTime(y, m, d);
      }
    }

    final de2 = RegExp(r'^(\d{1,2})\.(\d{1,2})\.(\d{2})(?:\b|$)').firstMatch(s);
    if (de2 != null) {
      final d = int.tryParse(de2.group(1)!);
      final m = int.tryParse(de2.group(2)!);
      final yy = int.tryParse(de2.group(3)!);
      if (d != null && m != null && yy != null && m >= 1 && m <= 12 && d >= 1 && d <= 31) {
        final y = yy >= 70 ? 1900 + yy : 2000 + yy;
        return DateTime(y, m, d);
      }
    }

    final slashIso = RegExp(r'^(\d{4})[/.](\d{1,2})[/.](\d{1,2})').firstMatch(s);
    if (slashIso != null) {
      final y = int.tryParse(slashIso.group(1)!);
      final m = int.tryParse(slashIso.group(2)!);
      final d = int.tryParse(slashIso.group(3)!);
      if (d != null && m != null && y != null && m >= 1 && m <= 12 && d >= 1 && d <= 31) {
        return DateTime(y, m, d);
      }
    }

    return null;
  }

  /// Formats a DateTime for package filenames in standard DDMMYYYY_HHmmss format.
  static String formatDateForFileName(DateTime dt) {
    return DateFormat('ddMMyyyy_HHmmss').format(dt);
  }
}
