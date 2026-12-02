import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:wartungstool/models/models.dart';
import 'package:wartungstool/services/database_service.dart';
import 'package:wartungstool/services/local_database_service.dart';
import 'package:wartungstool/utils/photo_name_helper.dart';

class PhotoExportResult {
  final int totalPhotos;
  final String outputDirectory;
  final List<String> exportedFileNames;

  const PhotoExportResult({
    required this.totalPhotos,
    required this.outputDirectory,
    required this.exportedFileNames,
  });
}

class PhotoExportService {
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

    final jobStr =
        inspection?['jobNumber']?.toString().trim().isNotEmpty == true
            ? inspection!['jobNumber'].toString().trim()
            : 'Auftrag_$inspectionId';
    final safeJob = PhotoNameHelper.sanitizeForFilename(jobStr);

    final assetTypeLower =
        inspection?['assetType']?.toString().toLowerCase() ?? '';
    final isWindow = assetTypeLower == 'window';
    final isGate = assetTypeLower == 'gate' ||
        assetTypeLower == 'tor' ||
        assetTypeLower == 'tore';
    final isRwa = assetTypeLower == 'rwa';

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
    int photoCounter = 0;

    Future<void> savePhotoBytes({
      required String rawData,
      required String baseFileName,
    }) async {
      String uniqueFileName = baseFileName;
      int duplicateCounter = 1;
      while (exportedFiles.contains(uniqueFileName)) {
        final baseNameNoExt = baseFileName.endsWith('.jpg')
            ? baseFileName.substring(0, baseFileName.length - 4)
            : baseFileName;
        uniqueFileName = '${baseNameNoExt}_$duplicateCounter.jpg';
        duplicateCounter++;
      }

      try {
        List<int>? bytes;
        if (await File(rawData).exists()) {
          bytes = await File(rawData).readAsBytes();
        } else {
          String cleanBase64 = rawData.trim();
          if (cleanBase64.contains(',')) {
            cleanBase64 = cleanBase64.split(',').last.trim();
          }
          bytes = base64Decode(cleanBase64);
        }

        if (bytes.isNotEmpty) {
          final filePath = p.join(targetDir, uniqueFileName);
          final file = File(filePath);
          await file.writeAsBytes(bytes);
          exportedFiles.add(uniqueFileName);
          photoCounter++;
        }
      } catch (e) {
        print('[PhotoExportService] Error saving photo "$uniqueFileName": $e');
      }
    }

