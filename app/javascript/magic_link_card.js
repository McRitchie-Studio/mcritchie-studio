// The task page's Magic Link card (task qa-start-and-magic-link): Mint asks the
// operator's LOCAL server for a fresh single-use sign-in link (studio-engine
// GET /_studio/local_review.json, read through its CORS grant) and the card shows
// the whole URL, token included, with Copy and its expiry. The board cannot mint
// it: only the local server can sign someone into the local server.
//
// Usage (app/views/tasks/show.html.erb):
//   <div data-magic-link-card data-mint="http://localhost:3018/_studio/local_review.json?return_to=…">
//     <button data-magic-link-mint>Mint link</button>
//     <div data-magic-link-minted hidden>
//       <a data-magic-link-url></a> <button data-magic-link-copy>Copy</button> <span data-magic-link-expires></span>
//     </div>
//     <p data-magic-link-error hidden></p>
//   </div>
//
// Delegated, so it is inert on every page without a card, and a Turbo visit needs
// no re-install.

export const MINT_FAILED = "Could not mint from the local server. Is it running? Use the hop link below.";

// "Single use · expires 12:14 PM" for an ISO time, or "" when there is none.
export function expiryLine(iso, locale) {
  if (!iso) return "";
  const at = new Date(iso);
  if (Number.isNaN(at.getTime())) return "";
  return `Single use · expires ${at.toLocaleTimeString(locale, { hour: "numeric", minute: "2-digit" })}`;
}

// Fetch one mint. Resolves { url, expiresAt } or throws.
export async function fetchMint(mintUrl, fetchImpl = fetch) {
  const res = await fetchImpl(mintUrl, { headers: { Accept: "application/json" } });
  if (!res.ok) throw new Error(`mint answered ${res.status}`);
  const body = await res.json();
  if (!body || typeof body.url !== "string" || body.url === "") throw new Error("mint answered no url");
  return { url: body.url, expiresAt: body.expires_at || null };
}

function part(card, name) {
  return card.querySelector(`[data-magic-link-${name}]`);
}

export function showMinted(card, { url, expiresAt }) {
  const link = part(card, "url");
  link.textContent = url;
  link.setAttribute("href", url);
  part(card, "expires").textContent = expiryLine(expiresAt);
  part(card, "copy").textContent = "Copy";
  part(card, "minted").hidden = false;
  part(card, "error").hidden = true;
  part(card, "mint").textContent = "Mint another";
}

export function showFailed(card) {
  part(card, "minted").hidden = true;
  const error = part(card, "error");
  error.textContent = MINT_FAILED;
  error.hidden = false;
  part(card, "mint").textContent = "Mint link";
}

export async function mint(card, fetchImpl = fetch) {
  const button = part(card, "mint");
  button.disabled = true;
  button.textContent = "Minting…";
  try {
    showMinted(card, await fetchMint(card.dataset.mint, fetchImpl));
  } catch (_error) {
    showFailed(card);
  } finally {
    button.disabled = false;
  }
}

if (typeof document !== "undefined") {
  document.addEventListener("click", async (event) => {
    const target = event.target.closest && event.target.closest("[data-magic-link-mint], [data-magic-link-copy]");
    const card = target && target.closest("[data-magic-link-card]");
    if (!card) return;
    if (target.hasAttribute("data-magic-link-mint")) {
      mint(card);
      return;
    }
    try {
      await navigator.clipboard.writeText(part(card, "url").textContent);
      target.textContent = "Copied";
    } catch (_error) {
      // A browser without clipboard access keeps "Copy"; the URL stays selectable.
    }
  });
}
