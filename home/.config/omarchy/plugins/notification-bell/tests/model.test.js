// Run with: node tests/model.test.js
const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")
const vm = require("node:vm")

const source = fs.readFileSync(path.join(__dirname, "..", "Model.js"), "utf8").replace(/^\.pragma library\s*$/m, "")
const Model = {}
vm.runInNewContext(source + "\nObject.assign(exports, { cleanText, parseHistory, missed, parseCleared, MAX_ENTRIES })", { exports: Model })

const entry = (summary, closed_ts, closed_reason, body = "") => ({ key: summary, summary, body, closed_ts, closed_reason })
const plain = value => JSON.parse(JSON.stringify(value))

// Markup-shaped text is flattened to plain words
assert.equal(Model.cleanText('<img src="https://example.invalid/t">Hi <b>there</b>', 80), "Hi there")
assert.equal(Model.cleanText("a &lt;b&gt; &amp;amp; c", 80), "a <b> &amp; c")
assert.equal(Model.cleanText("line one\n\tline two", 80), "line one line two")
assert.equal(Model.cleanText("x".repeat(200), 10), "x".repeat(9) + "…")
assert.equal(Model.cleanText({ toString: () => "nope" }, 10), "")

// Garbage in, nothing out
assert.deepEqual(plain(Model.parseHistory("")), [])
assert.deepEqual(plain(Model.parseHistory("{not json")), [])
assert.deepEqual(plain(Model.parseHistory('{"summary":"not a list"}')), [])
assert.deepEqual(plain(Model.parseHistory(JSON.stringify([null, 3, { summary: "no time" }, entry("", 10, "expired")]))), [])
assert.equal(Model.parseHistory(JSON.stringify(Array.from({ length: 500 }, (_, i) => entry("n" + i, i + 1, "expired")))).length, Model.MAX_ENTRIES)

const history = Model.parseHistory(JSON.stringify([
  entry("Build done", 400, "expired", "All <i>green</i>"),
  entry("Seen it", 390, "dismissed"),
  entry("Clicked it", 380, "activated"),
  entry("Taken back", 370, "closed"),
  entry("During focus", 360, "silenced"),
  entry("Old news", 100, "expired"),
]))

// Only what went by unanswered, newest first
assert.deepEqual(plain(Model.missed(history, 0).map(e => e.summary)), ["Build done", "During focus", "Old news"])
assert.equal(Model.missed(history, 0)[0].body, "All green")

// Clearing hides everything up to that moment, and stays hidden
assert.deepEqual(plain(Model.missed(history, 100).map(e => e.summary)), ["Build done", "During focus"])
assert.deepEqual(plain(Model.missed(history, 400).map(e => e.summary)), [])
assert.deepEqual(Model.missed(history, "junk").length, 3)

assert.equal(Model.parseCleared("1796759920.5\n"), 1796759920.5)
assert.equal(Model.parseCleared(""), 0)
assert.equal(Model.parseCleared("$(reboot)"), 0)
assert.equal(Model.parseCleared("-5"), 0)

console.log("ok")
