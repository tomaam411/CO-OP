-- AmbientAudio: zvuky prostředí, plynule podle počasí, větru, místa a hloubky.
--  * moře: klidné / rozbouřené (podle vln, obřích vln a hurikánu)
--  * příboj u ostrovů (čím blíž ke břehu, tím hlasitější)
--  * vítr: běžný + silný (vichr, hurikán)
--  * déšť: slabý / silný
--  * pod vodou: tlumené podvodní hučení, ostatní zvuky přidušené (ekvalizér)
--  * racci: za hezkého počasí ve dne u ostrovů občas zakřičí
-- Zvuky: ReplicatedStorage.OceanAssets.AmbientSounds (SoundId se dá kdykoli vyměnit).
-- SoundGroups v SoundService: Ambience, Weather, SFX (připraveno pro hlasitost v nastavení).
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local Ocean = require(RS:WaitForChild("OceanCore"))
local weather = RS:WaitForChild("Weather")
local src = RS:WaitForChild("OceanAssets"):WaitForChild("AmbientSounds")
local cam = workspace.CurrentCamera
local player = Players.LocalPlayer
local RF = game:GetService("ReplicatedFirst")
local started = os.clock()

local MASTER = 1.0
-- základní hlasitosti vrstev
local VOL = {SeaCalm = 0.35, SeaRough = 0.35, Shore = 0.45, Wind = 0.3, WindStrong = 0.45,
	RainHeavy = 0.5, RainLight = 0.35, Underwater = 0.55}

local function group(name)
	local g = SoundService:FindFirstChild(name) or Instance.new("SoundGroup")
	g.Name = name
	g.Volume = 1
	g.Parent = SoundService
	return g
end
local G = {Ambience = group("Ambience"), Weather = group("Weather"), SFX = group("SFX"),
	Music = group("Music"), Instruments = group("Instruments")}   -- campfire music, the guitar (SoundMenu sets their volumes)
-- tlumení pod vodou
local eqs = {}
for _, g in pairs(G) do
	local eq = g:FindFirstChildOfClass("EqualizerSoundEffect") or Instance.new("EqualizerSoundEffect")
	eq.LowGain, eq.MidGain, eq.HighGain = 0, -14, -40
	eq.Enabled = false
	eq.Parent = g
	table.insert(eqs, eq)
end

local layers = {}
for name, base in pairs(VOL) do
	local s0 = src:WaitForChild(name)
	local s = s0:Clone()
	s.Volume = 0
	s.SoundGroup = (name:find("Rain") or name:find("Wind")) and G.Weather or G.Ambience
	s.Parent = SoundService
	s:Play()
	layers[name] = {sound = s, base = base, cur = 0}
end
-- podvodní hučení nemá být tlumené
layers.Underwater.sound.SoundGroup = nil

-- S3 (2026-12-06, vault "Game Feel Overhaul Plan"): under water, one bed per depth band on top of the hum, crossfaded:
-- reef crackle in the shallows, a low hum in the Deep / Mid Deep, a slow drone in the Ultra Deep (where the hum drops to
-- near-silence), now and then a far call (groan, whale, moan), and your own heartbeat when the air runs low. Loops from
-- the feel sheet (shared/Sfx), unmuffled like the hum, scaled by the Ambience volume.
local Sfx = require(RS:WaitForChild("Sfx")) :: any
local Biomes = require(RS:WaitForChild("Biomes")) :: any
local BED = {Reef = 0.3, DeepHum = 0.4, Drone = 0.5, Heartbeat = 0.55}
local BAND = {UltraShallow = "Reef", Shallow = "Reef", MidShallow = "Reef", Deep = "DeepHum", MidDeep = "DeepHum",
	UltraDeep = "Drone", SuperUltraDeep = "Drone"}
local CALLS = {Deep = "DeepGroan", MidDeep = "WhaleCall", UltraDeep = "DeepMoan", SuperUltraDeep = "DeepMoan"}
local beds = {}
for name, base in pairs(BED) do
	local s = Sfx.Loop(name, SoundService)
	s.SoundGroup = nil
	s:Play()
	beds[name] = {sound = s, base = base, cur = 0}
end
local nextCall = os.clock() + 25

