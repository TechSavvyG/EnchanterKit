-- Enchanter Kit: where a customer is, asked with /who.
--
-- The game's rules shape all of this:
--   * /who only goes out on a real click of yours (an addon can't send one by itself), and only one every few
--     seconds. So customers wait in a line, and each click of yours sends the next one: a click in the game world,
--     a button of this addon, or "Where?" on a customer.
--   * The answer normally lands in the Who window or in chat. While our question is out it's steered to us and the
--     game's own Who window is left alone; everything is put back right after.
-- Nothing is sent while you have the Who window open, in combat, or if the game ever refuses.
local ADDON, EB = ...

local COOLDOWN, TIMEOUT = 5, 8
local WORLD_GAP = 15       -- world clicks send less often, so your own /who is rarely caught in the game's wait
local FRESH = 5 * 60       -- don't ask about the same person again sooner than this
local KEEP = 15 * 60       -- an answer older than this isn't shown any more
local MAX_QUEUE = 10
local EVENT = "WHO_LIST_UPDATE"

local who = { queue = {}, readyAt = 0 }
EB.who = who
local queue = who.queue

local function plain(v, kind)
	if type(v) ~= (kind or "string") or (issecretvalue and issecretvalue(v)) then return nil end
	return v
end

local function available()
	return C_FriendList ~= nil and C_FriendList.SendWho ~= nil and C_FriendList.SetWhoToUi ~= nil
		and C_FriendList.GetNumWhoResults ~= nil and C_FriendList.GetWhoInfo ~= nil
		and plain(rawget(_G, "WHO_TAG_EXACT")) ~= nil
end

local function frameOf(name)
	local f = rawget(_G, name)
	return type(f) == "table" and f or nil
end

-- Sending on a world click was refused (or twice went unanswered) on this game build: don't try that way again.
-- Remembered across sessions, because a refusal can put up the game's "addon blocked" box.
local function build()
	local ok, _, b = pcall(GetBuildInfo)
	return ok and type(b) == "string" and b or "?"
end
local function noWorld() return EB.db ~= nil and EB.db.whoNoWorld == build() end
local function giveUpWorld() if EB.db then EB.db.whoNoWorld = build() end end

local function nativeWhoOpen()
	for _, n in ipairs({ "LFGWhoListFrame", "WhoFrame" }) do
		local f = frameOf(n)
		if f and f.IsVisible and f:IsVisible() then return true end
	end
	return false
end

-- letters only, lowercase, no realm: the same person however the game writes the name
local function norm(name)
	name = name:match("^[^-]+") or name
	return (name:lower():gsub("[%s%p]", ""))
end

-- ---------------------------------------------------------------------------
-- The line
-- ---------------------------------------------------------------------------

local function queued(key)
	for i, n in ipairs(queue) do if EB.CustomerKey(n) == key then return i end end
end

-- worth asking about: still a customer, not in your group (the game already says where those are)
local function worth(name, force)
	local w = EB.WantsOf(name)
	if not w or EB.InMyGroup(name) then return false end
	if not force and w.zoneAt and GetTime() - w.zoneAt < FRESH then return false end
	return true
end

-- Put a customer in line. front = they asked just now, or you pressed "Where?".
function EB.WhoWant(name, front, force)
	if not available() or who.blocked or not plain(name) or not worth(name, force) then return false end
	local key = EB.CustomerKey(name)
	if who.pending and who.pending.key == key then return true end   -- already being asked
	local at = queued(key)
	if at then
		if not front then return true end
		table.remove(queue, at)
	end
	table.insert(queue, front and 1 or (#queue + 1), name)
	while #queue > MAX_QUEUE do table.remove(queue) end
	return true
end

-- "asking" | "waiting" (in line) | nil
function EB.WhoState(name)
	if not plain(name) then return nil end
	local key = EB.CustomerKey(name)
	if who.pending and who.pending.key == key then return "asking" end
	if queued(key) then return "waiting" end
end

-- seconds until the next /who may go out (0 = now)
function EB.WhoWait()
	local t = math.max(who.readyAt, who.pending and who.pending.timeoutAt or 0) - GetTime()
	return t > 0 and math.ceil(t) or 0
end

-- ---------------------------------------------------------------------------
-- Asking
-- ---------------------------------------------------------------------------

local function setRoute(toUi)
	who.setting = true
	local ok = pcall(C_FriendList.SetWhoToUi, toUi)
	who.setting = false
	return ok
end

local function finish(op)
	if who.pending ~= op then return end
	who.pending = nil
	-- after the game has finished handing this answer round, so its own Who window never sees it
	C_Timer.After(0, function()
		if op.routed and not who.pending then setRoute(nativeWhoOpen() or op.wasToUi) end
		for _, f in ipairs(op.muted) do pcall(f.RegisterEvent, f, EVENT) end
		if EB.RefreshHub then EB.RefreshHub() end
		if EB.RefreshDeal then EB.RefreshDeal() end
	end)
end

local function canSend()
	return available() and not who.blocked and not who.pending and GetTime() >= who.readyAt and not nativeWhoOpen()
		and not (InCombatLockdown and InCombatLockdown())
		and not (C_ChatInfo and C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown())
end

-- Send the next /who in line. ONLY from a click of the user's (route says which kind: "world" or "button").
function EB.WhoNext(route)
	if #queue == 0 or not EB.enabled or not EB.db or EB.IsGuest() then return false end
	if route == "world" and (noWorld() or GetTime() < (who.worldAt or 0)) then return false end
	if not canSend() then return false end
	local name
	while #queue > 0 do
		local n = table.remove(queue, 1)
		if worth(n, true) then name = n break end
	end
	if not name then return false end

	local exact = name:match("^[^-]+") or name
	if C_NameUtil and C_NameUtil.ReplaceSurnameSeparatorWithLinkSeparator then
		local ok, v = pcall(C_NameUtil.ReplaceSurnameSeparatorWithLinkSeparator, exact)
		if ok and plain(v) and v ~= "" then exact = v end
	end
	local wasToUi = who.toUi
	if C_FriendList.GetWhoToUi then
		local ok, v = pcall(C_FriendList.GetWhoToUi)
		if ok and plain(v, "boolean") ~= nil then wasToUi = v end
	end
	local op = { name = name, key = EB.CustomerKey(name), norm = norm(name), route = route, muted = {}, wasToUi = wasToUi and true or false, t = GetTime() }
	who.pending = op
	-- the game's own Who windows don't react to our answer
	for _, n in ipairs({ "LFGWhoListFrame", "FriendsFrame", "WhoFrame" }) do
		local f = frameOf(n)
		if f and f.IsEventRegistered and f:IsEventRegistered(EVENT) and pcall(f.UnregisterEvent, f, EVENT) then op.muted[#op.muted + 1] = f end
	end
	op.routed = not op.wasToUi
	who.sending = true
	local sent = setRoute(true) and not op.refused
	if sent then
		who.readyAt = GetTime() + COOLDOWN
		if route == "world" then who.worldAt = GetTime() + WORLD_GAP end
		local origin = Enum and Enum.SocialWhoOrigin and Enum.SocialWhoOrigin.Social
		sent = pcall(C_FriendList.SendWho, WHO_TAG_EXACT .. exact, origin) and not op.refused
	end
	who.sending = false
	if not sent then
		-- refused: from a world click, only that way of clicking is given up; from a button, all of it
		if route == "world" then giveUpWorld() table.insert(queue, 1, name) else who.blocked = true end
		finish(op)
		return false
	end
	op.timeoutAt = GetTime() + TIMEOUT
	C_Timer.After(TIMEOUT, function()
		if who.pending ~= op then return end
		-- no answer. From a world click that may mean the game quietly ignored it: back in line, and after two
		-- in a row that way of sending is given up.
		if op.route == "world" then
			who.worldMiss = (who.worldMiss or 0) + 1
			if who.worldMiss >= 2 then giveUpWorld() end
			if not queued(op.key) then table.insert(queue, 1, op.name) end
		end
		finish(op)
	end)
	if EB.RefreshHub then EB.RefreshHub() end
	return true
end

-- "Where?" on a customer: to the front of the line, and sent with this click if the game allows it right now.
function EB.WhoNow(name)
	if not available() then EB.Print("This game version has no /who for addons.") return false end
	if who.blocked then EB.Print("The game refused /who from an addon, so I can't look people up.") return false end
	if EB.InMyGroup(name) then return false end
	if not EB.WhoWant(name, true, true) then return false end
	if EB.WhoNext("button") then return true end
	if nativeWhoOpen() then
		EB.Print("Close the Who window first, then press Where? again.")
	elseif not who.blocked then
		local wait = EB.WhoWait()
		EB.Print(("/who is on its %d second wait. They're first in line: your next click sends it."):format(wait > 0 and wait or COOLDOWN))
	end
	return false
end

-- where /who last put them: zone, how many seconds ago; or false, seconds when they weren't found (offline, or
-- the other faction); nil when we never asked or it's too old
function EB.WhoZone(name)
	local w = EB.WantsOf(name)
	if not (w and w.zoneAt) then return nil end
	local age = GetTime() - w.zoneAt
	if age > KEEP then return nil end
	return w.zone, age
end

local function read(op)
	local ok, count, total = pcall(C_FriendList.GetNumWhoResults)
	count, total = ok and plain(count, "number") or nil, ok and plain(total, "number") or nil
	if not count then return end
	local w = EB.WantsOf(op.name)
	if not w then return end
	if count == 0 and (not total or total == 0) then
		w.zone, w.zoneAt = false, GetTime()
		return
	end
	for i = 1, math.min(count, 5) do
		local ok2, info = pcall(C_FriendList.GetWhoInfo, i)
		local full = ok2 and type(info) == "table" and plain(info.fullName)
		if full and norm(full) == op.norm then
			local area = plain(info.area)
			if area and area ~= "" then w.zone, w.zoneAt = area, GetTime() end
			if not w.class and plain(info.filename) then w.class = info.filename end
			return
		end
	end
end

local ev = CreateFrame("Frame")
for _, e in ipairs({ EVENT, "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN", "PLAYER_LEAVING_WORLD" }) do pcall(ev.RegisterEvent, ev, e) end
local function onEvent(_, event, a, b)
	local op = who.pending
	if not op then return end
	if event == EVENT then
		pcall(read, op)
		if op.route == "world" then who.worldMiss = 0 end
		finish(op)
	elseif event == "PLAYER_LEAVING_WORLD" then
		finish(op)
	elseif plain(a) == ADDON then
		local what = plain(b) or ""
		if who.sending or what:find("SendWho", 1, true) or what:find("SetWhoToUi", 1, true) then
			op.refused = true
			if not who.sending then
				if op.route == "world" then giveUpWorld() else who.blocked = true end
				finish(op)
			end
		end
	end
end
ev:SetScript("OnEvent", onEvent)
EB._WhoEvent = function(event, a, b) onEvent(ev, event, a, b) end   -- (tests)

if C_FriendList and C_FriendList.SendWho and hooksecurefunc then
	-- anyone's /who (yours, another addon's) starts the same wait
	pcall(hooksecurefunc, C_FriendList, "SendWho", function()
		if who.sending then return end
		-- somebody else's /who (you typed one, the Who window, another addon): the next answer is theirs, so ours
		-- is dropped at once and we stay out of the way until theirs has come back
		who.readyAt = GetTime() + TIMEOUT
		if who.pending then finish(who.pending) end
	end)
	if C_FriendList.SetWhoToUi then
		pcall(hooksecurefunc, C_FriendList, "SetWhoToUi", function(toUi)
			if who.setting then return end
			who.toUi = toUi and true or false
			-- the Who window opened or closed meanwhile: its choice stands, ours is dropped
			if who.pending then who.pending.routed = false finish(who.pending) end
		end)
	end
end

-- a click anywhere in the game world sends the next one in line
if WorldFrame and WorldFrame.HookScript then
	pcall(WorldFrame.HookScript, WorldFrame, "OnMouseDown", function()
		if #queue > 0 then pcall(EB.WhoNext, "world") end
	end)
end
