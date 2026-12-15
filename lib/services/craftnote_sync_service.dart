import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/models/craftnote_models.dart';
import 'package:wartungstool/services/craftnote_api_service.dart';
import 'package:wartungstool/services/craftnote_credentials_service.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/services/photo_export_service.dart';
import 'package:wartungstool/services/app_logger.dart';
import 'package:wartungstool/utils/file_export_helper.dart';

/// Standard project target folders used by the automated Craftnote sync.
class CraftnoteProjectStandardFolders {
  final String? wartungslistenFolderId;
  final String? fotomaterialFolderId;
  final String? wartungslistenPath;
  final String? fotomaterialPath;

  const CraftnoteProjectStandardFolders({
    this.wartungslistenFolderId,
    this.fotomaterialFolderId,
    this.wartungslistenPath,
    this.fotomaterialPath,
  });

  bool get hasWartungslisten => wartungslistenFolderId != null;
  bool get hasFotomaterial => fotomaterialFolderId != null;

  String formatFolderInfo() {
    final wInfo =
        wartungslistenPath ?? (hasWartungslisten ? 'Wartungslisten' : 'Root');
    final fInfo =
        fotomaterialPath ?? (hasFotomaterial ? 'Fotomaterial' : 'Root');
    return 'Wartungslisten: $wInfo | Fotomaterial: $fInfo';
  }
}

/// Summary report of an inspection photo sync to Craftnote Fotomaterial folder.
class CraftnotePhotoSyncResult {
  final int totalFound;
  final int uploadedCount;
  final int skippedCount;
  final int failedCount;
  final List<String> uploadedFiles;
  final List<String> skippedFiles;

  const CraftnotePhotoSyncResult({
    required this.totalFound,
    required this.uploadedCount,
    required this.skippedCount,
    this.failedCount = 0,
    this.uploadedFiles = const [],
    this.skippedFiles = const [],
  });

  int get totalPhotos => totalFound;
  int get uploadedPhotos => uploadedCount;
  int get skippedPhotos => skippedCount;
  int get failedPhotos => failedCount;
  List<String> get uploadedFileNames => uploadedFiles;
  List<String> get skippedFileNames => skippedFiles;
}

/// Result container for Craftnote upload and sync operations.
class CraftnoteSyncResult {
  final bool success;
  final String message;
  final String? uploadedDbFileId;
  final String? uploadedPdfFileId;
  final bool isQueuedOffline;
  final int? queueId;
  final Object? error;
  final int totalPhotos;
  final int uploadedPhotos;
  final int skippedPhotos;
  final int failedPhotos;
  final String? wartungslistenFolderId;
  final String? fotomaterialFolderId;

  const CraftnoteSyncResult({
    required this.success,
    required this.message,
    this.uploadedDbFileId,
    this.uploadedPdfFileId,
    this.isQueuedOffline = false,
    this.queueId,
    this.error,
    this.totalPhotos = 0,
    this.uploadedPhotos = 0,
    this.skippedPhotos = 0,
    this.failedPhotos = 0,
    this.wartungslistenFolderId,
    this.fotomaterialFolderId,
  });

  @override
  String toString() =>
      'CraftnoteSyncResult(success: $success, isQueuedOffline: $isQueuedOffline, photos: $uploadedPhotos/$totalPhotos, message: $message)';
}

/// Result container for Craftnote download and import operations.
class CraftnoteImportResult {
  final bool success;
  final String message;
  final ImportReport? report;
  final Object? error;

  const CraftnoteImportResult({
    required this.success,
    required this.message,
    this.report,
    this.error,
  });

  @override
  String toString() =>
      'CraftnoteImportResult(success: $success, message: $message, report: $report)';
}

/// Summary report of offline upload queue processing.
class SyncQueueReport {
  final int processed;
  final int succeeded;
  final int failed;
  final int cleanedUp;
  final List<String> errorMessages;

  const SyncQueueReport({
    required this.processed,
    required this.succeeded,
    required this.failed,
    this.cleanedUp = 0,
    required this.errorMessages,
  });

  bool get hasErrors => failed > 0;
  bool get allSucceeded => processed > 0 && failed == 0;
  bool get hasChanges => succeeded > 0 || cleanedUp > 0;

  @override
  String toString() =>
      'SyncQueueReport(processed: $processed, succeeded: $succeeded, cleanedUp: $cleanedUp, failed: $failed)';
}

/// Orchestrates cross-platform synchronization between WartungsTool SQLite databases
/// (both Master DB and Inspector working DB) and Craftnote cloud projects.
class CraftnoteSyncService {
  static final RegExp _uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  /// In-flight mutex preventing concurrent offline-queue uploads across
  /// overlapping timers, screen reloads, and manual triggers.
  static Future<SyncQueueReport>? _inFlightQueueProcess;

  static const int _maxBackgroundAutoSyncAttempts = 5;

  final CraftnoteApiService apiService;

  /// Optional override for testing online/offline state transitions.
  bool? overrideOnlineStatus;

  CraftnoteSyncService({
    CraftnoteApiService? apiService,
    this.overrideOnlineStatus,
  }) : apiService = apiService ?? CraftnoteApiService();

  /// Checks internet connectivity to Craftnote API servers.
  Future<bool> hasInternetConnection() async {
    if (overrideOnlineStatus != null) {
      return overrideOnlineStatus!;
    }
    // If mock adapter is explicitly active, treat as online
    if (CraftnoteCredentialsService.isMockMode) {
      return true;
    }
    return await apiService.checkInternetConnection();
  }

  static bool _isPermanentClientError(Object error) {
    if (error is CraftnoteApiException) {
      return const {400, 401, 403, 404, 413, 422}.contains(error.statusCode);
    }
    return false;
  }

  static Future<void> _deleteTempFileQuietly(String? filePath) async {
    if (filePath == null || filePath.trim().isEmpty) return;
    try {
      final f = File(filePath);
      if (await f.exists()) {
        await f.delete();
      }
    } catch (_) {}
  }

  static String _formatImportCountSummary(ImportReport report) {
    final asset = report.effectiveAssetType;
    if (asset == 'window') {
      return '${report.newWindowsCount} Fenster neu, ${report.updatedWindowsCount} aktualisiert';
    }
    if (asset == 'rwa') {
      return '${report.newRwaCount} RWA-Anlage(n) neu, ${report.updatedRwaCount} aktualisiert';
    }
    if (asset == 'mixed') {
      final parts = <String>[];
      if (report.newDoorsCount + report.updatedDoorsCount > 0) {
        parts.add(
            '${report.newDoorsCount} Türen neu / ${report.updatedDoorsCount} akt.');
      }
      if (report.newWindowsCount + report.updatedWindowsCount > 0) {
        parts.add(
            '${report.newWindowsCount} Fenster neu / ${report.updatedWindowsCount} akt.');
      }
      if (report.newRwaCount + report.updatedRwaCount > 0) {
        parts.add(
            '${report.newRwaCount} RWA neu / ${report.updatedRwaCount} akt.');
      }
      if (parts.isNotEmpty) return parts.join(', ');
    }
    return '${report.newDoorsCount} Türen neu, ${report.updatedDoorsCount} aktualisiert';
  }

