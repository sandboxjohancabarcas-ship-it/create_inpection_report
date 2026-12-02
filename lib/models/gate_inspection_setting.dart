class GateInspectionSetting {
  static const String resultOk = 'OK';
  static const String resultDefect = 'DEFECT';
  static const String resultNotPresent = 'NOT_PRESENT';
  static const String resultNotRequired = 'NOT_REQUIRED';

  final int? id;
  final int inspectionGateId;
  final String categoryName; // e.g. 'Sektionen / Flügel', 'Antrieb', 'Steuerung', 'Sicherheitseinrichtungen'
  final String settingName; // e.g. 'Führungsschienen', 'Kraftmessung nach ASR A1.7'
  final int sortOrder;
  final String result; // Normalized: 'OK', 'DEFECT', 'NOT_PRESENT', 'NOT_REQUIRED'
  final String rawResult; // Original text: 'i.O.', 'I.O', '√', 'X', 'x', 'n.v', 'n.e'
  final String annotation; // Remarks / measurement readings / defect description

  GateInspectionSetting({
    this.id,
    required this.inspectionGateId,
    this.categoryName = 'Einrichtung',
    required this.settingName,
    this.sortOrder = 0,
    required this.result,
    this.rawResult = '',
    this.annotation = '',
  });

  GateInspectionSetting copyWith({
    int? id,
    int? inspectionGateId,
    String? categoryName,
    String? settingName,
    int? sortOrder,
    String? result,
    String? rawResult,
    String? annotation,
  }) {
    return GateInspectionSetting(
      id: id ?? this.id,
      inspectionGateId: inspectionGateId ?? this.inspectionGateId,
      categoryName: categoryName ?? this.categoryName,
      settingName: settingName ?? this.settingName,
      sortOrder: sortOrder ?? this.sortOrder,
      result: result ?? this.result,
      rawResult: rawResult ?? this.rawResult,
      annotation: annotation ?? this.annotation,
    );
  }

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'inspectionGateId': inspectionGateId,
        'categoryName': categoryName,
        'settingName': settingName,
        'sortOrder': sortOrder,
        'result': result,
        'rawResult': rawResult,
        'annotation': annotation,
      };

  factory GateInspectionSetting.fromMap(Map<String, dynamic> map) =>
      GateInspectionSetting(
        id: map['id'],
        inspectionGateId: map['inspectionGateId'],
        categoryName: map['categoryName'] ?? 'Einrichtung',
        settingName: map['settingName'] ?? '',
        sortOrder: (map['sortOrder'] as num?)?.toInt() ?? 0,
        result: map['result'] ?? 'OK',
        rawResult: map['rawResult'] ?? '',
        annotation: map['annotation'] ?? '',
      );

  bool get isOk => result == 'OK';
  bool get isDefect => result == 'DEFECT';
  bool get isNotPresent => result == 'NOT_PRESENT';
  bool get isNotRequired => result == 'NOT_REQUIRED';

  static String defaultRawResultFor(String normalizedResult) {
    switch (normalizedResult) {
      case 'DEFECT':
        return 'X';
      case 'NOT_PRESENT':
        return 'n.v';
      case 'NOT_REQUIRED':
        return 'n.e';
      case 'OK':
      default:
        return 'i.O.';
    }
  }

  @override
  String toString() =>
      'GateInspectionSetting(id: $id, category: $categoryName, setting: $settingName, result: $result, annotation: $annotation)';
}
