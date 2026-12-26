-- Enchanter Kit: the main window. Icon tabs down the right side, using Blizzard's own side tab:
-- Customers (Customers.lua), Advertising, Whispers, Demand, Unknown Recipes, Chat Room, Options. The small window (UI.lua) stays as the
-- quick reference while you play; this is the one to work from in town.
local ADDON, EB = ...

local W, H = 840, 640
local GOLD, GREY, GREEN, RED, ORANGE = "|cffffd100", "|cff999999", "|cff40ff40", "|cffff6060", "|cffff9933"

local hub, pages, tabs, current = nil, {}, {}, nil
local postBtn, yellBtn, statusText

local function ago(t)
	local s = math.max(0, GetTime() - t)
	if s < 60 then return ("%ds ago"):format(s) end
	return ("%dm ago"):format(s / 60)
end

local function have(id) return EB.Has(id) end

local function button(parent, text, w, h, onClick, tip)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(w, h or 22)
	b:SetText(text)
	b:SetScript("OnClick", onClick)
	if tip then
		b:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:AddLine(text)
			GameTooltip:AddLine(tip, 1, 1, 1, true)
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", GameTooltip_Hide)
	end
	return b
end

local function glow(b)
	b.glow = b:CreateTexture(nil, "OVERLAY")
	b.glow:SetTexture("Interface\\Buttons\\UI-Panel-Button-Glow")
	b.glow:SetBlendMode("ADD")
	b.glow:SetTexCoord(0, 0.75, 0, 0.609375)
	b.glow:SetPoint("TOPLEFT", -10, 7)
	b.glow:SetPoint("BOTTOMRIGHT", 10, -7)
	b.glow:Hide()
end

local function text(parent, font, x, y, w)
	local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
	fs:SetPoint("TOPLEFT", x, y)
	if w then fs:SetWidth(w) end
	fs:SetJustifyH("LEFT")
	return fs
end

local function heading(parent, label, x, y, w)
	local fs = text(parent, "GameFontNormalLarge", x, y)
	fs:SetText(label)
	local line = parent:CreateTexture(nil, "ARTWORK")
	line:SetColorTexture(1, 0.82, 0, 0.35)
	line:SetSize(w, 1)
	line:SetPoint("TOPLEFT", fs, "BOTTOMLEFT", 0, -3)
	return fs
end

-- what the Trade / Yell ad is doing right now
local function adState(kind)
	local o = EB.db.opts
	if not o[kind] then return GREY .. "off - turn it on in Options|r", false end
	if kind == "trade" and not EB.TradeChannel() then return GREY .. "only in a city|r", false end
	if not EB.HasLearned() then return ORANGE .. "open Enchanting once first|r", false end
	if EB.due[kind] then return "", true end
	return "", false
end

-- ===========================================================================
-- Advertising tab
-- ===========================================================================
local ads = { preview = {} }
local AD_ROWS = 14

local function newPreviews()
	ads.picks = EB.AdPicks()
	ads.preview.trade = EB.BuildAd("trade", ads.picks)
	ads.preview.yell = EB.BuildAd("yell", ads.picks)
end
EB.NewAdPreviews = newPreviews

local function adBox(page, kind, label, y)
	local box = {}
	heading(page, label, 12, y, 470)
	box.state = text(page, "GameFontHighlight", 140, y - 4, 340)
	box.preview = text(page, "GameFontHighlightSmall", 16, y - 30, 460)
	box.preview:SetHeight(58)
	box.preview:SetJustifyV("TOP")
	box.post = button(page, kind == "trade" and "Post in Trade" or "Yell it", 130, 24, function()
		EB.Post(kind)
		newPreviews()
		EB.RefreshHub()
	end, kind == "trade" and "Posts the ad in the Trade channel. The game only allows this from a click or key press."
		or "Yells the ad. Only people nearby see it.")
	box.post:SetPoint("TOPLEFT", 16, y - 94)
	glow(box.post)
	box.last = text(page, "GameFontDisableSmall", 160, y - 100, 320)
	box.last:SetWordWrap(false)
	return box
end

-- Your own ad ------------------------------------------------------------------
local own = {}
local AD_MAX = 255   -- the game's limit for one message; links count with their hidden part

-- put text or a link where the cursor is - whole or not at all (half a link would make the game refuse the ad)
local function insertOwn(s)
	-- a space on each side, unless there's one already (or it's the start)
	local all = own.input:GetText()
	local at = own.input:GetCursorPosition()
	if at > 0 and not all:sub(at, at):find("%s") then s = " " .. s end
	if not all:sub(at + 1, at + 1):find("%s") then s = s .. " " end
	if #all + #s > AD_MAX then
		own.note:SetText(RED .. "Not enough room left for that. Links use up a lot of the 255 characters.|r")
		return
	end
	own.input:SetFocus()
	own.input:Insert(s)
end