  /// Resolves the standard folders "Wartungslisten" and "Fotomaterial" for a given Craftnote project.
  /// Rethrows authentication/network errors instead of silently falling back to project root.
  Future<CraftnoteProjectStandardFolders> resolveProjectStandardFolders(
    String projectId, {
    List<CraftnoteFile>? preloadedFiles,
  }) async {
    try {
      final files = preloadedFiles ?? await apiService.getProjectFiles(projectId);
      final folders = files.where((f) => f.isFolder).toList();

      final folderMap = {for (final f in folders) f.id: f};
      String buildPath(CraftnoteFile f) {
        final segments = <String>[f.name];
        final visited = <String>{f.id};
        var curr = f;
        while (curr.folderId != null &&
            folderMap.containsKey(curr.folderId) &&
            visited.add(curr.folderId!)) {
          curr = folderMap[curr.folderId]!;
          segments.insert(0, curr.name);
        }
        return segments.join(' / ');
      }

      CraftnoteFile? wartungslistenExact;
      CraftnoteFile? wartungslistenPartial;
      CraftnoteFile? fotomaterialExact;
      CraftnoteFile? fotomaterialPartial;

      for (final f in folders) {
        final lower = f.name.trim().toLowerCase();
        if (lower == 'wartungslisten') {
          wartungslistenExact ??= f;
        } else if (lower.contains('wartungsliste')) {
          wartungslistenPartial ??= f;
        } else if (lower == 'fotomaterial') {
          fotomaterialExact ??= f;
        } else if (lower.contains('fotomaterial') || lower == 'fotos') {
          fotomaterialPartial ??= f;
        }
      }

      final wartungslistenFolder = wartungslistenExact ?? wartungslistenPartial;
      final fotomaterialFolder = fotomaterialExact ?? fotomaterialPartial;

      return CraftnoteProjectStandardFolders(
        wartungslistenFolderId: wartungslistenFolder?.id,
        fotomaterialFolderId: fotomaterialFolder?.id,
        wartungslistenPath: wartungslistenFolder != null
            ? buildPath(wartungslistenFolder)
            : null,
        fotomaterialPath:
            fotomaterialFolder != null ? buildPath(fotomaterialFolder) : null,
      );
    } on CraftnoteApiException {
      rethrow;
    } on SocketException {
      rethrow;
    } on TimeoutException {
      rethrow;
    } on http.ClientException {
      rethrow;
    } catch (e) {
      if (kDebugMode) {
        print('[CraftnoteSyncService] Error resolving standard folders: $e');
      }
      return const CraftnoteProjectStandardFolders();
    }
  }

  /// Extracts inspection photos and uploads only non-existing ones into the Craftnote Fotomaterial folder.
  Future<CraftnotePhotoSyncResult> syncInspectionPhotos({
    required int inspectionId,
    required String craftnoteProjectId,
    String? fotomaterialFolderId,
    bool isManagerMode = true,
    bool? isTestModeOverride,
  }) async {
    final bool effectiveTestMode =
        isTestModeOverride ?? CraftnoteCredentialsService.isTestMode;
    // Safety Sandbox Guard: Redirect to testProjectId if test mode is active
    String targetProjectId = craftnoteProjectId;
    String? effectiveFolderId = fotomaterialFolderId;
    if (effectiveTestMode &&
        craftnoteProjectId != CraftnoteCredentialsService.testProjectId) {
      targetProjectId = CraftnoteCredentialsService.testProjectId;
      // Never reuse a production project's folder ID inside the sandbox project
      final sandboxFolders =
          await resolveProjectStandardFolders(targetProjectId);
      effectiveFolderId = sandboxFolders.fotomaterialFolderId;
    }

    final tempDir = await Directory.systemTemp.createTemp('craftnote_photos_');
    try {
      final photoResult = await PhotoExportService.exportInspectionPhotos(
        inspectionId: inspectionId,
        destinationDir: tempDir.path,
        isManagerMode: isManagerMode,
      );

      if (photoResult.totalPhotos == 0 ||
          photoResult.exportedFileNames.isEmpty) {
        return CraftnotePhotoSyncResult(
          totalFound: 0,
          uploadedCount: 0,
          skippedCount: 0,
          failedCount: photoResult.failedCount,
        );
      }

      // Query existing files in Craftnote project, tracking file sizes so retaken
      // photos with the same deterministic filename but different byte size are uploaded.
      final projectFiles = await apiService.getProjectFiles(targetProjectId);
      final Map<String, Set<int?>> existingSizesByName = {};
      for (final f in projectFiles) {
        if (!f.isFolder &&
            (effectiveFolderId == null || f.folderId == effectiveFolderId)) {
          final key = f.name.toLowerCase().trim();
          existingSizesByName.putIfAbsent(key, () => <int?>{}).add(f.size);
        }
      }

      final List<String> uploaded = [];
      final List<String> skipped = [];

      for (final fileName in photoResult.exportedFileNames) {
        final photoFile = File(p.join(tempDir.path, fileName));
        if (!await photoFile.exists()) continue;

        final lowerName = fileName.toLowerCase().trim();
        final localSize = await photoFile.length();
        final existingSizes = existingSizesByName[lowerName];
        if (existingSizes != null &&
            (existingSizes.contains(localSize) ||
                existingSizes.contains(null))) {
          if (kDebugMode) {
            print(
                '[CraftnoteSyncService] ⏩ Photo "$fileName" already exists in Fotomaterial, skipping upload.');
          }
          skipped.add(fileName);
          continue;
        }

        if (kDebugMode) {
          print(
              '[CraftnoteSyncService] ⬆️ Uploading photo "$fileName" to Fotomaterial...');
        }
        await apiService.uploadFile(
          projectId: targetProjectId,
          file: photoFile,
          fileName: fileName,
          folderId: effectiveFolderId,
        );
        uploaded.add(fileName);
        existingSizesByName
            .putIfAbsent(lowerName, () => <int?>{})
            .add(localSize);
      }

      return CraftnotePhotoSyncResult(
        totalFound: photoResult.totalPhotos,
        uploadedCount: uploaded.length,
        skippedCount: skipped.length,
        failedCount: photoResult.failedCount,
        uploadedFiles: uploaded,
        skippedFiles: skipped,
      );
    } catch (e, stack) {
      AppLogger.error(
        'CraftnoteSync',
        'Fehler beim Synchronisieren der Inspektionsfotos für Auftrag #$inspectionId: $e',
        e,
        stack,
      );
      rethrow;
    } finally {
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
    }
  }

  // ─────────────────────────────────────────────────────────────
  // DESKTOP / MANAGER FLOW
  // ─────────────────────────────────────────────────────────────

