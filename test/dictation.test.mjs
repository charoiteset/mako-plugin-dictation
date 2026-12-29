// node --test test/dictation.test.mjs  Dictation's helper in a made-up home folder, with stand-ins for the models, Mako's command and Groq. The app is the real one, with a spoken file for a microphone.
import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import net from "node:net";
import os from "node:os";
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
// The same with a wake phrase, a second of quiet before it and four after it.
execFileSync("say", ["-v", "Samantha", "-o", path.join(speech, "phrase.wav"), "--data-format=LEI16@16000", "Hello Captain. Please add a dark mode switch to the settings page."]);
const newMac = Number(os.release().split(".")[0]) >= 25;
function quietAround(from, to) {
  const wav = fs.readFileSync(path.join(speech, from)), at = wav.indexOf("data"), sound = wav.subarray(at + 8, at + 8 + wav.readUInt32LE(at + 4));
  const hiss = (seconds) => Buffer.from(Int16Array.from({ length: 16000 * seconds }, (_, i) => (i * 7919) % 7 - 3).buffer), all = Buffer.concat([hiss(1), sound, hiss(4)]);
  const head = Buffer.from("RIFF....WAVEfmt ........................data....", "latin1").subarray(0, 44);
  head.writeUInt32LE(36 + all.length, 4); head.writeUInt32LE(16, 16); head.writeUInt16LE(1, 20); head.writeUInt16LE(1, 22); head.writeUInt32LE(16000, 24); head.writeUInt32LE(32000, 28); head.writeUInt16LE(2, 32); head.writeUInt16LE(16, 34); head.write("data", 36, "latin1"); head.writeUInt32LE(all.length, 40);
  fs.writeFileSync(path.join(speech, to), Buffer.concat([head, all]));
}
quietAround("phrase.wav", "woken.wav");
quietAround("said.wav", "unwoken.wav");

// The helper, and a stand-in for the app to see what it's told.
async function start({ settings = {}, claude = "echo Rewritten.", env = {} } = {}) {
  const home = fs.realpathSync(fs.mkdtempSync("/tmp/md-")), mako = path.join(home, "Library/Application Support/mako"), data = path.join(mako, "plugin-data/dictation"), bin = path.join(home, "bin");
  for (const f of [bin, path.join(data, "bin")]) fs.mkdirSync(f, { recursive: true });
  fs.cpSync(plugin, path.join(mako, "plugins/dictation"), { recursive: true });
  const stub = (file, body) => fs.writeFileSync(file, `#!/bin/sh\n${body}\n`, { mode: 0o755 });
  stub(path.join(bin, "open"), `echo "$*" >> "${home}/opened"`);
  stub(path.join(bin, "claude"), `cat > "${home}/asked"; echo "$*" > "${home}/how"; ${claude}`);
  stub(path.join(data, "bin/mako"), `case "$5" in list_connected_clients) cat "${home}/clients";; list_sessions) cat "${home}/sessions";; session_action) cat > "${home}/sending"; mv "${home}/sending" "${home}/sent"; echo '{}';; get_workspace) cat "${home}/workspace" 2>/dev/null || echo '{}';; open_session) cat > "${home}/beginning"; mv "${home}/beginning" "${home}/begun"; echo '{"id":"fresh"}';; list_nodes) echo '{"nodes":[{"source":"self","agents":[{"name":"shell"},{"name":"claude"}]}]}';; plugin_action) grep -q groq-key && echo '{"copy_text":"gsk_test"}' || echo '{}';; *) echo '{}';; esac`);
  const set = (now) => fs.writeFileSync(path.join(data, "settings.json"), JSON.stringify(now));
  set(settings);
  const all = { ...process.env, HOME: home, PATH: `${bin}:${path.dirname(process.execPath)}:/usr/bin:/bin`, ...env };
  execFileSync("sh", [path.join(mako, "plugins/dictation/helper/listener/build.sh")], { env: all });
  const server = spawn(process.execPath, [path.join(mako, "plugins/dictation/helper/server.mjs")], { env: all, stdio: ["ignore", "inherit", "ignore"] });
  ends.push(() => { server.kill(); fs.rmSync(home, { recursive: true, force: true }); });
  await until(() => fs.existsSync(path.join(data, "s")));
  // Its file is there a moment before the helper answers.
  const dial = () => new Promise((done) => { const s = net.connect(path.join(data, "s")); s.once("connect", () => done(s)).once("error", () => done(null)); });
  const told = [], socket = (await until(dial)).setEncoding("utf8").on("data", (d) => told.push(...d.trim().split("\n").map((l) => JSON.parse(l)))).on("error", () => {});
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
    pick: async (style) => { const from = told.length; h.say({ at: "style", style }); await until(() => told.slice(from).some((t) => t.style === style)); },
  };
  return h;
}

