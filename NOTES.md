# Marquee dev notes

## How it works

- Blizzard's tracker draws quests in watch-list order (`QuestObjectiveTrackerMixin:BuildQuestWatchInfos`). The only
  exceptions are Callings and quests with `overridesSortOrder`, which always go first. Campaign quests are their own
  tracker section, so Marquee's order applies inside each section.
- Re-watching a quest (`RemoveQuestWatch` + `AddQuestWatch`) puts it at watch index 1, the top. Checked in game,
  both in the data and on screen.
- `Apply` builds the wanted order: in progress (newest joined first), then zone quests, then the rest (both in
  current order). It finds the smallest k where everything after the first k quests is already in the right relative
  order, then retracks `want[k] .. want[1]`.
- In-progress state is per character (`MarqueeCharDB.active[questID] = { joined, last }`, `time()` based), so it
  survives reloads.
- `MarqueeDB.log` keeps the last 300 actions, for debugging from the SavedVariables file.

## Findings from the probe (QuestSortProbe, 2026-11-20/21)

- Every kill or loot fires `QUEST_WATCH_UPDATE(questID)` first, then `UNIT_QUEST_LOG_CHANGED("player")` 0–0.4 s
  later. The objective numbers only change by the second event, so Marquee waits for quiet and diffs a snapshot.
- There's a stray `QUEST_WATCH_UPDATE` right after `QUEST_ACCEPTED` with no change in the numbers. The snapshot
  diff filters it out.
- `QUEST_WATCH_UPDATE` also fires for untracked quests.
- `C_QuestLog.SortQuestWatches()` (Blizzard calls it on zone changes) never changed the order on Forever.
- Zone events fire all through flight paths. Marquee ignores them on a taxi and re-checks on `PLAYER_CONTROL_GAINED`.
- Quest log headers are often wrong for "where is this quest" (Lightforge Iron is under Duskwood but in Wetlands).
  `GetQuestUiMapID` and `C_QuestLog.GetQuestsOnMap` agree with `info.isOnMap`. Some quests have map 0.
- `MAX_QUEST_WATCHES` = 25. At the cap, Blizzard doesn't auto-track newly accepted quests.
- Gaps between progress on a quest being worked: mostly 5–60 s, up to ~280 s on slow quests. Hence 5 minutes.
- Classification is `C_QuestInfoSystem.GetQuestClassification`, not `C_QuestLog`.

## Open items

- [ ] First in-game run of 0.1.0. Check `MarqueeDB.log` and the probe's ORDER lines.
- [ ] Watch for "action blocked" when using tracker quest items in combat (possible taint from addon re-watching).
- [ ] Not yet checked: does `AddQuestWatch` at 25 fail (current code drops the bottom quest and retries) or push
      the bottom quest out by itself?
- [ ] Sort the zone group by quest level? Undecided: lowest or highest first, and whether "everything else" sorts too.
- [ ] Options panel (no slash commands) for the 5-minute window and the quiet delay.
- [ ] Remove QuestSortProbe (folder, AddOns symlink, SavedVariables file + .bak) after one good Marquee session.