  /// Exports an inspection from Master DB, bundles it into a standard SQLite package,
  /// uploads it directly to the designated Craftnote project, and posts a project message.
  Future<CraftnoteSyncResult> exportInspectionFromMasterDb({
    required int inspectionId,
    String? craftnoteProjectId,
    String? targetFolderId,
    String? pdfReportPath,
    bool postChatMessage = false,
    bool syncPhotos = true,
  }) async {
    try {
      final insp = await DatabaseService.getInspectionById(inspectionId);
      if (insp == null) {
        return CraftnoteSyncResult(
          success: false,
          message:
              'Auftrag mit ID $inspectionId wurde nicht in der Master-Datenbank gefunden.',
        );
      }

      String targetProjectId = (craftnoteProjectId ?? '').trim();
      bool wasRedirected = false;

      if (targetProjectId.isEmpty) {
        final jobNum = (insp['jobNumber'] ?? insp['auftragsnummer'] ?? '')
            .toString()
            .trim();
        if (jobNum.isNotEmpty) {
          try {
            final searchResult = await apiService.findProjectWithArchiveCheck(
                orderNumber: jobNum);
            if (searchResult.isArchived) {
              final projName = searchResult.archivedProject?.name ?? jobNum;
              return CraftnoteSyncResult(
                success: false,
                message:
                    'Das Craftnote-Projekt "$projName" (#$jobNum) ist in Craftnote bereits archiviert. Ein Export in archivierte Projekte ist nicht möglich.',
              );
            }
            if (searchResult.activeProject != null) {
              targetProjectId = searchResult.activeProject!.id;
            }
          } catch (e) {
            print(
                '[CraftnoteSyncService] Warning finding project for $jobNum: $e');
          }
        }

        // Fallback: Check if inspection already has a linked craftnoteProjectId
        // (never reuse sandbox testProjectId while in Production Mode)
        final linkedId = insp['craftnoteProjectId']?.toString().trim() ?? '';
        if (targetProjectId.isEmpty &&
            linkedId.isNotEmpty &&
            (CraftnoteCredentialsService.isTestMode ||
                linkedId != CraftnoteCredentialsService.testProjectId)) {
          targetProjectId = linkedId;
        }

        // Fallback for Test Mode:
        if (targetProjectId.isEmpty) {
          if (CraftnoteCredentialsService.isTestMode) {
            targetProjectId = CraftnoteCredentialsService.testProjectId;
          } else {
            return CraftnoteSyncResult(
              success: false,
              message:
                  'Kein passendes aktives Projekt in Craftnote für Auftragsnummer "$jobNum" gefunden.',
            );
          }
        }
      }

      // Safety Sandbox Guard: Redirect to testProjectId if test mode is active
      if (CraftnoteCredentialsService.isTestMode &&
          targetProjectId != CraftnoteCredentialsService.testProjectId) {
        print(
            '[CraftnoteSyncService] 🛡️ TEST MODE GUARD: Redirecting upload from "$targetProjectId" to sandbox test project "${CraftnoteCredentialsService.testProjectId}" (#${CraftnoteCredentialsService.testProjectOrderNumber}) to protect live production data.');
        targetProjectId = CraftnoteCredentialsService.testProjectId;
        wasRedirected = true;
      } else if (!CraftnoteCredentialsService.isTestMode) {
        // In Production Mode: Prevent export into archived projects
        try {
          final targetProj = await apiService.getProjectById(targetProjectId);
          if (targetProj.archived) {
            return CraftnoteSyncResult(
              success: false,
              message:
                  'Das Ziel-Projekt "${targetProj.name}" (#${targetProj.orderNumber}) ist in Craftnote bereits archiviert. Ein Export in archivierte Projekte ist nicht möglich.',
            );
          }
        } catch (_) {}
      }

      // 1. Resolve standard project target folders ("Wartungslisten" and "Fotomaterial")
      final standardFolders =
          await resolveProjectStandardFolders(targetProjectId);
      // Never forward a caller-supplied production folderId into the sandbox test project
      final effectiveWartungslistenId = wasRedirected
          ? standardFolders.wartungslistenFolderId
          : (targetFolderId ?? standardFolders.wartungslistenFolderId);

      // 2. Persist Craftnote project linkage prior to generating the .db package
      // ONLY in Production Mode so Test Mode never corrupts Master DB project bindings.
      if (!CraftnoteCredentialsService.isTestMode &&
          targetProjectId.isNotEmpty) {
        await DatabaseService.setInspectionCraftnoteProjectId(
          inspectionId,
          targetProjectId,
        );
      }

      // 3. Generate package file (.db)
      final packagePath =
          await DatabaseService.exportJobPackage([inspectionId]);
      final packageFile = File(packagePath);
      if (!await packageFile.exists()) {
        return const CraftnoteSyncResult(
          success: false,
          message: 'Export-Paketdatei konnte nicht generiert werden.',
        );
      }

      // 3. Upload SQLite database package into "Wartungslisten"
      final dbUpload = await apiService.uploadFile(
        projectId: targetProjectId,
        file: packageFile,
        fileName: p.basename(packagePath),
        folderId: effectiveWartungslistenId,
      );

      // 4. Upload PDF report if provided
      CraftnoteFile? pdfUpload;
      if (pdfReportPath != null && await File(pdfReportPath).exists()) {
        pdfUpload = await apiService.uploadFile(
          projectId: targetProjectId,
          file: File(pdfReportPath),
          fileName: p.basename(pdfReportPath),
          folderId: effectiveWartungslistenId,
        );
      }

      // 5. Upload inspection photos into "Fotomaterial" with deduplication
      CraftnotePhotoSyncResult photoSync = const CraftnotePhotoSyncResult(
          totalFound: 0, uploadedCount: 0, skippedCount: 0);
      if (syncPhotos) {
        photoSync = await syncInspectionPhotos(
          inspectionId: inspectionId,
          craftnoteProjectId: targetProjectId,
          fotomaterialFolderId: standardFolders.fotomaterialFolderId,
          isManagerMode: true,
        );
      }

      // 6. Optionally post chat notification to project feed
      String? messageWarning;
      if (postChatMessage) {
        try {
          final jobNum =
              insp['jobNumber'] ?? insp['auftragsnummer'] ?? '$inspectionId';
          final client = insp['clientName'] ?? insp['customerName'] ?? '';
          final address = insp['objectAddress'] ?? '';
          final buffer = StringBuffer(
              '📦 [WartungsTool] Neuer Wartungsauftrag übertragen:\n');
          buffer.writeln('• Auftrag: #$jobNum');
          if (client.toString().isNotEmpty) buffer.writeln('• Kunde: $client');
          if (address.toString().isNotEmpty) {
            buffer.writeln('• Objekt: $address');
          }
          buffer.writeln(
              '• Paketdatei: ${p.basename(packagePath)} (${standardFolders.wartungslistenPath ?? "Wartungslisten"})');
          if (pdfUpload != null) buffer.writeln('• PDF-Bericht beigelegt');
          if (photoSync.totalFound > 0) {
            buffer.writeln(
                '• Fotos: ${photoSync.uploadedCount} neu übertragen, ${photoSync.skippedCount} übersprungen (${standardFolders.fotomaterialPath ?? "Fotomaterial"})');
          }

          await apiService.postMessage(
            targetProjectId,
            buffer.toString().trim(),
          );
        } catch (e) {
          messageWarning =
              'Chat-Nachricht konnte nicht gesendet werden (erfordert Craftnote Advanced API: $e)';
          print('[CraftnoteSyncService] ⚠️ $messageWarning');
        }
      }

      // 7. Update Master DB inspection linkage & status (Production Mode only;
      // Test Mode sandbox uploads must never overwrite real production sync state)
      if (!CraftnoteCredentialsService.isTestMode) {
        await DatabaseService.updateInspectionCraftnoteStatus(
          inspectionId,
          projectId: targetProjectId,
          fileId: dbUpload.id,
          syncStatus: 'synced',
          lastSyncTime: DateTime.now().toIso8601String(),
        );
      }

      final buffer =
          StringBuffer('Auftrag erfolgreich nach Craftnote exportiert.\n');
      if (wasRedirected) {
        buffer.writeln(
            '🛡️ [Testumgebung aktiv] Upload wurde sicher in das Sandbox-Testprojekt (#${CraftnoteCredentialsService.testProjectOrderNumber}) geleitet, um Produktivdaten zu schützen.');
      }
      buffer.writeln(
          '• Job-Paket abgelegt in: ${standardFolders.wartungslistenPath ?? "Wartungslisten"}');
      if (photoSync.totalFound > 0) {
        buffer.writeln(
            '• Fotos: ${photoSync.uploadedCount} hochgeladen, ${photoSync.skippedCount} bereits vorhanden (übersprungen) in: ${standardFolders.fotomaterialPath ?? "Fotomaterial"}');
      } else {
        buffer.writeln(
            '• Fotos: Keine Mängelfotos in dieser Inspektion enthalten.');
      }
      if (photoSync.failedCount > 0) {
        buffer.writeln(
            '⚠️ Hinweis: ${photoSync.failedCount} Foto(s) konnten nicht dekodiert/exportiert werden.');
      }
      if (messageWarning != null) {
        buffer.writeln('\n(Hinweis: $messageWarning)');
      }

      AppLogger.info('CraftnoteSync',
          'Erfolgreich nach Craftnote exportiert: Inspektion #$inspectionId -> Projekt $targetProjectId');
      return CraftnoteSyncResult(
        success: true,
        message: buffer.toString().trim(),
        uploadedDbFileId: dbUpload.id,
        uploadedPdfFileId: pdfUpload?.id,
        totalPhotos: photoSync.totalFound,
        uploadedPhotos: photoSync.uploadedCount,
        skippedPhotos: photoSync.skippedCount,
        failedPhotos: photoSync.failedCount,
        wartungslistenFolderId: effectiveWartungslistenId,
        fotomaterialFolderId: standardFolders.fotomaterialFolderId,
      );
    } catch (e, stack) {
      AppLogger.error(
          'CraftnoteSync',
          'Fehler beim Export für Inspektion #$inspectionId nach Craftnote: $e',
          e,
          stack);
      return CraftnoteSyncResult(
        success: false,
        message: 'Fehler beim Export nach Craftnote: $e',
        error: e,
      );
    }
  }

