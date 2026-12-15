import 'package:flutter/material.dart';
import 'package:wartungstool/pages/DoorListPage.dart';
import 'package:wartungstool/pages/master_doors_page.dart';
import 'package:wartungstool/pages/manager_dashboard.dart';

class MainNavigationPage extends StatefulWidget {
  const MainNavigationPage({super.key});

  /// Shared notifier for the active bottom-navigation tab (0=Master-Portal, 1=Katalog, 2=Techniker).
  /// Listeners (MasterDoorsPage, ManagerDashboard, DoorListPage, MasterPortalHomeButton)
  /// stay synchronized and refresh stale cross-tab data automatically.
  static final ValueNotifier<int> activeTabNotifier = ValueNotifier<int>(0);

  @override
  _MainNavigationPageState createState() => _MainNavigationPageState();
}

class _MainNavigationPageState extends State<MainNavigationPage> {
  int _currentIndex = 0;

  final List<Widget> _pages = [
    const MasterDoorsPage(), // Manager: Master-Portal (Aufträge, Türen, GAEB, Import/Export)
    const ManagerDashboard(), // Manager: Fehlerkatalog, Konflikte & Import
    const DoorListPage(), // Techniker / Inspector: Offline-Arbeitskopie
  ];

  @override
  void initState() {
    super.initState();
    _currentIndex = MainNavigationPage.activeTabNotifier.value;
    MainNavigationPage.activeTabNotifier.addListener(_onExternalTabChange);
  }

  @override
  void dispose() {
    MainNavigationPage.activeTabNotifier.removeListener(_onExternalTabChange);
    super.dispose();
  }

  void _onExternalTabChange() {
    final target = MainNavigationPage.activeTabNotifier.value;
    if (mounted && target != _currentIndex && target >= 0 && target < _pages.length) {
      setState(() => _currentIndex = target);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: _pages,
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentIndex,
        type: BottomNavigationBarType.fixed,
        selectedItemColor: Theme.of(context).colorScheme.primary,
        unselectedItemColor: Colors.grey.shade600,
        onTap: (index) {
          ScaffoldMessenger.of(context).clearSnackBars();
          MainNavigationPage.activeTabNotifier.value = index;
          setState(() {
            _currentIndex = index;
          });
        },
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.dashboard_customize),
            label: 'Master-Portal',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.rule_folder),
            label: 'Katalog & Freigaben',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.engineering),
            label: 'Techniker (App)',
          ),
        ],
      ),
    );
  }
}
