# Squads Upgrade-Authority Migration — 2026-05-23 Record (archive)
<!-- kind: record -->

> **ARCHIVE-ONLY MIGRATION RECORD — NO STEP IN THIS FILE IS LIVE PROCEDURE.**
> This captured the 2026-05-23 Squads migration work before the current mainnet
> program existed. The migration it describes has since **completed on both
> clusters** — see **How it resolved** below. Execute nothing from this file, and
> read no address in it as current identity. Current authority, signer,
> deployment, and upgrade rules live in
> `turf-vault/docs/CURRENT_DEPLOYMENT.md`; key-rotation procedure lives in
> `turf-vault/docs/KEY_ROTATION.md`.

## How it resolved

> The mainnet half, still pending on 2026-05-23, is **done**. Every bullet here was re-derived directly from
> chain at `finalized` on **2026-09-16**; nothing in it was taken from this file
> or from any other doc. Two claims first written here were corrected the same
> day by `/tasks/rollout-checklist-asserts-undone-work`, each against a
> transaction rather than an inference: a devnet slot that had been credited to
> the wrong program, and a transfer date that had been inferred from a deploy
> slot, which cannot bound it.
>
> - **Mainnet program `DaFv83yo…` already holds its upgrade authority on the
>   Squads vault `Bk9sS7ii…`** — Step 4's whole objective. That vault is
>   **derived**, as index 0 of multisig `4H3fP3ot…` under the Squads V4 program;
>   it is a different account from the multisig and will never equal it, so
>   derive it rather than comparing addresses. **The transfer is dated by its own
>   transaction:** a `SetAuthority` on `DaFv83yo…`'s ProgramData account moved
>   the authority from the deploy key `8K81…` to `Bk9sS7ii…` at
>   2026-06-02T19:14:10Z (slot `423870782`), 17 seconds after `DaFv83yo…`'s first
>   deploy (slot `423870742`). Two upgrades have since executed through that
>   Squad; the later one is `DaFv83yo…`'s last deploy, 2026-06-11T15:15:51Z (slot
>   `425788802`).
> - **Devnet runs a program this file never names.** The live devnet program is
>   `EQGFJAcA…`, last deployed at 2026-06-11T15:06:34Z (slot `468716417`), nine
>   minutes before mainnet. `Dx8u…GaCT`, the program the 2026-05-23 plan
>   moved, is orphaned; its last deploy was 2026-05-25T19:20:11Z (slot
>   `464879124`). The Squads vault `BW13kgfi…` is the upgrade authority of both.
> - **Both live Squads — `4H3fP3ot…` on mainnet, `7nRuVw3V…` on devnet — read
>   threshold 3 of FIVE members today**, every member mask 7
>   (Initiate|Vote|Execute) — not the 2-of-3 this file plans for.
> - **The two clusters carry different membership**, and neither carries the
>   three seats named in Step 1. Derive the set per cluster; never carry one
>   cluster's roster or vault address to the other.
> - **`F6f8…KzhZ`, the "Alex Bot" key Step 1 pastes, is retired** — it was the
>   leaked key of the 2026-06 Alex Bot compromise
>   (`turf-vault/docs/KEY_ROTATION.md`). It sits on neither live Squad and in
>   neither live `VaultState`, and it must never be placed on a multisig again.
>   **Its last Squads seat went on 2026-09-16.** The first mainnet program,
>   `mnzowM2F…`, had stayed open under Squad `9dCLMZct…`, created on 2026-05-26
>   with the three members Step 1 names and still a Squads 2-of-3 with `F6f8…`
>   seated. That evening Mr. McRitchie signed two Squads transactions on
>   `9dCLMZct…`. Vault transaction #1 closed `mnzowM2F…` and swept its rent to
>   `Bk9sS7ii…` (8:27 PM MDT). Config transaction #2 removed `F6f8…` and `CytJ…`
>   and set the threshold to 1 (8:38 PM MDT, `2026-09-17T02:38:50Z`). Read at
>   `finalized` afterwards: `9dCLMZct…` seats `7ZDJ…` alone, `mnzowM2F…`'s
>   ProgramData is gone, and its program account is a 36-byte stub. Squads cannot
>   close a multisig account, so `9dCLMZct…` persists and controls nothing. The dead
>   program's `VaultState` keeps `F6f8…`'s bytes, but a closed program cannot act on
>   them.
>
> The live rosters are deliberately kept out of this file — a second copy is a
> second thing to go stale, and this file going stale is what put it on the
> board. Read `turf-vault/docs/CURRENT_DEPLOYMENT.md` for deployment identity. Read the per-cluster
> Squads membership from chain with `node scripts/squad-inventory.js` in
> `turf-vault`, which reads it live and needs no keys; every written roster,
> including the one in `turf-monster/MAINNET_LAUNCH.md`, is a snapshot.

## The 2026-05-23 plan

That day's status and its plan (the steps the text above names) were cut on 2026-12-31: the
work is done, and the plan named a retired key. Read them in git:
`git show 104cb5f8e:docs/agents/system/squads-upgrade-authority-migration.md`.
