.pragma library

// Reads the Claude record that omarchy-agent-usage-update writes. The record
// holds model ids from transcripts and text from Anthropic's endpoint, so
// everything is bounded and checked here before the panel shows any of it.

var MAX_LIMITS = 8
var MAX_MODELS = 12
var MAX_LABEL = 48
var MAX_TEXT = 200
var MODEL_ID = /^[A-Za-z0-9][A-Za-z0-9._:@\/-]{0,63}$/

function clamp(value, lo, hi) {
  return Math.max(lo, Math.min(hi, value))
}

function count(value) {
  var n = Number(value)
  return isFinite(n) && n > 0 ? Math.floor(n) : 0
}

function isObject(value) {
  return !!value && typeof value === "object" && !Array.isArray(value)
}

function has(object, key) {
  return Object.prototype.hasOwnProperty.call(object, key)
}

// Fills %1, %2, ... in a translated template.
function fill(template) {
  var args = arguments
  return String(template).replace(/%(\d)/g, function(match, index) {
    var i = Number(index)
    return i < args.length ? String(args[i]) : match
  })
}

// One line, no control characters, capped length.
function cleanText(value, max) {
  if (typeof value !== "string") return ""
  var text = value.replace(/[\u0000-\u001f\u007f]+/g, " ").replace(/\s+/g, " ").trim()
  return text.length > max ? text.slice(0, max - 1) + "…" : text
}

function parseRecord(text) {
  try {
    var parsed = JSON.parse(String(text || ""))
    return isObject(parsed) ? parsed : null
  } catch (e) {
    return null
  }
}

function timeMs(value) {
  if (typeof value === "number") return isFinite(value) && value > 0 ? value : -1
  if (typeof value !== "string" || value.length > 64) return -1
  var ms = Date.parse(value)
  return isFinite(ms) ? ms : -1
}

// The record's limit windows, with any that reset since the last check back at zero.
function limits(record, nowMs) {
  var raw = record && Array.isArray(record.limits) ? record.limits : []
  var out = []
  for (var i = 0; i < raw.length && out.length < MAX_LIMITS; i++) {
    var w = raw[i]
    if (!isObject(w)) continue
    var label = cleanText(w.label || w.title, MAX_LABEL)
    var percent = Number(w.percent)
    if (label === "" || !isFinite(percent)) continue
    var resetMs = timeMs(w.resetsAt)
    if (resetMs > 0 && resetMs <= nowMs) {
      percent = 0
      resetMs = -1
    }
    out.push({ label: label, percent: clamp(percent, 0, 1), resetMs: resetMs })
  }
  return out
}

// The session window if there is one, else the fullest.
function headlineLimit(windows) {
  var fullest = null
  for (var i = 0; i < windows.length; i++) {
    if (/^session/i.test(windows[i].label)) return windows[i]
    if (!fullest || windows[i].percent > fullest.percent) fullest = windows[i]
  }
  return fullest
}

function fullestPercent(windows) {
  var best = 0
  for (var i = 0; i < windows.length; i++) best = Math.max(best, windows[i].percent)
  return best
}

// "claude-opus-5-5" reads "Opus 5.5", "claude-3-5-sonnet-20241022" "3.5 Sonnet".
function displayName(id) {
  var stem = String(id).replace(/^claude-/, "").replace(/-\d{8}$/, "")
  var groups = []
  var digits = []
  var parts = stem.split("-")
  function flush() {
    if (digits.length > 0) groups.push(digits.join("."))
    digits = []
  }
  for (var i = 0; i < parts.length; i++) {
    var part = parts[i]
    if (/^\d{1,2}$/.test(part)) {
      digits.push(part)
      continue
    }
    flush()
    if (part !== "") groups.push(part.charAt(0).toUpperCase() + part.slice(1))
  }
  flush()
  return groups.length > 0 ? groups.join(" ") : String(id)
}

// The tokens a model bucket holds: a number is a total alone, an object the
// collector's split into input, output, and cache.
function bucketRow(id, value) {
  if (typeof value === "number") {
    var total = count(value)
    return { id: id, name: displayName(id), input: 0, output: 0, cacheWrite: 0, cacheRead: 0, total: total, split: false }
  }
  if (!isObject(value)) return null
  var row = {
    id: id,
    name: displayName(id),
    input: count(value.inputTokens),
    output: count(value.outputTokens),
    cacheWrite: count(value.cacheCreationInputTokens),
    cacheRead: count(value.cacheReadInputTokens),
    split: true
  }
  row.total = row.input + row.output + row.cacheWrite + row.cacheRead
  return row
}

