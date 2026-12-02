import 'package:flutter/material.dart';
import '../models/models.dart';
import '../services/database_service.dart';
import '../services/local_database_service.dart';
import '../widgets/barcode_scanner_dialog.dart';
import 'gate_inspection_page.dart';
import 'new_gate_page.dart';

enum GateFilter {
  all,
  ok,
  defects,
}

class InspectionGateListPage extends StatefulWidget {
  final int inspectionId;
  final String title;
  final bool isManagerMode;

  const InspectionGateListPage({
    super.key,
    required this.inspectionId,
    required this.title,
    this.isManagerMode = false,
  });

  @override
  State<InspectionGateListPage> createState() => _InspectionGateListPageState();
}

class _InspectionGateListPageState extends State<InspectionGateListPage> {
  List<GateSystem> _gates = [];
  Map<int, int> _defectCounts = {};
  bool _isLoading = true;
  late String _appBarTitle;
  final TextEditingController _searchCtrl = TextEditingController();
  GateFilter _filter = GateFilter.all;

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

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      List<GateSystem> gates = [];
      Map<int, int> defectCounts = {};
      Map<String, dynamic>? inspection;

      if (widget.isManagerMode) {
        inspection = await DatabaseService.getInspectionById(widget.inspectionId);
        gates = await DatabaseService.getGateSystemsByInspectionId(
            widget.inspectionId);
        final junctions = await DatabaseService.getInspectionGatesByInspectionId(
            widget.inspectionId);
        for (final j in junctions) {
          final gateId = j['gateSystemId'] as int;
          final jId = j['id'] as int;
          final errs = await DatabaseService.getInspectionGateErrors(jId);
          defectCounts[gateId] = errs.length;
        }
      } else {
        inspection =
            await LocalDatabaseService.getInspectionById(widget.inspectionId);
        gates = await LocalDatabaseService.getGateSystemsByInspectionId(
            widget.inspectionId);
        final junctions =
            await LocalDatabaseService.getInspectionGatesByInspectionId(
                widget.inspectionId);
        for (final j in junctions) {
          final gateId = j['gateSystemId'] as int;
          final jId = j['id'] as int;
          final errs = await LocalDatabaseService.getInspectionGateErrors(jId);
          defectCounts[gateId] = errs.length;
        }
      }

