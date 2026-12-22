-- Enchanter Kit: the Customers tab of the main window. Who's waiting on the left, the one you picked in full on
-- the right (what they want, the mats, your whispers with them), and this session's numbers along the bottom.
local ADDON, EB = ...

local GOLD, GREY, GREEN, RED, ORANGE = "|cffffd100", "|cff999999", "|cff40ff40", "|cffff6060", "|cffff9933"
local ROWS, EARLIER, WANTS = 8, 5, 4
local LIST_W, DETAIL_X, DETAIL_W = 300, 316, 500
local BOX_H, FOOT_Y, FOOT_H = 492, -508, 54

local C = {}          -- the page's widgets
local selected        -- the picked customer's key (EB.CustomerKey), or nil
local showAll = false -- conversation box: everyone's whispers instead of the picked customer's

local function short(name) return name and (name:match("^[^-]+") or name) or "" end

local function text(parent, font, x, y, w)
	local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
	fs:SetPoint("TOPLEFT", x, y)
	if w then fs:SetWidth(w) end
	fs:SetJustifyH("LEFT")
	return fs
end

local function tip(owner, title, body)
	owner.tipTitle, owner.tipBody = false, false   -- set later for tips that change
	owner:HookScript("OnEnter", function(self)
		local t, b = self.tipTitle or title, self.tipBody or body
		if not t then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine(t)
		if b then GameTooltip:AddLine(b, 1, 1, 1, true) end
		GameTooltip:Show()
	end)
	owner:HookScript("OnLeave", GameTooltip_Hide)
end

local function button(parent, label, w, h, onClick, tipText)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(w, h or 22)
	b:SetText(label)
	-- (a click of yours is the only moment the game lets a /who go out: the next customer in line gets theirs)
	b:SetScript("OnClick", function(...) onClick(...) if EB.WhoNext then EB.WhoNext("button") end end)
	tip(b, label, tipText)
	return b
end

-- the same box as on the Options tab: dark, thin grey border, gold title with a line under it
local function box(page, x, y, w, h, title)
	local b = CreateFrame("Frame", nil, page, "BackdropTemplate")
	b:SetPoint("TOPLEFT", x, y)
	b:SetSize(w, h)
	if b.SetBackdrop then
		b:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = true, tileSize = 16, edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
		b:SetBackdropColor(0, 0, 0, 0.35)
		b:SetBackdropBorderColor(0.6, 0.6, 0.6, 0.9)
	end
	if title then
		b.title = text(b, "GameFontNormalLarge", 12, -10)
		b.title:SetText(title)
		local line = b:CreateTexture(nil, "ARTWORK")
		line:SetColorTexture(1, 0.82, 0, 0.35)
		line:SetPoint("TOPLEFT", 10, -31)
		line:SetPoint("TOPRIGHT", -10, -31)
		line:SetHeight(1)
	end
	return b
end

local function goldLine(parent, y)
	local line = parent:CreateTexture(nil, "ARTWORK")
	line:SetColorTexture(1, 0.82, 0, 0.25)
	line:SetPoint("TOPLEFT", 10, y)
	line:SetPoint("TOPRIGHT", -10, y)
	line:SetHeight(1)
	return line
end

local function clock(secs)
	secs = math.max(0, math.floor(secs + 0.5))
	return ("%d:%02d"):format(math.floor(secs / 60), secs % 60)
end

local function agoWords(t)
	local s = math.max(0, GetTime() - t)
	if s < 5 then return "just now" end
	if s < 60 then return ("%d seconds ago"):format(s) end
	local m = math.floor(s / 60)
	return m == 1 and "1 minute ago" or ("%d minutes ago"):format(m)
end

local function whisperTo(name)
	if ChatFrameUtil and ChatFrameUtil.SendTell then ChatFrameUtil.SendTell(name)
	elseif ChatFrame_SendTell then ChatFrame_SendTell(name)
	elseif ChatFrame_OpenChat then ChatFrame_OpenChat("/w " .. name .. " ") end
end
EB.WhisperTo = whisperTo

