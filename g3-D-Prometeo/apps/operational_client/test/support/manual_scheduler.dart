import 'dart:async';

class ManualScheduler {
  Duration elapsed = Duration.zero;
  final List<_ScheduledTimer> _timers = [];

  Timer schedule(Duration delay, void Function() run) {
    final timer = _ScheduledTimer(elapsed + delay, run);
    _timers.add(timer);
    return timer;
  }

  int get activeCount => _timers.where((timer) => timer.isActive).length;

  Future<void> advance(Duration delay) async {
    final target = elapsed + delay;
    while (true) {
      final pending =
          _timers
              .where((timer) => timer.isActive && timer.at <= target)
              .toList()
            ..sort((a, b) => a.at.compareTo(b.at));
      if (pending.isEmpty) break;
      final next = pending.first;
      elapsed = next.at;
      next.fire();
      await flushTasks();
    }
    elapsed = target;
    await flushTasks();
  }
}

Future<void> flushTasks() async {
  for (var i = 0; i < 30; i++) {
    await Future<void>.value();
  }
}

class _ScheduledTimer implements Timer {
  _ScheduledTimer(this.at, this.run);
  final Duration at;
  final void Function() run;
  bool _active = true;
  int _tick = 0;
  void fire() {
    if (!_active) return;
    _active = false;
    _tick++;
    run();
  }

  @override
  bool get isActive => _active;
  @override
  int get tick => _tick;
  @override
  void cancel() => _active = false;
}
