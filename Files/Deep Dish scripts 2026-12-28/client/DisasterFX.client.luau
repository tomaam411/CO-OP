-- DisasterFX: draws and sounds the event at sea (StormEvents rolls it, Disasters says where it is and how strong; both the
-- same on every client). One rig at a time, built when the event starts for the effects quality of this moment, gone with it.
--   Tornado    one tapering column of dark cloud from the sky to the sea with streaks winding round it, sheared by its course and swaying;
--              grows down out of the cloud, ropes out thin at the end; spray and planks round its foot
--   Hurricane  a turning wall of dark cloud round the eye, seen from far off, and its two spiral arms
--   Maelstrom  arms of foam lying on the dipped water, mist in the throat
--   RogueWave  spray torn off the crest near the camera (the wall of water itself is the sea mesh)
--   Squall     a low black cloud; every strike hisses and crawls with sparks for Disasters.WARN seconds before it lands
-- Wind, waves and rain in an event: OceanCore, Ocean3DClient, WindFX, WeatherFX. The band attachments: X = along, Y = across.
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local SoundService = game:GetService("SoundService")
local RS = game:GetService("ReplicatedStorage")
local Ocean = require(RS:WaitForChild("OceanCore"))
local Disasters = require(RS:WaitForChild("Disasters"))
local FxQ = require(RS:WaitForChild("FxQuality"))
local Sfx = require(RS:WaitForChild("Sfx"))
local CamFX = require(RS:WaitForChild("CamFX"))
local Controls = require(RS:WaitForChild("Controls"))
local Tex = require(RS:WaitForChild("RodFX"):WaitForChild("Textures"))
local weather = RS:WaitForChild("Weather")
local player = Players.LocalPlayer
local smooth = Disasters.Smooth

-- Roblox library, Pro Sound Effects
local SOUND = {
	Tornado = "rbxassetid://9125443744",    -- churning, rumbling cloud
	Hurricane = "rbxassetid://9125615158",  -- rumble and roar
	Maelstrom = "rbxassetid://9112878832",  -- heavy water churn
	RogueWave = "rbxassetid://9120549896",  -- the roar of falling water
	Strike = "rbxassetid://9112823813",     -- electric buzz
}
local SPRAY, SLATE, BLACK = Color3.fromRGB(196, 208, 214), Color3.fromRGB(104, 112, 122), Color3.fromRGB(44, 48, 57)
local WOOD = Color3.fromRGB(84, 66, 50)

local grade = Instance.new("ColorCorrectionEffect")
grade.Name = "HurricaneGrade"
grade.Parent = Lighting

local folder = Instance.new("Folder")
folder.Name = "DisasterFX"
folder.Parent = workspace

-- ================================================================ pieces
local function part(parent: Instance, size: Vector3?): Part
	local p = Instance.new("Part")
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
	p.Transparency = 1
	p.Size = size or Vector3.one
	p.Parent = parent
	return p
end
local function att(parent: Instance): Attachment
	local a = Instance.new("Attachment")
	a.Parent = parent
	return a
end
local function band(a: Attachment, b: Attachment, tex: number, color: Color3, width: number, speed: number, segments: number): Beam
	local m = Instance.new("Beam")
	m.Attachment0, m.Attachment1 = a, b
	m.Texture = "rbxassetid://" .. tex
	m.TextureMode, m.TextureLength, m.TextureSpeed = Enum.TextureMode.Stretch, 1, speed
	m.Color = ColorSequence.new(color)
	m.LightEmission, m.LightInfluence = 0, 1
	m.Width0, m.Width1, m.Segments = width, width, segments
	m.Transparency = NumberSequence.new(1)
	m.Parent = a
	return m
end
local function emitter(parent: Instance, tex: number, props: {[string]: any}): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Texture = "rbxassetid://" .. tex
	e.LightInfluence, e.LightEmission, e.Rate = 1, 0, 0
	for k, v in props do (e :: any)[k] = v end
	e.Parent = parent
	return e
