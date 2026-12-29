# Railway: moving from `railway.toml` (Config as Code) to Infrastructure as Code

**Deadline: 2027-01-01.** Railway has deprecated Config as Code. Its notice on each service's
*Settings → Config-as-code* reads:

- Existing config files keep working until 2027-01-01.
- Since 2026-08-28, services that have never used Config as Code cannot opt in.

What that means here:

- **The repos' `railway.toml` was mostly not in effect.** On 2026-12-23 the project's services showed dashboard values:
  root `/Dockerfile` on four of them and restart ON_FAILURE ×10 on five. Only tilelink's swarm and axi used
  `docker/Dockerfile.railway`. So the toml's intent (prebuilt image, restart `NEVER`) is now set explicitly in IaC.
- **New services**, such as a Swarm B service, can't use a config file at all. On tilelink (2026-12-21) the swarm
  service ignored `/railway.swarm-rr.toml` and ran the batch. It works with dashboard settings only.

The replacement is **Infrastructure as Code**: one `.railway/railway.ts` per Railway project, applied with the
Railway CLI (`railway config plan` / `railway config apply`). It is not read at deploy time, so dashboard edits made
after an apply show up as drift in the next `plan`.

## One project, one file

Every DV repo's Railway service lives in **one** project, `GitHub-Container-Runs`: one batch service per repo,
plus tilelink's Swarm B. Railway IaC describes a whole project, so there is exactly **one** file for it:
[`.railway/railway.ts`](../.railway/railway.ts) at the root of this kit repo. It lives outside `kit/`, so
`sync.sh` never copies it into a repo.

**A DV repo must not carry its own `.railway/railway.ts`.** Applied, it would describe `GitHub-Container-Runs`
without the other repos' services. The five per-repo files merged on 2026-12-22 were removed for this reason.

The file mirrors each service's settings as read from the project on 2026-12-23 (`railway status --json`), with
two deliberate changes:

| service | Dockerfile | change |
|---|---|---|
| `tilelink-to-AXI4-bridge`, `eth-dj-to-pcie-pipe-bridge`, `ucie2-pipe7-bridge` | root `/Dockerfile` | restart `NEVER` (was ON_FAILURE ×10, except ucie2) |
| `pcie-on-ucie-3d` | root `/Dockerfile` | restart `NEVER`; keeps its 2-vCPU limit |
| `axi-on-ucie-to-mem` | `docker/Dockerfile.railway` | restart `NEVER` |
| `tilelink-swarm-b` | `docker/Dockerfile.railway` | watch patterns = `docker/rr-swarm-task.md` only (was: every push), start command `entrypoint.sh swarm --task docker/rr-swarm-task.md` |

Notes:
- Start commands are left to each image's default (`entrypoint.sh ci`), except the swarm's.
- `variables: { managed: false }`: tokens and other variables stay in Railway, never in the file.
- Typechecked with `tsc --strict` against the `railway` SDK 3.26.0.

## Applying it, from a terminal with the Railway CLI (5.49.1 or newer)

```bash
cd dv-swarm-kit            # the repo root that holds .railway/railway.ts
railway link               # markt's Projects -> GitHub-Container-Runs -> production
npm install --no-save railway   # once per clone: the SDK the file imports (node_modules/ is git-ignored)
railway config plan        # review it
railway config apply
```

**Don't run `railway config pull` here, or in any repo that has the file.** It writes its own `.railway/railway.ts`.

Review the `plan` before applying:
- Expect only the changes in the table above, or settings Railway records differently.
- Expect **no `destroy`** and **no new service**. Either one means a name doesn't match: fix the file, don't apply.

After `apply`:
- Redeploy one batch service and check its log.
- Clear any service's *Settings → Config-as-code* file path, if one is set.

**Swarm B services** (added 2026-12-27): `tilelink-swarm-b` (nightly, `17 10 * * *` UTC), `axi-swarm-b`,
`ucie2-swarm-b` (on demand). They share one shape (`swarmB()` in the file): `docker/Dockerfile.railway`,
`entrypoint.sh swarm --task docker/rr-swarm-task.md`, restart `NEVER`, and watch patterns limited to the task file.
Each needs three Railway variables, set in the dashboard and never in the file:
- `WITH_CLAUDE=1`, a build arg that adds Claude Code and gh; the `templates/Dockerfile.railway` block has it;
- `CLAUDE_CODE_OAUTH_TOKEN`;
- `GITHUB_TOKEN`: fine-grained, that repo only, Contents + Pull requests read/write.

A new swarm service's first deploy, before its variables exist, fails fast; Redeploy once they are set.

**Adding a service** (a new repo, or another swarm): add it to this file in a kit PR, then plan and apply.
**Dashboard edits after an apply** show up as drift in the next `plan`: copy them into the file, or re-apply.

**Applied 2026-12-26** (`railway config apply`: 0 added, 9 changed, 0 destroyed, all 6 services). The plan held
exactly the intended changes: restart `NEVER` on four batch services (ucie2 already had it), the swarm's watch
path, and builder/Dockerfile values recording what each service already used.
