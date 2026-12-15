import '../utils/building_section_helper.dart';

class Door {
  // Door Technical Specifications (Physical data only)
  final int? id;
  final int pos;
  final String? doorAlias; // Business ID: Customer-Address-Building
  final String? provisionalAlias; // Auto-generated provisional business alias
  final String doorNumber;
  final String floor;
  final String roomNumber;
  final String roomDesignation;
  final String doorType;
  final int wingCount;
  final String material;
  final String manufacturer;
  final String dinConfiguration;
  final String closerType;
  final String closingSequenceSystem;
  final String lockDimensions;
  final bool closerOnHingeSide;
  final bool closerOnOppositeSide;
  final bool lintelHeightInsideOver1m;
  final bool lintelHeightOutsideOver1m;
  final String escapeDoorControl;
  final String accessControl;
  final bool escapeRouteSituation;
  final bool escapeRouteSignage;
  final bool blindCylinder;
  final bool pzCylinder;
  final String fittingType;
  final String panicFunction;
  final bool escapeDirectionRespected;
  final bool fullPanicStandWing;
  final bool doorFunctionOK;
  final String approvalNumber;
  final String manufacturerNumber;
  final String dopNumber;
  final String? lintelHeightInsideValue;
  final String? lintelHeightOutsideValue;
  final String manufactureYear;
  final String? fsaDriveAcceptanceDate;
  final String notes;

  Door({
    required this.id,
    required this.pos,
    this.doorAlias,
    this.provisionalAlias,
    required this.doorNumber,
    required this.floor,
    required this.roomNumber,
    required this.roomDesignation,
    required this.doorType,
    required this.wingCount,
    required this.material,
    required this.manufacturer,
    required this.dinConfiguration,
    required this.closerType,
    required this.closingSequenceSystem,
    required this.lockDimensions,
    required this.closerOnHingeSide,
    required this.closerOnOppositeSide,
    this.lintelHeightInsideOver1m = false,
    this.lintelHeightOutsideOver1m = false,
    this.escapeDoorControl = 'Nein',
    required this.accessControl,
    required this.escapeRouteSituation,
    required this.escapeRouteSignage,
    required this.blindCylinder,
    required this.pzCylinder,
    required this.fittingType,
    required this.panicFunction,
    required this.escapeDirectionRespected,
    required this.fullPanicStandWing,
    required this.doorFunctionOK,
    this.approvalNumber = '?',
    this.manufacturerNumber = '?',
    this.dopNumber = '?',
    this.lintelHeightInsideValue,
    this.lintelHeightOutsideValue,
    this.manufactureYear = '?',
    this.fsaDriveAcceptanceDate,
    this.notes = '',
  });

