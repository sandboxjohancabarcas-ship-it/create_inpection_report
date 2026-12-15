import 'dart:io';
import 'package:flutter/material.dart';
import '../models/door.dart';
import '../services/database_service.dart';
import '../services/gaeb_export_service.dart';
import '../services/kinchi_api_service.dart';
import '../widgets/edit_inspection_dialog.dart';
import '../widgets/create_project_dialog.dart';
import '../widgets/batch_migration_dialog.dart';
import '../widgets/migration_log_dialog.dart';
import '../services/customer_normalizer.dart';
import '../services/app_version_service.dart';
import '../widgets/app_version_dialog.dart';
import '../utils/inspection_year_utils.dart';
import '../widgets/craftnote_job_picker_modal.dart';
import '../widgets/craftnote_settings_dialog.dart';
import '../widgets/craftnote_test_mode_switch.dart';
import '../widgets/app_log_dialog.dart';
import '../services/craftnote_project_cache_service.dart';
import '../services/craftnote_sync_service.dart';
import '../widgets/import_report_dialog.dart';
import '../widgets/export_center_dialog.dart';
import 'inspection_doors_page.dart';
import 'inspection_windows_page.dart';
import 'inspection_rwa_page.dart';
import 'new_door_page.dart';
import 'door_history_page.dart';
import 'main_navigation_page.dart';
import '../utils/building_section_helper.dart';
import '../utils/date_format_helper.dart';

class MasterDoorsPage extends StatefulWidget {
  const MasterDoorsPage({super.key});

  @override
  State<MasterDoorsPage> createState() => _MasterDoorsPageState();
}

enum MasterViewMode { customerInspections, doorInventory }

enum ErrorFilterOption { all, withErrors, errorFree }

enum ErrorSortOption { defaultSort, mostErrors, leastErrors }

class _MasterDoorsPageState extends State<MasterDoorsPage> {
  MasterViewMode _viewMode = MasterViewMode.customerInspections;
  ErrorFilterOption _errorFilter = ErrorFilterOption.all;
  ErrorSortOption _errorSort = ErrorSortOption.defaultSort;
  List<Map<String, dynamic>> _masterDoors = [];
  List<Map<String, dynamic>> _inspections = [];
  List<Map<String, String>> _projects = [
    {'projectNumber': 'Alle', 'objectAddress': ''}
  ];
  String _selectedProject = 'Alle';
  bool _isLoading = true;
  bool _isProcessing = false;
  int _loadSeq = 0;
  final TextEditingController _searchController = TextEditingController();
  final Set<int> _selectedDoorIds = {};
  final Set<int> _selectedInspectionIds = {};

  final KinchiApiService _apiService = KinchiApiService();
  final CraftnoteSyncService _craftnoteSyncService = CraftnoteSyncService();

  @override
  void initState() {
    super.initState();
    MainNavigationPage.activeTabNotifier.addListener(_onTabChanged);
    _loadData(isInitial: true);
  }

  void _onTabChanged() {
    if (MainNavigationPage.activeTabNotifier.value == 0 && mounted) {
      _loadData();
    }
  }

