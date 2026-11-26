import 'dart:async';

class _Task implements Timer {
  _Task(this.due, this.run);
  final Duration due;
  final void Function() run;
  @override
  bool isActive = true;
  @override
  int get tick => isActive ? 0 : 1;
  @override
  void cancel() => isActive = false;
}

class RecoveryTestClock {
  Duration elapsed = Duration.zero;
  final _tasks = <_Task>[];
  Timer schedule(Duration delay, void Function() run) {
    final task = _Task(elapsed + delay, run);
    _tasks.add(task);
    return task;
  }

  void advance(int seconds) => advanceDuration(Duration(seconds: seconds));

  void advanceDuration(Duration duration) {
    elapsed += duration;
    for (final task in _tasks.toList()) {
      if (task.isActive && task.due <= elapsed) {
        task.cancel();
        task.run();
      }
    }
  }

  int get active => _tasks.where((task) => task.isActive).length;
}

Future<void> flushRecoveryTasks() async {
  for (var i = 0; i < 100; i++) {
    await Future<void>.value();
  }
}
