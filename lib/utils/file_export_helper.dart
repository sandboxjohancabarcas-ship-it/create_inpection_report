import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'error_status_helper.dart';

/// Helper utility to safely save and export files across all platforms (Android, Windows, iOS, macOS, Linux).
/// On Android, this leverages the native Storage Access Framework (SAF) via FilePicker.platform.saveFile.
class FileExportHelper {
  /// Sanitizes a string component for file naming by replacing whitespace,
  /// forbidden filesystem characters, and condensing multiple underscores.
  static String sanitizePathComponent(String? raw, {String fallback = ''}) {
    if (raw == null || raw.trim().isEmpty) return fallback;
    var s = raw.trim();
    // Replace whitespace with underscore
    s = s.replaceAll(RegExp(r'\s+'), '_');
    // Replace forbidden characters (\ / : * ? " < > | , ;) with underscore
    s = s.replaceAll(RegExp(r'[\\/:*?"<>|,;]'), '_');
    // Condense multiple underscores
    s = s.replaceAll(RegExp(r'_+'), '_');
    // Trim leading/trailing underscores, dots, or whitespace (Windows rejects trailing dots)
    s = s.replaceAll(RegExp(r'^[_.\s]+|[_.\s]+$'), '');
    return s.isEmpty ? fallback : s;
  }

  /// Builds a standard package filename according to the convention:
  /// [Auftrag number]_[Project number]_[Address]_[datetime]_[packageType].db
  ///
  /// Examples:
  /// - To Inspector package:
  ///   25-13610-AB_P-000604_LPS-Museum_25092026_101103_inspektion_paket.db
  /// - To Manager result:
  ///   25-13610-AB_P-000604_LPS-Museum_25092026_101103_paket_ergebnis.db
  static String buildPackageFileName({
    String? jobNumber,
    String? projectNumber,
    String? objectAddress,
    String? buildingSection,
    required String packageType, // 'inspektion_paket' or 'paket_ergebnis'
    DateTime? timestamp,
    String extension = 'db',
  }) {
    final now = timestamp ?? DateTime.now();
    final timeStr = DateFormat('ddMMyyyy_HHmmss').format(now);

    final parts = <String>[];

    final safeJob = sanitizePathComponent(jobNumber);
    if (safeJob.isNotEmpty) parts.add(safeJob);

    final safeProj = sanitizePathComponent(projectNumber);
    if (safeProj.isNotEmpty) parts.add(safeProj);

    final safeAddr = sanitizePathComponent(objectAddress);
    if (safeAddr.isNotEmpty) parts.add(safeAddr);

    final safeSection = sanitizePathComponent(buildingSection);
    if (safeSection.isNotEmpty &&
        !safeAddr.toLowerCase().contains(safeSection.toLowerCase())) {
      parts.add(safeSection);
    }

    parts.add(timeStr);

    var effectiveType = packageType;
    if (effectiveType == 'inspektion_ergebnis') {
      effectiveType = 'paket_ergebnis';
    }
    final safeType =
        sanitizePathComponent(effectiveType, fallback: 'inspektion_paket');
    parts.add(safeType);

    final baseName = parts.join('_');
    return extension.isNotEmpty ? '$baseName.$extension' : baseName;
  }

  /// Prompts the user to choose a save destination and saves the file content safely.
  ///
  /// - [defaultFileName]: Pre-filled file name in the system file picker (e.g. 'inspektion_ergebnis_2026.db').
  /// - [dialogTitle]: Title displayed on the file picker dialog.
  /// - [sourceFile]: Optional local file to read bytes from.
  /// - [fileBytes]: Optional explicit byte data to save.
  /// - [allowedExtensions]: List of allowed extensions (without dot, e.g. ['db', 'xlsx', 'pdf']).
  ///
  /// Returns the saved destination path or string identifier, or `null` if the user cancelled the dialog.
  static Future<String?> saveFileSafely({
    required String defaultFileName,
    String dialogTitle = 'Datei speichern unter',
    File? sourceFile,
    Uint8List? fileBytes,
    List<String>? allowedExtensions,
  }) async {
    Uint8List? bytes = fileBytes;
    if (bytes == null && sourceFile != null && await sourceFile.exists()) {
      bytes = await sourceFile.readAsBytes();
    }

    final String? selectedPath = await FilePicker.platform.saveFile(
      dialogTitle: dialogTitle,
      fileName: defaultFileName,
      type: (allowedExtensions != null && allowedExtensions.isNotEmpty)
          ? FileType.custom
          : FileType.any,
      allowedExtensions: allowedExtensions,
      bytes: bytes,
    );

    if (selectedPath == null) {
      return null; // User dismissed or cancelled the save dialog
    }

    // On desktop platforms (Windows, Linux, macOS), FilePicker.platform.saveFile only
    // returns the selected destination path without writing bytes. Always write bytes on
    // desktop so overwriting an existing non-empty file succeeds instead of keeping stale data.
    // On mobile (Android SAF / iOS), saveFile already writes bytes when non-empty.
    if (bytes != null && selectedPath.isNotEmpty) {
      await writeBytesToTargetPath(selectedPath, bytes);
    }

    return selectedPath;
  }

