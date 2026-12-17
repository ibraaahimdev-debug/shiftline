part of 'screens.dart';

class _TerminalEnrollment extends StatefulWidget {
  const _TerminalEnrollment({required this.store});
  final Workforce store;

  @override
  State<_TerminalEnrollment> createState() => _TerminalEnrollmentState();
}

class _TerminalEnrollmentState extends State<_TerminalEnrollment> {
  late final DateTime armedAt;
  late final int punchCount;
  String? selected;

  @override
  void initState() {
    super.initState();
    armedAt = DateTime.now();
    punchCount = widget.store.punches.length;
    unawaited(widget.store.sync());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final scans = <String, Punch>{
        for (final punch in widget.store.freshMachineScans(armedAt, punchCount))
          punch.id: punch,
      };
      final unlinked = scans.values
          .where((punch) => widget.store.employeeFor(punch.id) == null)
          .toList();
      final active = selected == null ? unlinked.singleOrNull : scans[selected];
      final canLink =
          active != null && widget.store.employeeFor(active.id) == null;
      return AlertDialog(
        scrollable: true,
        title: const Text('Scan on machine'),
        content: SizedBox(
          width: 395,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Ask the employee to scan on the connected terminal, then confirm the device ID.',
              ),
              const SizedBox(height: 12),
              if (scans.isEmpty) const Text('Waiting for a new scan…'),
              for (final punch in scans.values)
                Builder(
                  builder: (context) {
                    final existing = widget.store.employeeFor(punch.id);
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        existing != null
                            ? Icons.verified_user_outlined
                            : active?.id == punch.id
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        color: teal,
                      ),
                      selected: active?.id == punch.id,
                      title: Text(existing?.name ?? 'Device ID ${punch.id}'),
                      subtitle: Text(
                        existing == null
                            ? '${punch.source} · ${clockTime(punch.time)}'
                            : 'Already registered · ${punch.kind.label} recorded',
                      ),
                      onTap: existing == null
                          ? () => setState(() => selected = punch.id)
                          : null,
                    );
                  },
                ),
              if (widget.store.syncError case final String message)
                Text(message, style: type(12, color: const Color(0xffa24758))),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: canLink ? () => Navigator.pop(context, active) : null,
            child: const Text('Use this ID'),
          ),
        ],
      );
    },
  );
}

class FingerprintEnrollment extends StatefulWidget {
  const FingerprintEnrollment({
    super.key,
    required this.store,
    this.employeeId,
    this.enrolled = const [],
    this.fingerLabels = const [],
    this.capture = captureFingerprint,
    this.capturePlacement,
    this.identify = matchFingerprint,
    this.enroll = enrollFingerprint,
  });

  final Workforce store;
  final String? employeeId;
  final List<String> enrolled;
  final List<String> fingerLabels;
  final Future<Uint8List?> Function({void Function()? onLift}) capture;
  final Future<FingerprintPlacement?> Function({
    void Function()? onLift,
    Future<void>? cancel,
  })?
  capturePlacement;
  final Future<String?> Function(Uint8List, Map<String, List<String>>) identify;
  final Future<FingerprintProgress> Function(List<Uint8List>) enroll;

  @override
  State<FingerprintEnrollment> createState() => _FingerprintEnrollmentState();
}

class _FingerprintEnrollmentState extends State<FingerprintEnrollment> {
  static const fingerOptions = [
    'Left thumb',
    'Left index finger',
    'Left middle finger',
    'Left ring finger',
    'Left little finger',
    'Right thumb',
    'Right index finger',
    'Right middle finger',
    'Right ring finger',
    'Right little finger',
  ];
  final samples = <Uint8List>[];
  Completer<void>? placementCancellation;
  late final List<String> enrolled = [...widget.enrolled];
  late final List<String> labels = List.generate(2, (index) {
    final label = widget.fingerLabels.elementAtOrNull(index);
    if (index == 1 && label == widget.fingerLabels.firstOrNull) return '';
    return fingerOptions.contains(label) ? label! : '';
  });
  bool reading = false;
  bool confirming = false;
  String? status;
  bool hasError = false;
  int confirmedTouches = 0;
  int? touchTarget;

  int get finger => (enrolled.length + 1).clamp(1, 2);

  void _clearSamples() {
    for (final sample in samples) {
      sample.fillRange(0, sample.length, 0);
    }
    samples.clear();
    confirmedTouches = 0;
  }

  @override
  void dispose() {
    placementCancellation?.complete();
    _clearSamples();
    super.dispose();
  }

