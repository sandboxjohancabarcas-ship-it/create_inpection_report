import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/utils/date_format_helper.dart';
import 'package:wartungstool/utils/error_status_helper.dart';
import 'package:wartungstool/utils/photo_name_helper.dart';

class PhotoExportResult {
  final int totalPhotos;
  final String outputDirectory;
  final List<String> exportedFileNames;
  final int failedCount;

  const PhotoExportResult({
    required this.totalPhotos,
    required this.outputDirectory,
    required this.exportedFileNames,
    this.failedCount = 0,
  });
}

class PhotoExportService {
  /// Splits a comma-separated attachment string into individual photo entries
  /// WITHOUT splitting `data:image/...;base64,<payload>` at its internal comma.
  /// Also handles optional `timestamp#data:image/...;base64,<payload>` prefixes.
  static List<String> splitAttachmentEntries(String rawAttachments) =>
      PhotoNameHelper.splitAttachmentEntries(rawAttachments);

  /// Default export directory for photos.
  static Future<String> getDefaultExportDirectory({String? subFolder}) async {
    Directory? baseDir;
    try {
      baseDir = await getDownloadsDirectory();
    } catch (_) {}
    baseDir ??= await getApplicationDocumentsDirectory();

    String targetPath = p.join(baseDir.path, 'WartungsTool_Exports');
    if (subFolder != null && subFolder.isNotEmpty) {
      final safeFolder = PhotoNameHelper.sanitizeForFilename(subFolder);
      targetPath = p.join(targetPath, safeFolder);
    }

    final dir = Directory(targetPath);
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir.path;
  }

