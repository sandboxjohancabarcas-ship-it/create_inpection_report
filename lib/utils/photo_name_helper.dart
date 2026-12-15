import 'package:intl/intl.dart';

/// Helper utility for generating standardized inspection photo filenames.
/// 
/// Format: [door alias]_Fehler_[error code]_[number of picture].jpg
/// Examples:
/// - 000100-1-EG-21.2_Fehler_1.1.1_1.jpg
/// - 000331-2-2.UG-Geb.63-2_Fehler_3.2.1_2.jpg
/// - 000250-4-1.OG-Tuer12_Fehler_Hinweis-02_3.jpg
class PhotoNameHelper {
  /// Generates the standardized photo filename.
  /// [photoIndex] is 1-based (1, 2, 3...).
  static String formatPhotoName({
    required String doorAlias,
    required String errorCode,
    required int photoIndex,
    String extension = 'jpg',
  }) {
    final cleanAlias = sanitizeForFilename(doorAlias.trim().isNotEmpty ? doorAlias.trim() : 'Door');
    final cleanCode = sanitizeForFilename(errorCode.trim().isNotEmpty ? errorCode.trim() : 'Fehler');
    final cleanExt = extension.trim().startsWith('.')
        ? extension.trim().substring(1)
        : extension.trim();
    final indexNum = photoIndex > 0 ? photoIndex : 1;
    return cleanExt.isNotEmpty
        ? '${cleanAlias}_Fehler_${cleanCode}_$indexNum.$cleanExt'
        : '${cleanAlias}_Fehler_${cleanCode}_$indexNum';
  }

  /// Generates a list of standardized photo names for multiple photos attached to an error.
  static List<String> formatPhotoNames({
    required String doorAlias,
    required String errorCode,
    required int photoCount,
    String extension = 'jpg',
  }) {
    return List.generate(
      photoCount,
      (index) => formatPhotoName(
        doorAlias: doorAlias,
        errorCode: errorCode,
        photoIndex: index + 1,
        extension: extension,
      ),
    );
  }

  /// Generates the standardized photo filename for door properties (Zulassungsnummer, Hersteller, Herstellernummer).
  /// Format: [alias]_[propertyname]_[indexNumber].jpg
  /// Examples:
  /// - 000100-1-EG-21.2_Zulassungsnummer_1.jpg
  /// - 000100-1-EG-21.2_Hersteller_1.jpg
  /// - 000100-1-EG-21.2_Herstellernummer_1.jpg
  static String formatPropertyPhotoName({
    required String doorAlias,
    required String propertyName,
    required int indexNumber,
    String extension = 'jpg',
  }) {
    final cleanAlias = sanitizeForFilename(doorAlias.trim().isNotEmpty ? doorAlias.trim() : 'Door');
    String prop = propertyName.trim();
    if (prop.toLowerCase() == 'hersteller nummer') {
      prop = 'Herstellernummer';
    } else if (prop.toLowerCase() == 'zulangsnummer') {
      prop = 'Zulassungsnummer';
    } else if (prop.toLowerCase() == 'tür' || prop.toLowerCase() == 'tuer') {
      prop = 'Tuer';
    }
    final cleanProp = sanitizeForFilename(prop.isNotEmpty ? prop : 'Eigenschaft');
    final cleanExt = extension.trim();
    final indexNum = indexNumber > 0 ? indexNumber : 1;
    if (cleanExt.isEmpty) {
      return '${cleanAlias}_${cleanProp}_$indexNum';
    }
    final ext = cleanExt.startsWith('.') ? cleanExt.substring(1) : cleanExt;
    return '${cleanAlias}_${cleanProp}_$indexNum.$ext';
  }

