-- WeatherFX v2: déšť a blesky. Počasí je globální (server), efekty jsou ukotvené ve světě:
--  * déšť padá z pevných dlaždic ve světě (mřížka 48 studs) kolem tvé POSTAVY – nepohybuje se s kamerou,
--    padá šikmo po větru a stáčí se s ním
--  * cákance na hladině jsou ve stejných dlaždicích
--  * blesky posílá server (WeatherEvents.Lightning) -> všichni hráči vidí stejný blesk na stejném místě
-- Zvuky: ReplicatedStorage.OceanAssets.WeatherSounds (Rain, Thunder) – přehrají se, když mají SoundId.
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local Debris = game:GetService("Debris")
local RS = game:GetService("ReplicatedStorage")
local Ocean = require(RS:WaitForChild("OceanCore"))
local weather = RS:WaitForChild("Weather")
local assets = RS:WaitForChild("OceanAssets")
local ids = assets:WaitForChild("TextureIds")
local sounds = assets:WaitForChild("WeatherSounds")
local lightningRemote = RS:WaitForChild("WeatherEvents"):WaitForChild("Lightning")
local CloudField = require(RS:WaitForChild("CloudField")) :: any
local IslandMoods = require(RS:WaitForChild("IslandMoods"))
local FxQ = require(RS:WaitForChild("FxQuality")) :: any
local cam = workspace.CurrentCamera
local player = Players.LocalPlayer

local TILE = 48               -- velikost dlaždice deště (studs)
local TILE_RADIUS = 1         -- kolik dlaždic kolem postavy (1 = 3x3)
local RAIN_TILE_RATE = 170    -- kapek za sekundu na dlaždici při Rain = 1
local SPLASH_TILE_RATE = 60   -- cákanců na dlaždici při Rain = 1
local RAIN_HEIGHT = 45        -- odkud kapky padají (nad hladinou)
local RAIN_SPEED = 95
local RAIN_WIND = 1.1

local fx = Instance.new("Folder")
fx.Name = "WeatherFX"
fx.Parent = workspace

local function newHolder(name, size)
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
	p.Transparency = 1
	p.Size = size
	p.Parent = fx
	return p
end

local function newTile()
	local box = newHolder("RainTile", Vector3.new(TILE, 1, TILE))
	local rain = Instance.new("ParticleEmitter")
	rain.Texture = ids:GetAttribute("RainStreak")
	rain.Shape = Enum.ParticleEmitterShape.Box
	rain.EmissionDirection = Enum.NormalId.Bottom
	rain.Orientation = Enum.ParticleOrientation.VelocityParallel
	rain.Rotation = NumberRange.new(0)
	rain.Speed = NumberRange.new(RAIN_SPEED * 0.92, RAIN_SPEED * 1.08)
	rain.Lifetime = NumberRange.new(0.5, 0.62)
	rain.Size = NumberSequence.new(2.2)
	rain.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 0.75), NumberSequenceKeypoint.new(1, 0.6)})
	rain.Color = ColorSequence.new(Color3.fromRGB(200, 214, 226))
	rain.LightEmission = 0.1
	rain.Rate = 0
	rain.Parent = box
	local sbox = newHolder("SplashTile", Vector3.new(TILE, 0.2, TILE))
	local splash = Instance.new("ParticleEmitter")
	splash.Shape = Enum.ParticleEmitterShape.Box
	splash.EmissionDirection = Enum.NormalId.Top
	splash.Speed = NumberRange.new(2, 5)
	splash.Lifetime = NumberRange.new(0.2, 0.35)
	splash.Acceleration = Vector3.new(0, -30, 0)
	splash.Size = NumberSequence.new({NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 0)})
	splash.Transparency = NumberSequence.new(0.45)
	splash.Color = ColorSequence.new(Color3.fromRGB(220, 232, 240))
	splash.Rate = 0
	splash.Parent = sbox
	return {box = box, rain = rain, sbox = sbox, splash = splash, lastUsed = 0}
end

local tiles = {}   -- klíč "x_z" -> dlaždice
local pool = {}

local flash = Instance.new("ColorCorrectionEffect")
flash.Name = "LightningFlash"
flash.Parent = Lighting

local function playSound(name, volume, delay, pos)
	local s = sounds:FindFirstChild(name)
	if not s or s.SoundId == "" then return end
	task.delay(delay or 0, function()
		local c = s:Clone()
		local variants = {}
		for id in (s:GetAttribute("Variants") or ""):gmatch("%d+") do table.insert(variants, id) end
		if #variants > 0 then c.SoundId = "rbxassetid://" .. variants[math.random(1, #variants)] end
		c.PlaybackSpeed = 0.9 + math.random() * 0.2
		c.SoundGroup = game:GetService("SoundService"):FindFirstChild("Weather")
		c.Volume = volume or 0.6
		if name == "ThunderFar" then   -- S8: a far strike reaches you as a low rumble (the highs die over distance)
			local eq = Instance.new("EqualizerSoundEffect")
			eq.HighGain, eq.MidGain, eq.LowGain = -20, -6, 3
			eq.Parent = c
		end
		c.Parent = workspace
		c:Play()
		Debris:AddItem(c, 12)
	end)