  /// Exports all photos associated with a specific inspection ID.
  ///
  /// Photos are named using the standardized format:
  /// [door alias]_Fehler_[error code]_[index].jpg
  ///
  /// If [destinationDir] is provided, photos are saved there; otherwise a folder in the
  /// default export directory is created (e.g. `Fotos_[jobNumber]_[timestamp]`).
  static Future<PhotoExportResult> exportInspectionPhotos({
    required int inspectionId,
    String? destinationDir,
    bool isManagerMode = true,
  }) async {
    // 1. Fetch inspection metadata
    final inspection = isManagerMode
        ? await DatabaseService.getInspectionById(inspectionId)
        : await LocalDatabaseService.getInspectionById(inspectionId);

    if (inspection == null) {
      throw StateError('Inspektion #$inspectionId wurde nicht gefunden.');
    }

    final jobStr =
        inspection['jobNumber']?.toString().trim().isNotEmpty == true
            ? inspection['jobNumber'].toString().trim()
            : 'Auftrag_$inspectionId';
    final safeJob = PhotoNameHelper.sanitizeForFilename(jobStr);
    final DateTime fallbackPhotoTimestamp =
        DateFormatHelper.tryParseFlexible(inspection['date']) ??
            DateTime(2000, 1, 1);

    final assetType =
        (inspection['assetType']?.toString() ?? 'door').trim().toLowerCase();
    final isWindow = assetType == 'window';
    final isRwa = assetType == 'rwa' ||
        assetType == 'rwa-anlage' ||
        assetType.contains('smoke') ||
        assetType.contains('rauch');

    // 2. Prepare target directory
    final String targetDir;
    if (destinationDir != null && destinationDir.trim().isNotEmpty) {
      targetDir = destinationDir.trim();
      final dir = Directory(targetDir);
      if (!dir.existsSync()) dir.createSync(recursive: true);
    } else {
      final now = DateTime.now();
      final dateStr =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final timeStr =
          '${now.hour.toString().padLeft(2, '0')}-${now.minute.toString().padLeft(2, '0')}-${now.second.toString().padLeft(2, '0')}';
      final timestamp = '${dateStr}_$timeStr';
      targetDir = await getDefaultExportDirectory(
          subFolder: 'Fotos_${safeJob}_$timestamp');
    }

    final List<String> exportedFiles = [];
    final Set<String> exportedFilesLower = {};
    int photoCounter = 0;
    int failedCount = 0;

    bool _isPngBytes(List<int> bytes) =>
        bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47;

    Future<void> savePhotoBytes({
      required String rawData,
      required String baseFileName,
    }) async {
      final safeBaseRaw = PhotoNameHelper.sanitizeForFilename(baseFileName);
      final safeBase = safeBaseRaw.isNotEmpty ? safeBaseRaw : 'photo.jpg';

      try {
        List<int>? bytes;
        var trimmed = rawData.trim();
        // Strip optional timestamp# prefix before checking if payload is a file path
        final hashIdx = trimmed.indexOf('#');
        if (hashIdx >= 0 && hashIdx < 32) {
          final prefix = trimmed.substring(0, hashIdx);
          if (RegExp(r'^[0-9_\-T:.]+$').hasMatch(prefix)) {
            trimmed = trimmed.substring(hashIdx + 1).trim();
          }
        }
        final bool looksLikeFilePath =
            !trimmed.toLowerCase().startsWith('data:') &&
                trimmed.length < 512 &&
                !trimmed.contains('\n');
        if (looksLikeFilePath && await File(trimmed).exists()) {
          bytes = await File(trimmed).readAsBytes();
        } else {
          bytes = ErrorStatusHelper.tryDecodePhotoBase64(trimmed);
        }

        if (bytes != null && bytes.isNotEmpty) {
          String effectiveBase = safeBase;
          if (_isPngBytes(bytes) &&
              effectiveBase.toLowerCase().endsWith('.jpg')) {
            effectiveBase =
                '${effectiveBase.substring(0, effectiveBase.length - 4)}.png';
          }
          final ext = p.extension(effectiveBase).isNotEmpty
              ? p.extension(effectiveBase)
              : '.jpg';
          final baseNoExt = p.extension(effectiveBase).isNotEmpty
              ? effectiveBase.substring(0, effectiveBase.length - ext.length)
              : effectiveBase;
          String uniqueFileName = '$baseNoExt$ext';
          int duplicateCounter = 1;
          while (exportedFilesLower.contains(uniqueFileName.toLowerCase()) ||
              File(p.join(targetDir, uniqueFileName)).existsSync()) {
            uniqueFileName = '${baseNoExt}_$duplicateCounter$ext';
            duplicateCounter++;
          }

          final filePath = p.join(targetDir, uniqueFileName);
          final file = File(filePath);
          await file.writeAsBytes(bytes);
          exportedFiles.add(uniqueFileName);
          exportedFilesLower.add(uniqueFileName.toLowerCase());
          photoCounter++;
        } else {
          failedCount++;
        }
      } catch (e) {
        failedCount++;
        print('[PhotoExportService] Error saving photo "$safeBase": $e');
      }
    }

    if (isRwa) {
      final List<RwaSystem> rwaSystems = isManagerMode
          ? await DatabaseService.getRwaSystemsByInspectionId(inspectionId)
          : await LocalDatabaseService.getRwaSystemsByInspectionId(
              inspectionId);
      final Map<int, RwaSystem> rwaMap = {
        for (final r in rwaSystems)
          if (r.id != null) r.id!: r,
      };

      final junctions = isManagerMode
          ? await DatabaseService.getInspectionRwasByInspectionId(inspectionId)
          : await LocalDatabaseService.getInspectionRwasByInspectionId(
              inspectionId);

      for (final j in junctions) {
        final jId = j['id'] as int?;
        final rwaId = j['rwaSystemId'] as int?;
        final rwa = rwaId != null ? rwaMap[rwaId] : null;
        final resolvedAlias = (rwa?.systemAlias?.trim().isNotEmpty == true)
            ? rwa!.systemAlias!.trim()
            : (rwa?.provisionalAlias?.trim().isNotEmpty == true
                ? rwa!.provisionalAlias!.trim()
                : 'RWA_${rwaId ?? jId ?? 0}');

        // General RWA junction photos (if present)
        final rawRwaAttachments = (j['attachments'] ?? '').toString();
        if (rawRwaAttachments.trim().isNotEmpty) {
          final rwaPhotos = splitAttachmentEntries(rawRwaAttachments);
          for (int i = 0; i < rwaPhotos.length; i++) {
            final photoEntry = rwaPhotos[i];
            String? entryTimestamp;
            String rawData = photoEntry;
            if (photoEntry.contains('#')) {
              final parts = photoEntry.split('#');
              entryTimestamp = parts[0];
              rawData = parts.sublist(1).join('#');
            }
            final fileName = PhotoNameHelper.formatGeneralDoorPhotoName(
              doorAlias: resolvedAlias,
              jobNumber: safeJob,
              timestamp: fallbackPhotoTimestamp,
              timestampStr: entryTimestamp,
              photoIndex: (rwaPhotos.length > 1) ? (i + 1) : null,
              extension: 'jpg',
            );
            await savePhotoBytes(rawData: rawData, baseFileName: fileName);
          }
        }

        if (jId == null) continue;
        final List<InspectionRwaError> rwaErrors = isManagerMode
            ? await DatabaseService.getInspectionRwaErrors(jId)
            : await LocalDatabaseService.getInspectionRwaErrors(jId);

        for (final err in rwaErrors) {
          if (err.attachments.trim().isEmpty) continue;
          final errorCode = err.errorCode.trim().isNotEmpty
              ? err.errorCode.trim()
              : (err.settingName.trim().isNotEmpty
                  ? err.settingName.trim()
                  : 'RWA_Fehler');
          final photos = splitAttachmentEntries(err.attachments);
          for (int i = 0; i < photos.length; i++) {
            final fileName = PhotoNameHelper.formatPhotoName(
              doorAlias: resolvedAlias,
              errorCode: errorCode,
              photoIndex: i + 1,
              extension: 'jpg',
            );
            await savePhotoBytes(rawData: photos[i], baseFileName: fileName);
          }
        }
      }

      return PhotoExportResult(
        totalPhotos: photoCounter,
        outputDirectory: targetDir,
        exportedFileNames: exportedFiles,
        failedCount: failedCount,
      );
    }

    if (isWindow) {
      // Fetch windows for the inspection
      final List<Window> windows = isManagerMode
          ? await DatabaseService.getWindowsByInspectionIds([inspectionId])
          : await LocalDatabaseService.getWindowsByInspectionIds(
              [inspectionId]);
      final Map<int, Window> windowMap = {
        for (final w in windows)
          if (w.id != null) w.id!: w,
      };

      final junctions = isManagerMode
          ? await DatabaseService.getInspectionWindowsByInspectionId(
              inspectionId)
          : await LocalDatabaseService.getInspectionWindowsByInspectionId(
              inspectionId);

      final List<int> junctionIds =
          junctions.map((j) => j['id'] as int?).whereType<int>().toList();

      final List<Map<String, dynamic>> errorRows = isManagerMode
          ? await DatabaseService.getErrorsForInspectionWindowIds(junctionIds)
          : await LocalDatabaseService.getErrorsForInspectionWindowIds(
              junctionIds);

      final Map<int, Window> junctionToWindowMap = {};
      for (final j in junctions) {
        final jId = j['id'] as int?;
        final windowId = j['windowId'] as int?;
        if (jId != null &&
            windowId != null &&
            windowMap.containsKey(windowId)) {
          junctionToWindowMap[jId] = windowMap[windowId]!;
        }
      }

      // General window photos
      for (final j in junctions) {
        final rawAttachments = (j['attachments'] ?? '').toString();
        if (rawAttachments.trim().isEmpty) continue;

        final windowId = j['windowId'] as int?;
        final window = windowId != null ? windowMap[windowId] : null;

        final resolvedAlias = window?.windowAlias?.trim().isNotEmpty == true
            ? window!.windowAlias!.trim()
            : (window?.provisionalAlias?.trim().isNotEmpty == true
                ? window!.provisionalAlias!.trim()
                : (window?.windowNumber.trim().isNotEmpty == true
                    ? window!.windowNumber.trim()
                    : 'Fenster'));

        final windowPhotos = splitAttachmentEntries(rawAttachments);

        for (int i = 0; i < windowPhotos.length; i++) {
          final photoEntry = windowPhotos[i];
          String? entryTimestamp;
          String rawData = photoEntry;

          if (photoEntry.contains('#')) {
            final parts = photoEntry.split('#');
            entryTimestamp = parts[0];
            rawData = parts.sublist(1).join('#');
          }

          final fileName = PhotoNameHelper.formatGeneralDoorPhotoName(
            doorAlias: resolvedAlias,
            jobNumber: safeJob,
            timestamp: fallbackPhotoTimestamp,
            timestampStr: entryTimestamp,
            photoIndex: (windowPhotos.length > 1) ? (i + 1) : null,
            extension: 'jpg',
          );

          await savePhotoBytes(rawData: rawData, baseFileName: fileName);
        }
      }

      // Window error defect photos
      for (final errRow in errorRows) {
        final rawAttachments = (errRow['attachments'] ?? '').toString();
        if (rawAttachments.trim().isEmpty) continue;

        final junctionId = errRow['inspectionWindowId'] as int?;
        final window =
            junctionId != null ? junctionToWindowMap[junctionId] : null;

        final resolvedAlias = window?.windowAlias?.trim().isNotEmpty == true
            ? window!.windowAlias!.trim()
            : (window?.provisionalAlias?.trim().isNotEmpty == true
                ? window!.provisionalAlias!.trim()
                : (window?.windowNumber.trim().isNotEmpty == true
                    ? window!.windowNumber.trim()
                    : 'Fenster'));

        final String rawErrorCode =
            (errRow['errorCode'] ?? '').toString().trim();
        final errorCode = rawErrorCode.isNotEmpty
            ? rawErrorCode
            : (errRow['code'] ?? 'Fehler').toString();

        final photos = splitAttachmentEntries(rawAttachments);

        for (int i = 0; i < photos.length; i++) {
          final photoEntry = photos[i];
          final fileName = PhotoNameHelper.formatPhotoName(
            doorAlias: resolvedAlias,
            errorCode: errorCode,
            photoIndex: i + 1,
            extension: 'jpg',
          );

          await savePhotoBytes(rawData: photoEntry, baseFileName: fileName);
        }
      }

      return PhotoExportResult(
        totalPhotos: photoCounter,
        outputDirectory: targetDir,
        exportedFileNames: exportedFiles,
        failedCount: failedCount,
      );
    }

    // 2. Fetch doors for the inspection
    final List<Door> doors = isManagerMode
        ? await DatabaseService.getDoorsByInspectionIds([inspectionId])
        : await LocalDatabaseService.getDoorsByInspectionId(inspectionId);
    final Map<int, Door> doorMap = {
      for (final d in doors)
        if (d.id != null) d.id!: d,
    };

    // 3. Fetch door junctions and errors (avoid N+1 queries in Inspector mode)
    final junctions = isManagerMode
        ? await DatabaseService.getInspectionDoorsByInspectionId(inspectionId)
        : await LocalDatabaseService.getInspectionDoorsByInspectionId(
            inspectionId);

    final List<int> junctionIds =
        junctions.map((j) => j['id'] as int?).whereType<int>().toList();

    final List<Map<String, dynamic>> errorRows = isManagerMode
        ? await DatabaseService.getErrorsForInspectionDoorIds(junctionIds)
        : await LocalDatabaseService.getErrorsForInspectionDoorIds(junctionIds);

    // 4. Map junctionId -> Door
    final Map<int, Door> junctionToDoorMap = {};
    for (final j in junctions) {
      final jId = j['id'] as int?;
      final doorId = j['doorId'] as int?;
      if (jId != null && doorId != null && doorMap.containsKey(doorId)) {
        junctionToDoorMap[jId] = doorMap[doorId]!;
      }
    }

    // 6a. Extract general door photos ("allgemein") from inspection_doors attachments
    for (final j in junctions) {
      final rawDoorAttachments = (j['attachments'] ?? '').toString();
      if (rawDoorAttachments.trim().isEmpty) continue;

      final doorId = j['doorId'] as int?;
      final door = doorId != null ? doorMap[doorId] : null;

      final resolvedAlias = door?.doorAlias?.trim().isNotEmpty == true
          ? door!.doorAlias!.trim()
          : (door?.provisionalAlias?.trim().isNotEmpty == true
              ? door!.provisionalAlias!.trim()
              : (door?.doorNumber.trim().isNotEmpty == true
                  ? door!.doorNumber.trim()
                  : 'Tuer'));

      final doorPhotos = splitAttachmentEntries(rawDoorAttachments);

      for (int i = 0; i < doorPhotos.length; i++) {
        final photoEntry = doorPhotos[i];
        String? entryTimestamp;
        String rawData = photoEntry;

        if (photoEntry.contains('#')) {
          final parts = photoEntry.split('#');
          entryTimestamp = parts[0];
          rawData = parts.sublist(1).join('#');
        }

        final fileName = PhotoNameHelper.formatGeneralDoorPhotoName(
          doorAlias: resolvedAlias,
          jobNumber: safeJob,
          timestamp: fallbackPhotoTimestamp,
          timestampStr: entryTimestamp,
          photoIndex: (doorPhotos.length > 1) ? (i + 1) : null,
          extension: 'jpg',
        );

        await savePhotoBytes(rawData: rawData, baseFileName: fileName);
      }
    }

    // 6b. Extract defect error photos (routed through savePhotoBytes for duplicate dedup)
    for (final errRow in errorRows) {
      final rawAttachments = (errRow['attachments'] ?? '').toString();
      if (rawAttachments.trim().isEmpty) continue;

      final junctionId = errRow['inspectionDoorId'] as int?;
      final door = junctionId != null ? junctionToDoorMap[junctionId] : null;

      final resolvedAlias = door?.doorAlias?.trim().isNotEmpty == true
          ? door!.doorAlias!.trim()
          : (door?.provisionalAlias?.trim().isNotEmpty == true
              ? door!.provisionalAlias!.trim()
              : (door?.doorNumber.trim().isNotEmpty == true
                  ? door!.doorNumber.trim()
                  : 'Tuer'));

      final String rawErrorCode = (errRow['errorCode'] ?? '').toString().trim();
      final errorCode = rawErrorCode.isNotEmpty
          ? rawErrorCode
          : (errRow['code'] ?? 'Fehler').toString();

      final photos = splitAttachmentEntries(rawAttachments);

      for (int i = 0; i < photos.length; i++) {
        final photoEntry = photos[i];
        final fileName = PhotoNameHelper.formatPhotoName(
          doorAlias: resolvedAlias,
          errorCode: errorCode,
          photoIndex: i + 1,
          extension: 'jpg',
        );

        await savePhotoBytes(rawData: photoEntry, baseFileName: fileName);
      }
    }

    return PhotoExportResult(
      totalPhotos: photoCounter,
      outputDirectory: targetDir,
      exportedFileNames: exportedFiles,
      failedCount: failedCount,
    );
  }
}
