import 'package:flutter/material.dart';
import '../services/craftnote_credentials_service.dart';

/// Interactive Switch & Indicator badge for toggling between Craftnote Test Mode (Sandbox)
/// and Live Production Mode. Usable across Manager and Techniker roles.
class CraftnoteTestModeSwitch extends StatefulWidget {
  final bool compact;
  final ValueChanged<bool>? onChanged;

  const CraftnoteTestModeSwitch({
    super.key,
    this.compact = false,
    this.onChanged,
  });

  @override
  State<CraftnoteTestModeSwitch> createState() =>
      _CraftnoteTestModeSwitchState();
}

class _CraftnoteTestModeSwitchState extends State<CraftnoteTestModeSwitch> {
  Future<void> _handleModeToggle(bool nextTestMode) async {
    if (!nextTestMode && CraftnoteCredentialsService.isTestMode) {
      final confirmed = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('In den Produktiv-Modus wechseln?'),
              content: const Text(
                'ACHTUNG: Im Produktiv-Modus werden Wartungslisten (.db) und Fotos direkt in echte Craftnote-Kundenprojekte hochgeladen.\n\n'
                'Möchten Sie den Test-Modus (Sandbox) wirklich deaktivieren?',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Abbrechen'),
                ),
                ElevatedButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red.shade700,
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('Produktiv-Modus aktivieren'),
                ),
              ],
            ),
          ) ??
          false;
      if (!confirmed || !mounted) return;
    }

    await CraftnoteCredentialsService.saveCredentials(
      isTestMode: nextTestMode,
    );
    if (!mounted) return;
    setState(() {});
    widget.onChanged?.call(nextTestMode);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: CraftnoteCredentialsService.testModeNotifier,
      builder: (context, isTest, _) => _buildSwitch(context, isTest),
    );
  }

  Widget _buildSwitch(BuildContext context, bool isTest) {

    if (widget.compact) {
      return Container(
        margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: isTest ? Colors.blue.shade50 : Colors.red.shade50,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isTest ? Colors.blue.shade300 : Colors.red.shade300,
            width: 1.2,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => _handleModeToggle(!isTest),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isTest ? Icons.shield : Icons.warning_amber_rounded,
                size: 16,
                color: isTest ? Colors.blue.shade800 : Colors.red.shade800,
              ),
              const SizedBox(width: 4),
              Text(
                isTest ? 'Test (Sandbox)' : 'Live (Produktiv)',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: isTest ? Colors.blue.shade900 : Colors.red.shade900,
                ),
              ),
              const SizedBox(width: 2),
              Transform.scale(
                scale: 0.75,
                child: Switch(
                  value: isTest,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  activeThumbColor: Colors.blue.shade700,
                  activeTrackColor: Colors.blue.shade200,
                  inactiveThumbColor: Colors.red.shade700,
                  inactiveTrackColor: Colors.red.shade200,
                  onChanged: (val) => _handleModeToggle(val),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // Standard card mode
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isTest ? Colors.blue.shade50 : Colors.red.shade50,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isTest ? Colors.blue.shade300 : Colors.red.shade300,
        ),
      ),
      child: Row(
        children: [
          Icon(
            isTest ? Icons.shield : Icons.warning_amber_rounded,
            color: isTest ? Colors.blue.shade800 : Colors.red.shade800,
            size: 20,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  isTest
                      ? 'Test-Modus aktiv (Sandbox)'
                      : 'PRODUKTIV-MODUS AKTIV',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: isTest ? Colors.blue.shade900 : Colors.red.shade900,
                  ),
                ),
                Text(
                  isTest
                      ? 'Uploads gehen in Testprojekt #${CraftnoteCredentialsService.testProjectOrderNumber}'
                      : 'ACHTUNG: Uploads gehen direkt in das echte Produktivprojekt!',
                  style: TextStyle(
                    fontSize: 11,
                    color: isTest ? Colors.blue.shade800 : Colors.red.shade800,
                  ),
                ),
              ],
            ),
          ),
          Switch(
            value: isTest,
            activeThumbColor: Colors.blue.shade700,
            inactiveThumbColor: Colors.red.shade700,
            onChanged: (val) => _handleModeToggle(val),
          ),
        ],
      ),
    );
  }
}
