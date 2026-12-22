-- Enchanter Kit: when someone asks for an enchant, pop the Enchanting window open on that recipe for a few
-- seconds, then fade it out and close it - unless you pin it (the pin on the window) or keep the mouse on it.
-- It never touches an Enchanting window you opened yourself, and stays shut in combat.
local ADDON, EB = ...

local FADE = 1.5          -- seconds of fading at the end
local ENCHANTING = 333

local owned = false       -- we opened the window that's showing now
local pinned = false
local openedAt = 0
local hooked = false
local pin, banner, driver

local function frameShown()
	return ProfessionsFrame and ProfessionsFrame:IsShown()
end

local function restore()
	if ProfessionsFrame then ProfessionsFrame:SetAlpha(1) end
	if banner then banner:Hide() end
	if driver then driver:Hide() end
end

local function release()
	owned, pinned = false, false
	restore()
end

local function closeIt()
	release()
	if frameShown() then
		if HideUIPanel then pcall(HideUIPanel, ProfessionsFrame) else ProfessionsFrame:Hide() end
	end
end

local function updatePin()
	if not pin then return end
	pin:SetText(pinned and "|cff00ff00Pinned|r" or "Pin")
end

local function build()
	if hooked or not ProfessionsFrame then return end
	hooked = true

	-- pin: keeps the window open; shows only while the window is one we popped open
	pin = CreateFrame("Button", "EnchantBrokerPinButton", ProfessionsFrame, "UIPanelButtonTemplate")
	pin:SetSize(64, 22)
	pin:SetFrameStrata("HIGH")
	pin:SetScript("OnClick", function()
		pinned = not pinned
		openedAt = GetTime()
		ProfessionsFrame:SetAlpha(1)
		updatePin()
		if PlaySound and SOUNDKIT then PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or 856) end
	end)
	pin:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:AddLine(pinned and "Pinned" or "Pin open")
		GameTooltip:AddLine(pinned and "Click to let it fade again." or
			("Keeps the window open. Otherwise it fades after %d seconds."):format(EB.db.opts.popSeconds), 1, 1, 1, true)
		GameTooltip:Show()
	end)
	pin:SetScript("OnLeave", GameTooltip_Hide)

	-- who asked, across the top of the window
	banner = CreateFrame("Frame", nil, ProfessionsFrame, "BackdropTemplate")
	banner:SetSize(420, 24)
	banner:SetPoint("BOTTOM", ProfessionsFrame, "TOP", 0, 2)
	banner:SetFrameStrata("HIGH")
	if banner.SetBackdrop then
		banner:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			edgeSize = 10, insets = { left = 2, right = 2, top = 2, bottom = 2 } })
		banner:SetBackdropColor(0.08, 0.03, 0.14, 0.95)
		banner:SetBackdropBorderColor(0.64, 0.21, 0.93, 1)
	end
	banner.text = banner:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	banner.text:SetPoint("LEFT", 12, 0)
	banner:Hide()
	pin:SetParent(banner)
	pin:SetPoint("RIGHT", banner, "RIGHT", -3, 0)

	ProfessionsFrame:HookScript("OnHide", function() if owned and GetTime() - openedAt > 0.5 then release() end end)

	-- the countdown, fade and close
	driver = CreateFrame("Frame")
	driver:Hide()
	local function tick()
		if not owned then release() return end
		-- the window shows a moment after we ask for it (once the recipe list arrives)
		if not frameShown() then
			if GetTime() - openedAt > 4 then release() end
			return
		end
		if pinned then ProfessionsFrame:SetAlpha(1) return end
		-- mouse on the window (or typing in it) holds the fade off
		if ProfessionsFrame:IsMouseOver() or (banner and banner:IsMouseOver()) then
			openedAt = GetTime()
			ProfessionsFrame:SetAlpha(1)
			return
		end
		local left = EB.db.opts.popSeconds - (GetTime() - openedAt)
		if left <= 0 then
			closeIt()
		elseif left < FADE then
			ProfessionsFrame:SetAlpha(math.max(0.05, left / FADE))
		else
			ProfessionsFrame:SetAlpha(1)
		end
	end
	driver:SetScript("OnUpdate", tick)
	EB._PopTick = tick   -- (tests)
end

-- Open Enchanting on the first of ids (or just the book), with "who wants what" on top.
function EB.PopOpen(name, ids)
	local o = EB.db.opts
	if not o.popOpen then return end
	if InCombatLockdown and InCombatLockdown() then return end
	-- your own window: leave it alone
	if frameShown() and not owned then return end
	if ProfessionsFrame_LoadUI and not ProfessionsFrame_LoadUI() then return end

	local recipeID = ids and ids[1]
	local ok
	if recipeID and C_TradeSkillUI.OpenRecipe then
		ok = pcall(C_TradeSkillUI.OpenRecipe, recipeID)
	end
	if not ok then
		if OpenProfessionUIToSkillLine then
			ok = pcall(OpenProfessionUIToSkillLine, ENCHANTING)
		elseif C_TradeSkillUI.OpenTradeSkill then
			ok = pcall(C_TradeSkillUI.OpenTradeSkill, ENCHANTING)
		end
	end
	if not ok then return end

	build()
	owned = true
	openedAt = GetTime()
	if ProfessionsFrame then ProfessionsFrame:SetAlpha(1) end
	updatePin()
	if banner then
		local who = (name and (name:match("^[^-]+") or name)) or "Someone"
		local what = recipeID and EB.Name(recipeID) or "an enchanter"
		banner.text:SetText(("|cffff80ff%s|r wants |cffffd100%s|r"):format(who, what))
		banner:SetWidth(math.max(260, banner.text:GetStringWidth() + 96))
		banner:Show()
	end
	if driver then driver:Show() end
end

function EB.IsPopOpen() return owned end
function EB.IsPopPinned() return pinned end
