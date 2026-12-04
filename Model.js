.pragma library

// Pure helpers for dfanso.github. No QML imports so they can be unit tested.
// Everything coming from github.sh is untrusted: it is size-limited, type
// checked and reduced to plain strings / numbers before the UI sees it.

var MAX_RAW = 2 * 1024 * 1024
var MAX_TEXT = 200
var MAX_PRS = 20
var MAX_NOTIFS = 30
var MAX_DAYS = 380
var LEVELS = { NONE: 0, FIRST_QUARTILE: 1, SECOND_QUARTILE: 2, THIRD_QUARTILE: 3, FOURTH_QUARTILE: 4 }
var CI_STATES = ["SUCCESS", "FAILURE", "ERROR", "PENDING", "EXPECTED"]
var REVIEW_STATES = ["APPROVED", "CHANGES_REQUESTED", "REVIEW_REQUIRED"]
var SLUG = /^[A-Za-z0-9_.-]{1,100}\/[A-Za-z0-9_.-]{1,100}$/
var LOGIN = /^[A-Za-z0-9-]{1,39}(\[bot\])?$/

function text(value, max) {
  if (typeof value !== "string") return ""
  var s = value.replace(/[\u0000-\u001f\u007f-\u009f\u2028\u2029]/g, " ")
  var limit = max || MAX_TEXT
  return s.length > limit ? s.slice(0, limit - 1) + "…" : s
}

function isoDate(value) {
  return typeof value === "string" && /^\d{4}-\d{2}-\d{2}(T\d{2}:\d{2}:\d{2}Z)?$/.test(value) ? value : ""
}

