import { defineRailway, github, project, service } from "railway/iac";

// Railway Infrastructure as Code for a DV repo: replaces railway.toml (Config as Code stops being read 2027-01-01).
// Apply from the repo root with the Railway CLI: `railway config plan`, review, then `railway config apply`.
// Replace every <...> with the names Railway shows (`railway config pull --json` prints them); drop the swarm
// service if the repo has none.  Seeded per repo, then repo-owned (like docker/Dockerfile.railway).

const REPO = "markrthomas/<repo>";            // = GH_REPO in .claude/swarm.env
const GB = 1024 ** 3;

// Shared by every service: run-to-completion jobs on the prebuilt toolchain image (docker/Dockerfile.railway
// starts FROM CI's ghcr.io/.../dv-tools:tools-main), never restarted, 8 vCPU / 8 GB.
const batchDeploy = {
  restartPolicyType: "NEVER" as const,
  limitOverride: { containers: { cpu: 8, memoryBytes: 8 * GB } },
};

export default defineRailway(() => {
  // Batch: `make ci` + metrics, published to the metrics-data branch.  Auto-deploys on non-docs pushes to main.
  const batch = service("<batch service name>", {
    source: github(REPO, { branch: "main" }),
    build: {
      builder: "DOCKERFILE",
      dockerfilePath: "docker/Dockerfile.railway",
      watchPatterns: ["**", "!**/*.md", "!docs/**", "!doc/**", "!.github/**", "!LICENSE*"],
    },
    deploy: { ...batchDeploy, startCommand: "docker/entrypoint.sh ci" },
  });

  // Swarm B: one random-regression swarm session per deploy (Redeploy, or cron).  Variables set in Railway:
  // WITH_CLAUDE=1 (build arg: adds Claude Code + gh), CLAUDE_CODE_OAUTH_TOKEN, GITHUB_TOKEN (Contents + PRs write).
  // watchPatterns: only the task file, so ordinary pushes never start a swarm.
  const swarmB = service("<swarm service name>", {
    source: github(REPO, { branch: "main" }),
    build: {
      builder: "DOCKERFILE",
      dockerfilePath: "docker/Dockerfile.railway",
      watchPatterns: ["docker/rr-swarm-task.md"],
    },
    deploy: { ...batchDeploy, startCommand: "docker/entrypoint.sh swarm --task docker/rr-swarm-task.md" },
  });

  return project("<project name>", {
    resources: [batch, swarmB],
    // Variables (tokens, WITH_CLAUDE) stay in Railway: IaC neither reads nor writes them.
    variables: { managed: false },
  });
});
