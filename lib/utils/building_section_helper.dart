import 'package:path/path.dart' as p;

/// Utility for extracting, normalizing, and formatting optional building/section
/// identifiers (e.g. "Block 2", "Halle B-E", "Gebäude F") from filenames,
/// object addresses, or user input.
///
/// Designed so that neither `jobNumber` (Auftragsnummer) nor `projectNumber`
/// (Projektnummer) ever need to be modified for ERP (Qomet) / Craftnote safety.
class BuildingSectionHelper {
  /// Ordered patterns for structured German building/section labels.
  /// Word boundaries prevent false matches inside street names (e.g. Rathausmarkt).
  static final List<RegExp> _sectionPatterns = [
    // "Halle B-E", "Halle 1", "Halle A1", "Halle Nord", "Halle Süd"
    RegExp(
      r'(?:^|[^A-Za-zÄÖÜäöüß0-9])(Halle\s+[A-Za-zÄÖÜäöüß0-9]+(?:-[A-Za-zÄÖÜäöüß0-9]+)?)(?=$|[^A-Za-zÄÖÜäöüß0-9])',
      caseSensitive: false,
    ),
    // "Block 2", "Block A", "Block 2-3", "Block B1"
    RegExp(
      r'(?:^|[^A-Za-zÄÖÜäöüß0-9])(Block\s+[A-Za-zÄÖÜäöüß0-9]+(?:-[A-Za-zÄÖÜäöüß0-9]+)?)(?=$|[^A-Za-zÄÖÜäöüß0-9])',
      caseSensitive: false,
    ),
    // "Gebäude F", "Gebäude A-C", "Geb. 3", "Geb. B"
    RegExp(
      r'(?:^|[^A-Za-zÄÖÜäöüß0-9])(Geb(?:äude|\.)\s*[A-Za-zÄÖÜäöüß0-9]+(?:-[A-Za-zÄÖÜäöüß0-9]+)?)(?=$|[^A-Za-zÄÖÜäöüß0-9])',
      caseSensitive: false,
    ),
    // "Bauteil A", "Bauteil 2", "BT 2"
    RegExp(
      r'(?:^|[^A-Za-zÄÖÜäöüß0-9])((?:Bauteil|BT)\s+[A-Za-zÄÖÜäöüß0-9]+(?:-[A-Za-zÄÖÜäöüß0-9]+)?)(?=$|[^A-Za-zÄÖÜäöüß0-9])',
      caseSensitive: false,
    ),
    // "Bauabschnitt 2", "Bauabschnitt A"
    RegExp(
      r'(?:^|[^A-Za-zÄÖÜäöüß0-9])(Bauabschnitt\s+[A-Za-zÄÖÜäöüß0-9]+(?:-[A-Za-zÄÖÜäöüß0-9]+)?)(?=$|[^A-Za-zÄÖÜäöüß0-9])',
      caseSensitive: false,
    ),
    // "Haus 1", "Haus A", "Haus B-C" (standalone word "Haus" followed by id)
    RegExp(
      r'(?:^|[^A-Za-zÄÖÜäöüß0-9])(Haus\s+[A-Za-zÄÖÜäöüß0-9]+(?:-[A-Za-zÄÖÜäöüß0-9]+)?)(?=$|[^A-Za-zÄÖÜäöüß0-9])',
      caseSensitive: false,
    ),
    // "Trakt Nord", "Trakt Süd", "Trakt A", "Trakt 2"
    RegExp(
      r'(?:^|[^A-Za-zÄÖÜäöüß0-9])(Trakt\s+[A-Za-zÄÖÜäöüß0-9]+(?:-[A-Za-zÄÖÜäöüß0-9]+)?)(?=$|[^A-Za-zÄÖÜäöüß0-9])',
      caseSensitive: false,
    ),
    // "Parkhaus 1", "Parkhaus Nord" (only when followed by an explicit qualifier)
    RegExp(
      r'(?:^|[^A-Za-zÄÖÜäöüß0-9])(Parkhaus\s+[A-Za-zÄÖÜäöüß0-9]+(?:-[A-Za-zÄÖÜäöüß0-9]+)?)(?=$|[^A-Za-zÄÖÜäöüß0-9])',
      caseSensitive: false,
    ),
    // Standalone "Nebengebäude" or "Anbau" with optional identifier
    RegExp(
      r'(?:^|[^A-Za-zÄÖÜäöüß0-9])((?:Nebengebäude|Anbau)(?:\s+[A-Za-zÄÖÜäöüß0-9]+)?)(?=$|[^A-Za-zÄÖÜäöüß0-9])',
      caseSensitive: false,
    ),
  ];

  /// Trailing words that belong to the Excel list type rather than the section ID.
  static final Set<String> _trailingStopWords = {
    'türliste',
    'tuerliste',
    'türenliste',
    'tuerenliste',
    'türen',
    'tueren',
    'fensterliste',
    'fenster',
    'rwa',
    'torliste',
    'tore',
    'checkliste',
    'wartung',
    'wartungsliste',
    'mängelbeseitigung',
    'maengelbeseitigung',
    'reparatur',
    'final',
    'kunde',
    'neu',
    'alt',
    'neubau',
  };