-- class colour for a name, or nil when the game didn't say who they are
local function classColor(name)
	local class = EB.ClassOf and EB.ClassOf(name)
	local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
	if type(c) == "table" and type(c.r) == "number" then return c.r, c.g, c.b, class end
end
EB.ClassColorOf = classColor

local function colorName(fs, name)
	local r, g, b = classColor(name)
	if r then fs:SetTextColor(r, g, b) else fs:SetTextColor(1, 0.82, 0) end
end

-- ---------------------------------------------------------------------------
-- Who's who: the waiting list, and the people remembered from earlier
-- ---------------------------------------------------------------------------

-- everything known about one customer: { key, name, waiting = the list entry or nil, want = what they asked for or nil }
local function customer(key)
	if not key then return nil end
	local c
	for _, s in ipairs(EB.suggestions) do
		if EB.CustomerKey(s.name) == key then c = { key = key, name = s.name, waiting = s } break end
	end
	local w = EB.wants[key]
	if w and not EB.WantsOf(w.name) then w = nil end   -- gone quiet too long
	if not c and not w then return nil end
	c = c or { key = key, name = w.name }
	c.want = w
	c.ids = (w and w.ids) or (c.waiting and c.waiting.ids) or {}
	c.text = (w and w.text) or (c.waiting and c.waiting.text)
	c.source = (c.waiting and c.waiting.source) or (w and w.source) or "chat"
	return c
end
EB.Customer = function(name) return name and customer(EB.CustomerKey(name)) end

-- remembered customers who aren't on the waiting list any more, newest first
local function earlier()
	local waiting, list = {}, {}
	for _, s in ipairs(EB.suggestions) do waiting[EB.CustomerKey(s.name)] = true end
	for key, w in pairs(EB.wants) do
		if not waiting[key] and EB.WantsOf(w.name) and #w.ids > 0 then list[#list + 1] = w end
	end
	table.sort(list, function(a, b) return a.t > b.t end)
	return list
end

-- where things stand with them, and the one sensible next step
local function standing(c)
	local w = c.want
	local where, here = EB.WhereAsked(c.name)
	if here then where = GREEN .. where .. "|r" end   -- the zone you're standing in
	if EB.InMyGroup(c.name) then
		local zone = EB.ZoneOfMember(c.name)
		return GREEN .. "In your group|r" .. (zone and (GREY .. " - now in |r" .. zone) or ""), "Open", "window"
	end
	if w and w.invited and GetTime() - w.invited < 90 then return GREEN .. "Invited|r", "Invited", nil end
	if w and w.offered then return GREY .. "Offered - |r" .. where, "Invite", "invite" end
	if c.source == "whisper" or EB.InConvo(c.name) then return where, "Invite", "invite" end
	return where, "Offer", "offer"
end

local function act(c, what)
	if what == "invite" then EB.Invite(c.name)
	elseif what == "offer" then EB.Offer(c.name, c.ids)
	elseif what == "window" and EB.OpenCustomer then EB.OpenCustomer(c.name) end
	EB.RefreshHub()
end

local function pick(key)
	selected = key
	showAll = false
	C.logKey = nil
	EB.RefreshHub()
end

function EB.SelectCustomer(name)
	selected = name and EB.CustomerKey(name) or nil
	showAll, C.logKey = false, nil
end

-- ---------------------------------------------------------------------------
-- Left: the waiting list
-- ---------------------------------------------------------------------------

local function rowBase(parent, w, h)
	local r = CreateFrame("Button", nil, parent)
	r:SetSize(w, h)
	local bg = r:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(1, 1, 1, 0.04)
	r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
	r.sel = r:CreateTexture(nil, "BORDER")
	r.sel:SetAllPoints()
	r.sel:SetColorTexture(1, 0.82, 0, 0.14)
	r.sel:Hide()
	r.mark = r:CreateTexture(nil, "ARTWORK")
	r.mark:SetColorTexture(1, 0.82, 0, 0.9)
	r.mark:SetPoint("TOPLEFT")
	r.mark:SetPoint("BOTTOMLEFT")
	r.mark:SetWidth(3)
	r.mark:Hide()
	r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	return r
end

