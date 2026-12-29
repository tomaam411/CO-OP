--!strict
-- Ryby (server): hejna jako data + neviditelné zásahové krabičky. Viditelné ryby kreslí hráč (FishClient).
--  * hejna: ryby drží formaci, plavou k cílům, občas si vymění místo, hejno po čase zmizí a vznikne jinde
--  * strach: druhy se liší (Fear); při splašení hejno uteče a jednotlivé ryby se rozprsknou
--  * útok: druhy s Aggressive honí hráče a kousají (FishConfig.AggressiveDefaults)
--  * hlubinný ďas (Deep): vzniká jen v hlubokém moři kolem hráčů
--  * API pro harpunu / rybaření: FishService (Damage, Catch, Startle, FishNear)
--  * event fish (FishConfig Event, the Abyssal Leviathan): while one is on someone's line (RS attribute
--    EventFish_<species>, FishingServer) none spawn wild and a wild one leaves (bolting from a diver who is near)
local RS = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local Lighting = game:GetService("Lighting")
local CFG = require(RS:WaitForChild("FishConfig")) :: any
local Rarity = require(RS:WaitForChild("Rarity")) :: any
local Biomes = require(RS:WaitForChild("Biomes")) :: any
local Waters = require(RS:WaitForChild("Waters")) :: any
-- 2026-12-28: the void outside the map is a region of its own, "Void", once VoidZone.Open is true
local VoidZone = require(RS:WaitForChild("VoidZone")) :: any
local function regionAt(x: number, z: number): string return VoidZone.Region(x, z) or Biomes.At(x, z) end
local function inSea(x: number, z: number): boolean return Biomes.InBounds(x, z) or VoidZone.Region(x, z) ~= nil end
local Special = require(RS:WaitForChild("SpecialFish")) :: any   -- Secret / Divine fish: their own roll and conditions
local FishBuilder = require(RS:WaitForChild("FishBuilder"))
local Service = require(script.Parent:WaitForChild("FishService"))
local templates = RS:WaitForChild("FishTemplates")

local folder = workspace:FindFirstChild("Fish") or Instance.new("Folder")
folder.Name = "Fish"
folder.Parent = workspace

local rnd = Random.new()
-- bitten / spiked player -> client feedback (camera shake, red flash, knockback): BiteFeedback.client
local biteRemote = RS:FindFirstChild("FishBite") or Instance.new("RemoteEvent")
biteRemote.Name = "FishBite"
local grabRemote = RS:FindFirstChild("FishGrab") or Instance.new("RemoteEvent")   -- client -> server: "Free" (GrabMinigame)
grabRemote.Name = "FishGrab"
grabRemote.Parent = RS
local grabs: { [Player]: any } = {}   -- the school holding each grabbed player
biteRemote.Parent = RS
local schools: { any } = Service.schools
local nextSchoolId = 0
local AD = CFG.AggressiveDefaults

-- velikost krabičky podle šablony (nebo procedurálního modelu)
local extents: { [string]: Vector3 } = {}
for name in CFG.Species do
	local tpl = templates:FindFirstChild(name)
	local e = FishBuilder.Extent(name)   -- rozměry se spočítají z popisu (FishDesigns), server meshe nepotřebuje
	if e then
		extents[name] = e
	elseif tpl and tpl:IsA("Model") then
		extents[name] = tpl:GetExtentsSize()
	end
end

local function pickWeighted(list: any): (any, any)
	local total = 0
	for _, v in list do total += v.Weight end
	local r = rnd:NextNumber() * total
	for k, v in list do
		r -= v.Weight
		if r <= 0 then return k, v end
	end
	return nil, nil
end

-- world geometry for floor rays and obstacle whiskers: everything in World except decor fish swim through
-- (Reef corals are CanQuery off anyway, Foam / SeaSurface are at the surface). Rebuilt every 10 s so new folders count.
local worldParams = RaycastParams.new()
worldParams.FilterType = Enum.RaycastFilterType.Include
local SKIP = { Foam = true, SeaSurface = true, Reef = true, IslandCenters = true }
local function refreshWorld()
	local inc = {}
	local w = workspace:FindFirstChild("World")
	if w then
		for _, c in w:GetChildren() do
			if not SKIP[c.Name] then table.insert(inc, c) end
		end
	end
	-- map pieces left loose in Workspace outside World (ledges, rocks): hooks and fish went through them
	for _, c in workspace:GetChildren() do
		if c.Name ~= "Baseplate" and not c:IsA("SpawnLocation") and ((c:IsA("BasePart") and c.Anchored)
			or (c:IsA("Model") and not c:FindFirstChildWhichIsA("Humanoid") and not c:GetAttribute("Species"))) then
			table.insert(inc, c)
		end
	end
	worldParams.FilterDescendantsInstances = inc
end
refreshWorld()
task.spawn(function()
	while true do task.wait(10) refreshWorld() end
end)

