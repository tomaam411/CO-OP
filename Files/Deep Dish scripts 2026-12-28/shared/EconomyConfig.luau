--!strict
-- EconomyConfig: every number of the economy and progression in one place (vault "Economy & Progression").
-- The server (Economy) and the GUIs (Merchant, EconomyHUD) both read it, so the price a player sees is the price the
-- server charges. Nothing here trusts a client: the server recomputes every value from the saved records.
--   Value(rec)               coins a bag record sells for (species base x rarity x weight x mutation, clamped)
--   CatchXP(rec, isNew)      XP for landing that fish
--   Need(level)              XP from `level` to the next one;  LevelOf(xp) -> level, xp into it, xp needed
--   Rods / Baits / Boats     shop listings with Price and Req (requirements, see Check)
--   LevelReward(level)       what reaching that level pays;  Title(level)
--   Milestones / Discoveries (quests: QuestConfig)
-- Changing a number here rebalances fish already in bags too (values are computed at sale time, never stored).
local RS = game:GetService("ReplicatedStorage")
local CFG = require(RS:WaitForChild("FishConfig")) :: any
local F = require(RS:WaitForChild("FishingConfig")) :: any
local Gear = require(RS:WaitForChild("GearConfig")) :: any
local Rarity = require(RS:WaitForChild("Rarity")) :: any
local Mutations = require(RS:WaitForChild("Mutations")) :: any   -- (2026-12-10) mutation tiers for the catch XP
local FishSizes = require(RS:WaitForChild("FishSizes")) :: any   -- (2026-12-13) the dish's size bonus (self-check); requires us lazily only

local M = {}
M.SupporterPass = 2094443828 -- Deep Dish Donation. Cosmetic only.

M.Currency = "Coins"          -- the name everywhere (player attribute "Money", Currency module)
M.Remote = "EconomyRequest"   -- RemoteFunction: client requests (sell, buy, lock, claim)
M.Push = "EconomyState"       -- RemoteEvent: the server's state push (discoveries, milestones, locks, quests)
M.TradeRange = 22             -- studs from a merchant's counter to sell or buy (server-checked)

-- ================================================================ fish value
-- coins for a Medium-sized fish of the tier (weight ratio 1, no mutation). Rescaled 2026-11-19 against bait prices:
-- an average starter-rod catch (~14 coins) is worth about three Sand Shrimp bites (4 coins each).
M.RarityBase = { Common = 12, Uncommon = 20, Rare = 40, Epic = 75, Legendary = 220, Mythical = 600, Unique = 1300, Secret = 3000, Divine = 8000 }   -- (2026-12-13 Fisch-scale F3: Legendary and up pay more)
-- optional per-species override of the tier's base: void fish pay about half as much again, for the way out there
M.SpeciesBase = { FogSprat = 30, WickEel = 60, BlindPilot = 65, MournerRay = 115, SnuffShark = 125, LampWidow = 330,
	Shroudribbon = 900, Wallkeeper = 2000 } :: { [string]: number }
