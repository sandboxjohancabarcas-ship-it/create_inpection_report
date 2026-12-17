import 'dart:io';
import 'package:flutter/material.dart';
import '../models/models.dart';
import '../services/craftnote_sync_service.dart';
import '../services/database_service.dart';
import '../services/local_database_service.dart';
import '../utils/error_status_helper.dart';
import '../utils/file_export_helper.dart';
import '../utils/inspection_year_utils.dart';
import '../widgets/barcode_scanner_dialog.dart';
import '../widgets/craftnote_test_mode_switch.dart';
import 'new_rwa_page.dart';
import 'rwa_inspection_page.dart';

enum RwaFilter {
  all,
  ok,
  defects,
}

class InspectionRwaListPage extends StatefulWidget {
  final int inspectionId;
  final String title;
  final bool isManagerMode;

  const InspectionRwaListPage({
    super.key,
    required this.inspectionId,
    required this.title,
    this.isManagerMode = false,
  });

  @override
  State<InspectionRwaListPage> createState() => _InspectionRwaListPageState();
}

class _InspectionRwaListPageState extends State<InspectionRwaListPage> {
  List<RwaSystem> _rwaSystems = [];
  Map<int, int> _defectCounts = {};
  Map<int, String> _rwaStatuses = {};
  bool _isLoading = true;
  bool _isSyncing = false;
  bool _isLocked = false;
  bool _isExplicitlyLocked = false;
  bool _isEditable = true;
  String? _inspectionDate;
  late String _appBarTitle;
  final TextEditingController _searchCtrl = TextEditingController();
  RwaFilter _filter = RwaFilter.all;

  @override
  void initState() {
    super.initState();
    _appBarTitle = widget.title;
    _loadData();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  bool _isResolvedErrorStatus(String? status) =>
      ErrorStatusHelper.isResolved(status);

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      List<RwaSystem> systems = [];
      Map<int, int> defectCounts = {};
      Map<int, String> rwaStatuses = {};
      Map<String, dynamic>? inspection;

      if (widget.isManagerMode) {
        inspection = await DatabaseService.getInspectionById(widget.inspectionId);
        systems = await DatabaseService.getRwaSystemsByInspectionId(widget.inspectionId);
        final junctions = await DatabaseService.getInspectionRwasByInspectionId(widget.inspectionId);
        for (final j in junctions) {
          final rwaId = j['rwaSystemId'] as int;
          final jId = j['id'] as int;
          rwaStatuses[rwaId] = (j['status'] ?? 'Pending').toString();
          final errs = await DatabaseService.getInspectionRwaErrors(jId);
          defectCounts[rwaId] = errs
              .where((e) => !_isResolvedErrorStatus(e.resolutionStatus))
              .length;
        }
      } else {
        inspection = await LocalDatabaseService.getInspectionById(widget.inspectionId);
        systems = await LocalDatabaseService.getRwaSystemsByInspectionId(widget.inspectionId);
        final junctions = await LocalDatabaseService.getInspectionRwasByInspectionId(widget.inspectionId);
        for (final j in junctions) {
          final rwaId = j['rwaSystemId'] as int;
          final jId = j['id'] as int;
          rwaStatuses[rwaId] = (j['status'] ?? 'Pending').toString();
          final errs = await LocalDatabaseService.getInspectionRwaErrors(jId);
          defectCounts[rwaId] = errs
              .where((e) => !_isResolvedErrorStatus(e.resolutionStatus))
              .length;
        }
      }

      String updatedTitle = _appBarTitle;
      String? inspDate;
      dynamic rawIsLocked;
      bool locked = false;
      bool explicitlyLocked = false;
      if (inspection != null) {
        inspDate = inspection['date']?.toString();
        rawIsLocked = inspection['isLocked'];
        explicitlyLocked = rawIsLocked == 1 ||
            rawIsLocked == true ||
            rawIsLocked?.toString().trim() == '1' ||
            rawIsLocked?.toString().trim().toLowerCase() == 'true';
        locked = InspectionYearUtils.isInspectionLocked(rawIsLocked, inspDate);
        final proj = (inspection['projectNumber'] ?? '').toString().trim();
        final client = (inspection['clientName'] ?? '').toString().trim();
        final jobNum = (inspection['jobNumber'] ?? '').toString().trim();
        final prefix = proj.isNotEmpty ? proj : client;
        if (prefix.isNotEmpty && jobNum.isNotEmpty) {
          updatedTitle = '$prefix - $jobNum';
        } else if (jobNum.isNotEmpty) {
          updatedTitle = jobNum;
        } else if (prefix.isNotEmpty) {
          updatedTitle = prefix;
        }
      }
      final editable = InspectionYearUtils.isEditable(
        isManagerMode: widget.isManagerMode,
        dateValue: inspDate,
        isLocked: rawIsLocked,
      );

      if (mounted) {
        setState(() {
          _appBarTitle = updatedTitle;
          _inspectionDate = inspDate;
          _isLocked = locked;
          _isExplicitlyLocked = explicitlyLocked;
          _isEditable = editable;
          _rwaSystems = systems;
          _defectCounts = defectCounts;
          _rwaStatuses = rwaStatuses;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Fehler beim Laden der RWA-Anlagen: $e'), backgroundColor: Colors.red),
        );
        setState(() => _isLoading = false);
      }
    }
  }

