--!strict
-- RodBalance: a developer's report on the rod line-up (2026-12-01 rework). Not used by the game.
--   require(game.ServerStorage.RodBalance).Report()   -> a table as text: for every sold rod its best fishing spot, the
--   coins an hour it earns there, and how many hours of that the NEXT rod's price is. Prices in EconomyConfig.Rods are
--   set from this. It also checks the weights the config cannot: every fish has a sold rod built for its smallest size.
-- A model, not a measurement: an average player who eases off in time. Arrival odds are the game's own (species
-- weights, biome rarity, luck per tier, depth bands, size odds); catch times come from the fight notes in
-- FishingConfig (commons 6-35 s, rares 40-55 s, legendaries 1-3 min) scaled by the line and the reel. Weather counts
-- as average: storm bonuses for the share of time it storms, night bonuses for the share of night.
local RS = game:GetService("ReplicatedStorage")
local CFG = require(RS:WaitForChild("FishConfig")) :: any
local F = require(RS:WaitForChild("FishingConfig")) :: any
local Econ = require(RS:WaitForChild("EconomyConfig")) :: any
local Rarity = require(RS:WaitForChild("Rarity")) :: any
local FishBuilder = require(RS:WaitForChild("FishBuilder")) :: any
local Mutations = require(RS:WaitForChild("Mutations")) :: any   -- (2026-12-10) mutation odds and size classes
local FishSizes = require(RS:WaitForChild("FishSizes")) :: any
local Waters = require(RS:WaitForChild("Waters")) :: any

local M = {}

-- as FishingServer's (how strongly rod luck lifts each tier)
local LUCK_POW = { Common = 0, Uncommon = 0.3, Rare = 0.6, Epic = 0.8, Legendary = 1, Mythical = 1.25, Unique = 1.4 }
local NEED = { Common = 0.85, Uncommon = 0.9, Rare = 1.05, Epic = 1.2, Legendary = 1.45, Mythical = 1.75, Unique = 1.95 }   -- line a comfortable fight wants
local FIGHT = { Common = 8, Uncommon = 11, Rare = 28, Epic = 38, Legendary = 75, Mythical = 120, Unique = 160 }             -- s, a Medium fish on that line
local FLOOR = { UltraShallow = 34, Shallow = 70, MidShallow = 115, Deep = 225, MidDeep = 325, UltraDeep = 600, SuperUltraDeep = 900 }   -- studs of water
local WATER_FLOOR = { Icewater = 40 }   -- waters much shallower than their biome
local STORM, WEATHER_ONLY = 0.15, 0.25   -- share of time it rains or storms; share a weather-only species can come

local function nightShare(): number
	local from, to = CFG.NightFrom or 19, CFG.NightTo or 5
	return ((to - from) % 24) / 24
end

local function kgOf(name: string): number?
	local ok, ext = pcall(FishBuilder.Extent, name)
	if not ok or typeof(ext) ~= "Vector3" then return nil end
	return F.Weight(math.max(ext.X, ext.Y, ext.Z), Random.new(), 1)
end