      String updatedTitle = _appBarTitle;
      if (inspection != null) {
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

      if (mounted) {
        setState(() {
          _appBarTitle = updatedTitle;
          _gates = gates;
          _defectCounts = defectCounts;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Fehler beim Laden der Tore: $e'),
            backgroundColor: Colors.red,
          ),
        );
        setState(() => _isLoading = false);
      }
    }
  }

  List<GateSystem> get _filteredGates {
    var result = _gates;
    final query = _searchCtrl.text.trim().toLowerCase();

    if (query.isNotEmpty) {
      result = result.where((g) {
        return g.displayAlias.toLowerCase().contains(query) ||
            g.gateNumber.toLowerCase().contains(query) ||
            g.gateCategory.toLowerCase().contains(query) ||
            g.manufacturer.toLowerCase().contains(query) ||
            g.gateType.toLowerCase().contains(query) ||
            g.location.toLowerCase().contains(query) ||
            g.objectAddress.toLowerCase().contains(query) ||
            g.serialNumber.toLowerCase().contains(query);
      }).toList();
    }

    if (_filter == GateFilter.ok) {
      result = result
          .where((g) => (_defectCounts[g.id] ?? 0) == 0 && g.gateFunctionOK)
          .toList();
    } else if (_filter == GateFilter.defects) {
      result = result
          .where((g) => (_defectCounts[g.id] ?? 0) > 0 || !g.gateFunctionOK)
          .toList();
    }

    return result;
  }

  Future<void> _addNewGate() async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => NewGatePage(
          inspectionId: widget.inspectionId,
          isManagerMode: widget.isManagerMode,
        ),
      ),
    );
    if (changed == true) {
      _loadData();
    }
  }

  Future<void> _scanBarcode() async {
    final scanned = await BarcodeScannerDialog.show(context);
    if (scanned != null && scanned.isNotEmpty) {
      GateSystem? found = widget.isManagerMode
          ? await DatabaseService.findGateSystemByBarcode(scanned)
          : await LocalDatabaseService.findGateSystemByBarcode(scanned);

      if (found != null && mounted) {
        _openInspection(found);
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Kein Tor mit Barcode "$scanned" gefunden.')),
        );
      }
    }
  }

  Future<void> _openInspection(GateSystem gate) async {
    final gateId = gate.id;
    if (gateId == null) return;
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => GateInspectionPage(
          gateSystemId: gateId,
          inspectionId: widget.inspectionId,
          isManagerMode: widget.isManagerMode,
        ),
      ),
    );
    if (changed == true) {
      _loadData();
    }
  }

  @override
  Widget build(BuildContext context) {
    final displayList = _filteredGates;
    final okCount = _gates
        .where((g) => (_defectCounts[g.id] ?? 0) == 0 && g.gateFunctionOK)
        .length;
    final defectCount = _gates
        .where((g) => (_defectCounts[g.id] ?? 0) > 0 || !g.gateFunctionOK)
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
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Neu laden',
            onPressed: _loadData,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addNewGate,
        icon: const Icon(Icons.add),
        label: const Text('Tor anlegen'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12.0, 10.0, 12.0, 4.0),
            child: TextField(
              controller: _searchCtrl,
              decoration: InputDecoration(
                hintText:
                    'Suchen (Tor-Nr., Alias, Kategorie, Hersteller, Standort)...',
                hintStyle:
                    TextStyle(fontSize: 13, color: Colors.grey.shade600),
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear, size: 18),
                        onPressed: () => setState(() => _searchCtrl.clear()),
                      )
                    : null,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: Colors.grey.shade300),
                ),
                filled: true,
                fillColor: Colors.grey.shade50,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                FilterChip(
                  label: Text('Alle (${_gates.length})'),
                  selected: _filter == GateFilter.all,
                  onSelected: (_) => setState(() => _filter = GateFilter.all),
                ),
                const SizedBox(width: 8),
                FilterChip(
                  avatar: const Icon(Icons.check_circle_outline,
                      size: 16, color: Colors.green),
                  label: Text('In Ordnung ($okCount)'),
                  selected: _filter == GateFilter.ok,
                  onSelected: (_) => setState(() => _filter = GateFilter.ok),
                ),
                const SizedBox(width: 8),
                FilterChip(
                  avatar: const Icon(Icons.warning_amber_rounded,
                      size: 16, color: Colors.red),
                  label: Text('Mit Mängeln ($defectCount)'),
                  selected: _filter == GateFilter.defects,
                  onSelected: (_) =>
                      setState(() => _filter = GateFilter.defects),
                ),
              ],
            ),
          ),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : displayList.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.garage_outlined,
                                size: 64, color: Colors.grey.shade400),
                            const SizedBox(height: 12),
                            const Text(
                              'Keine Tore für diesen Auftrag vorhanden.',
                              style:
                                  TextStyle(fontSize: 16, color: Colors.grey),
                            ),
                          ],
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.all(12),
                        itemCount: displayList.length,
                        itemBuilder: (context, index) {
                          final gate = displayList[index];
                          final dCount = _defectCounts[gate.id] ?? 0;
                          final hasDefects = dCount > 0 || !gate.gateFunctionOK;

                          final subtitleParts = <String>[
                            if (gate.gateCategory.isNotEmpty) gate.gateCategory,
                            if (gate.manufacturer.isNotEmpty) gate.manufacturer,
                            if (gate.gateType.isNotEmpty) gate.gateType,
                          ];

                          return Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor: hasDefects
                                    ? Colors.red.shade100
                                    : Colors.green.shade100,
                                child: Icon(
                                  Icons.garage,
                                  color: hasDefects
                                      ? Colors.red.shade700
                                      : Colors.green.shade700,
                                ),
                              ),
                              title: Text(
                                gate.gateNumber.isNotEmpty
                                    ? 'Tor ${gate.gateNumber} (${gate.displayAlias})'
                                    : gate.displayAlias,
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold),
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (subtitleParts.isNotEmpty)
                                    Text(subtitleParts.join(' | ')),
                                  if (gate.location.isNotEmpty)
                                    Text(
                                      'Standort: ${gate.location}',
                                      style: TextStyle(
                                          fontSize: 12,
                                          color: Colors.grey.shade700),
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
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Text(
                                        '$dCount Mängel',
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
                                  const SizedBox(width: 8),
                                  const Icon(Icons.chevron_right),
                                ],
                              ),
                              onTap: () => _openInspection(gate),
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
