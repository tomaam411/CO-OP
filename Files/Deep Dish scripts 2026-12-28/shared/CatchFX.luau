--!strict
-- CatchFX (2026-11-21, the user: "make some small particles and a sound effect when you catch a fish, make it unique and
-- addicting, every rarity should be unique, also rework the gui when you catch a fish make it more simple").
-- Client only. Everything fires at one moment: the caught fish reaching the rod tip (FishingClient, Land + LandLift).
--   CatchFX.Burst(pos, rarity)          small square particles in the low-poly style, one recipe per rarity (BURST),
--                                       plus for Rare and up a ring that opens toward the camera, and from Legendary a
--                                       short flash of light. Every player's catch is seen by everyone.
--   CatchFX.Jingle(rarity, at?)         the rarity's own piece from the synthesized jingle file (assets/audio/
--                                       catch_jingles_gen.py -> asset JINGLES, one piece every SLOT s, PlaybackRegion).
--                                       at = nil: your own catch, flat 2D; a position: someone else's, quieter, 3D.
--   (a rod's own cast, catch and passive effects: RodFX, since 2026-12-02)
--   CatchFX.Card(info)                  the catch line (2026-11-26 d): one line under the middle of the screen,
--                                       "Caught a <Rarity> <Name>, <kg>  bag/max" plus at most one note
--                                       (bag full > new species > record > gear unlocked > secret spot).
-- Secret / Divine keep SpecialCatch's banner (no card); they still get their burst and jingle here.
local RS = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")

local Rarity = require(RS:WaitForChild("Rarity")) :: any
local FxQ = require(RS:WaitForChild("FxQuality")) :: any
local Sfx = require(RS:WaitForChild("Sfx")) :: any
local CamFX = require(RS:WaitForChild("CamFX")) :: any
local UI = require(RS:WaitForChild("UITheme")) :: any
local C = UI.Color

local M = {}

-- ================================================================ sound
local JINGLES = "rbxassetid://123825183077362"   -- group audio "Abyss Catch Jingles" (catch_jingles_gen.py)
local SLOT = 4.0
-- each piece's length in seconds, as the generator printed it
local LEN = { Common = 0.95, Uncommon = 1.05, Rare = 1.5, Epic = 1.9, Legendary = 2.4, Mythical = 2.9, Unique = 2.9, Secret = 3.2,
	Divine = 3.6 }
local VOL = { Common = 0.45, Uncommon = 0.5, Rare = 0.55, Epic = 0.6, Legendary = 0.66, Mythical = 0.68, Unique = 0.7, Secret = 0.7,
	Divine = 0.75 }

local function tierName(rarity: string?): string
	local name = Rarity.Get(rarity).Name
	return LEN[name] and name or "Common"
end

-- Landing accents from the game's feel sheet. Appraisals keep the solo jingle.
type Accent = { delay: number, clip: string, speed: number, gain: number }
local ACCENTS: {[string]: {Accent}} = {
	Common = {{delay = 0, clip = "Plip", speed = 1.24, gain = 0.18}},
	Uncommon = {
		{delay = 0, clip = "FishPlip", speed = 0.96, gain = 0.22},
		{delay = 0.16, clip = "Plip", speed = 1.44, gain = 0.16},
	},
	Rare = {{delay = 0.42, clip = "Common", speed = 1.5, gain = 0.2}},
	Epic = {
		{delay = 0, clip = "Flutter", speed = 1.15, gain = 0.23},
		{delay = 0.19, clip = "Rise", speed = 1.12, gain = 0.2},
	},
	Legendary = {
		{delay = 0.24, clip = "Coin1", speed = 1, gain = 0.21},
		{delay = 0.36, clip = "Coin2", speed = 1.12, gain = 0.2},
		{delay = 0.48, clip = "Coin3", speed = 1.25, gain = 0.19},
	},
	Mythical = {{delay = 0.14, clip = "WhaleCall", speed = 1.14, gain = 0.16}},
	Unique = {
		{delay = 0, clip = "Clack", speed = 0.82, gain = 0.27},
		{delay = 0.45, clip = "Slam", speed = 0.92, gain = 0.24},
	},
	Secret = {
		{delay = 0, clip = "DeepGroan", speed = 0.95, gain = 0.18},
		{delay = 1.1, clip = "FishPlip", speed = 0.6, gain = 0.14},
	},
	Divine = {
		{delay = 0, clip = "StarWhistle", speed = 1.2, gain = 0.16},
		{delay = 1.55, clip = "Rare", speed = 1, gain = 0.18},
	},
}

local function makeJingle(name: string): Sound
	local slot = table.find(Rarity.Order, name) or 1
	local s = Instance.new("Sound")
	s.SoundId = JINGLES
	s.PlaybackRegionsEnabled = true
	s.PlaybackRegion = NumberRange.new((slot - 1) * SLOT, (slot - 1) * SLOT + LEN[name])
	return s
end

if game:GetService("RunService"):IsClient() then
	task.spawn(function()
		local sound = makeJingle("Common")
		pcall(function() game:GetService("ContentProvider"):PreloadAsync({sound}) end)
		sound:Destroy()
	end)
end

function M.Jingle(rarity: string?, at: Vector3?, landing: boolean?)
	local name = tierName(rarity)
	local parent: Instance = SoundService
	if at then   -- someone else's catch: from where it happened
		local camera = workspace.CurrentCamera
		if camera and (camera.CFrame.Position - at).Magnitude > 90 then return end
		local p = Instance.new("Part")
		p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.Transparency, p.Size = true, false, false, false, 1, Vector3.one * 0.2
		p.CFrame = CFrame.new(at)
		p.Parent = workspace
		parent = p
	end
	local lifetime = 0
	local function play(s: Sound, clip: string, delaySec: number, speed: number, gain: number)
		s.Name = "Catch_" .. name .. "_" .. clip
		s.SoundGroup = SoundService:FindFirstChild("SFX") :: SoundGroup?
		s.Volume = gain * (at and 0.55 or 1)
		s.PlaybackSpeed = speed
		if at then
			s.RollOffMode, s.RollOffMinDistance, s.RollOffMaxDistance = Enum.RollOffMode.InverseTapered, 10, 90
		end
		s.Parent = parent
		local ttl = delaySec + (s.PlaybackRegion.Max - s.PlaybackRegion.Min) / speed + 1
		lifetime = math.max(lifetime, ttl)
		if not at then Debris:AddItem(s, ttl) end
		if delaySec == 0 then s:Play() else
			task.delay(delaySec, function() if s.Parent then s:Play() end end)
		end
	end
	play(makeJingle(name), name, 0, 1, VOL[name])
	if landing then
		for _, a in ACCENTS[name] do
			play(if LEN[a.clip] then makeJingle(a.clip) else Sfx.Make(a.clip), a.clip, a.delay, a.speed, a.gain)
		end
	end
	if at then Debris:AddItem(parent, lifetime) end
end

-- ================================================================ particles
local SQUARE = "rbxassetid://101017797370234"   -- the plain white square the campfires use (low-poly sparks)
local RING = (RS:FindFirstChild("OceanAssets") and RS.OceanAssets:FindFirstChild("TextureIds")
	and RS.OceanAssets.TextureIds:GetAttribute("RippleRing")) :: string?
local W = Color3.new(1, 1, 1)
local function seq(...): NumberSequence
	local a = { ... }
	local kps = {}
	for i = 1, #a, 2 do table.insert(kps, NumberSequenceKeypoint.new(a[i], a[i + 1])) end
	return NumberSequence.new(kps)
end
local FLICKER = seq(0, 0, 0.2, 0.6, 0.35, 0, 0.55, 0.7, 0.7, 0.1, 1, 1)   -- a twinkle: on, off, on, gone
local FADE = seq(0, 0, 0.7, 0.1, 1, 1)

-- one layer of a burst: an emitter, emitted once. Fields: n, col (Color3 or {c0, c1}), size {s0, s1}, speed {lo, hi},
-- life {lo, hi}, acc, drag, up (EmissionDirection Top with `spread` degrees) or a full sphere, light, rot (spin),
-- squash, trans, shell (spawn on a sphere of this radius moving inward), delay
type Layer = { [string]: any }
-- P3 (2026-12-06): emitters and holder parts come back to small pools when a burst ends (no garbage after big moments)
local pePool: { ParticleEmitter } = {}
local holderPool: { BasePart } = {}
local function emit(holder: BasePart, L: Layer)
	local pe = table.remove(pePool) or Instance.new("ParticleEmitter")
	pe.Texture = L.tex or SQUARE
	pe.Orientation = L.orient or Enum.ParticleOrientation.FacingCamera
	pe.Enabled = false
	local c = L.col
	pe.Color = typeof(c) == "Color3" and ColorSequence.new(c) or ColorSequence.new(c[1], c[2])
	pe.Size = seq(0, L.size[1], 1, L.size[2])
	pe.Speed = NumberRange.new(L.speed[1], L.speed[2])
	pe.Lifetime = NumberRange.new(L.life[1], L.life[2])
	pe.Acceleration = L.acc or Vector3.zero
	pe.Drag = L.drag or 2
	pe.Transparency = L.trans or FADE
	pe.LightEmission = L.light or 0.6
	pe.LightInfluence = 0.15
	pe.Rotation = L.orient and NumberRange.new(0) or NumberRange.new(0, 360)   -- (a streak stays along its flight)
	local r = L.rot or 220
	pe.RotSpeed = NumberRange.new(-r, r)
	pe.ZOffset = 0.6
	pe.Squash = L.squash and seq(0, L.squash, 1, L.squash) or NumberSequence.new(0)
	if L.up then
		pe.EmissionDirection = Enum.NormalId.Top
		pe.SpreadAngle = Vector2.new(L.spread or 40, L.spread or 40)
		pe.Shape = Enum.ParticleEmitterShape.Box
		pe.ShapeStyle, pe.ShapeInOut = Enum.ParticleEmitterShapeStyle.Volume, Enum.ParticleEmitterShapeInOut.Outward   -- (a pooled one)
	else
		pe.SpreadAngle = Vector2.new(180, 180)
		pe.Shape = Enum.ParticleEmitterShape.Sphere
		pe.ShapeStyle = L.shell and Enum.ParticleEmitterShapeStyle.Surface or Enum.ParticleEmitterShapeStyle.Volume
		pe.ShapeInOut = L.shell and Enum.ParticleEmitterShapeInOut.Inward or Enum.ParticleEmitterShapeInOut.Outward
	end
	pe.Parent = holder
	local n = math.max(1, math.floor(L.n * FxQ.Scale() + 0.5))   -- the Effects quality setting (P1)
	if L.delay then
		task.delay(L.delay, function() if pe.Parent then pe:Emit(n) end end)
	else
		pe:Emit(n)
	end
end

-- a ring that opens toward the camera (a billboard of the sea's ripple ring), in the tier colour
local function ringAt(holder: BasePart, col: Color3, s1: number, life: number, delay: number?)
	if not RING then return end
	local bb = Instance.new("BillboardGui")
	bb.Size = UDim2.fromScale(0.2, 0.2)
	bb.LightInfluence = 0
	bb.Adornee = holder
	bb.Parent = holder
	local img = Instance.new("ImageLabel")
	img.BackgroundTransparency = 1
	img.Image = RING
	img.ImageColor3 = col
	img.Size = UDim2.fromScale(1, 1)
	img.ImageTransparency = 1
	img.Parent = bb
	task.delay(delay or 0, function()
		if not bb.Parent then return end
		img.ImageTransparency = 0.05
		local ti = TweenInfo.new(life, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
		TweenService:Create(bb, ti, { Size = UDim2.fromScale(s1, s1) }):Play()
		TweenService:Create(img, TweenInfo.new(life, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { ImageTransparency = 1 }):Play()
	end)
end

-- a short flash of light (kept small: at 2x this the pink / red ones tinted the whole scene, video check 2026-11-21)
local function flash(holder: BasePart, col: Color3, range: number, peak: number, life: number)
	local l = Instance.new("PointLight")
	l.Color, l.Range, l.Brightness, l.Shadows = col, range, peak, false
	l.Parent = holder
	TweenService:Create(l, TweenInfo.new(life, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Brightness = 0 }):Play()
end

local function tint(c: Color3, k: number): Color3   -- toward white
	return c:Lerp(W, k)
end

-- V2: the top tiers' shared build. A white core that flares and shrinks; 36 thin stretched streaks thrown out in 3D
-- (white into the tier colour); dark flecks between them for contrast; two kit rings tilted on different axes that turn
-- while they fade. `delay` holds it back (Secret's pull-in comes first). No starburst sprite: streaks and squares only.
local Tex = require(RS:WaitForChild("RodFX"):WaitForChild("Textures")) :: any
local topBurst: (BasePart, Color3, Color3, number) -> ()
local function ringPart(h: BasePart, r: number, col: Color3, tilt: CFrame, spin: CFrame, life: number, delay: number)
	local p = Instance.new("Part")
	p.Name = "TiltRing"
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow, p.Transparency = true, false, false, false, false, 1
	p.Size = Vector3.new(0.2, 0.05, 0.2)
	p.CFrame = h.CFrame * tilt
	local decals = {}
	for _, face in { Enum.NormalId.Top, Enum.NormalId.Bottom } do
		local d = Instance.new("Decal")
		d.Texture, d.Face, d.Color3, d.Transparency = "rbxassetid://" .. Tex.KitRing, face, col, 1
		d.Parent = p
		table.insert(decals, d)
	end
	p.Parent = h
	task.delay(delay, function()
		if not p.Parent then return end
		for _, d in decals do
			d.Transparency = 0.05
			TweenService:Create(d, TweenInfo.new(life, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Transparency = 1 }):Play()
		end
		TweenService:Create(p, TweenInfo.new(life * 0.45, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Size = Vector3.new(r * 2, 0.05, r * 2) }):Play()
		TweenService:Create(p, TweenInfo.new(life, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), { CFrame = h.CFrame * tilt * spin }):Play()
	end)
end
topBurst = function(h: BasePart, c: Color3, dark: Color3, delay: number)
	local d = if delay > 0 then delay else nil
	emit(h, { n = 1, tex = "rbxassetid://" .. Tex.KitDot, col = W, size = { 3.2, 0 }, speed = { 0, 0 }, life = { 0.4, 0.4 }, light = 1,
		trans = seq(0, 0, 1, 0.3), delay = d })
	emit(h, { n = 36, tex = "rbxassetid://" .. Tex.KitStreak, orient = Enum.ParticleOrientation.VelocityParallel, col = { W, c },
		size = { 0.32, 0.06 }, squash = -1.6, speed = { 14, 22 }, life = { 0.45, 0.8 }, drag = 5, light = 1, rot = 0, delay = d })
	emit(h, { n = 14, col = dark, size = { 0.13, 0.04 }, speed = { 7, 11 }, life = { 0.6, 0.9 }, drag = 4, light = 0, delay = d })
	ringPart(h, 4.5, c, CFrame.Angles(math.rad(28), 0, math.rad(12)), CFrame.Angles(0, math.pi * 0.8, 0), 1.1, delay)
	ringPart(h, 3.2, W, CFrame.Angles(math.rad(-20), 0, math.rad(-34)), CFrame.Angles(math.pi * 0.5, 0, 0), 1.0, delay + 0.08)
end

-- one recipe per tier; every tier adds something the one below does not have
local BURST: { [string]: (BasePart, Color3) -> () } = {
	-- a little splash: droplets thrown up that fall back
	Common = function(h, c)
		emit(h, { n = 9, col = Color3.fromRGB(205, 228, 236), size = { 0.16, 0 }, speed = { 6, 9 }, life = { 0.45, 0.7 }, up = true, spread = 50,
			acc = Vector3.new(0, -22, 0), light = 0.2, drag = 0.5 })
		emit(h, { n = 3, col = W, size = { 0.1, 0 }, speed = { 1, 2 }, life = { 0.4, 0.6 }, trans = FLICKER, light = 1 })
	end,
	-- the splash, and leaf-green flecks that spin up and drift down
	Uncommon = function(h, c)
		emit(h, { n = 8, col = Color3.fromRGB(205, 228, 236), size = { 0.15, 0 }, speed = { 6, 8 }, life = { 0.45, 0.65 }, up = true, spread = 50,
			acc = Vector3.new(0, -22, 0), light = 0.2, drag = 0.5 })
		emit(h, { n = 9, col = { c, tint(c, 0.4) }, size = { 0.15, 0.05 }, speed = { 4, 7 }, life = { 0.8, 1.1 }, acc = Vector3.new(0, -6, 0),
			drag = 3, rot = 420 })
	end,
	-- a burst of blue squares that stops dead, twinkles, and a ring
	Rare = function(h, c)
		emit(h, { n = 14, col = { tint(c, 0.3), c }, size = { 0.17, 0 }, speed = { 8, 11 }, life = { 0.6, 0.9 }, drag = 5 })
		emit(h, { n = 6, col = W, size = { 0.13, 0.05 }, speed = { 1, 2.5 }, life = { 0.8, 1.2 }, trans = FLICKER, light = 1 })
		ringAt(h, c, 5, 0.45)
	end,
	-- a purple spiral rising off the fish, lilac twinkles round it, a ring
	Epic = function(h, c)
		emit(h, { n = 18, col = { tint(c, 0.25), c }, size = { 0.16, 0.05 }, speed = { 5, 8 }, life = { 0.9, 1.3 }, up = true, spread = 35,
			acc = Vector3.new(0, 2, 0), rot = 520, drag = 2.5 })
		emit(h, { n = 10, col = tint(c, 0.6), size = { 0.13, 0.04 }, speed = { 2, 4 }, life = { 0.9, 1.4 }, trans = FLICKER, light = 1 })
		ringAt(h, c, 6, 0.5)
	end,
	-- gold: a hard burst, coins tumbling down, gold twinkles, a ring and a warm flash
	Legendary = function(h, c)
		emit(h, { n = 20, col = { tint(c, 0.4), c }, size = { 0.18, 0 }, speed = { 9, 13 }, life = { 0.6, 0.9 }, drag = 5, light = 0.8 })
		emit(h, { n = 10, col = c, size = { 0.22, 0.18 }, speed = { 5, 8 }, life = { 1.0, 1.4 }, up = true, spread = 60,
			acc = Vector3.new(0, -20, 0), rot = 700, squash = -0.5, drag = 0.5, light = 0.5 })
		emit(h, { n = 12, col = tint(c, 0.7), size = { 0.13, 0.04 }, speed = { 2, 5 }, life = { 1.0, 1.6 }, trans = FLICKER, light = 1 })
		ringAt(h, c, 8, 0.55)
		flash(h, c, 9, 2.2, 0.45)
	end,
	-- pink petals floating down slowly, sparkles rising, a ring, a soft flash
	Mythical = function(h, c)
		emit(h, { n = 18, col = { tint(c, 0.35), c }, size = { 0.2, 0.12 }, speed = { 3, 6 }, life = { 1.5, 2.1 }, drag = 1.6,
			acc = Vector3.new(0, -3, 0), rot = 160, light = 0.5 })
		emit(h, { n = 14, col = tint(c, 0.6), size = { 0.12, 0.03 }, speed = { 2, 4 }, life = { 1.0, 1.6 }, acc = Vector3.new(0, 3, 0),
			trans = FLICKER, light = 1 })
		ringAt(h, c, 8, 0.6)
		ringAt(h, tint(c, 0.5), 5, 0.5, 0.15)
		flash(h, c, 8, 1.4, 0.6)
	end,
	-- red embers flying up and flickering, a shockwave of squares that stops dead, two rings, a hard flash
	Unique = function(h, c)
		emit(h, { n = 24, col = { Color3.fromRGB(255, 190, 90), c }, size = { 0.14, 0 }, speed = { 8, 12 }, life = { 0.8, 1.4 }, up = true,
			spread = 45, acc = Vector3.new(0, 4, 0), trans = FLICKER, light = 1, drag = 2 })
		emit(h, { n = 20, col = c, size = { 0.15, 0.05 }, speed = { 15, 19 }, life = { 0.5, 0.7 }, drag = 9, light = 0.7 })
		ringAt(h, c, 10, 0.5)
		ringAt(h, Color3.fromRGB(255, 190, 90), 6, 0.45, 0.12)
		flash(h, c, 10, 2.4, 0.5)
	end,
	-- V2 (2026-12-06, the blue-orb reference): violet motes pulled IN from all round, then the core flares white and 36
	-- thin streaks fly out in 3D with dark flecks between them, a tilted ring pair turning on two axes, a dim light
	Secret = function(h, c)
		local shell = h:Clone()   -- the pull-in starts on a sphere 7 studs wide (the shape is the holder part's size)
		shell.Size = Vector3.one * 7
		shell.Parent = h
		emit(shell, { n = 22, col = { tint(c, 0.3), c }, size = { 0.08, 0.16 }, speed = { 6, 8 }, life = { 0.55, 0.6 }, shell = true, light = 1,
			drag = 0 })
		topBurst(h, c, Color3.fromRGB(26, 8, 44), 0.55)
		flash(h, c, 8, 1.5, 1.0)
	end,
	-- V2: the same build in celestial cyan, faster and brighter, with motes drifting up after it and a bright flash
	Divine = function(h, c)
		topBurst(h, c, Color3.fromRGB(8, 30, 40), 0)
		emit(h, { n = 12, col = tint(c, 0.5), size = { 0.1, 0.03 }, speed = { 0.5, 1.5 }, life = { 1.8, 2.6 }, acc = Vector3.new(0, 2.5, 0),
			light = 1, delay = 0.3 })
		flash(h, W, 11, 2.6, 0.8)
	end,
}

-- the unseen part a burst's emitters, ring and light sit on; gone after `life` seconds
local function release(h: BasePart)
	for _, c in h:GetChildren() do
		if c:IsA("ParticleEmitter") and #pePool < 48 then
			c:Clear()
			c.Parent = nil
			table.insert(pePool, c)
		else
			c:Destroy()
		end
	end
	if #holderPool < 8 then
		h.Parent = nil
		table.insert(holderPool, h)
	else
		h:Destroy()
	end
end
local function holderAt(pos: Vector3, life: number): BasePart
	local h = table.remove(holderPool)
	if not h then
		h = Instance.new("Part")
		h.Name = "CatchBurst"
		h.Anchored, h.CanCollide, h.CanQuery, h.CanTouch, h.CastShadow, h.Transparency = true, false, false, false, false, 1
	end
	local hp = h :: BasePart
	hp.Size = Vector3.one * 0.6
	hp.CFrame = CFrame.new(pos)
	hp.Parent = workspace
	task.delay(life, release, hp)
	return hp
end

function M.Burst(pos: Vector3, rarity: string?)
	local name = tierName(rarity)
	BURST[name](holderAt(pos, 4), Rarity.Get(name).Color)
end

-- ================================================================ the tier ladder (2026-12-06, vault "Game Feel Overhaul Plan" F8)
-- What each tier adds on top of the one below (G3: a ladder, not louder copies). The jingle lengths are LEN above; the
-- bursts are BURST. Here: taps = haptic taps for the catcher; light = a warm light on the catcher's character (a world
-- light, never a screen flash; seen by everyone near); fov = the catcher's FOV punch in degrees. Mythical and up also get
-- the server-wide notice (R2, server); only Secret / Divine may dim the world (SpecialCatch).
M.Ladder = {
	Common = { taps = 1 },
	Uncommon = { taps = 1 },
	Rare = { taps = 2 },
	Epic = { taps = 2 },
	Legendary = { taps = 3, light = 1, fov = 3 },
	Mythical = { taps = 3, light = 1.15, fov = 3 },
	Unique = { taps = 3, light = 1.15, fov = 3 },
	Secret = { taps = 3, light = 1.3, fov = 4 },
	Divine = { taps = 3, light = 1.4, fov = 4 },
} :: { [string]: { taps: number, light: number?, fov: number? } }
local WARM = Color3.fromRGB(255, 206, 140)

-- the catch moment's extra layers: the wet slap of the fish leaving the water (pitch by its length), the catcher's taps
-- and FOV punch, and the tier's warm light on the character. len = the fish's length in studs (nil = average).
function M.Moment(rarity: string?, pos: Vector3, char: Model?, own: boolean, len: number?)
	local name = tierName(rarity)
	local step = M.Ladder[name]
	local l = len or 2.5
	Sfx.Play("Slap", if own then nil else pos, (if own then 0.7 else 0.45) * math.clamp(0.7 + l * 0.08, 0.7, 1.2),
		math.clamp(1.2 - l * 0.05, 0.75, 1.1))
	if own then
		for i = 1, step.taps do
			task.delay((i - 1) * 0.13, Sfx.Buzz, if i == 1 and step.taps >= 3 then "Heavy" else "Light")
		end
		if step.fov then CamFX.Punch(step.fov, 0.08, 0.3) end
	end
	local root = char and char:FindFirstChild("HumanoidRootPart")
	-- F9: Legendary and up, your own: the camera swings round to show you with the fish (any input ends it)
	if own and root and root:IsA("BasePart") and Rarity.Get(name).Rank >= 5 then CamFX.Show(root, 15) end
	if step.light and root and (own or FxQ.Detail(pos) >= 1) then
		local light = Instance.new("PointLight")
		light.Name = "CatchGlow"
		light.Color = WARM:Lerp(Rarity.Get(name).Color, 0.35)
		light.Range, light.Brightness, light.Shadows = 16, 0, false
		light.Parent = root
		local up = TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		local down = TweenInfo.new(1.5, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, 0, false, 0.35)
		TweenService:Create(light, up, { Brightness = 2.2 * step.light }):Play()
		task.delay(0.15, function()
			if light.Parent then TweenService:Create(light, down, { Brightness = 0 }):Play() end
		end)
		Debris:AddItem(light, 2.2)
	end
end

-- ================================================================ the catch line
-- 2026-11-26 (d), the user, with a reference screenshot: "make it simple like the second image". The card is gone; one line
-- of text under the middle of the screen, white with a dark outline, the rarity in its colour:
--   Caught a Mythical Driftwood, 0.60 kg  12/40     (shortened 2026-12-28, the user: "remove unnecessary texts")
-- n/40 = fish in your bag out of FishingConfig.MaxBag (the server's "Caught" Bag). At most one note after it: bag full
-- (replaces the count, red) > new species > new record > gear unlocked > secret spot. Fades and rises in, fades out.
-- 2026-11-26 (e), the user: "also put the 2d model of the fish when you catch smt". Above the line: the fish itself, a flat
-- side-on render of its model (nose to the right, as the Bestiary) on a soft glow in the rarity's colour, no frame. It
-- swims in from the left with a springy flop, bobs, and fades with the line. One ViewportFrame, emptied when it goes.
-- 2026-11-26 (f), the user: "make the 2d of the fishes smaller and also put some vfx behind it": 128 x 72 now, with turning
-- rays, a ring that opens once and square sparkles drifting up, all in the rarity's colour and livelier for rarer fish.
local FishingConfig = require(RS:WaitForChild("FishingConfig")) :: any
local player = Players.LocalPlayer
local line: TextLabel? = nil
local lineScale: UIScale? = nil
local token = 0
local FAMILY = "rbxasset://fonts/families/SourceSansPro.json"
local Y = 0.7   -- screen height share of the line's middle
local FishBuilder = require(RS:WaitForChild("FishBuilder")) :: any
local Mutations = require(RS:WaitForChild("Mutations")) :: any       -- (2026-12-10) the catch's mutation, size and odds
local FishSizes = require(RS:WaitForChild("FishSizes")) :: any
local CatchOdds = require(RS:WaitForChild("CatchOdds")) :: any
local MutationLook = require(RS:WaitForChild("MutationLook")) :: any
local RunService = game:GetService("RunService")
local PW, PH = 128, 72     -- the fish render over the line (2026-11-26 f: smaller, the user)
local FW, FH = 190, 118    -- the effect area around it
local LIT = { Ambient = Color3.fromRGB(170, 166, 160), LightColor = Color3.new(1, 1, 1), LightDirection = Vector3.new(-0.4, -1, -0.3) }   -- as the Bestiary
local RAYS, SPARKS = 8, 20
local pic: any = nil   -- { frame, vp, cam, glows, rays, ring, ringStroke, sparks, vis }
local fish: Model? = nil
local fishConn: RBXScriptConnection? = nil
local rng = Random.new()

local function build()
	local g = UI.New("ScreenGui", player:WaitForChild("PlayerGui"), { Name = "CatchCard", ResetOnSpawn = false, DisplayOrder = 5,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
	local l = UI.New("TextLabel", g, { Name = "Line", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, Y),
		Size = UDim2.fromOffset(0, 32), AutomaticSize = Enum.AutomaticSize.X, RichText = true, Text = "", TextSize = 26,
		FontFace = Font.new(FAMILY, Enum.FontWeight.Regular), TextColor3 = C.soft,
		TextStrokeColor3 = C.well, TextStrokeTransparency = 0.35, Visible = false })
	lineScale = UI.New("UIScale", l, { Scale = 1 })
	line = l
	-- the fish and its effects sit on top of the line and move with it. Back to front: turning rays, a soft glow, a ring
	-- that opens once, the fish, square sparkles drifting up (the low-poly burst's look)
	local f = UI.New("Frame", l, { Name = "Fish", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 0, 6),
		Size = UDim2.fromOffset(FW, FH) })
	local rays = {}
	for i = 1, RAYS do
		local r = UI.New("Frame", f, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.55), Size = UDim2.fromOffset(FW * 0.95, i % 2 == 0 and 3 or 6),
			BackgroundTransparency = 1, Rotation = (i - 1) * 180 / RAYS })
		UI.New("UIGradient", r, { Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.5, 0),
			NumberSequenceKeypoint.new(1, 1) }) })
		rays[i] = r
	end
	local glows = {}
	for i, k in { { 0.95, 0.88 }, { 0.6, 0.8 } } do
		local d = UI.New("Frame", f, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.55), Size = UDim2.fromOffset(PW * k[1] * 1.2, PH * k[1] * 1.5),
			BackgroundTransparency = 1 })
		UI.New("UICorner", d, { CornerRadius = UDim.new(0.5, 0) })
		glows[i] = { frame = d, alpha = k[2] }
	end
	local ring = UI.New("Frame", f, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.55), BackgroundTransparency = 1,
		Size = UDim2.fromOffset(PH, PH) })
	UI.New("UICorner", ring, { CornerRadius = UDim.new(0.5, 0) })
	local ringStroke = UI.New("UIStroke", ring, { Thickness = 2, Transparency = 1 })
	local vp = UI.New("ViewportFrame", f, { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.55),
		Size = UDim2.fromOffset(PW, PH), ZIndex = 2, Ambient = LIT.Ambient, LightColor = LIT.LightColor, LightDirection = LIT.LightDirection })
	local cam = UI.New("Camera", vp, { FieldOfView = 30 })
	vp.CurrentCamera = cam
	local sparks = {}
	for i = 1, SPARKS do
		sparks[i] = { frame = UI.New("Frame", f, { AnchorPoint = Vector2.new(0.5, 0.5), Rotation = 45, BackgroundTransparency = 1, ZIndex = 3,
			Size = UDim2.fromOffset(5, 5) }), born = -10, life = 1, x = 0, y = 0, size = 5 }
	end
	pic = { frame = f, vp = vp, cam = cam, glows = glows, rays = rays, ring = ring, ringStroke = ringStroke, sparks = sparks,
		vis = UI.New("NumberValue", f, { Name = "Vis", Value = 0 }) }
