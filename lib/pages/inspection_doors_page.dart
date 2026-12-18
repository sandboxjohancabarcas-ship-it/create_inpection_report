import 'package:flutter/material.dart';
import 'dart:async';
import 'dart:io';
import 'package:collection/collection.dart';
import '../models/models.dart';
import '../services/database_service.dart';
import '../services/local_database_service.dart';
import '../utils/inspection_year_utils.dart';
import '../utils/file_export_helper.dart';
import '../widgets/edit_inspection_dialog.dart';
import '../widgets/barcode_scanner_dialog.dart';
import '../widgets/master_portal_home_button.dart';
import '../services/photo_export_service.dart';
import '../services/craftnote_sync_service.dart';
import '../widgets/craftnote_test_mode_switch.dart';
import 'new_door_page.dart';
import 'door_history_page.dart';

enum InspectionDoorFilter {
  all,
  inspected,
  pending,
  openDefects,
  partiallyResolved,
  fullyResolved,
  noticesOnly,
  errorFree,
}

class InspectionDoorsPage extends StatefulWidget {
  final int inspectionId;
  final String title;
  final bool isManagerMode;

  const InspectionDoorsPage({
    super.key,
    required this.inspectionId,
    required this.title,
    this.isManagerMode = false,
  });

  @override
  State<InspectionDoorsPage> createState() => _InspectionDoorsPageState();
}

class _InspectionDoorsPageState extends State<InspectionDoorsPage> {
  List<Door> _allDoors = [];
  List<Door> _doors = [];
  Map<int, DoorErrorSummary> _errorSummaries = {};
  Map<int, String> _doorInspectionStatuses = {};
  InspectionDoorFilter _filter = InspectionDoorFilter.all;
  bool _isLoading = true;
  final Set<int> _selectedDoorIds = {};
  bool _isSyncing = false;
  final TextEditingController _searchController = TextEditingController();
  String? _inspectionDate;
  bool _isEditable = true;
  bool _isLocked = false;
  Timer? _snackBarDismissTimer;

  @override
  void initState() {
    super.initState();
    _loadDoors(isInitial: true);
  }

