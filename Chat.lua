-- Enchanter Kit: listening to chat, answering whispers, ads, invite suggestions.
local ADDON, EB = ...

local MAX_SUGGESTIONS = 8

EB.suggestions = {}            -- { name, ids, text, source, t }
EB.due = { trade = false, yell = false }
EB.nextAt = { trade = 0, yell = 0 }

local lastReply = {}

local function isSecret(v)
	return issecretvalue and issecretvalue(v)
end

local function sameName(a, b)
	if not a or not b then return false end
	return (a:match("^[^-]+") or a) == (b:match("^[^-]+") or b)
end

-- Seconds to wait before an automatic whisper or invite, so it reads like a person typing.
-- key = which wait: "replyDelay" (answers), "inviteDelay" or "offerDelay" (Trade).
function EB.ReplyDelay(key)
	local o = EB.db.opts
	local d = o[key or "replyDelay"] or 0
	if o.replyJitter and d > 0 then d = d + math.random() * math.min(2, d * 0.5) end
	return d
end

-- delayed = the setting with its wait, for automatic messages; clicks send at once.
local function Whisper(target, msg, delayed)
	if not target or not msg then return end
	local d = delayed and EB.ReplyDelay(delayed) or 0
	if d > 0 then
		C_Timer.After(d, function() SendChatMessage(msg, "WHISPER", nil, target) end)
	else
		SendChatMessage(msg, "WHISPER", nil, target)
	end
end
EB.Whisper = Whisper

-- Your whole Enchanting book as a clickable link (saved whenever the Enchanting window is open).
function EB.BookLink()
	return EB.db.bookLink or EB.FindBookLink()
end