  /// Cleans and normalizes user-entered or extracted building section text.
  static String normalize(String? raw) {
    if (raw == null) return '';
    var s = raw
        .replaceAll('_', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (s.isEmpty) return '';

    // Normalize "Geb." -> "Gebäude"
    s = s.replaceFirst(
      RegExp(r'^Geb\.\s*', caseSensitive: false),
      'Gebäude ',
    );

    // Strip any accidental trailing list-type stopwords
    final tokens = s.split(' ');
    while (tokens.length > 1 &&
        _trailingStopWords.contains(tokens.last.toLowerCase())) {
      tokens.removeLast();
    }
    s = tokens.join(' ').trim();

    // Trim stray trailing punctuation
    s = s.replaceAll(RegExp(r'[\s,\-;:/]+$'), '').trim();
    return s;
  }

  /// Extracts a building/section label (e.g., "Halle B-E", "Block 2", "Gebäude F")
  /// from an Excel filename. Returns `''` when no explicit building section is present.
  static String extractFromFileName(String fileName) {
    var base = p.basenameWithoutExtension(fileName);
    if (base.trim().isEmpty) return '';

    // Remove standard job numbers (e.g. 26-15686-AB) and project numbers (P-000604)
    base = base.replaceAll(
      RegExp(
        r'(?:^|[^0-9A-Za-z])\d{2}-\d{4,5}(?:-[A-Za-z0-9]+)?(?=[^0-9A-Za-z-]|$)',
      ),
      ' ',
    );
    base = base.replaceAll(RegExp(r'\bP-\d+\b', caseSensitive: false), ' ');
    base = base.replaceAll('_', ' ');

    return _extractFromText(base);
  }

  /// Fallback extraction from a sheet's Objekt / Objektadresse text.
  static String extractFromAddress(String? objectAddress) {
    if (objectAddress == null || objectAddress.trim().isEmpty) return '';
    return _extractFromText(objectAddress.replaceAll('_', ' '));
  }

  /// Extracts buildingSection with Priority 1 = filename, Priority 2 = objectAddress.
  static String resolve({
    String? explicitSection,
    String? fileName,
    String? objectAddress,
  }) {
    final explicit = normalize(explicitSection);
    if (explicit.isNotEmpty) return explicit;

    if (fileName != null && fileName.trim().isNotEmpty) {
      final fromFile = extractFromFileName(fileName);
      if (fromFile.isNotEmpty) return fromFile;
    }

    if (objectAddress != null && objectAddress.trim().isNotEmpty) {
      final fromAddr = extractFromAddress(objectAddress);
      if (fromAddr.isNotEmpty) return fromAddr;
    }

    return '';
  }

  /// German prepositions/articles that follow "Haus" in object/building names
  /// (e.g. "Haus am Park", "Haus der Wirtschaft") and must NOT be parsed as sections.
  static final Set<String> _hausPrepositionStopWords = {
    'am',
    'an',
    'auf',
    'bei',
    'der',
    'die',
    'das',
    'des',
    'den',
    'dem',
    'im',
    'in',
    'vom',
    'von',
    'zum',
    'zur',
  };

  static String _extractFromText(String text) {
    for (final regex in _sectionPatterns) {
      for (final match in regex.allMatches(text)) {
        final rawMatch = match.group(1) ?? '';
        final cleaned = normalize(rawMatch);
        // Reject false positives like "Haus am Park" -> "Haus am"
        final parts = cleaned.split(' ');
        if (parts.length == 2 &&
            parts[0].toLowerCase() == 'haus' &&
            _hausPrepositionStopWords.contains(parts[1].toLowerCase())) {
          continue;
        }
        // Reject if only a bare keyword remained after stopword removal
        if (cleaned.isNotEmpty && !_isBareKeyword(cleaned)) {
          return cleaned;
        }
      }
    }
    return '';
  }

  static bool _isBareKeyword(String value) {
    const bare = {
      'halle',
      'block',
      'gebäude',
      'geb.',
      'bauteil',
      'bauabschnitt',
      'haus',
      'trakt',
      'parkhaus',
    };
    return bare.contains(value.trim().toLowerCase());
  }

  /// Converts a buildingSection into a compact, deterministic, uppercase
  /// alphanumeric alias token:
  /// - "Block 2" -> "BLOCK2"
  /// - "Halle B-E" -> "HALLEBE"
  /// - "Gebäude F" -> "GEBF"
  /// - "" -> ""
  static String toAliasToken(String? buildingSection) {
    final clean = normalize(buildingSection);
    if (clean.isEmpty) return '';

    var token = clean
        .replaceFirst(RegExp(r'^Gebäude\s*', caseSensitive: false), 'GEB')
        .replaceFirst(RegExp(r'^Bauabschnitt\s*', caseSensitive: false), 'BA')
        .replaceFirst(RegExp(r'^Bauteil\s*', caseSensitive: false), 'BT')
        .replaceFirst(RegExp(r'^Nebengebäude\s*', caseSensitive: false), 'NEB')
        .toUpperCase()
        .replaceAll('Ä', 'AE')
        .replaceAll('Ö', 'OE')
        .replaceAll('Ü', 'UE')
        .replaceAll('ß', 'SS')
        .replaceAll(RegExp(r'[^A-Z0-9]'), '');

    if (token.length > 12) {
      token = token.substring(0, 12);
    }
    return token;
  }

  /// Formats a user-facing job display label without modifying the underlying jobNumber.
  static String formatJobDisplay(String jobNumber, String? buildingSection) {
    final j = jobNumber.trim();
    final s = normalize(buildingSection);
    if (s.isEmpty) return j;
    if (j.isEmpty) return s;
    return '$j • $s';
  }

  /// Appends buildingSection to an address string for display/export headers
  /// only if not already contained in the address.
  static String appendSectionToAddress(
      String objectAddress, String? buildingSection) {
    final addr = objectAddress.trim();
    final sec = normalize(buildingSection);
    if (sec.isEmpty) return addr;
    if (addr.isEmpty) return sec;
    if (addr.toLowerCase().contains(sec.toLowerCase())) {
      return addr;
    }
    return '$addr – $sec';
  }
}
