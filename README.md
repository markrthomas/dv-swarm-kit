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
- **Build parallelism** (`tools/build_jobs.sh`, v0.8.0): prints `min(CPU quota | nproc, memory / 3 GB)` (>= 1). In a
  container `nproc` shows the host's cores; a verilated-UVM g++ peaks at ~2.5 GB, so `-j $(nproc)` on a many-core,
  small-RAM box OOM-kills the build. `docker/entrypoint.sh` exports `JOBS` from it; DV Makefiles default with
  `JOBS ?= $(shell <top>/tools/build_jobs.sh 2>/dev/null || nproc)`. `BUILD_JOB_MB` changes the per-job budget;
  `tools/test_build_jobs.sh` is its table test.
- Make targets (`swarm.mk`): `swarm`, `swarm-rr`, `swarm-dry`, `batch`, `board`, `heavy T=..`, `swarm-profile`, `swarm-kit-check`, `help-kit`.
- `make help` (and `make` with no arguments where `help` is the default goal): the repo's own lines, then `help-kit` prints the kit's targets and, when metrics are on, the metrics targets, filled in from `.claude/swarm.env`. `sync.sh` wires the call into the repo's `help:` recipe (`tools/wire_help.py`), replacing the hand-copied kit lines of kit < v0.7.0, so the kit's help never goes stale in a repo.
- Run targets: GitHub Actions (`swarm.yml` → `swarm-run.yml`), Codespaces (`.devcontainer/`), Railway (`railway.toml` until 2027-01-01, then `.railway/railway.ts` Infrastructure as Code: [docs/railway-iac.md](docs/railway-iac.md), template `templates/railway.ts`).

## Using it
```bash
git clone https://github.com/markrthomas/dv-swarm-kit
./dv-swarm-kit/sync.sh ../my-ip-repo          # install / update
./dv-swarm-kit/sync.sh --check ../my-ip-repo  # drift report only
```
Then in the repo: fill in `.claude/swarm.env`, make the Dockerfile meet `docs/dockerfile.md`, `make swarm-kit-check`,
`make swarm-dry`, commit on a `swarm/` branch, open a PR.

Changing the kit: edit `kit/`, merge, tag `v0.N.0` and move `v0` (`git tag -f v0 && git push -f origin v0`; repos call
`swarm-run.yml@v0`), then `sync.sh` each repo and open PRs. `v0` = still settling; `v1` once the rollout is proven.

Credentials: see [`docs/tokens.md`](docs/tokens.md). Nothing secret is ever stored in this repo or in a DV repo.
