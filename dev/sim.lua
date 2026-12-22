-- Offline test of the Disorder - Quest Tracker sort against a mocked tracker. Not loaded by the game.
-- Usage: lua dev/sim.lua QuestTracker.lua [watch cap] [retrack seconds]
local MAX = arg[2] and tonumber(arg[2]) or 25
local watch = {}   -- watch list, index 1 = top of the tracker
local logList = {} -- quest log in order: { id = , header = }
local objs = {}    -- questID -> fulfilled count
local zoneOf = {}  -- questID -> quest uiMapID (0 = none)
local clock, timers, handlers = 1000, {}, nil
local here, zoneName, instanceName = 1, "Z1", nil

local function idx(id) for i, v in ipairs(watch) do if v == id then return i end end end
local function inLog(id) for _, q in ipairs(logList) do if q.id == id then return true end end end

wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
C_QuestLog = {
	GetNumQuestWatches = function() return #watch end,
	GetQuestIDForQuestWatchIndex = function(i) return watch[i] end,
	GetQuestWatchType = function(id) return idx(id) and 0 or nil end,
	AddQuestWatch = function(id)
		if idx(id) or #watch >= MAX then return false end
		table.insert(watch, 1, id); handlers(nil, "QUEST_WATCH_LIST_CHANGED", id, true); return true
	end,
	RemoveQuestWatch = function(id)
		local i = idx(id)
		if i then table.remove(watch, i); handlers(nil, "QUEST_WATCH_LIST_CHANGED", id, false) end
	end,
	GetLogIndexForQuestID = function(id) return inLog(id) and 1 or nil end,
	GetQuestObjectives = function(id) return { { numFulfilled = objs[id] or 0, numRequired = 10, finished = false } } end,
	IsComplete = function() return false end,
	GetNumQuestLogEntries = function() return #logList end,
	GetInfo = function(i)
		local q = logList[i]
		return q.isHeader and { isHeader = true, title = q.title } or { questID = q.id, title = "q" .. q.id }
	end,
	GetQuestsOnMap = function() return {} end,
	GetQuestDifficultyLevel = function(id) return lvl[id] end,
}
C_Map = {
	GetBestMapForUnit = function() return here end,
	GetMapInfo = function() return { mapType = 3, parentMapID = 0 } end,
}
Enum = { UIMapType = { Zone = 3 } }
diff, lvl = {}, {}
C_PlayerInfo = { GetContentDifficultyQuestForPlayer = function(id) return diff[id] end }
Constants = { QuestWatchConsts = { MAX_QUEST_WATCHES = MAX } }
GetQuestUiMapID = function(id) return zoneOf[id] or 0 end
GetZoneText = function() return zoneName end
GetRealZoneText = function() return zoneName end
IsInInstance = function() return instanceName ~= nil end
GetInstanceInfo = function() return instanceName end
inCombat = false
InCombatLockdown = function() return inCombat end
UnitOnTaxi = function() return false end
GetTime = function() return clock end
time = function() return math.floor(clock) end
date = function() return "" end
C_Timer = {
	NewTimer = function(d, f)
		local t = { at = clock + d, f = f }
		t.Cancel = function() t.dead = true end
		timers[#timers + 1] = t
		return t
	end,
}
C_Timer.After = function(d, f) C_Timer.NewTimer(d, f) end
CreateFrame = function()
	return { SetScript = function(_, _, f) handlers = f end, RegisterEvent = function() end, UnregisterEvent = function() end }
end

local function advance(sec)
	local target = clock + sec
	while true do
		local best
		for _, t in ipairs(timers) do
			if not t.dead and t.at <= target and (not best or t.at < best.at) then best = t end
		end
		if not best then break end
		clock = best.at; best.dead = true; best.f()
	end
	clock = target
end
local function ev(e, ...) handlers(nil, e, ...) end
local function progress(id)
	objs[id] = (objs[id] or 0) + 1
	ev("QUEST_WATCH_UPDATE", id) advance(0.2) ev("UNIT_QUEST_LOG_CHANGED", "player") advance(3)
end
local passed, failed = 0, 0
local function expect(label, want)
	local got = table.concat(watch, ",")
	if got == want then passed = passed + 1; print("PASS " .. label)
	else failed = failed + 1; print("FAIL " .. label .. "\n     got  " .. got .. "\n     want " .. want) end
end
-- Build the log: { header, id, id, ... } groups.
local function setLog(groups)
	logList = {}
	for _, g in ipairs(groups) do
		logList[#logList + 1] = { isHeader = true, title = g[1] }
		for i = 2, #g do logList[#logList + 1] = { id = g[i], header = g[1] } end
	end
end

if arg[3] then Disorder_QuestTrackerDB = { retrackSeconds = tonumber(arg[3]) } end
assert(loadfile(arg[1]))("Disorder_QuestTracker")
ev("ADDON_LOADED", "Disorder_QuestTracker")

-- Quests 1-7. Zone 1 quests: 3, 5. Watched 1-6; 7 is untracked.
setLog({ { "Z1", 3, 5 }, { "Z2", 1, 2, 4, 6, 7 } })
zoneOf = { [1] = 2, [2] = 2, [3] = 1, [4] = 2, [5] = 1, [6] = 2, [7] = 2 }
watch = { 1, 2, 3, 4, 5, 6 }

ev("PLAYER_ENTERING_WORLD") advance(5)
expect("login: zone quests on top, untracked 7 tracked at the bottom", "3,5,1,2,4,6,7")
progress(4) expect("4 (elsewhere) progresses -> below the zone quests", "3,5,4,1,2,6,7")
progress(5) expect("5 (here) progresses -> top", "5,3,4,1,2,6,7")
progress(3) expect("3 (here) joins -> top of the here group", "3,5,4,1,2,6,7")
progress(6) expect("6 (elsewhere) joins -> top of elsewhere, below the here group", "3,5,6,4,1,2,7")
progress(5) progress(3) progress(6) expect("more progress: nothing moves", "3,5,6,4,1,2,7")

C_QuestLog.RemoveQuestWatch(4) advance(3)
expect("you untrack 4: it stays gone", "3,5,6,1,2,7")
progress(4) expect("4 progresses: not re-tracked", "3,5,6,1,2,7")
C_QuestLog.RemoveQuestWatch(2) C_QuestLog.AddQuestWatch(2) advance(3)
expect("you re-tick 2: pinned on top", "2,3,5,6,1,7")
progress(7) expect("7 (elsewhere) joins", "2,3,5,7,6,1")

-- Accept quest 8: the game auto-tracks it. It must not become a pin.
table.insert(logList, { id = 8, header = "Z2" }) zoneOf[8] = 2
C_QuestLog.AddQuestWatch(8) ev("QUEST_ACCEPTED", 8) advance(6)
progress(1) expect("8 isn't pinned; 1 joins the elsewhere group", "2,3,5,1,7,6,8")
C_QuestLog.AddQuestWatch(4) advance(3)
expect("you track 4 again: newest pin on top", "4,2,3,5,1,7,6,8")

-- Enter a dungeon: no player map, instance name differs from the log header.
-- 9 and 10 have no quest map; 11's map is the city outside. All untracked.
table.insert(logList, { isHeader = true, title = "The Stockade" })
for _, id in ipairs({ 9, 10, 11 }) do table.insert(logList, { id = id, header = "The Stockade" }) end
zoneOf[9], zoneOf[10], zoneOf[11] = 0, 0, 5
here, zoneName, instanceName = nil, "Stormwind Stockade", "Stormwind Stockade"
ev("ZONE_CHANGED_NEW_AREA")
if (Disorder_QuestTrackerDB.retrackSeconds or 0) > 0 then
	-- A fight starts partway through the step-by-step sort: it stops, and finishes after the fight.
	advance(1.5 + 0.25) inCombat = true advance(5)
	local mid = table.concat(watch, ",")
	expect("combat mid-sort: it stopped partway", (mid ~= "4,2,1,7,6,3,5,8" and mid ~= "4,2,9,10,11,1,7,6,3,5,8") and mid or "")
	inCombat = false ev("PLAYER_REGEN_ENABLED")
end
advance(3)
expect("dungeon: its quests right below pins, above in progress elsewhere",
	"4,2,9,10,11,1,7,6,3,5,8")

advance(6 * 60) -- in-progress expires
here, zoneName, instanceName = 1, "Z1", nil
ev("ZONE_CHANGED_NEW_AREA") advance(3)
expect("back in zone 1 after expiry: pins, then zone 1 quests, then the rest",
	"4,2,3,5,9,10,11,1,7,6,8")

-- Difficulty: zone 1 gets 12 (red), 13 (grey), 14 (green, level 20), 15 (green, level 18).
for _, id in ipairs({ 12, 13, 14, 15 }) do table.insert(logList, 2, { id = id, header = "Z1" }); zoneOf[id] = 1 end
diff = { [12] = 4, [13] = 0, [14] = 1, [15] = 1, [3] = 2, [5] = 2 }
lvl = { [14] = 20, [15] = 18 }
ev("PLAYER_ENTERING_WORLD") advance(5)
expect("zone quests by difficulty: grey, green (lower level first), yellow, red",
	"4,2,13,15,14,3,5,12,9,10,11,1,7,6,8")

-- The rest: grey goes last. 16 (grey) and 17 (green) are in zone 2.
for _, id in ipairs({ 16, 17 }) do table.insert(logList, { id = id, header = "Z2" }); zoneOf[id] = 2 end
diff[16], diff[17] = 0, 1
ev("PLAYER_ENTERING_WORLD") advance(8)
expect("the rest: green before unknown, grey at the bottom",
	"4,2,13,15,14,3,5,12,17,9,10,11,1,7,6,8,16")

-- Accept a zone 1 quest while the tracker is at the cap: it is sorted in without a zone change.
local full = {}
for i = 100, 99 + MAX do full[#full + 1] = i; table.insert(logList, { id = i, header = "Z9" }); zoneOf[i] = 9 end
watch = full
table.insert(logList, 2, { id = 18, header = "Z1" }) zoneOf[18] = 1
local before = table.concat(watch, ",")
ev("QUEST_ACCEPTED", 18) advance(2.5)
expect("accept: nothing moves for the first few seconds", before)
advance(6)
expect("accept at the cap: 18 sorted into the zone group; the rest left as it was",
	"13,15,14,3,5,18,12,100,101,102,103,104,105,106,107,108,109,110,111,112,113,114,115,116,117")

-- Turn in 13: a slot frees up, but nothing is pulled in to fill it, so nothing is retracked.
for i, q in ipairs(logList) do if q.id == 13 then table.remove(logList, i) break end end
C_QuestLog.RemoveQuestWatch(13) ev("QUEST_REMOVED", 13)
local nLog = #Disorder_QuestTrackerDB.log
advance(4)
expect("turn-in: no rebuild, the slot stays free",
	(#Disorder_QuestTrackerDB.log == nLog and "" or Disorder_QuestTrackerDB.log[#Disorder_QuestTrackerDB.log] .. " / ") .. table.concat(watch, ","))
for _, l in ipairs(Disorder_QuestTrackerDB.log) do if os.getenv("SIMLOG") then print("  log " .. l) end end
print(("%d passed, %d failed"):format(passed, failed))
if MAX < 25 then print("(cap " .. MAX .. ")") end
os.exit(failed == 0 and 0 or 1)
