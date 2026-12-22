-- Enchanter Kit: small movable window, slash commands, keybind.
local ADDON, EB = ...

BINDING_HEADER_ENCHANTBROKER = "Enchanter Kit"
BINDING_NAME_ENCHANTBROKER_POST = "Post enchanting ad (whichever is due)"
BINDING_NAME_ENCHANTBROKER_TRADE = "Post enchanting ad in Trade"
BINDING_NAME_ENCHANTBROKER_YELL = "Yell enchanting ad"
function EnchantBroker_Post() EB.Post() end
function EnchantBroker_Trade() EB.Post("trade") end
function EnchantBroker_Yell() EB.Post("yell") end

local W, ROW = 300, 18
local HEAD = 72   -- portrait + title bar + buttons above the inset
local frame, postBtn, yellBtn, topLines, rows = nil, nil, nil, {}, {}

-- Trade / Yell button pair: only the ones ticked in Options are there, and Yell closes the gap
function EB.LayoutAdButtons(trade, yell, gap, ...)
	local o, guest = EB.db.opts, EB.IsGuest()
	trade:SetShown(o.trade and not guest and true or false)
	yell:SetShown(o.yell and not guest and true or false)
	yell:ClearAllPoints()
	if o.trade then yell:SetPoint("LEFT", trade, "RIGHT", gap, 0) else yell:SetPoint(...) end
end

local function shortName(id)
	local r = EB.db.recipes[id]
	return r and EB.Name(id) or "?"
end

local function makeSmallButton(parent, text, w, onClick)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(w, ROW)
	b:SetText(text)
	b:GetFontString():SetFontObject("GameFontNormalSmall")
	b:SetScript("OnClick", onClick)
	return b
end

-- its own spot: where you last dragged it
function EB.PlaceAtHome(f)
	local pt = EB.db.ui.point
	f:ClearAllPoints()
	if pt then f:SetPoint(pt[1], UIParent, pt[2], pt[3], pt[4]) else f:SetPoint("CENTER", 300, 0) end
end

