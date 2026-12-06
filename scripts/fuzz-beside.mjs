#!/usr/bin/env node
// Tries the commentary beside the text over and over: starts a headless Chrome of its own (a
// throwaway profile, never your everyday browser), opens a running Words of Life, and runs
// scripts/beside-fuzz.js in it batch after batch with a new seed each time. A headless page keeps
// its timers running, unlike a hidden window, so the panel behaves as it does on screen.
//
//   node scripts/fuzz-beside.mjs                         # the QA copy at 127.0.0.1:4391, 3 batches of 15 chapters
//   node scripts/fuzz-beside.mjs --batches 10 --rounds 25 --width 390 --height 844   # a phone-sized window
//
// It only selects verses and opens chapters; nothing is saved. Exit status 1 when a batch finds a problem.
import { spawn } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const option = (name, fallback) => {
  const i = process.argv.indexOf("--" + name);
  return i > 0 ? process.argv[i + 1] : fallback;
};
const port = Number(option("port", 4391));
const batches = Number(option("batches", 3));
const rounds = Number(option("rounds", 15));
const width = Number(option("width", 1440));
const height = Number(option("height", 900));
const firstSeed = Number(option("seed", Date.now() % 100000));
const chromePath = process.env.CHROME || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
const fuzzSource = readFileSync(join(dirname(fileURLToPath(import.meta.url)), "beside-fuzz.js"), "utf8");
const app = `http://127.0.0.1:${port}/`;

const health = await fetch(app + "api/health").then((r) => r.json()).catch(() => null);
if (!health) {
  console.error(`No Words of Life at ${app} (start the QA copy: python3 -m server.app --data-home .local/qa-daily --port ${port})`);
  process.exit(2);
}

const profile = mkdtempSync(join(tmpdir(), "wol-fuzz-"));
const chrome = spawn(
  chromePath,
  [
    "--headless=new",
    "--remote-debugging-port=0",
    `--user-data-dir=${profile}`,
    "--use-mock-keychain",
    "--no-first-run",
    "--no-default-browser-check",
    `--window-size=${width},${height}`,
    app,
  ],
  { stdio: ["ignore", "ignore", "pipe"], detached: true },
);
const stop = () => {
  // Only this throwaway Chrome (its own process group) is stopped.
  try {
    process.kill(-chrome.pid, "SIGTERM");
  } catch {}
  try {
    rmSync(profile, { recursive: true, force: true });
  } catch {}
};
process.on("exit", stop);
process.on("SIGINT", () => process.exit(130));

const devtools = await new Promise((resolve, reject) => {
  let text = "";
  const timer = setTimeout(() => reject(new Error("Chrome didn't start")), 20000);
  chrome.stderr.on("data", (chunk) => {
    text += chunk;
    const m = text.match(/DevTools listening on (ws:\/\/[^\s]+)/);
    if (m) {
      clearTimeout(timer);
      resolve(new URL(m[1]));
    }
  });
});
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let page;
for (let i = 0; i < 50 && !page; i++, await sleep(200)) {
  const list = await fetch(`http://${devtools.host}/json/list`).then((r) => r.json());
  page = list.find((t) => t.type === "page" && t.url.startsWith(app));
}
if (!page) throw new Error("The app's page didn't open");

const socket = new WebSocket(page.webSocketDebuggerUrl);
await new Promise((r, j) => ((socket.onopen = r), (socket.onerror = j)));
let id = 0;
const waiting = new Map();
const consoleErrors = [];
socket.onmessage = (event) => {
  const message = JSON.parse(event.data);
  if (message.id && waiting.has(message.id)) {
    waiting.get(message.id)(message);
    waiting.delete(message.id);
  } else if (message.method === "Runtime.exceptionThrown") {
    consoleErrors.push(message.params.exceptionDetails.exception?.description || message.params.exceptionDetails.text);
  } else if (message.method === "Runtime.consoleAPICalled" && message.params.type === "error") {
    consoleErrors.push(message.params.args.map((a) => a.value ?? a.description).join(" "));
  }
};
const send = (method, params = {}) =>
  new Promise((resolve) => {
    waiting.set(++id, resolve);
    socket.send(JSON.stringify({ id, method, params }));
  });
const evaluate = async (expression) => {
  const r = await send("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true });
  if (r.result?.exceptionDetails) throw new Error(r.result.exceptionDetails.exception?.description || "evaluation failed");
  return r.result?.result?.value;
};

await send("Runtime.enable");
for (let i = 0; i < 100 && !(await evaluate("!!document.querySelector('.reading-scroll .verse')")); i++) await sleep(200);
await evaluate(fuzzSource + "\nwindow.fuzz = fuzz; true");

let failed = false;
const started = Date.now();
for (let b = 0; b < batches; b++) {
  const seed = firstSeed + b * 7919;
  const r = await evaluate(`fuzz(${rounds}, ${seed})`);
  const errors = [...r.errors, ...consoleErrors.splice(0)];
  console.log(`Batch ${b + 1}/${batches} (seed ${seed}): ${r.rounds} chapters, ${r.steps} checks, ${r.problemCount} problems, ${errors.length} errors`);
  for (const p of r.problems) console.log("  PROBLEM " + p);
  for (const e of errors.slice(0, 10)) console.log("  ERROR " + e);
  failed ||= r.problemCount > 0 || errors.length > 0;
}
console.log(`${batches * rounds} chapters in ${Math.round((Date.now() - started) / 1000)} s at ${width}×${height}${failed ? "" : ": all as expected"}`);
socket.close();
process.exit(failed ? 1 : 0);
