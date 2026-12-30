#!/usr/bin/env bash
# sync.sh — install or update the DV swarm kit in a repo checkout.
#
#   ./sync.sh [--check] <path-to-repo-checkout>
#
# Copies every file under kit/ into the repo (kit-owned files are overwritten; anything else, e.g. a repo-only
# extra agent, is left alone), then:
#   - .claude/swarm.env      created from templates/swarm.env.example if missing (never overwritten - fill it in)
#   - docker/Dockerfile.railway  created from templates/Dockerfile.railway if missing (never overwritten)
#   - CLAUDE.md              the <!-- swarm-kit:begin/end --> block replaced (appended if absent)
#   - Makefile               `include swarm.mk` appended if absent; fails if the Makefile defines a kit target
#   - .gitignore             $RR_DIR/runs/ and docker/last-run-{metrics.json,stream.jsonl,stderr.log,progress.log} ignored
#   - .claude/swarm-kit.version  the kit version installed
#   - KIT_KEEP (in .claude/swarm.env): repo-owned paths the kit never overwrites (e.g. a tuned docker/entrypoint.sh)
#   - metrics/ (collect.py, dashboard.py, schema.sql, metrics.mk): copied unless METRICS_IMPL=repo (the repo keeps its
#     own collector); then metrics/metrics.json seeded once (repo-owned) and `include metrics/metrics.mk` appended
#   - Dockerfile             checked (not edited): needs stages `tools` and `full` (last), ARG WITH_CLAUDE
#   - .gitignore must not hide kit files (fails if it does: a blanket `.claude/` rule would drop the agents)
# It does not commit, push or touch RTL. --check: report drift only, change nothing (exit 1 on drift).
set -euo pipefail
KIT="$(cd "$(dirname "$0")" && pwd)"
check=0
[ "${1:-}" = "--check" ] && { check=1; shift; }
repo="${1:?usage: sync.sh [--check] <repo checkout>}"
repo="$(cd "$repo" && pwd)"
ver="$(git -C "$KIT" describe --tags --match 'v*.*.*' --always --dirty 2>/dev/null || echo dev)"
KIT_TARGETS="heavy board board-wait swarm swarm-rr swarm-dry swarm-profile swarm-kit-check batch help-kit"
METRICS_TARGETS="metrics dashboard rr-metrics railway-import"
drift=0; warn(){ echo "sync: $*" >&2; }
# METRICS_IMPL=repo in the profile: the repo has its own metrics collector; the kit's metrics/ files stay out
metrics_impl="$(grep -E '^METRICS_IMPL=' "$repo/.claude/swarm.env" 2>/dev/null | head -1 | sed -E 's/^METRICS_IMPL=//; s/[[:space:]]*#.*$//; s/^"//; s/"$//' || true)"
metrics_impl="${metrics_impl:-kit}"

# repo-owned files the kit must not overwrite (KIT_KEEP in .claude/swarm.env, space separated, repo-relative)
keep=" $(grep -E '^KIT_KEEP=' "$repo/.claude/swarm.env" 2>/dev/null | head -1 | sed -E 's/^KIT_KEEP=//; s/[[:space:]]*#.*$//; s/^"//; s/"$//' || true) "

