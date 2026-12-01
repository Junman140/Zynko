import 'package:flutter/material.dart';

import 'hub_controller.dart';

class HubSettingsView extends StatelessWidget {
  const HubSettingsView({
    super.key,
    required this.controller,
    required this.coreStatus,
    required this.protocolVersion,
    required this.hotkeySummary,
    required this.onConfigureHotkeys,
    required this.onExportSupportBundle,
  });

  final HubController controller;
  final String coreStatus;
  final int protocolVersion;
  final String hotkeySummary;
  final VoidCallback onConfigureHotkeys;
  final Future<void> Function() onExportSupportBundle;

  @override
  Widget build(BuildContext context) {
    final endpoint = controller.controllerServerInfo;
    final actions = controller.switcherAuditLog.reversed.take(8).toList();
    final heading = Theme.of(context).textTheme.titleLarge;
    final body = Theme.of(context).textTheme.bodyMedium;

    return SingleChildScrollView(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Settings', style: heading),
              const SizedBox(height: 6),
              Text('Control how Zynko connects and responds.', style: body),
              const SizedBox(height: 20),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Phone control',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        endpoint == null
                            ? 'Remote control is not available.'
                            : 'Ready to pair with your phone.',
                      ),
                      if (endpoint != null) ...[
                        const SizedBox(height: 12),
                        SelectableText('PIN  ${endpoint.pin}'),
                        SelectableText(
                          'Address  wss://${endpoint.host}:${endpoint.port}/v1/pair',
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final result = await controller
                                .stopRemoteControllerEndpoint();
                            if (!context.mounted) return;
                            final failureMessage = result.fold<String?>(
                              success: (_) => null,
                              failure: (failure) => failure.message,
                            );
                            if (failureMessage != null &&
                                failureMessage !=
                                    controller.controllerServerError) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(failureMessage)),
                              );
                            }
                          },
                          icon: const Icon(Icons.link_off),
                          label: const Text('Disconnect phone pairing'),
                        ),
                      ] else ...[
                        if (controller.controllerServerError != null)
                          Text(
                            controller.controllerServerError!,
                            style: const TextStyle(color: Colors.orangeAccent),
                          ),
                        const SizedBox(height: 8),
                        FilledButton.icon(
                          onPressed: () async {
                            final result = await controller
                                .startRemoteControllerEndpoint();
                            if (!context.mounted) return;
                            final failureMessage = result.fold<String?>(
                              success: (_) => null,
                              failure: (failure) => failure.message,
                            );
                            if (failureMessage != null &&
                                failureMessage !=
                                    controller.controllerServerError) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(failureMessage)),
                              );
                            }
                          },
                          icon: const Icon(Icons.link),
                          label: const Text('Enable phone pairing'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Remote permissions',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Allow phone to switch cameras'),
                        value: !controller.controllerReadOnlyMode,
                        onChanged: (value) => controller.setControllerRights(
                          readOnlyMode: !value,
                        ),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Lock out remote switching'),
                        value: controller.controllerSwitchLockout,
                        onChanged: (value) => controller.setControllerRights(
                          switchLockout: value,
                        ),
                      ),
                      if (controller.pendingSwitcherControllerId != null) ...[
                        const Divider(),
                        Text(
                          '${controller.pendingSwitcherControllerId} is requesting switching access.',
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          children: [
                            FilledButton.tonal(
                              onPressed: controller
                                  .approvePendingControllerSwitchingRights,
                              child: const Text('Allow'),
                            ),
                            TextButton(
                              onPressed: controller
                                  .denyPendingControllerSwitchingRights,
                              child: const Text('Deny'),
                            ),
                          ],
                        ),
                      ],
                      if (controller.switcherControllerId != null)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed:
                                controller.releaseControllerSwitchingRights,
                            child: const Text('Release remote control'),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.keyboard_outlined),
                  title: const Text('Switcher shortcuts'),
                  subtitle: Text(
                    hotkeySummary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: onConfigureHotkeys,
                ),
              ),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.support_agent_outlined),
                  title: const Text('Export support bundle'),
                  subtitle: const Text(
                    'Save redacted diagnostics and hub context.',
                  ),
                  trailing: const Icon(Icons.download_outlined),
                  onTap: onExportSupportBundle,
                ),
              ),
              ExpansionTile(
                title: const Text('System information and activity'),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Runtime: $coreStatus • Protocol: v$protocolVersion',
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Control owner: ${controller.switcherControllerId ?? 'Hub'}',
                    ),
                  ),
                  if (actions.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    for (final action in actions)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '${action.actor} · ${action.action}${action.inputId == null ? '' : ' · ${action.inputId}'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
