// Run with Node 22+. See docs/engaged-visits.md for credentials and setup.
import { readFileSync } from "node:fs"
import { goals } from "../assets/js/engagement.mjs"

const query = {
  site_id: "youcongress.org",
  date_range: "28d",
  dimensions: ["time:day"],
  metrics: ["visits", "bounce_rate"]
}

async function request(path, method, keyName, body) {
  const key = process.env[keyName]
  if (!key) throw new Error(`Set ${keyName} to use the Plausible API`)
  const response = await fetch(`https://plausible.io/api/${path}`, {
    method,
    headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(30000)
  })
  if (!response.ok) throw new Error(`Plausible ${path} returned HTTP ${response.status}`)
  return response.json()
}

async function setupGoals() {
  for (const name of Object.values(goals)) {
    const goal = await request("v1/sites/goals", "PUT", "PLAUSIBLE_SITES_API_KEY", {
      site_id: query.site_id, goal_type: "event", event_name: name
    })
    if (goal.event_name !== name) throw new Error(`Failed to confirm goal ${name}`)
    console.log(`Confirmed goal: ${name}`)
  }
}

function report({ query: actual, results }) {
  const [start, end] = actual.date_range.map(date => date.slice(0, 10))
  if (actual.site_id !== query.site_id || actual.dimensions.join() !== "time:day" ||
      actual.metrics.join() !== "visits,bounce_rate" || actual.filters?.length ||
      Date.parse(end) - Date.parse(start) !== 27 * 86400000) {
    throw new Error("Expected the unfiltered 28-day YouCongress daily visits and bounce rate query")
  }

  let visits = 0
  let engaged = 0
  let estimated = false
  const days = new Set()
  for (const { dimensions: [day], metrics: [count, rate] } of results) {
    if (!day || day < start || day > end || days.has(day) ||
        !Number.isInteger(count) || count < 0 || !Number.isFinite(rate) || rate < 0 || rate > 100) {
      throw new Error(`Invalid or duplicate daily stats for ${day}`)
    }
    days.add(day)
    visits += count
    // Plausible can round bounce rates to whole percentages. Recover counts
    // before summing so rounding the 28-day rate doesn't distort the total.
    engaged += count - Math.round(count * rate / 100)
    if (count > 100) estimated = true
  }
  const engagementRate = visits ? Number((100 * engaged / visits).toFixed(2)) : null
  console.log(JSON.stringify({ start, end, visits, engaged, engagementRate, estimated }))
}

try {
  switch (process.argv[2]) {
    case "--setup-goals":
      await setupGoals()
      break
    case "--stdin":
      report(JSON.parse(readFileSync(0, "utf8")))
      break
    case undefined:
      report(await request("v2/query", "POST", "PLAUSIBLE_STATS_API_KEY", query))
      break
    default:
      throw new Error("Usage: node scripts/engaged_visits.mjs [--stdin | --setup-goals]")
  }
} catch (error) {
  console.error(error.message)
  process.exitCode = 1
}