  // ---------------------------------------------------------
  // COPYWITH METHOD (added)
  // ---------------------------------------------------------
  Door copyWith({
    // Door specifications
    int? id,
    int? pos,
    String? doorAlias,
    String? provisionalAlias,
    String? doorNumber,
    String? floor,
    String? roomNumber,
    String? roomDesignation,
    String? doorType,
    int? wingCount,
    String? material,
    String? manufacturer,
    String? dinConfiguration,
    String? closerType,
    String? closingSequenceSystem,
    String? lockDimensions,
    bool? closerOnHingeSide,
    bool? closerOnOppositeSide,
    bool? lintelHeightInsideOver1m,
    bool? lintelHeightOutsideOver1m,
    String? escapeDoorControl,
    String? accessControl,
    bool? escapeRouteSituation,
    bool? escapeRouteSignage,
    bool? blindCylinder,
    bool? pzCylinder,
    String? fittingType,
    String? panicFunction,
    bool? escapeDirectionRespected,
    bool? fullPanicStandWing,
    bool? doorFunctionOK,
    String? approvalNumber,
    String? manufacturerNumber,
    String? dopNumber,
    String? lintelHeightInsideValue,
    String? lintelHeightOutsideValue,
    String? manufactureYear,
    String? fsaDriveAcceptanceDate,
    String? notes,
  }) {
    return Door(
      id: id ?? this.id,
      pos: pos ?? this.pos,
      doorAlias: doorAlias ?? this.doorAlias,
      provisionalAlias: provisionalAlias ?? this.provisionalAlias,
      doorNumber: doorNumber ?? this.doorNumber,
      floor: floor ?? this.floor,
      roomNumber: roomNumber ?? this.roomNumber,
      roomDesignation: roomDesignation ?? this.roomDesignation,
      doorType: doorType ?? this.doorType,
      wingCount: wingCount ?? this.wingCount,
      material: material ?? this.material,
      manufacturer: manufacturer ?? this.manufacturer,
      dinConfiguration: dinConfiguration ?? this.dinConfiguration,
      closerType: closerType ?? this.closerType,
      closingSequenceSystem:
          closingSequenceSystem ?? this.closingSequenceSystem,
      lockDimensions: lockDimensions ?? this.lockDimensions,
      closerOnHingeSide: closerOnHingeSide ?? this.closerOnHingeSide,
      closerOnOppositeSide: closerOnOppositeSide ?? this.closerOnOppositeSide,
      lintelHeightInsideOver1m:
          lintelHeightInsideOver1m ?? this.lintelHeightInsideOver1m,
      lintelHeightOutsideOver1m:
          lintelHeightOutsideOver1m ?? this.lintelHeightOutsideOver1m,
      escapeDoorControl: escapeDoorControl ?? this.escapeDoorControl,
      accessControl: accessControl ?? this.accessControl,
      escapeRouteSituation: escapeRouteSituation ?? this.escapeRouteSituation,
      escapeRouteSignage: escapeRouteSignage ?? this.escapeRouteSignage,
      blindCylinder: blindCylinder ?? this.blindCylinder,
      pzCylinder: pzCylinder ?? this.pzCylinder,
      fittingType: fittingType ?? this.fittingType,
      panicFunction: panicFunction ?? this.panicFunction,
      escapeDirectionRespected:
          escapeDirectionRespected ?? this.escapeDirectionRespected,
      fullPanicStandWing: fullPanicStandWing ?? this.fullPanicStandWing,
      doorFunctionOK: doorFunctionOK ?? this.doorFunctionOK,
      approvalNumber: approvalNumber ?? this.approvalNumber,
      manufacturerNumber: manufacturerNumber ?? this.manufacturerNumber,
      dopNumber: dopNumber ?? this.dopNumber,
      lintelHeightInsideValue:
          lintelHeightInsideValue ?? this.lintelHeightInsideValue,
      lintelHeightOutsideValue:
          lintelHeightOutsideValue ?? this.lintelHeightOutsideValue,
      manufactureYear: manufactureYear ?? this.manufactureYear,
      fsaDriveAcceptanceDate:
          fsaDriveAcceptanceDate ?? this.fsaDriveAcceptanceDate,
      notes: notes ?? this.notes,
    );
  }

  Map<String, dynamic> toMap() => {
        // Door specifications
        if (id != null) 'id': id,
        'pos': pos,
        'doorAlias': doorAlias,
        'provisionalAlias': provisionalAlias,
        'doorNumber': doorNumber,
        'floor': floor,
        'roomNumber': roomNumber,
        'roomDesignation': roomDesignation,
        'doorType': doorType,
        'wingCount': wingCount,
        'material': material,
        'manufacturer': manufacturer,
        'dinConfiguration': dinConfiguration,
        'closerType': closerType,
        'closingSequenceSystem': closingSequenceSystem,
        'lockDimensions': lockDimensions,
        'closerOnHingeSide': closerOnHingeSide ? 1 : 0,
        'closerOnOppositeSide': closerOnOppositeSide ? 1 : 0,
        'lintelHeightInsideOver1m': lintelHeightInsideOver1m ? 1 : 0,
        'lintelHeightOutsideOver1m': lintelHeightOutsideOver1m ? 1 : 0,
        'escapeDoorControl': escapeDoorControl,
        'accessControl': accessControl,
        'escapeRouteSituation': escapeRouteSituation ? 1 : 0,
        'escapeRouteSignage': escapeRouteSignage ? 1 : 0,
        'blindCylinder': blindCylinder ? 1 : 0,
        'pzCylinder': pzCylinder ? 1 : 0,
        'fittingType': fittingType,
        'panicFunction': panicFunction,
        'escapeDirectionRespected': escapeDirectionRespected ? 1 : 0,
        'fullPanicStandWing': fullPanicStandWing ? 1 : 0,
        'doorFunctionOK': doorFunctionOK ? 1 : 0,
        'approvalNumber': approvalNumber,
        'manufacturerNumber': manufacturerNumber,
        'dopNumber': dopNumber,
        'lintelHeightInsideValue': lintelHeightInsideValue,
        'lintelHeightOutsideValue': lintelHeightOutsideValue,
        'manufactureYear': manufactureYear,
        'fsaDriveAcceptanceDate': fsaDriveAcceptanceDate,
        'notes': notes,
      };

