-- Disorder - Quest Tracker: sorts the quest tracker.
--
-- Tracker order (top to bottom):
--   1. Pinned: quests you tracked yourself. Newest pin on top. A pin ends when you untrack the
--      quest or it leaves your log.
--   2. In progress here: quests in this zone with objective progress in the last few minutes.
--   3. In progress elsewhere: the same, for quests in other zones.
--      In both in-progress groups the newest to join is on top, and a quest keeps its place
--      while it stays in progress.
--   4. Quests in the current zone.
--   5. Everything else, in the order it was already in.
--
-- A quest you untrack yourself isn't re-tracked by progress until you track it again.
--
-- How: the tracker draws quests in watch-list order, and re-watching a quest puts it at the top
-- of that list. So Disorder - Quest Tracker untracks and retracks quests, as few as it can, from the bottom of the
-- wanted order upward. It waits for quest events to go quiet, never does it in combat, and
-- ignores zone changes while on a flight path.

local ADDON = ...

local DEFAULTS = {
	activeMinutes = 5, -- how long a quest stays "in progress" after its last progress
	quietSeconds = 1.5, -- wait this long after the last quest event before acting
	acceptSeconds = 3, -- after accepting a quest, wait this long instead (restarts on each accept)
	retrackSeconds = 0.1, -- pause between retracks while rebuilding the list; 0 = all at once
}

local db, char -- Disorder_QuestTrackerDB (account), Disorder_QuestTrackerCharDB (per character)
local frame = CreateFrame("Frame")

