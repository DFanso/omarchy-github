// Run: node tests/model.test.js
const fs = require("fs"), path = require("path"), assert = require("assert")
const src = fs.readFileSync(path.join(__dirname, "..", "Model.js"), "utf8").replace(".pragma library", "")
const M = new Function(src + "; return { parseOutput, notifHtmlUrl, githubUrl, streaks, weekColumns, diffAlerts, age, unreadCount, ciTone, nextShowMode, normalizeShowMode, threadId, text, escapeMarkup }")()

const pr = (n, extra) => Object.assign({
  number: n, title: "PR " + n, url: "https://github.com/o/r/pull/" + n, isDraft: false, reviewDecision: "APPROVED",
  updatedAt: "2026-12-04T06:13:04Z", author: { login: "me" }, repository: { nameWithOwner: "o/r" },
  commits: { nodes: [{ commit: { statusCheckRollup: { state: "PENDING" } } }] }
}, extra)

const graphql = {
  data: {
    viewer: {
      login: "DFanso",
      contributionsCollection: { contributionCalendar: { totalContributions: 7, weeks: [
        { contributionDays: [
          { date: "2026-11-29", contributionCount: 0, contributionLevel: "NONE" },
          { date: "2026-11-30", contributionCount: 3, contributionLevel: "SECOND_QUARTILE" },
          { date: "2026-12-01", contributionCount: 4, contributionLevel: "FOURTH_QUARTILE" }
        ] }
      ] } }
    },
    mine: { issueCount: 2, nodes: [pr(1), pr(2, { url: "javascript:alert(1)" })] },
    reviews: { issueCount: 1, nodes: [pr(3, { reviewDecision: "<b>x</b>" })] }
  }
}
const notifs = [
  { id: "11", unread: true, reason: "author", updated_at: "2026-12-02T05:51:17Z", type: "PullRequest", title: "t", url: "https://api.github.com/repos/o/r/pulls/9", repo: "o/r" },
  { id: "x; rm -rf", unread: true, repo: "o/r" },
  { id: "12", unread: false, reason: "assign", updated_at: "2026-12-01T00:00:00Z", type: "Release", title: "rel", url: "https://evil.example/x", repo: "o/r" }
]
const raw = "graphql\t" + JSON.stringify(graphql) + "\nnotifs\t" + JSON.stringify(notifs) + "\n"
const d = M.parseOutput(raw)

assert.strictEqual(d.error, "")
assert.strictEqual(d.login, "DFanso")
assert.strictEqual(d.total, 7)
assert.deepStrictEqual(d.days.map(x => x.level), [0, 2, 4])
assert.strictEqual(d.mine.prs.length, 1)            // unsafe url dropped
assert.strictEqual(d.mine.count, 2)
assert.strictEqual(d.mine.prs[0].ci, "PENDING")
assert.strictEqual(d.reviews.prs[0].review, "")       // unknown enum dropped
assert.strictEqual(d.notifs.length, 2)               // bad id dropped
assert.strictEqual(d.notifs[0].url, "https://github.com/o/r/pull/9")
assert.strictEqual(d.notifs[1].url, "https://github.com/o/r") // foreign host -> repo page
assert.strictEqual(M.unreadCount(d.notifs), 1)

// Errors and garbage
assert.strictEqual(M.parseOutput(""), null)
assert.strictEqual(M.parseOutput("error\tnogh\n").error, "nogh")
assert.strictEqual(M.parseOutput("graphql\t{not json\n").error, "fetch")
assert.strictEqual(M.parseOutput("graphql\t{\"data\":{\"viewer\":{\"login\":\"<img src=x>\"}}}\n").error, "fetch")
assert.strictEqual(M.text("a\nb\u0000c"), "a b c")
assert.strictEqual(M.text("x".repeat(500)).length, 200)

// URLs
assert.strictEqual(M.githubUrl("https://github.com/o/r/pull/1"), "https://github.com/o/r/pull/1")
assert.strictEqual(M.githubUrl("https://github.com.evil.io/o/r"), "")
assert.strictEqual(M.githubUrl("http://github.com/o/r"), "")
assert.strictEqual(M.notifHtmlUrl("https://api.github.com/repos/o/r/issues/4", "o/r"), "https://github.com/o/r/issues/4")
assert.strictEqual(M.notifHtmlUrl(null, "bad slug"), "")
assert.strictEqual(M.threadId("123"), "123")
assert.strictEqual(M.threadId("1/../x"), "")

// Streaks
const days = (counts) => counts.map((c, i) => ({ date: "2026-01-" + String(i + 1).padStart(2, "0"), count: c, level: 0 }))
assert.deepStrictEqual(M.streaks(days([1, 1, 0, 1, 1, 1, 0])), { current: 3, longest: 3 })
assert.deepStrictEqual(M.streaks(days([1, 1, 1, 1])), { current: 4, longest: 4 })
assert.deepStrictEqual(M.streaks(days([1, 0, 0])), { current: 0, longest: 1 })

// Week columns: 2026-11-29 is a Sunday
const cols = M.weekColumns(d.days)
assert.strictEqual(cols.length, 1)
assert.strictEqual(cols[0][0].date, "2026-11-29")
assert.strictEqual(cols[0][2].date, "2026-12-01")
assert.strictEqual(cols[0][3], null)

// Alerts
const first = M.diffAlerts(null, null, d)
assert.deepStrictEqual(first.notifs, [])
assert.deepStrictEqual(first.ci, [])
const d2 = JSON.parse(JSON.stringify(d))
d2.mine.prs[0].ci = "FAILURE"
d2.notifs.push({ id: "13", unread: true, updatedAt: "2026-12-04T00:00:00Z" })
const second = M.diffAlerts(first.seen, first.ciMap, d2)
assert.deepStrictEqual(second.notifs.map(n => n.id), ["13"])
assert.deepStrictEqual(second.ci.map(p => p.key), ["o/r#1"])
assert.deepStrictEqual(M.diffAlerts(second.seen, second.ciMap, d2).notifs, [])

// Misc
assert.deepStrictEqual(M.age("2026-12-04T00:00:00Z", Date.parse("2026-12-04T03:00:00Z")), { unit: "h", value: 3 })
assert.strictEqual(M.ciTone("FAILURE"), 2)
assert.strictEqual(M.nextShowMode("icon"), "both")
assert.strictEqual(M.normalizeShowMode("<b>"), "both")
assert.strictEqual(M.escapeMarkup("<img src=\"x\">&"), "&lt;img src=&quot;x&quot;&gt;&amp;")
console.log("ok")
