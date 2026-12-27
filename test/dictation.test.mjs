// node --test test/dictation.test.mjs  Dictation's helper in a made-up home folder, with stand-ins for the models, Mako's command and Groq. The app is the real one, with a spoken file for a microphone.
import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import net from "node:net";
import path from "node:path";
import { after, describe, it as test } from "node:test";

const plugin = path.join(import.meta.dirname, "../");
const ends = [];
after(() => ends.forEach((end) => end()));
const wait = (ms) => new Promise((done) => setTimeout(done, ms));
async function until(what, seconds = 15) {
  for (let i = 0; i < seconds * 20; i++) { const found = await what(); if (found) return found; await wait(50); }
  assert.fail(`never: ${what}`);
}
const speech = fs.mkdtempSync("/tmp/md-speech-");
ends.push(() => fs.rmSync(speech, { recursive: true, force: true }));
execFileSync("say", ["-v", "Samantha", "-o", path.join(speech, "said.wav"), "--data-format=LEI16@16000", "Please add a dark mode switch to the settings page."]);

// The helper, and a stand-in for the app to see what it's told.
async function start({ settings = {}, claude = "echo Rewritten.", env = {} } = {}) {
  const home = fs.realpathSync(fs.mkdtempSync("/tmp/md-")), mako = path.join(home, "Library/Application Support/mako"), data = path.join(mako, "plugin-data/dictation"), bin = path.join(home, "bin");
  for (const f of [bin, path.join(data, "bin")]) fs.mkdirSync(f, { recursive: true });
  fs.cpSync(plugin, path.join(mako, "plugins/dictation"), { recursive: true });
  const stub = (file, body) => fs.writeFileSync(file, `#!/bin/sh\n${body}\n`, { mode: 0o755 });
  stub(path.join(bin, "open"), `echo "$*" >> "${home}/opened"`);
  stub(path.join(bin, "claude"), `cat > "${home}/asked"; echo "$*" > "${home}/how"; ${claude}`);
  stub(path.join(data, "bin/mako"), `[ "$3" = list_connected_clients ] && { cat "${home}/clients"; exit; }\ngrep -q groq-key && echo '{"copy_text":"gsk_test"}' || echo '{}'`);
  const set = (now) => fs.writeFileSync(path.join(data, "settings.json"), JSON.stringify(now));
  set(settings);
  const all = { ...process.env, HOME: home, PATH: `${bin}:${path.dirname(process.execPath)}:/usr/bin:/bin`, ...env };
  execFileSync("sh", [path.join(mako, "plugins/dictation/helper/listener/build.sh")], { env: all });
  const server = spawn(process.execPath, [path.join(mako, "plugins/dictation/helper/server.mjs")], { env: all, stdio: ["ignore", "inherit", "ignore"] });
  ends.push(() => { server.kill(); fs.rmSync(home, { recursive: true, force: true }); });
  await until(() => fs.existsSync(path.join(data, "s")));
  const told = [], socket = net.connect(path.join(data, "s")).setEncoding("utf8").on("data", (d) => told.push(...d.trim().split("\n").map((l) => JSON.parse(l)))).on("error", () => {});
  ends.push(() => socket.destroy());
  await until(() => told.length > 1);
  let count = 0;
  const h = {
    home, mako, data, set, told, socket,
    read: (name) => fs.readFileSync(path.join(home, name), "utf8"),
    say: (what) => socket.write(`${JSON.stringify(what)}\n`),
    next: async (what) => { const from = told.length; await what(); return until(() => told.slice(from).find((t) => ["write", "say"].includes(t.do)), 40); },
    record: () => { h.file = path.join(home, `${count++}.wav`); fs.copyFileSync(path.join(speech, "said.wav"), h.file); return h.next(() => h.say({ at: "recorded", file: h.file })); },
    page: async (clients) => { fs.writeFileSync(path.join(home, "clients"), clients); const from = told.length; h.say({ at: "look", pid: 7 }); return (await until(() => told.slice(from).find((x) => x.do === "page"))).chat; },
    pick: async (style) => { h.say({ at: "style", style }); await until(() => told.at(-1).style === style); },
  };
  return h;
}

// The real app, with a stand-in for the helper.
async function openApp() {
  const folder = fs.realpathSync(fs.mkdtempSync("/tmp/md-")), said = [], file = path.join(folder, "s");
  let line;
  const server = net.createServer((socket) => { line = socket.setEncoding("utf8").on("data", (d) => said.push(...d.trim().split("\n").map((l) => JSON.parse(l)))).on("error", () => {}); });
  await new Promise((done) => server.listen(file, done));
  fs.cpSync(path.join(plugin, "helper/listener/Dictation.app"), path.join(folder, "Dictation.app"), { recursive: true });
  const program = path.join(folder, "Dictation.app/Contents/MacOS/Dictation");
  fs.chmodSync(program, 0o755);
  const app = spawn(program, [file, path.join(speech, "said.wav")], { stdio: "ignore" });
  ends.push(() => { app.kill(); server.close(); fs.rmSync(folder, { recursive: true, force: true }); });
  await until(() => said.some((s) => s.at === "open"));
  return { app, said, tell: (what) => line.write(`${JSON.stringify(what)}\n`), heard: (at) => until(() => said.find((s) => s.at === at)), line };
}