  List<RwaSystem> get _filteredSystems {
    var result = _rwaSystems;
    final query = _searchCtrl.text.trim().toLowerCase();

    if (query.isNotEmpty) {
      result = result.where((s) {
        final alias = s.displayAlias.toLowerCase();
        final provAlias = (s.provisionalAlias ?? '').toLowerCase();
        final addr = s.objectAddress.toLowerCase();
        final b = s.building.toLowerCase();
        final f = s.floor.toLowerCase();
        final r = s.room.toLowerCase();
        final z = s.centralType.toLowerCase();
        final st = s.systemType.toLowerCase();
        return alias.contains(query) ||
            provAlias.contains(query) ||
            addr.contains(query) ||
            b.contains(query) ||
            f.contains(query) ||
            r.contains(query) ||
            z.contains(query) ||
            st.contains(query);
      }).toList();
    }

    if (_filter == RwaFilter.ok) {
      result = result.where((s) => (_defectCounts[s.id] ?? 0) == 0 && s.systemFunctionOK).toList();
    } else if (_filter == RwaFilter.defects) {
      result = result.where((s) => (_defectCounts[s.id] ?? 0) > 0 || !s.systemFunctionOK).toList();
    }

    return result;
  }

  Future<void> _toggleInspectionLock() async {
    if (!widget.isManagerMode) return;
    final nextLocked = !_isLocked;
    await DatabaseService.setInspectionLockStatus(
      widget.inspectionId,
      nextLocked,
    );
    await _loadData();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            nextLocked
                ? 'RWA-Auftrag wurde gesperrt (Schreibschutz aktiv).'
                : 'RWA-Auftrag wurde entsperrt.',
          ),
          backgroundColor: nextLocked ? Colors.orange : Colors.green,
        ),
      );
    }
  }

  Future<void> _addNewRwaSystem() async {
    if (!_isEditable) return;
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => NewRwaPage(
          inspectionId: widget.inspectionId,
          isManagerMode: widget.isManagerMode,
          isReadOnly: !_isEditable,
        ),
      ),
    );
    if (changed == true) {
      _loadData();
    }
  }

  Future<void> _scanBarcode() async {
    final scanned = await BarcodeScannerDialog.show(context);
    if (scanned != null && scanned.trim().isNotEmpty) {
      final clean = scanned.trim().toLowerCase();
      // 1. Search current inspection's RWA systems FIRST before global lookup
      RwaSystem? localMatch;
      for (final s in _rwaSystems) {
        final sysAlias = (s.systemAlias ?? '').trim().toLowerCase();
        final provAlias = (s.provisionalAlias ?? '').trim().toLowerCase();
        if (sysAlias == clean || provAlias == clean) {
          localMatch = s;
          break;
        }
      }
      if (localMatch != null && mounted) {
        _openInspection(localMatch);
        return;
      }

      // 2. Fallback to global barcode lookup (to give clear feedback if it belongs to another job)
      RwaSystem? found;
      if (widget.isManagerMode) {
        found = await DatabaseService.findRwaSystemByBarcode(scanned.trim());
      } else {
        found = await LocalDatabaseService.findRwaSystemByBarcode(scanned.trim());
      }

      if (found != null && mounted) {
        final belongsToCurrentInspection =
            _rwaSystems.any((s) => s.id != null && s.id == found!.id);
        if (belongsToCurrentInspection) {
          _openInspection(found);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'RWA-Anlage "${found.displayAlias}" gehört zu einem anderen Auftrag und wird nicht verknüpft.',
              ),
              backgroundColor: Colors.orange,
            ),
          );
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Keine RWA-Anlage mit Barcode "$scanned" gefunden.')),
        );
      }
    }
  }

  Future<void> _deleteRwaSystem(RwaSystem rwa) async {
    if (!_isEditable || rwa.id == null) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('RWA-Anlage löschen?'),
        content: Text(
          'Möchten Sie die RWA-Anlage "${rwa.displayAlias}" inklusive aller Prüfpunkte und Mängel aus diesem Auftrag entfernen?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Abbrechen'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Löschen'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    try {
      if (widget.isManagerMode) {
        await DatabaseService.deleteRwaSystem(rwa.id!);
      } else {
        await LocalDatabaseService.deleteRwaSystem(rwa.id!);
      }
      await _loadData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('RWA-Anlage "${rwa.displayAlias}" wurde gelöscht.'),
            backgroundColor: Colors.orange,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Fehler beim Löschen: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  void _openInspection(RwaSystem system) async {
    final sysId = system.id;
    if (sysId == null) return;
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => RwaInspectionPage(
          rwaSystemId: sysId,
          inspectionId: widget.inspectionId,
          isManagerMode: widget.isManagerMode,
          isReadOnly: !_isEditable,
        ),
      ),
    );
    // Always reload unconditionally on return (parity with Doors & Windows)
    if (mounted) {
      _loadData();
    }
  }

  Future<void> _exportRwaJobPackage() async {
    String? tempPath;
    try {
      if (_rwaSystems.isEmpty) {
        throw Exception('Keine RWA-Anlagen in diesem Auftrag vorhanden.');
      }
      final inspData =
          await LocalDatabaseService.getInspectionById(widget.inspectionId);
      final defaultFileName = FileExportHelper.buildPackageFileName(
        jobNumber: inspData?['jobNumber']?.toString() ??
            inspData?['auftragsnummer']?.toString(),
        projectNumber: inspData?['projectNumber']?.toString(),
        objectAddress: inspData?['objectAddress']?.toString() ??
            inspData?['clientName']?.toString(),
        buildingSection: inspData?['buildingSection']?.toString(),
        packageType: 'paket_ergebnis',
      );
      tempPath = await FileExportHelper.getTempFilePath(defaultFileName);
      await LocalDatabaseService.exportSelectiveInspectionsPackage(
        [widget.inspectionId],
        tempPath,
      );
      final savedPath = await FileExportHelper.saveFileSafely(
        defaultFileName: defaultFileName,
        dialogTitle: 'RWA-Ergebnis-Paket speichern unter',
        sourceFile: File(tempPath),
        allowedExtensions: ['db'],
      );
      if (savedPath != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Ergebnis-Paket gespeichert: $savedPath'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Export-Fehler: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (tempPath != null) {
        try {
          final tf = File(tempPath);
          if (await tf.exists()) await tf.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> _uploadRwaToCraftnote() async {
    if (_isSyncing) return;
    final messenger = ScaffoldMessenger.of(context);
    if (!_isEditable) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
              'Dieser RWA-Auftrag ist gesperrt oder historisch und kann nicht erneut an Craftnote gesendet werden.'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    if (_rwaSystems.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Keine RWA-Anlagen in diesem Auftrag vorhanden.'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    // Confirm unprocessed RWA systems before exporting (Door Audit guardrail parity)
    final proceed = await FileExportHelper.confirmUnprocessedDoors(
      context: context,
      doors: _rwaSystems,
      statuses: _rwaStatuses,
      actionName: 'Craftnote-Export',
      assetPluralLabel: 'RWA-Anlagen',
      assetSingularLabel: 'RWA-Anlage',
    );
    if (!proceed || !mounted) return;

    setState(() => _isSyncing = true);
    try {
      messenger.showSnackBar(
        const SnackBar(
            content: Text('RWA-Auftrag wird an Craftnote übertragen...')),
      );
      final res = await CraftnoteSyncService().completeAndUploadFromLocalDb(
        inspectionId: widget.inspectionId,
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Row(
            children: [
              Icon(
                res.isQueuedOffline
                    ? Icons.cloud_queue
                    : (res.success ? Icons.cloud_done : Icons.error_outline),
                color: res.isQueuedOffline
                    ? Colors.orange
                    : (res.success ? Colors.green : Colors.red),
              ),
              const SizedBox(width: 8),
              Text(
                res.isQueuedOffline
                    ? 'Offline eingereiht'
                    : (res.success
                        ? 'Export erfolgreich'
                        : 'Export fehlgeschlagen'),
              ),
            ],
          ),
          content: SelectableText(res.message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      await _loadData();
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text('Craftnote-Export fehlgeschlagen: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSyncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final displayList = _filteredSystems;
    final okCount = _rwaSystems
        .where((s) => (_defectCounts[s.id] ?? 0) == 0 && s.systemFunctionOK)
        .length;
    final defectCount = _rwaSystems
        .where((s) => (_defectCounts[s.id] ?? 0) > 0 || !s.systemFunctionOK)
        .length;

    return Scaffold(
      appBar: AppBar(
        title: Text(_appBarTitle),
        actions: [
          IconButton(
            icon: const Icon(Icons.qr_code_scanner),
            tooltip: 'Barcode scannen',
            onPressed: _scanBarcode,
          ),
          if (widget.isManagerMode)
            IconButton(
              icon: Icon(
                _isLocked ? Icons.lock : Icons.lock_open,
                color: _isLocked ? Colors.orange : null,
              ),
              tooltip: _isLocked
                  ? 'Auftrag entsperren'
                  : 'Auftrag sperren (Schreibschutz)',
              onPressed: _toggleInspectionLock,
            ),
          if (!widget.isManagerMode) ...[
            const CraftnoteTestModeSwitch(compact: true),
            IconButton(
              icon: const Icon(Icons.save_alt),
              tooltip: 'Ergebnis-Paket (.db) exportieren',
              onPressed: _isSyncing ? null : _exportRwaJobPackage,
            ),
            IconButton(
              icon: _isSyncing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cloud_upload, color: Colors.blue),
              tooltip: 'Ergebnis an Craftnote senden',
              onPressed: (_isSyncing || !_isEditable)
                  ? null
                  : _uploadRwaToCraftnote,
            ),
          ],
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Neu laden',
            onPressed: _loadData,
          ),
        ],
      ),
      floatingActionButton: _isEditable
          ? FloatingActionButton.extended(
              onPressed: _addNewRwaSystem,
              icon: const Icon(Icons.add),
              label: const Text('RWA-Anlage anlegen'),
            )
          : null,
      body: Column(
        children: [
          if (!_isEditable)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.orange.shade50,
                border: Border.all(color: Colors.orange.shade300),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(Icons.lock_outline, color: Colors.orange.shade900),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _isExplicitlyLocked
                          ? 'Dieser RWA-Auftrag ist gesperrt (Schreibschutz aktiv).'
                          : 'Historischer RWA-Auftrag ($_inspectionDate) – nur Lesezugriff.',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.orange.shade900,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          // Unified Search Input Field
          Padding(
            padding: const EdgeInsets.fromLTRB(12.0, 10.0, 12.0, 4.0),
            child: TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                hintText:
                    'Suchen (Alias, Typ, Raum, Etage, Gebäude, Adresse)...',
                hintStyle:
                    TextStyle(fontSize: 13, color: Colors.grey.shade600),
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 18),
                        onPressed: () {
                          setState(() {
                            _searchCtrl.clear();
                          });
                        },
                      )
                    : null,
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 8),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: Colors.grey.shade300),
                ),
                filled: true,
                fillColor: Colors.grey.shade50,
              ),
              onChanged: (val) {
                setState(() {});
              },
            ),
          ),

          // Filter Chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                FilterChip(
                  label: Text('Alle (${_rwaSystems.length})'),
                  selected: _filter == RwaFilter.all,
                  onSelected: (_) => setState(() => _filter = RwaFilter.all),
                ),
                const SizedBox(width: 8),
                FilterChip(
                  avatar: const Icon(Icons.check_circle_outline,
                      size: 16, color: Colors.green),
                  label: Text('In Ordnung ($okCount)'),
                  selected: _filter == RwaFilter.ok,
                  onSelected: (_) => setState(() => _filter = RwaFilter.ok),
                ),
                const SizedBox(width: 8),
                FilterChip(
                  avatar: const Icon(Icons.warning_amber_rounded,
                      size: 16, color: Colors.red),
                  label: Text('Mit Mängeln ($defectCount)'),
                  selected: _filter == RwaFilter.defects,
                  onSelected: (_) =>
                      setState(() => _filter = RwaFilter.defects),
                ),
              ],
            ),
          ),

          // List of RWA systems
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : displayList.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.fire_extinguisher_outlined, size: 64, color: Colors.grey.shade400),
                            const SizedBox(height: 12),
                            const Text(
                              'Keine RWA-Anlagen für diesen Auftrag vorhanden.',
                              style: TextStyle(fontSize: 16, color: Colors.grey),
                            ),
                          ],
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.all(12),
                        itemCount: displayList.length,
                        itemBuilder: (context, index) {
                          final rwa = displayList[index];
                          final defectCount = _defectCounts[rwa.id] ?? 0;
                          final hasDefects = defectCount > 0 || !rwa.systemFunctionOK;

                          return Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor: hasDefects ? Colors.red.shade100 : Colors.green.shade100,
                                child: Icon(
                                  Icons.fire_extinguisher,
                                  color: hasDefects ? Colors.red.shade700 : Colors.green.shade700,
                                ),
                              ),
                              title: Text(
                                rwa.displayAlias,
                                style: const TextStyle(fontWeight: FontWeight.bold),
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${rwa.systemType} | ${rwa.centralType}'),
                                  Text(
                                    'Ort: ${rwa.building} ${rwa.floor} ${rwa.room}'.trim(),
                                    style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                                  ),
                                ],
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (hasDefects)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: Colors.red.shade100,
                                        borderRadius:
                                            BorderRadius.circular(12),
                                      ),
                                      child: Text(
                                        defectCount > 0
                                            ? '$defectCount Mängel'
                                            : 'Mangel',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.red.shade900,
                                        ),
                                      ),
                                    )
                                  else
                                    const Icon(Icons.check_circle,
                                        color: Colors.green),
                                  if (_isEditable && rwa.id != null)
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline,
                                          color: Colors.red, size: 20),
                                      tooltip: 'RWA-Anlage löschen',
                                      onPressed: () => _deleteRwaSystem(rwa),
                                    ),
                                  const SizedBox(width: 4),
                                  const Icon(Icons.chevron_right),
                                ],
                              ),
                              onTap: () => _openInspection(rwa),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}