-- S9 (2026-12-06): each island sounds like itself, a bed over the sea and surf, full on the island and fading out over
-- FADE studs past its edge; above water only. Pro Sound Effects loops from the Roblox library, picked by their
-- descriptions (not auditioned yet: swap an id here if one sounds wrong). night = volume factor at night.
local FADE = 160
local ISLAND_BEDS = {
	{name = "Sporehold", x = 1546, z = 1744, r = 324, id = "rbxassetid://9112809746", vol = 0.35, night = 1.3},   -- Jungle Frogs 1: frogs, insects
	{name = "Mosswood", x = -1040, z = 957, r = 208, id = "rbxassetid://9112805925", vol = 0.4, night = 0.3},     -- Jungle Dawn 1: leaves, wind, birds
	{name = "Frostholm", x = -2255, z = -1008, r = 312, id = "rbxassetid://9112761455", vol = 0.45, night = 0.8}, -- Convict Lake 1: quiet winter air
	{name = "PalmCay", x = -1266, z = -308, r = 251, id = "rbxassetid://9112803829", vol = 0.3, night = 0.25},     -- Jungle Birds 2: distant birds
	{name = "Greywacke", x = 935, z = -821, r = 242, id = "rbxassetid://9112828911", vol = 0.4, night = 0.7},      -- Marina Ambience 1: harbour
	{name = "Market", x = -1, z = -6, r = 60, id = "rbxassetid://9119996106", vol = 0.22, night = 0.35},          -- Theatre Crowd 3: subdued walla
}
for _, b in ipairs(ISLAND_BEDS) do
	local s = Instance.new("Sound")
	s.Name = "Isle_" .. b.name
	s.SoundId, s.Looped, s.Volume = b.id, true, 0
	s.SoundGroup = G.Ambience
	s.Parent = SoundService
	b.sound, b.cur = s, 0
end

-- ostrovy (pro příboj a racky)
-- ostrovy ze serveru (OceanMapsServer) – funguje i se StreamingEnabled
local islands = {}
task.spawn(function()
	local ok, maps = pcall(function() return RS.OceanAssets:WaitForChild("GetOceanMaps"):InvokeServer() end)
	if ok and maps and maps.islands then
		for _, i in ipairs(maps.islands) do table.insert(islands, {pos = Vector3.new(i.x, 0, i.z), radius = i.r}) end
	end
end)
local function shoreDistance(p)
	local best, bi = math.huge, nil
	for _, i in ipairs(islands) do
		local d = (Vector3.new(p.X, 0, p.Z) - i.pos).Magnitude - i.radius
		if d < best then best, bi = d, i end
	end
	return best, bi
end

local nextGull = os.clock() + 10
local function gull(island)
	local s = src.Seagull:Clone()
	local a = Instance.new("Attachment")
	local ang = math.random() * 6.28
	a.WorldPosition = island.pos + Vector3.new(math.cos(ang) * island.radius, 25 + math.random() * 20, math.sin(ang) * island.radius)
	a.Parent = workspace.Terrain
	s.Volume = 0.35
	s.PlaybackSpeed = 0.9 + math.random() * 0.2
	s.RollOffMaxDistance = 260
	s.SoundGroup = G.Ambience
	s.Parent = a
	s:Play()
	game:GetService("Debris"):AddItem(a, 15)
end