  @override
  void dispose() {
    _snackBarDismissTimer?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _showDismissibleSnackBar(SnackBar snackBar) {
    if (!mounted) return;
    _snackBarDismissTimer?.cancel();
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(snackBar);
    _snackBarDismissTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) {
        messenger.hideCurrentSnackBar();
        Future.delayed(const Duration(milliseconds: 350), () {
          if (mounted) {
            messenger.clearSnackBars();
          }
        });
      }
    });
  }

  Future<void> _loadDoors({bool isInitial = false}) async {
    if (isInitial || _doors.isEmpty) {
      if (mounted) setState(() => _isLoading = true);
    }
    List<Door> allDoors;
    List<Door> doors;
    Map<int, DoorErrorSummary> errorSummaries;
    Map<int, String> statuses;
    _selectedDoorIds.clear();

    final Map<String, dynamic>? inspData = widget.isManagerMode
        ? await DatabaseService.getInspectionById(widget.inspectionId)
        : await LocalDatabaseService.getInspectionById(widget.inspectionId);

    _inspectionDate = inspData?['date']?.toString();
    final isLocked = inspData?['isLocked'];
    _isLocked = InspectionYearUtils.isInspectionLocked(
      isLocked,
      _inspectionDate,
    );
    _isEditable = InspectionYearUtils.isEditable(
      isManagerMode: widget.isManagerMode,
      dateValue: _inspectionDate,
      isLocked: isLocked,
    );

    final searchText = _searchController.text.trim();
    if (widget.isManagerMode) {
      allDoors = await DatabaseService.getDoorsByInspectionIds(
        [widget.inspectionId],
      );
      doors = searchText.isEmpty
          ? allDoors
          : await DatabaseService.getDoorsByInspectionIds(
              [widget.inspectionId],
              query: searchText,
            );
      errorSummaries = await DatabaseService.getDoorErrorSummariesForInspection(
          widget.inspectionId);
      statuses =
          await DatabaseService.getDoorInspectionStatuses(widget.inspectionId);
    } else {
      allDoors = await LocalDatabaseService.getDoorsByInspectionId(
        widget.inspectionId,
      );
      doors = searchText.isEmpty
          ? allDoors
          : await LocalDatabaseService.getDoorsByInspectionId(
              widget.inspectionId,
              query: searchText,
            );
      errorSummaries =
          await LocalDatabaseService.getDoorErrorSummariesForInspection(
              widget.inspectionId);
      statuses = await LocalDatabaseService.getDoorInspectionStatuses(
          widget.inspectionId);
    }

    if (!mounted) return;
    setState(() {
      _allDoors = allDoors;
      _doors = doors;
      _errorSummaries = errorSummaries;
      _doorInspectionStatuses = statuses;
      _isLoading = false;
    });
  }

  bool _isDoorInspected(Door door) {
    if (door.id == null) return false;
    final status =
        (_doorInspectionStatuses[door.id] ?? '').trim().toLowerCase();
    return status == 'inspected' ||
        status == 'geprüft' ||
        status == 'completed' ||
        status == 'passed' ||
        status == 'failed' ||
        status == 'done' ||
        status == 'bearbeitet';
  }

  List<Door> get _filteredDoors {
    return _doors.where((door) {
      if (_filter == InspectionDoorFilter.inspected &&
          !_isDoorInspected(door)) {
        return false;
      }
      if (_filter == InspectionDoorFilter.pending && _isDoorInspected(door)) {
        return false;
      }
      final summary = _errorSummaries[door.id] ??
          const DoorErrorSummary(
              totalErrors: 0, openErrors: 0, resolvedErrors: 0);
      if (_filter == InspectionDoorFilter.openDefects) {
        if (!(summary.openDefects > 0 && summary.resolvedDefects == 0)) {
          return false;
        }
      }
      if (_filter == InspectionDoorFilter.partiallyResolved) {
        if (!(summary.openDefects > 0 && summary.resolvedDefects > 0)) {
          return false;
        }
      }
      if (_filter == InspectionDoorFilter.fullyResolved) {
        if (!(summary.openDefects == 0 && summary.resolvedDefects > 0)) {
          return false;
        }
      }
      if (_filter == InspectionDoorFilter.noticesOnly) {
        if (!(summary.defectCount == 0 && summary.noticeCount > 0)) {
          return false;
        }
      }
      if (_filter == InspectionDoorFilter.errorFree) {
        if (!_isDoorInspected(door) || summary.totalErrors > 0) return false;
      }
      return true;
    }).toList();
  }

  void _toggleSelection(int id) {
    setState(() {
      if (_selectedDoorIds.contains(id)) {
        _selectedDoorIds.remove(id);
      } else {
        _selectedDoorIds.add(id);
      }
    });
  }

  Future<void> _handleDeleteDoors() async {
    if (_selectedDoorIds.isEmpty) return;
    if (!_isEditable) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Türen in Vorjahres-Aufträgen können vom Inspektor nicht gelöscht werden.'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }
    final bool confirm = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Löschen bestätigen'),
            content: Text(
                '${_selectedDoorIds.length} Tür(en) unwiderruflich löschen?'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Abbrechen')),
              TextButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Löschen',
                      style: TextStyle(color: Colors.red))),
            ],
          ),
        ) ??
        false;

    if (!confirm) return;
    if (widget.isManagerMode) {
      await DatabaseService.deleteDoors(_selectedDoorIds.toList());
    } else {
      await LocalDatabaseService.deleteDoors(_selectedDoorIds.toList());
    }
    _loadDoors();
  }

  Future<void> _toggleDoorInspectionStatus(Door door) async {
    if (door.id == null || !_isEditable) return;
    final isCurrentlyInspected = _isDoorInspected(door);
    final newStatus = isCurrentlyInspected ? 'Pending' : 'Inspected';

    if (widget.isManagerMode) {
      await DatabaseService.setDoorInspectionStatus(
        inspectionId: widget.inspectionId,
        doorId: door.id!,
        status: newStatus,
      );
    } else {
      await LocalDatabaseService.setDoorInspectionStatus(
        inspectionId: widget.inspectionId,
        doorId: door.id!,
        status: newStatus,
      );
    }

    if (mounted) {
      await _loadDoors();
      if (!mounted) return;
      _showDismissibleSnackBar(
        SnackBar(
          duration: const Duration(seconds: 5),
          persist: false,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          content: Text(
            isCurrentlyInspected
                ? 'Tür ${door.doorNumber} als "Offen" (nicht geprüft) markiert.'
                : 'Tür ${door.doorNumber} als "Geprüft" markiert.',
          ),
          backgroundColor: isCurrentlyInspected
              ? Colors.orange.shade800
              : Colors.green.shade700,
          action: SnackBarAction(
            label: 'Rückgängig',
            textColor: Colors.white,
            onPressed: () {
              _snackBarDismissTimer?.cancel();
              _toggleDoorInspectionStatus(door);
            },
          ),
        ),
      );
    }
  }

  Future<void> _handleBatchSetStatus(String newStatus) async {
    if (_selectedDoorIds.isEmpty || !_isEditable) return;
    final count = _selectedDoorIds.length;
    for (final doorId in _selectedDoorIds) {
      if (widget.isManagerMode) {
        await DatabaseService.setDoorInspectionStatus(
          inspectionId: widget.inspectionId,
          doorId: doorId,
          status: newStatus,
        );
      } else {
        await LocalDatabaseService.setDoorInspectionStatus(
          inspectionId: widget.inspectionId,
          doorId: doorId,
          status: newStatus,
        );
      }
    }
    if (mounted) {
      final isInspected = newStatus.toLowerCase() == 'inspected';
      _showDismissibleSnackBar(
        SnackBar(
          duration: const Duration(seconds: 5),
          persist: false,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          content: Text(
            isInspected
                ? '$count Tür(en) als "Geprüft" markiert.'
                : '$count Tür(en) als "Offen" (nicht geprüft) markiert.',
          ),
          backgroundColor:
              isInspected ? Colors.green.shade700 : Colors.orange.shade800,
        ),
      );
      setState(() => _selectedDoorIds.clear());
      _loadDoors();
    }
  }

  Future<void> _handleExportDoors() async {
    if (_selectedDoorIds.isEmpty) return;

    if (!widget.isManagerMode) {
      final selectedDoors =
          _doors.where((d) => _selectedDoorIds.contains(d.id)).toList();
      final canProceed = await FileExportHelper.confirmUnprocessedDoors(
        context: context,
        doors: selectedDoors.isNotEmpty ? selectedDoors : _doors,
        statuses: _doorInspectionStatuses,
        actionName: 'Türen-Export',
      );
      if (!canProceed) return;
    }

    setState(() => _isSyncing = true);
    String? tempExportPath;
    try {
      final inspData = widget.isManagerMode
          ? await DatabaseService.getInspectionById(widget.inspectionId)
          : await LocalDatabaseService.getInspectionById(widget.inspectionId);
      final defaultFileName = FileExportHelper.buildPackageFileName(
        jobNumber: inspData?['jobNumber']?.toString() ??
            inspData?['auftragsnummer']?.toString(),
        projectNumber: inspData?['projectNumber']?.toString(),
        objectAddress: inspData?['objectAddress']?.toString() ??
            inspData?['clientName']?.toString(),
        packageType:
            widget.isManagerMode ? 'inspektion_paket' : 'paket_ergebnis',
      );
      tempExportPath = await FileExportHelper.getTempFilePath(defaultFileName);

      if (widget.isManagerMode) {
        await DatabaseService.exportDoorsPackage(
          _selectedDoorIds.toList(),
          destinationPath: tempExportPath,
        );
      } else {
        await LocalDatabaseService.exportSelectiveJobPackage(
          _selectedDoorIds.toList(),
          tempExportPath,
        );
      }

      final tempFile = File(tempExportPath);
      final savedPath = await FileExportHelper.saveFileSafely(
        defaultFileName: defaultFileName,
        dialogTitle: 'Türen-Export speichern unter',
        sourceFile: tempFile,
        allowedExtensions: ['db'],
      );

      if (savedPath != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Export erfolgreich gespeichert: $savedPath'),
              backgroundColor: Colors.green),
        );
        setState(() => _selectedDoorIds.clear());
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Export fehlgeschlagen: $e'),
            backgroundColor: Colors.red));
      }
    } finally {
      if (tempExportPath != null) {
        try {
          final tf = File(tempExportPath);
          if (await tf.exists()) await tf.delete();
        } catch (_) {}
      }
      if (mounted) setState(() => _isSyncing = false);
    }
  }

  Future<void> _handleCompleteAndUploadToCraftnote() async {
    if (!_isEditable) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Gesperrte oder abgeschlossene Inspektionen können nicht erneut übertragen werden.'),
            backgroundColor: Colors.orange,
          ),
        );
      }
      return;
    }

    // 1. Verify all doors have been inspected (case-insensitive via _isDoorInspected)
    final allDoors = widget.isManagerMode
        ? await DatabaseService.getDoorsByInspectionIds([widget.inspectionId])
        : await LocalDatabaseService.getDoorsByInspectionId(
            widget.inspectionId);
    final checkDoors = allDoors.isNotEmpty ? allDoors : _doors;
    final uninspectedCount =
        checkDoors.where((d) => !_isDoorInspected(d)).length;
    if (uninspectedCount > 0) {
      if (!mounted) return;
      final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Ungeprüfte Türen vorhanden'),
          content: Text(
            'Es sind noch $uninspectedCount von ${checkDoors.length} Türen nicht als "Geprüft" markiert.\n\n'
            'Möchten Sie den Prüfauftrag trotzdem abschließen und an Craftnote übertragen?',
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Abbrechen')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Trotzdem abschließen & senden'),
            ),
          ],
        ),
      );
      if (proceed != true) return;
    }

    setState(() => _isSyncing = true);
    try {
      final syncService = CraftnoteSyncService();
      final result = await syncService.completeAndUploadFromLocalDb(
        inspectionId: widget.inspectionId,
      );

      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Row(
              children: [
                Icon(
                  result.isQueuedOffline
                      ? Icons.cloud_queue
                      : (result.success
                          ? Icons.cloud_done
                          : Icons.error_outline),
                  color: result.isQueuedOffline
                      ? Colors.orange
                      : (result.success ? Colors.green : Colors.red),
                ),
                const SizedBox(width: 8),
                Text(
                  result.isQueuedOffline
                      ? 'Offline eingereiht'
                      : (result.success
                          ? 'Export erfolgreich'
                          : 'Export fehlgeschlagen'),
                ),
              ],
            ),
            content: SelectableText(result.message),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('OK'),
              ),
            ],
          ),
        );
        await _loadDoors();
      }
    } catch (e) {
      if (mounted) {
        _showDismissibleSnackBar(
          SnackBar(
            content: Text('Fehler beim Synchronisieren mit Craftnote: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSyncing = false);
    }
  }

  Future<void> _handleScanBarcode() async {
    final scanned = await BarcodeScannerDialog.show(
      context,
      title: 'Barcode für Türsuche / Alias-Zuweisung scannen',
    );
    if (scanned == null || scanned.trim().isEmpty || !mounted) return;

    final cleanScan = scanned.trim().toLowerCase();
    final searchPool = _allDoors.isNotEmpty ? _allDoors : _doors;
    final matchingDoor = searchPool.firstWhereOrNull(
      (d) =>
          (d.doorAlias?.trim().toLowerCase() == cleanScan) ||
          (d.provisionalAlias?.trim().toLowerCase() == cleanScan) ||
          (d.doorNumber.trim().toLowerCase() == cleanScan) ||
          (d.pos.toString() == cleanScan),
    );

    if (matchingDoor != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'Tür ${matchingDoor.doorNumber} (Alias: ${matchingDoor.doorAlias ?? "Keiner"}) gefunden!'),
          backgroundColor: Colors.green,
        ),
      );
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => DoorInspectionForm(
            door: matchingDoor,
            isManagerMode: widget.isManagerMode,
            inspectionId: widget.inspectionId,
            isReadOnly: !_isEditable,
          ),
        ),
      );
      _loadDoors();
    } else {
      if (!_isEditable) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                  'Keine Tür mit Barcode "$scanned" in diesem Auftrag gefunden.'),
              backgroundColor: Colors.orange,
            ),
          );
        }
        return;
      }

      final action = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Barcode nicht zugeordnet'),
          content: Text(
              'Der gescannte Barcode "$scanned" konnte keiner Tür in diesem Auftrag zugeordnet werden.\n\nMöchten Sie diesen Barcode einer bestehenden Tür als Alias zuweisen?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, 'cancel'),
              child: const Text('Abbrechen'),
            ),
            ElevatedButton.icon(
              onPressed: () => Navigator.pop(context, 'assign'),
              icon: const Icon(Icons.link),
              label: const Text('Existierender Tür zuweisen'),
            ),
          ],
        ),
      );

      if (action == 'assign' && mounted) {
        _showAssignBarcodeDialog(scanned);
      }
    }
  }

  void _showAssignBarcodeDialog(String scannedAlias) {
    if (!_isEditable) return;
    final assignPool = _allDoors.isNotEmpty ? _allDoors : _doors;
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Tür für Alias-Zuweisung wählen'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: assignPool.length,
            itemBuilder: (context, index) {
              final door = assignPool[index];
              return ListTile(
                leading:
                    const Icon(Icons.door_front_door, color: Colors.deepPurple),
                title: Text('Tür ${door.doorNumber}'),
                subtitle: Text(
                    'Aktueller Alias: ${door.doorAlias ?? "Keiner"}\n${door.floor} | ${door.roomDesignation}'),
                onTap: () async {
                  Navigator.pop(context);
                  await _updateDoorAlias(door, scannedAlias);
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Abbrechen')),
        ],
      ),
    );
  }

  Future<void> _updateDoorAlias(Door door, String newAlias) async {
    final cleanAlias = newAlias.trim();
    if (door.id == null || !_isEditable || cleanAlias.isEmpty) return;

    final existingDoor = widget.isManagerMode
        ? await DatabaseService.findDoorByBarcode(cleanAlias,
            excludeDoorId: door.id)
        : await LocalDatabaseService.findDoorByBarcode(cleanAlias,
            excludeDoorId: door.id);

    if (existingDoor != null) {
      if (mounted) {
        final doorDesc = existingDoor.doorNumber.isNotEmpty
            ? existingDoor.doorNumber
            : 'Pos. ${existingDoor.pos}';
        final locationInfo = [
          if (existingDoor.floor.isNotEmpty) existingDoor.floor,
          if (existingDoor.roomDesignation.isNotEmpty)
            existingDoor.roomDesignation,
        ].join(', ');
        final locationText = locationInfo.isNotEmpty ? ' ($locationInfo)' : '';

        await showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Row(
              children: const [
                Icon(Icons.warning_amber_rounded,
                    color: Colors.orange, size: 28),
                SizedBox(width: 8),
                Text('Barcode bereits vergeben'),
              ],
            ),
            content: Text(
              'Der Barcode "$cleanAlias" wird bereits für Tür "$doorDesc"$locationText verwendet.\n\n'
              'Ein Barcode darf nicht mehrfach vergeben werden.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
      return;
    }

    if (widget.isManagerMode) {
      await DatabaseService.updateDoorAlias(door.id!, cleanAlias);
    } else {
      await LocalDatabaseService.updateDoorAlias(door.id!, cleanAlias);
    }

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'Neuer Barcode "$cleanAlias" für Tür ${door.doorNumber} gespeichert.'),
          backgroundColor: Colors.green,
        ),
      );
      _loadDoors();
    }
  }

  void _showDoorNotesPopUp(Door door) {
    final notesText =
        door.notes.isNotEmpty ? door.notes : '(Keine Notizen erfasst)';
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.blue.shade50,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(Icons.note_alt_outlined,
                  color: Colors.blue.shade800, size: 24),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Tür ${door.doorNumber} - Notizen & Mängel',
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.bold)),
                  Text('Barcode: ${door.doorAlias ?? "Kein Alias"}',
                      style: const TextStyle(fontSize: 12, color: Colors.grey)),
                ],
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 600,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: SelectableText(
                    notesText,
                    style: const TextStyle(fontSize: 14, height: 1.4),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            child: const Text('Schließen'),
            onPressed: () => Navigator.pop(ctx),
          ),
          if (_isEditable)
            ElevatedButton.icon(
              icon: const Icon(Icons.edit, size: 16),
              label: const Text('Formular bearbeiten'),
              onPressed: () {
                Navigator.pop(ctx);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => DoorInspectionForm(
                      door: door,
                      isManagerMode: widget.isManagerMode,
                      inspectionId: widget.inspectionId,
                      isReadOnly: !_isEditable,
                    ),
                  ),
                ).then((_) => _loadDoors());
              },
            ),
        ],
      ),
    );
  }

  Widget _buildErrorStatusBadge(
    DoorErrorSummary summary, {
    bool isInspected = true,
  }) {
    if (summary.totalErrors == 0) {
      if (!widget.isManagerMode && !isInspected) {
        return const SizedBox.shrink();
      }
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.green.shade50,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.green.shade300),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_circle_outline,
                size: 14, color: Colors.green.shade800),
            const SizedBox(width: 4),
            Text(
              'Mängelfrei',
              style: TextStyle(
                color: Colors.green.shade800,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      );
    }

    final List<Widget> badges = [];

    // 1. Defect Badge (Red if open, Green if all resolved)
    if (summary.openDefects > 0) {
      badges.add(
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.red.shade50,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.red.shade300),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error, size: 14, color: Colors.red.shade900),
              const SizedBox(width: 4),
              Text(
                summary.openDefects > 1
                    ? '${summary.openDefects} Fehler'
                    : 'Fehlerhaft',
                style: TextStyle(
                  color: Colors.red.shade900,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      );
    } else if (summary.resolvedDefects > 0) {
      badges.add(
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.green.shade50,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.green.shade300),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.check_circle, size: 14, color: Colors.green.shade800),
              const SizedBox(width: 4),
              Text(
                'Fehler gelöst',
                style: TextStyle(
                  color: Colors.green.shade800,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      );
    }

    // 2. Notice Badge (Amber / Yellow)
    if (summary.noticeCount > 0) {
      badges.add(
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.amber.shade50,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.amber.shade600),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.info_outline, size: 14, color: Colors.amber.shade900),
              const SizedBox(width: 4),
              Text(
                summary.noticeCount > 1
                    ? '${summary.noticeCount} Hinweise'
                    : 'Hinweis',
                style: TextStyle(
                  color: Colors.amber.shade900,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Wrap(
      spacing: 4,
      runSpacing: 4,
      alignment: WrapAlignment.end,
      children: badges,
    );
  }

  Widget _buildInspectionStatusBadge(Door door, bool isInspected) {
    return Tooltip(
      message: _isEditable
          ? (isInspected
              ? 'Klicken: Status auf "Offen" (nicht geprüft) zurücksetzen'
              : 'Klicken: Als "Geprüft" markieren')
          : (isInspected ? 'Geprüft' : 'Offen'),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: _isEditable ? () => _toggleDoorInspectionStatus(door) : null,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: isInspected ? Colors.green.shade50 : Colors.orange.shade50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isInspected
                    ? Colors.green.shade400
                    : Colors.orange.shade300,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isInspected ? Icons.check_circle : Icons.hourglass_top,
                  size: 12,
                  color: isInspected
                      ? Colors.green.shade800
                      : Colors.orange.shade900,
                ),
                const SizedBox(width: 4),
                Text(
                  isInspected ? 'Geprüft' : 'Offen',
                  style: TextStyle(
                    color: isInspected
                        ? Colors.green.shade800
                        : Colors.orange.shade900,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (_isEditable) ...[
                  const SizedBox(width: 3),
                  Icon(
                    Icons.sync_alt,
                    size: 10,
                    color: isInspected
                        ? Colors.green.shade700
                        : Colors.orange.shade800,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLeadingIcon(Door door, DoorErrorSummary summary, bool isSelected,
      bool isSelectionMode, int doorId) {
    if (isSelectionMode) {
      return Checkbox(
        value: isSelected,
        onChanged: (_) => _toggleSelection(doorId),
      );
    }

    if (!widget.isManagerMode) {
      final isInspected = _isDoorInspected(door);
      if (!isInspected) {
        return CircleAvatar(
          backgroundColor: Colors.grey.shade100,
          child: Icon(Icons.hourglass_empty,
              color: Colors.grey.shade600, size: 20),
        );
      }
    }

    Color iconColor;
    Color avatarBg;
    IconData icon;

    if (summary.openDefects > 0) {
      iconColor = Colors.red.shade700;
      avatarBg = Colors.red.shade50;
      icon = Icons.error;
    } else if (summary.resolvedDefects > 0) {
      iconColor = Colors.green.shade700;
      avatarBg = Colors.green.shade50;
      icon = Icons.check_circle;
    } else if (summary.noticeCount > 0) {
      iconColor = Colors.amber.shade900;
      avatarBg = Colors.amber.shade50;
      icon = Icons.info_outline;
    } else {
      iconColor = Colors.green.shade700;
      avatarBg = Colors.green.shade50;
      icon = widget.isManagerMode ? Icons.door_front_door : Icons.task_alt;
    }

    return CircleAvatar(
      backgroundColor: avatarBg,
      child: Icon(icon, color: iconColor),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isSelectionMode = _selectedDoorIds.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: isSelectionMode
            ? Text('${_selectedDoorIds.length} ausgewählt')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                          child: Text(widget.title,
                              overflow: TextOverflow.ellipsis)),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: !_isLocked
                              ? Colors.green.shade50
                              : Colors.red.shade50,
                          border: Border.all(
                              color: !_isLocked
                                  ? Colors.green.shade300
                                  : Colors.red.shade300),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              !_isLocked ? Icons.lock_open : Icons.lock,
                              size: 10,
                              color: !_isLocked
                                  ? Colors.green.shade900
                                  : Colors.red.shade900,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              !_isLocked ? 'Freigegeben' : 'Gesperrt',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: !_isLocked
                                    ? Colors.green.shade900
                                    : Colors.red.shade900,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  Text(
                    'ID: ${widget.inspectionId} • ${_allDoors.isNotEmpty ? _allDoors.length : _doors.length} Tür(en)',
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.normal),
                  ),
                ],
              ),
        actions: isSelectionMode
            ? [
                Builder(
                  builder: (context) {
                    final visibleIds = _filteredDoors
                        .map((d) => d.id)
                        .whereType<int>()
                        .toSet();
                    final allVisibleSelected = visibleIds.isNotEmpty &&
                        visibleIds.every((id) => _selectedDoorIds.contains(id));
                    return IconButton(
                      icon: Icon(allVisibleSelected
                          ? Icons.check_box
                          : Icons.check_box_outline_blank),
                      onPressed: () {
                        setState(() {
                          if (allVisibleSelected) {
                            _selectedDoorIds.removeAll(visibleIds);
                          } else {
                            _selectedDoorIds
                              ..clear()
                              ..addAll(visibleIds);
                          }
                        });
                      },
                    );
                  },
                ),
              ]
            : [
                if (widget.isManagerMode)
                  IconButton(
                    icon: Icon(
                      !_isLocked ? Icons.lock_open : Icons.lock,
                      color: !_isLocked ? Colors.green : Colors.red,
                    ),
                    tooltip: !_isLocked
                        ? 'Auftrag sperren (für Inspektor sperren)'
                        : 'Auftrag entsperren (für Inspektor freigeben)',
                    onPressed: () async {
                      await DatabaseService.setInspectionLockStatus(
                          widget.inspectionId, !_isLocked);
                      _loadDoors();
                    },
                  ),
                IconButton(
                  icon: const Icon(Icons.qr_code_scanner,
                      color: Colors.deepPurple),
                  tooltip: 'Barcode / QR-Code scannen',
                  onPressed: _handleScanBarcode,
                ),
                if (widget.isManagerMode)
                  IconButton(
                    icon: const Icon(Icons.edit_note),
                    tooltip: 'Auftrags-Metadaten & Sperrstatus bearbeiten',
                    onPressed: () async {
                      final updated = await EditInspectionDialog.show(
                        context,
                        inspectionId: widget.inspectionId,
                        isManagerMode: widget.isManagerMode,
                      );
                      if (updated == true && mounted) {
                        _loadDoors();
                      }
                    },
                  ),
                IconButton(
                  icon: const Icon(Icons.photo_library_outlined,
                      color: Colors.purple),
                  tooltip: 'Alle Fotos dieses Auftrags exportieren',
                  onPressed: () async {
                    try {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                            content: Text(
                                'Fotos werden vorbereitet und exportiert...')),
                      );
                      final result =
                          await PhotoExportService.exportInspectionPhotos(
                        inspectionId: widget.inspectionId,
                        isManagerMode: widget.isManagerMode,
                      );
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              result.totalPhotos > 0
                                  ? '${result.totalPhotos} Foto(s) exportiert nach:\n${result.outputDirectory}'
                                  : 'Keine Fotos in diesem Auftrag vorhanden.',
                            ),
                            backgroundColor: result.totalPhotos > 0
                                ? Colors.green
                                : Colors.orange,
                            duration: const Duration(seconds: 5),
                          ),
                        );
                      }
                    } catch (e) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                              content: Text('Fehler beim Foto-Export: $e'),
                              backgroundColor: Colors.red),
                        );
                      }
                    }
                  },
                ),
                if (!widget.isManagerMode) ...[
                  CraftnoteTestModeSwitch(
                    compact: true,
                    onChanged: (_) => setState(() {}),
                  ),
                  IconButton(
                    icon: Icon(
                      Icons.cloud_upload,
                      color: _isEditable ? Colors.blue : Colors.grey,
                    ),
                    tooltip: _isEditable
                        ? 'Inspektion abschließen & an Craftnote senden'
                        : 'Gesperrte Inspektion (Upload deaktiviert)',
                    onPressed: (_isSyncing || !_isEditable)
                        ? null
                        : _handleCompleteAndUploadToCraftnote,
                  ),
                ],
                MasterPortalHomeButton(isManagerMode: widget.isManagerMode),
              ],
        leading: isSelectionMode
            ? IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => setState(() => _selectedDoorIds.clear()),
              )
            : null,
      ),
      body: Column(
        children: [
          if (!_isEditable)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.all(12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.orange.shade50,
                border: Border.all(color: Colors.orange.shade300),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(Icons.lock_clock, color: Colors.orange.shade900),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Gesperrte Inspektion: Im Lesemodus. Inspektoren können gesperrte Inspektionen nicht bearbeiten.',
                      style: TextStyle(
                          fontSize: 13,
                          color: Colors.orange.shade900,
                          fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
          if (!isSelectionMode)
            Padding(
              padding: const EdgeInsets.fromLTRB(12.0, 12.0, 12.0, 6.0),
              child: TextField(
                controller: _searchController,
                style:
                    TextStyle(color: Theme.of(context).colorScheme.onSurface),
                decoration: InputDecoration(
                  labelText: 'Türen durchsuchen',
                  hintText: 'Türnummer, Raum, Bezeichnung oder Fehler...',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _searchController.clear();
                            _loadDoors();
                          },
                        )
                      : null,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                onChanged: (value) => _loadDoors(),
              ),
            ),

          // Progress & Filter Header Card (Inspector & Manager)
          if (!_isLoading && _allDoors.isNotEmpty && !isSelectionMode) ...[
            Builder(
              builder: (context) {
                final statsPool = _allDoors;
                final totalCount = statsPool.length;
                final inspectedCount =
                    statsPool.where((d) => _isDoorInspected(d)).length;
                final pendingCount = totalCount - inspectedCount;

                int totalJobDefects = 0;
                int resolvedJobDefects = 0;
                int totalJobNotices = 0;

                int doorsWithOpenDefects = 0;
                int doorsPartiallyResolved = 0;
                int doorsFullyResolved = 0;
                int doorsNoticesOnly = 0;
                int doorsErrorFreeCount = 0;

                for (final d in statsPool) {
                  final s = _errorSummaries[d.id] ??
                      const DoorErrorSummary(
                          totalErrors: 0, openErrors: 0, resolvedErrors: 0);
                  totalJobDefects += s.defectCount;
                  resolvedJobDefects += s.resolvedDefects;
                  totalJobNotices += s.noticeCount;

                  if (s.openDefects > 0 && s.resolvedDefects == 0) {
                    doorsWithOpenDefects++;
                  } else if (s.openDefects > 0 && s.resolvedDefects > 0) {
                    doorsPartiallyResolved++;
                  } else if (s.openDefects == 0 && s.resolvedDefects > 0) {
                    doorsFullyResolved++;
                  } else if (s.defectCount == 0 && s.noticeCount > 0) {
                    doorsNoticesOnly++;
                  } else if (_isDoorInspected(d) && s.totalErrors == 0) {
                    doorsErrorFreeCount++;
                  }
                }

                final openJobDefects = totalJobDefects - resolvedJobDefects;
                final progress =
                    totalCount > 0 ? (inspectedCount / totalCount) : 0.0;

                return Container(
                  margin:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest
                        .withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                        color: Theme.of(context)
                            .dividerColor
                            .withValues(alpha: 0.2)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 1. Door Progress Header
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Icon(
                                inspectedCount == totalCount
                                    ? Icons.task_alt
                                    : Icons.pending_actions,
                                size: 18,
                                color: inspectedCount == totalCount
                                    ? Colors.green.shade700
                                    : Colors.indigo.shade700,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'Prüffortschritt: $inspectedCount von $totalCount Türen geprüft (${(progress * 100).toInt()}%)',
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                            ],
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: pendingCount == 0
                                  ? Colors.green.shade50
                                  : Colors.orange.shade50,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: pendingCount == 0
                                    ? Colors.green.shade300
                                    : Colors.orange.shade300,
                              ),
                            ),
                            child: Text(
                              pendingCount == 0
                                  ? 'Alle geprüft'
                                  : '$pendingCount ungeprüft',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: pendingCount == 0
                                    ? Colors.green.shade900
                                    : Colors.orange.shade900,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      // Progress Bar
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 6,
                          backgroundColor: Colors.grey.shade200,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            inspectedCount == totalCount
                                ? Colors.green
                                : Colors.indigo,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),

                      // 2. Global Error & Notice Counters (Auftrags-Gesamtbilanz)
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.blueGrey.shade50,
                              borderRadius: BorderRadius.circular(8),
                              border:
                                  Border.all(color: Colors.blueGrey.shade200),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.build_circle_outlined,
                                    size: 13, color: Colors.blueGrey.shade800),
                                const SizedBox(width: 4),
                                Text(
                                  'Mängel gesamt: $totalJobDefects',
                                  style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.blueGrey.shade900),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.green.shade50,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.green.shade300),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.check_circle,
                                    size: 13, color: Colors.green.shade800),
                                const SizedBox(width: 4),
                                Text(
                                  'Behoben: $resolvedJobDefects',
                                  style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.green.shade900),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: openJobDefects > 0
                                  ? Colors.red.shade50
                                  : Colors.grey.shade100,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                  color: openJobDefects > 0
                                      ? Colors.red.shade300
                                      : Colors.grey.shade300),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.error_outline,
                                    size: 13,
                                    color: openJobDefects > 0
                                        ? Colors.red.shade800
                                        : Colors.grey.shade700),
                                const SizedBox(width: 4),
                                Text(
                                  'Offen: $openJobDefects',
                                  style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.bold,
                                      color: openJobDefects > 0
                                          ? Colors.red.shade900
                                          : Colors.grey.shade800),
                                ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.amber.shade50,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.amber.shade400),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.info_outline,
                                    size: 13, color: Colors.amber.shade900),
                                const SizedBox(width: 4),
                                Text(
                                  'Hinweise: $totalJobNotices',
                                  style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.amber.shade900),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),

                      // 3. Mutually Exclusive Filter Chips
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            ChoiceChip(
                              label: Text('Türen gesamt ($totalCount)'),
                              selected: _filter == InspectionDoorFilter.all,
                              onSelected: (_) => setState(
                                  () => _filter = InspectionDoorFilter.all),
                            ),
                            const SizedBox(width: 6),
                            ChoiceChip(
                              avatar: Icon(Icons.check_circle,
                                  size: 14,
                                  color:
                                      _filter == InspectionDoorFilter.inspected
                                          ? Colors.white
                                          : Colors.green.shade700),
                              label: Text('Geprüft ($inspectedCount)'),
                              selected:
                                  _filter == InspectionDoorFilter.inspected,
                              selectedColor: Colors.green.shade700,
                              onSelected: (_) => setState(() =>
                                  _filter = InspectionDoorFilter.inspected),
                            ),
                            const SizedBox(width: 6),
                            ChoiceChip(
                              avatar: Icon(Icons.hourglass_top,
                                  size: 14,
                                  color: _filter == InspectionDoorFilter.pending
                                      ? Colors.white
                                      : Colors.orange.shade800),
                              label: Text('Ungeprüft ($pendingCount)'),
                              selected: _filter == InspectionDoorFilter.pending,
                              selectedColor: Colors.orange.shade800,
                              onSelected: (_) => setState(
                                  () => _filter = InspectionDoorFilter.pending),
                            ),
                            const SizedBox(width: 6),
                            ChoiceChip(
                              avatar: Icon(Icons.error,
                                  size: 14,
                                  color: _filter ==
                                          InspectionDoorFilter.openDefects
                                      ? Colors.white
                                      : Colors.red.shade700),
                              label:
                                  Text('Offene Mängel ($doorsWithOpenDefects)'),
                              selected:
                                  _filter == InspectionDoorFilter.openDefects,
                              selectedColor: Colors.red.shade700,
                              onSelected: (_) => setState(() =>
                                  _filter = InspectionDoorFilter.openDefects),
                            ),
                            const SizedBox(width: 6),
                            ChoiceChip(
                              avatar: Icon(Icons.published_with_changes,
                                  size: 14,
                                  color: _filter ==
                                          InspectionDoorFilter.partiallyResolved
                                      ? Colors.white
                                      : Colors.orange.shade800),
                              label: Text(
                                  'Teil-behoben ($doorsPartiallyResolved)'),
                              selected: _filter ==
                                  InspectionDoorFilter.partiallyResolved,
                              selectedColor: Colors.orange.shade800,
                              onSelected: (_) => setState(() => _filter =
                                  InspectionDoorFilter.partiallyResolved),
                            ),
                            const SizedBox(width: 6),
                            ChoiceChip(
                              avatar: Icon(Icons.task_alt,
                                  size: 14,
                                  color: _filter ==
                                          InspectionDoorFilter.fullyResolved
                                      ? Colors.white
                                      : Colors.teal.shade700),
                              label: Text('Behoben ($doorsFullyResolved)'),
                              selected:
                                  _filter == InspectionDoorFilter.fullyResolved,
                              selectedColor: Colors.teal.shade700,
                              onSelected: (_) => setState(() =>
                                  _filter = InspectionDoorFilter.fullyResolved),
                            ),
                            const SizedBox(width: 6),
                            ChoiceChip(
                              avatar: Icon(Icons.info_outline,
                                  size: 14,
                                  color: _filter ==
                                          InspectionDoorFilter.noticesOnly
                                      ? Colors.white
                                      : Colors.amber.shade900),
                              label: Text('Nur Hinweise ($doorsNoticesOnly)'),
                              selected:
                                  _filter == InspectionDoorFilter.noticesOnly,
                              selectedColor: Colors.amber.shade900,
                              onSelected: (_) => setState(() =>
                                  _filter = InspectionDoorFilter.noticesOnly),
                            ),
                            const SizedBox(width: 6),
                            ChoiceChip(
                              avatar: Icon(Icons.check_circle_outline,
                                  size: 14,
                                  color:
                                      _filter == InspectionDoorFilter.errorFree
                                          ? Colors.white
                                          : Colors.green.shade800),
                              label: Text('Mängelfrei ($doorsErrorFreeCount)'),
                              selected:
                                  _filter == InspectionDoorFilter.errorFree,
                              selectedColor: Colors.green.shade800,
                              onSelected: (_) => setState(() =>
                                  _filter = InspectionDoorFilter.errorFree),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],

          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : Builder(
                    builder: (context) {
                      final displayDoors = _filteredDoors;

                      if (displayDoors.isEmpty) {
                        return Center(
                          child: Text(
                            _searchController.text.isNotEmpty ||
                                    _filter != InspectionDoorFilter.all
                                ? 'Keine passenden Türen gefunden'
                                : 'Keine Türen in diesem Auftrag gefunden',
                            style: TextStyle(
                                fontSize: 15, color: Colors.grey.shade600),
                          ),
                        );
                      }

                      return ListView.builder(
                        key: PageStorageKey(
                            'inspection_doors_${widget.inspectionId}'),
                        itemCount: displayDoors.length,
                        itemBuilder: (context, index) {
                          final door = displayDoors[index];
                          final isSelected = _selectedDoorIds.contains(door.id);
                          final isInspected =
                              !widget.isManagerMode && _isDoorInspected(door);
                          final summary = _errorSummaries[door.id] ??
                              const DoorErrorSummary(
                                  totalErrors: 0,
                                  openErrors: 0,
                                  resolvedErrors: 0);

                          return Card(
                            color: isSelected
                                ? Colors.blue.shade50
                                : (isInspected
                                    ? Colors.green.shade50
                                        .withValues(alpha: 0.15)
                                    : null),
                            margin: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 6),
                            elevation: isInspected ? 2 : 1,
                            shape: RoundedRectangleBorder(
                              side: BorderSide(
                                color: isSelected
                                    ? Colors.blue.shade400
                                    : (isInspected
                                        ? Colors.green.shade300
                                        : Colors.grey.shade200),
                                width: isSelected
                                    ? 2.0
                                    : (isInspected ? 1.5 : 1.0),
                              ),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: ListTile(
                              leading: _buildLeadingIcon(door, summary,
                                  isSelected, isSelectionMode, door.id!),
                              title: Row(
                                children: [
                                  Expanded(
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          'Tür ${door.doorNumber}',
                                          style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 15),
                                        ),
                                        if (!widget.isManagerMode) ...[
                                          const SizedBox(width: 8),
                                          _buildInspectionStatusBadge(
                                              door, isInspected),
                                        ],
                                      ],
                                    ),
                                  ),
                                  if (!isSelectionMode)
                                    _buildErrorStatusBadge(
                                      summary,
                                      isInspected: isInspected,
                                    ),
                                ],
                              ),
                              subtitle: Padding(
                                padding: const EdgeInsets.only(top: 4.0),
                                child: Text(
                                    'ID: ${door.doorAlias ?? "Kein Alias"}\n${door.floor} | ${door.roomDesignation}'),
                              ),
                              trailing: isSelectionMode
                                  ? null
                                  : Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (!widget.isManagerMode &&
                                            _isEditable)
                                          IconButton(
                                            icon: Icon(
                                              isInspected
                                                  ? Icons.check_circle
                                                  : Icons
                                                      .radio_button_unchecked,
                                              color: isInspected
                                                  ? Colors.green.shade700
                                                  : Colors.orange.shade800,
                                              size: 22,
                                            ),
                                            tooltip: isInspected
                                                ? 'Als "Offen" (nicht geprüft) markieren'
                                                : 'Als "Geprüft" markieren',
                                            onPressed: () =>
                                                _toggleDoorInspectionStatus(
                                                    door),
                                          ),
                                        if (door.notes.isNotEmpty)
                                          IconButton(
                                            icon: const Icon(
                                                Icons.note_alt_outlined,
                                                color: Colors.blue,
                                                size: 20),
                                            tooltip:
                                                'Notizen & Mängel anzeigen',
                                            onPressed: () =>
                                                _showDoorNotesPopUp(door),
                                          ),
                                        PopupMenuButton<String>(
                                          icon: const Icon(Icons.more_vert,
                                              size: 20, color: Colors.grey),
                                          tooltip: 'Weitere Optionen',
                                          onSelected: (value) async {
                                            if (value == 'history') {
                                              Navigator.push(
                                                context,
                                                MaterialPageRoute(
                                                  builder: (_) =>
                                                      DoorHistoryPage(
                                                    doorId: door.id,
                                                    doorAlias: door.doorAlias,
                                                    isManagerMode:
                                                        widget.isManagerMode,
                                                  ),
                                                ),
                                              );
                                            } else if (value == 'barcode' &&
                                                _isEditable) {
                                              final scanned =
                                                  await BarcodeScannerDialog
                                                      .show(
                                                context,
                                                title:
                                                    'Neuen Barcode für Tür ${door.doorNumber} scannen',
                                              );
                                              if (scanned != null &&
                                                  scanned.isNotEmpty &&
                                                  mounted) {
                                                await _updateDoorAlias(
                                                    door, scanned);
                                              }
                                            }
                                          },
                                          itemBuilder: (context) => [
                                            const PopupMenuItem(
                                              value: 'history',
                                              child: Row(
                                                children: [
                                                  Icon(Icons.history_edu,
                                                      color: Colors.blueGrey,
                                                      size: 18),
                                                  SizedBox(width: 8),
                                                  Text('Tür-Akte & Historie'),
                                                ],
                                              ),
                                            ),
                                            if (_isEditable)
                                              const PopupMenuItem(
                                                value: 'barcode',
                                                child: Row(
                                                  children: [
                                                    Icon(Icons.qr_code_scanner,
                                                        color:
                                                            Colors.deepPurple,
                                                        size: 18),
                                                    SizedBox(width: 8),
                                                    Text(
                                                        'Barcode scannen & zuweisen'),
                                                  ],
                                                ),
                                              ),
                                          ],
                                        ),
                                        const Icon(Icons.chevron_right,
                                            color: Colors.grey, size: 20),
                                      ],
                                    ),
                              onTap: () async {
                                if (isSelectionMode) {
                                  _toggleSelection(door.id!);
                                } else {
                                  await Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => DoorInspectionForm(
                                        door: door,
                                        isManagerMode: widget.isManagerMode,
                                        inspectionId: widget.inspectionId,
                                        isReadOnly: !_isEditable,
                                      ),
                                    ),
                                  );
                                  _loadDoors();
                                }
                              },
                              onLongPress: widget.isManagerMode
                                  ? null
                                  : () => _toggleSelection(door.id!),
                            ),
                          );
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
      bottomNavigationBar: (!isSelectionMode || widget.isManagerMode)
          ? null
          : BottomAppBar(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    onPressed: (_isSyncing || !_isEditable)
                        ? null
                        : _handleDeleteDoors,
                    icon: Icon(Icons.delete_outline,
                        color: _isEditable ? Colors.red : Colors.grey),
                    tooltip: 'Löschen',
                  ),
                  if (_isEditable) ...[
                    const VerticalDivider(),
                    TextButton.icon(
                      onPressed: _isSyncing
                          ? null
                          : () => _handleBatchSetStatus('Inspected'),
                      icon: const Icon(Icons.check_circle, color: Colors.green),
                      label: const Text('Als Geprüft',
                          style: TextStyle(color: Colors.green)),
                    ),
                    const VerticalDivider(),
                    TextButton.icon(
                      onPressed: _isSyncing
                          ? null
                          : () => _handleBatchSetStatus('Pending'),
                      icon: const Icon(Icons.hourglass_empty,
                          color: Colors.orange),
                      label: const Text('Als Offen',
                          style: TextStyle(color: Colors.orange)),
                    ),
                  ],
                  const VerticalDivider(),
                  TextButton.icon(
                    onPressed: _isSyncing ? null : _handleExportDoors,
                    icon: const Icon(Icons.upload_file),
                    label: const Text('Exportieren'),
                  ),
                ],
              ),
            ),
      floatingActionButton:
          (widget.isManagerMode || isSelectionMode || !_isEditable)
              ? null
              : FloatingActionButton(
                  heroTag: 'fab_inspection_doors',
                  tooltip: 'Neue Tür hinzufügen',
                  onPressed: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => DoorInspectionForm(
                          isManagerMode: widget.isManagerMode,
                          inspectionId: widget.inspectionId,
                        ),
                      ),
                    );
                    _loadDoors();
                  },
                  child: const Icon(Icons.add),
                ),
    );
  }
}
