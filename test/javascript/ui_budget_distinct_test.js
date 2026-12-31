// [unit] What the UI budget counts as one console error, page error or failed
// request (bin/lib/ui_budget/distinct.cjs). The ratchet judges distinct counts,
// so a page with one failing call per data row does not grow with its data.
import { test } from "node:test";
import assert from "node:assert/strict";

import distinctModule from "../../bin/lib/ui_budget/distinct.cjs";

const { normaliseMessage, requestKey, summarise } = distinctModule;

const RPC = "https://api.mainnet-beta.solana.com/";
const FORBIDDEN = "Failed to load resource: the server responded with a status of 403 ()";
const nine = (value) => Array.from({ length: 9 }, () => value);
const rpc403 = { url: RPC, outcome: "HTTP 403" };

test("nine identical failures count 1, and the raw total stays in the detail", () => {
  const { metrics, detail } = summarise({ consoleErrors: nine(FORBIDDEN), pageErrors: [], failedRequests: nine(rpc403) });

  assert.deepEqual(metrics, { console_errors: 1, page_errors: 0, failed_requests: 1 });
  assert.deepEqual(detail.raw_totals, { console_errors: 9, page_errors: 0, failed_requests: 9 });
  assert.deepEqual(detail.failed_requests, [{ text: "HTTP 403 https://api.mainnet-beta.solana.com/", count: 9 }]);
});

test("a tenth identical failure changes nothing the ratchet reads", () => {
  const ten = summarise({ consoleErrors: [...nine(FORBIDDEN), FORBIDDEN], pageErrors: [], failedRequests: [...nine(rpc403), rpc403] });

  assert.deepEqual(ten.metrics, { console_errors: 1, page_errors: 0, failed_requests: 1 });
  assert.equal(ten.detail.raw_totals.failed_requests, 10);
});

test("a second distinct failure counts 2", () => {
  const { metrics } = summarise({
    consoleErrors: [...nine(FORBIDDEN), "TypeError: reserves is undefined"],
    pageErrors: ["boom"],
    failedRequests: [...nine(rpc403), { url: "https://turfmonster.media/assets/missing.js", outcome: "HTTP 404" }],
  });

  assert.deepEqual(metrics, { console_errors: 2, page_errors: 1, failed_requests: 2 });
});

test("a failed request is its origin, its path without the query, and how it failed", () => {
  assert.equal(requestKey("https://a.test/x?id=1#top", "HTTP 500"), requestKey("https://a.test/x?id=2", "HTTP 500"));
  assert.notEqual(requestKey("https://a.test/x", "HTTP 500"), requestKey("https://a.test/x", "HTTP 404"), "another status");
  assert.notEqual(requestKey("https://a.test/x", "HTTP 500"), requestKey("https://a.test/y", "HTTP 500"), "another path");
  assert.notEqual(requestKey("https://a.test/x", "HTTP 500"), requestKey("https://b.test/x", "HTTP 500"), "another origin");
  assert.equal(requestKey("https://a.test/x", "net::ERR_FAILED"), "net::ERR_FAILED https://a.test/x");
});

test("a message loses its query strings, ids and numbers, and keeps its words", () => {
  assert.equal(
    normaliseMessage("GET https://a.test/rows/41?page=3 failed after 1200ms (request 9f8e7d6c5b4a3210)"),
    normaliseMessage("GET https://a.test/rows/42?page=4 failed after 80ms (request 0a1b2c3d4e5f6789)")
  );
  assert.equal(normaliseMessage("row 7 of 9\n  at stack"), "row <n> of <n>");
  assert.notEqual(normaliseMessage("TypeError: a is undefined"), normaliseMessage("TypeError: b is undefined"));
  assert.equal(normaliseMessage("deadbeef feedface"), "deadbeef feedface", "a word that is only hex letters is not an id");
});