end
local function seq(...: number): NumberSequence   -- time, value, time, value ...
	local t, keys = {...}, {}
	for i = 1, #t, 2 do table.insert(keys, NumberSequenceKeypoint.new(t[i], t[i + 1])) end
	return NumberSequence.new(keys)
end
local function loop(kind: string, parent: Instance, near: number, far: number, pitch: number): Sound
	local s = Instance.new("Sound")
	s.SoundId, s.Looped, s.Volume, s.PlaybackSpeed = SOUND[kind], true, 0, pitch
	s.RollOffMode, s.RollOffMinDistance, s.RollOffMaxDistance = Enum.RollOffMode.InverseTapered, near, far
	s.SoundGroup = SoundService:FindFirstChild("Weather") :: SoundGroup?
	s.Parent = parent
	s:Play()
	return s
end
-- a beam's opacity, written only when it changed enough to see
local shown: {[Beam]: number} = setmetatable({}, {__mode = "k"}) :: any
local function opacity(m: Beam, a: number, out: boolean?)   -- out: fades away toward its far end
	if math.abs((shown[m] or -1) - a) < 0.03 then return end
	shown[m] = a
	m.Enabled = a > 0.01
	m.Transparency = NumberSequence.new(1 - a, out and 1 or 1 - a)
end

-- a closed ring of four bands standing upright on a part
local QUARTER = 0.5523   -- bezier handle of a quarter circle
type Ring = {part: Part, atts: {Attachment}, beams: {Beam}, r: number}
local function newRing(parent: Instance, tex: number, color: Color3, width: number, speed: number, segments: number): Ring
	local p = part(parent)
	local atts, beams = {}, {}
	for i = 1, 4 do atts[i] = att(p) end
	for i = 1, 4 do beams[i] = band(atts[i], atts[i % 4 + 1], tex, color, width, speed, segments) end
	return {part = p, atts = atts, beams = beams, r = 0}
end
local function setRing(g: Ring, r: number, a: number)
	if math.abs(r - g.r) > g.r * 0.02 then
		g.r = r
		for i, at in g.atts do
			local w = i * math.pi / 2
			local out, along = Vector3.new(math.cos(w), 0, math.sin(w)), Vector3.new(-math.sin(w), 0, math.cos(w))
			at.CFrame = CFrame.fromMatrix(out * r, along, Vector3.yAxis)
		end
		for _, m in g.beams do m.CurveSize0, m.CurveSize1 = r * QUARTER, r * QUARTER end
	end
	for _, m in g.beams do opacity(m, a) end
end

-- ================================================================ the five rigs: build(model) -> step(S, camera position)
type Step = (Disasters.State, Vector3) -> ()
local RIGS: {[string]: (Folder, number, number) -> Step} = {}

