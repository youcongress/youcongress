# YouCongress engaged visits

Our north star is the number of engaged visits to youcongress.org in the last
28 complete days, using Europe/Madrid time. It includes a reader who stays on
one quote long enough to read it, even if they leave without following a link.
Use the engagement rate alongside the count to see whether a change came from
traffic volume or the share of visits that qualified.

## What counts

Plausible counts a visit as engaged when it records a second pageview or any
interactive custom event. A reader who spends ten seconds on a quote, opens its
source and votes in the same visit counts once. Two visits by the same person
can both count. Plausible ends a session after 30 minutes of inactivity.

| Signal | Trigger |
| --- | --- |
| Second pageview | Plausible's standard pageview tracking, including a repeat pageview |
| `Active 10s` | Ten cumulative seconds on one visible, focused content page |
| `Source opened` | Click on a marked source link or the Reconsider video play control |
| `Dataset download` | Click on the full dataset or a statement's quotes CSV |
| `Vote saved` | A direct vote or change of vote succeeds |
| `Delegation saved` | A successful Council or linked list save adds a delegate to an entry |
| `Reconsider submitted` | An account-linked Reconsider response is saved successfully |

Guest Reconsider questionnaires skip Plausible and engagement tracking.

The timer pauses when the tab is hidden or the window loses focus. It fires at
most once per pageview. A LiveView path change starts a fresh timer. Query
changes, such as a filter, keep the current timer. The content routes are
listed in [engagement.mjs](../assets/js/engagement.mjs). Sign-in, settings
and admin forms are excluded from the timer.

Time in the foreground is a proxy for attention. Clicks measure intent to open
or download a resource. A blocked download can still count. Failed saves,
guest drafts, automatic Council votes, and editing a delegate's reason do not
send participation events.

## Set up Plausible

The production layout loads Plausible. The application sends the six fixed
event names above with the default interactive behavior. Standard Plausible
page and connection data still apply. The handlers add no custom properties,
account IDs, answers, comments, delegate identities or outbound URLs. They
use in-memory page state and Plausible's own visit grouping.

1. In Plausible, select **youcongress.org → Site settings → Goals → Add goal →
   Custom event**. Enter each of the six event names exactly as shown above.
   Once events have arrived, the dashboard also offers to add detected events.
2. Alternatively, with a Sites API key for the owning team in
   `PLAUSIBLE_SITES_API_KEY`, run `node scripts/engaged_visits.mjs --setup-goals`
   from the repository root. This finds or creates each goal and is safe to retry.
3. After deployment, verify an event from a normal production visit in the
   Goals report. Record the deployment date when interpreting trends. Allow
   28 full days for a window measured entirely under this definition.

Goals make the individual signals visible in the dashboard. The calculation
uses the site's unfiltered bounce rate, so goal registration is independent of
the calculation. Keep unrelated custom events non-interactive with
`{ interactive: false }`. Enabling automatic outbound, download or form
tracking can broaden the definition. Each custom event counts toward usage.

## Calculate the rolling total

With Node 22 or later and `PLAUSIBLE_STATS_API_KEY` set in the environment,
run the following from the repository root. Keep both API keys out of browser
code and version control.

```sh
node scripts/engaged_visits.mjs
```

The same calculation works with the Plausible connector. Run `query_stats`
with the following parameters, then pass the returned JSON object containing
`query` and `results` to `node scripts/engaged_visits.mjs --stdin`.

```json
{
  "site_id": "youcongress.org",
  "date_range": "28d",
  "dimensions": ["time:day"],
  "metrics": ["visits", "bounce_rate"]
}
```

For each day subtract `round(visits × bounce_rate / 100)` from visits. Sum the
daily counts to get engaged visits. Divide by total visits for the window and
multiply by 100 for the engagement rate. The rate is undefined for zero visits.
Plausible can round bounce rates to whole percentages. The script flags the
result as an estimate if any day exceeds 100 visits. Summing goals would count
some visits more than once.

An example day with 19 visits and an 84% bounce rate gives 16 bounces and
3 engaged visits. Historical pageview data can reproduce the earlier
non-bounce count. It cannot reconstruct all qualifying actions before tracking
began. Keep private site totals outside this public repository.

### Daily history

The local daily job saves one row per window end date to
`work/youcongress-engaged-visits.csv` in the workspace outside this repository.
Each row contains the start and end dates, visits, engaged visits, engagement
rate as a percentage, rounding estimate flag and tracking status. Rerunning
the job replaces the row for that end date.

The job also queries `events` by `time:day` and `event:name` over the same
period. The tracking column shows whether any of the six events appeared on
zero days (`pageviews_only`), some days (`partial`) or all days with visits
(`events_observed`). A quiet day can have no qualifying actions even when
tracking works. Use the deployment date to distinguish the two definitions.

## Verify changes

Run `npm run test:e2e -- e2e/engagement.spec.ts` with the
[browser test prerequisites](../README.md#browser-tests). The desktop and mobile
tests replace Plausible with a local recorder and check timing, clicks and
successful saves without sending any traffic to the production analytics account.

See Plausible's [metric definitions](https://plausible.io/docs/metrics-definitions),
[time tracking](https://plausible.io/docs/time-spent-tracking),
[custom events](https://plausible.io/docs/custom-event-goals),
[Stats API](https://plausible.io/docs/stats-api) and
[Sites API](https://plausible.io/docs/sites-api).
