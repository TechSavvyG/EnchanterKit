-- Enchanter Kit: options window (/eb options, the gear on the window, Shift-click the minimap button,
-- or Game Menu > Options > AddOns > Enchanter Kit).
local ADDON, EB = ...

local W, H = 780, 610
local COL_W = 236
local PAD, GAP = 13, 8   -- inside a section's box, and between boxes
local panel
local widgets = {}   -- every control, so they can all re-read their value
EB.optionWidgets = widgets

local PURPLE = "|cffffd100"   -- Blizzard gold (was purple)
local GREY = "|cff999999"

local function opts() return EB.db.opts end

local function tooltip(owner, title, text)
	owner:HookScript("OnEnter", function(self)
		local why = self.off and self.why
		if type(why) == "function" then why = why(opts()) end
		if not (text or why) then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine(title)
		if text then GameTooltip:AddLine(text, 1, 1, 1, true) end
		if why then GameTooltip:AddLine("Turn on first: " .. why, 1, 0.38, 0.38, true) end
		GameTooltip:Show()
	end)
	owner:HookScript("OnLeave", GameTooltip_Hide)
end

-- A setting that does nothing while another one is off: greyed out and locked until that one is on.
-- test(o) = can it be used now; why = what to turn on (shown in its tooltip while it's grey; text, or a function).
local function needs(w, test, why)
	w.needs, w.why = test, why
	return w
end

local function labelColor(fs, on)
	if on then fs:SetTextColor(1, 1, 1) else fs:SetTextColor(0.5, 0.5, 0.5) end
end

-- ---------------------------------------------------------------------------
-- Column builder: each add* puts a control under the last one. Every header starts a new box.
-- ---------------------------------------------------------------------------

local Column = {}
Column.__index = Column

-- boxes = the layer under the controls, where the boxes are drawn; x = the box's left edge
local function newColumn(parent, boxes, x)
	return setmetatable({ parent = parent, boxes = boxes, left = x, x = x + PAD, y = -6 }, Column)
end

-- end the box at the last control, or further down at y (so the columns end level)
function Column:close(y)
	if not self.box then return end
	self.y = self.y - 4
	self.box:SetHeight(self.top - math.min(self.y, y or self.y))
	self.box = nil
end

function Column:space(px) self.y = self.y - px end

function Column:header(text)
	if self.box then self:close() self:space(6) end
	self.top = self.y
	local box = CreateFrame("Frame", nil, self.boxes, "BackdropTemplate")
	box:SetPoint("TOPLEFT", self.left, self.y)
	box:SetWidth(COL_W + PAD * 2)
	if box.SetBackdrop then
		box:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = true, tileSize = 16, edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
		box:SetBackdropColor(0, 0, 0, 0.35)
		box:SetBackdropBorderColor(0.6, 0.6, 0.6, 0.9)
	end
	self.box = box
	self:space(8)
	local fs = self.parent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	fs:SetPoint("TOPLEFT", self.x, self.y)
	fs:SetText(PURPLE .. text .. "|r")
	local line = self.parent:CreateTexture(nil, "ARTWORK")
	line:SetColorTexture(1, 0.82, 0, 0.35)
	line:SetSize(COL_W, 1)
	line:SetPoint("TOPLEFT", fs, "BOTTOMLEFT", 0, -3)
	self:space(22)
	return fs
end

function Column:note(text)
	local fs = self.parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	fs:SetPoint("TOPLEFT", self.x + 4, self.y)
	fs:SetWidth(COL_W - 4)
	fs:SetJustifyH("LEFT")
	fs:SetText(text)
	self:space(math.max(14, fs:GetStringHeight() + 4))
	return fs
end

function Column:check(key, label, tip, onChange)
	local c = CreateFrame("CheckButton", nil, self.parent)
	c:SetSize(22, 22)
	c:SetPoint("TOPLEFT", self.x - 3, self.y + 3)
	c:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
	c:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
	c:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
	c:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
	c:SetDisabledCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check-Disabled")
	local fs = c:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	fs:SetPoint("LEFT", c, "RIGHT", 2, 1)
	fs:SetWidth(COL_W - 26)
	fs:SetJustifyH("LEFT")
	fs:SetText(label)
	c:SetHitRectInsets(0, -(COL_W - 26), 0, 0)  -- the label is clickable too
	c:SetScript("OnClick", function(self)
		opts()[key] = self:GetChecked() and true or false
		if PlaySound and SOUNDKIT then
			PlaySound(self:GetChecked() and (SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or 856) or (SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF or 857))
		end
		if onChange then onChange(opts()[key]) end
		EB.RefreshOptions()
	end)
	c.key = key
	c.Refresh = function(self) self:SetChecked(opts()[key] and true or false) end
	c.SetUsable = function(self, on)
		self:SetEnabled(on)
		self:SetAlpha(on and 1 or 0.6)
		labelColor(fs, on)
	end
	if c.SetMotionScriptsWhileDisabled then c:SetMotionScriptsWhileDisabled(true) end   -- the tooltip still says why
	tooltip(c, label, tip)
	widgets[#widgets + 1] = c
	self:space(24)
	return c
end

-- fmt(value) -> text shown after the label
function Column:slider(key, label, min, max, step, fmt, tip, onChange)
	local title = self.parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	title:SetPoint("TOPLEFT", self.x + 2, self.y)
	title:SetJustifyH("LEFT")

	local s = CreateFrame("Slider", nil, self.parent, "BackdropTemplate")
	s:SetOrientation("HORIZONTAL")
	s:SetSize(COL_W - 44, 15)
	s:SetPoint("TOPLEFT", self.x + 20, self.y - 16)
	if s.SetBackdrop then
		s:SetBackdrop({
			bgFile = "Interface\\Buttons\\UI-SliderBar-Background",
			edgeFile = "Interface\\Buttons\\UI-SliderBar-Border",
			tile = true, tileSize = 8, edgeSize = 8,
			insets = { left = 3, right = 3, top = 6, bottom = 6 },
		})
	end
	s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
	s:SetMinMaxValues(min, max)
	s:SetValueStep(step)
	if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
	s:EnableMouseWheel(true)

	title:SetText(label .. ":")
	local value = self.parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	value:SetPoint("LEFT", title, "RIGHT", 4, 0)
	value:SetJustifyH("LEFT")
	value:SetText(fmt(max))
	-- a long label: smaller value text, so the longest one still fits the column
	if title:GetStringWidth() + 4 + value:GetStringWidth() > COL_W - 14 then value:SetFontObject("GameFontHighlightSmall") end
	local function show(v) value:SetText((s.off and GREY or PURPLE) .. fmt(v) .. "|r") end
	local function round(v) return math.floor(v / step + 0.5) * step end
	local setting = false

	s:SetScript("OnValueChanged", function(self, v)
		if setting then return end
		v = round(v)
		if opts()[key] == v then show(v) return end
		opts()[key] = v
		show(v)
		if onChange then onChange(v) end
	end)
	s:SetScript("OnMouseWheel", function(self, delta)
		if self.off then return end
		self:SetValue(math.max(min, math.min(max, round(self:GetValue()) + delta * step)))
	end)

	-- small - / + buttons for exact steps
	local steppers = {}
	local function stepper(text, dir, anchor, x)
		local b = CreateFrame("Button", nil, self.parent)
		b:SetSize(16, 16)
		b:SetPoint(anchor, s, anchor == "RIGHT" and "LEFT" or "RIGHT", x, 0)
		local t = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		t:SetPoint("CENTER", 0, 1)
		t:SetText(text)
		b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
		b:SetScript("OnClick", function() s:SetValue(math.max(min, math.min(max, round(s:GetValue()) + dir * step))) end)
		steppers[#steppers + 1] = b
	end
	stepper("-", -1, "RIGHT", -2)
	stepper("+", 1, "LEFT", 2)

	s.key = key
	s.SetUsable = function(self, on)
		self:SetEnabled(on)
		self:SetAlpha(on and 1 or 0.45)
		for _, b in ipairs(steppers) do b:SetEnabled(on) b:SetAlpha(on and 1 or 0.45) end
		labelColor(title, on)
		show(opts()[key] or min)
	end
	s.Refresh = function(self)
		local v = opts()[key] or min
		setting = true
		self:SetValue(v)
		setting = false
		show(v)
	end
	tooltip(s, label, tip)
	widgets[#widgets + 1] = s
	self:space(40)
	return s
end

-- "< choice >" picker over a list of { name = ... }; onChange(index) runs on every step (used to preview)
function Column:choice(key, label, list, tip, onChange)
	local title = self.parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	title:SetPoint("TOPLEFT", self.x + 2, self.y)
	title:SetText(label)
	local holder = CreateFrame("Frame", nil, self.parent)
	holder:SetSize(COL_W, 22)
	holder:SetPoint("TOPLEFT", self.x, self.y - 16)
	local value = holder:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	value:SetPoint("CENTER", -12, 0)
	local function step(dir)
		local i = (opts()[key] or 1) + dir
		if i < 1 then i = #list elseif i > #list then i = 1 end
		opts()[key] = i
		value:SetText(list[i].name)
		if onChange then onChange(i) end
	end
	local function arrow(text, dir, point, x)
		local b = CreateFrame("Button", nil, holder, "UIPanelButtonTemplate")
		b:SetSize(24, 20)
		b:SetPoint(point, x, 0)
		b:SetText(text)
		b:SetScript("OnClick", function() step(dir) end)
		return b
	end
	local left = arrow("<", -1, "LEFT", 16)
	local right = arrow(">", 1, "RIGHT", -40)
	local play = CreateFrame("Button", nil, holder, "UIPanelButtonTemplate")
	play:SetSize(36, 20)
	play:SetPoint("LEFT", right, "RIGHT", 2, 0)
	play:SetText("Play")
	play:SetScript("OnClick", function() if onChange then onChange(opts()[key] or 1) end end)
	holder.key = key
	holder.SetUsable = function(_, on)
		left:SetEnabled(on) right:SetEnabled(on) play:SetEnabled(on)
		labelColor(title, on)
		if on then value:SetTextColor(1, 0.82, 0) else value:SetTextColor(0.5, 0.5, 0.5) end
	end
	holder.Refresh = function()
		local i = opts()[key] or 1
		value:SetText((list[i] or list[1]).name)
	end
	tooltip(holder, label, tip)
	widgets[#widgets + 1] = holder
	self:space(42)
	return holder
end

function Column:button(text, width, onClick, tip, sameRow)
	local b = CreateFrame("Button", nil, self.parent, "UIPanelButtonTemplate")
	b:SetSize(width, 22)
	if sameRow then
		b:SetPoint("LEFT", sameRow, "RIGHT", 6, 0)
	else
		b:SetPoint("TOPLEFT", self.x, self.y)
		self:space(28)
	end
	b:SetText(text)
	b:SetScript("OnClick", onClick)
	tooltip(b, text, tip)
	return b
end

-- ---------------------------------------------------------------------------
-- Formatting helpers
-- ---------------------------------------------------------------------------

local function mins(v) return v == 1 and "1 minute" or ("%d minutes"):format(v) end
local function secs(v)
	if v == 0 then return "none" end
	return (v % 1 == 0) and ("%d sec"):format(v) or ("%.1f sec"):format(v)
end
local function minsOrSecs(v)
	if v < 1 then return ("%d sec"):format(v * 60) end
	if v % 1 == 0 then return mins(v) end
	return ("%d min %d sec"):format(math.floor(v), (v % 1) * 60)
end

-- ---------------------------------------------------------------------------
-- The window
-- ---------------------------------------------------------------------------

StaticPopupDialogs["ENCHANTBROKER_RESET_POP"] = {
	text = "Forget everything Enchanter Kit has learned about which enchants people ask for? This can't be undone.",
	button1 = YES or "Yes",
	button2 = NO or "No",
	OnAccept = function()
		wipe(EB.db.pop) if EB.db.asks then wipe(EB.db.asks) end
		EB.Print("Popularity forgotten. Stars update next time you open Enchanting.")
		EB.RefreshOptions()
		if EB.RefreshUI then EB.RefreshUI() end
	end,
	timeout = 0, whileDead = true, hideOnEscape = true,
}

StaticPopupDialogs["ENCHANTBROKER_DEFAULTS"] = {
	text = "Set every Enchanter Kit setting back to its default?",
	button1 = YES or "Yes",
	button2 = NO or "No",
	OnAccept = function()
		EB.RestoreDefaults()
		EB.Print("All settings are back to their defaults.")
	end,
	timeout = 0, whileDead = true, hideOnEscape = true,
}

local bookStatus, tradeNow, yellNow, previewBtn

function EB.UpdateTradeNow()
	if not (tradeNow and yellNow) then return end
	EB.LayoutAdButtons(tradeNow, yellNow, 6, "LEFT", previewBtn, "RIGHT", 6, 0)
	tradeNow:SetEnabled(EB.TradeChannel() ~= nil)
end

-- ticking an ad on or off shows or hides its buttons right away
local function adTicked()
	EB.UpdateTradeNow()
	if EB.RefreshHub then EB.RefreshHub() end
	if EB.RefreshUI then EB.RefreshUI() end
end

-- Options is a tab of the main Enchanter Kit window (Hub.lua builds it into its page)
local function build(parent)
	panel = CreateFrame("Frame", "EnchantBrokerOptions", parent)
	panel:SetAllPoints()

	-- the boxes sit one layer below the controls and their labels
	local boxes = CreateFrame("Frame", nil, panel)
	boxes:SetAllPoints()
	local between = CreateFrame("Frame", nil, boxes)
	between:SetAllPoints()
	local controls = CreateFrame("Frame", nil, between)
	controls:SetAllPoints()
	local x, wide = 11, COL_W + PAD * 2 + GAP
	local c1, c2, c3 = newColumn(controls, boxes, x), newColumn(controls, boxes, x + wide), newColumn(controls, boxes, x + wide * 2)

	-- what the greyed-out settings wait for
	local function anyAd(o) return o.trade or o.yell end
	local function listening(o) return o.listenChannels or o.listenSay end
	local LISTEN = "Learn from Trade / General / LFG, or Learn from /say and /yell"
	local function offering(o) return o.offer and listening(o) end
	local function offerWhy(o) return o.offer and LISTEN or "Auto-whisper Trade requesters" end
	-- can anyone end up in the Customers list? (whisperers who are invited right away don't)
	local function listing(o) return not o.autoInvite or (o.suggestTrade and listening(o)) end
	local function listWhy(o) return (o.suggestTrade and LISTEN or "Add people asking in Trade") .. ". (With Auto-invite whisperers on, people who whisper aren't listed.)" end
	local function answering(o) return o.reply end
	local function talking(o) return o.reply and o.convo end
	local function connected(o) return o.net end

	-- 1. Advertising --------------------------------------------------------
	c1:header("Advertising")
	c1:check("trade", "Advertise in Trade", "Post your ad in the Trade channel. The game only allows this from a click or key press, so the button glows when it's time.", adTicked)
	c1:check("yell", "Yell ads", "Also /yell your ad now and then (in town).", adTicked)
	c1:slider("adCount", "Enchants in each ad", 1, 5, 1, function(v) return tostring(v) end,
		"How many of your most asked-for enchants the ad names. The order is shuffled every time. The small window lists as many.")
	bookStatus = c1:note("")
	bookStatus:SetWordWrap(false)
	c1:check("linkEnchants", "Enchant names as links", "Shows the advertised enchants as clickable links in Trade. Names are used instead when the ad would be too long.")
	needs(c1:check("adSound", "Sound when an ad is ready"), anyAd, "Advertise in Trade, or Yell ads")
	local preview = c1:button("Preview", 76, function()
		local msg = not EB.IsGuest() and EB.BuildAd("trade")
		EB.Print(msg and ("preview (only you see this): " .. msg) or EB.IsGuest() and EB.GUEST_NO_ADS or "open your Enchanting window first.")
	end, "Prints an example Trade ad in your chat. Nothing is sent.")
	tradeNow = c1:button("Trade now", 76, function() EB.Post("trade") end, "Posts the ad in Trade now.", preview)
	previewBtn = preview
	yellNow = c1:button("Yell now", 70, function() EB.Post("yell") end, "Yells the ad now.", tradeNow)

	c1:header("Other enchanters")
	c1:check("net", "Connect to other enchanters", "Turns on the enchanters' chat room and sharing. Shared: how often each enchant is asked for (totals only, never names or messages), which reputation recipes need, where unknown recipes were found, and your skill and number of enchants. Off leaves the channel.",
		function() if EB.NetStep then EB.NetStep() end end)
	needs(c1:check("useShared", "Use their demand in my ads", "What other enchanters hear asked for counts a little toward your ads and stars. What you hear yourself always counts more.",
		function() if EB.NewAdPreviews then EB.NewAdPreviews() end end), connected, "Connect to other enchanters")
	needs(c1:check("roomInChat", "Show chat room in my chat", "Also shows the enchanters' chat room in your main chat window.", function() if EB.ApplyRoomInChat then EB.ApplyRoomInChat() end end), connected, "Connect to other enchanters")
	needs(c1:check("roomSound", "Sound for chat room messages"), connected, "Connect to other enchanters")

	c1:header("Automatic invites & offers")
	c1:check("autoInvite", "Auto-invite whisperers", "Invites people who whisper for an enchant you have, instead of just listing them.")
	needs(c1:check("autoInviteTrade", "Auto-invite Trade requesters", "Invites people who ask in the Trade channel for an enchant you have. Only when they are clearly asking: an enchanter advertising is not invited. Not while you're in a dungeon or can't invite."), function(o) return o.listenChannels end, "Learn from Trade / General / LFG")
	needs(c1:slider("inviteDelay", "Wait before inviting", 0, 10, 0.5, secs, "Seconds between their message and the invite."), function(o) return o.autoInvite or (o.autoInviteTrade and o.listenChannels) end, "Auto-invite whisperers, or Auto-invite Trade requesters")
	needs(c1:check("offer", "Auto-whisper Trade requesters", "Whispers people who ask in Trade for an enchant you have, offering it."), listening, "Learn from Trade / General / LFG, or Learn from /say and /yell")
	needs(c1:slider("offerDelay", "Wait before whispering", 0, 10, 0.5, secs, "Seconds between their message in Trade and your whisper."), offering, offerWhy)

	-- 2. Whispers -------------------------------------------------------------
	c2:header("Whispers")
	c2:check("reply", "Answer whispers automatically", "When someone whispers about an enchant, tell them if you have it.")
	needs(c2:slider("replyDelay", "Wait before answering", 0, 10, 0.5, secs,
		"Seconds to wait before answering a whisper, so it reads like you typed it."), answering, "Answer whispers automatically")
	needs(c2:check("replyJitter", "Add a little random extra", "Adds up to a couple of seconds at random, so the waits aren't always the same. Also used for invites and Trade whispers."), function(o) return o.reply or o.autoInvite or (o.autoInviteTrade and o.listenChannels) or offering(o) end, "Answer whispers automatically, or one of the automatic invites & offers")
	needs(c2:check("replyMissing", "Reply if I don't have it", "Off (default): you only whisper people about enchants you have. On: also tell them \"Sorry, I don't have X\"."), answering, "Answer whispers automatically")
	needs(c2:slider("replyWait", "Same person again after", 5, 180, 5, secs,
		"Seconds before the same person can get the same answer again."), function(o) return o.reply or offering(o) end, "Answer whispers automatically, or Auto-whisper Trade requesters")
	needs(c2:check("convo", "Answer in conversations", "Once you whisper someone (or the addon does), every enchant they ask about gets an answer."), answering, "Answer whispers automatically")
	needs(c2:check("convoSayNo", "Say no in conversations", "In a conversation they're waiting for an answer, so a no is sent even when the setting above is off."), talking, "Answer whispers automatically and Answer in conversations")
	needs(c2:slider("convoMinutes", "Conversation stays open", 1, 15, 1, mins, "Minutes after the last whisper either way."), talking, "Answer whispers automatically and Answer in conversations")
	c2:check("linkBookWhisper", "Put my book link in whispers", "Adds your Enchanting book link when someone asked in general, not for one enchant. Also in the whisper the /w button sends.")

	-- 3. Customers ------------------------------------------------------------
	c2:header("Customers")
	needs(c2:slider("suggestLife", "Remove customers after", 0.5, 15, 0.5, minsOrSecs,
		"How long someone stays in the Customers list after they whisper or ask in Trade.",
		function() EB.PruneSuggestions() if EB.RefreshUI then EB.RefreshUI() end end), listing, listWhy)
	needs(c2:check("suggestTrade", "Add people asking in Trade", "People asking in public chat for an enchant you have show up in the Customers list."), listening, "Learn from Trade / General / LFG, or Learn from /say and /yell")
	needs(c2:check("customerSound", "Sound for a new customer"), listing, listWhy)
	needs(c2:choice("customerSoundIndex", "Customer sound", EB.CUSTOMER_SOUNDS,
		"Click < or > to hear each one. If your client lacks a sound, you'll hear the whisper sound instead.",
		function(i) EB.PlayCustomerSound(i) end), function(o) return o.customerSound and listing(o) end,
		function(o) return o.customerSound and listWhy(o) or "Sound for a new customer" end)
	-- Pop-open Enchanting window ------------------------------------------------
	c2:check("popOpen", "Open Enchanting on request", "When someone asks for an enchant you have (or for an enchanter), your Enchanting window opens on that recipe, then fades and closes. Hover it or click Pin to keep it. Never in combat, and never takes over a window you opened yourself.")
	needs(c2:slider("popSeconds", "Fade and close after", 3, 60, 1, function(v) return ("%d sec"):format(v) end), function(o) return o.popOpen end, "Open Enchanting on request")

	-- 4. Learning & favorites --------------------------------------------------
	c3:header("Learning & favorites")
	c3:slider("maxFavorites", "Stars in my Enchanting book", 0, 20, 1, function(v) return v == 0 and "off" or tostring(v) end,
		"How many of the most asked-for enchants get a star. Stars you set yourself are never removed. Updates when you open Enchanting.")
	c3:slider("halfLifeDays", "Old requests count half after", 1, 14, 1, function(v) return v == 1 and "1 day" or (v .. " days") end,
		"Shorter: ads and stars follow what's wanted right now. Longer: they change slowly.",
		function() EB.RefreshOptions() if EB.RefreshUI then EB.RefreshUI() end end)
	c3:check("listenChannels", "Learn from Trade / General / LFG")
	c3:check("listenSay", "Learn from /say and /yell")
	c3.x = c3.x + 21   -- in line with the checkbox labels
	c3:button("Forget what it learned", 170, function() StaticPopup_Show("ENCHANTBROKER_RESET_POP") end)
	c3:button("Enchants I don't have...", 170, function() EB.OpenHub("where") end, "Every enchant you're missing and where to get it: trainer, vendor (with map pin) or drop.")
	c3.x = c3.x - 21

	-- 5. Window --------------------------------------------------------------
	c3:header("Window & button")
	c3:check("openWithEnchanting", "Open with Enchanting", "The small window opens with your Enchanting window and stays attached below or above it, wherever you move it. When Enchanting closes, or you switch to another profession, it closes too, or goes back to its own spot if it was open before.")
	c3:check("showMinimap", "Minimap button", "The button OneForAll's collector picks up. Off hides it.", function() EB.ApplyMinimapSetting() end)
	c3:check("lockWindow", "Lock the window in place")
	c3:check("moveAside", "Move aside for WoW windows", "When one of WoW's own windows (bags, character, vendor, professions...) opens under Enchanter Kit, it steps to the side and goes back when that window closes. If there isn't enough room it covers as little as it can. It always opens where you last had it.")
	c3:slider("scale", "Window size", 0.6, 1.6, 0.05, function(v) return ("%d%%"):format(v * 100 + 0.5) end, nil,
		function() EB.ApplyWindowSettings() end)
	local showWin = c3:button("Mini window", 110, function() EB.ToggleUI() end, "The small window for a quick look while you play.")
	c3:button("Reset position", 110, function() EB.ResetWindowPosition() end, nil, showWin)

	c3:header("All settings")
	c3:button("Defaults", 110, function() StaticPopup_Show("ENCHANTBROKER_DEFAULTS") end,
		"Sets every setting on this page back to its default. What it learned from chat stays.")

	-- the three columns end level
	local bottom = math.min(c1.y, c2.y, c3.y) - 4
	c1:close(bottom) c2:close(bottom) c3:close(bottom)
	EB.optionsBottom = bottom   -- (checked by the tests: it has to fit the page)
	EB.optionsColumns = { c1.y, c2.y, c3.y }

	local footer = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	footer:SetPoint("BOTTOM", 0, 8)
	footer:SetText("Bind a key to \"Post enchanting ad\" in Key Bindings > AddOns, or use /eb post in a macro.  What people ask for is on the Demand tab.")

	panel:SetScript("OnShow", function() EB.RefreshOptions() end)
end

function EB.BuildOptionsPage(parent)
	if not panel then build(parent) end
	return panel
end

function EB.RefreshOptions()
	if not panel or not panel:IsShown() then return end
	for _, w in ipairs(widgets) do
		w:Refresh()
		local on = not w.needs or (w.needs(opts()) and true or false)
		if w.off ~= (not on) then
			w.off = not on
			w:SetUsable(on)
		end
	end

	if bookStatus then
		if EB.IsGuest() then
			bookStatus:SetText(GREY .. "Ads need Enchanting; this character is a guest.|r")
		elseif EB.BookLink and EB.BookLink() then
			bookStatus:SetText(GREY .. "Ads end with your book: |r" .. EB.BookLink())
		else
			bookStatus:SetText("|cffff8040Open your Enchanting window once to save the link.|r")
		end
	end

end

function EB.ToggleOptions()
	if EB.OpenHub then EB.OpenHub("options", true) end
end

-- An entry in Game Menu > Options > AddOns that opens this window.
local function registerBlizzard()
	if not (Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory) then return end
	local f = CreateFrame("Frame")
	local t = f:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
	t:SetPoint("TOPLEFT", 16, -16)
	t:SetText("Enchanter Kit")
	local d = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	d:SetPoint("TOPLEFT", t, "BOTTOMLEFT", 0, -8)
	d:SetText("All settings are in Enchanter Kit's own options window.")
	local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	b:SetSize(200, 26)
	b:SetPoint("TOPLEFT", d, "BOTTOMLEFT", 0, -12)
	b:SetText("Open Enchanter Kit options")
	b:SetScript("OnClick", function() EB.ToggleOptions() end)
	pcall(function()
		local cat = Settings.RegisterCanvasLayoutCategory(f, "Enchanter Kit")
		Settings.RegisterAddOnCategory(cat)
	end)
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function() registerBlizzard() end)
