import 'dart:async';

/// Both recovery and reconnect use one-shot, cancellable timers.
typedef RecoveryScheduler = Timer Function(Duration delay, void Function() run);

Timer scheduleRecovery(Duration delay, void Function() run) =>
    Timer(delay, run);
