--!strict
-- Cooking/FX (2026-11-26, vault "Cooking System"): what everyone in a FISH & DINE room sees and hears of the cooking
-- (CookingServer pushes "FX"; the cook's own client animates its own moves in Cooking/Interact, the others follow
-- the held object through CookHold). Hand-animated (the user: every animation with anticipation, overlap, settle):
-- springs with a little overshoot, arcs, squash on landing. Sounds come from one synthesized sheet
-- (CookingConfig.Sounds, assets/audio/cooking_sfx_gen.py); each pan has its own sizzle loop and steam / smoke that
-- follow the server's Heat / Smoke attributes.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Debris = game:GetService("Debris")
local TweenService = game:GetService("TweenService")

local Cook = require(RS:WaitForChild("CookingConfig")) :: any
local Rules = require(RS:WaitForChild("CookingRules")) :: any
local Tex = require(RS:WaitForChild("RodFX"):WaitForChild("Textures")) :: any
-- the stove's fire and the pots' water (2026-12-07 tavern overhaul): own modules, stepped from M.Step
local Hearth = require(script.Parent:WaitForChild("Hearth")) :: any
local Boil = require(script.Parent:WaitForChild("Boil")) :: any

local M = {}
M.Boil = Boil
local function img(id: any): string return "rbxassetid://" .. (typeof(id) == "table" and id[1] or id) end
local player = Players.LocalPlayer

-- ================================================================ motion
local tokens: { [Instance]: number } = {}

function M.Spring(t: number): number   -- 0..1 with a small overshoot and settle (follow-through)
	return 1 - math.exp(-6 * t) * math.cos(9 * t) * (1 - t)
end

function M.Busy(x: Instance): boolean return tokens[x] ~= nil end
function M.Stop(x: Instance) tokens[x] = nil end

local function setCF(x: Instance, cf: CFrame)
	if x:IsA("Model") then x:PivotTo(cf) elseif x:IsA("BasePart") then x.CFrame = cf end
end

-- move a part or a model from -> to along an arc; wobble = a few degrees of settle at the end; land = squash bounce
function M.Move(x: Instance, from: CFrame, to: CFrame, dur: number, arc: number?, delay: number?, wobble: number?, done: (() -> ())?)
	local token = (tokens[x] or 0) + 1
	tokens[x] = token
	setCF(x, from)
	local h, w = arc or 0, wobble or 0.05
	task.delay(delay or 0, function()
		local t0 = os.clock()
		while tokens[x] == token and x.Parent do
			local u = math.clamp((os.clock() - t0) / dur, 0, 1)
			local e = if w == 0 then u*u*(3-2*u) else (u < 1 and M.Spring(u) or 1)
			local pos = from.Position:Lerp(to.Position, e) + Vector3.yAxis * h * 4 * u * (1 - u)
			local rot = from.Rotation:Lerp(to.Rotation, math.clamp(e, 0, 1))
			local wb = w * math.sin(u * math.pi * 3) * (1 - u)
			setCF(x, CFrame.new(pos) * rot * CFrame.Angles(wb, 0, wb * 0.6))
			if u >= 1 then break end
			RunService.RenderStepped:Wait()
		end
		if tokens[x] == token then
			if x.Parent then setCF(x, to) end
			tokens[x] = nil
			if done then done() end
		end
	end)
end

-- let go of something: a short fall onto `to` with a squash and a tiny bounce
function M.Settle(x: Instance, from: CFrame, to: CFrame, done: (() -> ())?)
	local dist = (from.Position - to.Position).Magnitude
	M.Move(x, from, to, math.clamp(0.16 + dist * 0.05, 0.18, 0.5), math.min(dist * 0.15, 0.6), 0, 0.07, done)
end

-- ================================================================ sound
local anchorPart: Part? = nil
local function anchor(): Part
	if anchorPart and anchorPart.Parent then return anchorPart end
	local p = Instance.new("Part")
	p.Name = "CookingSounds"
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.Transparency = true, false, false, false, 1
	p.Size = Vector3.one * 0.1
	p.Parent = workspace
	anchorPart = p
	return p
end

function M.Sound(name: string, at: Vector3?, volume: number?, pitch: number?)
	local r = Cook.Sounds[name]
	if not r then return end
	local a = Instance.new("Attachment")
	a.WorldPosition = at or (workspace.CurrentCamera :: Camera).CFrame.Position
	a.Parent = anchor()
	local s = Instance.new("Sound")
	s.SoundId = Cook.Sound
	s.Volume = volume or 0.7
	s.PlaybackSpeed = pitch or (0.94 + math.random() * 0.12)
	s.RollOffMinDistance, s.RollOffMaxDistance = 6, 50
	s.PlaybackRegionsEnabled = true
	s.PlaybackRegion = NumberRange.new(r[1], r[1] + r[2])
	s.Parent = a
	s:Play()
	Debris:AddItem(a, r[2] / s.PlaybackSpeed + 0.3)
end

-- ================================================================ particles
local function emitter(parent: Instance, props: { [string]: any }): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Rate = 0
	for k, v in props do (e :: any)[k] = v end
	e.Parent = parent
	return e
end