  /// Writes [bytes] to [selectedPath].
  /// On Desktop platforms (Windows/Linux/macOS), always writes (overwriting any existing
  /// file) because the OS save dialog only returns the target path without writing bytes.
  /// On Mobile platforms (Android SAF/iOS), only writes if the target file does not yet
  /// exist or is 0 bytes (to avoid clobbering SAF-written streams).
  static Future<void> writeBytesToTargetPath(
    String selectedPath,
    Uint8List bytes, {
    bool? isDesktopOverride,
  }) async {
    final targetFile = File(selectedPath);
    final bool isDesktop = isDesktopOverride ??
        (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
    if (isDesktop) {
      await targetFile.writeAsBytes(bytes, flush: true);
      return;
    }

    // Mobile (Android SAF / iOS): FilePicker.saveFile already wrote bytes for
    // content:// URIs; attempting File('content://...').writeAsBytes throws FileSystemException.
    if (selectedPath.startsWith('content://')) {
      return;
    }

    bool alreadyWritten = false;
    try {
      alreadyWritten =
          await targetFile.exists() && (await targetFile.length()) > 0;
    } catch (_) {
      alreadyWritten = false;
    }
    if (!alreadyWritten) {
      try {
        await targetFile.writeAsBytes(bytes, flush: true);
      } on FileSystemException catch (e) {
        debugPrint('[FileExportHelper] Skipped direct mobile write after SAF save: $e');
      }
    }
  }

  /// Creates a temporary file path inside the system temporary directory.
  static Future<String> getTempFilePath(String fileName) async {
    final tempDir = await getTemporaryDirectory();
    return p.join(tempDir.path, fileName);
  }

  /// Checks whether all doors in [doors] are marked as processed/inspected.
  /// If any doors are unprocessed, prompts the user with an alert dialog listing the specific doors
  /// and asks if they want to export anyway or continue editing.
  /// Returns `true` if export should proceed, `false` if user cancelled to correct the issue.
  static Future<bool> confirmUnprocessedDoors({
    required BuildContext context,
    required List<dynamic> doors,
    required Map<int, String> statuses,
    String actionName = 'Paket-Export',
    String assetPluralLabel = 'Türen',
    String assetSingularLabel = 'Tür',
  }) async {
    if (doors.isEmpty) return true;

    final List<Map<String, String>> unprocessed = [];
    for (final d in doors) {
      int? doorId;
      String doorNum = '';
      String floor = '';
      String roomDesig = '';
      String alias = '';

      if (d is Map) {
        doorId = d['id'] as int? ??
            d['doorId'] as int? ??
            d['windowId'] as int? ??
            d['rwaSystemId'] as int?;
        doorNum = (d['doorNumber'] ??
                d['windowNumber'] ??
                d['systemNumber'] ??
                d['pos'] ??
                '')
            .toString();
        floor = (d['floor'] ?? '').toString();
        roomDesig = (d['roomDesignation'] ?? d['room'] ?? d['building'] ?? '').toString();
        alias = (d['doorAlias'] ??
                d['windowAlias'] ??
                d['systemAlias'] ??
                d['provisionalAlias'] ??
                '')
            .toString();
      } else {
        doorId = d.id as int?;
        final map = (d as dynamic).toMap() as Map<String, dynamic>;
        doorNum = (map['doorNumber'] ??
                map['windowNumber'] ??
                map['pos'] ??
                '')
            .toString();
        floor = (map['floor'] ?? '').toString();
        roomDesig = (map['roomDesignation'] ?? map['room'] ?? map['building'] ?? '').toString();
        alias = (map['doorAlias'] ??
                map['windowAlias'] ??
                map['systemAlias'] ??
                map['provisionalAlias'] ??
                '')
            .toString();
      }

      final statusStr = (doorId != null ? statuses[doorId] : null) ??
          (d is Map ? d['status']?.toString() : null) ??
          '';
      final isProcessed = ErrorStatusHelper.isAssetProcessed(statusStr);

      if (!isProcessed) {
        unprocessed.add({
          'doorNumber': doorNum.isNotEmpty
              ? doorNum
              : (alias.isNotEmpty ? alias : 'Ohne Nummer'),
          'floor': floor,
          'room': roomDesig,
          'alias': alias,
        });
      }
    }

    if (unprocessed.isEmpty) {
      return true; // All items are processed
    }

    // Prompt user
    final bool? proceed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Row(
          children: [
            Icon(Icons.warning_amber_rounded,
                color: Colors.orange.shade800, size: 28),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Unbearbeitete $assetPluralLabel vorhanden',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.orange.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.orange.shade300),
                ),
                child: Text(
                  'In diesem Auftrag wurden noch nicht alle $assetPluralLabel als "Geprüft" markiert (${unprocessed.length} von ${doors.length} $assetPluralLabel offen).',
                  style: TextStyle(
                    color: Colors.orange.shade900,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Folgende $assetPluralLabel sind noch nicht geprüft / offen:',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 6),
              Container(
                constraints: const BoxConstraints(maxHeight: 200),
                child: Material(
                  color: Colors.grey.shade50,
                  shape: RoundedRectangleBorder(
                    side: BorderSide(color: Colors.grey.shade300),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: unprocessed.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final item = unprocessed[index];
                      final loc = [
                        if (item['floor']!.isNotEmpty) item['floor']!,
                        if (item['room']!.isNotEmpty) item['room']!
                      ].join(' | ');
                      return ListTile(
                        dense: true,
                        leading: const Icon(Icons.pending_actions,
                            color: Colors.orange, size: 20),
                        title: Text(
                          '$assetSingularLabel ${item['doorNumber']}',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                        subtitle: Text(
                          [
                            if (loc.isNotEmpty) loc,
                            if (item['alias']!.isNotEmpty)
                              'Alias: ${item['alias']}'
                          ].join(' • '),
                          style: TextStyle(
                              color: Colors.grey.shade700, fontSize: 11),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'Möchten Sie das Paket trotzdem exportieren oder die Prüfung fortsetzen?',
                style: TextStyle(fontSize: 13),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Abbrechen / Weiter prüfen'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.orange.shade800,
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.upload_file, size: 18),
            label: const Text('Trotzdem exportieren'),
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
        ],
      ),
    );

    return proceed ?? false;
  }
}
