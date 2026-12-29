--!strict
-- FishingData: each player's fish log (catalogue) and fish bag, saved in a DataStore, plus the fish Tools in the
-- Backpack. The only writer of fishing player data. (vault "Fishing System", skill roblox-datastore-safety)
--
-- Saved profile (Schema 1), key "p_<UserId>":
--   Log = { [species] = { N = caught, Best = kg, BestId = FishId, First = os.time(), Len = longest studs } }   (only successful catches)
--   Bag = { { Id, Sp, Kg, Sz, Sc, Ra, Va, Val, At } }   (fish carried; MaxBag)
--   Total = fish caught ever, Lease = { Job, Token, Exp }
--   Rod = equipped rod id, Rods = { [id] = true } rods owned besides the free starter (bought from the rod vendor)
--   (Rod / Rods were added later inside Schema 1: additive, a profile without them reads as the starter rod)
--   Gear = { Bait = id, Light = id, Lantern = id } equipped gear (GearConfig; added 2026-11-18, additive like Rod). Lights
--   and lanterns you own are not saved: they follow from Log / Total (GearConfig.Unlocked), so they never drift from the log.
--   Money = coins (Currency's balance lives here since 2026-11-18; new profiles start with GearConfig.StartCoins)
--   Baits = { [id] = count } consumable baits bought with coins (the Worm is free and not counted); BaitsV = 1 once the
--   one-time stack for baits unlocked under the old milestone rules was granted (additive, like RodsV)
--   Order = { key } the hotbar / bag order the player dragged into place (FishBag): FishIds and "Rod" (additive; keys
--   of fish no longer carried are harmless, FishBag skips them, and new items go after the listed ones)
--   Economy & progression (2026-11-19, additive; written only through Economy, read with M.Profile):
--   XP = total XP (the level is derived, EconomyConfig.LevelOf), LvPaid = highest level whose reward was paid,
--   Found = { [biome] = true } places discovered, Claimed = { [key] = true } one-time rewards paid,
--   Boats = { [type] = true } boats bought, Bag[i].Lock = true: never sold
--   Store = { [boat type] = { the same records as Bag } } fish kept in that boat's chest or freezer (2026-12-29, additive;
--   only MoveFish changes it, only while the profile is saved). A fish is in Bag or in one Store list, never in both.
--   Quests = { A = { [questId] = { P = { count per goal } } }, D = { [questId] = os.time of the last hand-in } } the quest
--   boards (2026-11-24, additive; written only through Quests). The old random Contracts board was dropped that day:
--   a profile's Contracts key is no longer read, so it falls away at the next save.
--   Crew = { [otherUserId] = { counters } } shared memories with other players (2026-11-22, additive; Social.server)
--   Pantry = { [ingredient] = count } kitchen ingredients (2026-11-26, additive; CookingServer). A profile without it gets
--   CookingConfig.StarterPantry once. Bag[i].Cooking = true: the fish lies on a cutting board (CookingServer); it has no
--   Tool and nothing else may use it; load clears the flag, so a crash or a rejoin before the first cut gives it back.
--   CookBest = { [recipeId] = seconds } the fastest good dish of each recipe (2026-11-26, additive; CookingServer)
--   CookXP = number, CookPaid = the highest cooking level whose reward was paid, CookStats = { N = dishes served, R =
--   { [recipeId] = dishes that were the recipe }, S = { [recipeId] = best stars } } (2026-11-27, additive; CookingServer).
--   A profile without CookXP that has CookBest entries starts at the level of the hardest recipe it has cooked.
--   Dex = { [species] = { ["<mutation or N>|<size class>"] = { T = first os.time, K = best kg } } } the collection index,
--   Records = { Heavy, Rare, RareMu = brief, Top = { brief } (the five rarest, the showcase), Muts = { [id] = n },
--   Sizes = { [class] = n }, Mutated = n } personal records; brief = { Sp, Kg, Sz, Sc, Va, Od, At } (2026-12-10, additive).
--   Bag[i].Od = the catch's odds, 1 in Od (CatchOdds; nil for older and debug fish). Bag[i].Sz is a FishSizes class
--   since 2026-12-10: older Mini / Medium / Big are renamed at load.
--   Restaurant = { Name = the RAW name the owner typed ("" = the default sign), Level = 1..2,
--   Fish = { Sp, Va, Sh, Id } the look of the catch on its sign (nil = the Blue Tang), kept after that fish is gone } the player's FISH & DINE,
--   which follows them to whichever Start<k> pier they get (2026-12-13, additive; RestaurantSign.server filters the name
--   each time it is shown; RestaurantConfig.CleanName is the name rule)
-- Safety: UpdateAsync only, with a 90 s session lease renewed by the 30 s autosave; a load that throws or finds a live
-- lease of another server never gets a save path (the player plays on, and is told progress is not being saved).
-- Studio writes to a separate store so tests never touch live data.
local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local RS = game:GetService("ReplicatedStorage")
local F = require(RS:WaitForChild("FishingConfig")) :: any
local Admin = require(script.Parent:WaitForChild("AdminService")) :: any
local CFG = require(RS:WaitForChild("FishConfig")) :: any
local Rarity = require(RS:WaitForChild("Rarity")) :: any
local FishBuilder = require(RS:WaitForChild("FishBuilder")) :: any
local Gear = require(RS:WaitForChild("GearConfig")) :: any
local Currency = require(script.Parent:WaitForChild("Currency")) :: any
local Econ = require(RS:WaitForChild("EconomyConfig")) :: any
local Quest = require(RS:WaitForChild("QuestConfig")) :: any
local Cook = require(RS:WaitForChild("CookingConfig")) :: any
local GameSettings = require(RS:WaitForChild("GameSettings")) :: any
local SeaChart = require(RS:WaitForChild("SeaChart"))
local Mutations = require(RS:WaitForChild("Mutations")) :: any   -- (2026-12-10) index cells, records, the fish's look
local FishSizes = require(RS:WaitForChild("FishSizes")) :: any
local MutationLook = require(RS:WaitForChild("MutationLook")) :: any
local FishStorage = require(script.Parent:WaitForChild("FishStorage")) :: any
local RestCfg = require(RS:WaitForChild("RestaurantConfig")) :: any
local ServerStorage = game:GetService("ServerStorage")

local M = {}

local SCHEMA = 1
local LEASE = 90
local AUTOSAVE = 30
local STORE = RunService:IsStudio() and "FishingV2_Studio" or "FishingV2"
local JOB = game.JobId ~= "" and game.JobId or "studio"

type Profile = { Schema: number, Log: { [string]: any }, Bag: { any }, Total: number, Rod: string, Rods: { [string]: boolean }, RodsV: number,
	Gear: { [string]: string }, Money: number, Baits: { [string]: number }, BaitsV: number, Order: { string },
	XP: number, LvPaid: number, Found: { [string]: boolean }, Claimed: { [string]: boolean }, Quests: any, Boats: { [string]: boolean }, Store: { [string]: { any } },
	Crew: { [string]: { [string]: number } }, Pantry: { [string]: number }, CookBest: { [string]: number },
	CookXP: number, CookPaid: number, CookStats: { N: number, R: { [string]: number }, S: { [string]: number } },
	Settings: { [string]: number | boolean }, Dex: { [string]: { [string]: { T: number, K: number } } }, Records: any,
	Restaurant: { Name: string, Level: number, Fish: any? }, ChartV1: string, StoryStep: string? }
