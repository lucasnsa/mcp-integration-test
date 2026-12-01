import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'evidence_session.dart';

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

/// What the PDF draws: rows and sections in report order.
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

/// Builds the report model that [renderPdf] draws.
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

/// Reads a screenshot referenced by a row (relative to the session folder).
typedef ShotReader = Future<List<int>> Function(String file);

/// File name of the report: `test_report_`, what the scenario tests and the
/// date, e.g. `Login with an invalid password` on 2026-12-01 →
/// `test_report_login_with_an_invalid_password_2026-12-01.pdf`. Accents are
/// dropped (`Ação` → `acao`) and anything else that is not a letter or digit
/// becomes `_`.
String reportFileName(String title, DateTime date) {
  final buffer = StringBuffer();
  for (final char in title.toLowerCase().split('')) {
    buffer.write(_unaccented[char] ?? char);
  }
  var slug = buffer
      .toString()
      .replaceAll(RegExp('[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  if (slug.length > 60) {
    slug = slug.substring(0, 60).replaceAll(RegExp(r'_+$'), '');
  }
  return [
        'test_report',
        if (slug.isNotEmpty) slug,
        _formatDay(date),
      ].join('_') +
      '.pdf';
}

const _unaccented = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', //
  'ç': 'c',
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e',
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i',
  'ñ': 'n',
  'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o',
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u',
  'ý': 'y', 'ÿ': 'y',
};

// mit brand palette: Graphite for the dark band and text, Mint as the accent
// on dark, Emerald as the brand/pass color on light, Paper as the page
// background and Fail only for errors.
const _graphite = PdfColor.fromInt(0xff15171c);
const _mint = PdfColor.fromInt(0xff34d399);
const _emerald = PdfColor.fromInt(0xff047857);
const _paper = PdfColor.fromInt(0xfff6f6f3);
const _fail = PdfColor.fromInt(0xffe5484d);
const _ink = _graphite;
const _muted = PdfColor.fromInt(0xff5c616b);
const _onDarkMuted = PdfColor.fromInt(0xff9ba1a6);
const _line = PdfColor.fromInt(0xffe2e2dc);
const _card = PdfColor.fromInt(0xffffffff);
const _pass = _emerald;
const _passBg = PdfColor.fromInt(0xffd6f5e7);
const _failBg = PdfColor.fromInt(0xfffcebeb);

/// Page body height left for a screenshot under its caption (A4, 36pt margins,
/// running header and footer).
const _shotHeight = 560.0;

/// A PDF with a cover summary, the steps table, failures, app errors and one
/// page per screenshot; the images are embedded, so the file can be sent on
/// its own. Every page carries the title, the status and "Page X of Y".
///
/// Uses the standard Helvetica font, which covers Latin-1 (accents included);
/// characters outside it are replaced, so app text never breaks the file.
Future<Uint8List> renderPdf(
  SessionReport report, {
  required ShotReader readShot,
}) async {
  final images = <String, pw.ImageProvider>{};
  final unreadable = <String, Object>{};
  for (final row in report.shots) {
    final file = row.screenshot!;
    try {
      final bytes = await readShot(file);
      images[file] = pw.MemoryImage(
        bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
      );
    } catch (error) {
      unreadable[file] = error;
    }
  }

  final title = _pdfText(report.title);
  final doc = pw.Document(
    title: title,
    subject: 'Integration test evidence report',
    creator: 'mcp_integration_test_server',
  );
  doc.addPage(
    pw.MultiPage(
      pageTheme: pw.PageTheme(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(36, 28, 36, 28),
        theme: pw.ThemeData.withFont(
          base: pw.Font.helvetica(),
          bold: pw.Font.helveticaBold(),
          italic: pw.Font.helveticaOblique(),
          boldItalic: pw.Font.helveticaBoldOblique(),
        ).copyWith(defaultTextStyle: const pw.TextStyle(color: _ink)),
        buildBackground: (context) => pw.FullPage(
          ignoreMargins: true,
          child: pw.Container(color: _paper),
        ),
      ),
      header: (context) => context.pageNumber == 1
          ? pw.SizedBox()
          : _runningHeader(title, report.ok),
      footer: (context) => _footer(context, report),
      build: (context) => [
        _cover(report, title),
        pw.SizedBox(height: 18),
        _kpis(report),
        pw.SizedBox(height: 22),
        _sectionTitle('Steps'),
        _stepsTable(report),
        if (report.failures.isNotEmpty) ...[
          pw.SizedBox(height: 18),
          _sectionTitle('Failures'),
          for (final failure in report.failures) _callout(_pdfText(failure)),
        ],
        if (report.appErrors.isNotEmpty) ...[
          pw.SizedBox(height: 18),
          _sectionTitle('App errors'),
          for (final error in report.appErrors) _appError(error),
        ],
        for (final row in report.shots) ...[
          pw.NewPage(),
          _shotCaption(row),
          pw.SizedBox(height: 12),
          _shot(row, images[row.screenshot!], unreadable[row.screenshot!]),
        ],
      ],
    ),
  );
  return doc.save();
}

