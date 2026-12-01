import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'evidence_session.dart';

/// Output format of `session_report`, written as `report.<name>`.
enum ReportFormat {
  md,
  html,
  pdf;

  String get fileName => 'report.$name';
}

/// An error raised inside the app (from the in-app `results` / `errors`).
final class ReportAppError {
  const ReportAppError({
    required this.kind,
    required this.summary,
    this.count = 1,
    this.afterCommand,
    this.stack = const [],
  });

  factory ReportAppError.fromJson(Map<String, Object?> json) => ReportAppError(
    kind: '${json['kind'] ?? 'error'}',
    summary: '${json['summary'] ?? ''}',
    count: (json['count'] as num?)?.toInt() ?? 1,
    afterCommand: json['afterCommand'] as String?,
    stack: [for (final line in json['stack'] as List? ?? const []) '$line'],
  );

  /// `overflow` or `exception`.
  final String kind;
  final String summary;
  final int count;

  /// Command that was running when the error was reported.
  final String? afterCommand;
  final List<String> stack;
}

/// Session-wide data that is not in the steps: expectation totals and errors.
final class ReportSummary {
  const ReportSummary({
    required this.title,
    this.startedAt,
    this.finishedAt,
    this.device,
    this.passed = 0,
    this.failed = 0,
    this.failures = const [],
    this.appErrors = const [],
  });

  final String title;
  final DateTime? startedAt;
  final DateTime? finishedAt;
  final String? device;

  /// Expectations that held / did not hold during the whole app session.
  final int passed;
  final int failed;

  /// Messages of the expectations that did not hold.
  final List<String> failures;
  final List<ReportAppError> appErrors;
}

/// One row of the steps table.
final class ReportRow {
  const ReportRow({
    required this.index,
    required this.tool,
    required this.target,
    required this.ok,
    this.message,
    this.screenshot,
  });

  final int index;
  final String tool;

  /// Summary of the arguments, e.g. `key: "login", settle: false`.
  final String target;
  final bool ok;
  final String? message;

  /// Screenshot path, relative to the report when inside the session folder.
  final String? screenshot;

  /// Zero-padded index, matching the screenshot file prefix (`001`).
  String get number => index.toString().padLeft(3, '0');

  /// `tap key: "login"`.
  String get label => target.isEmpty ? tool : '$tool $target';
}

/// What every format renders: the same rows and sections in the same order.
final class SessionReport {
  const SessionReport({
    required this.title,
    required this.rows,
    required this.failures,
    required this.appErrors,
    required this.passed,
    required this.failed,
    this.startedAt,
    this.finishedAt,
    this.device,
  });

  final String title;
  final DateTime? startedAt;
  final DateTime? finishedAt;
  final String? device;
  final int passed;
  final int failed;
  final List<ReportRow> rows;

  /// Failed steps (`#003 tap: message`) and expectation failures that happened
  /// outside the recorded steps.
  final List<String> failures;
  final List<ReportAppError> appErrors;

  /// True when every step and expectation held and the app raised no error.
  bool get ok =>
      failed == 0 && appErrors.isEmpty && rows.every((row) => row.ok);

  int get failedSteps => rows.where((row) => !row.ok).length;

  Duration? get duration => switch ((startedAt, finishedAt)) {
    (final start?, final end?) => end.difference(start),
    _ => null,
  };

  List<ReportRow> get shots => [
    for (final row in rows)
      if (row.screenshot != null) row,
  ];
}

