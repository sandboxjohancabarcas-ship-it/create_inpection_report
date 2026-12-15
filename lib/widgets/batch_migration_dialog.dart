import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:wartungstool/models/door_conflict.dart';
import 'package:wartungstool/models/error_catalog.dart';
import 'package:wartungstool/models/excel_import_plan.dart';
import 'package:wartungstool/models/import_report.dart';
import 'package:wartungstool/pages/door_conflict_review_page.dart';
import 'package:wartungstool/pages/error_conflict_review_page.dart';
import 'package:wartungstool/services/batch_migration_service.dart';
import 'package:wartungstool/services/excel_data_importer.dart';
import 'package:wartungstool/utils/error_log_export_helper.dart';
import 'package:wartungstool/widgets/excel_job_resolution_dialog.dart';
import 'package:wartungstool/widgets/import_report_dialog.dart';

class BatchMigrationDialog extends StatefulWidget {
  final VoidCallback? onMigrationCompleted;

  const BatchMigrationDialog({super.key, this.onMigrationCompleted});

  static Future<void> show(BuildContext context,
      {VoidCallback? onMigrationCompleted}) {
    return showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) =>
          BatchMigrationDialog(onMigrationCompleted: onMigrationCompleted),
    );
  }

  @override
  State<BatchMigrationDialog> createState() => _BatchMigrationDialogState();
}

class _BatchMigrationDialogState extends State<BatchMigrationDialog> {
  bool _isProcessing = false;
  int _currentFileIndex = 0;
  int _totalFilesCount = 0;
  String _currentFileName = '';

