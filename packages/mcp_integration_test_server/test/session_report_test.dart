import 'dart:convert';

import 'package:mcp_integration_test_server/src/evidence_session.dart';
import 'package:mcp_integration_test_server/src/session_report.dart';
import 'package:test/test.dart';

/// A 1x1 PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

const _failure = 'text "Login": expected to exist, found none';

List<EvidenceStep> _steps() {
  final session = EvidenceSession()..start('/tmp/evidence');
  session
    ..record(
      'enterEnv',
      {
        'finder': {'key': 'password'},
        'name': 'E2E_PASSWORD',
      },
      ok: true,
      screenshot: session.nextShotName('enterEnv'),
    )
    ..record(
      'tap',
      {
        'finder': {'key': 'login'},
      },
      ok: true,
      screenshot: session.nextShotName('tap'),
    )
    ..record(
      'expect',
      {
        'finder': {'text': 'Login'},
      },
      ok: false,
      message: _failure,
      screenshot: session.nextShotName('expect'),
    );
  return session.steps;
}

ReportSummary _summary({
  String title = 'Login',
  List<String> failures = const [_failure],
  List<ReportAppError> appErrors = const [],
}) => ReportSummary(
  title: title,
  startedAt: DateTime(2026, 11, 30, 10),
  finishedAt: DateTime(2026, 11, 30, 10, 1, 5),
  device: 'flutter-tester',
  passed: 2,
  failed: failures.length,
  failures: failures,
  appErrors: appErrors,
);

