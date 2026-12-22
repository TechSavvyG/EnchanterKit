-- Enchanter Kit: sharing between people who run the addon, and the enchanters' chat room.
-- Everything happens inside the game over one custom channel; addons can't reach the internet.
--   * the chat room is ordinary chat in that channel (sent only when you press Enter or click Send)
--   * sharing uses hidden addon messages in the same channel, tab-separated: kind, session, fields
--       H version skill enchants new      hello (channel; whispered back to someone who just came online)
--       D id:score,id:score...            what this player's server chat asks for (totals only: no names, no messages)
--       R item:standing:faction;...       reputation a recipe needs, read by the sender from the game's own tooltip
--       S item kind map x y name          where a recipe with an unknown source was seen (v = vendor, d = looted)
--       Q spell                           who can make this enchant?
--       A spell                           I can (whispered to whoever asked)
-- Lessons from other addons on Forever's live servers: temporary channels refuse addon messages (result 7), so
-- does any channel for some low characters, and very crowded channels get switched off by the server.
local ADDON, EB = ...

local CHANNEL = "EnchanterKit"
local OLD_CHANNEL = "EnchantBroker"   -- the addon's name until 2026-12-21; left at login
local PREFIX = "EnchKit1"
local VERSION = "1"

local JOIN_WAIT = 12          -- after login, so General and Trade get their usual numbers first
local JOIN_RETRY = 60
local SEND_GAP = 1.5          -- seconds between hidden messages
local CYCLE = 600             -- each player tells the others about itself this often...
local CYCLE_PER_PLAYER = 4    -- ...or this many seconds per player online, when that's longer
local REPLIES = 8             -- about this many players answer a newcomer or a question
local REFUSED_WAIT = 600
local MAX_LEN = 240
local MAX_PLAYERS = 300
local MAX_PER_MINUTE = 30     -- hidden messages read from one player
local DEMAND_LIFE = 3 * 3600
local WHO_LIFE = 1800
local ASK_AGAIN = 300
local ROOM_KEEP = 100

local net = { state = "off", peers = {}, demand = {}, who = {}, asked = {}, heard = {}, rate = {}, queue = {}, greeted = {} }
EB.net = net
EB.ROOM_CHANNEL = CHANNEL
EB.roomUnread, EB.roomSerial = 0, 0

local session = ("%x"):format(math.random(0x1000, 0xfffff)) .. ("%x"):format(math.floor(GetTime() * 1000) % 0xfffff)
net.session = session

local function secret(v) return issecretvalue and issecretvalue(v) or false end
local function clean(s, max) return ((s or ""):gsub("[%c|:;]", ""):sub(1, max or 40)) end
local function on() return EB.enabled and EB.db and EB.db.opts.net end

-- your channel number, and whether the server has it switched on
local function channelID()
	local list = { GetChannelList() }
	for i = 1, #list, 3 do
		local id, name, off = list[i], list[i + 1], list[i + 2]
		if type(name) == "string" and name:lower() == CHANNEL:lower() then return id, off and true or false end
	end
end

-- is this chat event's channel the enchanters' room? (its messages are never requests or customers)
function EB.IsRoomChannel(baseName, fullName)
	for _, n in ipairs({ baseName or "", fullName or "" }) do
		if type(n) == "string" and not secret(n) and n:gsub("^%d+%.%s*", ""):lower() == CHANNEL:lower() then return true end
	end
	return false
end

local function changed()
	if EB.RefreshHub then EB.RefreshHub() end
end

-- ---------------------------------------------------------------------------
-- Sending hidden messages: one at a time, never faster than the server likes
-- ---------------------------------------------------------------------------

local pumping = false
local function pump()
	local item = table.remove(net.queue, 1)
	if not item or not on() then pumping = false wipe(net.queue) return end
	local gap = SEND_GAP
	local id, off = channelID()
	local send = C_ChatInfo and C_ChatInfo.SendAddonMessage
	if send and (item.target or (id and not off)) then
		local ok, res = pcall(send, PREFIX, item.msg, item.target and "WHISPER" or "CHANNEL", item.target or id)
		if secret(res) then res = nil end
		if not ok then
			net.lastError = tostring(res)
		elseif res == 7 and not item.target then
			net.refusedUntil = GetTime() + REFUSED_WAIT
			net.lastError = "channel refused (7)"
			wipe(net.queue)
			changed()
		elseif res == nil or res == true or res == 0 then
			net.sent = (net.sent or 0) + 1
			if not item.target then
				net.refusedUntil = nil
				if item.msg:sub(1, 2) == "H\t" then net.announced = true end
			end
		else
			net.lastError = "code " .. tostring(res)
			item.tries = (item.tries or 0) + 1
			-- 3 / 8: too fast, 11: chat is locked down (boss fight): try again a bit later
			if (res == 3 or res == 8 or res == 11) and item.tries <= 3 then
				table.insert(net.queue, 1, item)
				gap = SEND_GAP * 6
			end
		end
	end
	C_Timer.After(gap, pump)