local floorCache: { [string]: number } = {}
local floorCount = 0
-- seabed height under (x, z). fromY = cast from this height (a school's own position) so rock arches and overhangs
-- above the fish do not count as floor; without fromY the cast starts above the sea (spawning) and is cached.
local function floorAt(x: number, z: number, fromY: number?): number
	if fromY then
		local hit = workspace:Raycast(Vector3.new(x, fromY + 2, z), Vector3.new(0, -600, 0), worldParams)
		return hit and hit.Position.Y or -600
	end
	local key = math.floor(x / 4) .. "_" .. math.floor(z / 4)
	local v = floorCache[key]
	if v then return v end
	-- 1000 down: the hadal trench floor is at -884 (a 630-stud ray read every floor below -600 as -600, so nothing that
	-- lives deeper than 600 could ever be placed there; found 2026-11-18 testing the Super Ultra-Deep fish)
	local hit = workspace:Raycast(Vector3.new(x, 30, z), Vector3.new(0, -1000, 0), worldParams)
	v = hit and hit.Position.Y or -600
	floorCount += 1
	if floorCount > 6000 then table.clear(floorCache) floorCount = 0 end   -- paměť nesmí růst donekonečna
	floorCache[key] = v
	return v
end

local function biomesOf(spec: any): { [string]: boolean }
	local set = {}
	for _, b in spec.Biomes or { "UltraShallow" } do set[b] = true end
	return set
end
-- smí se hejno pohybovat na tomto místě? jen ve svém biomu a nejvýš RoamRadius od místa vzniku
local function inArea(s: any, p: Vector3): boolean
	if (Vector3.new(p.X - s.home.X, 0, p.Z - s.home.Z)).Magnitude > (s.spec.Roam or CFG.RoamRadius) then return false end
	if not inSea(p.X, p.Z) then return false end
	local biome = regionAt(p.X, p.Z)
	if s.biomes[biome] then return true end
	local water = Waters.At(p.X, p.Z, biome)
	return water ~= nil and s.biomes[water] == true
end
local function depthRange(spec: any, x: number, z: number, fromY: number?): (number, number)
	local floor = floorAt(x, z, fromY) + 2.5
	local lo = math.max(spec.Depth[1], floor)
	if spec.Bottom then return lo, math.min(spec.Depth[2], floor + spec.Bottom) end   -- bottom dwellers hug the seabed
	return lo, spec.Depth[2]
end
-- the species' swimming layer at (x, z) (FishConfig.Layers: a share of the water column between the surface and the
-- seabed), inside its own Depth limits. Bottom dwellers keep depthRange. Where the layer misses the Depth limits, a
-- 6-stud slice of the limits nearest the layer.
local SEA = 0
local function layerRange(spec: any, x: number, z: number, fromY: number?): (number, number)
	local lo0, hi0 = depthRange(spec, x, z, fromY)
	if spec.Bottom or hi0 - lo0 < 6 then return lo0, hi0 end   -- no room for a layer (shallow reef edges): the whole range
	local L = CFG.Layers[spec.Layer or "Mid"] or CFG.Layers.Mid
	local col = math.max(SEA - floorAt(x, z, fromY), 4)
	local top, bot = SEA - col * L[1], SEA - col * L[2]
	local lo, hi = math.max(lo0, bot), math.min(hi0, top)
	if hi - lo < 4 then
		local c = math.clamp((top + bot) / 2, lo0 + 3, hi0 - 3)
		lo, hi = math.max(lo0, c - 3), math.min(hi0, c + 3)
	end
	return lo, hi
end
-- a point at (x, z) at `cruise` (0 = the bottom of the layer, 1 = its top; random if nil)
local function validPoint(spec: any, x: number, z: number, cruise: number?): Vector3?
	local lo, hi = layerRange(spec, x, z)
	if lo > hi - 1 then return nil end
	return Vector3.new(x, lo + (hi - lo) * (cruise or rnd:NextNumber(0.15, 0.85)), z)
end
-- startup check: the layer must overlap each species' Depth limits over the seabed depths of every biome it lives in
-- (Biomes.Info Floor bands); where it does not, the fish keep to the 6-stud fallback slice: listed here to tune
do
	local misses = {}
	for name, spec in CFG.Species do
		if not spec.Bottom then
			local L = CFG.Layers[spec.Layer or "Mid"]
			assert(L, "[FishSpawner] unknown Layer " .. tostring(spec.Layer) .. " on " .. name)
			for _, b in spec.Biomes or { "UltraShallow" } do
				local info = Biomes.Info[b] or (b == VoidZone.Name and VoidZone.Info)
				for _, depth in info and info.Floor or {} do
					local top, bot = -depth * L[1], -depth * L[2]
					local lo0, hi0 = math.max(spec.Depth[1], -depth + 2.5), spec.Depth[2]
					local lo, hi = math.max(lo0, bot), math.min(hi0, top)
					if hi0 - lo0 >= 6 and hi - lo < 4 then table.insert(misses, string.format("%s/%s@%d", name, b, depth)) end
				end
			end
		end
	end
	if #misses > 0 then warn("[FishSpawner] layer outside Depth (fallback slice) for: " .. table.concat(misses, ", ")) end
end
local function inStarter(x: number, z: number): boolean
	return Biomes.At(x, z) == CFG.Starter.Biome
end
local function nearestPlayer(pos: Vector3): (BasePart?, number)
	local best, bd = nil, math.huge
	for _, p in Players:GetPlayers() do
		local r = p.Character and p.Character:FindFirstChild("HumanoidRootPart")
		-- inside a FISH & DINE room (workspace.Interiors, dry, under the lagoon) nothing in the sea can reach them: sharks
		-- used to swim through the kitchen walls and bite the cook to death (2026-11-27)
		if r and r:IsA("BasePart") and p:GetAttribute("Interior") == nil then
			local d = (r.Position - pos).Magnitude
			if d < bd then best, bd = r, d end
		end
	end
	return best, bd
end

-- nový cíl putování; když se hejno bojí, vybírá jen směry od nebezpečí
local function newTarget(s: any, now: number)
	local away
	if s.threat and now < s.fearUntil then
		away = Vector3.new(s.center.X - s.threat.X, 0, s.center.Z - s.threat.Z)
		away = away.Magnitude > 0.1 and away.Unit or nil
	end
	-- the cruising depth drifts a little per leg (a share of the layer), so a school keeps to its layer instead of
	-- picking a new random height every 12-40 studs (that dove it at the seabed and back at 50-70 degrees)
	s.cruise = math.clamp((s.cruise or 0.5) + rnd:NextNumber(-0.18, 0.18), 0.08, 0.92)
	s.arc = rnd:NextNumber(-0.7, 0.7)   -- the leg is swum on a curve (straightens near the target)
	-- hunters on patrol prefer deep water away from the starter reef: of the first few good points, the deepest
	local patrol = s.spec.Aggressive ~= nil and not s.hunting
	local best, bestScore, found = nil, -math.huge, 0
	for _ = 1, 14 do
		local a = rnd:NextNumber(0, math.pi * 2)
		local dir = Vector3.new(math.cos(a), 0, math.sin(a))
		if not away or dir:Dot(away) > 0.35 then
			local d = rnd:NextNumber(12, 40)
			local p = validPoint(s.spec, s.center.X + dir.X * d, s.center.Z + dir.Z * d, s.cruise)
			-- a leg climbs or dives at most 0.3 x its length (the ~20 degree cap can always make it; a school far off
			-- its layer after a chase gets back over a few legs)
			if p then p = Vector3.new(p.X, math.clamp(p.Y, s.center.Y - d * 0.3, s.center.Y + d * 0.3), p.Z) end
			if p and inArea(s, p) and not workspace:Raycast(s.center, p - s.center, worldParams) and (not s.threat or now >= s.fearUntil or (p - s.threat).Magnitude > CFG.CalmRadius + 8) then
				if not patrol then
					best = p
					break
				end
				local score = -floorAt(p.X, p.Z) - (inStarter(p.X, p.Z) and 200 or 0)
				if score > bestScore then best, bestScore = p, score end
				found += 1
				if found >= 4 then break end
			end
		end
	end
	if best then
		s.target = best
		s.restUntil = (rnd:NextNumber() < 0.25) and now + rnd:NextNumber(1.5, 4) or 0   -- občas chvíli postojí
		return
	end
	s.target = s.center
