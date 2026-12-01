@Tags(['e2e'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dart_mcp/client.dart';
import 'package:dart_mcp/stdio.dart';
import 'package:test/test.dart';

/// Drives the example app headless (`flutter test` on flutter-tester) through
/// the real MCP server over stdio, the same way an agent does.
///
/// Needs `flutter` on PATH. Run with `dart test -t e2e`.
void main() {
  late Process process;
  late ServerConnection server;
  late Directory temp;
  final stderrLines = <String>[];

  /// Typed with enterEnv; must never reach the evidence report.
  const secret = 'sup3r-s3cret';

  /// Calls [tool] and returns its decoded JSON result; fails on a tool error.
  Future<Object?> call(
    String tool, [
    Map<String, Object?> args = const {},
  ]) async {
    final result = await server.callTool(
      CallToolRequest(name: tool, arguments: args),
    );
    final text = result.content
        .whereType<TextContent>()
        .map((c) => c.text)
        .join('\n');
    if (result.isError == true) {
      fail('$tool failed: $text\nserver stderr:\n${stderrLines.join('\n')}');
    }
    return jsonDecode(text);
  }

  /// The tool's result without the `appErrors` wrapper.
  Object? resultOf(Object? response) =>
      response is Map && response.containsKey('appErrors')
      ? response['result']
      : response;

  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('mcp_it_e2e_');
    final envFile = File('${temp.path}/test.env');
    await envFile.writeAsString('E2E_SECRET=$secret\n');
    process = await Process.start(
      Platform.resolvedExecutable,
      ['run', 'bin/mcp_integration_test_server.dart'],
      environment: {'MCP_IT_ENV_FILE': envFile.path},
    );
    process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(stderrLines.add);
    final client = MCPClient(Implementation(name: 'e2e', version: '0.0.0'));
    server = client.connectServer(
      stdioChannel(input: process.stdout, output: process.stdin),
    );
    await server.initialize(
      InitializeRequest(
        protocolVersion: ProtocolVersion.latestSupported,
        capabilities: client.capabilities,
        clientInfo: client.implementation,
      ),
    );
    server.notifyInitialized();
  });

  tearDownAll(() async {
    await server.shutdown();
    process.kill();
    await process.exitCode;
    await temp.delete(recursive: true);
  });

  test('a full session on the example app', () async {
    final exampleDir = Directory('../../example').absolute.path;
    final launch =
        await call('app_launch', {
              'projectDir': exampleDir,
              'device': 'flutter-tester',
              'mode': 'test',
              'timeoutSec': 600,
            })
            as Map;
    expect(launch['ready'], isTrue);

    final nodes = (await call('snapshot') as Map)['nodes'] as List;
    expect(
      nodes.map((n) => (n as Map)['key']),
      containsAll(['login', 'errors-demo']),
    );

    final evidenceDir = '${temp.path}/evidence';
    expect(
      await call('recording_start', {'evidenceDir': evidenceDir}),
      allOf(
        containsPair('recording', true),
        containsPair('evidenceDir', evidenceDir),
      ),
    );
    expect(
      await call('enterEnv', {
        'finder': {'key': 'username'},
        'name': 'E2E_SECRET',
      }),
      containsPair('chars', secret.length),
    );
    await call('enterText', {
      'finder': {'key': 'username'},
      'text': 'eduardo',
    });
    await call('tap', {
      'finder': {'key': 'login'},
    });
    expect(
      await call('expect', {
        'finder': {'text': 'Hello, eduardo'},
      }),
      containsPair('ok', true),
    );
    expect(
      await call('expect', {
        'finder': {'text': 'Login'},
      }),
      containsPair('ok', false),
      reason: 'the login screen is gone; this failure is on purpose',
    );

    expect(resultOf(await call('app_restart')), containsPair('kind', 'soft'));
    expect(
      resultOf(
        await call('getText', {
          'finder': {'key': 'username'},
        }),
      ),
      containsPair('texts', contains('')),
      reason: 'the restart clears the field',
    );
    expect(
      await call('test_results'),
      allOf(containsPair('passed', 1), containsPair('failed', 1)),
    );

    expect(
      await call('recording_stop'),
      allOf(
        containsPair('tools', [
          'enterEnv',
          'enterText',
          'tap',
          'expect',
          'expect',
          'app_restart',
        ]),
        containsPair('evidenceDir', evidenceDir),
        containsPair('screenshots', 6),
      ),
      reason: 'queries (snapshot, getText, test_results) are not recorded',
    );
    final shots = [
      for (final entity in Directory(evidenceDir).listSync())
        entity.uri.pathSegments.last,
    ]..sort();
    expect(shots, [
      '001_enterEnv.png',
      '002_enterText.png',
      '003_tap.png',
      '004_expect.png',
      '005_expect.png',
      '006_app_restart.png',
    ], reason: 'one numbered screenshot per step, no gaps');

    await call('tap', {
      'finder': {'key': 'errors-demo'},
    });
    final thrown =
        await call('tap', {
              'finder': {'key': 'throw'},
            })
            as Map;
    expect(
      thrown['appErrors'],
      contains(containsPair('summary', contains('boom from onPressed'))),
      reason: 'an exception in a callback comes back with the command',
    );
    expect(
      (await call('app_errors', {'clear': true}) as Map)['errors'],
      isNotEmpty,
    );

    final stop = await call('app_stop') as Map;
    expect(stop['stopped'], isTrue);
    expect(
      stop['expectations'],
      allOf(containsPair('passed', 1), containsPair('failed', 1)),
    );

    // The evidence folder gets a report per format, after app_stop too.
    final markdown =
        await call('session_report', {'title': 'E2E session'}) as Map;
    expect(
      markdown,
      allOf(
        containsPair('path', '$evidenceDir/report.md'),
        containsPair('steps', 6),
        containsPair('screenshots', 6),
        containsPair('passed', 1),
        containsPair('failed', 1),
      ),
    );
    final md = await File('$evidenceDir/report.md').readAsString();
    expect(
      md,
      allOf([
        startsWith('# E2E session'),
        contains('**❌ FAILED**'),
        contains(
          '| 001 | enterEnv | key: "username", name: "E2E_SECRET" | ✅ |',
        ),
        contains('| 003 | tap | key: "login" | ✅ |'),
        contains('| 005 | expect | text: "Login" | ❌ |'),
        contains('| 006 | app_restart |  | ✅ |'),
        contains('![001](001_enterEnv.png)'),
        contains('![006](006_app_restart.png)'),
        contains('## Failures'),
      ]),
    );
    expect(md, isNot(contains(secret)));

    await call('session_report', {'title': 'E2E session', 'format': 'html'});
    final html = await File('$evidenceDir/report.html').readAsString();
    expect(
      html,
      allOf([
        contains('<img src="001_enterEnv.png"'),
        contains('<img src="006_app_restart.png"'),
        contains('❌ FAILED'),
      ]),
    );
    expect(html, isNot(contains(secret)));

    await call('session_report', {'title': 'E2E session', 'format': 'pdf'});
    final pdf = await File('$evidenceDir/report.pdf').readAsBytes();
    expect(latin1.decode(pdf.take(5).toList()), '%PDF-');
    // Re-encoded into the PDF, so compare pages and images, not byte sizes.
    final pdfText = latin1.decode(pdf);
    expect(
      RegExp(r'/Type\s*/Page(?!s)').allMatches(pdfText).length,
      greaterThanOrEqualTo(1 + shots.length),
      reason: 'the summary plus one page per screenshot',
    );
    expect(
      RegExp(r'/Subtype\s*/Image').allMatches(pdfText).length,
      greaterThanOrEqualTo(shots.length),
      reason: 'screenshots embedded',
    );

    // The recording becomes a plain integration test that passes without MCP.
    final export =
        await call('export_test', {
              'name': 'e2e_recorded_session',
              'imports': ['demo_app.dart'],
              'appMain': 'startDemoApp();',
              'overwrite': true,
            })
            as Map;
    final path = export['path'] as String;
    addTearDown(() => File(path).delete());
    expect(export, containsPair('skippedExpectations', 1));
    expect(await File(path).readAsString(), isNot(contains(secret)));
    final source = await File(path).readAsString();
    expect(
      source,
      allOf(
        contains("find.byKey(const ValueKey<String>('username'))"),
        contains("expect(find.text('Hello, eduardo'), findsWidgets);"),
        contains('// Did not hold while recording'),
      ),
    );

    final replay = await Process.run(
      'flutter',
      [
        'test',
        'integration_test/e2e_recorded_session_test.dart',
        '-d',
        'flutter-tester',
      ],
      workingDirectory: exampleDir,
      runInShell: Platform.isWindows,
    );
    expect(
      replay.exitCode,
      0,
      reason: 'exported test failed:\n${replay.stdout}\n${replay.stderr}',
    );
  });
}
