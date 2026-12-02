class InspectionGateError {
  final int? id;
  final int inspectionGateId;
  final String settingName;
  final int? errorId;
  final String errorCode; // e.g. 'TOR-SI-002', 'TOR-ST-004'
  final int quantity;
  final String severity; // 'low' | 'medium' | 'high' | 'critical'
  final String notes;
  final String resolutionStatus; // 'Open' | 'In Progress' | 'Resolved'
  final String attachments; // comma-separated photo paths

  InspectionGateError({
    this.id,
    required this.inspectionGateId,
    this.settingName = '',
    this.errorId,
    this.errorCode = '',
    required this.quantity,
    required this.severity,
    required this.notes,
    this.resolutionStatus = 'Open',
    this.attachments = '',
  });

  InspectionGateError copyWith({
    int? id,
    int? inspectionGateId,
    String? settingName,
    int? errorId,
    String? errorCode,
    int? quantity,
    String? severity,
    String? notes,
    String? resolutionStatus,
    String? attachments,
  }) {
    return InspectionGateError(
      id: id ?? this.id,
      inspectionGateId: inspectionGateId ?? this.inspectionGateId,
      settingName: settingName ?? this.settingName,
      errorId: errorId ?? this.errorId,
      errorCode: errorCode ?? this.errorCode,
      quantity: quantity ?? this.quantity,
      severity: severity ?? this.severity,
      notes: notes ?? this.notes,
      resolutionStatus: resolutionStatus ?? this.resolutionStatus,
      attachments: attachments ?? this.attachments,
    );
  }

  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'inspectionGateId': inspectionGateId,
        'settingName': settingName,
        'errorId': errorId,
        'errorCode': errorCode,
        'quantity': quantity,
        'severity': severity,
        'notes': notes,
        'resolutionStatus': resolutionStatus,
        'attachments': attachments,
      };

  factory InspectionGateError.fromMap(Map<String, dynamic> map) =>
      InspectionGateError(
        id: map['id'],
        inspectionGateId: map['inspectionGateId'],
        settingName: map['settingName'] ?? '',
        errorId: map['errorId'],
        errorCode: map['errorCode'] ?? '',
        quantity: (map['quantity'] as num?)?.toInt() ?? 1,
        severity: map['severity'] ?? 'medium',
        notes: map['notes'] ?? '',
        resolutionStatus: map['resolutionStatus'] ?? 'Open',
        attachments: map['attachments'] ?? '',
      );

  @override
  String toString() =>
      'InspectionGateError(id: $id, inspectionGateId: $inspectionGateId, code: $errorCode, setting: $settingName, severity: $severity)';
}
