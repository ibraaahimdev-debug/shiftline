part of 'screens.dart';

class DevicesPage extends StatelessWidget {
  const DevicesPage({
    super.key,
    required this.store,
    required this.notice,
    required this.onRegister,
  });
  final Workforce store;
  final ValueChanged<String> notice;
  final ValueChanged<String> onRegister;

  Future<void> _checkReader() async {
    try {
      await checkFingerprintReader();
      notice('DigitalPersona reader is ready.');
    } on FormatException catch (failure) {
      notice(failure.message);
    } catch (_) {
      notice('The Windows fingerprint adapter could not start.');
    }
  }

  Future<void> _configure(BuildContext context) async {
    final endpoint = await showDialog<String>(
      context: context,
      builder: (_) => _GatewayDialog(current: store.gateway),
    );
    if (endpoint == null) return;
    try {
      await store.setGateway(endpoint);
      if (endpoint.isNotEmpty) {
        final result = await store.sync();
        notice(
          result?.toString() ??
              store.syncError ??
              'Gateway sync already running.',
        );
      } else {
        notice('Gateway disconnected.');
      }
    } catch (_) {
      notice('Could not save the gateway settings.');
    }
  }

  Future<void> _import() async {
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv'],
      );
      final file = files.firstOrNull;
      if (file == null) return;
      final result = await store.importCsv(
        utf8.decode(await file.readAsBytes()),
      );
      notice(result.toString());
    } on FormatException catch (error) {
      notice(error.message);
    } catch (_) {
      notice('Could not import the file.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final unknown = store.unlinkedIds;
    final connected = store.lastSync != null && store.syncError == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _pageHeader(
          'Biometric devices',
          'Bring terminal punches into your attendance workspace.',
          [],
        ),
        Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PanelTitle(
                'DigitalPersona 4500',
                fingerprintUsesWinUsb
                    ? 'Windows on Arm uses WinUSB for this reader.'
                    : fingerprintReaderSupported
                    ? 'Connect the USB reader and enroll a fingerprint in the employee profile.'
                    : 'Live USB capture is available in the Windows app.',
                icon: Icons.fingerprint_rounded,
                trailing: Tag(
                  fingerprintUsesWinUsb ? 'WinUSB' : 'USB',
                  icon: Icons.usb,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (fingerprintReaderSupported)
                    OutlinedButton.icon(
                      onPressed: _checkReader,
                      icon: const Icon(Icons.usb, size: 17),
                      label: const Text('Check USB reader'),
                    ),
                  if (fingerprintReaderSupported)
                    FilledButton.icon(
                      onPressed: store.fingerprintTemplates.isEmpty
                          ? null
                          : () => showDialog<void>(
                              context: context,
                              builder: (_) => FingerprintStation(store: store),
                            ),
                      icon: const Icon(Icons.fingerprint, size: 17),
                      label: const Text('Open fingerprint station'),
                    ),
                ],
              ),
              if (fingerprintReaderSupported)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '${store.fingerprintTemplates.length} employees enrolled on this Windows profile',
                    style: type(12, color: muted),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _fieldGrid([
          Surface(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PanelTitle(
                  'Attendance gateway',
                  'Checks for new terminal punches every 2 seconds while the app is open.',
                  icon: Icons.lan_outlined,
                  trailing: Tag(
                    store.syncing
                        ? 'Syncing'
                        : connected
                        ? 'Connected'
                        : store.gateway.isEmpty
                        ? 'Disconnected'
                        : 'Offline',
                    dot: true,
                    background: connected ? mint : canvas,
                    foreground: connected ? teal : muted,
                  ),
                ),
                const SizedBox(height: 12),
                SelectableText(
                  store.gateway.isEmpty
                      ? 'No gateway configured'
                      : store.gateway,
                  style: type(12, color: muted),
                ),
                if (store.lastSync != null)
                  Text(
                    'Last sync ${longDate(store.lastSync!)} at ${clockTime(store.lastSync!)}',
                    style: type(12, color: muted),
                  ),
                if (store.syncError != null)
                  Text(
                    store.syncError!,
                    style: type(12, color: const Color(0xffa24758)),
                  ),
                const SizedBox(height: 13),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: () => _configure(context),
                      icon: const Icon(Icons.settings_ethernet, size: 17),
                      label: const Text('Configure gateway'),
                    ),
                    OutlinedButton.icon(
                      onPressed: store.gateway.isEmpty || store.syncing
                          ? null
                          : () async {
                              final result = await store.sync();
                              notice(
                                result?.toString() ??
                                    store.syncError ??
                                    'Gateway sync already running.',
                              );
                            },
                      icon: const Icon(Icons.sync, size: 17),
                      label: const Text('Sync now'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Surface(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const PanelTitle(
                  'CSV import',
                  'Import terminal exports with a device user ID, timestamp and direction.',
                  icon: Icons.upload_file_outlined,
                ),
                const SizedBox(height: 12),
                SelectableText(
                  'deviceUserId,timestamp,direction\n1001,2026-12-11T09:00:00+05:00,in',
                  style: type(11, color: muted, height: 1.6),
                ),
                const SizedBox(height: 11),
                FilledButton.icon(
                  onPressed: _import,
                  icon: const Icon(Icons.upload_file_outlined, size: 17),
                  label: const Text('Import punches'),
                ),
              ],
            ),
          ),
        ]),
        const SizedBox(height: 14),
        if (unknown.isNotEmpty) ...[
          Surface(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PanelTitle(
                  'Unlinked punches',
                  'Register employees with these device user IDs to include their punches.',
                  icon: Icons.link_off_rounded,
                  trailing: Tag(
                    '${store.unlinkedCount} unlinked',
                    background: canvas,
                    foreground: muted,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (final id in unknown)
                      OutlinedButton(
                        onPressed: () => onRegister(id),
                        child: Text('Register $id'),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        ActivityPanel(
          title: 'Punch log',
          punches: store.latestPunches(10),
          store: store,
        ),
      ],
    );
  }
}

class _GatewayDialog extends StatefulWidget {
  const _GatewayDialog({required this.current});
  final String current;
  @override
  State<_GatewayDialog> createState() => _GatewayDialogState();
}

class _GatewayDialogState extends State<_GatewayDialog> {
  late final TextEditingController controller = TextEditingController(
    text: widget.current,
  );
  final form = GlobalKey<FormState>();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Configure gateway'),
    content: SizedBox(
      width: 390,
      child: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Enter the URL serving your terminal’s attendance punches.',
              style: type(13, color: muted, height: 1.4),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: controller,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Gateway URL',
                hintText: 'https://gateway.example.com/punches',
              ),
              validator: (input) {
                final value = input?.trim() ?? '';
                if (value.isEmpty) return null;
                final uri = Uri.tryParse(value);
                if (uri == null ||
                    uri.host.isEmpty ||
                    uri.userInfo.isNotEmpty ||
                    (uri.scheme != 'https' &&
                        !(uri.scheme == 'http' &&
                            [
                              'localhost',
                              '127.0.0.1',
                              '::1',
                            ].contains(uri.host)))) {
                  return 'Enter an HTTPS URL or a local loopback URL.';
                }
                return null;
              },
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      if (widget.current.isNotEmpty)
        TextButton(
          onPressed: () => Navigator.pop(context, ''),
          child: const Text('Disconnect'),
        ),
      FilledButton(
        onPressed: () {
          if (form.currentState?.validate() ?? false) {
            Navigator.pop(context, controller.text.trim());
          }
        },
        child: const Text('Save gateway'),
      ),
    ],
  );
}