describe("dictation", { concurrency: 4 }, () => {
  test("the app: a press records, another stops, and the words come back to it", async () => {
    const { app, tell, heard, line } = await openApp();
    tell({ do: "press" });
    await heard("recording");
    tell({ do: "press" });
    const { file } = await heard("recorded");
    assert.ok(fs.statSync(file).size > 10000);
    fs.rmSync(file);
    tell({ do: "write", text: "Hello." });
    await heard("copied");
    line.destroy();
    await until(() => app.exitCode !== null || app.signalCode !== null); // it goes with the helper
  });
  test("the app: cancel throws the recording away", async () => {
    const { said, tell, heard } = await openApp();
    tell({ do: "press" });
    await heard("recording");
    tell({ do: "cancel" });
    await heard("idle");
    assert.ok(!said.some((s) => s.at === "recorded"));
  });
  test("macOS writes down what was said, as spoken, and nothing is kept", async () => {
    const h = await start(), got = await h.record();
    assert.equal(got.do, "write");
    assert.match(got.text, /^Please add a dark mode switch to the settings page\.?$/i);
    assert.equal(got.note, "");
    await until(() => !fs.existsSync(h.file));
    for (const f of fs.readdirSync(h.data, { recursive: true })) if (/json$/.test(f)) assert.doesNotMatch(fs.readFileSync(path.join(h.data, f), "utf8"), /dark mode/i);
  });
  test("a style rewrites the words without tools, and is remembered", async () => {
    const h = await start();
    await h.pick("engineering");
    assert.deepEqual(await h.record(), { do: "write", text: "Rewritten.", note: "" });
    assert.match(h.read("asked"), /<dictation>\nPlease add a dark mode switch/i);
    assert.match(h.read("how"), /--model sonnet .*--tools  .*You edit dictated speech/s);
    assert.deepEqual(JSON.parse(fs.readFileSync(path.join(h.data, "kept.json"), "utf8")), { style: "engineering", signature: "" });
  });
  test("a rewrite that fails leaves what was said", async () => {
    const h = await start({ claude: "echo no >&2; exit 1" });
    await h.pick("debug");
    const { text, note } = await h.record();
    assert.match(text, /dark mode/i);
    assert.match(note, /Rewriting failed/);
  });
  test("your signature is written in its box, and kept when you pick another style", async () => {
    const h = await start();
    h.say({ at: "style", style: "signature", signature: "Like a pirate. $& stays." });
    await until(() => h.told.at(-1).signature);
    await h.pick("debug");
    await h.pick("signature");
    assert.equal(h.told.at(-1).signature, "Like a pirate. $& stays.");
    await h.record();
    assert.match(h.read("how"), /Like a pirate\. \$& stays\./);
  });
  test("Groq gets the key from Mako, and this Mac takes over when it fails", async () => {
    let bad = false, key;
    const groq = http.createServer((req, res) => { key = req.headers.authorization; req.resume().on("end", () => { res.statusCode = bad ? 401 : 200; res.end(JSON.stringify(bad ? { error: { message: "Invalid key" } } : { text: "From Groq." })); }); });
    await new Promise((done) => groq.listen(0, "127.0.0.1", done));
    ends.push(() => groq.close());
    const h = await start({ settings: { engine: "Groq" }, env: { GROQ_URL: `http://127.0.0.1:${groq.address().port}/` } });
    assert.equal((await h.record()).text, "From Groq.");
    assert.equal(key, "Bearer gsk_test");
    bad = true;
    const { text, note } = await h.record();
    assert.match(text, /dark mode/i);
    assert.match(note, /Groq failed/);
    for (const f of fs.readdirSync(h.data, { recursive: true })) if (/json$/.test(f)) assert.doesNotMatch(fs.readFileSync(path.join(h.data, f), "utf8"), /gsk_test/);
  });
  test("choosing Whisper downloads it, and macOS writes until it's here", async () => {
    const h = await start();
    h.set({ engine: "Whisper" });
    await until(() => h.told.some((t) => t.do === "say" && /brew\.sh/.test(t.text)));
    fs.copyFileSync(path.join(speech, "said.wav"), path.join(h.home, "w.wav"));
    h.say({ at: "recorded", file: path.join(h.home, "w.wav") });
    const { text, note } = await until(() => h.told.find((t) => t.do === "write"), 40);
    assert.match(text, /dark mode/i);
    assert.match(note, /Whisper isn't ready/);
  });
  test("the shortcut follows the settings, and turning the plugin off closes the app", async () => {
    const h = await start();
    assert.deepEqual(h.told[0], { do: "keys", shortcut: "Shift+Command+Space", fn: true });
    h.set({ shortcut: "Control+Option+D" });
    await until(() => h.told.some((t) => t.shortcut === "Control+Option+D"));
    h.set({ fn: false });
    await until(() => h.told.some((t) => t.do === "keys" && t.fn === false));
    fs.writeFileSync(path.join(h.mako, "plugin-data/grants.json"), JSON.stringify({ dictation: { disabled: true } }));
    await until(() => h.socket.destroyed);
    fs.rmSync(path.join(h.home, "opened"), { force: true });
    await wait(6500);
    assert.ok(!fs.existsSync(path.join(h.home, "opened")));
  });
  test("the microphone is there while a chat is open, and not on other pages", async () => {
    const h = await start();
    const open = (id) => JSON.stringify({ clients: [{ pid: "3", active_session_id: "other" }, { pid: "7", active_session_id: id }] });
    assert.equal(await h.page(open("abc")), true);
    assert.equal(await h.page(open("")), false);
    assert.equal(await h.page("not an answer"), true, "Mako doesn't say, so it stays");
  });

  test("fn dictates while it's held or after two presses, and macOS gets its own use of it back", () => {
    const work = fs.mkdtempSync("/tmp/md-fn-");
    ends.push(() => fs.rmSync(work, { recursive: true, force: true }));
    const source = fs.readFileSync(path.join(plugin, "helper/listener/listener.swift"), "utf8");
    const part = source.slice(source.indexOf("// MARK: - The fn key"), source.indexOf("/// Looks at fn while"));
    assert.match(part, /struct FnKey[^]*struct FnAction/);
    fs.writeFileSync(path.join(work, "main.swift"), `import Foundation
${part}
// d: fn down, u: up, x: fn with another key, o: another key alone. Each lasts so many milliseconds, looked at 60 times a second.
func play(_ steps: [(String, Double)]) -> String {
    var key = FnKey(), time = 100.0, acts: [String] = []
    for (what, ms) in steps + [("u", 20)] {
        let end = time + ms / 1000
        repeat { if let act = key.see(fn: what == "d" || what == "x", other: what == "x" || what == "o", at: time) { acts.append("\\(act)") }; time += 1.0 / 60 } while time < end
    }
    return acts.joined(separator: " ")
}
func check(_ name: String, _ got: String, _ want: String) { if got != want { print("\\(name): \\(got), not \\(want)"); exit(1) } }
check("a tap", play([("d", 80), ("u", 500)]), "")
check("two presses", play([("d", 80), ("u", 120), ("d", 400)]), "toggle")
check("two presses twice", play([("d", 80), ("u", 120), ("d", 80), ("u", 2000), ("d", 80), ("u", 120), ("d", 80)]), "toggle toggle")
check("three presses", play([("d", 80), ("u", 100), ("d", 80), ("u", 100), ("d", 80)]), "toggle")
check("two taps apart", play([("d", 80), ("u", 600), ("d", 80)]), "")
check("a hold", play([("d", 3000)]), "hold release")
check("a tap after a hold", play([("d", 800), ("u", 100), ("d", 80)]), "hold release")
check("a stray key in a hold", play([("d", 500), ("x", 100), ("d", 500)]), "hold release")
check("fn+delete", play([("d", 80), ("x", 80), ("d", 600)]), "")
check("fn+delete twice", play([("d", 50), ("x", 50), ("d", 30), ("u", 100), ("d", 50), ("x", 50)]), "")
check("a key between two taps", play([("d", 80), ("o", 50), ("u", 50), ("d", 80)]), "")
check("command before fn", play([("o", 100), ("x", 600)]), "")
var now: Int32 = 1
let name = "md-fn-test-\\(getpid())", kept = UserDefaults(suiteName: name)!
let action = FnAction(get: { now }, set: { now = $0 }, kept: kept)
action.putBack(); check("nothing to put back", "\\(now)", "1")
action.putOff(); action.putOff(); check("put off", "\\(now)", "0")
action.putBack(); check("put back", "\\(now)", "1")
action.putOff(); now = 2; action.putBack(); check("one chosen since", "\\(now)", "2")
now = 0; action.putOff(); action.putBack(); check("the user's own nothing", "\\(now)", "0")
kept.removePersistentDomain(forName: name)
print("ok")
`);
    execFileSync("swiftc", ["-swift-version", "5", path.join(work, "main.swift"), "-o", path.join(work, "fn")], { stdio: "pipe" });
    assert.equal(execFileSync(path.join(work, "fn"), { encoding: "utf8" }).trim(), "ok");
  });

  test("it has no panel", () => assert.doesNotMatch(fs.readFileSync(path.join(plugin, "plugin.toml"), "utf8"), /contributes\.block/));
});