/// Builds the report model shared by [renderMarkdown], [renderHtml] and
/// [renderPdf].
SessionReport buildSessionReport(
  List<EvidenceStep> steps,
  ReportSummary summary,
) {
  final rows = [
    for (final step in steps)
      ReportRow(
        index: step.index,
        tool: step.tool,
        target: describeStepArgs(step.tool, step.args),
        ok: step.ok,
        message: step.message,
        screenshot: step.screenshot,
      ),
  ];
  final stepMessages = {for (final row in rows) ?row.message};
  return SessionReport(
    title: summary.title,
    startedAt: summary.startedAt,
    finishedAt: summary.finishedAt,
    device: summary.device,
    passed: summary.passed,
    failed: summary.failed,
    rows: rows,
    failures: [
      for (final row in rows)
        if (!row.ok) '#${row.number} ${row.tool}: ${row.message ?? 'failed'}',
      for (final failure in summary.failures)
        if (!stepMessages.contains(failure)) failure,
    ],
    appErrors: summary.appErrors,
  );
}

/// Short, readable summary of a step's arguments. `enterEnv` only ever shows
/// the variable name, never a value.
String describeStepArgs(String tool, Map<String, Object?> args) => [
  for (final MapEntry(:key, :value) in args.entries)
    if (!(tool == 'enterEnv' && key == 'text'))
      switch (value) {
        final Map<Object?, Object?> finder when key == 'finder' =>
          _describeFinder(finder),
        final Map<Object?, Object?> finder =>
          '$key (${_describeFinder(finder)})',
        _ => '$key: ${_describeValue(value)}',
      },
].join(', ');

String _describeFinder(Map<Object?, Object?> finder) => [
  for (final MapEntry(:key, :value) in finder.entries)
    if (value case final Map<Object?, Object?> inner)
      '$key (${_describeFinder(inner)})'
    else
      '$key: ${_describeValue(value)}',
].join(', ');

String _describeValue(Object? value) =>
    value is String ? '"$value"' : jsonEncode(value);

// --- Markdown ---------------------------------------------------------------

/// GitHub-flavored Markdown with relative screenshot links.
String renderMarkdown(SessionReport report) {
  final out = StringBuffer()
    ..writeln('# ${_mdText(report.title)}')
    ..writeln()
    ..writeln('| | |')
    ..writeln('|---|---|');
  for (final (name, value) in _metadata(report)) {
    out.writeln('| $name | ${_mdCell(value)} |');
  }
  out
    ..writeln()
    ..writeln('## Summary')
    ..writeln()
    ..writeln(report.ok ? '**✅ PASSED**' : '**❌ FAILED**')
    ..writeln();
  for (final line in _summaryLines(report)) {
    out.writeln('- $line');
  }

  out
    ..writeln()
    ..writeln('## Steps')
    ..writeln();
  if (report.rows.isEmpty) {
    out.writeln('_No steps recorded._');
  } else {
    out
      ..writeln('| # | Step | Target | Status | Screenshot |')
      ..writeln('|---|---|---|---|---|');
    for (final row in report.rows) {
      final shot = switch (row.screenshot) {
        final file? => '[${_mdCell(_fileName(file))}](${_mdTarget(file)})',
        null => '',
      };
      out.writeln(
        '| ${row.number} | ${row.tool} | ${_mdCell(row.target)} | '
        '${row.ok ? '✅' : '❌'} | $shot |',
      );
    }
  }

  if (report.failures.isNotEmpty) {
    out
      ..writeln()
      ..writeln('## Failures')
      ..writeln();
    for (final failure in report.failures) {
      out.writeln('- ${_mdCell(failure)}');
    }
  }

  if (report.appErrors.isNotEmpty) {
    out
      ..writeln()
      ..writeln('## App errors')
      ..writeln();
    for (final error in report.appErrors) {
      out.writeln('- ${_mdCell(_appErrorLine(error))}');
      if (error.stack.isNotEmpty) {
        out
          ..writeln()
          ..writeln('  ```')
          ..writeAll(error.stack.map((line) => '  $line\n'))
          ..writeln('  ```');
      }
    }
  }

  if (report.shots.isNotEmpty) {
    out
      ..writeln()
      ..writeln('## Screenshots');
    for (final row in report.shots) {
      out
        ..writeln()
        ..writeln('### ${row.number} · ${_mdCell(row.label)}')
        ..writeln()
        ..writeln('![${row.number}](${_mdTarget(row.screenshot!)})');
    }
  }
  return out.toString();
}