  void _report(String message, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      status = message;
      hasError = error;
    });
  }

  Future<void> _scan() async {
    final currentFinger = finger;
    final label = labels[currentFinger - 1].toLowerCase();
    final fingerToScan = label.isNotEmpty
        ? 'your $label'
        : currentFinger == 1
        ? 'one finger'
        : 'a different finger';
    var retries = 0;
    setState(() => reading = true);
    try {
      while (mounted) {
        final capturePlacement = widget.capturePlacement;
        _report(
          capturePlacement == null
              ? 'Place $fingerToScan flat on the sensor.'
              : 'Hold $fingerToScan flat and still on the sensor.',
        );
        Uint8List? sample;
        try {
          void onLift() => _report('Lift your finger fully.');
          FingerprintPlacement? placement;
          if (capturePlacement == null) {
            sample = await widget.capture(onLift: onLift);
          } else {
            final cancellation = Completer<void>();
            placementCancellation = cancellation;
            try {
              placement = await capturePlacement(
                onLift: onLift,
                cancel: cancellation.future,
              );
              sample = placement?.sample;
            } finally {
              placementCancellation = null;
            }
          }
          if (!mounted) return;
          if (sample == null) {
            throw const FingerprintRetry(
              'No touch detected. Place your finger flat on the sensor.',
            );
          }
          retries = 0;

          _report('Checking fingerprint…');
          if (enrolled.isNotEmpty &&
              await widget.identify(sample, {'current enrollment': enrolled}) !=
                  null) {
            if (!mounted) return;
            _report(
              'That finger is already enrolled here. Use a different finger.',
              error: true,
            );
            return;
          }
          if (!mounted) return;
          final gallery = widget.store.fingerprintTemplates
            ..remove(widget.employeeId);
          final existing = await widget.identify(sample, gallery);
          if (!mounted) return;
          if (existing != null) {
            final name = widget.store.employeeFor(existing)?.name ?? existing;
            _report('This finger is already registered to $name.', error: true);
            return;
          }

          if (placement != null) {
            await _completeFinger(currentFinger, placement.template);
            return;
          }
          samples.add(sample);
          sample = null;
          final FingerprintProgress progress;
          try {
            progress = await widget.enroll(samples);
          } catch (_) {
            if (samples.isNotEmpty) {
              final failed = samples.removeLast();
              failed.fillRange(0, failed.length, 0);
            }
            rethrow;
          }
          if (!mounted) return;
          if (progress.template case final String template) {
            await _completeFinger(currentFinger, template);
            return;
          }
          final previous = confirmedTouches;
          setState(() {
            confirmedTouches = progress.confirmed;
            touchTarget = progress.target;
            if (progress.discardIndex case final int index) {
              final discarded = samples.removeAt(index);
              discarded.fillRange(0, discarded.length, 0);
            }
          });
          if (samples.length >= 8) {
            _clearSamples();
            _report(
              'Could not combine the scans. Try again with the same finger.',
              error: true,
            );
            return;
          }
          _report(
            confirmedTouches > previous
                ? 'Touch accepted. Place the same finger again.'
                : 'Try another touch with the same finger.',
          );
        } on FingerprintRetry catch (failure) {
          retries++;
          if (retries >= 3) {
            _report(
              'Scanning paused. Continue when you’re ready.',
              error: true,
            );
            return;
          }
          _report(failure.message);
        } finally {
          sample?.fillRange(0, sample.length, 0);
        }
        await Future<void>.delayed(const Duration(milliseconds: 700));
      }
    } on FormatException catch (failure) {
      _report(failure.message, error: true);
    } catch (_) {
      _report(
        'The fingerprint reader could not complete the scan.',
        error: true,
      );
    } finally {
      if (mounted) setState(() => reading = false);
    }
  }

  Future<void> _completeFinger(int currentFinger, String template) async {
    _clearSamples();
    setState(() {
      enrolled.add(template);
      confirming = true;
      status = currentFinger == 1
          ? 'Finger 1 enrolled.'
          : 'Both fingerprints enrolled.';
      hasError = false;
    });
    final animationDelay = MediaQuery.disableAnimationsOf(context) ? 0 : 780;
    await Future<void>.delayed(Duration(milliseconds: animationDelay));
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    if (currentFinger == 2) {
      Navigator.of(context).pop(
        FingerprintEnrollmentResult(
          List.unmodifiable(enrolled),
          List.unmodifiable(labels),
        ),
      );
    } else {
      setState(() {
        confirming = false;
        status = 'Switch to a different finger when you’re ready.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final displayStatus =
        status ??
        (widget.capturePlacement != null
            ? 'Place a finger once. Keep it still until the reader asks you to lift.'
            : finger == 1
            ? 'Start with your first finger. Lift it between touches.'
            : 'Start with a different finger. Lift it between touches.');
    return AlertDialog(
      scrollable: true,
      title: const Text('Fingerprint enrollment'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                _FingerStep(
                  number: 1,
                  completed: enrolled.isNotEmpty,
                  active: finger == 1,
                ),
                const SizedBox(width: 10),
                Expanded(child: Container(height: 1, color: line)),
                const SizedBox(width: 10),
                _FingerStep(
                  number: 2,
                  completed: enrolled.length == 2,
                  active: finger == 2,
                ),
              ],
            ),
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              key: ValueKey(finger),
              initialValue: labels[finger - 1].isEmpty
                  ? null
                  : labels[finger - 1],
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Finger label'),
              hint: const Text('Choose a label (optional)'),
              items: [
                for (final option in fingerOptions)
                  if (finger == 1 || option != labels[0])
                    DropdownMenuItem(value: option, child: Text(option)),
              ],
              onChanged: reading || confirming
                  ? null
                  : (label) {
                      if (label == null) return;
                      setState(() {
                        labels[finger - 1] = label;
                        if (finger == 1 && labels[1] == label) labels[1] = '';
                      });
                    },
            ),
            const SizedBox(height: 24),
            _FingerprintIndicator(
              reading: reading && !confirming,
              complete: confirming,
            ),
            const SizedBox(height: 16),
            Semantics(
              liveRegion: true,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 190),
                child: Text(
                  displayStatus,
                  key: ValueKey(displayStatus),
                  textAlign: TextAlign.center,
                  style: type(
                    14,
                    height: 1.45,
                    color: hasError ? const Color(0xffa24758) : ink,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            if (confirmedTouches > 0 && !confirming) ...[
              if (touchTarget case final int target) ...[
                SizedBox(
                  width: 172,
                  child: LinearProgressIndicator(
                    value: confirmedTouches / target,
                  ),
                ),
                const SizedBox(height: 7),
              ],
              Text(
                touchTarget == null
                    ? '$confirmedTouches touches captured'
                    : '$confirmedTouches of $touchTarget matching touches',
                style: type(12, color: muted),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: reading || confirming ? null : _scan,
          icon: const Icon(Icons.fingerprint, size: 19),
          label: Text(
            '${samples.isEmpty ? 'Scan' : 'Continue'} finger $finger',
          ),
        ),
      ],
    );
  }
}

class _FingerStep extends StatelessWidget {
  const _FingerStep({
    required this.number,
    required this.completed,
    required this.active,
  });
  final int number;
  final bool completed, active;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: const Duration(milliseconds: 240),
    decoration: BoxDecoration(
      color: completed || active ? mint : canvas,
      borderRadius: BorderRadius.circular(9),
    ),
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (completed) ...[
          const Icon(Icons.check_rounded, size: 15, color: teal),
          const SizedBox(width: 5),
        ],
        Text(
          'Finger $number',
          style: type(
            13,
            color: active || completed ? teal : muted,
            weight: active || completed ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
      ],
    ),
  );
}

class _FingerprintIndicator extends StatefulWidget {
  const _FingerprintIndicator({required this.reading, this.complete = false});
  final bool reading, complete;

  @override
  State<_FingerprintIndicator> createState() => _FingerprintIndicatorState();
}

class _FingerprintIndicatorState extends State<_FingerprintIndicator>
    with SingleTickerProviderStateMixin {
  late final scan = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );

  void _updateAnimation() {
    if (widget.reading && !MediaQuery.disableAnimationsOf(context)) {
      if (!scan.isAnimating) scan.repeat(reverse: true);
    } else if (scan.isAnimating) {
      scan.reset();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateAnimation();
  }

  @override
  void didUpdateWidget(covariant _FingerprintIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateAnimation();
  }

  @override
  void dispose() {
    scan.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: const Duration(milliseconds: 240),
    width: 112,
    height: 112,
    decoration: BoxDecoration(
      color: widget.complete ? const Color(0xffcef4e1) : mint,
      border: Border.all(
        color: widget.reading || widget.complete ? green : line,
      ),
      borderRadius: BorderRadius.circular(24),
    ),
    clipBehavior: Clip.antiAlias,
    child: Stack(
      alignment: Alignment.center,
      children: [
        if (widget.reading && !MediaQuery.disableAnimationsOf(context))
          AnimatedBuilder(
            animation: scan,
            builder: (context, _) => Positioned(
              top: 20 + scan.value * 70,
              left: 13,
              right: 13,
              child: Container(
                height: 2,
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Color(0x003bdaa0), green, Color(0x003bdaa0)],
                  ),
                  boxShadow: [
                    BoxShadow(color: Color(0x9a3bdaa0), blurRadius: 9),
                  ],
                ),
              ),
            ),
          ),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          transitionBuilder: (child, animation) => ScaleTransition(
            scale: CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutBack,
            ),
            child: child,
          ),
          child: Icon(
            widget.complete ? Icons.check_rounded : Icons.fingerprint,
            key: ValueKey(widget.complete),
            size: 55,
            color: teal,
          ),
        ),
      ],
    ),
  );
}

