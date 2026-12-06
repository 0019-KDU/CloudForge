# Workflows

An index for maintainers. The design and the reasons behind it are in
[docs/ci-cd/CI-ARCHITECTURE.md](../../docs/ci-cd/CI-ARCHITECTURE.md) and
[docs/ci-cd/CD-ARCHITECTURE.md](../../docs/ci-cd/CD-ARCHITECTURE.md).

| Workflow | Runs on | What it does | Blocks merges? |
|---|---|---|---|
| [`ci.yml`](ci.yml) | PR to `main`, push to `main`, manual | Entry point: change detection, calls the `_*.yml` checks below, the `ci-required` gate; on `main` also `deploy-staging` | **Yes** (`ci-required`) |
| [`_backend.yml`](_backend.yml) | Called by `ci.yml` | `./mvnw verify`: unit + integration tests, jar | through `ci-required` |
| [`_frontend.yml`](_frontend.yml) | Called by `ci.yml` | Typecheck, lint, tests, production build | through `ci-required` |
| [`_images.yml`](_images.yml) | Called by `ci.yml` | Docker build, SBOM, Trivy image scan, smoke test, per component | through `ci-required` |
| [`_security.yml`](_security.yml) | Called by `ci.yml` | Gitleaks, Dependency review, Trivy repo scan | through `ci-required` |
| [`_workflow-lint.yml`](_workflow-lint.yml) | Called by `ci.yml` | actionlint, shellcheck, zizmor | through `ci-required` |
| [`codeql.yml`](codeql.yml) | PR, push to `main`, weekly, manual | CodeQL SAST for Java and TypeScript | **Yes**, through the ruleset (new high/critical alerts) |
| [`deploy.yml`](deploy.yml) | Called by `ci.yml` (staging); manual (production, rollback) | Push tested images to ECR, sign and verify build provenance, roll out to ECS | No (after merge) |
| [`security-scheduled.yml`](security-scheduled.yml) | Weekly, manual | Full-history Gitleaks, all-severity Trivy to Code scanning, online zizmor audits | No (alerts) |
| [`scorecard.yml`](scorecard.yml) | Weekly, branch protection change, manual | OpenSSF Scorecard to Code scanning and scorecard.dev | No (advisory) |

Files starting with `_` have **only** a `workflow_call` trigger: they run when `ci.yml` calls them, never on
their own. That keeps one required check (`ci-required`) for everything.

## Reusable workflow: `_images.yml`

| Input | Type | Required | Description |
|---|---|---|---|
| `components` | string (JSON list) | yes | Components to build, e.g. `["backend","frontend"]` (from the `changes` job) |

The other `_*.yml` workflows take no inputs.

## Reusable workflow: `deploy.yml`

Called with `uses: ./.github/workflows/deploy.yml` (from `ci.yml`) or started from **Actions → Deploy → Run workflow**.

| Input | Type | Required | Default | Description |
|---|---|---|---|---|
| `environment` | string (`staging` / `production`) | yes | | GitHub environment and ECS cluster `cloudforge-<environment>` |
| `image_tag` | string | yes | | Full 40-character commit SHA; its images must be in ECR unless `push_images` is set |
| `push_images` | boolean | no (`workflow_call` only) | `false` | Push this run's tested image artifacts to ECR and sign their provenance first |

The caller must grant `contents: read`, `id-token: write` and `attestations: write`.

## Composite actions (`.github/actions/`)

| Action | Used by | What it does | Outputs |
|---|---|---|---|
| [`setup-backend`](../actions/setup-backend/action.yml) | `_backend.yml`, `_security.yml` (trivy), `security-scheduled.yml` | Temurin JDK 21, Maven's HTTP retry settings (`MAVEN_ARGS`) and **restore** of the Maven cache. Only `_backend.yml` saves the cache | `cache-hit`, `cache-key`, `cache-paths` |

## Scripts (`.github/scripts/`)

Logic longer than a few lines lives here, so it can run locally and is checked by ShellCheck.

| Script | Used by | What it does |
|---|---|---|
| `maven-resolve-with-retry.sh` | `_security.yml`, `security-scheduled.yml` | `./mvnw test-compile` (fills `~/.m2` for the offline Trivy scan) with waits for Maven Central rate limits |
| `smoke-test-backend-image.sh`, `smoke-test-frontend-image.sh` | `_images.yml` | Run the image hardened (read-only, non-root, no capabilities) and check it answers |
| `ecr-push-images.sh` | `deploy.yml` | Load the tested image tars, push them to ECR, record their digests |
| `verify-image-provenance.sh` | `deploy.yml` | `gh attestation verify` both images; refuse images CI did not build |
| `ecs-deploy.sh` | `deploy.yml` | Register task definitions and roll out backend, then frontend |

## Conventions

- **Pin everything.** Actions by full commit SHA with the version in a comment, scanner images by digest.
  Dependabot updates the action pins (workflows and `.github/actions/*`); scanner digests are updated by hand,
  in every file that uses them (`grep -rn "_IMAGE:" .github/workflows`; CI-ARCHITECTURE.md section 6).
- **Local references** (`uses: ./…`) carry `# zizmor: ignore[self-repository]`: actionlint can't parse
  GitHub's newer `$/…` form yet. Switch them all together when it can.
- **No permissions by default.** Each workflow starts with `permissions: {}`; each job asks for what it needs.
- **`persist-credentials: false`** on every checkout.
- **Untrusted values go through `env:`**, never `${{ }}` inside `run:` (script injection).
- **New checks** go into the matching `_*.yml` file (or a new `_*.yml` called from `ci.yml`, with its calling
  job added to `needs:` of `ci-required`). Never give a check its own `on: pull_request`: `ci-required` is the
  only required status check and can't see other workflows.
- **Called workflows declare their own `env` and `permissions`**: nothing is inherited from `ci.yml`, and a
  called job gets at most what its calling job grants.
- **Before pushing a workflow change**, run actionlint, ShellCheck and zizmor (commands in CI-ARCHITECTURE.md section 11).
