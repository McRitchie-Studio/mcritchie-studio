# Burn-down run <YYYY-MM-DD>, <machine label>, macOS <version>, model <name>
<!-- kind: record -->

The run log of one [`burn-down`](../../agents/steffon/sops/burn-down.md) run. Copy this file at Step 0, fill each
row when its step ends, and ship it with the fixes at Step 6. Write no secret, no token and no serial number here:
the hub is a public repo.

Start <HH:MM Denver>. Hub SHA <sha>. Reason: <new Mac | real loss | drill>.
Phase times come from `~/Library/Logs/ecosystem-build-<stamp>.log`.

## Steps

One row per step of the SOP and per phase of the build. Friction is anything unclear, slow, wrong or missing.

| # | Step (SOP step or build phase) | Start | End | Who (agent or owner) | Result | Friction | Fix (PR, script line, or "waived: why") |
|---|--------------------------------|-------|-----|----------------------|--------|----------|------------------------------------------|
| 1 | | | | | | | |

## Owner touches (target 7)

| # | Touch | Asked at | Done at | Could a script take it? |
|---|-------|----------|---------|-------------------------|
| 1 | | | | |

## Not restored (found missing after "done")

| Thing | Noticed how | Source of truth now | Fix (new backup source, or "lost on purpose: why") |
|-------|-------------|---------------------|-----------------------------------------------------|
| | | | |

## Totals

Wall time: . Agent time: . Owner time: . Owner touches: . Friction lines: . Fixed: . Waived with reason: .

The run closes when fixed + waived = friction lines. Copy this line's numbers into the Run history table of the SOP.