// Each valid model's total tokens.
function modelTotals(usage) {
  var out = {}
  if (!isObject(usage)) return out
  for (var id in usage) {
    if (!has(usage, id) || !MODEL_ID.test(id)) continue
    var row = bucketRow(id, usage[id])
    if (row && row.total > 0) out[id] = row.total
  }
  return out
}

// Every model with tokens in `usage`, most used first, each with its share of
// the total and, from `today`, what it used today.
function models(usage, today) {
  usage = isObject(usage) ? usage : {}
  today = isObject(today) ? today : {}
  var out = []
  for (var id in usage) {
    if (!has(usage, id) || !MODEL_ID.test(id)) continue
    var row = bucketRow(id, usage[id])
    if (!row || row.total <= 0) continue
    row.today = has(today, id) ? count(today[id]) : 0
    out.push(row)
  }

  out.sort(function(a, b) { return b.total - a.total || (a.name < b.name ? -1 : 1) })
  out = out.slice(0, MAX_MODELS)

  var grand = 0
  for (var j = 0; j < out.length; j++) grand += out[j].total
  for (var k = 0; k < out.length; k++) out[k].share = grand > 0 ? out[k].total / grand : 0
  return out
}

var PERIODS = ["today", "week", "all"]
var MAX_STATS_TEXT = 1048576

// A count, or -1 for one the source doesn't have.
function maybeCount(value) {
  return value === undefined || value === null ? -1 : count(value)
}

function period(value) {
  if (!isObject(value)) return null
  return {
    prompts: maybeCount(value.prompts),
    sessions: maybeCount(value.sessions),
    activeDays: maybeCount(value.activeDays),
    tokens: maybeCount(value.tokens),
    modelUsage: isObject(value.modelUsage) ? value.modelUsage : null
  }
}

// The local day a time falls on, as the collectors write days.
function localDay(ms) {
  var d = new Date(ms)
  function two(n) { return (n < 10 ? "0" : "") + n }
  return d.getFullYear() + "-" + two(d.getMonth() + 1) + "-" + two(d.getDate())
}

var MAX_BUCKETS = 32
var BUCKET_START = /^\d{4}-\d{2}-\d{2}(T\d{2}:00)?$/

// One graph's buckets, oldest first, or null when the source has none.
function series(value) {
  if (!Array.isArray(value)) return null
  var out = []
  for (var i = 0; i < value.length && out.length < MAX_BUCKETS; i++) {
    var b = value[i]
    if (!isObject(b) || typeof b.start !== "string" || !BUCKET_START.test(b.start)) continue
    out.push({ start: b.start, tokens: count(b.tokens), models: modelTotals(b.models) })
  }
  return out
}

// A bucket's start as a local Date: "2026-11-10" or "2026-11-10T14:00".
function bucketDate(start) {
  var m = /^(\d{4})-(\d{2})-(\d{2})(?:T(\d{2}):00)?$/.exec(String(start))
  return m ? new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3]), m[4] ? Number(m[4]) : 0) : null
}

function seriesPeak(buckets) {
  var peak = 0
  for (var i = 0; buckets && i < buckets.length; i++) peak = Math.max(peak, buckets[i].tokens)
  return peak
}

// The buckets as bars, each with its height as a share of the tallest. The
// share travels with the data, so a graph switching to another period never
// draws one frame of new bars against the old peak.
function bars(buckets) {
  if (!buckets) return null
  var peak = seriesPeak(buckets)
  var out = []
  for (var i = 0; i < buckets.length; i++) {
    var b = buckets[i]
    out.push({ start: b.start, tokens: b.tokens, models: b.models, ratio: peak > 0 ? b.tokens / peak : 0 })
  }
  return out
}

