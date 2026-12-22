import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

import {
  classifyPaths,
  detectChangesFromEnv,
  parseGitNameStatusZ,
} from './detect-changes.mjs';
import { verifyFlutterMachineReport } from './check-flutter-test-machine.mjs';

test('parseGitNameStatusZ parses modified, deleted, spaces, and rename old+new paths', () => {
  const sample = [
    'M', 'mobile/lib/main.dart',
    'D', 'backend/app/legacy file.py',
    'R100', 'docs/DEVELOPMENT_WORKFLOW.md', 'mobile/README.md',
    'C090', 'backend/requirements.txt', 'docs/architecture/copy.md',
    '',
  ].join('\0');

  const parsed = parseGitNameStatusZ(sample);
  assert.deepEqual(parsed, [
    'mobile/lib/main.dart',
    'backend/app/legacy file.py',
    'docs/DEVELOPMENT_WORKFLOW.md',
    'mobile/README.md',
    'backend/requirements.txt',
    'docs/architecture/copy.md',
  ]);
});

test('classifyPaths handles mobile-only, backend-only, mixed, renames, contracts, CI, and docs-only', () => {
  assert.deepEqual(classifyPaths(['mobile/lib/main.dart']), {
    runMobile: true,
    runBackend: false,
    reason: 'mobile-changes',
    changedCount: 1,
  });

  assert.deepEqual(classifyPaths(['backend/app/main.py']), {
    runMobile: false,
    runBackend: true,
    reason: 'backend-changes',
    changedCount: 1,
  });

  assert.deepEqual(classifyPaths(['mobile/pubspec.yaml', 'backend/tests/test_health.py']), {
    runMobile: true,
    runBackend: true,
    reason: 'mobile-and-backend-changes',
    changedCount: 2,
  });

  // Cross-directory rename docs -> mobile triggers mobile
  const renameToMobile = parseGitNameStatusZ(
    ['R100', 'docs/DEVELOPMENT_WORKFLOW.md', 'mobile/docs/file with spaces.md', ''].join('\0'),
  );
  assert.deepEqual(classifyPaths(renameToMobile), {
    runMobile: true,
    runBackend: false,
    reason: 'mobile-changes',
    changedCount: 2,
  });

  // Cross-directory rename backend -> docs still runs backend because backend path changed
  const renameFromBackend = parseGitNameStatusZ(
    ['R100', 'backend/old_script.py', 'docs/architecture/notes.md', ''].join('\0'),
  );
  assert.deepEqual(classifyPaths(renameFromBackend), {
    runMobile: false,
    runBackend: true,
    reason: 'backend-changes',
    changedCount: 2,
  });

  // Workflow edit triggers both
  assert.deepEqual(classifyPaths(['.github/workflows/ci.yml']), {
    runMobile: true,
    runBackend: true,
    reason: 'shared-or-ci-changes',
    changedCount: 1,
  });

  // Contract change triggers both
  assert.deepEqual(classifyPaths(['docs/api/API_CONTRACT.md']), {
    runMobile: true,
    runBackend: true,
    reason: 'shared-or-ci-changes',
    changedCount: 1,
  });

  // Unknown root file fails safe to both
  assert.deepEqual(classifyPaths(['some-new-root-config.toml']), {
    runMobile: true,
    runBackend: true,
    reason: 'shared-or-ci-changes',
    changedCount: 1,
  });

  // Deleted file with spaces inside mobile triggers mobile
  const deletedMobile = parseGitNameStatusZ(
    ['D', 'mobile/test/old widget test.dart', ''].join('\0'),
  );
  assert.deepEqual(classifyPaths(deletedMobile), {
    runMobile: true,
    runBackend: false,
    reason: 'mobile-changes',
    changedCount: 1,
  });

  // Strictly non-contract docs skip both cleanly
  assert.deepEqual(
    classifyPaths([
      'README.md',
      'docs/DEVELOPMENT_WORKFLOW.md',
      'docs/SOFTWARE_ARCHITECTURE.md',
      'docs/TASK_CLASSIFICATION.md',
      'docs/architecture/overview.md',
      'docs/integration/notes.md',
    ]),
    {
      runMobile: false,
      runBackend: false,
      reason: 'docs-only',
      changedCount: 6,
    },
  );
});