-- seasonings by name: the colour their grains fall in (salt, pepper, and the pantry's jars, 2026-11-30)
local SPICE = { Salt = Color3.fromRGB(250, 250, 250), Pepper = Color3.fromRGB(30, 26, 22), Paprika = Color3.fromRGB(196, 58, 30),
	ChiliFlakes = Color3.fromRGB(150, 32, 22), Curry = Color3.fromRGB(222, 168, 40) }

-- a one-off burst at a point: "Sparkle" (a correct move), a seasoning's name, "Spatter" (oil off a toss), "Puff" (a dark
-- puff: something caught or burnt), "Sizzle" (food meets a hot pan: oil flecks and a breath of steam). The tavern pass
-- (2026-12-07) swapped Roblox's stock sparkles / smoke for the game's own soft dots and curling smoke
function M.Burst(kind: string, at: Vector3, n: number?)
	local a = Instance.new("Attachment")
	a.WorldPosition = at
	a.Parent = anchor()
	local e
	if kind == "Sparkle" then   -- warm glints flicking out and settling
		e = emitter(a, { Texture = img(Tex.KitDot), Lifetime = NumberRange.new(0.45, 0.8),
			Speed = NumberRange.new(1.6, 3.4), SpreadAngle = Vector2.new(180, 180), LightEmission = 0.5,
			Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.09), NumberSequenceKeypoint.new(0.3, 0.06), NumberSequenceKeypoint.new(1, 0) }),
			Color = ColorSequence.new(Color3.fromRGB(255, 236, 170), Color3.fromRGB(255, 176, 70)), Drag = 4, Acceleration = Vector3.new(0, -2, 0) })
	elseif SPICE[kind] then
		e = emitter(a, { Texture = img(Tex.Square), Lifetime = NumberRange.new(0.35, 0.55),
			Speed = NumberRange.new(0.5, 1.5), SpreadAngle = Vector2.new(18, 18), EmissionDirection = Enum.NormalId.Bottom,
			Size = NumberSequence.new(kind == "ChiliFlakes" and 0.05 or 0.035), LightEmission = 0, Acceleration = Vector3.new(0, -12, 0),
			Rotation = NumberRange.new(0, 360), RotSpeed = NumberRange.new(-200, 200), Color = ColorSequence.new(SPICE[kind]) })
	elseif kind == "Puff" then
		e = emitter(a, { Texture = img(Tex.Smoke2), FlipbookLayout = Enum.ParticleFlipbookLayout.Grid2x2,
			FlipbookMode = Enum.ParticleFlipbookMode.OneShot, Lifetime = NumberRange.new(0.8, 1.2),
			Speed = NumberRange.new(0.6, 1.2), SpreadAngle = Vector2.new(25, 25), EmissionDirection = Enum.NormalId.Top,
			Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 0.7) }),
			Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.55), NumberSequenceKeypoint.new(1, 1) }),
			Rotation = NumberRange.new(0, 360), Color = ColorSequence.new(Color3.fromRGB(70, 60, 54)), LightEmission = 0, Drag = 2 })
	elseif kind == "Heat" then   -- an oven door dropping open (2026-12-07): a warm breath rolls out and up, a few embers
		local breath = emitter(a, { Texture = img(Tex.Smoke2), FlipbookLayout = Enum.ParticleFlipbookLayout.Grid2x2,
			FlipbookMode = Enum.ParticleFlipbookMode.OneShot, Lifetime = NumberRange.new(0.8, 1.3), Speed = NumberRange.new(0.5, 1.1),
			SpreadAngle = Vector2.new(35, 20), EmissionDirection = Enum.NormalId.Top, Drag = 1.6, Acceleration = Vector3.new(0, 1.2, 0),
			Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 0.9) }),
			Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.62), NumberSequenceKeypoint.new(1, 1) }),
			Rotation = NumberRange.new(0, 360), RotSpeed = NumberRange.new(-30, 30), Color = ColorSequence.new(Color3.fromRGB(255, 214, 170)),
			LightEmission = 0.15, LightInfluence = 0.8 })
		breath:Emit(n or 5)
		e = emitter(a, { Texture = img(Tex.KitDot), Lifetime = NumberRange.new(0.5, 0.9), Speed = NumberRange.new(0.6, 1.4),
			SpreadAngle = Vector2.new(50, 30), EmissionDirection = Enum.NormalId.Top, Drag = 2, Acceleration = Vector3.new(0, 0.8, 0),
			Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.03), NumberSequenceKeypoint.new(1, 0) }),
			Color = ColorSequence.new(Color3.fromRGB(255, 200, 120), Color3.fromRGB(255, 140, 60)), LightEmission = 0.6 })
		n = 6
		local glow = Instance.new("PointLight")   -- the oven's warmth spilling out, then gone
		glow.Color, glow.Range, glow.Shadows, glow.Brightness = Color3.fromRGB(255, 160, 80), 5, false, 0
		glow.Parent = a
		TweenService:Create(glow, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Brightness = 1.4 }):Play()
		task.delay(0.25, function() TweenService:Create(glow, TweenInfo.new(0.9, Enum.EasingStyle.Quad), { Brightness = 0 }):Play() end)
	elseif kind == "Sizzle" then
		local steam = emitter(a, { Texture = img(Tex.Smoke2), FlipbookLayout = Enum.ParticleFlipbookLayout.Grid2x2,
			FlipbookMode = Enum.ParticleFlipbookMode.OneShot, Lifetime = NumberRange.new(0.7, 1.1), Speed = NumberRange.new(0.8, 1.4),
			SpreadAngle = Vector2.new(30, 30), Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 0.75) }),
			Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.6), NumberSequenceKeypoint.new(1, 1) }), Drag = 1.5,
			Rotation = NumberRange.new(0, 360), RotSpeed = NumberRange.new(-40, 40), Color = ColorSequence.new(Color3.fromRGB(236, 228, 218)),
			LightEmission = 0, LightInfluence = 0.9 })
		steam:Emit(3)
		e = emitter(a, { Texture = img(Tex.KitDot), Lifetime = NumberRange.new(0.2, 0.4), Speed = NumberRange.new(1.4, 2.8),
			SpreadAngle = Vector2.new(60, 60), Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.035), NumberSequenceKeypoint.new(1, 0.01) }),
			Color = ColorSequence.new(Color3.fromRGB(255, 226, 160)), LightEmission = 0.35, Acceleration = Vector3.new(0, -14, 0) })
	else   -- Spatter: hot oil flecks
		e = emitter(a, { Texture = img(Tex.KitDot), Lifetime = NumberRange.new(0.25, 0.45),
			Speed = NumberRange.new(2, 3.5), SpreadAngle = Vector2.new(70, 70),
			Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.04), NumberSequenceKeypoint.new(1, 0.015) }),
			Color = ColorSequence.new(Color3.fromRGB(255, 226, 150)), LightEmission = 0.4, Acceleration = Vector3.new(0, -14, 0) })
	end
	e:Emit(n or 14)
	Debris:AddItem(a, 1.5)
end

-- a word that pops up over the work and floats off (FLIP!, SWIRLED!, hop): FredokaOne, cream on a dark outline, scaled in
-- with a small overshoot, drifting up as it fades. Local to the cook's own screen (the rest of the room sees the food move)
function M.Pop(text: string, at: Vector3, color: Color3?, scale: number?)
	local a = Instance.new("Attachment")
	a.WorldPosition = at
	a.Parent = anchor()
	local bb = Instance.new("BillboardGui")
	bb.Size, bb.AlwaysOnTop, bb.LightInfluence, bb.MaxDistance = UDim2.fromOffset(220, 60), true, 0, 60
	bb.Adornee, bb.Parent = a, a
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency, l.Size, l.Text, l.Font = 1, UDim2.fromScale(1, 1), text, Enum.Font.FredokaOne
	l.TextScaled, l.TextColor3, l.TextStrokeColor3, l.TextStrokeTransparency = true, color or Color3.fromRGB(255, 236, 200), Color3.fromRGB(34, 20, 10), 0.2
	local sc = Instance.new("UIScale")
	sc.Scale = 0.2
	sc.Parent = l
	l.Parent = bb
	local k = scale or 1
	local t0 = os.clock()
	task.spawn(function()
		while a.Parent do
			local u = (os.clock() - t0) / 0.9
			if u >= 1 then break end
			sc.Scale = k * (0.2 + 0.8 * M.Spring(math.min(1, u / 0.3)))
			bb.StudsOffsetWorldSpace = Vector3.new(0, u * 0.6, 0)
			l.TextTransparency = u < 0.6 and 0 or (u - 0.6) / 0.4
			l.TextStrokeTransparency = 0.2 + 0.8 * math.max(0, (u - 0.6) / 0.4)
			RunService.RenderStepped:Wait()
		end
		a:Destroy()
	end)
end

-- the pot rocks a little when it is swirled (a short wobble with a settle; the food in it follows: stepPots reads the pot)
function M.PotWobble(pot: Model)
	local base = pot:GetPivot()
	local token = (tokens[pot] or 0) + 1
	tokens[pot] = token
	local t0 = os.clock()
	local dir = math.random() < 0.5 and -1 or 1
	task.spawn(function()
		while pot.Parent and tokens[pot] == token do
			local u = (os.clock() - t0) / 0.55
			if u >= 1 then break end
			local a = 0.07 * math.sin(u * math.pi * 2.5) * (1 - u) ^ 1.5
			pot:PivotTo(base * CFrame.Angles(a * 0.6, 0, a * dir))
			RunService.RenderStepped:Wait()
		end
		if tokens[pot] == token then
			tokens[pot] = nil
			if pot.Parent then pot:PivotTo(base) end
		end
	end)
end

-- ================================================================ the pans' heat: sizzle, steam, smoke (attributes)
type PanFX = { sound: Sound, steam: ParticleEmitter, smoke: ParticleEmitter, att: Attachment, model: Model, cue: BillboardGui? }
local pans: { [Model]: PanFX } = {}
-- each piece of food in a hot pan (2026-11-30, the user: subtle frying, bubbling, state-change feedback; no excessive
-- particles): a few tiny oil pops round it while it fries, a small sparkle when it turns perfect, a dark puff if it burns
type FoodFX = { att: Attachment, pops: ParticleEmitter, word: string }
local foods: { [Model]: FoodFX } = {}
local inOf: { [Model]: number } = {}   -- the container each piece was in at the last tick (a change into a hot pan sizzles)
local primed: any = nil                -- the room whose food panTick has seen once (later arrivals are new)

