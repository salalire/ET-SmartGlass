import fs from 'node:fs';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { pathToFileURL } from 'node:url';

const DOCS_ONLY_EXACT = new Set([
  'README.md',
  'docs/DEVELOPMENT_WORKFLOW.md',
  'docs/SOFTWARE_ARCHITECTURE.md',
  'docs/TASK_CLASSIFICATION.md',
]);

const DOCS_ONLY_PREFIXES = ['docs/architecture/', 'docs/integration/'];

/** Returns true when [sha] is missing or an all-zero Git null SHA. */
export function isMissingOrZeroSha(sha) {
  return typeof sha !== 'string' || sha.trim() === '' || /^0+$/.test(sha.trim());
}

/** Normalizes a repository-relative path to POSIX separators without leading './'. */
export function normalizeRepoPath(filePath) {
  return String(filePath).replace(/\\/g, '/').replace(/^(?:\.\/)+/, '');
}

/** Returns true only for explicitly non-contract project documentation files. */
export function isDocsOnlyPath(repoPath) {
  const normalized = normalizeRepoPath(repoPath);
  if (DOCS_ONLY_EXACT.has(normalized)) return true;
  return DOCS_ONLY_PREFIXES.some((prefix) => normalized.startsWith(prefix));
}

/**
 * Parses `git diff --name-status -z -M` output into a flat list of affected
 * repository paths, including deleted paths and both sides of renames/copies.
 */
export function parseGitNameStatusZ(rawOutput) {
  if (typeof rawOutput !== 'string' || rawOutput.length === 0) return [];
  const tokens = rawOutput.split('\0');
  if (tokens.length > 0 && tokens[tokens.length - 1] === '') {
    tokens.pop();
  }

  const paths = [];
  for (let i = 0; i < tokens.length; ) {
    const status = tokens[i++];
    if (!status) continue;
    const code = status[0];
    if (code === 'R' || code === 'C') {
      const oldPath = tokens[i++];
      const newPath = tokens[i++];
      if (oldPath === undefined || newPath === undefined) {
        throw new Error(`Malformed git diff -z rename/copy entry for status "${status}"`);
      }
      paths.push(oldPath, newPath);
    } else {
      const filePath = tokens[i++];
      if (filePath === undefined) {
        throw new Error(`Malformed git diff -z entry for status "${status}"`);
      }
      paths.push(filePath);
    }
  }
  return paths;
}

/**
 * Conservatively routes changed paths to `mobile` and/or `backend` suites.
 * Any shared contract, CI file, or unclassified path runs both suites.
 */
export function classifyPaths(paths) {
  if (!Array.isArray(paths) || paths.length === 0) {
    return {
      runMobile: true,
      runBackend: true,
      reason: 'fallback: empty diff',
      changedCount: 0,
    };
  }

  let runMobile = false;
  let runBackend = false;
  let sawShared = false;
  let sawDocs = false;

  for (const rawPath of paths) {
    const p = normalizeRepoPath(rawPath);
    if (!p) {
      sawShared = true;
      runMobile = true;
      runBackend = true;
      continue;
    }

    if (p.startsWith('mobile/')) {
      runMobile = true;
    } else if (p.startsWith('backend/')) {
      runBackend = true;
    } else if (isDocsOnlyPath(p)) {
      sawDocs = true;
    } else {
      sawShared = true;
      runMobile = true;
      runBackend = true;
    }
  }

  let reason;
  if (!runMobile && !runBackend && sawDocs) {
    reason = 'docs-only';
  } else if (sawShared) {
    reason = 'shared-or-ci-changes';
  } else if (runMobile && runBackend) {
    reason = 'mobile-and-backend-changes';
  } else if (runMobile) {
    reason = 'mobile-changes';
  } else {
    reason = 'backend-changes';
  }

  return {
    runMobile,
    runBackend,
    reason,
    changedCount: paths.length,
  };
}

function defaultGitRunner(args) {
  return execFileSync('git', args, {
    encoding: 'utf8',
    maxBuffer: 64 * 1024 * 1024,
  });
}

function verifyCommit(gitRunner, sha) {
  gitRunner(['rev-parse', '--verify', '--end-of-options', `${sha}^{commit}`]);
}

/**
 * Resolves the safe diff range and computes routing from GitHub event env vars.
 * Fails safe to running both suites on any missing SHA, git error, or ambiguity.
 */
export function detectChangesFromEnv(env = process.env, gitRunner = defaultGitRunner) {
  const eventName = env.GITHUB_EVENT_NAME ?? '';

  try {
    let diffSpec;

    if (eventName === 'pull_request') {
      const baseSha = (env.PR_BASE_SHA ?? '').trim();
      const headSha = (env.PR_HEAD_SHA ?? '').trim();
      if (isMissingOrZeroSha(baseSha) || isMissingOrZeroSha(headSha)) {
        return {
          runMobile: true,
          runBackend: true,
          reason: 'fallback: missing or zero pull_request SHA',
          changedCount: 0,
        };
      }
      verifyCommit(gitRunner, baseSha);
      verifyCommit(gitRunner, headSha);
      const mergeBase = gitRunner(['merge-base', baseSha, headSha]).trim();
      if (isMissingOrZeroSha(mergeBase)) {
        return {
          runMobile: true,
          runBackend: true,
          reason: 'fallback: unresolved merge-base',
          changedCount: 0,
        };
      }
      diffSpec = `${mergeBase}..${headSha}`;
    } else if (eventName === 'push') {
      const beforeSha = (env.PUSH_BEFORE_SHA ?? '').trim();
      const afterSha = (env.PUSH_AFTER_SHA ?? env.GITHUB_SHA ?? '').trim();
      if (isMissingOrZeroSha(beforeSha) || isMissingOrZeroSha(afterSha)) {
        return {
          runMobile: true,
          runBackend: true,
          reason: 'fallback: missing or zero push SHA',
          changedCount: 0,
        };
      }
      verifyCommit(gitRunner, beforeSha);
      verifyCommit(gitRunner, afterSha);
      diffSpec = `${beforeSha}..${afterSha}`;
    } else {
      return {
        runMobile: true,
        runBackend: true,
        reason: `fallback: event "${eventName || 'unknown'}" requires full run`,
        changedCount: 0,
      };
    }

    const rawDiff = gitRunner(['diff', '--name-status', '-z', '-M', diffSpec]);
    const changedPaths = parseGitNameStatusZ(rawDiff);
    return classifyPaths(changedPaths);
  } catch (error) {
    const message = error instanceof Error ? error.message.split(/\r?\n/)[0] : String(error);
    return {
      runMobile: true,
      runBackend: true,
      reason: `fallback: git error (${message})`,
      changedCount: 0,
    };
  }
}

function writeGithubOutput(outputPath, decision) {
  if (!outputPath) return;
  const safeReason = String(decision.reason).replace(/[\r\n]+/g, ' ').trim();
  const payload =
    `run_mobile=${decision.runMobile}\n` +
    `run_backend=${decision.runBackend}\n` +
    `reason=${safeReason}\n`;
  fs.appendFileSync(outputPath, payload, 'utf8');
}

function main() {
  const decision = detectChangesFromEnv(process.env);
  writeGithubOutput(process.env.GITHUB_OUTPUT, decision);
  console.log(
    `Changed paths parsed: ${decision.changedCount} | run_mobile=${decision.runMobile} | run_backend=${decision.runBackend} | reason=${decision.reason}`,
  );
}

const isMainModule =
  Boolean(process.argv[1]) &&
  import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href;

if (isMainModule) {
  main();
}
