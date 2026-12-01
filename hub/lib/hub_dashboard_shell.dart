import 'package:flutter/material.dart';

/// Owns the Hub's navigation and application chrome, independent of domain state.
class HubDashboardShell extends StatelessWidget {
  const HubDashboardShell({
    super.key,
    required this.hotkeyBindings,
    required this.isScanning,
    required this.hasDiscoveryIssue,
    required this.selectedTab,
    required this.onTabSelected,
    required this.switcher,
    required this.profiles,
    required this.settings,
  });

  final Map<ShortcutActivator, VoidCallback> hotkeyBindings;
  final bool isScanning;
  final bool hasDiscoveryIssue;
  final int selectedTab;
  final ValueChanged<int> onTabSelected;
  final Widget switcher;
  final Widget profiles;
  final Widget settings;

  static const _destinations = [
    (
      icon: Icons.dashboard_outlined,
      selected: Icons.dashboard,
      label: 'Switcher',
    ),
    (icon: Icons.style_outlined, selected: Icons.style, label: 'Profiles'),
    (
      icon: Icons.settings_outlined,
      selected: Icons.settings,
      label: 'Settings',
    ),
  ];

  @override
  Widget build(BuildContext context) => Focus(
    autofocus: true,
    child: CallbackShortcuts(
      bindings: hotkeyBindings,
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 20,
          title: const Text('Zynko'),
          actions: [
            Icon(
              Icons.circle,
              size: 9,
              color: isScanning
                  ? const Color(0xFF4DDD9D)
                  : const Color(0xFF71808D),
            ),
            const SizedBox(width: 8),
            Text(
              hasDiscoveryIssue ? 'Network issue' : 'Network',
              style: Theme.of(context).textTheme.labelMedium,
            ),
            const SizedBox(width: 20),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Row(
            children: [
              NavigationRail(
                selectedIndex: selectedTab,
                onDestinationSelected: onTabSelected,
                labelType: NavigationRailLabelType.all,
                destinations: [
                  for (final destination in _destinations)
                    NavigationRailDestination(
                      icon: Icon(destination.icon),
                      selectedIcon: Icon(destination.selected),
                      label: Text(destination.label),
                    ),
                ],
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: IndexedStack(
                    index: selectedTab,
                    children: [switcher, profiles, settings],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