type Entry = { profile: Profile, state: string, token: string, dirty: boolean, key: string }
local entries: { [Player]: Entry } = {}

M.LogChanged = Instance.new("BindableEvent")   -- (player) -> FishingServer pushes the new log to the client

local store: DataStore? = nil
pcall(function() store = DataStoreService:GetDataStore(STORE) end)

local function template(): Profile
	return { Schema = SCHEMA, Log = {}, Bag = {}, Total = 0, Rod = F.StarterRod, Rods = {}, RodsV = 2, Gear = table.clone(Gear.Starter),
		Money = Gear.StartCoins, Baits = {}, BaitsV = 1, Order = {}, XP = 0, LvPaid = 1, Found = {}, Claimed = {}, Quests = { A = {}, D = {} }, Boats = {}, Store = {}, Crew = {},
		Pantry = table.clone(Cook.StarterPantry), CookBest = {}, CookXP = 0, CookPaid = 1, CookStats = { N = 0, R = {}, S = {} },
		Settings = { FirstShift = true }, Dex = {}, Records = { Muts = {}, Sizes = {}, Top = {}, Mutated = 0 }, Restaurant = { Name = "", Level = 1 }, ChartV1 = SeaChart.Empty }
end

-- (2026-12-10) a record's short copy for the personal records / showcase; nil when the input is not a sane catch
local function brief(r: any): any?
	if type(r) ~= "table" or type(r.Sp) ~= "string" or not CFG.Species[r.Sp] or type(r.Kg) ~= "number" or r.Kg ~= r.Kg then return nil end
	return { Sp = r.Sp, Kg = r.Kg, Sz = FishSizes.Norm(r.Sz), Sc = type(r.Sc) == "number" and r.Sc or nil,
		Va = Mutations.Get(r.Va) and r.Va or nil, Od = type(r.Od) == "number" and r.Od == r.Od and r.Od or nil,
		At = type(r.At) == "number" and math.floor(r.At) or os.time() }
end
local TOP = 5   -- the showcase keeps this many of the rarest catches

local function addTop(R: any, b: any)
	if not b.Od then return end
	table.insert(R.Top, b)
	table.sort(R.Top, function(x, y) return (x.Od or 0) > (y.Od or 0) end)
	while #R.Top > TOP do table.remove(R.Top) end
end

-- the index cell of a catch, and its personal records; returns the new cell's key (or nil) and the records it set
local function logCatch(prof: any, rec: any): (string?, { string }?)
	local key = (rec.Va or "N") .. "|" .. rec.Sz
	local dex = prof.Dex[rec.Sp]
	if not dex then
		dex = {}
		prof.Dex[rec.Sp] = dex
	end
	local newKey: string? = nil
	if not dex[key] then
		dex[key] = { T = rec.At, K = rec.Kg }
		newKey = key
	elseif rec.Kg > dex[key].K then
		dex[key].K = rec.Kg
	end
	local R, b, got = prof.Records, brief(rec), {}
	if not b then return newKey, nil end
	if not R.Heavy or b.Kg > R.Heavy.Kg then R.Heavy = b table.insert(got, "Heaviest") end
	if b.Od and (not R.Rare or b.Od > (R.Rare.Od or 0)) then R.Rare = b table.insert(got, "Rarest") end
	local mu = Mutations.Get(b.Va)
	if mu then
		R.Mutated += 1
		R.Muts[mu.Id] = (R.Muts[mu.Id] or 0) + 1
		local cur = R.RareMu and Mutations.Get(R.RareMu.Va)
		if not cur or mu.N > cur.N then R.RareMu = b table.insert(got, "Mutation") end
	end
	R.Sizes[b.Sz] = (R.Sizes[b.Sz] or 0) + 1
	addTop(R, b)
	return newKey, #got > 0 and got or nil
end

