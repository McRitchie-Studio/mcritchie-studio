// [unit] magic_link_card: the task page's Magic Link card mints from the local
// server and shows the whole URL. Run against stand-in elements and a stand-in fetch.
import { test } from "node:test";
import assert from "node:assert/strict";

import { expiryLine, fetchMint, mint, MINT_FAILED } from "../../app/javascript/magic_link_card.js";

function el() {
  const attrs = {};
  return { textContent: "", hidden: true, disabled: false, setAttribute: (k, v) => { attrs[k] = v; }, attrs };
}

function card(mintUrl = "http://localhost:3018/_studio/local_review.json?return_to=%2F") {
  const parts = { mint: el(), minted: el(), url: el(), copy: el(), expires: el(), error: el() };
  return {
    dataset: { mint: mintUrl },
    parts,
    querySelector: (sel) => parts[sel.match(/data-magic-link-(\w+)/)[1]],
  };
}

const answer = (status, body) => async () => ({ ok: status === 200, status, json: async () => body });

test("a mint shows the whole URL, token included, with its expiry", async () => {
  const c = card();
  const expires = new Date(Date.now() + 15 * 60_000).toISOString();

  await mint(c, answer(200, { url: "http://localhost:3018/l/AbCdEfGh12345678", expires_at: expires }));

  assert.equal(c.parts.url.textContent, "http://localhost:3018/l/AbCdEfGh12345678");
  assert.equal(c.parts.url.attrs.href, "http://localhost:3018/l/AbCdEfGh12345678");
  assert.equal(c.parts.minted.hidden, false);
  assert.match(c.parts.expires.textContent, /^Single use · expires /);
  assert.equal(c.parts.mint.textContent, "Mint another");
  assert.equal(c.parts.mint.disabled, false);
});

test("the fetch asks the card's own mint URL for JSON", async () => {
  let asked;
  await fetchMint("http://localhost:3018/_studio/local_review.json", async (url, opts) => {
    asked = { url, opts };
    return { ok: true, status: 200, json: async () => ({ url: "x" }) };
  });
  assert.equal(asked.url, "http://localhost:3018/_studio/local_review.json");
  assert.equal(asked.opts.headers.Accept, "application/json");
});

test("a failed or empty mint says so and shows no link", async () => {
  for (const fetchImpl of [answer(404, {}), answer(200, {}), async () => { throw new TypeError("refused"); }]) {
    const c = card();
    await mint(c, fetchImpl);
    assert.equal(c.parts.error.textContent, MINT_FAILED);
    assert.equal(c.parts.error.hidden, false);
    assert.equal(c.parts.minted.hidden, true);
    assert.equal(c.parts.mint.disabled, false);
  }
});

test("no expiry, or a garbled one, prints nothing", () => {
  assert.equal(expiryLine(null), "");
  assert.equal(expiryLine("not a time"), "");
});