  static bool _parseBool(dynamic val) {
    if (val == null) return false;
    if (val is bool) return val;
    if (val is int) return val == 1;
    final str = val.toString().trim().toLowerCase();
    return str == '1' ||
        str == 'true' ||
        str == 'ja' ||
        str == 'x' ||
        str == 'j';
  }

  static String _parseEscapeDoorControl(dynamic val) {
    if (val == null) return 'Nein';
    if (val is bool) return val ? 'Ja ?' : 'Nein';
    if (val is int) return val == 1 ? 'Ja ?' : 'Nein';
    final str = val.toString().trim();
    if (str.isEmpty ||
        str == '0' ||
        str.toLowerCase() == 'false' ||
        str.toLowerCase() == 'nein') {
      return 'Nein';
    }
    if (str == '1' ||
        str.toLowerCase() == 'true' ||
        str.toLowerCase() == 'ja') {
      return 'Ja ?';
    }
    return str;
  }

  static int _parseInt(dynamic val, [int fallback = 0]) {
    if (val == null) return fallback;
    if (val is int) return val;
    if (val is num) return val.toInt();
    return int.tryParse(val.toString().trim()) ?? fallback;
  }

  static int? _parseNullableInt(dynamic val) {
    if (val == null) return null;
    if (val is int) return val;
    if (val is num) return val.toInt();
    return int.tryParse(val.toString().trim());
  }

  static String? _parseNullableString(dynamic val) {
    if (val == null) return null;
    return val.toString();
  }

  factory Door.fromMap(Map<String, dynamic> map) => Door(
        // Door specifications
        id: _parseNullableInt(map['id']),
        pos: _parseInt(map['pos'], 0),
        doorAlias: _parseNullableString(map['doorAlias']),
        provisionalAlias: _parseNullableString(map['provisionalAlias']),
        doorNumber: map['doorNumber']?.toString() ?? '',
        floor: map['floor']?.toString() ?? '',
        roomNumber: map['roomNumber']?.toString() ?? '',
        roomDesignation: map['roomDesignation']?.toString() ?? '',
        doorType: map['doorType']?.toString() ?? '',
        wingCount: _parseInt(map['wingCount'], 1),
        material: map['material']?.toString() ?? '',
        manufacturer: map['manufacturer']?.toString() ?? '',
        dinConfiguration: map['dinConfiguration']?.toString() ?? '',
        closerType: map['closerType']?.toString() ?? '',
        closingSequenceSystem: map['closingSequenceSystem']?.toString() ?? '',
        lockDimensions: map['lockDimensions']?.toString() ?? '',
        closerOnHingeSide: _parseBool(map['closerOnHingeSide']),
        closerOnOppositeSide: _parseBool(map['closerOnOppositeSide']),
        lintelHeightInsideOver1m: _parseBool(map['lintelHeightInsideOver1m']),
        lintelHeightOutsideOver1m:
            _parseBool(map['lintelHeightOutsideOver1m']) ||
                _parseBool(map['lintelHeightOver1m']),
        escapeDoorControl: _parseEscapeDoorControl(map['escapeDoorControl']),
        accessControl: map['accessControl']?.toString() ?? '',
        escapeRouteSituation: _parseBool(map['escapeRouteSituation']),
        escapeRouteSignage: _parseBool(map['escapeRouteSignage']),
        blindCylinder: _parseBool(map['blindCylinder']),
        pzCylinder: _parseBool(map['pzCylinder']),
        fittingType: map['fittingType']?.toString() ?? '',
        panicFunction: map['panicFunction']?.toString() ?? '',
        escapeDirectionRespected: _parseBool(map['escapeDirectionRespected']),
        fullPanicStandWing: _parseBool(map['fullPanicStandWing']),
        doorFunctionOK: _parseBool(map['doorFunctionOK']),
        approvalNumber: map['approvalNumber']?.toString() ?? '?',
        manufacturerNumber: map['manufacturerNumber']?.toString() ?? '?',
        dopNumber: map['dopNumber']?.toString() ?? '?',
        lintelHeightInsideValue: map['lintelHeightInsideValue'] is int
            ? '${map['lintelHeightInsideValue']}m'
            : map['lintelHeightInsideValue']?.toString() ??
                (map['lintelHeightValue'] is int
                    ? '${map['lintelHeightValue']}m'
                    : map['lintelHeightValue']?.toString()),
        lintelHeightOutsideValue: map['lintelHeightOutsideValue'] is int
            ? '${map['lintelHeightOutsideValue']}m'
            : map['lintelHeightOutsideValue']?.toString(),
        manufactureYear: map['manufactureYear']?.toString() ?? '?',
        fsaDriveAcceptanceDate: _parseNullableString(map['fsaDriveAcceptanceDate']),
        notes: map['notes']?.toString() ?? '',
      );

