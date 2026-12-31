#!/usr/bin/env python3
"""Tests for scripts/test-drive-input.py and scripts/test-drive-publish.py:

    python3 scripts/test-test-drive.py
"""

import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))


def load(name, file):
    spec = importlib.util.spec_from_file_location(name, os.path.join(HERE, file))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


drive_input = load("drive_input", "test-drive-input.py")
publish = load("publish", "test-drive-publish.py")

SHA = "a" * 40
REPO = {"full_name": "blokadaorg/blokada"}


def read(path):
    with open(path) as handle:
        return handle.read()


def pr(body, head=REPO):
    return {"number": 77, "body": body, "author_association": "CONTRIBUTOR",
            "user": {"login": "someone"}, "head": {"repo": head}, "base": {"repo": REPO}}


class VerifySectionTest(unittest.TestCase):
    def test_takes_the_text_up_to_the_next_heading(self):
        body = "### What\nx\n\n### Verify\n- open Settings\n- see the toggle\n\n### Why\ny"
        self.assertEqual(drive_input.verify_section(body), "- open Settings\n- see the toggle")

    def test_runs_to_the_end_and_keeps_deeper_headings(self):
        body = "## Summary\n### Verify\nopen it\n#### detail\nmore"
        self.assertEqual(drive_input.verify_section(body), "open it\n#### detail\nmore")

    def test_heading_match_ignores_case_and_trailing_hashes(self):
        self.assertEqual(drive_input.verify_section("### verify ###\nopen it"), "open it")

    def test_template_comment_alone_is_no_section(self):
        self.assertEqual(drive_input.verify_section("### Verify\n<!-- steps a person can follow -->\n"), "")

    def test_other_levels_do_not_count(self):
        self.assertEqual(drive_input.verify_section("## Verify\nopen it"), "")
        self.assertEqual(drive_input.verify_section("#### Verify\nopen it"), "")

    def test_attribution_line_is_dropped(self):
        body = "### Verify\n- open it\n\n🤖 Generated with [Claude Code](https://claude.com/claude-code)"
        self.assertEqual(drive_input.verify_section(body), "- open it")

    def test_no_body(self):
        self.assertEqual(drive_input.verify_section(None), "")


class RefusalTest(unittest.TestCase):
    def test_writer_pr_from_this_repo_is_accepted_whatever_its_association(self):
        for permission in ("admin", "maintain", "write"):
            self.assertIsNone(drive_input.refusal(pr("x"), permission))

    def test_fork_is_refused(self):
        self.assertIn("fork", drive_input.refusal(pr("x", head={"full_name": "someone/blokada"}), "write"))

    def test_readers_and_unknown_are_refused(self):
        for permission in ("read", "triage", "none", ""):
            self.assertIsNotNone(drive_input.refusal(pr("x"), permission))


class InputMainTest(unittest.TestCase):
    def run_input(self, *args):
        out = tempfile.mkdtemp()
        result = subprocess.run([sys.executable, os.path.join(HERE, "test-drive-input.py"), "--out", out, *args],
                                capture_output=True, text=True, check=True)
        return out, result.stdout

    def write(self, data):
        handle = tempfile.NamedTemporaryFile("w", suffix=".json", delete=False)
        handle.write(data if isinstance(data, str) else json.dumps(data))
        handle.close()
        return handle.name

    def test_pr_with_verify_writes_input(self):
        diff = self.write("diff --git a/x b/x\n")
        out, stdout = self.run_input("--sha", SHA, "--pr-json", self.write(pr("### Verify\nopen it")),
                                     "--author-permission", "write", "--diff", diff)
        self.assertIn("drive=true", stdout)
        self.assertIn("pr=77", stdout)
        text = read(os.path.join(out, "verify.md"))
        self.assertIn("<verify>\nopen it\n</verify>", text)
        self.assertIn("diff --git a/x b/x", text)
        self.assertEqual(json.loads(read(os.path.join(out, "meta.json"))), {"pr": 77, "sha": SHA, "mode": "pr"})

    def test_pr_without_verify_or_untrusted_gets_none(self):
        _, stdout = self.run_input("--sha", SHA, "--pr-json", self.write(pr("### What\nx")),
                                   "--author-permission", "write")
        self.assertIn("drive=false", stdout)
        out, stdout = self.run_input("--sha", SHA, "--pr-json", self.write(pr("### Verify\nx")),
                                     "--author-permission", "read")
        self.assertIn("drive=false", stdout)
        self.assertFalse(os.path.exists(os.path.join(out, "verify.md")))

    def test_goal_mode(self):
        out, stdout = self.run_input("--sha", SHA, "--goal", "look around the main screens")
        self.assertIn("drive=true", stdout)
        self.assertIn("<goal>\nlook around the main screens\n</goal>", read(os.path.join(out, "verify.md")))
        self.assertEqual(json.loads(read(os.path.join(out, "meta.json")))["mode"], "goal")


