local ADDON, EB = ...

-- "Where to get" window: every Enchanting recipe this character doesn't know, with where it comes from
-- (trainer, vendor with map position, drop, quest ...). Data: SourceData.lua (EB.SOURCES), built from
-- QuestieDB Forever; a recipe with no Forever source there is "unknown" - never guessed from Classic.

local LIST_W, ROW_H, ROWS = 440, 30, 15   -- a tab of the main window: list on the left, details on the right
local PURPLE, GREY, GREEN, RED, GOLD = "|cffa335ee", "|cff9d9d9d", "|cff40ff40", "|cffff6060", "|cffffd100"

local KIND_ORDER = { trainer = 1, start = 1, vendor = 2, quest = 3, drop = 4, container = 5, world = 6, gift = 7, unknown = 8 }
local KIND_LABEL = { trainer = "Trainer", start = "Trainer", vendor = "Vendor", quest = "Quest", drop = "Drop", container = "Container",
	world = "World drop", gift = "Holiday gift", unknown = "Unknown" }

-- zone name: from the data, else asked from the game by area ID
local function zoneName(name, area)
	if name and name ~= "" and name ~= "?" then return name end
	if area and area > 0 and C_Map and C_Map.GetAreaInfo then
		local ok, n = pcall(C_Map.GetAreaInfo, area)
		if ok and type(n) == "string" and n ~= "" then return n end
	end
	return nil
end
local function withZone(name, zone) return zone and (name .. ", " .. zone) or name end

local frame, rows, scroll, header, entries, detail, selectedId

-- the "Unknown Recipes" filters
local filters = { slot = "enchants", kind = "all", learn = false, asked = false, text = "" }
local SLOTS = { { "enchants", "All enchants" }, { "Weapon", "Weapon (one-hand)" }, { "2H Weapon", "Two-hand weapon" }, { "Shield", "Shield" },
	{ "Off-Hand", "Off-hand" }, { "Chest", "Chest" }, { "Bracer", "Bracer" }, { "Gloves", "Gloves" }, { "Boots", "Boots" },
	{ "Cloak", "Cloak" }, { "Necklace", "Necklace" }, { "other", "Wands, oils, rods..." }, { "all", "Everything" } }
local KINDS = { { "all", "Any source" }, { "trainer", "Trainer" }, { "vendor", "Vendor" }, { "quest", "Quest" }, { "drop", "Drop" },
	{ "world", "World drop" }, { "container", "Container" }, { "gift", "Holiday gift" }, { "unknown", "Source not known" } }
local filterWidgets
local pinState = { index = 1 }   -- which mob the Map pin button is on

function EB.EnchantingSkill()
	if not (GetProfessions and GetProfessionInfo) then return 0 end
	local p1, p2 = GetProfessions()
	for _, i in pairs({ p1, p2 }) do
		local ok, name, _, rank, _, _, _, skillLine = pcall(GetProfessionInfo, i)
		if ok and (skillLine == 333 or (type(name) == "string" and name:lower():find("enchant"))) then return rank or 0 end
	end
	return 0
end

local function myFaction()
	local f = UnitFactionGroup and UnitFactionGroup("player")
	return f == "Horde" and "H" or f == "Alliance" and "A" or nil
end

