import '../models/door.dart';

class CustomerNormalizer {
  /// Legal entity suffixes and corporate noise words to strip.
  /// Lookahead avoids leaving stray trailing dots behind on abbreviations like `e.V.` or `Ltd.`.
  static final RegExp _legalSuffixesRegExp = RegExp(
    r'(?:^|\b)(?:GmbH\s*&\s*Co\.?\s*KG|GmbH|AG|e\.?V\.?|KG|GbR|OHG|SE|UG|Ltd\.?|Inc\.?|Corp\.?|Holding|Verwaltung|Immobilien|mbH)(?=\s|$|[,\-/;:])',
    caseSensitive: false,
  );

  /// Transliterates German umlauts and accents into standard ASCII.
  static String transliterate(String input) {
    return input
        .replaceAll('ä', 'ae')
        .replaceAll('Ä', 'AE')
        .replaceAll('ö', 'oe')
        .replaceAll('Ö', 'OE')
        .replaceAll('ü', 'ue')
        .replaceAll('Ü', 'UE')
        .replaceAll('ß', 'ss');
  }

  /// Returns a clean canonical display name (e.g. "Sprinkenhof GmbH" -> "Sprinkenhof")
  static String getCanonicalName(String rawName) {
    final trimmed = rawName.trim();
    if (trimmed.isEmpty) return '';

    String cleaned = trimmed.replaceAll(_legalSuffixesRegExp, ' ').trim();
    cleaned = cleaned.replaceAll(RegExp(r'\s+'), ' ');
    cleaned = cleaned.replaceAll(RegExp(r'[\s\-/,.]+$'), '').trim();

    return cleaned.isNotEmpty ? cleaned : trimmed;
  }

  /// Returns a strict uppercase comparison key (e.g. "Sprinkenhof GmbH" -> "SPRINKENHOF")
  static String getCanonicalKey(String rawName) {
    final cleanDisplay = getCanonicalName(rawName);
    final transliterated = transliterate(cleanDisplay);
    return transliterated
        .replaceAll(RegExp(r'[^a-zA-Z0-9]'), '')
        .toUpperCase();
  }

  /// Compares two doors hierarchically by Floor -> Room -> Door Number
  static int compareDoors(Door a, Door b) {
    // 1. Floor ordering
    final floorRankA = _getFloorRank(a.floor);
    final floorRankB = _getFloorRank(b.floor);
    if (floorRankA != floorRankB) {
      return floorRankA.compareTo(floorRankB);
    }

    // 2. Room designation
    final roomComp = a.roomDesignation.toLowerCase().compareTo(b.roomDesignation.toLowerCase());
    if (roomComp != 0) return roomComp;

    // 3. Room number
    final roomNumComp = a.roomNumber.toLowerCase().compareTo(b.roomNumber.toLowerCase());
    if (roomNumComp != 0) return roomNumComp;

    // 4. Door number (natural numeric token comparison, e.g. "1.2" < "10", "2.10" != "21.0")
    final doorNumComp = _compareNatural(a.doorNumber, b.doorNumber);
    if (doorNumComp != 0) {
      return doorNumComp;
    }

    // Fallback doorAlias
    return (a.doorAlias ?? '').compareTo(b.doorAlias ?? '');
  }

  static int _compareNatural(String a, String b) {
    final regex = RegExp(r'(\d+|\D+)');
    final tokensA = regex.allMatches(a.trim()).map((m) => m.group(0)!).toList();
    final tokensB = regex.allMatches(b.trim()).map((m) => m.group(0)!).toList();
    final minLen = tokensA.length < tokensB.length ? tokensA.length : tokensB.length;
    for (int i = 0; i < minLen; i++) {
      final numA = int.tryParse(tokensA[i]);
      final numB = int.tryParse(tokensB[i]);
      if (numA != null && numB != null) {
        final c = numA.compareTo(numB);
        if (c != 0) return c;
      } else {
        final c = tokensA[i].toLowerCase().compareTo(tokensB[i].toLowerCase());
        if (c != 0) return c;
      }
    }
    return tokensA.length.compareTo(tokensB.length);
  }

  static int _getFloorRank(String floorStr) {
    final clean = floorStr.trim().toUpperCase();
    if (clean.isEmpty) return 2000;

    // Underground levels: 3.UG (-3) < 2.UG (-2) < 1.UG (-1) < UG/KG/Keller (-1)
    final ugBefore = RegExp(r'(?:^|\b)(\d+)\.?\s*UG\b').firstMatch(clean);
    if (ugBefore != null) {
      final level = int.tryParse(ugBefore.group(1)!) ?? 1;
      return -10 - level;
    }
    final ugAfter = RegExp(r'\bUG\s*(\d+)\b').firstMatch(clean);
    if (ugAfter != null) {
      final level = int.tryParse(ugAfter.group(1)!) ?? 1;
      return -10 - level;
    }
    if (RegExp(r'\b(UG|KG|KELLER)\b').hasMatch(clean) ||
        clean.contains('UNTERGESCHOSS')) {
      return -10;
    }

    // Ground floor: EG / Erdgeschoss
    if (RegExp(r'\b(EG|ERDGESCHOSS)\b').hasMatch(clean)) {
      return 0;
    }

    // Upper floors: 1.OG (1) < 2.OG (2) < ... < 11.OG (11) < 12.OG (12)
    final ogBefore = RegExp(r'(?:^|\b)(\d+)\.?\s*OG\b').firstMatch(clean);
    if (ogBefore != null) {
      final level = int.tryParse(ogBefore.group(1)!) ?? 1;
      return level;
    }
    final ogAfter = RegExp(r'\bOG\s*(\d+)\b').firstMatch(clean);
    if (ogAfter != null) {
      final level = int.tryParse(ogAfter.group(1)!) ?? 1;
      return level;
    }
    if (RegExp(r'\bOG\b').hasMatch(clean)) {
      return 500;
    }

    // Attic / Roof: DG / Dachgeschoss
    if (RegExp(r'\b(DG|DACHGESCHOSS)\b').hasMatch(clean)) {
      return 1000;
    }

    return 2000;
  }
}