/// Text that cannot break a table row nor inject raw HTML.
String _mdCell(String text) =>
    _mdText(text).replaceAll('|', r'\|').replaceAll(RegExp(r'\r?\n'), '<br>');

String _mdText(String text) =>
    text.replaceAll('<', '&lt;').replaceAll('>', '&gt;');

/// Link target; angle brackets keep paths with spaces or parentheses intact.
String _mdTarget(String path) => RegExp(r'[\s()<>]').hasMatch(path)
    ? '<${path.replaceAll('>', '%3E')}>'
    : path;

// --- HTML -------------------------------------------------------------------

const _html = HtmlEscape();
const _attr = HtmlEscape(HtmlEscapeMode.attribute);

/// A single self-contained page: inline CSS, no scripts, relative images.
String renderHtml(SessionReport report) {
  final title = _html.convert(report.title);
  final out = StringBuffer()
    ..writeln('<!doctype html>')
    ..writeln('<html lang="en">')
    ..writeln('<head>')
    ..writeln('<meta charset="utf-8">')
    ..writeln(
      '<meta name="viewport" content="width=device-width, initial-scale=1">',
    )
    ..writeln('<title>$title</title>')
    ..writeln('<style>$_css</style>')
    ..writeln('</head>')
    ..writeln('<body>')
    ..writeln('<h1>$title</h1>')
    ..writeln('<table class="meta">');
  for (final (name, value) in _metadata(report)) {
    out.writeln('<tr><th>$name</th><td>${_html.convert(value)}</td></tr>');
  }
  out
    ..writeln('</table>')
    ..writeln('<h2>Summary</h2>')
    ..writeln(
      report.ok
          ? '<p class="status pass">✅ PASSED</p>'
          : '<p class="status fail">❌ FAILED</p>',
    )
    ..writeln('<ul>');
  for (final line in _summaryLines(report)) {
    out.writeln('<li>${_html.convert(line)}</li>');
  }
  out
    ..writeln('</ul>')
    ..writeln('<h2>Steps</h2>');
  if (report.rows.isEmpty) {
    out.writeln('<p><em>No steps recorded.</em></p>');
  } else {
    out
      ..writeln('<table class="steps">')
      ..writeln(
        '<tr><th>#</th><th>Step</th><th>Target</th><th>Status</th>'
        '<th>Screenshot</th></tr>',
      );
    for (final row in report.rows) {
      final shot = switch (row.screenshot) {
        final file? =>
          '<a href="${_attr.convert(file)}">'
              '${_html.convert(_fileName(file))}</a>',
        null => '',
      };
      out.writeln(
        '<tr class="${row.ok ? 'pass' : 'fail'}">'
        '<td>${row.number}</td>'
        '<td>${_html.convert(row.tool)}</td>'
        '<td>${_html.convert(row.target)}</td>'
        '<td>${row.ok ? '✅' : '❌'}</td>'
        '<td>$shot</td></tr>',
      );
    }
    out.writeln('</table>');
  }

  if (report.failures.isNotEmpty) {
    out
      ..writeln('<h2>Failures</h2>')
      ..writeln('<ul>');
    for (final failure in report.failures) {
      out.writeln('<li>${_html.convert(failure)}</li>');
    }
    out.writeln('</ul>');
  }

  if (report.appErrors.isNotEmpty) {
    out
      ..writeln('<h2>App errors</h2>')
      ..writeln('<ul>');
    for (final error in report.appErrors) {
      out.write('<li>${_html.convert(_appErrorLine(error))}');
      if (error.stack.isNotEmpty) {
        out.write(
          '<details><summary>Stack</summary>'
          '<pre>${_html.convert(error.stack.join('\n'))}</pre></details>',
        );
      }
      out.writeln('</li>');
    }
    out.writeln('</ul>');
  }

  if (report.shots.isNotEmpty) {
    out.writeln('<h2>Screenshots</h2>');
    for (final row in report.shots) {
      out
        ..writeln('<figure>')
        ..writeln(
          '<figcaption>${row.number} · ${_html.convert(row.label)}'
          '</figcaption>',
        )
        ..writeln(
          '<img src="${_attr.convert(row.screenshot!)}" '
          'alt="${_attr.convert('${row.number} ${row.label}')}">',
        )
        ..writeln('</figure>');
    }
  }
  out
    ..writeln('</body>')
    ..writeln('</html>');
  return out.toString();
}