  /// Generates the standardized photo filename for a general door photo ("allgemein").
  /// Format: [door alias]_[Auftragsnummer]_allgemein_[timeStamp].jpg
  /// Example: 000100-1-EG-21.2_26-14078-AB_allgemein_20261112_083526.jpg
  static String formatGeneralDoorPhotoName({
    required String doorAlias,
    required String jobNumber,
    DateTime? timestamp,
    String? timestampStr,
    int? photoIndex,
    String extension = 'jpg',
  }) {
    final cleanAlias = sanitizeForFilename(doorAlias.trim().isNotEmpty ? doorAlias.trim() : 'Door');
    final cleanJob = sanitizeForFilename(jobNumber.trim().isNotEmpty ? jobNumber.trim() : 'Auftrag');
    final cleanExt = extension.startsWith('.') ? extension.substring(1) : extension;

    final rawTime = (timestampStr != null && timestampStr.trim().isNotEmpty)
        ? timestampStr.trim()
        : (timestamp != null
            ? DateFormat('yyyyMMdd_HHmmss').format(timestamp)
            : DateFormat('yyyyMMdd_HHmmss').format(DateTime.now()));
    final timeFormatted = sanitizeForFilename(rawTime);

    final baseName = '${cleanAlias}_${cleanJob}_allgemein_$timeFormatted';
    final suffix = (photoIndex != null && photoIndex > 1) ? '_$photoIndex' : '';
    return cleanExt.isNotEmpty ? '$baseName$suffix.$cleanExt' : '$baseName$suffix';
  }

  /// Generates the standardized photo filename for a door photo in "Grundinformationen".
  /// If [jobNumber] is provided, uses the general door photo format:
  /// [door alias]_[Auftragsnummer]_allgemein_[timeStamp].jpg
  /// Otherwise falls back to [alias]_Tuer_[indexNumber].jpg for backward compatibility.
  static String formatDoorPhotoName({
    required String doorAlias,
    required int indexNumber,
    String? jobNumber,
    DateTime? timestamp,
    String extension = 'jpg',
  }) {
    if (jobNumber != null && jobNumber.isNotEmpty) {
      return formatGeneralDoorPhotoName(
        doorAlias: doorAlias,
        jobNumber: jobNumber,
        timestamp: timestamp,
        photoIndex: indexNumber > 1 ? indexNumber : null,
        extension: extension,
      );
    }
    return formatPropertyPhotoName(
      doorAlias: doorAlias,
      propertyName: 'Tuer',
      indexNumber: indexNumber,
      extension: extension,
    );
  }

  /// Sanitizes invalid filesystem characters (: * ? " < > | \ / and control chars)
  /// and strips trailing dots/spaces (illegal on Windows filenames).
  static String sanitizeForFilename(String input) {
    return input
        .replaceAll(RegExp(r'[\x00-\x1F\\/:*?"<>|]'), '-')
        .trim()
        .replaceAll(RegExp(r'[\s.]+$'), '');
  }

  /// Splits a comma-separated attachment string into individual entries
  /// WITHOUT splitting `data:image/...;base64,<payload>` at its internal comma
  /// or splitting local file paths containing commas (e.g. `Muster, GmbH\img.jpg`).
  /// Also handles optional `timestamp#data:image/...;base64,<payload>` prefixes.
  static List<String> splitAttachmentEntries(String rawAttachments) {
    if (rawAttachments.trim().isEmpty) return const [];
    final rawParts = rawAttachments.split(',');
    final List<String> entries = [];
    final pathStartRegex = RegExp(r'^(?:[A-Za-z]:[\\/]|\\\\|/)');
    final imgExtEndRegex = RegExp(r'\.(?:jpe?g|png|webp|gif|bmp)$', caseSensitive: false);

    for (int i = 0; i < rawParts.length; i++) {
      final token = rawParts[i].trim();
      if (token.isEmpty) continue;
      final lower = token.toLowerCase();
      final isDataUriHeader =
          (lower.startsWith('data:') || lower.contains('#data:')) &&
              lower.endsWith(';base64');
      if (isDataUriHeader && i + 1 < rawParts.length) {
        final payload = rawParts[++i].trim();
        if (payload.isNotEmpty) {
          entries.add('$token,$payload');
        }
      } else if (entries.isNotEmpty) {
        // Rejoin file paths split on a comma inside a directory/file name
        final prev = entries.last;
        final prevBody = prev.contains('#') && prev.indexOf('#') < 32
            ? prev.substring(prev.indexOf('#') + 1)
            : prev;
        if (pathStartRegex.hasMatch(prevBody) && !imgExtEndRegex.hasMatch(prevBody)) {
          entries[entries.length - 1] = '$prev,${rawParts[i]}';
        } else {
          entries.add(token);
        }
      } else {
        entries.add(token);
      }
    }
    return entries;
  }
}