function EB.CreateUI()
	if frame or not EB.enabled then return end
	-- Blizzard's standard window: round portrait, title bar, close button, dark inset
	frame = CreateFrame("Frame", "EnchantBrokerFrame", UIParent, "ButtonFrameTemplate")
	frame:SetSize(W, 200)
	frame:SetFrameStrata("MEDIUM")
	frame:SetToplevel(true)
	frame:SetClampedToScreen(true)
	frame:SetMovable(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	-- attached to the Enchanting window: it moves with that one, not by itself
	frame:SetScript("OnDragStart", function(self) if not EB.db.opts.lockWindow and not EB.IsDocked(self) then self:StartMoving() end end)
	frame:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		if EB.IsDocked(self) then return end
		local p, _, rp, x, y = self:GetPoint()
		EB.db.ui.point = { p, rp, x, y }
	end)
	if frame.SetTitle then frame:SetTitle("Enchanter Kit") end
	if frame.SetPortraitToAsset then frame:SetPortraitToAsset("Interface\\AddOns\\" .. ADDON .. "\\Crystal.tga") end
	if type(frame.Inset) == "table" then
		frame.Inset:ClearAllPoints()
		frame.Inset:SetPoint("TOPLEFT", 4, -HEAD)
		frame.Inset:SetPoint("BOTTOMRIGHT", -6, 6)
	end
	EB.PlaceAtHome(frame)

	local close = type(frame.CloseButton) == "table" and frame.CloseButton or CreateFrame("Button", nil, frame, "UIPanelCloseButton")
	if close ~= frame.CloseButton then close:SetPoint("TOPRIGHT", -1, -1) end
	close:SetScript("OnClick", function() frame:Hide() EB.db.ui.hidden = true end)
	EB.ClosesWithWindows(frame)
	-- closed with Escape: stay closed next time too (not when it only came and went with Enchanting)
	frame:HookScript("OnHide", function(self)
		if not self:IsShown() and EB.enabled and not EB.autoShown then EB.db.ui.hidden = true end
	end)

	local gear = CreateFrame("Button", nil, frame)
	gear:SetSize(16, 16)
	gear:SetPoint("RIGHT", close, "LEFT", -2, 0)
	gear:SetFrameLevel(close:GetFrameLevel())   -- above the template's border
	gear:SetNormalTexture("Interface\\Buttons\\UI-OptionsButton")
	gear:SetHighlightTexture("Interface\\Buttons\\UI-OptionsButton", "ADD")
	gear:SetScript("OnClick", function() EB.OpenHub("options", true) end)
	gear:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText("Options")
		GameTooltip:Show()
	end)
	gear:SetScript("OnLeave", GameTooltip_Hide)

	-- book icon: where to get the enchants you don't have
	local book = CreateFrame("Button", "EnchantBrokerMissingButton", frame)
	book:SetSize(16, 16)
	book:SetPoint("RIGHT", gear, "LEFT", -3, 0)
	book:SetFrameLevel(close:GetFrameLevel())
	book:SetNormalTexture("Interface\\Icons\\INV_Misc_Book_11")
	book:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
	book:SetScript("OnClick", function() EB.OpenHub("where", true) end)
	book:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText("Enchants you don't have")
		GameTooltip:AddLine("Where to get each one: trainer, vendor, drop.", 1, 1, 1)
		GameTooltip:Show()
	end)
	book:SetScript("OnLeave", GameTooltip_Hide)

	-- open the full window (customers, ads, demand, where to get, options)
	local full = CreateFrame("Button", "EnchantBrokerHubButton", frame)
	full:SetSize(16, 16)
	full:SetPoint("RIGHT", book, "LEFT", -3, 0)
	full:SetFrameLevel(close:GetFrameLevel())
	full:SetNormalTexture("Interface\\Icons\\INV_Misc_Note_02")
	full:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
	full:SetScript("OnClick", function() EB.ToggleHub() end)
	full:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Open Enchanter Kit")
		GameTooltip:AddLine("The full window: customers, ads, demand, where to get recipes, options.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	full:SetScript("OnLeave", GameTooltip_Hide)

	-- two buttons: Trade ad and Yell ad; each glows when its ad is due
	local function adButton(name, kind, tip)
		local b = CreateFrame("Button", name, frame, "UIPanelButtonTemplate")
		b:SetSize((W - 64 - 14) / 2, 22)
		b:SetScript("OnClick", function() EB.Post(kind) end)
		b.glow = b:CreateTexture(nil, "OVERLAY")
		b.glow:SetTexture("Interface\\Buttons\\UI-Panel-Button-Glow")
		b.glow:SetBlendMode("ADD")
		b.glow:SetTexCoord(0, 0.75, 0, 0.609375)
		b.glow:SetPoint("TOPLEFT", -8, 6)
		b.glow:SetPoint("BOTTOMRIGHT", 8, -6)
		b.glow:Hide()
		b:HookScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:AddLine(tip)
			GameTooltip:AddLine("Glows when it's time. You can bind keys for both in Key Bindings > AddOns.", 1, 1, 1, true)
			GameTooltip:Show()
		end)
		b:HookScript("OnLeave", GameTooltip_Hide)
		return b
	end
	postBtn = adButton("EnchantBrokerPostButton", "trade", "Post your ad in Trade")
	postBtn:SetPoint("TOPLEFT", 64, -26)
	yellBtn = adButton("EnchantBrokerYellButton", "yell", "Yell your ad")
	yellBtn:SetPoint("LEFT", postBtn, "RIGHT", 4, 0)

	local topHeader = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	topHeader:SetPoint("TOPLEFT", 14, -HEAD - 8)
	topHeader:SetText("Advertising (most asked-for):")
	for i = 1, EB.AD_COUNT do
		local fs = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		fs:SetPoint("TOPLEFT", topHeader, "BOTTOMLEFT", 6, -3 - (i - 1) * 14)
		fs:SetWidth(W - 36)
		fs:SetJustifyH("LEFT")
		topLines[i] = fs
	end

	frame.leadHeader = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	frame.leadHeader:SetPoint("TOPLEFT", topLines[1], "BOTTOMLEFT", -6, -6)
	frame.leadHeader:SetText("Customers:")

	for i = 1, 6 do
		local r = CreateFrame("Frame", nil, frame)
		r:SetSize(W - 32, ROW)
		r:SetPoint("TOPLEFT", frame.leadHeader, "BOTTOMLEFT", 0, -2 - (i - 1) * (ROW + 2))
		r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		r.text:SetPoint("LEFT", 0, 0)
		r.text:SetWidth(W - 32 - 86)
		r.text:SetJustifyH("LEFT")
		r.text:SetWordWrap(false)
		r.dismiss = makeSmallButton(r, "x", 18, function() EB.DismissSuggestion(r.name) end)
		r.dismiss:SetPoint("RIGHT", 0, 0)
		r.offer = makeSmallButton(r, "/w", 28, function() EB.Offer(r.name, r.ids) end)
		r.offer:SetPoint("RIGHT", r.dismiss, "LEFT", -1, 0)
		r.invite = makeSmallButton(r, "Inv", 34, function() EB.Invite(r.name) EB.DismissSuggestion(r.name, true) end)
		r.invite:SetPoint("RIGHT", r.offer, "LEFT", -1, 0)
		r:EnableMouse(true)
		r:SetScript("OnMouseUp", function(self) if self.name and EB.OpenCustomer then EB.OpenCustomer(self.name) end end)
		r:SetScript("OnEnter", function(self)
			if not self.full then return end
			GameTooltip:SetOwner(self, "ANCHOR_LEFT")
			GameTooltip:AddLine(self.name)
			GameTooltip:AddLine(self.full, 1, 1, 1, true)
			if EB.WhereAsked then GameTooltip:AddLine((EB.WhereAsked(self.name)), 0.7, 0.7, 0.7, true) end
			GameTooltip:AddLine("Click for their window.", 0.4, 1, 0.4)
			GameTooltip:Show()
		end)
		r:SetScript("OnLeave", GameTooltip_Hide)
		rows[i] = r
	end

	frame:SetScale(EB.db.opts.scale or 1)
	if EB.db.ui.hidden then frame:Hide() end
	EB.RefreshUI()
