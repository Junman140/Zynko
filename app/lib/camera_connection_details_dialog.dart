import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:zynko_core/zynko_core.dart';

Future<void> showCameraConnectionDetailsDialog({
  required BuildContext context,
  required CameraServerInfo? server,
  required bool busy,
  required bool running,
  required Future<void> Function() onRetry,
  required String connectionLabel,
  required int ndiWidth,
  required int ndiHeight,
  required int ndiFps,
  required String? ndiSendError,
}) async {
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => CameraConnectionDetailsDialog(
      server: server,
      busy: busy,
      running: running,
      onRetry: onRetry,
      connectionLabel: connectionLabel,
      ndiWidth: ndiWidth,
      ndiHeight: ndiHeight,
      ndiFps: ndiFps,
      ndiSendError: ndiSendError,
    ),
  );
}

/// Displays the camera's Hub pairing address and live connection details.
class CameraConnectionDetailsDialog extends StatelessWidget {
  const CameraConnectionDetailsDialog({
    super.key,
    required this.server,
    required this.busy,
    required this.running,
    required this.onRetry,
    required this.connectionLabel,
    required this.ndiWidth,
    required this.ndiHeight,
    required this.ndiFps,
    required this.ndiSendError,
  });

  final CameraServerInfo? server;
  final bool busy;
  final bool running;
  final Future<void> Function() onRetry;
  final String connectionLabel;
  final int ndiWidth;
  final int ndiHeight;
  final int ndiFps;
  final String? ndiSendError;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final landscape = size.width > size.height;
    final textStyle = Theme.of(context).textTheme.bodySmall;
    final details = server == null
        ? const Text(
            'Preparing the camera link. Keep the phone and Hub on the same Wi-Fi or LAN.',
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(server!.secure ? 'Secure camera link' : 'Camera link'),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: SelectableText('${server!.host}:${server!.port}'),
                  ),
                  IconButton(
                    tooltip: 'Copy connection address',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Clipboard.setData(
                      ClipboardData(text: '${server!.host}:${server!.port}'),
                    ),
                    icon: const Icon(Icons.copy, size: 17),
                  ),
                ],
              ),
              Row(
                children: [
                  const Text('Pairing PIN'),
                  const SizedBox(width: 10),
                  SelectableText(
                    server!.pin,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  IconButton(
                    tooltip: 'Copy pairing PIN',
                    visualDensity: VisualDensity.compact,
                    onPressed: () =>
                        Clipboard.setData(ClipboardData(text: server!.pin)),
                    icon: const Icon(Icons.copy, size: 17),
                  ),
                ],
              ),
              Text(
                'Scan in Hub → Discover. Phone and Hub must share a Wi-Fi/LAN network.',
                style: textStyle,
              ),
              const SizedBox(height: 6),
              Text(connectionLabel, style: textStyle),
              if (ndiWidth > 0 && ndiHeight > 0)
                Text(
                  'NDI feed: $ndiWidth×$ndiHeight • $ndiFps fps',
                  style: textStyle,
                ),
              if (ndiSendError != null)
                Text(
                  ndiSendError!,
                  style: textStyle?.copyWith(color: Colors.orangeAccent),
                ),
            ],
          );

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: SizedBox(
        width: landscape ? 640 : 340,
        height: landscape ? 320 : null,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: landscape ? MainAxisSize.max : MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Connect to Hub',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (server == null)
                Expanded(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: details,
                    ),
                  ),
                )
              else if (landscape)
                Expanded(
                  child: Row(
                    children: [
                      QrImageView(
                        data: server!.qrUri,
                        size: 144,
                        backgroundColor: Colors.white,
                      ),
                      const SizedBox(width: 16),
                      Expanded(child: SingleChildScrollView(child: details)),
                    ],
                  ),
                )
              else
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        QrImageView(
                          data: server!.qrUri,
                          size: 150,
                          backgroundColor: Colors.white,
                        ),
                        const SizedBox(height: 12),
                        details,
                      ],
                    ),
                  ),
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (server == null)
                    TextButton(
                      onPressed: busy || !running ? null : onRetry,
                      child: const Text('Retry'),
                    ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Done'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
