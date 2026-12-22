# Disorder - Quest Tracker

A World of Warcraft: Forever addon that keeps the quest tracker in a useful order. Quests you pin go to the top, then the ones you're working on, then the quests in the zone you're in.

## How it sorts

From top to bottom:

1. **Pinned**: quests you track yourself. Tick a quest's track box, or untick and re-tick one that's already tracked, and it goes to the top and stays there. The newest pin goes on top. A pin ends when you untrack the quest or it leaves your log.
2. **In progress here**: quests in your current zone whose objectives moved in the last 5 minutes.
3. **This zone**: other quests whose objectives are in your current zone.
4. **In progress elsewhere**: quests in other zones whose objectives moved in the last 5 minutes. Usually these are quests you were working on just before you left a zone.
5. **Everything else**.

The rule is place first, then recency: the top of the tracker is about where you are, and recent progress only decides the order within a place.

"This zone" and "everything else" are sorted by Blizzard's quest colour, the one the tracker uses for quest names. In this zone, grey comes first (do it now or abandon it), then green, yellow, orange and red. In everything else, grey goes to the bottom, since it's not worth a trip. Within a colour, lower-level quests come first. This keeps hard quests from filling the 25 tracker slots while easier ones are left out.

"Everything else" is only sorted when you change zones or log in. In between it keeps its order, and a slot freed by a turn-in stays empty until then. A quest can only be tracked at the top, so sorting that group, or filling a slot at the bottom, means retracking every quest above it.

Disorder - Quest Tracker sorts your whole quest log, not just the quests you track. The tracker shows the top 25, so quests in this zone get tracked when you arrive, and quests near the bottom drop off the tracker when it's full. Pinned and in-progress quests are never the ones that drop off.

In both in-progress groups, a quest joining the group goes to the top. After that it stays put while you keep working on it, so two quests on the same mobs don't keep swapping places. After 5 minutes without progress it drops back down.

Other details:

- Accepting a quest doesn't count as progress or as a pin. Only real objective changes count as progress (e.g. 3/10 → 4/10).
- If you untrack a quest yourself, Disorder - Quest Tracker leaves it untracked, even when it makes progress, until you track it again.
- "This zone" uses where the quest's objectives are, not the quest log header. Headers often name the quest-giver's zone. The header is only used for quests with no map location, and inside dungeons, where the game often has no map. Dungeon names are matched loosely, so the header "The Stockade" counts as "Stormwind Stockade".

## When it moves things

- It waits until quest updates have been quiet for 1.5 seconds, then sorts once.
- After you accept a quest it waits 3 seconds instead, restarting with each accept, so a batch picked up at a quest hub is sorted once. Sorting a quest the moment it's accepted can leave an empty gap in the tracker until a reload.
- It never moves anything in combat or on a flight path. It catches up after the fight or after you land.
- It moves as few quests as possible, usually just one, and retracks them one at a time, 0.1 seconds apart. Bursts of tracker changes seemed to leave empty gaps in the tracker.

It sorts by untracking and retracking quests, like clicking the track checkbox off and on. That puts a quest at the top of Blizzard's own tracker, so the tracker looks and works as normal.

## Install

Copy or symlink this folder into `World of Warcraft/_forever_/Interface/AddOns/Disorder_QuestTracker`, then restart the game.

## Settings

There's no options window yet. Settings are stored in `Disorder_QuestTrackerDB`:

- `activeMinutes` (5): how long a quest stays in progress after its last progress.
- `quietSeconds` (1.5): wait after quest updates go quiet before sorting.
- `acceptSeconds` (3): wait after accepting a quest instead, restarting with each accept.
- `retrackSeconds` (0.1): pause between retracks while rebuilding the list. 0 does it all at once.

## Compatibility

Interface `16001` (WoW Forever). It doesn't replace or hook any Blizzard tracker code. It only uses the normal track and untrack calls.