end

-- ===== počasí -> šance druhů (připraveno pro vzácné ryby) =====
local weather = RS:WaitForChild("Weather")
-- water: the named water (shared/Waters) at that spot, if any: its own fish join, its favourites weigh more
local function weatherWeights(biome: string?, water: string?, out: number?): any
	local more = water and Waters.ById[water].More or {}
	local state = weather:GetAttribute("State") or ""
	local nextState = weather:GetAttribute("NextState") or ""
	local mult = {
		Common = 1,
		Rare = weather:GetAttribute("FishRareMult") or 1,
		Legendary = weather:GetAttribute("FishLegendaryMult") or 1,
		Exotic = weather:GetAttribute("FishExoticMult") or 1,
	}
	local clock = Lighting.ClockTime
	local night = clock >= CFG.NightFrom or clock < CFG.NightTo
	local list = {}
	for name, spec in CFG.Species do
		if spec.Special then continue end   -- Secret / Divine: never in the normal rolls (SpecialFish.Roll only)
		if spec.Event and RS:GetAttribute("EventFish_" .. name) ~= nil then continue end   -- on someone's line: there is only one
		local w = spec.Weight * mult[Rarity.Odds(spec.Rarity)]   -- weather odds per odds class (Epic = Rare, Unique = Exotic...)
		if spec.Night and not night then w = 0 end
		if biome then
			local set = biomesOf(spec)
			if not (set[biome] or (water and set[water])) then w = 0 end
		end
		if spec.Void and not VoidZone.InBand(spec.Void, out) then w = 0 end   -- out = studs past the map's edge
		w *= more[name] or 1
		if spec.Weather then
			local m = spec.Weather[state] or spec.Weather[nextState]
			if spec.Weather.Only and not m then w = 0 end
			if m then w *= m end
		end
		if w > 0 then list[name] = { Weight = w, spec = spec } end
	end
	return list
end

local function countDeep(): number
	local n = 0
	for _, s in schools do
		if s.spec.Deep then n += 1 end
	end
	return n
end

