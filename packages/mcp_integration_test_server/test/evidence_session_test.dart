import 'package:mcp_integration_test_server/src/evidence_session.dart';
import 'package:test/test.dart';

const _login = {
  'finder': {'key': 'login'},
};

void main() {
  group('EvidenceSession', () {
    test('records nothing until started', () {
      final session = EvidenceSession();

      expect(session.record('tap', _login, ok: true), isNull);
      expect(session.isActive, isFalse);
      expect(session.dir, isNull);
      expect(session.steps, isEmpty);
    });

    test('numbers the screenshots after the step index', () {
      final session = EvidenceSession()..start('/tmp/evidence');

      expect(session.nextShotName('tap'), '001_tap.png');
      session.record('tap', _login, ok: true, screenshot: '001_tap.png');
      expect(session.nextShotName('enterEnv'), '002_enterEnv.png');
      session.record('enterEnv', {'name': 'E2E_PASSWORD'}, ok: true);

      expect(session.steps.map((s) => s.index), [1, 2]);
      expect(session.steps.first.screenshot, '001_tap.png');
    });

    test('logs actions, expectations and screenshot but not queries', () {
      final session = EvidenceSession()..start('/tmp/evidence');
      for (final tool in ['snapshot', 'find', 'getText', 'test_results']) {
        expect(session.record(tool, const {}, ok: true), isNull, reason: tool);
      }
      session
        ..record('tap', _login, ok: true)
        ..record('expect', _login, ok: true)
        ..record('screenshot', const {}, ok: true)
        ..record('app_restart', const {}, ok: true);

      expect(session.steps.map((s) => s.tool), [
        'tap',
        'expect',
        'screenshot',
        'app_restart',
      ]);
    });

    test('keeps failed calls with their message', () {
      final session = EvidenceSession()
        ..start('/tmp/evidence')
        ..record(
          'expect',
          _login,
          ok: false,
          message: 'key "login": expected to exist, found none',
        )
        ..record('tap', _login, ok: false, message: 'No widget found');

      expect(session.steps.map((s) => s.ok), [false, false]);
      expect(session.steps.last.message, 'No widget found');
    });

    test('copies the arguments so later changes do not leak in', () {
      final finder = <String, Object?>{'key': 'login'};
      final args = <String, Object?>{
        'finder': finder,
        'list': ['a'],
      };
      final session = EvidenceSession()
        ..start('/tmp/evidence')
        ..record('tap', args, ok: true);
      finder['key'] = 'changed';
      args.remove('finder');

      final step = session.steps.single;
      expect(step.args, {
        'finder': {'key': 'login'},
        'list': ['a'],
      });
      expect(() => step.args['x'] = 1, throwsUnsupportedError);
      expect(
        () => (step.args['list']! as List).add('b'),
        throwsUnsupportedError,
      );
    });

    test('keeps the steps after stop and resets them on a new start', () {
      final started = DateTime(2026, 11, 30, 10);
      final finished = DateTime(2026, 11, 30, 10, 5);
      final session = EvidenceSession()
        ..start('/tmp/a', now: started)
        ..record('pressBack', const {}, ok: true)
        ..stop(now: finished)
        ..record('pressBack', const {}, ok: true);

      expect(session.isActive, isFalse);
      expect(session.steps, hasLength(1));
      expect(session.dir, '/tmp/a');
      expect(session.startedAt, started);
      expect(session.finishedAt, finished);

      session.start('/tmp/b');
      expect(session.steps, isEmpty);
      expect(session.dir, '/tmp/b');
      expect(session.finishedAt, isNull);
      expect(session.nextShotName('tap'), '001_tap.png');
    });
  });
}
