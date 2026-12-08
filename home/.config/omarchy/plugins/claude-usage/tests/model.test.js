// Run with: node tests/model.test.js
const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")
const vm = require("node:vm")

const source = fs.readFileSync(path.join(__dirname, "..", "Model.js"), "utf8").replace(/^\.pragma library\s*$/m, "")
const Model = {}
vm.runInNewContext(source + "\nObject.assign(exports, { clamp, count, fill, cleanText, parseRecord, timeMs, limits, headlineLimit, fullestPercent, displayName, models, modelTotals, parseStats, recordPeriods, localDay, compactTokens, duration, PERIODS, series, bucketDate, seriesPeak, bucketModels, bars })", { exports: Model })

const fmt = (v, d) => (d === undefined ? String(Math.round(v)) : v.toFixed(d))
const strings = JSON.parse(fs.readFileSync(path.join(__dirname, "..", "i18n", "en.json"), "utf8"))
const t = key => (typeof strings[key] === "string" ? strings[key] : key)

const now = Date.parse("2026-11-10T15:00:00Z")

// Display names
assert.equal(Model.displayName("claude-opus-5-5"), "Opus 5.5")
assert.equal(Model.displayName("claude-haiku-5-5"), "Haiku 5.5")
assert.equal(Model.displayName("claude-3-5-sonnet-20241022"), "3.5 Sonnet")
assert.equal(Model.displayName("claude-fable-5-1"), "Fable 5.1")

// Limits: bounded, clamped, and reset windows read zero
const windows = Model.limits({ limits: [
  { label: "Session (5-hour)", percent: 0.42, resetsAt: "2026-11-10T17:20:00Z" },
  { label: "Weekly (7-day)", percent: 1.7, resetsAt: "2026-11-12T17:00:00Z" },
  { label: "Old window", percent: 0.8, resetsAt: "2026-11-10T14:00:00Z" },
  { label: "", percent: 0.5 },
  { label: "No percent" },
  "garbage",
] }, now)
assert.equal(windows.length, 3)
assert.equal(windows[0].percent, 0.42)
assert.equal(windows[1].percent, 1)
assert.equal(windows[2].percent, 0)
assert.equal(windows[2].resetMs, -1)
assert.equal(Model.headlineLimit(windows).label, "Session (5-hour)")
assert.equal(Model.fullestPercent(windows), 1)
assert.equal(Model.limits({ limits: Array.from({ length: 50 }, () => ({ label: "x", percent: 0.1 })) }, now).length, 8)
assert.equal(Model.limits(null, now).length, 0)

// Untrusted text: control characters collapse and length is capped
assert.equal(Model.cleanText("Team\n5x\u0007", 40), "Team 5x")
assert.equal(Model.cleanText("a".repeat(100), 10).length, 10)
assert.equal(Model.cleanText(42, 10), "")

// Models: markup-shaped and oversized ids are dropped, prototype keys ignored
const usage = Model.parseRecord(JSON.stringify({
  "claude-opus-5-5": { inputTokens: 100, outputTokens: 50, cacheCreationInputTokens: 25, cacheReadInputTokens: 825 },
  "claude-sonnet-5-5": 40,
  "claude-haiku-5-5": { inputTokens: 10, outputTokens: "nope", cacheCreationInputTokens: -5, cacheReadInputTokens: 0 },
  "<img src=\"https://example.invalid/tracker\">": { inputTokens: 999999 },
  "<synthetic>": { inputTokens: 5 },
  "__proto__": { inputTokens: 5 },
  ["m".repeat(80)]: { inputTokens: 5 },
}))
const rows = Model.models(usage, { "claude-opus-5-5": 300, "<b>x</b>": 1e9 })
assert.equal(JSON.stringify(rows.map(r => r.name)), JSON.stringify(["Opus 5.5", "Sonnet 5.5", "Haiku 5.5"]))
assert.equal(rows[0].total, 1000)
assert.equal(rows[0].today, 300)
assert.equal(rows[0].split, true)
assert.equal(rows[1].split, false)
assert.equal(rows[2].total, 10)
assert.ok(Math.abs(rows.reduce((s, r) => s + r.share, 0) - 1) < 1e-9)
assert.equal(JSON.stringify(Model.modelTotals(usage)), JSON.stringify({ "claude-opus-5-5": 1000, "claude-sonnet-5-5": 40, "claude-haiku-5-5": 10 }))
assert.equal(Model.models(Object.fromEntries(Array.from({ length: 30 }, (_, i) => ["model-" + i, { inputTokens: i + 1 }])), null).length, 12)
assert.equal(Model.models(null, null).length, 0)

// stats.py output: every period required, counts bounded, oversized text refused
const period = { prompts: 5, sessions: 2, activeDays: 1, tokens: 1234, modelUsage: { "claude-opus-5-5": { inputTokens: 1234 } } }
const statsText = JSON.stringify({ schemaVersion: 1, day: "2026-11-10", today: period, week: period, all: { ...period, prompts: -4, sessions: "x" } })
const stats = Model.parseStats(statsText)
assert.equal(stats.day, "2026-11-10")
assert.equal(stats.week.tokens, 1234)
assert.equal(stats.all.prompts, 0)
assert.equal(stats.all.sessions, 0)
assert.equal(Model.parseStats(JSON.stringify({ schemaVersion: 1, day: "2026-11-10", week: period, all: period })), null)
assert.equal(Model.parseStats(JSON.stringify({ schemaVersion: 2, day: "2026-11-10", today: period, week: period, all: period })), null)
assert.equal(Model.parseStats("x".repeat(2 * 1024 * 1024)), null)