end

-- blesk (tvar je daný seedem -> u všech hráčů stejný)
-- 2026-11-18: the bolt leaves the underside of the storm cloud CloudField picks for the strike (the cloud SkyClouds
-- lights up), so the top and the zigzag are the same on every client; only the thickness grows with distance.
local function bolt(ground, origin, seed, dist)
	local rnd = Random.new(seed)
	local folder = Instance.new("Folder")
	folder.Name = "Bolt"
	folder.Parent = fx
	local k = math.clamp(dist / 220, 1, 5)   -- far bolts are drawn thicker, or they vanish in the distance
	local reach = math.clamp((origin.Y - ground.Y) / 400, 1, 2.5)   -- a taller bolt zigzags wider
	local function line(a, b, thick, steps, jitter)
		thick *= k
		jitter *= reach
		local prev = a
		for i = 1, steps do
			local p = a:Lerp(b, i / steps)
			if i < steps then p += Vector3.new(rnd:NextNumber(-1, 1) * jitter, 0, rnd:NextNumber(-1, 1) * jitter) end
			local seg = Instance.new("Part")
			seg.Anchored, seg.CanCollide, seg.CanQuery, seg.CanTouch, seg.CastShadow = true, false, false, false, false
			seg.Material = Enum.Material.Neon
			seg.Color = Color3.fromRGB(205, 225, 255)
			seg.Size = Vector3.new(thick, thick, (p - prev).Magnitude)
			seg.CFrame = CFrame.lookAt((prev + p) / 2, p)
			seg.Parent = folder
			prev = p
		end
	end
	line(origin, ground, 1.4, 18, 24)
	for _ = 1, rnd:NextInteger(2, 4) do
		local a = origin:Lerp(ground, rnd:NextNumber(0.2, 0.7))
		line(a, a + Vector3.new(rnd:NextNumber(-60, 60), -rnd:NextNumber(40, 110), rnd:NextNumber(-60, 60)), 0.7, 7, 14)
	end
	task.spawn(function()
		for _, tr in ipairs({0, 0.5, 0, 0.2, 0.55, 0.1, 0.5, 0.8, 1}) do
			for _, s in ipairs(folder:GetChildren()) do s.Transparency = tr end
			task.wait(0.055)
		end
		folder:Destroy()
	end)
end

-- the ground: the sea, or the island top where a strike lands on land
local landRay = RaycastParams.new()
landRay.FilterType = Enum.RaycastFilterType.Include
landRay.FilterDescendantsInstances = { workspace:WaitForChild("World") }
lightningRemote.OnClientEvent:Connect(function(pos, seed)
	local ground = Vector3.new(pos.X, Ocean.WATER_LEVEL, pos.Z)
	local land = workspace:Raycast(Vector3.new(pos.X, 400, pos.Z), Vector3.new(0, -420, 0), landRay)
	if land and land.Position.Y > Ocean.WATER_LEVEL then ground = land.Position end
	local dist = (Vector3.new(cam.CFrame.Position.X, 0, cam.CFrame.Position.Z) - Vector3.new(pos.X, 0, pos.Z)).Magnitude
	bolt(ground, CloudField.Origin(weather, pos, workspace:GetServerTimeNow()), seed, dist)
	local strength = math.clamp(1.2 - dist / 900, 0.25, 1)
	task.spawn(function()
		for _, b in ipairs({0.45, 0.12, 0.6, 0.35, 0.2, 0.1, 0.04, 0}) do
			flash.Brightness = b * strength
			flash.TintColor = Color3.fromRGB(225, 235, 255)
			task.wait(0.045)
		end
		flash.TintColor = Color3.new(1, 1, 1)
	end)
	-- S8: the thunder comes after the flash by its distance (sound at 340 studs/s), never more than 4 s late
	playSound(dist < 350 and "Thunder" or "ThunderFar", 0.9 * strength, math.min(dist / 340, 4))
	-- V6 (2026-12-06, vault "Game Feel Overhaul Plan"): a strike on the sea lights a patch of it for 0.15 s (a light on
	-- the water, not the screen): a light just above the strike and a pale disc on the surface under it
	if ground.Y <= Ocean.WATER_LEVEL + 0.01 and dist < 700 then
		local a = Instance.new("Attachment")
		a.WorldPosition = ground + Vector3.new(0, 9, 0)
		a.Parent = workspace.Terrain
		local l = Instance.new("PointLight")
		l.Color, l.Range, l.Brightness, l.Shadows = Color3.fromRGB(215, 230, 255), 55, 9, false
		l.Parent = a
		local disc = Instance.new("Part")
		disc.Anchored, disc.CanCollide, disc.CanQuery, disc.CanTouch, disc.CastShadow = true, false, false, false, false
		disc.Transparency = 1
		disc.Size = Vector3.new(44, 0.05, 44)
		disc.CFrame = CFrame.new(ground.X, Ocean.SurfaceAt(ground) + 0.15, ground.Z)
		local d = Instance.new("Decal")
		d.Texture = "rbxassetid://" .. (require(RS:WaitForChild("RodFX"):WaitForChild("Textures")) :: any).KitDot
		d.Face, d.Color3, d.Transparency = Enum.NormalId.Top, Color3.fromRGB(225, 236, 255), 0.3
		d.Parent = disc
		disc.Parent = fx
		task.delay(0.07, function() l.Brightness, d.Transparency = 4, 0.65 end)
		Debris:AddItem(a, 0.15)
		Debris:AddItem(disc, 0.15)
	end
end)