-- Debug log, kept short. Saved so it can be read from the SavedVariables file.
local function Log(fmt, ...)
	local log = db.log
	log[#log + 1] = date("%H:%M:%S ") .. (select("#", ...) > 0 and fmt:format(...) or fmt)
	while #log > 300 do table.remove(log, 1) end
end

-- Run f, writing any error to the log instead of failing silently (script errors are off by default).
local lastError
local function Guard(f)
	return function(...)
		local ok, err = xpcall(f, debugstack and function(e) return tostring(e) .. "\n" .. debugstack(2, 4, 0) end
			or tostring, ...)
		if not ok and db and err ~= lastError then lastError = err; Log("error: %s", err) end
	end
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
		if IsActive(id) and InLog(id) and not char.pinned[id] and not (char.ignored[id] and not IsWatched(id)) then
			list[#list + 1] = id
		end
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
	for id in pairs(char.pinned) do
		if not InLog(id) or not IsWatched(id) then char.pinned[id] = nil end
	end
	for id in pairs(char.ignored) do
		if not InLog(id) then char.ignored[id] = nil end
	end
end

local function PinnedSorted()
	local list = {}
	for id in pairs(char.pinned) do list[#list + 1] = id end
	table.sort(list, function(a, b)
		local pa, pb = char.pinned[a], char.pinned[b]
		if pa ~= pb then return pa > pb end -- newest pin first
		return a < b
	end)
	return list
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
-- Loose place-name match: "The Stockade" matches "Stormwind Stockade". Lowercase, drop a
-- leading "the" and punctuation, then accept equal names or one containing the other.
local function Norm(name)
	if type(name) ~= "string" then return nil end
	name = name:lower():gsub("^the%s+", ""):gsub("[%p]", ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
	return name ~= "" and name or nil
end

local function SamePlace(a, b)
	a, b = Norm(a), Norm(b)
	if not a or not b then return false end
	if a == b then return true end
	if #a < 4 or #b < 4 then return false end
	return a:find(b, 1, true) ~= nil or b:find(a, 1, true) ~= nil
end

-- Log quests Disorder - Quest Tracker may show: real quests, not headers, hidden or world/bonus tasks.
local function LogQuests()
	local list, header = {}, nil
	for i = 1, C_QuestLog.GetNumQuestLogEntries() do
		local info = C_QuestLog.GetInfo(i)
		if info then
			if info.isHeader then
				header = info.title
			elseif info.questID and info.questID > 0 and not info.isHidden and not info.isTask and not info.isBounty then
				list[#list + 1] = { id = info.questID, header = header }
			end
		end
	end
	return list
end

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
	-- Place names to match quest log headers against. In a dungeon the game often has no map,
	-- and its name differs from the log header ("Stormwind Stockade" vs "The Stockade").
	local names = { GetZoneText(), GetRealZoneText() }
	local inInstance = IsInInstance()
	if inInstance then names[#names + 1] = (GetInstanceInfo()) end
	local function HeaderHere(questID)
		local h = headers[questID]
		if not h then return false end
		for _, n in ipairs(names) do if SamePlace(h, n) then return true end end
		return false
	end
	return function(questID)
		if onMap[questID] then return true end
		local m = GetQuestUiMapID and GetQuestUiMapID(questID)
		if m and m > 0 and here then return ZoneOf(m) == here or (inInstance and HeaderHere(questID)) end
		-- No quest map, or no player map (dungeons): fall back to the log header.
		return HeaderHere(questID)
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

local applying = false -- true while Disorder - Quest Tracker itself is changing the watch list
local running -- the sort currently retracking step by step, if any
local wantApply -- reason string for the next sort, or nil

-- Nothing moves in combat (secure quest item buttons) or on a flight path.
local function CanApply()
	return not InCombatLockdown() and not UnitOnTaxi("player")
end


local function MaxWatches()
	return Constants and Constants.QuestWatchConsts and Constants.QuestWatchConsts.MAX_QUEST_WATCHES or 25
end

-- Disorder - Quest Tracker sorts the whole quest log; the tracker shows the top MaxWatches() of it.
-- Blizzard's colour band: 0 grey, 1 green, 2 yellow, 3 orange, 4 red. Unknown sorts after yellow.
local function Difficulty(id)
	local f = C_PlayerInfo and C_PlayerInfo.GetContentDifficultyQuestForPlayer
	local ok, d = pcall(f or error, id)
	if ok and type(d) == "number" and not (issecretvalue and issecretvalue(d)) then return d end
	return 2.5
end

local function Level(id)
	local f = C_QuestLog.GetQuestDifficultyLevel
	local ok, l = pcall(f or error, id)
	if ok and type(l) == "number" and not (issecretvalue and issecretvalue(l)) then return l end
	return 0
end

local function Apply(reason)
	PruneActive()
	local current = WatchOrder()
	local inZone = ZoneTester()
	local logQuests = LogQuests()

	-- Wanted order: pinned, in progress here, zone quests, in progress elsewhere, the rest.
	-- Place first, then recency. Zone and rest are sorted by difficulty (grey first here, last in the rest), then
	-- level, then tracked quests in their current order, then untracked ones in log order.
	-- Quests you untracked yourself are left out unless pinned or in progress.
	local want, placed = {}, {}
	local function Add(id) want[#want + 1] = id; placed[id] = true end
	for _, id in ipairs(PinnedSorted()) do Add(id) end
	local active = ActiveSorted()
	for _, id in ipairs(active) do if inZone(id) then Add(id) end end
	local function Group(test, greyLast)
		local g = {}
		for _, id in ipairs(current) do
			if not placed[id] and test(id) then g[#g + 1] = id; placed[id] = true end
		end
		for _, q in ipairs(logQuests) do
			local id = q.id
			if not placed[id] and not IsWatched(id) and not char.ignored[id] and test(id) then
				g[#g + 1] = id; placed[id] = true
			end
		end
		local key = {}
		for i, id in ipairs(g) do
			local d = Difficulty(id)
			if greyLast and d == 0 then d = 5 end
			key[id] = { d, Level(id), i }
		end
		table.sort(g, function(a, b)
			local x, y = key[a], key[b]
			if x[1] ~= y[1] then return x[1] < y[1] end
			if x[2] ~= y[2] then return x[2] < y[2] end
			return x[3] < y[3]
		end)
		for _, id in ipairs(g) do want[#want + 1] = id end
	end
	Group(inZone)
	for _, id in ipairs(active) do if not placed[id] then Add(id) end end
	if reason == "zone" or reason == "login" then
		Group(function() return true end, true)
	else
		-- Between zone changes, leave "everything else" as it is: no difficulty sort and no new
		-- quests pulled in. Either would mean retracking everything above it (a quest can only be
		-- tracked at the top), so a single turn-in could rebuild the whole tracker.
		for _, id in ipairs(current) do if not placed[id] then Add(id) end end
	end

	-- Only the top of the list fits in the tracker.
	local max = MaxWatches()
	for i = #want, max + 1, -1 do want[i] = nil end
	local wanted = {}
	for _, id in ipairs(want) do wanted[id] = true end

	-- Tracked quests that no longer fit get untracked (bottom of the list first).
	local drop, kept = {}, {}
	for _, id in ipairs(current) do
		if wanted[id] then kept[#kept + 1] = id else drop[#drop + 1] = id end
	end

	-- Fewest retracks: the smallest k such that everything after the first k quests is already
	-- tracked and in the right relative order. Then retrack want[k] .. want[1] (each lands on top).
	local k = 0
	while k < #want and not InOrder(want, k + 1, kept) do k = k + 1 end
	if k == 0 and #drop == 0 then return end

	-- Untrack what no longer fits now, then retrack want[k] .. want[1], one every retrackSeconds
	-- (a burst of tracker changes seems to leave the tracker drawing empty gaps).
	local function Step(f)
		applying = true
		local ok, err = pcall(f)
		applying = false
		if not ok then Log("error: %s", tostring(err)) end
	end
	Step(function() for i = #drop, 1, -1 do C_QuestLog.RemoveQuestWatch(drop[i]) end end)
	local function Done()
		-- Read the result back: if the game's watch list isn't what we asked for, say so.
		local got = WatchOrder()
		for i, id in ipairs(want) do
			if got[i] ~= id then
				Log("mismatch at #%d: wanted %s, got %s (wanted %s / got %s)", i, tostring(id), tostring(got[i]),
					table.concat(want, ",", i, math.min(#want, i + 4)), table.concat(got, ",", i, math.min(#got, i + 4)))
				break
			end
		end
		Log("%s: retracked %d (%s)%s", reason, k, table.concat(want, ",", 1, k),
			#drop > 0 and (", untracked " .. table.concat(drop, ",")) or "")
	end
	local delay = db.retrackSeconds or 0
	if delay <= 0 then
		Step(function() for i = k, 1, -1 do Retrack(want[i], wanted) end end)
		return Done()
	end
	local run = {}
	running = run
	local i = k
	local function Next()
		if running ~= run then return end -- a newer sort took over
		if not CanApply() then -- combat or a flight: stop, and sort again afterwards
			running = nil
			wantApply = wantApply or reason
			return
		end
		Step(function() Retrack(want[i], wanted) end)
		i = i - 1
		if i >= 1 then C_Timer.After(delay, Guard(Next)) else running = nil; Done() end
	end
	Next()
end

-- Scheduling ---------------------------------------------------------------------------------------

local pending = {} -- questIDs with a QUEST_WATCH_UPDATE since the last check
local timer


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
-- After accepting a quest, wait longer: right after accept the game may not have the quest's
-- details yet, and retracking it then can leave an empty block in the tracker until a reload.
local holdUntil = 0
local function Schedule()
	if timer then timer:Cancel() end
	timer = C_Timer.NewTimer(math.max(db.quietSeconds, holdUntil - GetTime()), Guard(Flush))
end

-- Events -------------------------------------------------------------------------------------------

local lastZone
local acceptedAt = {} -- questID -> GetTime() of QUEST_ACCEPTED

local function OnEvent(_, event, ...)
	if event == "ADDON_LOADED" then
		if ... ~= ADDON then return end
		Disorder_QuestTrackerDB = Disorder_QuestTrackerDB or {}
		Disorder_QuestTrackerCharDB = Disorder_QuestTrackerCharDB or {}
		db, char = Disorder_QuestTrackerDB, Disorder_QuestTrackerCharDB
		for k, v in pairs(DEFAULTS) do if db[k] == nil then db[k] = v end end
		db.log = db.log or {}
		char.active = char.active or {}
		char.pinned = char.pinned or {} -- questID -> time() pinned
		char.ignored = char.ignored or {} -- questID -> true: you untracked it, progress won't re-track it
		frame:UnregisterEvent("ADDON_LOADED")
		return
	end

	if event == "PLAYER_ENTERING_WORLD" then
		C_Timer.After(2, Guard(function()
			SnapshotAll()
			lastZone = ZoneOf(C_Map.GetBestMapForUnit("player"))
			wantApply = "login"
			Schedule()
		end))
	elseif event == "QUEST_WATCH_UPDATE" then
		local id = ...
		if id then pending[id] = true end
		Schedule()
	elseif event == "UNIT_QUEST_LOG_CHANGED" or event == "QUEST_LOG_UPDATE" then
		-- Only extend the wait while a quest update is still settling; QUEST_LOG_UPDATE fires a lot.
		if (event ~= "UNIT_QUEST_LOG_CHANGED" or ... == "player") and next(pending) then Schedule() end
	elseif event == "QUEST_WATCH_LIST_CHANGED" then
		local id, added = ...
		if applying or not id then return end -- our own change, or Blizzard's zone sort (no args)
		if added then
			-- Accepting a quest auto-tracks it, and QUEST_ACCEPTED arrives right after. Wait a
			-- moment so that case isn't mistaken for you ticking the box.
			C_Timer.After(0.5, Guard(function()
				if acceptedAt[id] and GetTime() - acceptedAt[id] < 2 then return end
				if not IsWatched(id) then return end
				char.pinned[id] = time()
				char.ignored[id] = nil
				Log("pinned %d", id)
				wantApply = wantApply or "pin"
				Schedule()
			end))
		else
			-- You untracked it (or it was turned in; QUEST_REMOVED cleans that up).
			char.pinned[id] = nil
			char.ignored[id] = true
		end
	elseif event == "QUEST_ACCEPTED" then
		local id = ...
		if id then acceptedAt[id] = GetTime() end
		-- Accepting doesn't count as progress; just record the starting numbers.
		C_Timer.After(0.5, Guard(function() if id and InLog(id) then snapshots[id] = Snapshot(id) end end))
		-- It still needs a place in the order (at 25 tracked, the game won't track it at all).
		wantApply = wantApply or "accept"
		holdUntil = GetTime() + db.acceptSeconds -- each accept restarts it, so a batch sorts once
		Schedule()
	elseif event == "QUEST_REMOVED" then
		local id = ...
		if id then
			snapshots[id] = nil; char.active[id] = nil; pending[id] = nil
			char.pinned[id] = nil; char.ignored[id] = nil; acceptedAt[id] = nil
			-- A slot may have opened up.
			wantApply = wantApply or "removed"
			Schedule()
		end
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

frame:SetScript("OnEvent", Guard(OnEvent))
frame:RegisterEvent("ADDON_LOADED")
for _, e in ipairs({
	"PLAYER_ENTERING_WORLD", "QUEST_WATCH_UPDATE", "UNIT_QUEST_LOG_CHANGED", "QUEST_LOG_UPDATE",
	"QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_WATCH_LIST_CHANGED", "ZONE_CHANGED_NEW_AREA", "ZONE_CHANGED",
	"PLAYER_CONTROL_GAINED", "PLAYER_REGEN_ENABLED",
}) do frame:RegisterEvent(e) end
