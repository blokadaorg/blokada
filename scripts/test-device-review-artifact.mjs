#!/usr/bin/env node
// Tests for scripts/device-review-artifact.mjs: node scripts/test-device-review-artifact.mjs
// They run the script the way device-review.yml does, as a separate process.

import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { afterEach, beforeEach, test } from "node:test";
import { fileURLToPath } from "node:url";

const SCRIPT = join(dirname(fileURLToPath(import.meta.url)), "device-review-artifact.mjs");
const KEY = "k".repeat(44);
let root;

function run(args, key) {
  const env = { ...process.env };
  delete env.REVIEW_ARTIFACT_KEY;
  if (key !== undefined) env.REVIEW_ARTIFACT_KEY = key;
  return spawnSync(process.execPath, [SCRIPT, ...args], { cwd: root, env, encoding: "utf8" });
}

beforeEach(() => {
  root = mkdtempSync(join(tmpdir(), "review-artifact-"));
  mkdirSync(join(root, "in/shots"), { recursive: true });
  writeFileSync(join(root, "in/scope.md"), "plain scope text\n");
  writeFileSync(join(root, "in/shots/review-a.jpg"), Buffer.from([0xff, 0xd8, 0, 1, 2]));
});
afterEach(() => rmSync(root, { recursive: true, force: true }));

test("round trip restores every file, and neither the file nor the output shows any", () => {
  const packed = run(["encrypt", "in", "in.enc"], KEY);
  assert.equal(packed.status, 0, packed.stderr);
  const sealed = readFileSync(join(root, "in.enc")).toString("latin1");
  assert.ok(!sealed.includes("plain scope") && !sealed.includes("scope.md"));
  // A pasted secret may end in a newline; it is the same key.
  const opened = run(["decrypt", "in.enc", "out"], `${KEY}\n`);
  assert.equal(opened.status, 0, opened.stderr);
  assert.equal(packed.stdout + packed.stderr + opened.stdout + opened.stderr, "");
  assert.equal(readFileSync(join(root, "out/scope.md"), "utf8"), "plain scope text\n");
  assert.deepEqual(readFileSync(join(root, "out/shots/review-a.jpg")), Buffer.from([0xff, 0xd8, 0, 1, 2]));
});

test("a missing or short key fails, and leaves no file to upload", () => {
  // An earlier attempt's file must not be uploaded in place of this one.
  writeFileSync(join(root, "in.enc"), "stale");
  for (const key of [undefined, "", "  \n", "short"]) {
    const result = run(["encrypt", "in", "in.enc"], key);
    assert.equal(result.status, 1);
    assert.match(result.stderr, /^::error::DEVICE_REVIEW_ARTIFACT_KEY /);
    assert.ok(!existsSync(join(root, "in.enc")));
  }
});

test("a wrong key or a changed byte writes nothing", () => {
  assert.equal(run(["encrypt", "in", "in.enc"], KEY).status, 0);
  assert.equal(run(["decrypt", "in.enc", "out"], "w".repeat(44)).status, 1);
  assert.equal(run(["decrypt", "in.enc", "out"]).status, 1);
  const sealed = readFileSync(join(root, "in.enc"));
  for (const at of [0, 10, 25, 40, sealed.length - 1]) {
    const changed = Buffer.from(sealed);
    changed[at] ^= 1;
    writeFileSync(join(root, "changed.enc"), changed);
    assert.equal(run(["decrypt", "changed.enc", "out"], KEY).status, 1, `byte ${at}`);
  }
  writeFileSync(join(root, "changed.enc"), sealed.subarray(0, 20));
  assert.equal(run(["decrypt", "changed.enc", "out"], KEY).status, 1);
  assert.ok(!existsSync(join(root, "out")));
});

test("a missing folder fails", () => {
  assert.equal(run(["encrypt", "absent", "in.enc"], KEY).status, 1);
  assert.ok(!existsSync(join(root, "in.enc")));
});

test("result copies the agent's structured output and prints none of it", () => {
  const output = { items: [{ pr: 1, result: "pass", summary: "agent text" }] };
  const messages = [{ type: "system" }, { type: "result", subtype: "success", is_error: false, structured_output: output }];
  writeFileSync(join(root, "log.json"), JSON.stringify(messages));
  const result = run(["result", "log.json", "review.json"]);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout + result.stderr, "");
  assert.deepEqual(JSON.parse(readFileSync(join(root, "review.json"), "utf8")), output);
});

test("result without output warns, writes nothing and does not fail the step", () => {
  writeFileSync(join(root, "none.json"), JSON.stringify([{ type: "result", subtype: "error_max_turns" }]));
  // A run that failed can carry output too; it is not a review.
  const failed = { type: "result", subtype: "success", is_error: true, structured_output: { items: [] } };
  writeFileSync(join(root, "failed.json"), JSON.stringify([failed]));
  writeFileSync(join(root, "limit.json"), JSON.stringify([{ ...failed, subtype: "error_max_turns", is_error: false }]));
  writeFileSync(join(root, "broken.json"), "agent text, not JSON");
  for (const log of ["none.json", "failed.json", "limit.json", "broken.json", "absent.json", ""]) {
    const result = run(["result", log, "review.json"]);
    assert.equal(result.status, 0);
    assert.match(result.stderr, /^::warning::/);
    assert.ok(!result.stderr.includes("agent text"));
    assert.ok(!existsSync(join(root, "review.json")));
  }
});