function RIGS.Tornado(m, level, scale)
	local TOP = 320
	local n = ({7, 9, 12})[level]
	local gap = TOP / n
	local function radius(f: number): number return 6 + 16 * f + 56 * f ^ 3 end
	local function shade(f: number): Color3 return SLATE:Lerp(BLACK, smooth(f * 1.3)) end
	-- the body: sections that share width and colour where they meet, so it tapers without steps; two dark layers, the
	-- second in double sections so that it covers the first one's seams, and drifting smoke over them
	local spine = part(m)
	local joints, rings = {}, {}
	for i = 0, n do
		local f = i / n
		local J = {f = f, r = radius(f), a = att(spine), beams = {} :: {Beam}}
		local last = joints[i]
		if last then
			for k, tex in { Tex.SoftBar, Tex.SoftBar, Tex.FrostFlow } do
				local from = k == 2 and joints[i - 1] or last   -- (the lowest section has nothing below it)
				local pale = k == 3 and 0.2 or 0
				local b = band(from.a, J.a, tex, BLACK, 0, k == 3 and 0.5 or 0, 1)
				b.FaceCamera = true
				b.Color = ColorSequence.new(shade(from.f):Lerp(SPRAY, pale), shade(f):Lerp(SPRAY, pale))
				J.beams[k] = b
			end
			if level > 1 then   -- streaks winding round it
				local fm = f - 0.5 / n
				table.insert(rings, {f = fm, r = radius(fm) * 1.05 + 1, spin = 4.6 - 3 * fm, a = 0.3, g = newRing(m, Tex.SeraphFlow, shade(fm):Lerp(SPRAY, 0.35), gap * 1.7, 1.1, 5)})
			end
		end
		joints[i + 1] = J
	end
	local foot = part(m, Vector3.new(34, 1, 34))
	local spray = emitter(foot, Tex.CloudPuff, {Shape = Enum.ParticleEmitterShape.Cylinder, Color = ColorSequence.new(SPRAY),
		Size = seq(0, 5, 1, 17), Transparency = seq(0, 0.45, 0.4, 0.6, 1, 1), Lifetime = NumberRange.new(1.1, 2.2), Speed = NumberRange.new(9, 22),
		EmissionDirection = Enum.NormalId.Top, SpreadAngle = Vector2.new(50, 50), RotSpeed = NumberRange.new(-70, 70), Rotation = NumberRange.new(0, 360),
		Acceleration = Vector3.new(0, -7, 0)})
	local drops = emitter(foot, Tex.KitStreak, {Shape = Enum.ParticleEmitterShape.Cylinder, Color = ColorSequence.new(SPRAY),
		Size = seq(0, 0.7, 1, 0.2), Transparency = seq(0, 0.2, 1, 1), Lifetime = NumberRange.new(0.8, 1.5), Speed = NumberRange.new(26, 48),
		SpreadAngle = Vector2.new(28, 28), Orientation = Enum.ParticleOrientation.VelocityParallel, Acceleration = Vector3.new(0, -46, 0)})
	local crown = part(m, Vector3.new(120, 1, 120))
	local cap = emitter(crown, Tex.CloudPuff, {Shape = Enum.ParticleEmitterShape.Cylinder, Color = ColorSequence.new(BLACK), Size = seq(0, 80, 1, 130),
		Transparency = seq(0, 1, 0.3, 0.25, 0.7, 0.35, 1, 1), Lifetime = NumberRange.new(6, 9), Speed = NumberRange.new(2, 6),
		RotSpeed = NumberRange.new(-12, 12), Rotation = NumberRange.new(0, 360)})
	local planks = {}
	for i = 1, ({3, 5, 8})[level] do
		local p = part(m, Vector3.new(0.3, 0.8, 1.6 + i % 3))
		p.Transparency, p.Color, p.Material = 0, WOOD, Enum.Material.Wood
		planks[i] = p
	end
	local roar = loop("Tornado", foot, 40, 900, 0.8)
	local parts, frames = {}, {}
	return function(S)
		local sea = Ocean.GetHeight(S.x, S.z)
		local rope = 1 - S.fade
		local thin, strong = 1 - 0.75 * rope, smooth(S.fade * 3)
		local tip = (TOP + 30) * (1 - S.form)
		local t = S.age
		table.clear(parts)
		table.clear(frames)
		-- the foot leads, the cloud end trails behind the course; in between it sways, wildly once it ropes out
		local function lean(f: number): (number, number)
			local sway = math.sin(math.pi * math.min(f, 1)) * (9 + 34 * rope)
			local back = -38 * f * f
			local a, b = sway * math.sin(t * 0.55 + f * 4), sway * math.cos(t * 0.43 + f * 3.1)
			return S.x + S.dx * back + a, S.z + S.dz * back + b
		end
		spine.CFrame = CFrame.new(S.x, sea, S.z)
		for i, J in joints do
			local y = J.f * TOP
			local x, z = lean(J.f)
			J.a.Position = Vector3.new(x - S.x, y, z - S.z)
			J.w = J.r * thin * (1 + 0.06 * math.sin(t * 1.7 + J.f * 9))
			local k = strong * smooth((y - tip) / 45)
			for b, beam in J.beams do
				local wide = b == 3 and 2.7 or 4   -- SoftBar fills the middle half of its band
				beam.Width0, beam.Width1 = (b == 2 and joints[i - 2] or joints[i - 1]).w * wide, J.w * wide
				opacity(beam, (b == 3 and 0.6 or 0.9) * k, i > n)
			end
		end
		for _, L in rings do
			local y = L.f * TOP
			setRing(L.g, L.r * thin * (1 + 0.06 * math.sin(t * 1.7 + L.f * 9)), L.a * strong * smooth((y - tip) / 45))
			local x, z = lean(L.f)
			table.insert(parts, L.g.part)
			table.insert(frames, CFrame.new(x, sea + y, z) * CFrame.Angles(0.06 * math.sin(t * 0.7 + L.f * 5), -t * L.spin, 0))
		end
		local down = S.fade * smooth((S.form - 0.75) * 4)
		foot.CFrame = CFrame.new(S.x, sea + 1, S.z)
		spray.Rate, drops.Rate = 46 * down * scale, 70 * down * scale
		local cx, cz = lean(1)
		crown.CFrame = CFrame.new(cx, sea + TOP + 10, cz)
		cap.Rate = 9 * S.form * S.fade * (0.5 + 0.5 * scale)
		for i, p in planks do
			local h = (t * 9 + i * 31) % 80
			local a, r = -t * 2.6 - i * 2.1, 9 + h * 0.2
			table.insert(parts, p)
			table.insert(frames, down > 0.5 and CFrame.new(S.x + math.cos(-a) * r, sea + h, S.z + math.sin(-a) * r) * CFrame.Angles(t * 2 + i, a, t * 1.4 + i)
				or CFrame.new(S.x, -400, S.z))
		end
		workspace:BulkMoveTo(parts, frames, Enum.BulkMoveMode.FireCFrameChanged)
		roar.Volume = 1.5 * S.form * S.fade
	end