-- vendors for my faction (or neutral) first
local function vendorsFor(src)
	local fac, mine, other = myFaction(), {}, {}
	for _, v in ipairs(src.v or {}) do
		if not v[6] or not fac or v[6] == fac then mine[#mine + 1] = v else other[#other + 1] = v end
	end
	return mine, other
end

local function vendorZone(v) return zoneName(v[2], v[7]) end

local function coords(v)
	if v[4] and v[5] then return (" (%.0f, %.0f)"):format(v[4], v[5]) end
	return ""
end

-- ---------------------------------------------------------------------------
-- What a vendor charges
-- ---------------------------------------------------------------------------

local function money(copper)
	if GetMoneyString then
		local ok, t = pcall(GetMoneyString, copper)
		if ok and type(t) == "string" and t ~= "" then return t end
	end
	local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
	local out = {}
	if g > 0 then out[#out + 1] = g .. "g" end
	if s > 0 then out[#out + 1] = s .. "s" end
	if c > 0 then out[#out + 1] = c .. "c" end
	return table.concat(out, " ")
end

-- the cost at one vendor as text, or nil when nobody knows it; second result: true if it isn't confirmed.
-- What you saw at that vendor wins, then the bundled list, then what you saw at another vendor.
function EB.CostText(src, vendor)
	local item = src and src.item
	if not item then return end
	local seen = EB.db and EB.db.costSeen and EB.db.costSeen[item]
	local c = EB.COSTS and EB.COSTS[item]
	local own = seen and vendor and seen[vendor]
	if not own and type(c) == "table" and c.by then
		c = c.by[vendor]
		seen = nil   -- prices differ here, so another vendor's says nothing
	end
	if not own and not c and seen then
		local _, any = next(seen)
		own = any
	end
	if own then
		local parts = {}
		if own[1] then parts[1] = money(own[1]) end
		for _, t in ipairs(own[2] or {}) do parts[#parts + 1] = ("%dx %s"):format(t[1], t[2]) end
		return table.concat(parts, " + ")
	end
	if not c then return end
	if type(c) == "number" then return money(c), EB.COST_UNSURE and EB.COST_UNSURE[item] or false end
	return ("%dx %s"):format(c[1], c[2]), false
end

-- the cost at the vendor the list names first
function EB.ListCost(src)
	if src.k == "vendor" then
		local mine, other = vendorsFor(src)
		local v = mine[1] or other[1]
		return EB.CostText(src, v and v[1])
	elseif src.k == "unknown" then
		local seen = EB.Sighting and EB.Sighting(src.item)
		if seen and seen.kind == "v" then return EB.CostText(src, seen.name) end
	end
end

-- one-line "where" text for a recipe
function EB.SourceText(src)
	local k = src.k
	if k == "trainer" or k == "start" then
		return ("Any Enchanting trainer, skill %d"):format(src.req or 1)
	elseif k == "vendor" then
		local mine, other = vendorsFor(src)
		local v = mine[1] or other[1]
		if not v then return "Vendor" end
		local more = (#mine + #other > 1) and (" +%d more"):format(#mine + #other - 1) or ""
		local warn = (not mine[1]) and (RED .. " (other faction)|r") or ""
		return withZone(v[1], vendorZone(v)) .. coords(v) .. more .. warn
	elseif k == "quest" then
		local qq = src.q[1]
		return ("\"%s\"%s"):format(qq[1], (qq[3] and qq[3] ~= "") and (" from " .. qq[3]) or "")
	elseif k == "drop" then
		local d = src.d[1]
		local more = (src.nd or #src.d) > 1 and (" +%d more"):format((src.nd or #src.d) - 1) or ""
		return withZone(d[1], zoneName(d[2], d[3])) .. more
	elseif k == "world" then
		return ("Dropped by %d different mobs - check the Auction House"):format(src.nd or 0)
	elseif k == "container" then
		return src.c[1][1]
	elseif k == "gift" then
		return src.other or "Holiday gift"
	end
	local seen = EB.Sighting and EB.Sighting(src.item)
	if seen then
		return (seen.kind == "v" and "Sold by " or "Looted from ") .. (seen.name and seen.name ~= "" and seen.name or (seen.kind == "v" and "a vendor" or "a mob"))
			.. (seen.from and " (reported by another enchanter)" or " (you saw it)")
	end
	return "Unknown - no Forever source recorded yet"
end

-- Every recipe you don't know, sorted: asked for by customers first, then trainer, vendor, drop ...
function EB.MissingRecipes(enchantsOnly)
	local list = {}
	local skill = EB.EnchantingSkill()
	for id, src in pairs(EB.SOURCES or {}) do
		local isEnchant = src.n:find("^Enchant ") ~= nil
		if not EB.Knows(id) and (isEnchant or not enchantsOnly) then
			list[#list + 1] = {
				id = id, src = src, asked = EB.Score(id), canLearn = (src.req or 1) <= skill,
				name = src.n:gsub("^Enchant ", ""),
			}
		end
	end
	table.sort(list, function(a, b)
		local aa, ba = a.asked >= 0.5, b.asked >= 0.5
		if aa ~= ba then return aa end
		if aa and a.asked ~= b.asked then return a.asked > b.asked end
		local ka, kb = KIND_ORDER[a.src.k] or 9, KIND_ORDER[b.src.k] or 9
		if ka ~= kb then return ka < kb end
		if (a.src.req or 0) ~= (b.src.req or 0) then return (a.src.req or 0) < (b.src.req or 0) end
		return a.name < b.name
	end)
	return list, skill
end

-- the highest Enchanting skill any recipe asks for (300)
local highest
function EB.HighestRecipeSkill()
	if not highest then
		highest = 1
		for _, s in pairs(EB.SOURCES or {}) do highest = math.max(highest, s.req or 1) end
	end
	return highest
end

-- keep only the recipes the filters allow
function EB.FilterRecipes(list, f)
	local out = {}
	local words = (f.text or ""):lower()
	for _, e in ipairs(list) do
		local slot = e.src.n:match("^Enchant (.-) %- ")
		local ok = f.slot == "all" or (f.slot == "enchants" and slot ~= nil) or (f.slot == "other" and slot == nil) or f.slot == slot
		local kind = e.src.k == "start" and "trainer" or e.src.k
		ok = ok and (f.kind == "all" or f.kind == kind)
		ok = ok and (not f.learn or e.canLearn) and (not f.asked or e.asked >= 0.5)
		if ok and words ~= "" then
			local hay = (e.name .. " " .. (EB.ShortEffect(e.id) or "") .. " " .. ((EB.EFFECTS and EB.EFFECTS[e.id]) or "")
				.. " " .. EB.SourceText(e.src) .. " " .. ((EB.ListCost(e.src) or ""):gsub("|T.-|t", ""))):lower()
			for w in words:gmatch("%S+") do if not hay:find(w, 1, true) then ok = false break end end
		end
		if ok then out[#out + 1] = e end
	end
	return out
end

-- put a pin on the map at a vendor (and TomTom, if you have it)
local function pinVendor(name, v)
	if not (v and v[3] and v[4] and v[5]) then return end
	local placed = false
	if C_Map and C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates then
		local ok = pcall(function()
			C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(v[3], v[4] / 100, v[5] / 100))
			if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
		end)
		placed = ok
	end
	if TomTom and TomTom.AddWaypoint then
		pcall(TomTom.AddWaypoint, TomTom, v[3], v[4] / 100, v[5] / 100, { title = v[1] .. " - " .. name })
		placed = true
	end
	if placed then
		EB.Print(("Map pin set: %s%s for %s."):format(withZone(v[1], vendorZone(v)), coords(v), name))
		-- take them to the map where the pin is
		pcall(function()
			if OpenWorldMap then
				OpenWorldMap(v[3])
			elseif WorldMapFrame then
				if not WorldMapFrame:IsShown() then ShowUIPanel(WorldMapFrame) end
				WorldMapFrame:SetMapID(v[3])
			end
		end)
	end
end

-- a recipe's rarity color, from the game's own item data; trainer recipes have no item, so they're common white.
-- Second result: the rarity, or nil while the game is still loading the item (grey until then).
local NOT_KNOWN = "|cffff66cc"   -- pink, not a rarity color: nobody has recorded where it comes from
local RARITY = { [0] = "|cff9d9d9d", "|cffffffff", "|cff1eff00", "|cff0070dd", "|cffa335ee", "|cffff8000" }
local rarityAsked = {}
function EB.RarityColor(id)
	local s = EB.SOURCES and EB.SOURCES[id]
	if not s then return GREY end
	if not s.item then
		if s.k == "trainer" or s.k == "start" then return RARITY[1], 1 end
		return GREY
	end
	local q
	if C_Item and C_Item.GetItemQualityByID then
		local ok, v = pcall(C_Item.GetItemQualityByID, s.item)
		if ok then q = v end
	end
	if type(q) ~= "number" and GetItemInfo then
		local ok, _, _, v = pcall(GetItemInfo, s.item)
		if ok then q = v end
	end
	if type(q) == "number" and RARITY[q] then return RARITY[q], q end
	if not rarityAsked[s.item] and C_Item and C_Item.RequestLoadItemDataByID then
		rarityAsked[s.item] = true
		pcall(C_Item.RequestLoadItemDataByID, s.item)
	end
	return GREY
end

-- the cost shared by all of a recipe's vendors, or differs = true when they don't charge the same
local function vendorCosts(s, mine, other)
	local first, unsure
	local n = 0
	for _, list in ipairs({ mine, other }) do
		for _, v in ipairs(list) do
			local c, u = EB.CostText(s, v[1])
			n = n + 1
			if n == 1 then first, unsure = c, u
			elseif c == first then unsure = unsure and u   -- confirmed at one of them is enough
			else return nil, nil, true end
		end
	end
	return first, unsure, false
end

-- the cost at one vendor, for lists where they differ
local function costAt(s, v)
	local c, unsure = EB.CostText(s, v[1])
	return (c or "cost unknown") .. (unsure and " (not confirmed yet)" or "")
end

local function showTooltip(row)
	local e = row.entry
	if not e then return end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	if e.src.item and GameTooltip.SetItemByID then
		GameTooltip:SetItemByID(e.src.item)
		GameTooltip:AddLine(" ")
	else
		GameTooltip:SetText(e.src.n)
	end
	local s = e.src
	local reads = EB.EnchantText(e.id)
	if reads then GameTooltip:AddLine(reads, 0.1, 1, 0.1, true) end
	GameTooltip:AddLine(GOLD .. KIND_LABEL[s.k] .. "|r" .. (s.req and ("  " .. GREY .. "(skill " .. s.req .. ")|r") or ""))
	if s.k == "vendor" then
		local mine, other = vendorsFor(s)
		local cost, unsure, differs = vendorCosts(s, mine, other)
		local function at(v) return differs and (": " .. costAt(s, v)) or "" end
		for _, v in ipairs(mine) do GameTooltip:AddLine(withZone(v[1], vendorZone(v)) .. coords(v) .. at(v), 1, 1, 1) end
		for _, v in ipairs(other) do GameTooltip:AddLine(withZone(v[1], vendorZone(v)) .. coords(v) .. " (other faction)" .. at(v), 0.6, 0.6, 0.6) end
		if not differs then
			GameTooltip:AddLine(cost and ("Costs " .. cost .. (unsure and " (not confirmed yet)" or "")) or "Cost unknown", 1, 0.82, 0)
		end
		if s.rep then GameTooltip:AddLine(("Needs %s reputation"):format(s.rep[2]), 1, 0.82, 0) end
	elseif s.k == "drop" then
		for _, d in ipairs(s.d) do GameTooltip:AddLine(withZone(d[1], zoneName(d[2], d[3])), 1, 1, 1) end
		if (s.nd or 0) > #s.d then GameTooltip:AddLine(("... and %d more"):format(s.nd - #s.d), 0.6, 0.6, 0.6) end
	else
		GameTooltip:AddLine(EB.SourceText(s), 1, 1, 1, true)
	end
	if e.asked >= 0.5 then GameTooltip:AddLine(("Customers asked for this ~%d times lately."):format(math.floor(e.asked + 0.5)), 0.4, 1, 0.4) end
	local asks = EB.db.asks and EB.db.asks[e.id]
	if asks and asks[1] then
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine("What they said:", 1, 0.82, 0)
		for _, a in ipairs(asks) do
			GameTooltip:AddLine(("%s: \"%s\""):format(a.who or "?", a.msg or ""), 0.85, 0.85, 0.85, true)
		end
	end
	GameTooltip:Show()
end

-- ---------------------------------------------------------------------------
-- Detail panel: everything about one recipe - what it does, where, what you need
-- ---------------------------------------------------------------------------

local STANDING = { [1] = "Hated", [2] = "Hostile", [3] = "Unfriendly", [4] = "Neutral", [5] = "Friendly", [6] = "Honored", [7] = "Revered", [8] = "Exalted" }
-- the armory data counts 4 = Friendly .. 7 = Exalted; the game counts 5 = Friendly .. 8 = Exalted
local function repNeeded(rank) return rank + 1 end

-- your standing with a faction (game numbering), or nil if the client can't say
function EB.MyStanding(factionID)
	if C_Reputation and C_Reputation.GetFactionDataByID then
		local ok, d = pcall(C_Reputation.GetFactionDataByID, factionID)
		if ok and type(d) == "table" and d.reaction then return d.reaction end
	end
	if GetFactionInfoByID then
		local ok, _, _, standing = pcall(GetFactionInfoByID, factionID)
		if ok and standing then return standing end
	end
end

local STANDING_NUM = {}
for n, w in pairs(STANDING) do STANDING_NUM[w:lower()] = n end

-- Forever's Waylaid-supplies factions (their vendors sell recipes for Merchant's Favor)
local SUPPLY_FACTION = { A = { 2586, "Azeroth Commerce Authority" }, H = { 2587, "Durotar Supply and Logistics" } }
local function myFaction() return (UnitFactionGroup and UnitFactionGroup("player") == "Horde") and "H" or "A" end
local SUPPLY_VENDORS = { Alynsia = true, Beneris = true }
-- sold by a Waylaid-supplies vendor (some aren't flagged as Merchant's Favor in the data, e.g. Boots - Speed)
local function isSupply(s)
	if s.fav then return true end
	for _, v in ipairs(s.v or {}) do if SUPPLY_VENDORS[v[1]] then return true end end
	return false
end
EB.IsSupplyRecipe = isSupply

-- read a reputation requirement from one tooltip line:
-- "Requires Honored with this faction." or "Requires Timbermaw Hold - Honored"
local function parseRep(t)
	if type(t) ~= "string" then return end
	local w = t:match("^Requires (%a+) with this faction")
	if w and STANDING_NUM[w:lower()] then return STANDING_NUM[w:lower()], nil end
	local fac, w2 = t:match("^Requires (.-) %- (%a+)%.?$")
	if fac and STANDING_NUM[w2:lower()] then return STANDING_NUM[w2:lower()], fac end
end

-- remember what a recipe's tooltip said, so it shows at once next time
local function learnRep(item, standing, fac)
	if not (item and standing and EB.db and EB.db.repSeen) then return end
	local old = EB.db.repSeen[item]
	EB.db.repSeen[item] = { standing, fac or (old and old[2]) }
end

-- "Requires ..." lines from the recipe item's own tooltip (catches anything the data misses)
-- second result: "bop" (binds when picked up), "boe"/"tradable", or nil if not loaded yet
local function readLines(item, data)
	local out, bind = {}, nil
	if type(data) ~= "table" or not data.lines then return out end
	for _, line in ipairs(data.lines) do
		local t = line.leftText
		if t == "Binds when picked up" then bind = "bop"
		elseif t == "Binds when equipped" or t == "Binds when used" then bind = "tradable" end
		if type(t) == "string" and t:find("^Requires ") and not t:find("^Requires Enchanting") and not t:find("^Requires Level") then
			local standing, fac = parseRep(t)
			if standing then learnRep(item, standing, fac)
			else out[#out + 1] = (t:gsub("^Requires ", "")) end
		end
	end
	if not bind and #data.lines > 1 then bind = "tradable" end
	return out, bind
end

local function itemRequirements(item)
	if not (item and C_TooltipInfo and C_TooltipInfo.GetItemByID) then return {} end
	local ok, data = pcall(C_TooltipInfo.GetItemByID, item)
	if not ok then return {} end
	return readLines(item, data)
end

-- the reputation a recipe needs: { factionID or nil, faction name, standing (game numbering) } or nil
function EB.RecipeRep(s)
	if not s or s.vrep then return end   -- vrep: each vendor asks for its own reputation
	local seen = s.item and EB.db and EB.db.repSeen and EB.db.repSeen[s.item]
	if s.rep then
		local need = (seen and seen[1]) or repNeeded(s.rep[3])
		return { s.rep[1], s.rep[2], need }
	end
	-- never seen it yourself: what other enchanters read from the tooltip (your own reading always wins)
	local fromOthers = false
	if not seen and EB.SharedRep then
		seen = EB.SharedRep(s.item)
		fromOthers = seen ~= nil
	end
	if seen then
		local fac = seen[2]
		if not fac and isSupply(s) then fac = SUPPLY_FACTION[myFaction()][2] end
		local id
		for _, f in pairs(SUPPLY_FACTION) do if f[2] == fac then id = f[1] end end
		return { id, fac or "the vendor's faction", seen[1], fromOthers }
	end
end

-- your standing by faction name, when there's no ID (looks through your reputation list)
local function standingByName(name)
	if not name then return end
	if C_Reputation and C_Reputation.GetNumFactions and C_Reputation.GetFactionDataByIndex then
		for i = 1, C_Reputation.GetNumFactions() do
			local ok, d = pcall(C_Reputation.GetFactionDataByIndex, i)
			if ok and type(d) == "table" and d.name == name then return d.reaction end
		end
	elseif GetNumFactions and GetFactionInfo then
		for i = 1, GetNumFactions() do
			local n, _, standing = GetFactionInfo(i)
			if n == name then return standing end
		end
	end
end

-- at a vendor, read every recipe's reputation requirement in one go
local merchantWatch = CreateFrame("Frame")
merchantWatch:RegisterEvent("MERCHANT_SHOW")
merchantWatch:RegisterEvent("MERCHANT_UPDATE")
-- what this vendor charges for one line of its list: { copper or nil, { { amount, token }, ... } }, nil if it can't be read whole
local function secretValue(v) return issecretvalue ~= nil and issecretvalue(v) or false end
local function readCost(i)
	if not (C_MerchantFrame and C_MerchantFrame.GetItemInfo) then return end
	local info = C_MerchantFrame.GetItemInfo(i)
	if type(info) ~= "table" or secretValue(info.price) or type(info.price) ~= "number" then return end
	local tokens = {}
	if info.hasExtendedCost then
		if not (GetMerchantItemCostInfo and GetMerchantItemCostItem) then return end
		for k = 1, GetMerchantItemCostInfo(i) or 0 do
			local _, amount, link, currency = GetMerchantItemCostItem(i, k)
			local name = currency
			if type(name) ~= "string" or name == "" then name = type(link) == "string" and link:match("%[(.-)%]") or nil end
			if type(amount) ~= "number" or not name or name == "" then return nil, true end   -- not loaded yet: scanned again shortly
			tokens[#tokens + 1] = { amount, name }
		end
		if #tokens == 0 then return end
	end
	if info.price <= 0 and #tokens == 0 then return end
	return { info.price > 0 and info.price or nil, tokens }
end

local function sameCost(a, b)
	if not a or a[1] ~= b[1] or #a[2] ~= #b[2] then return false end
	for i, t in ipairs(b[2]) do if a[2][i][1] ~= t[1] or a[2][i][2] ~= t[2] then return false end end
	return true
end

local function scanMerchant()
	local waiting = false
	if not (EB.enabled and EB.db and GetMerchantNumItems and C_TooltipInfo and C_TooltipInfo.GetMerchantItem) then return end
	local mine = {}
	for _, s in pairs(EB.SOURCES or {}) do if s.item then mine[s.item] = true end end
	local learned = 0
	local vendor = UnitName and UnitName("npc")
	if secretValue(vendor) or type(vendor) ~= "string" or vendor == "" then vendor = nil end
	for i = 1, GetMerchantNumItems() do
		local id = GetMerchantItemID and GetMerchantItemID(i)
		if id and mine[id] then
			local got, cost, loading = pcall(readCost, i)
			if got and loading then waiting = true end
			if got and cost and vendor then
				local at = EB.db.costSeen[id] or {}
				EB.db.costSeen[id] = at
				if not sameCost(at[vendor], cost) then at[vendor] = cost learned = learned + 1 end
			end
			local ok, data = pcall(C_TooltipInfo.GetMerchantItem, i)
			if ok then
				local before = EB.db.repSeen[id]
				readLines(id, data)
				if EB.db.repSeen[id] ~= before then learned = learned + 1 end
				-- a loaded vendor tooltip with no reputation line: this one needs none (say so instead of "not loaded")
				if EB.db.repSeen[id] then EB.db.repNone[id] = nil
				elseif type(data) == "table" and data.lines and #data.lines >= 3 and not EB.db.repNone[id] then
					EB.db.repNone[id] = true
					learned = learned + 1
				end
			end
		end
	end
	if learned > 0 and EB.RefreshMissing then EB.RefreshMissing() end
	return waiting
end
-- a token's name can load a moment after the vendor opens: look again a few times
-- (once the vendor is closed its list is empty, so a late look finds nothing)
local function scanUntilLoaded(tries)
	local ok, waiting = pcall(scanMerchant)
	if ok and waiting and tries > 0 then C_Timer.After(0.7, function() scanUntilLoaded(tries - 1) end) end
end
merchantWatch:SetScript("OnEvent", function() scanUntilLoaded(4) end)
EB.merchantWatch = merchantWatch
EB.MerchantScanForTest = scanMerchant

-- the enchant's own text, exactly as its tooltip reads it
local textAsked = {}   -- ask the game for each text a few times at most
function EB.EnchantText(id)
	local text
	if C_Spell and C_Spell.GetSpellDescription then
		local ok, t = pcall(C_Spell.GetSpellDescription, id)
		if ok then text = t end
	elseif GetSpellDescription then
		local ok, t = pcall(GetSpellDescription, id)
		if ok then text = t end
	end
	if (not text or text == "") and C_Spell and C_Spell.RequestLoadSpellData and (textAsked[id] or 0) < 3 then
		textAsked[id] = (textAsked[id] or 0) + 1
		pcall(C_Spell.RequestLoadSpellData, id)
	end
	if (not text or text == "") and C_TradeSkillUI and C_TradeSkillUI.GetRecipeDescription then
		local ok, t = pcall(C_TradeSkillUI.GetRecipeDescription, id, {})
		if ok then text = t end
	end
	if type(text) == "string" and text ~= "" then return text end
end

-- ---------------------------------------------------------------------------
-- Short effect for the list, e.g. "8% movement speed"
-- ---------------------------------------------------------------------------
local SHORT = {   -- exact wording checked in game
	[1328948] = "8% movement speed",   -- Boots - Speed
}
local ABBREV = {
	{ "spell damage", "spell dmg" }, { "weapon damage", "weapon dmg" }, { "damage", "dmg" },
	{ "all resistances", "all resist" }, { "resistance", "resist" }, { "critical strike", "crit" },
	{ "mana per 5 sec", "mana per 5s" }, { "attack speed", "attack speed" },
}
local function abbreviate(t)
	t = t:lower()
	for _, a in ipairs(ABBREV) do t = t:gsub(a[1], a[2]) end
	return t
end

-- boil an enchant's tooltip sentence down to its numbers; nil only for empty text
function EB.Summarize(desc)
	if type(desc) ~= "string" or desc == "" then return end
	local t = EB.StripColors(desc):gsub("|4([^:;]*):[^;]*;", "%1"):gsub("%s+", " "):gsub("(%d),(%d%d%d)", "%1%2")
	local low = t:lower()
	local found, used = {}, {}
	local function scan(pattern, make)
		local pos = 1
		while true do
			local a, b, c1, c2, c3 = low:find(pattern, pos)
			if not a then break end
			local free = true
			for _, u in ipairs(used) do if a <= u[2] and b >= u[1] then free = false end end
			local out = free and make(c1, c2, c3)
			if out then
				used[#used + 1] = { a, b }
				found[#found + 1] = { a, out }
			end
			pos = b + 1
		end
	end
	local function clean(x) return (x:gsub("^the ", ""):gsub(" caused by .*", ""):gsub(" generated by .*", ""):gsub("^your ", ""):gsub("^their ", ""):gsub("^its ", ""):gsub("^wearer's ", "")) end
	scan("increas%w* ([%a' ]-) by ([%d%.]+%%?)", function(what, n)
		n, what = n:gsub("%.$", ""), clean(what)
		return what == "movement speed" and (n .. " movement speed") or ("+" .. n .. " " .. what)
	end)
	scan("reduc%w* ([%a' ]-) by ([%d%.]+%%?)", function(what, n) return "-" .. n:gsub("%.$", "") .. " " .. clean(what) end)
	scan("decreas%w* ([%a' ]-) by ([%d%.]+%%?)", function(what, n) return "-" .. n:gsub("%.$", "") .. " " .. clean(what) end)
	scan("slow%w* [%a' ]-by ([%d%.]+%%?)", function(n) return "slow " .. n:gsub("%.$", "") end)
	scan("heal%w* [%a' ]-for (%d+) to (%d+)", function(a, b) return "heal " .. a .. "-" .. b end)
	scan("heal%w* [%a' ]-for (%d+)", function(a) return "heal " .. a end)
	scan("restor%w* (%d+) to (%d+) (%a+)", function(a, b, w) return "+" .. a .. "-" .. b .. " " .. w end)
	scan("restor%w* (%d+) (%a+)", function(a, w) return "+" .. a .. " " .. w end)
	scan("steal%w* (%d+) (%a+)", function(a, w) return "steal " .. a .. " " .. w end)
	scan("(%d+) points of damage absorption", function(a) return "absorb " .. a end)
	scan("absorb%w* (%d+)", function(a) return "absorb " .. a end)
	scan("(%d+) to (%d+) ([%a ]-)damage", function(a, b, w)
		return a .. "-" .. b .. " " .. w:gsub("additional ", ""):gsub("points of ", "") .. "damage"
	end)
	scan("(%d+) ([%a ]-)damage", function(a, w)
		if #w > 28 then return end
		return a .. " " .. w:gsub("additional ", ""):gsub("points of ", "") .. "damage"
	end)
	if #found == 0 then
		-- no numbers it understands: keep the sentence, minus the "Permanently enchant X to" part
		local rest = t:gsub("^[Pp]ermanently enchants? .- so that ", ""):gsub("^[Pp]ermanently enchants? .- to ", "")
		return (rest:gsub("%.$", ""))
	end
	table.sort(found, function(a, b) return a[1] < b[1] end)
	local parts = {}
	for _, f in ipairs(found) do parts[#parts + 1] = f[2] end
	local out = abbreviate(table.concat(parts, ", "))
	local secs = low:match("for (%d+) sec") or low:match("lasts (%d+) sec")
	if secs then out = out .. " for " .. secs .. "s" end
	local pct = low:match("(%d+%%) chance")
	if pct then out = pct .. " chance: " .. out
	elseif low:find("chance") or low:find("often") or low:find("occasionally") then out = "chance: " .. out end
	return out
end

-- the short effect of a recipe, or nil when the game hasn't loaded its text yet / there is none
function EB.ShortEffect(id)
	if SHORT[id] then return SHORT[id] end
	local e = EB.EFFECTS and EB.EFFECTS[id]
	if e and e:find("%d") then
		local what, n = e:match("^(%a[%a ]-) (%+%d+%%?)$")   -- "Fishing +2" -> "+2 fishing"
		if what == "Beastslaying" then return n .. " dmg to beasts" end
		if what == "Elemental Slayer" then return n .. " dmg to elementals" end
		return abbreviate(what and (n .. " " .. what) or e)
	end
	return EB.Summarize(EB.EnchantText(id))
end

-- The few characters an ad has room for, to go right after the enchant's name: "Chest - Stats +3",
-- "Boots - Speed +8%", "Weapon - Crusader (+100 str)". What the name already says isn't repeated.
-- nil when there is no number to show (never a guess).
local AD_WORDS = {
	{ "movement speed", "speed" }, { "mounted speed", "speed" }, { "mount speed", "speed" }, { "weapon dmg", "dmg" },
	{ "all stats", "stats" }, { "all resist", "resist" }, { "mana per 5s", "mp5" }, { "dmg to %a+", "dmg" },
}
local AD_STATS = { { "strength", "str" }, { "agility", "agi" }, { "stamina", "stam" }, { "intellect", "int" }, { "spirit", "spi" } }
function EB.AdBonus(id)
	local short = EB.ShortEffect(id)
	if not short or not short:find("%d") then return end
	local name = EB.Name(id):lower():gsub("%s", "")
	local proc = short:find("chance: ", 1, true) ~= nil
	short = short:gsub("^.-chance: ", ""):gsub(" for %d+s$", "")
	local signed, other, named = {}, {}, nil
	for part in (short .. ", "):gmatch("(.-), ") do
		for _, w in ipairs(AD_WORDS) do part = part:gsub(w[1], w[2]) end
		local n, what = part:match("^([%+%-]?%d[%d%.%-]*%%?) (.+)$")
		if what == "speed" and n:find("^%d") then n = "+" .. n end
		if n then
			local key = what:gsub(" dmg$", ""):gsub(" resist$", ""):gsub("%s", "")
			if not proc and not named and name:find(key, 1, true) then
				named = what == "healing" and (n .. " healing") or n
			end
			for _, w in ipairs(AD_STATS) do what = what:gsub(w[1], w[2]) end
			part = n .. " " .. what
		end
		local list = part:find("^[%+%-]") and signed or other
		list[#list + 1] = part
	end
	if named then return named end
	local list = #signed > 0 and signed or other
	local text = table.concat(list, ", ")
	if #text > 24 then text = list[1] end
	if #text > 24 or not text:find("%d") then return end
	if #signed == 1 and not proc then return text end
	return "(" .. text .. ")"
end

local function yes(t) return GREEN .. "|TInterface\\RaidFrame\\ReadyCheck-Ready:12|t " .. t .. "|r" end
local function no(t) return RED .. "|TInterface\\RaidFrame\\ReadyCheck-NotReady:12|t " .. t .. "|r" end

-- a mob from the drop list as something the Map pin button can use: { name, zone, uiMapID, x, y, nil, areaID }
local function dropPin(d)
	if not (d[6] and d[7] and d[8]) then return end
	return { d[1] .. (d[9] and " (dungeon entrance)" or ""), d[2], d[6], d[7], d[8], nil, d[3] }
end
local function dropSpot(d)
	if not (d[7] and d[8]) then return "" end
	return d[9] and (" - entrance (%.0f, %.0f)"):format(d[7], d[8]) or (" (%.0f, %.0f)"):format(d[7], d[8])
end

-- text for the detail panel; returns text, the first place to pin (if any), and every place to pin
function EB.RecipeDetail(id)
	local s = EB.SOURCES and EB.SOURCES[id]
	if not s then return "" end
	local L = {}
	local function add(t) L[#L + 1] = t end
	local skill = EB.EnchantingSkill()
	add(EB.RarityColor(id) .. s.n .. "|r")
	local effect = EB.EFFECTS and EB.EFFECTS[id]
	if effect and not effect:find("%d") then effect = EB.ShortEffect(id) or effect end
	if effect then add(GREY .. "Gives:|r " .. effect) end
	local reads = EB.EnchantText(id)
	if reads then add(GREY .. "Tooltip:|r |cffffffff\"" .. reads .. "\"|r") end
	add(" ")

	-- how to get it
	local pin
	local pins = {}   -- mobs: the Map pin button steps through these
	add(GOLD .. "How to get it|r")
	if s.k == "trainer" or s.k == "start" then
		add("Learn it from any Enchanting trainer (in every capital city).")
	elseif s.k == "vendor" then
		local mine, other = vendorsFor(s)
		local rr = EB.RecipeRep(s)
		local supply = isSupply(s) and SUPPLY_FACTION[myFaction()][2]
		local where = rr and rr[2] ~= "the vendor's faction" and (" " .. rr[2] .. " reputation vendor")
			or (supply and (" " .. supply .. " (Merchant's Favor) vendor") or "")
		local article = where:match("^ [AEIOUaeiou]") and " an" or " a"
		add(("Buy %s[Formula: %s]|r from%s:"):format(GOLD, s.n, where ~= "" and (article .. where) or ""))
		local cost, unsure, differs = vendorCosts(s, mine, other)
		local function at(v) return differs and (": " .. GOLD .. costAt(s, v) .. "|r") or "" end
		for _, v in ipairs(mine) do add("  " .. withZone(v[1], vendorZone(v)) .. coords(v) .. at(v)) end
		for _, v in ipairs(other) do add(GREY .. "  " .. withZone(v[1], vendorZone(v)) .. coords(v) .. " (other faction)|r" .. at(v)) end
		if cost then
			add(GOLD .. "Cost:|r " .. cost .. (unsure and (GREY .. " (list price, not confirmed at the vendor yet)|r") or ""))
		elseif not differs then
			add(GOLD .. "Cost:|r " .. GREY .. "unknown. It fills in when you open the vendor.|r")
		end
		for _, v in ipairs(mine) do if v[3] then pin = v break end end
		if not pin then for _, v in ipairs(other) do if v[3] then pin = v break end end end
		if s.q then
			for _, qq in ipairs(s.q) do add(("  Also a reward from the quest \"%s\"%s"):format(qq[1], (qq[3] ~= "" and (" (" .. qq[3] .. ")") or ""))) end
		end
	elseif s.k == "quest" then
		add("Reward from the quest:")
		for _, qq in ipairs(s.q) do
			add(("  \"%s\"%s%s"):format(qq[1], qq[2] and (" (level " .. qq[2] .. ")") or "", (qq[3] ~= "" and (", given by " .. qq[3]) or "")))
		end
	elseif s.k == "container" then
		add("Found in:")
		for _, c in ipairs(s.c) do add("  " .. c[1]) end
	elseif s.k == "drop" then
		local _, bind = itemRequirements(s.item)
		if bind == "bop" then
			add("Drops from (binds when picked up, so you have to loot it yourself):")
		elseif bind == "tradable" then
			add("Drops from (tradable, so also check the Auction House):")
		else
			add("Drops from:")
		end
		for i, d in ipairs(s.d) do
			if i > 6 then break end
			local lvl = (d[4] and d[4] ~= "") and (" (level " .. d[4] .. ")") or ""
			add("  " .. withZone(d[1], zoneName(d[2], d[3])) .. dropSpot(d) .. lvl)
			pins[#pins + 1] = dropPin(d)
		end
		local total = s.nd or #s.d
		if total > 6 then add(GREY .. ("  ... and %d more"):format(total - 6) .. "|r") end
	elseif s.k == "world" then
		add(("World drop: %d different mobs can drop it, for example:"):format(s.nd or 0))
		for i, d in ipairs(s.d or {}) do
			if i > 4 then break end
			add("  " .. withZone(d[1], zoneName(d[2], d[3])) .. dropSpot(d))
			pins[#pins + 1] = dropPin(d)
		end
		add("Easiest is usually the Auction House.")
	elseif s.k == "gift" then
		add("From " .. (s.other or "a holiday gift") .. " (holiday event).")
	else
		local seen = EB.Sighting and EB.Sighting(s.item)
		if seen then
			-- not in the database, but you or another enchanter came across it
			local zone
			if seen.map and C_Map and C_Map.GetMapInfo then
				local ok, info = pcall(C_Map.GetMapInfo, seen.map)
				zone = ok and type(info) == "table" and type(info.name) == "string" and info.name or nil
			end
			local named = seen.name and seen.name ~= ""
			local what = seen.kind == "v" and ("Sold by " .. (named and seen.name or "a vendor"))
				or ("Looted" .. (named and (" from " .. seen.name) or ""))
			local at = (seen.x and seen.y) and (" (%.0f, %.0f)"):format(seen.x, seen.y) or ""
			add(what .. (zone and (" in " .. zone) or "") .. at)
			local cost = seen.kind == "v" and EB.CostText(s, seen.name)
			if cost then add(GOLD .. "Cost:|r " .. cost) end
			add(GREY .. (seen.from and "Not in the Forever database: reported by another Enchanter Kit user." or "Not in the Forever database: you saw this yourself.") .. "|r")
			if seen.map and seen.x and seen.y then
				pin = { named and seen.name or "Recipe seen here", zone or "", seen.map, seen.x, seen.y }
			end
		else
			add(RED .. "Unknown.|r The Forever database doesn't list a vendor, drop or quest for this recipe yet,")
			add("so I won't guess. Try the Auction House, ask in Trade, or check Wowhead Forever.")
		end
	end
	add(" ")

	-- requirements
	add(GOLD .. "Requirements|r")
	local req = s.req or 1
	add((skill >= req and yes or no)(("Enchanting %d (you have %d)"):format(req, skill)))
	local tipReqs = itemRequirements(s.item)   -- also learns the reputation line, if the tooltip has one
	local rr = EB.RecipeRep(s)
	if rr then
		local need = rr[3]
		local have = (rr[1] and EB.MyStanding(rr[1])) or standingByName(rr[2])
		local txt = ("Reputation: %s - %s"):format(rr[2], STANDING[need] or "?")
		if have then
			add((have >= need and yes or no)(txt .. (" (you are %s)"):format(STANDING[have] or "?")))
		else
			add(no(txt .. " (you have no standing with them yet)"))
		end
		if rr[4] then add(GREY .. "  (reported by other Enchanter Kit users)|r") end
	elseif s.vrep then
		for _, v in ipairs(s.v) do
			local r = s.vrep[v[1]]
			if r then
				local need, have = repNeeded(r[3]), EB.MyStanding(r[1]) or standingByName(r[2])
				local txt = ("%s: %s - %s"):format(v[1], r[2], STANDING[need] or "?")
				add((have and have >= need and yes or no)(txt .. (have and (" (you are %s)"):format(STANDING[have] or "?") or " (you have no standing with them yet)")))
			end
		end
	elseif isSupply(s) and s.item and EB.db.repNone[s.item] then
		add(yes(("Reputation: none needed with %s (read from the vendor's list)"):format(SUPPLY_FACTION[myFaction()][2])))
	elseif isSupply(s) then
		add(GREY .. ("Reputation: %s - not read yet. Open the vendor's list once and it is remembered.|r")
			:format(SUPPLY_FACTION[myFaction()][2]))
	end
	if isSupply(s) then
		add("Earn Merchant's Favor by opening Waylaid Crates (world drops), adding the material bundle and delivering them to your faction's supply representative.")
	end
	if s.k == "vendor" then
		local mine = vendorsFor(s)
		if not mine[1] then add(no("Only sold to the other faction")) end
	end
	for _, r in ipairs(tipReqs) do
		if not (s.rep and r:find(s.rep[2], 1, true)) then
			local fac, standing = r:match("^(.-) %- (%a+)$")
			if fac then add("Reputation: " .. fac .. " - " .. standing) else add("Also requires: " .. r) end
		end
	end
	if s.k == "vendor" and not rr and not s.vrep and not isSupply(s) and #tipReqs == 0 then
		add(GREY .. "No reputation needed (none listed for this recipe).|r")
	end
	add(" ")

	-- reagents to make it
	if s.r and s.r[1] then
		local parts = {}
		for _, x in ipairs(s.r) do parts[#parts + 1] = ("%dx %s"):format(x[2], x[1]) end
		add(GOLD .. "Reagents per enchant|r  " .. table.concat(parts, ", "))
	end

	local asks = EB.db.asks and EB.db.asks[id]
	if asks and asks[1] then
		add(" ")
		add(GOLD .. "What customers said|r")
		for i, a in ipairs(asks) do
			if i > 3 then break end
			add(GREY .. (a.who or "?") .. ":|r \"" .. (a.msg or "") .. "\"")
		end
	end
	local who = EB.WhoHas and EB.WhoHas(id) or {}
	if #who > 0 then
		local names = {}
		for i = 1, math.min(5, #who) do names[i] = (who[i]:gsub("%-.*", "")) end
		add(GOLD .. "Online enchanters who can make it|r  " .. table.concat(names, ", ") .. (#who > 5 and (" +%d more"):format(#who - 5) or ""))
	end
	pin = pin or pins[1]
	return table.concat(L, "\n"), pin, pins
end

-- quiet: a redraw, not a click, so the others aren't asked who can make it
local function showDetail(quiet)
	if not detail then return end
	if not selectedId then
		detail.text:SetText(GREY .. "Click an enchant above to see where to get it, the reputation or other requirements, and what it takes to make.|r")
		detail.pin:Hide()
		return
	end
	if not quiet and EB.AskWhoHas then EB.AskWhoHas(selectedId) end
	local ok, text, pin, pins = pcall(EB.RecipeDetail, selectedId)
	if not ok then
		if not EB.detailErrorShown then
			EB.detailErrorShown = true
			EB.Print("|cffff6060Couldn't fully show that recipe (please tell the author):|r " .. tostring(text))
		end
		local s = EB.SOURCES[selectedId]
		text, pin, pins = (GOLD .. (s and s.n or "?") .. "|r\n" .. (s and EB.SourceText(s) or "")), nil
	end
	detail.text:SetText(text)
	-- several mobs: each click pins the next one
	if pinState.id ~= selectedId then pinState.id, pinState.index = selectedId, 1 end
	pinState.list = pins and #pins > 1 and pins or nil
	detail.pinVendor = pinState.list and pinState.list[pinState.index] or pin
	detail.pin:SetText(pinState.list and ("Map pin (%d of %d)"):format(pinState.index, #pinState.list) or "Map pin")
	if pin and pin[3] then detail.pin:Show() else detail.pin:Hide() end
end

local function draw()
	local all, skill = EB.MissingRecipes(false)
	-- skill already covers every recipe: that box can't filter anything, so grey it out
	local maxed = skill >= EB.HighestRecipeSkill()
	if maxed then filters.learn = false end
	if filterWidgets then
		filterWidgets.learn:SetEnabled(not maxed)
		if maxed then filterWidgets.learn:SetChecked(false) end
		filterWidgets.learn.label:SetFontObject(maxed and "GameFontDisableSmall" or "GameFontHighlightSmall")
	end
	local list = EB.FilterRecipes(all, filters)
	entries = list
	if selectedId and EB.Knows(selectedId) then selectedId = nil end   -- just learned
	local known = 0
	for _, r in pairs(EB.db.recipes) do if r.learned then known = known + 1 end end
	if EB.IsGuest() then
		header:SetText(("%s%d|r match. Click one to ask who online can make it. "):format(GOLD, #list) .. GREY .. "Color = rarity|r")
	elseif known == 0 then
		header:SetText(RED .. "Open your Enchanting window once so I know what you have.|r")
	else
		local what = "recipes"
		if filters.slot == "enchants" then what = "enchants" elseif filters.slot == "other" then what = "wands, oils, rods..." end
		header:SetText(("%s%d|r %s you don't know match. You know %s%d|r. Skill %s%d|r. " .. GREY .. "Color = rarity|r")
			:format(GOLD, #list, what, GREEN, known, GOLD, skill))
	end
	if filterWidgets then filterWidgets.empty:SetShown(#list == 0) end
	showDetail(true)
	FauxScrollFrame_Update(scroll, #list, ROWS, ROW_H)
	local offset = FauxScrollFrame_GetOffset(scroll)
	for i = 1, ROWS do
		local row, e = rows[i], list[offset + i]
		row.entry = e
		if e then
			local color = EB.RarityColor(e.id)
			local tag = (e.canLearn and "" or (RED .. "  needs skill " .. (e.src.req or "?") .. "|r")) .. (e.asked >= 0.5 and (GOLD .. "  [asked " .. math.floor(e.asked + 0.5) .. "x]|r") or "")
			-- name (short effect) [asked]: trim the effect until the line fits
			local short = EB.ShortEffect(e.id)
			row.name:SetText(color .. e.name .. "|r" .. tag)
			if short then
				local cut = #short
				repeat
					local shown = cut < #short and (short:sub(1, cut):gsub("[%s,]+$", "") .. "...") or short
					row.name:SetText(color .. e.name .. "|r |cffffffff(" .. shown .. ")|r" .. tag)
					cut = cut - 3
				until cut < 8 or row.name:GetStringWidth() <= LIST_W - 10
			end
			if e.src.k == "unknown" and not (EB.Sighting and EB.Sighting(e.src.item)) then
				row.where:SetText(NOT_KNOWN .. EB.SourceText(e.src) .. "|r")
			else
				row.where:SetText(GREY .. KIND_LABEL[e.src.k] .. ":|r " .. EB.SourceText(e.src))
			end
			local cost = EB.ListCost(e.src)
			row.cost:SetText(cost and (GOLD .. cost .. "|r") or "")
			if row.sel then row.sel:SetShown(e.id == selectedId) end
			row:Show()
		else
			row:Hide()
		end
	end
end
local function refresh()
	if not frame or not frame:IsShown() then return end
	local ok, err = pcall(draw)
	if not ok then
		-- never a silent blank page
		header:SetText(RED .. "The list couldn't load - see your chat window.|r")
		if not EB.listErrorShown then
			EB.listErrorShown = true
			EB.Print("|cffff6060Couldn't load the unknown recipes (please tell the author):|r " .. tostring(err))
		end
	end
end
EB.RefreshMissing = refresh

-- the game loads enchant texts a moment after they're first asked for: redraw once they arrive
local textWatch, textPending = CreateFrame("Frame"), false
pcall(textWatch.RegisterEvent, textWatch, "SPELL_TEXT_UPDATE")
pcall(textWatch.RegisterEvent, textWatch, "ITEM_DATA_LOAD_RESULT")   -- rarity colors
pcall(textWatch.RegisterEvent, textWatch, "GET_ITEM_INFO_RECEIVED")
-- also for news from other players: several at once make one redraw, and none while the page is closed
function EB.RefreshMissingSoon()
	if textPending or not (frame and frame:IsVisible()) then return end
	textPending = true
	C_Timer.After(0.3, function() textPending = false refresh() end)
end
textWatch:SetScript("OnEvent", function() EB.RefreshMissingSoon() end)

local function build(parent)
	frame = CreateFrame("Frame", "EnchantBrokerMissing", parent)
	frame:SetAllPoints()

	local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 12, -8)
	title:SetText("Unknown Recipes")
	local line = frame:CreateTexture(nil, "ARTWORK")
	line:SetColorTexture(1, 0.82, 0, 0.35)
	line:SetSize(LIST_W + 20, 1)
	line:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -3)

	header = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	header:SetPoint("TOPLEFT", 12, -32)
	header:SetWidth(LIST_W + 20)
	header:SetJustifyH("LEFT")
	header:SetWordWrap(false)

	-- filters: search, slot, source, can learn now, asked for
	local function changed()
		local bar = _G.EnchantBrokerMissingScrollScrollBar
		if bar then bar:SetValue(0) end
		FauxScrollFrame_SetOffset(scroll, 0)
		refresh()
	end
	local fw = {}
	fw.search = CreateFrame("EditBox", nil, frame, "SearchBoxTemplate")
	fw.search:SetSize(130, 20)
	fw.search:SetPoint("TOPLEFT", 18, -52)
	fw.search:SetAutoFocus(false)
	fw.search:HookScript("OnTextChanged", function(self)
		local t = self:GetText()
		if type(t) == "string" and t ~= filters.text then filters.text = t changed() end
	end)
	local function dropdown(key, choices, x, w)
		local dd = CreateFrame("DropdownButton", nil, frame, "WowStyle1DropdownTemplate")
		dd:SetPoint("TOPLEFT", x, -50)
		dd:SetWidth(w)
		dd:SetupMenu(function(_, root)
			for _, c in ipairs(choices) do
				root:CreateRadio(c[2], function(v) return filters[key] == v end, function(v) filters[key] = v changed() end, c[1])
			end
		end)
		return dd
	end
	fw.slot = dropdown("slot", SLOTS, 158, 155)
	fw.kind = dropdown("kind", KINDS, 320, 145)
	local function check(key, label, x)
		local cb = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
		cb:SetSize(22, 22)
		cb:SetPoint("TOPLEFT", x, -78)
		cb:SetScript("OnClick", function(self) filters[key] = self:GetChecked() and true or false changed() end)
		local lbl = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		lbl:SetPoint("LEFT", cb, "RIGHT", 2, 0)
		lbl:SetText(label)
		cb.label = lbl
		return cb
	end
	fw.learn = check("learn", "My skill is high enough", 10)
	fw.asked = check("asked", "Customers asked for it", 180)
	fw.reset = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	fw.reset:SetSize(100, 20)
	fw.reset:SetPoint("TOPLEFT", 365, -79)
	fw.reset:SetText("Clear filters")
	fw.reset:SetScript("OnClick", function() EB.ClearRecipeFilters() end)
	fw.empty = frame:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	fw.empty:SetPoint("TOPLEFT", 20, -120)
	fw.empty:SetText("No recipes match these filters.")
	fw.empty:Hide()
	fw.changed = changed
	filterWidgets = fw

	scroll = CreateFrame("ScrollFrame", "EnchantBrokerMissingScroll", frame, "FauxScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 12, -106)
	scroll:SetSize(LIST_W, ROWS * ROW_H)
	scroll:SetScript("OnVerticalScroll", function(self, offset)
		FauxScrollFrame_OnVerticalScroll(self, offset, ROW_H, refresh)
	end)

	rows = {}
	for i = 1, ROWS do
		local row = CreateFrame("Button", nil, frame)
		row:SetSize(LIST_W, ROW_H)
		row:SetPoint("TOPLEFT", 12, -106 - (i - 1) * ROW_H)
		row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
		row.sel = row:CreateTexture(nil, "BACKGROUND")
		row.sel:SetAllPoints()
		row.sel:SetColorTexture(1, 0.82, 0, 0.18)
		row.sel:Hide()
		row.name = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
		row.name:SetPoint("TOPLEFT", 4, -2)
		row.name:SetPoint("RIGHT", -4, 0)
		row.name:SetJustifyH("LEFT")
		row.name:SetWordWrap(false)
		row.where = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.where:SetPoint("TOPLEFT", 14, -16)
		row.cost = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")   -- what the vendor charges
		row.cost:SetPoint("TOPRIGHT", -4, -16)
		row.cost:SetJustifyH("RIGHT")
		row.where:SetPoint("RIGHT", row.cost, "LEFT", -6, 0)
		row.where:SetJustifyH("LEFT")
		row.where:SetWordWrap(false)
		row:RegisterForClicks("LeftButtonUp")
		row:SetScript("OnEnter", showTooltip)
		row:SetScript("OnLeave", GameTooltip_Hide)
		row:SetScript("OnClick", function(self)
			local e = self.entry
			if not e then return end
			selectedId = e.id
			-- the recipe's tooltip may need a moment to load; show it again shortly
			if e.src.item and C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, e.src.item) end
			if e.src.item and GetItemInfo then pcall(GetItemInfo, e.src.item) end
			if C_Spell and C_Spell.RequestLoadSpellData then pcall(C_Spell.RequestLoadSpellData, e.id) end
			refresh()
			showDetail()
			-- the game loads item and spell text a moment later: redraw a few times
			for _, t in ipairs({ 0.2, 0.6, 1.5 }) do
				C_Timer.After(t, function() if selectedId == e.id then showDetail() end end)
			end
		end)
		rows[i] = row
	end
	-- detail panel on the right
	detail = CreateFrame("Frame", nil, frame, "InsetFrameTemplate")
	detail:SetPoint("TOPLEFT", LIST_W + 40, -8)
	detail:SetPoint("BOTTOMRIGHT", -8, 8)
	if detail.SetBackdrop then
		detail:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
		detail:SetBackdropColor(0, 0, 0, 0.45)
		detail:SetBackdropBorderColor(1, 0.82, 0, 0.5)
	end
	detail.text = detail:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	detail.text:SetPoint("TOPLEFT", 10, -34)
	detail.text:SetPoint("BOTTOMRIGHT", -10, 8)
	detail.text:SetJustifyH("LEFT")
	detail.text:SetJustifyV("TOP")
	detail.text:SetSpacing(2)
	detail.pin = CreateFrame("Button", nil, detail, "UIPanelButtonTemplate")
	detail.pin:SetSize(130, 22)
	detail.pin:SetPoint("TOPRIGHT", -8, -6)
	detail.pin:SetText("Map pin")
	detail.pin:SetFrameLevel((tonumber(detail:GetFrameLevel()) or 0) + 600)   -- above the inset's border
	detail.pin:SetScript("OnClick", function()
		local s = selectedId and EB.SOURCES[selectedId]
		if not s then return end
		local name = s.n:gsub("^Enchant ", "")
		pinVendor(name, detail.pinVendor)
		if pinState.list then
			pinState.index = pinState.index % #pinState.list + 1
			showDetail()
		end
	end)
	detail.pin:Hide()

	frame:SetScript("OnShow", refresh)
end

function EB.ClearRecipeFilters()
	filters.slot, filters.kind, filters.learn, filters.asked, filters.text = "enchants", "all", false, false, ""
	local fw = filterWidgets
	if not fw then return end
	fw.search:SetText("")
	fw.search:ClearFocus()
	fw.learn:SetChecked(false)
	fw.asked:SetChecked(false)
	fw.slot:GenerateMenu()
	fw.kind:GenerateMenu()
	fw.changed()
end

function EB.BuildMissingPage(parent)
	if not frame then build(parent) end
	return frame
end

function EB.ToggleMissing()
	if EB.OpenHub then EB.OpenHub("where", true) end
end

-- open the list with one recipe picked (from the Demand tab)
function EB.SelectMissing(id)
	if EB.OpenHub then EB.OpenHub("where") end
	if not frame then return end
	selectedId = id
	EB.ClearRecipeFilters()   -- so the picked recipe is in the list
	refresh()
	showDetail()
	C_Timer.After(0.6, function() if selectedId == id then showDetail() end end)
end