  // ─────────────────────────────────────────────────────────────
  // MOBILE / INSPECTOR IMPORT FLOW
  // ─────────────────────────────────────────────────────────────

  /// Downloads an inspection package (.db) from Craftnote and imports/merges it
  /// into either the local working database (for inspectors) or the Master database (for managers).
  Future<CraftnoteImportResult> downloadAndImportPackage({
    required CraftnoteProject project,
    required CraftnoteFile file,
    bool isManagerMode = false,
  }) async {
    File? downloadedFile;
    try {
      if (!file.isSqliteDatabase && !file.name.toLowerCase().endsWith('.db')) {
        return CraftnoteImportResult(
          success: false,
          message:
              'Die ausgewählte Datei "${file.name}" ist keine SQLite-Paketdatenbank (.db).',
        );
      }

      final tempDir = await getTemporaryDirectory();
      final rawBase = p.basename(file.name.replaceAll('\\', '/'));
      final safeName = rawBase
          .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')
          .replaceAll(RegExp(r'^\.+'), '');
      final effectiveName = safeName.isEmpty ? 'package.db' : safeName;
      final tempPath = p.join(
        tempDir.path,
        'cn_import_${DateTime.now().millisecondsSinceEpoch}_$effectiveName',
      );
      downloadedFile = File(tempPath);

      // Download file from Craftnote
      await apiService.downloadFile(
        file.id,
        tempPath,
      );

      if (!await downloadedFile.exists() ||
          await downloadedFile.length() == 0) {
        return const CraftnoteImportResult(
          success: false,
          message: 'Heruntergeladene Datei ist leer oder existiert nicht.',
        );
      }

      if (isManagerMode) {
        // Merge into Master database
        final report = await DatabaseService.importAndMergePackage(tempPath);

        // Update Craftnote linkage ONLY for non-sandbox projects so Test Mode sandbox
        // imports never poison Master DB with testProjectId bindings.
        if (project.id.trim().isNotEmpty &&
            project.id != CraftnoteCredentialsService.testProjectId) {
          if (report.importedInspectionIds.isNotEmpty) {
            for (final inspId in report.importedInspectionIds) {
              await DatabaseService.updateInspectionCraftnoteStatus(
                inspId,
                projectId: project.id,
                fileId: file.id,
                syncStatus: 'synced',
                lastSyncTime: DateTime.now().toIso8601String(),
              );
            }
          } else {
            final targetOrder = project.orderNumber.trim().toLowerCase();
            if (targetOrder.isNotEmpty) {
              final masterInspections = await DatabaseService.getAllInspections();
              for (final insp in masterInspections) {
                final jobNum =
                    (insp['jobNumber'] ?? insp['auftragsnummer'] ?? '')
                        .toString()
                        .trim()
                        .toLowerCase();
                if (jobNum.isNotEmpty && jobNum == targetOrder) {
                  final inspId = insp['inspectionId'] as int;
                  await DatabaseService.updateInspectionCraftnoteStatus(
                    inspId,
                    projectId: project.id,
                    fileId: file.id,
                    syncStatus: 'synced',
                    lastSyncTime: DateTime.now().toIso8601String(),
                  );
                }
              }
            }
          }
        }

        // Clean up temporary download file
        await _deleteTempFileQuietly(downloadedFile.path);

        return CraftnoteImportResult(
          success: true,
          message:
              'Prüfergebnis erfolgreich aus Craftnote importiert (${_formatImportCountSummary(report)}).',
          report: report,
        );
      } else {
        // Merge into local working database with automatic pre-merge safety backup
        final report = await LocalDatabaseService.importAndMergePackage(
          tempPath,
          createAutoBackup: true,
        );

        // Link ONLY the newly imported inspection(s) to this Craftnote project
        // when it is not the sandbox test project.
        if (project.id.trim().isNotEmpty &&
            project.id != CraftnoteCredentialsService.testProjectId) {
          for (final inspId in report.importedInspectionIds) {
            await LocalDatabaseService.updateInspectionCraftnoteStatus(
              inspId,
              projectId: project.id,
              fileId: file.id,
              syncStatus: 'downloaded',
              lastSyncTime: DateTime.now().toIso8601String(),
            );
          }
        }

        // Clean up temporary download file
        await _deleteTempFileQuietly(downloadedFile.path);

        return CraftnoteImportResult(
          success: true,
          message:
              'Auftrag erfolgreich aus Craftnote importiert (${_formatImportCountSummary(report)}).',
          report: report,
        );
      }
    } catch (e) {
      return CraftnoteImportResult(
        success: false,
        message: 'Fehler beim Importieren aus Craftnote: $e',
        error: e,
      );
    } finally {
      try {
        if (downloadedFile != null && await downloadedFile.exists()) {
          await downloadedFile.delete();
        }
      } catch (_) {}
    }
  }

  /// Lists all SQLite (.db) job packages available in the given project,
  /// prioritizing the "Wartungslisten" folder.
  /// If [mustContainWord] is specified (e.g. 'ergebnis'), only files containing that word are returned.
  /// If [excludeWord] is specified (e.g. 'ergebnis'), files containing that word are excluded.
  Future<List<CraftnoteFile>> getProjectDbPackages(
    String projectId, {
    String? mustContainWord,
    String? excludeWord,
  }) async {
    // Fetch project files ONCE and reuse for folder resolution; propagate API/network
    // errors to callers instead of silently returning [] (which looks like "no files").
    final files = await apiService.getProjectFiles(projectId);
    final standardFolders = await resolveProjectStandardFolders(
      projectId,
      preloadedFiles: files,
    );
    final wordFilter = mustContainWord?.trim().toLowerCase();
    final excludeFilter = excludeWord?.trim().toLowerCase();

    bool matchesFilter(CraftnoteFile f) {
      if (f.isFolder) return false;
      final isDb = f.isSqliteDatabase || f.name.toLowerCase().endsWith('.db');
      if (!isDb) return false;
      if (wordFilter != null && wordFilter.isNotEmpty) {
        if (!f.name.toLowerCase().contains(wordFilter)) return false;
      }
      if (excludeFilter != null && excludeFilter.isNotEmpty) {
        if (f.name.toLowerCase().contains(excludeFilter)) return false;
      }
      return true;
    }

    // 1. First look in Wartungslisten folder
    if (standardFolders.hasWartungslisten) {
      final inWartungslisten = files
          .where((f) =>
              f.folderId == standardFolders.wartungslistenFolderId &&
              matchesFilter(f))
          .toList();

      if (inWartungslisten.isNotEmpty) {
        inWartungslisten.sort((a, b) =>
            (b.creationTimestamp ?? 0).compareTo(a.creationTimestamp ?? 0));
        return inWartungslisten;
      }
    }

    // 2. Fallback: check all non-folder files in project
    final allDbFiles = files.where(matchesFilter).toList();

    allDbFiles.sort((a, b) =>
        (b.creationTimestamp ?? 0).compareTo(a.creationTimestamp ?? 0));
    return allDbFiles;
  }

