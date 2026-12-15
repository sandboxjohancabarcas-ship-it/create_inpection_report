import 'error_catalog.dart';
import '../utils/error_status_helper.dart';

class InspectionWindowError {
  final int? id;
  final int inspectionWindowId;
  final int? errorId; // nullable: null while an ErrorRequest is pending
  final String errorCode; // stable natural key (e.g. '9.1', '20.1')
  final int quantity;
  final String severity; // 'Minor' | 'Major' | 'Critical' | 'low' | 'medium' | 'high'
  final String notes;
  final String resolutionStatus; // 'Open' | 'In Progress' | 'Resolved'
  final String attachments; // comma-separated list of image paths

  InspectionWindowError({
    this.id,
    required this.inspectionWindowId,
    this.errorId,
    this.errorCode = '',
    required this.quantity,
    required this.severity,
    required this.notes,
    this.resolutionStatus = 'Open',
    this.attachments = '',
  });

  InspectionWindowError copyWith({
    int? id,
    int? inspectionWindowId,
    int? errorId,
    bool clearErrorId = false,
    String? errorCode,
    int? quantity,
    String? severity,
    String? notes,
    String? resolutionStatus,
    String? attachments,
  }) {
    return InspectionWindowError(
      id: id ?? this.id,
      inspectionWindowId: inspectionWindowId ?? this.inspectionWindowId,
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
        'inspectionWindowId': inspectionWindowId,
        'errorId': errorId,
        'errorCode': errorCode,
        'quantity': quantity,
        'severity': severity,
        'notes': notes,
        'resolutionStatus': resolutionStatus,
        'attachments': attachments,
      };

  factory InspectionWindowError.fromMap(Map<String, dynamic> map) =>
      InspectionWindowError(
        id: (map['id'] as num?)?.toInt(),
        inspectionWindowId: (map['inspectionWindowId'] as num?)?.toInt() ?? 0,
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
      assetType: 'window',
    );
  }

  @override
  String toString() {
    return 'InspectionWindowError($errorCode, qty: $quantity, severity: $severity, status: $resolutionStatus)';
  }
}