RunService.Heartbeat:Connect(function(dt)
	local cp = cam.CFrame.Position
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local pos = root and root.Position or cp
	local surf = Ocean.SurfaceAt(cp)
	local under = cp.Y < surf - 0.3
	-- in a FISH & DINE room (far under the lagoon, in a dry pocket) none of the outdoors is heard: no sea, surf, wind,
	-- rain layers, island beds or gulls (2026-12-07, the user: "i can hear the ambient sounds from the outside")
	local inside = player:GetAttribute("Interior") ~= nil
	-- the loading screen plays the depths (Loading.client): the surface stays quiet until it opens (a 120 s cap in case
	-- it never reports)
	if RF:GetAttribute("LoadingReveal") ~= true and os.clock() - started < 120 then inside = true end

	local w = Ocean.GetWeather()
	local wind = Ocean.GetWindAt(pos).Magnitude
	local storm = Ocean.GetStorm(pos.X, pos.Z)
	local rough = math.clamp((w.WaveScale - 1) / 1 + w.Swell * 0.7 + storm, 0, 1)
	local sd, isl = shoreDistance(pos)
	local shore = math.clamp(1 - (sd - 20) / 160, 0, 1)
	local rain = math.max(w.Rain, Ocean.GetRain(pos.X, pos.Z))

	local target = {
		SeaCalm = (1 - rough * 0.7),
		SeaRough = rough,
		Shore = shore * (0.6 + 0.4 * rough),
		Wind = math.clamp(wind / 22, 0, 1),
		WindStrong = math.clamp((wind - 16) / 24, 0, 1),
		RainHeavy = math.clamp((rain - 0.4) / 0.6, 0, 1),
		RainLight = math.clamp(rain * 2.5, 0, 1) * (1 - math.clamp((rain - 0.6) / 0.4, 0, 1)),
		Underwater = 0,
	}
	local bedTarget = {Reef = 0, DeepHum = 0, Drone = 0, Heartbeat = 0}
	if inside then
		for k in pairs(target) do target[k] = 0 end
		under = false
	end
	if under then
		local depth = surf - cp.Y
		for k in pairs(target) do target[k] *= 0.35 end
		target.Underwater = 1
		target.Shore *= 0.6
		layers.Underwater.sound.PlaybackSpeed = 1 - math.clamp(depth / 200, 0, 0.25)   -- hlouběji hlubší tón
		local biome = Biomes.At(cp.X, cp.Z)
		if cp.Z > Biomes.SuperZ then biome = "SuperUltraDeep" end
		bedTarget[BAND[biome] or "Reef"] = 1
		if biome == "UltraDeep" or biome == "SuperUltraDeep" then target.Underwater = 0.35 end   -- near-silence
		local o = player:GetAttribute("Oxygen")
		if typeof(o) == "number" and o < 0.35 then
			bedTarget.Heartbeat = 0.4 + 0.6 * (0.35 - o) / 0.35
			beds.Heartbeat.sound.PlaybackSpeed = 1 + (0.35 - o) * 1.4   -- faster as the air runs out
		end
		if os.clock() >= nextCall then
			nextCall = os.clock() + 35 + math.random() * 55
			if CALLS[biome] then Sfx.Play(CALLS[biome], nil, 0.7 + math.random() * 0.3, 0.9 + math.random() * 0.2) end
		end
	end
	local clock = Lighting.ClockTime
	local night = math.clamp(1 - math.clamp((clock - 5) / 1.5, 0, 1) + math.clamp((clock - 18.5) / 1.5, 0, 1), 0, 1)   -- 1 at night, 0 by day
	for _, b in ipairs(ISLAND_BEDS) do
		local d = (Vector3.new(cp.X, 0, cp.Z) - Vector3.new(b.x, 0, b.z)).Magnitude - b.r
		local want = (under or inside) and 0 or math.clamp(1 - d / FADE, 0, 1) * (1 + (b.night - 1) * night)
		b.cur += (want - b.cur) * math.clamp(dt * 0.7, 0, 1)
		local v = b.cur * b.vol * MASTER
		b.sound.Volume = v
		if v > 0.003 and not b.sound.IsPlaying then b.sound:Play() elseif v <= 0.003 and b.sound.IsPlaying then b.sound:Pause() end
	end
	local amb = G.Ambience.Volume
	local kb = math.clamp(dt * 0.8, 0, 1)   -- beds crossfade over a couple of seconds
	for name, B in pairs(beds) do
		B.cur += (bedTarget[name] - B.cur) * kb
		B.sound.Volume = B.cur * B.base * amb * MASTER
	end
	for _, eq in ipairs(eqs) do eq.Enabled = under end

	local k = math.clamp(dt * 1.5, 0, 1)
	for name, L in pairs(layers) do
		L.cur += ((target[name] or 0) - L.cur) * k
		L.sound.Volume = L.cur * L.base * MASTER
	end

	-- racci (při události na moři zmlknou): hezky, ve dne, blízko ostrova, nad vodou
	if os.clock() >= nextGull then
		nextGull = os.clock() + 12 + math.random() * 25
		local day = Lighting.ClockTime > 6.5 and Lighting.ClockTime < 18.5
		if day and w.Event == "" and not under and not inside and rain < 0.1 and w.Gloom < 0.6 and isl and sd < 200 then gull(isl) end
	end
end)
