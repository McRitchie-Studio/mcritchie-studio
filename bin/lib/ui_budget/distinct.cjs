// What the UI budget counts as ONE console error, page error or failed request.
// The ratchet compares these distinct counts, never the raw totals: a page that
// makes one failing call per row of its data (Turf's proof of reserves: one RPC
// call per listed contest, each a 403) must not go OVER when the data grows.
// Unit tests: test/javascript/ui_budget_distinct_test.js.

// A message with what varies between two sightings of the same fault removed:
// a URL's query string and fragment, long hex or uuid-like ids, and numbers.
function normaliseMessage(text) {
  return String(text)
    .split("\n")[0]
    .replace(/(https?:\/\/[^\s?#"')]+)[?#][^\s"')]*/g, "$1")
    .replace(/\b[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\b/gi, "<id>")
    .replace(/\b(?=[0-9a-f]*\d)[0-9a-f]{8,}\b/gi, "<id>")
    .replace(/\d+/g, "<n>")
    .trim()
    .slice(0, 200);
}

// A failed request is its origin, its path without the query, and how it failed
// (the HTTP status, or the network error). Nine 403s from one RPC host are one.
function requestKey(url, outcome) {
  let where = String(url);
  try {
    const parsed = new URL(where);
    where = parsed.origin + parsed.pathname;
  } catch (_error) {
    where = where.split(/[?#]/)[0];
  }
  return `${outcome} ${where}`.slice(0, 200);
}

// [{ text, count }], most frequent first, then by text so the order is stable.
function distinct(keys) {
  const counts = new Map();
  for (const key of keys) counts.set(key, (counts.get(key) || 0) + 1);
  return [...counts.entries()]
    .map(([text, count]) => ({ text, count }))
    .sort((a, b) => b.count - a.count || (a.text < b.text ? -1 : a.text > b.text ? 1 : 0));
}

// The three runtime metrics from the raw sightings: the distinct counts the
// ratchet judges, and beside them the raw totals and the first ten of each.
function summarise({ consoleErrors, pageErrors, failedRequests }) {
  const groups = {
    console_errors: distinct(consoleErrors.map(normaliseMessage)),
    page_errors: distinct(pageErrors.map(normaliseMessage)),
    failed_requests: distinct(failedRequests.map((r) => requestKey(r.url, r.outcome))),
  };
  const totals = { console_errors: consoleErrors.length, page_errors: pageErrors.length, failed_requests: failedRequests.length };
  const metrics = {};
  const detail = { raw_totals: totals };
  for (const [name, rows] of Object.entries(groups)) {
    metrics[name] = rows.length;
    detail[name] = rows.slice(0, 10);
  }
  return { metrics, detail };
}

module.exports = { normaliseMessage, requestKey, distinct, summarise };
