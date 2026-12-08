# HealRanks

A World of Warcraft addon for **WoW Forever** (interface 16001; the retail client with Classic spell ranks and
Midnight-style addon restrictions). It shows columns of the player's spell ranks; hovering a rank and pressing a
number key puts that rank on the key, in combat too. Keys cast through macros `/click HealRanksN` (action bars or a
click-cast addon's hover keys). Any class. Public, intended for CurseForge.

## Hard rules

- **No automation of game actions.** The addon never casts or clicks by itself: every cast is the player's key press
  on a macro, every pick is a key press on a rank. Protected changes in combat go only through secure snippets
  (`_onenter` override bindings, `_onclick` setting a cast button's `spell`); insecure code only redraws.
- Everything else that touches protected frames (layout, attributes, state driver, sizes) runs out of combat:
  setters refuse in combat, spell changes wait for `PLAYER_REGEN_ENABLED`.
- **Never call game (C) APIs inside a Lua coroutine** on this client (it crashed the client). Don't `pcall` C APIs
  with bad arguments to probe them; check events with `C_EventUtils.IsEventValid`.
- Values may be **secret** in combat: check with `issecretvalue` before using them; spell text is read out of combat.
- **EllesmereUI is all-rights-reserved.** Never copy its code, textures or fonts here.
- Never write to another addon's SavedVariables. No personal data (character names, realm, account) in code, tests
  or docs.

## Facts the design rests on

- `/cast Spell` casts the **top** rank on Forever; a lower rank needs a SecureActionButton with `spell` = that rank's
  ID (from EllesmereUI's click-cast code, whose pinned ranks work this way, "the path Blizzard's own rank flyout
  takes"). The cast buttons copy its set-up: 1 px, alpha 0, `unit` mouseover, `useOnKeyDown` false, reached by
  `/click`. Not yet confirmed with this addon in game (2026-12-01).
- The spellbook lists every rank as its own item (`subName` "Rank N"); seen in game, 2026-12-01.
- **Spell tooltips include spell power** and match real heals (2026-12-01): a level 44 shaman's Healing Wave
  rank 3 read 251-285 and healed 249-283 (non-crit, combat log); rank 4 572 average against 567.
  DynamicTooltipsForever overstates ranks learned before level 20 (no lower-rank penalty), so its numbers disagree
  with this addon's.
- Forever's Chain Heal text (2026-12-03, from a captured spellbook): "...Each jump is 50% as effective as the
  previous target. Heals 3 total targets." (Classic's said "Each jump reduces the effectiveness of the heal by
  50%"). `R.ParseJumps` reads both; per-second and per-mana figures count every target (user's choice), the
  average stays the first target's.

## Layout

The repo root is the addon folder (`HealRanks.toc`): `Ranks.lua` pure logic (parsing, defaults, layout, show
modes); `HealRanks.lua` frames, secure snippets, events and `ns.core` (settings for the options);
`Options.lua` the options page (a Settings canvas under Options > AddOns, else its own window). `tests/` is offline:
`& "$env:LOCALAPPDATA\Programs\LuaJIT\bin\luajit.exe" tests/run.lua` from the repo root. The tests' stubs refuse
insecure changes to protected frames in combat and run the secure snippets in an empty environment.

## Defaults

Installing the addon is the player's opt-in. After the first public release, anything new that changes what
existing users see defaults off; bug fixes excepted.

## Releasing (CurseForge)

**Parked (user decision, 2026-12-01):** no CurseForge project or release until HealRanks has had a lot of testing
in game. Don't push version tags (a pushed `v*` tag uploads) or set up the CurseForge project until the user says so.

`.github/workflows/release.yml` runs the tests, then the BigWigs packager: a pushed tag `vX.Y.Z` packages the addon
(`.pkgmeta` leaves out `tests/` and this file) and uploads it to CurseForge (WoW Forever, from
`## Interface: 16001`) and a GitHub release. Running the workflow by hand is a dry run. To release: bump
`## Version` in the TOC, add the version to `CHANGELOG.md`, commit, `git tag vX.Y.Z`, `git push --tags`. Needs the
`CF_API_KEY` repository secret and `## X-Curse-Project-ID` in the TOC (not set yet).

## Working conventions

- Commit and push when a piece of work is done (remote `origin`, branch `main`).
- History before 2026-12-01 13:20 was developed in another repo and moved here, one commit per version.
- Release flow: the game loads a separate worktree, `..\heal-ranks-live`, through the junction
  `_forever_\Interface\AddOns\HealRanks`. Promote a reviewed commit with
  `git -C ..\heal-ranks-live checkout --detach <commit>`, then `/reload`. Never point the junction at the dev tree,
  and don't edit the live worktree.
- **The user's install runs main again** (user, 2026-12-08; it ran the `debug` branch 2026-12-04 to 12-08):
  promote main's reviewed commits. The `debug` branch (main plus one commit, Debug.lua: every change to a rank's
  figures and why to `HealRanksDB.debugLog` and chat, `/healranks debug`) is kept but no longer rebased; to use it
  again, `git switch debug`, `git rebase main` (the toc's version becomes `<version>-debug`), run the tests,
  `git push --force-with-lease origin debug`, promote its tip. Never tag or release from `debug`.
- **Next release is 1.0** (user, 2026-12-08): cut when the user says to release; until then the CurseForge
  parking above stands.