-- coins an hour with `rod`, the hook `depth` studs down in `biome` (or one of its named waters), in `mode`
local function income(rod: any, biome: string, mode: string, depth: number, water: any?): number
	local st, pv = rod.Stats, rod.Passive or {}
	local night = nightShare()
	local luck = st.Luck * (pv.Luck or 1) * (1 + ((pv.NightLuck or 1) - 1) * night) * (1 + ((pv.DayLuck or 1) - 1) * (1 - night))
		* (1 + ((pv.StormLuck or 1) - 1) * STORM)
	luck += (pv.DepthLuck or 0) * depth / 100 + (pv.Streak and pv.Streak.Max * 0.7 or 0)
	if pv.Bloom then luck *= 1 + pv.Bloom.Chance * (pv.Bloom.Luck - 1) end   -- every so-manieth cast is a bloomed one
	if pv.Solar then
		-- Mean of the daylight sine, assuming half the daylight hours are bright.
		local mean = pv.Solar.Horizon + (pv.Solar.Noon - pv.Solar.Horizon) * 2 / math.pi
		luck *= 1 + mean * (1 - night) * (1 + pv.Solar.Cloud) / 2
	end
	local lure = st.Lure * (pv.Lure or 1) * (1 + ((pv.NightLure or 1) - 1) * night) * (mode == "Deep" and pv.DeepLure or 1)
	local bd = F.Biomes[biome]
	local y = mode == "Shallow" and -F.Modes.Leader or -depth
	local sumW, coins, secs = 0, 0, 0
	local function expected(atNight: boolean, wet: boolean): number
		local odds = Mutations.Odds({ mult = pv.Mutation or 1, biome = biome, night = atNight, storm = wet,
			signature = pv.Signature })
		local value = 1
		for id, p in odds do value += p * ((Econ.Mutation[id] or 1) - 1) end
		return value
	end
	local mutation = expected(false, false)
	if pv.Signature and pv.Signature.Day then mutation += night * (expected(true, false) - mutation) end
	if pv.Signature and pv.Signature.Storm then mutation += STORM * (expected(false, true) - mutation) end
	local trench = F.TrenchAssist(biome, if mode == "Deep" then depth else 0)
	local reel = (pv.ReelBoost or 1) * (1 + (F.TrenchReel - 1) * trench)
	local record = { Dp = if mode == "Deep" then depth else 0 }
	for name, spec in CFG.Species do
		if spec.Special or spec.Event or F.ModeOf(spec) ~= mode or not F.CanLand(rod, name) then continue end
		local inBiome = false
		for _, b in spec.Biomes or { "UltraShallow" } do inBiome = inBiome or b == biome or (water ~= nil and b == water.Id) end
		if not inBiome or y < spec.Depth[1] - F.SinkTolerance or y > spec.Depth[2] + F.RiseTolerance then continue end
		local r = spec.Rarity or "Common"
		local w = spec.Weight * (water and water.More and water.More[name] or 1) * ((bd.Rarity or {})[Rarity.Odds(r)] or 1) * luck ^ LUCK_POW[r]
			* (spec.Night and night or 1) * ((spec.Weather and spec.Weather.Only) and WEATHER_ONLY or 1)
		local ref = kgOf(name)
		if w <= 0 or not ref then continue end
		-- over its sizes: what it sells for, how long it takes, how often it is landed
		local sw, val, time = 0, 0, 0
		local sizeW = FishSizes.Weights(F.Modes[mode].Sizes, pv.Big)
		local bands = FishSizes.Bands[FishSizes.ProfileOf(spec)]
		local base = Econ.DepthBase(Econ.SpeciesBase[name] or Econ.RarityBase[r] or 12, record)
		for _, c in FishSizes.Order do   -- each size class at the middle of its scale band
			local z = { Scale = math.sqrt(bands[c][1] * bands[c][2]) }
			local zw = sizeW[c]
			local kg = ref * z.Scale ^ 3
			local over = F.OverloadOf(kg, st.MaxKg)
			local line = st.LineStrength * (pv.Strength or 1) / over * (1 + 0.2 * st.Control)
			local land = math.clamp(0.97 - 1.2 * math.max(0, NEED[r] - line), 0.05, 0.97)
			if pv.NoSnag or pv.NoThrow then land = math.min(0.97, land + 0.03) end   -- the careless losses are gone
			if pv.Spirit then land += (1 - land) * pv.Spirit.Chance * 0.6 end        -- a worn-down fish landed anyway (not every loss is one)
			local fight = FIGHT[r] * z.Scale ^ 1.3 * (NEED[r] / math.min(st.LineStrength / over, 3)) * (10 / (st.ReelSpeed * reel)) ^ 0.6
				/ (pv.Tire or 1) * (1 - (pv.Opening or 0)) * (pv.Collapse and 0.8 or 1) * (pv.Freeze and 0.85 or 1) * (pv.Bolt and 0.75 or 1)
				* (pv.Lull and 0.9 or 1) * (pv.NoRecover and 0.88 or 1) * (pv.Sear and 0.85 or 1)
			fight /= 1 + (F.TrenchFatigue - 1) * trench
			if pv.SurgeReel then
				local surge = pv.SurgeReel
				local active = math.max(0, fight - surge.Every)
				local boosted = math.floor(active / surge.Every) * surge.Time + math.min(active % surge.Every, surge.Time)
				fight /= (1 + boosted / fight * (surge.Speed - 1)) ^ 0.6
			end
			local fee = pv.Fee or 0
			if pv.ChainPay then
				-- Chance that each earlier landing in a capped run also succeeded.
				for i = 1, math.round(pv.ChainPay.Max / pv.ChainPay.Per) do fee += pv.ChainPay.Per * land ^ (i - 1) end
			end
			local worth = base * math.clamp((z.Scale ^ 3) ^ Econ.WeightPow, Econ.WeightClamp[1], Econ.WeightClamp[2]) * mutation
				* (Econ.SizeMult[c] or 1) * (1 + (pv.Twin or 0)) * (1 + fee)
			if pv.GiftEvery then
				local tiny = math.sqrt(bands.Tiny[1] * bands.Tiny[2])
				worth += base * math.clamp((tiny ^ 3) ^ Econ.WeightPow, Econ.WeightClamp[1], Econ.WeightClamp[2]) / pv.GiftEvery
			end
			sw += zw
			val += zw * land * worth
			time += zw * (land * fight + (1 - land) * fight * 0.6)
		end
		local rank = Rarity.Get(r).Rank - 1
		sumW += w
		coins += w * val / sw
		secs += w * (time / sw + 3 * (1 + 0.3 * rank))   -- the fight, and the look it takes before it bites
	end
	if sumW <= 0 then return 0 end
	-- one catch: cast and land the fish, sink the bait (line given), wait for an arrival, then the above
	local wait = (bd.SpawnEvery[1] + bd.SpawnEvery[2]) / 2 / lure
	return 3600 * (coins / sumW) / (7 + (mode == "Deep" and F.GiveLineTime(depth, biome) or 0) + wait + secs / sumW)