end

local function dropFish()
	if fishConn then fishConn:Disconnect() fishConn = nil end
	if fish then fish:Destroy() fish = nil end
end

-- the fish, side on, nose to the right, framed to fit the picture; swims in from the left with a flop that settles.
-- Every frame: the rays turn (faster for rarer fish), the ring opens once, sparkles are born, rise, flash and fade (more
-- of them for rarer fish); everything is multiplied by the picture's fade (pic.vis, 0 = gone).
local function showFish(species: string?, color: Color3, rank: number, mutation: string?)
	dropFish()
	for _, g in pic.glows do g.frame.BackgroundColor3 = color end
	for _, r in pic.rays do r.BackgroundColor3 = color end
	pic.ringStroke.Color = color
	local spark = color:Lerp(Color3.new(1, 1, 1), 0.45)
	for _, s in pic.sparks do s.frame.BackgroundColor3 = spark; s.born = -10 end
	local model: Model? = if species then FishBuilder.Get(species) else nil
	pic.frame.Visible = model ~= nil
	if not model then return end
	for _, d in model:GetDescendants() do
		if d:IsA("Light") or d:IsA("ParticleEmitter") or d:IsA("Highlight") or d:IsA("Beam") or d:IsA("Trail") then d:Destroy() end
	end
	model:PivotTo(CFrame.identity)
	local cf, size = model:GetBoundingBox()
	MutationLook.Apply(model, mutation, math.max(size.X, size.Y, size.Z), true)   -- (2026-12-11) the whole mutation look, painted on the client (a viewport draws no particles)
	cf, size = model:GetBoundingBox()
	local c = cf.Position
	local tanV = math.tan(math.rad(15))
	local dist = math.max(size.Z / 2 / (tanV * PW / PH), size.Y / 2 / tanV, 0.3) * 1.15 + size.X * 0.3
	pic.cam.CFrame = CFrame.lookAt(c + Vector3.new(1, 0.22, 0).Unit * dist, c)
	model.Parent = pic.vp
	fish = model
	local t0, len = os.clock(), math.max(size.Z, 0.5)
	local spin = 10 + 8 * rank                                  -- degrees per second
	local rayAlpha = math.clamp(0.25 + 0.08 * rank, 0.3, 0.75)  -- how strong the rays are
	local live = math.min(6 + 2 * rank, SPARKS)                 -- sparkles at once
	fishConn = RunService.RenderStepped:Connect(function()
		local now = os.clock()
		local t = now - t0
		local vis = pic.vis.Value
		-- the fish
		local ease = 1 - (1 - math.clamp(t / 0.45, 0, 1)) ^ 3
		local swim = (1 - ease) * len * 1.1                          -- from the left (+Z is screen left in this view)
		local flop = math.exp(-t * 4.5) * math.sin(t * 17) * 0.32     -- the catch flop, in the picture's plane
		local bob = math.sin(t * 2.2) * size.Y * 0.04
		local m = model :: Model
		m:PivotTo(CFrame.new(c + Vector3.new(0, bob, swim)) * CFrame.Angles(flop, 0, 0) * CFrame.new(-c))
		pic.vp.ImageTransparency = 1 - vis
		-- glow, rays (they grow in with the pop), the ring
		for _, g in pic.glows do g.frame.BackgroundTransparency = 1 - (1 - g.alpha) * vis end
		local grow = 1 - (1 - math.clamp(t / 0.5, 0, 1)) ^ 2
		for i, r in pic.rays do
			r.Rotation = (i - 1) * 180 / RAYS + t * spin
			r.Size = UDim2.fromOffset(FW * 0.95 * grow, i % 2 == 0 and 3 or 6)
			r.BackgroundTransparency = 1 - rayAlpha * vis * (i % 2 == 0 and 0.7 or 1)
		end
		local rt = math.clamp(t / 0.6, 0, 1)
		pic.ring.Size = UDim2.fromOffset(PH * (0.4 + 1.6 * rt), PH * (0.4 + 1.6 * rt))
		pic.ringStroke.Transparency = 1 - (1 - rt) * 0.9 * vis
		-- sparkles: each lives 0.7-1.3 s around the fish, rises 14 px, flashes up and fades
		for i, s in pic.sparks do
			local age = now - s.born
			if age > s.life then
				if i <= live then
					local a = rng:NextNumber(0, math.pi * 2)
					s.x = FW / 2 + math.cos(a) * rng:NextNumber(PW * 0.25, PW * 0.6)
					s.y = FH * 0.55 + math.sin(a) * rng:NextNumber(PH * 0.2, PH * 0.6)
					s.born, s.life, s.size = now - rng:NextNumber(0, 0.3), rng:NextNumber(0.7, 1.3), rng:NextInteger(3, 7)
					age = now - s.born
				else
					s.frame.BackgroundTransparency = 1
					continue
				end
			end
			local k = age / s.life
			local flash = math.sin(k * math.pi)   -- 0 -> 1 -> 0
			s.frame.Position = UDim2.fromOffset(s.x, s.y - 14 * k)
			s.frame.Size = UDim2.fromOffset(s.size * (0.4 + 0.6 * flash), s.size * (0.4 + 0.6 * flash))
			s.frame.BackgroundTransparency = 1 - flash * vis
		end
	end)
