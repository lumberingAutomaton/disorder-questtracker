# Marquee

A World of Warcraft: Forever addon that keeps the quest tracker in a useful order. The quests you're working on go to the top, then the quests in the zone you're in.

## How it sorts

From top to bottom:

1. **In progress**: any quest whose objectives moved in the last 5 minutes, from any zone. When a quest joins this group it goes to the top. After that it stays put while you keep working on it, so two quests on the same mobs don't keep swapping places. After 5 minutes without progress it drops back down.
2. **This zone**: quests whose objectives are in your current zone.
3. **Everything else**, in the order it was already in.

Other details:

- Accepting a quest doesn't count as progress. Only real objective changes do (e.g. 3/10 → 4/10).
- If an untracked quest makes progress, Marquee tracks it and puts it on top. When the tracker is full (25 quests), the bottom quest makes room.
- "This zone" uses where the quest's objectives are, not the quest log header. Headers often name the quest-giver's zone. The header is only used for quests with no map location, such as some dungeon quests.

## When it moves things

- It waits until quest updates have been quiet for 1.5 seconds, then sorts once.
- It never moves anything in combat or on a flight path. It catches up after the fight or after you land.
- It moves as few quests as possible, usually just one.

It sorts by untracking and retracking quests, like clicking the track checkbox off and on. That puts a quest at the top of Blizzard's own tracker, so the tracker looks and works as normal.

## Install

Copy or symlink this folder into `World of Warcraft/_forever_/Interface/AddOns/Marquee`, then restart the game.

## Settings

There's no options window yet. The 5-minute window and the 1.5-second wait are stored as `activeMinutes` and `quietSeconds` in `MarqueeDB`.

## Compatibility

Interface `16001` (WoW Forever). It doesn't replace or hook any Blizzard tracker code. It only uses the normal track and untrack calls.