// Only https://github.com/<owner>/<repo>/... links are ever opened.
function githubUrl(value) {
  if (typeof value !== "string" || value.length > 300) return ""
  return /^https:\/\/github\.com\/[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+(\/[A-Za-z0-9_.\/-]*)?$/.test(value) ? value : ""
}

function oneOf(value, list) {
  return list.indexOf(value) >= 0 ? value : ""
}

function sanitizePr(node) {
  if (!node || typeof node !== "object") return null
  var url = githubUrl(node.url)
  var repo = node.repository && SLUG.test(node.repository.nameWithOwner) ? node.repository.nameWithOwner : ""
  var number = Number(node.number)
  if (!url || !repo || !(number > 0) || number > 1e9) return null
  var rollup = null
  try { rollup = node.commits.nodes[0].commit.statusCheckRollup } catch (e) { rollup = null }
  var author = node.author && LOGIN.test(node.author.login) ? node.author.login : ""
  return {
    key: repo + "#" + number,
    number: Math.floor(number),
    title: text(node.title),
    url: url,
    repo: repo,
    author: author,
    draft: node.isDraft === true,
    review: oneOf(node.reviewDecision, REVIEW_STATES),
    ci: rollup ? oneOf(rollup.state, CI_STATES) : "",
    updatedAt: isoDate(node.updatedAt)
  }
}

function sanitizeSearch(block) {
  var out = { count: 0, prs: [] }
  if (!block || typeof block !== "object") return out
  var nodes = Array.isArray(block.nodes) ? block.nodes : []
  for (var i = 0; i < nodes.length && out.prs.length < MAX_PRS; i++) {
    var pr = sanitizePr(nodes[i])
    if (pr) out.prs.push(pr)
  }
  var c = Number(block.issueCount)
  out.count = isFinite(c) && c >= out.prs.length && c < 1e7 ? Math.floor(c) : out.prs.length
  return out
}

function sanitizeCalendar(viewer) {
  var out = { total: 0, days: [] }
  var cal = null
  try { cal = viewer.contributionsCollection.contributionCalendar } catch (e) { cal = null }
  if (!cal || !Array.isArray(cal.weeks)) return out
  var t = Number(cal.totalContributions)
  out.total = isFinite(t) && t >= 0 ? Math.floor(t) : 0
  for (var w = 0; w < cal.weeks.length; w++) {
    var days = cal.weeks[w] && Array.isArray(cal.weeks[w].contributionDays) ? cal.weeks[w].contributionDays : []
    for (var d = 0; d < days.length && out.days.length < MAX_DAYS; d++) {
      var day = days[d]
      var date = isoDate(day && day.date)
      var count = Number(day && day.contributionCount)
      if (!date || date.length !== 10 || !isFinite(count) || count < 0) continue
      var lvl = LEVELS.hasOwnProperty(day.contributionLevel) ? LEVELS[day.contributionLevel] : 0
      out.days.push({ date: date, count: Math.floor(count), level: lvl })
    }
  }
  return out
}

// https://api.github.com/repos/o/r/pulls/12 -> https://github.com/o/r/pull/12
function notifHtmlUrl(apiUrl, repo) {
  var base = SLUG.test(repo) ? "https://github.com/" + repo : ""
  if (typeof apiUrl === "string" && apiUrl.length < 300) {
    var m = apiUrl.match(/^https:\/\/api\.github\.com\/repos\/([A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+)\/(pulls|issues|commits|releases)\/([A-Za-z0-9]+)$/)
    if (m) {
      if (m[2] === "pulls") return "https://github.com/" + m[1] + "/pull/" + m[3]
      if (m[2] === "issues") return "https://github.com/" + m[1] + "/issues/" + m[3]
      if (m[2] === "commits") return "https://github.com/" + m[1] + "/commit/" + m[3]
      return "https://github.com/" + m[1] + "/releases"
    }
  }
  return base
}

function sanitizeNotif(n) {
  if (!n || typeof n !== "object") return null
  var id = typeof n.id === "string" && /^\d{1,20}$/.test(n.id) ? n.id : ""
  var repo = SLUG.test(n.repo) ? n.repo : ""
  if (!id || !repo) return null
  return {
    id: id,
    unread: n.unread === true,
    reason: text(n.reason, 40),
    type: text(n.type, 40),
    title: text(n.title),
    repo: repo,
    url: notifHtmlUrl(n.url, repo),
    updatedAt: isoDate(n.updated_at)
  }
}

// Parse github.sh output. Returns null for empty input.
function parseOutput(raw) {
  var s = String(raw || "")
  if (!s || s.length > MAX_RAW) return null
  var out = { error: "", login: "", total: 0, days: [], mine: { count: 0, prs: [] }, reviews: { count: 0, prs: [] }, notifs: null }
  var lines = s.split("\n")
  for (var i = 0; i < lines.length && i < 8; i++) {
    var tab = lines[i].indexOf("\t")
    if (tab < 0) continue
    var key = lines[i].slice(0, tab), body = lines[i].slice(tab + 1)
    if (key === "error") {
      out.error = body === "nogh" ? "nogh" : "fetch"
    } else if (key === "graphql") {
      var g
      try { g = JSON.parse(body) } catch (e) { out.error = "fetch"; continue }
      if (!g || !g.data || !g.data.viewer) { out.error = "fetch"; continue }
      out.login = LOGIN.test(g.data.viewer.login) ? g.data.viewer.login : ""
      var cal = sanitizeCalendar(g.data.viewer)
      out.total = cal.total
      out.days = cal.days
      out.mine = sanitizeSearch(g.data.mine)
      out.reviews = sanitizeSearch(g.data.reviews)
    } else if (key === "notifs") {
      var arr
      try { arr = JSON.parse(body) } catch (e) { continue }
      if (!Array.isArray(arr)) continue
      out.notifs = []
      for (var j = 0; j < arr.length && out.notifs.length < MAX_NOTIFS; j++) {
        var n = sanitizeNotif(arr[j])
        if (n) out.notifs.push(n)
      }
    }
  }
  if (!out.error && !out.login) out.error = "fetch"
  return out
}

function unreadCount(notifs) {
  var c = 0
  for (var i = 0; i < (notifs || []).length; i++) if (notifs[i].unread) c++
  return c
}

// Current streak counts back from today (or yesterday, if today is still 0).
function streaks(days) {
  var longest = 0, run = 0
  for (var i = 0; i < days.length; i++) {
    run = days[i].count > 0 ? run + 1 : 0
    if (run > longest) longest = run
  }
  var current = 0
  var k = days.length - 1
  if (k >= 0 && days[k].count === 0) k--
  for (; k >= 0 && days[k].count > 0; k--) current++
  return { current: current, longest: longest }
}

// Group flat days into week columns (Sunday-first) for the heatmap grid.
// Each column has 7 slots; missing days are null.
function weekColumns(days, maxWeeks) {
  var cols = []
  var col = null
  for (var i = 0; i < days.length; i++) {
    var dow = new Date(days[i].date + "T00:00:00Z").getUTCDay()
    if (!col || dow === 0) { col = [null, null, null, null, null, null, null]; cols.push(col) }
    col[dow] = days[i]
  }
  return maxWeeks && cols.length > maxWeeks ? cols.slice(cols.length - maxWeeks) : cols
}

// What changed since the previous fetch, for desktop alerts.
// seen: { notifId: updatedAt }, prevCi: { prKey: ciState }
// The first fetch (seen === null) never alerts.
function diffAlerts(seen, prevCi, data) {
  var out = { notifs: [], ci: [], seen: {}, ciMap: {} }
  var notifs = data.notifs || []
  for (var i = 0; i < notifs.length; i++) {
    var n = notifs[i]
    out.seen[n.id] = n.updatedAt
    if (seen && n.unread && seen[n.id] !== n.updatedAt) out.notifs.push(n)
  }
  var prs = data.mine.prs
  for (var j = 0; j < prs.length; j++) {
    var p = prs[j]
    out.ciMap[p.key] = p.ci
    var before = prevCi ? prevCi[p.key] : undefined
    if (prevCi && before !== undefined && before !== p.ci && (p.ci === "SUCCESS" || p.ci === "FAILURE" || p.ci === "ERROR")) {
      out.ci.push(p)
    }
  }
  return out
}

// "5m", "3h", "2d" style age as { unit, value }.
function age(iso, nowMs) {
  if (!iso) return null
  var t = Date.parse(iso)
  if (!isFinite(t)) return null
  var s = Math.max(0, Math.floor((nowMs - t) / 1000))
  if (s < 3600) return { unit: "m", value: Math.max(1, Math.floor(s / 60)) }
  if (s < 86400) return { unit: "h", value: Math.floor(s / 3600) }
  if (s < 86400 * 60) return { unit: "d", value: Math.floor(s / 86400) }
  return { unit: "mo", value: Math.floor(s / (86400 * 30)) }
}

// Glyph for a PR's CI rollup.
function ciGlyph(state) {
  if (state === "SUCCESS") return "\uf058"                          // check-circle
  if (state === "FAILURE" || state === "ERROR") return "\uf057"   // times-circle
  if (state === "PENDING" || state === "EXPECTED") return "\uf017" // clock
  return "\uf407"                                                   // git-pull-request
}

// 0 = neutral, 1 = good, 2 = bad, 3 = waiting
function ciTone(state) {
  if (state === "SUCCESS") return 1
  if (state === "FAILURE" || state === "ERROR") return 2
  if (state === "PENDING" || state === "EXPECTED") return 3
  return 0
}

var SHOW_MODES = ["both", "prs", "notifications", "icon"]

function normalizeShowMode(mode) {
  return SHOW_MODES.indexOf(mode) >= 0 ? mode : "both"
}

function nextShowMode(mode) {
  return SHOW_MODES[(SHOW_MODES.indexOf(normalizeShowMode(mode)) + 1) % SHOW_MODES.length]
}

// Notification thread ids are digits only; anything else is refused.
function threadId(id) {
  return typeof id === "string" && /^\d{1,20}$/.test(id) ? id : ""
}

// Notification bodies may be read as markup by the daemon; escape it.
function escapeMarkup(s) {
  return String(s || "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;").replace(/'/g, "&#39;")
}