  @override
  void dispose() {
    MainNavigationPage.activeTabNotifier.removeListener(_onTabChanged);
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadData({bool isInitial = false}) async {
    final int seq = ++_loadSeq;
    if (isInitial || (_masterDoors.isEmpty && _inspections.isEmpty)) {
      if (mounted) setState(() => _isLoading = true);
    }
    try {
      final projectsList = await DatabaseService.getAllMasterProjects();
      final doorsList = await DatabaseService.searchMasterDoorsDetailed(
        query: _searchController.text,
        projectFilter: _selectedProject,
      );
      final inspectionsList = await DatabaseService.searchInspections(
        _searchController.text,
        projectFilter: _selectedProject,
      );

      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _projects = [
          {'projectNumber': 'Alle', 'objectAddress': ''},
          ...projectsList,
        ];
        final projectExists = _projects.any((p) {
          final projNum = p['projectNumber'] ?? '';
          final objAddr = p['objectAddress'] ?? '';
          final key = projNum.isNotEmpty ? projNum : objAddr;
          return key == _selectedProject || projNum == _selectedProject;
        });
        if (!projectExists) {
          _selectedProject = 'Alle';
        }
        _masterDoors = doorsList;
        _inspections = inspectionsList;
        // Prune hidden/deleted IDs from bulk selection sets
        final visibleDoorIds =
            _filteredMasterDoors.map((d) => d['id'] as int).toSet();
        _selectedDoorIds.removeWhere((id) => !visibleDoorIds.contains(id));
        final visibleInspIds =
            _inspections.map((i) => i['inspectionId'] as int).toSet();
        _selectedInspectionIds.removeWhere((id) => !visibleInspIds.contains(id));
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Fehler beim Laden: $e'),
            backgroundColor: Colors.red),
      );
    }
  }

  Future<void> _showCreateProjectDialog() async {
    final result = await CreateProjectDialog.show(context);
    if (result == true && mounted) {
      await _loadData();
    }
  }

  // ─────────────────────────────────────────────────────────────
  // CRAFTNOTE RESULT IMPORT (MANAGER)
  // ─────────────────────────────────────────────────────────────

  Future<void> _handleCraftnoteManagerImport() async {
    String? initialOrder;
    if (_selectedInspectionIds.isNotEmpty) {
      final firstId = _selectedInspectionIds.first;
      final selectedInsp = _inspections.firstWhere(
        (i) => i['inspectionId'] == firstId,
        orElse: () => {},
      );
      initialOrder = selectedInsp['jobNumber']?.toString() ??
          selectedInsp['auftragsnummer']?.toString();
    }

    final result = await CraftnoteJobPickerModal.show(
      context,
      initialOrderNumber: initialOrder,
      isManagerMode: true,
    );

    if (result != null && result.success) {
      await _loadData();
      if (!mounted) return;
      if (result.report != null) {
        await ImportReportDialog.show(context, result.report!);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(result.message),
            backgroundColor: Colors.green,
          ),
        );
      }
    }
  }

  // ─────────────────────────────────────────────────────────────
  // PACKAGE EXPORT (TECHNICIAN DB PACKAGES)
  // ─────────────────────────────────────────────────────────────

  Future<void> _handleExportSelectedInspections() async {
    if (_selectedInspectionIds.isEmpty) return;
    setState(() => _isProcessing = true);
    try {
      final exportPath = await DatabaseService.exportJobPackage(
          _selectedInspectionIds.toList());
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                '${_selectedInspectionIds.length} Prüfpaket(e) exportiert:\n$exportPath'),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 5),
          ),
        );
        setState(() => _selectedInspectionIds.clear());
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Export fehlgeschlagen: $e'),
              backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  /// Exports selected inspection job package(s) directly to Craftnote with full feedback window.
  Future<void> _handleCraftnoteExportToCloud() async {
    if (_selectedInspectionIds.isEmpty) return;

    setState(() => _isProcessing = true);
    final results = <CraftnoteSyncResult>[];
    try {
      for (final id in _selectedInspectionIds) {
        final res = await _craftnoteSyncService.exportInspectionFromMasterDb(
          inspectionId: id,
          syncPhotos: true,
        );
        results.add(res);
      }

      if (mounted) {
        setState(() => _selectedInspectionIds.clear());
        await _loadData();
        if (!mounted) return;

        if (results.length == 1) {
          final res = results.first;
          await showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Row(
                children: [
                  Icon(
                    res.isQueuedOffline
                        ? Icons.cloud_queue
                        : (res.success
                            ? Icons.cloud_done
                            : Icons.error_outline),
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
        } else {
          final succeeded =
              results.where((r) => r.success && !r.isQueuedOffline).length;
          final queued = results.where((r) => r.isQueuedOffline).length;
          final failed = results.where((r) => !r.success).length;
          final summary =
              '$succeeded erfolgreich übertragen, $queued offline eingereiht, $failed fehlgeschlagen.';
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(summary),
              backgroundColor: failed == 0 ? Colors.green : Colors.orange,
              duration: const Duration(seconds: 5),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Fehler beim Export nach Craftnote: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _handleExportSelectedDoors() async {
    if (_selectedDoorIds.isEmpty) return;
    setState(() => _isProcessing = true);
    try {
      final exportPath =
          await DatabaseService.exportDoorsPackage(_selectedDoorIds.toList());
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Prüfpaket für ${_selectedDoorIds.length} Tür(en) exportiert:\n$exportPath'),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 5),
          ),
        );
        setState(() => _selectedDoorIds.clear());
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Export fehlgeschlagen: $e'),
              backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  // ─────────────────────────────────────────────────────────────
  // GAEB EXPORT & CLOUD UPLOAD
  // ─────────────────────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> _prepareGaebExportData(
      List<int> inspectionIds) async {
    List<Map<String, dynamic>> flatExportList = [];
    for (int inspectionId in inspectionIds) {
      final doors =
          await DatabaseService.getDoorsByInspectionIds([inspectionId]);
      final junctionList =
          await DatabaseService.getInspectionDoorsByInspectionId(inspectionId);
      final List<int> junctionIds =
          junctionList.map((j) => j['id'] as int).toList();
      final allErrors =
          await DatabaseService.getErrorsForInspectionDoorIds(junctionIds);

      for (var door in doors) {
        final junction = junctionList.firstWhere(
          (j) => j['doorId'] == door.id,
          orElse: () => <String, dynamic>{},
        );
        if (junction.isEmpty) continue;

        final doorErrors = allErrors
            .where((e) => e['inspectionDoorId'] == junction['id'])
            .map((e) => {
                  'code': e['code']?.toString() ?? 'MISSING_CODE',
                  'description': e['description']?.toString() ??
                      'Fehlerbeschreibung fehlt',
                })
            .toList();

        flatExportList.add({
          'door': door,
          'errors': doorErrors,
        });
      }
    }
    return flatExportList;
  }

  Future<void> _handleGaebExport(
      {required bool isXml, List<int>? targetInspectionIds}) async {
    final ids = targetInspectionIds ?? _selectedInspectionIds.toList();
    if (ids.isEmpty) return;

    setState(() => _isProcessing = true);
    try {
      final inspection = _inspections.firstWhere(
        (i) => ids.contains(i['inspectionId']),
        orElse: () => _inspections.first,
      );

      final service = GaebExportService(
        customer: inspection['clientName'] ?? 'Unbekannt',
        projectName: inspection['objectAddress'] ?? 'Unbekannt',
        jobNumber: inspection['jobNumber'] ?? 'MultiJob',
      );

      final data = await _prepareGaebExportData(ids);
      final File file = isXml
          ? await service.exportToXml(data)
          : await service.exportToD83(data);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                '${isXml ? "GAEB XML" : "GAEB 90"} exportiert:\n${file.path}'),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 5),
          ),
        );

        final cloudResult = await _confirmCloudUpload();
        if (cloudResult != null && mounted) {
          await _uploadToCloud(file, service.jobNumber, cloudResult);
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('GAEB-Export fehlgeschlagen: $e'),
              backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _uploadToCloud(
      File file, String jobNumber, int directoryId) async {
    if (!mounted) return;
    try {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Datei wird in die Cloud hochgeladen...')),
      );
      final docId = await _apiService.uploadGaebFile(file.path, directoryId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Cloud-Upload erfolgreich (Dokument ID: $docId)'),
            backgroundColor: Colors.blue,
          ),
        );
      }
    } catch (e) {
      String msg = 'Netzwerkfehler: $e';
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Cloud-Upload fehlgeschlagen: $msg'),
              backgroundColor: Colors.orange),
        );
      }
    }
  }

  Future<int?> _confirmCloudUpload() async {
    final userCredentials = await _showUserSelectionDialog();
    if (userCredentials == null) return null;

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Anmeldung am Cloud-Dienst...')));
    }
    try {
      final loggedIn = await _apiService.login(
          userCredentials['username']!, userCredentials['password']!);
      if (!loggedIn) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Login fehlgeschlagen.'),
              backgroundColor: Colors.orange));
        }
        return null;
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Login-Fehler: $e'), backgroundColor: Colors.orange));
      }
      return null;
    }

    List<dynamic> fetchedDirectories = [];
    try {
      fetchedDirectories = await _apiService.getDirectories();
      if (fetchedDirectories.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Keine Verzeichnisse gefunden.'),
              backgroundColor: Colors.orange));
        }
        return null;
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Fehler beim Laden: $e'),
            backgroundColor: Colors.orange));
      }
      return null;
    }

    return await _showDirectorySelectionDialog(fetchedDirectories);
  }

  Future<Map<String, String>?> _showUserSelectionDialog() async {
    final usernameController = TextEditingController();
    final passwordController = TextEditingController();
    bool obscurePassword = true;
    try {
      return await showDialog<Map<String, String>?>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, setDialogState) {
            final canSubmit = usernameController.text.trim().isNotEmpty &&
                passwordController.text.isNotEmpty;
            return AlertDialog(
              title: const Text('Cloud-Anmeldung'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: usernameController,
                    decoration: const InputDecoration(
                      labelText: 'Benutzername (E-Mail)',
                      border: OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.emailAddress,
                    onChanged: (_) => setDialogState(() {}),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: passwordController,
                    obscureText: obscurePassword,
                    decoration: InputDecoration(
                      labelText: 'Passwort',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        icon: Icon(obscurePassword
                            ? Icons.visibility
                            : Icons.visibility_off),
                        onPressed: () => setDialogState(
                            () => obscurePassword = !obscurePassword),
                      ),
                    ),
                    onChanged: (_) => setDialogState(() {}),
                  ),
                ],
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, null),
                    child: const Text('Überspringen')),
                ElevatedButton(
                  onPressed: !canSubmit
                      ? null
                      : () => Navigator.pop(context, {
                            'username': usernameController.text.trim(),
                            'password': passwordController.text,
                          }),
                  child: const Text('Weiter'),
                ),
              ],
            );
          },
        ),
      );
    } finally {
      usernameController.dispose();
      passwordController.dispose();
    }
  }

  Future<int?> _showDirectorySelectionDialog(List<dynamic> directories) async {
    int? selectedId;
    return await showDialog<int?>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Cloud-Verzeichnis wählen'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: directories.length,
              itemBuilder: (context, index) {
                final dir = directories[index];
                return RadioListTile<int>(
                  title: Text(dir['name'] ?? 'Unbenannt'),
                  subtitle: Text('ID: ${dir['id']}'),
                  value: dir['id'] as int,
                  groupValue: selectedId,
                  onChanged: (val) => setDialogState(() => selectedId = val),
                );
              },
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, null),
                child: const Text('Abbrechen')),
            ElevatedButton(
              onPressed: selectedId == null
                  ? null
                  : () => Navigator.pop(context, selectedId),
              child: const Text('Hochladen'),
            ),
          ],
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────
  Future<void> _handleSyncCraftnoteProjects() async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => const AlertDialog(
        content: Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: 20),
            Text('Synchronisiere Craftnote-Projekte...'),
          ],
        ),
      ),
    );

    try {
      final count = await CraftnoteProjectCacheService.syncActiveProjects();
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                '$count aktive Craftnote-Projekte erfolgreich synchronisiert.'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Synchronisation fehlgeschlagen: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  // PURGE ALL
  // ─────────────────────────────────────────────────────────────

  Future<void> _handlePurgeAll() async {
    final bool confirm = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Alle Auftragsdaten löschen?'),
            content: const Text(
              'Dies wird ALLE Aufträge, Prüfungsdetails und Fehlerzuordnungen (Türen, Fenster und RWA-Anlagen) löschen.\n\n'
              'Stammdaten (Türen, Fenster, RWA-Anlagen) und der Fehlerkatalog bleiben erhalten.',
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Abbrechen')),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Alles löschen',
                    style: TextStyle(color: Colors.red)),
              ),
            ],
          ),
        ) ??
        false;
    if (confirm) {
      setState(() => _isProcessing = true);
      try {
        await DatabaseService.purgeAllInspections();
        _selectedDoorIds.clear();
        _selectedInspectionIds.clear();
        await _loadData();
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Fehler beim Löschen: $e'),
              backgroundColor: Colors.red,
            ),
          );
        }
      } finally {
        if (mounted) setState(() => _isProcessing = false);
      }
    }
  }

  // ─────────────────────────────────────────────────────────────
  // SELECTION & DELETION
  // ─────────────────────────────────────────────────────────────

  void _toggleDoorSelection(int doorId) {
    setState(() {
      if (_selectedDoorIds.contains(doorId)) {
        _selectedDoorIds.remove(doorId);
      } else {
        _selectedDoorIds.add(doorId);
      }
    });
  }

  List<Map<String, dynamic>> get _filteredMasterDoors {
    List<Map<String, dynamic>> list = List.from(_masterDoors);
    if (_errorFilter == ErrorFilterOption.withErrors) {
      list = list.where((d) {
        final count = (d['openErrorCount'] as num?)?.toInt() ??
            (d['totalErrorCount'] as num?)?.toInt() ??
            0;
        return count > 0;
      }).toList();
    } else if (_errorFilter == ErrorFilterOption.errorFree) {
      list = list.where((d) {
        final count = (d['openErrorCount'] as num?)?.toInt() ??
            (d['totalErrorCount'] as num?)?.toInt() ??
            0;
        return count == 0;
      }).toList();
    }
    return list;
  }

  void _selectAllDoors() {
    setState(() {
      final visibleIds =
          _filteredMasterDoors.map((d) => d['id'] as int).toSet();
      final allVisibleSelected = visibleIds.isNotEmpty &&
          visibleIds.every((id) => _selectedDoorIds.contains(id));
      if (allVisibleSelected) {
        _selectedDoorIds.removeAll(visibleIds);
      } else {
        _selectedDoorIds
          ..clear()
          ..addAll(visibleIds);
      }
    });
  }

  void _toggleInspectionSelection(int inspectionId) {
    setState(() {
      if (_selectedInspectionIds.contains(inspectionId)) {
        _selectedInspectionIds.remove(inspectionId);
      } else {
        _selectedInspectionIds.add(inspectionId);
      }
    });
  }

  void _toggleCustomerInspections(List<int> inspectionIds) {
    setState(() {
      final allSelected =
          inspectionIds.every((id) => _selectedInspectionIds.contains(id));
      if (allSelected) {
        _selectedInspectionIds.removeAll(inspectionIds);
      } else {
        _selectedInspectionIds.addAll(inspectionIds);
      }
    });
  }

  Future<void> _handleDeleteSelectedDoors() async {
    if (_selectedDoorIds.isEmpty || _isProcessing) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Türen aus Haupt-DB löschen'),
        content: Text(
          'Möchten Sie ${_selectedDoorIds.length} ausgewählte Tür(en) und alle zugehörigen '
          'Prüfungsdaten unwiderruflich aus der Haupt-Datenbank löschen?',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Abbrechen')),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Löschen'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      setState(() => _isProcessing = true);
      try {
        await DatabaseService.deleteDoors(_selectedDoorIds.toList());
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Türen erfolgreich gelöscht.')),
          );
          _selectedDoorIds.clear();
          await _loadData();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text('Fehler beim Löschen: $e'),
                backgroundColor: Colors.red),
          );
        }
      } finally {
        if (mounted) setState(() => _isProcessing = false);
      }
    }
  }

  Future<void> _handleDeleteSelectedInspections() async {
    if (_selectedInspectionIds.isEmpty || _isProcessing) return;

    final selectedRows = _inspections
        .where((i) => _selectedInspectionIds.contains(i['inspectionId']))
        .toList();
    final int lockedOrDoneCount = selectedRows.where((i) {
      final locked =
          InspectionYearUtils.isInspectionLocked(i['isLocked'], i['date']);
      final isDone =
          (i['orderType'] ?? '').toString().trim().toLowerCase() == 'erledigt';
      return locked || isDone;
    }).length;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Aufträge löschen'),
        content: Text(
          'Möchten Sie ${_selectedInspectionIds.length} Auftrag/Aufträge und alle zugehörigen '
          'Prüfungsdaten unwiderruflich löschen?'
          '${lockedOrDoneCount > 0 ? '\n\n⚠️ Achtung: $lockedOrDoneCount ausgewählte(r) Auftrag/Aufträge sind gesperrt oder als "Erledigt" archiviert!' : ''}',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Abbrechen')),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Löschen'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      setState(() => _isProcessing = true);
      try {
        await DatabaseService.deleteInspections(
            _selectedInspectionIds.toList());
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Aufträge erfolgreich gelöscht.')),
          );
          _selectedInspectionIds.clear();
          await _loadData();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text('Fehler beim Löschen: $e'),
                backgroundColor: Colors.red),
          );
        }
      } finally {
        if (mounted) setState(() => _isProcessing = false);
      }
    }
  }

  // ─────────────────────────────────────────────────────────────
  // BUILD METHOD
  // ─────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final bool isDoorSelectionMode = _selectedDoorIds.isNotEmpty;
    final bool isInspectionSelectionMode = _selectedInspectionIds.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: isDoorSelectionMode
            ? Text('${_selectedDoorIds.length} Türen ausgewählt')
            : isInspectionSelectionMode
                ? Text('${_selectedInspectionIds.length} Aufträge ausgewählt')
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Master-Portal (Manager)',
                          style: TextStyle(fontSize: 18)),
                      Text(
                        AppVersionService.getCompactVersionInfo(
                            isManager: true),
                        style: const TextStyle(
                            fontSize: 11, color: Colors.white70),
                      ),
                    ],
                  ),
        leading: (isDoorSelectionMode || isInspectionSelectionMode)
            ? IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => setState(() {
                  _selectedDoorIds.clear();
                  _selectedInspectionIds.clear();
                }),
              )
            : null,
        actions: [
          if (isDoorSelectionMode) ...[
            IconButton(
              icon: Icon(_filteredMasterDoors.isNotEmpty &&
                      _filteredMasterDoors.every(
                          (d) => _selectedDoorIds.contains(d['id'] as int))
                  ? Icons.check_box
                  : Icons.check_box_outline_blank),
              tooltip: 'Alle auswählen',
              onPressed: _isProcessing ? null : _selectAllDoors,
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.red),
              tooltip: 'Ausgewählte löschen',
              onPressed: _isProcessing ? null : _handleDeleteSelectedDoors,
            ),
          ] else if (isInspectionSelectionMode) ...[
            IconButton(
              icon: Icon(_inspections.isNotEmpty &&
                      _inspections.every((i) => _selectedInspectionIds
                          .contains(i['inspectionId'] as int))
                  ? Icons.check_box
                  : Icons.check_box_outline_blank),
              tooltip: 'Alle auswählen',
              onPressed: _isProcessing
                  ? null
                  : () {
                      setState(() {
                        if (_selectedInspectionIds.length ==
                            _inspections.length) {
                          _selectedInspectionIds.clear();
                        } else {
                          _selectedInspectionIds.addAll(_inspections
                              .map((i) => i['inspectionId'] as int));
                        }
                      });
                    },
            ),
            IconButton(
              icon: const Icon(Icons.upload_file),
              tooltip: 'Prüfpakete exportieren',
              onPressed:
                  _isProcessing ? null : _handleExportSelectedInspections,
            ),
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert),
              tooltip: 'Weitere Export-Optionen',
              onSelected: (val) {
                if (val == 'gaeb_xml') {
                  _handleGaebExport(isXml: true);
                } else if (val == 'gaeb_d83') {
                  _handleGaebExport(isXml: false);
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem(
                  value: 'gaeb_xml',
                  child: Text('Als GAEB XML exportieren'),
                ),
                PopupMenuItem(
                  value: 'gaeb_d83',
                  child: Text('Als GAEB 90 (.D83) exportieren'),
                ),
              ],
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.red),
              tooltip: 'Ausgewählte löschen',
              onPressed:
                  _isProcessing ? null : _handleDeleteSelectedInspections,
            ),
          ] else ...[
            IconButton(
              icon: const Icon(Icons.domain_add, color: Colors.greenAccent),
              tooltip: 'Neues Projekt / Leere Techniker-Vorlage anlegen',
              onPressed: _isProcessing ? null : _showCreateProjectDialog,
            ),
            IconButton(
              icon: const Icon(Icons.cloud_download, color: Colors.blueAccent),
              tooltip: 'Prüfergebnis aus Craftnote importieren (*ergebnis*.db)',
              onPressed: _isProcessing ? null : _handleCraftnoteManagerImport,
            ),
            IconButton(
              icon: const Icon(Icons.drive_file_move_outlined,
                  color: Colors.indigoAccent),
              tooltip: 'Export-Center & Berichte (PDF, Excel, Craftnote, GAEB)',
              onPressed: _isProcessing
                  ? null
                  : () async {
                      await ExportCenterDialog.show(context,
                          isManagerMode: true);
                      if (mounted) await _loadData();
                    },
            ),
            IconButton(
              icon: const Icon(Icons.receipt_long_outlined,
                  color: Colors.tealAccent),
              tooltip: 'Anwendungsprotokoll (Log) anzeigen & herunterladen',
              onPressed: () => AppLogDialog.show(context),
            ),
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert),
              tooltip: 'Weitere Aktionen & Einstellungen',
              constraints: const BoxConstraints(minWidth: 260, maxWidth: 320),
              onSelected: (value) async {
                switch (value) {
                  case 'craftnote_settings':
                    final changed = await CraftnoteSettingsDialog.show(context);
                    if (changed == true && mounted) setState(() {});
                    break;
                  case 'sync_craftnote':
                    if (!_isProcessing) await _handleSyncCraftnoteProjects();
                    break;
                  case 'batch_migration':
                    if (!_isProcessing) {
                      await BatchMigrationDialog.show(context,
                          onMigrationCompleted: _loadData);
                    }
                    break;
                  case 'migration_audit':
                    await MigrationLogDialog.show(context);
                    break;
                  case 'app_logs':
                    await AppLogDialog.show(context);
                    break;
                  case 'app_info':
                    final restored =
                        await AppVersionDialog.show(context, isManager: true);
                    if (restored == true && mounted) await _loadData();
                    break;
                  case 'purge_all':
                    if (!_isProcessing) await _handlePurgeAll();
                    break;
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem(
                  value: 'craftnote_settings',
                  child: Row(
                    children: [
                      Icon(Icons.cloud_sync,
                          size: 20, color: Colors.blueAccent),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Craftnote API-Einstellungen',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'sync_craftnote',
                  child: Row(
                    children: [
                      Icon(Icons.sync, size: 20, color: Colors.teal),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Craftnote-Katalog abgleichen',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'batch_migration',
                  child: Row(
                    children: [
                      Icon(Icons.drive_folder_upload, size: 20),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Daten-Migration & Import',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'migration_audit',
                  child: Row(
                    children: [
                      Icon(Icons.published_with_changes,
                          size: 20, color: Colors.deepPurpleAccent),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Migrations-Audit & DB-Reparatur',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'app_logs',
                  child: Row(
                    children: [
                      Icon(Icons.receipt_long, size: 20, color: Colors.teal),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Anwendungsprotokoll (Log)',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'app_info',
                  child: Row(
                    children: [
                      Icon(Icons.info_outline, size: 20),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'App-Info & Version',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                PopupMenuDivider(),
                PopupMenuItem(
                  value: 'purge_all',
                  child: Row(
                    children: [
                      Icon(Icons.delete_sweep_outlined,
                          size: 20, color: Colors.red),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Alle Auftragsdaten löschen',
                          style: TextStyle(color: Colors.red),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Aktualisieren',
              onPressed: _loadData,
            ),
          ],
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              // Segmented Switcher: Projekte & Aufträge vs. Türen-Inventar
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
                child: SegmentedButton<MasterViewMode>(
                  segments: const [
                    ButtonSegment<MasterViewMode>(
                      value: MasterViewMode.customerInspections,
                      icon: Icon(Icons.domain_outlined),
                      label: Text('Projekte & Aufträge'),
                    ),
                    ButtonSegment<MasterViewMode>(
                      value: MasterViewMode.doorInventory,
                      icon: Icon(Icons.door_front_door_outlined),
                      label: Text('Türen-Inventar'),
                    ),
                  ],
                  selected: {_viewMode},
                  onSelectionChanged: (newSelection) {
                    setState(() {
                      _viewMode = newSelection.first;
                      _selectedDoorIds.clear();
                      _selectedInspectionIds.clear();
                    });
                  },
                ),
              ),

              // Unified Single Search Bar & Project Dropdown Filter
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final bool isNarrow = constraints.maxWidth < 600;
                    final projectDropdown = _projects.length > 1
                        ? DropdownButtonFormField<String>(
                            initialValue: _projects.any((p) {
                              final projNum = p['projectNumber'] ?? '';
                              final objAddr = p['objectAddress'] ?? '';
                              final k = projNum.isNotEmpty ? projNum : objAddr;
                              return k == _selectedProject ||
                                  projNum == _selectedProject;
                            })
                                ? _selectedProject
                                : 'Alle',
                            isExpanded: true,
                            decoration: InputDecoration(
                              prefixIcon: const Icon(Icons.domain,
                                  size: 18, color: Colors.blueAccent),
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                              isDense: true,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide:
                                    BorderSide(color: Colors.grey.shade300),
                              ),
                              filled: true,
                              fillColor: Colors.grey.shade50,
                            ),
                            items: (() {
                              final seenKeys = <String>{};
                              final deduped = <DropdownMenuItem<String>>[];
                              for (final proj in _projects) {
                                final projNum = proj['projectNumber'] ?? '';
                                final objAddr = proj['objectAddress'] ?? '';
                                final projKey = projNum.isNotEmpty
                                    ? projNum
                                    : (objAddr.isNotEmpty ? objAddr : 'Alle');
                                if (!seenKeys.add(projKey)) continue;
                                String labelText = 'Alle Projekte';
                                if (projKey != 'Alle') {
                                  if (projNum.isNotEmpty &&
                                      objAddr.isNotEmpty) {
                                    labelText = '$projNum ($objAddr)';
                                  } else if (projNum.isNotEmpty) {
                                    labelText = projNum;
                                  } else {
                                    labelText = objAddr;
                                  }
                                }
                                deduped.add(DropdownMenuItem<String>(
                                  value: projKey,
                                  child: Text(
                                    labelText,
                                    style: const TextStyle(fontSize: 13),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ));
                              }
                              return deduped;
                            })(),
                            onChanged: (newProj) {
                              if (newProj != null) {
                                setState(() => _selectedProject = newProj);
                                _loadData();
                              }
                            },
                          )
                        : null;

                    final searchField = TextField(
                      controller: _searchController,
                      decoration: InputDecoration(
                        hintText:
                            'Suchen (Adresse, Auftragsnr., Projekt, Kunde, Tür, Alias, Raum)...',
                        hintStyle: TextStyle(
                            fontSize: 13, color: Colors.grey.shade600),
                        prefixIcon: const Icon(Icons.search, size: 20),
                        suffixIcon: _searchController.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  setState(() {
                                    _searchController.clear();
                                  });
                                  _loadData();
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
                        _loadData();
                      },
                    );

                    if (projectDropdown == null) {
                      return searchField;
                    }

                    if (isNarrow) {
                      return Column(
                        children: [
                          searchField,
                          const SizedBox(height: 6),
                          projectDropdown,
                        ],
                      );
                    } else {
                      return Row(
                        children: [
                          Expanded(
                            flex: 5,
                            child: searchField,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            flex: 4,
                            child: projectDropdown,
                          ),
                        ],
                      );
                    }
                  },
                ),
              ),

              const Divider(height: 1),

              // Main View Content
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : _viewMode == MasterViewMode.customerInspections
                        ? _buildProjectInspectionsView()
                        : _buildDoorInventoryView(),
              ),
            ],
          ),

          // Processing Overlay
          if (_isProcessing)
            Container(
              color: Colors.black38,
              child: const Center(
                child: Card(
                  child: Padding(
                    padding: EdgeInsets.all(24.0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 16),
                        Text('Vorgang wird ausgeführt...'),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: isDoorSelectionMode
          ? BottomAppBar(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    onPressed: _isProcessing ? null : _handleDeleteSelectedDoors,
                    icon: const Icon(Icons.delete_outline, color: Colors.red),
                    tooltip: 'Auswahl löschen',
                  ),
                  const VerticalDivider(),
                  TextButton.icon(
                    onPressed:
                        _isProcessing ? null : _handleExportSelectedDoors,
                    icon: const Icon(Icons.upload_file),
                    label:
                        Text('Paket exportieren (${_selectedDoorIds.length})'),
                  ),
                ],
              ),
            )
          : isInspectionSelectionMode
              ? BottomAppBar(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      IconButton(
                        onPressed: _isProcessing
                            ? null
                            : _handleDeleteSelectedInspections,
                        icon:
                            const Icon(Icons.delete_outline, color: Colors.red),
                        tooltip: 'Auswahl löschen',
                      ),
                      const VerticalDivider(),
                      Tooltip(
                        message:
                            'Prüfergebnis aus Craftnote importieren (*ergebnis*.db)',
                        child: TextButton.icon(
                          onPressed: _isProcessing
                              ? null
                              : _handleCraftnoteManagerImport,
                          icon: const Icon(Icons.cloud_download,
                              color: Colors.blueAccent),
                          label: const Text('Craftnote Ergebnis',
                              style: TextStyle(color: Colors.blueAccent)),
                        ),
                      ),
                      const VerticalDivider(),
                      Tooltip(
                        message: 'Paket an Craftnote übertragen',
                        child: TextButton.icon(
                          onPressed: _isProcessing
                              ? null
                              : _handleCraftnoteExportToCloud,
                          icon: const Icon(Icons.cloud_upload,
                              color: Colors.orange),
                          label: const Text('An Craftnote senden',
                              style: TextStyle(color: Colors.orange)),
                        ),
                      ),
                      CraftnoteTestModeSwitch(
                        compact: true,
                        onChanged: (_) => setState(() {}),
                      ),
                      const VerticalDivider(),
                      Tooltip(
                        message: 'Export-Center & Berichte (Excel, Craftnote)',
                        child: TextButton.icon(
                          onPressed: _isProcessing
                              ? null
                              : () async {
                                  await ExportCenterDialog.show(
                                    context,
                                    initialInspectionId:
                                        _selectedInspectionIds.first,
                                    isManagerMode: true,
                                  );
                                  if (mounted) await _loadData();
                                },
                          icon: const Icon(Icons.drive_file_move_outlined,
                              color: Colors.indigoAccent),
                          label: const Text('Berichte & Export',
                              style: TextStyle(color: Colors.indigoAccent)),
                        ),
                      ),
                    ],
                  ),
                )
              : null,
      floatingActionButton: (isDoorSelectionMode || isInspectionSelectionMode)
          ? null
          : (_viewMode == MasterViewMode.customerInspections
              ? FloatingActionButton.extended(
                  heroTag: 'fab_create_project',
                  onPressed: _isProcessing ? null : _showCreateProjectDialog,
                  icon: const Icon(Icons.domain_add),
                  label: const Text('Neues Projekt / Vorlage'),
                  tooltip:
                      'Neues Projekt / Adresse mit leerer Techniker-Vorlage anlegen',
                )
              : FloatingActionButton(
                  heroTag: 'fab_master_doors',
                  tooltip: 'Neue Tür im Master anlegen',
                  onPressed: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) =>
                            const DoorInspectionForm(isManagerMode: true),
                      ),
                    );
                    _loadData();
                  },
                  child: const Icon(Icons.add),
                )),
    );
  }

  // ─────────────────────────────────────────────────────────────
  // VIEW 1: PROJEKTE & AUFTRÄGE PRO LIEGENSCHAFT
  // ─────────────────────────────────────────────────────────────

  Widget _buildProjectInspectionsView() {
    if (_inspections.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.domain_disabled_outlined,
                size: 64, color: Colors.grey.shade400),
            const SizedBox(height: 16),
            Text(
              _searchController.text.isNotEmpty || _selectedProject != 'Alle'
                  ? 'Keine passenden Projekte / Aufträge gefunden'
                  : 'Keine Aufträge in der Hauptdatenbank vorhanden',
              style: TextStyle(fontSize: 16, color: Colors.grey.shade700),
            ),
          ],
        ),
      );
    }

    final Map<String, List<Map<String, dynamic>>> grouped = {};
    for (final insp in _inspections) {
      final pNum = insp['projectNumber']?.toString().trim() ?? '';
      final addr = insp['objectAddress']?.toString().trim() ?? '';
      final client = insp['clientName']?.toString().trim() ?? '';

      String groupKey;
      if (pNum.isNotEmpty) {
        groupKey = addr.isNotEmpty ? '$pNum ($addr)' : pNum;
      } else if (addr.isNotEmpty) {
        groupKey = addr;
      } else if (client.isNotEmpty) {
        groupKey = CustomerNormalizer.getCanonicalName(client);
      } else {
        groupKey = 'Ohne Projektzuordnung';
      }

      grouped.putIfAbsent(groupKey, () => []).add(insp);
    }

    final projectKeys = grouped.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    return ListView.builder(
      key: const PageStorageKey('master_project_inspections_list'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      itemCount: projectKeys.length,
      itemBuilder: (context, index) {
        final projectGroupTitle = projectKeys[index];
        final projectInspections = grouped[projectGroupTitle]!;
        final totalDoors = projectInspections.fold<int>(
          0,
          (sum, item) => sum + ((item['doorCount'] as num?)?.toInt() ?? 0),
        );
        final totalWindows = projectInspections.fold<int>(
          0,
          (sum, item) => sum + ((item['windowCount'] as num?)?.toInt() ?? 0),
        );
        final totalRwa = projectInspections.fold<int>(
          0,
          (sum, item) => sum + ((item['rwaCount'] as num?)?.toInt() ?? 0),
        );

        final List<String> countsSummary = [];
        if (totalDoors > 0) countsSummary.add('$totalDoors Tür(en)');
        if (totalWindows > 0) countsSummary.add('$totalWindows Fenster');
        if (totalRwa > 0) countsSummary.add('$totalRwa RWA');
        final String countsStr = countsSummary.isNotEmpty
            ? ' • ${countsSummary.join(', ')} gesamt'
            : '';

        final clients = projectInspections
            .map((i) => i['clientName']?.toString().trim() ?? '')
            .where((c) => c.isNotEmpty)
            .toSet()
            .map((c) => CustomerNormalizer.getCanonicalName(c))
            .join(', ');

        final projectInspectionIds = projectInspections
            .map((job) => job['inspectionId'] as int)
            .toList();

        final bool isAllProjectSelected = projectInspectionIds.isNotEmpty &&
            projectInspectionIds
                .every((id) => _selectedInspectionIds.contains(id));
        final bool isAnyProjectSelected = projectInspectionIds
            .any((id) => _selectedInspectionIds.contains(id));

        return Card(
          margin: const EdgeInsets.symmetric(vertical: 6),
          elevation: 2,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: ExpansionTile(
            key: PageStorageKey('project_group_$projectGroupTitle'),
            initiallyExpanded: false,
            leading: Checkbox(
              value: isAllProjectSelected
                  ? true
                  : (isAnyProjectSelected ? null : false),
              tristate: true,
              onChanged: (_) =>
                  _toggleCustomerInspections(projectInspectionIds),
            ),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  margin: const EdgeInsets.only(right: 8),
                  decoration: BoxDecoration(
                    color: Colors.indigo.shade50,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(Icons.domain,
                      color: Colors.indigo.shade700, size: 20),
                ),
                Expanded(
                  child: Text(
                    projectGroupTitle,
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                ),
                TextButton.icon(
                  onPressed: () async {
                    final firstJob = projectInspections.first;
                    final pNum =
                        firstJob['projectNumber']?.toString().trim() ?? '';
                    final addr =
                        firstJob['objectAddress']?.toString().trim() ?? '';
                    final client =
                        firstJob['clientName']?.toString().trim() ?? '';
                    final section =
                        firstJob['buildingSection']?.toString().trim() ?? '';
                    final rawAsset =
                        firstJob['assetType']?.toString().trim().toLowerCase() ??
                            'door';
                    final initialAsset = (rawAsset == 'window' || rawAsset == 'rwa')
                        ? rawAsset
                        : 'door';
                    final created = await CreateProjectDialog.show(
                      context,
                      initialProjectNumber: pNum.isNotEmpty ? pNum : null,
                      initialObjectAddress: addr.isNotEmpty ? addr : null,
                      initialBuildingSection:
                          section.isNotEmpty ? section : null,
                      initialClientName: client.isNotEmpty ? client : null,
                      initialAssetType: initialAsset,
                    );
                    if (created == true && mounted) {
                      _loadData();
                    }
                  },
                  icon: const Icon(Icons.add_circle_outline,
                      color: Colors.blueAccent, size: 18),
                  label: const Text(
                    '+ Neuer Auftrag',
                    style: TextStyle(
                        color: Colors.blueAccent,
                        fontSize: 12,
                        fontWeight: FontWeight.bold),
                  ),
                ),
                TextButton.icon(
                  onPressed: _isProcessing
                      ? null
                      : () async {
                          final messenger = ScaffoldMessenger.of(context);
                          setState(() => _isProcessing = true);
                          try {
                            final exportPath =
                                await DatabaseService.exportJobPackage(
                                    projectInspectionIds);
                            if (mounted) {
                              messenger.showSnackBar(
                                SnackBar(
                                  content: Text(
                                      'Projektpaket ($projectGroupTitle) mit ${projectInspectionIds.length} Auftrag/Aufträgen exportiert:\n$exportPath'),
                                  backgroundColor: Colors.green,
                                  duration: const Duration(seconds: 5),
                                ),
                              );
                            }
                          } catch (e) {
                            if (mounted) {
                              messenger.showSnackBar(
                                SnackBar(
                                    content: Text('Export fehlgeschlagen: $e'),
                                    backgroundColor: Colors.red),
                              );
                            }
                          } finally {
                            if (mounted) setState(() => _isProcessing = false);
                          }
                        },
                  icon: const Icon(Icons.upload_file,
                      color: Colors.green, size: 18),
                  label: Text(
                    'Projektpaket (${projectInspectionIds.length})',
                    style: const TextStyle(
                        color: Colors.green,
                        fontSize: 12,
                        fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 2.0),
              child: Text(
                '${projectInspections.length} Auftrag/Aufträge$countsStr${clients.isNotEmpty ? ' • Kunde: $clients' : ''}',
                style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
              ),
            ),
            children: projectInspections.map((job) {
              final id = job['inspectionId'] as int;
              final isSelected = _selectedInspectionIds.contains(id);
              final bool locked = InspectionYearUtils.isInspectionLocked(
                  job['isLocked'], job['date']);
              final orderType = job['orderType']?.toString() ?? 'Wartung';
              final isReparatur = orderType == 'Reparatur';
              final isErledigt = orderType == 'Erledigt';
              final repairDateStr = job['repairDate']?.toString();

              final Color badgeBg = isErledigt
                  ? Colors.green.shade50
                  : (isReparatur
                      ? Colors.orange.shade100
                      : Colors.blue.shade50);
              final Color badgeBorder = isErledigt
                  ? Colors.green.shade400
                  : (isReparatur
                      ? Colors.orange.shade400
                      : Colors.blue.shade300);
              final Color badgeTextColor = isErledigt
                  ? Colors.green.shade900
                  : (isReparatur
                      ? Colors.orange.shade900
                      : Colors.blue.shade800);
              final IconData badgeIcon = isErledigt
                  ? Icons.task_alt
                  : (isReparatur
                      ? Icons.handyman_outlined
                      : Icons.build_circle_outlined);

              final jobNumberStr = (job['jobNumber'] ?? '').toString().trim();
              final jobNumberDisplay =
                  jobNumberStr.isNotEmpty ? jobNumberStr : 'N/A';
              final buildingSectionStr = BuildingSectionHelper.normalize(
                  job['buildingSection']?.toString());

              return Container(
                margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Material(
                  color: isSelected
                      ? Colors.blue.shade50.withValues(alpha: 0.3)
                      : Colors.transparent,
                  shape: RoundedRectangleBorder(
                    side: BorderSide(
                      color: isSelected
                          ? Colors.blue.shade400
                          : Colors.grey.shade200,
                      width: isSelected ? 1.5 : 1.0,
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    leading: Checkbox(
                      value: isSelected,
                      onChanged: (_) => _toggleInspectionSelection(id),
                    ),
                    title: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        Text(
                          'Auftrag: $jobNumberDisplay',
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 14),
                        ),
                        if (buildingSectionStr.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.deepPurple.shade50,
                              borderRadius: BorderRadius.circular(4),
                              border:
                                  Border.all(color: Colors.deepPurple.shade200),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.domain_outlined,
                                  size: 11,
                                  color: Colors.deepPurple.shade800,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  buildingSectionStr,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.deepPurple.shade800,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: badgeBg,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: badgeBorder),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                badgeIcon,
                                size: 11,
                                color: badgeTextColor,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                orderType,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: badgeTextColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                        GestureDetector(
                          onTap: () async {
                            await DatabaseService.setInspectionLockStatus(
                                id, !locked);
                            if (mounted) _loadData();
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: locked
                                  ? Colors.red.shade50
                                  : Colors.green.shade50,
                              border: Border.all(
                                  color: locked
                                      ? Colors.red.shade300
                                      : Colors.green.shade300),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  locked ? Icons.lock : Icons.lock_open,
                                  size: 11,
                                  color: locked
                                      ? Colors.red.shade900
                                      : Colors.green.shade900,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  locked ? 'Gesperrt' : 'Freigegeben',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: locked
                                        ? Colors.red.shade900
                                        : Colors.green.shade900,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (job['date'] != null &&
                            job['date'].toString().isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.grey.shade100,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              DateFormatHelper.formatDate(job['date']),
                              style: TextStyle(
                                  fontSize: 11, color: Colors.grey.shade700),
                            ),
                          ),
                      ],
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 4.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (job['clientName'] != null &&
                              job['clientName'].toString().isNotEmpty)
                            Text(
                              'Kunde: ${job['clientName']}',
                              style: TextStyle(
                                  fontSize: 12, color: Colors.grey.shade700),
                            ),
                          if (job['objectAddress'] != null &&
                              job['objectAddress'].toString().isNotEmpty)
                            Text(
                              'Objekt: ${job['objectAddress']}',
                              style: TextStyle(
                                  fontSize: 12, color: Colors.grey.shade700),
                            ),
                          if ((isReparatur || isErledigt) &&
                              repairDateStr != null &&
                              repairDateStr.isNotEmpty)
                            Text(
                              'Reparaturdatum: ${DateFormatHelper.formatDate(repairDateStr)}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: isErledigt
                                    ? Colors.green.shade900
                                    : Colors.orange.shade900,
                              ),
                            ),
                          Text(
                            (job['assetType']?.toString().toLowerCase() ==
                                    'window')
                                ? '${(job['windowCount'] as num?)?.toInt() ?? 0} Fenster erfasst'
                                : (job['assetType']?.toString().toLowerCase() ==
                                        'rwa')
                                    ? '${(job['rwaCount'] as num?)?.toInt() ?? 0} RWA-Anlagen erfasst'
                                    : '${(job['doorCount'] as num?)?.toInt() ?? 0} Türen erfasst',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: (job['assetType']
                                            ?.toString()
                                            .toLowerCase() ==
                                        'window')
                                    ? Colors.teal.shade800
                                    : (job['assetType']
                                                ?.toString()
                                                .toLowerCase() ==
                                            'rwa')
                                        ? Colors.deepOrange.shade800
                                        : Colors.blue.shade800),
                          ),
                        ],
                      ),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildCraftnoteStatusBadge(job),
                        const SizedBox(width: 4),
                        if (!isErledigt)
                          IconButton(
                            icon:
                                const Icon(Icons.task_alt, color: Colors.green),
                            tooltip:
                                'Als "Erledigt" abschließen & konsolidieren',
                            onPressed: _isProcessing
                                ? null
                                : () async {
                                    final jobNum =
                                        job['jobNumber']?.toString() ?? '';
                                    final projNum =
                                        job['projectNumber']?.toString();
                                    final assetTypeStr =
                                        job['assetType']?.toString();
                                    final displayJob =
                                        BuildingSectionHelper.formatJobDisplay(
                                            jobNum, buildingSectionStr);
                                    final confirmed = await showDialog<bool>(
                                          context: context,
                                          builder: (ctx) => AlertDialog(
                                            title: const Text(
                                                'Auftrag als "Erledigt" abschließen?'),
                                            content: Text(
                                              'Möchten Sie den Auftrag $displayJob wirklich als "Erledigt" konsolidieren und abschließen?',
                                            ),
                                            actions: [
                                              TextButton(
                                                onPressed: () =>
                                                    Navigator.pop(ctx, false),
                                                child: const Text('Abbrechen'),
                                              ),
                                              ElevatedButton(
                                                onPressed: () =>
                                                    Navigator.pop(ctx, true),
                                                style: ElevatedButton.styleFrom(
                                                  backgroundColor:
                                                      Colors.green.shade700,
                                                  foregroundColor: Colors.white,
                                                ),
                                                child:
                                                    const Text('Abschließen'),
                                              ),
                                            ],
                                          ),
                                        ) ??
                                        false;
                                    if (!confirmed || !mounted) return;
                                    setState(() => _isProcessing = true);
                                    try {
                                      await DatabaseService
                                          .consolidateJobToErledigt(
                                        jobNumber: jobNum,
                                        projectNumber: projNum,
                                        buildingSection: buildingSectionStr,
                                        assetType: assetTypeStr,
                                        preferredPrimaryId: id,
                                      );
                                      if (mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(
                                                'Auftrag $displayJob erfolgreich als "Erledigt" abgeschlossen.'),
                                            backgroundColor: Colors.green,
                                          ),
                                        );
                                        await _loadData();
                                      }
                                    } catch (e) {
                                      if (mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(
                                                'Fehler beim Abschließen des Auftrags: $e'),
                                            backgroundColor: Colors.red,
                                          ),
                                        );
                                      }
                                    } finally {
                                      if (mounted) {
                                        setState(() => _isProcessing = false);
                                      }
                                    }
                                  },
                          ),
                        IconButton(
                          icon: Icon(
                            locked ? Icons.lock : Icons.lock_open,
                            color: locked ? Colors.red : Colors.green,
                          ),
                          tooltip:
                              locked ? 'Auftrag entsperren' : 'Auftrag sperren',
                          onPressed: () async {
                            await DatabaseService.setInspectionLockStatus(
                                id, !locked);
                            if (mounted) _loadData();
                          },
                        ),
                        IconButton(
                          icon: const Icon(Icons.edit_outlined,
                              color: Colors.grey),
                          tooltip: 'Auftrag bearbeiten',
                          onPressed: () async {
                            final updated = await EditInspectionDialog.show(
                              context,
                              inspectionId: id,
                              initialData: job,
                              isManagerMode: true,
                            );
                            if (updated == true && mounted) {
                              _loadData();
                            }
                          },
                        ),
                        const Icon(Icons.chevron_right),
                      ],
                    ),
                    onLongPress: () => _toggleInspectionSelection(id),
                    onTap: () async {
                      if (_selectedInspectionIds.isNotEmpty) {
                        _toggleInspectionSelection(id);
                      } else {
                        final aType =
                            job['assetType']?.toString().toLowerCase();
                        final formattedJobTitle =
                            BuildingSectionHelper.formatJobDisplay(
                                job['jobNumber']?.toString() ?? '',
                                buildingSectionStr);
                        if (aType == 'window') {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => InspectionWindowsPage(
                                inspectionId: id,
                                title:
                                    '${job['projectNumber'] ?? job['clientName'] ?? ""} - $formattedJobTitle',
                                isManagerMode: true,
                              ),
                            ),
                          );
                        } else if (aType == 'rwa') {
                          final titlePrefix = (job['projectNumber']
                                      ?.toString()
                                      .trim()
                                      .isNotEmpty ??
                                  false)
                              ? job['projectNumber'].toString().trim()
                              : (job['clientName']?.toString().trim() ?? '');
                          final rwaTitle = titlePrefix.isNotEmpty &&
                                  formattedJobTitle.isNotEmpty
                              ? '$titlePrefix - $formattedJobTitle'
                              : (formattedJobTitle.isNotEmpty
                                  ? formattedJobTitle
                                  : (titlePrefix.isNotEmpty
                                      ? titlePrefix
                                      : 'RWA-Anlagen'));
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => InspectionRwaListPage(
                                inspectionId: id,
                                title: rwaTitle,
                                isManagerMode: true,
                              ),
                            ),
                          );
                        } else {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => InspectionDoorsPage(
                                inspectionId: id,
                                title:
                                    '${job['projectNumber'] ?? job['clientName'] ?? ""} - $formattedJobTitle',
                                isManagerMode: true,
                              ),
                            ),
                          );
                        }
                        _loadData();
                      }
                    },
                  ),
                ),
              );
            }).toList(),
          ),
        );
      },
    );
  }

  /// Displays the Craftnote upload status indicator (`C✓` in green when uploaded,
  /// orange `C⏳` when queued offline, or greyed-out `C✓` when not yet uploaded)
  /// right next to the "Erledigt" and "Sperre" icons in the Master Portal.
  Widget _buildCraftnoteStatusBadge(Map<String, dynamic> job) {
    final id = job['inspectionId'];
    final status =
        (job['craftnoteSyncStatus'] ?? 'none').toString().trim().toLowerCase();
    final lastSyncRaw = (job['craftnoteLastSyncTime'] ?? '').toString().trim();

    final bool isSynced = status == 'synced';
    final bool isQueued = status == 'queued';

    final Color bgColor;
    final Color borderColor;
    final Color fgColor;
    final String label;
    final String tooltip;

    if (isSynced) {
      bgColor = Colors.green.shade50;
      borderColor = Colors.green.shade400;
      fgColor = Colors.green.shade700;
      label = 'C✓';
      tooltip = lastSyncRaw.isNotEmpty
          ? 'Zu Craftnote hochgeladen (${DateFormatHelper.formatDate(lastSyncRaw)})'
          : 'Zu Craftnote hochgeladen';
    } else if (isQueued) {
      bgColor = Colors.orange.shade50;
      borderColor = Colors.orange.shade400;
      fgColor = Colors.orange.shade800;
      label = 'C⏳';
      tooltip = 'Craftnote-Upload in Warteschlange';
    } else {
      bgColor = Colors.grey.shade100;
      borderColor = Colors.grey.shade300;
      fgColor = Colors.grey.shade400;
      label = 'C✓';
      tooltip = 'Noch nicht zu Craftnote hochgeladen';
    }

    return Tooltip(
      message: tooltip,
      child: Container(
        key: Key('craftnote_status_badge_$id'),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: borderColor, width: 1.2),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: fgColor,
            letterSpacing: 0.2,
          ),
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────────────────────
  // VIEW 2: TÜREN-INVENTAR (ALL DOORS LIST)
  // ─────────────────────────────────────────────────────────────

  Widget _buildDoorInventoryView() {
    final isSelectionMode = _selectedDoorIds.isNotEmpty;

    // Apply Error Status Filter (shared with _selectAllDoors so hidden rows are never selected)
    final List<Map<String, dynamic>> displayDoors = _filteredMasterDoors;

    // Apply Error Status Sorting
    if (_errorSort == ErrorSortOption.mostErrors) {
      displayDoors.sort((a, b) {
        final countA = (a['openErrorCount'] as num?)?.toInt() ??
            (a['totalErrorCount'] as num?)?.toInt() ??
            0;
        final countB = (b['openErrorCount'] as num?)?.toInt() ??
            (b['totalErrorCount'] as num?)?.toInt() ??
            0;
        return countB.compareTo(countA); // Descending: Most open errors first
      });
    } else if (_errorSort == ErrorSortOption.leastErrors) {
      displayDoors.sort((a, b) {
        final countA = (a['openErrorCount'] as num?)?.toInt() ??
            (a['totalErrorCount'] as num?)?.toInt() ??
            0;
        final countB = (b['openErrorCount'] as num?)?.toInt() ??
            (b['totalErrorCount'] as num?)?.toInt() ??
            0;
        return countA.compareTo(
            countB); // Ascending: Least open errors / error-free first
      });
    } else {
      // Default: Hierarchical sort by Floor -> Room -> Door Number
      displayDoors.sort((aMap, bMap) {
        final doorA = Door.fromMap(aMap);
        final doorB = Door.fromMap(bMap);
        return CustomerNormalizer.compareDoors(doorA, doorB);
      });
    }

    final int totalCount = _masterDoors.length;
    final int shownCount = displayDoors.length;
    final int withErrorsCount = displayDoors
        .where((d) =>
            ((d['openErrorCount'] as num?)?.toInt() ??
                (d['totalErrorCount'] as num?)?.toInt() ??
                0) >
            0)
        .length;
    final int errorFreeCount = displayDoors
        .where((d) =>
            ((d['openErrorCount'] as num?)?.toInt() ??
                (d['totalErrorCount'] as num?)?.toInt() ??
                0) ==
            0)
        .length;
    final bool isFilterActive = _searchController.text.isNotEmpty ||
        _selectedProject != 'Alle' ||
        _errorFilter != ErrorFilterOption.all;

    return Column(
      children: [
        // Error Filter & Sort Control Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          color: Theme.of(context)
              .colorScheme
              .surfaceContainerHighest
              .withValues(alpha: 0.3),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                const Icon(Icons.filter_list, size: 16, color: Colors.grey),
                const SizedBox(width: 4),
                const Text('Mängelfilter:',
                    style:
                        TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                const SizedBox(width: 8),
                ChoiceChip(
                  label:
                      const Text('Alle Türen', style: TextStyle(fontSize: 11)),
                  selected: _errorFilter == ErrorFilterOption.all,
                  onSelected: (selected) {
                    if (selected) {
                      setState(() {
                        _errorFilter = ErrorFilterOption.all;
                        final vis = _filteredMasterDoors
                            .map((d) => d['id'] as int)
                            .toSet();
                        _selectedDoorIds.removeWhere((id) => !vis.contains(id));
                      });
                    }
                  },
                ),
                const SizedBox(width: 6),
                ChoiceChip(
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.warning_amber_rounded,
                          size: 14, color: Colors.red),
                      const SizedBox(width: 4),
                      const Text('Mit Mängeln', style: TextStyle(fontSize: 11)),
                    ],
                  ),
                  selected: _errorFilter == ErrorFilterOption.withErrors,
                  onSelected: (selected) {
                    if (selected) {
                      setState(() {
                        _errorFilter = ErrorFilterOption.withErrors;
                        final vis = _filteredMasterDoors
                            .map((d) => d['id'] as int)
                            .toSet();
                        _selectedDoorIds.removeWhere((id) => !vis.contains(id));
                      });
                    }
                  },
                ),
                const SizedBox(width: 6),
                ChoiceChip(
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.check_circle_outline,
                          size: 14, color: Colors.green),
                      const SizedBox(width: 4),
                      const Text('Mängelfrei', style: TextStyle(fontSize: 11)),
                    ],
                  ),
                  selected: _errorFilter == ErrorFilterOption.errorFree,
                  onSelected: (selected) {
                    if (selected) {
                      setState(() {
                        _errorFilter = ErrorFilterOption.errorFree;
                        final vis = _filteredMasterDoors
                            .map((d) => d['id'] as int)
                            .toSet();
                        _selectedDoorIds.removeWhere((id) => !vis.contains(id));
                      });
                    }
                  },
                ),
                const SizedBox(width: 16),
                const Icon(Icons.sort, size: 16, color: Colors.grey),
                const SizedBox(width: 4),
                const Text('Sortierung:',
                    style:
                        TextStyle(fontWeight: FontWeight.w600, fontSize: 12)),
                const SizedBox(width: 6),
                PopupMenuButton<ErrorSortOption>(
                  initialValue: _errorSort,
                  onSelected: (opt) => setState(() => _errorSort = opt),
                  child: Chip(
                    avatar: Icon(
                      _errorSort == ErrorSortOption.mostErrors
                          ? Icons.arrow_downward
                          : _errorSort == ErrorSortOption.leastErrors
                              ? Icons.arrow_upward
                              : Icons.swap_vert,
                      size: 14,
                      color: _errorSort == ErrorSortOption.mostErrors
                          ? Colors.red
                          : _errorSort == ErrorSortOption.leastErrors
                              ? Colors.green
                              : null,
                    ),
                    label: Text(
                      _errorSort == ErrorSortOption.mostErrors
                          ? 'Meiste Mängel zuerst'
                          : _errorSort == ErrorSortOption.leastErrors
                              ? 'Wenigste Mängel zuerst'
                              : 'Standard (Reihenfolge)',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: ErrorSortOption.defaultSort,
                      child: Text('Standard (Reihenfolge)'),
                    ),
                    PopupMenuItem(
                      value: ErrorSortOption.mostErrors,
                      child: Row(
                        children: [
                          Icon(Icons.arrow_downward,
                              color: Colors.red, size: 18),
                          SizedBox(width: 8),
                          Expanded(
                              child: Text('Meiste Mängel zuerst',
                                  overflow: TextOverflow.ellipsis)),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: ErrorSortOption.leastErrors,
                      child: Row(
                        children: [
                          Icon(Icons.arrow_upward,
                              color: Colors.green, size: 18),
                          SizedBox(width: 8),
                          Expanded(
                              child: Text('Wenigste Mängel zuerst',
                                  overflow: TextOverflow.ellipsis)),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const Divider(height: 1),

        // Metrics Summary Banner for Door Inventory
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          color: isFilterActive
              ? Colors.blue.shade50.withValues(alpha: 0.6)
              : Colors.grey.shade100,
          child: Row(
            children: [
              Icon(
                isFilterActive
                    ? Icons.filter_alt_outlined
                    : Icons.analytics_outlined,
                size: 18,
                color: isFilterActive
                    ? Colors.blue.shade800
                    : Colors.grey.shade700,
              ),
              const SizedBox(width: 8),
              Text(
                'Angezeigt: ',
                style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: Colors.grey.shade900),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color:
                      isFilterActive ? Colors.blue.shade700 : Colors.deepPurple,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '$shownCount Tür(en)',
                  style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 12),
                ),
              ),
              if (isFilterActive && totalCount != shownCount) ...[
                const SizedBox(width: 6),
                Text(
                  '(von $totalCount gesamt)',
                  style: TextStyle(
                      fontSize: 12,
                      color: Colors.grey.shade700,
                      fontStyle: FontStyle.italic),
                ),
              ],
              const Spacer(),
              Row(
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.red.shade50,
                      border: Border.all(color: Colors.red.shade200),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '$withErrorsCount mit Mängeln',
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Colors.red.shade900),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.green.shade50,
                      border: Border.all(color: Colors.green.shade200),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '$errorFreeCount mängelfrei',
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Colors.green.shade900),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1),

        // List Content
        Expanded(
          child: displayDoors.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.door_sliding_outlined,
                          size: 64, color: Colors.grey.shade400),
                      const SizedBox(height: 16),
                      Text(
                        _errorFilter == ErrorFilterOption.withErrors
                            ? 'Keine Türen mit Mängeln gefunden'
                            : _errorFilter == ErrorFilterOption.errorFree
                                ? 'Keine mängelfreien Türen gefunden'
                                : _searchController.text.isNotEmpty ||
                                        _selectedProject != 'Alle'
                                    ? 'Keine passenden Türen gefunden'
                                    : 'Keine Türen in der Hauptdatenbank vorhanden',
                        style: TextStyle(
                            fontSize: 16, color: Colors.grey.shade700),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  key: const PageStorageKey('master_door_inventory_list'),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  itemCount: displayDoors.length,
                  itemBuilder: (context, index) {
                    final doorMap = displayDoors[index];
                    final id = doorMap['id'] as int;
                    final door = Door.fromMap(doorMap);
                    final isSelected = _selectedDoorIds.contains(id);
                    final int errorCount =
                        (doorMap['openErrorCount'] as num?)?.toInt() ??
                            (doorMap['totalErrorCount'] as num?)?.toInt() ??
                            0;
                    final String clientName =
                        doorMap['clientName'] ?? 'Ohne Zuordnung';
                    final String jobNumber = doorMap['jobNumber'] ?? '';
                    final int? inspectionId = doorMap['inspectionId'] as int?;

                    return Card(
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      elevation: isSelected ? 4 : 1,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                      child: ListTile(
                        leading: isSelectionMode
                            ? Checkbox(
                                value: isSelected,
                                onChanged: (_) => _toggleDoorSelection(id),
                              )
                            : CircleAvatar(
                                backgroundColor: errorCount > 0
                                    ? Colors.red.shade100
                                    : Colors.green.shade100,
                                child: Icon(
                                  Icons.door_front_door,
                                  color: errorCount > 0
                                      ? Colors.red.shade800
                                      : Colors.green.shade800,
                                ),
                              ),
                        title: Row(
                          children: [
                            Text(
                              door.doorNumber.isNotEmpty
                                  ? 'Tür ${door.doorNumber}'
                                  : 'Tür ohne Nummer',
                              style:
                                  const TextStyle(fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(width: 8),
                            if (door.doorAlias != null &&
                                door.doorAlias!.isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.blue.shade50,
                                  border:
                                      Border.all(color: Colors.blue.shade300),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.qr_code,
                                        size: 12, color: Colors.blue.shade700),
                                    const SizedBox(width: 4),
                                    Text(
                                      door.doorAlias!,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.blue.shade800,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            const Spacer(),
                            if (errorCount > 0)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.red,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  '$errorCount ${errorCount == 1 ? "Mangel" : "Mängel"}',
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold),
                                ),
                              )
                            else
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.green.shade600,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: const Text(
                                  'Mängelfrei',
                                  style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold),
                                ),
                              ),
                          ],
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 4.0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Kunde: $clientName ${jobNumber.isNotEmpty ? "($jobNumber)" : ""}',
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: Colors.grey.shade800),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${door.floor.isNotEmpty ? "${door.floor} | " : ""}${door.roomDesignation.isNotEmpty ? door.roomDesignation : "Kein Raum"} ${door.roomNumber.isNotEmpty ? "(${door.roomNumber})" : ""}',
                                style: TextStyle(
                                    fontSize: 12, color: Colors.grey.shade600),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Typ: ${door.doorType} | Material: ${door.material} | Schließer: ${door.closerType}',
                                style: TextStyle(
                                    fontSize: 11, color: Colors.grey.shade600),
                              ),
                            ],
                          ),
                        ),
                        trailing: isSelectionMode
                            ? null
                            : Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.history_edu,
                                        color: Colors.blueGrey),
                                    tooltip: 'Tür-Akte & Historie',
                                    onPressed: () {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) =>
                                              DoorHistoryPage(doorId: id),
                                        ),
                                      );
                                    },
                                  ),
                                  const Icon(Icons.edit_note,
                                      color: Colors.grey),
                                ],
                              ),
                        onTap: () async {
                          if (isSelectionMode) {
                            _toggleDoorSelection(id);
                          } else {
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => DoorInspectionForm(
                                  door: door,
                                  isManagerMode: true,
                                  inspectionId: inspectionId,
                                ),
                              ),
                            );
                            _loadData();
                          }
                        },
                        onLongPress: () => _toggleDoorSelection(id),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