end

function EB.RefreshUI()
	if not frame or not frame:IsShown() then return end
	local now, o = GetTime(), EB.db.opts

	-- Trade / Yell buttons
	local inTrade = EB.TradeChannel() ~= nil
	local learned = EB.HasLearned()
	local tradeDue = learned and EB.due.trade and o.trade and inTrade or false
	local yellDue = learned and EB.due.yell and o.yell or false
	if not learned then
		postBtn:SetText("Open Enchanting")
		yellBtn:SetText(o.trade and "once first" or "Open Enchanting")
	else
		postBtn:SetText(tradeDue and "|cff00ff00Trade ad|r" or "Trade ad")
		yellBtn:SetText(yellDue and "|cff00ff00Yell|r" or "Yell")
	end
	EB.LayoutAdButtons(postBtn, yellBtn, 4, "TOPLEFT", 64, -26)
	postBtn:SetEnabled(inTrade)   -- no Trade ads outside a city
	postBtn.glow:SetShown(tradeDue)
	yellBtn.glow:SetShown(yellDue)

	-- Top 3
	local ranked = EB.Ranked(false)
	local shownAds = o.adCount
	for i = 1, EB.AD_COUNT do
		local e = i <= shownAds and ranked[i]
		if e then
			local s = e.score > 0.01 and ("|cff999999(%.1f)|r"):format(e.score) or "|cff999999(filler)|r"
			topLines[i]:SetText(("%d. %s %s"):format(i, shortName(e.id), s))
		else
			topLines[i]:SetText((i == 1 and not ranked[1]) and "|cff999999open your Enchanting window|r" or "")
		end
	end

	-- Customers
	local n = 0
	for i, r in ipairs(rows) do
		local s = EB.suggestions[i]
		if s then
			n = i
			r.name, r.ids, r.full = s.name, s.ids, s.text
			local what = #s.ids > 0 and shortName(s.ids[1]) or "enchanter"
			local who = s.name:match("^[^-]+") or s.name
			local tag = s.source == "whisper" and "|cffff80ff" or "|cffffd100"
			r.text:SetText(tag .. who .. "|r: " .. what)
			r:Show()
		else
			r:Hide()
		end
	end
	frame.leadHeader:SetText(n > 0 and "Customers:" or "Customers: |cff999999none yet|r")
	frame.leadHeader:ClearAllPoints()
	frame.leadHeader:SetPoint("TOPLEFT", topLines[math.max(1, shownAds)], "BOTTOMLEFT", -6, -8)
	frame:SetHeight(HEAD + 8 + 16 + shownAds * 14 + 8 + 16 + math.max(n, 0) * (ROW + 2) + 16)