-- bonus: put what each enchant gives after its name ("Chest - Stats +3"), for ads
local function joinNames(ids, useLinks, max, plainList, bonus)
	local parts = {}
	for i, id in ipairs(ids) do
		if max and i > max then break end
		local gives = bonus and EB.AdBonus and EB.AdBonus(id)
		parts[#parts + 1] = (useLinks and EB.Link(id) or EB.Name(id)) .. (gives and (" " .. gives) or "")
	end
	if #parts <= 1 then return parts[1] or "" end
	if plainList then return table.concat(parts, ", ") end
	return table.concat(parts, ", ", 1, #parts - 1) .. " and " .. parts[#parts]
end
EB.JoinNames = joinNames

-- ---------------------------------------------------------------------------
-- Invite suggestions
-- ---------------------------------------------------------------------------

-- ---------------------------------------------------------------------------
-- What each customer wants: every enchant of mine they've asked for this session, in the order they asked.
-- Kept long after they drop off the Customers list, so it's still there when they open a trade.
-- EB.wants[key] = { name, ids = {}, t = last word either way, text = their last request, source, guid }
-- ---------------------------------------------------------------------------
local WANT_KEEP = 45 * 60
EB.wants = {}
local function wantKey(name) return ((name:match("^[^-]+") or name)):lower() end
EB.CustomerKey = wantKey

function EB.NoteWant(name, ids, source, text, guid)
	if not name or EB.IsMe(name) then return end
	local k = wantKey(name)
	local w = EB.WantsOf(name)   -- (someone back after a long silence starts fresh)
	if not w then
		w = { name = name, ids = {}, source = source }
		EB.wants[k] = w
	end
	w.t = GetTime()
	if text then w.text = text end
	if type(guid) == "string" and guid ~= "" and not isSecret(guid) then w.guid = guid end
	if EB.asking and #(ids or {}) > 0 then
		w.place = EB.asking   -- where they said it (see EB.PlaceOfMessage)
		-- a newer sighting somewhere else than /who last said: the old answer is out of date
		if w.place.zone and w.zone ~= w.place.zone then w.zone, w.zoneAt = nil, nil end
	end
	-- find out where they are: first in line for a /who (Who.lua)
	if EB.WhoWant and source ~= "you" and #(ids or {}) > 0 then EB.WhoWant(name, true) end
	for _, id in ipairs(ids or {}) do
		local seen = false
		for _, old in ipairs(w.ids) do if old == id then seen = true end end
		if not seen then w.ids[#w.ids + 1] = id end
	end
	return w
end

-- the entry for a name (nil when they never asked), dropping ones gone quiet for a long time
function EB.WantsOf(name)
	if not name then return nil end
	local k = wantKey(name)
	local w = EB.wants[k]
	if w and GetTime() - w.t > WANT_KEEP then EB.wants[k] = nil return nil end
	return w
end

function EB.TouchWant(name)
	local w = EB.WantsOf(name)
	if w then w.t = GetTime() end
end

-- one enchant is done or not wanted after all; id = nil forgets the customer
function EB.DropWant(name, id)
	local k = name and wantKey(name)
	local w = k and EB.wants[k]
	if not w then return end
	if not id then EB.wants[k] = nil return end
	for i = #w.ids, 1, -1 do if w.ids[i] == id then table.remove(w.ids, i) end end
	for _, s in ipairs(EB.suggestions) do
		if sameName(s.name, name) then
			for i = #s.ids, 1, -1 do if s.ids[i] == id then table.remove(s.ids, i) end end
		end
	end
end

-- ---------------------------------------------------------------------------
-- Where a customer is. The game only says where a message was SAID, never where a stranger stands:
--   /say and /yell reach you only from close by, so they're where you are
--   "General - Ironforge" is that zone's own channel
--   Trade and LookingForGroup carry no place at all, and neither does a whisper
-- Once they're in your group the game does say where they are, so that takes over.
-- ---------------------------------------------------------------------------
local function myZone()
	local z = (GetRealZoneText and GetRealZoneText()) or (GetZoneText and GetZoneText())
	if type(z) == "string" and z ~= "" and not isSecret(z) then return z end
end

-- { how = "say" | "yell" | "zone" | "trade" | "lfg" | "channel", zone = "Ironforge" or nil, channel = its name }
function EB.PlaceOfMessage(event, channelName, zoneChannelID)
	local t = GetTime()
	if event == "CHAT_MSG_SAY" then return { how = "say", zone = myZone(), t = t } end
	if event == "CHAT_MSG_YELL" then return { how = "yell", zone = myZone(), t = t } end
	if event ~= "CHAT_MSG_CHANNEL" then return nil end
	if type(channelName) ~= "string" or isSecret(channelName) then return { how = "channel", t = t } end
	local base, zone = channelName:match("^(.-)%s+%-%s+(.+)$")
	local lower = (base or channelName):lower()
	if zoneChannelID == 2 or lower:find("trade", 1, true) then return { how = "trade", channel = "Trade", t = t } end
	if zoneChannelID == 26 or lower:find("lookingforgroup", 1, true) or lower == "lfg" then return { how = "lfg", channel = "LookingForGroup", t = t } end
	if zone and zone ~= "City" then return { how = "zone", zone = zone, channel = base, t = t } end
	return { how = "channel", channel = base or channelName, t = t }
end

-- the zone a group member is in right now, or nil
function EB.ZoneOfMember(name)
	if not EB.InMyGroup(name) then return nil end
	local key = wantKey(name)
	local function same(n)
		if type(n) ~= "string" or isSecret(n) then return false end
		n = wantKey(n)
		return n == key or n == key:match("^%S+") or n:match("^%S+") == key
	end
	local ok, zone = pcall(function()
		if IsInRaid and IsInRaid() and GetRaidRosterInfo then
			for i = 1, (GetNumGroupMembers and GetNumGroupMembers() or 0) do
				local n, _, _, _, _, _, z, online = GetRaidRosterInfo(i)
				if same(n) then return online ~= false and z or nil end
			end
			return nil
		end
		for i = 1, 4 do
			local unit = "party" .. i
			if UnitExists and UnitExists(unit) and not (UnitIsConnected and UnitIsConnected(unit) == false) and same(GetUnitName and GetUnitName(unit, true) or UnitName(unit)) then
				local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit(unit)
				local info = map and not isSecret(map) and C_Map.GetMapInfo and C_Map.GetMapInfo(map)
				return info and info.name
			end
		end
	end)
	if ok and type(zone) == "string" and zone ~= "" and not isSecret(zone) then return zone end
end

-- "Asked in Ironforge (General)", "Right by you in Ironforge", "Asked in Trade chat" (which city: not known)...
-- second value: true when that place is the zone you're standing in now
function EB.WhereAsked(name)
	local w = EB.WantsOf(name)
	if not w then return "Asked in chat", false end
	-- /who found them: that beats where a message was said
	local zone
	if EB.WhoZone then zone = EB.WhoZone(name) end
	if zone then return "In " .. zone, zone == myZone() end
	local tail = zone == false and " - /who found nobody" or (EB.WhoState and EB.WhoState(name)) and " - finding where..." or ""
	local p = w.place
	if p and (p.how == "say" or p.how == "yell" or p.zone) then
		-- "here" and "right by you" only hold for a couple of minutes: people walk off
		local fresh = p.t ~= nil and GetTime() - p.t < 120
		local here = fresh and zone ~= false and p.zone ~= nil and p.zone == myZone()
		local at = p.zone and (" in " .. p.zone) or ""
		if p.how == "say" then return (fresh and "Right by you" or "Said it") .. at .. tail, here end
		if p.how == "yell" then return (fresh and "Yelled near you" or "Yelled") .. at .. tail, here end
		return ("Asked in %s (%s)"):format(p.zone, p.channel or "General") .. tail, here
	end
	if w.source == "whisper" then return "Whispered you" .. tail, false end
	if w.source == "you" then return "Added by you" .. tail, false end
	if p and p.how == "trade" then return "Asked in Trade chat" .. tail, false end
	if p and p.how == "lfg" then return "Asked in LookingForGroup" .. tail, false end
	return "Asked in " .. (p and p.channel or "chat") .. tail, false
end

-- class of a customer, when the game told us who they are: "ROGUE", or nil
function EB.ClassOf(name)
	local w = EB.WantsOf(name)
	if w and w.class then return w.class end   -- (/who said)
	if not (w and w.guid and GetPlayerInfoByGUID) then return nil end
	local ok, _, class = pcall(GetPlayerInfoByGUID, w.guid)
	if ok and type(class) == "string" and not isSecret(class) and class ~= "" then return class end
end

function EB.Suggest(name, ids, source, text, guid)
	if not name or EB.IsMe(name) then return end
	-- everything they've asked for so far, not just this message
	local w = EB.NoteWant(name, ids, source, text, guid)
	if w then ids = w.ids end   -- the same list everywhere, so every window agrees
	if UnitInParty and (UnitInParty(name) or UnitInRaid(name)) then
		-- already with you: no new alert, but the row shows their latest words
		for _, s in ipairs(EB.suggestions) do
			if sameName(s.name, name) then s.ids = ids or s.ids if text then s.text = text end end
		end
		if EB.RefreshUI then EB.RefreshUI() end
		return
	end
	for i = #EB.suggestions, 1, -1 do
		if sameName(EB.suggestions[i].name, name) then table.remove(EB.suggestions, i) end
	end
	table.insert(EB.suggestions, 1, { name = name, ids = ids or {}, source = source, text = text, t = GetTime() })
	if EB.stats then EB.stats.customers = EB.stats.customers + 1 end
	while #EB.suggestions > MAX_SUGGESTIONS do table.remove(EB.suggestions) end
	if EB.PopOpen then EB.PopOpen(name, ids) end
	if EB.db.opts.customerSound then EB.PlayCustomerSound() end
	if EB.RefreshUI then EB.RefreshUI() end
end

-- in your party or raid right now
function EB.InMyGroup(name)
	if not name or not UnitInParty then return false end
	local short = name:match("^[^-]+") or name
	local ok, yes = pcall(function() return UnitInParty(short) or UnitInParty(name) or (UnitInRaid and (UnitInRaid(short) or UnitInRaid(name))) end)
	return ok and yes and true or false
end

-- Someone in your group stays listed: you're serving them.
function EB.PruneSuggestions()
	local now = GetTime()
	for i = #EB.suggestions, 1, -1 do
		local s = EB.suggestions[i]
		if now - s.t > EB.db.opts.suggestLife * 60 and not EB.InMyGroup(s.name) then table.remove(EB.suggestions, i) end
	end
end

-- you did something for them (offer, invite, a whisper either way): their time on the list starts again
function EB.TouchCustomer(name)
	EB.TouchWant(name)
	for _, s in ipairs(EB.suggestions) do
		if sameName(s.name, name) then s.t = GetTime() end
	end
end

-- ---------------------------------------------------------------------------
-- What the addon whispers, in your own words. Each has a default; your version is kept in db.say.
-- The {words} are filled in when it is sent; one you leave out is simply not said.
-- ---------------------------------------------------------------------------
EB.SAY = {
	{ key = "offer", label = "Offer", when = "the Offer button, and people who ask in Trade", text = "Hi! I'm an enchanter and I can do {enchants}. Want an invite? Bring your mats." },
	{ key = "hello", label = "Hello", when = "Offer, when you don't know what they want yet", text = "Hi! I'm an enchanter, what enchant do you need? I can invite you." },
	{ key = "mats", label = "Mats", when = "the Mats and Tell mats buttons, once per enchant", text = "For {enchant} bring: {mats}." },
	{ key = "yes", label = "Yes", when = "answer: they asked for an enchant you have", text = "Yes, I have {enchants}!" },
	{ key = "no", label = "No", when = "answer: they asked for one you don't have", text = "Sorry, I don't have {enchants}." },
	{ key = "bring", label = "After a yes", when = "added to a yes", text = "Bring your mats and I'll invite you." },
	{ key = "invite", label = "After a yes, with mats", when = "added to a yes when they say they have the mats", text = "I'll send you an invite." },
	{ key = "slot", label = "For an item", when = "answer: \"what do you have for boots?\"", text = "For {slot} I have {enchants}. Which one?" },
	{ key = "noSlot", label = "Nothing for an item", when = "answer: you have nothing for that item", text = "Sorry, I don't have an enchant for {slot} yet." },
	{ key = "book", label = "My book", when = "answer: \"what enchants do you have?\"", text = "Here are all my enchants: {book} Just tell me which one you need!" },
	{ key = "popular", label = "Are you an enchanter?", when = "answer: someone asks if you enchant", text = "Yes, I enchant! Popular: {enchants}. What do you need?" },
	{ key = "some", label = "A few of mine", when = "answer: \"what do you have?\" before your book link is known", text = "I have {enchants}, and more. What do you need?" },
}
EB.SAY_MAX = 200
local SAY_DEFAULT = {}
for _, m in ipairs(EB.SAY) do SAY_DEFAULT[m.key] = m.text end

function EB.SayDefault(key) return SAY_DEFAULT[key] end

-- the first n bytes of s, never ending in half a letter (accents and the like are several bytes) or half a "||"
local function clip(s, n)
	if #s <= n then return s end
	while n > 0 and s:byte(n + 1) >= 128 and s:byte(n + 1) < 192 do n = n - 1 end
	s = s:sub(1, n)
	if #s:match("|*$") % 2 == 1 then s = s:sub(1, -2) end
	return s
end

-- the wording in use: yours when you wrote one, else the default
function EB.SayText(key)
	local mine = EB.db and EB.db.say and EB.db.say[key]
	if type(mine) == "string" and mine:find("%S") then return mine end
	return SAY_DEFAULT[key]
end

-- your wording for one message; empty or the default itself puts the default back
function EB.SetSay(key, msg)
	if not SAY_DEFAULT[key] then return end
	msg = type(msg) == "string" and msg:gsub("[\r\n]+", " "):gsub("^%s+", ""):gsub("%s+$", "") or ""
	msg = clip(msg, EB.SAY_MAX):gsub("%s+$", "")
	EB.db.say[key] = (msg ~= "" and msg ~= SAY_DEFAULT[key]) and msg or nil
end

-- the message with its {words} filled in
local SAY_WORD = { enchants = true, enchant = true, mats = true, slot = true, book = true }
local function fillText(msg, vars)
	local out = msg:gsub("{(%a+)}", function(k)
		if not SAY_WORD[k] then return nil end   -- {star}, {skull} and anything else of yours stays as typed
		local v = vars and vars[k]
		if v == nil and k == "book" then v = EB.BookLink() end
		return v or ""   -- a word that doesn't belong to this message is left out
	end)
	out = out:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
	return out
end
local function fill(key, vars)
	local out = fillText(EB.SayText(key), vars)
	if out == "" then out = fillText(SAY_DEFAULT[key], vars) end   -- your wording came out empty: the default is said
	return out
end
EB.FillSay = fill

-- a whisper over 255 characters is refused, and so is one with a link cut in half: links become plain names, then it is cut
local function fit(msg)
	if #msg <= 255 then return msg end
	msg = msg:gsub("|c%x%x%x%x%x%x%x%x(|H.-|h.-|h)|r", "%1"):gsub("|cn[^:|]*:(|H.-|h.-|h)|r", "%1"):gsub("|H.-|h(.-)|h", "%1")
	return clip(msg, 255)
end

-- "4 Large Brilliant Shard, 2 Righteous Orb" for one enchant, or nil when the addon has no list for it
function EB.MatsText(id)
	local src = EB.SOURCES and EB.SOURCES[id]
	if not (src and src.r and src.r[1]) then return nil end
	local parts = {}
	for _, x in ipairs(src.r) do parts[#parts + 1] = ("%d %s"):format(x[2], x[1]) end
	return table.concat(parts, ", ")
end

-- whispers them what to bring, one enchant per whisper when they don't fit together
function EB.TellMats(name, ids)
	local lines, seen = {}, {}
	for _, id in ipairs(ids or {}) do
		local mats = EB.MatsText(id)
		if mats then
			local vars = { enchant = EB.Name(id), mats = mats }
			local line = fill("mats", vars)
			if #line > 255 then line = fillText(SAY_DEFAULT.mats, vars) end   -- a list of mats is never cut short
			if not seen[line] then seen[line] = true lines[#lines + 1] = fit(line) end   -- a wording without {enchant} or {mats} is said once
		end
	end
	if #lines == 0 then return false end
	local msg = ""
	for _, line in ipairs(lines) do
		if msg ~= "" and #msg + 1 + #line > 255 then
			Whisper(name, msg)
			msg = ""
		end
		msg = msg == "" and line:sub(1, 255) or (msg .. " " .. line)
	end
	if msg ~= "" then Whisper(name, msg) end
	EB.TouchCustomer(name)
	return true
end

function EB.Invite(name)
	if EB.stats then EB.stats.invites = EB.stats.invites + 1 end
	local w = EB.WantsOf(name)
	if w then w.invited = GetTime() end
	EB.TouchCustomer(name)
	if C_PartyInfo and C_PartyInfo.InviteUnit then
		C_PartyInfo.InviteUnit(name)
	elseif InviteUnit then
		InviteUnit(name)
	end
end

function EB.Offer(name, ids, delayed)
	local w = EB.WantsOf(name)
	if w then w.offered = GetTime() end
	EB.TouchCustomer(name)
	if ids and #ids > 0 then
		-- links when they fit, else plain names, else fewer of them (a cut link makes the game refuse the whisper)
		local book = EB.BookLink()
		local function made(list) return fill("offer", { enchants = list, book = book }) end
		local msg = made(joinNames(ids, true))
		if #msg > 255 then msg = made(joinNames(ids, false)) end
		local n = #ids
		while #msg > 255 and n > 1 do
			n = n - 1
			local few = {}
			for i = 1, n do few[i] = ids[i] end
			msg = made(joinNames(few, false) .. (" and %d more"):format(#ids - n))
		end
		Whisper(name, fit(msg), delayed)
	else
		local link = EB.BookLink()
		local msg = fill("hello", { book = link })
		-- your own wording places the book itself with {book}; otherwise it goes on the end when that setting is on
		if link and EB.db.opts.linkBookWhisper and not EB.SayText("hello"):find("{book}", 1, true) and #msg + #link + 18 <= 255 then
			msg = msg .. " All my enchants: " .. link
		end
		Whisper(name, fit(msg), delayed)
	end
end

-- whispers this session, newest last, for the Customers tab
EB.chatLog = EB.chatLog or {}
EB.stats = EB.stats or { trade = 0, yell = 0, customers = 0, invites = 0, whispersIn = 0, whispersOut = 0 }
function EB.LogWhisper(dir, who, text)
	local log = EB.chatLog
	log[#log + 1] = { t = GetTime(), clock = date and date("%H:%M") or "", dir = dir, who = who, text = text }
	while #log > 100 do table.remove(log, 1) end
	EB.TouchCustomer(who)
	if dir == "in" then EB.stats.whispersIn = EB.stats.whispersIn + 1 else EB.stats.whispersOut = EB.stats.whispersOut + 1 end
	if EB.RefreshHub then EB.RefreshHub() end
	if EB.RefreshDeal then EB.RefreshDeal() end
end

-- off the Waiting list; keep = still remember what they asked for (they're coming, not gone)
function EB.DismissSuggestion(name, keep)
	if not keep then EB.DropWant(name) end
	for i = #EB.suggestions, 1, -1 do
		if sameName(EB.suggestions[i].name, name) then table.remove(EB.suggestions, i) end
	end
	if EB.RefreshUI then EB.RefreshUI() end
end

-- ---------------------------------------------------------------------------
-- Whispers to me
-- ---------------------------------------------------------------------------

local function canReply(sender, key)
	local k = sender .. "#" .. key
	local now = GetTime()
	if lastReply[k] and now - lastReply[k] < EB.db.opts.replyWait then return false end
	lastReply[k] = now
	return true
end

-- Builds the whisper answer for a message. Returns reply text (or nil), the learned ids asked for, a kind.
-- A request for a particular enchant only ever gets a yes or no for that enchant: no other
-- enchants, no book link, no "what do you need?".
local hasWord = EB.HasWord

-- They already have their materials ("I have materials already", "got mats").
local MATS = { "mats", "mat", "materials", "material", "reagents", "the stuff" }
local NO_MATS = { "no mats", "dont have mats", "dont have the mats", "need mats", "without mats", "no materials", "dont have materials", "your mats", "ur mats" }
local function hasMats(norm)
	for _, w in ipairs(NO_MATS) do if hasWord(norm, w) then return false end end
	for _, w in ipairs(MATS) do if hasWord(norm, w) then return true end end
	return false
end

-- "what do you have?" style questions (answered inside a conversation)
local WHAT_QUESTIONS = { "what do you have", "what you have", "what do u have", "what u have", "what can you do", "what can u do",
	"what do you do", "what you got", "what do you got", "what u got", "what have you got", "whatcha got", "what enchants",
	"what enchant", "which enchants", "which enchant", "what can you enchant", "what are your enchants", "your enchants",
	"what else", "list", "show me" }
local function asksWhatIHave(norm)
	for _, w in ipairs(WHAT_QUESTIONS) do if hasWord(norm, w) then return true end end
	return false
end

-- convo = true when we're already talking to them: then a "no" is always worth saying.
function EB.AnswerFor(text, convo)
	local ids, norm, slots, info = EB.MatchEnchants(text)
	local o = EB.db.opts
	local sayNo = o.replyMissing or (convo and o.convoSayNo)
	local have, missing = {}, {}
	for _, id in ipairs(ids) do
		if EB.db.recipes[id].learned then have[#have + 1] = id else missing[#missing + 1] = id end
	end

	if info.specific then
		local parts = {}
		if #have > 0 then parts[#parts + 1] = fill("yes", { enchants = joinNames(have, true) }) end
		if sayNo then
			local no = {}
			for _, id in ipairs(missing) do no[#no + 1] = EB.Name(id) end
			for _, u in ipairs(info.unknown) do
				no[#no + 1] = info.slotText and (u .. " (" .. info.slotText .. ")") or u
			end
			if #no > 0 then
				local list = #no == 1 and no[1] or (table.concat(no, ", ", 1, #no - 1) .. " or " .. no[#no])
				parts[#parts + 1] = fill("no", { enchants = list })
			end
		end
		if #parts == 0 then return nil, have, nil end
		if #have > 0 then
			parts[#parts + 1] = fill(hasMats(norm) and "invite" or "bring")
		end
		return fit(table.concat(parts, " ")), have, "match"
	end

	local book = o.linkBookWhisper and EB.BookLink()
	local function withBook(msg)
		if book and not msg:find(book, 1, true) and #msg + #book + 22 <= 255 then return msg .. " All my enchants: " .. book end
		return msg
	end

	-- No particular enchant: "what can you do for boots?" or a general "you enchanting?"
	if next(slots) then
		local slotIds = {}
		for _, e in ipairs(EB.Ranked(false)) do
			local r = EB.db.recipes[e.id]
			if r.slot and slots[r.slot] then slotIds[#slotIds + 1] = e.id end
		end
		if #slotIds > 0 then
			local more = #slotIds > 4 and (" (+%d more)"):format(#slotIds - 4) or ""
			local shown = {}
			for i = 1, math.min(4, #slotIds) do shown[i] = slotIds[i] end
			return fit(withBook(fill("slot", { slot = info.slotText or "that", enchants = joinNames(shown, false) .. more }))), {}, "slot"
		elseif (EB.MentionsEnchanting(norm) or convo) and sayNo then
			return fit(fill("noSlot", { slot = info.slotText or "that slot" })), {}, "slot"
		end
		return nil, {}, nil
	end
	-- "what enchant do you have?" -> a short line and the [Enchanting] link, so they can browse everything
	if asksWhatIHave(norm) and (convo or EB.MentionsEnchanting(norm)) then
		local link = EB.BookLink()
		if link then
			return fit(fill("book", { book = link })), {}, "general"
		end
	end
	if EB.MentionsEnchanting(norm) or (convo and asksWhatIHave(norm)) then
		local picks = EB.AdPicks()
		if #picks > 0 then
			if asksWhatIHave(norm) then
				return fit(fill("some", { enchants = joinNames(picks, false) })), {}, "general"
			end
			return fit(withBook(fill("popular", { enchants = joinNames(picks, false) }))), {}, "general"
		end
	end
	return nil, {}, nil
end

-- ---------------------------------------------------------------------------
-- Conversations: once you whisper someone (the addon or you typing), every enchant they mention for
-- the next few minutes gets a yes or a no, even when "only whisper about enchants I have" is on.
-- ---------------------------------------------------------------------------

EB.convos = {}
local function convoKey(name) return ((name:match("^[^-]+") or name)):lower() end

function EB.TouchConvo(name)
	if name then EB.convos[convoKey(name)] = GetTime() end
end

function EB.InConvo(name)
	local o = EB.db.opts
	if not o.convo or not name then return false end
	local t = EB.convos[convoKey(name)]
	return t ~= nil and GetTime() - t <= o.convoMinutes * 60
end

function EB.OnWhisper(text, sender, guid)
	if not EB.HasLearned() then return end
	local ids = EB.MatchEnchants(text)
	for _, id in ipairs(ids) do EB.AddDemand(id, sender, 1 / #ids, nil, text) end

	local inConvo = EB.InConvo(sender)
	if inConvo then EB.TouchConvo(sender) end
	local reply, have, kind = EB.AnswerFor(text, inConvo)
	if not reply then return end
	-- the same answer isn't repeated to the same person within the cooldown; a different one is fine
	if EB.db.opts.reply and canReply(sender, reply) then
		Whisper(sender, reply, "replyDelay")
		EB.TouchConvo(sender)
	end
	if #have > 0 then
		EB.NoteWant(sender, have, "whisper", text, guid)
		if EB.db.opts.autoInvite then
			C_Timer.After(EB.ReplyDelay("inviteDelay"), function() EB.Invite(sender) end)
			if EB.PopOpen then EB.PopOpen(sender, have) end
		else
			EB.Suggest(sender, have, "whisper", text, guid)
		end
	end
	if EB.RefreshUI then EB.RefreshUI() end
end

-- ---------------------------------------------------------------------------
-- Public chat (Trade, General, LFG, say, yell)
-- ---------------------------------------------------------------------------

-- An automatic invite only goes out when it can work and wouldn't pester: you can invite (alone, or leading a
-- group with room), you're not in a dungeon, they aren't with you already, and they weren't invited minutes ago.
local autoInvited = {}
local AUTO_INVITE_AGAIN = 300
local function iCanInvite(name)
	if EB.InMyGroup(name) then return false end
	local ok, yes = pcall(function()
		if IsInInstance and IsInInstance() then return false end
		if IsInGroup and IsInGroup() then
			if not (UnitIsGroupLeader and UnitIsGroupLeader("player")) and not (UnitIsGroupAssistant and UnitIsGroupAssistant("player")) then return false end
			local raid = IsInRaid and IsInRaid()
			if GetNumGroupMembers and GetNumGroupMembers() >= (raid and 40 or 5) then return false end
		end
		return true
	end)
	return ok and yes or false
end
function EB.AutoInvite(name)
	local key, now = wantKey(name), GetTime()
	if autoInvited[key] and now - autoInvited[key] < AUTO_INVITE_AGAIN then return false end
	local w = EB.WantsOf(name)
	if w and w.invited and now - w.invited < AUTO_INVITE_AGAIN then return false end   -- invited by hand or after a whisper
	if not iCanInvite(name) then return false end
	autoInvited[key] = now
	C_Timer.After(EB.ReplyDelay("inviteDelay"), function()
		if EB.db.opts.autoInviteTrade and iCanInvite(name) then EB.Invite(name) if EB.RefreshUI then EB.RefreshUI() end end
	end)
	return true
end

-- A request that names a city ("LF enchanter in SW") from someone in another city than you: no automatic invite.
-- Short names that are also words ("if", "darn") only count next to a place word, at the very end, or as capitals.
local CITY_WORDS = {
	[1453] = { "stormwind", "sw" },
	[1454] = { "orgrimmar", "org", "orgri" },
	[1455] = { "ironforge" },
	[1456] = { "thunder bluff", "thunderbluff", "tb" },
	[1457] = { "darnassus" },
	[1458] = { "undercity", "uc" },
}
local CITY_SHORT = { [1455] = "if", [1457] = "darn" }
local PLACE_BEFORE = { "in", "at", "im in", "to", "near", "inside" }
local PLACE_AFTER = { "bank", "ah", "bridge", "auction house", "mailbox", "inn", "gates", "gate" }
local function namesShort(norm, raw, word)
	for _, b in ipairs(PLACE_BEFORE) do if norm:find(" " .. b .. " " .. word .. " ", 1, true) then return true end end
	for _, a in ipairs(PLACE_AFTER) do if norm:find(" " .. word .. " " .. a .. " ", 1, true) then return true end end
	if norm:sub(-(#word + 2)) == " " .. word .. " " then return true end
	-- written in capitals in a message that isn't all capitals
	if type(raw) == "string" and raw:find("%l") and raw:find("%f[%a]" .. word:upper() .. "%f[%A]") then return true end
	return false
end
-- the city maps a message names, or nil when it names none
function EB.CitiesNamed(norm, raw)
	local named
	for map, words in pairs(CITY_WORDS) do
		for _, w in ipairs(words) do
			if norm:find(" " .. w .. " ", 1, true) then named = named or {} named[map] = true end
		end
	end
	for map, w in pairs(CITY_SHORT) do
		if namesShort(norm, raw, w) then named = named or {} named[map] = true end
	end
	return named
end
-- the city map you're standing in: a number, false when you're in no city, nil when the game won't say
function EB.MyCity()
	if not (C_Map and C_Map.GetBestMapForUnit) then return nil end
	local ok, city = pcall(function()
		local map = C_Map.GetBestMapForUnit("player")
		for _ = 1, 5 do
			if not map or map == 0 or isSecret(map) then return false end
			if CITY_WORDS[map] then return map end
			local info = C_Map.GetMapInfo and C_Map.GetMapInfo(map)
			map = info and info.parentMapID
		end
		return false
	end)
	if ok then return city end
end
-- true when the message says which city they're in and it isn't yours
function EB.SaysOtherCity(norm, raw)
	local named = EB.CitiesNamed(norm, raw)
	if not named then return false end
	local mine = EB.MyCity()
	if mine == nil then return false end
	return not (mine and named[mine])
end

-- "Any suggestions for a glove enchant on a mage?": no enchant named, an item named, and they want advice.
-- The answer is your own enchants for that item, the ones that suit the class they named first.
local ADVICE_WORDS = { "suggestions", "suggestion", "suggest", "recommend", "recommendation", "recommendations", "recommended", "advice", "best", "good",
	"what enchant", "what enchants", "which enchant", "which enchants", "what ench", "which ench", "what should i", "what do i", "what to put", "what to get", "ideas", "bis" }
local ADVICE_NOT = { "lfw", "wts", "selling", "i can do", "i enchant", "enchanter here", "my enchants", "your mats", "ur mats", "customers", "free", "trainer",
	"formula", "recipe", "guild", "recruiting", "leveling enchanting", "levelling enchanting", "skill up", "skill ups" }
local CASTER = { spellpower = true, intellect = true, spirit = true, mp5 = true }
local MELEE = { agility = true, strength = true, haste = true, crit = true, weapondamage = true }
local function with(base, more) local t = {} for k in pairs(base) do t[k] = true end for _, k in ipairs(more) do t[k] = true end return t end
local CLASS_STATS = {
	mage = with(CASTER, { "firedmg", "frostdmg", "arcanedmg" }),
	warlock = with(CASTER, { "shadowdmg", "firedmg" }),
	priest = with(CASTER, { "healing", "shadowdmg", "holydmg" }),
	healer = with(CASTER, { "healing" }),
	caster = with(CASTER, { "firedmg", "frostdmg", "arcanedmg", "shadowdmg", "naturedmg", "holydmg", "healing" }),
	paladin = with(CASTER, { "healing", "holydmg", "strength", "defense", "block", "threat", "haste", "crit", "weapondamage" }),
	shaman = with(CASTER, { "healing", "naturedmg", "firedmg", "frostdmg", "agility", "strength", "haste", "crit", "weapondamage" }),
	druid = with(CASTER, { "healing", "naturedmg", "arcanedmg", "agility", "strength", "haste", "crit", "dodge", "threat" }),
	warrior = with(MELEE, { "defense", "block", "dodge", "threat" }),
	tank = with(MELEE, { "defense", "block", "dodge", "threat" }),
	rogue = with(MELEE, { "dodge" }),
	hunter = with(MELEE, { "intellect" }),
	melee = with(MELEE, {}),
}
local CLASS_WORDS = { mage = "mage", mages = "mage", warlock = "warlock", lock = "warlock", priest = "priest", healer = "healer", healing = "healer", resto = "healer",
	holy = "healer", caster = "caster", casters = "caster", paladin = "paladin", pally = "paladin", pala = "paladin", shaman = "shaman", shammy = "shaman", sham = "shaman",
	druid = "druid", warrior = "warrior", warr = "warrior", war = "warrior", tank = "tank", prot = "tank", rogue = "rogue", hunter = "hunter", melee = "melee" }
-- good on anyone
local ANY_CLASS = { stamina = true, allstats = true, health = true, armor = true, allres = true, fireres = true, natureres = true, frostres = true, shadowres = true, arcaneres = true }
local GATHERING = { fishing = true, herbalism = true, mining = true, skinning = true }

-- nil when the message isn't asking for advice; else { ids = your enchants to suggest (best first), slot = "gloves", class = "mage" or nil }
function EB.AdviceFor(norm, raw, slots, info, ids)
	if (ids and #ids > 0) or not slots or not next(slots) then return nil end
	if type(raw) == "string" and (raw:find("|Henchant:", 1, true) or raw:find("|Htrade:", 1, true) or raw:find("|Hitem:", 1, true)) then return nil end
	local asks = false
	for _, w in ipairs(ADVICE_WORDS) do if norm:find(" " .. w .. " ", 1, true) then asks = true break end end
	if not asks then return nil end
	for _, w in ipairs(ADVICE_NOT) do if norm:find(" " .. w .. " ", 1, true) then return nil end end
	local class
	for word in norm:gmatch("%S+") do if CLASS_WORDS[word] then class = CLASS_WORDS[word] break end end
	local suits = class and CLASS_STATS[class]
	local fits, anyone = {}, {}
	for _, e in ipairs(EB.Ranked(false)) do
		local r = EB.db.recipes[e.id]
		if r and r.learned and r.slot and slots[r.slot] then
			local good, neutral, gather = false, false, false
			for _, st in ipairs(r.stats or {}) do
				if GATHERING[st.s] then gather = true end
				if suits and suits[st.s] then good = true end
				if ANY_CLASS[st.s] then neutral = true end
			end
			if #(r.stats or {}) == 0 then neutral = true end   -- riding skill, movement speed and the like
			if not gather then
				if not suits or good then fits[#fits + 1] = e.id elseif neutral then anyone[#anyone + 1] = e.id end
			end
		end
	end
	for _, id in ipairs(anyone) do fits[#fits + 1] = id end
	-- of two that give the same single thing ("+7 Agility", "+15 Agility"), only the bigger is worth suggesting
	local top = {}
	for _, id in ipairs(fits) do
		local st = EB.db.recipes[id].stats or {}
		if #st == 1 and type(st[1].n) == "number" and (not top[st[1].s] or st[1].n > top[st[1].s]) then top[st[1].s] = st[1].n end
	end
	local kept = {}
	for _, id in ipairs(fits) do
		local st = EB.db.recipes[id].stats or {}
		if not (#st == 1 and type(st[1].n) == "number" and st[1].n < top[st[1].s]) then kept[#kept + 1] = id end
	end
	fits = kept
	while #fits > 4 do fits[#fits] = nil end
	return { ids = fits, slot = (info and info.slotText) or "that", class = class }
end

function EB.OnPublic(text, sender, guid)
	local ids, norm, slots, info = EB.MatchEnchants(text)
	local wantsEnchanter = EB.MentionsEnchanting(norm)
	if #ids == 0 and not wantsEnchanter and not info.specific then return end
	-- asking what to put on an item: suggest your own enchants for it
	local advice = not info.specific and EB.AdviceFor(norm, text, slots, info, ids)
	if advice then
		if not EB.HasLearned() or #advice.ids == 0 then return end
		local o = EB.db.opts
		if o.offer or o.suggestTrade then EB.NoteWant(sender, advice.ids, "trade", text, guid) end
		if o.suggestTrade then EB.Suggest(sender, advice.ids, "trade", text, guid) end
		if o.offer and canReply(sender, "offer") then
			Whisper(sender, fit(fill("slot", { slot = advice.slot, enchants = joinNames(advice.ids, false, nil, nil, true) })), "offerDelay")
		end
		return
	end
	-- Only someone clearly asking for an enchant is a customer. An enchanter offering ("anyone want free X?"),
	-- a linked enchant, a price list or plain talk about enchants is nobody's request: not counted, not listed.
	local asking = EB.IsAsking(norm, text)
	if not asking then return end

	for _, id in ipairs(ids) do EB.AddDemand(id, sender, 1 / #ids, nil, text) end

	if not EB.HasLearned() then return end
	local have = {}
	for _, id in ipairs(ids) do
		if EB.db.recipes[id].learned then have[#have + 1] = id end
	end
	-- Asked for a particular enchant and I don't have it: not my customer.
	if info.specific and #have == 0 then return end

	if EB.db.opts.offer and #have > 0 and canReply(sender, "offer") then
		EB.Offer(sender, have, "offerDelay")
	end
	-- automatic invites: only for the Trade channel, and only someone clearly asking
	local inviting = EB.db.opts.autoInviteTrade and #have > 0 and asking and type(EB.asking) == "table" and EB.asking.how == "trade"
		and not EB.SaysOtherCity(norm, text)   -- they said which city, and it isn't mine
	if #have > 0 and (EB.db.opts.offer or EB.db.opts.suggestTrade or inviting) then EB.NoteWant(sender, have, "trade", text, guid) end
	if EB.db.opts.suggestTrade then EB.Suggest(sender, have, "trade", text, guid) end
	if inviting then EB.AutoInvite(sender) end
end

-- ---------------------------------------------------------------------------
-- Ads. Trade and /yell need a real click or key press, so the timer only
-- marks an ad as due; the Post button / keybind / "/eb post" sends it.
-- ---------------------------------------------------------------------------

local TRADE_TEMPLATES = {
	"Enchanter LFW! %s and more. Your mats, tips welcome. /w me!",
	"Need enchants? I can do %s + more. Whisper me, I'll invite!",
	"Enchanter LF customers: %s and lots more. /w for invite, your mats!",
	"Enchanter here: %s. Have mats? Whisper me!",
}
local YELL_TEMPLATES = {
	"Enchanter available! %s and more, whisper me!",
	"Need an enchant? I do %s. /w me!",
	"Enchanter here! %s. Whisper me for an invite!",
}

-- "[Stormwind]" for the start of ads: the zone you're in, without a trailing " City"
function EB.CityTag()
	local zone = (GetRealZoneText and GetRealZoneText()) or (GetZoneText and GetZoneText()) or ""
	if type(zone) ~= "string" or zone == "" then return "" end
	zone = zone:gsub("^The ", ""):gsub(" City$", "")
	return "[" .. zone .. "] "
end

local CITIES = { [1453] = true, [1454] = true, [1455] = true, [1456] = true, [1457] = true, [1458] = true }
-- (Stormwind, Orgrimmar, Ironforge, Thunder Bluff, Darnassus, Undercity)
function EB.InCity()
	if not (C_Map and C_Map.GetBestMapForUnit) then return true end   -- can't tell: the channel decides
	local map = C_Map.GetBestMapForUnit("player")
	for _ = 1, 5 do   -- a district or building map sits inside its city's map
		if not map or map == 0 then return false end
		if CITIES[map] then return true end
		local info = C_Map.GetMapInfo and C_Map.GetMapInfo(map)
		map = info and info.parentMapID
	end
	return false
end

-- the Trade channel's number, only while you can really use it (in a city)
function EB.TradeChannel()
	if not EB.InCity() then return nil end
	local list = { GetChannelList() }
	for i = 1, #list, 3 do
		local id, name, off = list[i], list[i + 1], list[i + 2]   -- off: still listed, but not usable here
		if type(name) == "string" and not off then
			local n = name:lower()
			if n:find("^trade") and not n:find("service") then return id end
		end
	end
	return nil
end

local function schedule(kind)
	local o = EB.db.opts
	local lo, hi = o[kind .. "Min"], o[kind .. "Max"]
	if hi < lo then hi = lo end
	EB.nextAt[kind] = GetTime() + (lo + math.random() * (hi - lo)) * 60
	EB.due[kind] = false
end
EB.Schedule = schedule

-- Every ad (Trade and Yell) ends with your [Enchanting] book link. To fit chat's 255-character limit it
-- gives up, in order: enchant links (names instead), the longer wordings, then enchants one by one, and only
-- for a single enchant that still doesn't fit, what it gives ("+3") - never the book link,
-- and it never cuts a link in half (the game would refuse the whole message).
local SHORT_AD = { trade = "Enchanter LFW! Whisper me, your mats.", yell = "Enchanter here, whisper me!" }

-- Your own ad, exactly as you wrote it (nil: not turned on, or empty). A link to your own Enchanting book in it
-- is swapped for the newest one, so it always shows your current enchants.
function EB.CustomAd(kind)
	if not EB.db.opts[kind == "trade" and "customTrade" or "customYell"] then return nil end
	local msg = (EB.db.customAd or ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
	if msg == "" then return nil end
	local mine = EB.BookLink()
	local new = mine and mine:match("|H(trade:[^|]*)|h")
	local who = new and new:match("^trade:(Player%-[%w%-]-):")
	if who then
		local fresh = msg:gsub("|H(trade:[^|]*)|h", function(l)
			if l:match("^trade:(Player%-[%w%-]-):") == who then return "|H" .. new .. "|h" end
		end)
		if #fresh <= 255 then msg = fresh end
	end
	return msg
end

function EB.BuildAd(kind, picks)
	local own = EB.CustomAd(kind)
	if own then return own end
	picks = picks or EB.AdPicks()
	if #picks == 0 then return nil end
	local o = EB.db.opts
	local isTrade = kind == "trade"
	local templates = isTrade and TRADE_TEMPLATES or YELL_TEMPLATES
	local tpl = templates[math.random(#templates)]
	local book = EB.BookLink()
	local tail = book and (" All my enchants: " .. book) or ""
	local city = isTrade and EB.CityTag() or ""   -- yells only reach people nearby, so no city there
	tpl = city .. tpl

	local function fit(some, links, bonus, wording)
		local msg = (wording or tpl):format(joinNames(some, links, nil, true, bonus)) .. tail
		return #msg <= 255 and msg or nil
	end
	for n = #picks, 1, -1 do
		local some = {}
		for i = 1, n do some[i] = picks[i] end
		local msg = (o.linkEnchants and isTrade and fit(some, true, true)) or fit(some, false, true)
		if msg then return msg end
		for _, other in ipairs(templates) do
			msg = fit(some, false, true, city .. other)
			if msg then return msg end
		end
	end
	local plain = fit({ picks[1] }, false, false)
	if plain then return plain end
	-- last resort: a short line + the book link
	if book then return city .. SHORT_AD[kind] .. tail end
	return tpl:format(joinNames({ picks[1] }, false, nil, true))
end

-- Called from a click, keybind or slash command (hardware event).
-- force = "trade" or "yell" sends that one (the Trade / Yell buttons); nil picks whichever is due.
function EB.Post(force)
	if not EB.enabled then return end
	if EB.IsGuest() then EB.Print(EB.GUEST_NO_ADS) return end
	if not EB.HasLearned() then
		EB.Print("Open your Enchanting window once so I know which enchants you have.")
		return
	end
	local o = EB.db.opts
	local tradeId = EB.TradeChannel()
	local kind
	if force == "yell" then
		kind = "yell"
	elseif force == "trade" then
		if not tradeId then EB.Print("Trade ads only work in a city.") return end
		kind = "trade"
	elseif o.trade and EB.due.trade and tradeId then kind = "trade"
	elseif o.yell and EB.due.yell then kind = "yell"
	elseif o.trade and tradeId then kind = "trade"
	elseif o.yell then kind = "yell" end
	if not kind then
		EB.Print("Nothing to post: Trade ads are off or you're not in a Trade channel, and yelling is off.")
		return
	end
	local msg = EB.BuildAd(kind)
	if not msg then return end
	if not EB.db.bookLink and not EB.warnedNoBook and not EB.CustomAd(kind) then
		EB.warnedNoBook = true
		EB.Print("|cffff8040Couldn't get your [Enchanting] link, so this ad goes without it. Type /eb link to see why.|r")
	end
	if kind == "trade" then
		SendChatMessage(msg, "CHANNEL", nil, tradeId)
	else
		SendChatMessage(msg, "YELL")
	end
	schedule(kind)
	if EB.stats then EB.stats[kind] = EB.stats[kind] + 1 end
	EB.lastAd = EB.lastAd or {}
	EB.lastAd[kind] = { msg = msg, t = GetTime() }
	if EB.RefreshUI then EB.RefreshUI() end
	if EB.RefreshHub then EB.RefreshHub() end
end

-- one error used to stop the game's repeating timer for good (ads never glowed again):
-- every step is protected now, and the first error is reported once
local tickErrorShown = {}
local function guard(what, fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok and not tickErrorShown[what] then
		tickErrorShown[what] = true
		EB.Print(("|cffff6060Error in %s (please tell the author):|r %s"):format(what, tostring(err)))
	end
end

function EB.Tick()
	if not EB.enabled then return end
	local now = GetTime()
	local o = EB.db.opts
	local became, guest = false, EB.IsGuest()   -- nothing to advertise without Enchanting
	for _, kind in ipairs({ "trade", "yell" }) do
		if o[kind] and not guest and not EB.due[kind] and now >= (EB.nextAt[kind] or 0) then
			if kind ~= "trade" or EB.TradeChannel() then
				EB.due[kind] = true
				became = true
			end
		end
	end
	if became and o.adSound and PlaySound then
		pcall(PlaySound, (SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON) or 856)
	end
	guard("customer list", EB.PruneSuggestions)
	if EB.RefreshUI then guard("window", EB.RefreshUI) end
	if EB.RefreshHub then guard("main window", EB.RefreshHub) end
	if EB.RefreshDeal then guard("customer window", EB.RefreshDeal) end
	if EB.RefreshMinimapButton then guard("minimap button", EB.RefreshMinimapButton) end
end

function EB.SafeTick() guard("ad timer", EB.Tick) end

-- ---------------------------------------------------------------------------
-- Events
-- ---------------------------------------------------------------------------

local f = CreateFrame("Frame")
EB.eventFrame = f
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("TRADE_SKILL_SHOW")
f:RegisterEvent("TRADE_SKILL_CLOSE")
f:RegisterEvent("TRADE_SKILL_LIST_UPDATE")
f:RegisterEvent("NEW_RECIPE_LEARNED")
pcall(f.RegisterEvent, f, "LEARNED_SPELL_IN_SKILL_LINE")   -- the same news, in case the first doesn't come
f:RegisterEvent("SKILL_LINES_CHANGED")
f:RegisterEvent("CHAT_MSG_WHISPER")
f:RegisterEvent("CHAT_MSG_WHISPER_INFORM")
f:RegisterEvent("CHAT_MSG_CHANNEL")
f:RegisterEvent("CHAT_MSG_SAY")
f:RegisterEvent("CHAT_MSG_YELL")

local scanPending = false
local function scanSoon()
	if scanPending then return end
	scanPending = true
	C_Timer.After(0.5, function()
		scanPending = false
		local ok, n = EB.ScanRecipes()
		if ok then
			if EB.RefreshMissing then EB.RefreshMissing() end
			if not EB.announcedScan then
				EB.announcedScan = true
				EB.Print(("Read your Enchanting book: %d enchants learned."):format(n))
			end
			EB.ApplyFavorites()
			if EB.RefreshUI then EB.RefreshUI() end
			if EB.RefreshOptions then EB.RefreshOptions() end
		end
	end)
end

f:SetScript("OnEvent", function(self, event, ...)
	if event == "ADDON_LOADED" then
		if ... == ADDON then
			EB.InitDB()
			-- made now so OneForAll's minimap collector finds it on its scans after login
			if EB.CreateMinimapButton then EB.CreateMinimapButton() end
		end
	elseif event == "PLAYER_LOGIN" then
		-- First ads come a little sooner than the normal gap.
		EB.nextAt.trade = GetTime() + 60 + math.random() * 120
		EB.nextAt.yell = GetTime() + 180 + math.random() * 240
		C_Timer.NewTicker(1, EB.SafeTick)
		-- only for characters with Enchanting; professions can take a moment to load at login
		local function check(final)
			if EB.CheckEnchanting() then
				local n = EB.CleanDemand()
				if n > 0 then EB.Print(("Removed %d ads and other non-requests from what people ask for."):format(n)) end
				EB.FindBookLink()
				if final and not EB.HasLearned() and not EB.toldOpen and not EB.IsGuest() then
					EB.toldOpen = true
					EB.Print("Open your Enchanting window once so I can read which enchants you know. /eb for the window.")
				end
			end
		end
		check(false)
		C_Timer.After(5, function() check(true) end)
	elseif event == "LEARNED_SPELL_IN_SKILL_LINE" then
		if (...) == 7411 then EB.LearnedEnchanting() else EB.LearnRecipe((...)) end
	elseif event == "TRADE_SKILL_CLOSE" then
		if EB.DockStep then EB.DockStep() end
	elseif event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_LIST_UPDATE" or event == "NEW_RECIPE_LEARNED" then
		if EB.IsEnchantingOpen() then EB.SetEnabled(true) end
		if not EB.enabled then return end
		if event == "NEW_RECIPE_LEARNED" then EB.LearnRecipe((...)) end
		scanSoon()
		if EB.DockStep then EB.DockStep() end   -- the small window comes and goes with Enchanting
		-- the window's link can come a moment after it opens; try again
		C_Timer.After(2, EB.FindBookLink)
	elseif event == "SKILL_LINES_CHANGED" then
		-- learned or dropped Enchanting
		if EB.CheckEnchanting() then EB.FindBookLink() end
	else
		if not EB.enabled then return end
		local text, sender = ...
		if not text or not sender or isSecret(text) or isSecret(sender) then return end
		local guid = select(12, ...)
		-- enchanters talking in their chat room aren't customers
		if event == "CHAT_MSG_CHANNEL" and EB.IsRoomChannel and EB.IsRoomChannel((select(9, ...)), (select(4, ...))) then return end
		if EB.IsMe(sender, (select(12, ...))) then return end   -- never count or answer yourself
		local o = EB.db.opts
		if event == "CHAT_MSG_WHISPER_INFORM" then
			-- you (or the addon) whispered them: that starts or continues a conversation
			EB.TouchConvo(sender)
			EB.LogWhisper("out", sender, text)
		elseif event == "CHAT_MSG_WHISPER" then
			EB.LogWhisper("in", sender, text)
			EB.OnWhisper(text, sender, guid)
		elseif event == "CHAT_MSG_CHANNEL" then
			if o.listenChannels then
				local base, zoneID = select(9, ...), select(7, ...)
				EB.asking = EB.PlaceOfMessage(event, base, not isSecret(zoneID) and zoneID or nil)
				local ok, err = pcall(EB.OnPublic, text, sender, guid)
				EB.asking = nil
				if not ok then error(err, 0) end
			end
		elseif o.listenSay then
			EB.asking = EB.PlaceOfMessage(event)
			local ok, err = pcall(EB.OnPublic, text, sender, guid)
			EB.asking = nil
			if not ok then error(err, 0) end
		end
	end
end)
