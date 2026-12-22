# ET-SmartGlass — Software Development Workflow

**Project:** ET-SmartGlass (AASTU — IETP Group 60)  
**Team:** Kalkidan Fekadu Alemu, Samuel Lire Bachoro, Abdurahman Mifta  
**Purpose:** Standard Git, Pull Request, code review, and cross-developer collaboration rules.

---

## 1. Git Branching Strategy

To keep `main` stable and demonstrably runnable at all times, all development follows a feature-branch workflow:

- **`main`:** Protected integration branch. Only reviewed, tested, and working code may be merged into `main`. Direct commits to `main` for feature code are prohibited once Phase 2 begins.
- **Feature / Task Branches:** Created from the latest `main` for every distinct task, fix, or documentation update.

### Branch Naming Convention

Use lowercase, hyphen-separated names with a clear scope prefix:

```text
<type>/<area>-<short-description>
```

| Prefix | Use Case | Examples |
|---|---|---|
| `feat/` | New feature or module implementation | `feat/mobile-describe-ui`, `feat/backend-ask-endpoint`, `feat/ble-sensor-parser` |
| `fix/` | Bug fix or integration defect | `fix/ble-reconnect-timeout`, `fix/backend-image-mime-check` |
| `docs/` | Architecture, API, or hardware spec docs | `docs/api-contracts`, `docs/ble-protocol-spec` |
| `test/` | Standalone test additions or fixtures | `test/backend-ai-mocks`, `test/mobile-accessibility` |
| `chore/` | Project setup, tooling, or refactoring | `chore/flutter-project-init`, `chore/fastapi-lint-config` |

---

## 2. Commit Conventions

Write concise, descriptive commit messages using Conventional Commits format so history remains readable across mobile, backend, and documentation work:

```text
<type>(<scope>): <imperative summary>
```

- **Allowed Types:** `feat`, `fix`, `docs`, `test`, `refactor`, `chore`.
- **Recommended Scopes:** `mobile`, `ui`, `backend`, `ai`, `ble`, `camera`, `voice`, `gps`, `docs`, `repo`.
- **Examples:**
  - `feat(backend): add multipart image validation to describe route`
  - `feat(ui): add TalkBack semantic labels to home navigation`
  - `docs(bluetooth): add placeholder GATT characteristic table`
  - `test(ble): add unit tests for obstacle warning parser`

**Rules:**
- Keep commits focused on a single logical change.
- Never commit `.env` files, API keys, build artifacts, or local database files.

---

## 3. Pull Request (PR) Workflow

1. **Sync Before Branching:** Pull the latest `main` before starting a new branch.
2. **Small, Focused PRs:** Open one PR per deliverable or sub-feature rather than bundling unrelated changes across `mobile/` and `backend/`.
3. **PR Description Checklist:** Every PR should briefly state:
   - What changed and which task/phase it addresses.
   - How it was tested (unit tests, mocks, or hardware/device tests).
   - Any interface changes or new environment variables (`.env.example` updated if needed).
4. **Keep Branches Current:** Rebase onto or merge `main` into your feature branch and resolve conflicts locally before requesting final merge approval.
5. **Merge Strategy:** Prefer **Squash and Merge** (or clean merge commits) once checks pass and approval is granted, then delete the merged feature branch.

---

## 4. Code Review Expectations

- **Minimum Review Requirement:** Every PR requires approval from **at least one other Software Engineering team member** before merging into `main`.
- **Cross-Module Review Priority:**
  - Changes to `backend/app/schemas/` or `docs/api/` should be reviewed by **Kalkidan Fekadu Alemu** (Flutter & API integration) in addition to the author.
  - Changes to mobile hardware/voice/navigation service interfaces should be reviewed by **Kalkidan Fekadu Alemu** (UI, Camera & OCR integration) and, when image/text formats are affected, **Samuel Lire Bachoro**.
  - Changes to shared UI navigation, OCR integration, error handling, or API client logic should be reviewed by **Samuel Lire Bachoro** or **Abdurahman Mifta**.
- **Review Focus Areas:**
  - Correctness and adherence to `docs/SOFTWARE_ARCHITECTURE.md`.
  - Clear error handling and no swallowed exceptions.
  - Accessibility (TalkBack semantics, clear audio states) for mobile UI PRs.
  - Security (no hardcoded secrets, proper input validation) for backend PRs.
  - Adequate unit/widget/API tests for new behavior.