end

function EB.ApplyWindowSettings()
	if frame then frame:SetScale(EB.db.opts.scale or 1) EB.RefreshUI() end
end

function EB.ResetWindowPosition()
	EB.db.ui.point = nil
	if not frame or EB.IsDocked(frame) then return end   -- attached: it goes there when Enchanting closes
	if EB.ForgetHome then EB.ForgetHome(frame) end
	EB.PlaceAtHome(frame)
end

-- Opens with your Enchanting window and closes with it again (only if it was closed before).
function EB.ShowWithEnchanting()
	if not EB.enabled or not EB.db.opts.openWithEnchanting then return end
	if not frame then EB.CreateUI() end
	if not frame:IsShown() then
		frame:Show()
		EB.autoShown = true
		EB.RefreshUI()
	end
end

function EB.HideWithEnchanting()
	if EB.autoShown and frame and frame:IsShown() then frame:Hide() end
	EB.autoShown = false
end

-- ---------------------------------------------------------------------------
-- Attached to the Enchanting window: below it, or above it when there's more room there. Being anchored to it,
-- it follows wherever that window goes. Only while Enchanting itself is showing: the overview tab and
-- other professions share the same WoW window, and there it goes back to its own spot (or away, if it only came
-- along with Enchanting).
-- ---------------------------------------------------------------------------
local GAP = 6
local dock = { on = false }   -- side = where it hangs now; key = the anchor in use; lost = when Enchanting went missing

function EB.IsDocked(f) return dock.on and f ~= nil and f == frame end

-- WoW's window while your Enchanting is what it shows. Otherwise nil, and true when that's certain
-- (closed, or the overview tab); while it loads, the game may not say for a moment which profession is open.
function EB.EnchantingWindow()
	local p = ProfessionsFrame
	if not p or not p:IsShown() then return nil, true end
	if type(p.BookPage) == "table" and p.BookPage:IsShown() then return nil, true end
	if EB.IsEnchantingOpen() then return p end
	return nil, false
end

