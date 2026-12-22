-- Enchanter Kit: the Chat Room tab (Hub.lua builds it into its page; Network.lua does the talking).
local ADDON, EB = ...

local GOLD, GREY = "|cffffd100", "|cff999999"
local page, log, online, input, sendBtn, bookBtn, status, count, empty
local drawn, onlineKey = -1, nil

local function text(parent, font, x, y, w)
	local fs = parent:CreateFontString(nil, "OVERLAY", font)
	fs:SetPoint("TOPLEFT", x, y)
	if w then fs:SetWidth(w) end
	fs:SetJustifyH("LEFT")
	return fs
end

local function heading(label, x, w)
	local fs = text(page, "GameFontNormalLarge", x, -10)
	fs:SetText(label)
	local line = page:CreateTexture(nil, "ARTWORK")
	line:SetColorTexture(1, 0.82, 0, 0.35)
	line:SetSize(w, 1)
	line:SetPoint("TOPLEFT", fs, "BOTTOMLEFT", 0, -3)
end

local function messageFrame(x, w, h, font)
	local m = CreateFrame("ScrollingMessageFrame", nil, page)
	m:SetPoint("TOPLEFT", x, -40)
	m:SetSize(w, h)
	m:SetFontObject(font)
	m:SetJustifyH("LEFT")   -- after the font: setting a font centers the text again
	m:SetFading(false)
	m:SetHyperlinksEnabled(true)
	m:EnableMouseWheel(true)
	m:SetScript("OnMouseWheel", function(self, d) if d > 0 then self:ScrollUp() else self:ScrollDown() end end)
	-- names and links behave as in normal chat: left-click whispers, right-click has Ignore and Report
	m:SetScript("OnHyperlinkClick", function(_, link, label, mouse) SetItemRef(link, label, mouse) end)
	local bg = page:CreateTexture(nil, "BACKGROUND")
	bg:SetPoint("TOPLEFT", m, -4, 4)
	bg:SetPoint("BOTTOMRIGHT", m, 4, -4)
	bg:SetColorTexture(0, 0, 0, 0.3)
	return m
end

local function button(label, w, onClick, tip)
	local b = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
	b:SetSize(w, 22)
	b:SetText(label)
	b:SetScript("OnClick", onClick)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine(label)
		GameTooltip:AddLine(tip, 1, 1, 1, true)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", GameTooltip_Hide)
	return b
end

local function say()
	if EB.SayInRoom(input:GetText()) then input:SetText("") end
end

-- shift-click an item or enchant while typing here: its link goes into this box
local function insertLink(link)
	if input and type(link) == "string" and input:HasFocus() == true then input:Insert(link) end
end

function EB.BuildRoomPage(parent)
	page = parent
	heading("Enchanters' chat room", 12, 560)
	status = text(page, "GameFontHighlightSmall", 226, -15, 346)
	status:SetWordWrap(false)
	log = messageFrame(16, 552, 468, ChatFontNormal or GameFontHighlight)
	log:SetMaxLines(200)
	log:SetInsertMode("BOTTOM")
	empty = text(page, "GameFontDisable", 24, -50, 530)
	empty:SetText("No messages yet. Everyone on your side who runs Enchanter Kit can read and write here.")

	input = CreateFrame("EditBox", "EnchantBrokerRoomInput", page, "InputBoxTemplate")
	input:SetPoint("TOPLEFT", 20, -518)
	input:SetSize(382, 24)
	input:SetAutoFocus(false)
	input:SetMaxBytes(256)
	input:SetScript("OnEnterPressed", say)
	input:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	sendBtn = button("Send", 66, say, "Sends your message to the enchanters' chat room.")
	sendBtn:SetPoint("LEFT", input, "RIGHT", 6, 0)
	local book = button("Link my book", 96, function()
		local link = EB.BookLink()
		if link then input:Insert(link) input:SetFocus()
		else EB.Print("open your Enchanting window once first, so I can get the link.") end
	end, "Puts your Enchanting link in the message.")
	book:SetPoint("LEFT", sendBtn, "RIGHT", 4, 0)
	bookBtn = book

	heading("Online", 600, 218)
	count = text(page, "GameFontHighlightSmall", 670, -15, 150)
	online = messageFrame(604, 210, 468, GameFontHighlightSmall)
	online:SetMaxLines(400)
	online:SetInsertMode("TOP")
	local hint = text(page, "GameFontDisableSmall", 604, -518, 214)
	hint:SetText("Click a name to whisper. Right-click for Ignore and Report.")

	if hooksecurefunc then
		if ChatFrameUtil and ChatFrameUtil.InsertLink then hooksecurefunc(ChatFrameUtil, "InsertLink", insertLink)
		elseif ChatEdit_InsertLink then hooksecurefunc("ChatEdit_InsertLink", insertLink) end
	end
end

-- is the room on screen right now? (then new messages aren't "unread")
function EB.RoomVisible()
	return page ~= nil and page:IsVisible() == true and EB.HubTab() == "room"
end

local function short(name) return (name:gsub("%-.*", "")) end

function EB.RefreshRoom()
	if not page then return end
	EB.roomUnread = 0
	local s, ok = EB.NetStatus()
	status:SetText(s)
	sendBtn:SetEnabled(ok)
	bookBtn:SetShown(not EB.IsGuest())   -- a guest has no book
	local room = EB.db.room
	empty:SetShown(#room == 0)
	if drawn ~= EB.roomSerial then
		drawn = EB.roomSerial
		log:Clear()
		for _, m in ipairs(room) do
			if m.who then
				local link = ("|Hplayer:%s%s|h[%s]|h"):format(m.who, m.line and (":" .. m.line) or "", short(m.who))
				log:AddMessage(("%s%s|r %s%s:|r %s"):format(GREY, m.clock or "", m.me and "|cff80d0ff" or GOLD, link, m.text), 1, 1, 1)
			else
				log:AddMessage(GREY .. (m.clock or "") .. " " .. m.text .. "|r")
			end
		end
	end
	local list, parts = EB.OnlineEnchanters(), {}
	for _, p in ipairs(list) do
		parts[#parts + 1] = ("|Hplayer:%s|h%s%s|r|h  %s%s|r"):format(p.who, GOLD, short(p.who), GREY, (p.skill == 0 and p.count == 0) and "guest" or (p.count .. " enchants"))
	end
	local key = table.concat(parts, "\n")
	if key ~= onlineKey then
		onlineKey = key
		online:Clear()
		-- the frame fills from the top with the newest line first
		for i = #parts, 1, -1 do online:AddMessage(parts[i]) end
	end
	count:SetText(GREY .. (#list == 0 and "just you so far" or (#list .. " + you")) .. "|r")
end