- **Constructive Tone:** Critique code and edge cases—not individuals—and resolve review comments before merging.

---

## 5. Collaboration Rules

1. **Equal Coordination:** Technical decisions are made collaboratively by the three Software Engineering members; no permanent leadership role is assumed unless explicitly agreed by the team.
2. **Contract-First Integration:** Define and commit interface contracts in `docs/api/`, `docs/camera/`, and `docs/bluetooth/` before integrating dependent modules. Use mocks/stubs while upstream dependencies are in progress.
3. **Environment Parity:** Whenever backend dependencies or environment variables change, update `requirements.txt`/`pyproject.toml` and `.env.example` in the same PR.
4. **Hardware Coordination Logging:** Record every confirmed hardware decision (ESP32-CAM endpoints, BLE UUIDs, payload encoding) in `docs/camera/` or `docs/bluetooth/` immediately after Electrical/Electromechanical syncs—never rely on verbal-only agreements.
5. **Protected Safety Boundary:** Reject any PR that introduces firmware logic into the SE codebase or shifts safety-critical local obstacle detection from the microcontroller to the mobile app.

---

## 6. Task Ownership Practices

- **Single Primary Owner:** Every feature area has one Primary Owner (see `docs/TASK_CLASSIFICATION.md`) accountable for driving it to Definition of Done.
- **Shared Support Without Overlap:** Supporting members assist through interface reviews, mocks, and integration testing rather than duplicating or overwriting the Primary Owner's active module work.
- **Hand-Off Clarity:** When blocked on an external dependency (e.g., hardware team specs), the Primary Owner creates a documented mock interface so downstream work can continue cleanly.
- **Explicit Reassignment:** If workload shifts during testing or hardware integration, any transfer of primary ownership must be discussed by all three members and reflected in `docs/TASK_CLASSIFICATION.md`.

---

## 7. Continuous Integration (CI)

All pull requests and pushes to `main` run the `.github/workflows/ci.yml` workflow (`CI`), which gates merge readiness through four jobs:

- **`detect-changes`:** Classifies changed paths conservatively (`mobile/**` runs `mobile`; `backend/**` runs `backend`; shared interface contracts in `docs/api/`, `docs/bluetooth/`, `docs/camera/`, CI workflow/helper files, and any unclassified root files trigger **both**; documentation-only updates in `README.md`, `docs/DEVELOPMENT_WORKFLOW.md`, `docs/SOFTWARE_ARCHITECTURE.md`, `docs/TASK_CLASSIFICATION.md`, `docs/architecture/`, and `docs/integration/` skip both with `reason=docs-only`). Any missing or ambiguous Git diff history fails safe to running both suites.
- **`mobile` (Flutter `3.50.3`):** Runs dependency resolution (`dart pub get --enforce-lockfile`), formatting (`dart format --output=none --set-exit-if-changed .`), static analysis (`flutter analyze --no-pub --fatal-infos --fatal-warnings`), and unit/widget tests (`flutter test --no-pub --machine` verified for non-empty passing results and zero skipped tests).
- **`backend` (Python `3.14` on Linux):** Installs `backend/requirements.txt` and runs `python -m pytest -q`.
- **`CI` (`ci-result`):** Always runs last to enforce that every required suite succeeded (never silently passing a failed or unexpectedly skipped job) and publishes a run summary.

### Running CI Checks Locally

Run the matching local commands before opening or updating a PR:

```sh
# Mobile checks
cd mobile
dart pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed .
flutter analyze --no-pub --fatal-infos --fatal-warnings
flutter test --no-pub
```

```sh
# Backend checks (Linux / Ubuntu environment; backend/requirements.txt pins uvloop)
cd backend
python -m pip install -r requirements.txt
python -m pytest -q
```

### Quick Failure Triage

- **Formatting failure:** Run `dart format lib test` inside `mobile/` and commit the formatted output.
- **Analyzer failure:** Resolve all warnings/infos surfaced by `flutter analyze --no-pub --fatal-infos --fatal-warnings` cleanly in code rather than suppressing lints globally.
- **Test or skip failure:** Run `flutter test --no-pub --reporter expanded` (or `python -m pytest -v`) to isolate the failing or skipped test case and inspect assertion mismatches before re-pushing.