enum _StationMode {
  automatic('Automatic', null),
  entry('Check in', PunchKind.entry),
  exit('Check out', PunchKind.exit);

  const _StationMode(this.label, this.kind);
  final String label;
  final PunchKind? kind;
}

class FingerprintStation extends StatefulWidget {
  const FingerprintStation({
    super.key,
    required this.store,
    this.clockInPage = false,
    this.display = false,
    this.viewingHistory = false,
    this.onOpenDisplay,
    this.readerSupported,
    this.capture = captureFingerprint,
    this.identify = matchFingerprintSlot,
    this.now = DateTime.now,
  });
  final Workforce store;

  /// Listens continuously and records automatic check-ins and check-outs.
  final bool clockInPage;

  /// Uses the large layout of the full-screen attendance display. Implies
  /// [clockInPage] behaviour.
  final bool display;
  final bool viewingHistory;
  final VoidCallback? onOpenDisplay;
  final bool? readerSupported;
  final Future<Uint8List?> Function({
    void Function()? onLift,
    Future<void>? cancel,
  })
  capture;
  final Future<FingerprintMatch?> Function(Uint8List, Map<String, List<String>>)
  identify;
  final DateTime Function() now;

  @override
  State<FingerprintStation> createState() => _FingerprintStationState();
}

