-- Enchanter Kit: recipe cache, request matching, popularity, favorites.
local ADDON, EB = ...
EnchantBroker = EB

EB.DEDUP = 600                 -- one person asking for the same enchant counts once per 10 minutes
EB.AD_COUNT = 5                -- most enchants an ad can list (the setting picks 1-5, default 3)

-- (the user's own settings of 2026-12-28; the Defaults button in Options goes back to these)
local DEFAULTS = {
	trade = true, tradeMin = 5, tradeMax = 10,      -- minutes between Trade ads (random in range)
	yell = false, yellMin = 10, yellMax = 20,       -- minutes between yells
	adCount = 3,                                    -- enchants listed in each ad
	linkBook = true,                                -- (old setting; every ad now has the book link)
	linkEnchants = true,                            -- show the listed enchants as clickable links in Trade
	customTrade = false,                            -- post your own ad text in Trade instead of the made-up one
	customYell = false,                             -- ...and when yelling
	adSound = true,                                 -- ping when an ad is ready to post

	reply = false,                                  -- answer whispers about enchants
	replyDelay = 3,                                 -- seconds before an automatic answer to a whisper
	inviteDelay = 3,                                -- seconds before an automatic invite
	offerDelay = 3,                                 -- seconds before whispering someone who asked in Trade
	replyJitter = true,                             -- add up to a second or two at random to that delay
	replyMissing = false,                           -- also whisper "Sorry, I don't have X" (off: only whisper about enchants I have)
	linkBookWhisper = true,                         -- add the Enchanting book link to general/slot answers
	replyWait = 180,                                -- seconds before answering the same person the same way again
	convo = true,                                   -- after you whisper someone, answer every enchant they ask about
	convoMinutes = 5,                               -- how long a conversation stays open after the last whisper
	convoSayNo = true,                              -- in a conversation, also say "Sorry, I don't have X"

	autoInvite = false,                             -- invite whisperers asking for an enchant I have (else suggest)
	autoInviteTrade = false,                        -- invite people asking in Trade for an enchant I have (never an advertiser)
	offer = false,                                  -- auto-whisper Trade requesters for enchants I have (else suggest)
	suggestTrade = true,                            -- list people asking in public chat as customers
	suggestLife = 1,                                -- minutes a customer stays in the list (whisper and Trade)
	customerSound = true,                           -- ping when a new customer shows up
	customerSoundIndex = 5,                         -- which sound (EB.CUSTOMER_SOUNDS), default Crafting chime

	maxFavorites = 10,                              -- how many of the most asked-for to star in the Enchanting book
	halfLifeDays = 3,                               -- popularity halves this often, so the list follows what's wanted now
	listenChannels = true,                          -- learn from Trade / General / LFG
	listenSay = true,                               -- learn from /say and /yell

	popOpen = false,                                -- pop the Enchanting window open on a request (off: user's choice)
	popSeconds = 10,                                -- ...for this long, then fade and close (unless pinned)

	openWithEnchanting = true,                      -- show the Enchanter Kit window whenever Enchanting is open

	net = true,                                     -- connect to other Enchanter Kit users: chat room and sharing
	useShared = true,                               -- let what they hear asked for count (a little) toward ads and stars
	roomInChat = false,                             -- also show the chat room in the normal chat window
	roomSound = false,                              -- ping on a new chat room message

	showMinimap = true,
	lockWindow = false,
	moveAside = true,                               -- step aside when a WoW window opens underneath
	scale = 0.9,
}
EB.DEFAULTS = DEFAULTS

-- every setting back to its default; what it learned, your ad picks and window spots stay
function EB.RestoreDefaults()
	for k, v in pairs(DEFAULTS) do EB.db.opts[k] = v end
	if EB.ApplyMinimapSetting then EB.ApplyMinimapSetting() end
	if EB.ApplyWindowSettings then EB.ApplyWindowSettings() end
	if EB.NetStep then EB.NetStep() end
	if EB.ApplyRoomInChat then EB.ApplyRoomInChat() end
	if EB.RefreshOptions then EB.RefreshOptions() end
	if EB.RefreshHub then EB.RefreshHub() end
	if EB.RefreshUI then EB.RefreshUI() end
end

-- Sounds for a new customer: subtle, enchanting-flavoured (sound kit IDs from the client's SoundKitConstants).
EB.CUSTOMER_SOUNDS = {
	{ name = "Enchant sparkle", kit = 254761 },   -- ENCHANTMENT_SELECTED
	{ name = "Enchant shimmer", kit = 254764 },   -- ENCHANTMENT_ENCHANT_ANIMATION_START
	{ name = "Rune chime",      kit = 166308 },   -- UI_RUNECARVING_SELECT_UPPER_RUNE
	{ name = "Soft rune",       kit = 166309 },   -- UI_RUNECARVING_SELECT_LOWER_RUNE
	{ name = "Crafting chime",  kit = 206515 },   -- UI_PROFESSION_CRAFTING_EXPECTED_QUALITY1
	{ name = "Recipe learned",  kit = 73919 },    -- UI_PROFESSIONS_NEW_RECIPE_LEARNED_TOAST
	{ name = "Whisper (old)",   kit = 3081 },     -- TELL_MESSAGE
}

-- Plays the chosen customer sound; if this client doesn't have it, the whisper sound instead.
function EB.PlayCustomerSound(index)
	if not PlaySound then return end
	local list = EB.CUSTOMER_SOUNDS
	local s = list[index or EB.db.opts.customerSoundIndex] or list[1]
	local ok, willPlay = pcall(PlaySound, s.kit)
	if not ok or willPlay == false then pcall(PlaySound, 3081) end
end

function EB.Print(...)
	print("|cffa335eeEnchanter Kit:|r", ...)
end

-- ---------------------------------------------------------------------------
-- Text helpers
-- ---------------------------------------------------------------------------

-- Lower-case, links -> their [text], no colours, only letters/digits, single spaces.
-- "2h"/"1h" become "twohander"/"onehander" so they survive the number/letter split ("2hwep", "+2 heal").
-- chat text without colour codes; links become [Name]
function EB.StripColors(text)
	text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	return (text:gsub("|H.-|h(.-)|h", "%1"))
end

function EB.Normalize(text)
	text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	text = text:gsub("|H.-|h%[?(.-)%]?|h", "%1")
	text = text:lower():gsub("'", "")
	text = text:gsub("%f[%w]2h", " twohander "):gsub("%f[%w]1h", " onehander ")
	text = text:gsub("(%d)(%a)", "%1 %2")            -- "15agi" -> "15 agi"
	text = text:gsub("[^%w]+", " ")
	text = text:gsub("^ +", ""):gsub(" +$", "")
	return " " .. text .. " "
end

local function hasWord(norm, phrase)
	return norm:find(" " .. phrase .. " ", 1, true) ~= nil
end
EB.HasWord = hasWord

-- Slot names as they appear in recipe names, and what players type for them.
local SLOTS = {
	{ key = "2h weapon", words = { "twohander", "two hander", "two hand", "two handed", "2 hand", "2 hander", "staff", "polearm" } },
	{ key = "weapon",    words = { "weapon", "wep", "wpn", "onehander", "one hand", "one handed", "mh", "main hand", "mainhand", "sword", "dagger", "daggers", "fist", "mace", "axe" } },
	{ key = "bracer",    words = { "bracer", "bracers", "wrist", "wrists", "bracers" } },
	{ key = "chest",     words = { "chest", "robe" } },
	{ key = "boots",     words = { "boots", "boot", "feet" } },
	{ key = "gloves",    words = { "gloves", "glove", "hands" } },
	{ key = "cloak",     words = { "cloak", "cape" } },
	{ key = "shield",    words = { "shield" } },
	{ key = "necklace",  words = { "necklace", "neck", "amulet" } },
	{ key = "off hand",  words = { "off hand", "offhand", "oh" } },
}
EB.SLOTS = SLOTS

local SLOT_TEXT = { ["2h weapon"] = "2H weapon", weapon = "weapon", bracer = "bracers", chest = "chest", boots = "boots",
	gloves = "gloves", cloak = "cloak", shield = "shield", necklace = "necklace", ["off hand"] = "off-hand" }

local function slotKey(slotText)
	slotText = EB.Normalize(slotText):sub(2, -2)
	if slotText:find("twohander") or slotText:find("two") then return "2h weapon" end
	for _, s in ipairs(SLOTS) do
		if slotText == s.key then return s.key end
		for _, w in ipairs(s.words) do
			if slotText == w then return s.key end
		end
	end
	return slotText
end

-- Which slot(s) a message names. Returns the set and how to say it back ("1H weapon").
-- "1h" means one-handers only; plain "weapon" can be either.
function EB.SlotsInMessage(norm)
	local found = {}
	for _, s in ipairs(SLOTS) do
		for _, w in ipairs(s.words) do
			if hasWord(norm, w) then found[s.key] = true break end
		end
	end
	local oneHand = hasWord(norm, "onehander") or hasWord(norm, "one hand") or hasWord(norm, "one handed")
		or hasWord(norm, "mh") or hasWord(norm, "main hand") or hasWord(norm, "mainhand")
		or hasWord(norm, "dagger") or hasWord(norm, "daggers") or hasWord(norm, "fist")
	local text
	if found["2h weapon"] then
		found["weapon"] = nil
		text = "2H weapon"
	elseif oneHand then
		text = "1H weapon"
	elseif found["weapon"] then
		found["2h weapon"] = true   -- "weapon" alone: either kind
		text = "weapon"
	end
	if not text then
		for _, s in ipairs(SLOTS) do if found[s.key] then text = SLOT_TEXT[s.key] break end end
	end
	return found, text
end

-- A recipe fits the slot(s) the message names. A "Weapon" enchant also goes on two-handers.
local function slotFits(recipeSlot, msgSlots)
	if not next(msgSlots) or not recipeSlot then return true end
	if msgSlots[recipeSlot] then return true end
	if recipeSlot == "weapon" and msgSlots["2h weapon"] then return true end
	return false
end

-- Stats: what players and the game call them. Longer phrases win ("fire resistance" before "fire").
local STAT_WORDS = {
	spellpower   = { "spell power", "spellpower", "spell damage", "spell dmg", "spelldmg", "sp", "spell", "magical spells" },
	healing      = { "healing power", "healing", "heal", "heals" },
	agility      = { "agility", "agi", "agil" },
	strength     = { "strength", "str", "strenght" },
	stamina      = { "stamina", "stam", "sta" },
	intellect    = { "intellect", "int", "intel" },
	spirit       = { "spirit", "spi", "spr", "spt" },
	allstats     = { "all stats", "all stat", "all attributes", "stats", "stat", "attributes" },
	weapondamage = { "weapon damage", "weapon dmg", "damage", "dmg" },
	armor        = { "armor", "armour", "ac" },
	defense      = { "defense", "defence", "def" },
	allres       = { "all resistances", "all resistance", "all resist", "all res", "resistances", "resistance", "resist", "res" },
	fireres      = { "fire resistance", "fire resist", "fire res" },
	natureres    = { "nature resistance", "nature resist", "nature res" },
	frostres     = { "frost resistance", "frost resist", "frost res" },
	shadowres    = { "shadow resistance", "shadow resist", "shadow res" },
	arcaneres    = { "arcane resistance", "arcane resist", "arcane res" },
	firedmg      = { "fire damage", "fire dmg", "fire power", "fire" },
	frostdmg     = { "frost damage", "frost dmg", "frost power", "frost" },
	shadowdmg    = { "shadow damage", "shadow dmg", "shadow power", "shadow" },
	naturedmg    = { "nature damage", "nature dmg", "nature power", "nature" },
	arcanedmg    = { "arcane damage", "arcane dmg", "arcane power", "arcane" },
	holydmg      = { "holy damage", "holy dmg", "holy power", "holy" },
	mp5          = { "mana per 5 sec", "mana per 5", "mana regeneration", "mana regen", "mp5", "mana" },
	health       = { "health", "hp" },
	haste        = { "attack speed", "haste" },
	dodge        = { "dodge" },
	block        = { "block" },
	crit         = { "critical strike", "crit" },
	threat       = { "threat" },
	beastslaying = { "beastslaying", "beast slaying", "beastslayer" },
	elemental    = { "elemental slayer", "elemental slaying" },
	fishing      = { "fishing" },
	herbalism    = { "herbalism", "herb" },
	mining       = { "mining" },
	skinning     = { "skinning" },
}
local STAT_TEXT = {
	spellpower = "spell power", healing = "healing", agility = "agility", strength = "strength", stamina = "stamina",
	intellect = "intellect", spirit = "spirit", allstats = "all stats", weapondamage = "weapon damage", armor = "armor",
	defense = "defense", allres = "all resistances", fireres = "fire resistance", natureres = "nature resistance",
	frostres = "frost resistance", shadowres = "shadow resistance", arcaneres = "arcane resistance", firedmg = "fire damage",
	frostdmg = "frost damage", shadowdmg = "shadow damage", naturedmg = "nature damage", arcanedmg = "arcane damage",
	holydmg = "holy damage", mp5 = "mana per 5", health = "health", haste = "attack speed", dodge = "dodge", block = "block",
	crit = "crit", threat = "threat", beastslaying = "beastslaying", elemental = "elemental slaying", fishing = "fishing",
	herbalism = "herbalism", mining = "mining", skinning = "skinning",
}
EB.STAT_TEXT = STAT_TEXT

local STAT_LIST = {}   -- { tokens = {..}, canon = .. }, longest first
for canon, words in pairs(STAT_WORDS) do
	for _, w in ipairs(words) do
		local t = {}
		for tok in w:gmatch("%S+") do t[#t + 1] = tok end
		STAT_LIST[#STAT_LIST + 1] = { tokens = t, canon = canon }
	end
end
table.sort(STAT_LIST, function(a, b) return #a.tokens > #b.tokens end)

local function tokenize(norm)
	local t = {}
	for w in norm:gmatch("%S+") do t[#t + 1] = w end
	return t
end

-- Stat starting at token i: canon, number of tokens.
local function statAt(tok, i)
	for _, s in ipairs(STAT_LIST) do
		local n = #s.tokens
		local ok = true
		for k = 1, n do
			if tok[i + k - 1] ~= s.tokens[k] then ok = false break end
		end
		if ok then return s.canon, n end
	end
end

-- Stat ending at token i ("Arcane Damage +20").
local function statEndingAt(tok, i)
	for _, s in ipairs(STAT_LIST) do
		local n = #s.tokens
		if i - n + 1 >= 1 then
			local ok = true
			for k = 1, n do
				if tok[i - n + k] ~= s.tokens[k] then ok = false break end
			end
			if ok then return s.canon, n end
		end
	end
end

-- Little words between a number and its stat: "+4 to all stats", "Agility by 25", "by up to 30".
local FILLER = { to = true, by = true, up = true, of = true, additional = true, extra = true, ["for"] = false }

-- Number + stat pairs in normalized text: "15 25 agi" -> {15 agility}, {25 agility}; "arcane damage 20" -> {20 arcane}.
-- Also returns the stats named without a number.
function EB.ParseStats(norm)
	local tok = tokenize(norm)
	local pairsOut, used = {}, {}
	local i = 1
	while i <= #tok do
		if tok[i]:match("^%d+$") then
			-- run of numbers ("15 25 agi")
			local j = i
			while tok[j + 1] and tok[j + 1]:match("^%d+$") do j = j + 1 end
			local a = j + 1
			while tok[a] and FILLER[tok[a]] do a = a + 1 end
			local canon, n = statAt(tok, a)
			if canon then
				for k = a, a + n - 1 do used[k] = true end
			else
				local b = i - 1
				while tok[b] and FILLER[tok[b]] do b = b - 1 end
				canon, n = statEndingAt(tok, b)
				if canon and not used[b] then
					for k = b - n + 1, b do used[k] = true end
				else
					canon = nil
				end
			end
			if canon then
				for k = i, j do pairsOut[#pairsOut + 1] = { n = tonumber(tok[k]), s = canon } end
			end
			i = j + 1
		else
			i = i + 1
		end
	end
	-- stats named without a number
	local bare = {}
	i = 1
	while i <= #tok do
		if not used[i] then
			local canon, n = statAt(tok, i)
			if canon then
				bare[canon] = true
				i = i + n
			else
				i = i + 1
			end
		else
			i = i + 1
		end
	end
	return pairsOut, bare
end

-- Effect words players use for a few enchants.
local NICKNAMES = {
	["minor speed"] = { "ms", "run speed", "runspeed" },
	["crusader"] = { "crus" },
	["lifestealing"] = { "lifesteal", "life steal" },
	["demonslaying"] = { "demonslayer" },
}
local MODIFIERS = { minor = true, lesser = true, greater = true, superior = true, major = true, mighty = true, excellent = true, inferior = true }

-- "Enchant 2H Weapon - Major Agility" -> "2h weapon", "major agility"
function EB.ParseRecipeName(name)
	local rest = name:gsub("^[Ee]nchant%s+", "")
	local slot, effect = rest:match("^(.-)%s+%-%s+(.+)$")
	if not slot then return nil, EB.Normalize(rest):sub(2, -2) end
	return slotKey(slot), EB.Normalize(effect):sub(2, -2)
end

-- ---------------------------------------------------------------------------
-- Recipe cache (filled whenever the Enchanting window is open)
-- ---------------------------------------------------------------------------

function EB.RecipeStats(id, name, desc)
	local text = EB.EFFECTS and EB.EFFECTS[id]
	local stats = EB.ParseStats(EB.Normalize(text or desc or ""))
	-- trust the recipe's own name for resistance type ("Lesser Fire Resistance")
	local element = name:lower():match("(%a+) resistance")
	if element and STAT_WORDS[element .. "res"] then
		for _, p in ipairs(stats) do if p.s:find("res$") then p.s = element .. "res" end end
	end
	return stats, text
end

function EB.AddRecipe(id, name, learned, desc, link, trivial)
	local slot, effect = EB.ParseRecipeName(name)
	local stats, effectText = EB.RecipeStats(id, name, desc)
	-- named enchants ("Crusader", "Fiery Weapon") have no stat word in their name
	local namePairs, bare = EB.ParseStats(" " .. effect .. " ")
	local named = #namePairs == 0 and next(bare) == nil
	local aliases = {}
	for _, a in ipairs(NICKNAMES[effect] or {}) do aliases[#aliases + 1] = a end
	-- "fiery weapon" -> "fiery", "lotus claw" -> "lotus"
	local first = effect:match("^(%a+) %a+$")
	if named and first and not MODIFIERS[first] then aliases[#aliases + 1] = first end
	-- people drop "power": "lesser healing" = Lesser Healing Power
	local short = effect:match("^(.+) power$")
	if short then aliases[#aliases + 1] = short end
	EB.db.recipes[id] = {
		name = name, slot = slot, effect = effect, learned = learned and true or false,
		stats = stats, effectText = effectText, named = named,
		aliases = aliases, link = link, trivial = trivial or 0,
	}
end

-- your own Enchanting window; someone else's, opened from a chat link, doesn't count
function EB.IsEnchantingOpen()
	if not C_TradeSkillUI or not C_TradeSkillUI.GetBaseProfessionInfo then return false end
	if C_TradeSkillUI.IsTradeSkillLinked and C_TradeSkillUI.IsTradeSkillLinked() then return false end
	local ok, info = pcall(C_TradeSkillUI.GetBaseProfessionInfo)
	if not ok or not info then return false end
	if info.professionID == 333 then return true end
	if Enum and Enum.Profession and Enum.Profession.Enchanting and info.profession == Enum.Profession.Enchanting then return true end
	local n = info.professionName or info.parentProfessionName or ""
	return n:lower():find("enchant") ~= nil
end

local justLearned = {}   -- recipe -> when the game said you learned it

-- The game says you learned a recipe: note it right away, without waiting for the Enchanting window.
function EB.LearnRecipe(id)
	local s = type(id) == "number" and EB.SOURCES and EB.SOURCES[id]
	if not s or not EB.enabled or EB.IsGuest() then return false end
	justLearned[id] = GetTime()
	EB.db.known[id] = true
	-- a book that was never read stays unread, so you're still asked to open it
	if s.n:find("^Enchant ") and EB.HasLearned() then
		local r = EB.db.recipes[id]
		if r then
			r.learned = true
		else
			local ok, link = pcall(function() return C_TradeSkillUI.GetRecipeLink(id) end)
			EB.AddRecipe(id, s.n, true, nil, ok and type(link) == "string" and link or nil)
		end
	end
	if EB.RefreshMissing then EB.RefreshMissing() end
	if EB.RefreshUI then EB.RefreshUI() end
	if EB.RefreshOptions then EB.RefreshOptions() end
	return true
end

-- Learned Enchanting itself (Apprentice): after dropping it, the old book no longer counts.
-- Only when the skill really is back at the start, so nothing is lost to a stray event.
function EB.LearnedEnchanting()
	C_Timer.After(1, function()
		local skill = EB.EnchantingSkill()
		if not EB.db or skill < 1 or skill > 5 then return end
		local function fresh(id) return justLearned[id] and GetTime() - justLearned[id] < 10 end
		for id in pairs(EB.db.known) do if not fresh(id) then EB.db.known[id] = nil end end
		for id, r in pairs(EB.db.recipes) do if r.learned and not fresh(id) then r.learned = false end end
		if EB.RefreshMissing then EB.RefreshMissing() end
		if EB.RefreshUI then EB.RefreshUI() end
	end)
end

function EB.ScanRecipes()
	if not EB.IsEnchantingOpen() then return false end
	if C_TradeSkillUI.IsNPCCrafting and C_TradeSkillUI.IsNPCCrafting() then return false end
	if C_TradeSkillUI.IsTradeSkillLinked and C_TradeSkillUI.IsTradeSkillLinked() then return false end
	local getIDs = C_TradeSkillUI.GetAllRecipeIDs or C_TradeSkillUI.GetFilteredRecipeIDs
	local ids = getIDs and getIDs()
	if not ids or #ids == 0 then return false end
	local learnedCount = 0
	for _, id in ipairs(ids) do
		local info = C_TradeSkillUI.GetRecipeInfo(id)
		-- a recipe learned a moment ago may still read as unlearned
		local learned = info and (info.learned or (justLearned[id] and GetTime() - justLearned[id] < 10)) and true or false
		if info then EB.db.known[id] = learned or nil end
		if info and info.name and info.name:lower():find("^enchant") then
			local desc
			if not (EB.EFFECTS and EB.EFFECTS[id]) then
				if C_TradeSkillUI.GetRecipeDescription then
					local ok, d = pcall(C_TradeSkillUI.GetRecipeDescription, id, {})
					if ok then desc = d end
				end
				if (not desc or desc == "") and C_Spell and C_Spell.GetSpellDescription then
					desc = C_Spell.GetSpellDescription(id)
				end
			end
			local link = info.hyperlink
			if not link and C_TradeSkillUI.GetRecipeLink then link = C_TradeSkillUI.GetRecipeLink(id) end
			EB.AddRecipe(id, info.name, learned, desc, link, info.maxTrivialLevel)
			if learned then learnedCount = learnedCount + 1 end
		end
	end
	EB.FindBookLink()
	EB.scanned = true
	return true, learnedCount
end

-- ---------------------------------------------------------------------------
-- Your Enchanting book as a clickable link ([Enchanting]): people click it to browse everything you know.
-- ---------------------------------------------------------------------------

local function goodLink(l) return type(l) == "string" and l:find("|H", 1, true) ~= nil end

-- From the profession window (Blizzard's own "link" button does this). Only while Enchanting is open.
function EB.BookLinkFromWindow()
	if not (C_TradeSkillUI and C_TradeSkillUI.GetTradeSkillListLink) or not EB.IsEnchantingOpen() then return nil, "window not open" end
	if C_TradeSkillUI.IsTradeSkillLinked and C_TradeSkillUI.IsTradeSkillLinked() then return nil, "viewing someone else's book" end
	local ok, link = pcall(C_TradeSkillUI.GetTradeSkillListLink)
	if not ok then return nil, "error: " .. tostring(link) end
	if goodLink(link) then return link end
	return nil, "returned " .. tostring(link)
end

-- From the spellbook, like the Professions book does. Works without opening anything.
function EB.BookLinkFromSpellbook()
	if not (GetProfessions and GetProfessionInfo and C_SpellBook and C_SpellBook.GetSpellBookItemTradeSkillLink) then
		return nil, "API missing"
	end
	local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
	local prof1, prof2 = GetProfessions()
	local why = "Enchanting not found in your professions"
	for _, index in pairs({ prof1, prof2 }) do
		local ok, name, _, _, _, numSpells, spellOffset, skillLine = pcall(GetProfessionInfo, index)
		if ok and (skillLine == 333 or (type(name) == "string" and name:lower():find("enchant"))) then
			why = "no link on the Enchanting spell"
			for i = 1, math.max(numSpells or 1, 1) do
				local ok2, link = pcall(C_SpellBook.GetSpellBookItemTradeSkillLink, (spellOffset or 0) + i, bank)
				if ok2 and goodLink(link) then return link end
				if not ok2 then why = "error: " .. tostring(link) end
			end
		end
	end
	return nil, why
end

function EB.FindBookLink()
	local link = EB.BookLinkFromWindow() or EB.BookLinkFromSpellbook()
	if link then EB.db.bookLink = link end
	return EB.db.bookLink
end

-- Recipes saved by an older version have no stats yet; work them out from the name and the bundled data.
function EB.UpgradeRecipes()
	for id, r in pairs(EB.db.recipes) do
		if not r.stats then EB.AddRecipe(id, r.name, r.learned, nil, r.link, r.trivial) end
	end
end

-- ---------------------------------------------------------------------------
-- Matching chat text to enchants
--
-- Exact only. "+35 sp 1h" matches an enchant that gives 35 spell power to a one-hander, nothing else.
-- When no enchant fits, the request is reported back as "unknown" so the reply can say no.
-- ---------------------------------------------------------------------------

local function primaryStat(r)
	for _, p in ipairs(r.stats or {}) do if p.s == "healing" then return "healing" end end
	return r.stats and r.stats[1] and r.stats[1].s
end

local function wordCount(s) return select(2, s:gsub("%S+", "")) end

-- Returns: recipe IDs asked for, normalized text, slot set, info
--   info.specific  - they asked for a particular enchant (a number + stat, an enchant name, or a stat + slot)
--   info.unknown   - what they asked for that no enchant matches, as text ("+35 spell power")
--   info.slotText  - the slot as they said it ("1H weapon")
-- Talk about class buffs, consumables or groups ("LF priest for stam/spirit buff", "WTB stamina scroll"):
-- not an enchant request unless they also name enchanting or a gear slot.
local NOT_ENCHANT = { "buff", "buffs", "priest", "mage", "druid", "paladin", "pally", "shaman", "warlock", "fort", "fortitude",
	"prayer", "motw", "gotw", "mark of the wild", "kings", "salv", "salvation", "arcane intellect", "arcane int", "int buff",
	"water", "food", "portal", "summon", "summons", "scroll", "scrolls", "potion", "potions", "pot", "pots", "elixir",
	"flask", "healer", "tank", "lfg", "lfm", "group", "raid", "dungeon", "quest" }

-- a single plain stat word ("spirit", "stamina") on its own names no particular enchant
local function isPlainStat(phrase)
	local pairs_, bare = EB.ParseStats(" " .. phrase .. " ")
	if #pairs_ > 0 then return false end
	local n = 0
	for _ in pairs(bare) do n = n + 1 end
	return n == 1 and not phrase:find(" ")
end

function EB.MatchEnchants(text)
	local norm = EB.Normalize(text)
	local slots, slotText = EB.SlotsInMessage(norm)
	local msgPairs, bare = EB.ParseStats(norm)
	if not next(slots) and not EB.MentionsEnchanting(norm) then
		for _, w in ipairs(NOT_ENCHANT) do
			if hasWord(norm, w) then
				return {}, norm, slots, { specific = false, unknown = {}, slotText = slotText }
			end
		end
	end
	local recipes = EB.db.recipes
	local anySlot = next(slots) ~= nil

	local shared = {}
	for _, r in pairs(recipes) do
		if r.effect then shared[r.effect] = (shared[r.effect] or 0) + 1 end
	end

	local best = {}
	local function add(key, score, id)
		local b = best[key]
		if not b or score > b.score then best[key] = { score = score, ids = { id } }
		elseif score == b.score then b.ids[#b.ids + 1] = id end
	end

	-- They gave a number for one of this recipe's stats, but not this recipe's number.
	local function numberConflict(r)
		local statGiven, exact = false, false
		for _, mp in ipairs(msgPairs) do
			for _, rp in ipairs(r.stats or {}) do
				if rp.s == mp.s then
					statGiven = true
					if rp.n == mp.n then exact = true end
				end
			end
		end
		return statGiven and not exact
	end

	for id, r in pairs(recipes) do
		-- 1. number + stat, exactly ("+7 agi gloves")
		if slotFits(r.slot, slots) then
			for pi, mp in ipairs(msgPairs) do
				for _, rp in ipairs(r.stats or {}) do
					if rp.s == mp.s and rp.n == mp.n then add("#" .. pi, 10, id) end
				end
			end
		end
		-- 2. the enchant's name ("crusader", "fiery", "greater agility")
		local phrase
		if r.effect and r.effect ~= "" and hasWord(norm, r.effect) then phrase = r.effect end
		if not phrase then
			for _, a in ipairs(r.aliases or {}) do
				if hasWord(norm, a) then phrase = a break end
			end
		end
		-- "spirit" alone (no slot, no number, no enchanting) isn't "Boots - Spirit"
		if phrase and not anySlot and #msgPairs == 0 and isPlainStat(phrase) and not EB.MentionsEnchanting(norm) then
			phrase = nil
		end
		if phrase then
			-- a one-of-a-kind name like Crusader ignores the slot ("+7 agi gloves and crusader")
			local fits = (r.named and shared[r.effect] == 1) or slotFits(r.slot, slots)
			if fits and not numberConflict(r) then
				add(phrase, 5 + wordCount(phrase) + ((anySlot and slots[r.slot]) and 1 or 0), id)
			end
		end
	end

	-- 3. a stat and a slot, no number ("lf sp 1h")
	local triedBare = false
	if not next(best) and #msgPairs == 0 and anySlot and next(bare) then
		triedBare = true
		-- "sp staff" / "sp 2h": they want the two-hander version; a one-hand "Weapon" enchant only
		-- counts when no two-hander one exists for that stat
		local only2h = slots["2h weapon"] and not slots["weapon"]
		local has2h = {}
		if only2h then
			for _, r in pairs(recipes) do
				local p = primaryStat(r)
				if p and r.slot == "2h weapon" then has2h[p] = true end
			end
		end
		for id, r in pairs(recipes) do
			local p = primaryStat(r)
			if p and bare[p] and slotFits(r.slot, slots) and not (only2h and r.slot == "weapon" and has2h[p]) then
				add("bare:" .. p, 3, id)
			end
		end
	end

	-- Drop name matches inside a longer matched name ("agility" inside "greater agility").
	local result, seen = {}, {}
	for key, b in pairs(best) do
		local covered = false
		if key:sub(1, 1) ~= "#" and key:sub(1, 5) ~= "bare:" then
			for other in pairs(best) do
				if other ~= key and #other > #key and (" " .. other .. " "):find(" " .. key .. " ", 1, true) then
					covered = true break
				end
			end
		end
		if not covered then
			for _, id in ipairs(b.ids) do
				if not seen[id] then seen[id] = true result[#result + 1] = id end
			end
		end
	end
	table.sort(result, function(a, b) return recipes[a].name < recipes[b].name end)

	-- What they asked for that nothing matched.
	local unknown = {}
	for _, mp in ipairs(msgPairs) do
		local found = false
		for _, id in ipairs(result) do
			for _, rp in ipairs(recipes[id].stats or {}) do
				if rp.s == mp.s and rp.n == mp.n then found = true end
			end
		end
		if not found then unknown[#unknown + 1] = ("+%d %s"):format(mp.n, STAT_TEXT[mp.s] or mp.s) end
	end
	if triedBare and #result == 0 then
		for s in pairs(bare) do unknown[#unknown + 1] = STAT_TEXT[s] or s end
		table.sort(unknown)
	end

	local info = {
		specific = #result > 0 or #unknown > 0,
		unknown = unknown,
		slotText = slotText,
	}
	return result, norm, slots, info
end

local REQUEST_WORDS = { "lf", "lfm", "looking for", "wtb", "need", "needs", "needing", "anyone", "any1", "anybody",
	"who can", "can someone", "can any", "can anyone", "who has", "who got", "any enchanter", "enchanter",
	"want", "buying", "pay", "paying", "tip", "will tip" }
local NOT_REQUEST = { "lfw", "wts", "selling", "i can do", "can do", "i have", "i got", "my mats", "your mats", "ur mats", "free enchants",
	-- other enchanters wanting customers to level their skill
	"own mats", "your own", "level my", "lvl my", "leveling my", "levelling my", "skill up", "skilling", "skillup",
	"help me level", "no tips", "tips appreciated", "tips welcome", "tip appreciated", "legacy point", "will port", "port to you",
	-- advertising lines (this addon's own ads, from you or anyone else using it)
	"all my enchants", "lf customers", "more whisper me", "have mats whisper me", "whisper me for an invite", "need an enchant i do" }

-- true for an enchanter's ad rather than a request
function EB.LooksLikeAd(norm)
	for _, w in ipairs(NOT_REQUEST) do if hasWord(norm, w) then return true end end
	return false
end

function EB.LooksLikeRequest(norm, raw)
	-- someone linking their own profession book is an enchanter advertising, not a customer
	if raw and raw:find("|Htrade:", 1, true) then return false end
	if EB.LooksLikeAd(norm) then return false end
	for _, w in ipairs(REQUEST_WORDS) do if hasWord(norm, w) then return true end end
	return raw ~= nil and raw:find("?", 1, true) ~= nil
end

-- Is this message someone asking for an enchant, beyond doubt? (For automatic invites, and so that a clear
-- request like "LF crusader, my mats" isn't taken for an ad.) Three steps:
--   1. any sure sign of an enchanter looking for customers, or of someone buying something else: not asking;
--   2. it opens with asking words ("LF", "WTB", "can anyone", "who has"...): asking;
--   3. otherwise softer signs of an ad say no, and asking words anywhere say yes.
-- Anything unsure is not asking: that person can still be listed as a customer, just not invited.
local SELLER = { "lfw", "wts", "selling", "sale", "lf work", "looking for work", "work", "lf customers", "lf buyers", "lf tips", "lf people", "lf ppl",
	"lf anyone", "lf any1", "lf someone who", "lf someone that", "lf some1 who", "lf more", "looking for customers", "looking for people", "looking for ppl", "looking for anyone",
	"looking for any1", "looking for buyers", "looking for someone who", "looking for someone that", "looking to", "customers", "customer", "buyers", "buyer", "orders", "lf1m", "lf2m", "lf3m", "lf4m", "need tips", "need gold", "need money",
	"enchanter here", "enchanter lfw", "enchanter lf", "enchanter looking", "enchanter for hire", "enchanter available", "enchanter open",
	"enchanter on duty", "on duty", "for hire", "service", "services", "enchanting here", "enchants here", "enchants available", "enchanting available",
	"anyone need", "anyone needs", "anyone needing", "any1 need", "any1 needs", "any1 needing", "anybody need", "anybody needs", "anybody needing",
	"any one need", "who needs", "who need", "who wants", "who want", "who is looking", "whos looking", "anyone want", "anyone wants", "anyone wanting",
	"any1 want", "any1 wants", "anybody want", "anybody wants", "anyone looking", "any1 looking", "anybody looking", "anyone use", "any1 use", "anyone who",
	"people needing", "ppl needing", "people who", "ppl who", "people that", "ppl that", "that needs", "that need", "that wants", "that want",
	"who needs it", "if you need", "if u need", "if anyone needs", "if anyone need", "you need", "u need", "do you need", "do u need", "do you want",
	"do u want", "you want", "u want", "your mats", "ur mats", "own mats", "your own", "your gold", "ur gold", "your weapon", "your wep", "ur wep",
	"ur weapon", "your gear", "your item", "your chest", "your boots", "tips welcome", "tips appreciated", "tip appreciated", "no tips", "tips only",
	"tip based", "free enchants", "for free", "level my", "lvl my", "leveling my", "levelling my", "leveling enchanting", "levelling enchanting",
	"lvling enchanting", "skill up", "skill ups", "skillup", "skillups", "skilling", "skill points", "help me level", "all my enchants", "my enchants",
	"my enchanting", "my list", "full list", "mat list", "price list", "extra mats", "my crusader", "i enchant", "ill enchant", "i will enchant",
	"will enchant", "i can do", "i can enchant", "i do", "we can", "we do", "ive got", "i got", "i have", "got it", "have it", "got the formula",
	"got the recipe", "have the formula", "have the recipe", "formula", "recipe", "recipes", "pattern", "plans", "max enchanter", "maxed enchanter",
	"300 enchanter", "enchanter 300", "cheap", "cheapest", "fee", "come get", "get your", "whisper me for", "more whisper me", "have mats whisper me",
	"need an enchant i do", "legacy point", "will port", "port to you", "while i wait", "also doing", "shard", "shards", "dust", "essence", "essences",
	"guild", "recruiting", "trainer", "train", "teach", "tailor", "blacksmith", "alchemist", "transmute", "bar", "bars", "rod", "ubrs", "lbrs", "better than", "not buying", "just asking", "tell me", "de", "disenchant", "disenchants", "disenchanting", "disenchanted", "lf 2 m", "lf 1 m", "lf 3 m", "lf 4 m", "lfm", "lfg", "dps", "tank", "healer", "heals" }
-- "I have mats" is a customer talking; taken out before the seller signs are looked for
local MY_MATS = { "i have all the mats", "i have the mats", "i have all mats", "i have mats", "i got all the mats", "i got the mats", "i got all mats",
	"i got mats", "ive got all the mats", "ive got the mats", "ive got mats", "i have my own mats", "i have own mats", "my own mats", "i have materials", "i have the materials" }
local OPENERS = { "lf", "lf1", "lf 1", "lfe", "looking for", "looking 4", "wtb", "buying", "want to buy", "i need", "who can", "who has", "who got",
	"can someone", "can some1", "can anyone", "can any1", "can anybody", "can any", "can i get", "could someone", "could anyone", "could any1",
	"any enchanter", "any enchanters", "any chanter", "any chanters", "any ench", "any enchs", "anyone have", "anyone has", "anyone got",
	"anyone able", "anyone do", "anyone can", "anyone with", "anyone in", "anyone on", "anyone around", "anyone online", "any1 have", "any1 has",
	"any1 got", "any1 able", "any1 do", "any1 can", "any1 with", "any1 in", "any1 on", "anybody have", "anybody has", "anybody got", "anybody able",
	"anybody do", "anybody can", "does anyone have", "does any1 have", "does anybody have", "is there an enchanter", "is there any enchanter",
	"is there a enchanter", "someone enchant", "some1 enchant", "seeking", "paying", "how much for", "enchanter needed", "enchanter wanted",
	"chanter needed", "enchanter with", "enchanter for", "would any", "would anyone", "would someone", "would some1", "can a", "can an", "can sum1",
	"some1 do", "someone do", "sum1 do", "some1 put", "someone put", "is there a chanter", "is there any chanter", "is there an chanter", "someone pls", "some1 pls", "someone please", "some1 plz", "someone plz" }
local FILLERS = { plz = true, pls = true, please = true, hey = true, hi = true, yo = true, ok = true, so = true, guys = true, hello = true, sup = true }
local ASKING = { "lf", "looking for", "wtb", "want to buy", "i need", "need an enchanter", "need a enchanter", "need enchanter", "need a chanter",
	"need someone", "need some1", "who can", "can someone", "can some1", "can anyone", "can any1", "can anybody", "any enchanter", "any enchanters",
	"any chanter", "any chanters", "anyone have", "anyone has", "anyone got", "any1 have", "any1 has", "any1 got", "anybody have", "anybody has",
	"anybody got", "who has", "who got", "anyone able", "any1 able", "is there an enchanter", "enchanter needed", "enchanter wanted" }
local SOFT_AD = { "offering", "offer", "for tips", "for tip", "for a tip", "free", "price", "prices", "i can", "doing", "can do", "have all", "got all",
	"all enchants", "most enchants", "available", "open", "my mats", "enchants for", "at the bank", "bank" }
-- signs of an ad that count even when the message opens like a request ("who can use a free fiery enchant?")
local AD_SIGNS = { "free", "cast", "casts", "casting", "no charge", "for tips", "on offer", "available", "offering", "doing", "the next", "first",
	"tonight", "tonite", "now at", "before i log", "logging", "log off", "few more", "one more", "more ppl", "more people", "dump", "run out",
	"one of the few", "from me", "to me", "come to", "come find", "bring", "your orbs", "your business", "your attention",
	"weapons to enchant", "to enchant your", "let me", "lets me", "confirm", "beat", "price", "prices", "half", "cheaper", "robbing", "spamming",
	"bored", "guinea", "win win", "line up", "compete", "say no", "reason not" }
local PAYING = { "tip", "tips", "tipping", "pay", "paying", "will tip", "budget" }
local NEED_SIGNS = { "my", "i", "tip", "tips", "tipping", "paying", "pay", "mats", "pls", "plz", "please", "enchanter", "chanter", "ench" }

local function startsWith(head, phrase) return head:sub(1, #phrase + 2) == " " .. phrase .. " " end

-- "on my sword", "enchant my cloak": the speaker's own gear, which only a customer talks about
local OWN_GEAR = { "for me", "enchant me", "ench me", "on my", "to my", "onto my", "enchant my", "ench my", "enchnat my", "chant my", "do my", "for my weapon", "for my wep", "for my sword",
	"for my chest", "for my boots", "for my cloak", "for my gloves", "for my bracers", "for my staff", "for my 2 h", "for my twohander", "for my offhand",
	"my sword", "my axe", "my mace", "my staff", "my dagger", "my daggers", "my bow", "my weapon", "my wep", "my twohander", "my onehander", "my offhand",
	"my chest", "my robe", "my boots", "my cloak", "my cape", "my gloves", "my bracers", "my bracer", "my shield" }
-- with their own gear named, only these still make it an enchanter's line (or a boast, or a thank-you)
local OWN_GEAR_NOT = { "lfw", "wts", "selling", "sold", "i can do", "i can enchant", "i enchant", "ill enchant", "i will enchant", "enchanter here", "enchanter lfw",
	"my enchants", "my enchanting", "all my enchants", "skill up", "skill ups", "skillup", "skillups", "free enchants", "trade me", "tip me", "trainer", "ubrs", "transmute", "level my", "lvl my", "leveling my", "levelling my", "lf customers", "customers", "just got", "finally got",
	"got my", "i got", "ive got", "now have", "proc", "procs", "thinking", "swap", "grats", "gz", "thanks", "thank", "thx", "ty for", "love", "loving", "check out", "look at", "lfg", "lfm", "guild",
	"recruiting", "de", "disenchant", "disenchanting", "formula", "recipe", "is it worth", "worth it", "better than", "or should", "should i" }
local OWN_GEAR_ASK = { "want", "wanna", "need", "needs", "needing", "lf", "wtb", "looking", "can", "could", "would", "anyone", "any1", "anybody", "someone", "some1",
	"sum1", "pls", "plz", "please", "enchanter", "enchanters", "chanter", "chanters", "tip", "tips", "tipping", "pay", "paying", "mats", "who", "get", "put" }
-- buying words that open a message: "your mats" and a price are then the buyer's talk, unless it's materials or a formula they're after
local BUY_OPENERS = { "wtb", "buying", "want to buy", "paying", "how much for", "how much is", "how much to" }
local BUY_NOT = { "orb", "orbs", "dust", "essence", "essences", "shard", "shards", "crystal", "crystals", "formula", "recipe", "recipes", "pattern", "rod", "enchanting mats",
	"enchant mats", "ench mats", "stack", "stacks", "each", "per", "lfw", "wts", "selling", "de", "disenchant", "guild", "lfg", "lfm", "customers", "will enchant",
	"your gold", "ur gold", "for free", "bar", "bars", "transmute", "rod", "trainer", "enchanter here", "i can do", "i enchant", "my enchants", "tips welcome", "tips appreciated" }
-- looking for an enchanter in so many words
local SEEK_OPEN = { "lf enchanter", "lf an enchanter", "lf a enchanter", "lf chanter", "lf a chanter", "lf ench", "lfe", "lf any enchanter", "looking for enchanter",
	"looking for an enchanter", "looking for a enchanter", "looking for chanter", "looking for a chanter", "lookin for chanter", "lookin for enchanter", "lookin for a chanter",
	"lookin for an enchanter", "need enchanter", "need an enchanter", "need a enchanter", "need a chanter", "need chanter", "need enchant", "need ench", "search enchanter",
	"i search enchanter", "i search an enchanter", "searching enchanter", "enchanter needed", "enchanter wanted", "chanter needed" }
local SEEK_ANY = { "any enchanter", "any enchanters", "any chanter", "any chanters" }
local SEEK_NOT = { "formula", "formulas", "teach", "sell me", "de", "disenchant", "disenchanting", "disenchants", "guild", "recruiting", "lfw", "wts", "selling", "customers", "trainer", "ubrs", "lbrs", "lfg", "lfm",
	"any enchanter want", "any enchanters want", "any enchanter need", "any enchanters need", "any enchanter know", "any enchanters know", "any enchanter have a spare",
	"any enchanter selling", "any enchanters selling", "better than", "rod", "transmute", "enchanter here", "enchanter lf", "enchanter lfw" }
-- words of someone who pays: an enchanter looking for customers never says them
local PAYER = { "will pay", "would pay", "happily pay", "i pay", "ill pay", "i will pay", "can pay", "paying", "will tip", "i tip", "ill tip", "i will tip", "tipping",
	"i give", "small tip", "good tip", "big tip", "nice tip", "tip included", "mats and tip", "mats n tip", "tip ready", "pay a fee", "pay well" }
local MAT_WORDS = { shard = true, shards = true, dust = true, dusts = true, essence = true, essences = true, orb = true, orbs = true, mats = true, materials = true,
	material = true, crystal = true, crystals = true }
-- "have 4 large brilliant shards", "got the dust": a customer saying what they bring. Read as "mats".
local function ownMats(norm)
	for _, verb in ipairs({ "have", "got", "with" }) do
		local from = 1
		while true do
			local a, b = norm:find(" " .. verb .. " ", from, true)
			if not a then break end
			local rest, n, stop = norm:sub(b + 1), 0, nil
			for word in rest:gmatch("%S+") do
				n = n + 1
				if MAT_WORDS[word] then stop = n break end
				if n >= 6 then break end
			end
			if stop then
				local e, k = b, 0
				for ws, we in rest:gmatch("()%S+()") do k = k + 1 if k == stop then e = b + we - 1 break end end
				norm = norm:sub(1, a) .. "mats" .. norm:sub(e + 1)
				b = a
			end
			from = b
		end
	end
	return norm
end

function EB.IsAsking(norm, raw)
	if type(raw) == "string" then
		-- only an enchanter can link an enchant or a profession book; an item link is someone buying or selling a thing
		if raw:find("|Henchant:", 1, true) or raw:find("|Htrade:", 1, true) or raw:find("|Hspell:", 1, true) or raw:find("|Hitem:", 1, true) then return false end
	end
	for _, w in ipairs(MY_MATS) do
		local at = norm:find(" " .. w .. " ", 1, true)
		if at then norm = norm:sub(1, at) .. "mats" .. norm:sub(at + #w + 1) end
	end
	-- their own gear ("crusader on my sword"): a customer, whatever else they say about free, tips or prices
	local own = false
	for _, w in ipairs(OWN_GEAR) do if hasWord(norm, w) then own = true break end end
	if own then
		local no = false
		for _, w in ipairs(OWN_GEAR_NOT) do if hasWord(norm, w) then no = true break end end
		if not no then
			if raw and raw:find("?", 1, true) then return true end
			for _, w in ipairs(OWN_GEAR_ASK) do if hasWord(norm, w) then return true end end
		end
	end
	-- "WTB crusader, your mats, name your price": opens as a buyer
	do
		local head = norm
		while true do
			local first = head:match("^ (%S+) ")
			if first and FILLERS[first] then head = head:sub(#first + 2) else break end
		end
		-- what a customer says about a formula or a price is not an enchanter's talk
		norm = norm:gsub(" you have the formula ", " "):gsub(" u have the formula ", " "):gsub(" your formula ", " "):gsub(" ur formula ", " ")
		norm = norm:gsub(" (with [%w ]-) formula ", " %1 "):gsub(" pst w price ", " "):gsub(" pst with price ", " "):gsub(" w price ", " "):gsub(" with price ", " ")
		norm = norm:gsub(" name ur price ", " "):gsub(" name your price ", " "):gsub(" ur price ", " "):gsub(" your price ", " ")
		local buying = false
		for _, w in ipairs(BUY_OPENERS) do if startsWith(head, w) then buying = true break end end
		for _, w in ipairs(PAYER) do if hasWord(norm, w) then buying = true break end end
		local seeking = false
		for _, w in ipairs(SEEK_OPEN) do if startsWith(head, w) then seeking = true break end end
		for _, w in ipairs(SEEK_ANY) do if hasWord(norm, w) then seeking = true break end end
		-- "Need an enchanter? I'm your guy": the question mark right after makes it an advert
		if seeking and type(raw) == "string" and raw:lower():find("^%s*need%s+an?%s+e?n?chant%a*%s*%?") then seeking = false end
		if seeking then
			local no = false
			for _, w in ipairs(SEEK_NOT) do if hasWord(norm, w) then no = true break end end
			if not no then return true end
		end
		if buying then
			local no = false
			for _, w in ipairs(BUY_NOT) do if hasWord(norm, w) then no = true break end end
			if not no then return true end
		end
	end
	norm = ownMats(norm)
	for _, w in ipairs(SELLER) do if hasWord(norm, w) then return false end end
	for _, w in ipairs(AD_SIGNS) do if hasWord(norm, w) then return false end end
	-- a price ("5g", "50s") with no word about tipping or paying is a seller's price
	if norm:find(" %d+ [gs] ") or norm:find(" %d+ gold ") or norm:find(" %d+ silver ") then
		local paying = false
		for _, w in ipairs(PAYING) do if hasWord(norm, w) then paying = true break end end
		if not paying then return false end
	end

	local head = norm
	while true do
		local first = head:match("^ (%S+) ")
		if first and FILLERS[first] then head = head:sub(#first + 2) else break end
	end
	-- "Need crusader on my sword" asks. "Need crusader? pst" and "Need crusader, fiery or agi - whisper me" are ads.
	if startsWith(head, "need") or startsWith(head, "needing") then
		-- "need +3 agi cloak, any1?" still asks
		local tail = norm:sub(-9)
		if tail:find(" any1 $") or tail:find(" anyone $") or norm:sub(-9) == " anybody " then return true end
		if raw and raw:find("?", 1, true) then return false end
		for _, w in ipairs(SOFT_AD) do if hasWord(norm, w) then return false end end
		for _, w in ipairs(NEED_SIGNS) do if hasWord(norm, w) then return true end end
		-- a bare "need +7 agi gloves": one thing wanted, nobody told to whisper
		if not hasWord(norm, "or") and not hasWord(norm, "whisper me") and not hasWord(norm, "w me") and not hasWord(norm, "pst me") and not hasWord(norm, "and") then return true end
		return false
	end
	if (head == " enchanter " or head == " chanter " or head == " enchanters " or head == " ench ") and raw and raw:find("?", 1, true) then return true end
	for _, w in ipairs(OPENERS) do if startsWith(head, w) then return true end end
	for _, w in ipairs(SOFT_AD) do if hasWord(norm, w) then return false end end
	for _, w in ipairs(ASKING) do if hasWord(norm, w) then return true end end
	return false
end

function EB.MentionsEnchanting(norm)
	return norm:find(" ench", 1, true) ~= nil or norm:find(" chant", 1, true) ~= nil or hasWord(norm, "ench")
end

-- ---------------------------------------------------------------------------
-- Popularity
-- ---------------------------------------------------------------------------

function EB.Score(id, now)
	local p = EB.db.pop[id]
	if not p then return 0 end
	now = now or time()
	return p.score * 0.5 ^ ((now - p.t) / (EB.db.opts.halfLifeDays * 86400))
end

-- Is this chat sender you? Forever sends "First Last" while UnitName may only give "First",
-- so the character's GUID decides whenever the event has one.
local function plainName(n) return (n:gsub("[%-%s]+", " "):lower()) end
function EB.IsMe(sender, guid)
	if type(guid) == "string" and guid ~= "" and UnitGUID and not (issecretvalue and issecretvalue(guid)) then
		return guid == UnitGUID("player")
	end
	if type(sender) ~= "string" then return false end
	local first, last = UnitName("player")
	if not first then return false end
	if plainName(sender) == plainName(first) or sender:match("^[^-]+") == first then return true end
	if type(last) == "string" and last ~= "" and plainName(sender) == plainName(first .. " " .. last) then return true end
	return false
end

-- Take your own ads, other enchanters' ads and non-enchant messages back out of the saved requests.
-- An enchant that had any is re-scored from the real requests that are left.
function EB.CleanDemand()
	local db, now = EB.db, time()
	if not db.asks then return 0 end
	local dropped = 0
	local canMatch = next(db.recipes) ~= nil
	for id, list in pairs(db.asks) do
		local keep = {}
		for _, a in ipairs(list) do
			local norm = EB.Normalize(a.msg or "")
			local bad = EB.IsMe(a.who) or EB.LooksLikeAd(norm)
			if not bad and canMatch and not EB.MentionsEnchanting(norm) then
				local ids, _, _, info = EB.MatchEnchants(a.msg or "")
				bad = #ids == 0 and not (info and info.specific)
			end
			if not bad then keep[#keep + 1] = a end
		end
		if #keep < #list then
			dropped = dropped + #list - #keep
			local score = 0
			for _, a in ipairs(keep) do score = score + 0.5 ^ ((now - a.t) / (db.opts.halfLifeDays * 86400)) end
			db.pop[id] = score > 0 and { score = score, t = now } or nil
			db.asks[id] = #keep > 0 and keep or nil
		end
	end
	return dropped
end

-- Count a request. Returns true if it counted (not a repeat from the same person).
function EB.AddDemand(id, sender, weight, now, text)
	now = now or time()
	local key = (sender or "?") .. "#" .. id
	EB.recent = EB.recent or {}
	if EB.recent[key] and now - EB.recent[key] < EB.DEDUP then return false end
	EB.recent[key] = now
	EB.db.pop[id] = { score = EB.Score(id, now) + (weight or 1), t = now }
	-- keep the last few messages behind each count, so you can see what people really asked
	if text then
		EB.db.asks = EB.db.asks or {}
		local list = EB.db.asks[id] or {}
		local plain = EB.StripColors and EB.StripColors(text) or text
		table.insert(list, 1, { t = now, who = (sender or "?"):match("^[^-]+"), msg = plain:sub(1, 120) })
		while #list > 5 do table.remove(list) end
		EB.db.asks[id] = list
	end
	return true
end

-- Learned enchants, most wanted first. Fills up with high-level ones when there is little data.
function EB.Ranked(onlyWanted)
	if EB.IsGuest() then return {} end
	local list, now = {}, time()
	for id, r in pairs(EB.db.recipes) do
		if r.learned then
			local s = EB.Score(id, now) + (EB.SharedBoost and EB.SharedBoost(id) or 0)
			if s > 0.01 or not onlyWanted then
				list[#list + 1] = { id = id, score = s, trivial = r.trivial or 0, name = r.name }
			end
		end
	end
	table.sort(list, function(a, b)
		if math.abs(a.score - b.score) > 0.001 then return a.score > b.score end
		if a.trivial ~= b.trivial then return a.trivial > b.trivial end
		return a.name < b.name
	end)
	return list
end

-- The 3 to advertise, in a fresh random order each time so the ad doesn't read the same.
function EB.AdPicks()
	local ranked = EB.Ranked(false)
	local picks = {}
	local noAd = EB.db.noAd or {}
	for _, e in ipairs(ranked) do
		if #picks >= EB.db.opts.adCount then break end
		if not noAd[e.id] then picks[#picks + 1] = e.id end
	end
	for i = #picks, 2, -1 do
		local j = math.random(i)
		picks[i], picks[j] = picks[j], picks[i]
	end
	return picks
end

-- ---------------------------------------------------------------------------
-- Favorites in the Enchanting book (only while the window is open)
-- ---------------------------------------------------------------------------

function EB.ApplyFavorites()
	if not EB.IsEnchantingOpen() or not C_TradeSkillUI.SetRecipeFavorite then return end
	local want = {}
	for i, e in ipairs(EB.Ranked(true)) do
		if i > EB.db.opts.maxFavorites then break end
		want[e.id] = true
	end
	local added, removed = 0, 0
	-- Un-star the ones we starred that fell out of the top. Stars you set yourself are left alone.
	for id in pairs(EB.db.autoFav) do
		if not want[id] then
			if C_TradeSkillUI.IsRecipeFavorite(id) then
				C_TradeSkillUI.SetRecipeFavorite(id, false)
				removed = removed + 1
			end
			EB.db.autoFav[id] = nil
		end
	end
	for id in pairs(want) do
		if not C_TradeSkillUI.IsRecipeFavorite(id) then
			C_TradeSkillUI.SetRecipeFavorite(id, true)
			EB.db.autoFav[id] = true
			added = added + 1
		end
	end
	if added + removed > 0 then
		EB.Print(("Favorites updated: +%d / -%d (top %d most asked-for)."):format(added, removed, EB.db.opts.maxFavorites))
	end
end

-- ---------------------------------------------------------------------------
-- Setup
-- ---------------------------------------------------------------------------

-- What belongs to this character (your recipes, your book link, the stars we set) lives in
-- EnchantBrokerCharDB; EB.db.recipes / .bookLink / .autoFav read and write it there.
local PER_CHAR = { recipes = true, bookLink = true, autoFav = true, customAd = true, guest = true, known = true }   -- customAd: your own ad text; guest: see IsGuest

local function guidInLink(link)
	return type(link) == "string" and link:match("Htrade:(Player%-[%w%-]-):") or nil
end

-- Older versions kept recipes for the whole account. Park them, then hand them to the character
-- they belong to (the one whose ID is in the saved book link, or the first one with Enchanting).
function EB.MigrateAccountRecipes(db, char)
	if rawget(db, "recipes") or rawget(db, "bookLink") or rawget(db, "autoFav") then
		db.legacy = db.legacy or {
			recipes = rawget(db, "recipes"), bookLink = rawget(db, "bookLink"), autoFav = rawget(db, "autoFav"),
			guid = guidInLink(rawget(db, "bookLink")),
		}
		rawset(db, "recipes", nil); rawset(db, "bookLink", nil); rawset(db, "autoFav", nil)
	end
	local L = db.legacy
	if L and next(char.recipes) == nil and L.guid and UnitGUID and L.guid == UnitGUID("player") then
		EB.TakeLegacy()
	end
end

function EB.TakeLegacy()
	local db, char = EnchantBrokerDB, EnchantBrokerCharDB
	local L = db and db.legacy
	if not L or next(char.recipes) ~= nil then return end
	if L.guid and UnitGUID and L.guid ~= UnitGUID("player") then return end
	char.recipes = L.recipes or {}
	char.bookLink = L.bookLink
	char.autoFav = L.autoFav or {}
	db.legacy = nil
end

function EB.InitDB()
	EnchantBrokerDB = EnchantBrokerDB or {}
	EnchantBrokerCharDB = EnchantBrokerCharDB or {}
	local db, char = EnchantBrokerDB, EnchantBrokerCharDB
	char.recipes = char.recipes or {}
	char.autoFav = char.autoFav or {}
	char.known = char.known or {}   -- every recipe learned, wands and oils too (recipes only holds enchants)
	EB.MigrateAccountRecipes(db, char)
	setmetatable(db, {
		__index = function(_, k) if PER_CHAR[k] then return EnchantBrokerCharDB[k] end end,
		__newindex = function(t, k, v) if PER_CHAR[k] then EnchantBrokerCharDB[k] = v else rawset(t, k, v) end end,
	})
	db.pop = db.pop or {}
	db.opts = db.opts or {}
	if db.opts.sound ~= nil then
		db.opts.adSound, db.opts.customerSound, db.opts.sound = db.opts.sound, db.opts.sound, nil
	end
	-- whispers only for enchants I have: switch off the old "Sorry, I don't have it" default once
	-- the pop-open Enchanting window was turned off by request; switch it off once for saved settings too
	if not db.opts.popOffMigrated then
		db.opts.popOpen = false
		db.opts.popOffMigrated = true
	end
	if not db.opts.onlyHaveMigrated then
		db.opts.replyMissing = false
		db.opts.onlyHaveMigrated = true
	end
	-- the repeat wait used to be in minutes
	if db.opts.replyCooldown then
		db.opts.replyWait = math.min(180, db.opts.replyCooldown * 60)
		db.opts.replyCooldown = nil
	end
	-- invites and Trade whispers used to share the answers' wait
	db.opts.inviteDelay = db.opts.inviteDelay or db.opts.replyDelay
	db.opts.offerDelay = db.opts.offerDelay or db.opts.replyDelay
	for k, v in pairs(DEFAULTS) do
		if db.opts[k] == nil then db.opts[k] = v end
	end
	db.ui = db.ui or {}
	db.say = db.say or {}   -- your own wording for the whispers (key from EB.SAY -> text); none = the default
	db.repNone = db.repNone or {}   -- recipe item -> true: seen on a vendor's list with no reputation line
	db.repSeen = db.repSeen or {}   -- recipe item -> { standing, faction name or nil }, read from item tooltips
	db.costSeen = db.costSeen or {} -- recipe item -> { [vendor] = { copper or nil, { { amount, token }, ... } } }, read at vendors
	db.netRep = db.netRep or {}     -- recipe item -> { [enchanter] = { standing, faction name or nil } }, told by others
	db.sightings = db.sightings or {}   -- recipe item with an unknown source -> where you or others saw it
	db.room = db.room or {}         -- the chat room's last messages
	db.noAd = db.noAd or {}         -- enchants you never want named in ads
	EB.db = db
	EB.UpgradeRecipes()
end

-- ---------------------------------------------------------------------------
-- Only for characters with Enchanting: everything stays hidden and quiet otherwise.
-- ---------------------------------------------------------------------------

EB.enabled = false
local ENCHANTING_SPELLS = { 7411, 7412, 7413, 13920, 28029, 51313 }

function EB.CharHasEnchanting()
	if GetProfessions and GetProfessionInfo then
		local p1, p2 = GetProfessions()
		for _, i in pairs({ p1, p2 }) do
			local ok, name, _, _, _, _, _, skillLine = pcall(GetProfessionInfo, i)
			if ok and (skillLine == 333 or (type(name) == "string" and name:lower():find("enchant"))) then return true end
		end
	end
	if IsPlayerSpell then
		for _, id in ipairs(ENCHANTING_SPELLS) do
			if IsPlayerSpell(id) then return true end
		end
	end
	return false
end

-- A character without Enchanting that typed /eb guest: it gets the chat room and sharing, no ads or customers.
function EB.IsGuest()
	return EB.db ~= nil and EB.db.guest == true and not EB.CharHasEnchanting()
end

EB.GUEST_NO_ADS = "Ads and customers need Enchanting. This character is a guest: the chat room and sharing work."
EB.NO_ENCHANTING = "This character doesn't have Enchanting, so Enchanter Kit stays off here. Type /eb guest to join the chat room anyway."

-- Turns the whole addon on or off for this character.
function EB.SetEnabled(on)
	on = on and true or false
	if on == EB.enabled then return end
	EB.enabled = on
	if on then
		if EB.IsGuest() then
			wipe(EB.due)
			wipe(EB.suggestions)
			-- no book to read: the addon's own list, all unlearned, so requests can still be counted and shared
			for id, s in pairs(EB.SOURCES or {}) do
				if s.n:find("^Enchant ") and not EB.db.recipes[id] then EB.AddRecipe(id, s.n, false) end
			end
		else
			EB.TakeLegacy()
			if EB.CreateUI then EB.CreateUI() end
		end
	else
		if EnchantBrokerFrame then EnchantBrokerFrame:Hide() end
		if EB.HideHub then EB.HideHub() end
	end
	if EB.ApplyMinimapSetting then EB.ApplyMinimapSetting() end
end

function EB.LeaveGuest()
	EB.db.guest = nil
	if not EB.HasLearned() then EB.db.recipes = {} end   -- the borrowed list; a real book is never thrown away
	EB.SetEnabled(false)
end

function EB.CheckEnchanting()
	-- a guest who learned Enchanting: start over as an enchanter
	if EB.db and EB.db.guest and EB.CharHasEnchanting() then EB.LeaveGuest() end
	if EB.CharHasEnchanting() or EB.IsEnchantingOpen() or EB.IsGuest() then
		EB.SetEnabled(true)
	else
		EB.SetEnabled(false)
	end
	return EB.enabled
end

-- Escape closes this window together with WoW's own windows (the game's own list for that, as Rogue Kit does)
function EB.ClosesWithWindows(f)
	local name = f:GetName()
	for _, n in ipairs(UISpecialFrames) do if n == name then return end end
	if name then tinsert(UISpecialFrames, name) end
end

function EB.Name(id)
	local r = EB.db.recipes[id]
	if not r then return "?" end
	return r.name:gsub("^Enchant%s+", "")
end

function EB.Link(id)
	local r = EB.db.recipes[id]
	return r and r.link or EB.Name(id)
end

-- can this character make it? (a guest can't, even with an old book saved)
function EB.Has(id)
	local r = EB.db.recipes[id]
	return r ~= nil and r.learned == true and not EB.IsGuest()
end

-- any recipe, wands and oils included
function EB.Knows(id)
	return EB.Has(id) or (EB.db.known[id] == true and not EB.IsGuest())
end

function EB.HasLearned()
	if EB.IsGuest() then return false end   -- also a character that dropped Enchanting: its old book stays saved but can't be used
	for _, r in pairs(EB.db.recipes) do if r.learned then return true end end
	return false
end