-- the enchants you know, grouped by what they go on: { { slot = "Boots", { id =, name = "Minor Speed" }, ... }, ... }
function EB.EnchantsBySlot()
	local groups, bySlot = {}, {}
	for id, r in pairs(EB.db.recipes) do
		if r.learned then
			local slot, short = EB.Name(id):match("^(.-) %- (.+)$")
			if slot then
				local g = bySlot[slot]
				if not g then
					g = { slot = slot }
					bySlot[slot] = g
					groups[#groups + 1] = g
				end
				g[#g + 1] = { id = id, name = short }
			end
		end
	end
	table.sort(groups, function(a, b) return a.slot < b.slot end)
	for _, g in ipairs(groups) do
		table.sort(g, function(a, b) if a.name ~= b.name then return a.name < b.name end return a.id < b.id end)
	end
	return groups
end

local function pickEnchant(self)
	local groups = EB.EnchantsBySlot()
	if #groups == 0 then
		own.note:SetText(ORANGE .. "Open your Enchanting window once first, so I know your enchants.|r")
		return
	end
	MenuUtil.CreateContextMenu(self, function(_, root)
		root:CreateTitle("Link an enchant")
		for _, g in ipairs(groups) do
			local sub = root:CreateButton(g.slot)
			sub:SetScrollMode(360)
			for _, e in ipairs(g) do
				sub:CreateButton(e.name, function() insertOwn(EB.Link(e.id)) end)
			end
		end
	end)
end

local function refreshOwn()
	local o = EB.db.opts
	own.trade:SetChecked(o.customTrade)
	own.yell:SetChecked(o.customYell)
	local n = #own.input:GetText()
	own.count:SetText(("%s%d of %d|r"):format(n > AD_MAX - 20 and ORANGE or GREY, n, AD_MAX))
end

-- Redraw one ad's preview only; the other ad keeps its wording.
local function previewOne(kind)
	ads.picks = ads.picks or EB.AdPicks()
	ads.preview[kind] = EB.BuildAd(kind, ads.picks)
end

-- your text changed: show it right away in the ads that use it (the made-up ones aren't touched)
local function ownTyped()
	for _, kind in ipairs({ "trade", "yell" }) do
		if EB.CustomAd(kind) then
			previewOne(kind)
			own[kind .. "Shown"] = true
		elseif own[kind .. "Shown"] then   -- emptied: back to a made-up one
			previewOne(kind)
			own[kind .. "Shown"] = nil
		end
	end
	EB.RefreshHub()
end

local function ownCheck(page, key, label, x, tip)
	local cb = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
	cb:SetSize(22, 22)
	cb:SetPoint("TOPLEFT", x, -374)
	text(page, "GameFontHighlight", x + 26, -379):SetText(label)
	cb:SetScript("OnClick", function(self)
		EB.db.opts[key] = self:GetChecked() and true or false
		if (EB.db.customAd or ""):find("%S") then
			local kind = key == "customTrade" and "trade" or "yell"
			previewOne(kind)
			own[kind .. "Shown"] = EB.CustomAd(kind) and true or nil
		end
		EB.RefreshHub()
	end)
	cb:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine(label)
		GameTooltip:AddLine(tip, 1, 1, 1, true)
		GameTooltip:Show()
	end)
	cb:SetScript("OnLeave", GameTooltip_Hide)
	return cb
end

local function buildOwn(page)
	heading(page, "My own ad", 12, -348, 470)
	own.trade = ownCheck(page, "customTrade", "Use it in Trade", 12, "Trade ads send your text exactly as you wrote it, instead of the made-up ones.")
	own.yell = ownCheck(page, "customYell", "Use it for yells", 170, "Yells send your text exactly as you wrote it, instead of the made-up ones.")

	local box = CreateFrame("Frame", nil, page, "BackdropTemplate")
	box:SetPoint("TOPLEFT", 14, -400)
	box:SetSize(466, 82)
	box:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
		edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
	box:SetBackdropColor(0, 0, 0, 0.6)
	box:SetBackdropBorderColor(0.6, 0.6, 0.6)
	local input = CreateFrame("EditBox", "EnchantBrokerOwnAd", box)
	own.input = input
	own.tradeShown, own.yellShown = EB.CustomAd("trade") and true or nil, EB.CustomAd("yell") and true or nil
	input:SetPoint("TOPLEFT", 8, -7)
	input:SetPoint("BOTTOMRIGHT", -8, 7)
	input:SetFontObject(GameFontHighlight)
	input:SetMultiLine(true)
	input:SetAutoFocus(false)
	input:SetMaxBytes(AD_MAX + 1)
	input:SetText(EB.db.customAd or "")
	input:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	input:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	input:SetScript("OnTextChanged", function(self)
		if EB.db.customAd == self:GetText() then return end
		EB.db.customAd = self:GetText()
		own.note:SetText(own.help)
		ownTyped()
	end)
	box:EnableMouse(true)
	box:SetScript("OnMouseDown", function() input:SetFocus() end)

	local book = button(page, "Link my book", 110, 22, function()
		local link = EB.BookLink()
		if link then insertOwn(link)
		else own.note:SetText(ORANGE .. "Open your Enchanting window once first, so I can get the link.|r") end
	end, "Adds your [Enchanting] link. It's kept up to date as you learn more.")
	book:SetPoint("TOPLEFT", 14, -488)
	local enchant = button(page, "Link an enchant", 126, 22, pickEnchant, "Pick one of your enchants: first what it goes on, then the enchant.")
	enchant:SetPoint("LEFT", book, "RIGHT", 6, 0)
	own.count = text(page, "GameFontHighlightSmall", 380, -493, 100)
	own.count:SetJustifyH("RIGHT")
	own.help = GREY .. "Sent exactly as you write it. Links count for more than you see.|r"
	own.note = text(page, "GameFontHighlightSmall", 16, -518, 462)
	own.note:SetText(own.help)

	-- shift-click while typing here (nothing happens unless this box has the cursor)
	local function insertLink(link)
		if type(link) == "string" and input:HasFocus() == true then insertOwn(link) end
	end
	if hooksecurefunc then
		if ChatFrameUtil and ChatFrameUtil.InsertLink then hooksecurefunc(ChatFrameUtil, "InsertLink", insertLink)
		elseif ChatEdit_InsertLink then hooksecurefunc("ChatEdit_InsertLink", insertLink) end
	end
end

local function buildAds(page)
	buildOwn(page)
	ads.trade = adBox(page, "trade", "Trade ad", -10)
	ads.yell = adBox(page, "yell", "Yell ad", -150)
	local shuffle = button(page, "New preview", 120, 22, function() newPreviews() EB.RefreshHub() end,
		"Picks a new random wording and order. The real ad is shuffled every time anyway.")
	shuffle:SetPoint("TOPLEFT", 16, -292)
	local note = text(page, "GameFontDisableSmall", 16, -324, 460)
	note:SetText("Made-up ads end with your [Enchanting] link. In Trade they start with your city.")

	-- which enchants get advertised
	heading(page, "Enchants in your ads", 500, -10, 318)
	local sub = text(page, "GameFontDisableSmall", 500, -36, 318)
	sub:SetText("Most asked-for first. Untick one to leave it out.")
	ads.rows = {}
	for i = 1, AD_ROWS do
		local cb = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
		cb:SetSize(22, 22)
		cb:SetPoint("TOPLEFT", 498, -56 - (i - 1) * 24)
		cb.label = text(page, "GameFontHighlightSmall", 524, -61 - (i - 1) * 24, 294)
		cb.label:SetWordWrap(false)
		cb:SetScript("OnClick", function(self)
			if self.id then
				EB.db.noAd[self.id] = (not self:GetChecked()) or nil
				newPreviews()
				EB.RefreshHub()
				if EB.RefreshUI then EB.RefreshUI() end
			end
		end)
		ads.rows[i] = cb
	end
	ads.empty = text(page, "GameFontDisable", 500, -60, 318)
	ads.empty:SetText("Nothing learned yet. Open your Enchanting window once, then it learns from chat what people want.")
end

local function refreshAdBox(box, kind)
	local state, due = adState(kind)
	box.state:SetText(state)
	box.post:SetShown(EB.db.opts[kind] and true or false)
	box.post:SetEnabled(kind ~= "trade" or EB.TradeChannel() ~= nil)
	box.post.glow:SetShown(due)
	local p = ads.preview[kind]
	box.preview:SetText(p and ('"' .. p .. '"') or (GREY .. "No preview yet: open your Enchanting window once.|r"))
	local last = EB.lastAd and EB.lastAd[kind]
	box.last:SetText(last and ("Last posted " .. ago(last.t)) or "Not posted yet this session")
end

local function refreshAds()
	if not ads.preview.trade and EB.HasLearned() then newPreviews() end
	refreshAdBox(ads.trade, "trade")
	refreshAdBox(ads.yell, "yell")
	refreshOwn()
	local inAd = {}
	for _, id in ipairs(ads.picks or {}) do inAd[id] = true end
	local ranked = EB.Ranked(false)
	ads.empty:SetShown(#ranked == 0)
	for i, cb in ipairs(ads.rows) do
		local e = ranked[i]
		if e then
			cb.id = e.id
			cb:SetChecked(not EB.db.noAd[e.id])
			local tag = inAd[e.id] and (GREEN .. "  in the ad|r") or ""
			cb.label:SetText(("%d. %s %s(%.1f)|r%s"):format(i, EB.Name(e.id), GREY, e.score, tag))
			cb:Show() cb.label:Show()
		else
			cb.id = nil
			cb:Hide() cb.label:Hide()
		end
	end
end

-- ===========================================================================
-- Demand tab
-- ===========================================================================
local dem = {}
local DEM_ROWS, DEM_H = 16, 30

local function demandList()
	local list, now = {}, time()
	local ids = {}
	for id in pairs(EB.db.pop) do ids[id] = true end
	for _, d in pairs(EB.net and EB.net.demand or {}) do for id in pairs(d.scores) do ids[id] = true end end
	for id in pairs(ids) do
		local s = EB.Score(id, now)
		local others, said = 0, 0
		if EB.SharedDemand then others, said = EB.SharedDemand(id) end
		if (s > 0.01 or others > 0.01) and EB.db.recipes[id] then
			list[#list + 1] = { id = id, score = s, others = others, said = said, sort = s + others / 2 }
		end
	end
	table.sort(list, function(a, b) if a.sort ~= b.sort then return a.sort > b.sort end return a.id < b.id end)
	return list
end

local refreshDemand
local function buildDemand(page)
	heading(page, "What people ask for", 12, -10, 806)
	dem.sub = text(page, "GameFontDisableSmall", 220, -16, 590)
	dem.scroll = CreateFrame("ScrollFrame", "EnchantBrokerDemandScroll", page, "FauxScrollFrameTemplate")
	dem.scroll:SetPoint("TOPLEFT", 12, -40)
	dem.scroll:SetSize(782, DEM_ROWS * DEM_H)
	dem.scroll:SetScript("OnVerticalScroll", function(self, offset)
		FauxScrollFrame_OnVerticalScroll(self, offset, DEM_H, refreshDemand)
	end)
	dem.rows = {}
	for i = 1, DEM_ROWS do
		local r = CreateFrame("Button", nil, page)
		r:SetSize(782, DEM_H)
		r:SetPoint("TOPLEFT", 12, -40 - (i - 1) * DEM_H)
		r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
		r.name = text(r, "GameFontNormal", 4, -2, 420)
		r.name:SetWordWrap(false)
		r.status = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		r.status:SetPoint("TOPRIGHT", -4, -3)
		r.status:SetJustifyH("RIGHT")
		r.quote = text(r, "GameFontDisableSmall", 18, -16, 760)
		r.quote:SetWordWrap(false)
		r:RegisterForClicks("LeftButtonUp")
		r:SetScript("OnClick", function(self)
			if self.id and not have(self.id) and EB.SelectMissing then EB.SelectMissing(self.id) end
		end)
		r:SetScript("OnEnter", function(self)
			if not self.id then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:AddLine(EB.Name(self.id))
			local asks = EB.db.asks and EB.db.asks[self.id]
			if asks and #asks > 0 then
				GameTooltip:AddLine("What they said:", 1, 0.82, 0)
				for _, a in ipairs(asks) do GameTooltip:AddLine((a.who or "?") .. ": " .. (a.msg or ""), 1, 1, 1, true) end
			end
			if not have(self.id) then GameTooltip:AddLine("Click to see where to get it.", 0.4, 1, 0.4) end
			GameTooltip:Show()
		end)
		r:SetScript("OnLeave", GameTooltip_Hide)
		dem.rows[i] = r
	end
	dem.empty = text(page, "GameFontDisable", 20, -50, 780)
	dem.empty:SetText("Nothing learned yet: it listens to Trade, General, /say, /yell and whispers for enchant requests.")
	local forget = button(page, "Forget what it learned", 170, 22, function() StaticPopup_Show("ENCHANTBROKER_RESET_POP") end,
		"Starts the popularity list from scratch.")
	forget:SetPoint("BOTTOMLEFT", 12, 10)
	local legend = text(page, "GameFontDisableSmall", 200, 0, 610)
	legend:ClearAllPoints()
	legend:SetPoint("BOTTOMLEFT", 196, 16)
	legend:SetText("Score = how often it's asked for, fading by half every few days.  * = starred in your book, AD = in your ads.")
end

function refreshDemand()
	local list = demandList()
	local adSet = {}
	for _, id in ipairs(ads.picks or EB.AdPicks()) do adSet[id] = true end
	dem.sub:SetText(("%d enchants asked for. Popularity halves every %d days so it follows what's wanted now.")
		:format(#list, EB.db.opts.halfLifeDays))
	dem.empty:SetShown(#list == 0)
	FauxScrollFrame_Update(dem.scroll, #list, DEM_ROWS, DEM_H)
	local off = FauxScrollFrame_GetOffset(dem.scroll)
	for i, r in ipairs(dem.rows) do
		local e = list[i + off]
		if e then
			r.id = e.id
			local name = EB.Name(e.id)
			-- yours stay gold; ones you don't know wear their recipe's rarity color
			if not have(e.id) and EB.RarityColor then name = EB.RarityColor(e.id) .. name .. "|r" end
			r.name:SetText(("%d. %s  %s%.1f%s|r"):format(i + off, name, GREY, e.score,
				e.others > 0.01 and ("  (others hear %.1f)"):format(e.others) or ""))
			local tags = {}
			if have(e.id) then
				tags[#tags + 1] = GREEN .. "you have it|r"
				if EB.db.autoFav[e.id] then tags[#tags + 1] = GOLD .. "*|r" end
				if adSet[e.id] then tags[#tags + 1] = GREEN .. "AD|r" end
				if EB.db.noAd[e.id] then tags[#tags + 1] = GREY .. "kept out of ads|r" end
			else
				tags[#tags + 1] = ORANGE .. "you don't have it - click for where to get it|r"
			end
			r.status:SetText(table.concat(tags, "  "))
			local asks = EB.db.asks and EB.db.asks[e.id]
			local a = asks and asks[#asks]
			r.quote:SetText(a and (("%s: \"%s\""):format(a.who or "?", EB.StripColors(a.msg or "")))
				or (e.said > 0 and ("Heard by %d other enchanter%s"):format(e.said, e.said == 1 and "" or "s")) or "")
			r:Show()
		else
			r.id = nil
			r:Hide()
		end
	end
end

-- ===========================================================================
-- Whispers page: every message the addon sends for you, in your own words
-- ===========================================================================
local say = { rows = {} }
local SAY_H = 41

local function refreshSay()
	for _, r in ipairs(say.rows) do
		local mine = EB.db.say[r.key]
		if r.input:HasFocus() ~= true then
			local want = EB.SayText(r.key)
			if r.input:GetText() ~= want then
				r.input:SetText(want)
				r.input:SetCursorPosition(0)
			end
		end
		r.reset:SetEnabled(mine ~= nil)
		r.label:SetText(GOLD .. r.title .. "|r" .. (mine and (GREEN .. "  yours|r") or "") .. GREY .. "  -  " .. r.when .. "|r")
	end
end

local function buildSay(page)
	heading(page, "What I whisper", 12, -10, 806)
	local sub = text(page, "GameFontDisableSmall", 14, -36, 800)
	sub:SetText("Write each message your way. These words are filled in when it is sent: {enchants}  {enchant}  {mats}  {slot}  {book}. Empty a box to get the default back.")
	for i, m in ipairs(EB.SAY) do
		local y = -58 - (i - 1) * SAY_H
		local r = { key = m.key, title = m.label, when = m.when }
		r.label = text(page, "GameFontHighlightSmall", 16, y, 790)
		r.label:SetWordWrap(false)
		local input = CreateFrame("EditBox", "EnchantBrokerSay" .. i, page, "InputBoxTemplate")
		r.input = input
		input:SetPoint("TOPLEFT", 20, y - 14)
		input:SetSize(716, 20)
		input:SetAutoFocus(false)
		input:SetFontObject(GameFontHighlight)
		input:SetMaxBytes(EB.SAY_MAX + 1)
		input:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
		input:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
		input:SetScript("OnTextChanged", function(self, user)
			if not user then return end
			EB.SetSay(m.key, self:GetText())
			r.reset:SetEnabled(EB.db.say[m.key] ~= nil)
		end)
		input:SetScript("OnEditFocusLost", function(self)
			EB.SetSay(m.key, self:GetText())
			refreshSay()
		end)
		r.reset = button(page, "Default", 66, 22, function()
			input:ClearFocus()
			EB.SetSay(m.key, nil)
			refreshSay()
		end, "Puts back: " .. m.text)
		r.reset:SetPoint("LEFT", input, "RIGHT", 6, 0)
		say.rows[i] = r
	end
	refreshSay()
end

-- ===========================================================================
-- the window
-- ===========================================================================
local TABS = {
	{ key = "customers", label = "Customers", icon = "INV_Misc_Coin_02", tip = "Who wants an enchant, and your whispers.", build = function(p) EB.BuildCustomersPage(p) end, refresh = function() EB.RefreshCustomers() end },
	{ key = "ads", label = "Advertising", icon = "INV_Letter_15", tip = "Preview and post your Trade and Yell ads.", build = buildAds, refresh = refreshAds },
	{ key = "say", label = "Whispers", icon = "INV_Misc_Note_02", tip = "Write the whispers the addon sends for you in your own words.", build = buildSay, refresh = refreshSay },
	{ key = "demand", label = "Demand", icon = "INV_Misc_Note_01", tip = "What people ask for most.", build = buildDemand, refresh = function() refreshDemand() end },
	{ key = "where", label = "Unknown Recipes", icon = "INV_Misc_Book_11", tip = "Recipes you don't have and how to get them.", build = function(p) EB.BuildMissingPage(p) end,
		refresh = function() if EB.RefreshMissing then EB.RefreshMissing() end end },
	{ key = "room", label = "Chat Room", icon = "INV_Misc_GroupNeedMore", tip = "Talk with others who use this addon, and see who's online.", build = function(p) EB.BuildRoomPage(p) end,
		refresh = function() if EB.RefreshRoom then EB.RefreshRoom() end end },
	{ key = "options", label = "Options", icon = "Trade_Engineering", tip = "All the settings.", build = function(p) EB.BuildOptionsPage(p) end,
		refresh = function() if EB.RefreshOptions then EB.RefreshOptions() end end },
}
local tabIndex = {}
for i, t in ipairs(TABS) do tabIndex[t.key] = i end

-- a guest has no ads or customers, so those two tabs go and the others move up
local ENCHANTER_TABS = { customers = true, ads = true, say = true }
local function placeTabs()
	local guest, above = EB.IsGuest(), nil
	for i, t in ipairs(TABS) do
		local tab, show = tabs[i], not (guest and ENCHANTER_TABS[t.key])
		tab:SetShown(show)
		if show then
			tab:ClearAllPoints()
			if above then tab:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -4)
			else tab:SetPoint("TOPLEFT", hub, "TOPRIGHT", -2, -64) end
			above = tab
		end
	end
end

local function selectTab(key)
	local i = tabIndex[key] or 1
	local t = TABS[i]
	if not pages[i] then
		pages[i] = CreateFrame("Frame", nil, hub)
		pages[i]:SetPoint("TOPLEFT", 8, -64)
		pages[i]:SetPoint("BOTTOMRIGHT", -8, 8)
		t.build(pages[i])
	end
	for j, p in pairs(pages) do p:SetShown(j == i) end
	current = i
	if not EB.IsGuest() then EB.db.ui.hubTab = t.key end   -- saved for the whole account: a guest leaves the enchanter's tab alone
	for j, tab in ipairs(tabs) do tab:SetChecked(j == i) end
	if hub.SetTitle then hub:SetTitle("Enchanter Kit - " .. t.label) end
	if t.key == "ads" then newPreviews() end
	EB.RefreshHub()
	-- these two aren't redrawn every second, and a page built just now is already showing (no OnShow): fill it here
	if t.key == "options" or t.key == "where" then t.refresh() end
end

local function build()
	hub = CreateFrame("Frame", "EnchantBrokerHub", UIParent, "ButtonFrameTemplate")
	hub:SetSize(W, H)
	local pos = EB.db.ui.hubPos
	if pos then hub:SetPoint(pos[1], UIParent, pos[1], pos[2], pos[3]) else hub:SetPoint("CENTER", 0, 20) end
	hub:SetFrameStrata("HIGH")
	hub:SetToplevel(true)
	hub:SetClampedToScreen(true)
	hub:SetMovable(true)
	hub:EnableMouse(true)
	hub:RegisterForDrag("LeftButton")
	hub:SetScript("OnDragStart", hub.StartMoving)
	hub:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local p, _, _, x, y = self:GetPoint()
		EB.db.ui.hubPos = { p, x, y }
	end)
	EB.ClosesWithWindows(hub)
	if hub.SetTitle then hub:SetTitle("Enchanter Kit") end
	if hub.SetPortraitToAsset then hub:SetPortraitToAsset("Interface\\AddOns\\" .. ADDON .. "\\Crystal.tga") end
	if type(hub.Inset) == "table" then
		hub.Inset:ClearAllPoints()
		hub.Inset:SetPoint("TOPLEFT", 4, -60)
		hub.Inset:SetPoint("BOTTOMRIGHT", -6, 4)
	end
	if type(hub.CloseButton) ~= "table" then
		local close = CreateFrame("Button", nil, hub, "UIPanelCloseButton")
		close:SetPoint("TOPRIGHT", -4, -4)
	end

	-- always on top of every tab: the ad buttons and what's happening
	postBtn = button(hub, "Trade ad", 110, 22, function() EB.Post("trade") newPreviews() EB.RefreshHub() end,
		"Posts your ad in Trade. Glows when it's time.")
	postBtn:SetPoint("TOPLEFT", 66, -30)
	glow(postBtn)
	yellBtn = button(hub, "Yell", 80, 22, function() EB.Post("yell") newPreviews() EB.RefreshHub() end,
		"Yells your ad. Glows when it's time.")
	yellBtn:SetPoint("LEFT", postBtn, "RIGHT", 6, 0)
	glow(yellBtn)
	statusText = hub:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	statusText:SetPoint("LEFT", yellBtn, "RIGHT", 14, 0)
	statusText:SetPoint("RIGHT", hub, "RIGHT", -16, 0)
	statusText:SetJustifyH("LEFT")
	statusText:SetWordWrap(false)

	-- icon tabs down the right side (Blizzard's side tab: selected look, hover, press and glow built in)
	for i, t in ipairs(TABS) do
		local tab = CreateFrame("Frame", "EnchantBrokerHubTab" .. i, hub, "LargeSideTabButtonTemplate")
		tab:EnableMouse(true)
		tab.tooltipText = t.label .. "\n|cffffffff" .. t.tip .. "|r"
		if type(tab.Icon) == "table" then tab.Icon:SetTexture("Interface\\Icons\\" .. t.icon) end
		tab:SetFillToInterior(true, 36)
		tab:SetCustomOnMouseUpHandler(function(_, mouse, upInside)
			if mouse == "LeftButton" and upInside then selectTab(t.key) end
		end)
		tabs[i] = tab
	end
	placeTabs()
	-- waiting customers, as a number on the Customers icon
	hub.badge = tabs[1]:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	hub.badge:SetPoint("BOTTOMRIGHT", -10, 6)
	-- unread chat room messages
	hub.roomBadge = tabs[tabIndex.room]:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	hub.roomBadge:SetPoint("BOTTOMRIGHT", -10, 6)
	hub:SetClampRectInsets(0, 50, 0, 0)   -- keep the tabs on screen too

	hub:SetScript("OnShow", function() EB.RefreshHub() end)
	hub:Hide()
end

function EB.RefreshHub()
	if not hub or not hub:IsShown() then return end
	-- header
	local _, tDue = adState("trade")
	local _, yDue = adState("yell")
	EB.LayoutAdButtons(postBtn, yellBtn, 6, "TOPLEFT", 66, -30)
	local o = EB.db.opts
	statusText:ClearAllPoints()
	local guest = EB.IsGuest()
	if not guest and (o.yell or o.trade) then statusText:SetPoint("LEFT", o.yell and yellBtn or postBtn, "RIGHT", 14, 0)
	else statusText:SetPoint("TOPLEFT", 70, -35) end
	statusText:SetPoint("RIGHT", hub, "RIGHT", -16, 0)
	postBtn:SetEnabled(EB.TradeChannel() ~= nil)   -- no Trade ads outside a city
	postBtn.glow:SetShown(tDue)
	yellBtn.glow:SetShown(yDue)
	postBtn:SetText(tDue and (GREEN .. "Trade ad|r") or "Trade ad")
	yellBtn:SetText(yDue and (GREEN .. "Yell|r") or "Yell")
	local n = #EB.suggestions
	statusText:SetText(n > 0 and (GOLD .. n .. " customer" .. (n == 1 and "" or "s") .. " waiting|r") or (GREY .. "no customers yet|r"))
	if guest then statusText:SetText(GREY .. "Guest: chat room and sharing. Ads and customers need Enchanting.|r") end
	hub.badge:SetText(n > 0 and n or "")
	-- glow on a tab that needs you (not the one you're looking at)
	tabs[1]:SetTabGlowAnimationPlaying(n > 0 and current ~= 1)
	tabs[2]:SetTabGlowAnimationPlaying((tDue or yDue) and current ~= 2)
	local unread = EB.roomUnread or 0
	hub.roomBadge:SetText(unread > 0 and unread or "")
	tabs[tabIndex.room]:SetTabGlowAnimationPlaying(unread > 0 and current ~= tabIndex.room)
	if EB.UpdateTradeNow then EB.UpdateTradeNow() end
	-- the open tab (Options and Unknown Recipes refresh themselves; no need every second)
	local t = current and TABS[current]
	if t and t.key ~= "options" and t.key ~= "where" then t.refresh() end
end

function EB.HubTab() return current and TABS[current].key end

-- show the main window on a tab; toggle = close it if that tab is already showing
function EB.OpenHub(key, toggle)
	if not EB.enabled then
		EB.Print(EB.NO_ENCHANTING)
		return
	end
	if not hub then build() end
	if EB.IsGuest() then
		if not key or ENCHANTER_TABS[key] then key = "room" end
	end
	key = key or EB.db.ui.hubTab or "customers"
	placeTabs()
	if toggle and hub:IsShown() and current == tabIndex[key] then hub:Hide() return end
	hub:Show()
	hub:Raise()
	selectTab(key)
end

function EB.ToggleHub()
	if hub and hub:IsShown() then hub:Hide() else EB.OpenHub() end
end

-- the Enchanter Kit frame is hidden on characters without Enchanting
function EB.HideHub() if hub then hub:Hide() end end

-- ===========================================================================
-- Move aside: our windows open where they last were and stay put. Only when one of WoW's own
-- windows opens under ours does it move to a clear spot; it goes back when that window closes.
-- All rectangles are { left, bottom, right, top } in screen units (frame units x effective scale).
-- ===========================================================================
local EXTRA_WINDOWS = { "ContainerFrameCombinedBags", "BankFrame", "MerchantFrame", "MailFrame", "OpenMailFrame", "GossipFrame",
	"QuestFrame", "TradeFrame", "CharacterFrame", "SpellBookFrame", "PlayerSpellsFrame", "ProfessionsFrame", "ProfessionsBookFrame",
	"TradeSkillFrame", "CraftFrame", "FriendsFrame", "CommunitiesFrame", "AuctionHouseFrame", "AuctionFrame", "ClassTrainerFrame",
	"InspectFrame", "WorldMapFrame", "QuestLogFrame", "PVEFrame", "CollectionsJournal", "MacroFrame", "ItemTextFrame", "TaxiFrame",
	"SettingsPanel", "GameMenuFrame", "AddonList", "DressUpFrame", "GuildBankFrame", "TabardFrame", "PetStableFrame", "LootFrame" }
for i = 1, 13 do EXTRA_WINDOWS[#EXTRA_WINDOWS + 1] = "ContainerFrame" .. i end

local function rectOf(f, padRight)
	local ok, l, b, w, h = pcall(f.GetRect, f)
	if not ok or type(l) ~= "number" or type(w) ~= "number" or (issecretvalue and issecretvalue(l)) then return end
	local s = f:GetEffectiveScale()
	if type(s) ~= "number" then return end
	return { l * s, b * s, (l + w + (padRight or 0)) * s, (b + h) * s }
end

EB.RectOf = rectOf

local function overlap(a, b)
	local w = math.min(a[3], b[3]) - math.max(a[1], b[1])
	local h = math.min(a[4], b[4]) - math.max(a[2], b[2])
	if w <= 3 or h <= 3 then return 0 end
	return w * h
end

-- Tabs hang off a window's edge (character sheet, professions, spellbook...), outside its own rectangle, and often
-- sit a level or two down. Grow the rectangle to take them in: small visible pieces that touch the window and
-- stick out a little. Looked up once a second per window.
local TAB_THIN, TAB_LONG, TAB_OUT = 80, 220, 90
local tabCache = {}
local function withTabs(f, r)
	local now, c = GetTime(), tabCache[f]
	if not c or now - c.t > 1 then
		local s = f:GetEffectiveScale()
		local out = { r[1], r[2], r[3], r[4] }
		local function look(parent, depth)
			if type(parent.GetChildren) ~= "function" then return end
			local ok, kids = pcall(function() return { parent:GetChildren() } end)
			if not ok then return end
			for _, k in ipairs(kids) do
				local okV, vis = pcall(k.IsVisible, k)
				if okV and vis == true then
					local q = rectOf(k)
					if q then
						local w, h = q[3] - q[1], q[4] - q[2]
						local touches = q[1] <= r[3] + 8 * s and q[3] >= r[1] - 8 * s and q[2] <= r[4] + 8 * s and q[4] >= r[2] - 8 * s
						local far = math.max(r[1] - q[1], r[2] - q[2], q[3] - r[3], q[4] - r[4])
						if touches and w > 4 and h > 4 and math.min(w, h) <= TAB_THIN * s and math.max(w, h) <= TAB_LONG * s
							and far > 0 and far <= TAB_OUT * s then
							out[1], out[2] = math.min(out[1], q[1]), math.min(out[2], q[2])
							out[3], out[4] = math.max(out[3], q[3]), math.max(out[4], q[4])
						end
					end
					if depth < 3 then look(k, depth + 1) end
				end
			end
		end
		look(f, 1)
		c = { t = now, r[1] - out[1], r[2] - out[2], out[3] - r[3], out[4] - r[4] }
		tabCache[f] = c
	end
	return { r[1] - c[1], r[2] - c[2], r[3] + c[3], r[4] + c[4] }
end

EB.WithTabs = withTabs

local function blizzardWindows(screen, names)
	local list, seen = {}, {}
	local area = (screen[3] - screen[1]) * (screen[4] - screen[2])
	local function add(f)
		if type(f) ~= "table" or seen[f] or type(f.IsVisible) ~= "function" then return end
		seen[f] = true
		local ok, vis = pcall(f.IsVisible, f)
		if not ok or vis ~= true then tabCache[f] = nil return end
		-- "open" but see-through (some of WoW's holder frames): nothing there to cover
		local okA, alpha = pcall(f.GetEffectiveAlpha, f)
		if okA and type(alpha) == "number" and alpha < 0.1 then return end
		local r = rectOf(f)
		-- something that fills the screen (full-size map) can't be avoided
		if r and (r[3] - r[1]) * (r[4] - r[2]) < area * 0.7 then
			r = withTabs(f, r)
			r.frame = f
			list[#list + 1] = r
			if names then names[#list] = f.GetName and f:GetName() or "(no name)" end
		end
	end
	for _, n in ipairs(EXTRA_WINDOWS) do add(_G[n]) end
	for n in pairs(UIPanelWindows or {}) do add(_G[n]) end
	if GetUIPanel then
		for _, side in ipairs({ "left", "center", "right", "doublewide" }) do
			local ok, f = pcall(GetUIPanel, side)
			if ok then add(f) end
		end
	end
	return list
end

EB.Overlap = overlap
function EB.OtherWindows(except)
	local list, screen = {}, rectOf(UIParent)
	if not screen then return list end
	for _, r in ipairs(blizzardWindows(screen)) do
		if r.frame ~= except then list[#list + 1] = r end
	end
	return list
end

-- /eb windows: which WoW windows the move-aside sees right now
function EB.ListWindows()
	local names = {}
	local list = blizzardWindows(rectOf(UIParent), names)
	EB.Print(("WoW windows I'm keeping clear of: %d"):format(#list))
	for i, r in ipairs(list) do
		print(("  %s: %d to %d across, %d to %d up"):format(tostring(names[i]), r[1], r[3], r[2], r[4]))
	end
end

-- the clear spot nearest to home for a w x h window; with no clear spot, the one that covers least
function EB.FindClearSpot(home, windows, screen)
	local w, h = home[3] - home[1], home[4] - home[2]
	-- always at the height you had it; only sideways
	local xs, ys, gap = { home[1], screen[1], screen[3] - w }, { home[2] }, 8
	for _, r in ipairs(windows) do
		xs[#xs + 1] = r[1] - w - gap
		xs[#xs + 1] = r[3] + gap
	end
	local best, bestCover, bestDist
	for _, x in ipairs(xs) do
		for _, y in ipairs(ys) do
			x = math.max(screen[1], math.min(x, screen[3] - w))
			y = math.max(screen[2], math.min(y, screen[4] - h))
			local r, cover = { x, y, x + w, y + h }, 0
			for _, o in ipairs(windows) do cover = cover + overlap(r, o) end
			local dist = (x - home[1]) ^ 2 + (y - home[2]) ^ 2
			if not best or cover < bestCover or (cover == bestCover and dist < bestDist) then
				best, bestCover, bestDist = r, cover, dist
			end
		end
	end
	return best, bestCover
end

-- our frame -> { seen = WoW windows already open, home = where you had it, cause = windows it made way for,
--                onTop = no room beside them, so it's kept above them }
local dodge = {}

local function putAt(f, x, y)
	local s = f:GetEffectiveScale()
	f:ClearAllPoints()
	f:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x / s, y / s)
end

-- No room to clear every WoW window: it overlaps the least it can, and stays on top so it can always be used
-- (the map is on the HIGH layer too, so it has to be raised). Back on its usual layer afterwards.
local LAYER = { EnchantBrokerHub = "HIGH", EnchantBrokerFrame = "MEDIUM" }
local function onTop(f, d, on)
	on = on and true or false
	if on then f:SetFrameStrata("HIGH") f:Raise() end
	if d.onTop and not on then f:SetFrameStrata(LAYER[f:GetName() or ""] or "HIGH") end
	d.onTop = on
end

-- you moved the window yourself (or reset it): that's its spot now
function EB.ForgetHome(f)
	local d = dodge[f]
	if d then d.home, d.cause = nil, nil onTop(f, d, false) end
end

-- its place was just set for it (attached to the Enchanting window, or let go again). fresh = treat WoW's windows
-- as just opened, so it steps aside if one is there already.
function EB.SettleHere(f, fresh)
	EB.ForgetHome(f)
	local d = dodge[f]
	if d then d.seen, d.dragging = fresh and {} or nil, nil end
end

function EB.MoveAside(f, padRight)
	local d = dodge[f]
	if not d then
		d = {}
		dodge[f] = d
		f:HookScript("OnDragStart", function() d.dragging = true end)
		f:HookScript("OnDragStop", function() d.dragging = nil EB.ForgetHome(f) end)
		f:HookScript("OnHide", function() d.dragging = nil d.seen = nil end)
		f:HookScript("OnShow", function() pcall(EB.MoveAside, f, padRight) end)
	end
	if d.dragging or EB.IsDocked(f) then return end
	if not EB.db.opts.moveAside then
		if d.home then putAt(f, d.home[1], d.home[2]) onTop(f, d, false) end
		d.home, d.cause, d.seen = nil, nil, nil
		return
	end
	local screen, now = rectOf(UIParent), rectOf(f, padRight)
	if not (screen and now) then return end
	local windows = blizzardWindows(screen)

	local before, seen, opened, covered = d.seen, {}, false, false
	local home = d.home or now
	for _, r in ipairs(windows) do
		local key = ("%d,%d,%d,%d"):format(r[1], r[2], r[3], r[4])
		seen[r.frame] = key
		if before and before[r.frame] ~= key then
			if not before[r.frame] then opened = true end
			-- the new window, or one it pushed along
			if overlap(now, r) > 0 then covered = true end
			if overlap(home, r) > 0 and (d.home or overlap(now, r) > 0) then
				r.cause = true
			end
		end
	end
	d.seen = seen

	if before and opened and covered then
		local spot, cover = EB.FindClearSpot(home, windows, screen)
		d.home, d.cause = home, d.cause or {}
		for _, r in ipairs(windows) do if r.cause then d.cause[r.frame] = true end end
		putAt(f, spot[1], spot[2])
		onTop(f, d, cover > 0)
		return
	end
	if not d.home then return end   -- just opened, or nothing new on top: stay put

	-- moved aside earlier: go back once nothing it made way for is still in that spot
	for _, r in ipairs(windows) do
		if r.cause then d.cause[r.frame] = true end
		if d.cause[r.frame] and overlap(home, r) > 0 then return end
	end
	d.home, d.cause = nil, nil
	putAt(f, home[1], home[2])
	onTop(f, d, false)
end

local mover, wait = CreateFrame("Frame"), 0
function EB.MoverStep(elapsed)
	if not EB.enabled then return end
	wait = wait - elapsed
	if wait > 0 then return end
	wait = 0.05
	local function step(f, pad)
		local ok, err = pcall(EB.MoveAside, f, pad)
		if not ok and not EB.moveErrorShown then
			EB.moveErrorShown = true
			EB.Print("|cffff6060Error in move aside (please tell the author):|r " .. tostring(err))
		end
	end
	local ok, err = pcall(EB.DockStep)
	if not ok and not EB.dockErrorShown then
		EB.dockErrorShown = true
		EB.Print("|cffff6060Error attaching to Enchanting (please tell the author):|r " .. tostring(err))
	end
	if hub and hub:IsVisible() then step(hub, 50) end   -- 50: the side tabs
	local mini = _G.EnchantBrokerFrame
	if mini and mini:IsVisible() then step(mini) end
end
mover:SetScript("OnUpdate", function(_, elapsed) EB.MoverStep(elapsed) end)