const _css =
    'body{font-family:system-ui,sans-serif;margin:2rem auto;max-width:60rem;'
    'padding:0 1rem;color:#1f2328;background:#fff}'
    'table{border-collapse:collapse;margin:1rem 0}'
    'th,td{border:1px solid #d0d7de;padding:.3rem .6rem;text-align:left;'
    'vertical-align:top}'
    'tr.fail td{background:#ffebe9}'
    '.status{font-weight:bold;font-size:1.2rem}'
    '.pass{color:#1a7f37}.fail{color:#cf222e}'
    'pre{overflow-x:auto;background:#f6f8fa;padding:.5rem}'
    'figure{margin:1.5rem 0}figcaption{font-weight:bold;margin-bottom:.5rem}'
    'img{max-width:100%;max-height:80vh;border:1px solid #d0d7de}';

// --- PDF --------------------------------------------------------------------

/// Reads a screenshot referenced by a row (relative to the session folder).
typedef ShotReader = Future<List<int>> Function(String file);

/// A PDF with the summary, the steps table and one page per screenshot; the
/// images are embedded, so the file can be sent on its own.
///
/// Uses the standard Helvetica font, which covers Latin-1 (accents included);
/// characters outside it are replaced, so app text never breaks the file.
Future<Uint8List> renderPdf(
  SessionReport report, {
  required ShotReader readShot,
}) async {
  const pass = PdfColor.fromInt(0xff1a7f37);
  const fail = PdfColor.fromInt(0xffcf222e);
  final doc = pw.Document(
    title: _pdfText(report.title),
    creator: 'mcp_integration_test_server',
  );

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      build: (context) => [
        pw.Header(level: 0, text: _pdfText(report.title)),
        for (final (name, value) in _metadata(report))
          pw.Text('$name: ${_pdfText(value)}'),
        pw.Header(level: 1, text: 'Summary'),
        pw.Text(
          report.ok ? 'PASSED' : 'FAILED',
          style: pw.TextStyle(
            fontWeight: pw.FontWeight.bold,
            fontSize: 16,
            color: report.ok ? pass : fail,
          ),
        ),
        for (final line in _summaryLines(report)) pw.Bullet(text: line),
        pw.Header(level: 1, text: 'Steps'),
        if (report.rows.isEmpty)
          pw.Text('No steps recorded.')
        else
          pw.TableHelper.fromTextArray(
            headers: ['#', 'Step', 'Target', 'Status', 'Screenshot'],
            data: [
              for (final row in report.rows)
                [
                  row.number,
                  row.tool,
                  _pdfText(row.target),
                  row.ok ? 'PASS' : 'FAIL',
                  _pdfText(_fileName(row.screenshot ?? '')),
                ],
            ],
            cellStyle: const pw.TextStyle(fontSize: 8),
            headerStyle: pw.TextStyle(
              fontSize: 8,
              fontWeight: pw.FontWeight.bold,
            ),
            columnWidths: const {
              0: pw.FixedColumnWidth(28),
              1: pw.FixedColumnWidth(70),
              2: pw.FlexColumnWidth(),
              3: pw.FixedColumnWidth(36),
              4: pw.FixedColumnWidth(100),
            },
            cellDecoration: (column, data, row) => column == 3
                ? pw.BoxDecoration(
                    color: data == 'PASS'
                        ? const PdfColor.fromInt(0xffdafbe1)
                        : const PdfColor.fromInt(0xffffebe9),
                  )
                : const pw.BoxDecoration(),
          ),
        if (report.failures.isNotEmpty) ...[
          pw.Header(level: 1, text: 'Failures'),
          for (final failure in report.failures)
            pw.Bullet(text: _pdfText(failure)),
        ],
        if (report.appErrors.isNotEmpty) ...[
          pw.Header(level: 1, text: 'App errors'),
          for (final error in report.appErrors) ...[
            pw.Bullet(text: _pdfText(_appErrorLine(error))),
            if (error.stack.isNotEmpty)
              pw.Padding(
                padding: const pw.EdgeInsets.only(left: 16, bottom: 6),
                child: pw.Text(
                  _pdfText(error.stack.take(15).join('\n')),
                  style: const pw.TextStyle(fontSize: 7),
                ),
              ),
          ],
        ],
      ],
    ),
  );

  for (final row in report.shots) {
    final file = row.screenshot!;
    pw.Widget body;
    try {
      final bytes = await readShot(file);
      body = pw.Image(
        pw.MemoryImage(bytes is Uint8List ? bytes : Uint8List.fromList(bytes)),
        fit: pw.BoxFit.contain,
      );
    } catch (error) {
      body = pw.Text(
        _pdfText('Screenshot unavailable ($file): $error'),
        style: const pw.TextStyle(color: fail),
      );
    }
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Header(level: 1, text: _pdfText('${row.number} · ${row.label}')),
            pw.Expanded(child: pw.Center(child: body)),
          ],
        ),
      ),
    );
  }
  return doc.save();
}