pw.Widget _cover(SessionReport report, String title) => pw.Container(
  padding: const pw.EdgeInsets.fromLTRB(22, 20, 22, 20),
  decoration: const pw.BoxDecoration(
    color: _graphite,
    borderRadius: pw.BorderRadius.all(pw.Radius.circular(6)),
  ),
  child: pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'MIT  ·  INTEGRATION TEST EVIDENCE REPORT',
                  style: pw.TextStyle(
                    fontSize: 8,
                    letterSpacing: 1.2,
                    fontWeight: pw.FontWeight.bold,
                    color: _mint,
                  ),
                ),
                pw.SizedBox(height: 6),
                pw.Text(
                  title,
                  style: pw.TextStyle(
                    fontSize: 22,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.white,
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(width: 12),
          _statusBadge(report.ok, large: true),
        ],
      ),
      pw.SizedBox(height: 16),
      pw.Row(
        children: [
          for (final (name, value) in _metadata(report))
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    name.toUpperCase(),
                    style: const pw.TextStyle(
                      fontSize: 7,
                      letterSpacing: 0.8,
                      color: _onDarkMuted,
                    ),
                  ),
                  pw.SizedBox(height: 3),
                  pw.Text(
                    _pdfText(value),
                    style: const pw.TextStyle(
                      fontSize: 10,
                      color: PdfColors.white,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    ],
  ),
);

pw.Widget _kpis(SessionReport report) {
  pw.Widget tile(
    String label,
    String value, {
    bool bad = false,
    bool last = false,
  }) => pw.Expanded(
    child: pw.Container(
      height: 62,
      margin: pw.EdgeInsets.only(right: last ? 0 : 6),
      padding: const pw.EdgeInsets.fromLTRB(12, 10, 10, 8),
      decoration: pw.BoxDecoration(
        color: bad ? _failBg : _card,
        border: pw.Border(
          left: pw.BorderSide(color: bad ? _fail : _emerald, width: 3),
        ),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            value,
            style: pw.TextStyle(
              fontSize: 18,
              fontWeight: pw.FontWeight.bold,
              color: bad ? _fail : _ink,
            ),
          ),
          pw.SizedBox(height: 2),
          pw.Text(label, style: const pw.TextStyle(fontSize: 8, color: _muted)),
        ],
      ),
    ),
  );

  return pw.Row(
    children: [
      tile('Steps', '${report.rows.length}'),
      tile(
        'Failed steps',
        '${report.failedSteps}',
        bad: report.failedSteps > 0,
      ),
      tile('Expectations passed', '${report.passed}'),
      tile('Expectations failed', '${report.failed}', bad: report.failed > 0),
      tile(
        'App errors',
        '${report.appErrors.length}',
        bad: report.appErrors.isNotEmpty,
      ),
      tile('Screenshots', '${report.shots.length}', last: true),
    ],
  );
}

pw.Widget _sectionTitle(String text) => pw.Container(
  width: double.infinity,
  margin: const pw.EdgeInsets.only(bottom: 8),
  padding: const pw.EdgeInsets.only(bottom: 4),
  decoration: const pw.BoxDecoration(
    border: pw.Border(bottom: pw.BorderSide(color: _line)),
  ),
  child: pw.Text(
    text,
    style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
  ),
);