test('detectChangesFromEnv resolves PR merge-base, handles push, and fails safe on ambiguity/errors', () => {
  const calls = [];
  const fakeGit = (args) => {
    calls.push(args);
    if (args[0] === 'rev-parse') return 'abc\n';
    if (args[0] === 'merge-base') return 'merge123\n';
    if (args[0] === 'diff') return ['M', 'mobile/README.md', ''].join('\0');
    throw new Error(`Unexpected git args: ${args.join(' ')}`);
  };

  const prRes = detectChangesFromEnv(
    {
      GITHUB_EVENT_NAME: 'pull_request',
      PR_BASE_SHA: 'base111',
      PR_HEAD_SHA: 'head222',
    },
    fakeGit,
  );
  assert.equal(prRes.runMobile, true);
  assert.equal(prRes.runBackend, false);
  assert.ok(calls.some((c) => c[0] === 'merge-base' && c[1] === 'base111' && c[2] === 'head222'));
  assert.ok(calls.some((c) => c[0] === 'diff' && c.includes('merge123..head222')));

  // Push event diffs BEFORE..AFTER cleanly
  const pushCalls = [];
  const pushRes = detectChangesFromEnv(
    {
      GITHUB_EVENT_NAME: 'push',
      PUSH_BEFORE_SHA: 'before111',
      PUSH_AFTER_SHA: 'after222',
    },
    (args) => {
      pushCalls.push(args);
      if (args[0] === 'rev-parse') return 'ok\n';
      if (args[0] === 'diff') return ['M', 'backend/app/café.py', ''].join('\0');
      throw new Error(`Unexpected git args: ${args.join(' ')}`);
    },
  );
  assert.equal(pushRes.runMobile, false);
  assert.equal(pushRes.runBackend, true);
  assert.equal(pushRes.reason, 'backend-changes');
  assert.ok(pushCalls.some((c) => c[0] === 'diff' && c.includes('before111..after222')));

  // Zero/null push SHA fails safe to both
  const zeroPush = detectChangesFromEnv({
    GITHUB_EVENT_NAME: 'push',
    PUSH_BEFORE_SHA: '0000000000000000000000000000000000000000',
    PUSH_AFTER_SHA: 'head222',
  });
  assert.equal(zeroPush.runMobile, true);
  assert.equal(zeroPush.runBackend, true);
  assert.match(zeroPush.reason, /fallback/);

  // Missing history / git failure fails safe to both
  const gitFailure = detectChangesFromEnv(
    {
      GITHUB_EVENT_NAME: 'push',
      PUSH_BEFORE_SHA: 'aaa',
      PUSH_AFTER_SHA: 'bbb',
    },
    () => {
      throw new Error('fatal: bad object');
    },
  );
  assert.equal(gitFailure.runMobile, true);
  assert.equal(gitFailure.runBackend, true);
  assert.match(gitFailure.reason, /fallback/);

  // Empty diff fails safe to both
  const emptyDiff = detectChangesFromEnv(
    {
      GITHUB_EVENT_NAME: 'push',
      PUSH_BEFORE_SHA: 'aaa',
      PUSH_AFTER_SHA: 'bbb',
    },
    (args) => (args[0] === 'diff' ? '' : 'ok\n'),
  );
  assert.equal(emptyDiff.runMobile, true);
  assert.equal(emptyDiff.runBackend, true);
  assert.equal(emptyDiff.reason, 'fallback: empty diff');
});

