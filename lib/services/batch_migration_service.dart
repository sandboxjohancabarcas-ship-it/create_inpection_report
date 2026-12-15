import 'dart:io';
import 'package:wartungstool/models/door_conflict.dart';
import 'package:wartungstool/models/error_catalog.dart';
import 'package:wartungstool/models/excel_import_plan.dart';
import 'package:wartungstool/models/import_report.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/excel_data_importer.dart';

class BatchMigrationResult {
  final ImportReport aggregatedReport;
  final List<DoorConflict> doorConflicts;
  final List<ImportConflict> catalogConflicts;
  final int totalFilesFound;
  final int compliantFilesProcessed;
  final int skippedFilesCount;
  final List<String> processedFileNames;
  final List<String> skippedFileNames;

  BatchMigrationResult({
    required this.aggregatedReport,
    this.doorConflicts = const [],
    this.catalogConflicts = const [],
    required this.totalFilesFound,
    required this.compliantFilesProcessed,
    required this.skippedFilesCount,
    required this.processedFileNames,
    required this.skippedFileNames,
  });

  bool get hasConflicts => doorConflicts.isNotEmpty || catalogConflicts.isNotEmpty;
}

class SingleFileMigrationResult {
  final File file;
  final String fileName;
  final bool isSuccess;
  final bool isSkipped;
  final String? errorMessage;
  final String assetType;
  final int newDoorsCount;
  final int updatedDoorsCount;
  final int newWindowsCount;
  final int updatedWindowsCount;
  final int newRwaCount;
  final int updatedRwaCount;
  final int newInspectionsCount;
  final int updatedInspectionsCount;
  final int totalErrorsImported;
  final int totalAttachmentsImported;
  final List<DoorChangeItem> doorChanges;
  final List<String> newCatalogProposals;
  final List<InspectionFileReportItem> fileReports;
  final List<DoorConflict> doorConflicts;
  final List<ImportConflict> catalogConflicts;
  final ImportReport? importReport;
  final ExcelImportResult? excelResult;

  SingleFileMigrationResult({
    required this.file,
    required this.fileName,
    this.isSuccess = false,
    this.isSkipped = false,
    this.errorMessage,
    this.assetType = 'door',
    this.newDoorsCount = 0,
    this.updatedDoorsCount = 0,
    this.newWindowsCount = 0,
    this.updatedWindowsCount = 0,
    this.newRwaCount = 0,
    this.updatedRwaCount = 0,
    this.newInspectionsCount = 0,
    this.updatedInspectionsCount = 0,
    this.totalErrorsImported = 0,
    this.totalAttachmentsImported = 0,
    this.doorChanges = const [],
    this.newCatalogProposals = const [],
    this.fileReports = const [],
    this.doorConflicts = const [],
    this.catalogConflicts = const [],
    this.importReport,
    this.excelResult,
  });

  bool get hasConflicts => doorConflicts.isNotEmpty || catalogConflicts.isNotEmpty;
  bool get hasDoorConflicts => doorConflicts.isNotEmpty;
  bool get hasCatalogConflicts => catalogConflicts.isNotEmpty;
  bool get isRwa =>
      assetType.toLowerCase() == 'rwa' ||
      assetType.toLowerCase() == 'rwa-anlage' ||
      assetType.toLowerCase().contains('smoke') ||
      assetType.toLowerCase().contains('rauch') ||
      (newRwaCount + updatedRwaCount > 0 &&
          newDoorsCount + updatedDoorsCount == 0 &&
          newWindowsCount + updatedWindowsCount == 0);
  bool get isWindow =>
      !isRwa &&
      (assetType.toLowerCase() == 'window' ||
          (newWindowsCount + updatedWindowsCount > 0 &&
              newDoorsCount + updatedDoorsCount == 0));
  int get totalItems {
    if (isRwa) return newRwaCount + updatedRwaCount;
    if (isWindow) return newWindowsCount + updatedWindowsCount;
    return newDoorsCount + updatedDoorsCount;
  }
}