pw.Widget _stepsTable(SessionReport report) {
  if (report.rows.isEmpty) {
    return pw.Text(
      'No steps recorded.',
      style: pw.TextStyle(color: _muted, fontStyle: pw.FontStyle.italic),
    );
  }
  pw.Widget cell(String text, {pw.TextStyle? style}) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
    child: pw.Text(text, style: const pw.TextStyle(fontSize: 8.5).merge(style)),
  );
  final headerStyle = pw.TextStyle(
    fontSize: 8,
    fontWeight: pw.FontWeight.bold,
    color: PdfColors.white,
  );

  return pw.Table(
    columnWidths: const {
      0: pw.FixedColumnWidth(30),
      1: pw.FixedColumnWidth(86),
      2: pw.FlexColumnWidth(),
      3: pw.FixedColumnWidth(48),
    },
    border: const pw.TableBorder(
      horizontalInside: pw.BorderSide(color: _line, width: 0.5),
      bottom: pw.BorderSide(color: _line, width: 0.5),
    ),
    children: [
      pw.TableRow(
        repeat: true,
        decoration: const pw.BoxDecoration(color: _graphite),
        children: [
          cell('#', style: headerStyle),
          cell('STEP', style: headerStyle),
          cell('TARGET', style: headerStyle),
          cell('STATUS', style: headerStyle),
        ],
      ),
      for (final (i, row) in report.rows.indexed)
        pw.TableRow(
          verticalAlignment: pw.TableCellVerticalAlignment.middle,
          decoration: pw.BoxDecoration(
            color: !row.ok
                ? _failBg
                : i.isOdd
                ? _paper
                : _card,
          ),
          children: [
            cell(row.number, style: const pw.TextStyle(color: _muted)),
            cell(row.tool, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            cell(_pdfText(row.target)),
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(horizontal: 6),
              child: pw.Align(
                alignment: pw.Alignment.centerLeft,
                child: _statusBadge(row.ok),
              ),
            ),
          ],
        ),
    ],
  );
}

/// PASS/FAIL pill. The large one sits on the Graphite cover: solid Mint or Fail.
pw.Widget _statusBadge(bool ok, {bool large = false}) => pw.Container(
  padding: pw.EdgeInsets.symmetric(
    horizontal: large ? 12 : 5,
    vertical: large ? 5 : 2,
  ),
  decoration: pw.BoxDecoration(
    color: large ? (ok ? _mint : _fail) : (ok ? _passBg : _failBg),
    borderRadius: const pw.BorderRadius.all(pw.Radius.circular(10)),
  ),
  child: pw.Text(
    large ? (ok ? 'PASSED' : 'FAILED') : (ok ? 'PASS' : 'FAIL'),
    style: pw.TextStyle(
      fontSize: large ? 10 : 7,
      fontWeight: pw.FontWeight.bold,
      color: large ? (ok ? _graphite : _card) : (ok ? _pass : _fail),
    ),
  ),
);

pw.Widget _callout(String text) => pw.Container(
  width: double.infinity,
  margin: const pw.EdgeInsets.only(bottom: 6),
  padding: const pw.EdgeInsets.fromLTRB(10, 6, 10, 6),
  decoration: const pw.BoxDecoration(
    color: _failBg,
    border: pw.Border(left: pw.BorderSide(color: _fail, width: 3)),
  ),
  child: pw.Text(text, style: const pw.TextStyle(fontSize: 9)),
);

pw.Widget _appError(ReportAppError error) => pw.Container(
  width: double.infinity,
  margin: const pw.EdgeInsets.only(bottom: 8),
  padding: const pw.EdgeInsets.all(10),
  decoration: pw.BoxDecoration(
    color: _card,
    border: pw.Border.all(color: _line, width: 0.5),
    borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
  ),
  child: pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Text(
        _pdfText(_appErrorLine(error)),
        style: pw.TextStyle(
          fontSize: 9,
          fontWeight: pw.FontWeight.bold,
          color: _fail,
        ),
      ),
      if (error.stack.isNotEmpty) ...[
        pw.SizedBox(height: 6),
        pw.Container(
          width: double.infinity,
          padding: const pw.EdgeInsets.all(6),
          color: _paper,
          child: pw.Text(
            _pdfText(error.stack.take(15).join('\n')),
            style: pw.TextStyle(
              font: pw.Font.courier(),
              fontSize: 6.5,
              color: _muted,
            ),
          ),
        ),
      ],
    ],
  ),
);