-- house rooms (2026-11-29, house_rooms.py): under a room's ceiling (its blocker is tagged RoomCeiling by IslandBuilder) the
-- rain stops and only a muffled patter is heard; the particle tiles have no roofs of their own
local CollectionService = game:GetService("CollectionService")
local roofRay = RaycastParams.new()
roofRay.FilterType = Enum.RaycastFilterType.Include
local function roofsChanged()
	roofRay.FilterDescendantsInstances = CollectionService:GetTagged("RoomCeiling")
end
roofsChanged()
CollectionService:GetInstanceAddedSignal("RoomCeiling"):Connect(roofsChanged)
CollectionService:GetInstanceRemovedSignal("RoomCeiling"):Connect(roofsChanged)
local function underRoof(p: Vector3): boolean
	return workspace:Raycast(p, Vector3.new(0, 14, 0), roofRay) ~= nil
end

local rainSound
RunService.RenderStepped:Connect(function()
	local now = os.clock()
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local center = root and root.Position or cam.CFrame.Position
	local cpos = cam.CFrame.Position
	local under = cpos.Y < Ocean.SurfaceAt(cpos)
	local indoors = (root ~= nil and underRoof(root.Position)) or underRoof(cpos)
	-- déšť: globální počasí, v tornádu, bouři a pásech hurikánu silnější
	local iw, im = IslandMoods.At(center)   -- an island's own drizzle (Sporehold's swamp): local only, the weather stays global
	local r = math.max(weather:GetAttribute("Rain") or 0, Ocean.GetRain(center.X, center.Z), im and iw * im.Rain or 0)
	local wind = Ocean.GetWindAt(center)

	-- náklon deště po větru
	local fall = Vector3.new(wind.X * RAIN_WIND, -RAIN_SPEED, wind.Z * RAIN_WIND)
	local up = -fall.Unit
	local axis = Vector3.yAxis:Cross(up)
	local rot = axis.Magnitude > 1e-4 and CFrame.fromAxisAngle(axis.Unit, math.acos(math.clamp(Vector3.yAxis:Dot(up), -1, 1))) or CFrame.identity
	local lead = RAIN_HEIGHT / RAIN_SPEED
	local topY = math.max(center.Y, Ocean.WATER_LEVEL) + RAIN_HEIGHT

	-- dlaždice kolem postavy (pevné ve světě)
	local tx, tz = math.floor(center.X / TILE + 0.5), math.floor(center.Z / TILE + 0.5)
	if r > 0.01 then
		for i = -TILE_RADIUS, TILE_RADIUS do
			for j = -TILE_RADIUS, TILE_RADIUS do
				local k = (tx + i) .. "_" .. (tz + j)
				local tile = tiles[k]
				if not tile then
					tile = table.remove(pool) or newTile()
					tiles[k] = tile
				end
				tile.lastUsed = now
				local wx, wz = (tx + i) * TILE, (tz + j) * TILE
				tile.box.CFrame = CFrame.new(wx - wind.X * RAIN_WIND * lead, topY, wz - wind.Z * RAIN_WIND * lead) * rot
				tile.sbox.CFrame = CFrame.new(wx, Ocean.WATER_LEVEL + 0.3, wz)
				tile.rain.Rate = (under or indoors) and 0 or RAIN_TILE_RATE * r * FxQ.Scale()
				tile.splash.Rate = (under or indoors) and 0 or SPLASH_TILE_RATE * r * FxQ.Scale()
			end
		end
	end
	-- dlaždice mimo okruh: vypnout, po chvíli vrátit do zásobníku
	for k, tile in pairs(tiles) do
		if tile.lastUsed < now then
			tile.rain.Rate, tile.splash.Rate = 0, 0
			if now - tile.lastUsed > 1.2 then
				tiles[k] = nil
				table.insert(pool, tile)
			end
		end
	end

	-- zvuk deště
	local rs = sounds:FindFirstChild("Rain")
	if rs and rs.SoundId ~= "" then
		if r > 0.05 and not rainSound then
			rainSound = rs:Clone(); rainSound.Parent = workspace; rainSound:Play()
		end
		if rainSound then
			rainSound.Volume = r * (under and 0.15 or indoors and 0.22 or 0.5)
			if r <= 0.05 then rainSound:Destroy(); rainSound = nil end
		end
	end
end)