end

-- the picture's fade (with the line's)
local function fadePic(show: boolean, info: TweenInfo)
	TweenService:Create(pic.vis, info, { Value = show and 1 or 0 }):Play()
end

local function hex(c: Color3): string return "#" .. c:ToHex() end
local function bold(text: string, color: Color3?): string
	return color and string.format('<b><font color="%s">%s</font></b>', hex(color), text) or ("<b>" .. text .. "</b>")
end

-- info: Name (the display name), Species (its id, for the picture), Rarity, Weight, Variant, Bag (fish carried), and the server's flags
-- U1 (2026-12-06): a new species shows its depth zone's progress ("Shallow 7/40"). The caught set is seeded once from the
-- server's log and grows with every card.
local caught: { [string]: boolean } = {}
local FishCfg: any = nil
if game:GetService("RunService"):IsClient() then
	task.spawn(function()
		local ok, data = pcall(function() return (RS:WaitForChild("GetFishLog") :: RemoteFunction):InvokeServer() end)
		if ok and typeof(data) == "table" and typeof(data.Log) == "table" then
			for k in data.Log do caught[k] = true end
		end
	end)
end
-- a depth zone's Bestiary progress (U1 here, U7 in EconomyHUD): species logged, species in the zone, the zone's label
function M.ZoneCount(z: string): (number, number, string?)
	FishCfg = FishCfg or require(RS:WaitForChild("FishConfig"))
	local got, tot = 0, 0
	for name, sp in FishCfg.Species do
		if FishingConfig.ZoneOf(sp) == z and not sp.Void then   -- (void fish are outside the sections: Economy.zoneSpecies)
			tot += 1
			if caught[name] then got += 1 end
		end
	end
	for _, d in FishingConfig.DepthZones do
		if d.Id == z then return got, tot, d.Label end
	end
	return got, tot, nil