class _FingerprintStationState extends State<FingerprintStation> {
  _StationMode mode = _StationMode.automatic;
  bool running = false;
  bool busy = false;
  bool retrying = false;
  Completer<void>? scanCancellation;
  String? status;
  final confirmationOverlay = OverlayPortalController();
  Timer? confirmationTimer;
  _PunchConfirmation? confirmation;

  bool get supported => widget.readerSupported ?? fingerprintReaderSupported;
  bool get hasFingerprints => widget.store.fingerprintTemplates.isNotEmpty;
  bool get _live => widget.clockInPage || widget.display;
  bool get _active => supported && hasFingerprints;

  String get _detail => !supported
      ? 'USB fingerprint scanning is available in the Windows app.'
      : !_active
      ? 'Enroll a fingerprint from an employee profile to begin.'
      : status ?? 'Preparing the fingerprint reader.';

  String get _stateLabel => retrying
      ? 'Reconnecting'
      : running
      ? 'Listening'
      : 'Waiting';

  @override
  void initState() {
    super.initState();
    if (_live) _startInlineWhenReady();
  }

  @override
  void didUpdateWidget(covariant FingerprintStation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_live) _startInlineWhenReady();
  }

  void _startInlineWhenReady() {
    if (busy || !supported || !hasFingerprints) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !busy && supported && hasFingerprints) {
        unawaited(_listen());
      }
    });
  }

  @override
  void dispose() {
    _cancelScan();
    confirmationTimer?.cancel();
    super.dispose();
  }

  void _cancelScan() {
    final cancellation = scanCancellation;
    if (cancellation != null && !cancellation.isCompleted) {
      cancellation.complete();
    }
  }

  Future<void> _record(FingerprintMatch match) async {
    final employee = widget.store.employeeFor(match.employeeId);
    if (employee == null || !mounted) return;
    final slot = match.slot;
    final finger = slot == null ? null : employee.fingerprintLabel(slot);
    final now = widget.now();
    final today = dayOf(now);
    if (today.isBefore(dayOf(employee.startDate))) {
      setState(
        () => status = '${employee.name} has not reached their start date.',
      );
      return;
    }
    final direction = _live ? null : mode.kind;
    final (openSince: openSince, lastOut: lastOut) = widget.store.clockStatus(
      employee.id,
      now,
    );
    if ((direction == PunchKind.entry && openSince != null) ||
        (direction == PunchKind.exit && openSince == null)) {
      _showExistingStatus(employee, finger, openSince, lastOut);
      return;
    }
    final punch = await widget.store.recordMachineTap(
      employee.id,
      direction: direction,
      at: now,
    );
    if (!mounted || !running) return;
    if (punch == null) {
      _showExistingStatus(employee, finger, openSince, lastOut);
      return;
    }
    _showConfirmation(
      employee,
      finger,
      punch.kind == PunchKind.entry ? 'Clocked in' : 'Clocked out',
      punch.time,
      clockedOut: punch.kind == PunchKind.exit,
    );
  }

  void _showExistingStatus(
    Employee employee,
    String? finger,
    DateTime? openSince,
    DateTime? lastOut,
  ) {
    _showConfirmation(
      employee,
      finger,
      openSince != null
          ? 'Already clocked in'
          : lastOut != null
          ? 'Already clocked out'
          : 'No open check-in',
      openSince ?? lastOut,
      clockedOut: openSince == null,
      alreadyRecorded: true,
    );
  }

  void _showConfirmation(
    Employee employee,
    String? finger,
    String title,
    DateTime? time, {
    required bool clockedOut,
    bool alreadyRecorded = false,
  }) {
    setState(() {
      status = alreadyRecorded
          ? 'No new punch was recorded.'
          : 'Ready for the next fingerprint.';
      confirmation = _PunchConfirmation(
        employee: employee,
        title: title,
        time: time,
        finger: finger,
        clockedOut: clockedOut,
        alreadyRecorded: alreadyRecorded,
      );
    });
    if (!_live) return;
    if (!widget.display) confirmationOverlay.show();
    confirmationTimer?.cancel();
    confirmationTimer = Timer(const Duration(seconds: 6), () {
      setState(_clearConfirmation);
    });
  }

  void _clearConfirmation() {
    confirmationTimer?.cancel();
    // Only the inline scanner hosts the overlay; the dialog and display do not.
    if (confirmationOverlay.isShowing) confirmationOverlay.hide();
    confirmation = null;
  }

  Future<void> _listen() async {
    setState(() {
      running = true;
      busy = true;
      retrying = false;
      status = 'Hold an enrolled finger on the reader until asked to lift.';
    });
    try {
      while (mounted && running) {
        try {
          final cancellation = Completer<void>();
          scanCancellation = cancellation;
          final Uint8List? sample;
          try {
            sample = await widget.capture(
              cancel: cancellation.future,
              onLift: () {
                if (mounted && running) {
                  setState(() {
                    retrying = false;
                    status = 'Lift your finger fully.';
                  });
                }
              },
            );
          } finally {
            scanCancellation = null;
          }
          if (sample == null) {
            if (mounted && running) {
              setState(() {
                retrying = false;
                status =
                    'Hold an enrolled finger on the reader until asked to lift.';
              });
            }
            continue;
          }
          try {
            if (!mounted || !running) return;
            setState(() {
              _clearConfirmation();
              retrying = false;
              status = 'Checking fingerprint…';
            });
            final match = await widget.identify(
              sample,
              widget.store.fingerprintTemplates,
            );
            if (!mounted || !running) return;
            if (match == null) {
              setState(
                () => status =
                    'This scan didn’t match a saved fingerprint. Lift, then try the same finger flat and centered.',
              );
            } else {
              await _record(match);
            }
          } finally {
            sample.fillRange(0, sample.length, 0);
          }
        } on FingerprintRetry catch (failure) {
          if (mounted && running) {
            setState(() {
              _clearConfirmation();
              status = failure.message;
            });
          }
          await Future<void>.delayed(const Duration(milliseconds: 700));
        } catch (error) {
          if (!_live) rethrow;
          if (!mounted || !running) return;
          setState(() {
            _clearConfirmation();
            retrying = true;
            status = error is FormatException
                ? error.message
                : 'The reader or attendance storage is unavailable.';
          });
          await Future<void>.delayed(const Duration(seconds: 2));
        }
      }
    } on FormatException catch (failure) {
      if (mounted) setState(() => status = failure.message);
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              status = 'The reader or local attendance storage is unavailable.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          running = false;
          busy = false;
          retrying = false;
        });
      }
    }
  }

  Widget _clockInPanel() {
    final active = _active;
    final detail = _detail;
    final state = _stateLabel;
    final openDisplay = widget.onOpenDisplay;
    final panel = Surface(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: mint,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.fingerprint, color: teal, size: 25),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'Live fingerprint attendance',
                      style: type(15, weight: FontWeight.w800),
                    ),
                    if (active)
                      Tag(
                        state,
                        dot: true,
                        background: retrying ? canvas : mint,
                        foreground: retrying ? muted : teal,
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Semantics(
                  liveRegion: true,
                  child: Text(detail, style: type(13, color: muted)),
                ),
                if (widget.viewingHistory && active) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Live scans are recorded for today.',
                    style: type(12, color: muted),
                  ),
                ],
              ],
            ),
          ),
          if (openDisplay != null) ...[
            const SizedBox(width: 12),
            if (MediaQuery.sizeOf(context).width < 700)
              IconButton.filled(
                tooltip: 'Open display screen',
                onPressed: openDisplay,
                icon: const Icon(Icons.tv_outlined, size: 19),
              )
            else
              FilledButton.icon(
                onPressed: openDisplay,
                icon: const Icon(Icons.tv_outlined, size: 17),
                label: const Text('Open display screen'),
              ),
          ],
        ],
      ),
    );
    if (openDisplay == null) return panel;
    return Tooltip(
      message: 'Open the full-screen attendance display',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(onTap: openDisplay, child: panel),
      ),
    );
  }

  Widget _displayPanel() => _KioskScanPanel(
    store: widget.store,
    available: _active,
    listening: running && !retrying,
    reconnecting: retrying,
    stateLabel: _stateLabel,
    detail: _detail,
    result: confirmation,
  );

  @override
  Widget build(BuildContext context) => widget.display
      ? _displayPanel()
      : widget.clockInPage
      ? OverlayPortal(
          controller: confirmationOverlay,
          overlayChildBuilder: (context) => IgnorePointer(
            child: SafeArea(
              minimum: const EdgeInsets.all(20),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 470),
                  child: confirmation,
                ),
              ),
            ),
          ),
          child: _clockInPanel(),
        )
      : AlertDialog(
          scrollable: true,
          title: const Text('Live fingerprint attendance'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<_StationMode>(
                  segments: [
                    for (final option in _StationMode.values)
                      ButtonSegment(value: option, label: Text(option.label)),
                  ],
                  selected: {mode},
                  onSelectionChanged: busy
                      ? null
                      : (value) => setState(() => mode = value.single),
                ),
                const SizedBox(height: 16),
                Center(child: _FingerprintIndicator(reading: running)),
                const SizedBox(height: 14),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    status ??
                        'Start listening, then scan either enrolled finger.',
                    textAlign: TextAlign.center,
                    style: type(13, color: muted),
                  ),
                ),
                if (confirmation case final _PunchConfirmation card) ...[
                  const SizedBox(height: 14),
                  card,
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
            FilledButton(
              onPressed: running
                  ? () => setState(() {
                      running = false;
                      _cancelScan();
                      status = 'Stopping the reader…';
                    })
                  : busy || widget.store.fingerprintTemplates.isEmpty
                  ? null
                  : _listen,
              child: Text(running ? 'Stop listening' : 'Start listening'),
            ),
          ],
        );
}