// The real app, with a stand-in for the helper.
async function openApp(recording = "said.wav") {
  const folder = fs.realpathSync(fs.mkdtempSync("/tmp/md-")), said = [], file = path.join(folder, "s");
  let line;
  const server = net.createServer((socket) => { line = socket.setEncoding("utf8").on("data", (d) => said.push(...d.trim().split("\n").map((l) => JSON.parse(l)))).on("error", () => {}); });
  await new Promise((done) => server.listen(file, done));
  fs.cpSync(path.join(plugin, "helper/listener/Dictation.app"), path.join(folder, "Dictation.app"), { recursive: true });
  const program = path.join(folder, "Dictation.app/Contents/MacOS/Dictation");
  for (const p of [program, path.join(folder, "Dictation.app/Contents/Helpers/wake")]) fs.chmodSync(p, 0o755);
  const app = spawn(program, [file, path.join(speech, recording)], { stdio: "ignore" });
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

  // The wake phrase. A chat called "abc" is open in the Mako with pid 7.
  async function awake(options = {}, session = {}) {
    const h = await start({ ...options, settings: { wake: true, wake_phrase: "Hello Captain", wake_pick: false, ...options.settings } });
    fs.writeFileSync(path.join(h.home, "clients"), JSON.stringify({ clients: [{ pid: "7", active_session_id: "abc" }] }));
    fs.writeFileSync(path.join(h.home, "sessions"), JSON.stringify({ sessions: [{ id: "abc", node_id: "n1", state: "running", status: "idle", ...session }] }));
    h.does = (what, after = 0) => until(() => h.told.slice(after).find((t) => t.do === what), 40);
    h.pause = (name = "said.wav") => { const file = path.join(h.home, `p${Math.random()}.wav`); fs.copyFileSync(path.join(speech, name), file); h.say({ at: "paused", file }); return file; };
    h.sent = () => until(() => fs.existsSync(path.join(h.home, "sent"))).then(() => JSON.parse(h.read("sent")));
    h.say({ at: "woken", pid: 7 });
    return h;
  }
  const old = !newMac && "the wake phrase needs macOS 26";

  test("the wake phrase is off until it's turned on, and follows its settings", { skip: old }, async () => {
    const h = await start();
    assert.ok(!("phrase" in h.told[0]));
    h.set({ wake: true });
    await until(() => h.told.some((t) => t.phrase === "Hey Mako"));
    h.set({ wake: true, wake_phrase: " Hello Captain ", wake_plugged_in: true });
    await until(() => h.told.some((t) => t.phrase === "Hello Captain" && t.pluggedIn === true));
    h.set({ wake: false });
    await until(() => h.told.at(-1).do === "keys" && !("phrase" in h.told.at(-1)));
  });
  test("what follows it is sent after a short pause, to the chat that was open, as your own message", { skip: old }, async () => {
    const h = await awake();
    await h.does("take");
    fs.writeFileSync(path.join(h.home, "clients"), JSON.stringify({ clients: [{ pid: "7", active_session_id: "other" }] }));
    const file = h.pause();
    h.say({ at: "rested" });
    await h.does("done");
    const sent = await h.sent();
    assert.equal(sent.session_id, "abc");
    assert.equal(sent.node_id, "n1");
    assert.match(sent.send_prompt.text, /^Please add a dark mode switch to the settings page\.?$/i);
    await h.does("sent");
    assert.ok(!fs.existsSync(file));
    assert.ok(!h.told.some((t) => t.do === "write"));
  });
  test("talking on takes the pause back, and nothing is sent early", { skip: old }, async () => {
    const h = await awake();
    await h.does("take");
    h.pause();
    h.say({ at: "more" });
    h.say({ at: "rested" });
    await wait(2500);
    assert.ok(!h.told.some((t) => t.do === "done") && !fs.existsSync(path.join(h.home, "sent")));
    h.pause();
    h.say({ at: "rested" });
    await h.sent();
  });
  test("a sentence that breaks off waits for the longer pause", { skip: old }, async () => {
    execFileSync("say", ["-v", "Samantha", "-o", path.join(speech, "open.wav"), "--data-format=LEI16@16000", "Please check the login page because"]);
    const h = await awake();
    await h.does("take");
    h.pause("open.wav");
    h.say({ at: "rested" });
    await wait(2500);
    assert.ok(!h.told.some((t) => t.do === "done"));
    h.say({ at: "ended", sure: true });
    assert.match((await h.sent()).send_prompt.text, /login page because/i);
  });
  test("it's rewritten in the style you picked before it's sent", { skip: old }, async () => {
    const h = await awake();
    await h.pick("engineering");
    h.pause();
    h.say({ at: "rested" });
    assert.equal((await h.sent()).send_prompt.text, "Rewritten.");
  });
  test("with another engine the whole recording is written down at the end", { skip: old }, async () => {
    const h = await awake({ settings: { engine: "Groq" }, env: { GROQ_URL: "http://127.0.0.1:9/" } });
    await h.does("take");
    const file = h.pause();
    await until(() => !fs.existsSync(file));
    h.say({ at: "ended", sure: true });
    assert.equal((await h.does("finish")).session, "abc");
    h.file = path.join(h.home, "all.wav");
    fs.copyFileSync(path.join(speech, "said.wav"), h.file);
    h.say({ at: "recorded", file: h.file, session: "abc" });
    assert.match((await h.sent()).send_prompt.text, /dark mode/i);
  });
  test("it isn't sent when it's unclear, when the agent is asking you something, or when its chat is gone", { skip: old }, async () => {
    const unclear = await awake();
    await unclear.does("take");
    unclear.say({ at: "ended", sure: false });
    assert.equal((await unclear.does("finish")).session, "");
    for (const [session, why] of [[{ status: "waiting" }, /asking you/], [{ approval: { id: "1" } }, /asking you/], [{ id: "gone" }, /closed/]]) {
      const h = await awake({}, session);
      h.pause();
      h.say({ at: "rested" });
      const { text, note, copy } = await h.does("write");
      assert.match(text, /dark mode/i);
      assert.match(note, why);
      assert.equal(copy, true, "it isn't typed into whichever chat is open by now");
      assert.ok(!fs.existsSync(path.join(h.home, "sent")));
    }
  });
  // Three chats, with "abc" open, and a stand-in for the model that gives this answer.
  async function choosing(answer, { open = "abc", space = "", workspace, ...settings } = {}) {
    const h = await start({ settings: { wake: true, wake_phrase: "Hello Captain", ...settings }, claude: answer });
    const chat = (id, name, title, more) => ({ id, node_id: "n1", agent: "claude", state: "running", status: "idle", name, title, project: h.home, ...more });
    fs.writeFileSync(path.join(h.home, "clients"), JSON.stringify({ clients: [{ pid: "7", active_session_id: open, active_space: space, node_id: "n1" }] }));
    if (workspace) fs.writeFileSync(path.join(h.home, "workspace"), JSON.stringify({ state: workspace(h.home) }));
    fs.writeFileSync(path.join(h.home, "sessions"), JSON.stringify({ sessions: [chat("abc", "Release notes", "Write the notes"), chat("old", "Dark mode", "", { state: "stopped" }), chat("sh", "Terminal", "", { agent: "shell" }), chat("lim", "Usage limits", "Why the limit is reached")] }));
    h.has = (name) => fs.existsSync(path.join(h.home, name));
    h.say({ at: "woken", pid: 7 });
    await until(() => h.told.some((t) => t.do === "take"));
    const file = path.join(h.home, "p.wav");
    fs.copyFileSync(path.join(speech, "said.wav"), file);
    h.say({ at: "paused", file });
    h.say({ at: "rested" });
    h.end = await until(() => h.told.find((t) => ["sent", "write"].includes(t.do)), 40);
    return h;
  }
  test("it goes to the chat it's about, and says which", { skip: old }, async () => {
    const h = await choosing("echo 2");
    assert.equal(JSON.parse(h.read("sent")).session_id, "lim");
    assert.equal(h.end.text, "Sent to Usage limits");
    const asked = h.read("asked");
    assert.match(asked, /1\. Release notes \/ Write the notes .*\(open now\)\n2\. Usage limits \/ Why the limit is reached/);
    assert.match(asked, /dark mode switch/i);
    assert.ok(!/Terminal|3\./.test(asked), "only agents that are running");
    assert.ok(!asked.includes(path.dirname(h.home) + "/"), "a folder's name, and not where it is");
    assert.match(h.read("how"), /haiku/);
  });
  test("if none fits, a new chat starts with it, also when no chat is open", { skip: old }, async () => {
    for (const [answer, open] of [["echo new", "abc"], ["echo 'new 2'", ""]]) {
      const h = await choosing(answer, { open }), begun = JSON.parse(h.read("begun"));
      assert.equal(begun.agent, "claude");
      assert.equal(begun.project, h.home);
      assert.match(begun.prompt, /dark mode switch/i);
      assert.equal(h.end.text, "Started a new chat");
      assert.ok(!h.has("sent"));
    }
  });
  const on = { wall_time: "2" }, off = { wall_time: "3" }, set = (...keys) => Object.fromEntries(keys.map((k) => [k, { added_at: on }]));
  test("a chat is in the space that Mako's window has it in", async () => {
    const { spacesOf } = await import("..//helper/spaces.mjs");
    const space = (id, rank, more) => ({ id, created_at: on, name: { value: id }, rank: { value: rank }, ...more });
    const chats = [
      { id: "a", node_id: "n1", project: "/w/game/ui" }, { id: "b", node_id: "n1", project: "/w/other", remote: "github.com/Sam/App" }, { id: "c", node_id: "n1", project: "/w/work", remote: "github.com/acme/x", owner: "github.com/Acme" },
      { id: "d", node_id: "n1", project: "/w/loose" }, { id: "e", node_id: "n1", project: "/w/game", parent_session_id: "f" }, { id: "f", node_id: "n1", project: "/w/loose" }, { id: "g", node_id: "n2", project: "/w/game" }, { id: "h", node_id: "n1", project: "/w/gamepad" },
    ];
    const { spaceOf, foldersOf } = spacesOf({
      spaces: { gone: space("Gone", "a", { deleted_at: off, projects: set("p1") }), hub: space("Hub", "b", { projects: { p1: { added_at: on, removed_at: off } } }), games: space("Games", "c", { projects: set("p1", "repo:github.com/sam/app") }), work: space("Work", "d", { owners: set("github.com/acme"), sessions: set("n1\0f") }) },
      projects: { p1: { id: "p1", created_at: on, roots: { r: { id: "r", created_at: on, locations: set("n1\0/w/game") } } }, app: { id: "repo:github.com/sam/app", created_at: on, roots: { r: { id: "r", created_at: on, remote: { value: "github.com/sam/app" } } } } },
    }, chats);
    assert.deepEqual(chats.map(spaceOf), ["Games", "Games", "Work", "Hub", "Work", "Work", "Hub", "Hub"]);
    assert.deepEqual(foldersOf("Games", "n1"), ["/w/game"]);
    assert.equal(spacesOf().spaceOf(chats[0]), "");
  });
  test("it knows the space you're in, and a new chat starts there", { skip: old }, async () => {
    const workspace = (home) => ({ spaces: { a: { id: "a", created_at: on, name: { value: "Hub" }, rank: { value: "a" } }, b: { id: "b", created_at: on, name: { value: "Games" }, rank: { value: "b" }, projects: set(`n1\0${home}/game`) } } });
    const h = await choosing("echo new", { open: "", space: "Games", workspace: (home) => { fs.mkdirSync(path.join(home, "game")); return workspace(home); } });
    assert.match(h.read("asked"), /^Their space: Games\n/);
    assert.match(h.read("asked"), /1\. Release notes .*\(space: Hub, folder/);
    assert.equal(JSON.parse(h.read("begun")).project, path.join(h.home, "game"));
  });
  test("if it can't tell, it goes to the chat that was open", { skip: old }, async () => {
    for (const answer of ["echo 9", "echo 'Chat 2 looks right'", "exit 1"]) {
      const h = await choosing(answer);
      assert.equal(JSON.parse(h.read("sent")).session_id, "abc");
      assert.equal(h.end.text, "");
    }
  });
  test("without an open chat it says so, and a cancelled one is forgotten", { skip: old }, async () => {
    const h = await awake();
    await h.does("take");
    h.say({ at: "idle" });
    h.pause();
    h.say({ at: "ended", sure: true });
    await wait(1500);
    assert.ok(!fs.existsSync(path.join(h.home, "sent")));
    fs.writeFileSync(path.join(h.home, "clients"), JSON.stringify({ clients: [{ pid: "7", active_session_id: "" }] }));
    h.say({ at: "woken", pid: 7 });
    assert.match((await h.does("drop")).text, /Open a chat/);
  });
  test("the app: it hears the phrase, records what follows without it, and only then", { skip: old }, async () => {
    const [{ said, tell, heard }, other] = await Promise.all([openApp("woken.wav"), openApp("unwoken.wav")]);
    for (const a of [{ tell }, other]) a.tell({ do: "keys", shortcut: "Off", fn: false, phrase: "Hello Captain" });
    await heard("woken");
    tell({ do: "take" });
    const { file } = await heard("paused");
    assert.ok(fs.statSync(file).size > 10000);
    await heard("rested");
    await heard("ended");
    tell({ do: "finish", session: "abc" });
    const recorded = await heard("recorded");
    assert.equal(recorded.session, "abc");
    const text = execFileSync(path.join(plugin, "helper/listener/Dictation.app/Contents/Helpers/apple-speech"), [recorded.file], { encoding: "utf8" });
    assert.match(text, /^\W*please add a dark mode/i);
    fs.rmSync(path.dirname(recorded.file), { recursive: true, force: true });
    assert.ok(!other.said.some((s) => s.at === "woken"));
  });
  test("the app and the helper together: said, and sent by itself", { skip: old }, async () => {
    const h = await awake(), program = path.join(h.data, "Dictation for Mako.app/Contents/MacOS/Dictation");
    h.set({ wake: true, wake_phrase: "Hello Captain" });
    const clients = path.join(h.home, "clients");
    fs.writeFileSync(clients, JSON.stringify({ clients: [{ pid: "0", active_session_id: "abc" }] }));
    const app = spawn(program, [path.join(h.data, "s"), path.join(speech, "woken.wav")], { stdio: "ignore" });
    ends.push(() => app.kill());
    const { session_id: id, send_prompt: { text } } = await until(() => fs.existsSync(path.join(h.home, "sent")), 30).then(() => JSON.parse(h.read("sent")));
    assert.equal(id, "abc");
    assert.match(text, /^please add a dark mode switch to the settings page\.?$/i);
  });

  test("it has no panel", () => assert.doesNotMatch(fs.readFileSync(path.join(plugin, "plugin.toml"), "utf8"), /contributes\.block/));
});
