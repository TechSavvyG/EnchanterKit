-- Enchanter Kit: minimap button. OneForAll's "Collect minimap buttons" picks it up into its bar.
-- Left-click: show/hide the window. Right-click: Trade ad. Middle-click: yell. (Real clicks, so the game allows them.)
local ADDON, EB = ...

local btn

local function placeOnMinimap()
	local angle = math.rad(EB.db.ui.mmAngle or 200)
	local r = (Minimap:GetWidth() / 2) + 10
	btn:ClearAllPoints()
	btn:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * r, math.sin(angle) * r)
end

local function dragUpdate()
	local mx, my = Minimap:GetCenter()
	local cx, cy = GetCursorPosition()
	local s = Minimap:GetEffectiveScale()
	EB.db.ui.mmAngle = math.deg(math.atan2(cy / s - my, cx / s - mx))
	placeOnMinimap()
end

local function showTooltip(self)
	GameTooltip:SetOwner(self, "ANCHOR_LEFT")
	GameTooltip:AddLine("Enchanter Kit")
	local guest = EB.IsGuest()
	local picks = guest and {} or EB.Ranked(false)
	if #picks > 0 then
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine("Advertising:")
		for i = 1, math.min(EB.db.opts.adCount, #picks) do GameTooltip:AddLine("  " .. EB.Name(picks[i].id), 1, 1, 1) end
	end
	if #EB.suggestions > 0 then
		GameTooltip:AddLine(("%d customer(s) waiting"):format(#EB.suggestions), 1, 0.5, 1)
	end
	if (EB.roomUnread or 0) > 0 then
		GameTooltip:AddLine(("%d new chat room message%s"):format(EB.roomUnread, EB.roomUnread == 1 and "" or "s"), 0.5, 0.8, 1)
	end
	GameTooltip:AddLine(" ")
	if guest then
		GameTooltip:AddLine("Left-click: Enchanter Kit (guest)", 0.6, 0.6, 0.6)
	else
		GameTooltip:AddLine("Left-click: Enchanter Kit    Right-click: Trade ad", 0.6, 0.6, 0.6)
		GameTooltip:AddLine("Middle-click: yell", 0.6, 0.6, 0.6)
		GameTooltip:AddLine("Shift-click: mini window", 0.6, 0.6, 0.6)
	end
	GameTooltip:Show()
end

function EB.CreateMinimapButton()
	if btn or not Minimap then return end
	btn = CreateFrame("Button", "EnchantBrokerMinimapButton", Minimap)
	btn:SetSize(31, 31)
	btn:SetFrameStrata("MEDIUM")
	btn:SetFrameLevel(8)
	btn:RegisterForClicks("LeftButtonUp", "RightButtonUp", "MiddleButtonUp")
	btn:RegisterForDrag("LeftButton")
	btn:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

	local bg = btn:CreateTexture(nil, "BACKGROUND")
	bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	bg:SetSize(20, 20)
	bg:SetPoint("TOPLEFT", 7, -5)

	local icon = btn:CreateTexture(nil, "ARTWORK")
	icon:SetTexture("Interface\\AddOns\\" .. ADDON .. "\\CrystalSmall.tga")
	icon:SetSize(17, 17)
	icon:SetPoint("TOPLEFT", 7, -6)
	if btn.CreateMaskTexture then   -- round off the icon's corners
		local mask = btn:CreateMaskTexture()
		mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		mask:SetAllPoints(icon)
		icon:AddMaskTexture(mask)
	end

	local border = btn:CreateTexture(nil, "OVERLAY")
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	border:SetSize(53, 53)
	border:SetPoint("TOPLEFT")

	-- pulses while an ad is ready to post or a customer is waiting
	local glow = btn:CreateTexture(nil, "OVERLAY", nil, 1)
	glow:SetTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")   -- WoW's own round minimap glow
	glow:SetBlendMode("ADD")
	glow:SetAllPoints(btn)
	glow:Hide()
	local pulse = glow:CreateAnimationGroup()
	pulse:SetLooping("BOUNCE")
	local a = pulse:CreateAnimation("Alpha")
	a:SetFromAlpha(1)
	a:SetToAlpha(0.25)
	a:SetDuration(0.6)
	btn.glow, btn.pulse = glow, pulse

	btn:SetScript("OnClick", function(self, mouse)
		if IsShiftKeyDown() then EB.ToggleUI()
		elseif mouse == "MiddleButton" then EB.Post("yell")
		elseif mouse == "RightButton" then EB.Post("trade")
		else EB.ToggleHub() end
		if GameTooltip:IsOwned(self) then showTooltip(self) end
	end)
	btn:SetScript("OnDragStart", function(self) self:SetScript("OnUpdate", dragUpdate) end)
	btn:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
	btn:SetScript("OnEnter", showTooltip)
	btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

	placeOnMinimap()
	-- hidden until we know this character has Enchanting
	btn:Hide()
end

function EB.ApplyMinimapSetting()
	if not btn then return end
	if EB.enabled and EB.db.opts.showMinimap then btn:Show() else btn:Hide() end
end

function EB.RefreshMinimapButton()
	if not btn then return end
	local o = EB.db.opts
	local ready = (EB.due.trade and o.trade and EB.TradeChannel() ~= nil) or (EB.due.yell and o.yell)
	local want = ready or #EB.suggestions > 0
	if want and not btn.glow:IsShown() then
		btn.glow:Show()
		btn.pulse:Play()
	elseif not want and btn.glow:IsShown() then
		btn.pulse:Stop()
		btn.glow:Hide()
	end
end
