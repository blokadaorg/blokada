#!/usr/bin/env node

// Replace the run's account ids in the text files under automation/appium/output
// before CI uploads them. Reads the ids from every BLOKADA_*ACCOUNT_ID variable.

import { readFileSync, readdirSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const PLACEHOLDER = "ACCOUNT_ID";
const BINARY = /\.(png|jpe?g|mp4|zip)$/i;

export function readIds(env) {
  const ids = Object.entries(env)
    .filter(([name, value]) => /^BLOKADA_\w*ACCOUNT_ID$/.test(name) && value?.trim())
    .map(([, value]) => value.trim());
  if (ids.length === 0) throw new Error("no BLOKADA_*ACCOUNT_ID is set");
  return ids;
}

export function cleanOutput(dir, ids) {
  let changed = 0;
  for (const entry of readdirSync(dir, { recursive: true, withFileTypes: true })) {
    if (!entry.isFile() || BINARY.test(entry.name)) continue;
    const file = join(entry.parentPath, entry.name);
    // latin1 keeps every byte as it was, whatever the file's encoding.
    const before = readFileSync(file, "latin1");
    const after = ids.reduce((text, id) => text.replaceAll(id, PLACEHOLDER), before);
    if (after === before) continue;
    writeFileSync(file, after, "latin1");
    changed += 1;
  }
  return changed;
}

const scriptPath = fileURLToPath(import.meta.url);
if (process.argv[1] && resolve(process.argv[1]) === scriptPath) {
  const dir = process.argv[2] ?? resolve(dirname(scriptPath), "..", "..", "output");
  console.log(`clean-output: ${cleanOutput(dir, readIds(process.env))} file(s) changed`);
}
