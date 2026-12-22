# Railway: moving from `railway.toml` (Config as Code) to Infrastructure as Code

**Deadline: 2027-01-01.** Railway has deprecated Config as Code. Its notice on each service's
*Settings → Config-as-code* reads:

- Existing config files keep working until 2027-01-01.
- Since 2026-08-28, services that have never used Config as Code cannot opt in.

What that means here:

- **Every DV repo's batch service** depends on the kit's `railway.toml` for its Dockerfile path
  (`docker/Dockerfile.railway`), its start command (`docker/entrypoint.sh ci`), its watch patterns and restart
  policy `NEVER`. After the cutoff those settings are no longer read. The service would then build the root
  `Dockerfile` (compiling the toolchain, which runs past Railway's ~40-minute build limit) and could restart again.
- **New services**, such as a Swarm B service, can't use a config file at all. On tilelink (2026-12-21) the swarm
  service ignored `/railway.swarm-rr.toml` and ran the batch. It works with dashboard settings only.

The replacement is **Infrastructure as Code**: one `.railway/railway.ts` per Railway project, applied with the
Railway CLI (`railway config plan` / `railway config apply`). It is not read at deploy time, so dashboard edits made
after an apply show up as drift in the next `plan`.

## The file

[`templates/railway.ts`](../templates/railway.ts) is the starting point. It is seeded into each repo as
`.railway/railway.ts` and is then repo-owned, like `docker/Dockerfile.railway`. It holds the same settings as
`railway.toml`, plus the parts Config as Code couldn't express:

| setting | batch service | swarm service |
|---|---|---|
| `build.builder` / `dockerfilePath` | `DOCKERFILE` / `docker/Dockerfile.railway` | same, and Railway variable `WITH_CLAUDE=1` |
| `build.watchPatterns` | `railway.toml`'s list: everything except docs, `.github/` and `LICENSE*` | only `docker/rr-swarm-task.md`, so ordinary pushes never start a swarm |
| `deploy.startCommand` | `docker/entrypoint.sh ci` | `docker/entrypoint.sh swarm --task docker/rr-swarm-task.md` |
| `deploy.restartPolicyType` | `NEVER` | `NEVER` |
| `deploy.limitOverride.containers` | 8 vCPU, 8 GB | 8 vCPU, 8 GB |
| `deploy.cronSchedule` | not set: on push or Redeploy | not set: add one once runs are understood |

`variables: { managed: false }` means IaC never reads or writes Railway variables. `GITHUB_TOKEN`,
`CLAUDE_CODE_OAUTH_TOKEN` and `WITH_CLAUDE` stay in Railway only, never in the file. Field names were checked
against the `railway` SDK 3.26.0 type definitions (`BuildConfig`, `DeployConfig`), and the template typechecks
under `tsc --strict`. `plan` needs a logged-in CLI and the linked project, so it can't run in CI here.

## Per repo, from a terminal with the Railway CLI (about 10 minutes each)

1. Get the CLI, **5.49.1 or newer**: `railway upgrade` (or `npm i -g @railway/cli`), then `railway login`.
2. From the repo root, run `railway link` and pick the repo's project and its `production` environment.
3. `railway config pull`. This writes `.railway/railway.ts` (an import of what exists today) plus
   `.railway/README.md`, and shows the real project and service names.
4. Replace the pulled file's body with the template, keeping the **names** from the pulled file: the project name
   and each `service("<name>")`. Delete the swarm service from the template if the repo has none.
5. `railway config plan`, then review it. Expect:
   - changes only to the build and deploy fields above, or none at all;
   - **no `destroy` entries.** Railway doesn't document whether `apply` removes services that are missing from the
     file. If a destroy appears, a service name doesn't match: fix the name instead of applying.
6. `railway config apply`. Then Redeploy the batch service. Its log should start with
   `entrypoint: JOBS=… (nproc=…, cpu.max=…)`. A swarm service's log should show `swarm.sh: image has no .git - cloned …`.
7. Take the service off Config as Code:
   - in the dashboard, go to the batch service's *Settings → Config-as-code* and clear the file path;
   - commit `.railway/` in a PR.

   `railway.toml` is removed from the repos by a later kit release, once every repo is on IaC. Until then it is
   harmless: a service with no config-file path doesn't read it. On tilelink's swarm service the dashboard start
   command won over `railway.toml`'s.

If `plan` shows drift later, someone changed a setting in the dashboard: either copy it into the file or re-apply.