local function buildList(page)
	local b = box(page, 8, -8, LIST_W, BOX_H, "Waiting")
	C.listBox = b
	C.count = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	C.count:SetPoint("TOPRIGHT", -12, -13)

	C.rows = {}
	for i = 1, ROWS do
		local r = rowBase(b, LIST_W - 12, 54)
		r.name = text(r, "GameFontNormal", 10, -6, 190)
		r.name:SetWordWrap(false)
		r.want = text(r, "GameFontHighlightSmall", 10, -22, 196)
		r.want:SetWordWrap(false)
		r.state = text(r, "GameFontDisableSmall", 10, -36, 196)
		r.state:SetWordWrap(false)
		r.go = button(r, "Invite", 70, 22, function() if r.c and r.what then act(r.c, r.what) end end)
		r.go:SetPoint("TOPRIGHT", -6, -6)
		r.left = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		r.left:SetPoint("TOPRIGHT", -8, -34)
		r.bar = CreateFrame("StatusBar", nil, r)
		r.bar:SetPoint("BOTTOMLEFT", 4, 2)
		r.bar:SetPoint("BOTTOMRIGHT", -4, 2)
		r.bar:SetHeight(3)
		r.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
		local barBg = r.bar:CreateTexture(nil, "BACKGROUND")
		barBg:SetAllPoints()
		barBg:SetColorTexture(0, 0, 0, 0.6)
		r:SetScript("OnClick", function(self, mouse)
			if not self.c then return end
			if mouse == "RightButton" then EB.DismissSuggestion(self.c.name) EB.RefreshHub() else pick(self.c.key) end
		end)
		tip(r, nil, nil)
		r.c, r.what = false, false
		r:Hide()
		C.rows[i] = r
	end

	-- nobody waiting
	local e = CreateFrame("Frame", nil, b)
	e:SetPoint("TOPLEFT", 0, -36)
	e:SetSize(LIST_W, 190)
	C.empty = e
	local t = text(e, "GameFontNormalLarge", 16, -10)
	t:SetText(GREY .. "Nobody is waiting|r")
	local sub = text(e, "GameFontHighlightSmall", 16, -32, LIST_W - 32)
	sub:SetText("People who ask for an enchant show up here.")
	local lt = text(e, "GameFontNormal", 16, -62)
	lt:SetText("Listening to")
	C.listen = {}
	for i = 1, 3 do
		local icon = e:CreateTexture(nil, "ARTWORK")
		icon:SetSize(14, 14)
		icon:SetPoint("TOPLEFT", 16, -64 - i * 19)
		local fs = text(e, "GameFontHighlight", 36, -64 - i * 19, LIST_W - 50)
		fs:SetWordWrap(false)
		C.listen[i] = { icon = icon, fs = fs }
	end
	C.warn = text(e, "GameFontHighlightSmall", 16, -146, LIST_W - 32)

	-- people from earlier
	C.earlierTitle = text(b, "GameFontNormal", 12, 0)
	C.earlierTitle:SetText("Earlier")
	C.earlier = {}
	for i = 1, EARLIER do
		local r = rowBase(b, LIST_W - 12, 30)
		r.name = text(r, "GameFontNormalSmall", 10, -3, 150)
		r.name:SetWordWrap(false)
		r.want = text(r, "GameFontDisableSmall", 10, -16, 200)
		r.want:SetWordWrap(false)
		r.ago = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		r.ago:SetPoint("TOPRIGHT", -8, -4)
		r:SetScript("OnClick", function(self, mouse)
			if not self.key then return end
			if mouse == "RightButton" then EB.DropWant(self.who) EB.RefreshHub() else pick(self.key) end
		end)
		tip(r, nil, nil)
		r.key, r.who = false, false
		r:Hide()
		C.earlier[i] = r
	end
end

local function wantLine(ids)
	if not ids or #ids == 0 then return GREY .. "Asked for an enchanter|r" end
	local first = EB.Name(ids[1])
	if #ids > 1 then return first .. GREY .. (" +%d more|r"):format(#ids - 1) end
	return first
end

