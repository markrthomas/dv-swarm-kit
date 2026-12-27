import { defineRailway, github, project, service } from "railway/iac";

// Railway Infrastructure as Code for the ONE project that runs every DV repo: "GitHub-Container-Runs"
// (workspace "markt's Projects", environment production).  It replaces Config as Code (railway.toml), which
// Railway stops reading on 2027-01-01.  Apply from THIS directory (dv-swarm-kit root) with a logged-in CLI:
//   railway link   (GitHub-Container-Runs / production)  ->  railway config plan  ->  railway config apply
// The file lists EVERY service in the project - one per DV repo plus tilelink's Swarm B - because it describes the
// whole project.  Never add a per-repo .railway/railway.ts: applied, it would describe a project without the other
// repos' services.  Names and settings below were read from the project on 2026-12-23 (`railway status --json`).
//
// Each service mirrors its settings on that date, except two deliberate changes (both visible in `config plan`):
//   1. Batch services: restart policy NEVER (was ON_FAILURE x10 on five of them).  A batch exits when it is done;
//      ON_FAILURE re-ran a failed batch up to 10 times (tilelink looped once a minute on 2026-12-21).
//   2. tilelink-swarm-b: deploys only when docker/rr-swarm-task.md changes (was: every push to main), so ordinary
//      merges no longer start - or kill - a swarm session.  Redeploy in Railway still runs one on demand.
// Variables (GITHUB_TOKEN, CLAUDE_CODE_OAUTH_TOKEN, WITH_CLAUDE, ...) stay in Railway: `variables: { managed: false }`.

const ROOT_DOCKERFILE = "/Dockerfile";                     // the repo's own Dockerfile (builds its toolchain)
const RAILWAY_DOCKERFILE = "docker/Dockerfile.railway";    // CI's prebuilt dv-tools image + the repo
const ONCE = { restartPolicyType: "NEVER" as const };     // run to completion, never restarted

function batch(name: string, repo: string, dockerfilePath: string, extra: Record<string, unknown> = {}) {
  return service(name, {
    source: github(`markrthomas/${repo}`, { branch: "main" }),
    build: { builder: "DOCKERFILE", dockerfilePath },
    deploy: { ...ONCE, ...extra },                        // start command: the image's default (entrypoint.sh ci)
  });
}

export default defineRailway(() => {
  const services = [
    batch("tilelink-to-AXI4-bridge", "tilelink-to-AXI4-bridge", ROOT_DOCKERFILE),
    batch("eth-dj-to-pcie-pipe-bridge", "eth-dj-to-pcie-pipe-bridge", ROOT_DOCKERFILE),
    batch("pcie-on-ucie-3d", "pcie-on-ucie-3d", ROOT_DOCKERFILE,
          { limitOverride: { containers: { cpu: 2 } } }),  // as set in the dashboard today
    batch("axi-on-ucie-to-mem", "axi-on-ucie-to-mem", RAILWAY_DOCKERFILE),
    batch("ucie2-pipe7-bridge", "ucie2-pipe7-bridge", ROOT_DOCKERFILE),

    // Swarm B on tilelink: one random-regression swarm session per deploy (docker/rr-swarm-task.md).
    // Railway variables: WITH_CLAUDE=1 (build arg: Claude Code + gh), CLAUDE_CODE_OAUTH_TOKEN, GITHUB_TOKEN.
    service("tilelink-swarm-b", {
      source: github("markrthomas/tilelink-to-AXI4-bridge", { branch: "main" }),
      build: { builder: "DOCKERFILE", dockerfilePath: RAILWAY_DOCKERFILE, watchPatterns: ["docker/rr-swarm-task.md"] },
      deploy: { ...ONCE, startCommand: "docker/entrypoint.sh swarm --task docker/rr-swarm-task.md" },
    }),
  ];

  return project("GitHub-Container-Runs", {
    resources: services,
    variables: { managed: false },
  });
});
