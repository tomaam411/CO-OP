--!strict
-- Campfires: the islands' fire rings burn for real (2026-11-21, user: "make fireplaces actually realistic, so there's
-- fire and it produces its own light"; then "make the fireplace like in the second image": blocky, glowing square
-- flames tumbling up out of the logs, square sparks drifting high, no smoke column).
-- The fires are the ones Hangout.server found (workspace.Hangout.Fire_n, Base attribute = the fire's ground point).
-- Per fire: three chunky crossed logs, square flames (a core and tumbling tongues, yellow to orange), square embers and
-- flickering warm light that burns day and night.
-- THE LIGHT (2026-12-29, the user: "make the campfire emit actual like global light as in real life"; the log seats threw
-- hard black wedges). It stood down in the logs, lower than the seats, so every seat's shadow ran on for ever, and it
-- ended after 18 studs. Now two lights: the flames (above the seats' tops, so shadows are short; it sways, so they dance)
-- and the glow the fire throws back off everything round it (high, wide, dim), which fills those shadows. Both cast
-- shadows, or they would shine through the house walls. Three weak short lights round the ring are the ground's bounce. The old lantern light 3 studs above the ring (switched off at
-- dawn by DayNightCycle) is destroyed locally. Only fires within RANGE studs burn, to keep the emitters few.
local RunService = game:GetService("RunService")
local camera = workspace.CurrentCamera
local islands = workspace:WaitForChild("World"):WaitForChild("Islands")
local hangout = workspace:WaitForChild("Hangout")

local RANGE = 260
local FIRE = Color3.fromRGB(255, 150, 60)
local FLAME_Y, FLAME_RANGE, FLAME = 3.6, 32, 1.7   -- studs over the ground, reach, brightness
local GLOW_Y, GLOW_RANGE, GLOW = 10, 60, 0.5
local BOUNCE_R, BOUNCE_RANGE, BOUNCE = 11, 13, 0.4   -- lit ground beyond the seats lights their backs, which were pure black
local SQUARE = "rbxassetid://101017797370234"   -- plain white square (decal 94165035610411)
local CRACKLE = "rbxassetid://131047015635480"  -- "Fire Crackle Ambient" (verified creator, free)

local function kp(t: number, v: number): NumberSequenceKeypoint
	return NumberSequenceKeypoint.new(t, v)
end
local function cs(...: { any }): ColorSequence
	local keys = {}
	for _, k in { ... } do table.insert(keys, ColorSequenceKeypoint.new(k[1], k[2])) end
	return ColorSequence.new(keys)
end

type Fire = { base: Vector3, part: Part, flame: PointLight, glow: PointLight, bounce: { PointLight }, emitters: { ParticleEmitter }, crackle: Sound, on: boolean, seed: number }
local fires: { Fire } = {}
local seen: { [Instance]: boolean } = {}
local folder = Instance.new("Folder")
folder.Name = "Campfires"
folder.Parent = workspace

local function emitter(p: Part, name: string, props: { [string]: any }): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Name = name
	e.Texture = SQUARE
	e.Rotation = NumberRange.new(0, 360)
	e.LightInfluence = 0
	for k, v in props do (e :: any)[k] = v end
	e.Parent = p
	return e
end

local function build(base: Vector3): Fire
	local p = Instance.new("Part")
	p.Name = "Fire"
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
	p.Transparency = 1
	p.Size = Vector3.new(1.3, 0.3, 1.3)
	p.CFrame = CFrame.new(base + Vector3.new(0, 0.8, 0))
	p.Parent = folder

	-- three chunky logs crossed in the ring, their ends resting on each other (the mesh's thin tipi stays inside)
	for i = 0, 2 do
		local a = i * math.pi * 2 / 3 + 0.3
		local log = Instance.new("Part")
		log.Name = "Log"
		log.Anchored, log.CanCollide, log.CanQuery, log.CanTouch = true, false, false, false   -- the ring's collider blocks
		log.Material = Enum.Material.SmoothPlastic
		log.Color = i == 1 and Color3.fromRGB(104, 62, 38) or Color3.fromRGB(122, 74, 44)
		log.Size = Vector3.new(0.6, 0.55, 2.9)
		log.CFrame = CFrame.new(base + Vector3.new(0, 0.42, 0)) * CFrame.Angles(0, a, 0) * CFrame.new(0, 0, 0.55) * CFrame.Angles(math.rad(14), 0, 0)
		log.Parent = p
	end

	-- flat colour, barely any LightEmission: additive squares over a bright scene blew out to a white blob (2026-11-21)
	-- the heart of the fire: big squares that sit low in the logs and barely rise
	local core = emitter(p, "Core", {
		Shape = Enum.ParticleEmitterShape.Box, Rate = 7, Lifetime = NumberRange.new(0.35, 0.6), Speed = NumberRange.new(0.6, 1.4),
		SpreadAngle = Vector2.new(6, 6), RotSpeed = NumberRange.new(-40, 40),
		Size = NumberSequence.new({ kp(0, 1.2), kp(0.5, 1.1), kp(1, 0.5) }),
		Transparency = NumberSequence.new({ kp(0, 0.12), kp(0.7, 0.25), kp(1, 1) }),
		Color = cs({ 0, Color3.fromRGB(255, 226, 92) }, { 1, Color3.fromRGB(255, 170, 40) }), LightEmission = 0.25,
	})
	-- tongues: squares that tumble up, shrink and turn orange
	local flames = emitter(p, "Flames", {
		Shape = Enum.ParticleEmitterShape.Box, Rate = 16, Lifetime = NumberRange.new(0.55, 0.95), Speed = NumberRange.new(2.4, 4.2),
		SpreadAngle = Vector2.new(9, 9), Acceleration = Vector3.new(0, 1.5, 0), Drag = 1.2, RotSpeed = NumberRange.new(-120, 120),
		Size = NumberSequence.new({ kp(0, 0.95), kp(0.3, 0.85), kp(1, 0.1) }),
		Transparency = NumberSequence.new({ kp(0, 0.08), kp(0.75, 0.22), kp(1, 1) }),
		Color = cs({ 0, Color3.fromRGB(255, 214, 70) }, { 0.5, Color3.fromRGB(255, 150, 34) }, { 1, Color3.fromRGB(226, 80, 22) }),
		LightEmission = 0.2,
	})
	-- sparks: small squares that drift high and wink out
	local embers = emitter(p, "Embers", {
		Rate = 4, Lifetime = NumberRange.new(1.6, 2.8), Speed = NumberRange.new(3, 5), SpreadAngle = Vector2.new(22, 22),
		Acceleration = Vector3.new(0, 0.6, 0), Drag = 0.7, RotSpeed = NumberRange.new(-180, 180),
		Size = NumberSequence.new({ kp(0, 0.28), kp(1, 0.1) }),
		Transparency = NumberSequence.new({ kp(0, 0), kp(0.8, 0.15), kp(1, 1) }),
		Color = cs({ 0, Color3.fromRGB(255, 190, 70) }, { 1, Color3.fromRGB(255, 110, 30) }), LightEmission = 0.5,
	})

	local function light(name: string, x: number, y: number, z: number, range: number, color: Color3): PointLight
		local at = Instance.new("Attachment")
		at.Name = name
		at.Position = Vector3.new(x, base.Y + y - p.Position.Y, z)
		at.Parent = p
		local l = Instance.new("PointLight")
		l.Color, l.Range, l.Shadows = color, range, true
		l.Parent = at
		return l
	end
	local flame = light("Flame", 0, FLAME_Y, 0, FLAME_RANGE, FIRE)
	local glow = light("Glow", 0, GLOW_Y, 0, GLOW_RANGE, Color3.fromRGB(255, 160, 84))   -- bounced light is paler
	local bounce = {}
	for i = 0, 2 do
		local a = i * math.pi * 2 / 3
		bounce[i + 1] = light("Bounce", math.cos(a) * BOUNCE_R, 1.5, math.sin(a) * BOUNCE_R, BOUNCE_RANGE, FIRE)
		bounce[i + 1].Shadows = false   -- too short to reach a house
	end

	-- the crackle (2026-11-21 brief: "crackling fire sounds"): heard from about 40 studs, loudest at the logs
	local crackle = Instance.new("Sound")
	crackle.SoundId, crackle.Looped, crackle.Volume = CRACKLE, true, 0.6
	crackle.RollOffMode, crackle.RollOffMinDistance, crackle.RollOffMaxDistance = Enum.RollOffMode.InverseTapered, 6, 42
	local amb = game:GetService("SoundService"):FindFirstChild("Ambience")
	if amb and amb:IsA("SoundGroup") then crackle.SoundGroup = amb end   -- muffled under water like the other ambience
	crackle.Parent = p
	crackle:Play()

	return { base = base, part = p, flame = flame, glow = glow, bounce = bounce, emitters = { core, flames, embers }, crackle = crackle, on = true, seed = math.random() * 100 }
end

local function setOn(f: Fire, on: boolean)
	if f.on == on then return end
	f.on = on
	f.flame.Enabled, f.glow.Enabled = on, on
	for _, l in f.bounce do l.Enabled = on end
	for _, e in f.emitters do e.Enabled = on end
	if on then f.crackle:Resume() else f.crackle:Pause() end
end

local function add(fire: Instance)
	local base = fire:GetAttribute("Base")
	if seen[fire] or typeof(base) ~= "Vector3" then return end
	seen[fire] = true
	for _, m in islands:GetChildren() do   -- the old lantern light above the ring (local only): the fire lights itself now
		local lights = m:FindFirstChild("Lights")
		for _, a in lights and lights:GetChildren() or {} do
			if a:IsA("Attachment") and (a.WorldPosition - (base + Vector3.new(0, 3, 0))).Magnitude < 0.6 then a:Destroy() end
		end
	end
	table.insert(fires, build(base))
end
hangout.ChildAdded:Connect(add)
for _, f in hangout:GetChildren() do add(f) end
-- the place streams: a far island's lantern attachments arrive later; any that sits over a fire goes out then too
islands.DescendantAdded:Connect(function(d)
	if not d:IsA("Attachment") or not d.Parent or d.Parent.Name ~= "Lights" then return end
	for _, f in fires do
		if (d.WorldPosition - (f.base + Vector3.new(0, 3, 0))).Magnitude < 0.6 then
			task.defer(function() d:Destroy() end)
			return
		end
	end
end)

RunService.RenderStepped:Connect(function()
	local cp = camera.CFrame.Position
	local t = os.clock()
	for _, f in fires do
		local near = (f.base - cp).Magnitude < RANGE
		setOn(f, near)
		if near then
			-- flicker: two noises, quick and slow, so it never pulses evenly
			local k = 0.78 + 0.16 * math.noise(t * 7, f.seed) + 0.1 * math.noise(t * 1.6, f.seed + 9)
			f.flame.Brightness = FLAME * k
			f.glow.Brightness = GLOW * (0.6 + 0.4 * k)   -- the wide glow breathes less than the flames
			for _, l in f.bounce do l.Brightness = BOUNCE * k end
			local at = f.flame.Parent :: Attachment
			at.Position = Vector3.new(0.35 * math.noise(t * 2.2, f.seed + 20), at.Position.Y, 0.35 * math.noise(t * 2.2, f.seed + 40))
		end
	end
end)