  /// Discovers the standard SQLite package for a project (looking in Wartungslisten folder first,
  /// then fallback to any .db in the project) and downloads/imports it into local or master DB.
  /// When [isManagerMode] is true, [mustContainWord] defaults to 'ergebnis' to ensure
  /// only inspector-generated result packages are imported.
  Future<CraftnoteImportResult> importProjectJobPackage({
    required CraftnoteProject project,
    CraftnoteFile? preferredFile,
    bool isManagerMode = false,
    String? mustContainWord,
    String? excludeWord,
  }) async {
    try {
      if (project.archived) {
        return CraftnoteImportResult(
          success: false,
          message:
              'Das Craftnote-Projekt "${project.name}" (#${project.orderNumber.isNotEmpty ? project.orderNumber : project.id}) ist bereits archiviert und kann nicht mehr importiert werden.',
        );
      }

      CraftnoteFile? targetPackage = preferredFile;

      if (targetPackage == null) {
        final filterWord =
            mustContainWord ?? (isManagerMode ? 'ergebnis' : null);
        final exclude = excludeWord ?? (isManagerMode ? null : 'ergebnis');
        var packages = await getProjectDbPackages(
          project.id,
          mustContainWord: filterWord,
          excludeWord: exclude,
        );

        CraftnoteProject effectiveProject = project;
        // In Test Mode: The inspector upload was redirected to the sandbox test project.
        // If no package was found in the target project, also check the sandbox test project!
        if (CraftnoteCredentialsService.isTestMode &&
            project.id != CraftnoteCredentialsService.testProjectId &&
            packages.isEmpty) {
          try {
            final testPackages = await getProjectDbPackages(
              CraftnoteCredentialsService.testProjectId,
              mustContainWord: filterWord,
              excludeWord: exclude,
            );
            final matching = testPackages.where((p) {
              final ord = project.orderNumber.trim().toLowerCase();
              return ord.isNotEmpty && p.name.toLowerCase().contains(ord);
            }).toList();
            if (matching.isNotEmpty) {
              packages = matching;
              effectiveProject = await apiService
                  .getProjectById(CraftnoteCredentialsService.testProjectId);
            }
          } catch (_) {}
        }

        if (packages.isEmpty) {
          final typeDesc = isManagerMode
              ? 'Prüfergebnis-Paket (*ergebnis*.db)'
              : 'Wartungspaket (.db)';
          return CraftnoteImportResult(
            success: false,
            message:
                'In Projekt "${project.name}" (#${project.orderNumber.isNotEmpty ? project.orderNumber : project.id}) wurde kein $typeDesc gefunden.',
          );
        }
        targetPackage = packages.first;

        return await downloadAndImportPackage(
          project: effectiveProject,
          file: targetPackage,
          isManagerMode: isManagerMode,
        );
      }

      return await downloadAndImportPackage(
        project: project,
        file: targetPackage,
        isManagerMode: isManagerMode,
      );
    } catch (e) {
      return CraftnoteImportResult(
        success: false,
        message: 'Fehler beim Abrufen des Wartungspakets: $e',
        error: e,
      );
    }
  }

  // ─────────────────────────────────────────────────────────────
  // MOBILE / INSPECTOR RETURN & OFFLINE QUEUE FLOW
  // ─────────────────────────────────────────────────────────────

