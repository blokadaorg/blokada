#!/usr/bin/env python3
"""Publish a PR test drive (.github/workflows/appium-smoke.yml).

    test-drive-publish.py --meta meta.json --review review.json --shots DIR \
        --smoke success|failure|skipped|... --repo OWNER/NAME --run-url URL [--dry-run]

meta.json comes from test-drive-input.py; review.json is the agent's structured
output. Prints the report. Unless --dry-run, or when the run has no PR (a
dispatch with a goal), it writes with GH_TOKEN: one PR comment, edited in
place on later runs, and the "Test drive" commit status on the commit the
smoke built. A cloud session that pushed the PR waits for that status.

The agent's output is untrusted: it read the PR's description and diff. So:
- the status is computed from the per-step results and the smoke, never read;
- a step is a pass only when the agent reported it so; an unknown result is
  "could not check", and any such step keeps the status from success;
- text goes through device-review-publish.py's clean() and one_line(), which
  neutralise URLs, images, HTML, code fences and @mentions, and multi-line
  text is published inside code fences;
- the test accounts' IDs (TEST_ACCOUNT_IDS, comma-separated) are redacted
  from all of it: the agent reads the app log and screens, and the comment is
  public, unlike the release review's;
- screenshots are only named, never linked or embedded: blokada is public and
  they stay in the run's artifact.

--smoke is the smoke step's outcome, or no-app-changes when the smoke job was
skipped because the PR changes no app code.
"""

from __future__ import annotations

import argparse
import importlib.util
import json
import os
import re
import subprocess
import sys
from typing import Any

# One sanitiser for agent text, shared with the release device review, so the
# two cannot drift apart. The file name has hyphens, so it is loaded by path.
_spec = importlib.util.spec_from_file_location(
    "device_review_publish", os.path.join(os.path.dirname(os.path.abspath(__file__)), "device-review-publish.py")
)
_review = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_review)
clean = _review.clean
one_line = _review.one_line

CONTEXT = "Test drive"
MARKER = "<!-- blokada-test-drive -->"
RESULTS = {"pass", "fail", "unchecked"}
REASONS = {
    "guardrail": "off limits to the guardrails",
    "account": "needs another account state",
    "family": "needs Blokada Family, not installed in PR test drives",
    "scheduled": "fires on a timer",
    "second-device": "needs a second device",
    "system-setting": "needs an iOS setting",
    "unreached": "could not reach it",
}
SHOT_NAME = re.compile(r"^review-[A-Za-z0-9-]{1,70}\.png$")
CAPS = {"step": 160, "summary": 300, "expected": 600, "seen": 600, "reason_detail": 200}
ICONS = {"pass": "✅ pass", "fail": "❌ fail", "unchecked": "⚠️ could not check"}


def redact(text: str, secrets: list[str]) -> str:
    for secret in secrets:
        text = text.replace(secret, "[test account]")
    return text


def account_ids(env: dict[str, str] = os.environ) -> list[str]:
    return [v.strip() for v in env.get("TEST_ACCOUNT_IDS", "").split(",") if len(v.strip()) >= 6]


def shot_name(name: str) -> str:
    """The file the bridge saved for a screenshot name: review-<slug>.png."""
    stem = re.sub(r"\.png$", "", os.path.basename(name), flags=re.IGNORECASE)
    stem = re.sub(r"^review-", "", stem)
    return f"review-{stem}.png"


def steps_of(review: dict[str, Any] | None, secrets: list[str] | None = None) -> list[dict[str, Any]]:
    """The agent's steps, with every field it can influence checked, capped and redacted."""
    secrets = secrets or []
    out = []
    for raw in (review or {}).get("steps") or []:
        if not isinstance(raw, dict):
            continue
        result = raw.get("result") if raw.get("result") in RESULTS else "unchecked"
        reason = raw.get("reason") if raw.get("reason") in REASONS else None
        if result == "unchecked" and reason is None:
            reason = "unreached"
        shots = [s for s in raw.get("screenshots") or [] if isinstance(s, str)]
        out.append({
            "step": one_line(redact(str(raw.get("step") or ""), secrets), CAPS["step"]) or "(unnamed step)",
            "result": result,
            "reason": reason if result == "unchecked" else None,
            "expected": clean(redact(str(raw.get("expected") or ""), secrets), CAPS["expected"]),
            "seen": clean(redact(str(raw.get("seen") or ""), secrets), CAPS["seen"]),
            "screenshots": [shot_name(s) for s in shots],
        })
    return out


