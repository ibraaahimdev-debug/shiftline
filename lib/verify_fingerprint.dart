part of 'screens.dart';

class VerifyFingerprintDialog extends StatefulWidget {
  const VerifyFingerprintDialog({
    super.key,
    required this.employee,
    this.capture = captureFingerprint,
    this.identify = matchFingerprintSlot,
  });

  final Employee employee;
  final Future<Uint8List?> Function({
    void Function()? onLift,
    Future<void>? cancel,
  })
  capture;
  final Future<FingerprintMatch?> Function(Uint8List, Map<String, List<String>>)
  identify;

  @override
  State<VerifyFingerprintDialog> createState() =>
      _VerifyFingerprintDialogState();
}

class _VerifyFingerprintDialogState extends State<VerifyFingerprintDialog> {
  Completer<void>? cancellation;
  String message = 'Place a saved finger on the reader to identify its slot.';
  bool reading = false;
  bool matched = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        unawaited(_verify());
      }
    });
  }

  @override
  void dispose() {
    cancellation?.complete();
    super.dispose();
  }

  Future<void> _verify() async {
    if (reading) return;
    final scan = Completer<void>();
    setState(() {
      cancellation = scan;
      reading = true;
      matched = false;
      message = 'Keep your finger flat and still on the reader.';
    });
    Uint8List? sample;
    try {
      sample = await widget.capture(
        cancel: scan.future,
        onLift: () {
          if (mounted) setState(() => message = 'Lift your finger fully.');
        },
      );
      if (!mounted) return;
      if (sample == null) {
        setState(
          () => message = 'No touch detected. Try again when you’re ready.',
        );
        return;
      }
      final employee = widget.employee;
      final match = await widget.identify(sample, {
        employee.id: employee.fingerprints,
      });
      if (!mounted) return;
      setState(() {
        matched = match != null;
        final slot = match?.slot;
        message = match == null
            ? 'This scan did not match either saved fingerprint. Try the same finger flat and centered.'
            : slot == null
            ? 'Fingerprint verified. Both slots matched, so the app could not tell them apart.'
            : 'Saved fingerprint matched: ${employee.fingerprintLabel(slot)}.';
      });
    } on FingerprintRetry catch (failure) {
      if (mounted) setState(() => message = failure.message);
    } on FormatException catch (failure) {
      if (mounted) setState(() => message = failure.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => message =
              'Could not verify the fingerprint. Check the reader and try again.',
        );
      }
    } finally {
      sample?.fillRange(0, sample.length, 0);
      if (mounted) {
        setState(() {
          reading = false;
          cancellation = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Verify ${widget.employee.name}’s fingerprint'),
    scrollable: true,
    content: SizedBox(
      width: 400,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _FingerprintIndicator(reading: reading, complete: matched),
          const SizedBox(height: 16),
          Semantics(
            liveRegion: true,
            child: Text(message, textAlign: TextAlign.center),
          ),
          const SizedBox(height: 8),
          Text(
            'Verification records no attendance.',
            style: type(12, color: muted),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
      if (!reading)
        FilledButton.icon(
          onPressed: _verify,
          icon: const Icon(Icons.fingerprint),
          label: const Text('Scan again'),
        ),
    ],
  );
}