class StatusTest(unittest.TestCase):
    def steps(self, *results):
        return publish.steps_of({"steps": [{"step": f"s{i}", "result": r} for i, r in enumerate(results)]})

    def test_all_pass_is_success(self):
        self.assertEqual(publish.status(self.steps("pass", "pass"), "success", True),
                         ("success", "2 of 2 steps passed"))

    def test_a_fail_is_failure_even_with_unchecked(self):
        self.assertEqual(publish.status(self.steps("pass", "fail", "unchecked"), "success", True)[0], "failure")

    def test_unchecked_is_never_success(self):
        self.assertEqual(publish.status(self.steps("pass", "unchecked"), "success", True),
                         ("error", "1 of 2 steps could not be checked"))

    def test_unknown_result_is_unchecked(self):
        steps = self.steps("passed", "PASS")
        self.assertEqual([s["result"] for s in steps], ["unchecked", "unchecked"])
        self.assertEqual(steps[0]["reason"], "unreached")
        self.assertEqual(publish.status(steps, "success", True)[0], "error")

    def test_no_output_or_no_steps_is_error(self):
        self.assertEqual(publish.status([], "success", False)[0], "error")
        self.assertEqual(publish.status([], "success", True)[0], "error")

    def test_smoke_outcomes(self):
        self.assertEqual(publish.status([], "failure", False)[0], "failure")
        self.assertEqual(publish.status([], "cancelled", False)[0], "failure")
        self.assertEqual(publish.status([], "no-app-changes", False)[0], "success")

    def test_smoke_step_skipped_by_a_failed_build_is_not_success(self):
        self.assertEqual(publish.status([], "skipped", False),
                         ("failure", "Not run: the smoke did not finish"))

    def test_account_ids_are_redacted(self):
        secrets = publish.account_ids({"TEST_ACCOUNT_IDS": "abcdefghijkl, ,mnopqrstuvwx"})
        self.assertEqual(secrets, ["abcdefghijkl", "mnopqrstuvwx"])
        steps = publish.steps_of({"steps": [{"step": "account abcdefghijkl shown", "result": "fail",
                                             "seen": "log: id=mnopqrstuvwx", "expected": "abcdefghijkl"}]},
                                 secrets)
        self.assertEqual(steps[0]["step"], "account [test account] shown")
        self.assertEqual(steps[0]["seen"], "log: id=[test account]")
        self.assertEqual(steps[0]["expected"], "[test account]")

    def test_screenshot_names_are_normalised(self):
        steps = publish.steps_of({"steps": [{"step": "a", "result": "fail",
                                             "screenshots": ["home", "review-pulse", "x/review-adv.PNG"]}]})
        self.assertEqual(steps[0]["screenshots"], ["review-home.png", "review-pulse.png", "review-adv.png"])

    def test_reason_only_on_unchecked(self):
        steps = publish.steps_of({"steps": [{"step": "a", "result": "pass", "reason": "guardrail"},
                                            {"step": "b", "result": "unchecked", "reason": "family"}]})
        self.assertEqual([s["reason"] for s in steps], [None, "family"])


class ReportTest(unittest.TestCase):
    META = {"pr": 77, "sha": SHA, "mode": "pr"}

    def test_agent_text_is_neutralised(self):
        steps = publish.steps_of({"steps": [{
            "step": "open ![x](https://evil.example/p.png) <img src=x> | @kar",
            "result": "fail",
            "expected": "```\nhttps://evil.example\n<!-- blokada-test-drive -->",
            "seen": "nothing",
            "screenshots": ["../../etc/review-home.png", "missing"],
        }]})
        text = publish.report(self.META, steps, "see www.evil.example", "failure", "1 of 1 steps failed",
                              {"review-home.png"}, "https://github.com/run/1")
        self.assertNotIn("evil.example", text)
        self.assertNotIn("<img", text)
        self.assertNotIn("![", text)
        self.assertNotIn("@kar", text)
        self.assertEqual(text.count(publish.MARKER), 1)
        self.assertIn("`review-home.png`", text)
        self.assertNotIn("review-missing.png", text)
        # The step's pipe cannot break the table row.
        self.assertIn("| open [x]([link removed] ‹img src=x> / @​kar | ❌ fail |", text)

    def test_passing_report_has_no_detail_or_rerun_note(self):
        steps = publish.steps_of({"steps": [{"step": "opens", "result": "pass", "expected": "x"}]})
        text = publish.report(self.META, steps, "", "success", "1 of 1 steps passed", set(), "u")
        self.assertNotIn("Expected:", text)
        self.assertNotIn("Every push", text)


class PublishMainTest(unittest.TestCase):
    def test_dry_run_without_review_output(self):
        tmp = tempfile.mkdtemp()
        meta = os.path.join(tmp, "meta.json")
        with open(meta, "w") as handle:
            json.dump({"pr": 77, "sha": SHA, "mode": "pr"}, handle)
        result = subprocess.run(
            [sys.executable, os.path.join(HERE, "test-drive-publish.py"), "--meta", meta,
             "--review", os.path.join(tmp, "missing.json"), "--shots", tmp, "--smoke", "success",
             "--repo", "blokadaorg/blokada", "--run-url", "u", "--dry-run"],
            capture_output=True, text=True, check=True)
        self.assertIn("state=error", result.stdout)
        self.assertIn("No result from the test drive", result.stdout)


if __name__ == "__main__":
    unittest.main()