// A bucket's models, most used first, as [{ name, tokens }].
function bucketModels(bucket) {
  var out = []
  var models = bucket && isObject(bucket.models) ? bucket.models : {}
  for (var id in models) if (has(models, id)) out.push({ name: displayName(id), tokens: models[id] })
  out.sort(function(a, b) { return b.tokens - a.tokens })
  return out.slice(0, 6)
}

// What stats.py prints: today, the last 7 days, and all time.
function parseStats(text) {
  if (typeof text !== "string" || text.length > MAX_STATS_TEXT) return null
  var parsed = parseRecord(text)
  if (!parsed || parsed.schemaVersion !== 1 || typeof parsed.day !== "string") return null
  var out = { day: cleanText(parsed.day, 10) }
  for (var i = 0; i < PERIODS.length; i++) {
    out[PERIODS[i]] = period(parsed[PERIODS[i]])
    if (!out[PERIODS[i]]) return null
    out[PERIODS[i]].series = series(isObject(parsed.series) ? parsed.series[PERIODS[i]] : null)
  }
  return out
}

// The same periods from the record alone, for when stats.py can't run. The
// record has no 7-day prompts, sessions, or models, so those read unknown.
function recordPeriods(record, nowMs) {
  var r = isObject(record) ? record : {}
  var days = {}
  for (var d = 0; d < 7; d++) days[localDay(nowMs - d * 86400000)] = true

  var weekTokens = -1
  var weekSeries = null
  if (Array.isArray(r.recentDays)) {
    weekTokens = 0
    weekSeries = []
    for (var i = 0; i < r.recentDays.length && i < 31; i++) {
      var entry = r.recentDays[i]
      if (!isObject(entry) || typeof entry.date !== "string" || days[entry.date] !== true) continue
      weekTokens += count(entry.messageCount)
      weekSeries.push({ start: entry.date, tokens: count(entry.messageCount), models: {} })
    }
    weekSeries.sort(function(a, b) { return a.start < b.start ? -1 : 1 })
  }
  var weekActive = -1
  if (Array.isArray(r.activeDates)) {
    weekActive = 0
    for (var j = 0; j < r.activeDates.length && j < 10000; j++)
      if (typeof r.activeDates[j] === "string" && days[r.activeDates[j]] === true) weekActive++
  }
  var todayTokens = maybeCount(r.todayTotalTokens)

  return {
    day: localDay(nowMs),
    today: { prompts: maybeCount(r.todayPrompts), sessions: maybeCount(r.todaySessions), activeDays: todayTokens > 0 ? 1 : 0, tokens: todayTokens, modelUsage: isObject(r.todayTokensByModel) ? r.todayTokensByModel : null, series: null },
    week: { prompts: -1, sessions: -1, activeDays: weekActive, tokens: weekTokens, modelUsage: null, series: weekSeries },
    all: { prompts: maybeCount(r.totalPrompts), sessions: maybeCount(r.totalSessions), activeDays: maybeCount(r.activeDays), tokens: isObject(r.modelUsage) ? sumTotals(modelTotals(r.modelUsage)) : -1, modelUsage: isObject(r.modelUsage) ? r.modelUsage : null, series: null }
  }
}

function sumTotals(totals) {
  var sum = 0
  for (var id in totals) if (has(totals, id)) sum += totals[id]
  return sum
}

// 145947916 reads "146M" in English. fmt is I18n.formatNumber, t the plugin's strings.
function compactTokens(n, fmt, t) {
  var value = count(n)
  function scaled(v, key) {
    return fill(t(key), fmt(v, v < 10 ? 2 : v < 100 ? 1 : 0))
  }
  if (value >= 1e9) return scaled(value / 1e9, "tokens.billion")
  if (value >= 1e6) return scaled(value / 1e6, "tokens.million")
  if (value >= 1e3) return scaled(value / 1e3, "tokens.thousand")
  return fmt(value)
}

function duration(ms, fmt, t) {
  if (!(ms > 0)) return t("duration.now")
  var minutes = Math.floor(ms / 60000)
  var hours = Math.floor(minutes / 60)
  var days = Math.floor(hours / 24)
  if (days > 0) return fill(t("duration.daysHours"), fmt(days), fmt(hours % 24))
  if (hours > 0) return fill(t("duration.hoursMinutes"), fmt(hours), fmt(minutes % 60))
  return fill(t("duration.minutes"), fmt(Math.max(1, minutes)))
}