  /// Generates structured business alias.
  /// Format: [Projektnummer (without P-)]-[Pos]-[Floor]-[DoorNumber]
  /// Examples:
  /// - projectNumber: "P-000100", pos: 1, floor: "EG", doorNumber: "21.2" -> "000100-1-EG-21.2"
  static String generateAlias({
    String projectNumber = '',
    String buildingSection = '',
    dynamic pos = '',
    String floor = '',
    String doorNumber = '',
  }) {
    final projPart = cleanProjectNumber(projectNumber);
    final sectionPart = BuildingSectionHelper.toAliasToken(buildingSection);

    String posPart = '';
    if (pos != null) {
      final posStr = pos.toString().trim();
      if (posStr.isNotEmpty && posStr != '0') {
        posPart = posStr;
      }
    }

    final floorPart = cleanAliasToken(floor);
    final doorPart = cleanAliasToken(doorNumber);

    List<String> parts = [];
    if (projPart.isNotEmpty) parts.add(projPart);
    if (sectionPart.isNotEmpty) parts.add(sectionPart);
    if (posPart.isNotEmpty) parts.add(posPart);
    if (floorPart.isNotEmpty) parts.add(floorPart);
    if (doorPart.isNotEmpty) parts.add(doorPart);

    return parts.join('-');
  }

  /// Removes leading "P-" or "p-" from project number.
  static String cleanProjectNumber(String rawProj) {
    String trimmed = rawProj.trim();
    if (trimmed.toLowerCase().startsWith('p-')) {
      trimmed = trimmed.substring(2).trim();
    }
    return trimmed;
  }

  /// Cleans tokens for alias generation.
  /// No special characters allowed, only "." (period). Alphanumeric and German letters are allowed.
  static String cleanAliasToken(String raw) {
    if (raw.trim().isEmpty) return '';
    String cleaned = raw.trim().replaceAll(',', '.');
    // Allow letters, digits, dots, German umlauts
    cleaned = cleaned.replaceAll(RegExp(r'[^a-zA-Z0-9\.\äöüÄÖÜß]'), '');
    // Strip leading or trailing dots
    cleaned = cleaned.replaceAll(RegExp(r'^\.+|\.+$'), '');
    return cleaned;
  }

  /// Standardized, compact temporary alias for doors created ad-hoc in the field.
  /// Format: TMP-[HEX4]-[DOOR] (e.g. TMP-F4A1-01)
  static String generateTemporaryAlias(String doorNumber) {
    final hexStamp = (DateTime.now().millisecondsSinceEpoch % 0xFFFF)
        .toRadixString(16)
        .padLeft(4, '0')
        .toUpperCase();
    final cleanDoor = _normalizeDoorNumber(doorNumber);
    return cleanDoor.isNotEmpty ? 'TMP-$hexStamp-$cleanDoor' : 'TMP-$hexStamp';
  }

  /// Normalizes door numbers (pads single digits to 2 digits, cleans noise).
  static String _normalizeDoorNumber(String rawDoor) {
    if (rawDoor.trim().isEmpty) return '';
    String cleaned =
        rawDoor.trim().replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').toUpperCase();
    if (RegExp(r'^\d$').hasMatch(cleaned)) {
      return '0$cleaned';
    }
    return cleaned;
  }
}
