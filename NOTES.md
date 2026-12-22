# Disorder - Quest Tracker dev notes

## How it works

- Blizzard's tracker draws quests in watch-list order (`QuestObjectiveTrackerMixin:BuildQuestWatchInfos`). The only
  exceptions are Callings and quests with `overridesSortOrder`, which always go first. Campaign quests are their own
  tracker section, so Disorder - Quest Tracker's order applies inside each section.
- Re-watching a quest (`RemoveQuestWatch` + `AddQuestWatch`) puts it at watch index 1, the top. Checked in game,
  both in the data and on screen.
- `Apply` sorts the whole quest log: pinned (newest first), in progress here (newest joined first), zone quests,
  in progress elsewhere (newest joined first), the rest. Zone and rest are sorted by difficulty band (grey first),
  then quest level, then tracked ones in current order, then untracked ones in log order, skipping quests you
  untracked yourself. The list is cut at MAX_QUEST_WATCHES, tracked quests past the cut
  are untracked, and the rest is placed by retracking. It finds the smallest k where everything after the first k quests is already in the right relative
  order, then retracks `want[k] .. want[1]`.
- Pins: a `QUEST_WATCH_LIST_CHANGED(id, true)` that isn't Disorder - Quest Tracker's own (`applying` flag; the event fires
  synchronously inside Add/RemoveQuestWatch) and isn't followed by `QUEST_ACCEPTED` within 2 s (auto-track on accept)
  pins the quest. `(id, false)` from outside unpins it and marks it ignored, so progress won't re-track it.
- `dev/sim.lua` runs the real sort against a mocked tracker: `lua dev/sim.lua QuestTracker.lua [watch cap]`. 20 scenarios
  (with a small cap the last two expected strings are for cap 25 and will differ).
- Zone test: quest map (`GetQuestUiMapID`, walked up to zone level) against the player's zone; the log header is the
  fallback for quests with no map and inside instances, matched loosely against zone, real zone and instance names.
- In-progress, pin and ignore state is per character (`Disorder_QuestTrackerCharDB.active[questID] = { joined, last }`, `time()` based), so it
  survives reloads.
- `Disorder_QuestTrackerDB.log` keeps the last 300 actions, for debugging from the SavedVariables file.

## Findings from the probe (QuestSortProbe, 2026-11-20/21)

- Every kill or loot fires `QUEST_WATCH_UPDATE(questID)` first, then `UNIT_QUEST_LOG_CHANGED("player")` 0–0.4 s
  later. The objective numbers only change by the second event, so Disorder - Quest Tracker waits for quiet and diffs a snapshot.
- There's a stray `QUEST_WATCH_UPDATE` right after `QUEST_ACCEPTED` with no change in the numbers. The snapshot
  diff filters it out.
- `QUEST_WATCH_UPDATE` also fires for untracked quests.
- `C_QuestLog.SortQuestWatches()` (Blizzard calls it on zone changes) never changed the order on Forever.
- Zone events fire all through flight paths. Disorder - Quest Tracker ignores them on a taxi and re-checks on `PLAYER_CONTROL_GAINED`.
- Quest log headers are often wrong for "where is this quest" (Lightforge Iron is under Duskwood but in Wetlands).
  `GetQuestUiMapID` and `C_QuestLog.GetQuestsOnMap` agree with `info.isOnMap`. Some quests have map 0.
- `MAX_QUEST_WATCHES` = 25. At the cap, Blizzard doesn't auto-track newly accepted quests.
- Gaps between progress on a quest being worked: mostly 5–60 s, up to ~280 s on slow quests. Hence 5 minutes.
- Classification is `C_QuestInfoSystem.GetQuestClassification`, not `C_QuestLog`.
- 2026-11-22: `C_QuestLine.GetQuestLineInfo` returns nil for every quest on Forever. No questline data.
- At `QUEST_ACCEPTED` the "npc" unit is already gone (name nil). `QUEST_DETAIL` / `QUEST_COMPLETE` /
  `QUEST_PROGRESS` still have it, with `GetQuestID()`.
- Inside the Stockade: `C_Map.GetBestMapForUnit` is nil, zone text "Stormwind Stockade", log header "The Stockade",
  and most of its quests have quest map 0.

## Open items

- [ ] First in-game run (0.2.0). Check `Disorder_QuestTrackerDB.log` and the probe's ORDER lines.
- [ ] Watch for "action blocked" when using tracker quest items in combat (possible taint from addon re-watching).
- [ ] Not yet checked: does `AddQuestWatch` at 25 fail (current code drops the bottom quest and retries) or push
      the bottom quest out by itself?
- [ ] Pin the quest chain, not just the step? No questline data on Forever, so it would be a same-NPC rule: remember
      the NPC at QUEST_COMPLETE, and if QUEST_DETAIL from the same NPC follows within a few seconds, move the pin.
- [ ] Does a pin end when the quest's objectives are complete? For now: only on untrack or leaving the log.
- [x] Difficulty sub-sort (0.2.0): `C_PlayerInfo.GetContentDifficultyQuestForPlayer`, grey first in the zone group, grey last in the rest, level tie-break.
- [x] "In progress elsewhere" moved below "this zone" (place first, then recency).
- [ ] Not yet checked in game: does the difficulty API return real values on Forever?
- [ ] Options panel (parked 2026-11-26; no slash commands): a panel in Options → AddOns with sliders that show
      their current value, for activeMinutes, quietSeconds, acceptSeconds and retrackSeconds. For now settings are
      changed with `/run Disorder_QuestTrackerDB.retrackSeconds = 0` (no feedback; check with `/run print(Disorder_QuestTrackerDB.retrackSeconds)`).
- [x] "Everything else" is only sorted (and only gets new quests) on zone/login sorts. A turn-in was rebuilding
      all 25: filling the bottom slot means retracking everything above it.
- [x] QuestSortProbe unhooked (AddOns symlink removed 2026-11-26). Source still in ~/Source/QuestSortProbe and its
      SavedVariables file still there; delete both once we're sure we won't need it.