-- místo pro nové hejno: náhodný bod kolem náhodného hráče; druh se pak vybere podle biomu v tom bodě
local function spawnPoint(): (number?, number?)
	local list = Players:GetPlayers()
	if #list == 0 then return nil, nil end
	local pl = list[rnd:NextInteger(1, #list)]
	local r = pl.Character and pl.Character:FindFirstChild("HumanoidRootPart")
	if not r or not r:IsA("BasePart") then return nil, nil end
	local a, d = rnd:NextNumber(0, math.pi * 2), rnd:NextNumber(CFG.SpawnDist[1], CFG.SpawnDist[2])
	local x, z = r.Position.X + math.cos(a) * d, r.Position.Z + math.sin(a) * d
	if not inSea(x, z) then return nil, nil end
	return x, z
end

-- (2026-12-10) wild schools roll the catch mutations (shared/Mutations) at WildMult; rod catches roll in FishingServer
local Mutations = require(RS:WaitForChild("Mutations")) :: any
local function rollVariant(mult: number?): any?   -- mult: x every chance
	local id = Mutations.Roll(rnd, { mult = (mult or 1) * Mutations.WildMult })
	return id and { Name = id, Value = 1 } or nil
end

-- FishingServer rolls rod catches with the same odds as wild schools (biome, weather, night, rarity, sizes, variants)
Service.SpeciesWeights, Service.PickWeighted, Service.RollVariant = weatherWeights, pickWeighted, rollVariant
Service.FloorAt, Service.WorldParams = floorAt, worldParams   -- seabed + rock rays for the fish around a fishing hook

local function randomSlot(spread: number): Vector3
	return Vector3.new(rnd:NextNumber(-spread, spread), rnd:NextNumber(-1, 1), rnd:NextNumber(-spread, spread))
end

-- the conditions a special fish is checked against at (x, z): the biome there, the CURRENT weather state, the hour
local function specialCtx(x: number, z: number, y: number?): { [string]: any }
	return { biome = regionAt(x, z), state = weather:GetAttribute("State") or "", clock = Lighting.ClockTime, y = y }
end
local function specialSchools(): number
	local n = 0
	for _, s in schools do
		if s.spec.Special then n += 1 end
	end
	return n
end

local function spawnSchool(forceName: string?, forcePos: Vector3?, forceVariant: string?)
	local specName, entry, center
	if forceName and forcePos and CFG.Species[forceName] and extents[forceName] then
		specName, entry, center = forceName, { spec = CFG.Species[forceName] }, forcePos
	end
	for _ = 1, (center and 0 or 6) do
		local x, z = spawnPoint()
		if x and z and specialSchools() < Special.MaxWild then
			-- the special roll comes first and on its own: a flat chance per fish whose conditions hold right here
			local sp = Special.Roll(rnd, specialCtx(x, z), "Wild")
			local spec = sp and CFG.Species[sp]
			local p = spec and extents[sp] and validPoint(spec, x, z)
			if p and Special.Allowed(sp, specialCtx(x, z, p.Y)) then
				local _, pd = nearestPlayer(p)
				if pd > CFG.SpawnMinPlayerDist then
					specName, entry, center = sp, { spec = spec }, p
					break
				end
			end
		end
		if x and z then
			local biome = regionAt(x, z)
			local list = weatherWeights(biome, Waters.At(x, z, biome), VoidZone.Depth(x, z))
			if biome == CFG.Starter.Biome then   -- the starter reef: hunters rare, calm reef fish common (wild schools only)
				local adj = {}
				for name, e in list do
					adj[name] = { Weight = e.Weight * (e.spec.Aggressive and CFG.Starter.PredatorMult or CFG.Starter.CalmMult), spec = e.spec }
				end
				list = adj
			end
			specName, entry = pickWeighted(list)
			if specName and extents[specName] and not (entry.spec.Deep and countDeep() >= CFG.MaxDeepSchools) then
				local p = validPoint(entry.spec, x, z)
				if p then
					local _, pd = nearestPlayer(p)
					if pd > CFG.SpawnMinPlayerDist then center = p break end
				end
			end
		end
	end
	if not center then return end
	local spec = entry.spec
	local now = os.clock()
	nextSchoolId += 1
	local s: any = {
		id = nextSchoolId, spec = spec, name = specName, fish = {}, center = center, home = center, vel = Vector3.zero,
		biomes = biomesOf(spec), radius = 0,
		heading = Vector3.new(rnd:NextNumber(-1, 1), 0, rnd:NextNumber(-1, 1)).Unit,
		target = center, fleeing = false, fearUntil = 0, forceFleeUntil = 0, restUntil = 0, mood = rnd:NextNumber(0.85, 1.15),
		expires = now + rnd:NextNumber(CFG.SchoolLife[1], CFG.SchoolLife[2]),
		nextSwap = now + rnd:NextNumber(CFG.SwapEvery[1], CFG.SwapEvery[2]),
		hunting = false, nextBite = 0, retreatUntil = 0, circleUntil = 0, circleDir = rnd:NextNumber() < 0.5 and -1 or 1,
		puffUntil = 0, nextSpike = 0,
		cruise = rnd:NextNumber(0.25, 0.75), arc = 0, dartAt = now + rnd:NextNumber(3, 10), dartUntil = 0,
	}
	do   -- the cruising depth starts where the school appeared (a debug / forced spawn may be off its layer)
		local lo, hi = layerRange(spec, center.X, center.Z)
		if hi > lo + 0.5 then s.cruise = math.clamp((center.Y - lo) / (hi - lo), 0.08, 0.92) end
	end
	local n = rnd:NextInteger(spec.SchoolSize[1], spec.SchoolSize[2])
	local ext = extents[specName]
	for _ = 1, n do
		local _, size = pickWeighted(spec.Sizes or CFG.Sizes)
		local m = Instance.new("Model")
		m.Name = specName
		local box = Instance.new("Part")
		box.Name = "Hitbox"
		box.Anchored, box.CanCollide, box.CanTouch, box.CanQuery = true, false, false, true
		box.Transparency = 1
		box.Size = ext * size.Scale * 0.85
		box.Parent = m
		m.PrimaryPart = box
		m:SetAttribute("School", s.id)
		m:SetAttribute("Species", specName)
		m:SetAttribute("Rarity", spec.Rarity or "Common")
		m:SetAttribute("SpawnWeather", weather:GetAttribute("State"))
		m:SetAttribute("Size", size.Name)
		m:SetAttribute("Scale", size.Scale)
		m:SetAttribute("Health", size.Health)
		m:SetAttribute("MaxHealth", size.Health)
		local variant = rollVariant()
		if forceVariant then
			for _, v in CFG.Variants do
				if v.Name == forceVariant then variant = v end
			end
		end
		m:SetAttribute("Variant", variant and variant.Name or nil)
		m:SetAttribute("Value", math.floor(size.Value * (CFG.RarityValue[spec.Rarity or "Common"] or 1) * (variant and variant.Value or 1) + 0.5))
		m:SetAttribute("Fleeing", false)
		m:SetAttribute("Attacking", false)
		m:SetAttribute("Dangerous", spec.Aggressive ~= nil)
		m:SetAttribute("AnimPhase", rnd:NextNumber(0, math.pi * 2))
		-- slots scale with the body: big animals (orcas, whale sharks) got the same few studs as sardines and swam inside each other
		local spread = (1.2 + n * 0.35) * math.max(1, math.max(ext.X, ext.Y) * size.Scale * 0.5)
		local slot = randomSlot(spread)
		local f = {
			model = m, box = box, slot = slot, spread = spread, phase = rnd:NextNumber(0, 100), pos = center + slot,
			vel = Vector3.zero, speedMul = rnd:NextNumber(0.9, 1.1) / math.sqrt(size.Scale) ^ 0.3,
			panic = Vector3.zero, panicUntil = 0, r = math.max(ext.X, ext.Y) * size.Scale * 0.5,
		}
		s.radius = math.max(s.radius, spread + ext.Z * size.Scale * 0.5)
		box.CFrame = CFrame.lookAt(f.pos, f.pos + s.heading)
		m.Parent = folder
		table.insert(s.fish, f)
	end
	newTarget(s, now)
	table.insert(schools, s)
end

-- server-only dev hook (Studio tests, future admin tools; Bindables never reach clients):
--   game.ServerStorage.FishDebugSpawn:Invoke("ReefShark", Vector3.new(x, y, z) [, "Golden"])
local debugSpawn = Instance.new("BindableFunction")
debugSpawn.Name = "FishDebugSpawn"
debugSpawn.OnInvoke = function(name: string, pos: Vector3, variant: string?): number
	spawnSchool(name, pos, variant)
	return #schools
end
debugSpawn.Parent = game:GetService("ServerStorage")
-- game.ServerStorage.FishDebugWeights:Invoke("UltraDeep") -> { species = weight } this biome rolls from right now (the
-- same table the rod uses), for checking biome / weather / night gating in Studio tests
local debugWeights = Instance.new("BindableFunction")
debugWeights.Name = "FishDebugWeights"
debugWeights.OnInvoke = function(biome: string, water: string?, depth: number?): { [string]: number }
	local out = {}
	for name, e in weatherWeights(biome, water, depth) do out[name] = e.Weight end
	return out
end
debugWeights.Parent = game:GetService("ServerStorage")
-- game.ServerStorage.FishDebugSpecial:Invoke(position) -> the special fish whose conditions hold at that point now
local debugSpecial = Instance.new("BindableFunction")
debugSpecial.Name = "FishDebugSpecial"
debugSpecial.OnInvoke = function(pos: Vector3): { string }
	local out = {}
	for _, name in Special.Order do
		if Special.Allowed(name, specialCtx(pos.X, pos.Z, pos.Y)) then table.insert(out, name) end
	end
	return out
end
debugSpecial.Parent = game:GetService("ServerStorage")

task.spawn(function()
	while true do
		local np = #Players:GetPlayers()
		-- players spread over several biomes each need their own fish around them
		if np > 0 and #schools < math.min(CFG.MaxSchoolsTotal, CFG.MaxSchools + (np - 1) * CFG.SchoolsPerPlayer) then spawnSchool() end
		task.wait(CFG.SpawnInterval / math.max(0.2, weather:GetAttribute("FishSpawnMult") or 1))   -- počasí mění rychlost spawnu
	end
end)

-- ===== obstacle avoidance: spherecast "whiskers" ahead of the school (forward, left, right, up, down).
-- Each blocked whisker pushes along the hit normal, harder the closer the rock; forward counts double.
local WHISKERS = { { 0, 0, 2 }, { 0.6, 0, 1 }, { -0.6, 0, 1 }, { 0, 0.45, 1 }, { 0, -0.45, 1 } }   -- yaw, pitch, weight
local function avoid(s: any, dir: Vector3, speed: number, limit: number?): Vector3
	if dir.Magnitude < 0.05 then return Vector3.zero end
	dir = dir.Unit
	local up = math.abs(dir.Y) > 0.97 and Vector3.xAxis or Vector3.yAxis
	local base = CFrame.lookAt(Vector3.zero, dir, up)
	local look = 4 + speed * 1.3 + s.radius
	-- a hunter only cares about rock between it and its prey: the seabed behind a diver must not push it away
	if limit then look = math.min(look, math.max(limit - s.radius * 0.3, 1)) end
	local rad = math.clamp(s.radius * 0.6, 0.6, 16)   -- giants (whale ~40+ studs) need a fat probe
	local push = Vector3.zero
	for _, w in WHISKERS do
		local d = (base * CFrame.Angles(0, w[1], 0) * CFrame.Angles(w[2], 0, 0)).LookVector
		local hit = workspace:Spherecast(s.center, rad, d * look, worldParams)
		if hit then
			push += (hit.Normal - d * 0.5) * (1 - hit.Distance / look) * w[3]
		end
	end
	return push
end

local function steer(vel: Vector3, desired: Vector3, accel: number, dt: number): Vector3
	local d = desired - vel
	local mag = d.Magnitude
	if mag < 1e-4 then return vel end
	return vel + d.Unit * math.min(mag, accel * dt)
end

local function attackParams(spec: any): any
	local a = table.clone(AD)
	for k, v in spec.Aggressive do a[k] = v end
	return a
end

-- The grab: a big attacker holds the diver and drags them down. The server moves the fish; the diver's own swim
-- controller (NeutralBuoyancy) pulls them to its mouth; GrabMinigame asks for the release.
local function startGrab(s: any, plr: Player, now: number, A: any)
	local f = s.fish[1]
	if not f or grabs[plr] then return end
	local flat = Vector3.new(s.heading.X, 0, s.heading.Z)
	s.grab = { plr = plr, t0 = now, till = now + A.GrabTime, y0 = s.center.Y, free = false,
		dir = (flat.Magnitude > 0.1 and flat.Unit or Vector3.xAxis) * 0.55 + Vector3.new(0, -1, 0) }
	grabs[plr] = s
	f.model:SetAttribute("Grabbing", plr.UserId)
	f.model:SetAttribute("Act", "Thrash")
	plr:SetAttribute("Grabbed", workspace:GetServerTimeNow() + A.GrabTime)
end
local function endGrab(s: any, now: number, A: any)
	local g = s.grab
	if not g then return end
	s.grab = nil
	grabs[g.plr] = nil
	if g.plr.Parent then g.plr:SetAttribute("Grabbed", nil) end
	for _, f in s.fish do
		if f.model.Parent then
			f.model:SetAttribute("Grabbing", nil)
			f.model:SetAttribute("Act", nil)
		end
	end
	s.nextBite = now + A.GrabCooldown
	s.retreatUntil = now + 2.5   -- it backs off: time to get away
end
-- true while the grip holds (and sets the drag velocity)
local function grabStep(s: any, now: number, A: any): boolean
	local g = s.grab
	local char = g.plr.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not root or not hum or hum.Health <= 0 or g.free or now >= g.till
		or (root.Position - s.center).Magnitude > 40 then   -- torn loose some other way (teleport, respawn)
		endGrab(s, now, A)
		return false
	end
	s.grabVel = g.dir.Unit * A.GrabSpeed
	return true
end
grabRemote.OnServerEvent:Connect(function(plr: Player, what: any)
	local s = grabs[plr]
	-- five circles cannot be clicked in under a second: earlier than that it is not the minigame asking
	if what == "Free" and s and s.grab and os.clock() - s.grab.t0 >= 1 then s.grab.free = true end
end)
Players.PlayerRemoving:Connect(function(plr: Player)
	local s = grabs[plr]
	if s and s.grab then s.grab.free = true end
end)

-- curious schools show it: their fish play the Inspect clip while they circle a diver (FishClient reads "Act")
local function setCurious(s: any, on: boolean)
	if (s.curious == true) == on then return end
	s.curious = on
	for _, f in s.fish do
		if f.model.Parent then f.model:SetAttribute("Act", on and "Inspect" or nil) end
	end
end

local function startFlee(s: any, now: number)
	s.fleeing = true
	for _, f in s.fish do   -- ryby se na začátku úniku rozprsknou na všechny strany
		local a = rnd:NextNumber(0, math.pi * 2)
		f.panic = Vector3.new(math.cos(a), rnd:NextNumber(-0.4, 0.4), math.sin(a)) * rnd:NextNumber(0.4, 1) * CFG.PanicScatter
		f.panicUntil = now + rnd:NextNumber(0.9, 1.8)
	end
end

local function swapSlots(s: any)
	local n = #s.fish
	if n < 2 then return end
	local i = rnd:NextInteger(1, n)
	if rnd:NextNumber() < CFG.SlotReshuffle then
		s.fish[i].slot = randomSlot(s.fish[i].spread)
		return
	end
	local j = rnd:NextInteger(1, n - 1)
	if j >= i then j += 1 end
	s.fish[i].slot, s.fish[j].slot = s.fish[j].slot, s.fish[i].slot
end

-- simulace (nízká frekvence, viditelné ryby si hráč dopočítá plynule)
local DT = 1 / CFG.ServerRate
while true do
	task.wait(DT)
	local now = os.clock()
	for si = #schools, 1, -1 do
		local s = schools[si]
		for fi = #s.fish, 1, -1 do
			local f = s.fish[fi]
			if not f.model.Parent or f.model:GetAttribute("Dead") then
				if f.model.Parent then f.model:Destroy() end
				table.remove(s.fish, fi)
			end
		end
		local pr, pd = nearestPlayer(s.center)
		-- an event fish someone has at their hook (FishingServer's lock, RS attribute EventFish_<species>): there is only
		-- one, so the wild one leaves. Out of every diver's sight it goes at once (the rule below). Near a diver it lets
		-- go, stops hunting and bolts away from them, and goes as soon as nobody is close.
		local held = s.spec.Event and RS:GetAttribute("EventFish_" .. s.name) ~= nil
		if held then
			if s.grab then endGrab(s, now, attackParams(s.spec)) end
			s.hunting, s.biteAt = false, nil
			s.expires = math.min(s.expires, now - 1)
			if pr then
				if not s.fleeing then startFlee(s, now) end
				s.threat = pr.Position
				s.forceFleeUntil = now + 1.5   -- (Fear 0: without this the flee would end on the next tick)
			end
		end
		-- hejno zmizí, když je prázdné, daleko, nebo když jeho čas vypršel a nikdo se nedívá (jinde vznikne nové)
		if #s.fish == 0 or pd > CFG.DespawnDistance or (now > s.expires and pd > CFG.SpawnMinPlayerDist + 15 and not s.hunting) then
			for _, f in s.fish do f.model:Destroy() end
			table.remove(schools, si)
			continue
		end
		local spec = s.spec
		local baseSpeed = spec.Speed * s.mood
		local fear = spec.Fear == nil and 1 or spec.Fear
		local fleeR, calmR = CFG.FleeRadius * fear, CFG.CalmRadius * fear
		local curious = spec.Curious   -- curious species come over to a diver and only bolt when you get much closer
		if curious then fleeR, calmR = math.min(fleeR, curious * 0.5), math.min(calmR, curious * 1.4) end
		local desired: Vector3
		local A = spec.Aggressive and not held and attackParams(spec)

		-- útočník: najít cíl, honit, kousnout
		local hum: Humanoid? = nil
		local wasHunting = s.hunting
		if A and pr then
			hum = pr.Parent and pr.Parent:FindFirstChildOfClass("Humanoid")
			local _, hi = depthRange(spec, s.center.X, s.center.Z)
			local reachable = pr.Position.Y < hi + A.Reach
			local alive = hum ~= nil and hum.Health > 0 and not (pr.Parent and pr.Parent:FindFirstChildOfClass("ForceField"))
			if alive and reachable and (pd < A.AggroRadius or (s.hunting and pd < A.GiveUpRadius)) then
				s.hunting = true
			else
				s.hunting = false
				s.biteAt = nil
			end
		else
			s.hunting = false
		end

		-- a hunter idling in the starter reef does not linger: it goes once nobody is near (the usual despawn rule)
		if A and not s.hunting and inStarter(s.center.X, s.center.Z) then s.expires = math.min(s.expires, now + 30) end
		-- a special fish leaves once its conditions end (weather turned, the hour passed); it never lingers outside them
		if s.spec.Special and now >= (s.condAt or 0) then
			s.condAt = now + 5
			if not Special.Allowed(s.name, specialCtx(s.center.X, s.center.Z)) then s.expires = math.min(s.expires, now) end
		end
		if s.hunting and not wasHunting and A.Circle then
			s.circleUntil = now + rnd:NextNumber(CFG.CircleTime[1], CFG.CircleTime[2])   -- warning laps before the charge
		end
		if s.grab and A and grabStep(s, now, A) then
			desired = s.grabVel
			s.hunting, s.biteAt = true, nil
		elseif s.hunting and pr and hum then
			local toP = pr.Position - s.center
			local dirP = toP.Magnitude > 0.01 and toP.Unit or s.heading
			if now < s.retreatUntil then
				desired = -dirP * A.ChaseSpeed * 0.7
			elseif A.Circle and now < s.circleUntil then
				-- orbit the player at Circle studs, matching their depth
				local flat = Vector3.new(toP.X, 0, toP.Z)
				local r = math.max(flat.Magnitude, 0.1)
				local tangent = Vector3.new(-flat.Z, 0, flat.X) / r * s.circleDir
				desired = tangent * A.ChaseSpeed * 0.6 + flat / r * (r - A.Circle) * 0.5 + Vector3.new(0, toP.Y * 0.4, 0)
			else
				local near = math.clamp((toP.Magnitude - A.BiteRange * 0.5) / 6, 0.2, 1)
				desired = dirP * A.ChaseSpeed * near * (A.Circle and 1.25 or 1)   -- circlers charge in hard
				if pd <= A.BiteRange and not s.biteAt and now >= s.nextBite then s.biteAt = now + A.Windup end
				if s.biteAt and now >= s.biteAt then
					s.biteAt = nil
					s.nextBite = now + A.Cooldown
					s.retreatUntil = now + A.Retreat
					if pd <= A.BiteRange * 1.5 then
						hum:TakeDamage(A.Damage)
						local plr = Players:GetPlayerFromCharacter(pr.Parent)
						if plr then
							Service.FireBitten(plr, s.name, A.Damage)
							biteRemote:FireClient(plr, s.name, A.Damage, s.center)
							-- a strong bite on a diver holds on (not on someone standing in the shallows or on a boat)
							if A.Grab ~= false and A.Damage >= A.GrabDamage and pr.Position.Y < -4 and not hum.SeatPart then
								startGrab(s, plr, now, A)
							end
						end
					end
					if A.Circle then s.circleUntil = s.retreatUntil + rnd:NextNumber(1.5, 3) end   -- back off and circle again
				end
			end
		else
			s.biteAt = nil
			-- strach: utéct, zapamatovat si nebezpečí
			if pr and pd < fleeR then
				if not s.fleeing then startFlee(s, now) end
				s.threat = pr.Position
				s.fearUntil = now + rnd:NextNumber(CFG.FearMemory[1], CFG.FearMemory[2])
				s.forceFleeUntil = math.max(s.forceFleeUntil, now + 1.5)
			elseif s.fleeing and pd > calmR and now >= s.forceFleeUntil then
				s.fleeing = false
				newTarget(s, now)
			end
			if s.fleeing and s.threat then
				local away = s.center - s.threat
				away = Vector3.new(away.X, away.Y * 0.25, away.Z)
				if away.Magnitude < 0.1 then away = s.heading end
				local dir = away.Unit
				-- u okraje oblasti uhnout podél okraje
				local flat = Vector3.new(s.center.X - s.home.X, 0, s.center.Z - s.home.Z)
				local edge = spec.Roam or CFG.RoamRadius
				if flat.Magnitude > edge - 14 then
					local out = flat.Unit
					dir = (dir - out * math.max(0, dir:Dot(out)) * 1.6)
					if dir.Magnitude < 0.1 then dir = Vector3.new(-out.Z, 0, out.X) end
					dir = dir.Unit
				end
				desired = dir * baseSpeed * CFG.FleeSpeedMult
				setCurious(s, false)
			elseif curious and pr and pd < curious * 4 and pr.Position.Y < -1.5 and not (s.threat and now < s.fearUntil) then
				-- a diver nearby: swim over and circle them slowly at `curious` studs, matching their depth
				local toP = pr.Position - s.center
				local flat = Vector3.new(toP.X, 0, toP.Z)
				local r = math.max(flat.Magnitude, 0.1)
				local tangent = Vector3.new(-flat.Z, 0, flat.X) / r * (s.circleDir or 1)
				desired = (flat / r * (r - curious) * 0.35 + tangent * 0.45 + Vector3.new(0, toP.Y * 0.3, 0)) * baseSpeed * 0.6
				setCurious(s, true)
			else
				setCurious(s, false)
				local toT = s.target - s.center
				if Vector3.new(toT.X, 0, toT.Z).Magnitude < 3 then newTarget(s, now) toT = s.target - s.center end   -- arrived (flat)
				local speed = baseSpeed * (0.75 + 0.35 * math.noise(now * 0.15, si))      -- tempo se mírně mění
				if now < s.restUntil then speed *= 0.2 end                               -- chvilka odpočinku
				if s.threat and now < s.fearUntil then speed *= 1.35 end                -- ještě nervózní
				-- now and then a small fish school darts ahead for a moment (not the big, slow animals)
				if now >= s.dartAt then
					s.dartAt = now + rnd:NextNumber(4, 12)
					if s.radius < 8 and spec.Speed >= 3 then s.dartUntil = now + rnd:NextNumber(0.4, 0.9) end
				end
				if now < s.dartUntil then speed *= 1.8 end
				local arrive = math.clamp(toT.Magnitude / 6, 0.25, 1)                     -- u cíle zpomalit
				local dir = toT.Magnitude > 0.01 and toT.Unit or s.heading
				-- a curved leg: the heading swings off the straight line, back onto it as the target nears
				dir = CFrame.Angles(0, (s.arc or 0) * math.clamp(toT.Magnitude / 15, 0, 1), 0) * dir
				desired = dir * speed * arrive
				-- lehké bloudění do stran
				desired += Vector3.new(math.noise(now * 0.3, si, 1), math.noise(now * 0.2, si, 2) * 0.3, math.noise(now * 0.3, si, 3)) * 0.8
				-- climb / dive no steeper than ~20 degrees while cruising (a school back in its layer after a chase too)
				local flatSp = Vector3.new(desired.X, 0, desired.Z).Magnitude
				local maxY = math.max(0.2, flatSp * 0.36)   -- (a 0.5 floor let slow giants climb at 30-45 degrees)
				desired = Vector3.new(desired.X, math.clamp(desired.Y, -maxY, maxY), desired.Z)
			end
		end

		local puffed = false
		if spec.Puff then
			if pr and pd < spec.Puff.Radius then s.puffUntil = now + spec.Puff.Time end
			puffed = now < s.puffUntil
			if puffed then
				desired *= 0.2   -- a puffed puffer just drifts
				if pr and now >= s.nextSpike then
					for _, f in s.fish do
						if (pr.Position - f.pos).Magnitude < f.r * 2.4 + 2 then
							local h = pr.Parent and pr.Parent:FindFirstChildOfClass("Humanoid")
							local plr = Players:GetPlayerFromCharacter(pr.Parent)
							if h and h.Health > 0 then
								h:TakeDamage(spec.Puff.Damage)
								if plr then biteRemote:FireClient(plr, s.name, spec.Puff.Damage, f.pos) end
							end
							s.nextSpike = now + 1.5
							break
						end
					end
				end
			end
		end
		local runFast = s.fleeing and not s.hunting
		-- other schools: steer clear of any school this one would swim into (2026-11-21: a swordfish went straight
		-- through an orca; schools never saw each other). Weaker for a hunter on a chase.
		local away = Vector3.zero
		for _, o in schools do
			if o ~= s then
				local d = s.center - o.center
				local reach = s.radius + o.radius + 1.5
				local m = d.Magnitude
				if m < reach then
					away += (m > 0.01 and d / m or Vector3.yAxis) * (1 - m / reach) * (o.radius / math.max(s.radius + o.radius, 0.1) * 2)
				end
			end
		end
		if away.Magnitude > 0.01 then
			away = Vector3.new(away.X, away.Y * 0.5, away.Z)
			desired += away * math.max(desired.Magnitude, baseSpeed) * (s.hunting and 0.6 or 1.6)
		end
		-- steer around rocks, arches, islands before they are reached
		local push = avoid(s, s.vel.Magnitude > 0.5 and s.vel or desired, s.vel.Magnitude, (s.hunting and pr) and pd or nil)
		if push.Magnitude > 0.01 then
			desired += push * math.max(desired.Magnitude, baseSpeed) * CFG.AvoidStrength
		end
		s.vel = steer(s.vel, desired, CFG.Accel * (runFast and 2.2 or (s.hunting and 2 or 1)) * (push.Magnitude > 0.01 and 1.8 or 1), DT)
		local move = s.vel * DT
		-- never move the school centre into geometry: slide along the surface instead
		if move.Magnitude > 0.01 then
			local hit = workspace:Spherecast(s.center, math.clamp(s.radius * 0.4, 0.5, 6), move, worldParams)
			if hit then
				s.vel -= hit.Normal * math.min(0, s.vel:Dot(hit.Normal)) * 1.2
				move = s.vel * DT * 0.5
			end
		end
		local np = s.center + move
		local lo, hi = depthRange(spec, np.X, np.Z, s.center.Y)
		if s.grab then   -- dragging a diver: below its own depth band if need be, never into the seabed
			lo = math.max(floorAt(np.X, np.Z, s.center.Y) + 2.5, s.grab.y0 - AD.GrabDepth)
			hi = math.max(hi, lo)
		elseif s.center.Y < lo then
			lo = s.center.Y   -- after a drag it swims back up into its band; it is not snapped there
		end
		if lo > hi or (not s.grab and not inArea(s, np)) then
			-- překážka nebo okraj: zabrzdit a otočit
			s.vel *= -0.3
			newTarget(s, now)
		else
			s.center = Vector3.new(np.X, math.clamp(np.Y, lo, hi), np.Z)
		end
		local hv = Vector3.new(s.vel.X, 0, s.vel.Z)
		if hv.Magnitude > 0.2 then s.heading = s.heading:Lerp(hv.Unit, math.clamp(CFG.TurnRate * DT, 0, 1)).Unit end

		-- ryby si občas vymění místa v hejnu
		if now >= s.nextSwap and not s.fleeing and not s.hunting then
			s.nextSwap = now + rnd:NextNumber(CFG.SwapEvery[1], CFG.SwapEvery[2])
			swapSlots(s)
		end

		-- jednotlivé ryby: držet se svého místa v hejnu, které pomalu "dýchá", a nenarážet do sebe
		local right = Vector3.new(-s.heading.Z, 0, s.heading.X)
		local attacking = s.biteAt ~= nil
		for i, f in s.fish do
			local breath = 1 + 0.25 * math.sin(now * 0.5 + f.phase)
			local slot = (right * f.slot.X + s.heading * f.slot.Z) * breath + Vector3.new(0, f.slot.Y, 0)
			local wob = Vector3.new(math.noise(now * 0.4, f.phase, 1), math.noise(now * 0.35, f.phase, 2) * 0.5, math.noise(now * 0.4, f.phase, 3)) * 0.9
			local scatter = f.panic * math.clamp(f.panicUntil - now, 0, 1)
			local want = s.center + slot + wob + scatter
			-- a slot that lies inside rock is pulled back to the near side of it (fast schools through arches)
			local toSlot = want - s.center
			if toSlot.Magnitude > 0.3 then
				local block = workspace:Raycast(s.center, toSlot + toSlot.Unit * f.r, worldParams)
				if block then want = block.Position + block.Normal * (f.r + 0.4) end
			end
			local sep = Vector3.zero
			for j, g in s.fish do
				if j ~= i then
					local d = f.pos - g.pos
					local m = d.Magnitude
					local gap = math.max(1.2, (f.r + g.r) * 1.15)   -- body sizes, not a fixed 1.2 (big fish overlapped)
					if m > 0.01 and m < gap then sep += d.Unit * (gap - m) end
				end
			end
			local toW = want - f.pos + sep * 2
			local top = s.hunting and A.ChaseSpeed or (runFast and baseSpeed * CFG.FleeSpeedMult or baseSpeed)
			local maxSp = top * 1.4 * f.speedMul
			local desiredV = toW.Magnitude > 0.01 and toW.Unit * math.min(maxSp, toW.Magnitude * 2.2) or Vector3.zero
			f.vel = steer(f.vel, desiredV, CFG.Accel * 2.5, DT)
			-- per-fish clamp: a fish never crosses rock between its old and new position
			local step = f.vel * DT
			local probe = step + (step.Magnitude > 0.01 and step.Unit * f.r or Vector3.zero)
			local hit = probe.Magnitude > 0.01 and workspace:Raycast(f.pos, probe, worldParams)
			if hit then
				f.pos = hit.Position + hit.Normal * f.r - step.Unit * f.r
				f.vel -= hit.Normal * math.min(0, f.vel:Dot(hit.Normal))
			else
				f.pos += step
			end
			-- never sink into a shelf: short ray down from just above the fish (a school centre grazing a shelf top
			-- casts its floor ray from inside the part and misses it)
			local lift = workspace:Raycast(f.pos + Vector3.new(0, f.r + 1.5, 0), Vector3.new(0, -(2 * f.r + 2), 0), worldParams)
			if lift and lift.Normal.Y > 0.5 and lift.Position.Y > f.pos.Y - f.r then
				f.pos = Vector3.new(f.pos.X, lift.Position.Y + f.r, f.pos.Z)
				if f.vel.Y < 0 then f.vel = Vector3.new(f.vel.X, 0, f.vel.Z) end
			end
			local look = f.vel.Magnitude > 0.3 and Vector3.new(f.vel.X, f.vel.Y * 0.35, f.vel.Z) or s.heading
			f.box.CFrame = CFrame.lookAt(f.pos, f.pos + look)
			if f.model:GetAttribute("Fleeing") ~= s.fleeing then f.model:SetAttribute("Fleeing", s.fleeing) end
			if f.model:GetAttribute("Attacking") ~= (s.hunting) then f.model:SetAttribute("Attacking", s.hunting) end
			if f.model:GetAttribute("Biting") ~= attacking then
				f.model:SetAttribute("Biting", attacking)
				-- server time of the hit: FishClient times the attack clip's strike to it
				f.model:SetAttribute("BiteAt", attacking and workspace:GetServerTimeNow() + (s.biteAt - now) or nil)
			end
			if spec.Puff and f.model:GetAttribute("Puffed") ~= puffed then f.model:SetAttribute("Puffed", puffed) end
		end
	end
end
