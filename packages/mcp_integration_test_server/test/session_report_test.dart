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

  group('reportFileName', () {
    final day = DateTime(2026, 12, 1, 15, 30);

    test('names the file after what is tested and the day', () {
      expect(
        reportFileName('Login com senha inválida', day),
        'test_report_login_com_senha_invalida_2026-12-01.pdf',
      );
      expect(
        reportFileName('Issue #6 - emulador / Ação', day),
        'test_report_issue_6_emulador_acao_2026-12-01.pdf',
      );
    });

    test('keeps only the prefix and the day for a title without letters', () {
      expect(reportFileName('🚀 ---', day), 'test_report_2026-12-01.pdf');
    });

    test('shortens long titles', () {
      final name = reportFileName('a' * 100, day);
      expect(name, 'test_report_${'a' * 60}_2026-12-01.pdf');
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
