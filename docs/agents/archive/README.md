# Frozen docs archive
<!-- kind: map -->

The frozen history that lived here was removed on 2026-11-01, on Alex McRitchie's
ruling. Git keeps every file. Read one at the commit that last held it:

```bash
git show d3a02a15d008:docs/agents/archive/<path>
git ls-tree -r --name-only d3a02a15d008 docs/agents/archive
```

A live page that names a dated file here, such as `fast-lane-2026-09-25.md`, means
that path at this commit. The Rex pages and briefs are under `agents/rex/`.

Nothing private stays in this tree: the hub is a public repo. The acquisition-studio
prototype bundle and the June-July audits moved to the private agent tree
(`.agents/epics/audits/2026-06-legacy/`) on 2026-12-20; the agents backup carries them.

The delete-later ledger and its archive of closed rows were retired on 2026-11-01. They stay in
git history; [`parking-lot.md`](../maintenance/parking-lot.md#retired-delete-later-ledger) has the commands.

`bin/archive-docs` still moves dated docs here on the archive beat, so new files can appear.