class BatchMigrationService {
  static const Set<String> packageExtensions = {'db', 'db3', 'wartung', 'sqlite'};
  static const Set<String> excelExtensions = {'xlsx', 'xls', 'xlsm', 'xlms', 'csv'};

  /// Helper to check if a file extension is supported for migration.
  static bool isCompliantFile(String filePath) {
    final ext = filePath.split('.').last.toLowerCase();
    return packageExtensions.contains(ext) ||
        excelExtensions.contains(ext);
  }

  /// Recursively collects all files from a directory path.
  static List<File> getFilesFromDirectory(String dirPath) {
    final dir = Directory(dirPath);
    if (!dir.existsSync()) return [];

    final files = <File>[];
    try {
      final entities = dir.listSync(recursive: true, followLinks: false);
      for (final entity in entities) {
        if (entity is File) {
          // Skip hidden OS/system files and Office temporary lock files (~$...)
          final name = entity.path.split(Platform.pathSeparator).last;
          if (!name.startsWith('.') && !name.startsWith(r'~$')) {
            files.add(entity);
          }
        }
      }
    } catch (_) {}
    return files;
  }

  /// Migrates a single file and returns detailed per-file results and conflicts.
  static Future<SingleFileMigrationResult> migrateSingleFile(
    File file, {
    List<ConflictResolution>? resolutions,
    ExcelImportPlan? plan,
  }) async {
    final fileName = file.path.split(Platform.pathSeparator).last;

    if (!isCompliantFile(file.path)) {
      return SingleFileMigrationResult(
        file: file,
        fileName: fileName,
        isSkipped: true,
        errorMessage: 'Nicht unterstützt',
        fileReports: [
          InspectionFileReportItem(
            fileName: fileName,
            status: 'Übersprungen (Nicht unterstützt)',
          ),
        ],
      );
    }

    final ext = file.path.split('.').last.toLowerCase();
    try {
      if (packageExtensions.contains(ext)) {
        final report = await DatabaseService.importAndMergePackage(file.path);
        final fileReports = report.fileReports.isNotEmpty
            ? report.fileReports
            : [
                InspectionFileReportItem(
                  fileName: fileName,
                  assetType: report.effectiveAssetType,
                  newDoorsCount: report.newDoorsCount,
                  updatedDoorsCount: report.updatedDoorsCount,
                  newWindowsCount: report.newWindowsCount,
                  updatedWindowsCount: report.updatedWindowsCount,
                  newRwaCount: report.newRwaCount,
                  updatedRwaCount: report.updatedRwaCount,
                  defectsRecordedCount: report.totalErrorsImported,
                  attachmentsCount: report.totalAttachmentsImported,
                  doorChanges: report.doorChanges,
                  status: 'Erfolgreich',
                ),
              ];

        return SingleFileMigrationResult(
          file: file,
          fileName: fileName,
          isSuccess: true,
          assetType: report.effectiveAssetType,
          newDoorsCount: report.newDoorsCount,
          updatedDoorsCount: report.updatedDoorsCount,
          newWindowsCount: report.newWindowsCount,
          updatedWindowsCount: report.updatedWindowsCount,
          newRwaCount: report.newRwaCount,
          updatedRwaCount: report.updatedRwaCount,
          newInspectionsCount: report.newInspectionsCount,
          updatedInspectionsCount: report.updatedInspectionsCount,
          totalErrorsImported: report.totalErrorsImported,
          totalAttachmentsImported: report.totalAttachmentsImported,
          doorChanges: report.doorChanges,
          newCatalogProposals: report.newCatalogProposals,
          fileReports: fileReports,
          doorConflicts: report.doorConflicts,
          importReport: report,
        );
      } else if (excelExtensions.contains(ext)) {
        if (ext == 'xls' || ext == 'csv') {
          final reason =
              'Format .$ext wird nicht direkt unterstützt — bitte zuerst als .xlsx speichern.';
          return SingleFileMigrationResult(
            file: file,
            fileName: fileName,
            isSuccess: false,
            isSkipped: true,
            errorMessage: reason,
            fileReports: [
              InspectionFileReportItem(
                fileName: fileName,
                status: 'Übersprungen ($reason)',
              ),
            ],
          );
        }
        final excelResult = await ExcelDataImporter.importFromFile(
          file,
          resolutions: resolutions,
          plan: plan,
        );
        if (excelResult.isSkipped) {
          final reason = excelResult.skipReason ?? 'Vom Benutzer übersprungen';
          return SingleFileMigrationResult(
            file: file,
            fileName: fileName,
            isSuccess: false,
            isSkipped: true,
            errorMessage: reason,
            excelResult: excelResult,
            fileReports: [
              InspectionFileReportItem(
                fileName: fileName,
                status: 'Übersprungen ($reason)',
              ),
            ],
          );
        }
        if (excelResult.sheetsProcessed == 0 &&
            !excelResult.hasCatalogConflicts &&
            !excelResult.hasDoorConflicts) {
          final reason = excelResult.warnings.isNotEmpty
              ? excelResult.warnings.first
              : 'Keine neuen Inspektionsblätter';
          return SingleFileMigrationResult(
            file: file,
            fileName: fileName,
            isSuccess: false,
            isSkipped: true,
            errorMessage: reason,
            excelResult: excelResult,
            fileReports: [
              InspectionFileReportItem(
                fileName: fileName,
                status: 'Übersprungen ($reason)',
              ),
            ],
          );
        }
        final cleanType = excelResult.assetType.toLowerCase();
        final isRwa = cleanType == 'rwa' ||
            cleanType == 'rwa-anlage' ||
            cleanType.contains('smoke') ||
            cleanType.contains('rauch') ||
            (excelResult.rwaSystemsImported > 0 &&
                excelResult.doorsImported == 0 &&
                excelResult.windowsImported == 0);
        final isWindow = !isRwa &&
            (cleanType == 'window' ||
                (excelResult.windowsImported > 0 &&
                    excelResult.doorsImported == 0));

        final doorCount = excelResult.doorsImported;
        final windowCount = excelResult.windowsImported;
        final rwaCount = excelResult.rwaSystemsImported;
        final itemCount = isRwa
            ? rwaCount
            : (isWindow ? windowCount : doorCount);
        final assetType = isRwa ? 'rwa' : (isWindow ? 'window' : 'door');
        final assetLabel = isRwa
            ? 'RWA-Anlagen'
            : (isWindow ? 'Fenster' : 'Türen');

        final excelItems = excelResult.doorChanges.isNotEmpty
            ? excelResult.doorChanges
            : [
                DoorChangeItem(
                  doorAlias: 'Excel-Import: $fileName',
                  doorNumber: '$itemCount $assetLabel',
                  roomDesignation: 'Excel Import (${excelResult.sheetsProcessed} Blätter)',
                  changeType: 'new',
                  assetType: assetType,
                )
              ];

        String statusStr = 'Erfolgreich';
        final conflictParts = <String>[];
        if (excelResult.hasDoorConflicts) {
          final conflictName = isRwa
              ? 'RWA-Konflikte'
              : (isWindow ? 'Fensterkonflikte' : 'Türkonflikte');
          conflictParts.add('${excelResult.doorConflicts.length} $conflictName');
        }
        if (excelResult.hasCatalogConflicts) {
          conflictParts.add('${excelResult.catalogConflicts.length} Katalogkonflikte');
        }
        if (conflictParts.isNotEmpty) {
          statusStr = 'Konflikte zur Überprüfung (${conflictParts.join(", ")})';
        }

        final int countedNewDoors = excelResult.doorChanges
            .where((c) => !c.isWindow && !c.isRwa && c.changeType == 'new')
            .length;
        final int countedUpdatedDoors = excelResult.doorChanges
            .where((c) => !c.isWindow && !c.isRwa && c.changeType != 'new')
            .length;
        final int newDoors = (countedNewDoors + countedUpdatedDoors > 0)
            ? countedNewDoors
            : doorCount;
        final int updatedDoors = (countedNewDoors + countedUpdatedDoors > 0)
            ? countedUpdatedDoors
            : 0;

        final fileReportItem = InspectionFileReportItem(
          fileName: fileName,
          clientName: excelResult.clientName,
          objectAddress: excelResult.objectAddress,
          jobNumber: excelResult.jobNumber,
          inspectionDate: excelResult.inspectionDate,
          assetType: assetType,
          newDoorsCount: newDoors,
          updatedDoorsCount: updatedDoors,
          newWindowsCount: windowCount,
          newRwaCount: rwaCount,
          defectsRecordedCount: excelResult.errorsLinked,
          doorChanges: excelItems,
          status: statusStr,
        );

        final singleReport = ImportReport(
          packageName: fileName,
          importedAt: DateTime.now(),
          assetType: assetType,
          newDoorsCount: newDoors,
          updatedDoorsCount: updatedDoors,
          newWindowsCount: windowCount,
          newRwaCount: rwaCount,
          newInspectionsCount: excelResult.sheetsProcessed,
          totalErrorsImported: excelResult.errorsLinked,
          doorChanges: excelItems,
          newCatalogProposals: excelResult.newCatalogProposals,
          fileReports: [fileReportItem],
          doorConflicts: excelResult.doorConflicts,
        );

        return SingleFileMigrationResult(
          file: file,
          fileName: fileName,
          isSuccess: true,
          assetType: assetType,
          newDoorsCount: newDoors,
          updatedDoorsCount: updatedDoors,
          newWindowsCount: windowCount,
          newRwaCount: rwaCount,
          newInspectionsCount: excelResult.sheetsProcessed,
          totalErrorsImported: excelResult.errorsLinked,
          doorChanges: excelItems,
          newCatalogProposals: excelResult.newCatalogProposals,
          fileReports: [fileReportItem],
          doorConflicts: excelResult.doorConflicts,
          catalogConflicts: excelResult.catalogConflicts,
          excelResult: excelResult,
          importReport: singleReport,
        );
      }
    } catch (e) {
      return SingleFileMigrationResult(
        file: file,
        fileName: fileName,
        isSuccess: false,
        isSkipped: true,
        errorMessage: 'Fehler: $e',
        fileReports: [
          InspectionFileReportItem(
            fileName: fileName,
            status: 'Fehler: $e',
          ),
        ],
      );
    }

    return SingleFileMigrationResult(
      file: file,
      fileName: fileName,
      isSkipped: true,
      errorMessage: 'Unbekanntes Dateiformat',
      fileReports: [
        InspectionFileReportItem(
          fileName: fileName,
          status: 'Übersprungen (Unbekanntes Format)',
        ),
      ],
    );
  }