  Future<void> _handlePickFiles() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        type: FileType.custom,
        allowedExtensions: [
          'db',
          'db3',
          'wartung',
          'sqlite',
          'xlsx',
          'xlsm',
          'xlms',
        ],
      );

      if (result != null && result.files.isNotEmpty) {
        final selectedFiles = result.files
            .where((f) => f.path != null)
            .map((f) => File(f.path!))
            .toList();

        await _checkAndStartMigration(selectedFiles);
      }
    } catch (e, stackTrace) {
      if (mounted) {
        await ErrorLogExportHelper.handleExceptionWithDialog(
          context,
          error: e,
          stackTrace: stackTrace,
          operation: 'Dateiauswahl für Batch-Migration',
        );
      }
    }
  }

  Future<void> _handlePickFolder() async {
    try {
      final String? folderPath = await FilePicker.platform.getDirectoryPath();

      if (folderPath != null && folderPath.isNotEmpty) {
        final folderFiles =
            BatchMigrationService.getFilesFromDirectory(folderPath);

        if (folderFiles.isEmpty) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Der ausgewählte Ordner enthält keine Dateien.'),
                backgroundColor: Colors.orange,
              ),
            );
          }
          return;
        }

        await _checkAndStartMigration(folderFiles);
      }
    } catch (e, stackTrace) {
      if (mounted) {
        await ErrorLogExportHelper.handleExceptionWithDialog(
          context,
          error: e,
          stackTrace: stackTrace,
          operation: 'Ordnerauswahl für Batch-Migration',
        );
      }
    }
  }

  Future<void> _checkAndStartMigration(List<File> files) async {
    // Check compatibility for any SQLite package files before migrating
    for (final file in files) {
      final ext = file.path.split('.').last.toLowerCase();
      if (['db', 'db3', 'sqlite', 'wartung'].contains(ext)) {
        final compat =
            await ErrorLogExportHelper.checkPackageCompatibility(file.path);
        if (compat.hasVersionMismatch) {
          if (!mounted) return;
          final proceed = await ErrorLogExportHelper.showVersionWarningDialog(
            context,
            compatibility: compat,
            fileName: file.path.split(Platform.pathSeparator).last,
          );
          if (!proceed) return;
          break; // Warn once per batch
        }
      }
    }

    await _startMigration(files);
  }

  Future<void> _startMigration(List<File> files) async {
    setState(() {
      _isProcessing = true;
      _totalFilesCount = files.length;
      _currentFileIndex = 0;
      _currentFileName = 'Vorbereitung...';
    });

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
    final List<DoorChangeItem> allDoorChanges = [];
    final List<String> allNewCatalogProposals = [];
    final List<InspectionFileReportItem> allFileReports = [];
    final List<LegacyMigrationAudit> allLegacyAudits = [];
    final List<DoorConflict> allDoorConflicts = [];
    bool sawRwaFile = false;
    bool sawWindowFile = false;
    bool sawDoorFile = false;
    final List<String> processedNames = [];
    final List<String> skippedNames = [];

    try {
      BatchJobImportPreference batchMatchedPref =
          BatchJobImportPreference.askEachFile;

      for (int i = 0; i < files.length; i++) {
        final file = files[i];
        final fileName = file.path.split(Platform.pathSeparator).last;
        final ext = file.path.split('.').last.toLowerCase();

        if (mounted) {
          setState(() {
            _currentFileIndex = i + 1;
            _currentFileName = fileName;
          });
        }

        // 0. For Excel files, run read-only pre-import job-number analysis & prompt user if needed
        ExcelImportPlan? chosenPlan;
        if (BatchMigrationService.excelExtensions.contains(ext)) {
          try {
            final analysis = await ExcelDataImporter.analyzeFile(file);
            if (analysis.scenario == ExcelJobMatchScenario.noValidSheets) {
              skippedNames.add('$fileName (Keine Inspektionsblätter)');
              allFileReports.add(InspectionFileReportItem(
                fileName: fileName,
                status: 'Übersprungen (Keine gültigen Inspektionsblätter)',
              ));
              continue;
            }

            if (analysis.assetType.trim().toLowerCase() == 'door' &&
                analysis.requiresUserDecision) {
              final bool isCleanCase2Match = (analysis.scenario ==
                          ExcelJobMatchScenario.matchedMostRecent ||
                      analysis.scenario ==
                          ExcelJobMatchScenario.matchedOlder) &&
                  !analysis.hasDuplicateInternalJobNumbers &&
                  !analysis.hasMissingSheetJobNumbers;

              if (isCleanCase2Match &&
                  batchMatchedPref != BatchJobImportPreference.askEachFile) {
                chosenPlan = ExcelImportPlan(
                  selectedSheetNames: batchMatchedPref ==
                          BatchJobImportPreference.alwaysOnlyFilenameJob
                      ? analysis.matchedSheetNames.toSet()
                      : null,
                  skipExistingInDb: true,
                );
              } else if (mounted) {
                chosenPlan = await ExcelJobResolutionDialog.show(
                  context,
                  analysis: analysis,
                  hasMoreFilesInBatch: i < files.length - 1,
                );
                if (chosenPlan == null || chosenPlan.skipMigration) {
                  final reason =
                      chosenPlan?.skipReason ?? 'Vom Benutzer übersprungen';
                  skippedNames.add('$fileName ($reason)');
                  allFileReports.add(InspectionFileReportItem(
                    fileName: fileName,
                    status: 'Übersprungen ($reason)',
                  ));
                  continue;
                }
                if (chosenPlan.batchPreferenceForMatched !=
                    BatchJobImportPreference.askEachFile) {
                  batchMatchedPref = chosenPlan.batchPreferenceForMatched;
                }
              }
            }
          } catch (e) {
            // Fall through to migrateSingleFile so standard error reporting catches corrupt files
            debugPrint('Pre-import analysis failed for $fileName: $e');
          }
        }

        // 1. Process this individual file
        SingleFileMigrationResult fileResult =
            await BatchMigrationService.migrateSingleFile(
          file,
          plan: chosenPlan,
        );

        if (fileResult.isSkipped) {
          skippedNames.add(fileResult.errorMessage != null
              ? '$fileName (${fileResult.errorMessage})'
              : fileName);
          allFileReports.addAll(fileResult.fileReports);
          continue;
        }

        List<DoorConflict> currentDoorConflicts =
            List.from(fileResult.doorConflicts);

        // 2. Check and show Catalog/Error conflicts for THIS specific file
        List<ConflictResolution>? appliedCatalogResolutions;
        if (fileResult.catalogConflicts.isNotEmpty && mounted) {
          final catalogResolutions =
              await Navigator.of(context).push<List<ConflictResolution>>(
            MaterialPageRoute(
              builder: (context) => ErrorConflictReviewPage(
                conflicts: fileResult.catalogConflicts,
                sourceFiles: [file],
                excelImportPlan: chosenPlan,
                reimportOnApply: false,
              ),
            ),
          );

          if (catalogResolutions != null) {
            appliedCatalogResolutions = catalogResolutions;
            // Re-run single file migration with resolutions applied to get updated doors and fresh door conflicts
            if (BatchMigrationService.excelExtensions.contains(ext)) {
              fileResult = await BatchMigrationService.migrateSingleFile(
                file,
                resolutions: catalogResolutions,
                plan: chosenPlan,
              );
              currentDoorConflicts = List.from(fileResult.doorConflicts);
            }
          }
        }

        // 3. Check and show Door/Property conflicts for THIS specific file
        if (currentDoorConflicts.isNotEmpty && mounted) {
          final resolvedDoors = await Navigator.of(context).push<bool>(
            MaterialPageRoute(
              builder: (context) => DoorConflictReviewPage(
                conflicts: currentDoorConflicts,
                fileName: fileName,
              ),
            ),
          );
          // Re-run Excel import after door conflicts are resolved so the newly
          // accepted/created doors get linked into inspection_doors & defects.
          if (resolvedDoors == true &&
              BatchMigrationService.excelExtensions.contains(ext)) {
            fileResult = await BatchMigrationService.migrateSingleFile(
              file,
              resolutions: appliedCatalogResolutions,
              plan: chosenPlan?.copyWith(skipExistingInDb: false),
            );
          } else {
            allDoorConflicts.addAll(currentDoorConflicts);
          }
        }

        // 4. Accumulate reports and counts for this file
        processedNames.add(fileName);
        if (fileResult.isRwa) {
          sawRwaFile = true;
        } else if (fileResult.isWindow) {
          sawWindowFile = true;
        } else {
          sawDoorFile = true;
        }
        if (fileResult.importReport != null) {
          newDoorsCount += fileResult.importReport!.newDoorsCount;
          updatedDoorsCount += fileResult.importReport!.updatedDoorsCount;
          newWindowsCount += fileResult.importReport!.newWindowsCount;
          updatedWindowsCount += fileResult.importReport!.updatedWindowsCount;
          newRwaCount += fileResult.importReport!.newRwaCount;
          updatedRwaCount += fileResult.importReport!.updatedRwaCount;
          newInspectionsCount += fileResult.importReport!.newInspectionsCount;
          updatedInspectionsCount +=
              fileResult.importReport!.updatedInspectionsCount;
          totalErrorsImported += fileResult.importReport!.totalErrorsImported;
          totalAttachmentsImported +=
              fileResult.importReport!.totalAttachmentsImported;
          allDoorChanges.addAll(fileResult.importReport!.doorChanges);
          allNewCatalogProposals
              .addAll(fileResult.importReport!.newCatalogProposals);
          allLegacyAudits.addAll(fileResult.importReport!.legacyAudits);
          if (fileResult.importReport!.doorConflicts.isNotEmpty) {
            allDoorConflicts.addAll(fileResult.importReport!.doorConflicts);
          }
        } else {
          newDoorsCount += fileResult.newDoorsCount;
          updatedDoorsCount += fileResult.updatedDoorsCount;
          newWindowsCount += fileResult.newWindowsCount;
          updatedWindowsCount += fileResult.updatedWindowsCount;
          newRwaCount += fileResult.newRwaCount;
          updatedRwaCount += fileResult.updatedRwaCount;
          newInspectionsCount += fileResult.newInspectionsCount;
          updatedInspectionsCount += fileResult.updatedInspectionsCount;
          totalErrorsImported += fileResult.totalErrorsImported;
          totalAttachmentsImported += fileResult.totalAttachmentsImported;
          allDoorChanges.addAll(fileResult.doorChanges);
          allNewCatalogProposals.addAll(fileResult.newCatalogProposals);
        }
        allFileReports.addAll(fileResult.fileReports);
      }

      if (!mounted) return;

      // Capture navigator/root context BEFORE popping this dialog so the
      // ImportReportDialog uses an active context instead of a deactivated one.
      final navigator = Navigator.of(context);
      final rootContext = navigator.context;

      navigator.pop(); // Close migration dialog

      widget.onMigrationCompleted?.call();

      String aggregatedAssetType = 'door';
      final hasWindows = (newWindowsCount + updatedWindowsCount > 0) || sawWindowFile;
      final hasDoors = (newDoorsCount + updatedDoorsCount > 0) || sawDoorFile;
      final hasRwa = (newRwaCount + updatedRwaCount > 0) || sawRwaFile;
      final typesCount =
          (hasDoors ? 1 : 0) + (hasWindows ? 1 : 0) + (hasRwa ? 1 : 0);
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
        doorChanges: allDoorChanges,
        newCatalogProposals: allNewCatalogProposals,
        fileReports: allFileReports,
        doorConflicts: allDoorConflicts,
        legacyAudits: allLegacyAudits,
      );

      // Show Import Report Dialog with itemized per-file results on active parent context
      if (rootContext.mounted) {
        await ImportReportDialog.show(rootContext, aggregatedReport);
      }
    } catch (e, stackTrace) {
      if (mounted) {
        final navigator = Navigator.of(context);
        final rootContext = navigator.context;
        navigator.pop(); // Close migration dialog
        if (rootContext.mounted) {
          await ErrorLogExportHelper.handleExceptionWithDialog(
            rootContext,
            error: e,
            stackTrace: stackTrace,
            operation: 'Batch-Migration',
          );
        }
      }
    } finally {
      if (mounted) {
        setState(() => _isProcessing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.blue.shade100,
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(Icons.unarchive, color: Colors.blue),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Text(
              'Daten-Migration & Import',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: _isProcessing
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Migration läuft: Datei $_currentFileIndex von $_totalFilesCount',
                    style: const TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 14),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _currentFileName,
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 16),
                  LinearProgressIndicator(
                    value: _totalFilesCount > 0
                        ? _currentFileIndex / _totalFilesCount
                        : 0.0,
                    backgroundColor: Colors.grey.shade200,
                    color: Colors.blue,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Es werden alle konformen Dateien (.db, .xlsx, .xlsm) automatisch erkannt und in die Haupt-DB integriert.',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Wählen Sie eine der folgenden Optionen. Alle konformen Dateiformate (.db, .xlsx, .xlsm) werden automatisch migriert:',
                    style: TextStyle(fontSize: 13, color: Colors.black87),
                  ),
                  const SizedBox(height: 20),
                  InkWell(
                    onTap: _handlePickFiles,
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.blue.shade200),
                        borderRadius: BorderRadius.circular(10),
                        color: Colors.blue.shade50.withValues(alpha: 0.4),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.file_present,
                              color: Colors.blue, size: 28),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: const [
                                Text(
                                  'Dateien auswählen',
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 14),
                                ),
                                SizedBox(height: 2),
                                Text(
                                  'Einzelne oder mehrere Dateien wählen (Strg + Klick)',
                                  style: TextStyle(
                                      fontSize: 12, color: Colors.grey),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right, color: Colors.grey),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  InkWell(
                    onTap: _handlePickFolder,
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.teal.shade200),
                        borderRadius: BorderRadius.circular(10),
                        color: Colors.teal.shade50.withValues(alpha: 0.4),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.folder_copy,
                              color: Colors.teal, size: 28),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: const [
                                Text(
                                  'Ganzen Ordner auswählen',
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 14),
                                ),
                                SizedBox(height: 2),
                                Text(
                                  'Alle Unterordner nach konformen Dateien durchsuchen',
                                  style: TextStyle(
                                      fontSize: 12, color: Colors.grey),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right, color: Colors.grey),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
      ),
      actions: [
        if (!_isProcessing)
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Abbrechen'),
          ),
      ],
    );
  }
}
