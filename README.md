# dv-swarm-kit

The shared Claude Code **agent swarm + run environment** for Mark Thomas's RTL/DV repositories. One copy of the
agents, skills, permissions, swarm launcher, batch entrypoint, results publisher, devcontainer, Railway config and
swarm workflow — vendored into each DV repo by `sync.sh`, configured per repo by a single profile, `.claude/swarm.env`.

Canonical origin: the swarm built in `markrthomas/eth-dj-to-pcie-pipe-bridge` (Oct 2026), made repo-agnostic.

## Layout
| path | what |
|---|---|
| `kit/` | files copied verbatim into every DV repo (kit-owned: change them here, never in a repo) |
| `templates/swarm.env.example` | the per-repo profile; `sync.sh` creates it once, the repo owns it after that |
| `templates/CLAUDE-swarm.md` | the block `sync.sh` keeps current inside each repo's `CLAUDE.md` |
| `templates/signoff/` | canonical tapeout sign-off flow (T1 synth / CDC / SDC / STA / SIGNOFF); adopt-once reference, not auto-vendored — see its README |
| `.github/workflows/swarm-run.yml` | reusable workflow every repo's `swarm.yml` calls (`@v0`) |
| `sync.sh` | install / update / `--check` drift in a repo checkout |
| `docs/` | tokens + secrets setup, Dockerfile contract |

## What a repo gets
- **Swarm A** (verification): `swarm-manager` → one `dv-env-tester` per `DV_ENVS` entry, `infra-agent`, `dv-runner`.
- **Swarm B** (random regression): `rr-manager` → `rr-runner`, `rr-triage`, `rr-debugger` (opus), `rr-test-author`.
  Repos without a random regression start at `RR_STATUS=bootstrap`; Swarm B builds the flow first (`rr-bootstrap` skill).
- Skills: `board-report`, `mutation-check`, `rr-bootstrap`. Status board: `tools/swarm/board.py` (`make board`).
- **DV metrics + dashboard** (`kit/metrics/`, v2 since v0.5.0): `make metrics` / `dashboard` / `rr-metrics` /
  `railway-import` (`metrics/metrics.mk`). One collector + one dashboard for every repo across four domains
  (verification, design / RTL incl. yosys generic synthesis + verilator lint, CI / compute via rusage, AI / swarm
  usage), advisory regression flags, idempotent runs; each repo says what it measures in its own
  `metrics/metrics.json` (+ optional `coefficients.json`, `collect_local.py`). `METRICS_IMPL=repo` keeps a repo's
  own collector (none today; axi-on-ucie-to-mem and ucie2-pipe7-bridge moved onto the kit in v0.6.0).
- **Railway import** (`.github/workflows/metrics-import.yml`, v0.7.3): daily (and on dispatch), with `METRICS=yes`
  and a `metrics-data` branch, runs `make railway-import` and puts any new Railway runs on `swarm/metrics-import`
  with a PR to merge; later imports stack on that branch while the PR is open; with no open PR the branch is rebuilt from the default branch and replaced (v0.8.1), so a leftover branch from a closed PR never blocks it.  Never pushes to the default
  branch.  The PR step needs the repo setting *Allow GitHub Actions to create and approve pull requests*.
  See [`kit/metrics/README.md`](kit/metrics/README.md).
