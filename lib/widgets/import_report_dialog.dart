import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../models/import_report.dart';
import '../utils/file_export_helper.dart';

class ImportReportDialog extends StatelessWidget {
  final ImportReport report;

  const ImportReportDialog({
    super.key,
    required this.report,
  });

  String get assetLabelPlural =>
      AssetTypeHelper.getLabel(report.effectiveAssetType, plural: true);
  String get assetLabelSingular =>
      AssetTypeHelper.getLabel(report.effectiveAssetType, plural: false);
  IconData get assetIcon =>
      AssetTypeHelper.getIcon(report.effectiveAssetType);

  static Future<void> show(BuildContext context, ImportReport report) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (context) => ImportReportDialog(report: report),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final formattedDate =
        DateFormat('dd.MM.yyyy HH:mm').format(report.importedAt);

    final bool hasFileReports = report.fileReports.isNotEmpty;
    final bool hasCatalogProposals = report.newCatalogProposals.isNotEmpty;
    final bool hasLegacyAudit = report.hasLegacyAudit;


    int tabCount = 1; // Asset items tab by default
    if (hasLegacyAudit) tabCount++;
    if (hasFileReports) tabCount++;
    if (hasCatalogProposals) tabCount++;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Container(
        width: 820,
        height: 720,
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.blue.shade50,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.analytics_outlined,
                      color: Colors.blue, size: 28),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Text(
                            'Import- & Migrations-Bericht',
                            style: TextStyle(
                                fontSize: 20, fontWeight: FontWeight.bold),
                          ),
                          if (hasLegacyAudit) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: Colors.amber.shade100,
                                borderRadius: BorderRadius.circular(12),
                                border:
                                    Border.all(color: Colors.amber.shade400),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.history_toggle_off,
                                      size: 13, color: Colors.amber.shade900),
                                  const SizedBox(width: 4),
                                  Text(
                                    'Altdaten-Migration (Legacy)',
                                    style: TextStyle(
                                      color: Colors.amber.shade900,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Paket / Quelle: ${report.packageName} • $formattedDate',
                        style: TextStyle(
                            color: Colors.grey.shade600, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Overview Metric Cards
            Row(
              children: [
                _buildStatCard(
                  context,
                  title: 'Verarbeitete $assetLabelPlural',
                  value: '${report.totalItemsProcessed}',
                  subtitle:
                      '+${report.newItemsCount} neu, ${report.updatedItemsCount} aktualisiert',
                  icon: assetIcon,
                  color: Colors.indigo,
                ),
                const SizedBox(width: 12),
                _buildStatCard(
                  context,
                  title: 'Mängel / Fehler',
                  value: '${report.totalErrorsImported}',
                  subtitle: 'Erfasste Fehlerdaten',
                  icon: Icons.warning_amber_rounded,
                  color: Colors.orange,
                ),
                const SizedBox(width: 12),
                _buildStatCard(
                  context,
                  title: 'Fotos / Dateianhänge',
                  value: '${report.totalAttachmentsImported}',
                  subtitle: 'Importierte Anhänge',
                  icon: Icons.photo_library,
                  color: Colors.teal,
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Warning Banner for Unprocessed Assets
            if (report.hasUnprocessedDoors) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.amber.shade400, width: 1.5),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.warning_amber_rounded,
                            color: Colors.amber.shade900, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Warnung: ${report.unprocessedDoors.length} unbearbeitete / nicht geprüfte $assetLabelPlural im Paket!',
                            style: TextStyle(
                              color: Colors.amber.shade900,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 75),
                      child: SingleChildScrollView(
                        child: Text(
                          report.unprocessedDoors.map((d) {
                            final itemSingular = AssetTypeHelper.getLabel(
                                d.assetType,
                                plural: false);
                            final loc = [
                              if (d.floor.isNotEmpty) d.floor,
                              if (d.roomDesignation.isNotEmpty)
                                d.roomDesignation
                            ].join(' | ');
                            final locStr = loc.isNotEmpty ? ' ($loc)' : '';
                            final dNum = d.doorNumber.isNotEmpty
                                ? d.doorNumber
                                : d.doorAlias;
                            final name = dNum
                                    .toLowerCase()
                                    .contains(itemSingular.toLowerCase())
                                ? dNum
                                : '$itemSingular $dNum';
                            return '• $name$locStr [ID: ${d.doorAlias}]';
                          }).join('\n'),
                          style: TextStyle(
                              color: Colors.brown.shade800,
                              fontSize: 11,
                              height: 1.3),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],

            // Warning Banner for Migration Warnings (e.g., mismatched historical sheets)
            if (report.warnings.isNotEmpty) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.orange.shade50,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.orange.shade300, width: 1.5),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.info_outline,
                            color: Colors.orange.shade900, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Migrations-Hinweise (${report.warnings.length})',
                            style: TextStyle(
                              color: Colors.orange.shade900,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 75),
                      child: SingleChildScrollView(
                        child: Text(
                          report.warnings.map((w) => '• $w').join('\n'),
                          style: TextStyle(
                              color: Colors.brown.shade900,
                              fontSize: 11,
                              height: 1.3),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],

            // Tabbed / Section Details
            DefaultTabController(
              length: tabCount,
              child: Expanded(
                child: Column(
                  children: [
                    TabBar(
                      labelColor: theme.primaryColor,
                      unselectedLabelColor: Colors.grey.shade600,
                      indicatorColor: theme.primaryColor,
                      isScrollable: tabCount > 3,
                      tabs: [
                        if (hasLegacyAudit)
                          Tab(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.assignment_turned_in,
                                    size: 16),
                                const SizedBox(width: 6),
                                Text(
                                    'Altdaten-Audit (${report.legacyAudits.length})'),
                              ],
                            ),
                          ),
                        if (hasFileReports)
                          Tab(
                              text:
                                  'Inspektions-Dateien (${report.fileReports.length})'),
                        Tab(
                            text:
                                'Alle $assetLabelPlural (${report.doorChanges.length})'),
                        if (hasCatalogProposals)
                          Tab(
                              text:
                                  'Katalog-Vorschläge (${report.newCatalogProposals.length})'),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: TabBarView(
                        children: [
                          if (hasLegacyAudit)
                            _buildLegacyAuditTab(context, report.legacyAudits),

                          if (hasFileReports) _buildPerFileReportList(context),

                          // Asset Items Tab
                          report.doorChanges.isEmpty
                              ? Center(
                                  child: Text(
                                      'Keine $assetLabelPlural-Details vorhanden.'))
                              : ListView.separated(
                                  itemCount: report.doorChanges.length,
                                  separatorBuilder: (_, __) =>
                                      const Divider(height: 1),
                                  itemBuilder: (context, index) {
                                    final door = report.doorChanges[index];
                                    final itemSingular =
                                        AssetTypeHelper.getLabel(door.assetType,
                                            plural: false);
                                    final itemIcon =
                                        AssetTypeHelper.getIcon(door.assetType);
                                    final isNew = door.changeType == 'new';
                                    final isProcessed = door.isProcessed;
                                    final dNum = door.doorNumber.isNotEmpty
                                        ? door.doorNumber
                                        : door.doorAlias;
                                    final displayTitle = dNum
                                            .toLowerCase()
                                            .contains(
                                                itemSingular.toLowerCase())
                                        ? dNum
                                        : '$itemSingular $dNum';
                                    return Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 6),
                                      child: Row(
                                        children: [
                                          CircleAvatar(
                                            backgroundColor: isNew
                                                ? Colors.green.shade50
                                                : Colors.blue.shade50,
                                            child: Icon(
                                              itemIcon,
                                              color: isNew
                                                  ? Colors.green
                                                  : Colors.blue,
                                              size: 20,
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text(
                                                  displayTitle,
                                                  style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      fontSize: 14),
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  '${door.roomDesignation.isNotEmpty ? door.roomDesignation : "Ohne Raumbeschreibung"} • Alias: ${door.doorAlias}',
                                                  style: TextStyle(
                                                      color:
                                                          Colors.grey.shade700,
                                                      fontSize: 12),
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 4,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: [
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 3),
                                                decoration: BoxDecoration(
                                                  color: isProcessed
                                                      ? Colors.green.shade50
                                                      : Colors.orange.shade50,
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                  border: Border.all(
                                                    color: isProcessed
                                                        ? Colors.green.shade400
                                                        : Colors
                                                            .orange.shade400,
                                                  ),
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Icon(
                                                      isProcessed
                                                          ? Icons.check_circle
                                                          : Icons
                                                              .pending_actions,
                                                      size: 11,
                                                      color: isProcessed
                                                          ? Colors
                                                              .green.shade800
                                                          : Colors
                                                              .orange.shade800,
                                                    ),
                                                    const SizedBox(width: 3),
                                                    Text(
                                                      isProcessed
                                                          ? 'Geprüft'
                                                          : 'Nicht geprüft',
                                                      style: TextStyle(
                                                        color: isProcessed
                                                            ? Colors
                                                                .green.shade800
                                                            : Colors.orange
                                                                .shade800,
                                                        fontSize: 10,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              if (door.errorCount > 0)
                                                Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 8,
                                                      vertical: 4),
                                                  decoration: BoxDecoration(
                                                    color:
                                                        Colors.orange.shade50,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            12),
                                                    border: Border.all(
                                                        color: Colors
                                                            .orange.shade200),
                                                  ),
                                                  child: Text(
                                                    '${door.errorCount} Mängel',
                                                    style: const TextStyle(
                                                        color: Colors.orange,
                                                        fontSize: 11,
                                                        fontWeight:
                                                            FontWeight.bold),
                                                  ),
                                                ),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 4),
                                                decoration: BoxDecoration(
                                                  color: isNew
                                                      ? Colors.green.shade100
                                                      : Colors.blue.shade100,
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                ),
                                                child: Text(
                                                  isNew
                                                      ? 'Neu'
                                                      : 'Aktualisiert',
                                                  style: TextStyle(
                                                    color: isNew
                                                        ? Colors.green.shade900
                                                        : Colors.blue.shade900,
                                                    fontSize: 11,
                                                    fontWeight:
                                                        FontWeight.bold,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),

                          // Catalog Proposals Tab
                          if (hasCatalogProposals)
                            ListView.separated(
                              itemCount: report.newCatalogProposals.length,
                              separatorBuilder: (_, __) =>
                                  const Divider(height: 1),
                              itemBuilder: (context, index) {
                                final prop = report.newCatalogProposals[index];
                                return ListTile(
                                  leading: const Icon(
                                      Icons.new_releases_outlined,
                                      color: Colors.purple),
                                  title: Text(prop,
                                      style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w500)),
                                  subtitle: const Text(
                                      'Neuer Fehlercode vom Techniker vorgeschlagen'),
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 16),

            // Footer Action
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                if (hasLegacyAudit)
                  OutlinedButton.icon(
                    onPressed: () => _copyAllLegacyReports(context),
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('Migrationsbericht kopieren'),
                  )
                else
                  const SizedBox.shrink(),
                ElevatedButton.icon(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.check),
                  label: const Text('Fertig'),
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 24, vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _copyAllLegacyReports(BuildContext context) {
    final allText = report.legacyAudits
        .map((a) => a.generateFormattedReportText())
        .join('\n\n');
    Clipboard.setData(ClipboardData(text: allText));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content:
            Text('Altdaten-Migrationsbericht in die Zwischenablage kopiert.'),
        duration: Duration(seconds: 3),
      ),
    );
  }

  Widget _buildLegacyAuditTab(
      BuildContext context, List<LegacyMigrationAudit> audits) {
    return ListView.separated(
      itemCount: audits.length,
      separatorBuilder: (_, __) => const SizedBox(height: 16),
      itemBuilder: (context, index) {
        final audit = audits[index];
        return Card(
          elevation: 1,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: Colors.blue.shade200),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top Header with Info & Actions
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CircleAvatar(
                      backgroundColor: Colors.blue.shade50,
                      child: const Icon(Icons.published_with_changes,
                          color: Colors.blue),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            audit.fileName,
                            style: const TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 15),
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.blue.shade50,
                                  borderRadius: BorderRadius.circular(6),
                                  border:
                                      Border.all(color: Colors.blue.shade300),
                                ),
                                child: Text(
                                  'Paket-Version: v${audit.packageVersion} ➔ Ziel-Version: v${audit.targetVersion}',
                                  style: TextStyle(
                                      color: Colors.blue.shade900,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold),
                                ),
                              ),
                              if (audit.jobNumber.isNotEmpty)
                                _buildMetaChip(Icons.assignment_outlined,
                                    'Auftrag: ${audit.jobNumber}'),
                              if (audit.clientName.isNotEmpty)
                                _buildMetaChip(
                                    Icons.business_outlined, audit.clientName),
                              if (audit.objectAddress.isNotEmpty)
                                _buildMetaChip(Icons.location_on_outlined,
                                    audit.objectAddress),
                              _buildMetaChip(Icons.flag_outlined,
                                  'Phase: ${audit.defaultOrderType}'),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Bericht kopieren',
                          icon: const Icon(Icons.copy, size: 20),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(
                                text: audit.generateFormattedReportText()));
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                    'Bericht für "${audit.fileName}" kopiert.'),
                                duration: const Duration(seconds: 2),
                              ),
                            );
                          },
                        ),
                        IconButton(
                          tooltip: 'Als Textdatei exportieren',
                          icon: const Icon(Icons.download, size: 20),
                          onPressed: () async {
                            final text = audit.generateFormattedReportText();
                            final defaultName =
                                '${FileExportHelper.sanitizePathComponent(audit.jobNumber, fallback: "migration")}_audit_${DateFormat("ddMMyyyy_HHmmss").format(DateTime.now())}.txt';
                            await FileExportHelper.saveFileSafely(
                              defaultFileName: defaultName,
                              dialogTitle: 'Migrationsbericht speichern',
                              fileBytes: Uint8List.fromList(utf8.encode(text)),
                              allowedExtensions: ['txt'],
                            );
                          },
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const Divider(),
                const SizedBox(height: 10),

                // 1. New features
                if (audit.newFeatures.isNotEmpty) ...[
                  Row(
                    children: [
                      Icon(Icons.new_releases,
                          size: 16, color: Colors.indigo.shade700),
                      const SizedBox(width: 6),
                      Text(
                        '1. Neue Funktionen der aktuellen Version (im Altdaten-Paket nicht enthalten):',
                        style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: Colors.indigo.shade900),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.indigo.shade50.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.indigo.shade100),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: audit.newFeatures
                          .map((f) => Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 2),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('• ',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold)),
                                    Expanded(
                                        child: Text(f,
                                            style:
                                                const TextStyle(fontSize: 12))),
                                  ],
                                ),
                              ))
                          .toList(),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                // 2. Converted properties
                if (audit.convertedProperties.isNotEmpty) ...[
                  Row(
                    children: [
                      Icon(Icons.sync_alt,
                          size: 16, color: Colors.teal.shade700),
                      const SizedBox(width: 6),
                      Text(
                        '2. Durchgeführte Attribut-Konvertierungen & Whitelisting:',
                        style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: Colors.teal.shade900),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.teal.shade50.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.teal.shade100),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: audit.convertedProperties
                          .map((c) => Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 2),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Icon(Icons.check_circle_outline,
                                        size: 14, color: Colors.teal),
                                    const SizedBox(width: 6),
                                    Expanded(
                                        child: Text(c,
                                            style:
                                                const TextStyle(fontSize: 12))),
                                  ],
                                ),
                              ))
                          .toList(),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                // 3. Placeholder properties
                if (audit.placeholderDoorProperties.isNotEmpty) ...[
                  Row(
                    children: [
                      Icon(Icons.edit_note,
                          size: 18, color: Colors.orange.shade800),
                      const SizedBox(width: 6),
                      Text(
                        '3. Zur manuellen Prüfung / Ergänzung durch den Manager:',
                        style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: Colors.orange.shade900),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.orange.shade50.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.orange.shade200),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ...audit.placeholderDoorProperties.entries
                            .map((entry) => Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 2),
                                  child: Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 1),
                                        decoration: BoxDecoration(
                                          color: Colors.orange.shade100,
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          '${entry.value} $assetLabelPlural',
                                          style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 11,
                                              color: Colors.orange.shade900),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'mit Platzhalter/fehlender Angabe in "${entry.key}"',
                                          style: const TextStyle(fontSize: 12),
                                        ),
                                      ),
                                    ],
                                  ),
                                )),
                        if (audit.placeholderSampleDoors.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Beispiel betroffene $assetLabelPlural: ${audit.placeholderSampleDoors.join(', ')}',
                            style: TextStyle(
                                fontSize: 11,
                                color: Colors.grey.shade700,
                                fontStyle: FontStyle.italic),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                // 4. Manager action hints
                if (audit.managerActionHints.isNotEmpty) ...[
                  Row(
                    children: [
                      Icon(Icons.checklist_rounded,
                          size: 16, color: Colors.green.shade800),
                      const SizedBox(width: 6),
                      Text(
                        '4. Handlungsempfehlungen für den Manager im Master-Portal:',
                        style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: Colors.green.shade900),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.green.shade50.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.green.shade200),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: audit.managerActionHints
                          .map((h) => Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 2),
                                child: Text(h,
                                    style: const TextStyle(fontSize: 12)),
                              ))
                          .toList(),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildPerFileReportList(BuildContext context) {
    return ListView.separated(
      itemCount: report.fileReports.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final item = report.fileReports[index];
        final String fileAsset = item.assetType.isNotEmpty
            ? item.assetType
            : report.effectiveAssetType;
        final String fileAssetPlural =
            AssetTypeHelper.getLabel(fileAsset, plural: true);

        final isError = item.status.contains('Fehler') ||
            item.status.contains('Übersprungen');
        final hasConflicts = item.status.contains('Konflikte');

        final Color statusColor = isError
            ? Colors.red
            : hasConflicts
                ? Colors.orange
                : Colors.green;

        return Card(
          elevation: 1,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: statusColor.withValues(alpha: 0.3)),
          ),
          child: ExpansionTile(
            leading: CircleAvatar(
              backgroundColor: statusColor.withValues(alpha: 0.1),
              child: Icon(
                isError
                    ? Icons.error_outline
                    : hasConflicts
                        ? Icons.rule_folder
                        : Icons.task_alt,
                color: statusColor,
                size: 22,
              ),
            ),
            title: Text(
              item.fileName,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (item.clientName.isNotEmpty)
                    _buildMetaChip(Icons.person_outline, item.clientName),
                  if (item.objectAddress.isNotEmpty)
                    _buildMetaChip(
                        Icons.location_on_outlined, item.objectAddress),
                  if (item.jobNumber.isNotEmpty)
                    _buildMetaChip(Icons.assignment_outlined, item.jobNumber),
                  if (item.inspectionDate.isNotEmpty)
                    _buildMetaChip(
                        Icons.calendar_today_outlined, item.inspectionDate),
                ],
              ),
            ),
            trailing: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: Tooltip(
                message: item.status,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                    border:
                        Border.all(color: statusColor.withValues(alpha: 0.4)),
                  ),
                  child: Text(
                    item.status,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: statusColor,
                        fontWeight: FontWeight.bold,
                        fontSize: 11),
                  ),
                ),
              ),
            ),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Divider(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _buildFileStat('Neugeschaffene $fileAssetPlural',
                            '+${item.newItemsCount}', Colors.indigo),
                        _buildFileStat('Aktualisierte $fileAssetPlural',
                            '${item.updatedItemsCount}', Colors.blue),
                        _buildFileStat('Mängel', '${item.defectsRecordedCount}',
                            Colors.orange),
                        _buildFileStat('Fotos / Anhänge',
                            '${item.attachmentsCount}', Colors.teal),
                      ],
                    ),
                    if (item.unprocessedDoors.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade50,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.amber.shade300),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.warning_amber_rounded,
                                size: 14, color: Colors.amber.shade900),
                            const SizedBox(width: 4),
                            Text(
                              '${item.unprocessedDoors.length} $fileAssetPlural nicht geprüft / offen im Paket',
                              style: TextStyle(
                                  color: Colors.amber.shade900,
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (item.doorChanges.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text('Enthaltene $fileAssetPlural:',
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 12)),
                      const SizedBox(height: 6),
                      Container(
                        constraints: const BoxConstraints(maxHeight: 140),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.grey.shade300),
                        ),
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: item.doorChanges.length,
                          itemBuilder: (context, dIdx) {
                            final door = item.doorChanges[dIdx];
                            final itemSing = AssetTypeHelper.getLabel(
                                door.assetType,
                                plural: false);
                            final dNum = door.doorNumber.isNotEmpty
                                ? door.doorNumber
                                : door.doorAlias;
                            final formattedName = dNum
                                    .toLowerCase()
                                    .contains(itemSing.toLowerCase())
                                ? dNum
                                : '$itemSing $dNum';
                            final roomStr = door.roomDesignation.isNotEmpty
                                ? ' (${door.roomDesignation})'
                                : '';
                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '• $formattedName$roomStr',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: door.isProcessed
                                          ? Colors.green.shade50
                                          : Colors.orange.shade50,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                          color: door.isProcessed
                                              ? Colors.green.shade300
                                              : Colors.orange.shade300),
                                    ),
                                    child: Text(
                                      door.isProcessed
                                          ? 'Geprüft'
                                          : 'Nicht geprüft',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: door.isProcessed
                                            ? Colors.green.shade800
                                            : Colors.orange.shade900,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ]
                  ],
                ),
              )
            ],
          ),
        );
      },
    );
  }

  Widget _buildMetaChip(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.grey.shade100,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: Colors.grey.shade700),
          const SizedBox(width: 4),
          Text(label,
              style: TextStyle(fontSize: 11, color: Colors.grey.shade800)),
        ],
      ),
    );
  }

  Widget _buildFileStat(String label, String value, Color color) {
    return Column(
      children: [
        Text(value,
            style: TextStyle(
                fontWeight: FontWeight.bold, fontSize: 16, color: color)),
        Text(label, style: const TextStyle(fontSize: 11, color: Colors.grey)),
      ],
    );
  }

  Widget _buildStatCard(
    BuildContext context, {
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color color,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.2)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: color, size: 20),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: Colors.grey.shade800,
                        fontSize: 12,
                        fontWeight: FontWeight.w500),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              value,
              style: TextStyle(
                  fontSize: 22, fontWeight: FontWeight.bold, color: color),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Colors.grey.shade600, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}