end
local function zoneProgress(species: string): string?
	FishCfg = FishCfg or require(RS:WaitForChild("FishConfig"))
	local spec = FishCfg.Species[species]
	if not spec or spec.Void then return nil end
	local got, tot, label = M.ZoneCount(FishingConfig.ZoneOf(spec))
	return label and string.format("%s %d/%d", label, got, tot) or nil
end

function M.Card(info: { [string]: any })
	if not line then build() end
	local l, sc = line :: TextLabel, lineScale :: UIScale
	token += 1
	local my = token
	local r = Rarity.Get(info.Rarity)
	local article = r.Name:match("^[AEIOUaeiou]") and "an" or "a"
	-- (2026-12-10) the size class (not Normal) and the mutation in its tier's colour come before the name
	local mu = Mutations.Get(info.Variant)
	local cls = FishSizes.Norm(info.Size)
	local name = (cls ~= "Normal" and (bold(cls, FishSizes.Classes[cls].Color) .. " ") or "")
		.. (mu and (bold(mu.Name, Mutations.Tiers[mu.Tier].Color) .. " ") or "") .. bold(tostring(info.Name or "?"), C.cream)
	local kg = tonumber(info.Weight) or 0
	local function weightOf(v: number): string
		return FishSizes.FormatKg(v)
	end
	local head = string.format("Caught %s %s %s, ", article, bold(r.Name, r.Color), name)
	local text = ""
	if info.Species then caught[tostring(info.Species)] = true end
	if info.BagFull then
		text ..= "  " .. bold("Bag full", C.buoy:Lerp(C.cream, 0.35))
	else
		if typeof(info.Bag) == "number" then
			text ..= string.format("  %d/%d", info.Bag, FishingConfig.MaxBag)
		end
		if info.TinyGift then
			text ..= "  " .. bold("+1 tiny fish", C.leaf)
		elseif info.Twin then   -- the Twin passive (a rod's): this fish went into the bag twice
			text ..= "  " .. bold("Twice", C.leaf)
		elseif info.Bloom then   -- the Bloom passive: the next cast is the lucky one
			text ..= "  " .. bold("Next cast is lucky", C.leaf)
		elseif info.NewSpecies then
			local zp = info.Species and zoneProgress(tostring(info.Species))
			text ..= "  " .. bold("New", C.leaf) .. (zp and ("  " .. zp) or "")
		elseif info.NewRecord then
			text ..= "  " .. bold("New record", C.leaf)
		elseif typeof(info.Unlocked) == "table" and #info.Unlocked > 0 then
			text ..= "  " .. bold("Unlocked " .. tostring(info.Unlocked[1]), C.leaf)
		elseif info.SecretSpot then
			text ..= "  " .. bold("Secret spot", C.leaf)
		elseif typeof(info.Fee) == "number" then   -- the Fee passive: coins paid on the spot
			text ..= "  " .. bold(string.format("+%d coins", info.Fee), C.lamp)
		end
	end
	-- U1: the weight counts up over 0.3 s and lands on a soft tick; a new record draws an underline and rings once
	local tail = text
	local count = Instance.new("NumberValue")
	count.Changed:Connect(function(v: number) if my == token then l.Text = head .. bold(weightOf(v)) .. tail end end)
	count.Value = kg * 0.35
	l.Text = head .. bold(weightOf(kg * 0.35)) .. tail
	local up = TweenService:Create(count, TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, false, 0.12), { Value = kg })
	up.Completed:Connect(function()
		count:Destroy()
		if my ~= token then return end
		l.Text = head .. bold(weightOf(kg)) .. tail
		Sfx.Play("Clack", nil, 0.45, 1.5)
		if info.NewRecord and not info.BagFull then
			Sfx.Play("Record")
			local u = l:FindFirstChild("Underline") or UI.New("Frame", l, { Name = "Underline", AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.new(0.5, 0, 1, 1), BackgroundColor3 = C.leaf, BorderSizePixel = 0 })
			u.Size = UDim2.fromOffset(0, 2)
			u.BackgroundTransparency = 0
			TweenService:Create(u, TweenInfo.new(0.45, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), { Size = UDim2.fromOffset(l.TextBounds.X, 2) }):Play()
		end
	end)
	up:Play()
	local ul = l:FindFirstChild("Underline")
	if ul then (ul :: Frame).BackgroundTransparency = 1 end
	pic.vis.Value = 0
	showFish(info.Species and tostring(info.Species) or nil, r.Color, r.Rank, info.Variant)
	-- (2026-12-10) the odds under the line: shown from 1 in 100, or for any mutation / size class
	local odds = tonumber(info.Odds)
	local tier = CatchOdds.TierOf(odds)
	local sub = l:FindFirstChild("Odds") :: TextLabel?
	if not sub then
		sub = UI.New("TextLabel", l, { Name = "Odds", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 1, 4),
			Size = UDim2.fromOffset(0, 20), AutomaticSize = Enum.AutomaticSize.X, RichText = true, TextSize = 18,
			FontFace = Font.new(FAMILY, Enum.FontWeight.Bold), TextColor3 = C.soft, TextStrokeColor3 = C.well })
	end
	local oddsL = sub :: TextLabel
	local showOdds = odds ~= nil and (tier >= 1 or mu ~= nil or cls ~= "Normal")
	oddsL.Text = showOdds and string.lower(CatchOdds.Format(odds)) or ""
	oddsL.TextColor3 = mu and Mutations.Tiers[mu.Tier].Color or (tier >= 3 and C.cream or C.soft)
	oddsL.TextTransparency, oddsL.TextStrokeTransparency = 1, 1
	if showOdds then
		local subIn = TweenInfo.new(0.35, Enum.EasingStyle.Quart, Enum.EasingDirection.Out, 0, false, 0.35)
		TweenService:Create(oddsL, subIn, { TextTransparency = 0, TextStrokeTransparency = 0.35 }):Play()
	end
	-- in: fades in while rising a little and settling from slightly larger
	l.Visible = true
	l.TextTransparency, l.TextStrokeTransparency = 1, 1
	l.Position = UDim2.new(0.5, 0, Y, 10)
	sc.Scale = 1.06
	local ease = TweenInfo.new(0.28, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
	TweenService:Create(l, ease, { TextTransparency = 0, TextStrokeTransparency = 0.35, Position = UDim2.fromScale(0.5, Y) }):Play()
	TweenService:Create(sc, ease, { Scale = 1 }):Play()
	fadePic(true, ease)
	-- out after a short hold (longer for rarer fish)
	task.delay(3 + 0.15 * r.Rank + 0.5 * tier, function()
		if my ~= token then return end
		local out = TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		TweenService:Create(oddsL, out, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		local tw = TweenService:Create(l, out, { TextTransparency = 1, TextStrokeTransparency = 1, Position = UDim2.new(0.5, 0, Y, -6) })
		local ul2 = l:FindFirstChild("Underline")
		if ul2 then TweenService:Create(ul2, out, { BackgroundTransparency = 1 }):Play() end
		fadePic(false, out)
		tw.Completed:Connect(function()
			if my == token then
				l.Visible = false
				dropFish()
			end
		end)
		tw:Play()
	end)
end

-- self-check: every tier in Rarity.Order has a burst, a length and a volume
for _, t in Rarity.Order do
	assert(BURST[t] and LEN[t] and VOL[t] and ACCENTS[t] and M.Ladder[t], "CatchFX: no catch effect for " .. t)
end

return M