    if (isGate) {
      final List<GateSystem> gates = isManagerMode
          ? await DatabaseService.getGateSystemsByInspectionId(inspectionId)
          : await LocalDatabaseService.getGateSystemsByInspectionId(
              inspectionId);
      final Map<int, GateSystem> gateMap = {
        for (final g in gates)
          if (g.id != null) g.id!: g,
      };
      final junctions = isManagerMode
          ? await DatabaseService.getInspectionGatesByInspectionId(inspectionId)
          : await LocalDatabaseService.getInspectionGatesByInspectionId(
              inspectionId);

      for (final j in junctions) {
        final jId = j['id'] as int?;
        final gId = j['gateSystemId'] as int?;
        if (jId == null || gId == null) continue;
        final gate = gateMap[gId];
        final alias = gate?.displayAlias ?? 'Tor_$gId';
        final safeAlias = PhotoNameHelper.sanitizeForFilename(alias);

        final errors = isManagerMode
            ? await DatabaseService.getInspectionGateErrors(jId)
            : await LocalDatabaseService.getInspectionGateErrors(jId);
        for (final err in errors) {
          final safeCode = PhotoNameHelper.sanitizeForFilename(
              err.errorCode.isNotEmpty ? err.errorCode : 'Mangel');
          final photos = err.attachments
              .split(',')
              .where((s) => s.trim().isNotEmpty)
              .toList();
          for (int idx = 0; idx < photos.length; idx++) {
            await savePhotoBytes(
              rawData: photos[idx],
              baseFileName: '${safeAlias}_Fehler_${safeCode}_${idx + 1}.jpg',
            );
          }
        }
      }
    } else if (isRwa) {
      final List<RwaSystem> rwas = isManagerMode
          ? await DatabaseService.getRwaSystemsByInspectionId(inspectionId)
          : await LocalDatabaseService.getRwaSystemsByInspectionId(
              inspectionId);
      final Map<int, RwaSystem> rwaMap = {
        for (final r in rwas)
          if (r.id != null) r.id!: r,
      };
      final junctions = isManagerMode
          ? await DatabaseService.getInspectionRwasByInspectionId(inspectionId)
          : await LocalDatabaseService.getInspectionRwasByInspectionId(
              inspectionId);

      for (final j in junctions) {
        final jId = j['id'] as int?;
        final rId = j['rwaSystemId'] as int?;
        if (jId == null || rId == null) continue;
        final rwa = rwaMap[rId];
        final alias = rwa?.displayAlias ?? 'RWA_$rId';
        final safeAlias = PhotoNameHelper.sanitizeForFilename(alias);

        final errors = isManagerMode
            ? await DatabaseService.getInspectionRwaErrors(jId)
            : await LocalDatabaseService.getInspectionRwaErrors(jId);
        for (final err in errors) {
          final safeCode = PhotoNameHelper.sanitizeForFilename(
              err.errorCode.isNotEmpty ? err.errorCode : 'Mangel');
          final photos = err.attachments
              .split(',')
              .where((s) => s.trim().isNotEmpty)
              .toList();
          for (int idx = 0; idx < photos.length; idx++) {
            await savePhotoBytes(
              rawData: photos[idx],
              baseFileName: '${safeAlias}_Fehler_${safeCode}_${idx + 1}.jpg',
            );
          }
        }
      }
    } else if (isWindow) {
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

        final windowPhotos = rawAttachments
            .split(',')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();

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

        final photos = rawAttachments
            .split(',')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();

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

    // 3. Fetch door junctions and errors
    final junctions = isManagerMode
        ? await DatabaseService.getInspectionDoorsByInspectionId(inspectionId)
        : [
            for (final d in doors)
              if (d.id != null)
                await LocalDatabaseService.getInspectionDoor(
                    inspectionId, d.id!)
          ].whereType<Map<String, dynamic>>().toList();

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

      final doorPhotos = rawDoorAttachments
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();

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
          timestampStr: entryTimestamp,
          photoIndex: (doorPhotos.length > 1) ? (i + 1) : null,
          extension: 'jpg',
        );

        String uniqueFileName = fileName;
        int duplicateCounter = 1;
        while (exportedFiles.contains(uniqueFileName)) {
          final baseNameNoExt = fileName.endsWith('.jpg')
              ? fileName.substring(0, fileName.length - 4)
              : fileName;
          uniqueFileName = '${baseNameNoExt}_$duplicateCounter.jpg';
          duplicateCounter++;
        }

        try {
          List<int>? bytes;
          if (await File(rawData).exists()) {
            bytes = await File(rawData).readAsBytes();
          } else {
            String cleanBase64 = rawData.trim();
            if (cleanBase64.contains(',')) {
              cleanBase64 = cleanBase64.split(',').last.trim();
            }
            bytes = base64Decode(cleanBase64);
          }

          if (bytes.isNotEmpty) {
            final filePath = p.join(targetDir, uniqueFileName);
            final file = File(filePath);
            await file.writeAsBytes(bytes);
            exportedFiles.add(uniqueFileName);
            photoCounter++;
          }
        } catch (e) {
          print(
              '[PhotoExportService] Error saving general door photo "$uniqueFileName": $e');
        }
      }
    }

    // 6b. Extract defect error photos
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

      final photos = rawAttachments
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();

      for (int i = 0; i < photos.length; i++) {
        final photoBase64 = photos[i];
        final fileName = PhotoNameHelper.formatPhotoName(
          doorAlias: resolvedAlias,
          errorCode: errorCode,
          photoIndex: i + 1,
          extension: 'jpg',
        );

        try {
          String cleanBase64 = photoBase64.trim();
          if (cleanBase64.contains(',')) {
            cleanBase64 = cleanBase64.split(',').last.trim();
          }
          final bytes = base64Decode(cleanBase64);
          final filePath = p.join(targetDir, fileName);
          final file = File(filePath);
          await file.writeAsBytes(bytes);
          exportedFiles.add(fileName);
          photoCounter++;
        } catch (e) {
          print('[PhotoExportService] Error saving photo "$fileName": $e');
        }
      }
    }

    return PhotoExportResult(
      totalPhotos: photoCounter,
      outputDirectory: targetDir,
      exportedFileNames: exportedFiles,
    );
  }
}