local function panFX(m: Model): PanFX?
	local f = pans[m]
	if f then return f end
	local part = m:FindFirstChildWhichIsA("BasePart")
	if not part then return nil end
	local spec = Cook.ItemById[m:GetAttribute("Kind") :: string]
	local att = Instance.new("Attachment")
	att.Position = spec and spec.Bowl or Vector3.zero
	att.Parent = part
	local loop = spec and spec.Soup and Cook.Sounds.Simmer or Cook.Sounds.Sizzle
	local s = Instance.new("Sound")
	s.SoundId = Cook.Sound
	s.Looped = true
	s.PlaybackRegionsEnabled = true
	s.PlaybackRegion = NumberRange.new(loop[1], loop[1] + loop[2])
	s.LoopRegion = NumberRange.new(loop[1], loop[1] + loop[2])
	s.Volume = 0
	s.RollOffMinDistance, s.RollOffMaxDistance = 5, 40
	s.Parent = att
	s:Play()
	-- steam: thin wisps that curl up and fade (2026-11-30: fewer and fainter than before, the food stays readable). The
	-- tavern pass (2026-12-07): the game's curling smoke flipbook, fading in, lit by the room and the fire (LightInfluence)
	local steam = emitter(att, { Texture = img(Tex.Smoke2), FlipbookLayout = Enum.ParticleFlipbookLayout.Grid2x2,
		FlipbookMode = Enum.ParticleFlipbookMode.OneShot, Lifetime = NumberRange.new(1.2, 2.0),
		Speed = NumberRange.new(0.7, 1.2), SpreadAngle = Vector2.new(12, 12), EmissionDirection = Enum.NormalId.Top,
		Acceleration = Vector3.new(0.1, 0.3, 0.05), Rotation = NumberRange.new(0, 360),
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(0.4, 0.5), NumberSequenceKeypoint.new(1, 0.9) }),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.15, 0.8), NumberSequenceKeypoint.new(1, 1) }),
		RotSpeed = NumberRange.new(-30, 30), Color = ColorSequence.new(Color3.fromRGB(236, 228, 218)), LightEmission = 0, LightInfluence = 0.9, Drag = 1.2 })
	-- frying smoke (a pan hot with food in it) and the dark smoke of something catching: a slow brown-grey haze
	local smoke = emitter(att, { Texture = img(Tex.Smoke2), FlipbookLayout = Enum.ParticleFlipbookLayout.Grid2x2,
		FlipbookMode = Enum.ParticleFlipbookMode.OneShot, Lifetime = NumberRange.new(1.4, 2.2),
		Speed = NumberRange.new(0.6, 1.1), SpreadAngle = Vector2.new(20, 20), EmissionDirection = Enum.NormalId.Top,
		Acceleration = Vector3.new(0.15, 0.25, 0), Rotation = NumberRange.new(0, 360), RotSpeed = NumberRange.new(-20, 20), Drag = 0.8,
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.3), NumberSequenceKeypoint.new(1, 1.3) }),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.15, 0.82), NumberSequenceKeypoint.new(1, 1) }),
		Color = ColorSequence.new(Color3.fromRGB(96, 84, 74)), LightEmission = 0, LightInfluence = 1 })
	f = { sound = s, steam = steam, smoke = smoke, att = att, model = m }
	if spec and spec.Soup then
		-- the swirl cue over the pot (its water, bubbles and steam are Cooking/Boil's since the tavern pass)
		local ba = Instance.new("Attachment")
		ba.Position = spec.Bowl + Vector3.new(0, 0.45, 0)
		ba.Parent = part
		local bb = Instance.new("BillboardGui")
		bb.Name = "SwirlCue"
		bb.Size, bb.StudsOffsetWorldSpace, bb.AlwaysOnTop, bb.LightInfluence, bb.Enabled = UDim2.fromOffset(150, 54), Vector3.new(0, 1.3, 0), true, 0, false
		bb.Adornee, bb.Parent = ba, ba
		local l = Instance.new("TextLabel")
		l.BackgroundTransparency, l.Size, l.Text, l.Font, l.TextScaled = 1, UDim2.fromScale(1, 1), "Swirl!", Enum.Font.FredokaOne, true
		l.TextColor3, l.TextStrokeColor3, l.TextStrokeTransparency = Color3.fromRGB(255, 220, 130), Color3.fromRGB(34, 20, 10), 0.15
		l.Parent = bb
		f.cue = bb
	end
	pans[m] = f
	return f
end

-- the doneness word of a piece (raw .. burnt) from its two sides, for the state-change cues
local function wordOf(m: Instance): string
	local a, b = (m:GetAttribute("DA") :: number?) or 0, (m:GetAttribute("DB") :: number?) or 0
	if math.max(a, b) >= Cook.Doneness.Burnt then return "Burnt" end
	return Cook.Word(math.min(a, b))
end

local function foodFX(m: Model): FoodFX?
	local f = foods[m]
	if f then return f end
	local part = m:FindFirstChildWhichIsA("BasePart")
	if not part then return nil end
	local att = Instance.new("Attachment")
	att.Parent = part
	local pops = emitter(att, { Texture = img(Tex.KitDot), Lifetime = NumberRange.new(0.15, 0.3),
		Speed = NumberRange.new(0.4, 1.0), SpreadAngle = Vector2.new(70, 70), EmissionDirection = Enum.NormalId.Top,
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.035), NumberSequenceKeypoint.new(1, 0.01) }),
		Color = ColorSequence.new(Color3.fromRGB(255, 240, 200)), LightEmission = 0.2, Acceleration = Vector3.new(0, -9, 0) })
	f = { att = att, pops = pops, word = wordOf(m) }
	foods[m] = f
	return f
end

local function panTick()
	for m, f in pans do
		if not m.Parent then
			f.att:Destroy()
			pans[m] = nil
		end
	end
	for m, f in foods do
		if not m.Parent then
			foods[m] = nil
		end
	end
	for m in inOf do
		if not m.Parent then inOf[m] = nil end
	end
	-- only the room this player is in (the other seven kitchens are out of sight)
	local roomName = player:GetAttribute("Interior")
	local room = typeof(roomName) == "string" and workspace:WaitForChild("Interiors"):FindFirstChild(roomName)
	local c = room and room:FindFirstChild("Cooking")
	if not c then return end
	local heatOf: { [number]: number } = {}
	local kindOfPan: { [number]: any } = {}
	for _, m in c:GetChildren() do
		local heat = m:GetAttribute("Heat") :: number?
		if m:IsA("Model") and heat then
			local spec = Cook.ItemById[(m:GetAttribute("Kind") :: string?) or ""]
			heatOf[(m:GetAttribute("Id") :: number?) or 0] = heat
			kindOfPan[(m:GetAttribute("Id") :: number?) or 0] = spec
			local f = panFX(m)
			if f then
				local food = (m:GetAttribute("Food") :: number?) or 0
				local busy = math.min(1, food / 2)
				local inOven = m:GetAttribute("Oven") ~= nil
				f.sound.Volume = (heat < 0.05 or food == 0 or inOven) and 0 or 0.05 + heat * busy * 0.5
				local soup = spec and spec.Soup
				f.steam.Rate = (inOven or soup) and 0 or heat * (food > 0 and 5 or 1)
				-- frying smoke: only a hot pan with food in it (more noticeable on a fierce flame), the dark smoke on top
				local fry = (not soup and not inOven and food > 0 and heat > 0.6) and (heat - 0.6) * 5 or 0
				f.smoke.Rate = (m:GetAttribute("Smoke") and not inOven) and 8 or fry
				local catch = m:GetAttribute("Catch") ~= nil
				if f.cue then f.cue.Enabled = catch end
			end
		end
	end
	-- the food: oil pops round pieces in a hot pan, and a cue when a piece turns perfect or burns
	for _, m in c:GetChildren() do
		if m:IsA("Model") and m:GetAttribute("Kind") == "Food" then
			local inside = (m:GetAttribute("In") :: number?) or 0
			local heat = heatOf[inside] or 0
			local spec = kindOfPan[inside]
			-- just put into a hot pan (2026-12-07): a sizzle, oil flecks and a breath of steam (the pot's splash is Boil's)
			local was = inOf[m] or (primed == roomName and -1 or nil)   -- (new since the last tick: dropped straight in)
			if was ~= nil and was ~= inside and spec and spec.Shake and heat > 0.3 then
				M.Burst("Sizzle", m:GetPivot().Position + Vector3.new(0, 0.1, 0), 8)
			end
			inOf[m] = inside
			if heat > 0.05 or foods[m] then
				local f = foodFX(m)
				if f then
					f.pops.Rate = (spec and spec.Shake and heat > 0.3) and heat * 3.5 or 0
					local w = wordOf(m)
					if w ~= f.word then
						local at = m:GetPivot().Position + Vector3.new(0, 0.15, 0)
						if w == "Perfect" then
							M.Burst("Sparkle", at, 4)
							M.Sound("Sprinkle", at, 0.25, 1.6)
						elseif w == "Burnt" then
							M.Burst("Puff", at, 5)
						end
						f.word = w
					end
				end
			end
		end
	end
	primed = roomName
