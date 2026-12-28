--!strict
-- Mutations (2026-12-10): the colour / surface mutation every caught fish rolls. Most fish stay Normal (no mutation).
-- One table, one roll, one odds function: the catch odds the player sees come from M.Odds, the same numbers M.Roll draws
-- from, so the label can never disagree with the RNG. (vault "Fish Mutations & Sizes")
--
-- Each entry:
--   Id        saved in the bag record (rec.Va) and the fish's "Variant" attribute. Golden / Shadow / Prismatic are the
--             three variants from before 2026-12-10, same ids, so old saves need no migration.
--   Name      shown in the UI
--   Tier      Uncommon / Rare / VeryRare / Ultra (colour and reveal weight in the UI; M.Tiers)
--   N         base odds: 1 in N catches (before modifiers)
--   Mods      where and when it comes more often (multiplies the chance; see M.ModsOf):
--               Biome = { [biome] = x }, Weather = { [state] = x }, Night = x, Near = { [island] = x }, Starfall = x
--             Nothing is impossible: every mutation keeps its base odds everywhere, the mods only raise it.
--   (how it LOOKS: shared/MutationStyles, one entry per id; drawn by shared/MutationLook)
-- Value multipliers live in EconomyConfig.Mutation (economy numbers stay in one file); XP in EconomyConfig.MutationXP.
-- Adding a mutation: one entry here + one EconomyConfig.Mutation value + one MutationStyles look (the self-checks name
-- what is missing).
local M = {}

local function C(r: number, g: number, b: number): Color3 return Color3.fromRGB(r, g, b) end

M.Tiers = {
	Uncommon = { Rank = 1, Label = "UNCOMMON", Color = C(140, 220, 150) },
	Rare = { Rank = 2, Label = "RARE", Color = C(110, 180, 255) },
	VeryRare = { Rank = 3, Label = "VERY RARE", Color = C(200, 130, 255) },
	Ultra = { Rank = 4, Label = "ULTRA RARE", Color = C(255, 205, 90) },
}

local definitions = {
	-- ===== uncommon: a touch of surface, a few particles
	{ Id = "Silver", Name = "Silver", Tier = "Uncommon", N = 80 },
	{ Id = "Albino", Name = "Albino", Tier = "Uncommon", N = 120, Mods = { Biome = { UltraDeep = 2, SuperUltraDeep = 2 } } },
	{ Id = "Glowing", Name = "Glowing", Tier = "Uncommon", N = 150, Mods = { Biome = { MidDeep = 2, UltraDeep = 3, SuperUltraDeep = 3 }, Night = 1.5 } },
	{ Id = "Electric", Name = "Electric", Tier = "Uncommon", N = 250, Mods = { Weather = { Rain = 2, Thunder = 6, UltraStorm = 8 } } },
	-- ===== rare: the colour changes, a signature effect
	-- Shiny (2026-12-10, the user: Fisch-style): the whole fish in glowing Neon blocks; 1 in 100 like Fisch (was 1 in 45,
	-- Uncommon). Also an appraisal result that then stays for good: a bag record keeps it as the flag Sh = true beside
	-- its re-rollable mutation (Va), see server/Appraisal. A natural catch keeps Va = "Shiny" until it is appraised.
	{ Id = "Shiny", Name = "Shiny", Tier = "Rare", N = 100 },
	{ Id = "Golden", Name = "Golden", Tier = "Rare", N = 400 },
	{ Id = "Amber", Name = "Amber", Tier = "Rare", N = 700, Mods = { Biome = { UltraShallow = 1.5, Shallow = 1.5 }, Weather = { Sunny = 2 } } },
	{ Id = "Iced", Name = "Iced", Tier = "Rare", N = 700, Mods = { Biome = { Deep = 2, MidDeep = 2 }, Near = { Frostholm = 6 } } },
	{ Id = "Toxic", Name = "Toxic", Tier = "Rare", N = 800, Mods = { Weather = { Rain = 2 }, Near = { Sporehold = 6 } } },
	{ Id = "Shadow", Name = "Shadow", Tier = "Rare", N = 900, Mods = { Biome = { UltraDeep = 3, SuperUltraDeep = 4 }, Night = 2 } },

	{ Id = "Diamond", Name = "Diamond", Tier = "Rare", N = 2000 },
	{ Id = "Frozen", Name = "Frozen", Tier = "Rare", N = 2500, Mods = { Biome = { MidDeep = 2, UltraDeep = 2 }, Near = { Frostholm = 8 } } },
	-- ===== very rare: animated colour, geometry, light
	{ Id = "Prismatic", Name = "Prismatic", Tier = "VeryRare", N = 6000 },
	{ Id = "Rainbow", Name = "Rainbow", Tier = "VeryRare", N = 8000 },
	{ Id = "Crystal", Name = "Crystal", Tier = "VeryRare", N = 10000 },
	{ Id = "Magma", Name = "Magma", Tier = "VeryRare", N = 12000, Mods = { Biome = { SuperUltraDeep = 5 } } },
	{ Id = "Corrupted", Name = "Corrupted", Tier = "VeryRare", N = 15000, Mods = { Biome = { SuperUltraDeep = 3 } } },
	{ Id = "Celestial", Name = "Celestial", Tier = "Ultra", N = 150000, Mods = { Night = 2, Starfall = 5 } },   -- (2026-12-28, the user: as rare as Starfallen; was VeryRare, 1 in 25,000)
	-- ===== ultra rare: our own, from the game's lore and places
	{ Id = "Coralborn", Name = "Coralborn", Tier = "Ultra", N = 60000, Mods = { Biome = { UltraShallow = 2.5, Shallow = 2 } } },
	-- the fallen star the crater is named for (game lore): a fish that swam through the starfall
	{ Id = "Starfallen", Name = "Starfallen", Tier = "Ultra", N = 150000, Mods = { Starfall = 25, Night = 2 } },
	-- the storm wall round the world (game lore): only the worst weather charges it often
	{ Id = "Stormbound", Name = "Stormbound", Tier = "Ultra", N = 400000, Mods = { Weather = { Thunder = 4, UltraStorm = 10 } } },
	-- Keep both discoverable without an owner rod. Append so existing index positions stay stable.
	{ Id = "Sunblessed", Name = "Sunblessed", Tier = "Rare", N = 5000, Mods = { Weather = { Sunny = 3 } } },
	{ Id = "Blossom", Name = "Blossom", Tier = "Rare", N = 3000, Dish = 1.5 },
}
-- Preserve legacy catches, their original sort order, styles and sale values.
-- Only active IDs can be rolled, appraised, granted or shown in the index.
local legacy = {} :: { [string]: any }
M.List = {} :: { any }
M.ById = {} :: { [string]: any }
for i, m in definitions do
	m.Order = i
	if m.Id == "Glowing" or m.Id == "Prismatic" or m.Id == "Corrupted" or m.Id == "Coralborn" then
		legacy[m.Id] = m
	else
		table.insert(M.List, m)
		M.ById[m.Id] = m
	end
