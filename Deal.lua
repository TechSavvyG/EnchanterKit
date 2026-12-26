-- Enchanter Kit: the customer's window. One customer: your whispers with them, a box to answer in, and every
-- enchant they asked for as a button. When they open a trade and put their item in the bottom slot ("will not be
-- traded"), clicking a button casts that enchant on it.
--
-- How the click works (the game decides what an addon may do, so every step has a way out):
--   1. Enchanting not open: the click opens it (a secure spell button, the only way an addon may). Click again.
--   2. The click starts the enchant (C_TradeSkillUI.CraftRecipe, as the Enchanting window's own button does), which
--      leaves the "pick an item" cursor up.
--   3. The same click then presses the trade window's own slot button, through the secure button, never by the addon.
--   If the game refuses 2, you start the enchant in the Enchanting window and click here to press the slot.
--   If it refuses 3, the slot glows and you click the item yourself.
-- The enchant is only real when both of you accept the trade; it's ticked off then.
local ADDON, EB = ...

local W, H = 344, 500
local ROWS = 4
local ENCHANTING = 333
local SLOT = 7   -- the trade slot that isn't traded
local GOLD, GREY, GREEN, RED, ORANGE = "|cffffd100", "|cff999999", "|cff40ff40", "|cffff6060", "|cffff9933"

local win, D = nil, {}
-- name = whose window this is; trade = a trade is open; partner = with whom (when the game says)
-- applied = { id, text } once the enchant shows on their item; closing = that, when both have accepted
local deal = { trade = false }
EB.deal = deal

local function plain(v)
	if type(v) ~= "string" or v == "" or (issecretvalue and issecretvalue(v)) then return nil end
	return v
end
local function short(name) return name and (name:match("^[^-]+") or name) or "" end
local function fighting() return InCombatLockdown and InCombatLockdown() and true or false end

local function say(msg, color)
	deal.msg = msg and ((color or ORANGE) .. msg .. "|r") or nil
	if D.msg then D.msg:SetText(deal.msg or "") end
end

-- ---------------------------------------------------------------------------
-- The trade
-- ---------------------------------------------------------------------------

-- who the open trade is with, or nil when the game won't say
function EB.TradePartner()
	if GetUnitName then
		local ok, v = pcall(GetUnitName, "NPC", true)
		if ok and plain(v) then return v end
	end
	if UnitName then
		local ok, v = pcall(UnitName, "NPC")
		if ok and plain(v) then return v end
	end
	local fs = rawget(_G, "TradeFrameRecipientNameText")
	if type(fs) == "table" and fs.GetText then
		local ok, v = pcall(fs.GetText, fs)
		if ok and plain(v) then return v end
	end
	return deal.asked
end

-- the remembered customer a trade partner is: the same name, or else the same first name (chat shows
-- "First Last", the trade may only say "First"); the most recent one when two share it
function EB.CustomerForPartner(partner)
	if not plain(partner) then return nil end
	local w = EB.WantsOf(partner)
	if w then return w.name end
	-- only when one of the two is a first name alone: "Anna Smith" is never "Anna Jones"
	local pk = EB.CustomerKey(partner)
	local first, single = pk:match("^%S+"), not pk:find("%s")
	local best
	for key, c in pairs(EB.wants) do
		local match = (single and key:match("^%S+") == first) or (not key:find("%s") and key == first)
		if match and EB.WantsOf(c.name) and (not best or c.t > best.t) then best = c end
	end
	return best and best.name or nil
end

-- their item in the not-traded slot: { name, texture, link, enchant = the enchant waiting on it }, or nil
local function slotItem()
	if not (deal.trade and GetTradeTargetItemInfo) then return nil end
	local ok, name, texture, _, _, _, enchant = pcall(GetTradeTargetItemInfo, SLOT)
	if not ok or not plain(name) then return nil end
	local link
	if GetTradeTargetItemLink then
		local ok2, l = pcall(GetTradeTargetItemLink, SLOT)
		if ok2 then link = plain(l) end
	end
	if issecretvalue and issecretvalue(texture) then texture = nil end
	return { name = name, texture = texture, link = link, enchant = plain(enchant) }
end
EB.TradeSlotItem = slotItem

-- ---------------------------------------------------------------------------
-- Mats: what an enchant needs, and what you're short of
-- ---------------------------------------------------------------------------
local recipeMats = {}   -- [recipe] = { { itemID, need }, ... }, read from the game whenever it answers

local function matsOf(id)
	if recipeMats[id] then return recipeMats[id] end
	if not (C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic) then return nil end
	local ok, s = pcall(C_TradeSkillUI.GetRecipeSchematic, id, false)
	if not ok or type(s) ~= "table" or type(s.reagentSlotSchematics) ~= "table" then return nil end
	local list = {}
	for _, slot in ipairs(s.reagentSlotSchematics) do
		local r = type(slot.reagents) == "table" and slot.reagents[1]
		local basic = slot.reagentType == nil or slot.reagentType == 1 or (Enum and Enum.CraftingReagentType and slot.reagentType == Enum.CraftingReagentType.Basic)
		if type(r) == "table" and type(r.itemID) == "number" and basic and slot.required ~= false then
			list[#list + 1] = { r.itemID, tonumber(slot.quantityRequired) or 1 }
		end
	end
	if #list == 0 then return nil end
	recipeMats[id] = list
	return list
end

-- nil = the game didn't say; {} = you have everything; else { "2 Righteous Orb", ... } you're short of
function EB.MatsMissing(id)
	local list = matsOf(id)
	local count = C_Item and C_Item.GetItemCount or GetItemCount
	if not (list and count) then return nil end
	local short = {}
	for _, m in ipairs(list) do
		local ok, have = pcall(count, m[1])
		if not ok or type(have) ~= "number" then return nil end
		if have < m[2] then
			local name = C_Item and C_Item.GetItemNameByID and select(2, pcall(C_Item.GetItemNameByID, m[1]))
			short[#short + 1] = ("%d %s"):format(m[2] - have, plain(name) or "of a reagent")
		end
	end
	return short
end

-- ---------------------------------------------------------------------------
-- The click
-- ---------------------------------------------------------------------------

local function enchantingName()
	local n
	if C_TradeSkillUI and C_TradeSkillUI.GetTradeSkillDisplayName then
		local ok, v = pcall(C_TradeSkillUI.GetTradeSkillDisplayName, ENCHANTING)
		if ok then n = plain(v) end
	end
	if not n and C_Spell and C_Spell.GetSpellName then
		local ok, v = pcall(C_Spell.GetSpellName, 7411)
		if ok then n = plain(v) end
	end
	return n or "Enchanting"
end

local function targeting() return SpellIsTargeting and SpellIsTargeting() and true or false end

local function ready()
	if not EB.IsEnchantingOpen() then return false end
	if C_TradeSkillUI.IsTradeSkillReady then
		local ok, yes = pcall(C_TradeSkillUI.IsTradeSkillReady)
		if ok and yes == false then return false end
	end
	return true
end

local function clear(b)
	if fighting() then return end
	b:SetAttribute("type", nil)
	b:SetAttribute("spell", nil)
	b:SetAttribute("clickbutton", nil)
end

-- before the game handles the click: decide what this click is, and start the enchant
local function preClick(b)
	b.did = nil
	if fighting() then b.did = "combat" return end
	clear(b)
	local id = b.recipeID
	if not id then return end
	local now = GetTime()
	if b.last and now - b.last < 0.4 then b.did = "again" return end   -- (some setups run a click twice)
	b.last = now
	if not deal.trade then b.did = "notrade" return end
	-- never somebody else's item: the trade has to be with this window's customer
	if deal.partner and EB.CustomerForPartner(deal.partner) ~= deal.name then b.did = "other" return end
	local item = slotItem()
	if not item then b.did = "noitem" return end
	local slotButton = rawget(_G, "TradeRecipientItem7ItemButton")

	-- you started the enchant yourself in the Enchanting window: this click only presses the slot
	-- (also when this same enchant's cursor is still up from the click before)
	if targeting() and (deal.assist or (deal.pending and deal.pending.id == id)) then
		if slotButton then
			b:SetAttribute("type", "click")
			b:SetAttribute("clickbutton", slotButton)
		end
		deal.pending = { id = id, t = now, who = deal.name }
		b.did = "cast"
		return
	end
	if not ready() then
		b:SetAttribute("type", "spell")
		b:SetAttribute("spell", enchantingName())
		b.did = "open"
		return
	end
	if deal.assist then
		-- the game won't let the addon start it: show the recipe, you press Enchant
		if C_TradeSkillUI.OpenRecipe then pcall(C_TradeSkillUI.OpenRecipe, id) end
		deal.pending = { id = id, t = now - 10, who = deal.name }   -- (which enchant you meant, should you click their item yourself)
		b.did = "assist"
		return
	end
	if targeting() and SpellStopTargeting then SpellStopTargeting() end   -- some other spell's cursor
	deal.pending = { id = id, t = now, who = deal.name }
	deal.error = nil
	local ok, err = pcall(C_TradeSkillUI.CraftRecipe, id, 1)
	if not ok then
		deal.pending = nil
		b.did = "refused"
		b.err = tostring(err)
		return
	end
	if targeting() then
		if slotButton then
			b:SetAttribute("type", "click")
			b:SetAttribute("clickbutton", slotButton)
		end
		b.did = "cast"
	else
		b.did = "nocursor"
	end
end

local SLOT_HINT = "It goes in the bottom slot of the trade window (\"Will not be traded\")."

local function postClick(b)
	clear(b)
	local did = b.did
	if did == "combat" then say("Not while you're in combat.")
	elseif did == "notrade" then say("They haven't opened a trade with you yet.")
	elseif did == "other" then say("This trade is with someone else.")
	elseif did == "noitem" then say("Waiting for their item. " .. SLOT_HINT)
	elseif did == "open" then say("Opening Enchanting. Click the enchant again.")
	elseif did == "assist" then say("Press Enchant in your Enchanting window, then click here again (or click their item).")
	elseif did == "refused" then
		say("The game wouldn't start the enchant. Start it in your Enchanting window, then click here.")
		deal.assist = true
		EB.Print("The game refused the enchant: " .. (b.err or "?"))
	elseif did == "nocursor" then
		-- reagents missing, no rod...: the game says why in red; give it a moment, then say what we know
		C_Timer.After(0.3, function()
			if deal.pending and not deal.applied and not targeting() then
				say(deal.error and ("The enchant didn't start: " .. deal.error) or "The enchant didn't start. Check your mats and rod.")
				deal.pending = nil
				EB.RefreshDeal()
			end
		end)
	elseif did == "cast" then
		if targeting() then
			deal.glow = true
			say("Now click their item in the trade window.")
		else
			say("Enchanting...", GREY)
		end
	end
	EB.RefreshDeal()
end

EB._DealPreClick, EB._DealPostClick = preClick, postClick   -- (tests)

-- ---------------------------------------------------------------------------
-- The window
-- ---------------------------------------------------------------------------

local function button(parent, label, w, h, onClick, tipText)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(w, h or 22)
	b:SetText(label)
	b:SetScript("OnClick", onClick)
	if tipText then
		b:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:AddLine(label)
			GameTooltip:AddLine(tipText, 1, 1, 1, true)
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", GameTooltip_Hide)
	end
	return b
end

local function pickEnchant(self)
	if not (deal.name and MenuUtil and MenuUtil.CreateContextMenu) then return end
	local groups = EB.EnchantsBySlot()
	if #groups == 0 then say("Open your Enchanting window once first, so I know your enchants.") return end
	MenuUtil.CreateContextMenu(self, function(_, root)
		root:CreateTitle("Add an enchant")
		for _, g in ipairs(groups) do
			local sub = root:CreateButton(g.slot)
			sub:SetScrollMode(360)
			for _, e in ipairs(g) do
				sub:CreateButton(e.name, function()
					EB.NoteWant(deal.name, { e.id }, "you")
					EB.RefreshDeal()
					if EB.RefreshHub then EB.RefreshHub() end
				end)
			end
		end
	end)
end

local function sendWhisper(box)
	local msg = box:GetText()
	if deal.name and plain(msg) and msg:match("%S") then
		EB.Whisper(deal.name, msg:sub(1, 255))
		box:SetText("")
	end
	box:ClearFocus()
end

local function build()
	win = CreateFrame("Frame", "EnchantBrokerCustomer", UIParent, "ButtonFrameTemplate")
	win:SetSize(W, H)
	win:SetFrameStrata("HIGH")   -- (as the main window, so it isn't hidden behind it)
	win:SetToplevel(true)
	win:SetClampedToScreen(true)
	win:SetMovable(true)
	win:EnableMouse(true)
	win:RegisterForDrag("LeftButton")
	-- the enchant buttons are secure, so the game won't let this window be moved in combat
	win:SetScript("OnDragStart", function(self) if not fighting() then self:StartMoving() end end)
	win:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local p, _, rp, x, y = self:GetPoint()
		EB.db.ui.dealPos = { p, rp, x, y }
	end)
	local pos = EB.db.ui.dealPos
	-- first time: just right of where the game puts its trade window
	if pos then win:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else win:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 372, -116) end
	if win.SetTitle then win:SetTitle("Customer") end
	if type(win.Inset) == "table" then
		win.Inset:ClearAllPoints()
		win.Inset:SetPoint("TOPLEFT", 4, -60)
		win.Inset:SetPoint("BOTTOMRIGHT", -6, 4)
	end
	if type(win.CloseButton) ~= "table" then
		local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
		close:SetPoint("TOPRIGHT", -4, -4)
	end
	-- Escape closes it. Not the window itself in the game's list: with secure buttons inside, the game
	-- couldn't hide it in combat and Escape would do nothing at all. A plain stand-in takes the key.
	local esc = CreateFrame("Frame", "EnchantBrokerCustomerEsc", UIParent)
	EB.ClosesWithWindows(esc)
	esc:SetScript("OnHide", function() if win:IsShown() and not fighting() then win:Hide() end end)
	win:SetScript("OnHide", function() esc:Hide() end)
	esc:Hide()
	D.esc = esc

	D.name = win:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	D.name:SetPoint("TOPLEFT", 66, -27)
	D.name:SetWidth(W - 100)
	D.name:SetJustifyH("LEFT")
	D.name:SetWordWrap(false)
	D.sub = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	D.sub:SetPoint("TOPLEFT", 66, -44)
	D.sub:SetWidth(W - 80)
	D.sub:SetJustifyH("LEFT")
	D.sub:SetWordWrap(false)

	-- the trade: their item, or what we're waiting for
	D.itemIcon = win:CreateTexture(nil, "ARTWORK")
	D.itemIcon:SetSize(30, 30)
	D.itemIcon:SetPoint("TOPLEFT", 14, -70)
	D.item = win:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	D.item:SetPoint("TOPLEFT", 52, -70)
	D.item:SetWidth(W - 68)
	D.item:SetHeight(30)
	D.item:SetJustifyH("LEFT")
	D.item:SetJustifyV("MIDDLE")
	local line = win:CreateTexture(nil, "ARTWORK")
	line:SetColorTexture(1, 0.82, 0, 0.25)
	line:SetPoint("TOPLEFT", 12, -106)
	line:SetPoint("TOPRIGHT", -14, -106)
	line:SetHeight(1)

	-- their enchants: click to enchant. More than fit: the mouse wheel scrolls the list.
	D.off = 0
	win:EnableMouseWheel(true)
	win:SetScript("OnMouseWheel", function(_, d)
		if fighting() then return end
		D.off = D.off + (d > 0 and -1 or 1)
		EB.RefreshDeal()
	end)
	D.rows = {}
	for i = 1, ROWS do
		local b = CreateFrame("Button", "EnchantBrokerCustomerEnchant" .. i, win, "SecureActionButtonTemplate,UIPanelButtonTemplate")
		b:SetSize(W - 28 - 26 - 48, 24)
		b:RegisterForClicks("AnyUp")
		b:SetAttribute("useOnKeyDown", false)   -- once per click, on release
		b.recipeID, b.did, b.last, b.err = false, false, false, false
		b:SetScript("PreClick", preClick)
		b:SetScript("PostClick", postClick)
		b.glow = b:CreateTexture(nil, "OVERLAY")
		b.glow:SetTexture("Interface\\Buttons\\UI-Panel-Button-Glow")
		b.glow:SetBlendMode("ADD")
		b.glow:SetTexCoord(0, 0.75, 0, 0.609375)
		b.glow:SetPoint("TOPLEFT", -10, 7)
		b.glow:SetPoint("BOTTOMRIGHT", 10, -7)
		b.glow:Hide()
		b:HookScript("OnEnter", function(self)
			if not self.recipeID then return end
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:AddLine(EB.Name(self.recipeID))
			local rec = EB.db.recipes[self.recipeID]
			if rec and rec.effectText then GameTooltip:AddLine(rec.effectText, 1, 1, 1, true) end
			local mats = EB.MatsText(self.recipeID)
			if mats then GameTooltip:AddLine("Mats: " .. mats, 0.8, 0.8, 0.8, true) end
			GameTooltip:AddLine("Click when their item is in the trade window's bottom slot.", 0.4, 1, 0.4, true)
			GameTooltip:Show()
		end)
		b:HookScript("OnLeave", GameTooltip_Hide)
		local r = { go = b }
		r.drop = CreateFrame("Button", nil, win, "UIPanelCloseButton")
		r.drop:SetSize(22, 22)
		r.drop:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:AddLine("Not this one")
			GameTooltip:AddLine("Takes this enchant off their list (done, or they changed their mind).", 1, 1, 1, true)
			GameTooltip:Show()
		end)
		r.drop:SetScript("OnLeave", GameTooltip_Hide)
		r.drop:SetScript("OnClick", function()
			if deal.name and b.recipeID then
				EB.DropWant(deal.name, b.recipeID)
				EB.RefreshDeal()
				if EB.RefreshHub then EB.RefreshHub() end
			end
		end)
		-- whispers them what this one enchant needs
		r.tell = button(win, "Mats", 46, 24, function()
			if deal.name and b.recipeID then EB.TellMats(deal.name, { b.recipeID }) end
		end, "Whispers them the mats to bring for this enchant.")
		r.mats = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		r.mats:SetWidth(W - 36)
		r.mats:SetJustifyH("LEFT")
		r.mats:SetWordWrap(false)
		D.rows[i] = r
	end
	D.none = win:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	D.none:SetWidth(W - 40)
	D.none:SetJustifyH("LEFT")
	D.none:SetText("No enchant picked yet. Use \"Add enchant\" once you know what they want.")
	D.done = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	D.done:SetWidth(W - 36)
	D.done:SetJustifyH("LEFT")
	D.done:SetWordWrap(false)
	D.msg = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	D.msg:SetWidth(W - 32)
	D.msg:SetHeight(36)
	D.msg:SetJustifyH("LEFT")
	D.msg:SetJustifyV("TOP")

	-- your whispers with them
	D.well = CreateFrame("Frame", nil, win)
	local wbg = D.well:CreateTexture(nil, "BACKGROUND")
	wbg:SetAllPoints()
	wbg:SetColorTexture(0, 0, 0, 0.35)
	local log = CreateFrame("ScrollingMessageFrame", nil, D.well)
	log:SetPoint("TOPLEFT", 6, -5)
	log:SetPoint("BOTTOMRIGHT", -6, 5)
	log:SetFontObject(GameFontHighlightSmall)
	log:SetJustifyH("LEFT")
	log:SetFading(false)
	log:SetMaxLines(100)
	log:SetInsertMode("BOTTOM")
	if log.SetSpacing then log:SetSpacing(2) end
	log:SetHyperlinksEnabled(true)
	log:EnableMouseWheel(true)
	log:SetScript("OnMouseWheel", function(self, d) if d > 0 then self:ScrollUp() else self:ScrollDown() end end)
	log:SetScript("OnHyperlinkClick", function(_, link, label, mouse) SetItemRef(link, label, mouse) end)
	D.log = log
	D.logEmpty = D.well:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	D.logEmpty:SetPoint("CENTER")
	D.logEmpty:SetText("Nothing said yet.")

	-- answer them here
	local box = CreateFrame("EditBox", "EnchantBrokerCustomerSay", win, "InputBoxTemplate")
	box:SetAutoFocus(false)
	box:SetSize(W - 28 - 66, 20)
	box:SetPoint("BOTTOMLEFT", 20, 38)
	box:SetMaxLetters(255)
	box:SetScript("OnEnterPressed", sendWhisper)
	box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	D.box = box
	local send = button(win, "Send", 58, 22, function() sendWhisper(box) end, "Whispers them what you typed. Enter does the same.")
	send:SetPoint("LEFT", box, "RIGHT", 6, 0)

	D.invite = button(win, "Invite", 62, 22, function()
		if deal.name then EB.Invite(deal.name) EB.RefreshDeal() end
	end, "Invite them to your group.")
	D.invite:SetPoint("BOTTOMLEFT", 12, 10)
	D.tell = button(win, "Tell mats", 78, 22, function()
		local w = deal.name and EB.WantsOf(deal.name)
		if w then EB.TellMats(w.name, w.ids) end
	end, "Whispers them the mats to bring for each enchant.")
	D.tell:SetPoint("LEFT", D.invite, "RIGHT", 6, 0)
	D.add = button(win, "Add enchant", 96, 22, pickEnchant, "Pick another enchant for them from your book.")
	D.add:SetPoint("LEFT", D.tell, "RIGHT", 6, 0)
	D.where = button(win, "Where?", 58, 22, function()
		if deal.name and EB.WhoNow then EB.WhoNow(deal.name) EB.RefreshDeal() end
	end, "Asks the game where they are (/who). One every 5 seconds, and only on a click of yours.")
	D.where:SetPoint("LEFT", D.add, "RIGHT", 6, 0)

	win:SetScript("OnShow", function() esc:Show() EB.RefreshDeal() end)
	win:Hide()
end

-- a glow on the trade window's slot while the "pick an item" cursor is up and the click is yours to make
local slotGlow
local function showSlotGlow(on)
	local slot = rawget(_G, "TradeRecipientItem7ItemButton")
	if on and not slotGlow and type(slot) == "table" then
		slotGlow = CreateFrame("Frame", nil, UIParent)
		slotGlow:SetFrameStrata("DIALOG")
		slotGlow:SetPoint("TOPLEFT", slot, "TOPLEFT", -12, 12)
		slotGlow:SetPoint("BOTTOMRIGHT", slot, "BOTTOMRIGHT", 12, -12)
		local t = slotGlow:CreateTexture(nil, "OVERLAY")
		t:SetAllPoints()
		t:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
		t:SetBlendMode("ADD")
		t:SetVertexColor(1, 0.82, 0)
	end
	if slotGlow then slotGlow:SetShown(on and true or false) end
end

function EB.RefreshDeal()
	if not win or not win:IsShown() then showSlotGlow(false) return end
	local w = deal.name and EB.WantsOf(deal.name)
	if not w then
		-- forgotten meanwhile (removed in the Customers tab, or a long silence)
		if not fighting() then win:Hide() end
		return
	end
	local name = w.name
	if win.SetTitle then win:SetTitle("Customer - " .. short(name)) end
	if D.portraitFor ~= name then
		D.portraitFor = name
		local class = EB.ClassOf(name)
		local c = class and CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[class]
		local portrait = type(win.PortraitContainer) == "table" and win.PortraitContainer.portrait
		if type(portrait) == "table" and portrait.SetTexture then
			if type(c) == "table" then
				portrait:SetTexture("Interface\\TargetingFrame\\UI-Classes-Circles")
				portrait:SetTexCoord(c[1], c[2], c[3], c[4])
			else
				portrait:SetTexture("Interface\\AddOns\\" .. ADDON .. "\\Crystal.tga")
				portrait:SetTexCoord(0, 1, 0, 1)
			end
		elseif win.SetPortraitToAsset then
			win:SetPortraitToAsset("Interface\\AddOns\\" .. ADDON .. "\\Crystal.tga")
		end
	end
	D.name:SetText(short(name))
	local r, g, b = EB.ClassColorOf(name)
	if r then D.name:SetTextColor(r, g, b) else D.name:SetTextColor(1, 0.82, 0) end
	local inGroup = EB.InMyGroup(name)
	local zone = inGroup and EB.ZoneOfMember(name)
	local where, here = EB.WhereAsked(name)
	D.sub:SetText(inGroup and (GREEN .. "In your group|r" .. (zone and (GREY .. " - now in |r" .. zone) or ""))
		or (w.invited and GetTime() - w.invited < 90) and (GREEN .. "Invited|r" .. GREY .. " - " .. where .. "|r")
		or (here and (GREEN .. where .. "|r") or where))

	-- the trade
	local mine = deal.trade and (not deal.partner or EB.CustomerForPartner(deal.partner) == name)
	local item = mine and slotItem() or nil
	if item then
		D.itemIcon:SetTexture(item.texture or "Interface\\Icons\\INV_Misc_QuestionMark")
		D.itemIcon:SetDesaturated(false)
		D.item:SetText((item.link or item.name) .. (item.enchant and ("\n" .. GREEN .. item.enchant .. "|r") or ("\n" .. GREY .. "not enchanted yet|r")))
	else
		D.itemIcon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
		D.itemIcon:SetDesaturated(true)
		D.item:SetText(mine and ("Trade open. Waiting for their item.\n" .. GREY .. "Bottom slot: \"Will not be traded\"|r")
			or deal.trade and (GREY .. "You're trading with someone else.|r")
			or (GREY .. "No trade yet. When they trade you, their item shows here.|r"))
	end

	-- their enchants
	local y, lock = -114, fighting()
	local glowing = item ~= nil and not item.enchant
	if D.offName ~= name then D.offName, D.off = name, 0 end
	D.off = math.max(0, math.min(D.off, #w.ids - ROWS))
	for i, row in ipairs(D.rows) do
		local id = w.ids[D.off + i]
		local b = row.go
		if id then
			b.recipeID = id
			local bonus = EB.AdBonus and EB.AdBonus(id)
			b:SetText(EB.Name(id) .. (bonus and ("  " .. bonus) or ""))
			if not lock then
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", 12, y)
				b:Show()
			end
			row.drop:ClearAllPoints()
			row.drop:SetPoint("TOPLEFT", W - 40, y - 1)
			row.drop:Show()
			row.tell:ClearAllPoints()
			row.tell:SetPoint("TOPLEFT", W - 88, y)
			row.tell:SetEnabled(EB.MatsText(id) ~= nil)
			row.tell:Show()
			row.mats:ClearAllPoints()
			row.mats:SetPoint("TOPLEFT", 18, y - 27)
			local missing, mats = EB.MatsMissing(id), EB.MatsText(id)
			if missing and #missing > 0 then
				row.mats:SetText(RED .. "You're short: " .. table.concat(missing, ", ") .. "|r")
			elseif missing then
				row.mats:SetText(GREEN .. "You have the mats|r" .. (mats and (GREY .. "  (" .. mats .. ")|r") or ""))
			else
				row.mats:SetText(GREY .. (mats and ("Mats: " .. mats) or "Mats: unknown") .. "|r")
			end
			row.mats:Show()
			b.glow:SetShown(glowing and not (missing and #missing > 0))
			y = y - 40
		else
			b.recipeID = false
			if not lock then b:Hide() end
			row.drop:Hide()
			row.tell:Hide()
			row.mats:Hide()
			b.glow:Hide()
		end
	end
	D.none:SetShown(#w.ids == 0)
	if #w.ids == 0 then
		D.none:ClearAllPoints()
		D.none:SetPoint("TOPLEFT", 16, y - 2)
		y = y - 34
	end
	local extra = #w.ids > ROWS and ("Showing %d-%d of %d - scroll for the rest"):format(D.off + 1, D.off + ROWS, #w.ids) or nil
	local doneNames = {}
	for _, id in ipairs(w.done or {}) do doneNames[#doneNames + 1] = EB.Name(id) end
	local doneText = #doneNames > 0 and (GREEN .. "Done: " .. table.concat(doneNames, ", ") .. "|r") or nil
	D.done:SetText((extra and (GREY .. extra .. "|r") or "") .. (extra and doneText and "   " or "") .. (doneText or ""))
	D.done:ClearAllPoints()
	D.done:SetPoint("TOPLEFT", 18, y)
	if doneText or extra then y = y - 16 end
	D.msg:ClearAllPoints()
	D.msg:SetPoint("TOPLEFT", 16, y - 2)
	D.msg:SetText(deal.msg or "")
	y = y - 42

	D.well:ClearAllPoints()
	D.well:SetPoint("TOPLEFT", 12, y)
	D.well:SetPoint("BOTTOMRIGHT", -14, 66)
	local key = name .. "#" .. #EB.chatLog .. "#" .. (EB.chatLog[#EB.chatLog] and EB.chatLog[#EB.chatLog].t or 0)
	if D.logKey ~= key then
		D.logKey = key
		local n = EB.FillWhispers(D.log, EB.CustomerKey(name))
		D.logEmpty:SetShown(n == 0)
	end
	D.invite:SetEnabled(not inGroup)
	D.where:SetEnabled(not inGroup)
	D.tell:SetEnabled(#w.ids > 0)

	showSlotGlow(deal.glow and mine and targeting())
end

-- Open the window for a customer (anyone: someone not known yet starts with no enchants).
function EB.OpenCustomer(name)
	if not EB.enabled or EB.IsGuest() or not plain(name) then return false end
	if fighting() then
		EB.Print("The customer window can't open in combat.")
		return false
	end
	local w = EB.WantsOf(name) or EB.NoteWant(name, {}, "you")
	if not w then return false end
	if not win then build() end
	if deal.name ~= w.name then
		deal.name = w.name
		D.logKey, D.portraitFor = nil, nil
		say(nil)
	end
	win:Show()
	win:Raise()
	EB.RefreshDeal()
	return true
end

function EB.CloseCustomer()
	if win and win:IsShown() and not fighting() then win:Hide() end
end

-- ---------------------------------------------------------------------------
-- Events
-- ---------------------------------------------------------------------------

-- whose window a trade may bring up by itself: only someone with an enchant still asked for (in chat, or added
-- by you). A window you opened by hand for somebody, or a customer whose enchants are all done, doesn't count.
local function askerFor(partner)
	local who = EB.CustomerForPartner(partner)
	local w = who and EB.WantsOf(who)
	if w and #w.ids > 0 then return who end
end

local function tradeOpened()
	deal.trade = true
	deal.partner = EB.TradePartner()
	deal.applied, deal.closing, deal.pending, deal.glow = nil, nil, nil, false
	local who = askerFor(deal.partner)
	if who then
		say(nil)
		EB.OpenCustomer(who)
	end
	EB.RefreshDeal()
end

-- the trade went through with our enchant on their item: tick it off for the customer it was cast for
local function tick(a)
	local w = a and a.who and EB.WantsOf(a.who)
	if not w then return end
	w.done = w.done or {}
	w.done[#w.done + 1] = a.id
	EB.DropWant(a.who, a.id)
	EB.stats.enchants = (EB.stats.enchants or 0) + 1
	say(("%s is done."):format(EB.Name(a.id)), GREEN)
end

local function tradeClosed()
	local now = GetTime()
	-- done = both accepted, or the game said "Trade complete" (which can come just before or just after)
	local finished = deal.closing or (deal.applied and deal.completeAt and now - deal.completeAt < 2 and deal.applied) or nil
	deal.maybe = (not finished and deal.applied) and { a = deal.applied, t = now } or nil
	deal.trade, deal.partner, deal.asked, deal.completeAt = false, nil, nil, nil
	deal.applied, deal.closing, deal.pending, deal.glow = nil, nil, nil, false
	if finished then tick(finished) elseif deal.msg then say(nil) end
	EB.RefreshDeal()
	if EB.RefreshHub then EB.RefreshHub() end
end

-- their item changed: see whether our enchant is on it now
local function slotChanged()
	local item = slotItem()
	if item and item.enchant and deal.pending then
		deal.applied = { id = deal.pending.id, text = item.enchant, who = deal.pending.who }
		deal.glow = false
		say("Enchant is on. Both of you accept the trade to finish.", GREEN)
	elseif not (item and item.enchant) then
		deal.applied = nil   -- they swapped the item, or took it back
	end
	EB.RefreshDeal()
end

local ev = CreateFrame("Frame")
for _, e in ipairs({ "TRADE_SHOW", "TRADE_CLOSED", "TRADE_REQUEST", "TRADE_REQUEST_CANCEL", "TRADE_UPDATE", "TRADE_TARGET_ITEM_CHANGED",
	"TRADE_ACCEPT_UPDATE", "TRADE_REPLACE_ENCHANT", "UI_ERROR_MESSAGE", "UI_INFO_MESSAGE", "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN",
	"BAG_UPDATE_DELAYED", "GROUP_ROSTER_UPDATE", "PLAYER_REGEN_ENABLED" }) do
	pcall(ev.RegisterEvent, ev, e)
end
local function onEvent(event, a, b)
	if not EB.enabled or not EB.db or EB.IsGuest() then return end
	if event == "TRADE_REQUEST" then
		deal.asked = plain(a)
	elseif event == "TRADE_SHOW" then
		tradeOpened()
	elseif event == "TRADE_CLOSED" or event == "TRADE_REQUEST_CANCEL" then
		if deal.trade or deal.asked then tradeClosed() end
	elseif event == "TRADE_UPDATE" then
		if deal.trade then
			if not deal.partner then
				deal.partner = EB.TradePartner()
				local who = askerFor(deal.partner)
				if who and not (win and win:IsShown()) then EB.OpenCustomer(who) end
			end
			slotChanged()
		end
	elseif event == "TRADE_TARGET_ITEM_CHANGED" then
		if deal.trade and (a == nil or a == SLOT) then slotChanged() end
	elseif event == "TRADE_ACCEPT_UPDATE" then
		deal.closing = (a == 1 and b == 1) and deal.applied or nil
	elseif event == "TRADE_REPLACE_ENCHANT" then
		if deal.pending then say("Their item already has an enchant. Answer the game's question to replace it.") end
	elseif event == "UI_INFO_MESSAGE" then
		local msg = plain(b) or plain(a)
		if msg and ERR_TRADE_COMPLETE and msg == ERR_TRADE_COMPLETE then
			if deal.trade then
				deal.completeAt = GetTime()
			elseif deal.maybe and GetTime() - deal.maybe.t < 2 then
				tick(deal.maybe.a)
				deal.maybe = nil
				EB.RefreshDeal()
				if EB.RefreshHub then EB.RefreshHub() end
			end
		end
	elseif event == "UI_ERROR_MESSAGE" then
		-- the game's own reason, right after a click (missing reagent, no rod...)
		local msg = plain(b) or plain(a)
		if msg and deal.pending and GetTime() - deal.pending.t < 1.5 then
			deal.error = msg
			if not deal.applied and not targeting() then say("The enchant didn't start: " .. msg) end
		end
	elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
		-- the game refused a step of ours: remember it, and from now on you start the enchant yourself
		-- (only for this session, so a one-off refusal doesn't stick for good)
		if deal.pending and GetTime() - deal.pending.t < 1.5 and plain(a) == ADDON and (plain(b) or ""):find("CraftRecipe", 1, true) then
			deal.assist = true
			deal.pending = nil
			say("The game won't let an addon start the enchant. Press Enchant in your Enchanting window, then click here.")
		end
	elseif event == "PLAYER_REGEN_ENABLED" and deal.trade and deal.partner then
		-- a trade opened in combat couldn't bring their window up: do it now
		local who = askerFor(deal.partner)
		if who and not (win and win:IsShown() and deal.name == who) then EB.OpenCustomer(who) end
		EB.RefreshDeal()
	elseif win and win:IsShown() then
		EB.RefreshDeal()   -- bags, group, or combat ended
	end
end
ev:SetScript("OnEvent", function(_, event, a, b)
	local ok, err = pcall(onEvent, event, a, b)
	if not ok and not deal.errorShown then
		deal.errorShown = true
		EB.Print("|cffff6060Error in the customer window (please tell the author):|r " .. tostring(err))
	end
end)
EB._DealEvent = onEvent   -- (tests)
