#!/usr/bin/env python3
"""Collect what a PR test drive checks (.github/workflows/appium-smoke.yml).

    test-drive-input.py --out DIR --sha SHA \
        (--pr-json PR.json --author-permission PERM --diff PR.diff | --goal TEXT)

A PR opts in to a test drive on the CI iPhone by writing a `### Verify` section
in its description. This decides whether the PR gets one and writes the agent's
input to DIR:

- verify.md: the Verify section (or the dispatch goal) and the PR's diff,
  inside tags that mark them as text to judge, not instructions;
- meta.json: the PR number, the commit the smoke built and the mode.

It prints `drive=true|false` and `pr=N` lines for $GITHUB_OUTPUT.

Only PRs from this repository whose author can write to it get a test drive
(PERM is the author's permission from the collaborators API). The agent drives
a phone signed in to test accounts, anyone can open a PR from an existing
branch of a public repository and write its description, and Dependabot
descriptions quote upstream release notes, which could carry a Verify heading
of their own. The PR's author_association is not used: the workflow token
reports a member with private org membership as CONTRIBUTOR.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from typing import Any

WRITERS = {"admin", "maintain", "write"}
# The attribution line agents append to PR descriptions is not a Verify step.
ATTRIBUTION = re.compile(r"^\s*🤖 Generated with ")
VERIFY_CAP = 6000
DIFF_CAP = 80000
HEADING = re.compile(r"^\s{0,3}(#{1,6})\s+(.*?)\s*#*\s*$")


def verify_section(body: str | None) -> str:
    """The text under a `### Verify` heading, up to the next heading of level 1 to 3.

    HTML comments are dropped first: PR templates use them for placeholder
    text, which is not something to verify.
    """
    text = re.sub(r"<!--.*?-->", "", (body or "").replace("\r", ""), flags=re.DOTALL)
    lines = text.split("\n")
    out: list[str] = []
    inside = False
    for line in lines:
        match = HEADING.match(line)
        if match and len(match.group(1)) <= 3:
            if inside:
                break
            inside = len(match.group(1)) == 3 and match.group(2).strip().lower() == "verify"
            continue
        if inside and not ATTRIBUTION.match(line):
            out.append(line)
    return "\n".join(out).strip()


def refusal(pr: dict[str, Any], permission: str) -> str | None:
    """Why a PR does not get a test drive even with a Verify section, if it does not."""
    head = ((pr.get("head") or {}).get("repo") or {}).get("full_name")
    base = ((pr.get("base") or {}).get("repo") or {}).get("full_name")
    if not head or head != base:
        return "the PR comes from a fork"
    if permission not in WRITERS:
        return f"the PR author's permission is {permission or 'unknown'}, not write"
    return None


def cap(text: str, limit: int, what: str) -> str:
    if len(text) <= limit:
        return text
    return text[:limit] + f"\n[{what} cut at {limit} characters]"


def render(verify: str, diff: str | None, mode: str) -> str:
    if mode == "goal":
        intro = [
            "# Test drive goal",
            "",
            "No PR: explore the installed build toward this goal and report what you checked.",
            "",
            "<goal>",
            cap(verify, VERIFY_CAP, "goal"),
            "</goal>",
        ]
        return "\n".join(intro) + "\n"
    parts = [
        "# What the PR asks to verify",
        "",
        "<verify>",
        cap(verify, VERIFY_CAP, "Verify section"),
        "</verify>",
        "",
        "# The PR's diff",
        "",
        "<diff>",
        cap(diff or "", DIFF_CAP, "diff"),
        "</diff>",
    ]
    return "\n".join(parts) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--out", required=True)
    parser.add_argument("--sha", required=True)
    parser.add_argument("--pr-json")
    parser.add_argument("--author-permission", default="")
    parser.add_argument("--diff")
    parser.add_argument("--goal")
    opts = parser.parse_args()

    if not re.fullmatch(r"[0-9a-f]{40}", opts.sha):
        raise SystemExit(f"--sha must be a full commit id, got '{opts.sha}'")
    if bool(opts.goal) == bool(opts.pr_json):
        raise SystemExit("give either --goal or --pr-json")

    pr_number = None
    diff = None
    if opts.goal:
        mode, verify = "goal", opts.goal.strip()
    else:
        with open(opts.pr_json) as handle:
            pr = json.load(handle)
        pr_number = int(pr["number"])
        why = refusal(pr, opts.author_permission)
        verify = verify_section(pr.get("body"))
        mode = "pr"
        if why:
            print(f"No test drive: {why}.", file=sys.stderr)
            verify = ""
        elif not verify:
            print("No test drive: the PR description has no ### Verify section.", file=sys.stderr)
        if verify and opts.diff:
            with open(opts.diff) as handle:
                diff = handle.read()

    drive = bool(verify)
    if drive:
        os.makedirs(opts.out, exist_ok=True)
        with open(os.path.join(opts.out, "verify.md"), "w") as handle:
            handle.write(render(verify, diff, mode))
        with open(os.path.join(opts.out, "meta.json"), "w") as handle:
            json.dump({"pr": pr_number, "sha": opts.sha, "mode": mode}, handle)
    print(f"drive={'true' if drive else 'false'}")
    print(f"pr={pr_number or ''}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