class _PunchConfirmation extends StatelessWidget {
  const _PunchConfirmation({
    required this.employee,
    required this.title,
    required this.time,
    required this.finger,
    required this.clockedOut,
    required this.alreadyRecorded,
  });

  final Employee employee;
  final String title;
  final DateTime? time;
  final String? finger;
  final bool clockedOut, alreadyRecorded;

  @override
  Widget build(BuildContext context) {
    final accent = clockedOut ? const Color(0xff31568f) : teal;
    final at = time;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Material(
        color: white,
        elevation: 12,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              PersonAvatar(employee, size: 68),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: type(17, color: accent, weight: FontWeight.w800),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      employee.name,
                      style: type(16, weight: FontWeight.w800),
                    ),
                    Text(
                      '${employee.designation} · ${employee.department}',
                      style: type(13, color: muted),
                    ),
                    if (at != null)
                      Text(
                        '${longDate(at)} · ${clockTime(at)}',
                        style: type(12, weight: FontWeight.w700),
                      ),
                    if (finger != null)
                      Text(finger!, style: type(11, color: muted)),
                    if (alreadyRecorded)
                      Text(
                        'No new punch recorded',
                        style: type(11, color: muted),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                alreadyRecorded
                    ? Icons.info_outline
                    : Icons.check_circle_outline,
                color: accent,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
