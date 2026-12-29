import test from "node:test";
import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

import { cleanOutput, readIds } from "../clean-output.mjs";

test("cleanOutput replaces ids in nested text files and leaves the rest", () => {
  const dir = mkdtempSync(join(tmpdir(), "output-"));
  mkdirSync(join(dir, "junit", "first-attempt"), { recursive: true });
  const xml = join(dir, "junit", "first-attempt", "results.xml");
  const log = join(dir, "server.log");
  const png = join(dir, "shot.png");
  writeFileSync(xml, '["restore_account_id","exampleactiv"] exampleactiv');
  writeFileSync(log, "✓ -restoreAccountId exampleinact");
  writeFileSync(png, "exampleactiv");

  assert.equal(cleanOutput(dir, ["exampleactiv", "exampleinact"]), 2);
  assert.equal(readFileSync(xml, "utf8"), '["restore_account_id","ACCOUNT_ID"] ACCOUNT_ID');
  assert.equal(readFileSync(log, "utf8"), "✓ -restoreAccountId ACCOUNT_ID");
  assert.equal(readFileSync(png, "utf8"), "exampleactiv");
});

test("readIds takes every account id variable and fails without one", () => {
  const env = { BLOKADA_ACTIVE_ACCOUNT_ID: "a", BLOKADA_FAMILY_ACCOUNT_ID: "", BLOKADA_INACTIVE_ACCOUNT_ID: "b", OTHER: "c" };
  assert.deepEqual(readIds(env), ["a", "b"]);
  assert.throws(() => readIds({}), /no BLOKADA_/);
});