  /// Processes a list of files sequentially, updating progress via callback.
  static Future<BatchMigrationResult> migrateFiles(
    List<File> files, {
    Function(int current, int total, String currentFileName)? onProgress,
  }) async {
    int newDoorsCount = 0;
    int updatedDoorsCount = 0;
    int newWindowsCount = 0;
    int updatedWindowsCount = 0;
    int newRwaCount = 0;
    int updatedRwaCount = 0;
    int newInspectionsCount = 0;
    int updatedInspectionsCount = 0;
    int totalErrorsImported = 0;
    int totalAttachmentsImported = 0;
    final List<DoorChangeItem> doorChanges = [];
    final List<String> newCatalogProposals = [];
    final List<InspectionFileReportItem> fileReports = [];
    final List<DoorConflict> doorConflicts = [];
    final List<ImportConflict> catalogConflicts = [];
    final List<LegacyMigrationAudit> legacyAudits = [];

    int compliantProcessed = 0;
    int skippedCount = 0;
    final List<String> processedNames = [];
    final List<String> skippedNames = [];

    for (int i = 0; i < files.length; i++) {
      final file = files[i];
      final fileName = file.path.split(Platform.pathSeparator).last;

      if (onProgress != null) {
        onProgress(i + 1, files.length, fileName);
      }

      final singleResult = await migrateSingleFile(file);

      if (singleResult.isSkipped) {
        skippedCount++;
        skippedNames.add(singleResult.errorMessage != null ? '$fileName (${singleResult.errorMessage})' : fileName);
        fileReports.addAll(singleResult.fileReports);
        continue;
      }

      compliantProcessed++;
      processedNames.add(fileName);
      newDoorsCount += singleResult.newDoorsCount;
      updatedDoorsCount += singleResult.updatedDoorsCount;
      newWindowsCount += singleResult.newWindowsCount;
      updatedWindowsCount += singleResult.updatedWindowsCount;
      newRwaCount += singleResult.newRwaCount;
      updatedRwaCount += singleResult.updatedRwaCount;
      newInspectionsCount += singleResult.newInspectionsCount;
      updatedInspectionsCount += singleResult.updatedInspectionsCount;
      totalErrorsImported += singleResult.totalErrorsImported;
      totalAttachmentsImported += singleResult.totalAttachmentsImported;
      doorChanges.addAll(singleResult.doorChanges);
      newCatalogProposals.addAll(singleResult.newCatalogProposals);
      fileReports.addAll(singleResult.fileReports);
      doorConflicts.addAll(singleResult.doorConflicts);
      catalogConflicts.addAll(singleResult.catalogConflicts);
      if (singleResult.importReport != null && singleResult.importReport!.legacyAudits.isNotEmpty) {
        legacyAudits.addAll(singleResult.importReport!.legacyAudits);
      }
    }

    String aggregatedAssetType = 'door';
    final hasWindows = newWindowsCount + updatedWindowsCount > 0;
    final hasDoors = newDoorsCount + updatedDoorsCount > 0;
    final hasRwa = newRwaCount + updatedRwaCount > 0;
    final typesCount = (hasDoors ? 1 : 0) + (hasWindows ? 1 : 0) + (hasRwa ? 1 : 0);
    if (typesCount > 1) {
      aggregatedAssetType = 'mixed';
    } else if (hasRwa) {
      aggregatedAssetType = 'rwa';
    } else if (hasWindows) {
      aggregatedAssetType = 'window';
    } else if (hasDoors) {
      aggregatedAssetType = 'door';
    }

    final aggregatedReport = ImportReport(
      packageName: 'Batch-Migration (${processedNames.length} Dateien)',
      importedAt: DateTime.now(),
      assetType: aggregatedAssetType,
      newDoorsCount: newDoorsCount,
      updatedDoorsCount: updatedDoorsCount,
      newWindowsCount: newWindowsCount,
      updatedWindowsCount: updatedWindowsCount,
      newRwaCount: newRwaCount,
      updatedRwaCount: updatedRwaCount,
      newInspectionsCount: newInspectionsCount,
      updatedInspectionsCount: updatedInspectionsCount,
      totalErrorsImported: totalErrorsImported,
      totalAttachmentsImported: totalAttachmentsImported,
      doorChanges: doorChanges,
      newCatalogProposals: newCatalogProposals,
      fileReports: fileReports,
      doorConflicts: doorConflicts,
      legacyAudits: legacyAudits,
    );

    return BatchMigrationResult(
      aggregatedReport: aggregatedReport,
      doorConflicts: doorConflicts,
      catalogConflicts: catalogConflicts,
      totalFilesFound: files.length,
      compliantFilesProcessed: compliantProcessed,
      skippedFilesCount: skippedCount,
      processedFileNames: processedNames,
      skippedFileNames: skippedNames,
    );
  }
}