test('verifyFlutterMachineReport handles pass, fail, empty suite, skipped tests, and missing done event', () => {
  const passingNdjson = [
    JSON.stringify({ type: 'testStart', test: { id: 1, name: 'loading test/a.dart' } }),
    JSON.stringify({ type: 'testDone', testID: 1, result: 'success', skipped: false, hidden: true }),
    JSON.stringify({ type: 'testStart', test: { id: 2, name: 'renders home screen' } }),
    JSON.stringify({ type: 'testDone', testID: 2, result: 'success', skipped: false, hidden: false }),
    JSON.stringify({ type: 'done', success: true }),
  ].join('\n');

  const passRes = verifyFlutterMachineReport(`\uFEFF${passingNdjson}`, 0);
  assert.equal(passRes.ok, true);
  assert.equal(passRes.passed, 1);
  assert.equal(passRes.failed, 0);
  assert.equal(passRes.skipped, 0);

  const failingNdjson = [
    JSON.stringify({ type: 'testStart', test: { id: 5, name: 'obstacle alert threshold test' } }),
    JSON.stringify({
      type: 'error',
      testID: 5,
      error: 'Expected: danger\nActual: caution',
      stackTrace: 'test/obstacle_test.dart:42',
    }),
    JSON.stringify({ type: 'testDone', testID: 5, result: 'failure', skipped: false, hidden: false }),
    JSON.stringify({ type: 'done', success: false }),
  ].join('\n');

  const failRes = verifyFlutterMachineReport(failingNdjson, 1);
  assert.equal(failRes.ok, false);
  assert.equal(failRes.failed, 1);
  assert.equal(failRes.failures[0].name, 'obstacle alert threshold test');
  assert.match(failRes.failures[0].errors[0].error, /Expected: danger/);

  const emptySuiteNdjson = [
    JSON.stringify({ type: 'testStart', test: { id: 1, name: 'loading test/a.dart' } }),
    JSON.stringify({ type: 'testDone', testID: 1, result: 'success', skipped: false, hidden: true }),
    JSON.stringify({ type: 'done', success: true }),
  ].join('\n');
  const emptyRes = verifyFlutterMachineReport(emptySuiteNdjson, 0);
  assert.equal(emptyRes.ok, false);
  assert.match(emptyRes.message, /empty suite/);

  const skippedNdjson = [
    JSON.stringify({ type: 'testStart', test: { id: 2, name: 'good test' } }),
    JSON.stringify({ type: 'testDone', testID: 2, result: 'success', skipped: false, hidden: false }),
    JSON.stringify({ type: 'testStart', test: { id: 3, name: 'skipped test' } }),
    JSON.stringify({ type: 'testDone', testID: 3, result: 'success', skipped: true, hidden: false }),
    JSON.stringify({ type: 'done', success: true }),
  ].join('\n');
  const skippedRes = verifyFlutterMachineReport(skippedNdjson, 0);
  assert.equal(skippedRes.ok, false);
  assert.equal(skippedRes.skipped, 1);
  assert.match(skippedRes.message, /skipped/);

  const missingDoneNdjson = [
    JSON.stringify({ type: 'testStart', test: { id: 2, name: 'good test' } }),
    JSON.stringify({ type: 'testDone', testID: 2, result: 'success', skipped: false, hidden: false }),
  ].join('\n');
  const missingDoneRes = verifyFlutterMachineReport(missingDoneNdjson, 0);
  assert.equal(missingDoneRes.ok, false);
  assert.match(missingDoneRes.message, /missing final "done"/);

  // CLI smoke check with failing test report prints failing test name & error and exits 1
  const tmpFile = path.join(os.tmpdir(), `flutter-report-${Date.now()}.json`);
  fs.writeFileSync(tmpFile, failingNdjson, 'utf8');
  const checkerScriptPath = fileURLToPath(
    new URL('./check-flutter-test-machine.mjs', import.meta.url),
  );
  try {
    let cliFailed = false;
    try {
      execFileSync(
        process.execPath,
        [checkerScriptPath, tmpFile, '1'],
        { encoding: 'utf8', stdio: 'pipe' },
      );
    } catch (err) {
      cliFailed = true;
      assert.equal(err.status, 1);
      assert.match(err.stderr, /FAIL: obstacle alert threshold test/);
      assert.match(err.stderr, /Expected: danger/);
    }
    assert.equal(cliFailed, true);
  } finally {
    fs.rmSync(tmpFile, { force: true });
  }
});
