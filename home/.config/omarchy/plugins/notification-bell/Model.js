.pragma library

// Reads the notification daemon's history.json. Every entry is text some
// other program sent, so it is bounded and flattened here before the bell
// shows any of it.

var MAX_ENTRIES = 100
var MAX_ROWS = 8
var MAX_SUMMARY = 80
var MAX_BODY = 160

// Reasons that mean the user already dealt with the card, or its sender took
// it back. Anything else (expired, silenced, fullscreen) went by unanswered.
var HANDLED = ["dismissed", "activated", "closed"]

var ENTITIES = { "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&amp;": "&" }

// Bodies may carry notification markup; the bell draws plain text, so tags
// would otherwise show up literally.
function cleanText(value, max) {
  if (typeof value !== "string") return ""
  var text = value.slice(0, max * 8)
    .replace(/<[^<>]{0,200}>/g, " ")
    .replace(/&(?:lt|gt|quot|#39|apos|amp);/g, function(entity) { return ENTITIES[entity] })
    .replace(/[\u0000-\u001f\u007f]+/g, " ")
    .replace(/\s+/g, " ")
    .trim()
  return text.length > max ? text.slice(0, max - 1).trimEnd() + "…" : text
}

function parseHistory(text) {
  var parsed
  try { parsed = JSON.parse(String(text || "")) } catch (e) { return [] }
  if (!Array.isArray(parsed)) return []
  var out = []
  for (var i = 0; i < parsed.length && out.length < MAX_ENTRIES; i++) {
    var entry = parsed[i]
    if (!entry || typeof entry !== "object") continue
    var closed = Number(entry.closed_ts)
    if (!isFinite(closed) || closed <= 0) continue
    var summary = cleanText(entry.summary, MAX_SUMMARY)
    var body = cleanText(entry.body, MAX_BODY)
    if (summary === "" && body === "") continue
    var arrived = Number(entry.ts)
    out.push({ summary: summary, body: body, ts: isFinite(arrived) && arrived > 0 ? arrived : closed,
               closedTs: closed, reason: String(entry.closed_reason || "") })
  }
  return out
}

// What went by unanswered since the bell was last cleared, newest first.
function missed(entries, clearedTs) {
  var cutoff = Number(clearedTs) || 0
  var out = []
  for (var i = 0; i < entries.length; i++) {
    var entry = entries[i]
    if (entry.closedTs <= cutoff) continue
    if (HANDLED.indexOf(entry.reason) >= 0) continue
    out.push(entry)
  }
  out.sort(function(a, b) { return b.closedTs - a.closedTs })
  return out
}

function parseCleared(text) {
  var value = Number(String(text || "").trim())
  return isFinite(value) && value > 0 ? value : 0
}
