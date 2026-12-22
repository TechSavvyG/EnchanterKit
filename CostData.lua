-- Enchanter Kit: what vendors charge for each recipe item (recipe item ID -> cost), December 2026.
-- A number is copper; { amount, "token" } is a token or currency; { by = { [vendor] = cost } } differs per vendor.
-- Tokens: Forever vendor lists that agree with each other (WoW-Professions, MastercraftDB, gitm.gg, wow.gg).
-- Gold: list prices from the Forever client, checked against the same vendor lists.
-- What you see at a vendor yourself always wins (EB.db.costSeen).
local _, EB = ...

local function favor(n) return { n, "Merchant's Favor" } end
local centaur = { by = { Molkar = { 15, "Carved Centaur Totem" }, Gorhak = { 60, "Carved Centaur Totem" } } }

EB.COSTS = {
	-- gold
	[20758] = 500, [6342] = 300, [6346] = 400, [6349] = 500, [11039] = 800, [6377] = 1000, [11101] = 2500, [20752] = 3000,
	[11163] = 3000, [20753] = 4000, [11223] = 5800, [20754] = 10000, [16217] = 12000, [20755] = 20000, [16221] = 16000,
	[16224] = 20000, [22392] = 25000, [19446] = 30000, [19445] = 30000, [19444] = 30000, [16243] = 22000, [20757] = 40000,
	[20756] = 40000, [19447] = 60000, [20732] = 100000, [20733] = 100000, [19449] = 100000, [19448] = 80000,
	-- tokens
	[274424] = { 10, "Deadwood Tribal Beads" },
	[249486] = centaur, [249489] = centaur,
	-- Merchant's Favor
	[249476] = favor(45), [249477] = favor(45), [249478] = favor(45), [249479] = favor(45), [249480] = favor(45),
	[249481] = favor(45), [249482] = favor(45), [249483] = favor(45), [249484] = favor(45), [249485] = favor(45),
	[249493] = favor(120), [249494] = favor(120), [249495] = favor(120), [249496] = favor(120), [249502] = favor(120),
	[249503] = favor(120), [249504] = favor(120), [249505] = favor(120), [249506] = favor(120), [249507] = favor(120),
	[249508] = favor(120), [249509] = favor(120), [249510] = favor(120),
	[249537] = favor(180), [289560] = favor(180),
	[249525] = favor(240), [249526] = favor(240), [249529] = favor(240), [249530] = favor(240), [249532] = favor(240),
	[249534] = favor(240), [249535] = favor(240), [249536] = favor(240), [249538] = favor(240), [249539] = favor(240),
	[274393] = favor(240), [274394] = favor(240), [274398] = favor(240), [274399] = favor(240), [274401] = favor(240),
}

-- list prices nobody has confirmed at the vendor yet
EB.COST_UNSURE = { [6346] = true, [16221] = true, [16224] = true, [19444] = true, [19448] = true, [19449] = true }
