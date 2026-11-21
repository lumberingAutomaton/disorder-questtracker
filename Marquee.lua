-- Marquee: sorts the quest tracker.
--
-- Tracker order (top to bottom):
--   1. In progress: quests with objective progress in the last few minutes, from any zone.
--      Newest to join is on top. A quest keeps its place while it stays in progress.
--   2. Quests in the current zone.
--   3. Everything else, in the order it was already in.
--
-- How: the tracker draws quests in watch-list order, and re-watching a quest puts it at the top
-- of that list. So Marquee untracks and retracks quests, as few as it can, from the bottom of the
-- wanted order upward. It waits for quest events to go quiet, never does it in combat, and
-- ignores zone changes while on a flight path.

local ADDON = ...

local DEFAULTS = {
	activeMinutes = 5, -- how long a quest stays "in progress" after its last progress
	quietSeconds = 1.5, -- wait this long after the last quest event before acting
}

local db, char -- MarqueeDB (account), MarqueeCharDB (per character)
local frame = CreateFrame("Frame")

-- Debug log, kept short. Saved so it can be read from the SavedVariables file.
local function Log(fmt, ...)
	local log = db.log
	log[#log + 1] = date("%H:%M:%S ") .. (select("#", ...) > 0 and fmt:format(...) or fmt)
	while #log > 300 do table.remove(log, 1) end
end

-- Watch list -------------------------------------------------------------------------------------

local function WatchOrder()
	local ids = {}
	for i = 1, C_QuestLog.GetNumQuestWatches() do
		local id = C_QuestLog.GetQuestIDForQuestWatchIndex(i)
		if id then ids[#ids + 1] = id end
	end
	return ids
end

local function IsWatched(questID)
	return C_QuestLog.GetQuestWatchType(questID) ~= nil
end

local function InLog(questID)
	return C_QuestLog.GetLogIndexForQuestID(questID) ~= nil
end

-- Objective snapshots: progress only counts if the numbers really changed ------------------------

local snapshots = {} -- questID -> objective string

local function Snapshot(questID)
	local parts = {}
	for _, o in ipairs(C_QuestLog.GetQuestObjectives(questID) or {}) do
		parts[#parts + 1] = (o.numFulfilled or 0) .. "/" .. (o.numRequired or 0) .. (o.finished and "f" or "")
	end
	if C_QuestLog.IsComplete(questID) then parts[#parts + 1] = "c" end
	return table.concat(parts, ",")
end

local function SnapshotAll()
	wipe(snapshots)
	for i = 1, C_QuestLog.GetNumQuestLogEntries() do
		local info = C_QuestLog.GetInfo(i)
		if info and not info.isHeader and info.questID and info.questID > 0 then
			snapshots[info.questID] = Snapshot(info.questID)
		end
	end
end

-- In-progress group --------------------------------------------------------------------------------

local function IsActive(questID)
	local a = char.active[questID]
	return a and (time() - a.last) <= db.activeMinutes * 60
end

-- Real progress on a quest. Returns true if it just joined the group (needs moving to the top).
local function OnProgress(questID)
	local now = time()
	if IsActive(questID) then
		char.active[questID].last = now
		return false
	end
	char.active[questID] = { joined = now, last = now }
	return true
end

local function ActiveSorted()
	local list = {}
	for id in pairs(char.active) do
		if IsActive(id) and InLog(id) then list[#list + 1] = id end
	end
	table.sort(list, function(a, b)
		local ja, jb = char.active[a].joined, char.active[b].joined
		if ja ~= jb then return ja > jb end -- newest first
		return a < b
	end)
	return list
end

local function PruneActive()
	for id in pairs(char.active) do
		if not IsActive(id) or not InLog(id) then char.active[id] = nil end
	end
end

-- Zones --------------------------------------------------------------------------------------------

-- Walk up from a subzone, city or dungeon map to its zone.
local function ZoneOf(mapID)
	local guard = 0
	while mapID and guard < 10 do
		local mi = C_Map.GetMapInfo(mapID)
		if not mi or mi.mapType <= Enum.UIMapType.Zone or not mi.parentMapID or mi.parentMapID == 0 then
			return mapID
		end
		mapID = mi.parentMapID
		guard = guard + 1
	end
	return mapID
end

-- Returns a function telling whether a quest belongs to the zone you're in.
-- Uses the quest's own map (where its objectives are). The quest log header is only a fallback
-- for quests with no map, because headers often name the quest-giver's zone instead.
local function ZoneTester()
	local here = ZoneOf(C_Map.GetBestMapForUnit("player"))
	local onMap, headers = {}, {}
	if here then
		for _, q in ipairs(C_QuestLog.GetQuestsOnMap(here) or {}) do
			if q.questID then onMap[q.questID] = true end
		end
	end
	local header
	for i = 1, C_QuestLog.GetNumQuestLogEntries() do
		local info = C_QuestLog.GetInfo(i)
		if info then
			if info.isHeader then header = info.title
			elseif info.questID then headers[info.questID] = header end
		end
	end
	local zoneName = GetZoneText()
	return function(questID)
		if onMap[questID] then return true end
		local m = GetQuestUiMapID and GetQuestUiMapID(questID)
		if m and m > 0 then return here ~= nil and ZoneOf(m) == here end
		return headers[questID] ~= nil and headers[questID] == zoneName
	end
end

-- Applying the order -------------------------------------------------------------------------------

local function Track(questID, keep)
	if IsWatched(questID) then return true end
	if C_QuestLog.AddQuestWatch(questID) and IsWatched(questID) then return true end
	-- Probably full. Drop the bottom-most quest that isn't one we're placing, then try again.
	local order = WatchOrder()
	for i = #order, 1, -1 do
		local id = order[i]
		if not keep[id] then
			C_QuestLog.RemoveQuestWatch(id)
			Log("tracker full: untracked %d to make room for %d", id, questID)
			C_QuestLog.AddQuestWatch(questID)
			return IsWatched(questID)
		end
	end
	return false
end

local function Retrack(questID, keep)
	if IsWatched(questID) then C_QuestLog.RemoveQuestWatch(questID) end
	return Track(questID, keep)
end

-- Is `want` in the same relative order inside `have`? (Items of want missing from have fail.)
local function InOrder(want, from, have)
	local pos = {}
	for i, id in ipairs(have) do pos[id] = i end
	local last = 0
	for i = from, #want do
		local p = pos[want[i]]
		if not p or p < last then return false end
		last = p
	end
	return true
end

local function Apply(reason)
	PruneActive()
	local current = WatchOrder()
	local inZone = ZoneTester()

	-- Wanted order: in-progress, then zone quests, then the rest (both in their current order).
	local want, placed = {}, {}
	local prefix = 0
	for _, id in ipairs(ActiveSorted()) do
		want[#want + 1] = id; placed[id] = true
	end
	for _, id in ipairs(current) do
		if not placed[id] and inZone(id) then want[#want + 1] = id; placed[id] = true end
	end
	prefix = #want
	for _, id in ipairs(current) do
		if not placed[id] then want[#want + 1] = id; placed[id] = true end
	end

	-- Find the fewest top quests to retrack: the smallest k such that everything after the first k
	-- is already in the right relative order. Then retrack want[k], ..., want[1] (each lands on top).
	local k = 0
	while k < prefix and not InOrder(want, k + 1, current) do k = k + 1 end
	if k == 0 then return end

	local keep = {}
	for i = 1, prefix do keep[want[i]] = true end
	for i = k, 1, -1 do Retrack(want[i], keep) end
	Log("%s: retracked %d (%s)", reason, k, table.concat(want, ",", 1, k))
end

-- Scheduling ---------------------------------------------------------------------------------------

local pending = {} -- questIDs with a QUEST_WATCH_UPDATE since the last check
local wantApply -- reason string, or nil
local timer

local function CanApply()
	return not InCombatLockdown() and not UnitOnTaxi("player")
end

local function Flush()
	timer = nil
	-- Turn pending updates into progress, but only where the numbers really changed.
	for id in pairs(pending) do
		if InLog(id) then
			local now = Snapshot(id)
			if snapshots[id] ~= nil and snapshots[id] ~= now then
				if OnProgress(id) then wantApply = wantApply or "progress" end
			end
			snapshots[id] = now
		end
	end
	wipe(pending)
	if wantApply and CanApply() then
		local reason = wantApply
		wantApply = nil
		Apply(reason)
	end
end

-- (Re)start the quiet timer: Flush runs once events have stopped for quietSeconds.
local function Schedule()
	if timer then timer:Cancel() end
	timer = C_Timer.NewTimer(db.quietSeconds, Flush)
end

-- Events -------------------------------------------------------------------------------------------

local lastZone

local function OnEvent(_, event, ...)
	if event == "ADDON_LOADED" then
		if ... ~= ADDON then return end
		MarqueeDB = MarqueeDB or {}
		MarqueeCharDB = MarqueeCharDB or {}
		db, char = MarqueeDB, MarqueeCharDB
		for k, v in pairs(DEFAULTS) do if db[k] == nil then db[k] = v end end
		db.log = db.log or {}
		char.active = char.active or {}
		frame:UnregisterEvent("ADDON_LOADED")
		return
	end

	if event == "PLAYER_ENTERING_WORLD" then
		C_Timer.After(2, function()
			SnapshotAll()
			lastZone = ZoneOf(C_Map.GetBestMapForUnit("player"))
			wantApply = "login"
			Schedule()
		end)
	elseif event == "QUEST_WATCH_UPDATE" then
		local id = ...
		if id then pending[id] = true end
		Schedule()
	elseif event == "UNIT_QUEST_LOG_CHANGED" or event == "QUEST_LOG_UPDATE" then
		-- Only extend the wait while a quest update is still settling; QUEST_LOG_UPDATE fires a lot.
		if (event ~= "UNIT_QUEST_LOG_CHANGED" or ... == "player") and next(pending) then Schedule() end
	elseif event == "QUEST_ACCEPTED" then
		local id = ...
		-- Accepting doesn't count as progress; just record the starting numbers.
		C_Timer.After(0.5, function() if id and InLog(id) then snapshots[id] = Snapshot(id) end end)
	elseif event == "QUEST_REMOVED" then
		local id = ...
		if id then snapshots[id] = nil; char.active[id] = nil; pending[id] = nil end
	elseif event == "ZONE_CHANGED_NEW_AREA" or event == "ZONE_CHANGED" then
		if UnitOnTaxi("player") then return end -- flights cross many zones; sort after landing
		local z = ZoneOf(C_Map.GetBestMapForUnit("player"))
		if z ~= lastZone then
			lastZone = z
			wantApply = "zone"
			Schedule()
		end
	elseif event == "PLAYER_CONTROL_GAINED" then -- landing from a flight, among other things
		local z = ZoneOf(C_Map.GetBestMapForUnit("player"))
		if z ~= lastZone then lastZone = z; wantApply = "zone" end
		if wantApply then Schedule() end
	elseif event == "PLAYER_REGEN_ENABLED" then
		if wantApply then Schedule() end
	end
end

frame:SetScript("OnEvent", OnEvent)
frame:RegisterEvent("ADDON_LOADED")
for _, e in ipairs({
	"PLAYER_ENTERING_WORLD", "QUEST_WATCH_UPDATE", "UNIT_QUEST_LOG_CHANGED", "QUEST_LOG_UPDATE",
	"QUEST_ACCEPTED", "QUEST_REMOVED", "ZONE_CHANGED_NEW_AREA", "ZONE_CHANGED",
	"PLAYER_CONTROL_GAINED", "PLAYER_REGEN_ENABLED",
}) do frame:RegisterEvent(e) end