  /// Completes an inspection in the local database and uploads the result package (.db)
  /// back to Craftnote. If offline, the task is safely persisted in the SQLite offline queue.
  /// The target Craftnote project is automatically resolved by Auftragsnummer (orderNumber).
  /// Under Test Mode, searches run against real data for verification, but file uploads
  /// are securely redirected to the sandbox test project to safeguard production.
  Future<CraftnoteSyncResult> completeAndUploadFromLocalDb({
    required int inspectionId,
    String? craftnoteProjectId,
    String? pdfReportPath,
    bool postChatMessage = true,
  }) async {
    try {
      final insp = await LocalDatabaseService.getInspectionById(inspectionId);
      if (insp == null) {
        return CraftnoteSyncResult(
          success: false,
          message:
              'Auftrag mit ID $inspectionId wurde nicht in der lokalen Datenbank gefunden.',
        );
      }

      final jobNumber =
          (insp['jobNumber']?.toString().trim().isNotEmpty == true)
              ? insp['jobNumber'].toString().trim()
              : (insp['auftragsnummer']?.toString().trim() ?? '');

      if (jobNumber.isEmpty &&
          (craftnoteProjectId == null || craftnoteProjectId.trim().isEmpty) &&
          (insp['craftnoteProjectId'] == null ||
              insp['craftnoteProjectId'].toString().trim().isEmpty)) {
        return const CraftnoteSyncResult(
          success: false,
          message:
              'Keine Auftragsnummer (orderNumber) für diesen Auftrag hinterlegt. Das zugehörige Craftnote-Projekt kann nicht ermittelt werden.',
        );
      }

      // Retrieve assets associated with this inspection based on its assetType
      final assetType =
          (insp['assetType']?.toString() ?? 'door').trim().toLowerCase();
      late final int assetCount;
      late final String assetLabel;
      if (assetType == 'window') {
        final windows =
            await LocalDatabaseService.getWindowsByInspectionId(inspectionId);
        if (windows.isEmpty) {
          return const CraftnoteSyncResult(
            success: false,
            message:
                'Keine Fenster in diesem Auftrag vorhanden. Export abgebrochen.',
          );
        }
        assetCount = windows.length;
        assetLabel = 'Fenster';
      } else if (assetType == 'rwa') {
        final rwas = await LocalDatabaseService.getRwaSystemsByInspectionId(
            inspectionId);
        if (rwas.isEmpty) {
          return const CraftnoteSyncResult(
            success: false,
            message:
                'Keine RWA-Anlagen in diesem Auftrag vorhanden. Export abgebrochen.',
          );
        }
        assetCount = rwas.length;
        assetLabel = 'RWA-Anlage(n)';
      } else {
        final doors =
            await LocalDatabaseService.getDoorsByInspectionId(inspectionId);
        final doorIds = doors.map((d) => d.id).whereType<int>().toList();
        if (doorIds.isEmpty) {
          return const CraftnoteSyncResult(
            success: false,
            message:
                'Keine Türen in diesem Auftrag vorhanden. Export abgebrochen.',
          );
        }
        assetCount = doorIds.length;
        assetLabel = 'Tür(en)';
      }

      // Generate selective job package (supports Doors, Windows, and RWA)
      final docDir = await getApplicationDocumentsDirectory();
      final fileName = FileExportHelper.buildPackageFileName(
        jobNumber:
            jobNumber.isNotEmpty ? jobNumber : insp['jobNumber']?.toString(),
        projectNumber: insp['projectNumber']?.toString(),
        objectAddress:
            insp['objectAddress']?.toString() ?? insp['clientName']?.toString(),
        buildingSection: insp['buildingSection']?.toString(),
        packageType: 'paket_ergebnis',
      );
      final exportPackagePath = p.join(docDir.path, fileName);
      await LocalDatabaseService.exportSelectiveInspectionsPackage(
        [inspectionId],
        exportPackagePath,
      );

      final isOnline = await hasInternetConnection();

      // ─────────────────────────────────────────────────────────────
      // OFFLINE HANDLING: Enqueue in SQLite offline queue
      // ─────────────────────────────────────────────────────────────
      if (!isOnline) {
        final bool isTest = CraftnoteCredentialsService.isTestMode;
        final explicitProjId = (craftnoteProjectId ?? '').trim();
        final existingLinkedId =
            insp['craftnoteProjectId']?.toString().trim() ?? '';
        final targetProj = isTest
            ? CraftnoteCredentialsService.testProjectId
            : (explicitProjId.isNotEmpty &&
                    explicitProjId != CraftnoteCredentialsService.testProjectId
                ? explicitProjId
                : ((existingLinkedId.isNotEmpty &&
                        existingLinkedId !=
                            CraftnoteCredentialsService.testProjectId)
                    ? existingLinkedId
                    : jobNumber));

        final queueItem = CraftnoteUploadQueueItem(
          inspectionId: inspectionId,
          craftnoteProjectId: targetProj,
          packageFilePath: exportPackagePath,
          pdfFilePath:
              (pdfReportPath != null && await File(pdfReportPath).exists())
                  ? pdfReportPath
                  : null,
          queuedAt: DateTime.now().toIso8601String(),
          isTestMode: isTest,
        );
        final queueId =
            await LocalDatabaseService.enqueueCraftnoteUpload(queueItem);
        if (!isTest) {
          await LocalDatabaseService.updateInspectionCraftnoteStatus(
            inspectionId,
            syncStatus: 'queued',
          );
        }

        AppLogger.info('CraftnoteSync',
            'Offline-Modus: Auftrag $jobNumber (#$inspectionId) in Offline-Warteschlange eingereiht.');
        return CraftnoteSyncResult(
          success: true,
          isQueuedOffline: true,
          queueId: queueId,
          message: 'Offline-Modus: Keine Internetverbindung verfügbar.\n'
              'Der Auftrag ($jobNumber) wurde sicher in die Offline-Warteschlange eingereiht und wird automatisch hochgeladen, sobald eine Verbindung besteht.',
        );
      }

      // ─────────────────────────────────────────────────────────────
      // ONLINE HANDLING: Find Project automatically via Auftragsnummer
      // ─────────────────────────────────────────────────────────────
      CraftnoteProject? matchedProject;
      bool projectFoundInSearch = false;

      final explicitProjId = (craftnoteProjectId ?? '').trim();
      if (explicitProjId.isNotEmpty &&
          (!CraftnoteCredentialsService.isTestMode ||
              explicitProjId == CraftnoteCredentialsService.testProjectId)) {
        try {
          matchedProject = await apiService.getProjectById(explicitProjId);
          projectFoundInSearch = true;
        } catch (_) {}
      }

      if (matchedProject == null && jobNumber.isNotEmpty) {
        try {
          final searchResult = await apiService.findProjectWithArchiveCheck(
              orderNumber: jobNumber);
          if (searchResult.isArchived) {
            final projName = searchResult.archivedProject?.name ?? jobNumber;
            return CraftnoteSyncResult(
              success: false,
              message:
                  'Das Craftnote-Projekt "$projName" (#$jobNumber) ist bereits archiviert und kann nicht mehr aktualisiert oder hochgeladen werden.\nBitte aktivieren Sie das Projekt in Craftnote, falls es erneut bearbeitet werden soll.',
            );
          }
          if (searchResult.activeProject != null) {
            matchedProject = searchResult.activeProject;
            projectFoundInSearch = true;
          }
        } catch (e) {
          print(
              '[CraftnoteSyncService] Warning finding project for $jobNumber: $e');
        }
      }

      // Fallback: If not found by jobNumber, check if craftnoteProjectId was already linked
      // (never reuse sandbox testProjectId while in Production Mode)
      final linkedProjId =
          insp['craftnoteProjectId']?.toString().trim() ?? '';
      if (matchedProject == null &&
          linkedProjId.isNotEmpty &&
          (CraftnoteCredentialsService.isTestMode ||
              linkedProjId != CraftnoteCredentialsService.testProjectId)) {
        try {
          matchedProject = await apiService.getProjectById(linkedProjId);
        } catch (_) {}
      }

      if (matchedProject != null && matchedProject.archived) {
        return CraftnoteSyncResult(
          success: false,
          message:
              'Das Craftnote-Projekt "${matchedProject.name}" (#$jobNumber) ist bereits archiviert und kann nicht mehr aktualisiert oder hochgeladen werden.\nBitte aktivieren Sie das Projekt in Craftnote, falls es erneut bearbeitet werden soll.',
        );
      }

      // Fallback for Test Mode: Fallback to sandbox test project
      if (matchedProject == null) {
        if (CraftnoteCredentialsService.isTestMode) {
          try {
            final testResults = await apiService.findProjects(
                orderNumber:
                    CraftnoteCredentialsService.testProjectOrderNumber);
            if (testResults.isNotEmpty) {
              matchedProject = testResults.first;
            } else {
              matchedProject = await apiService
                  .getProjectById(CraftnoteCredentialsService.testProjectId);
            }
          } catch (_) {
            matchedProject = const CraftnoteProject(
              id: CraftnoteCredentialsService.testProjectId,
              name: CraftnoteCredentialsService.testProjectName,
              orderNumber: CraftnoteCredentialsService.testProjectOrderNumber,
            );
          }
        } else {
          // In production mode, we cannot upload if project is not found
          return CraftnoteSyncResult(
            success: false,
            message:
                'Kein passendes Projekt in Craftnote für Auftragsnummer "$jobNumber" gefunden. Bitte prüfen Sie die Auftragsnummer.',
          );
        }
      }

      // Safety Sandbox Guard: Redirect to testProjectId if test mode is active
      String targetProjectId = matchedProject.id;
      bool wasRedirected = false;
      if (CraftnoteCredentialsService.isTestMode &&
          targetProjectId != CraftnoteCredentialsService.testProjectId) {
        print(
            '[CraftnoteSyncService] 🛡️ TEST MODE GUARD (Inspector): Redirecting upload from "$targetProjectId" to sandbox test project "${CraftnoteCredentialsService.testProjectId}" (#${CraftnoteCredentialsService.testProjectOrderNumber}) to protect live production data.');
        targetProjectId = CraftnoteCredentialsService.testProjectId;
        wasRedirected = true;
      }

      // Resolve standard project target folders ("Wartungslisten" and "Fotomaterial")
      final standardFolders =
          await resolveProjectStandardFolders(targetProjectId);
      final effectiveWartungslistenId = standardFolders.wartungslistenFolderId;
      final effectiveFotomaterialId = standardFolders.fotomaterialFolderId;

      // Attempt online upload
      final bool capturedTestMode = CraftnoteCredentialsService.isTestMode;
      try {
        // 1. Upload SQLite package (.db) into "Wartungslisten"
        final dbUpload = await apiService.uploadFile(
          projectId: targetProjectId,
          file: File(exportPackagePath),
          fileName: p.basename(exportPackagePath),
          folderId: effectiveWartungslistenId,
        );

        // 2. Upload defect photos into "Fotomaterial" with deduplication
        final photoSync = await syncInspectionPhotos(
          inspectionId: inspectionId,
          craftnoteProjectId: targetProjectId,
          fotomaterialFolderId: effectiveFotomaterialId,
          isManagerMode: false,
          isTestModeOverride: capturedTestMode,
        );

        // 3. Upload optional PDF report
        CraftnoteFile? pdfUpload;
        if (pdfReportPath != null && await File(pdfReportPath).exists()) {
          pdfUpload = await apiService.uploadFile(
            projectId: targetProjectId,
            file: File(pdfReportPath),
            fileName: p.basename(pdfReportPath),
            folderId: effectiveWartungslistenId,
          );
        }

        // 4. Optionally post chat message
        if (postChatMessage) {
          try {
            final inspector = insp['inspectorName'] ?? 'Techniker';
            final buffer = StringBuffer(
                '✅ [WartungsTool] Wartungsergebnis hochgeladen von $inspector:\n');
            buffer.writeln(
                '• Auftrag: #${matchedProject.orderNumber.isNotEmpty ? matchedProject.orderNumber : jobNumber}');
            buffer.writeln('• $assetCount $assetLabel geprüft');
            buffer.writeln(
                '• Ergebnis-Paket: ${p.basename(exportPackagePath)} (${standardFolders.wartungslistenPath ?? "Wartungslisten"})');
            if (pdfUpload != null) buffer.writeln('• PDF-Prüfbericht angehängt');
            if (photoSync.totalFound > 0) {
              buffer.writeln(
                  '• Mängelfotos: ${photoSync.uploadedCount} neu übertragen, ${photoSync.skippedCount} übersprungen (${standardFolders.fotomaterialPath ?? "Fotomaterial"})');
            }

            await apiService.postMessage(
              targetProjectId,
              buffer.toString().trim(),
            );
          } catch (_) {}
        }

        // Clean up temporary package file after successful direct upload
        await _deleteTempFileQuietly(exportPackagePath);

        // 5. Update local database sync status and clear obsolete offline queue entries
        // ONLY in Production Mode so sandbox Test Mode uploads never overwrite real
        // project bindings or delete pending production uploads.
        if (!capturedTestMode) {
          await LocalDatabaseService.updateInspectionCraftnoteStatus(
            inspectionId,
            projectId: targetProjectId,
            fileId: dbUpload.id,
            syncStatus: 'synced',
            lastSyncTime: DateTime.now().toIso8601String(),
          );
          final clearedQueueItems = await LocalDatabaseService
              .deleteCraftnoteUploadQueueItemsByInspectionId(
            inspectionId,
            isTestMode: false,
          );
          if (clearedQueueItems > 0) {
            AppLogger.info('CraftnoteSync',
                'Offline-Warteschlange: $clearedQueueItems veraltete(r) Eintrag/Einträge für Auftrag $jobNumber (#$inspectionId) nach erfolgreichem Direkt-Upload entfernt.');
          }
        } else {
          await LocalDatabaseService
              .deleteCraftnoteUploadQueueItemsByInspectionId(
            inspectionId,
            isTestMode: true,
          );
        }

        // 6. Build inspector feedback confirmation message
        final buffer = StringBuffer(
            'Wartungsauftrag erfolgreich zu Craftnote exportiert!\n\n');
        buffer.writeln(
            '• Projekt: ${matchedProject.name} (#${matchedProject.orderNumber.isNotEmpty ? matchedProject.orderNumber : jobNumber})');
        if (wasRedirected) {
          buffer.writeln(
              '🛡️ [Testmodus aktiv]: Uploads wurden sicher in das Sandbox-Testprojekt (#${CraftnoteCredentialsService.testProjectOrderNumber}) übertragen, um Produktivdaten zu schützen.');
        } else if (!projectFoundInSearch && capturedTestMode) {
          buffer.writeln(
              '🛡️ [Testmodus aktiv]: Auftragsnummer nicht in Craftnote gefunden; Fallback auf Sandbox-Testprojekt (#${CraftnoteCredentialsService.testProjectOrderNumber}).');
        }
        buffer.writeln(
            '• Paketdatei: ${p.basename(exportPackagePath)} in "${standardFolders.wartungslistenPath ?? "Wartungslisten"}"');
        if (photoSync.totalFound > 0) {
          buffer.writeln(
              '• Fotos: ${photoSync.uploadedCount} neu hochgeladen, ${photoSync.skippedCount} bereits vorhanden (übersprungen) in "${standardFolders.fotomaterialPath ?? "Fotomaterial"}"');
        } else {
          buffer.writeln(
              '• Fotos: Keine Mängelfotos in diesem Auftrag vorhanden.');
        }
        if (photoSync.failedCount > 0) {
          buffer.writeln(
              '⚠️ Hinweis: ${photoSync.failedCount} Foto(s) konnten nicht dekodiert/exportiert werden.');
        }

        AppLogger.info('CraftnoteSync',
            'Techniker: Auftrag $jobNumber (#$inspectionId) erfolgreich nach Craftnote übertragen.');
        return CraftnoteSyncResult(
          success: true,
          isQueuedOffline: false,
          uploadedDbFileId: dbUpload.id,
          uploadedPdfFileId: pdfUpload?.id,
          totalPhotos: photoSync.totalFound,
          uploadedPhotos: photoSync.uploadedCount,
          skippedPhotos: photoSync.skippedCount,
          failedPhotos: photoSync.failedCount,
          wartungslistenFolderId: effectiveWartungslistenId,
          fotomaterialFolderId: effectiveFotomaterialId,
          message: buffer.toString().trim(),
        );
      } catch (uploadError) {
        // Permanent 4xx API errors (400/401/403/404/413/422) will never succeed on retry:
        // do NOT enqueue them into the offline queue — report failure directly.
        if (_isPermanentClientError(uploadError)) {
          await _deleteTempFileQuietly(exportPackagePath);
          AppLogger.error('CraftnoteSync',
              'Techniker: Dauerhafter Craftnote-API-Fehler ($uploadError) bei Auftrag $jobNumber (#$inspectionId) — nicht in Offline-Queue eingereiht.');
          return CraftnoteSyncResult(
            success: false,
            isQueuedOffline: false,
            message:
                'Craftnote-Upload fehlgeschlagen (API-Fehler): $uploadError',
            error: uploadError,
          );
        }

        AppLogger.warn('CraftnoteSync',
            'Techniker: Upload-Verbindung unterbrochen ($uploadError), Auftrag $jobNumber (#$inspectionId) wird in Offline-Queue gespeichert.');
        // Fallback to offline queue if upload fails transiently
        final queueItem = CraftnoteUploadQueueItem(
          inspectionId: inspectionId,
          craftnoteProjectId: targetProjectId,
          packageFilePath: exportPackagePath,
          pdfFilePath:
              (pdfReportPath != null && await File(pdfReportPath).exists())
                  ? pdfReportPath
                  : null,
          queuedAt: DateTime.now().toIso8601String(),
          lastError: uploadError.toString(),
          isTestMode: capturedTestMode,
        );
        final queueId =
            await LocalDatabaseService.enqueueCraftnoteUpload(queueItem);
        if (!capturedTestMode) {
          await LocalDatabaseService.updateInspectionCraftnoteStatus(
            inspectionId,
            syncStatus: 'queued',
          );
        }

        return CraftnoteSyncResult(
          success: true,
          isQueuedOffline: true,
          queueId: queueId,
          message: 'Verbindungsabbruch während der Übertragung: $uploadError\n'
              'Der Auftrag ($jobNumber) wurde sicher in die Offline-Warteschlange eingereiht.',
          error: uploadError,
        );
      }
    } catch (e, stack) {
      AppLogger.error(
          'CraftnoteSync',
          'Techniker: Schwerwiegender Fehler beim Exportieren von Auftrag #$inspectionId: $e',
          e,
          stack);
      return CraftnoteSyncResult(
        success: false,
        message: 'Fehler beim Abschließen der Inspektion: $e',
        error: e,
      );
    }
  }

