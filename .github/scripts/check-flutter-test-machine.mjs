import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

/**
 * Verifies raw `flutter test --no-pub --machine` NDJSON output together with the
 * process exit code. Enforces non-empty passing suite with zero skipped tests.
 */
export function verifyFlutterMachineReport(reportText, testExitCode = 0) {
  const exitCodeNum = Number(testExitCode);
  const testNames = new Map();
  const errorsByTestId = new Map();
  const failures = [];
  const otherLogs = [];

  let passed = 0;
  let failed = 0;
  let skipped = 0;
  let sawDone = false;
  let doneSuccess = false;

  const lines = typeof reportText === 'string' ? reportText.split(/\r?\n/) : [];
  for (const rawLine of lines) {
    const line = rawLine.replace(/^\uFEFF/, '').trim();
    if (!line) continue;
    if (line.startsWith('[{"event":"test.startedProcess"')) continue;

    if (!line.startsWith('{')) {
      otherLogs.push(line);
      continue;
    }

    let event;
    try {
      event = JSON.parse(line);
    } catch (error) {
      return {
        ok: false,
        passed,
        failed,
        skipped,
        sawDone,
        doneSuccess,
        failures,
        otherLogs,
        message: `Malformed JSON event in flutter test output: ${error instanceof Error ? error.message : String(error)}`,
      };
    }

    if (event.type === 'testStart' && event.test && event.test.id !== undefined) {
      testNames.set(event.test.id, event.test.name || `test #${event.test.id}`);
      continue;
    }

    if (event.type === 'error' && event.testID !== undefined) {
      const list = errorsByTestId.get(event.testID) ?? [];
      list.push({
        error: event.error || 'Unknown test error',
        stackTrace: event.stackTrace || '',
      });
      errorsByTestId.set(event.testID, list);
      continue;
    }

    if (event.type === 'testDone') {
      if (event.skipped) {
        skipped++;
      } else if (event.result !== 'success') {
        failed++;
        failures.push({
          testID: event.testID,
          name: testNames.get(event.testID) || `test #${event.testID}`,
          errors: errorsByTestId.get(event.testID) ?? [],
        });
      } else if (!event.hidden) {
        passed++;
      }
      continue;
    }

    if (event.type === 'done') {
      sawDone = true;
      doneSuccess = event.success === true;
    }
  }

  const reasons = [];
  if (!Number.isInteger(exitCodeNum) || exitCodeNum !== 0) {
    reasons.push(`flutter test exited with code ${testExitCode}`);
  }
  if (!sawDone) {
    reasons.push('missing final "done" event in machine output');
  } else if (!doneSuccess) {
    reasons.push('final "done" event reported success=false');
  }
  if (failed > 0) {
    reasons.push(`${failed} test(s) failed`);
  }
  if (skipped > 0) {
    reasons.push(`${skipped} skipped test(s) are disallowed`);
  }
  if (passed === 0) {
    reasons.push('no non-hidden tests passed (empty suite)');
  }

  const ok = reasons.length === 0;
  const summary = `Flutter tests: passed=${passed}, failed=${failed}, skipped=${skipped}`;
  return {
    ok,
    passed,
    failed,
    skipped,
    sawDone,
    doneSuccess,
    failures,
    otherLogs,
    message: ok ? summary : `${summary} — ${reasons.join('; ')}`,
  };
}

function main(argv = process.argv.slice(2)) {
  if (argv.length < 1 || argv.length > 2) {
    console.error('Usage: node check-flutter-test-machine.mjs <report-file> [exit-code]');
    process.exit(2);
  }

  const [reportFile, exitArg = '0'] = argv;
  let reportText;
  try {
    reportText = fs.readFileSync(reportFile, 'utf8');
  } catch (error) {
    console.error(
      `Failed to read test report "${reportFile}": ${error instanceof Error ? error.message : String(error)}`,
    );
    process.exit(1);
  }

  const result = verifyFlutterMachineReport(reportText, Number(exitArg));
  if (result.ok) {
    console.log(result.message);
    process.exit(0);
  }

  console.error(result.message);
  for (const failure of result.failures) {
    console.error(`\nFAIL: ${failure.name}`);
    for (const err of failure.errors) {
      console.error(`  Error: ${err.error}`);
      if (err.stackTrace) {
        console.error(`  Stack:\n${err.stackTrace}`);
      }
    }
  }
  if (result.failures.length === 0 && result.otherLogs.length > 0) {
    console.error('\nNon-JSON runner output:');
    for (const line of result.otherLogs.slice(-30)) {
      console.error(`  ${line}`);
    }
  }
  process.exit(1);
}

const isMainModule =
  Boolean(process.argv[1]) &&
  import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href;

if (isMainModule) {
  main();
}
