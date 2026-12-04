#!/usr/bin/env python3
"""Wire `make help-kit` into a repo Makefile's `help` recipe (called by sync.sh; idempotent).

The kit's help lines used to be hand-copied `@echo` lines in every repo, so they went stale whenever the kit
grew a target.  Since kit v0.7.0 the kit prints its own lines (`help-kit`, in swarm.mk) and the repo's help
recipe just calls it.  This script:
  - does nothing if the Makefile already calls help-kit;
  - replaces the three legacy kit echo lines (kit < v0.7.0) with the call, keeping their position;
  - otherwise appends the call to the end of the `help:` recipe;
  - prints a note and does nothing if there is no `help:` target.
"""
import re
import sys

CALL = "\t@$(MAKE) --no-print-directory help-kit\n"
LEGACY = re.compile(r'\t@echo "  swarm      Swarm A \(verification\) via Claude Code[^\n]*\n'
                    r'\t@echo "  batch      the Railway batch[^\n]*\n'
                    r'\t@echo "  swarm-profile / swarm-kit-check[^\n]*\n')
HELP = re.compile(r'^help:[^\n]*\n((?:\t[^\n]*\n|[ \t]*#[^\n]*\n)*)', re.M)


def wire(s):
    if re.search(r'^\t[^\n]*\bhelp-kit\b', s, re.M):
        return s, "already wired"
    if LEGACY.search(s):
        return LEGACY.sub(lambda m: CALL, s, count=1), "replaced the legacy kit help lines"
    m = HELP.search(s)
    if not m:
        return s, "no help: target - nothing wired (make help-kit still works)"
    end = m.end()
    # keep trailing comment-only lines out of the recipe tail: insert after the last tab line
    lines = m.group(1).splitlines(keepends=True)
    while lines and not lines[-1].startswith("\t"):
        end -= len(lines.pop())
    return s[:end] + CALL + s[end:], "appended to the help recipe"


def main():
    p = sys.argv[1]
    s = open(p).read()
    out, what = wire(s)
    if out != s:
        open(p, "w").write(out)
    print("sync: help-kit: " + what)


if __name__ == "__main__":
    main()