const _pdfReplacements = {
  '…': '...',
  '“': '"',
  '”': '"',
  '‘': "'",
  '’': "'",
  '–': '-',
  '—': '-',
  '→': '->',
  '←': '<-',
  '•': '*',
  '✅': '[ok]',
  '❌': '[x]',
};

/// Keeps Latin-1 (what the standard PDF fonts can draw) and replaces the
/// rest, so screen text with emoji or other scripts never fails the render.
String _pdfText(String text) {
  final out = StringBuffer();
  for (final rune in text.runes) {
    final char = String.fromCharCode(rune);
    out.write(rune <= 0xff ? char : (_pdfReplacements[char] ?? '?'));
  }
  return out.toString();
}

// --- Shared -----------------------------------------------------------------

List<(String, String)> _metadata(SessionReport report) => [
  if (report.startedAt case final start?) ('Started', _formatDate(start)),
  if (report.finishedAt case final end?) ('Finished', _formatDate(end)),
  if (report.duration case final duration?)
    ('Duration', _formatDuration(duration)),
  if (report.device case final device?) ('Device', device),
];

List<String> _summaryLines(SessionReport report) => [
  'Steps: ${report.rows.length} (${report.failedSteps} failed)',
  'Expectations: ${report.passed} passed, ${report.failed} failed',
  'App errors: ${report.appErrors.length}',
  'Screenshots: ${report.shots.length}',
];

String _appErrorLine(ReportAppError error) {
  final after = switch (error.afterCommand) {
    final command? => ', after $command',
    null => '',
  };
  return '${error.kind}: ${error.summary} (x${error.count}$after)';
}

String _fileName(String path) => path.split(RegExp(r'[\\/]')).last;

String _formatDate(DateTime date) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${date.year}-${two(date.month)}-${two(date.day)} '
      '${two(date.hour)}:${two(date.minute)}:${two(date.second)}';
}

String _formatDuration(Duration duration) {
  final minutes = duration.inMinutes;
  final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
  return minutes > 0 ? '${minutes}m ${seconds}s' : '${duration.inSeconds}s';
}
