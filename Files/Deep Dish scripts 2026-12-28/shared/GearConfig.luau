--!strict
-- GearConfig: baits, rod lights and boat lanterns (vault "Fishing System" → "Gear"). Rewritten 2026-11-18 (user brief
-- "Phase 3"): every bait and light now has a perk AND a drawback, shown on its card (Perk / Con) and applied by FishingServer.
--   Bait    consumable (the user's choice, 2026-11-18): bought in packs with coins (Price per Pack) from the Rod Rack, saved
--           as counts in the fishing profile (FishingData), one used per bite (Use = 2 for the hungry ones). The Worm is free
--           and never runs out; an equipped bait at zero falls back to it. Kind = the liking key every fish behaviour has
--           (FishingConfig.Behaviours[*].Bait: Worm or Fish), relative to the worm, so the worm keeps the old odds exactly.
--   Light   the hook light (replaced the head-lamp tiers the same day; DiveLight keeps the old starter lamp). Since the
--           user's note later that day it lives ON THE HOOK, not the rod: a small lamp clipped on the line above the hook
--           (the Blender housing, drawn by every client) and a PointLight on the server's hook part. Bright / Range are that
--           light's values (Bright <= 1.5, Range <= 60: the deep stays black). Lanterns are the hand-held / boat lights.
--           Permanent, unlocked by the catch log like before.
--   Lantern (BoatServer): your boat's lantern light. Range / Bright multiply the template's lights; Color tints them.
--           Reach = studs past the map's edge the lit lantern carries the boat into the fog (VoidZone), Sight = studs of
--           clear air it opens there. Better lanterns come later in the list and do more of everything (self-check).
-- Effects (any item, all optional, 1 = none), applied per cast by FishingServer:
--   Lure, Luck          x the rod's (arrivals / bite chance, rarer tiers)
--   DeepLure, NightLure x Lure in Deep mode / at night
--   Zones, DayZones     arrival weight by the species' depth zone (FishingConfig.ZoneOf); DayZones only by day
--   Modes, Behaviours   arrival weight by FishingConfig.ModeOf (Shallow / Deep) / FishingConfig.BehaviourOf (Predator ...)
--   Strength, Reel, Cast, Sink, Big, Pull
--                       x line strength, reel speed, max cast distance, sink speed, Big / Huge size odds (Mini / Small
--                       get 1 / Big), the hooked fish's pull
-- Unlock = { Total = n } catches | { Species = n } logged | { Zone = id, Count = n } logged in that depth zone |
-- { Catch = species } caught at least once | nil (starter). Legacy (baits only) = the old unlock: a profile that met it
-- before baits became consumable gets one free stack (FishingData, once).
local RS = game:GetService("ReplicatedStorage")
local F = require(RS:WaitForChild("FishingConfig")) :: any
local CFG = require(RS:WaitForChild("FishConfig")) :: any

local M = {}
local rgb = Color3.fromRGB

M.Slots = { "Bait", "Light", "Lantern" }
M.Attribute = { Bait = "GearBait", Light = "GearLight", Lantern = "GearLantern" }   -- player attributes the server sets
M.StartCoins = 500       -- every profile starts with this (the user, 2026-11-18: no income yet, starting coins only)
M.LegacyStack = 20       -- free baits for a profile that had unlocked that bait under the old milestone rules

M.Items = {
	Bait = {
		{ Id = "Worm", Name = "Worm", Kind = "Worm", Free = true, Color = rgb(214, 150, 150),
			Perk = "Balanced bite rate", Con = "No penalties" },
		{ Id = "SandShrimp", Name = "Sand Shrimp", Kind = "Worm", Lure = 1.25, Luck = 0.9, Price = 40, Pack = 10, Color = rgb(240, 170, 120),
			Legacy = { Total = 15 }, Perk = "+25% bite rate", Con = "-10% luck: rare fish shy away" },
		{ Id = "CutMullet", Name = "Cut Mullet", Kind = "Fish", Lure = 1.1, Price = 50, Pack = 10, Color = rgb(200, 200, 210),
			Legacy = { Catch = "Mullet" }, Perk = "Draws hunters, +10% bite rate", Con = "Small reef fish rarely bite" },
		{ Id = "SquidStrip", Name = "Squid Strip", Kind = "Fish", Lure = 0.9, Luck = 1.15, Price = 60, Pack = 10, Color = rgb(236, 220, 200),
			Legacy = { Catch = "Cuttlefish" }, Perk = "Draws hunters, +15% luck", Con = "-10% bite rate" },
		{ Id = "SquidChunk", Name = "Deep-Sea Squid Chunk", Kind = "Fish", DeepLure = 1.35, Sink = 1.4, Strength = 0.8, Modes = { Shallow = 0 },
			Price = 70, Pack = 10, Color = rgb(226, 160, 170),
			Perk = "+35% deep-water bite rate, sinks faster", Con = "-25% line tension stability; shallow fish ignore it" },
		{ Id = "ChumBall", Name = "Heavy Chum Ball", Kind = "Fish", Big = 1.8, Cast = 0.7, Reel = 0.85, Price = 80, Pack = 10, Color = rgb(170, 120, 90),
			Perk = "Draws larger, heavier fish", Con = "-30% cast distance, -15% reel speed" },
		{ Id = "GlowGrub", Name = "Glow Grub", Kind = "Worm", Lure = 0.9, Luck = 1.3, Price = 90, Pack = 10, Color = rgb(150, 240, 190),
			Legacy = { Zone = "Deep", Count = 3 }, Perk = "+30% luck", Con = "-10% bite rate" },
		{ Id = "SporePaste", Name = "Bioluminescent Spore Paste", Kind = "Worm", Zones = { UltraDeep = 3, SuperUltraDeep = 3 },
			DayZones = { Shallow = 0.3 }, Use = 2, Price = 120, Pack = 10, Color = rgb(110, 236, 220),
			Perk = "Strongly attracts Ultra-Deep glowing species", Con = "Daylight shallow fish avoid it; used up 2x faster" },
		{ Id = "AbyssChum", Name = "Abyss Chum", Kind = "Fish", Lure = 1.2, Luck = 1.35, Strength = 0.9, Price = 150, Pack = 10, Color = rgb(170, 120, 230),
			Legacy = { Species = 30 }, Perk = "+20% bite rate, +35% luck", Con = "Draws fighters: line holds 10% less" },
		-- the late ladder (2026-12-04 progression pass, gates in EconomyConfig.Baits). shortcut: no 3D preview in BaitKit yet
		-- (RodModels.Baits), the cards keep their icon; model them in BaitKit.blend when wanted
		{ Id = "TrenchFillet", Name = "Trench Eel Fillet", Kind = "Fish", Zones = { SuperUltraDeep = 2.5 }, Big = 1.4, Sink = 1.3, Modes = { Shallow = 0 },
			Price = 220, Pack = 10, Color = rgb(196, 92, 120),
			Perk = "Draws Super Ultra-Deep trench fish, and bigger ones; sinks faster", Con = "Shallow fish ignore it" },
		{ Id = "StarRoe", Name = "Starfall Roe", Kind = "Worm", Lure = 1.1, Luck = 1.6, Strength = 0.85, Use = 2, Price = 300, Pack = 10,
			Color = rgb(255, 214, 120), Perk = "+60% luck, +10% bite rate", Con = "Used up 2x faster; draws fighters: line holds 15% less" },
	},
	-- the hook light: Bright / Range = the light at the hook; the lamp's lens glows in the same colour
	Light = {
		{ Id = "WarmLantern", Name = "Warm Lantern Light", Bright = 1.2, Range = 16, Color = rgb(255, 196, 128), Behaviours = { Cautious = 0.85 },
			Perk = "Clean visibility in dark water, balanced attraction", Con = "Slightly alerts cautious shallow fish" },
		{ Id = "BlueAbyssal", Name = "Blue Abyssal Light", Bright = 1.3, Range = 18, Color = rgb(70, 140, 255), Zones = { UltraDeep = 2.5 },
			NightLure = 1.25, Modes = { Shallow = 0.4 }, Unlock = { Zone = "Deep", Count = 3 },
			Perk = "Attracts glowing Ultra-Deep creatures; bites come faster at night", Con = "Repels shallow surface fish" },
		{ Id = "RedPredator", Name = "Red Predator Spectrum", Bright = 0.45, Range = 8, Color = rgb(255, 56, 44), Behaviours = { Predator = 1.3 },
			Unlock = { Total = 25 }, Perk = "Invisible to wary predators: +30% predator bites", Con = "Very little light for you in the deep" },
		{ Id = "UVTrench", Name = "Ultraviolet Trench Light", Bright = 1.1, Range = 16, Color = rgb(150, 92, 255), Zones = { SuperUltraDeep = 2.5 },
			Behaviours = { Predator = 1.2 }, Pull = 1.15, Unlock = { Zone = "UltraDeep", Count = 1 },
			Perk = "Reveals and lures Super Ultra-Deep trench species", Con = "Draws aggressive predators; hooked fish pull 15% harder" },
	},
	Lantern = {
		{ Id = "BoatLantern", Name = "Boat Lantern", Range = 1, Bright = 1, Reach = 135, Sight = 120, Color = nil, Swatch = rgb(255, 170, 90) },
		{ Id = "StormLantern", Name = "Storm Lantern", Range = 1.15, Bright = 1.15, Reach = 230, Sight = 140, Color = rgb(255, 226, 170), Unlock = { Total = 40 } },
		{ Id = "SeaGlass", Name = "Sea-Glass Lantern", Range = 1.3, Bright = 1.25, Reach = 280, Sight = 160, Color = rgb(120, 220, 210), Unlock = { Catch = "SeaTurtle" } },
		{ Id = "AnglersLantern", Name = "Angler's Lantern", Range = 1.45, Bright = 1.35, Reach = 330, Sight = 180, Color = rgb(255, 92, 70), Unlock = { Catch = "Angler" } },
		{ Id = "SunLantern", Name = "Sun Lantern", Range = 1.6, Bright = 1.45, Reach = 385, Sight = 205, Color = rgb(255, 200, 80), Unlock = { Species = 35 } },
		-- the late ladder (2026-12-04): the deep zones' logs, then most of the Bestiary
		{ Id = "AbyssLantern", Name = "Abyss Lantern", Range = 1.75, Bright = 1.55, Reach = 440, Sight = 230, Color = rgb(110, 140, 255), Unlock = { Zone = "UltraDeep", Count = 5 } },
		{ Id = "TrenchLantern", Name = "Trench Lantern", Range = 1.9, Bright = 1.65, Reach = 510, Sight = 260, Color = rgb(170, 110, 255), Unlock = { Zone = "SuperUltraDeep", Count = 5 } },
		{ Id = "StarfallLantern", Name = "Starfall Lantern", Range = 2.1, Bright = 1.8, Reach = 600, Sight = 300, Color = rgb(255, 236, 196), Unlock = { Species = 60 } },
	},
}

M.ById = {}
for slot, list in M.Items do
	M.ById[slot] = {}
	for i, item in list do
		item.Order, item.Slot = i, slot
		M.ById[slot][item.Id] = item
	end
end
M.Starter = { Bait = M.Items.Bait[1].Id, Light = M.Items.Light[1].Id, Lantern = M.Items.Lantern[1].Id }
assert(M.Starter.Bait == F.Bait, "GearConfig: the starter bait must be FishingConfig.Bait")

-- the item for an id (anything unknown, e.g. an attribute not set yet, is the starter)
function M.Get(slot: string, id: any): any
	local byId = M.ById[slot]
	return (typeof(id) == "string" and byId[id]) or byId[M.Starter[slot]]
end

-- ---------------------------------------------------------------- effects (FishingServer; the cards show Perk / Con)
-- night by the same clock as the wild schools (FishSpawner)
function M.IsNight(): boolean
	local clock = game:GetService("Lighting").ClockTime
	return clock >= CFG.NightFrom or clock < CFG.NightTo
end

-- arrival weight multiplier of one species for one item. ctx = { night = bool }
function M.Weight(item: any, spec: any, ctx: { [string]: any }): number
	local w = 1
	if item.Zones or item.DayZones then
		local zone = F.ZoneOf(spec)
		if item.Zones then w *= item.Zones[zone] or 1 end
		if item.DayZones and not ctx.night then w *= item.DayZones[zone] or 1 end
	end
	if item.Modes then w *= item.Modes[F.ModeOf(spec)] or 1 end
	if item.Behaviours then w *= item.Behaviours[F.BehaviourOf(spec)] or 1 end
	return w
end

-- lure multiplier of one item. ctx = { night = bool, mode = "Shallow" | "Deep" }
function M.Lure(item: any, ctx: { [string]: any }): number
	return (item.Lure or 1) * (ctx.mode == "Deep" and item.DeepLure or 1) * (ctx.night and item.NightLure or 1)
end

-- a plain multiplier field (Luck, Strength, Reel, Cast, Sink, Big, Pull); missing = 1
function M.Mod(item: any, key: string): number
	return item[key] or 1
end

-- ---------------------------------------------------------------- live bait (key L)
-- hunters: what a live fish on the hook draws (everything else ignores it). Any fish can be live bait (the user,
-- 2026-11-18: the first fish in your inventory); a rarer / heavier one draws bigger fish (FishingServer.liveBias).
function M.IsHunter(spec: any): boolean
	return spec.Aggressive == true or F.BehaviourOf(spec) == "Predator"
end

-- ---------------------------------------------------------------- unlocks (lights, lanterns; the old bait milestones)
-- progress towards an unlock: (have, need); none is (1, 1). log = { [species] = entry }, total = catches
function M.ProgressOf(u: any, log: { [string]: any }, total: number): (number, number)
	if not u then return 1, 1 end
	if u.Total then return math.min(total, u.Total), u.Total end
	if u.Catch then return log[u.Catch] and 1 or 0, 1 end
	local n = 0
	for sp in log do
		local spec = CFG.Species[sp]
		if spec and (u.Species or F.ZoneOf(spec) == u.Zone) then n += 1 end
	end
	local need = u.Species or u.Count
	return math.min(n, need), need
end
function M.Progress(item: any, log: { [string]: any }, total: number): (number, number)
	return M.ProgressOf(item.Unlock, log, total)
end

function M.Unlocked(item: any, log: { [string]: any }, total: number): boolean
	local have, need = M.Progress(item, log, total)
	return have >= need
end

-- short "how to get it" line for the card
function M.Hint(item: any): string
	local u = item.Unlock
	if not u then return "" end
	if u.Total then return string.format("Catch %d fish", u.Total) end
	if u.Catch then
		local name = F.DisplayName(u.Catch)
		return (name:match("^[AEIOUaeiou]") and "Catch an " or "Catch a ") .. name
	end
	if u.Species then return string.format("Log %d species", u.Species) end
	local label = u.Zone
	for _, z in F.DepthZones do if z.Id == u.Zone then label = z.Label end end
	return string.format("Log %d %s species", u.Count, label)
end

-- self-check: unlocks can be met; baits have a kind every behaviour likes, a price and a pack (or are free); lights
-- stay inside Roblox's Range cap and the near-black deep
do
	local zoneTotal, species = {}, 0
	for _, spec in CFG.Species do
		species += 1
		local z = F.ZoneOf(spec)
		zoneTotal[z] = (zoneTotal[z] or 0) + 1
	end
	local function checkUnlock(id: string, u: any)
		if not u then return end
		if u.Catch then
			assert(CFG.Species[u.Catch], "GearConfig: " .. id .. " needs an unknown species " .. u.Catch)
			local landable = false
			for _, rod in F.Rods do
				if F.CanLand(rod, u.Catch) then landable = true end
			end
			assert(landable, "GearConfig: no rod lands " .. u.Catch)
		end
		if u.Zone then assert((zoneTotal[u.Zone] or 0) >= u.Count, "GearConfig: " .. id .. " asks more " .. u.Zone .. " species than exist") end
		if u.Species then assert(u.Species <= species, "GearConfig: " .. id .. " asks more species than exist") end
	end
	for slot, list in M.Items do
		for _, item in list do
			checkUnlock(item.Id, item.Unlock)
			checkUnlock(item.Id, item.Legacy)
			if slot == "Bait" then
				for bname, b in F.Behaviours do assert(b.Bait and b.Bait[item.Kind], "GearConfig: behaviour " .. bname .. " has no liking for " .. item.Kind) end
				assert(item.Unlock == nil, "GearConfig: baits are bought, not unlocked (" .. item.Id .. ")")
				assert(item.Free or (typeof(item.Price) == "number" and item.Price > 0 and item.Price % 1 == 0
					and typeof(item.Pack) == "number" and item.Pack > 0 and item.Pack % 1 == 0), "GearConfig: " .. item.Id .. " needs a Price and a Pack")
				assert((item.Use or 1) >= 1 and (item.Use or 1) % 1 == 0, "GearConfig: " .. item.Id .. " Use must be a whole number")
			elseif slot == "Light" then
				assert(item.Bright <= 1.5 and item.Range <= 60, "GearConfig: " .. item.Id .. " is too bright for the deep")
			end
			if slot ~= "Lantern" then assert(item.Perk and item.Con, "GearConfig: " .. item.Id .. " needs a Perk and a Con") end
			for _, key in { "Zones", "DayZones" } do
				for z in item[key] or {} do assert(zoneTotal[z], "GearConfig: " .. item.Id .. " names an unknown zone " .. z) end
			end
			for b in item.Behaviours or {} do assert(F.Behaviours[b], "GearConfig: " .. item.Id .. " names an unknown behaviour " .. b) end
		end
	end
	local VoidZone = require(RS:WaitForChild("VoidZone")) :: any
	local lanterns = M.Items.Lantern
	assert(lanterns[1].Reach == VoidZone.WrapAt and lanterns[1].Sight > VoidZone.DarkSight, "GearConfig: the starter lantern has the short reach")
	for i = 2, #lanterns do
		for _, key in { "Range", "Bright", "Reach", "Sight" } do
			assert(lanterns[i][key] > lanterns[i - 1][key], "GearConfig: " .. lanterns[i].Id .. " must beat the lantern before it (" .. key .. ")")
		end
	end
	-- every void fish swims somewhere a lantern still shows it (before the veil), and every better lantern reaches a new one
	local clear = VoidZone.WrapAt - VoidZone.VeilFrom
	local seen = 0
	for i, item in lanterns do
		local n = 0
		for _, spec in CFG.Species do
			if spec.Void and spec.Void[1] < item.Reach - clear then n += 1 end
		end
		assert(if i == 1 then n == 0 else n > seen, "GearConfig: " .. item.Id .. " must bring a new void fish within reach")
		seen = n
	end
	for name, spec in CFG.Species do
		if spec.Void then assert(spec.Void[1] < lanterns[#lanterns].Reach - clear, "GearConfig: no lantern reaches " .. name) end
	end
	assert(M.ById.Bait[M.Starter.Bait].Free, "GearConfig: the starter bait must be free")
end

return M