// The record alone: no 7-day prompts, sessions or models, which read unknown
const nowLocal = new Date(2026, 10, 10, 15, 0).getTime()
assert.equal(Model.localDay(nowLocal), "2026-11-10")
const fallback = Model.recordPeriods({
  todayPrompts: 9, todaySessions: 2, todayTotalTokens: 500, todayTokensByModel: { "claude-opus-5-5": 500 },
  totalPrompts: 90, totalSessions: 20, activeDays: 12, modelUsage: { "claude-opus-5-5": { inputTokens: 7000 } },
  recentDays: [{ date: "2026-11-03", messageCount: 999 }, { date: "2026-11-04", messageCount: 100 }, { date: "2026-11-10", messageCount: 500 }],
  activeDates: ["2026-10-01", "2026-11-04", "2026-11-10"],
}, nowLocal)
assert.equal(fallback.today.prompts, 9)
assert.equal(fallback.week.prompts, -1)
assert.equal(fallback.week.tokens, 600)
assert.equal(fallback.week.activeDays, 2)
assert.equal(fallback.week.modelUsage, null)
assert.equal(fallback.all.tokens, 7000)
assert.equal(Model.recordPeriods(null, nowLocal).all.prompts, -1)
assert.equal(JSON.stringify(Model.PERIODS), JSON.stringify(["today", "week", "all"]))

// Graph series: bounded, well-formed starts only, model ids checked
const buckets = Model.series([
  { start: "2026-11-10T14:00", tokens: 40, models: { "claude-opus-5-5": 30, "claude-haiku-5-5": 10, "<img src=x>": 5 } },
  { start: "2026-11-10", tokens: "x", models: null },
  { start: "<b>bad</b>", tokens: 9 },
  { start: "2026-11-10T14:30", tokens: 9 },
  "garbage",
])
assert.equal(buckets.length, 2)
assert.equal(buckets[0].tokens, 40)
assert.equal(buckets[1].tokens, 0)
assert.equal(JSON.stringify(buckets[0].models), JSON.stringify({ "claude-opus-5-5": 30, "claude-haiku-5-5": 10 }))
assert.equal(JSON.stringify(Model.bucketModels(buckets[0]).map(m => m.name)), JSON.stringify(["Opus 5.5", "Haiku 5.5"]))
assert.equal(Model.seriesPeak(buckets), 40)
assert.equal(Model.seriesPeak(null), 0)
assert.equal(Model.series(Array.from({ length: 100 }, () => ({ start: "2026-11-10", tokens: 1 }))).length, 32)
assert.equal(Model.series(null), null)
assert.equal(Model.bucketDate("2026-11-10T14:00").getHours(), 14)
assert.equal(Model.bucketDate("2026-11-10").getDate(), 10)
assert.equal(Model.bucketDate("nope"), null)
const withSeries = Model.parseStats(JSON.stringify({ schemaVersion: 1, day: "2026-11-10", today: period, week: period, all: period,
  series: { today: null, week: [{ start: "2026-11-10", tokens: 5, models: {} }], all: "bad" } }))
assert.equal(withSeries.today.series, null)
assert.equal(withSeries.week.series.length, 1)
assert.equal(withSeries.all.series, null)
assert.equal(fallback.week.series.length, 2)
assert.equal(fallback.week.series[0].start, "2026-11-04")
assert.equal(fallback.today.series, null)

// Bars carry their height as a share of the peak
const barList = Model.bars([{ start: "2026-11-10", tokens: 50, models: {} }, { start: "2026-11-11", tokens: 200, models: {} }, { start: "2026-11-12", tokens: 0, models: {} }])
assert.equal(JSON.stringify(barList.map(b => b.ratio)), JSON.stringify([0.25, 1, 0]))
assert.equal(Model.bars(null), null)
assert.equal(Model.bars([]).length, 0)

// Bad records
assert.equal(Model.parseRecord("not json"), null)
assert.equal(Model.parseRecord("[1,2]"), null)
assert.equal(Model.timeMs("x".repeat(100)), -1)
assert.equal(Model.timeMs(1794320246432), 1794320246432)

// Formatting
assert.equal(Model.compactTokens(145947916, fmt, t), "146M")
assert.equal(Model.compactTokens(2088721837, fmt, t), "2.09B")
assert.equal(Model.compactTokens(12772442, fmt, t), "12.8M")
assert.equal(Model.compactTokens(999, fmt, t), "999")
assert.equal(Model.duration(2 * 3600e3 + 20 * 60e3, fmt, t), "2h 20m")
assert.equal(Model.duration(26 * 3600e3, fmt, t), "1d 2h")
assert.equal(Model.duration(0, fmt, t), "now")
assert.equal(Model.fill("%1 used, resets in %2", "16%", "2h"), "16% used, resets in 2h")

console.log("model tests passed")