end

local function send(target, ...)
	if not on() or #net.queue >= 30 then return end
	if not target and net.refusedUntil and GetTime() < net.refusedUntil then return end
	local fields = { ... }
	table.insert(fields, 2, session)
	local msg = table.concat(fields, "\t")
	if #msg > MAX_LEN then return end
	net.queue[#net.queue + 1] = { msg = msg, target = target }
	if not pumping then pumping = true C_Timer.After(0.1, pump) end
end

-- ---------------------------------------------------------------------------
-- What gets shared
-- ---------------------------------------------------------------------------

local function interval() return math.max(CYCLE, EB.OnlineCount() * CYCLE_PER_PLAYER) end

local function myEnchants()
	local n = 0
	if EB.IsGuest() then return 0 end
	for _, r in pairs(EB.db.recipes) do if r.learned then n = n + 1 end end
	return n
end

local function hello(target, new)
	send(target, "H", VERSION, tostring(EB.EnchantingSkill() or 0), tostring(myEnchants()), new and "1" or "0")
end

local function sendDemand()
	local list, now = {}, time()
	for id in pairs(EB.db.pop) do
		local s = EB.Score(id, now)   -- your own count only, never what others told you
		if s >= 0.3 then list[#list + 1] = { id, s } end
	end
	if #list == 0 then return end
	table.sort(list, function(a, b) return a[2] > b[2] end)
	local parts, len = {}, 0
	for i = 1, math.min(15, #list) do
		local p = ("%d:%.1f"):format(list[i][1], math.min(99, list[i][2]))
		len = len + #p + 1
		if len > 200 then break end
		parts[#parts + 1] = p
	end
	send(nil, "D", table.concat(parts, ","))
end

-- a few facts per round, skipping what someone else already said in the last hour
local repCursor
local function sendRep()
	local parts, len, first = {}, 0, repCursor
	local key = repCursor ~= nil and EB.db.repSeen[repCursor] ~= nil and repCursor or nil
	for _ = 1, 40 do
		local v
		key, v = next(EB.db.repSeen, key)
		if not key or key == first then break end
		local h = net.heard["R" .. key]
		if not (h and GetTime() - h < 3600) then
			local p = ("%d:%d:%s"):format(key, v[1], clean(v[2]))
			len = len + #p + 1
			if len > 200 then break end
			parts[#parts + 1] = p
		end
		if #parts >= 5 then break end
	end
	repCursor = key
	if #parts > 0 then send(nil, "R", table.concat(parts, ";")) end
end

local function sendSighting(item)
	local s = EB.db.sightings[item]
	if not s or s.from then return end
	send(nil, "S", tostring(item), s.kind, tostring(s.map or 0), ("%.1f"):format(s.x or 0), ("%.1f"):format(s.y or 0), clean(s.name))
end
local function sendSightings()
	local n = 0
	for item, s in pairs(EB.db.sightings) do
		local h = net.heard["S" .. item]
		if not s.from and not (h and GetTime() - h < 3600) and n < 3 then
			n = n + 1
			sendSighting(item)
		end
	end
end

-- ---------------------------------------------------------------------------
-- What the others say
-- ---------------------------------------------------------------------------

function EB.OnlineCount()
	local n = 0
	for _ in pairs(net.peers) do n = n + 1 end
	return n
end

-- everyone else online with the addon, best equipped first
function EB.OnlineEnchanters()
	local list = {}
	for who, p in pairs(net.peers) do list[#list + 1] = { who = who, skill = p.skill, count = p.count } end
	table.sort(list, function(a, b)
		if a.count ~= b.count then return a.count > b.count end
		return a.who < b.who
	end)
	return list
end

-- how much other enchanters hear an enchant asked for: the average of their own counts, and how many said so
function EB.SharedDemand(id)
	local sum, reporters, said = 0, 0, 0
	for _, d in pairs(net.demand) do
		reporters = reporters + 1
		if d.scores[id] then sum = sum + d.scores[id] said = said + 1 end
	end
	if reporters == 0 then return 0, 0 end
	return sum / reporters, said
end

-- the part that counts toward your ads and stars: half weight and capped, so your own server chat leads
function EB.SharedBoost(id)
	if not on() or not EB.db.opts.useShared then return 0 end
	return math.min(3, EB.SharedDemand(id) / 2)
end

-- a reputation other enchanters read from the tooltip: the answer most of them agree on
function EB.SharedRep(item)
	local votes = item and EB.db and EB.db.netRep and EB.db.netRep[item]
	if not votes then return end
	local tally, best = {}, nil
	for _, v in pairs(votes) do
		local k = v[1] .. ":" .. (v[2] or "")
		local t = tally[k] or { n = 0, v = v, k = k }
		tally[k] = t
		t.n = t.n + 1
		if not best or t.n > best.n or (t.n == best.n and t.k < best.k) then best = t end
	end
	return best and best.v
end

function EB.Sighting(item) return item and EB.db and EB.db.sightings and EB.db.sightings[item] end

-- who online said they can make this enchant
function EB.WhoHas(id)
	local list, now = {}, GetTime()
	for who, t in pairs(net.who[id] or {}) do if now - t < WHO_LIFE then list[#list + 1] = who end end
	table.sort(list)
	return list
end

-- ask the others about an enchant you don't have (when you click it under Unknown Recipes)
function EB.AskWhoHas(id)
	if not id or not on() or net.state ~= "on" or not net.ready or EB.OnlineCount() == 0 then return end
	if EB.Has(id) then return end
	if net.asked[id] and GetTime() - net.asked[id] < ASK_AGAIN then return end
	if net.refusedUntil and GetTime() < net.refusedUntil then return end   -- can't be sent now, so don't count it as asked
	net.asked[id] = GetTime()
	send(nil, "Q", tostring(id))
end

local knownItems
local function isRecipeItem(item)
	if not knownItems then
		knownItems = {}
		for id, s in pairs(EB.SOURCES or {}) do if s.item then knownItems[s.item] = id end end
	end
	return knownItems[item]
end

local function chance() return math.random() < REPLIES / math.max(1, EB.OnlineCount()) end

local handle = {}

function handle.H(who, f, dist)
	local p = net.peers[who]
	if not p and EB.OnlineCount() >= MAX_PLAYERS then return end
	net.peers[who] = {
		t = GetTime(), version = clean(f[1], 8),
		skill = math.min(999, tonumber(f[2]) or 0), count = math.min(999, tonumber(f[3]) or 0),
	}
	-- someone just came online: a few of us say hello back (whispered, so the channel stays quiet);
	-- a newcomer who whispered us always gets one back
	if f[4] == "1" and (dist == "WHISPER" or chance()) then
		C_Timer.After(1 + math.random() * 8, function() hello(who) end)
	end
end

function handle.D(who, f)
	local scores = {}
	for id, s in (f[1] or ""):gmatch("(%d+):(%d+%.?%d*)") do
		id = tonumber(id)
		if EB.db.recipes[id] or (EB.SOURCES and EB.SOURCES[id]) then scores[id] = math.min(20, tonumber(s) or 0) end
	end
	if net.demand[who] or EB.OnlineCount() <= MAX_PLAYERS then net.demand[who] = { t = GetTime(), scores = scores } end
end

function handle.R(who, f)
	for item, standing, fac in (f[1] or ""):gmatch("(%d+):(%d+):([^;]*)") do
		item, standing = tonumber(item), tonumber(standing)
		if isRecipeItem(item) and standing >= 4 and standing <= 8 then
			fac = clean(fac)
			net.heard["R" .. item] = GetTime()
			local votes = EB.db.netRep[item] or {}
			local n = 0
			for _ in pairs(votes) do n = n + 1 end
			if votes[who] or n < 7 then
				votes[who] = { standing, fac ~= "" and fac or nil }
				EB.db.netRep[item] = votes
			end
		end
	end
	if EB.RefreshMissingSoon then EB.RefreshMissingSoon() end
end

function handle.S(who, f)
	local item = tonumber(f[1])
	local spell = item and isRecipeItem(item)
	if not spell or EB.SOURCES[spell].k ~= "unknown" or not (f[2] == "v" or f[2] == "d") then return end
	net.heard["S" .. item] = GetTime()
	local old = EB.db.sightings[item]
	if old and not old.from then return end                      -- you saw it yourself
	if old and old.kind == "v" and f[2] == "d" then return end   -- a vendor is the better lead
	local map, x, y = tonumber(f[3]) or 0, tonumber(f[4]) or 0, tonumber(f[5]) or 0
	EB.db.sightings[item] = {
		kind = f[2], map = map > 0 and map or nil, name = clean(f[6]), from = who,
		x = x > 0 and x <= 100 and x or nil, y = y > 0 and y <= 100 and y or nil,
	}
	if EB.RefreshMissingSoon then EB.RefreshMissingSoon() end
end

function handle.Q(who, f, dist)
	local id = tonumber(f[1])
	local r = id and EB.db.recipes[id]
	if dist ~= "CHANNEL" or not (r and r.learned) or EB.IsGuest() or not chance() then return end
	C_Timer.After(0.5 + math.random() * 4, function() send(who, "A", tostring(id)) end)
end

function handle.A(who, f)
	local id = tonumber(f[1])
	if not id or not net.asked[id] then return end   -- only answers to something you asked
	net.who[id] = net.who[id] or {}
	net.who[id][who] = GetTime()
	if EB.RefreshMissingSoon then EB.RefreshMissingSoon() end
end

function EB.OnNetMessage(prefix, msg, dist, who)
	if secret(prefix) or prefix ~= PREFIX or not on() then return end
	if secret(msg) or secret(who) or type(msg) ~= "string" or type(who) ~= "string" then return end
	if dist ~= "CHANNEL" and dist ~= "WHISPER" then return end
	local f = {}
	for part in (msg .. "\t"):gmatch("(.-)\t") do f[#f + 1] = part end
	local kind, sid = table.remove(f, 1), table.remove(f, 1)
	if sid == session then net.me = who return end   -- your own message coming back
	if not handle[kind] then return end
	if C_FriendList and C_FriendList.IsIgnored then
		local ok, ignored = pcall(C_FriendList.IsIgnored, who)
		if ok and ignored == true then return end
	end
	-- one player can't flood you
	local minute = math.floor(GetTime() / 60)
	local r = net.rate[who]
	if not r or r.minute ~= minute then r = { minute = minute, n = 0 } net.rate[who] = r end
	r.n = r.n + 1
	if r.n > MAX_PER_MINUTE then return end
	net.received = (net.received or 0) + 1
	if net.peers[who] then net.peers[who].t = GetTime() end
	handle[kind](who, f, dist)
end

-- ---------------------------------------------------------------------------
-- Recipes with an unknown source: remember where you saw one
-- ---------------------------------------------------------------------------

local function whereAmI()
	local map, x, y
	pcall(function()
		map = C_Map.GetBestMapForUnit("player")
		local pos = map and C_Map.GetPlayerMapPosition(map, "player")
		if pos then x, y = pos:GetXY() end
	end)
	if type(map) ~= "number" or secret(map) then return end
	if type(x) ~= "number" or secret(x) or x == 0 then x, y = nil, nil end
	return map, x and x * 100, y and y * 100
end

function EB.SawRecipe(item, kind, name)
	local spell = isRecipeItem(item)
	if not spell or EB.SOURCES[spell].k ~= "unknown" then return end
	local old = EB.db.sightings[item]
	if old and not old.from and (old.kind == "v" or kind == "d") then return end
	if type(name) ~= "string" or secret(name) then name = "" end
	local map, x, y = whereAmI()
	EB.db.sightings[item] = { kind = kind, name = clean(name), map = map, x = x, y = y }
	EB.Print(("Noted where %s comes from; it's under Unknown Recipes now."):format(EB.SOURCES[spell].n))
	sendSighting(item)
	if EB.RefreshMissingSoon then EB.RefreshMissingSoon() end
end

local function merchantRecipes()
	if not GetMerchantNumItems or not GetMerchantItemID then return end
	for i = 1, GetMerchantNumItems() do
		local id = GetMerchantItemID(i)
		if type(id) == "number" and not secret(id) then EB.SawRecipe(id, "v", UnitName("npc")) end
	end
end

local function lootedRecipes()
	if not GetNumLootItems or not GetLootSlotLink then return end
	for i = 1, GetNumLootItems() do
		local link = GetLootSlotLink(i)
		local id = type(link) == "string" and not secret(link) and tonumber(link:match("item:(%d+)"))
		if id and isRecipeItem(id) then
			-- the mob's name only when it's certainly this corpse; the zone is always right
			local name
			if GetLootSourceInfo and UnitGUID then
				local a, _, b = GetLootSourceInfo(i)
				local t = UnitGUID("target")
				if a and t and not b and not secret(a) and not secret(t) and a == t then name = UnitName("target") end
			end
			EB.SawRecipe(id, "d", name)
		end
	end
end

-- ---------------------------------------------------------------------------
-- The chat room
-- ---------------------------------------------------------------------------

local function addRoom(who, text, me, lineID)
	local room = EB.db.room
	room[#room + 1] = { clock = date("%H:%M"), who = who, text = text, me = me or nil, line = lineID }
	while #room > ROOM_KEEP do table.remove(room, 1) end
	EB.roomSerial = EB.roomSerial + 1
end

local function roomNote(text) addRoom(nil, text) changed() end

function EB.OnRoomMessage(text, sender, guid, lineID)
	if not on() or type(text) ~= "string" or type(sender) ~= "string" then return end
	local me = EB.IsMe(sender, guid)
	addRoom(sender, text, me, lineID)
	-- someone talks here but isn't on the list: the server may refuse one of us sharing on the channel, so say hello by whisper
	if not me and not net.peers[sender] and chance() and not (net.greeted[sender] and GetTime() - net.greeted[sender] < REFUSED_WAIT) then
		net.greeted[sender] = GetTime()
		hello(sender, true)
	end
	if me then
		net.waiting = nil
	elseif not (EB.RoomVisible and EB.RoomVisible()) then
		EB.roomUnread = EB.roomUnread + 1
		if EB.db.opts.roomSound and PlaySound then pcall(PlaySound, 3081) end
	end
	changed()
end

-- say something in the room; must come straight from Enter or a click (the game's rule for channels)
function EB.SayInRoom(text)
	text = (text or ""):gsub("[\r\n]", " "):match("^%s*(.-)%s*$")
	if text == "" then return false end
	if #text > 255 then EB.Print("That message is too long for chat.") return false end
	local id, off = channelID()
	if not on() then EB.Print("The enchanters' chat room is turned off in Options.") return false end
	if not id or off then EB.Print("Not connected to the enchanters' chat room yet.") return false end
	if C_ChatInfo and C_ChatInfo.InChatMessagingLockdown then
		local ok, locked = pcall(C_ChatInfo.InChatMessagingLockdown)
		if ok and locked == true then EB.Print("The game doesn't allow addon chat right now. Try again after the fight.") return false end
	end
	local token = {}
	net.waiting = token
	SendChatMessage(text, "CHANNEL", nil, id)
	C_Timer.After(6, function()
		if net.waiting == token then
			net.waiting = nil
			roomNote("Your last message didn't come back from the server, so the others may not have seen it.")
		end
	end)
	return true
end

-- ---------------------------------------------------------------------------
-- Connecting
-- ---------------------------------------------------------------------------

-- keep the room out of the normal chat windows, or put it in the main one (the option)
function EB.ApplyRoomInChat()
	if not channelID() then return end
	local want = EB.db.opts.roomInChat
	for i = 1, (NUM_CHAT_WINDOWS or 10) do
		local cf = _G["ChatFrame" .. i]
		if type(cf) == "table" and type(cf.channelList) == "table" then
			local has = false
			for _, n in pairs(cf.channelList) do if type(n) == "string" and n:lower() == CHANNEL:lower() then has = true end end
			if want and cf == DEFAULT_CHAT_FRAME and not has and cf.AddChannel then pcall(cf.AddChannel, cf, CHANNEL)
			elseif not want and has and cf.RemoveChannel then pcall(cf.RemoveChannel, cf, CHANNEL) end
		end
	end
end

-- The room belongs on channel 6, 7 or 8, clear of General, Trade and the rest. The game always hands out the
-- lowest free number, so to land there the free numbers below are filled with throwaway channels for a moment,
-- ours is joined, and the throwaways are left again. If 6, 7 and 8 are all taken by your own channels, it stays
-- wherever the game puts it: your channels are never moved.
local ROOM_SLOTS = { 6, 7, 8 }
local PAD = "EKpad"

local function slotMap()
	local used, list = {}, { GetChannelList() }
	for i = 1, #list, 3 do if type(list[i]) == "number" then used[list[i]] = list[i + 1] or true end end
	return used
end

-- the number to aim for, and how many free numbers lie below it; nil when 6, 7 and 8 are all taken
local function roomTarget()
	local used = slotMap()
	for _, slot in ipairs(ROOM_SLOTS) do
		if not used[slot] then
			local gaps = 0
			for i = 1, slot - 1 do if not used[i] then gaps = gaps + 1 end end
			return slot, gaps
		end
	end
end

local function leavePads()
	local list = { GetChannelList() }
	for i = 2, #list, 3 do
		if type(list[i]) == "string" and list[i]:sub(1, #PAD) == PAD and LeaveChannelByName then pcall(LeaveChannelByName, list[i]) end
	end
	net.pads = nil
end

local function inRoomSlot(id)
	for _, slot in ipairs(ROOM_SLOTS) do if id == slot then return true end end
	return false
end

-- if ours got a number before General / Trade / Defense, move it behind them so /1 and /2 stay what they were
local function moveBehindOthers()
	local swap = C_ChatInfo and C_ChatInfo.SwapChatChannelsByChannelIndex
	local id = channelID()
	if not (swap and id) or (InCombatLockdown and InCombatLockdown()) then return end
	if id >= ROOM_SLOTS[1] then return end   -- already past them, on (or beyond) its own numbers
	local list, last = { GetChannelList() }, 0
	for i = 1, #list, 3 do
		if type(list[i + 1]) == "string" and list[i + 1]:find(" - ", 1, true) and list[i] > last then last = list[i] end
	end
	for i = id, last - 1 do if not pcall(swap, i, i + 1) then break end end
end

local function connected()
	net.state = "on"
	moveBehindOthers()
	EB.ApplyRoomInChat()
	net.announced = false   -- until the server has taken a hello of ours
	hello(nil, true)
	net.nextCycle = GetTime() + 60 + math.random() * 120
	-- give the others time to answer before asking them anything
	C_Timer.After(5, function() net.ready = true end)
	changed()
end

local function disconnect()
	net.state, net.ready, net.nextJoin = "off", false, nil
	wipe(net.peers) wipe(net.demand) wipe(net.queue)
	if channelID() and LeaveChannelByName then pcall(LeaveChannelByName, CHANNEL) end
	changed()
end

function EB.NetStep()
	local now = GetTime()
	if not on() then
		if net.state ~= "off" then disconnect() end
		return
	end
	if not net.loginAt or now - net.loginAt < JOIN_WAIT then return end
	if not net.leftOld then
		net.leftOld = true
		local list = { GetChannelList() }
		for i = 2, #list, 3 do
			if type(list[i]) == "string" and list[i]:lower() == OLD_CHANNEL:lower() and LeaveChannelByName then pcall(LeaveChannelByName, OLD_CHANNEL) end
		end
		leavePads()   -- (throwaway channels left over from a reload at the wrong moment)
	end
	local id, off = channelID()
	if off then
		if net.state ~= "blocked" then net.state = "blocked" changed() end
		return
	end
	if not id then
		if net.state ~= "joining" then net.state = "joining" net.ready = false changed() end
		-- first fill the free numbers below 6 (7, 8), so ours lands there
		if not net.placed and JoinChannelByName then
			local target, gaps = roomTarget()
			if not target or gaps == 0 then
				net.placed = true
			elseif not net.pads then
				net.pads = now
				for i = 1, gaps do pcall(JoinChannelByName, PAD .. i .. session:sub(1, 4)) end
				return
			elseif now - net.pads < 6 then
				return   -- the game is still joining them
			else
				net.placed = true   -- took too long: join anyway, wherever it lands
			end
		end
		if now >= (net.nextJoin or 0) then
			net.nextJoin = now + JOIN_RETRY
			net.joins = (net.joins or 0) + 1
			local join = JoinChannelByName or JoinPermanentChannel
			if join then pcall(join, CHANNEL) end
		end
		return
	end
	if net.pads then leavePads() end
	-- joined earlier on some other number (the game remembers channels): once, leave and come back on 6, 7 or 8
	if not net.placed then
		net.placed = true
		if not inRoomSlot(id) and JoinChannelByName and LeaveChannelByName and roomTarget() and not (InCombatLockdown and InCombatLockdown()) then
			net.placed = false
			net.rejoined = (net.rejoined or 0) + 1
			if net.rejoined <= 1 then
				pcall(LeaveChannelByName, CHANNEL)
				net.state, net.ready, net.nextJoin = "joining", false, nil
				changed()
				return
			end
			net.placed = true
		end
	end
	if net.state ~= "on" then connected() return end

	-- forget players who went quiet
	local quiet = interval() * 2 + 60
	for who, p in pairs(net.peers) do if now - p.t > quiet then net.peers[who] = nil end end
	for who, d in pairs(net.demand) do if now - d.t > DEMAND_LIFE then net.demand[who] = nil end end

	if now >= (net.nextCycle or 0) then
		net.nextCycle = now + interval() * (0.9 + math.random() * 0.2)
		wipe(net.rate)
		hello(nil, not net.announced)
		sendDemand()
		sendRep()
		sendSightings()
	end
end

-- one line on how the connection is doing
function EB.NetStatus()
	if not (EB.db and EB.db.opts.net) then return "|cff999999Turned off in Options|r", false end
	if net.state == "blocked" then return "|cffff6060The server has switched this channel off|r", false end
	if net.state ~= "on" then
		return (net.joins or 0) > 2 and "|cffff9933Can't join the channel yet, still trying|r" or "|cffff9933Connecting...|r", false
	end
	local n = EB.OnlineCount()
	local t = n == 0 and "|cff40ff40Connected|r - no other Enchanter Kit users online yet"
		or ("|cff40ff40Connected|r - %d other player%s online"):format(n, n == 1 and "" or "s")
	if net.refusedUntil and GetTime() < net.refusedUntil then
		t = "|cff40ff40Connected|r - chat works, but the server refused sharing on this character for now"
	end
	return t, true
end

function EB.PrintNet()
	EB.Print((EB.NetStatus()))
	local rep, seen = 0, 0
	for _ in pairs(EB.db.netRep) do rep = rep + 1 end
	for _ in pairs(EB.db.sightings) do seen = seen + 1 end
	local id = channelID()
	print(("  channel %s (%s), sent %d, received %d, waiting to send %d%s"):format(CHANNEL, id and ("/" .. id) or "not joined",
		net.sent or 0, net.received or 0, #net.queue, net.lastError and (", last problem: " .. net.lastError) or ""))
	print(("  learned from others: reputation for %d recipes, %d recipe sightings"):format(rep, seen))
	for i, p in ipairs(EB.OnlineEnchanters()) do
		if i > 15 then print("  ...") break end
		print(("  %s: skill %d, %d enchants"):format(p.who, p.skill, p.count))
	end
end

-- ---------------------------------------------------------------------------
-- Events
-- ---------------------------------------------------------------------------

local errorShown = false
local function safely(fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok and not errorShown then
		errorShown = true
		EB.Print("|cffff6060Error in sharing (please tell the author):|r " .. tostring(err))
	end
end

function EB.OnNetEvent(event, ...)
	if event == "PLAYER_LOGIN" then
		net.loginAt = GetTime()
		if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then C_ChatInfo.RegisterAddonMessagePrefix(PREFIX) end
		C_Timer.NewTicker(3, function() safely(EB.NetStep) end)
		return
	end
	if not (EB.enabled and EB.db) then return end
	if event == "CHAT_MSG_ADDON" then
		safely(EB.OnNetMessage, ...)
	elseif event == "CHAT_MSG_CHANNEL" then
		local text, sender, _, full, _, _, _, _, base, _, lineID, guid = ...
		if secret(text) or secret(sender) or secret(guid) or not EB.IsRoomChannel(base, full) then return end
		safely(EB.OnRoomMessage, text, sender, guid, lineID)
	elseif event == "CHAT_MSG_CHANNEL_LEAVE" then
		local _, sender, _, full, _, _, _, _, base = ...
		if not secret(sender) and sender and EB.IsRoomChannel(base, full) then net.peers[sender] = nil end
	elseif event == "MERCHANT_SHOW" then
		C_Timer.After(0.5, function() safely(merchantRecipes) end)
	elseif event == "LOOT_OPENED" then
		safely(lootedRecipes)
	end
end

local f = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "CHAT_MSG_ADDON", "CHAT_MSG_CHANNEL", "CHAT_MSG_CHANNEL_LEAVE", "MERCHANT_SHOW", "LOOT_OPENED" }) do
	f:RegisterEvent(e)
end
f:SetScript("OnEvent", function(_, event, ...) EB.OnNetEvent(event, ...) end)