  // ─────────────────────────────────────────────────────────────
  // BACKGROUND SYNC / QUEUE PROCESSOR
  // ─────────────────────────────────────────────────────────────

  /// Processes all pending upload tasks currently in the SQLite offline queue.
  /// Automatically called on app start, reconnect, or manual trigger.
  /// Uses a static in-flight mutex to guarantee single-flight execution.
  Future<SyncQueueReport> processPendingUploadQueue({
    bool isBackgroundAutoSync = false,
  }) {
    if (_inFlightQueueProcess != null) {
      return _inFlightQueueProcess!;
    }
    final future = _processPendingUploadQueueInternal(
      isBackgroundAutoSync: isBackgroundAutoSync,
    );
    _inFlightQueueProcess = future;
    return future.whenComplete(() {
      if (identical(_inFlightQueueProcess, future)) {
        _inFlightQueueProcess = null;
      }
    });
  }

  Future<SyncQueueReport> _processPendingUploadQueueInternal({
    bool isBackgroundAutoSync = false,
  }) async {
    final isOnline = await hasInternetConnection();
    if (!isOnline) {
      return const SyncQueueReport(
        processed: 0,
        succeeded: 0,
        failed: 0,
        errorMessages: ['Keine Internetverbindung verfügbar.'],
      );
    }

    final pendingItems =
        await LocalDatabaseService.getPendingCraftnoteUploads();
    if (pendingItems.isEmpty) {
      return const SyncQueueReport(
        processed: 0,
        succeeded: 0,
        failed: 0,
        errorMessages: [],
      );
    }

    int succeeded = 0;
    int failed = 0;
    int cleanedUp = 0;
    final errorMessages = <String>[];
    final bool activeIsTestMode = CraftnoteCredentialsService.isTestMode;

    for (final item in pendingItems) {
      final bool itemIsTestMode = item.isTestMode ||
          item.craftnoteProjectId.trim() ==
              CraftnoteCredentialsService.testProjectId;

      // Strict Test/Production Isolation: never redirect a Production-queued job
      // into the Sandbox or upload a Test-queued job while in Production Mode.
      if (itemIsTestMode != activeIsTestMode) {
        AppLogger.info(
          'CraftnoteSync',
          'Offline-Warteschlange: Eintrag #${item.id} (${itemIsTestMode ? "Testmodus" : "Produktivmodus"}) übersprungen, da aktuell ${activeIsTestMode ? "Testmodus" : "Produktivmodus"} aktiv ist.',
        );
        continue;
      }

      // Stop background 30s auto-sync from retrying permanently failing entries forever
      if (isBackgroundAutoSync &&
          item.attempts >= _maxBackgroundAutoSyncAttempts) {
        continue;
      }

      Map<String, dynamic>? localInsp;
      if (item.inspectionId != null) {
        localInsp =
            await LocalDatabaseService.getInspectionById(item.inspectionId!);
        // Self-healing cleanup: If the inspection was already synced online
        // at or after the time this queue entry was created, remove the stale entry.
        if (!itemIsTestMode &&
            localInsp != null &&
            localInsp['craftnoteSyncStatus']?.toString() == 'synced') {
          final lastSyncRaw =
              localInsp['craftnoteLastSyncTime']?.toString().trim() ?? '';
          final lastSyncDt = DateTime.tryParse(lastSyncRaw);
          final queuedDt = DateTime.tryParse(item.queuedAt.trim());
          if (lastSyncDt != null &&
              (queuedDt == null || !lastSyncDt.isBefore(queuedDt))) {
            await LocalDatabaseService.deleteCraftnoteUploadQueueItem(item.id!);
            await _deleteTempFileQuietly(item.packageFilePath);
            cleanedUp++;
            AppLogger.info('CraftnoteSync',
                'Offline-Warteschlange: Veralteter Eintrag #${item.id} für Auftrag #${item.inspectionId} (${item.craftnoteProjectId}) bereinigt, da bereits am $lastSyncRaw erfolgreich übertragen.');
            continue;
          }
        }
      }

      // Refresh the .db snapshot from current Local DB before uploading so any
      // edits made while offline after queueing stay in sync with live photos.
      if (item.inspectionId != null && localInsp != null) {
        try {
          await LocalDatabaseService.exportSelectiveInspectionsPackage(
            [item.inspectionId!],
            item.packageFilePath,
          );
        } catch (refreshErr) {
          AppLogger.warn('CraftnoteSync',
              'Offline-Warteschlange: Konnte Paket-Snapshot für Auftrag #${item.inspectionId} nicht aktualisieren ($refreshErr), verwende bestehenden Snapshot.');
        }
      }

      final pkgFile = File(item.packageFilePath);
      if (!await pkgFile.exists()) {
        failed++;
        final err =
            'Paketdatei ${item.packageFilePath} nicht mehr auf dem Gerät vorhanden.';
        errorMessages.add(err);
        AppLogger.warn('CraftnoteSync',
            'Offline-Warteschlange: $err (Eintrag #${item.id}, Auftrag #${item.inspectionId ?? "?"})');
        await LocalDatabaseService.incrementCraftnoteUploadAttempt(item.id!,
            error: err);
        continue;
      }

      try {
        // Determine target project UUID, resolving orderNumber if needed
        String targetProjectId = item.craftnoteProjectId.trim();
        if (itemIsTestMode) {
          targetProjectId = CraftnoteCredentialsService.testProjectId;
        } else if (!_uuidRegex.hasMatch(targetProjectId)) {
          final linkedId =
              localInsp?['craftnoteProjectId']?.toString().trim() ?? '';
          if (_uuidRegex.hasMatch(linkedId) &&
              linkedId != CraftnoteCredentialsService.testProjectId) {
            targetProjectId = linkedId;
          } else {
            final lookupOrderNumber = targetProjectId.isNotEmpty
                ? targetProjectId
                : (localInsp?['jobNumber'] ??
                        localInsp?['auftragsnummer'] ??
                        '')
                    .toString()
                    .trim();

            if (lookupOrderNumber.isEmpty) {
              throw Exception(
                  'Keine Craftnote-Projekt-ID oder Auftragsnummer für Warteschlangeneintrag #${item.id} hinterlegt.');
            }

            final searchResult = await apiService.findProjectWithArchiveCheck(
              orderNumber: lookupOrderNumber,
            );

            if (searchResult.isArchived) {
              final projName =
                  searchResult.archivedProject?.name ?? lookupOrderNumber;
              throw Exception(
                  'Das Craftnote-Projekt "$projName" (#$lookupOrderNumber) ist bereits archiviert und kann nicht mehr aktualisiert werden.');
            }

            if (searchResult.activeProject != null) {
              targetProjectId = searchResult.activeProject!.id;
              AppLogger.info('CraftnoteSync',
                  'Offline-Warteschlange: Auftragsnummer "$lookupOrderNumber" zu Craftnote-Projekt-ID "$targetProjectId" aufgelöst.');
            } else if (!CraftnoteCredentialsService.isMockMode) {
              throw Exception(
                  'Kein passendes aktives Projekt in Craftnote für Auftragsnummer "$lookupOrderNumber" gefunden.');
            }
          }
        }

        // Production Mode archive check even for pre-linked UUID project targets
        if (!itemIsTestMode && _uuidRegex.hasMatch(targetProjectId)) {
          final targetProj = await apiService.getProjectById(targetProjectId);
          if (targetProj.archived) {
            throw Exception(
                'Das Craftnote-Projekt "${targetProj.name}" (#${targetProj.orderNumber}) ist bereits archiviert und kann nicht mehr aktualisiert werden.');
          }
        }

        // Resolve standard folders ("Wartungslisten" and "Fotomaterial")
        final standardFolders =
            await resolveProjectStandardFolders(targetProjectId);

        // Upload .db package to Wartungslisten folder
        final dbUpload = await apiService.uploadFile(
          projectId: targetProjectId,
          file: pkgFile,
          fileName: p.basename(item.packageFilePath),
          folderId: standardFolders.wartungslistenFolderId,
        );

        // Upload PDF if present
        if (item.pdfFilePath != null &&
            await File(item.pdfFilePath!).exists()) {
          await apiService.uploadFile(
            projectId: targetProjectId,
            file: File(item.pdfFilePath!),
            fileName: p.basename(item.pdfFilePath!),
            folderId: standardFolders.wartungslistenFolderId,
          );
        }

        // Upload defect photos to Fotomaterial if inspection still exists locally
        if (item.inspectionId != null && localInsp != null) {
          await syncInspectionPhotos(
            inspectionId: item.inspectionId!,
            craftnoteProjectId: targetProjectId,
            fotomaterialFolderId: standardFolders.fotomaterialFolderId,
            isManagerMode: false,
            isTestModeOverride: itemIsTestMode,
          );
        }

        try {
          await apiService.postMessage(
            targetProjectId,
            '🔄 [WartungsTool] Nachträgliche Synchronisierung aus Offline-Warteschlange erfolgreich abgeschlossen (${p.basename(item.packageFilePath)}).',
          );
        } catch (_) {}

        await LocalDatabaseService.deleteCraftnoteUploadQueueItem(item.id!);
        await _deleteTempFileQuietly(item.packageFilePath);

        if (!itemIsTestMode && item.inspectionId != null) {
          await LocalDatabaseService.updateInspectionCraftnoteStatus(
            item.inspectionId!,
            fileId: dbUpload.id,
            projectId: targetProjectId,
            syncStatus: 'synced',
            lastSyncTime: DateTime.now().toIso8601String(),
          );
        }

        AppLogger.info('CraftnoteSync',
            'Offline-Warteschlange: Auftrag #${item.inspectionId ?? "?"} erfolgreich nach Craftnote übertragen (Projekt: $targetProjectId).');
        succeeded++;
      } catch (e, stack) {
        failed++;
        errorMessages.add(
            'Fehler bei Upload für Projekt ${item.craftnoteProjectId}: $e');
        AppLogger.error(
          'CraftnoteSync',
          'Offline-Warteschlange: Fehler bei Upload für Projekt ${item.craftnoteProjectId} (Auftrag #${item.inspectionId ?? "?"}): $e',
          e,
          stack,
        );
        await LocalDatabaseService.incrementCraftnoteUploadAttempt(item.id!,
            error: e.toString());
      }
    }

    return SyncQueueReport(
      processed: succeeded + failed + cleanedUp,
      succeeded: succeeded,
      failed: failed,
      cleanedUp: cleanedUp,
      errorMessages: errorMessages,
    );
  }
}
