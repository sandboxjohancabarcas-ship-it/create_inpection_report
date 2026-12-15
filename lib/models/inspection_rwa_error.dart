import 'error_catalog.dart';
import '../utils/error_status_helper.dart';

class InspectionRwaError {
  final int? id;
  final int inspectionRwaId;
  final String settingName; // Linked installation setting, e.g. 'Feuertaster', 'Notstrombatterie'
  final int? errorId; // nullable: null while an ErrorRequest is pending
  final String errorCode; // stable natural key (e.g. 'RWA-FT-001', 'RWA-AK-001')
  final int quantity;
  final String severity; // 'Minor' | 'Major' | 'Critical' | 'low' | 'medium' | 'high'
  final String notes;
  final String resolutionStatus; // 'Open' | 'In Progress' | 'Resolved'
  final String attachments; // comma-separated list of image paths

  InspectionRwaError({
    this.id,
    required this.inspectionRwaId,
    this.settingName = '',
    this.errorId,
    this.errorCode = '',
    required this.quantity,
    required this.severity,
    required this.notes,
    this.resolutionStatus = 'Open',
    this.attachments = '',
  });

  InspectionRwaError copyWith({
    int? id,
    int? inspectionRwaId,
    String? settingName,
    int? errorId,
    bool clearErrorId = false,
    String? errorCode,
    int? quantity,
    String? severity,
    String? notes,
    String? resolutionStatus,
    String? attachments,
  }) {
    return InspectionRwaError(
      id: id ?? this.id,
      inspectionRwaId: inspectionRwaId ?? this.inspectionRwaId,
      settingName: settingName ?? this.settingName,
      errorId: clearErrorId ? null : (errorId ?? this.errorId),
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
        'inspectionRwaId': inspectionRwaId,
        'settingName': settingName,
        'errorId': errorId,
        'errorCode': errorCode,
        'quantity': quantity,
        'severity': severity,
        'notes': notes,
        'resolutionStatus': resolutionStatus,
        'attachments': attachments,
      };

  factory InspectionRwaError.fromMap(Map<String, dynamic> map) =>
      InspectionRwaError(
        id: (map['id'] as num?)?.toInt(),
        inspectionRwaId: (map['inspectionRwaId'] as num?)?.toInt() ?? 0,
        settingName: map['settingName']?.toString() ?? '',
        errorId: (map['errorId'] as num?)?.toInt(),
        errorCode: map['errorCode']?.toString() ?? '',
        quantity: (map['quantity'] as num?)?.toInt() ?? 1,
        severity: map['severity']?.toString() ?? 'medium',
        notes: map['notes']?.toString() ?? '',
        resolutionStatus: map['resolutionStatus']?.toString() ?? 'Open',
        attachments: map['attachments']?.toString() ?? '',
      );

  bool get isOpen => ErrorStatusHelper.isOpen(resolutionStatus);
  bool get isInProgress => ErrorStatusHelper.isInProgress(resolutionStatus);
  bool get isResolved => ErrorStatusHelper.isResolved(resolutionStatus);

  bool isNotice([ErrorCatalog? catalog]) {
    if (catalog != null && catalog.isNotice) return true;
    return ErrorStatusHelper.isNotice(
      errorCode: errorCode,
      severity: severity,
      notes: notes,
      assetType: 'rwa',
    );
  }

  @override
  String toString() =>
      'InspectionRwaError(id: $id, inspectionRwaId: $inspectionRwaId, code: $errorCode, setting: $settingName, severity: $severity)';
}
