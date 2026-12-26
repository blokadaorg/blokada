#!/usr/bin/env node

// Packs what the jobs of .github/workflows/device-review.yml hand each other.
// The files travel encrypted, and nothing here prints their content.
//
//   device-review-artifact.mjs encrypt DIR FILE   DIR as an encrypted archive
//   device-review-artifact.mjs decrypt FILE DIR   the reverse; checks before it writes
//   device-review-artifact.mjs result LOG FILE    the agent's structured output from the
//                                                 execution log of a successful run
//
// encrypt and decrypt read the key from REVIEW_ARTIFACT_KEY, never from an
// argument. Node's own crypto, because the macOS and Ubuntu runners both have
// Node, while their openssl command lines differ and neither authenticates.

import { spawnSync } from "node:child_process";
import { createCipheriv, createDecipheriv, randomBytes, scryptSync } from "node:crypto";
import { mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";

// File layout: magic, scrypt salt, GCM nonce, GCM tag, ciphertext of a tar.gz.
const MAGIC = Buffer.from("BDR1");
const SALT = 16;
const NONCE = 12;
const TAG = 16;
const HEADER = MAGIC.length + SALT + NONCE + TAG;
// The key is all that protects the file, so a short one is refused.
const MIN_KEY = 32;
const MAX_ARCHIVE = 1024 ** 3;

function readKey() {
  const key = (process.env.REVIEW_ARTIFACT_KEY ?? "").trim();
  delete process.env.REVIEW_ARTIFACT_KEY; // tar has no use for it
  if (key.length < MIN_KEY) {
    throw new Error(`DEVICE_REVIEW_ARTIFACT_KEY is ${key ? `shorter than ${MIN_KEY} characters` : "not set"}`);
  }
  return key;
}

function derive(key, salt) {
  return scryptSync(key, salt, 32, { N: 2 ** 15, r: 8, p: 1, maxmem: 64 * 1024 ** 2 });
}

function tar(args, input) {
  // COPYFILE_DISABLE keeps macOS from adding ._ files.
  const env = { ...process.env, COPYFILE_DISABLE: "1" };
  const { status, stdout, error } = spawnSync("tar", args, { input, env, maxBuffer: MAX_ARCHIVE });
  if (error || status !== 0) throw new Error(`tar failed (${error?.code ?? status})`);
  return stdout;
}

function encrypt(dir, file) {
  // First, so a failure below cannot leave an earlier file to be uploaded.
  rmSync(file, { force: true });
  const key = readKey();
  const salt = randomBytes(SALT);
  const nonce = randomBytes(NONCE);
  const cipher = createCipheriv("aes-256-gcm", derive(key, salt), nonce);
  const body = Buffer.concat([cipher.update(tar(["-czf", "-", "-C", dir, "."])), cipher.final()]);
  writeFileSync(file, Buffer.concat([MAGIC, salt, nonce, cipher.getAuthTag(), body]));
}

function decrypt(file, dir) {
  const key = readKey();
  const data = readFileSync(file);
  if (data.length < HEADER || !data.subarray(0, MAGIC.length).equals(MAGIC)) {
    throw new Error(`${file} is not a device review archive`);
  }
  let at = MAGIC.length;
  const take = (length) => data.subarray(at, (at += length));
  const salt = take(SALT);
  const nonce = take(NONCE);
  const decipher = createDecipheriv("aes-256-gcm", derive(key, salt), nonce, { authTagLength: TAG });
  decipher.setAuthTag(take(TAG));
  let archive;
  try {
    archive = Buffer.concat([decipher.update(data.subarray(at)), decipher.final()]);
  } catch {
    throw new Error(`${file} does not open: wrong key or damaged file`);
  }
  mkdirSync(dir, { recursive: true });
  tar(["-xzf", "-", "-C", dir], archive);
}

function result(log, file) {
  let output;
  try {
    const messages = JSON.parse(readFileSync(log, "utf8"));
    const last = messages.findLast((message) => message.type === "result");
    // A failed run can carry output too, and must not count as a review.
    if (last?.subtype === "success" && !last.is_error) output = last.structured_output;
  } catch {
    // The parse error would quote the log. The publish job reports the gap.
  }
  if (output === undefined) {
    process.stderr.write("::warning::the review agent left no usable output\n");
    return;
  }
  writeFileSync(file, JSON.stringify(output));
}

const [command, from, to] = process.argv.slice(2);
const commands = { encrypt, decrypt, result };
try {
  if (!Object.hasOwn(commands, command) || to === undefined) {
    throw new Error("usage: device-review-artifact.mjs encrypt|decrypt|result FROM TO");
  }
  commands[command](from, to);
} catch (error) {
  process.stderr.write(`::error::${error.message}\n`);
  process.exitCode = 1;
}