end

function RIGS.Hurricane(m, level, scale)
	-- cloud puffs that ride on two turning parts: the eye wall, flaring toward the top, and two spiral arms
	local wall, arms = part(m), part(m)
	local puffs = {}
	local function puff(on: BasePart, at: Vector3, size: number, dark: number)   -- at, size: x, z and size as shares of the radius, y in studs
		local a = att(on)
		table.insert(puffs, {a = a, at = at, size = size, e = emitter(a, Tex.CloudPuff, {LockedToPart = true,
			Color = ColorSequence.new(SLATE:Lerp(BLACK, dark)), Transparency = seq(0, 1, 0.25, 0.15, 0.75, 0.25, 1, 1),
			Lifetime = NumberRange.new(7, 11), Speed = NumberRange.new(0, 3), SpreadAngle = Vector2.new(180, 180),
			RotSpeed = NumberRange.new(-7, 7), Rotation = NumberRange.new(0, 360)})})
	end
	local round = ({8, 10, 12})[level]
	for tier = 0, 2 do
		local r = Disasters.WALL * (0.95 + 0.14 * tier * tier)
		for i = 1, round do
			local w = (i + tier / 2) / round * 2 * math.pi
			puff(wall, Vector3.new(math.cos(w) * r, 30 + 85 * tier, math.sin(w) * r), 0.26 + 0.05 * tier, 0.35 + 0.3 * tier)
		end
	end
	for arm = 0, 1 do   -- on the crests of Disasters.Rain's two bands
		for i = 0, 6 do
			local q = 0.32 + 0.1 * i
			local w = -2.5 * math.log(q + 0.1) + arm * math.pi
			puff(arms, Vector3.new(math.cos(w) * q, 190 - 9 * i, math.sin(w) * q), 0.34 - 0.02 * i, 0.8 - 0.07 * i)
		end
	end
	local sized = 0
	local roar = loop("Hurricane", wall, 160, 1900, 0.75)
	return function(S)
		if sized ~= S.r then
			sized = S.r
			for _, p in puffs do
				p.a.Position = Vector3.new(p.at.X * S.r, p.at.Y, p.at.Z * S.r)
				p.e.Size = seq(0, p.size * S.r * 0.8, 1, p.size * S.r * 1.25)
			end
		end
		local k = S.form * S.fade
		wall.CFrame = CFrame.new(S.x, 0, S.z) * CFrame.Angles(0, -S.age * 0.11, 0)
		arms.CFrame = CFrame.new(S.x, 0, S.z) * CFrame.Angles(0, -S.age * 0.025, 0)
		for _, p in puffs do p.e.Rate = 0.55 * k * (0.5 + 0.5 * scale) end
		roar.Volume = 1.2 * k
	end
