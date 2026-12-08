# Changelog

## 0.3.0

- Add `evidenceDir` and `overwrite` to `recording_start`: every logged step, failed ones included, saves a numbered screenshot (`001_tap.png`) in that folder, and a `screenshot` without `path` is saved there too.
- Add `session_report` to write the evidence report as a PDF, `test_report_<title>_<date>.pdf`, with a summary page and one page per screenshot (embedded). `enterEnv` steps show only the variable name.
- Depend on `pdf`.
- Require `mcp_integration_test_protocol` ^0.3.0.

## 0.2.0

- Add `recording_start`, `recording_stop` and `export_test` to turn recorded sessions into standalone Flutter integration tests. Exported `enterEnv` steps read values through `String.fromEnvironment` instead of embedding secrets.
- Add `app_restart`: use a hot restart for apps launched in run mode, or a soft restart in test mode and for connected apps; preserve expectation counters across restarts.
- Fix launching Flutter on Windows, where the Flutter command is a batch file.
- Require `mcp_integration_test_protocol` ^0.2.0.

## 0.1.0

- Provide a standalone Dart MCP server to launch and control Flutter integration tests.