void main() {
  group('describeStepArgs', () {
    test('summarizes finders and other arguments', () {
      expect(
        describeStepArgs('scrollUntilVisible', {
          'finder': {
            'text': 'Item 30',
            'within': {'key': 'list'},
          },
          'scrollable': {'type': 'ListView'},
          'delta': -200,
          'settle': false,
        }),
        'text: "Item 30", within (key: "list"), '
        'scrollable (type: "ListView"), delta: -200, settle: false',
      );
    });

    test('never shows an enterEnv value', () {
      expect(
        describeStepArgs('enterEnv', {
          'finder': {'key': 'password'},
          'name': 'E2E_PASSWORD',
          'text': 'hunter2',
        }),
        'key: "password", name: "E2E_PASSWORD"',
      );
    });
  });

  group('buildSessionReport', () {
    test('lists the steps and summarizes the session', () {
      final report = buildSessionReport(_steps(), _summary());

      expect(report.rows.map((r) => r.label), [
        'enterEnv key: "password", name: "E2E_PASSWORD"',
        'tap key: "login"',
        'expect text: "Login"',
      ]);
      expect(report.rows.map((r) => r.screenshot), [
        '001_enterEnv.png',
        '002_tap.png',
        '003_expect.png',
      ]);
      expect(report.ok, isFalse);
      expect(report.failedSteps, 1);
      expect(report.duration, const Duration(minutes: 1, seconds: 5));
      expect(report.failures, ['#003 expect: $_failure']);
    });

    test('keeps expectation failures that happened outside the steps', () {
      final report = buildSessionReport(
        _steps(),
        _summary(failures: [_failure, 'key "x": expected absent, found 1']),
      );

      expect(report.failures, [
        '#003 expect: $_failure',
        'key "x": expected absent, found 1',
      ]);
    });

    test('passes when every step and expectation held', () {
      final report = buildSessionReport(
        _steps().take(2).toList(),
        _summary(failures: const []),
      );

      expect(report.ok, isTrue);
      expect(report.failures, isEmpty);
    });

    test('fails on app errors', () {
      final report = buildSessionReport(
        const [],
        _summary(
          failures: const [],
          appErrors: [
            ReportAppError.fromJson({
              'kind': 'exception',
              'summary': 'boom',
              'count': 2,
              'afterCommand': 'tap',
              'stack': ['#0 main'],
            }),
          ],
        ),
      );

      expect(report.ok, isFalse);
      expect(report.appErrors.single.stack, ['#0 main']);
    });
  });

  group('renderMarkdown', () {
    test('writes the summary, steps, failures and relative images', () {
      final md = renderMarkdown(buildSessionReport(_steps(), _summary()));

      expect(
        md,
        allOf([
          startsWith('# Login\n'),
          contains('| Duration | 1m 05s |'),
          contains('| Device | flutter-tester |'),
          contains('**❌ FAILED**'),
          contains('- Expectations: 2 passed, 1 failed'),
          contains(
            '| 002 | tap | key: "login" | ✅ | [002_tap.png](002_tap.png) |',
          ),
          contains('| 003 | expect | text: "Login" | ❌ |'),
          contains('## Failures\n\n- #003 expect: $_failure'),
          contains('### 001 · enterEnv key: "password", name: "E2E_PASSWORD"'),
          contains('![002](002_tap.png)'),
        ]),
      );
      expect(md, isNot(contains('## App errors')));
    });

    test('escapes pipes, line breaks and HTML in cells', () {
      final session = EvidenceSession()
        ..start('/tmp/evidence')
        ..record('enterText', {
          'finder': {'key': 'note'},
          'text': 'a|b\n<script>',
        }, ok: true);
      final md = renderMarkdown(
        buildSessionReport(session.steps, _summary(failures: const [])),
      );

      expect(md, contains(r'text: "a\|b<br>&lt;script&gt;"'));
      expect(md, isNot(contains('<script>')));
      expect(md, contains('**✅ PASSED**'));
      expect(md, isNot(contains('## Screenshots')));
    });

    test('wraps link targets that contain spaces', () {
      final session = EvidenceSession()
        ..start('/tmp/evidence')
        ..record('tap', const {}, ok: true, screenshot: '/my shots/a.png');
      final md = renderMarkdown(
        buildSessionReport(session.steps, _summary(failures: const [])),
      );

      expect(md, contains('![001](</my shots/a.png>)'));
    });

    test('says when nothing was recorded', () {
      final md = renderMarkdown(
        buildSessionReport(const [], _summary(failures: const [])),
      );

      expect(md, contains('_No steps recorded._'));
      expect(md, isNot(contains('## Failures')));
    });
  });

  group('renderHtml', () {
    test('escapes text from the app and links images relatively', () {
      final session = EvidenceSession()..start('/tmp/evidence');
      session.record(
        'expect',
        {
          'finder': {'text': '<script>alert(1)</script>'},
        },
        ok: false,
        message: '<img src=x onerror=alert(1)>',
        screenshot: session.nextShotName('expect'),
      );
      final html = renderHtml(
        buildSessionReport(
          session.steps,
          _summary(
            title: 'Login <b>',
            failures: const [],
            appErrors: const [
              ReportAppError(
                kind: 'exception',
                summary: 'boom',
                stack: ['<frame>'],
              ),
            ],
          ),
        ),
      );

      expect(html, isNot(contains('<script>')));
      expect(html, isNot(contains('<img src=x')));
      expect(html, isNot(contains('<b>')));
      expect(
        html,
        allOf([
          startsWith('<!doctype html>'),
          contains('<title>Login &lt;b&gt;</title>'),
          contains('&lt;script&gt;'),
          contains('<img src="001_expect.png"'),
          contains('<a href="001_expect.png">001_expect.png</a>'),
          contains('<details><summary>Stack</summary><pre>&lt;frame&gt;'),
          contains('❌ FAILED'),
        ]),
      );
      expect(html, isNot(contains('http')), reason: 'no external resources');
    });
  });

  group('renderPdf', () {
    test('embeds one page per screenshot', () async {
      final read = <String>[];
      final bytes = await renderPdf(
        buildSessionReport(_steps(), _summary()),
        readShot: (file) async {
          read.add(file);
          return _png;
        },
      );

      expect(latin1.decode(bytes.take(5).toList()), '%PDF-');
      expect(read, ['001_enterEnv.png', '002_tap.png', '003_expect.png']);
      expect(_pageCount(bytes), 4, reason: 'summary + one per screenshot');
    });

    test(
      'draws accented text and survives characters outside Latin-1',
      () async {
        final session = EvidenceSession()..start('/tmp/evidence');
        session.record(
          'tap',
          {
            'finder': {'text': 'Ação concluída — olá 🚀 你好'},
          },
          ok: true,
          screenshot: session.nextShotName('tap'),
        );
        final bytes = await renderPdf(
          buildSessionReport(
            session.steps,
            _summary(title: 'Relatório de evidências', failures: const []),
          ),
          readShot: (_) async => _png,
        );

        expect(latin1.decode(bytes.take(5).toList()), '%PDF-');
        expect(_pageCount(bytes), 2);
      },
    );

    test('notes a screenshot that cannot be read', () async {
      final bytes = await renderPdf(
        buildSessionReport(_steps().take(1).toList(), _summary()),
        readShot: (file) => Future.error(StateError('missing $file')),
      );

      expect(_pageCount(bytes), 2);
    });
  });
}

/// Pages in [pdf], from the page tree's `/Count`.
int _pageCount(List<int> pdf) {
  final text = latin1.decode(pdf);
  final counts = RegExp(
    r'/Type\s*/Pages\b[^>]*?/Count\s+(\d+)|/Count\s+(\d+)[^>]*?/Type\s*/Pages\b',
  ).allMatches(text);
  return int.parse(counts.first.group(1) ?? counts.first.group(2)!);
}