end

-- ================================================================ the room's FX pushes
local held: { [number]: { model: Model, target: CFrame, kids: { { Model | CFrame } } } } = {}   -- watchers: objects someone holds

local function cookingFolder(roomName: string): Instance?
	local r = workspace:WaitForChild("Interiors"):FindFirstChild(roomName)
	return r and r:FindFirstChild("Cooking")
end

function M.ModelById(roomName: string, id: number): Model?
	local f = cookingFolder(roomName)
	local m = f and f:FindFirstChild("O" .. id)
	return m and m:IsA("Model") and m or nil
end

-- ================================================================ food loose in a pan (2026-11-27)
-- The user: fish pieces and vegetables "must be able to move, rotate, lift, and fall naturally ... an invisible
-- cylindrical collision boundary around the inside of the frying pan". Not Roblox physics (the pieces are anchored
-- server parts, and a pan moved by CFrame carries nothing): every client steps the food in the pans of its room here.
-- Each piece is a box (its Ext) in the pan's frame: gravity minus the pan's own acceleration (so a shake slides it and a
-- jerk lifts it), the bowl's floor, pieces resting on each other, friction, a torque that lays a landed piece flat on
-- its nearer face, and the bowl's wall as an invisible cylinder (radius R + 0.06) it bounces off. A toss throws every
-- piece up with a spin (a strong one turns each over). When the pan is let go and everything lies still, the cook's
-- client reports where (M.OnSettle -> CookingServer Arrange), so the server and the other players agree.
local GRAV = 28
local sims: { [Model]: any } = {}
M.OnSettle = nil :: ((Model, { any }) -> ())?

local function simSpec(m: Instance): any
	if not m:IsA("Model") then return nil end
	local sp = Cook.ItemById[(m:GetAttribute("Kind") :: string?) or ""]
	return sp and sp.Shake and sp or nil
end
M.SimPan = function(m: Instance): boolean return simSpec(m) ~= nil end

-- how far a piece reaches from its middle along a direction of the pan's frame
local function reach(b: any, n: Vector3): number
	local r = b.rot
	return math.abs(r.XVector:Dot(n)) * b.ext.X + math.abs(r.YVector:Dot(n)) * b.ext.Y / 2 + math.abs(r.ZVector:Dot(n)) * b.ext.Z
end

-- a piece lying where the server put it (RelIn, its frame in the pan), keeping its own turned-over state
local function fromRel(b: any, rel: CFrame)
	b.rel = rel
	local c = rel * CFrame.new(0, b.mid, 0)
	b.pos = c.Position
	b.rot = c.Rotation * (b.flipped and CFrame.Angles(0, 0, math.pi) or CFrame.identity)
	b.v, b.w = Vector3.zero, Vector3.zero
end

local function newBody(pan: Model, kid: Model): any
	local ext = (kid:GetAttribute("Ext") :: Vector3?) or Vector3.new(0.2, 0.15, 0.2)
	local low = (kid:GetAttribute("Low") :: number?) or -0.07
	local b = { ext = ext, mid = low + ext.Y / 2, awake = false, still = 0, flipped = false, kicked = 0, rel = nil :: CFrame?,
		pos = Vector3.zero, rot = CFrame.identity, v = Vector3.zero, w = Vector3.zero }
	fromRel(b, (kid:GetAttribute("RelIn") :: CFrame?) or pan:GetPivot():ToObjectSpace(kid:GetPivot()))
	return b
end

local function layoutOf(st: any): { any }
	local out = {}
	for kid, b in st.bodies do
		local id = kid:GetAttribute("Id")
		if typeof(id) == "number" then table.insert(out, { id, CFrame.new(b.pos) * b.rot }) end
	end
	return out
end
function M.PanLayout(pan: Model): { any }
	local st = sims[pan]
	return st and layoutOf(st) or {}
end