-- the DataStore key. Studio test hook: ServerStorage attribute DevProfileKey = "fresh1" plays on key p_<id>_fresh1, a
-- brand-new profile that never touches your real Studio profile (read once at join, so it can't change mid-session).
local function keyOf(p: Player): string
	local suffix = RunService:IsStudio() and ServerStorage:GetAttribute("DevProfileKey")
	return "p_" .. p.UserId .. (typeof(suffix) == "string" and suffix ~= "" and ("_" .. suffix) or "")
end

-- a saved table of { [string] = true } with nothing else in it
local function flags(t: any): { [string]: boolean }
	local out = {}
	if type(t) == "table" then
		for k, v in t do
			if type(k) == "string" and #k <= 60 and v == true then out[k] = true end
		end
	end
	return out
end

local function retry<T>(fn: () -> T): (boolean, any)
	local ok, res = false, nil
	for i = 1, 4 do
		ok, res = pcall(fn)
		if ok then return true, res end
		if tostring(res):find("not allowed") or tostring(res):find("403") then break end   -- Studio API access off: permanent
		task.wait(0.6 * 2 ^ (i - 1) + math.random() * 0.3)
	end
	return false, res
end

-- Rods used to unlock at catch milestones (until 2026-11-17). Profiles saved before the vendor change keep what they
-- had earned: checked once on load, then RodsV = 2 marks the profile as converted.
local LEGACY_UNLOCK = {
	Copperline = { Catches = 5 }, Reefrunner = { Catches = 12, Species = 6 }, Lanternfish = { Catches = 25, Species = 12 },
	Tidecaller = { Catches = 45, Species = 18, Legendary = 1 }, Leviathan = { Catches = 80, Species = 26, Exotic = 1 },
}
local function statsOf(prof: Profile): { [string]: number }
	local st = { Catches = prof.Total, Species = 0, Legendary = 0, Exotic = 0 }
	for sp in prof.Log do
		st.Species += 1
		-- the old milestones counted the old tiers: Legendary, and Exotic (now Mythical + Unique)
		local odds = Rarity.Odds(CFG.Species[sp] and CFG.Species[sp].Rarity)
		if odds == "Legendary" then st.Legendary += 1 elseif odds == "Exotic" then st.Exotic += 1 end
	end
	return st
end

-- XP a catch log is worth: every catch at its tier's XP (Medium size), plus the first-catch bonus per species
function M.LogXP(log: { [string]: any }): number
	local xp = 0
	for sp, en in log do
		if type(en) == "table" and CFG.Species[sp] then
			local n = type(en.N) == "number" and math.clamp(math.floor(en.N), 0, 1e6) or 0
			if n > 0 then xp += Econ.CatchXPOf({ Sp = sp }, true) + (n - 1) * Econ.CatchXPOf({ Sp = sp }, false) end
		end
	end
	return xp
end

-- an inventory order from a profile or a client: a list of short keys, nothing else (nil = not a valid list)
local ORDER_MAX = F.MaxBag + 4
function M.CleanOrder(list: any): { string }?
	if type(list) ~= "table" then return nil end
	local out, seen = {}, {}
	for i, k in list do
		if type(i) ~= "number" or #out >= ORDER_MAX then break end
		if type(k) == "string" and #k <= 40 and not seen[k] then
			seen[k] = true
			table.insert(out, k)
		end
	end
	return out
end

-- ================================================================ load / save
local function load(p: Player): Entry
	local token = HttpService:GenerateGUID(false)
	local key = keyOf(p)
	local e: Entry = { profile = template(), state = "failed", token = token, dirty = false, key = key }
	if not store then return e end
	local result = "failed"
	local loaded: any = nil
	local ok, err = retry(function()
		return (store :: DataStore):UpdateAsync(key, function(old: any, info: DataStoreKeyInfo?)
			local now = os.time()
			if type(old) == "table" then
				if type(old.Schema) == "number" and old.Schema > SCHEMA then result = "failed" return nil end   -- newer than this server
				local lease = old.Lease
				if type(lease) == "table" and lease.Job ~= JOB and (lease.Exp or 0) > now then result = "locked" return nil end
			end
			local data = type(old) == "table" and old or template()
			-- Only a confirmed new key starts the voyage. Failed loads and older profiles keep their menu.
			if old == nil then data.StoryStep = "Intro" end
			data.Lease = { Job = JOB, Token = token, Exp = now + LEASE }
			result, loaded = "ready", data
			return data, info and info:GetUserIds() or { p.UserId }, info and info:GetMetadata() or nil
		end)
	end)
	if not ok then warn("[FishingData] load failed for " .. p.Name .. ": " .. tostring(err)) return e end
	if result ~= "ready" then
		warn("[FishingData] " .. p.Name .. " not loaded: " .. result)
		e.state = result
		return e
	end
	local prof = template()
	prof.StoryStep = if type(loaded.StoryStep) == "string" then loaded.StoryStep else nil
	prof.Log = type(loaded.Log) == "table" and loaded.Log or {}
	prof.Bag = type(loaded.Bag) == "table" and loaded.Bag or {}
	local fish = table.clone(prof.Bag)
	for bt, list in type(loaded.Store) == "table" and loaded.Store or {} do   -- (kept whatever its boat or room is now: never lose a fish)
		if type(bt) == "string" and type(list) == "table" and #list > 0 then
			prof.Store[bt] = list
			table.move(list, 1, #list, #fish + 1, fish)
		end
	end
	for _, r in fish do   -- a fish left on a cutting board (crash, leave) comes back
		if type(r) == "table" then
			r.Cooking = nil
			if r.Fav then r.Lock, r.Fav = true, nil end   -- (2026-12-28) favorites are locks now
			r.Sz = FishSizes.Norm(r.Sz)   -- (2026-12-10) Mini / Medium / Big -> Tiny / Normal / Large
			if not Mutations.Get(r.Va) then r.Va = nil end
			-- (2026-12-10) appraisal: Sh = Shiny for good, Ap = times appraised, Kg0 = the weight it was caught at
			r.Sh = r.Sh == true or nil
			if r.Sh and r.Va == "Shiny" then r.Va = nil end
			r.Ap = (type(r.Ap) == "number" and r.Ap == r.Ap and r.Ap >= 1) and math.floor(math.min(r.Ap, 1e9)) or nil
			r.Kg0 = (type(r.Kg0) == "number" and r.Kg0 == r.Kg0 and r.Kg0 > 0) and r.Kg0 or nil
			r.Dp = (type(r.Dp) == "number" and r.Dp == r.Dp and r.Dp >= 1) and math.floor(math.min(r.Dp, Econ.Depth.Max)) or nil
		end
	end
	prof.Total = type(loaded.Total) == "number" and loaded.Total or 0
	prof.Rod = type(loaded.Rod) == "string" and F.RodById[loaded.Rod] and loaded.Rod or F.StarterRod
	prof.Rods = type(loaded.Rods) == "table" and loaded.Rods or {}
	if type(loaded.Gear) == "table" then   -- keep only ids that still exist; ownership is checked when it is read
		for _, slot in Gear.Slots do
			local id = loaded.Gear[slot]
			if type(id) == "string" and Gear.ById[slot][id] then prof.Gear[slot] = id end
		end
	end
	-- coins: a profile saved before coins were saved starts with the starting coins
	prof.Money = type(loaded.Money) == "number" and loaded.Money == loaded.Money and math.clamp(math.floor(loaded.Money), 0, Currency.Max) or Gear.StartCoins
	if type(loaded.Baits) == "table" then   -- known consumable baits, whole non-negative counts
		for id, n in loaded.Baits do
			local item = type(id) == "string" and Gear.ById.Bait[id]
			if item and not item.Free and type(n) == "number" and n == n and n >= 1 then prof.Baits[id] = math.floor(math.min(n, 1e6)) end
		end
	end
	prof.Order = M.CleanOrder(loaded.Order) or {}
	local function num(v: any): number? return type(v) == "number" and v == v and v > -1e15 and v < 1e15 and v or nil end
	prof.XP = math.max(0, math.floor(num(loaded.XP) or 0))
	prof.LvPaid = math.max(math.floor(num(loaded.LvPaid) or 1), 1)   -- no upper clamp: no level cap (2026-12-13)
	if loaded.XP == nil then   -- one time: a profile from before XP gets it for the catches already in its log, with
		-- those levels marked paid (old progress counts, but no flood of back-pay coins)
		prof.XP = M.LogXP(prof.Log)
		prof.LvPaid = (Econ.LevelOf(prof.XP))
	end
	prof.Found, prof.Claimed, prof.Boats = flags(loaded.Found), flags(loaded.Claimed), flags(loaded.Boats)
	prof.ChartV1 = SeaChart.clean(loaded.ChartV1)
	do   -- quests: known ids only, whole non-negative counts, at most MaxActive carried
		local qs, A, D = loaded.Quests, {}, {}
		local n = 0
		if type(qs) == "table" and type(qs.A) == "table" then
			for id, e in qs.A do
				local q = type(id) == "string" and Quest.ById[id]
				if q and type(e) == "table" and type(e.P) == "table" and n < Quest.MaxActive then
					local P = {}
					for i, g in q.Goals do
						local v = e.P[i]
						P[i] = type(v) == "number" and v == v and math.clamp(math.floor(v), 0, g.N or 1) or 0
					end
					A[id] = { P = P }
					n += 1
				end
			end
		end
		if type(qs) == "table" and type(qs.D) == "table" then
			for id, t in qs.D do
				if type(id) == "string" and Quest.ById[id] and type(t) == "number" and t == t then D[id] = math.floor(t) end
			end
		end
		prof.Quests = { A = A, D = D }
	end
	do   -- (2026-12-10) the collection index and the personal records: known species and mutations, sane numbers
		if type(loaded.Dex) == "table" then
			for sp, cells in loaded.Dex do
				if type(sp) == "string" and CFG.Species[sp] and type(cells) == "table" then
					local out = {}
					for k, c in cells do
						if type(k) == "string" and #k <= 40 and type(c) == "table" and num(c.T) and num(c.K) then out[k] = { T = math.floor(c.T), K = c.K } end
					end
					prof.Dex[sp] = out
				end
			end
		else   -- one time: the fish still in the bag fill their cells (older catches left no mutation / size trace)
			for _, r in prof.Bag do
				if type(r) == "table" and brief(r) then logCatch({ Dex = prof.Dex, Records = prof.Records }, brief(r)) end
			end
		end
		local R = loaded.Records
		if type(R) == "table" then
			local P = prof.Records
			P.Heavy, P.Rare, P.RareMu = brief(R.Heavy), brief(R.Rare), brief(R.RareMu)
			P.Mutated = math.max(0, math.floor(num(R.Mutated) or 0))
			for _, key in { "Muts", "Sizes" } do
				if type(R[key]) == "table" then
					for id, n in R[key] do
						if type(id) == "string" and (Mutations.Get(id) or FishSizes.Classes[id]) and num(n) then P[key][id] = math.clamp(math.floor(n), 0, 1e9) end
					end
				end
			end
			if type(R.Top) == "table" then
				for _, t in R.Top do
					local b = brief(t)
					if b then addTop(P, b) end
				end
			end
		end
	end
	prof.Crew = type(loaded.Crew) == "table" and loaded.Crew or {}   -- Social's shared memories (Social.server cleans and caps it)
	prof.Settings = GameSettings.Clean(loaded.Settings)   -- the player's settings (MainMenu.server), known keys only
	if type(loaded.Restaurant) == "table" then   -- (2026-12-13) a bad name falls back to the default sign, never blocks a save
		prof.Restaurant.Name = RestCfg.CleanName(loaded.Restaurant.Name) or ""
		prof.Restaurant.Level = math.clamp(math.floor(num(loaded.Restaurant.Level) or 1), 1, 2)
		local f = loaded.Restaurant.Fish
		if type(f) == "table" and type(f.Sp) == "string" and FishBuilder.Has(f.Sp) then
			prof.Restaurant.Fish = { Sp = f.Sp, Va = Mutations.Get(f.Va) and f.Va or nil, Sh = f.Sh == true or nil, Id = type(f.Id) == "string" and f.Id or nil }
		end
	end
	if type(loaded.Pantry) == "table" then   -- known ingredients, whole counts
		prof.Pantry = {}
		for id, n in loaded.Pantry do
			if type(id) == "string" and Cook.IngredientById[id] and type(n) == "number" and n == n and n >= 1 then
				prof.Pantry[id] = math.floor(math.min(n, Cook.MaxStock))
			end
		end
	end   -- else: the template's starter pantry
	if type(loaded.CookBest) == "table" then   -- best seconds per recipe (the kitchen's speedrun)
		for id, t in loaded.CookBest do
			if type(id) == "string" and Cook.RecipeById[id] and type(t) == "number" and t == t and t > 0 then prof.CookBest[id] = t end
		end
	end
	do   -- the cooking level and its stats (2026-11-27): whole, non-negative numbers, known recipes only
		local cx = num(loaded.CookXP)
		if cx then
			prof.CookXP = math.clamp(math.floor(cx), 0, 1e9)
			prof.CookPaid = math.clamp(math.floor(num(loaded.CookPaid) or 1), 1, Cook.MaxCookLevel)
		else   -- one time: a cook from before levels keeps every recipe they have already served well
			local lv = 1
			for id in prof.CookBest do lv = math.max(lv, Cook.RecipeById[id].Level) end
			prof.CookXP, prof.CookPaid = Cook.CookXPFor(lv), lv
		end
		local st = loaded.CookStats
		if type(st) == "table" then
			prof.CookStats.N = math.clamp(math.floor(num(st.N) or 0), 0, 1e9)
			for _, key in { "R", "S" } do
				if type(st[key]) == "table" then
					for id, n in st[key] do
						if type(id) == "string" and Cook.RecipeById[id] and num(n) then
							prof.CookStats[key][id] = math.clamp(math.floor(n), 0, key == "S" and 5 or 1e9)
						end
					end
				end
			end
		end
	end
	if loaded.BaitsV ~= 1 then   -- one time: baits unlocked under the old milestone rules come with a free stack
		for _, item in Gear.Items.Bait do
			if item.Legacy then
				local have, need = Gear.ProgressOf(item.Legacy, prof.Log, prof.Total)
				if have >= need then prof.Baits[item.Id] = (prof.Baits[item.Id] or 0) + Gear.LegacyStack end
			end
		end
	end
	if loaded.RodsV ~= 2 then   -- one time: rods earned under the old catch milestones stay owned
		local st = statsOf(prof)
		for id, need in LEGACY_UNLOCK do
			local ok = true
			for k, n in need do ok = ok and st[k] >= n end
			if ok then prof.Rods[id] = true end
		end
	end
	e.profile, e.state = prof, "ready"
	return e
end

-- write the profile, fenced by our lease token; release = drop the lease (leaving)
local function save(p: Player, e: Entry, release: boolean)
	if e.state ~= "ready" or not store then return end
	local prof = e.profile
	local snapshot = HttpService:JSONDecode(HttpService:JSONEncode(prof))   -- copy outside the transform (no yields inside)
	local lost = false
	local ok, err = retry(function()
		return (store :: DataStore):UpdateAsync(e.key, function(old: any, info: DataStoreKeyInfo?)
			if type(old) == "table" and type(old.Lease) == "table" and old.Lease.Token ~= e.token and (old.Lease.Exp or 0) > os.time() then
				lost = true   -- another server owns this player now: stop writing
				return nil
			end
			snapshot.Lease = not release and { Job = JOB, Token = e.token, Exp = os.time() + LEASE } or nil
			return snapshot, info and info:GetUserIds() or { p.UserId }, info and info:GetMetadata() or nil
		end)
	end)
	if lost then
		e.state = "locked"
		warn("[FishingData] lease lost for " .. p.Name .. ", no further saves")
	elseif ok then
		e.dirty = false
	else
		warn("[FishingData] save failed for " .. p.Name .. ": " .. tostring(err))
	end
end

-- (2026-12-13) run synchronously before a save that ends a session: fn(p) on a player's leave (entry still live),
-- fn(nil) on shutdown. Last-moment credits (TableCoins' uncollected piles) land in the profile before its snapshot
M.BeforeSave = {} :: { (Player?) -> () }
local function beforeSave(p: Player?)
	for _, fn in M.BeforeSave do
		local ok, err = pcall(fn, p)
		if not ok then warn("[FishingData] BeforeSave: " .. tostring(err)) end
	end
end

function M.Ready(p: Player): boolean
	local e = entries[p]
	return e ~= nil and e.state == "ready"
end

function M.Log(p: Player): { [string]: any }
	local e = entries[p]
	return e and e.profile.Log or {}
end

-- (2026-12-10) the collection index and personal records (FishingServer's FishDex request; read-only for callers)
function M.Dex(p: Player): ({ [string]: any }, any)
	local e = entries[p]
	return e and e.profile.Dex or {}, e and e.profile.Records or nil
end

-- Studio test hook: ServerStorage attribute DevNoOwnerBypass = true makes owners own only what they bought (rods, boats)
function M.NoOwnerBypass(): boolean
	return RunService:IsStudio() and ServerStorage:GetAttribute("DevNoOwnerBypass") == true
end

-- ================================================================ economy & progression (Economy is the only writer)
-- the live profile table (nil before the player's entry exists); call Touch after changing it so it is saved
function M.Profile(p: Player): Profile?
	local e = entries[p]
	return e and e.profile or nil
end
function M.Touch(p: Player)
	local e = entries[p]
	if e then e.dirty = true end
end
-- bought with coins (or the free starter), ignoring the owner bypass: what the shop sells you only once
function M.Bought(p: Player, id: string): boolean
	local e = entries[p]
	return id == F.StarterRod or (e ~= nil and e.profile.Rods[id] == true)
end

-- ================================================================ rods
-- Owned = the free starter rod + profile.Rods (bought from the rod vendor through GrantRod).
function M.Owns(p: Player, id: string): boolean
	if not F.RodById[id] then return false end
	if id == F.StarterRod then return true end
	if F.RodById[id].Admin then return Admin.IsOwner(p) and not M.NoOwnerBypass() end   -- admin rods: owners only, whatever was bought
	if Admin.IsOwner(p) and not M.NoOwnerBypass() then return true end   -- owners (AdminService) have every rod
	-- Studio test hook: ServerStorage attribute DevAllRods = true gives every rod (never on a live server)
	if RunService:IsStudio() and game:GetService("ServerStorage"):GetAttribute("DevAllRods") then return true end
	local e = entries[p]
	return e ~= nil and e.profile.Rods[id] == true
end

-- the rod vendor's entry point: the caller has already taken the payment
function M.GrantRod(p: Player, id: string): boolean
	local e = entries[p]
	if not e or not F.RodById[id] then return false end
	if not e.profile.Rods[id] then
		e.profile.Rods[id] = true
		e.dirty = true
		M.LogChanged:Fire(p)
	end
	return true
end

function M.Owned(p: Player): { string }
	local list = {}
	for _, r in F.Rods do
		if M.Owns(p, r.Id) then table.insert(list, r.Id) end
	end
	return list
end

-- the equipped rod (a rod that is no longer owned or no longer exists falls back to the starter)
function M.Rod(p: Player): string
	local e = entries[p]
	local id = e and e.profile.Rod or F.StarterRod
	return M.Owns(p, id) and id or F.StarterRod
end

function M.SetRod(p: Player, id: any): boolean
	local e = entries[p]
	if not e or typeof(id) ~= "string" or not M.Owns(p, id) then return false end
	if e.profile.Rod ~= id then
		e.profile.Rod = id
		e.dirty = true
	end
	return true
end

-- ================================================================ gear (baits, rod lights, boat lanterns)
-- Lights / lanterns: owned = unlocked by the catch log (GearConfig.Unlocked). Baits: owned = a count above zero (bought
-- with coins), the free Worm always. Owners get no bypass here: the unlocks and the shop are the feature.
function M.Total(p: Player): number
	local e = entries[p]
	return e and e.profile.Total or 0
end

-- how many of a bait you carry (math.huge for the free Worm)
function M.BaitCount(p: Player, id: string): number
	local item = Gear.ById.Bait[id]
	if not item then return 0 end
	if item.Free then return math.huge end
	local e = entries[p]
	return e and e.profile.Baits[id] or 0
end

function M.Baits(p: Player): { [string]: number }
	local e = entries[p]
	return e and table.clone(e.profile.Baits) or {}
end

local function owned(p: Player, item: any): boolean
	if item.Slot == "Bait" then return M.BaitCount(p, item.Id) > 0 end
	return Gear.Unlocked(item, M.Log(p), M.Total(p))
end

function M.GearOwned(p: Player): { [string]: { string } }
	local out = {}
	for _, slot in Gear.Slots do
		out[slot] = {}
		for _, item in Gear.Items[slot] do
			if owned(p, item) then table.insert(out[slot], item.Id) end
		end
	end
	return out
end

-- the equipped piece (one no longer owned, e.g. a bait used up, falls back to the starter, as M.Rod does)
function M.Gear(p: Player, slot: string): string
	local e = entries[p]
	local item = Gear.Get(slot, e and e.profile.Gear[slot])
	return owned(p, item) and item.Id or Gear.Starter[slot]
end

function M.SetGear(p: Player, slot: any, id: any): boolean
	local e = entries[p]
	if not e or typeof(slot) ~= "string" or not Gear.ById[slot] or typeof(id) ~= "string" then return false end
	local item = Gear.ById[slot][id]
	if not item or not owned(p, item) then return false end
	if e.profile.Gear[slot] ~= id then
		e.profile.Gear[slot] = id
		e.dirty = true
	end
	return true
end

-- buy packs of a bait (1 .. EconomyConfig.MaxPacks): the price leaves the coins and the packs join the counts in the
-- same step (no yield between). The level gate (EconomyConfig.Baits) holds here, so the Rod Rack's BUY obeys it too.
-- Returns ok, message, coins spent.
function M.BuyBait(p: Player, id: any, packs: any): (boolean, string, number)
	local e = entries[p]
	local item = typeof(id) == "string" and Gear.ById.Bait[id]
	if not e or not item or item.Free then return false, "That can't be bought", 0 end
	local n = packs == nil and 1 or (typeof(packs) == "number" and packs == math.floor(packs) and packs) or 0
	if n < 1 or n > Econ.MaxPacks then return false, "Buy 1 to " .. Econ.MaxPacks .. " packs", 0 end
	local listing = Econ.Baits[id]
	local level = Econ.LevelOf(e.profile.XP)
	if listing and listing.Req and listing.Req.Level and level < listing.Req.Level then
		return false, "Requires Level " .. listing.Req.Level, 0
	end
	local cost = item.Price * n
	if Currency.Get(p) < cost then return false, "Not enough coins", 0 end
	Currency.Add(p, -cost)   -- Currency.Changed writes the new balance into this profile
	e.profile.Baits[id] = (e.profile.Baits[id] or 0) + item.Pack * n
	e.dirty = true
	return true, "", cost
end

-- a bite took the bait: n of it are used up (the free Worm never runs out). Returns what is left.
function M.UseBait(p: Player, id: string, n: number): number
	local item = Gear.ById.Bait[id]
	local e = entries[p]
	if not item or item.Free or not e then return math.huge end
	local left = math.max(0, (e.profile.Baits[id] or 0) - n)
	e.profile.Baits[id] = left > 0 and left or nil
	e.dirty = true
	return left
end

-- ================================================================ inventory order (FishBag drag and drop)
function M.Order(p: Player): { string }
	local e = entries[p]
	return e and table.clone(e.profile.Order) or {}
end
function M.SetOrder(p: Player, list: any): boolean
	local e = entries[p]
	local clean = M.CleanOrder(list)
	if not e or not clean then return false end
	e.profile.Order = clean
	e.dirty = true
	return true
end

-- ================================================================ live bait (a small fish from the bag on the hook)
-- The fish stays in the saved bag until a bite takes it (ConsumeFish), so leaving or crashing never loses it; while it is
-- on the hook only its Tool is gone (HideFish), and taking it off gives the Tool back (ShowFish).
function M.FishRec(p: Player, id: any): any
	local e = entries[p]
	if not e or typeof(id) ~= "string" then return nil end
	for _, r in e.profile.Bag do
		if r.Id == id and not r.Cooking then return r end   -- a fish being cooked is nobody else's (sell, quests, bait, admin)
	end
	return nil
end

-- ================================================================ fish tools (the bag)
local function newId(): string
	return HttpService:GenerateGUID(false):gsub("-", ""):sub(1, 16)
end

local function findTool(p: Player, id: string): Tool?
	for _, holder in { p:FindFirstChildOfClass("Backpack"), p.Character } do
		if holder then
			for _, t in holder:GetChildren() do
				if t:IsA("Tool") and t:GetAttribute("FishId") == id then return t end
			end
		end
	end
	return nil
end

-- the player's lock on a fish: on the saved record, and on its Tool for the hotbar to show
function M.LockFish(p: Player, id: any, on: boolean): boolean
	local rec = M.FishRec(p, id)
	if not rec then return false end
	rec.Lock = on or nil
	M.Touch(p)
	local tool = findTool(p, id)
	if tool then tool:SetAttribute("Lock", rec.Lock) end
	return true
end

local function removeFromBag(p: Player, id: string)
	local e = entries[p]
	if not e then return end
	for i, r in e.profile.Bag do
		if r.Id == id then
			table.remove(e.profile.Bag, i)
			e.dirty = true
			return
		end
	end
end

-- Build a holdable fish from a bag record: the species rig, welded to an invisible Handle at its middle.
local function buildTool(rec: any): Tool?
	local model = FishBuilder.Get(rec.Sp)
	if not model then return nil end
	if typeof(rec.Sc) == "number" then pcall(function() model:ScaleTo(rec.Sc) end) end
	local cf, size = model:GetBoundingBox()
	-- (2026-12-10) the mutation's look, after scaling; Shiny (rec.Sh, from an appraisal) on top of it
	MutationLook.Apply(model, rec.Va, math.max(size.X, size.Y, size.Z), nil, nil, rec.Sh == true)
	local tool = Instance.new("Tool")
	tool.Name = F.DisplayName(rec.Sp)
	local mu = Mutations.Get(rec.Va)
	local words = (rec.Sh == true and rec.Va ~= "Shiny") and ("Shiny " .. (mu and mu.Name or "")):gsub(" $", "") or (mu and mu.Name)
	tool.ToolTip = string.format("%s%s%s", words and (words .. " · ") or "", rec.Sz and rec.Sz ~= "Normal" and (rec.Sz .. " · ") or "", FishSizes.FormatKg(rec.Kg))
	tool.CanBeDropped = false   -- (2026-12-13, the user: nothing can be dropped; also kills Roblox's Backspace drop)
	tool.RequiresHandle = true
	-- held out in front, nose to the side, belly down
	tool.Grip = CFrame.new(0, 0, -size.Z * 0.1) * CFrame.Angles(0, math.rad(90), 0)
	if size.X > size.Z * 0.9 and size.Y < size.X * 0.3 then   -- wide and flat (turtle, rays): carried on the hand, from under the belly
		tool.Grip = CFrame.new(0, -size.Y * 0.5 - 0.1, 0) * CFrame.Angles(0, math.rad(90), 0)
	end
	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(0.4, 0.4, 0.4)
	handle.Transparency = 1
	handle.CFrame = cf
	handle.CanCollide, handle.CanQuery, handle.Massless = false, false, true   -- CanTouch stays on: a dropped fish is picked up by touch
	handle.Parent = tool
	-- the body hangs from the handle on a Motor6D "Mount" (the rest welds to the body), so the client can lift a big fish
	-- over the head through Mount.Transform (FishHeld) without rebuilding any weld
	local body = model.PrimaryPart
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored, d.CanCollide, d.CanQuery, d.CanTouch, d.Massless = false, false, false, false, true
			if d ~= body then
				local w = Instance.new("WeldConstraint")
				w.Part0, w.Part1 = body or handle, d
				w.Parent = d
			end
		end
	end
	if body then
		local mount = Instance.new("Motor6D")
		mount.Name = "Mount"
		mount.Part0, mount.Part1 = handle, body
		mount.C0 = handle.CFrame:ToObjectSpace(body.CFrame)
		mount.Parent = handle
	end
	-- 6+ studs long (sharks, squid, whales, the Leviathans): held over the head in both hands (user, 2026-11-25)
	tool:SetAttribute("Overhead", math.max(size.X, size.Z) >= 6 or nil)
	model.Parent = tool
	-- the tier comes from the species now (saved fish carry the tier of the day they were caught: "Exotic" before 7 tiers)
	local spec = CFG.Species[rec.Sp]
	for k, v in { FishId = rec.Id, Species = rec.Sp, Weight = rec.Kg, Size = rec.Sz, Scale = rec.Sc, Rarity = spec and spec.Rarity or rec.Ra,
		Variant = rec.Va, Value = Econ.Value(rec), CaughtAt = rec.At, Odds = rec.Od, Lock = rec.Lock, Shiny = rec.Sh, Appraised = rec.Ap, CaughtKg = rec.Kg0, Depth = rec.Dp } do
		tool:SetAttribute(k, v)
	end
	return tool
end

local function giveTool(p: Player, rec: any)
	if rec.Cooking or findTool(p, rec.Id) then return end   -- on a cutting board: no Tool (respawns rebuild the rest)
	local bp = p:FindFirstChildOfClass("Backpack")
	local tool = bp and buildTool(rec)
	if not tool then return end
	tool:SetAttribute("Owner", p.UserId)
	-- dropped -> leaves the owner's bag; picked up by someone -> joins theirs; destroyed (respawn) -> stays in the bag
	tool.AncestryChanged:Connect(function()
		local parent = tool.Parent   -- the tool's own parent (the event's argument is the moved ancestor's)
		local owner = Players:GetPlayerByUserId(tool:GetAttribute("Owner") or 0)
		local handle = tool:FindFirstChild("Handle")
		if parent == workspace then
			if owner then removeFromBag(owner, tostring(tool:GetAttribute("FishId"))) end
			tool:SetAttribute("Owner", 0)
			if handle and handle:IsA("BasePart") then handle.CanCollide = true end
			task.delay(120, function()   -- a fish left lying around goes away after a while
				if tool.Parent == workspace then tool:Destroy() end
			end)
			return
		end
		local newOwner = parent and (Players:GetPlayerFromCharacter(parent) or (parent:IsA("Backpack") and parent.Parent :: any))
		if newOwner and newOwner:IsA("Player") and newOwner ~= owner then
			local e = entries[newOwner]
			if e and #e.profile.Bag < F.MaxBag then
				table.insert(e.profile.Bag, rec)
				e.dirty = true
			end
			tool:SetAttribute("Owner", newOwner.UserId)
		end
		if handle and handle:IsA("BasePart") then handle.CanCollide = false end
	end)
	tool.Parent = bp
end

local function rebuildTools(p: Player)
	local e = entries[p]
	if not e then return end
	for _, rec in e.profile.Bag do giveTool(p, rec) end
end

-- (2026-12-10) a bag record changed in place (an appraisal): its Tool is built anew; a fish in the hand stays in the hand
function M.Refresh(p: Player, id: string)
	local tool = findTool(p, id)
	local held = tool ~= nil and p.Character ~= nil and tool.Parent == p.Character
	if tool then tool:Destroy() end   -- destroyed, not dropped: the bag keeps the record
	local rec = M.FishRec(p, id)
	if rec then giveTool(p, rec) end
	local hum = held and p.Character and p.Character:FindFirstChildOfClass("Humanoid")
	local fresh = hum and findTool(p, id)
	if hum and fresh then hum:EquipTool(fresh) end
end

-- live bait (see M.FishRec): the Tool goes while the fish is on the hook; the record stays until a bite takes it
function M.HideFish(p: Player, id: string)
	local tool = findTool(p, id)
	if tool then tool:Destroy() end   -- destroyed, not dropped: AncestryChanged leaves the bag alone
end
function M.ShowFish(p: Player, id: string)
	local rec = M.FishRec(p, id)
	if rec then giveTool(p, rec) end
end
function M.ConsumeFish(p: Player, id: string)
	M.HideFish(p, id)
	removeFromBag(p, id)
end

-- ================================================================ fish kept on a boat (BoatStorage.server)
-- the live list of one boat type's hold (read-only for callers)
function M.Stored(p: Player, boatType: string): { any }
	local e = entries[p]
	return e and e.profile.Store[boatType] or {}
end
-- fish between the bag and the hold: aboard = into the boat (room for cap), else into the bag (MaxBag). Both lists are in
-- the one saved profile, so a save holds the fish exactly once. Returns the records moved.
function M.MoveFish(p: Player, boatType: string, ids: { string }, aboard: boolean, cap: number): { any }
	local e = entries[p]
	if not e or e.state ~= "ready" then return {} end
	local bag, hold = e.profile.Bag, e.profile.Store[boatType] or {}
	local moved
	if aboard then
		moved = FishStorage.Move(bag, hold, cap, ids, function(r) return not r.Cooking and r.Id ~= p:GetAttribute("LiveBaitId") end)
	else
		moved = FishStorage.Move(hold, bag, F.MaxBag, ids)
	end
	if #moved == 0 then return moved end
	e.profile.Store[boatType] = #hold > 0 and hold or nil
	e.dirty = true
	for _, r in moved do   -- the Tools follow the records
		if aboard then M.HideFish(p, r.Id) else giveTool(p, r) end
	end
	return moved
end

-- ================================================================ cooking (CookingServer)
-- A fish on the cutting board stays in the saved bag, flagged Cooking (see the header), until the first cut consumes it
-- (ConsumeFish); cancelling before that releases it. Refused: locked fish, the live bait, a fish already on a board.
function M.ReserveFish(p: Player, id: any): any
	local e = entries[p]
	if not e or typeof(id) ~= "string" or id == p:GetAttribute("LiveBaitId") then return nil end
	for _, r in e.profile.Bag do
		if r.Id == id then
			if r.Cooking or r.Lock then return nil end
			r.Cooking = true
			e.dirty = true
			M.HideFish(p, id)
			return r
		end
	end
	return nil
end
function M.ReleaseFish(p: Player, id: string)
	local e = entries[p]
	if not e then return end
	for _, r in e.profile.Bag do
		if r.Id == id and r.Cooking then
			r.Cooking = nil
			e.dirty = true
			giveTool(p, r)
			return
		end
	end
end
-- the fish a player may put on the board: in the bag, not locked, not the live bait, not already cooking
function M.CookableFish(p: Player): { any }
	local e = entries[p]
	local out = {}
	if not e then return out end
	for _, r in e.profile.Bag do
		if not r.Cooking and not r.Lock and r.Id ~= p:GetAttribute("LiveBaitId") then table.insert(out, r) end
	end
	return out
end

-- the pantry: counts of ingredients (CookingConfig.Ingredients)
function M.Pantry(p: Player): { [string]: number }
	local e = entries[p]
	return e and table.clone(e.profile.Pantry) or {}
end
-- the kitchen's best times: Best(p, id) -> seconds or nil; a faster `secs` is kept and returns true
-- a player setting (already validated by GameSettings.Valid in MainMenu.server), saved with the profile
function M.SetSetting(p: Player, key: string, v: number | boolean)
	local e = entries[p]
	if e and e.profile.Settings[key] ~= v then
		e.profile.Settings[key] = v
		e.dirty = true
	end
end

-- (2026-12-13) the player's restaurant { Name, Level } (read-only for callers), and its raw name (RestaurantSign.server
-- has already checked it with RestaurantConfig.CleanName and the text filter)
function M.Restaurant(p: Player): { Name: string, Level: number, Fish: any? }?
	local e = entries[p]
	return e and e.profile.Restaurant or nil
end
-- the catch on the sign, as a copy of its look (rec = a bag record), or nil for the baked fish
function M.SetSignFish(p: Player, rec: any?)
	local e = entries[p]
	if not e then return end
	e.profile.Restaurant.Fish = rec and { Sp = rec.Sp, Va = rec.Va, Sh = rec.Sh, Id = rec.Id } or nil
	e.dirty = true
end
function M.SetRestaurantName(p: Player, name: string)
	local e = entries[p]
	if e and e.profile.Restaurant.Name ~= name then
		e.profile.Restaurant.Name = name
		e.dirty = true
	end
end

function M.CookBest(p: Player, id: string, secs: number?): (number?, boolean)
	local e = entries[p]
	if not e then return nil, false end
	local best = e.profile.CookBest[id]
	if secs and Cook.RecipeById[id] and (not best or secs < best) then
		e.profile.CookBest[id] = math.floor(secs * 100 + 0.5) / 100
		e.dirty = true
		return best, true
	end
	return best, false
end

-- the counts as player attributes (Pantry_<id>), so the room's crates (PantryProps.client) show them outside a session
local function mirrorPantry(p: Player, pantry: { [string]: number })
	for _, it in Cook.Ingredients do p:SetAttribute("Pantry_" .. it.Id, pantry[it.Id] or 0) end
end

-- n > 0 adds (capped at MaxStock), n < 0 takes; taking more than there is fails and changes nothing
function M.ChangePantry(p: Player, id: string, n: number): boolean
	local e = entries[p]
	if not e or not Cook.IngredientById[id] then return false end
	local have = e.profile.Pantry[id] or 0
	if have + n < 0 then return false end
	local left = math.min(have + n, Cook.MaxStock)
	e.profile.Pantry[id] = left > 0 and left or nil
	e.dirty = true
	p:SetAttribute("Pantry_" .. id, left)
	return true
end

-- ================================================================ catches
-- info = { Species, Rarity, Size, Scale, Variant, Value, Length, Kg }  -> rec + flags { NewSpecies, NewRecord, BagFull }
-- Kg = the weight the fish was rolled with at spawn (it set the fight); without it one is rolled from Length
function M.AddCatch(p: Player, info: { [string]: any }, rnd: Random): ({ [string]: any }, { [string]: any })
	local e = entries[p]
	local rec = {
		Id = newId(), Sp = info.Species, Kg = info.Kg or F.Weight(info.Length or 2.5, rnd), Sz = FishSizes.Norm(info.Size), Sc = info.Scale,
		Ra = info.Rarity, Va = info.Variant, Val = info.Value, At = os.time(),
		Od = type(info.Odds) == "number" and math.floor(info.Odds + 0.5) or nil,   -- 1 in Od (CatchOdds)
		-- (2026-12-13, F2) hook depth at the bite, whole studs; only set by the server, 0 = left out
		Dp = type(info.Depth) == "number" and info.Depth >= 1 and math.floor(math.min(info.Depth, Econ.Depth.Max) + 0.5) or nil,
	}
	if rec.Dp then rec.Val = Econ.Value(rec) end   -- the spawn's value had no depth in it
	local flags = { NewSpecies = false, NewRecord = false, BagFull = false, Saving = e ~= nil and e.state == "ready" }
	if not e then return rec, flags end
	local log = e.profile.Log
	local entry = log[rec.Sp]
	if not entry then
		entry = { N = 0, Best = 0, First = rec.At }
		log[rec.Sp] = entry
		flags.NewSpecies = true
	end
	entry.N += 1
	if rec.Kg > (entry.Best or 0) then
		flags.NewRecord = not flags.NewSpecies
		entry.Best, entry.BestId = rec.Kg, rec.Id
	end
	local len = tonumber(info.Length)   -- longest specimen in studs (the catalogue shows it; entries saved before 2026-11-18 lack it)
	if len and len > (entry.Len or 0) then entry.Len = math.floor(len * 100 + 0.5) / 100 end
	flags.Dex, flags.Records = logCatch(e.profile, rec)   -- (2026-12-10) the index cell and the personal records
	e.profile.Total += 1
	if #e.profile.Bag < F.MaxBag then
		table.insert(e.profile.Bag, rec)
		giveTool(p, rec)
	else
		flags.BagFull = true
	end
	e.dirty = true
	M.LogChanged:Fire(p)
	return rec, flags
end

-- ================================================================ lifecycle
-- catches made while unsaved (locked) join the real profile once it loads
local function merge(into: Profile, from: Profile)
	for sp, en in from.Log do
		local cur = into.Log[sp]
		if not cur then
			into.Log[sp] = en
		else
			cur.N = (cur.N or 0) + (en.N or 0)
			if (en.Best or 0) > (cur.Best or 0) then cur.Best, cur.BestId = en.Best, en.BestId end
			if (en.Len or 0) > (cur.Len or 0) then cur.Len = en.Len end
			cur.First = math.min(cur.First or en.First or os.time(), en.First or os.time())
		end
	end
	for _, r in from.Bag do
		if #into.Bag < F.MaxBag then table.insert(into.Bag, r) end
	end
	into.Total += from.Total
	for id in from.Rods do into.Rods[id] = true end
	for k, v in from.Crew do if into.Crew[k] == nil then into.Crew[k] = v end end   -- shared memories made while unsaved
	for sp, cells in from.Dex do   -- (2026-12-10) index cells and records made while unsaved
		local cur = into.Dex[sp] or {}
		into.Dex[sp] = cur
		for k, c in cells do
			local o = cur[k]
			cur[k] = o and { T = math.min(o.T, c.T), K = math.max(o.K, c.K) } or c
		end
	end
	do
		local A, B = into.Records, from.Records
		if B.Heavy and (not A.Heavy or B.Heavy.Kg > A.Heavy.Kg) then A.Heavy = B.Heavy end
		if B.Rare and (not A.Rare or (B.Rare.Od or 0) > (A.Rare.Od or 0)) then A.Rare = B.Rare end
		local am, bm = A.RareMu and Mutations.Get(A.RareMu.Va), B.RareMu and Mutations.Get(B.RareMu.Va)
		if bm and (not am or bm.N > am.N) then A.RareMu = B.RareMu end
		A.Mutated += B.Mutated
		for _, key in { "Muts", "Sizes" } do
			for id, n in B[key] do A[key][id] = (A[key][id] or 0) + n end
		end
		for _, b in B.Top do addTop(A, b) end
	end
	into.XP += from.XP   -- XP from catches made while unsaved (trades, discoveries and claims wait for a saved profile)
	-- Gear, Money and Baits: the loaded profile's stand. The unsaved session started from the starting coins, so what it
	-- bought with them is dropped rather than added on top (it would mint coins); its live balance is replaced in join.
end

local function join(p: Player)
	local e = load(p)
	if not p.Parent then return end
	entries[p] = e
	p:SetAttribute("FishSaving", e.state == "ready")
	mirrorPantry(p, e.profile.Pantry)
	Currency.Set(p, e.profile.Money)   -- the saved coins (Currency.Changed keeps the profile in step from here on)
	rebuildTools(p)
	M.LogChanged:Fire(p)
	if e.state == "locked" then
		-- another server still holds the lease (it crashed, or the player hopped servers): retry until it expires
		task.spawn(function()
			local t0 = os.clock()
			while p.Parent and entries[p] == e and os.clock() - t0 < LEASE + 30 do
				task.wait(15)
				local again = load(p)
				if again.state ~= "locked" and p.Parent and entries[p] == e then
					if again.state == "ready" then
						merge(again.profile, e.profile)
						again.dirty = true
						entries[p] = again
						Currency.Set(p, again.profile.Money)
						p:SetAttribute("FishSaving", true)
						mirrorPantry(p, again.profile.Pantry)
						rebuildTools(p)
						M.LogChanged:Fire(p)
					end
					return
				end
			end
		end)
	end
	p.CharacterAdded:Connect(function()
		task.wait(0.5)   -- the new Backpack exists by now
		rebuildTools(p)
	end)
end

function M.Start()
	-- coins live in the fishing profile: every change (bait shop, admin panel) lands in it and is saved with it
	Currency.Changed:Connect(function(p: Player, balance: number)
		local e = entries[p]
		if e and e.profile.Money ~= balance then
			e.profile.Money = balance
			e.dirty = true
		end
	end)
	Players.PlayerAdded:Connect(join)
	for _, p in Players:GetPlayers() do task.spawn(join, p) end
	Players.PlayerRemoving:Connect(function(p)
		beforeSave(p)
		local e = entries[p]
		entries[p] = nil
		if e then save(p, e, true) end
	end)
	task.spawn(function()   -- autosave, staggered, renews the lease even when nothing changed
		while true do
			task.wait(AUTOSAVE)
			local list = {}
			for p, e in entries do table.insert(list, { p, e }) end   -- snapshot: players may join or leave while we wait
			for _, pe in list do
				if entries[pe[1]] == pe[2] then task.spawn(save, pe[1], pe[2], false) end
				task.wait(0.5)
			end
		end
	end)
	game:BindToClose(function()
		beforeSave(nil)
		if RunService:IsStudio() then return end   -- Studio stop is no shutdown test; don't hold it open
		local pending = 0
		for p, e in entries do
			pending += 1
			task.spawn(function()
				save(p, e, true)
				pending -= 1
			end)
		end
		local t0 = os.clock()
		while pending > 0 and os.clock() - t0 < 25 do task.wait(0.1) end
	end)
end

return M