pw.Widget _shotCaption(ReportRow row) => pw.Container(
  padding: const pw.EdgeInsets.fromLTRB(12, 10, 12, 10),
  decoration: pw.BoxDecoration(
    color: row.ok ? _card : _failBg,
    border: pw.Border(
      left: pw.BorderSide(color: row.ok ? _emerald : _fail, width: 3),
    ),
  ),
  child: pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Row(
        children: [
          pw.Text(
            'STEP ${row.number}',
            style: const pw.TextStyle(
              fontSize: 8,
              letterSpacing: 0.8,
              color: _muted,
            ),
          ),
          pw.Spacer(),
          _statusBadge(row.ok),
        ],
      ),
      pw.SizedBox(height: 4),
      pw.Text(
        _pdfText(row.label),
        style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
      ),
      if (!row.ok && row.message != null) ...[
        pw.SizedBox(height: 4),
        pw.Text(
          _pdfText(row.message!),
          style: const pw.TextStyle(fontSize: 9, color: _fail),
        ),
      ],
    ],
  ),
);

pw.Widget _shot(ReportRow row, pw.ImageProvider? image, Object? error) {
  if (image == null) {
    return _callout(
      _pdfText('Screenshot unavailable (${row.screenshot}): $error'),
    );
  }
  return pw.Column(
    children: [
      pw.Center(
        child: pw.Container(
          padding: const pw.EdgeInsets.all(4),
          decoration: pw.BoxDecoration(
            color: _card,
            border: pw.Border.all(color: _line, width: 0.75),
            borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
          ),
          child: pw.Image(image, height: _shotHeight, fit: pw.BoxFit.contain),
        ),
      ),
      pw.SizedBox(height: 6),
      pw.Text(
        _pdfText(_fileName(row.screenshot!)),
        style: const pw.TextStyle(fontSize: 7.5, color: _muted),
      ),
    ],
  );
}

pw.Widget _runningHeader(String title, bool ok) => pw.Container(
  margin: const pw.EdgeInsets.only(bottom: 14),
  padding: const pw.EdgeInsets.only(bottom: 6),
  decoration: const pw.BoxDecoration(
    border: pw.Border(bottom: pw.BorderSide(color: _line, width: 0.5)),
  ),
  child: pw.Row(
    children: [
      pw.Expanded(
        child: pw.Text(
          title,
          style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
        ),
      ),
      _statusBadge(ok),
    ],
  ),
);

pw.Widget _footer(pw.Context context, SessionReport report) => pw.Container(
  margin: const pw.EdgeInsets.only(top: 12),
  padding: const pw.EdgeInsets.only(top: 6),
  decoration: const pw.BoxDecoration(
    border: pw.Border(top: pw.BorderSide(color: _line, width: 0.5)),
  ),
  child: pw.Row(
    children: [
      pw.Text(
        [
          'mit  ·  mcp integration test',
          if (report.startedAt case final start?) _formatDate(start),
        ].join('  |  '),
        style: const pw.TextStyle(fontSize: 7, color: _muted),
      ),
      pw.Spacer(),
      pw.Text(
        'Page ${context.pageNumber} of ${context.pagesCount}',
        style: const pw.TextStyle(fontSize: 7, color: _muted),
      ),
    ],
  ),
);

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

List<(String, String)> _metadata(SessionReport report) => [
  if (report.startedAt case final start?) ('Started', _formatDate(start)),
  if (report.finishedAt case final end?) ('Finished', _formatDate(end)),
  if (report.duration case final duration?)
    ('Duration', _formatDuration(duration)),
  if (report.device case final device?) ('Device', device),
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

String _formatDay(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';