# 1. kit-owned files
while IFS= read -r -d '' f; do
  rel="${f#"$KIT/kit/"}"
  if [ "$metrics_impl" = repo ] && [[ "$rel" == metrics/* ]]; then continue; fi
  if [[ "$keep" == *" $rel "* ]]; then
    [ "$check" = 1 ] || echo "sync: keeping repo-owned $rel (KIT_KEEP)"
    continue
  fi
  if [ "$check" = 1 ]; then
    cmp -s "$f" "$repo/$rel" || { warn "drift: $rel"; drift=1; }
  else
    mkdir -p "$(dirname "$repo/$rel")"; cp "$f" "$repo/$rel"
    case "$rel" in *.sh) chmod +x "$repo/$rel" ;; esac
  fi
done < <(find "$KIT/kit" -type f ! -path "*/__pycache__/*" ! -name "*.pyc" -print0)

if [ "$check" = 1 ]; then
  echo "kit: $(cat "$repo/.claude/swarm-kit.version" 2>/dev/null || echo none) installed, $ver available"
  [ "$drift" = 0 ] && echo "sync --check: no drift"; exit "$drift"
fi

# 2. profile
if [ ! -f "$repo/.claude/swarm.env" ]; then
  cp "$KIT/templates/swarm.env.example" "$repo/.claude/swarm.env"
  warn "created .claude/swarm.env from the template - FILL IT IN before running a swarm"
fi
rr_dir="$(cd "$repo" && bash -c '. docker/profile.sh >/dev/null; echo "${RR_DIR:-dv/random}"')"
# 2b. Railway image: docker/Dockerfile.railway is seeded once (repo-owned afterwards - final stages differ per repo)
if [ ! -f "$repo/docker/Dockerfile.railway" ]; then
  ghr="$(cd "$repo" && bash -c '. docker/profile.sh >/dev/null; echo "${GH_REPO:-}"' | tr '[:upper:]' '[:lower:]')"
  wd="$(grep -E '^[[:space:]]*WORKDIR[[:space:]]' "$repo/Dockerfile" 2>/dev/null | tail -1 | awk '{print $2}')"
  sed -e "s#@GH_REPO@#${ghr:-OWNER/REPO}#g" -e "s#@WORKDIR@#${wd:-/repo}#g" "$KIT/templates/Dockerfile.railway" \
    > "$repo/docker/Dockerfile.railway"
  warn "created docker/Dockerfile.railway (image ghcr.io/${ghr:-OWNER/REPO}/dv-tools:tools-main, workdir ${wd:-/repo}) -"
  warn "  before deploying on Railway: compare it with the Dockerfile's final stage, publish tools-main from CI, make it public"
fi


# 3. CLAUDE.md block
python3 - "$repo/CLAUDE.md" "$KIT/templates/CLAUDE-swarm.md" <<'PY'
import os, re, sys
path, tpl = sys.argv[1], open(sys.argv[2]).read().rstrip() + "\n"
s = open(path).read() if os.path.exists(path) else "# CLAUDE.md\n"
pat = re.compile(r"<!-- swarm-kit:begin.*?<!-- swarm-kit:end -->\n?", re.S)
s = pat.sub(lambda m: tpl, s) if pat.search(s) else s.rstrip() + "\n\n" + tpl
open(path, "w").write(s)
PY

# 4. Makefile include
mk="$repo/Makefile"
if [ -f "$mk" ]; then
  clash=""
  for t in $KIT_TARGETS; do grep -qE "^$t:" "$mk" && clash="$clash $t"; done
  [ -n "$clash" ] && { warn "Makefile defines kit target(s):$clash - remove them (swarm.mk provides them), then re-run"; exit 1; }
  grep -qE '^-?include +swarm\.mk' "$mk" || printf '\n# shared swarm/infra targets (markrthomas/dv-swarm-kit)\ninclude swarm.mk\n' >> "$mk"
  # help: the kit's lines come from `make help-kit` (kept current by the kit) instead of hand-copied echo lines.
  # The three legacy kit echo lines (kit < v0.7.0) are replaced by the call; else it is appended to the help recipe.
  python3 "$KIT/tools/wire_help.py" "$mk" || warn "could not wire help-kit into the help target - add '@\$(MAKE) --no-print-directory help-kit' to it"
else
  warn "no root Makefile - swarm.mk needs one (create it with 'include swarm.mk' and the DV targets)"
fi

# 4b. metrics (kit collector): Makefile include + a starter metrics.json (repo-owned once written)
if [ "$metrics_impl" != repo ] && [ -f "$mk" ]; then
  clash=""
  for t in $METRICS_TARGETS; do grep -qE "^$t:" "$mk" && clash="$clash $t"; done
  [ -n "$clash" ] && { warn "Makefile defines metrics target(s):$clash - remove them (metrics/metrics.mk provides them) or set METRICS_IMPL=repo, then re-run"; exit 1; }
  grep -qE '^-?include +metrics/metrics\.mk' "$mk" || printf '\n# shared DV metrics targets: metrics dashboard rr-metrics railway-import (markrthomas/dv-swarm-kit)\ninclude metrics/metrics.mk\n' >> "$mk"
  [ -f "$repo/metrics/metrics.json" ] || (cd "$repo" && python3 metrics/collect.py --init)
fi

# 5. .gitignore
gi="$repo/.gitignore"; touch "$gi"
for p in "/$rr_dir/runs/" "/docker/last-run-metrics.json" "/docker/last-run-stream.jsonl" "/docker/last-run-stderr.log" "/docker/last-run-progress.log" "/metrics/_capture/" "/metrics/__pycache__/" "/.railway-import/"; do grep -qxF "$p" "$gi" || echo "$p" >> "$gi"; done
mkdir -p "$repo/$rr_dir/board"; [ -e "$repo/$rr_dir/board/.gitkeep" ] || : > "$repo/$rr_dir/board/.gitkeep"

# 6. version stamp
echo "$ver" > "$repo/.claude/swarm-kit.version"

# 7. Dockerfile contract (checked, not edited)
df="$repo/Dockerfile"
if [ ! -f "$df" ]; then
  warn "no Dockerfile - devcontainer/Railway/swarm workflow need one with stages 'tools' and 'full' (see README)"
else
  grep -qiE '^FROM .* AS tools\b' "$df" || warn "Dockerfile: no 'tools' stage (devcontainer + CI image)"
  last="$(grep -iE '^FROM ' "$df" | tail -1)"
  echo "$last" | grep -qiE ' AS full\b' || warn "Dockerfile: last stage is not 'full' (Railway builds the last stage): $last"
  grep -q 'WITH_CLAUDE' "$df" || warn "Dockerfile: no ARG WITH_CLAUDE (Claude Code CLI for swarm runs)"
  [[ "$keep" == *" docker/entrypoint.sh "* ]] || grep -q 'docker/entrypoint.sh' "$df" || warn "Dockerfile: ENTRYPOINT is not docker/entrypoint.sh"
fi

# 8. files the repo's .gitignore would silently drop (e.g. a blanket `.claude/` rule) - fatal, or the commit is incomplete
ignored="$(cd "$repo" && { (cd "$KIT/kit" && find . -type f | sed 's#^\./##') | while read -r r; do [[ "$keep" == *" $r "* ]] || echo "$r"; done; echo .claude/swarm.env; echo .claude/swarm-kit.version; } \
           | git check-ignore --no-index --stdin 2>/dev/null || true)"
if [ -n "$ignored" ]; then
  warn "these kit files are git-ignored in the repo and would not be committed - narrow the .gitignore rule:"
  echo "$ignored" | sed 's/^/    /' >&2
  exit 1
fi
echo "sync: kit $ver installed in $repo"