local function refreshBars()
	if not C.rows then return end
	local life = EB.db.opts.suggestLife * 60
	for _, r in ipairs(C.rows) do
		local s = r:IsShown() and r.c and r.c.waiting
		if s and r.bar:IsShown() then
			local left = math.max(0, life - (GetTime() - s.t))
			r.bar:SetMinMaxValues(0, life)
			r.bar:SetValue(left)
			if left <= 15 then r.bar:SetStatusBarColor(1, 0.3, 0.3) else r.bar:SetStatusBarColor(1, 0.82, 0) end
			r.left:SetText(clock(left))
		end
	end
end

local function refreshList()
	EB.PruneSuggestions()
	local list, o = EB.suggestions, EB.db.opts
	C.count:SetText(#list > 0 and #list or "")
	local y = -36
	for i, r in ipairs(C.rows) do
		local s = list[i]
		local c = s and customer(EB.CustomerKey(s.name))
		if c then
			r.c = c
			r:ClearAllPoints()
			r:SetPoint("TOPLEFT", 6, y)
			y = y - 56
			r.name:SetText(short(c.name))
			colorName(r.name, c.name)
			r.want:SetText(wantLine(c.ids))
			local state, label, what = standing(c)
			r.state:SetText(state)
			r.what = what or false
			r.go:SetText(label)
			r.go:SetEnabled(what ~= nil)
			r.go.tipTitle = label
			r.go.tipBody = what == "invite" and "Invite them to your group."
				or what == "offer" and "Whispers them that you can do what they asked for."
				or what == "window" and "Opens their window: your whispers, and their enchants to click when they trade you."
				or "Waiting for them to accept."
			-- in your group: they stay, no countdown
			local counting = not EB.InMyGroup(c.name)
			r.bar:SetShown(counting)
			r.left:SetShown(counting)
			r.sel:SetShown(c.key == selected)
			r.mark:SetShown(c.key == selected)
			r.tipTitle = short(c.name)
			r.tipBody = (c.text and ('"' .. EB.StripColors(c.text) .. '"\n') or "") .. "Click to see what they need. Right-click to remove."
			r:Show()
		else
			r.c = false
			r:Hide()
		end
	end
	refreshBars()

	-- nobody waiting: say what is being listened to
	local none = #list == 0
	C.empty:SetShown(none)
	if none then
		local lines = {
			{ not o.autoInvite, o.autoInvite and "Whispers (invited at once, not listed)" or "Whispers" },
			{ o.listenChannels and o.suggestTrade, "Trade, General and LFG" },
			{ o.listenSay and o.suggestTrade, "/say and /yell" },
		}
		for i, l in ipairs(lines) do
			local w = C.listen[i]
			w.icon:SetTexture(l[1] and "Interface\\RaidFrame\\ReadyCheck-Ready" or "Interface\\RaidFrame\\ReadyCheck-NotReady")
			w.fs:SetText(l[1] and l[2] or (GREY .. l[2] .. "|r"))
		end
		local warn = ""
		if not EB.HasLearned() then
			warn = "Open your Enchanting window once, so I know your enchants."
		elseif not o.suggestTrade and (o.listenChannels or o.listenSay) then
			warn = "People asking in public chat aren't listed. Turn on \"Add people asking in Trade\" in Options."
		elseif o.autoInvite and not (o.suggestTrade and (o.listenChannels or o.listenSay)) then
			warn = "Nobody can be listed with these settings."
		end
		C.warn:SetText(warn ~= "" and (ORANGE .. warn .. "|r") or "")
		y = -36 - 190
	end

	-- remembered from earlier, in the room that's left
	local old = earlier()
	local room = math.floor((BOX_H - 8 + y - 22) / 32)
	local n = math.max(0, math.min(#old, EARLIER, room))
	C.earlierTitle:SetShown(n > 0)
	if n > 0 then
		C.earlierTitle:ClearAllPoints()
		C.earlierTitle:SetPoint("TOPLEFT", 12, y - 6)
		y = y - 24
	end
	for i, r in ipairs(C.earlier) do
		local w = i <= n and old[i]
		if w then
			r.key, r.who = EB.CustomerKey(w.name), w.name
			r:ClearAllPoints()
			r:SetPoint("TOPLEFT", 6, y)
			y = y - 32
			r.name:SetText(short(w.name))
			colorName(r.name, w.name)
			r.want:SetText(wantLine(w.ids))
			local m = math.floor((GetTime() - w.t) / 60)
			r.ago:SetText(m < 1 and "just now" or (m .. "m ago"))
			r.sel:SetShown(r.key == selected)
			r.mark:SetShown(r.key == selected)
			r.tipTitle = short(w.name)
			r.tipBody = "Asked earlier. Click to see what they wanted. Right-click to forget them."
			r:Show()
		else
			r.key = false
			r:Hide()
		end
	end
end

-- ---------------------------------------------------------------------------
-- Right: the picked customer, and the whispers
-- ---------------------------------------------------------------------------

local function buildDetail(page)
	local b = box(page, DETAIL_X, -8, DETAIL_W, BOX_H)
	C.detail = b
	local inner = DETAIL_W - 24

	-- the customer (hidden while nobody is picked)
	local top = CreateFrame("Frame", nil, b)
	top:SetPoint("TOPLEFT")
	top:SetSize(DETAIL_W, 296)
	C.top = top
	C.icon = top:CreateTexture(nil, "ARTWORK")
	C.icon:SetSize(34, 34)
	C.icon:SetPoint("TOPLEFT", 12, -10)
	C.name = text(top, "GameFontNormalLarge", 54, -11, inner - 150)
	C.name:SetWordWrap(false)
	C.sub = text(top, "GameFontHighlightSmall", 54, -30, inner - 80)
	C.sub:SetWordWrap(false)
	local close = CreateFrame("Button", nil, top, "UIPanelCloseButton")
	close:SetSize(24, 24)
	close:SetPoint("TOPRIGHT", -4, -4)
	close:SetScript("OnClick", function()
		local c = customer(selected)
		if c then EB.DismissSuggestion(c.name) end
		pick(nil)
	end)
	tip(close, "Remove", "Takes them off the list and forgets what they asked for.")
	C.where = button(top, "Where?", 64, 20, function()
		local c = customer(selected)
		if c and EB.WhoNow then EB.WhoNow(c.name) EB.RefreshHub() end
	end, "Asks the game where they are (/who). The game allows one every 5 seconds and only on a click of yours, so new customers wait in line and each click you make sends the next one.")
	C.where:SetPoint("TOPRIGHT", -32, -6)
	C.msg = text(top, "GameFontHighlight", 12, -52, inner)
	C.msg:SetHeight(30)
	C.msg:SetJustifyV("TOP")
	if C.msg.SetMaxLines then C.msg:SetMaxLines(2) end
	goldLine(top, -88)

	local wl = text(top, "GameFontNormal", 12, -96)
	wl:SetText("They want")
	C.wants = {}
	for i = 1, WANTS do
		local r = CreateFrame("Frame", nil, top)
		r:SetSize(inner, 34)
		r:SetPoint("TOPLEFT", 12, -114 - (i - 1) * 36)
		local bg = r:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints()
		bg:SetColorTexture(1, 1, 1, 0.04)
		r.name = text(r, "GameFontHighlight", 8, -3, inner - 40)
		r.name:SetWordWrap(false)
		r.mats = text(r, "GameFontDisableSmall", 8, -19, inner - 40)
		r.mats:SetWordWrap(false)
		r.drop = CreateFrame("Button", nil, r, "UIPanelCloseButton")
		r.drop:SetSize(20, 20)
		r.drop:SetPoint("RIGHT", -2, 0)
		r.drop:SetScript("OnClick", function()
			local c = customer(selected)
			if c and r.id then EB.DropWant(c.name, r.id) EB.RefreshHub() end
		end)
		tip(r.drop, "Not this one", "Takes this enchant off their list (done, or they changed their mind).")
		r:EnableMouse(true)
		r:SetScript("OnEnter", function(self)
			if not self.id then return end
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:AddLine(EB.Name(self.id))
			local rec = EB.db.recipes[self.id]
			if rec and rec.effectText then GameTooltip:AddLine(rec.effectText, 1, 1, 1, true) end
			local mats = EB.MatsText(self.id)
			if mats then GameTooltip:AddLine("Mats: " .. mats, 0.8, 0.8, 0.8, true) end
			GameTooltip:Show()
		end)
		r:SetScript("OnLeave", GameTooltip_Hide)
		r.id = false
		C.wants[i] = r
	end
	C.noWant = text(top, "GameFontDisable", 20, -120, inner - 16)
	C.noWant:SetText("They didn't name an enchant. Ask what they need.")
	C.moreWants = text(top, "GameFontDisableSmall", 110, -97, inner - 100)

	-- what you can do for them
	local function me() return customer(selected) end
	C.invite = button(top, "Invite", 86, 24, function() local c = me() if c then act(c, "invite") end end, "Invite them to your group.")
	C.invite:SetPoint("TOPLEFT", 12, -264)
	C.offer = button(top, "Offer", 86, 24, function() local c = me() if c then act(c, "offer") end end,
		"Whispers them that you can do what they asked for.")
	C.offer:SetPoint("LEFT", C.invite, "RIGHT", 6, 0)
	C.tell = button(top, "Tell mats", 92, 24, function()
		local c = me()
		if c then EB.TellMats(c.name, c.ids) EB.RefreshHub() end
	end, "Whispers them the mats to bring for each enchant.")
	C.tell:SetPoint("LEFT", C.offer, "RIGHT", 6, 0)
	C.whisper = button(top, "Whisper", 86, 24, function() local c = me() if c then whisperTo(c.name) end end,
		"Opens a whisper to them in your chat box.")
	C.whisper:SetPoint("LEFT", C.tell, "RIGHT", 6, 0)
	C.window = button(top, "Their window", 100, 24, function() local c = me() if c then act(c, "window") end end,
		"A small window for this customer: your whispers with them, and their enchants as buttons to click when they trade you.")
	C.window:SetPoint("LEFT", C.whisper, "RIGHT", 6, 0)
	goldLine(top, -294)

	-- whispers: theirs, or everyone's
	C.logTitle = text(b, "GameFontNormal", 12, 0)
	C.logSwitch = CreateFrame("Button", nil, b)
	C.logSwitch:SetSize(110, 16)
	C.logSwitch.fs = C.logSwitch:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	C.logSwitch.fs:SetPoint("RIGHT")
	C.logSwitch:SetScript("OnClick", function() showAll = not showAll C.logKey = nil EB.RefreshHub() end)
	C.logSwitch:SetScript("OnEnter", function(self) self.fs:SetTextColor(1, 1, 1) end)
	C.logSwitch:SetScript("OnLeave", function(self) self.fs:SetTextColor(1, 0.82, 0) end)
	C.logSwitch.fs:SetTextColor(1, 0.82, 0)

	local well = CreateFrame("Frame", nil, b)
	C.well = well
	local wbg = well:CreateTexture(nil, "BACKGROUND")
	wbg:SetAllPoints()
	wbg:SetColorTexture(0, 0, 0, 0.35)
	local log = CreateFrame("ScrollingMessageFrame", nil, well)
	log:SetPoint("TOPLEFT", 6, -5)
	log:SetPoint("BOTTOMRIGHT", -6, 5)
	log:SetFontObject(GameFontHighlightSmall)
	log:SetJustifyH("LEFT")
	log:SetFading(false)
	log:SetMaxLines(200)
	log:SetInsertMode("BOTTOM")
	if log.SetSpacing then log:SetSpacing(2) end
	log:SetHyperlinksEnabled(true)
	log:EnableMouseWheel(true)
	log:SetScript("OnMouseWheel", function(self, d) if d > 0 then self:ScrollUp() else self:ScrollDown() end end)
	log:SetScript("OnHyperlinkClick", function(_, link, label, mouse) SetItemRef(link, label, mouse) end)
	C.log = log
	C.logEmpty = well:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	C.logEmpty:SetPoint("CENTER")
end

-- the whisper colour the game itself uses
local function whisperColor()
	local c = ChatTypeInfo and ChatTypeInfo.WHISPER
	if type(c) == "table" and type(c.r) == "number" then return c.r, c.g, c.b end
	return 1, 0.5, 1
end

-- fills a message frame with the whispers of one customer (key) or of everyone (key = nil)
function EB.FillWhispers(log, key)
	log:Clear()
	local r, g, b = whisperColor()
	local n = 0
	for _, e in ipairs(EB.chatLog) do
		if not key or EB.CustomerKey(e.who) == key then
			n = n + 1
			local who = ("|Hplayer:%s|h%s|h"):format(e.who, short(e.who))
			if e.dir == "in" then
				log:AddMessage(("%s%s|r %s: |cffffffff%s|r"):format(GREY, e.clock, who, e.text), r, g, b)
			elseif key then
				log:AddMessage(("%s%s|r You: |cffdddddd%s|r"):format(GREY, e.clock, e.text), r * 0.75, g * 0.75, b * 0.75)
			else
				log:AddMessage(("%s%s|r To %s: |cffdddddd%s|r"):format(GREY, e.clock, who, e.text), r * 0.75, g * 0.75, b * 0.75)
			end
		end
	end
	return n
end

local function setClassIcon(tex, name)
	local _, _, _, class = classColor(name)
	local c = class and CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[class]
	if type(c) == "table" then
		tex:SetTexture("Interface\\TargetingFrame\\UI-Classes-Circles")
		tex:SetTexCoord(c[1], c[2], c[3], c[4])
	else
		tex:SetTexture("Interface\\AddOns\\" .. ADDON .. "\\Crystal.tga")
		tex:SetTexCoord(0, 1, 0, 1)
	end
end
EB.SetClassIcon = setClassIcon

local function refreshDetail()
	local c = customer(selected)
	-- (someone neither waiting nor wanting anything any more isn't in either list: let go of them)
	if c and not c.waiting and #c.ids == 0 then c = nil end
	if not c then selected = nil end
	-- nobody picked: take the newest one waiting
	if not c and EB.suggestions[1] then
		selected = EB.CustomerKey(EB.suggestions[1].name)
		c = customer(selected)
		showAll, C.logKey = false, nil
	end
	C.top:SetShown(c ~= nil)

	if c then
		setClassIcon(C.icon, c.name)
		C.name:SetText(short(c.name))
		colorName(C.name, c.name)
		local state = standing(c)
		local when = c.waiting and c.waiting.t or (c.want and c.want.t)
		C.sub:SetText(state .. (when and (GREY .. "  -  " .. agoWords(when) .. "|r") or ""))
		C.msg:SetText(c.text and ('"' .. EB.StripColors(c.text) .. '"') or (GREY .. "(no message)|r"))
		local haveAny, matsAny = false, false
		for i, r in ipairs(C.wants) do
			local id = c.ids[i]
			if id then
				r.id = id
				local bonus = EB.AdBonus and EB.AdBonus(id)
				local known = EB.Has(id)
				if known then haveAny = true end
				r.name:SetText((known and GREEN or RED) .. EB.Name(id) .. "|r" .. (bonus and (GREY .. "  " .. bonus .. "|r") or "")
					.. (known and "" or (RED .. "  (don't have)|r")))
				local mats = EB.MatsText(id)
				if mats then matsAny = true end
				r.mats:SetText(mats and ("Mats: " .. mats) or "Mats: unknown")
				r:Show()
			else
				r.id = false
				r:Hide()
			end
		end
		C.noWant:SetShown(#c.ids == 0)
		C.moreWants:SetText(#c.ids > WANTS and ("+%d more"):format(#c.ids - WANTS) or "")
		local inGroup = EB.InMyGroup(c.name)
		C.invite:SetEnabled(not inGroup)
		C.where:SetEnabled(not inGroup)
		C.offer:SetEnabled(haveAny or #c.ids == 0)
		C.tell:SetEnabled(matsAny)
		C.window:SetShown(EB.OpenCustomer ~= nil)
	end

	-- the whispers take the rest of the box
	local topY = c and -302 or -10
	C.logTitle:ClearAllPoints()
	C.logTitle:SetPoint("TOPLEFT", 12, topY)
	C.logSwitch:ClearAllPoints()
	C.logSwitch:SetPoint("TOPRIGHT", -12, topY)
	C.well:ClearAllPoints()
	C.well:SetPoint("TOPLEFT", 10, topY - 20)
	C.well:SetPoint("BOTTOMRIGHT", -10, 10)
	local only = c and not showAll
	C.logTitle:SetText(only and ("Whispers with " .. short(c.name)) or "Whispers this session")
	C.logSwitch:SetShown(c ~= nil)
	C.logSwitch.fs:SetText(only and "Show everyone's" or ("Only " .. short(c and c.name or "")))

	-- redraw only when the picked customer or the log changed
	local key = (only and c.key or "*") .. "#" .. #EB.chatLog .. "#" .. (EB.chatLog[#EB.chatLog] and EB.chatLog[#EB.chatLog].t or 0)
	if C.logKey ~= key then
		C.logKey = key
		local n = EB.FillWhispers(C.log, only and c.key or nil)
		C.logEmpty:SetText(n == 0 and (only and "Nothing said yet." or "No whispers yet.") or "")
	end
end

-- ---------------------------------------------------------------------------
-- Bottom: listening, and this session's numbers
-- ---------------------------------------------------------------------------

local TILES = {
	{ "Customers", function(s) return s.customers end },
	{ "Invites", function(s) return s.invites end },
	{ "Ads", function(s) return s.trade + s.yell end, function(s) return ("%d in Trade, %d yelled"):format(s.trade, s.yell) end },
	{ "Whispers", function(s) return s.whispersIn + s.whispersOut end, function(s) return ("%d to you, %d from you"):format(s.whispersIn, s.whispersOut) end },
}

local function buildFooter(page)
	local b = box(page, 8, FOOT_Y, 808, FOOT_H)
	C.dot = b:CreateTexture(nil, "ARTWORK")
	C.dot:SetSize(14, 14)
	C.dot:SetPoint("LEFT", 12, 0)
	C.status = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	C.status:SetPoint("LEFT", 32, 0)
	C.status:SetWidth(420)
	C.status:SetJustifyH("LEFT")
	C.status:SetWordWrap(false)
	C.tiles = {}
	for i, t in ipairs(TILES) do
		local f = CreateFrame("Frame", nil, b)
		f:SetSize(78, FOOT_H - 10)
		f:SetPoint("RIGHT", -10 - (#TILES - i) * 82, 0)
		local bg = f:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints()
		bg:SetColorTexture(1, 1, 1, 0.04)
		f.num = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
		f.num:SetPoint("TOP", 0, -5)
		local label = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		label:SetPoint("BOTTOM", 0, 5)
		label:SetText(t[1])
		f:EnableMouse(true)
		f:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:AddLine(t[1])
			if t[3] then GameTooltip:AddLine(t[3](EB.stats), 1, 1, 1) end
			GameTooltip:AddLine("Since you logged in or reloaded.", 0.6, 0.6, 0.6)
			GameTooltip:Show()
		end)
		f:SetScript("OnLeave", GameTooltip_Hide)
		C.tiles[i] = f
	end
end

local function refreshFooter()
	local o = EB.db.opts
	local parts = { "whispers" }
	if o.listenChannels then parts[#parts + 1] = "Trade, General, LFG" end
	if o.listenSay then parts[#parts + 1] = "/say and /yell" end
	if EB.HasLearned() then
		C.dot:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
		C.status:SetText("Listening: " .. table.concat(parts, ", "))
	else
		C.dot:SetTexture("Interface\\RaidFrame\\ReadyCheck-Waiting")
		C.status:SetText(GREY .. "Not listening yet. Open your Enchanting window once.|r")
	end
	for i, t in ipairs(TILES) do
		local n = t[2](EB.stats)
		C.tiles[i].num:SetText(n > 0 and n or (GREY .. "0|r"))
	end
end

-- ---------------------------------------------------------------------------

function EB.BuildCustomersPage(page)
	buildList(page)
	buildDetail(page)
	buildFooter(page)
	-- the countdown bars move smoothly while the page is up
	local wait = 0
	page:SetScript("OnUpdate", function(_, elapsed)
		wait = wait - elapsed
		if wait > 0 then return end
		wait = 0.1
		refreshBars()
	end)
end

function EB.RefreshCustomers()
	if not C.rows then return end
	refreshDetail()   -- first: it may pick the newest customer, which the list then marks
	refreshList()
	refreshFooter()
end