end

function RIGS.Maelstrom(m, level, scale)
	local base = part(m)
	local ARMS, POINTS = ({3, 4, 5})[level], 8
	local pts = {}
	for arm = 1, ARMS do
		for i = 1, POINTS do
			local q = 0.95 * (1 - (i - 1) / POINTS) ^ 1.25 + 0.05
			local p = {a = att(base), arm = arm, q = q, sea = 0, beam = nil :: Beam?}
			if i > 1 then
				local prev = pts[#pts]
				p.beam = band(prev.a, p.a, i % 2 == 0 and Tex.FrostFlow or Tex.SeraphFlow, SPRAY, 0, -0.35, 5)
				p.beam.Width0, p.beam.Width1 = 5 + 9 * prev.q, 5 + 9 * q
			end
			table.insert(pts, p)
		end
	end
	local throat = part(m, Vector3.new(26, 1, 26))
	local mist = emitter(throat, Tex.CloudPuff, {Shape = Enum.ParticleEmitterShape.Cylinder, Color = ColorSequence.new(SPRAY), Size = seq(0, 6, 1, 16),
		Transparency = seq(0, 1, 0.25, 0.6, 1, 1), Lifetime = NumberRange.new(1.6, 3), Speed = NumberRange.new(4, 9),
		SpreadAngle = Vector2.new(25, 25), RotSpeed = NumberRange.new(40, 90), Rotation = NumberRange.new(0, 360)})
	local roar = loop("Maelstrom", throat, 35, 700, 0.7)
	local turn = 0
	return function(S)
		turn = turn % #pts + 1
		local fresh = S.age < 1 or #pts < 1
		base.CFrame = CFrame.new(S.x, 0, S.z)
		for i, p in pts do
			local w = p.arm / ARMS * 2 * math.pi - 2.4 * math.log(p.q) + S.age * 0.3   -- inward with the current's turn
			local r = p.q * S.r
			local c, s = math.cos(w), math.sin(w)
			local h, gx, gz = Disasters.Height(S, S.x + c * r, S.z + s * r)
			-- the common waves change slowly: a third of the points ask for them each frame
			if fresh or (i + turn) % 3 == 0 then p.sea = Ocean.GetHeight(S.x + c * r, S.z + s * r) - h end
			local up = Vector3.new(-gx, 1, -gz).Unit
			local along = Vector3.new(-c / 2.4 - s, 0, -s / 2.4 + c)
			along = (along - up * along:Dot(up)).Unit
			p.a.CFrame = CFrame.fromMatrix(Vector3.new(c * r, h + p.sea + 0.35, s * r), along, up:Cross(along))
			if p.beam then
				local len = (p.a.Position - pts[i - 1].a.Position).Magnitude / 3
				p.beam.CurveSize0, p.beam.CurveSize1 = len, len
				opacity(p.beam, 0.62 * S.s * smooth((1 - p.q) * 6 + 0.3))
			end
		end
		throat.CFrame = CFrame.new(S.x, Ocean.GetHeight(S.x, S.z) + 1, S.z)
		mist.Rate = 16 * S.s * scale
		roar.Volume = 1.4 * S.form * S.fade
	end
end

function RIGS.RogueWave(m, level, scale)
	local STEP = 26
	local n = ({6, 9, 13})[level]
	local base = part(m)
	local list = {}
	for i = 1, n do
		local a = att(base)
		list[i] = {a = a,
			mist = emitter(a, Tex.CloudPuff, {Color = ColorSequence.new(SPRAY), Size = seq(0, 4, 1, 13), Transparency = seq(0, 0.5, 0.5, 0.7, 1, 1),
				Lifetime = NumberRange.new(0.9, 1.7), Speed = NumberRange.new(8, 17), SpreadAngle = Vector2.new(40, 24),
				RotSpeed = NumberRange.new(-60, 60), Rotation = NumberRange.new(0, 360), Acceleration = Vector3.new(0, -12, 0)}),
			drops = emitter(a, Tex.KitStreak, {Color = ColorSequence.new(SPRAY), Size = seq(0, 0.6, 1, 0.2), Transparency = seq(0, 0.2, 1, 1),
				Lifetime = NumberRange.new(0.7, 1.3), Speed = NumberRange.new(18, 34), SpreadAngle = Vector2.new(30, 22),
				Orientation = Enum.ParticleOrientation.VelocityParallel, Acceleration = Vector3.new(0, -45, 0)})}
	end
	local ear = part(m)
	local roar = loop("RogueWave", ear, 45, 1000, 0.65)
	local wasAhead = nil :: boolean?
	return function(S, cp)
		local dx, dz = cp.X - S.x, cp.Z - S.z
		local ahead, side = dx * S.dx + dz * S.dz, dz * S.dx - dx * S.dz   -- the camera from the crest: ahead of it, along it
		local mid = math.floor(side / STEP + 0.5)
		local near = math.abs(ahead) < 420
		for i, p in list do
			local v = (mid + i - (n + 1) / 2) * STEP
			local x, z = S.x - S.dz * v, S.z + S.dx * v
			local h = near and Disasters.Height(S, x, z) or 0
			local k = math.clamp((h - 3) / 9, 0, 1) * scale
			p.mist.Rate, p.drops.Rate = 15 * k, 22 * k
			-- flung up and forward over the face
			if k > 0 then p.a.WorldCFrame = CFrame.fromMatrix(Vector3.new(x, Ocean.GetHeight(x, z) + 0.5, z), Vector3.new(-S.dz, 0, S.dx), Vector3.new(S.dx, 1.1, S.dz).Unit) end
		end
		local v = math.clamp(side, -S.r * 0.8, S.r * 0.8)
		local x, z = S.x - S.dz * v, S.z + S.dx * v
		ear.CFrame = CFrame.new(x, 6, z)
		roar.Volume = 1.9 * S.form * S.fade * math.clamp(0.25 + Disasters.Height(S, x, z) / 12, 0, 1)
		if wasAhead and ahead <= 0 and math.abs(cp.Y) < 60 and Disasters.Height(S, cp.X, cp.Z) > 5 then   -- it goes under you
			Sfx.Play("Slam", Vector3.new(cp.X, 0, cp.Z))
			CamFX.Punch(-3, 0.12, 0.6)
		end
		wasAhead = ahead > 0
	end
end

function RIGS.Squall(m, _, scale)
	local sky = part(m, Vector3.new(200, 1, 200))
	local cloud = emitter(sky, Tex.CloudPuff, {Shape = Enum.ParticleEmitterShape.Cylinder, Color = ColorSequence.new(BLACK), Size = seq(0, 90, 1, 140),
		Transparency = seq(0, 1, 0.3, 0.25, 0.7, 0.35, 1, 1), Lifetime = NumberRange.new(7, 10), Speed = NumberRange.new(1, 4),
		RotSpeed = NumberRange.new(-8, 8), Rotation = NumberRange.new(0, 360)})
	return function(S)
		sky.Size = Vector3.new(S.r * 2, 1, S.r * 2)
		sky.CFrame = CFrame.new(S.x, 250, S.z)
		cloud.Rate = 14 * S.form * S.fade * (0.5 + 0.5 * scale)
	end
end

-- ================================================================ a squall's strikes
-- the same place and moment on every client; the bolt itself comes from the server (WeatherFX) when it lands
local function warnStrike()
	local at, when = weather:GetAttribute("StrikePos"), weather:GetAttribute("StrikeT")
	if typeof(at) ~= "Vector3" or typeof(when) ~= "number" then return end
	local left = when - Ocean.Now()
	if left < 0.1 or left > 10 then return end
	local p = part(folder, Vector3.new(Disasters.STRIKE_R * 1.4, 5, Disasters.STRIKE_R * 1.4))
	local sparks = emitter(p, Tex.Bolt4[1], {FlipbookLayout = Enum.ParticleFlipbookLayout.Grid4x4, FlipbookMode = Enum.ParticleFlipbookMode.Random,
		Color = ColorSequence.new(Color3.fromRGB(206, 220, 240)), LightEmission = 0.6, LightInfluence = 0, Size = seq(0, 1.2, 1, 2.6),
		Transparency = seq(0, 0.35, 1, 1), Lifetime = NumberRange.new(0.08, 0.16), Speed = NumberRange.new(0, 2), Rotation = NumberRange.new(0, 360)})
	local lamp = Instance.new("PointLight")
	lamp.Color, lamp.Range, lamp.Brightness, lamp.Shadows = Color3.fromRGB(190, 208, 240), 26, 0, false
	lamp.Parent = p
	local hiss = loop("Strike", p, 14, 160, 1.5)
	hiss:SetAttribute("Warn", true)
	local conn
	conn = RunService.Heartbeat:Connect(function()
		local k = 1 - (when - Ocean.Now()) / left   -- 0 at the first hiss, 1 as it lands
		if k < 1 then
			p.CFrame = CFrame.new(at.X, Ocean.GetHeight(at.X, at.Z) + 2.5, at.Z)
			sparks.Rate = (10 + 50 * k * k) * FxQ.Scale()
			lamp.Brightness = 2.5 * k * k * (0.6 + 0.4 * math.noise(os.clock() * 14, 0.5))
			hiss.Volume, hiss.PlaybackSpeed = 0.35 + 0.9 * k, 1.5 + 0.9 * k
			return
		end
		conn:Disconnect()
		p:Destroy()
		-- struck: a second without hands; whoever moved off feels nothing
		local char = player and player.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		if root and root.Position.Y > -8 and root.Position.Y < 40
			and (Vector2.new(root.Position.X - at.X, root.Position.Z - at.Z)).Magnitude < Disasters.STRIKE_R then
			Controls.Hold("Struck", true)
			CamFX.Punch(6, 0.05, 0.7)
			Sfx.Buzz("Heavy")
			task.delay(1.1, Controls.Hold, "Struck", false)
		end
	end)
end
weather:GetAttributeChangedSignal("StrikeT"):Connect(warnStrike)

-- ================================================================ every frame
local rig, step, key = nil :: Folder?, nil :: Step?, ""
RunService.RenderStepped:Connect(function()
	local S = Ocean.GetEvent()
	local cam = workspace.CurrentCamera
	local cp = cam.CFrame.Position
	-- darker the deeper you are in the storm; the eye is bright
	local storm = S.active and Ocean.GetStorm(cp.X, cp.Z) or 0
	local eye = 0
	if S.kind == "Hurricane" then eye = Disasters.Eye((Vector2.new(cp.X - S.x, cp.Z - S.z)).Magnitude / S.r) * S.s end
	grade.Brightness = -0.12 * storm + 0.05 * eye
	grade.Saturation = -0.3 * storm + 0.06 * eye
	grade.Contrast = 0.06 * storm
	grade.TintColor = Color3.new(1, 1, 1):Lerp(Color3.fromRGB(196, 206, 222), storm)

	local level = FxQ.Level()
	local want = S.active and S.kind .. S.seed .. "_" .. level or ""
	if want ~= key then
		key = want
		if rig then rig:Destroy() end
		rig, step = nil, nil
		if S.active and RIGS[S.kind] then
			local m = Instance.new("Folder")
			m.Name = S.kind
			m.Parent = folder
			rig, step = m, RIGS[S.kind](m, level, FxQ.Scale())
		end
	end
	if step then step(S, cp) end
end)
