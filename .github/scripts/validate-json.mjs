import { readFile, readdir } from "node:fs/promises";
import path from "node:path";

// Usage: node validate-json.mjs <dir> [dir...]
const roots = process.argv.slice(2);

async function collect(dir) {
  let entries;
  try {
    entries = await readdir(dir, { withFileTypes: true });
  } catch (error) {
    if (error.code === "ENOENT") return [];
    throw error;
  }
  const files = [];
  for (const entry of entries) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      if (entry.name === "node_modules") continue;
      files.push(...(await collect(full)));
    } else if (entry.name.endsWith(".json")) {
      files.push(full);
    }
  }
  return files;
}

let checked = 0;
let invalid = 0;

for (const root of roots) {
  for (const file of await collect(root)) {
    checked++;
    try {
      // PowerShell reads past a byte order mark, JSON.parse does not
      JSON.parse((await readFile(file, "utf8")).replace(/^\uFEFF/, ""));
    } catch (error) {
      invalid++;
      // Annotate the PR diff via a GitHub Actions error command.
      console.log(`::error file=${file.split(path.sep).join("/")}::${error.message.replace(/\r?\n/g, " ")}`);
    }
  }
}

console.log(`Checked ${checked} JSON file(s), ${invalid} invalid.`);
process.exit(invalid > 0 ? 1 : 0);