-- weight: kg over the species' reference weight (its drawn length at scale 1, F.Weight with roll 1), to this power
M.WeightPow = 0.5
M.WeightClamp = { 0.4, 3 }   -- (2026-12-10: was 0.5..3; the six size classes reach further, shared/FishSizes) (2026-12-14 value softening, Fisch ladder: was 0.4..4; 3 is the pre-12-10 top)
-- mutations (shared/Mutations, 2026-12-10): value x by mutation. Rarer = worth more. At base odds the mutations add
-- 3.8 % to the average catch (6.3 % before 2026-12-14; 5.8 % before Shiny went to 1 in 100 at x1.85; the three old variants added 3.7 %). Every mutation needs a value here (self-check below).
-- Shiny 1.85 (2026-12-10, Fisch's value; was 1.15): it now also stacks on another mutation after an appraisal (rec.Sh).
-- (2026-12-14 value softening, Fisch ladder: was Silver 1.25, Albino 1.4, Golden 4, Shadow 4, Diamond 6, Frozen 6, Prismatic/Rainbow 25, Crystal/Magma 30, Corrupted 40, Celestial 50, Coralborn 80, Starfallen 150, Stormbound 250)
-- tiers climb with rarity along Fisch's ladder: Uncommon 1.2-1.6, Rare 2.5-4, VeryRare 5-9, Ultra 10-15, so a jackpot never outruns saving up for rods
M.Mutation = {
	Shiny = 1.85, Silver = 1.2, Albino = 1.3, Glowing = 1.4, Electric = 1.6,
	Golden = 2.5, Amber = 2.5, Iced = 2.5, Toxic = 2.5, Shadow = 3, Diamond = 3.5, Frozen = 4,
	Prismatic = 5, Rainbow = 5.5, Crystal = 6, Magma = 6.5, Corrupted = 8,
	Coralborn = 10, Celestial = 12, Starfallen = 12, Stormbound = 15,
	Sunblessed = 2, Blossom = 1,
}
-- size class (shared/FishSizes) on top of the weight: a Colossal is a jackpot, not just a heavy fish
M.SizeMult = { Colossal = 1.25 }   -- (2026-12-14 value softening, Fisch ladder: was 2; weight x size now tops out at 3.75, close to Fisch's Giant plus Big)
M.ValueClamp = { 1, 1000000 }  -- one fish never sells for less / more (Fisch-scale F7: was 100,000)
-- (2026-12-13, Fisch-scale F2) quadratic baseline for value and XP. d = the hook's
-- depth under the surface at the bite in studs (rec.Dp, set by the server; Shallow mode and old records = 0), held at Max
M.Depth = { Max = 700, Value = 3, XP = 5 }
function M.DepthMult(rec: any, k: number): number
	local d = math.clamp(tonumber(rec.Dp) or 0, 0, M.Depth.Max) / M.Depth.Max
	return 1 + k * d * d
end

-- Reward the midwater catch mix without multiplying the premium on rare fish.
function M.DepthBase(base: number, rec: any): number
	local bonus = 32 * math.clamp(((tonumber(rec.Dp) or 0) - 70) / 30, 0, 1)
	return math.max(base + bonus, base * M.DepthMult(rec, M.Depth.Value))
end

assert(M.DepthBase(12, {}) == 12 and M.DepthBase(12, { Dp = 100 }) == 44, "Midwater sale bonus")
assert(M.DepthBase(12, { Dp = 770 }) == 48, "Depth bonus must not stack with trench prices")

local refKg: { [string]: number } = {}
local function refWeight(sp: string): number?
	if refKg[sp] then return refKg[sp] end
	local ok, ext = pcall(function() return require(RS:WaitForChild("FishBuilder")).Extent(sp) end)
	if not ok or typeof(ext) ~= "Vector3" then return nil end
	refKg[sp] = F.Weight(math.max(ext.X, ext.Y, ext.Z), Random.new(), 1)
	return refKg[sp]
end
M.RefWeight = refWeight

-- rec = a bag record { Sp, Kg, Sc, Ra, Va } (FishingData) or the same keys from a fish Tool's attributes
function M.WeightMult(rec: any): number
	local ref = refWeight(rec.Sp)
	local ratio = (ref and ref > 0 and typeof(rec.Kg) == "number") and rec.Kg / ref or (typeof(rec.Sc) == "number" and rec.Sc ^ 3 or 1)
	return math.clamp(ratio ^ M.WeightPow, M.WeightClamp[1], M.WeightClamp[2])
end

function M.Value(rec: any, noDepth: boolean?): number   -- noDepth: the dish's fish part (F10)
	local spec = CFG.Species[rec.Sp]
	if not spec then return 0 end
	local tier = spec.Rarity or "Common"   -- the species' tier today (old records carry "Exotic")
	local base = M.SpeciesBase[rec.Sp] or M.RarityBase[tier] or M.RarityBase.Common
	local shiny = (rec.Sh == true and rec.Va ~= "Shiny") and M.Mutation.Shiny or 1   -- (2026-12-10) Shiny on top of a mutation (appraisal)
	if not noDepth then base = M.DepthBase(base, rec) end
	local v = base * M.WeightMult(rec) * (M.Mutation[rec.Va] or 1) * shiny * (M.SizeMult[rec.Sz] or 1)
	return math.clamp(math.floor(v + 0.5), M.ValueClamp[1], M.ValueClamp[2])
end

-- ================================================================ XP and levels
M.MaxLevel = math.huge   -- (2026-12-13, the user: no level cap; was 100. Fisch-scale F1)
M.CatchXP = { Common = 15, Uncommon = 25, Rare = 45, Epic = 80, Legendary = 400, Mythical = 1500, Unique = 4000, Secret = 8000, Divine = 20000 }   -- (F3)
M.SizeXP = { Tiny = 0.8, Small = 0.9, Normal = 1, Large = 1.2, Huge = 1.5, Colossal = 3 }   -- (FishSizes classes, 2026-12-10)
M.MutationXP = 1.5   -- any mutation; x MutationTierXP by its tier
M.MutationTierXP = { Uncommon = 1, Rare = 1.5, VeryRare = 3, Ultra = 6 }
M.NewSpeciesXP = { Base = 40, PerRank = 30 }   -- a first catch of a species: 40 + 30 per rarity rank above Common

function M.CatchXPOf(rec: any, isNew: boolean): number
	local spec = CFG.Species[rec.Sp]
	local tier = spec and spec.Rarity or "Common"
	local mu = rec.Va and Mutations.Get(rec.Va)
	local xp = (M.CatchXP[tier] or 15) * (M.SizeXP[rec.Sz] or 1) * (rec.Va and M.MutationXP * (mu and M.MutationTierXP[mu.Tier] or 1) or 1)
		* M.DepthMult(rec, M.Depth.XP)
	if isNew then xp += M.NewSpeciesXP.Base + M.NewSpeciesXP.PerRank * (Rarity.Get(tier).Rank - 1) end
	return math.floor(xp + 0.5)
end

-- XP from `level` to level + 1 (2026-12-13, Fisch-scale F1, Fisch's rule): 190 x level; x2 from L1001, x4 from L1501 on.
-- No cap (the user): past L2000 it stays x4.
function M.Need(level: number): number
	return 190 * level * (level > 1500 and 4 or level > 1000 and 2 or 1)
end

-- total XP needed to reach `level` from level 1 (closed form of the sum of Need, per band)
local BANDS = { { 1, 1000, 1 }, { 1001, 1500, 2 }, { 1501, math.huge, 4 } }
function M.XPFor(level: number): number
	local sum, top = 0, level - 1
	for _, b in BANDS do
		local hi = math.min(b[2], top)
		if hi >= b[1] then sum += b[3] * 190 * (hi * (hi + 1) - (b[1] - 1) * b[1]) / 2 end
	end
	return sum
end

-- total xp -> level, xp into this level, xp this level needs (binary search: saved XP can be huge, the HUD calls it often)
function M.LevelOf(xp: number): (number, number, number)
	xp = math.max(0, xp)
	local lo, hi = 1, 2
	while M.XPFor(hi) <= xp and hi < 1e9 do lo, hi = hi, hi * 2 end
	while hi - lo > 1 do
		local mid = (lo + hi) // 2
		if M.XPFor(mid) <= xp then lo = mid else hi = mid end
	end
	return lo, xp - M.XPFor(lo), M.Need(lo)
end

-- what reaching a level pays (the server pays each level once, against the saved marker LvPaid)
M.LevelCoins = 25            -- x level, every level (the level counts up to LevelCoinCap: late levels don't pay ever more)
M.LevelCoinCap = 100          -- (F7: was 40) 2,500 a level past L100, 10,000 every 5th
M.MilestoneEvery = 5         -- every 5th level pays 4x
-- each bait's level gate (M.Baits) hands out its first 10 on the same level
M.LevelBait = { [2] = { SandShrimp = 10 }, [4] = { CutMullet = 10 }, [7] = { SquidStrip = 10 }, [10] = { SquidChunk = 10 },
	[12] = { ChumBall = 10 }, [15] = { GlowGrub = 10 }, [18] = { SporePaste = 10 }, [25] = { AbyssChum = 10 }, [40] = { TrenchFillet = 10 },
	[60] = { StarRoe = 10 } }
-- (2026-12-13, Fisch-scale F9) titles along the long ladder; the five new names are placeholders for the user to pick
M.Titles = { { 1, "Deckhand" }, { 5, "Angler" }, { 10, "Reef Hand" }, { 20, "Bosun" }, { 40, "Navigator" }, { 80, "Deep Diver" },
	{ 150, "Abyss Warden" }, { 350, "Trench Lord" }, { 500, "Bridgewright" }, { 750, "Star-Sounder" }, { 1000, "Leviathan Caller" },
	{ 1250, "Wall-Walker" }, { 1500, "Starfall Keeper" }, { 1750, "Galley Master" }, { 2000, "Keeper of the Deep Dish" } }

function M.Title(level: number): string
	local t = M.Titles[1][2]
	for _, e in M.Titles do
		if level >= e[1] then t = e[2] end
	end
	return t
end

function M.LevelReward(level: number): { Coins: number, Baits: { [string]: number }?, Title: string? }
	local coins = M.LevelCoins * math.min(level, M.LevelCoinCap) * (level % M.MilestoneEvery == 0 and 4 or 1)
	local title = nil
	for _, e in M.Titles do
		if e[1] == level then title = e[2] end
	end
	return { Coins = coins, Baits = M.LevelBait[level], Title = title }
end

-- everything reaching `level` gives, as short lines (the level-up notice and the Ledger's level list)
function M.LevelLines(level: number): { string }
	local r, out = M.LevelReward(level), {}
	table.insert(out, string.format("+%d coins", r.Coins))
	for id, n in r.Baits or {} do table.insert(out, string.format("+%d %s", n, Gear.ById.Bait[id].Name)) end
	if r.Title then table.insert(out, "Title: " .. r.Title) end
	for _, rod in F.Rods do
		local l = M.Rods[rod.Id]
		if l.Req and l.Req.Level == level then
			local only = next(l.Req, next(l.Req)) == nil   -- the level is its only requirement
			local stall = l.At and M.RodStallById[l.At]
			table.insert(out, rod.Name .. (only and (stall and " sold at " .. stall.Name or " sold") or ": level reached"))
		end
	end
	for id, l in M.Baits do
		if l.Req and l.Req.Level == level then table.insert(out, Gear.ById.Bait[id].Name .. " sold") end
	end
	return out
end

-- ================================================================ requirements
-- Req = { Level = n, Found = biome, Species = n (logged), Zone = id, ZoneCount = n, Catch = species, Quest = id }; every
-- key optional. st = { level, found = { [biome] = true }, log, total, quests = { [questId] = handed in } }. Returns ok +
-- every line with its own pass flag, so a locked
-- item says exactly why ("Requires Level 15", "Discover the Deep").
M.Places = {   -- discoverable regions (Biomes ids) in the order a player meets them, with their names
	{ Id = "UltraShallow", Name = "the Lagoon" }, { Id = "Shallow", Name = "the Shallows" }, { Id = "MidShallow", Name = "the Mid Shallows" },
	{ Id = "Deep", Name = "the Deep" }, { Id = "MidDeep", Name = "the Mid Deep" }, { Id = "UltraDeep", Name = "the Ultra Deep" },
	{ Id = "SuperUltraDeep", Name = "the Trench" }, { Id = "Gloamfen", Name = "the Gloamfen Cave" },
	{ Id = "Void", Name = "the Wall" },   -- the fog round the map (VoidZone), found by a lantern that carries you into it
}
-- The above-water islands (World.Islands.<Id>, vault "Islands & Merchants"): found by sailing within Radius of the
-- centre. Small rewards: one-time faucets already outweigh the sinks.
M.Islands = {
	{ Id = "PalmCay", Name = "Palm Cay", Radius = 300, XP = 150 },   -- moved and enlarged 2026-11-20 (palm_fisch_gen.py)
	{ Id = "Greywacke", Name = "Greywacke Light", Radius = 300, XP = 250 },   -- larger since the 2026-11-20 rework
	-- reworked 2026-11-19 (ice_isle_gen.py): larger, block-built, no merchants yet (four empty shop plots)
	{ Id = "Frostholm", Name = "Frostholm", Radius = 300, MinY = -5, XP = 300 },
	{ Id = "Tidewood", Name = "Tidewood Isle", Radius = 250, XP = 300 },
	-- Cinder Rock (the volcano island) was removed on 2026-11-20 at the user's request, with its merchants Sable and Ash
	-- hangs over the Ultra Deep's glow valley, reached by a rock causeway from the bridge 60 studs down: MinY keeps
	-- divers on the bridge and the causeway's lower part from "finding" it before they surface at its harbor
	{ Id = "Sporehold", Name = "Sporehold", Radius = 290, MinY = 0, XP = 700 },   -- 170 until the 1.7x rebuild (2026-11-21)
	-- stands on the kelp cliff's tip south of Tidewood; MinY: found at its harbor, not by divers on the plateau below
	{ Id = "Mosswood", Name = "Mosswood Isle", Radius = 230, MinY = 0, XP = 350 },
}
M.Discoveries = {} :: { [string]: { XP: number } }   -- XP only: finding a place pays no coins (the user, 2026-12-06)
for _, i in M.Islands do
	table.insert(M.Places, { Id = i.Id, Name = i.Name })
	M.Discoveries[i.Id] = { XP = i.XP }
end
for _, w in (require(RS:WaitForChild("Waters")) :: any).List do   -- the named waters inside the biomes (2026-12-28)
	table.insert(M.Places, { Id = w.Id, Name = w.Name })
	M.Discoveries[w.Id] = { XP = w.XP }
end
M.PlaceName = {} :: { [string]: string }
for _, p in M.Places do M.PlaceName[p.Id] = p.Name end

-- Merchants by role: the pages their window shows (Merchant GUI) and the trades the server accepts at their counter.
-- The lagoon market buys fish and sells bait and lights; island merchants each keep one trade. No rods or boats at the
-- market since 2026-12-08 (the user: rods are sold at the rod stalls, boats by their own merchant).
M.Roles = {
	Market = { Pages = "Sell,Bait,Gear", Trades = { Sell = true, BuyBait = true }, Label = "Fishmonger  ·  fish, bait & lights" },
	Fish = { Pages = "Sell", Trades = { Sell = true }, Label = "Fish buyer", Shop = "FISH STALL" },
	Rod = { Pages = "Rods,Bait,Gear", Trades = { BuyRod = true, BuyBait = true }, Label = "Tackle  ·  rods, bait & lights", Shop = "TACKLE HUT" },
	Ship = { Pages = "Boats", Trades = { BuyBoat = true }, Label = "Shipwright  ·  boats", Shop = "BOATYARD" },
	-- (2026-12-10) the appraiser at the fish market: talks first, then opens its own window (Window), not the shop
	Appraise = { Pages = "", Trades = { Appraise = true }, Label = "Appraiser  ·  weighs your fish anew", Shop = "APPRAISAL DESK", Window = "Appraiser" },
}
M.BulkKeep = "Legendary"      -- SELL ALL leaves this tier and rarer in the bag: those sell only when ticked one by one
M.BulkKeepOdds = 10000        -- (2026-12-10) ... and any catch rarer than 1 in this (a mutated / Colossal common fish too)
-- rec = a bag record (Sp, Od, Sh, Ap): true = SELL ALL leaves it in the bag. (2026-12-10) a Shiny fish and any fish
-- that was appraised (coins went into it) are never swept out either.
function M.BulkKept(rec: any): boolean
	local spec = CFG.Species[rec.Sp]
	if rec.Sh == true or rec.Va == "Shiny" or (tonumber(rec.Ap) or 0) > 0 then return true end
	return Rarity.Get(spec and spec.Rarity).Rank >= Rarity.Get(M.BulkKeep).Rank or (tonumber(rec.Od) or 0) >= M.BulkKeepOdds
end

-- ================================================================ appraisal (2026-12-10, the user: Fisch's Appraiser)
-- Pay to have one fish weighed anew (shared/Appraisal does it; vault "Fish Appraisal"). Every number of it is here.
M.Appraise = {
	-- the fee: Share x the fish's value now (Value: species, weight, size class, mutation, Shiny), never under Min. It
	-- follows the fish: bigger or mutated after an appraisal = a dearer next one. Fisch charges 30 %.
	Share = 0.3,
	Min = 5,
	-- (2026-12-14 balance, the user: fee off the dish) cooking pays far more than the market, so appraise-then-cook made
	-- coins: the fee is now Share x max(Value, min(DishFish x DishBasis, Cooking.MaxPay)) for a fish a fish recipe takes.
	-- DishBasis = DishPay's multiplier at mid quality (score 0.5: QualityMult 0.35 + 1.25 x 0.5) and on time (secs =
	-- Par, speed 1) = 0.975 (Appraisal asserts it). The recipe Base is left out: a re-roll doesn't change it, and with it
	-- a Common fish's fee went 5 -> 32. A perfect, fast cook earns up to 1.6 x 1.4 = 2.24 x DishFish.
	DishBasis = 0.975,
	-- the size modifier: the fish's CAUGHT weight (rec.Kg0) x a number drawn in one band (picked by W, log-even inside
	-- it), kept inside its species' own Tiny..Colossal kg range; the size class follows the new kg. Extremes are rare.
	Sizes = {
		{ Id = "Shrunk", Label = "SHRUNK", Lo = 0.35, Hi = 0.55, W = 4 },
		{ Id = "Smaller", Label = "SMALLER", Lo = 0.55, Hi = 0.85, W = 22 },
		{ Id = "Same", Label = "ABOUT THE SAME", Lo = 0.85, Hi = 1.15, W = 45 },
		{ Id = "Bigger", Label = "BIGGER", Lo = 1.15, Hi = 1.6, W = 21 },
		{ Id = "Much", Label = "MUCH BIGGER", Lo = 1.6, Hi = 2.5, W = 6.5 },
		{ Id = "Giant", Label = "GIANT", Lo = 2.5, Hi = 4, W = 1.4 },
		{ Id = "Titan", Label = "TITANIC", Lo = 4, Hi = 6, W = 0.1 },
	},
	-- the mutation is rolled again every time (the old one is lost unless it comes up again): each mutation's chance =
	-- MutationLuck x its catch chance (1 / N, no place or weather bonus), about 1 in 10 in all, Shiny left out
	MutationLuck = 2.5,
	ShinyChance = 0.01,   -- Fisch: 1 %. Once Shiny, always Shiny (rec.Sh)
	Cooldown = 1.2,       -- seconds between two appraisals of one player (the window's reveal takes longer)
}

function M.Check(req: any, st: any): (boolean, { { Text: string, Ok: boolean } })
	local lines, all = {}, true
	local function line(text: string, ok: boolean)
		table.insert(lines, { Text = text, Ok = ok })
		all = all and ok
	end
	if not req then return true, lines end
	if req.Level then line("Requires Level " .. req.Level, st.level >= req.Level) end
	if req.Found then line("Discover " .. (M.PlaceName[req.Found] or req.Found), st.found[req.Found] == true) end
	if req.Species or req.Zone or req.Catch then
		local have, need = Gear.ProgressOf({ Species = req.Species, Zone = req.Zone, Count = req.ZoneCount, Catch = req.Catch }, st.log, st.total)
		local text = req.Catch and ("Catch a " .. F.DisplayName(req.Catch))
			or (req.Zone and string.format("Log %d %s species", need, req.Zone)) or string.format("Log %d species", need)
		line(text .. (need > 1 and string.format("  (%d / %d)", have, need) or ""), have >= need)
	end
	if req.Quest then   -- a rod trial or a townsperson's job, handed in once (st.quests = the profile's finished quests)
		line(M.QuestLines[req.Quest] or "Complete a rod trial", (st.quests or {})[req.Quest] ~= nil)
	end
	return all, lines
end

-- ================================================================ shop listings
-- Rods (29 sold since 2026-12-02, 30 with the ultra since 2026-12-03; FishingConfig.Rods in the same order): Price in coins + Req. The starter is free.
-- Prices follow what the rod before earns. ServerStorage.RodBalance.Report() models coins an hour per rod (about 2,200
-- on the starter, 5,200-7,700 through the mid game, 7,200-9,400 late, 8,800-11,500 at the top, 13,200 on the ultra: rarer
-- fish, not deeper water, is what pays) and the hours each price takes on the rod before: 20-60 min a step early, 1.3-3.5 h
-- mid game, 5-10 h late, 14-35 h in the endgame, 40 h for the ultra; about 330 h of fish sales for EVERY rod (nobody needs every rod: the line-up
-- branches by what a rod is good at), less what levels, quests and the kitchen pay.
-- Gates mix levels with exploration, the Bestiary and, at the top, a rod trial (Quest).
-- Req takes ONE of Species / Zone + ZoneCount / Catch beside Level, Found and Quest (Check below).
-- At (2026-12-04, the user: "place all of the rods to the markets on various islands, so you can just walk to them and
-- buy them"): the rod stall it stands on (RodStalls below). Every endgame rod also needs its trial, a once-only notice
-- on that island (QuestConfig, Board "Trials..."): the user's "the end game rods will have special quests".
M.Rods = {
	Driftwood = { Price = 0 },
	Copperline = { Price = 750, Req = { Level = 3 }, At = "Lagoon" },
	Reefrunner = { Price = 3000, Req = { Level = 8, Found = "Shallow" }, At = "Lagoon" },
	Ironwood = { Price = 5000, Req = { Level = 10, Found = "MidShallow" }, At = "PalmCay" },
	Brassbound = { Price = 8000, Req = { Level = 13 }, At = "PalmCay" },
	Lanternfish = { Price = 11000, Req = { Level = 15, Found = "Deep" }, At = "PalmCay" },
	Emberwick = { Price = 15000, Req = { Level = 17 }, At = "PalmCay" },
	Coralbloom = { Price = 20000, Req = { Level = 18, Species = 15 }, At = "Greywacke" },
	Sporecap = { Price = 26000, Req = { Level = 21, Found = "Sporehold" }, At = "Sporehold" },
	Glasswing = { Price = 33000, Req = { Level = 23, Species = 18 }, At = "PalmCay" },
	-- (2026-12-04) unlocked by Ysolde's job at Greywacke Light (QuestConfig N_Squall, the townsfolk in NpcConfig)
	Squall = { Price = 42000, Req = { Level = 24, Found = "Greywacke", Quest = "N_Squall" }, At = "Greywacke" },
	Tidecaller = { Price = 55000, Req = { Level = 27, Found = "MidDeep", Species = 20 }, At = "Greywacke" },
	Mosswood = { Price = 75000, Req = { Level = 31, Found = "Mosswood", Species = 28 }, At = "Mosswood" },
	Relic = { Price = 95000, Req = { Level = 35, Found = "UltraDeep" }, At = "Sporehold" },
	Gravewake = { Price = 120000, Req = { Level = 37, Species = 32 }, At = "Mosswood" },
	Frostfang = { Price = 150000, Req = { Level = 39, Found = "Frostholm", Species = 35 }, At = "Frostholm" },
	SirenLyre = { Price = 185000, Req = { Level = 41, Species = 38 }, At = "Mosswood" },
	Starcharter = { Price = 230000, Req = { Level = 75, Species = 40 }, At = "Mosswood" },
	Sandglass = { Price = 280000, Req = { Level = 95, Found = "UltraDeep" }, At = "Sporehold" },
	Hexlight = { Price = 340000, Req = { Level = 95, Zone = "UltraDeep", ZoneCount = 5 }, At = "Sporehold" },
	-- (2026-12-13, Fisch-scale F4) the endgame in income order, level locks L125-L610; the Heartstar alone at 3 M, the best rod
	DreamKoi = { Price = 450000, Req = { Level = 125, Species = 48, Quest = "T_DreamKoi" }, At = "Mosswood" },
	Cinderforge = { Price = 550000, Req = { Level = 145, Species = 52, Quest = "T_Cinderforge" }, At = "Frostholm" },
	Dawnbringer = { Price = 675000, Req = { Level = 150, Quest = "T_Dawnbringer" }, At = "Greywacke" },
	Bloomheart = { Price = 825000, Req = { Level = 200, Found = "Mosswood", Species = 58, Quest = "T_Bloomheart" }, At = "Mosswood" },
	Stormwall = { Price = 1000000, Req = { Level = 220, Quest = "T_Stormwall" }, At = "Greywacke" },
	Nullspire = { Price = 1250000, Req = { Level = 290, Quest = "T_Nullspire" }, At = "Sporehold" },
	GildedTide = { Price = 1500000, Req = { Level = 360, Species = 62, Quest = "T_GildedTide" }, At = "Greywacke" },
	HadalMaw = { Price = 1850000, Req = { Level = 410, Found = "SuperUltraDeep", Species = 66, Quest = "T_HadalMaw" }, At = "Frostholm" },
	GalleyCleaver = { Price = 2300000, Req = { Level = 510, Found = "SuperUltraDeep", Quest = "T_GalleyCleaver" }, At = "Frostholm" },   -- the ultra
	Heartstar = { Price = 3000000, Req = { Level = 610, Found = "SuperUltraDeep", Species = 70, Quest = "T_Heartstar" }, At = "Frostholm" },   -- the best rod
	Plumb = { Price = 0 }, -- Dry Room
	Prismhorn = { Price = 0 },   -- awarded directly by the trial
	Sunturner = { Price = 0 },   -- awarded directly by the trial
	Leviathan = { Price = 0 },   -- admin rod (FishingConfig Admin): not for sale
}
-- The rod stalls (EconomyServer builds them at every server start into World.RodStalls, ServerStorage.RodStallBuilder):
-- a rack with each rod standing upright over its name plate; walk up and press E on a rod to look at it and buy it (the
-- Merchant window, filtered to that stall). The server sells a rod only to a player at its stand (Economy.RodStands).
-- Anchor / Offset / Yaw as QuestConfig.Boards: the anchor's pivot + Offset, snapped onto the ground; Yaw turns the rods'
-- fronts (-Z) to the arriving path. Placed by ray and blockcast checks in Studio (flat ground, nothing in the way).
-- Order = the islands in the order a player meets them.
M.RodStalls = {
	{ Id = "Lagoon", Name = "Lagoon Tackle", Anchor = "Market", Offset = Vector3.new(11.7, 0, 1.6), Yaw = -158, Theme = "Harbour" },
	{ Id = "PalmCay", Name = "Palm Cay Tackle", Anchor = "PalmCay", Offset = Vector3.new(70.0, 0, 14.0), Yaw = 285, Theme = "Palm" },
	{ Id = "Greywacke", Name = "Greywacke Tackle", Anchor = "Greywacke", Offset = Vector3.new(-78.0, 0, -1.0), Yaw = 75, Theme = "Stone" },
	{ Id = "Mosswood", Name = "Mosswood Tackle", Anchor = "Mosswood", Offset = Vector3.new(70.0, 0, -33.0), Yaw = 225, Theme = "Forest" },
	{ Id = "Sporehold", Name = "Sporehold Tackle", Anchor = "Sporehold", Offset = Vector3.new(-185.0, 0, 0.0), Yaw = 330, Theme = "Spore" },
	{ Id = "Frostholm", Name = "Frostholm Tackle", Anchor = "Frostholm", Offset = Vector3.new(140.0, 0, -7.0), Yaw = 225, Theme = "Frost" },
}
-- true = a merchant with the BuyRod trade sells every rod (the 2026-11-19 "all three in one" market). Off since
-- 2026-12-08 (the user): the market has no rods; each rod is bought at its stall (Copperline, Reefrunner at Lagoon Tackle).
M.MarketSellsAllRods = false
M.RodStallById = {} :: { [string]: any }
M.RodsAt = {} :: { [string]: { string } }   -- stall id -> rod ids in line-up order
for _, s in M.RodStalls do
	M.RodStallById[s.Id], M.RodsAt[s.Id] = s, {}
end
for _, r in F.Rods do
	local at = M.Rods[r.Id] and M.Rods[r.Id].At
	if at and M.RodsAt[at] then table.insert(M.RodsAt[at], r.Id) end
end
M.QuestLines = {} :: { [string]: string }   -- quest id -> its requirement line, "Complete the trial ..." (QuestConfig fills it)
-- Baits: price per pack stays in GearConfig (the Rod Rack sells it too); these add the level gate. The ladder (2026-12-04):
-- every paid bait opens on a level, in price order, the late ones for the deep and the endgame
M.Baits = {} :: { [string]: any }
for id, lv in { SandShrimp = 2, CutMullet = 4, SquidStrip = 7, SquidChunk = 10, ChumBall = 12, GlowGrub = 15, SporePaste = 18,
	AbyssChum = 25, TrenchFillet = 40, StarRoe = 60 } do M.Baits[id] = { Req = { Level = lv } } end
M.MaxPacks = 10              -- packs in one purchase
-- Boats: BoatConfig types with a price. The starter is owned by everyone (BoatServer STARTER_BOATS).
-- Prices and levels follow the boat ladder (vault "Game Design/Boat Progression"): a boat costs about 1-1.5x the rod
-- sold at its level, the big coin sinks are the Tier 3-4 boats. Sail Skiff repriced 2026-12-08 (the user): it was
-- 45,000 at L30 + Mid Deep, but tops out at ~22 studs/s, slower than boats a third of that price; now the Tier 1 sail boat.
-- (2026-12-13, Fisch-scale) levels moved by play hours (GDD F.5: the same hour, the same boat); prices kept
M.Boats = {
	StarterRowboat = { Price = 0 },
	TinDinghy = { Price = 2000, Req = { Level = 3 } },
	SailSkiff = { Price = 4000, Req = { Level = 5 } },
	CrabSmack = { Price = 6500, Req = { Level = 7 } },
	JonSkiff = { Price = 10000, Req = { Level = 11 } },
	GullRib = { Price = 15000, Req = { Level = 16 } },
	DartRunabout = { Price = 22000, Req = { Level = 22 } },
	LagoonBowrider = { Price = 30000, Req = { Level = 27 } },
	Tidewalker = { Price = 45000, Req = { Level = 35 } },
	Stormdart = { Price = 70000, Req = { Level = 46 } },
	HarbourCruiser = { Price = 90000, Req = { Level = 53 } },
	GiltLaunch = { Price = 120000, Req = { Level = 60 } },
	SaltwindSloop = { Price = 160000, Req = { Level = 69 } },
	MoonriseFly = { Price = 240000, Req = { Level = 120 } },   -- (2026-12-14 balance: was L83)
	StormwallExplorer = { Price = 340000, Req = { Level = 160 } },   -- (2026-12-14 balance: was L99)
}

-- ================================================================ weather states that count as "rain or storm" (QuestConfig goals)
M.StormStates = { Drizzle = true, Rain = true, Thunder = true, UltraStorm = true }

-- ================================================================ one-time rewards
-- Discoveries: first time in a region (server checks positions every 2 s). XP only.
for id, r in {
	UltraShallow = { XP = 0 },   -- where everyone starts
	Shallow = { XP = 150 }, MidShallow = { XP = 250 }, Deep = { XP = 600 },
	MidDeep = { XP = 1200 }, UltraDeep = { XP = 2500 }, SuperUltraDeep = { XP = 5000 }, Gloamfen = { XP = 500 },
	Void = { XP = 1500 },
} do M.Discoveries[id] = r end   -- the islands' rewards are already in (M.Islands)
-- Bestiary milestones: species logged (any zone), and every species of a depth zone logged (a whole Bestiary section)
M.SpeciesMilestones = { { 5, 150, 200 }, { 10, 400, 500 }, { 20, 1500, 1500 }, { 30, 4000, 3500 }, { 40, 9000, 7000 },
	{ 55, 25000, 20000 }, { 70, 60000, 50000 }, { 85, 150000, 120000 }, { 95, 300000, 250000 } }   -- (F8: to 95, about an hour of income each)   -- { species, coins, xp }
-- R6 milestones (2026-12-06): fish landed { count, coins, xp }, the first Legendary or better { coins, xp }
M.CatchMilestones = { { 100, 1000, 1000 }, { 1000, 10000, 8000 }, { 10000, 75000, 60000 } }
M.FirstLegendary = { 2000, 1500 }
M.LegendaryUp = { Legendary = true, Mythical = true, Unique = true, Secret = true, Divine = true }
M.ZoneComplete = { Shallow = { 5000, 4000 }, Deep = { 20000, 15000 }, UltraDeep = { 75000, 50000 }, SuperUltraDeep = { 300000, 200000 } }
M.MaxPayout = 500000          -- one reward of any kind never pays more coins than this (sanity cap)
-- (2026-12-10) catch achievements: mutations, size classes, odds, index cells (Economy.OnCatch; one-time, marked then
-- paid like the milestones, key "Ach<Id>"). Kind: Mutations = N different mutations caught, Tier = a mutation of this
-- tier or rarer, Size = a fish of this class, Odds = a catch at 1 in N or rarer, Dex = N index cells (species x
-- mutation x size). BadgeId: the id of a badge made for it on the Creator Hub (0 = none yet; Economy awards it too).
-- Other badge slots use the saved milestone keys. Zero disables a slot.
M.BadgeIds = {
	Welcome = 0, FirstSale = 0, Shiny = 0, FirstLegendary = 0, KeepersPupil = 0,
	Catch50 = 0, Catch100 = 0, Catch500 = 0, Catch1000 = 0, Catch2000 = 0,
	Sp5 = 0, Sp10 = 0, Sp20 = 0, Sp30 = 0, Sp40 = 0, Sp55 = 0, Sp70 = 0,
	ZoneShallow = 0, ZoneDeep = 0, ZoneUltraDeep = 0, ZoneSuperUltraDeep = 0,
	AchCookFirst = 0, AchCookFive = 0, AchCook10 = 0, AchCook50 = 0, AchCookAll = 0,
}

M.CatchAchievements = {
	{ Id = "MutFirst", Title = "Sea-Changed", Text = "Your first mutated fish", Kind = "Mutations", N = 1, Coins = 300, XP = 300, BadgeId = 0 },
	{ Id = "Mut5", Title = "Odd Collector", Text = "5 different mutations caught", Kind = "Mutations", N = 5, Coins = 1500, XP = 1500, BadgeId = 0 },
	{ Id = "Mut12", Title = "Mutation Hunter", Text = "12 different mutations caught", Kind = "Mutations", N = 12, Coins = 6000, XP = 5000, BadgeId = 0 },
	{ Id = "MutAll", Title = "Every Colour of the Sea", Text = "Every mutation caught", Kind = "Mutations", N = #Mutations.List, Coins = 50000, XP = 30000, BadgeId = 0 },
	{ Id = "MutVeryRare", Title = "Something Strange", Text = "A Very Rare mutation", Kind = "Tier", Tier = "VeryRare", Coins = 3000, XP = 3000, BadgeId = 0 },
	{ Id = "MutUltra", Title = "Touched by the Deep", Text = "An Ultra Rare mutation", Kind = "Tier", Tier = "Ultra", Coins = 15000, XP = 10000, BadgeId = 0 },
	{ Id = "SizeTiny", Title = "Pocket-Sized", Text = "A Tiny fish", Kind = "Size", Size = "Tiny", Coins = 100, XP = 100, BadgeId = 0 },
	{ Id = "SizeHuge", Title = "That's a Big One", Text = "A Huge fish", Kind = "Size", Size = "Huge", Coins = 500, XP = 500, BadgeId = 0 },
	{ Id = "SizeColossal", Title = "Colossal", Text = "A Colossal fish", Kind = "Size", Size = "Colossal", Coins = 5000, XP = 4000, BadgeId = 0 },
	{ Id = "Odds10k", Title = "One in Ten Thousand", Text = "A catch at 1 in 10,000 or rarer", Kind = "Odds", N = 1e4, Coins = 1000, XP = 1000, BadgeId = 0 },
	{ Id = "Odds100k", Title = "One in a Hundred Thousand", Text = "A catch at 1 in 100,000 or rarer", Kind = "Odds", N = 1e5, Coins = 5000, XP = 4000, BadgeId = 0 },
	{ Id = "Odds1M", Title = "One in a Million", Text = "A catch at 1 in 1,000,000 or rarer", Kind = "Odds", N = 1e6, Coins = 20000, XP = 12000, BadgeId = 0 },
	{ Id = "Odds10M", Title = "Legend of the Galley Book", Text = "A catch at 1 in 10,000,000 or rarer", Kind = "Odds", N = 1e7, Coins = 50000, XP = 25000, BadgeId = 0 },
	{ Id = "Dex50", Title = "Index Keeper", Text = "50 index entries", Kind = "Dex", N = 50, Coins = 2000, XP = 2000, BadgeId = 0 },
	{ Id = "Dex200", Title = "Master of the Index", Text = "200 index entries", Kind = "Dex", N = 200, Coins = 8000, XP = 6000, BadgeId = 0 },
}

-- ================================================================ self-check
do
	for _, tier in Rarity.Order do
		assert(M.RarityBase[tier] and M.CatchXP[tier], "EconomyConfig: tier without value / XP: " .. tier)
	end
	for _, v in CFG.Variants do assert(M.Mutation[v.Name], "EconomyConfig: mutation without a value: " .. v.Name) end
	for _, a in M.CatchAchievements do
		assert(a.Coins <= M.MaxPayout and (a.Kind ~= "Tier" or Mutations.Tiers[a.Tier]), "EconomyConfig: bad achievement " .. a.Id)
	end
	for _, r in F.Rods do assert(M.Rods[r.Id], "EconomyConfig: rod without a listing: " .. r.Id) end
	for id in M.Rods do assert(F.RodById[id], "EconomyConfig: listing for an unknown rod: " .. id) end
	-- every rod for sale stands on one stall, and every stall has a rod
	for id, l in M.Rods do
		if l.Price > 0 then assert(l.At and M.RodStallById[l.At], "EconomyConfig: " .. id .. " is for sale but stands on no stall") end
	end
	for _, s in M.RodStalls do
		assert(#M.RodsAt[s.Id] >= 1 and #M.RodsAt[s.Id] <= 6, "EconomyConfig: stall " .. s.Id .. " needs 1..6 rods")
		assert(s.Anchor == "Market" or M.PlaceName[s.Anchor], "EconomyConfig: stall " .. s.Id .. " on an unknown island")
	end
	for id in M.Baits do assert(Gear.ById.Bait[id], "EconomyConfig: unknown bait " .. id) end
	for _, list in M.LevelBait do
		for id in list do assert(Gear.ById.Bait[id] and not Gear.ById.Bait[id].Free, "EconomyConfig: level bait " .. id) end
	end
	for _, p in M.Places do assert(M.Discoveries[p.Id], "EconomyConfig: place without a reward " .. p.Id) end
	assert(Rarity.Info[M.BulkKeep], "EconomyConfig: BulkKeep is not a tier")
	for z in M.ZoneComplete do
		local ok = false
		for _, d in F.DepthZones do ok = ok or d.Id == z end
		assert(ok, "EconomyConfig: unknown zone " .. z)
	end
	-- the curve: rising, level 5 within ~1,100 XP, level 2 reachable from a handful of catches
	-- (Fisch-scale: Need(1) = 190 = about 9 commons, or a first catch + 10; level 5 at 1,900 XP)
	local total = 0
	for l = 1, 2100 do
		assert(M.Need(l + 1) > M.Need(l), "EconomyConfig: XP curve must rise")
		if l < 5 then total += M.Need(l) end
	end
	assert(total <= 2000 and M.Need(1) <= 10 * M.CatchXP.Common + M.NewSpeciesXP.Base, "EconomyConfig: early levels too slow")
	assert(select(1, M.LevelOf(0)) == 1 and select(1, M.LevelOf(M.Need(1))) == 2, "EconomyConfig: LevelOf")
	for _, l in { 2, 3, 99, 1000, 1001, 1002, 1500, 1501, 1502, 2000, 5000, 123456 } do
		assert(M.XPFor(l + 1) - M.XPFor(l) == M.Need(l), "EconomyConfig: XPFor / Need disagree at " .. l)
		assert(select(1, M.LevelOf(M.XPFor(l))) == l and select(1, M.LevelOf(M.XPFor(l) - 1)) == l - 1, "EconomyConfig: LevelOf at " .. l)
	end
	assert(M.XPFor(1000) == 94905000, "EconomyConfig: XP to L1000 should be Fisch's 94,905,000")
	-- rods: each a real step up in price, and the first affordable after ~20 starter catches on top of the start coins
	local prev = 0
	for _, r in F.Rods do
		if r.Admin or r.Trial then continue end
		local p = M.Rods[r.Id].Price
		assert(p >= prev, "EconomyConfig: rod prices must rise along the line-up")
		prev = p
	end
	assert(M.Rods.Copperline.Price - Gear.StartCoins <= 20 * 15, "EconomyConfig: first rod too far from the start coins")
	-- every requirement can be met: the place exists, the fish it names can be caught on a rod sold before it
	for i, r in F.Rods do
		local req = M.Rods[r.Id].Req
		if not req then continue end
		assert(req.Found == nil or M.PlaceName[req.Found], "EconomyConfig: " .. r.Id .. " needs an unknown place")
		assert((req.Species and 1 or 0) + (req.Zone and 1 or 0) + (req.Catch and 1 or 0) <= 1, "EconomyConfig: " .. r.Id .. " asks for more than one catch goal")
		if req.Catch then
			local spec, ok = CFG.Species[req.Catch], false
			assert(spec, "EconomyConfig: " .. r.Id .. " needs an unknown species")
			for j = 1, i - 1 do
				local b = F.Rods[j]
				if not b.Admin and F.CanLand(b, req.Catch) and b.Stats.MaxDepth >= -(spec.Depth[2] + F.RiseTolerance) then ok = true end
			end
			assert(ok, "EconomyConfig: no earlier rod catches the " .. req.Catch .. " that " .. r.Id .. " asks for")
		end
	end
	-- every fish but the event one is in reach of a rod that is sold (depth, and a rod that holds it if it is a giant;
	-- the weights are checked by ServerStorage.RodBalance, which needs the fish models)
	for name, spec in CFG.Species do
		if spec.Event then continue end
		local ok = false
		for _, r in F.Rods do
			local need = spec.Cave and 0 or -(spec.Depth[2] + F.RiseTolerance)   -- Gloamfen fish bite right under the cave film
			if not r.Admin and F.CanLand(r, name) and r.Stats.MaxDepth >= need then ok = true end
		end
		assert(ok, "EconomyConfig: no sold rod reaches " .. name)
	end
	-- one cheap bait bite costs less than an average common catch pays (bait is a sink, not a loss)
	local cheapest = math.huge
	for _, b in Gear.Items.Bait do
		if not b.Free then cheapest = math.min(cheapest, b.Price / b.Pack) end
	end
	assert(cheapest < M.RarityBase.Common, "EconomyConfig: bait costs more per bite than a common fish pays")
	-- value clamps
	assert(M.Value({ Sp = "__none" }) == 0, "EconomyConfig: unknown species must be worth 0")
end

-- ================================================================ kitchen ingredients (2026-11-26, CookingServer "Buy")
-- bought in packs from the cooking menu's Ingredients tab, used up by recipes (CookingConfig). A starter-rod catch
-- (~14 coins) pays for a few packs.
M.Ingredients = {
	Tomato = { Price = 6, Pack = 3 },
	Lemon = { Price = 6, Pack = 3 },
	Onion = { Price = 5, Pack = 3 },
	Carrot = { Price = 5, Pack = 3 },
	Potato = { Price = 5, Pack = 3 },
	Parsley = { Price = 4, Pack = 3 },
	Dill = { Price = 4, Pack = 3 },
	-- cooking v5 (2026-11-30): new produce, and seasonings (a jar seasons a dish; one portion each time it seasons
	-- something new, CookingServer Season)
	Garlic = { Price = 5, Pack = 3 },
	Mushroom = { Price = 6, Pack = 3 },
	Chili = { Price = 6, Pack = 3 },
	Kelp = { Price = 5, Pack = 3 },
	Thyme = { Price = 4, Pack = 3 },
	Paprika = { Price = 8, Pack = 5 },
	ChiliFlakes = { Price = 8, Pack = 5 },
	Curry = { Price = 10, Pack = 5 },
}

-- ================================================================ cooked dishes (2026-11-26, CookingServer at the pass)
-- a dish served at the pass pays once (DishPay): its price x quality x speed. Price = Base + the best fish's market
-- value x FishMult of its tier (2026-12-10, the user: a rarer fish pays a lot more; Fisch-style, the tier multiplies on
-- top of value's own tier x weight x mutation). Quality runs QualityMult[1] (raw / burnt) .. [2] (perfect); speed =
-- Par / time, held within Speed (beating par pays, never more than Speed[2]). A dish that isn't the recipe (wrong pan,
-- missing food) pays Wrong of that. Cooking never loses the fish: a dish pays at least Floor[1] x the fish's sale value
-- (Floor[2] if it isn't the recipe). Diners tip TipShare x the price (M.Customers).
M.Cooking = {
	-- (cooking v5, 2026-11-30: GarlicMushrooms .. DeepBake; the two-stage dishes pay most, they take longest)
	Base = { PanFried = 40, GardenSoup = 30, Grilled = 45, Stew = 60, Verde = 70,
		GarlicMushrooms = 32, KelpBroth = 40, RoastPotatoes = 42, ChiliFish = 55, BakedFish = 60, SharkSteak = 85, Chowder = 95, DeepBake = 110 },
	FishMult = { Common = 1.2, Uncommon = 1.4, Rare = 1.7, Epic = 2, Legendary = 2.5, Mythical = 3, Unique = 3.5, Secret = 4, Divine = 5 },
	Floor = { 1.2, 1 },
	MaxPay = 1200000,   -- one dish (not M.MaxPayout; >= the floor of the richest fish, ValueClamp 1 M x Floor 1.2) (2026-12-14 balance: was 1500000)
	QualityMult = { 0.35, 1.6 },
	Speed = { 0.85, 1.4 },
	Wrong = 0.3,
	XP = { PanFried = 30, GardenSoup = 22, Grilled = 34, Stew = 45, Verde = 55,
		GarlicMushrooms = 24, KelpBroth = 30, RoastPotatoes = 32, ChiliFish = 42, BakedFish = 45, SharkSteak = 65, Chowder = 75, DeepBake = 85 },
	-- cooking XP (2026-11-27, CookingConfig.CookLevelOf): CookXP[recipe] x (0.4 + 0.6 x score), x Wrong if not the recipe
	CookXP = { PanFried = 40, GardenSoup = 35, Grilled = 50, Stew = 60, Verde = 75,
		GarlicMushrooms = 35, KelpBroth = 45, RoastPotatoes = 48, ChiliFish = 60, BakedFish = 65, SharkSteak = 90, Chowder = 100, DeepBake = 115 },
	CookLevelCoins = 60,   -- coins x the level reached, paid once per cooking level (profile.CookPaid)
	-- (2026-12-13, the user: "dish pay should scale with the fish size and mutation") dish-only, on top of what Value
	-- already counts (the market price is untouched): x SizeMult of the fish's size class, x MutationTier of its
	-- mutation's tier (a Shiny on top without another mutation counts as Uncommon)
	-- (2026-12-14 balance: Value already counts size and mutation, so the dish's own multipliers are soft;
	-- was SizeMult 0.8/0.9/1/1.25/1.6/2.2, MutationTier 1.15/1.3/1.6/2)
	SizeMult = { Tiny = 0.9, Small = 0.95, Normal = 1, Large = 1.1, Huge = 1.2, Colossal = 1.3 },
	MutationTier = { Uncommon = 1.05, Rare = 1.1, VeryRare = 1.15, Ultra = 1.25 },
	FishXP = 0.5,   -- (2026-12-14 balance) a dish with a fish also gives FishXP x that fish's catch XP (x quality x speed)
}

-- the fish part of a dish's price, and the fish's sale value (0, 0 with no fish record)
function M.DishFish(rec: any?): (number, number)
	if not rec then return 0, 0 end
	local E = M.Cooking
	local spec = CFG.Species[rec.Sp]
	local mu = rec.Va and Mutations.Get(rec.Va)
	local mut = mu and (mu.Dish or E.MutationTier[mu.Tier]) or (rec.Sh == true and E.MutationTier.Uncommon) or 1
	-- (F10) the dish multiplies the value before the depth bonus (else cooking multiplies it); the floor uses the full value
	return M.Value(rec, true) * (E.FishMult[spec and spec.Rarity or "Common"] or 1) * (E.SizeMult[rec.Sz] or 1) * mut, M.Value(rec)
end

-- coins a served dish is worth (since 2026-12-13 the diner pays it at the table: CustomerServer), and its price (what
-- diners tip a share of). rec = the dish's best fish or nil
function M.DishPay(recipeId: string, rec: any?, score: number, secs: number, par: number, match: boolean): (number, number)
	local E = M.Cooking
	local fish, raw = M.DishFish(rec)
	local price = (E.Base[recipeId] or 30) + fish
	local qm = E.QualityMult[1] + (E.QualityMult[2] - E.QualityMult[1]) * math.clamp(score, 0, 1)
	local speed = math.clamp(par / math.max(secs, 1), E.Speed[1], E.Speed[2])
	local pay = math.max(price * qm * speed * (match and 1 or E.Wrong), raw * (match and E.Floor[1] or E.Floor[2]))
	return math.min(math.floor(pay + 0.5), E.MaxPay), math.floor(price + 0.5)
end

do   -- self-check: every tier has a multiplier and rarer never pays less; cooking never loses the fish
	local prev = 0
	for _, tier in Rarity.Order do
		local m = M.Cooking.FishMult[tier]
		assert(m and m >= prev, "EconomyConfig: Cooking.FishMult missing or falling at " .. tier)
		prev = m
	end
	-- (no M.Value here: it requires FishBuilder for reference weights; the per-tier table is checked in Studio)
	assert(select(1, M.DishPay("Grilled", nil, 0, 1e6, 60, true)) > 0, "EconomyConfig: a dish without fish pays nothing")
	assert(M.Cooking.Floor[1] >= M.Cooking.Floor[2] and M.Cooking.Floor[2] >= 1, "EconomyConfig: cooking must never lose the fish")
	assert(M.Cooking.MaxPay >= M.ValueClamp[2] * M.Cooking.Floor[1], "EconomyConfig: Cooking.MaxPay under the floor of the richest fish")
	prev = 0
	for _, c in FishSizes.Order do   -- (2026-12-13) every size class pays, bigger never less
		local m = M.Cooking.SizeMult[c]
		assert(m and m >= prev, "EconomyConfig: Cooking.SizeMult missing or falling at " .. c)
		prev = m
	end
	for tier in Mutations.Tiers do
		assert((M.Cooking.MutationTier[tier] or 0) >= 1, "EconomyConfig: Cooking.MutationTier missing or under 1 at " .. tier)
	end
end

-- restaurant customers (2026-12-08, vault "Restaurant Customers"). Since 2026-12-13 (the user: "they pay you with gold
-- coins, sacks etc.") the pass pays nobody: the diner pays the bill (the dishes' DishPay) plus the tip (TipShare x the
-- dish's price x MoodTip x TypeTip; Unhappy / Awful tip 0 but still pay the bill) as a coin pile on its table, the size
-- of the pile by the amount (Pile, PileFor; PileCap = one pile's Earn cap). Since 2026-12-14 (balance, the user) the
-- bill goes to each dish's cook and the tip to whoever carried it, one pile per payee, and only that payee collects it
-- (TableCoins); a pile nobody takes credits its payee after PileAutoSecs. Serving an allergic diner their allergen costs AllergyFine (what
-- the player has, at most), the bill and the tip.
M.Customers = {
	TipShare = 0.45,
	MoodTip = { Delighted = 1, Happy = 0.6, Okay = 0.25, Unhappy = 0, Awful = 0 },
	TypeTip = { Regular = 1, Tourist = 1.1, Business = 1.2, Enthusiast = 1.3, Grump = 0.7, Wealthy = 2.2, Critic = 1, Celebrity = 1.6 },
	AllergyFine = 40,
	-- the pile by the amount, smallest first: Kit = the model in ReplicatedStorage.CoinKit; Scale runs from [1] at the
	-- tier's bottom to [2] at its top (log scale; the last tier tops out at PileCap)
	Pile = {
		{ Max = 99, Kit = "CoinStack" },
		{ Max = 999, Kit = "CoinPile" },
		{ Max = 9999, Kit = "CoinPouch" },
		{ Max = 99999, Kit = "CoinSack" },
		{ Max = math.huge, Kit = "CoinChest" },
	},
	PileScale = { 1.2, 1.85 },   -- (12-13: 0.7 read too small on a table; then the user: "a little bit bigger")
	PileCap = 2900000,   -- two dishes at Cooking.MaxPay + a tip at MaxPayout (the largest bill) (2026-12-14 balance: was 3500000)
	PileAutoSecs = 150,
}

-- the coin pile for an amount: its kit name and scale
function M.PileFor(amount: number): (string, number)
	local C = M.Customers
	local lo = 1
	for i, t in C.Pile do
		if amount <= t.Max or i == #C.Pile then
			local hi = math.max(math.min(t.Max, C.PileCap), lo + 1)
			local f = math.clamp((math.log(math.max(amount, lo)) - math.log(lo)) / (math.log(hi) - math.log(lo)), 0, 1)
			return t.Kit, C.PileScale[1] + (C.PileScale[2] - C.PileScale[1]) * f
		end
		lo = t.Max + 1
	end
	return C.Pile[1].Kit, C.PileScale[1]   -- (unreachable: the last tier takes everything)
end

do   -- self-check (2026-12-13): the pile tiers rise and PileFor picks and scales them
	local C = M.Customers
	local prev = 0
	for _, t in C.Pile do
		assert(t.Max > prev and type(t.Kit) == "string", "EconomyConfig: Customers.Pile must rise")
		prev = t.Max
	end
	assert(C.Pile[#C.Pile].Max == math.huge, "EconomyConfig: the last pile tier must take any amount")
	local function is(a: number, kit: string, sc: number)
		local k, s = M.PileFor(a)
		assert(k == kit and math.abs(s - sc) < 1e-6, string.format("EconomyConfig: PileFor(%g) = %s %.3f", a, k, s))
	end
	is(1, "CoinStack", C.PileScale[1])
	is(99, "CoinStack", C.PileScale[2])
	is(100, "CoinPile", C.PileScale[1])
	is(999, "CoinPile", C.PileScale[2])
	is(10000, "CoinSack", C.PileScale[1])
	is(100000, "CoinChest", C.PileScale[1])
	is(1e9, "CoinChest", C.PileScale[2])
	local _, mid = M.PileFor(5000)
	assert(mid > C.PileScale[1] and mid < C.PileScale[2], "EconomyConfig: PileFor scale inside a tier")
	assert(C.PileCap >= 2 * M.Cooking.MaxPay + M.MaxPayout, "EconomyConfig: Customers.PileCap under the largest bill (2 dishes + tip)")
end

return M