local function physics(st: any, sp: any, cf: CFrame, held: boolean, dt: number)
	local all = {}
	for _, b in st.bodies do table.insert(all, b) end
	table.sort(all, function(a, b) return a.pos.Y < b.pos.Y end)
	local g = cf:VectorToObjectSpace(Vector3.new(0, -GRAV, 0) - st.a * 0.8)   -- (a brisk shake can out-pull gravity: food hops)
	local floorY, wall = sp.Bowl.Y, sp.R + 0.06
	for i, b in all do
		if b.awake then
			b.v += g * dt
			b.pos += b.v * dt
			local wm = b.w.Magnitude
			if wm > 1e-4 then b.rot = CFrame.fromAxisAngle(b.w / wm, wm * dt) * b.rot end
			-- what it lands on: always the bowl's floor (2026-12-10, the user: no collisions between the pieces, they ended up
			-- lying on top of each other; they used to land on the top of a piece under them)
			local hs = reach(b, Vector3.yAxis)
			local base = floorY
			local ground = false
			if b.pos.Y - hs <= base + 0.002 and b.v.Y < 0.6 then   -- (a piece on its way up isn't landing on the one under it)
				b.pos = Vector3.new(b.pos.X, base + hs, b.pos.Z)
				if b.v.Y < 0 then b.v = Vector3.new(b.v.X, b.v.Y < -2.5 and -b.v.Y * 0.22 or 0, b.v.Z) end
				ground = true
				local fr = math.exp(-2.5 * dt)   -- oil: pieces slide when the pan is jerked sideways
				b.v = Vector3.new(b.v.X * fr, b.v.Y, b.v.Z * fr)
				local up = b.rot.UpVector
				b.w = b.w * math.exp(-8 * dt) + up:Cross(up.Y >= 0 and Vector3.yAxis or -Vector3.yAxis) * (60 * dt)
			end
			-- the invisible wall round the inside of the bowl
			local ox, oz = b.pos.X - sp.Bowl.X, b.pos.Z - sp.Bowl.Z
			local d = math.sqrt(ox * ox + oz * oz)
			if d > 1e-4 then
				local n = Vector3.new(ox / d, 0, oz / d)
				local lim = math.max(0, wall - reach(b, n))
				if d > lim then
					b.pos -= n * (d - lim)
					local vn = b.v:Dot(n)
					if vn > 0 then b.v -= n * vn * 1.35 end
				end
			end
			-- neighbours at the same height ease apart (a heap spreads when it's shaken)
			for j, o in all do
				if j ~= i and math.abs(o.pos.Y - b.pos.Y) < (o.ext.Y + b.ext.Y) * 0.4 then
					local dx, dz = b.pos.X - o.pos.X, b.pos.Z - o.pos.Z
					local dd = math.sqrt(dx * dx + dz * dz)
					local r = (b.ext.X + b.ext.Z + o.ext.X + o.ext.Z) * 0.3
					if dd < r and dd > 1e-3 then b.pos += Vector3.new(dx / dd, 0, dz / dd) * (r - dd) * math.min(1, dt * 6) end
				end
			end
			-- at rest: lay it exactly flat and stop stepping it
			local up = b.rot.UpVector
			if ground and not held and b.v.Magnitude < 0.08 and b.w.Magnitude < 0.3 and math.abs(up.Y) > 0.97 then
				b.still += dt
				if b.still > 0.3 then
					b.awake, b.still, b.v, b.w = false, 0, Vector3.zero, Vector3.zero
					b.flipped = up.Y < 0
					local l = b.rot.LookVector
					b.rot = CFrame.Angles(0, math.atan2(-l.X, -l.Z), 0) * (b.flipped and CFrame.Angles(0, 0, math.pi) or CFrame.identity)
					b.pos = Vector3.new(b.pos.X, base + b.ext.Y / 2, b.pos.Z)
				end
			else
				b.still = 0
			end
		end
	end
end

local function stepPan(pan: Model, kids: { Model }, dt: number)
	local sp = simSpec(pan)
	local st = sims[pan]
	if not st then
		st = { bodies = {}, last = nil, v = Vector3.zero, a = Vector3.zero, report = false }
		sims[pan] = st
	end
	local cf = pan:GetPivot()
	if st.last and dt > 0 then   -- the pan's own motion (what the food feels), smoothed and capped
		local v = (cf.Position - st.last.Position) / dt
		st.a = st.a:Lerp((v - st.v) / dt, math.min(1, dt * 20))
		if st.a.Magnitude > 60 then st.a = st.a.Unit * 60 end
		st.v = v
	end
	st.last = cf
	local held = ((pan:GetAttribute("Holder") :: number?) or 0) ~= 0
	local present = {}
	for _, k in kids do
		present[k] = true
		local b = st.bodies[k]
		local rel = k:GetAttribute("RelIn") :: CFrame?
		if not b then
			st.bodies[k] = newBody(pan, k)
		elseif rel and b.rel and not rel:FuzzyEq(b.rel, 1e-3) then   -- the server laid it anew (Arrange, a new pan)
			if b.awake then b.rel = rel else fromRel(b, rel) end
		end
	end
	for k in st.bodies do
		if not present[k] then st.bodies[k] = nil end
	end
	if held then
		st.report = true
		for _, b in st.bodies do b.awake, b.still = true, 0 end
	end
	local n = math.clamp(math.ceil(dt / (1 / 120)), 1, 4)
	for _ = 1, n do physics(st, sp, cf, held, dt / n) end
	for k, b in st.bodies do
		if not M.Busy(k) then
			local want = cf * CFrame.new(b.pos) * b.rot * CFrame.new(0, -b.mid, 0)
			if not k:GetPivot():FuzzyEq(want, 1e-3) then k:PivotTo(want) end
		end
	end
	if st.report and not held then
		local moving = false
		for _, b in st.bodies do
			if b.awake then moving = true end
		end
		if not moving then
			st.report = false
			if M.OnSettle and next(st.bodies) then M.OnSettle(pan, layoutOf(st)) end
		end
	end
end

-- a flick of the pan: every piece jumps (a strong flick turns each over by the time it lands)
function M.PanToss(pan: Model, strong: boolean, speed: number?)
	local st = sims[pan]
	if not st then return end
	for _, b in st.bodies do
		local vy = (strong and 4.6 or 2.4) + math.random() * 0.7 + math.min(speed or 0, 8) * 0.1
		b.awake, b.still, b.kicked = true, 0, os.clock()
		b.v += Vector3.new((math.random() - 0.5) * 1.2, vy, (math.random() - 0.5) * 1.2)
		local t = 2 * vy / GRAV
		if strong then
			b.w = b.rot.ZVector * (math.pi / t) * (math.random() < 0.5 and 1 or -1) + Vector3.new(0, (math.random() - 0.5) * 3, 0)
		else
			b.w += Vector3.new((math.random() - 0.5) * 4, (math.random() - 0.5) * 3, (math.random() - 0.5) * 4)
		end
	end
	st.report = true
end

-- the spatula under one piece: it hops and turns over
function M.PanFlip(kid: Model): boolean
	for _, st in sims do
		local b = st.bodies[kid]
		if b then
			if os.clock() - b.kicked > 0.3 then
				local vy = 3.6
				b.awake, b.still, b.kicked = true, 0, os.clock()
				b.v += Vector3.new(0, vy, 0)
				b.w = b.rot.ZVector * (math.pi / (2 * vy / GRAV))
				st.report = true
			end
			return true
		end
	end
	return false
end

-- ================================================================ food in a soup pot (2026-11-30)
-- The server keeps the pieces lying on the pot's floor; every client shows them floating in the broth instead, half under
-- its surface, bobbing a little and drifting slowly round with the simmer (the user: ingredients sitting naturally, subtle
-- bubbling). A swirl (ops.Swirl) turns the server's layout round the pot's middle; here the pieces travel that turn with an
-- ease-out and a little overshoot instead of jumping. Without broth (not hot yet) they lie where the server put them.
local potStates: { [Model]: any } = {}
local function potState(pot: Model): any
	local st = potStates[pot]
	if not st then
		st = { phase = 0, rel = {}, pending = nil, pendingT = 0, anim = nil }
		potStates[pot] = st
	end
	return st
end

local function stepPots(f: Instance, byPot: { [number]: { Model } }, dt: number)
	for pot in potStates do
		if pot.Parent ~= f then potStates[pot] = nil end
	end
	local t = os.clock()
	for _, pot in f:GetChildren() do
		local sp = pot:IsA("Model") and Cook.ItemById[(pot:GetAttribute("Kind") :: string?) or ""]
		if sp and sp.Soup then
			local kids = byPot[(pot:GetAttribute("Id") :: number?) or 0] or {}
			local st = potState(pot)
			local heat = (pot:GetAttribute("Heat") :: number?) or 0
			-- lihfolk-ignore: findfirstchild-chain (a `::` cast of an optional, nil-checked on the next lines)
			local broth = pot:FindFirstChild("StewSurface") :: BasePart?
			-- (the tavern pass: Cooking/Boil's own water, there from the start; the server's broth only as a fallback)
			local top = Boil.Top(pot) or (broth and (broth.Position.Y + broth.Size.Y / 2)) or nil
			if top and heat > 0.1 then st.phase += dt * 0.1 * heat end   -- the simmer turns the food slowly
			-- a swirl: wait until the server's new layout has arrived (or a moment), then play the turn
			if st.pending then
				local changed = true
				for _, k in kids do
					local rel = k:GetAttribute("RelIn")
					if st.rel[k] and typeof(rel) == "CFrame" and rel:FuzzyEq(st.rel[k], 1e-4) then changed = false end
				end
				if changed or t - st.pendingT > 0.35 then
					st.anim = { turn = st.pending, t0 = t }
					st.pending = nil
				end
			end
			local extra = 0
			if st.anim then
				local u = (t - st.anim.t0) / 0.9
				if u >= 1 then st.anim = nil else extra = st.anim.turn * (M.Spring(u) - 1) end
			end
			local held = ((pot:GetAttribute("Holder") :: number?) or 0) ~= 0
			local base = pot:GetPivot()
			local spin = CFrame.new(sp.Bowl) * CFrame.Angles(0, st.phase + extra, 0) * CFrame.new(-sp.Bowl)
			for i, k in kids do
				local rel = k:GetAttribute("RelIn")
				if typeof(rel) == "CFrame" then
					if not st.pending then st.rel[k] = rel end
					if not held and not M.Busy(k) then
						local cf = base * spin * (st.rel[k] or rel)
						if top then   -- float: about half the piece under the broth, bobbing and rocking a little
							local ext = (k:GetAttribute("Ext") :: Vector3?) or Vector3.new(0.2, 0.15, 0.2)
							local low = (k:GetAttribute("Low") :: number?) or -0.07
							local ph = i * 1.7
							local bob = math.sin(t * 2.1 + ph) * 0.012 * (0.4 + heat)
							local y = top - ext.Y * 0.55 - low + bob
							cf = CFrame.new(cf.X, y, cf.Z) * cf.Rotation
								* CFrame.Angles(math.sin(t * 1.3 + ph) * 0.06 * heat, 0, math.cos(t * 1.7 + ph) * 0.06 * heat)
						end
						if not k:GetPivot():FuzzyEq(cf, 1e-4) then k:PivotTo(cf) end
					end
				end
			end
		end
	end
end

local function stepSims(dt: number)
	local roomName = player:GetAttribute("Interior")
	local f = typeof(roomName) == "string" and cookingFolder(roomName) or nil
	for pan in sims do
		if not pan.Parent or pan.Parent ~= f then sims[pan] = nil end
	end
	if not f then return end
	local byPan: { [number]: { Model } } = {}
	local pans = {}
	for _, m in f:GetChildren() do
		if m:IsA("Model") then
			local inside = m:GetAttribute("In") :: number?
			if inside and inside ~= 0 and m:GetAttribute("Kind") == "Food" then
				byPan[inside] = byPan[inside] or {}
				table.insert(byPan[inside], m)
			elseif simSpec(m) then
				table.insert(pans, m)
			end
		end
	end
	for _, pan in pans do
		local kids = byPan[(pan:GetAttribute("Id") :: number?) or 0]
		if kids or sims[pan] then stepPan(pan, kids or {}, dt) end
	end
	stepPots(f, byPan, dt)
end

-- ================================================================ the ovens (2026-11-30, cooking v5)
-- Each oven's door (the room's Kit_OvenDoor<n> + Steel_OvenDoor<n>) swings down on its bottom hinge, hand-keyed: the latch
-- gives (a tiny lift), the door drops open fast and bounces on its stop, then settles; shutting, it is swung up and slams
-- with a small rebound. The tray slides in through the open door, or out of it and over onto the counter. While a tray
-- bakes a warm light glows inside, seen through the door's window (panTick)
local layouts: { [Instance]: any } = {}
local function layoutOf(room: Model): any
	local L = layouts[room]
	if not L then
		L = Rules.Layout(room)
		layouts[room] = L
	end
	return L
end
type Door = { parts: { BasePart }, base: { [BasePart]: CFrame }, token: number }
local doors: { [string]: Door } = {}
local function door(room: Model, k: number): Door
	local key = room:GetFullName() .. "#" .. k
	local d = doors[key]
	if d and d.parts[1] and d.parts[1].Parent then return d end
	d = { parts = {}, base = {}, token = 0 }
	for _, n in { "Kit_OvenDoor" .. k, "Steel_OvenDoor" .. k } do
		local p = room:FindFirstChild(n)
		if p and p:IsA("BasePart") then
			table.insert(d.parts, p)
			d.base[p] = p.CFrame
		end
	end
	doors[key] = d
	return d
end
-- keys: seconds, the door's angle in radians (+ = its top toward the cook)
local DOOR_OPEN = { { 0, 0 }, { 0.07, -0.035 }, { 0.24, 1.32 }, { 0.31, 1.5 }, { 0.4, 1.38 }, { 0.5, 1.44 }, { 0.58, 1.42 } }
local DOOR_SHUT = { { 0, 1.42 }, { 0.08, 1.5 }, { 0.27, 0.04 }, { 0.31, -0.025 }, { 0.37, 0.012 }, { 0.44, 0 } }
local function keyed(keys: { { number } }, t: number): number   -- each stretch between keys eased in and out
	for i = 1, #keys - 1 do
		local a, b = keys[i], keys[i + 1]
		if t <= b[1] then
			local u = (t - a[1]) / (b[1] - a[1])
			u = u * u * (3 - 2 * u)
			return a[2] + (b[2] - a[2]) * u
		end
	end
	return keys[#keys][2]
end
local function swing(room: Model, k: number, keys: { { number } })
	local L = layoutOf(room)
	local o = L.ovens[k]
	if not o then return end
	local d = door(room, k)
	d.token += 1
	local tok = d.token
	local t0 = os.clock()
	while d.token == tok do
		local t = os.clock() - t0
		local pivot = CFrame.new(o.hinge) * CFrame.fromAxisAngle(L.right, keyed(keys, t)) * CFrame.new(-o.hinge)
		for _, p in d.parts do
			if p.Parent then p.CFrame = pivot * d.base[p] end
		end
		if t >= keys[#keys][1] then break end
		RunService.RenderStepped:Wait()
	end
end

-- a tray and the food on it along a path of frames (eased stretch by stretch, a little hop on the last stretch when it
-- has to go over the counter's edge)
local function moveWithKids(roomName: string, tray: Model, path: { CFrame }, dur: number, delay: number, hop: number, done: (() -> ())?)
	local token = (tokens[tray] or 0) + 1
	tokens[tray] = token
	local f = cookingFolder(roomName)
	local id = tray:GetAttribute("Id")
	local last = path[#path]
	local kids = {}
	for _, k in f and f:GetChildren() or {} do
		if k:IsA("Model") and k:GetAttribute("In") == id then
			local rel = k:GetAttribute("RelIn")
			table.insert(kids, { k, typeof(rel) == "CFrame" and rel or last:ToObjectSpace(k:GetPivot()) })
			tokens[k] = (tokens[k] or 0) + 1
		end
	end
	local function place(cf: CFrame)
		tray:PivotTo(cf)
		for _, e in kids do
			if e[1].Parent then e[1]:PivotTo(cf * e[2]) end
		end
	end
	place(path[1])
	task.delay(delay, function()
		local t0 = os.clock()
		while tokens[tray] == token and tray.Parent do
			local u = math.clamp((os.clock() - t0) / dur, 0, 1)
			local seg = u * (#path - 1)
			local i = math.min(#path - 1, math.floor(seg) + 1)
			local v = math.clamp(seg - (i - 1), 0, 1)
			local e = v * v * (3 - 2 * v)
			local lift = (i == #path - 1) and math.sin(v * math.pi) * hop or 0
			place(path[i]:Lerp(path[i + 1], e) + Vector3.new(0, lift, 0))
			if u >= 1 then break end
			RunService.RenderStepped:Wait()
		end
		if tokens[tray] == token then
			tokens[tray] = nil
			for _, e in kids do tokens[e[1]] = nil end
			if tray.Parent then place(last) end
			if done then done() end
		end
	end)
end

-- a tray going into the oven, hand-keyed (2026-12-07, the user: "enhance the animation when you're putting the tray in").
-- Keys: seconds, how far along front -> rack (0..1, past 1 = the back of the oven), lift (studs), pitch (rad, + = the
-- leading edge up). While the door drops the tray draws back toward the cook and lifts, its leading edge up (anticipation);
-- it glides in fast, runs a little past the rack and knocks the back, bounces back and settles; the food on it hops at the
-- knock and lands a beat later (overlap)
local TRAY_IN = {
	{ 0.00, 0.00, 0.06, 0.00 }, { 0.20, -0.07, 0.08, 0.07 }, { 0.30, 0.22, 0.05, 0.02 }, { 0.52, 1.035, 0.0, -0.025 },
	{ 0.64, 0.985, 0.0, 0.01 }, { 0.76, 1.0, 0.0, 0.0 },
}
local IN_U, IN_LIFT, IN_PITCH = {}, {}, {}
for _, k in TRAY_IN do
	table.insert(IN_U, { k[1], k[2] })
	table.insert(IN_LIFT, { k[1], k[3] })
	table.insert(IN_PITCH, { k[1], k[4] })
end
local FOOD_HOP = { { 0, 0 }, { 0.52, 0 }, { 0.6, 0.05 }, { 0.7, 0 }, { 0.75, 0.012 }, { 0.8, 0 } }
local function slideIn(roomName: string, tray: Model, front: CFrame, to: CFrame, done: () -> ())
	local token = (tokens[tray] or 0) + 1
	tokens[tray] = token
	local f = cookingFolder(roomName)
	local id = tray:GetAttribute("Id")
	local kids = {}
	for _, k in f and f:GetChildren() or {} do
		if k:IsA("Model") and k:GetAttribute("In") == id then
			local rel = k:GetAttribute("RelIn")
			table.insert(kids, { k, typeof(rel) == "CFrame" and rel or to:ToObjectSpace(k:GetPivot()) })
			tokens[k] = (tokens[k] or 0) + 1
		end
	end
	local back = front.Position - to.Position   -- (out of the oven, toward the cook)
	local lead = Vector3.new(-back.X, 0, -back.Z).Unit
	local axis = lead:Cross(Vector3.yAxis)   -- (a turn about it by + lifts the leading edge)
	local function place(cf: CFrame, hop: number)
		tray:PivotTo(cf)
		for _, e in kids do
			if e[1].Parent then e[1]:PivotTo(CFrame.new(0, hop, 0) * cf * e[2]) end
		end
	end
	local t0 = os.clock()
	while tokens[tray] == token and tray.Parent do
		local t = os.clock() - t0
		local at = to.Position + back * (1 - keyed(IN_U, t)) + Vector3.new(0, keyed(IN_LIFT, t), 0)
		place(CFrame.new(at) * CFrame.fromAxisAngle(axis, keyed(IN_PITCH, t)) * to.Rotation, keyed(FOOD_HOP, t))
		if t >= FOOD_HOP[#FOOD_HOP][1] then break end
		RunService.RenderStepped:Wait()
	end
	if tokens[tray] == token then
		tokens[tray] = nil
		for _, e in kids do tokens[e[1]] = nil end
		if tray.Parent then place(to, 0) end
		done()
	end
end

M.Kick = nil :: ((Vector3) -> ())?   -- the cook's camera kick (Cooking/Interact sets it)

-- the warm glow in a baking oven: one light per oven of the player's room, on while a tray in it is hot
local ovenLights: { [string]: PointLight } = {}
local function ovenGlow(room: Model, k: number, heat: number)
	local key = room:GetFullName() .. "#" .. k
	local l = ovenLights[key]
	if not l then
		local o = layoutOf(room).ovens[k]
		if not o then return end
		local a = Instance.new("Attachment")
		a.WorldPosition = o.rack + Vector3.new(0, 0.45, 0)
		a.Parent = anchor()
		l = Instance.new("PointLight")
		l.Color, l.Range, l.Shadows = Color3.fromRGB(255, 150, 72), 4.5, false
		l.Parent = a
		ovenLights[key] = l
	end
	l.Enabled = heat > 0.05
	l.Brightness = (0.35 + 0.55 * heat) * (0.94 + 0.06 * math.sin(os.clock() * 7.3 + k))   -- a gentle flicker of the burner
end

local function stepOvens()
	local roomName = player:GetAttribute("Interior")
	local room = typeof(roomName) == "string" and workspace:WaitForChild("Interiors"):FindFirstChild(roomName) or nil
	if not room or not room:IsA("Model") then return end
	local heat = { 0, 0 }
	local f = room:FindFirstChild("Cooking")
	for _, m in f and f:GetChildren() or {} do
		local k = m:GetAttribute("Oven")
		if typeof(k) == "number" and heat[k] then heat[k] = (m:GetAttribute("Heat") :: number?) or 0 end
	end
	for k = 1, #(layoutOf(room).ovens) do ovenGlow(room, k, heat[k] or 0) end
end

M.Ignore = {} :: { [number]: number }   -- ids the cook animates itself (Settle pushes for them are skipped a moment)

function M.OnFX(data: any)
	local kind = data.Kind
	if kind == "Settle" then
		if M.Ignore[data.Id] and os.clock() - M.Ignore[data.Id] < 1.2 then return end
		local m = M.ModelById(data.Room, data.Id)
		local h = held[data.Id]
		held[data.Id] = nil
		if m and typeof(data.CF) == "CFrame" then
			M.Settle(m, m:GetPivot(), data.CF)
			M.Sound(m:GetAttribute("Kind") == "Food" and "PlaceWood" or "PlaceMetal", data.CF.Position, 0.5)
		end
		if h and not simSpec(h.model) then   -- (food in a frying pan follows it by itself)
			for _, k in h.kids do
				local km = k[1] :: Model
				if km.Parent then km:PivotTo((data.CF :: CFrame) * (k[2] :: CFrame)) end
			end
		end
	elseif kind == "Drop" then
		local m = M.ModelById(data.Room, data.Id)
		if m then
			M.Move(m, data.CF * CFrame.new(0, 1.4, 0) * CFrame.Angles(0.4, 0, 0.3), data.CF, 0.45, 0, 0, 0.1)
			M.Sound("PlaceWood", data.CF.Position, 0.5)
		end
	elseif kind == "Split" or kind == "Pour" or kind == "Arc" then
		for i, mv in data.Moves or {} do
			local part, from, to = mv[1], mv[2], mv[3]
			if typeof(part) == "Instance" and part:IsA("BasePart") then
				if kind == "Split" then
					-- The thin meshes of one fish should slide together, without individual springs.
					if data.New then M.Move(part,from,to,0.26,0,0,0)
					else M.Move(part, from, to, 0.36, 0.05, 0, 0.11) end
				else
					M.Move(part, from, to, data.Dur or 0.55, data.Arc or 1.0, (i - 1) * 0.04, 0.1)
				end
			end
		end
		if kind == "Split" and data.At then
			M.Sound("Chop", data.At, 0.8)
			M.Burst("Sparkle", data.At + Vector3.new(0, 0.3, 0), 8)
		elseif kind == "Pour" then
			local first = data.Moves and data.Moves[1]
			local at = first and first[3].Position or nil
			M.Sound("Pour", at, 0.8)
			task.delay(0.45, function()
				M.Sound("Plate", at, 0.6)
				if at then M.Burst("Sparkle", at + Vector3.new(0, 0.4, 0), 16) end
			end)
		end
	elseif kind == "Oven" then   -- a tray into / out of an oven (2026-11-30): the door drops open, the tray slides, the door shuts
		local r = workspace:WaitForChild("Interiors"):FindFirstChild(data.Room)
		local tray = M.ModelById(data.Room, data.Id)
		local L = r and r:IsA("Model") and layoutOf(r)
		if r and L and L.ovens[data.Oven] and tray and typeof(data.From) == "CFrame" and typeof(data.To) == "CFrame" then
			local k = data.Oven
			local low = (tray:GetAttribute("Low") :: number?) or -0.045
			local front = (Rules.OvenFront(L, k) :: CFrame) * CFrame.new(0, -low + 0.005, 0)
			task.spawn(swing, r, k, DOOR_OPEN)
			M.Sound("Knob", front.Position, 0.45, 0.7)   -- the latch
			local function shut()
				task.spawn(swing, r, k, DOOR_SHUT)
				task.delay(0.27, function() M.Sound("PlaceMetal", front.Position, 0.55, 0.8) end)   -- it slams on the frame
			end
			if data.Act == "In" then
				local o = L.ovens[k]
				task.delay(0.16, function()   -- (the door is half down: the oven's warmth rolls out over it)
					M.Burst("Heat", o.hinge + Vector3.new(0, 0.75, 0) + (front.Position - data.To.Position).Unit * 0.15)
				end)
				task.spawn(slideIn, data.Room, tray, front, data.To, function()
					shut()
					task.delay(0.27, function() if M.Kick then M.Kick(Vector3.new(0, -0.03, 0)) end end)   -- (with the slam)
				end)
			else
				moveWithKids(data.Room, tray, { data.From, front, data.To }, 1.0, 0.3, 0.45, function()
					shut()
					M.Sound("PlaceMetal", data.To.Position, 0.5, 1.1)
				end)
			end
		end
	elseif kind == "OvenDing" then   -- everything on the tray is perfect: the oven's bell
		local m = M.ModelById(data.Room, data.Id)
		if m then
			local at = m:GetPivot().Position
			M.Sound("Success", at, 0.6, 1.15)
			M.Pop("READY!", at + Vector3.new(0, 1.2, 0) - (workspace.CurrentCamera :: Camera).CFrame.LookVector * 1.5, Color3.fromRGB(150, 226, 120))
		end
	elseif kind == "Swirl" then   -- a soup pot swirled (2026-11-30): its floating food travels round (stepPots), the pot rocks
		local m = M.ModelById(data.Room, data.Id)
		if m then
			local st = potState(m)
			st.pending, st.pendingT = (data.Turn or 0), os.clock()
			if not M.Busy(m) then M.PotWobble(m) end
			M.Sound("Pour", m:GetPivot().Position, 0.3, 1.35)
			Boil.Swirl(m)   -- the water spins into a spiral
		end
	elseif kind == "Bubble" then   -- the pot bubbles up: it wants a swirl (the cue and the bubbles follow its Catch attribute)
		local m = M.ModelById(data.Room, data.Id)
		if m then
			Boil.Surge(m)   -- a surge of big bubbles and splashes (Catch keeps it at a rolling boil till swirled)
			M.Sound("Pour", m:GetPivot().Position, 0.25, 0.8)
		end
	elseif kind == "Toss" or kind == "Flip" then
		local m = M.ModelById(data.Room, data.Id)
		-- in a frying / grill pan the food lies loose: a toss throws it, the spatula turns one piece over
		if kind == "Toss" and m and simSpec(m) then
			M.PanToss(m, data.Flip == true, data.Speed)
			M.Sound("Toss", m:GetPivot().Position, 0.6)
			return
		end
		if kind == "Flip" and m and M.PanFlip(m) then
			M.Sound("Toss", m:GetPivot().Position, 0.5, 1.25)
			return
		end
		local ids = data.Food or { data.Id }
		for _, id in ids do
			local f = M.ModelById(data.Room, id)
			if f and not M.Busy(f) then
				local base = f:GetPivot()
				local up = (data.Speed or 3) * 0.12
				local spin = (data.Flip or kind == "Flip") and math.pi or 0.4
				local t0 = os.clock()
				task.spawn(function()
					while f.Parent and os.clock() - t0 < 0.5 do
						local u = (os.clock() - t0) / 0.5
						f:PivotTo(base * CFrame.new(0, up * 4 * u * (1 - u), 0) * CFrame.Angles(0, 0, spin * u))
						RunService.RenderStepped:Wait()
					end
					if f.Parent then f:PivotTo(base) end
				end)
			end
		end
		local at = m and m:GetPivot().Position or nil
		M.Sound("Toss", at, 0.6)
	elseif kind == "Season" then
		local m = M.ModelById(data.Room, data.Id)
		if m then
			M.Burst(data.Spice, m:GetPivot().Position + Vector3.new(0, 0.9, 0), 18)
			M.Sound("Sprinkle", m:GetPivot().Position, 0.5)
		end
	elseif kind == "Knob" then
		local r = workspace:WaitForChild("Interiors"):FindFirstChild(data.Room)
		local k = r and r:FindFirstChild("Knobs") and (r :: any).Knobs:FindFirstChild("Knob" .. data.I)
		M.Sound("Knob", k and k.Position or nil, 0.6, 0.9 + 0.08 * (data.Level or 0))   -- each step clicks a little higher
	elseif kind == "Splash" then   -- whisked too fast: sauce flicks out of the bowl
		local m = M.ModelById(data.Room, data.Id)
		if m then
			M.Burst("Spatter", m:GetPivot().Position + Vector3.new(0, 0.4, 0), 10)
			M.Sound("Pour", m:GetPivot().Position, 0.35, 1.4)
		end
	elseif kind == "Ready" then
		local m = M.ModelById(data.Room, data.Id)
		if m then
			M.Sound("Success", m:GetPivot().Position, 0.6)
			M.Burst("Sparkle", m:GetPivot().Position + Vector3.new(0, 0.6, 0), 20)
		end
	elseif kind == "Served" then
		M.Sound("Serve", data.At, 0.8)
		M.Burst("Sparkle", data.At + Vector3.new(0, 0.6, 0), 30)
	end
end

-- another player's held object (CookHold): eased toward each pose, what's in it carried along
function M.OnHold(roomName: string, id: number, cf: CFrame)
	local m = M.ModelById(roomName, id)
	if not m then return end
	local h = held[id]
	if not h then
		local kids = {}
		local f = cookingFolder(roomName)
		for _, k in f and f:GetChildren() or {} do
			if k:IsA("Model") and k:GetAttribute("In") == id then table.insert(kids, { k, m:GetPivot():ToObjectSpace(k:GetPivot()) }) end
		end
		h = { model = m, target = cf, kids = kids }
		held[id] = h
	end
	(h :: any).target = cf
end

local lastErr: any = nil
-- every frame, after the cook's own hands have moved things (Cooking/Interact calls it last in its RenderStepped):
-- other players' held objects ease toward their poses, then the food in the room's pans moves
function M.Step(dt: number)
	for id, h in held do
		if not h.model.Parent then
			held[id] = nil
		else
			local cf = h.model:GetPivot():Lerp(h.target, 1 - math.exp(-dt * 14))
			h.model:PivotTo(cf)
			if not simSpec(h.model) then
				for _, k in h.kids do
					local km = k[1] :: Model
					if km.Parent then km:PivotTo(cf * (k[2] :: CFrame)) end
				end
			end
		end
	end
	stepSims(dt)
	stepOvens()
	-- the stove's fire and the pots' water (only the room this player is in)
	local roomName = player:GetAttribute("Interior")
	local room = typeof(roomName) == "string" and workspace:WaitForChild("Interiors"):FindFirstChild(roomName) or nil
	local ok, err = pcall(function()
		Hearth.Step(dt, room and room:IsA("Model") and room or nil)
		Boil.Step(dt, room and room:FindFirstChild("Cooking"))
	end)
	if not ok and err ~= lastErr then warn("[Cooking FX] " .. tostring(err)) end   -- (once per distinct error, not every frame)
	lastErr = if ok then nil else err
end

task.spawn(function()
	while true do
		pcall(panTick)
		task.wait(0.15)
	end
end)

return M