end

local function best(rod: any): (number, string)
	local top, where = 0, "-"
	local spots = {}
	for biome, floor in FLOOR do table.insert(spots, { biome, floor }) end
	for _, w in Waters.List do table.insert(spots, { w.Biome, WATER_FLOOR[w.Id] or FLOOR[w.Biome], w }) end
	for _, s in spots do
		local biome, floor, water = s[1], s[2], s[3]
		for _, mode in { "Shallow", "Deep" } do
			local d = 10
			repeat
				local depth = math.min(d, rod.Stats.MaxDepth, floor)
				local c = income(rod, biome, mode, depth, water)
				if c > top then top, where = c, string.format("%s %s %dm", (water or F.Biomes[biome]).Label, mode, F.Metres(depth)) end
				d += 25
			until depth >= math.min(rod.Stats.MaxDepth, floor) or mode == "Shallow"
		end
	end
	return top, where
end

-- Same coins/hour model as BestSpot, at a fixed depth for rod comparisons.
function M.DeepIncome(id: string, biome: string, depth: number): number
	local rod = F.RodById[id]
	assert(rod and FLOOR[biome] and depth > 0 and depth <= math.min(rod.Stats.MaxDepth, FLOOR[biome]))
	return income(rod, biome, "Deep", depth)
end

-- Useful for owner prototypes without adding them to the purchase ladder.
function M.BestSpot(id: string): (number, string)
	return best(assert(F.RodById[id], "Unknown rod"))
end

function M.Report(): string
	local out = { "rod | price | coins/h | hours for its price on the rod before | best spot" }
	local prev: number? = nil
	local total = 0
	for _, rod in F.Rods do
		if rod.Admin or rod.Trial then continue end
		local c, where = best(rod)
		local price = Econ.Rods[rod.Id].Price
		local hours = prev and price / prev or 0
		total += hours
		table.insert(out, string.format("%-12s %9d %8d %6.1f h  %s", rod.Id, price, c, hours, where))
		prev = c
	end
	table.insert(out, string.format("every rod, one after another: %.0f h of fishing (sales only; level rewards, quests and cooking pay on top)", total))
	-- the weights: each fish has a sold rod that reaches it, holds it and is built for at least its smallest size
	local miss = {}
	for name, spec in CFG.Species do
		if spec.Event then continue end
		local ref, small, ok = kgOf(name), math.huge, false
		for _, z in spec.Sizes or CFG.Sizes do small = math.min(small, z.Scale) end
		for _, rod in F.Rods do
			if not rod.Admin and not rod.Trial and F.CanLand(rod, name) and rod.Stats.MaxDepth >= -(spec.Depth[2] + F.RiseTolerance)
				and (not ref or rod.Stats.MaxKg >= ref * small ^ 3) then ok = true end
		end
		if not ok then table.insert(miss, name) end
	end
	table.insert(out, #miss == 0 and "weights: every fish has a sold rod built for it" or ("NO SOLD ROD IS BUILT FOR: " .. table.concat(miss, ", ")))
	return table.concat(out, "\n")
end

return M