- **Swarm run reporting and limits** (`docker/swarm.sh`, v0.9.0):
  - **Report for every run.** On every exit (clean, failed, timed out or crashed), `swarm.sh` sends a `swarm-report` `repository_dispatch`. `.github/workflows/swarm-report.yml` comments it on the repo's **"Swarm run reports"** issue as the Actions bot, @-mentioning the owner, so you get a GitHub notification. A PR opened with your own token, or a clean run that pushes nothing, would otherwise notify nobody. The comment carries the result, time, cost, the run's PRs and the manager's report. Needs a `GITHUB_TOKEN` with Contents write and Issues enabled; `SWARM_NOTIFY=0` turns it off.
  - **Time limit.** `SWARM_TIMEOUT` (default `4h`, `0` = none) stops a stuck session (exit 124); the report still goes out.
  - **Live progress.** The CLI runs with `--output-format stream-json`; `docker/swarm_progress.py` prints one line per tool call and sub-agent dispatch, and keeps the raw stream in `docker/last-run-stream.jsonl`. `last-run-metrics.json` is unchanged.
  - **Cluster priority.** `rr-manager` debugs suspected DUT bugs first, then the clusters hit by the most seeds. Leftover clusters are listed with their repro command.
  - **DUT-fix proposals.** `rr-debugger` puts an RTL fix on `swarm/<date>-dutfix-<cluster>`, which is never merged into the run's branch; `swarm.sh` opens it as its own draft PR ("DUT fix proposal").
  - **Allow list.** `python3 test/*` and `python3 tests/*` are allowed (repos keep `rr.py` under `test/random`).
  - **v0.9.5 fixes** from the 2026-12-31 nightly runs:
    - The unmerged-worker-branch check now compares against the run branch even in the swarm's shallow single-branch clone. Before, every worker branch looked unmerged (axi: a draft PR identical to the run PR).
    - `cloud-toolchain.sh` sizes the Verilator build by memory, about 1.5 GB per job (`VL_BUILD_JOBS` overrides), not by core count. 48 cores reported on Railway gave an out-of-memory failure.
    - Worker briefs now try `make rr-build` before reaching for that script (tilelink ran it in an image that already had its toolchain).
  - **Failed runs show why** (v0.9.4). `swarm.sh` keeps the session's stderr and progress lines (`docker/last-run-{stderr,progress}.log`). When the Claude session exits non-zero, the report on the issue adds the last result/error event, the last 20 progress lines and the last 30 stderr lines, so the cause doesn't depend on a Railway log that may be gone. axi's 2026-12-30 run had exited 1 with no manager report and no logs left. `sync.sh` git-ignores the run files.
  - **Swarm B runs are recorded in the metrics** (v0.9.3). With `METRICS=yes`, `swarm.sh` runs `metrics/collect.py --no-synth` after the session (so the AI rows include this run's tokens and cost), adds the session's newest random-regression run (`make rr-metrics`), renders the dashboard, and publishes to `metrics-data` on Railway (or with `PUBLISH_METRICS=1`). Nothing is re-run for a number. The rr task no longer asks the manager to run `make metrics`, which it had skipped. `SWARM_METRICS=0` turns it off; Swarm A still runs `make metrics` as part of its task. The collector also records `formal/jobs_pass` as NOT_RUN, not a measured 0, when no formal job ran.
  - **No stranded worker branches** (v0.9.2). A `swarm/*` branch pushed during the run with work the run branch lacks (outside the status board) gets its own draft PR, "unmerged worker branch". ucie2's 2026-12-29 bootstrap was left on its worker branch while the manager reported it merged.
  - **Preflight failures report too** (v0.9.2). The exit trap is set before the `claude` and credential checks, and `fail()` puts the reason in the report. A misconfigured swarm (no `WITH_CLAUDE` image, no token) says why on the repo's issue instead of stopping silently.
  - **Quiet clean runs** (v0.9.1). No PR when a run only touched status-board files (`$RR_DIR/board/`); the run report still goes out. Run branches carry the time (`swarm/<date>-<HHMM>-<kind>`), so runs on one day never share a branch.
- **Build parallelism** (`tools/build_jobs.sh`, v0.8.0): prints `min(CPU quota | nproc, memory / 3 GB)` (>= 1). In a
  container `nproc` shows the host's cores; a verilated-UVM g++ peaks at ~2.5 GB, so `-j $(nproc)` on a many-core,
  small-RAM box OOM-kills the build. `docker/entrypoint.sh` exports `JOBS` from it; DV Makefiles default with
  `JOBS ?= $(shell <top>/tools/build_jobs.sh 2>/dev/null || nproc)`. `BUILD_JOB_MB` changes the per-job budget;
  `tools/test_build_jobs.sh` is its table test.
- Make targets (`swarm.mk`): `swarm`, `swarm-rr`, `swarm-dry`, `batch`, `board`, `heavy T=..`, `swarm-profile`, `swarm-kit-check`, `help-kit`.
- `make help` (and `make` with no arguments where `help` is the default goal): the repo's own lines, then `help-kit` prints the kit's targets and, when metrics are on, the metrics targets, filled in from `.claude/swarm.env`. `sync.sh` wires the call into the repo's `help:` recipe (`tools/wire_help.py`), replacing the hand-copied kit lines of kit < v0.7.0, so the kit's help never goes stale in a repo.
- Run targets: GitHub Actions (`swarm.yml` → `swarm-run.yml`), Codespaces (`.devcontainer/`), Railway (`railway.toml` until 2027-01-01; then Infrastructure as Code: ONE `.railway/railway.ts` at this kit's root for the whole `GitHub-Container-Runs` project, never per repo, see [docs/railway-iac.md](docs/railway-iac.md)).

## Using it
```bash
git clone https://github.com/markrthomas/dv-swarm-kit
./dv-swarm-kit/sync.sh ../my-ip-repo          # install / update
./dv-swarm-kit/sync.sh --check ../my-ip-repo  # drift report only
```
Then in the repo: fill in `.claude/swarm.env`, make the Dockerfile meet `docs/dockerfile.md`, `make swarm-kit-check`,
`make swarm-dry`, commit on a `swarm/` branch, open a PR.

Changing the kit:
1. Edit `kit/` and bump the root `VERSION` file (`X.Y.Z`) in the same PR.
2. Merge. The `release-tag` workflow creates the `vX.Y.Z` tag on the merge commit. It never moves an existing tag; a merge that leaves `VERSION` alone makes no tag.
3. Move `v0` by hand (admin, since `protect-release-tags` blocks updates): `git fetch --tags && git tag -f v0 vX.Y.Z^{commit} && git push -f origin v0`. Repos call `swarm-run.yml@v0`.
4. `sync.sh` each repo (it stamps `git describe`, so pull the new tag first) and open the sync PRs.

`v0` = still settling; `v1` once the rollout is proven.

Credentials: see [`docs/tokens.md`](docs/tokens.md). Nothing secret is ever stored in this repo or in a DV repo.