end

-- the island an island mod means is "near" within this many studs of its centre (FishingServer resolves the island)
M.NearRadius = 320
-- all mutation chances together never pass this: past it they are scaled down together (so a 4x rod in a storm at
-- Frostholm still lands mostly Normal fish), and the odds shown are the scaled ones
M.MaxTotal = 0.45
-- wild schools (FishSpawner, visual only) roll with these odds x this
M.WildMult = 0.5

-- ctx = { biome, state (weather), night (bool), near (island id), starfall (bool), mult (rod passive), test (Studio) }
function M.ModsOf(m: any, ctx: any): number
	local mods = m.Mods
	if not mods or not ctx then return 1 end
	local k = 1
	if mods.Biome and ctx.biome then k *= mods.Biome[ctx.biome] or 1 end
	if mods.Weather and ctx.state then k *= mods.Weather[ctx.state] or 1 end
	if mods.Night and ctx.night then k *= mods.Night end
	if mods.Near and ctx.near then k *= mods.Near[ctx.near] or 1 end
	if mods.Starfall and ctx.starfall then k *= mods.Starfall end
	return k
end

-- { [id] = chance } for this context, and the chance of Normal (no mutation). The one source of every mutation odds.
function M.Odds(ctx: any): ({ [string]: number }, number)
	local out, sum = {}, 0
	local mult = (ctx and ctx.mult) or 1
	local test = ctx and ctx.test   -- Studio test: { [id] = chance } replaces the table
	for _, m in M.List do
		local p = if test then (test[m.Id] or 0) else (1 / m.N) * M.ModsOf(m, ctx) * mult
		local sig = ctx and ctx.signature
		if not test and sig and sig.Id == m.Id and (not sig.Day or not ctx.night) then
			-- A floor, not another roll. Never overwrite another mutation or inflate displayed odds.
			p = math.max(p, ctx.storm and sig.Storm or sig.Chance)
		end
		out[m.Id] = p
		sum += p
	end
	if sum > M.MaxTotal and not test then
		local k = M.MaxTotal / sum
		for id, p in out do out[id] = p * k end
		sum = M.MaxTotal
	end
	return out, math.max(0, 1 - sum)
end

-- one uniform draw over the same table: the id, or nil for Normal
function M.Roll(rnd: Random, ctx: any): string?
	local odds = M.Odds(ctx)
	local u, acc = rnd:NextNumber(), 0
	for _, m in M.List do
		acc += odds[m.Id]
		if u < acc then return m.Id end
	end
	return nil
end

function M.Get(id: string?): any?
	return id and (M.ById[id] or legacy[id]) or nil
end

-- self-check: the table is sane and the odds add up, also at the most generous modifiers
do
	for _, m in M.List do
		assert(M.Tiers[m.Tier] and m.N >= 2 and m.Name, "Mutations: bad entry " .. tostring(m.Id))
	end
	for id, m in legacy do
		assert(M.Get(id) == m and not M.ById[id] and not M.Odds(nil)[id])
	end
	local _, normal = M.Odds(nil)
	assert(normal > 0.9, "Mutations: base odds leave too few Normal fish")
	local odds, n2 = M.Odds({ biome = "SuperUltraDeep", state = "UltraStorm", night = true, near = "Frostholm", starfall = true, mult = 4 })
	local s = 0
	for _, p in odds do s += p end
	assert(math.abs(s + n2 - 1) < 1e-9 and n2 >= 1 - M.MaxTotal - 1e-9, "Mutations: odds do not add up")
end

return M
