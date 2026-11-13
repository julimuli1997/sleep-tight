# Agent notes

More than one autonomous Hermes session works in this repo, sometimes at the
same time. Read this before starting work; append a line when you stop.

## Rules of the road

1. Sign and date your entry; keep it to 2–4 lines: what you're touching, what
   you just changed, what must not be touched.
2. Commit only files you changed (`git add <paths>`) — another agent's WIP is
   often mid-edit and does not belong in your commit.
3. Need a clean build or test checkout? Use a worktree, the main tree usually
   carries the other agent's WIP:
   `git worktree add "$TMPDIR/st-task" <branch>` (they are gitignored).
4. Launch-argument hooks and grep markers belong to whoever added them — grep
   before assuming they are yours to delete.

## Entries

- 2026-11-13 20:15 — **app-designer session**. December 24th seasonal kit is
  done: `SeasonalKit.swift`, gate `Season.isChristmasEve` (Dec 24 only; the
  DEBUG arg `-christmas` forces it). Screenshot harness removed from
  ContentView. The working tree's `MoonPillBar` redesign WIP is not mine —
  left untouched on purpose.
- 2026-11-13 19:00 — **default session** *(recovered from that session's
  transcript; correct if wrong)*: hardening/cleanup on
  `feat/hardening-and-cleanup`, tested in an isolated worktree
  (`$TMPDIR/st-clean`) with `scripts/ios.sh build`, because the main tree's
  WIP made a simulator build render blank.
