import 'session_recorder.dart';

/// Tools whose calls are logged as evidence: every replayable step plus
/// `screenshot`. Queries (`snapshot`, `find`, `getText`...) are not logged.
const evidenceTools = {...recordableTools, 'screenshot'};

/// One tool call of an evidence session, successful or not.
final class EvidenceStep {
  EvidenceStep({
    required this.index,
    required this.tool,
    required Map<String, Object?> args,
    required this.ok,
    required this.at,
    this.message,
    this.screenshot,
  }) : args = _frozen(args);

  /// 1-based position in the session; also the number of its screenshot.
  final int index;

  /// Tool name, e.g. `tap`, `enterEnv`, `screenshot`.
  final String tool;

  /// Arguments the tool was called with (without `shot` / `shotImage`).
  /// `enterEnv` only carries the variable name, never its value.
  final Map<String, Object?> args;

  /// False when the tool failed or an `expect` did not hold.
  final bool ok;

  /// Error or failed expectation message.
  final String? message;

  /// Screenshot file: relative to the session folder (e.g. `001_tap.png`) or,
  /// for a `shot` saved elsewhere, its absolute path.
  final String? screenshot;

  /// When the call finished.
  final DateTime at;

  static Map<String, Object?> _frozen(Map<String, Object?> map) =>
      Map.unmodifiable({
        for (final MapEntry(:key, :value) in map.entries)
          key: _frozenValue(value),
      });

  static Object? _frozenValue(Object? value) => switch (value) {
    final Map<Object?, Object?> map => _frozen(map.cast<String, Object?>()),
    final List<Object?> list => List<Object?>.unmodifiable(
      list.map(_frozenValue),
    ),
    _ => value,
  };
}

/// Steps and screenshots of a session between `recording_start { evidenceDir }`
/// and `recording_stop`. Steps are kept after stopping so a report can be
/// written later.
final class EvidenceSession {
  final _steps = <EvidenceStep>[];
  String? _dir;
  bool _active = false;
  DateTime? _startedAt;
  DateTime? _finishedAt;

  bool get isActive => _active;

  /// Folder of the current (or last) session; null when none was started.
  String? get dir => _dir;

  DateTime? get startedAt => _startedAt;

  DateTime? get finishedAt => _finishedAt;

  List<EvidenceStep> get steps => List.unmodifiable(_steps);

  /// Clears previous steps and starts a session that saves to [dir].
  void start(String dir, {DateTime? now}) {
    _steps.clear();
    _dir = dir;
    _active = true;
    _startedAt = now ?? DateTime.now();
    _finishedAt = null;
  }

  void stop({DateTime? now}) {
    if (!_active) {
      return;
    }
    _active = false;
    _finishedAt = now ?? DateTime.now();
  }

  /// File name of the screenshot of the next step, e.g. `001_tap.png`. The
  /// number is the step index, so files line up with the report rows.
  String nextShotName(String tool) =>
      '${(_steps.length + 1).toString().padLeft(3, '0')}_$tool.png';

  /// Adds a step when active and [tool] is an evidence tool; returns it, or
  /// null when it was ignored.
  EvidenceStep? record(
    String tool,
    Map<String, Object?> args, {
    required bool ok,
    String? message,
    String? screenshot,
    DateTime? at,
  }) {
    if (!_active || !evidenceTools.contains(tool)) {
      return null;
    }
    final step = EvidenceStep(
      index: _steps.length + 1,
      tool: tool,
      args: args,
      ok: ok,
      message: message,
      screenshot: screenshot,
      at: at ?? DateTime.now(),
    );
    _steps.add(step);
    return step;
  }
}