def status(steps: list[dict[str, Any]], smoke: str, reviewed: bool) -> tuple[str, str]:
    """The commit status state and description for a test drive."""
    if smoke == "no-app-changes":
        return "success", "Skipped: no app changes to drive"
    if smoke == "failure":
        return "failure", "Not run: the smoke failed"
    if smoke != "success":
        # "skipped" here is the smoke step skipped because the build failed.
        return "failure", "Not run: the smoke did not finish"
    if not reviewed:
        return "error", "No result from the test drive"
    if not steps:
        return "error", "The test drive reported no steps"
    total = len(steps)
    failed = sum(s["result"] == "fail" for s in steps)
    unchecked = sum(s["result"] == "unchecked" for s in steps)
    if failed:
        return "failure", f"{failed} of {total} steps failed"
    if unchecked:
        return "error", f"{unchecked} of {total} steps could not be checked"
    return "success", f"{total} of {total} steps passed"


def report(meta: dict[str, Any], steps: list[dict[str, Any]], summary: str, state: str, description: str,
           shots: set[str], run_url: str) -> str:
    sha = str(meta.get("sha", ""))[:10]
    lines = [MARKER, f"### Test drive on the CI iPhone: {description}", ""]
    lines.append(f"Commit `{sha}`, Blokada 6. [Run, with screenshots in its artifact]({run_url}).")
    if summary:
        lines += ["", one_line(summary, CAPS["summary"])]
    if steps:
        lines += ["", "| Step | Result |", "|---|---|"]
        for s in steps:
            result = ICONS[s["result"]]
            if s["reason"]:
                result += f": {REASONS[s['reason']]}"
            lines.append(f"| {s['step'].replace('|', '/')} | {result} |")
    for s in steps:
        if s["result"] == "pass":
            continue
        lines += ["", f"**{s['step']}**"]
        if s["expected"]:
            lines += ["Expected:", "```", s["expected"], "```"]
        if s["seen"]:
            lines += ["Seen:", "```", s["seen"], "```"]
        named = [n for n in s["screenshots"] if n in shots]
        if named:
            lines.append("Screenshots in the artifact: " + ", ".join(f"`{n}`" for n in named))
    if state != "success" and meta.get("mode") == "pr":
        lines += ["", "Every push runs CI, the smoke and the test drive again."]
    return "\n".join(lines) + "\n"


def gh(args: list[str], body: dict[str, Any] | None = None) -> Any:
    cmd = ["gh", "api", *args]
    if body is not None:
        cmd += ["--input", "-"]
    result = subprocess.run(cmd, input=json.dumps(body) if body is not None else None,
                            capture_output=True, text=True)
    if result.returncode != 0:
        raise RuntimeError(f"gh api {' '.join(args)}: {result.stderr.strip()}")
    return json.loads(result.stdout) if result.stdout.strip() else None


def existing_comment(repo: str, pr: int) -> int | None:
    """The id of this workflow's earlier comment on the PR, edited in place on a rerun."""
    pages = gh(["--paginate", "--slurp", f"repos/{repo}/issues/{pr}/comments?per_page=100"])
    for page in pages or []:
        for c in page:
            if c.get("user", {}).get("login") == "github-actions[bot]" and MARKER in (c.get("body") or ""):
                return int(c["id"])
    return None


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    for name in ("meta", "review", "shots", "smoke", "repo", "run-url"):
        parser.add_argument(f"--{name}", required=True)
    parser.add_argument("--dry-run", action="store_true")
    opts = parser.parse_args()

    with open(opts.meta) as handle:
        meta = json.load(handle)
    if not re.fullmatch(r"[0-9a-f]{40}", str(meta.get("sha", ""))):
        raise RuntimeError(f"meta.json names no commit: {meta.get('sha')!r}")
    reviewed = True
    review: dict[str, Any] | None = None
    try:
        with open(opts.review) as handle:
            review = json.load(handle)
        if not isinstance(review, dict) or not isinstance(review.get("steps"), list):
            raise ValueError("not an object with a steps list")
    except (OSError, ValueError) as error:
        reviewed = False
        review = None
        if opts.smoke == "success":
            print(f"::warning::no test drive output ({error})", file=sys.stderr)
    shots = {n for n in os.listdir(opts.shots) if SHOT_NAME.match(n)} if os.path.isdir(opts.shots) else set()

    secrets = account_ids()
    steps = steps_of(review, secrets) if opts.smoke == "success" else []
    state, description = status(steps, opts.smoke, reviewed)
    summary = redact(str((review or {}).get("summary") or ""), secrets) if opts.smoke == "success" else ""
    text = report(meta, steps, summary, state, description, shots, opts.run_url)
    print(text)
    print(f"state={state}")

    pr = meta.get("pr")
    if opts.dry_run or meta.get("mode") != "pr" or not pr:
        return 0
    comment = existing_comment(opts.repo, int(pr))
    if comment:
        gh(["-X", "PATCH", f"repos/{opts.repo}/issues/comments/{comment}"], {"body": text})
    else:
        gh([f"repos/{opts.repo}/issues/{int(pr)}/comments"], {"body": text})
    gh([f"repos/{opts.repo}/statuses/{meta['sha']}"],
       {"state": state, "context": CONTEXT, "description": description[:140], "target_url": opts.run_url})
    return 0


if __name__ == "__main__":
    sys.exit(main())