-- which side has room; r = the window with its tabs, all in screen units. others() = WoW's other open windows:
-- below or above, whichever they cover less, or beside it when they cover both. They open right beside Enchanting, so
-- next to it only counts when none of them is there.
function EB.DockSide(r, w, h, screen, current, others)
	local room = {
		below = r[2] - screen[2] - h, above = screen[4] - r[4] - h,
		right = screen[3] - r[3] - w, left = r[1] - screen[1] - w,
	}
	local open = others and others() or {}
	-- how much of the small window another WoW window would share there (a touching corner doesn't count)
	local function covered(side)
		local b = side == "below" and r[2] - h or r[4]
		local sum = 0
		for _, o in ipairs(open) do sum = sum + EB.Overlap({ r[1], b, r[1] + w, b + h }, o) end
		return sum > w * h * 0.1 and sum or 0
	end
	local first, second = "below", "above"
	if current == "above" then first, second = second, first end   -- don't hop around without a reason
	local best
	for _, side in ipairs({ first, second }) do
		if room[side] >= 0 and (not best or covered(side) < covered(best)) then best = side end
	end
	if best and covered(best) == 0 then return best end
	for _, side in ipairs({ "right", "left" }) do
		local a = side == "right" and r[3] or r[1] - w
		local free = room[side] >= 0
		for _, o in ipairs(open) do
			if EB.Overlap({ a, r[4] - h, a + w, r[4] }, o) > 0 then free = false end
		end
		if free then return side end
	end
	if best then return best end
	return room.above > room.below and "above" or "below"   -- no room anywhere: the edge of the screen holds it
end

local function placeDocked(win)
	local screen, p = EB.RectOf(UIParent), EB.RectOf(win)
	if not (screen and p) then return end
	local r, s = EB.WithTabs(win, p), frame:GetEffectiveScale()
	local gap = GAP * s
	local side = EB.DockSide(r, frame:GetWidth() * s + gap, frame:GetHeight() * s + gap, screen, dock.side,
		EB.db.opts.moveAside and function() return EB.OtherWindows(win) end or nil)
	local a, b, x, y
	if side == "below" then a, b, x, y = "TOPLEFT", "BOTTOMLEFT", 0, r[2] - p[2] - gap
	elseif side == "above" then a, b, x, y = "BOTTOMLEFT", "TOPLEFT", 0, r[4] - p[4] + gap
	elseif side == "right" then a, b, x, y = "TOPLEFT", "TOPRIGHT", r[3] - p[3] + gap, 0
	else a, b, x, y = "TOPRIGHT", "TOPLEFT", r[1] - p[1] - gap, 0 end
	x, y = math.floor(x / s + 0.5), math.floor(y / s + 0.5)
	local key = ("%s %d %d"):format(side, x, y)
	if not dock.on then
		frame:StopMovingOrSizing()   -- in case you were just dragging it
		EB.SettleHere(frame)
		dock.on = true
	end
	if key ~= dock.key then
		dock.side, dock.key = side, key
		frame:ClearAllPoints()
		frame:SetPoint(a, win, b, x, y)
	end
end

local function undock()
	if not dock.on then return end
	dock.on, dock.side, dock.key = false, nil, nil
	EB.PlaceAtHome(frame)
	EB.SettleHere(frame, frame:IsShown())   -- still open: step aside if a WoW window is in its spot
end

-- runs all the time (EB.MoverStep) and on the profession window's own events
function EB.DockStep()
	if not EB.enabled then return end
	local win, certain = EB.EnchantingWindow()
	if win and EB.db.opts.openWithEnchanting and not EB.IsGuest() then
		dock.lost = nil
		if not frame then EB.CreateUI() end
		placeDocked(win)
		if not dock.open then   -- once per visit, so closing it with the X keeps it closed
			dock.open = true
			EB.ShowWithEnchanting()
		end
	elseif dock.open then
		if not (certain or win) then
			dock.lost = dock.lost or GetTime()
			if GetTime() - dock.lost < 0.3 then return end
		end
		dock.open, dock.lost = false, nil
		EB.HideWithEnchanting()
		undock()
	end
end

function EB.ToggleUI()
	if not EB.enabled then return end
	if EB.IsGuest() then EB.Print(EB.GUEST_NO_ADS) return end   -- the small window is only ads and customers
	EB.autoShown = false
	if not frame then EB.CreateUI() end
	if frame:IsShown() then
		frame:Hide()
		EB.db.ui.hidden = true
	else
		frame:Show()
		EB.db.ui.hidden = false
		EB.RefreshUI()
	end
end

-- ---------------------------------------------------------------------------
-- /eb
-- ---------------------------------------------------------------------------

local function onoff(v) return v and "|cff00ff00on|r" or "|cffff4040off|r" end

local function help()
	local o = EB.db.opts
	EB.Print("commands:")
	print("  /eb  - Enchanter Kit window   /eb mini - small window   /eb customers, ads, demand, missing or options - open that tab")
	print("  /eb customer <name> - a customer's window: your whispers, and their enchants to click when they trade you")
	print("  /eb chat - enchanters' chat room   /eb chat <message> - say something there   /eb net - sharing status")
	print("  /eb post - post whichever ad is due   /eb shout - yell the ad   /eb post trade - Trade ad")
	print(("  /eb trade on|off|<min> <max>  (%s, every %d-%d min)"):format(onoff(o.trade), o.tradeMin, o.tradeMax))
	print(("  /eb yell on|off|<min> <max>   (%s, every %d-%d min)"):format(onoff(o.yell), o.yellMin, o.yellMax))
	print(("  /eb reply on|off  - answer whispers (%s)"):format(onoff(o.reply)))
	print(("  /eb autoinvite on|off - invite whisperers asking for enchants you have (%s)"):format(onoff(o.autoInvite)))
	print(("  /eb offer on|off  - auto-whisper Trade requesters (%s)"):format(onoff(o.offer)))
	print(("  /eb delay <seconds> - wait before answering whispers (%.1fs)"):format(o.replyDelay))
	print("  /eb top - most asked-for    /eb reset - forget popularity    /eb link - check the book link")
	print("  /eb test <message> - what would I answer to this whisper?")
end

-- /eb guest: chat room and sharing for a character without Enchanting; the same again turns it off
function EB.ToggleGuest()
	if EB.CharHasEnchanting() then
		EB.CheckEnchanting()
		EB.Print("This character has Enchanting, so everything is on already.")
		return
	end
	if not EB.db.guest then
		EB.db.guest = true
		EB.CheckEnchanting()
		EB.Print("Guest mode is on for this character: the chat room and sharing work, ads and customers need Enchanting. /eb guest turns it off.")
		EB.OpenHub("room")
	else
		EB.LeaveGuest()
		EB.Print("Guest mode is off.")
	end
end

-- /eb photos: screenshots of every screen for the addon's page, with made-up customers so nobody real is in them.
-- Opens each tab in turn and presses the game's own screenshot (they land in the game's Screenshots folder), then
-- puts everything back as it was.
function EB.TakePhotos()
	if not EB.enabled or EB.IsGuest() or EB.photoRun then return end
	if InCombatLockdown and InCombatLockdown() then EB.Print("Not in combat.") return end
	if not Screenshot then EB.Print("This game version has no screenshot command for addons.") return end
	local ids = {}
	for id in pairs(EB.db.recipes) do if EB.Has(id) and EB.AdBonus and EB.AdBonus(id) then ids[#ids + 1] = id end end
	table.sort(ids, function(x, y) return (EB.DemandOf and EB.DemandOf(x) or 0) > (EB.DemandOf and EB.DemandOf(y) or 0) or x < y end)
	if #ids < 3 then EB.Print("Open your Enchanting window once first, so I know your enchants.") return end
	local zone = (GetRealZoneText and GetRealZoneText()) or "Ironforge"
	local now, clock = GetTime(), date and date("%H:%M") or ""
	local keep = { EB.suggestions, EB.wants, EB.chatLog }
	local function want(name, list, source, text, place, extra)
		local w = { name = name, ids = list, t = now, text = text, source = source, place = place }
		for k, v in pairs(extra or {}) do w[k] = v end
		return w
	end
	local a = want("Thalia Dawnmere", { ids[1], ids[2] }, "whisper", "hi, can you do " .. EB.Name(ids[1]):lower() .. "? i have the mats", nil, { zone = zone, zoneAt = now, offered = now })
	local b = want("Borin Ironhand", { ids[3] }, "trade", "LF enchanter for " .. EB.Name(ids[3]):lower() .. ", tipping", { how = "trade", channel = "Trade", t = now })
	local c = want("Mirael", { ids[4] or ids[1] }, "trade", "anyone got " .. EB.Name(ids[4] or ids[1]):lower() .. "?", { how = "say", zone = zone, t = now })
	local d = want("Old Garrik", { ids[5] or ids[2] }, "trade", "", { how = "zone", zone = zone, channel = "General", t = now - 900 })
	d.t = now - 900
	EB.wants = { [EB.CustomerKey(a.name)] = a, [EB.CustomerKey(b.name)] = b, [EB.CustomerKey(c.name)] = c, [EB.CustomerKey(d.name)] = d }
	EB.suggestions = {
		{ name = a.name, ids = a.ids, source = "whisper", text = a.text, t = now - 20 },
		{ name = b.name, ids = b.ids, source = "trade", text = b.text, t = now - 45 },
		{ name = c.name, ids = c.ids, source = "trade", text = c.text, t = now - 70 },
	}
	EB.chatLog = {
		{ t = now - 40, clock = clock, dir = "in", who = a.name, text = a.text },
		{ t = now - 35, clock = clock, dir = "out", who = a.name, text = "Hi! Yes I can. Want an invite? Bring your mats." },
		{ t = now - 20, clock = clock, dir = "in", who = a.name, text = "yes please, on my way" },
	}
	if EB.who then for i = #EB.who.queue, 1, -1 do EB.who.queue[i] = nil end end
	EB.photoRun = true
	local steps = {
		function() EB.OpenHub("customers") if EB.SelectCustomer then EB.SelectCustomer(a.name) end EB.RefreshHub() end,
		function() EB.OpenHub("ads") end,
		function() EB.OpenHub("demand") end,
		function()
			EB.OpenHub("where")
			local pick
			for id, src in pairs(EB.SOURCES or {}) do
				if src.k == "vendor" and src.rep and not EB.Knows(id) and (not pick or id < pick) then pick = id end
			end
			if pick and EB.SelectMissing then EB.SelectMissing(pick) end
		end,
		function() EB.OpenHub("options") end,
		function() EB.HideHub() if EB.OpenCustomer then EB.OpenCustomer(a.name) end end,
		function()
			if EB.CloseCustomer then EB.CloseCustomer() end
			if not frame then EB.CreateUI() end
			frame:Show()
			EB.RefreshUI()
		end,
	}
	local i = 0
	local function nextStep()
		i = i + 1
		local step = steps[i]
		if not step then
			EB.suggestions, EB.wants, EB.chatLog = keep[1], keep[2], keep[3]
			EB.photoRun = nil
			if EB.who then for q = #EB.who.queue, 1, -1 do EB.who.queue[q] = nil end end
			EB.RefreshUI()
			if EB.RefreshHub then EB.RefreshHub() end
			EB.Print(("%d pictures taken. They're in the game's Screenshots folder."):format(#steps))
			return
		end
		pcall(step)
		C_Timer.After(1.2, function()
			pcall(Screenshot)
			C_Timer.After(0.8, nextStep)
		end)
	end
	EB.Print("Taking pictures of each screen: hands off for about 15 seconds.")
	nextStep()
end

SLASH_ENCHANTBROKER1 = "/eb"
SLASH_ENCHANTBROKER2 = "/enchantbroker"
SLASH_ENCHANTBROKER3 = "/enchanterkit"
SlashCmdList.ENCHANTBROKER = function(msg)
	local cmd, rest = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
	cmd = cmd:lower()
	local o = EB.db.opts
	if cmd == "guest" then return EB.ToggleGuest() end
	if not EB.enabled and not EB.CheckEnchanting() then
		EB.Print(EB.NO_ENCHANTING)
		return
	end
	if cmd == "" then
		EB.ToggleHub()
	elseif cmd == "windows" then
		EB.ListWindows()
	elseif cmd == "mini" or cmd == "small" then
		EB.ToggleUI()
	elseif cmd == "customers" or cmd == "ads" or cmd == "demand" then
		EB.OpenHub(cmd)
	elseif cmd == "chat" or cmd == "room" then
		if rest ~= "" then EB.SayInRoom(rest) else EB.OpenHub("room") end
	elseif cmd == "photos" then
		EB.TakePhotos()
	elseif cmd == "customer" then
		-- /eb customer Name, or whoever you're trading with or have targeted
		local who = rest ~= "" and rest or (EB.deal and EB.deal.trade and EB.TradePartner()) or nil
		if not who and UnitIsPlayer and UnitIsPlayer("target") and GetUnitName then
			local ok, n = pcall(GetUnitName, "target", true)
			if ok and type(n) == "string" and not (issecretvalue and issecretvalue(n)) then who = n end
		end
		if who then EB.OpenCustomer(who) else EB.Print("Whose window? Type /eb customer Name, or target them first.") end
	elseif cmd == "net" then
		EB.PrintNet()
	elseif cmd == "post" then
		EB.Post((rest == "trade" or rest == "yell") and rest or nil)
	elseif cmd == "link" then
		local w, whyW = EB.BookLinkFromWindow()
		local s, whyS = EB.BookLinkFromSpellbook()
		EB.Print("Enchanting book link:")
		print("  from the Enchanting window: " .. (w or ("|cffff8040none|r (" .. tostring(whyW) .. ")")))
		print("  from your spellbook: " .. (s or ("|cffff8040none|r (" .. tostring(whyS) .. ")")))
		EB.FindBookLink()
		print("  saved for ads: " .. (EB.db.bookLink or "|cffff8040none|r"))
		if EB.db.bookLink then
			print("  Trade ad preview: " .. (EB.BuildAd("trade") or "?"))
			print("  Yell ad preview: " .. (EB.BuildAd("yell") or "?"))
		end
	elseif cmd == "shout" then
		EB.Post("yell")
	elseif cmd == "missing" or cmd == "where" or cmd == "learn" then
		EB.ToggleMissing()
	elseif cmd == "options" or cmd == "config" or cmd == "opt" or cmd == "settings" then
		EB.ToggleOptions()
	elseif cmd == "delay" then
		local d = tonumber(rest)
		if d then
			o.replyDelay = math.max(0, math.min(10, d))
			if EB.RefreshOptions then EB.RefreshOptions() end
			EB.Print(("Answers to whispers wait %.1f seconds."):format(o.replyDelay))
		else
			help()
		end
	elseif cmd == "trade" or cmd == "yell" then
		local a, b = rest:match("^(%d+)%s+(%d+)$")
		if a then
			a, b = tonumber(a), tonumber(b)
			if a < 1 then a = 1 end
			if b < a then b = a end
			o[cmd .. "Min"], o[cmd .. "Max"] = a, b
			EB.Schedule(cmd)
			EB.Print(("%s ads every %d-%d minutes."):format(cmd, a, b))
		elseif rest == "on" or rest == "off" then
			o[cmd] = rest == "on"
			EB.Print(cmd .. " ads " .. onoff(o[cmd]))
			if EB.RefreshOptions then EB.RefreshOptions() end
		else
			help()
		end
	elseif cmd == "reply" or cmd == "offer" or cmd == "autoinvite" then
		local key = cmd == "autoinvite" and "autoInvite" or cmd
		if rest == "on" or rest == "off" then o[key] = rest == "on" else o[key] = not o[key] end
		EB.Print(cmd .. " " .. onoff(o[key]))
		if EB.RefreshOptions then EB.RefreshOptions() end
	elseif cmd == "top" then
		local ranked = EB.Ranked(true)
		if #ranked > 0 then EB.Print("Most asked-for (yours):") end
		for i, e in ipairs(ranked) do
			if i > math.max(10, o.maxFavorites) then break end
			print(("  %d. %s  %.1f%s"):format(i, EB.Name(e.id), e.score, i <= o.adCount and "  |cff00ff00[ad]|r" or ""))
		end
		local missing = {}
		for id, r in pairs(EB.db.recipes) do
			if not EB.Has(id) and EB.Score(id) > 0.5 then missing[#missing + 1] = { id = id, s = EB.Score(id) } end
		end
		table.sort(missing, function(a, b) return a.s > b.s end)
		if #ranked == 0 and #missing == 0 then EB.Print("No requests seen yet.") end
		if #missing > 0 then
			print("  Asked for but you don't know:")
			for i = 1, math.min(5, #missing) do print(("    %s  %.1f"):format(EB.Name(missing[i].id), missing[i].s)) end
		end
	elseif cmd == "reset" then
		StaticPopup_Show("ENCHANTBROKER_RESET_POP")   -- asks first, like the button
	elseif cmd == "test" then
		local reply = EB.AnswerFor(rest)
		local ids = EB.MatchEnchants(rest)
		local names = {}
		for _, id in ipairs(ids) do names[#names + 1] = EB.Name(id) end
		EB.Print("matched: " .. (#names > 0 and table.concat(names, ", ") or "nothing"))
		EB.Print("reply: " .. (reply or "(no reply)"))
	else
		help()
	end
end
