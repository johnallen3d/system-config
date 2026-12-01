// agent-log: append one session summary to today's daily-note Agent Log.
// Claude Code and agy call this via shell; Pi uses the extension in index.ts.
import { mkdir, writeFile } from "node:fs/promises";
import { dirname } from "node:path";

import { buildBullet, entryFromParts, logTags, readDailyNote, upsertLogEntries, withDailyNoteLock } from "./index.ts";

async function readSummaryArg(): Promise<string> {
  const args = process.argv.slice(2);
  if (args.length === 1 && args[0] === "--stdin") {
    const chunks: Buffer[] = [];
    for await (const chunk of process.stdin) {
      chunks.push(typeof chunk === "string" ? Buffer.from(chunk) : chunk);
    }
    return Buffer.concat(chunks).toString("utf8");
  }
  return args.join(" ");
}

const entry = entryFromParts(await readSummaryArg());
if (!entry) {
  console.error('Usage: agent-log "<one short outcome summary>"');
  process.exit(2);
}

const bullet = buildBullet(entry, logTags(process.env["AGENT_LOG_HARNESS"]?.trim() || "claude"));
const outcome = await withDailyNoteLock(async () => {
  const note = await readDailyNote(new Date(entry.endedAtMs));
  if (!note) return "no-vault" as const;
  const { content, changed } = upsertLogEntries(note.text, [bullet]);
  if (changed) {
    await mkdir(dirname(note.path), { recursive: true });
    await writeFile(note.path, content, "utf8");
  }
  return changed ? ("logged" as const) : ("unchanged" as const);
});

if (outcome === "no-vault") {
  // Hosts without a vault have nowhere to log; don't make the agent retry.
  console.log("agent-log: no Obsidian vault configured (set PI_SESSION_CAPTURE_VAULT_PATH); nothing logged.");
  process.exit(0);
}
console.log(outcome === "logged" ? `Logged: ${bullet}` : `Already logged: ${bullet}`);
