--!strict
-- FishingClient: rod fishing V2, client side (vault "Fishing System"). Presentation and input only; the server
-- (FishingServer) decides every outcome.
--   Every player who fishes (drawn the same way for you and for others, from their Player attributes):
--     the cast (draw back with the power, whip forward, release, follow-through) on the R6 joints, fishing / fighting poses,
--     the rod flexing with the tension and the crank turning, the line coloured by tension, hook + bait, splashes, sounds.
--   Each rod casts in its own style (STYLES, keyed by FishingConfig.Rods[].Cast.Style).
--   You: input (hold = charge / reel, Ctrl = give line / drop the sinker, X = cut), the underwater camera that follows the hook and
--     the hooked fish, and a minimal UI: the power gauge, tension as line colour + a soft screen-edge glow, one quiet
--     cue line, the catch card (no event shouts). No depth / line / state panel (V2 overhaul brief).
--   Depth modes (Player attribute FishMode): Shallow draws a bobber on this client's waves with the bait on a leader under
--     it (it dips when a fish noses the bait); Deep draws a sinker above the hook. The plaque left of the hotbar shows the
--     mode and switches it (click / tap, Q, D-pad up) before the cast only (greyed while the line is out). The underwater camera runs in Deep mode only; in Shallow mode you
--     keep your own camera. A gold "?" floats over the bobber (or the hook) from the hook-up until the reel first turns.
--   Gear tiles (2026-11-18), a deck of sheets behind the depth plaque that fans out above it on hover: BAIT and HOOK
--     LIGHT open the Rod Rack on that page (live bait, the LIVE tile and key L, was removed 2026-12-08). The hook light's
--     lamp hangs on every fisher's hook (attribute GearLight).
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local CAS = game:GetService("ContextActionService")
local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")
local RS = game:GetService("ReplicatedStorage")

local F = require(RS:WaitForChild("FishingConfig")) :: any
local UI = require(RS:WaitForChild("UITheme")) :: any
local Rarity = require(RS:WaitForChild("Rarity")) :: any
local CatchFX = require(RS:WaitForChild("CatchFX")) :: any
local CatchOdds = require(RS:WaitForChild("CatchOdds")) :: any   -- (2026-12-10) reveal tier of a catch
local RodFX = require(RS:WaitForChild("RodFX")) :: any   -- the rods' own effects (cast, flight, landing, catch, passive)
local FishBuilder = require(RS:WaitForChild("FishBuilder")) :: any
local RodModels = require(RS:WaitForChild("RodModels")) :: any
local Gear = require(RS:WaitForChild("GearConfig")) :: any
local Sfx = require(RS:WaitForChild("Sfx")) :: any
local RodVoices = require(RS:WaitForChild("RodVoices")) :: any
local CamFX = require(RS:WaitForChild("CamFX")) :: any
local Splash = require(RS:WaitForChild("Splash")) :: any   -- (2026-12-06 game feel: one sound per event, vault "Game Feel Overhaul Plan" F1)
local R6Pose = require(RS:WaitForChild("R6Pose")) :: any
local RodHold = require(RS:WaitForChild("RodHold")) :: any   -- how a late / endgame rod is held with no line out
local HeartstarFlight = require(RS:WaitForChild("HeartstarFlight")) :: any   -- a winged rod's wings and hover (rod def Wings = true)
local OceanSurface = require(RS:WaitForChild("OceanSurface")) :: any
local CaveWater = require(RS:WaitForChild("CaveWater")) :: any
local BoatsRS = RS:WaitForChild("Boats")
local BoatPhysics = require(BoatsRS:WaitForChild("BoatPhysics")) :: any
local BoatFX = require(BoatsRS:WaitForChild("BoatFX")) :: any
local remote = RS:WaitForChild(F.Remote) :: RemoteEvent
local OceanAssets = RS:WaitForChild("OceanAssets")
local Tex = OceanAssets:WaitForChild("TextureIds")
local WeatherSounds = OceanAssets:WaitForChild("WeatherSounds")
local hooksFolder = workspace:WaitForChild("FishingHooks")

local player = Players.LocalPlayer
local cam = workspace.CurrentCamera
local C = UI.Color
local UP = Vector3.yAxis
local CENTER = Enum.TextXAlignment.Center
local ACTIVE = { Cast = true, Sink = true, Fight = true, Land = true, Snap = true }

local function now(): number return workspace:GetServerTimeNow() end
local function flat(v: Vector3): Vector3 return Vector3.new(v.X, 0, v.Z) end
local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end
local function easeOut(t: number, pow: number?): number return 1 - (1 - math.clamp(t, 0, 1)) ^ (pow or 3) end
-- the sea as Ocean3DClient draws it
-- y: the point's height; inside the cavern under Frostholm the swamp's own level (CaveWater) instead of the sea
local function surfaceY(x: number, z: number, y: number?): number
	local cave = y and CaveWater.At(Vector3.new(x, y, z))
	if cave then return cave end
	return (OceanSurface.Get and OceanSurface.Get(x, z)) or BoatPhysics.WaterHeight(x, z)
end
-- power 0 -> 1 -> 0 while the button is held (same formula on every client)
local function powerAt(age: number): number
	local x = math.max(age, 0) / F.ChargeTime
	return 1 - math.abs((x % 2) - 1)
end

-- ================================================================ FX helpers (BoatClient's splash recipe)
local fxFolder = Instance.new("Folder")
fxFolder.Name = "FishingFX_Local"
fxFolder.Parent = workspace
local function fxPart(name: string): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
	p.Transparency = 1
	p.Size = Vector3.one * 0.2
	p.Parent = fxFolder
	return p
end
local fxAnchor = fxPart("FxAnchor")   -- attachments on it: attachment CFrame = world CFrame
fxAnchor.CFrame = CFrame.identity
local function newAtt(name: string?): Attachment
	local a = Instance.new("Attachment")
	if name then a.Name = name end
	a.Parent = fxAnchor
	return a
end

local DROP = (BoatFX.Textures.Spray ~= "" and BoatFX.Textures.Spray) or "rbxasset://textures/particles/smoke_main.dds"
local RING_TEX = Tex:GetAttribute("RippleRing") :: string?
local BUBBLE = Tex:GetAttribute("Bubble") :: string?

type Ring = { b: Beam, a0: Attachment, a1: Attachment, pos: Vector3, t: number, life: number, s0: number, s1: number, alpha: number }
local rings: { Ring } = {}
local ringPool: { Ring } = {}
local function ring(pos: Vector3, s0: number, s1: number, life: number, alpha: number)
	if not RING_TEX then return end
	local q = table.remove(ringPool)
	if not q then
		local a0, a1 = newAtt(), newAtt()
		local b = Instance.new("Beam")
		b.Attachment0, b.Attachment1 = a0, a1
		b.Texture = RING_TEX
		b.TextureMode = Enum.TextureMode.Stretch
		b.FaceCamera, b.Segments, b.ZOffset = false, 1, 1
		b.LightEmission, b.LightInfluence = 0.08, 0.7
		b.Color = ColorSequence.new(Color3.fromRGB(190, 206, 212))
		b.Parent = fxAnchor
		q = { b = b, a0 = a0, a1 = a1, pos = pos, t = 0, life = 1, s0 = 0, s1 = 0, alpha = 0 }
	end
	local r = q :: Ring
	r.pos, r.t, r.life, r.s0, r.s1, r.alpha = pos, 0, life, s0, s1, alpha
	r.b.Enabled = true
	table.insert(rings, r)
end
local function stepRings(dt: number)
	for i = #rings, 1, -1 do
		local q = rings[i]
		q.t += dt
		local k = q.t / q.life
		if k >= 1 then
			q.b.Enabled = false
			table.remove(rings, i)
			table.insert(ringPool, q)
		else
			local s = q.s0 + (q.s1 - q.s0) * (1 - (1 - k) ^ 2)
			local c = Vector3.new(q.pos.X, surfaceY(q.pos.X, q.pos.Z, q.pos.Y) + 0.07, q.pos.Z)
			q.a0.CFrame = CFrame.fromMatrix(c - Vector3.xAxis * s * 0.5, Vector3.xAxis, Vector3.zAxis)
			q.a1.CFrame = CFrame.fromMatrix(c + Vector3.xAxis * s * 0.5, Vector3.xAxis, Vector3.zAxis)
			q.b.Width0, q.b.Width1 = s, s
			q.b.Transparency = NumberSequence.new(1 - q.alpha * (1 - k))
		end
	end
end

local soundIds: { [string]: string } = {}
for k, v in F.Sounds do soundIds[k] = v end
for _, n in { "Splash", "SplashSmall" } do
	local s = WeatherSounds:FindFirstChild(n)
	if s and s:IsA("Sound") then soundIds[n] = s.SoundId end
end
-- positional one-shot (everyone hears other players' fishing at about 0.7x)
local function playAt(name: string, where: Vector3 | Attachment, vol: number, pitch: number?)
	local id = soundIds[name]
	if not id or id == "" then return end
	local s = Instance.new("Sound")
	s.SoundId, s.Volume, s.PlaybackSpeed = id, vol, pitch or 1
	s.SoundGroup = SoundService:FindFirstChild("SFX") :: SoundGroup?
	s.RollOffMode = Enum.RollOffMode.InverseTapered
	s.RollOffMinDistance, s.RollOffMaxDistance = 10, 140
	if typeof(where) == "Vector3" then
		local p = fxPart("Sound")
		p.CFrame = CFrame.new(where)
		s.Parent = p
		Debris:AddItem(p, 5)
	else
		s.Parent = where
		Debris:AddItem(s, 5)
	end
	s:Play()
end
-- your own cues: 2D
local function playLocal(name: string, vol: number, pitch: number?)
	local id = soundIds[name]
	if not id or id == "" then return end
	local s = Instance.new("Sound")
	s.SoundId, s.Volume, s.PlaybackSpeed = id, vol, pitch or 1
	s.Parent = SoundService
	SoundService:PlayLocalSound(s)
	Debris:AddItem(s, 5)
end

local function splash(pos: Vector3, count: number, speed: number, sound: string?, vol: number?, pitch: number?, air: boolean?)
	if not air then pos = Vector3.new(pos.X, surfaceY(pos.X, pos.Z, pos.Y), pos.Z) end   -- (air: drops off a leaping fish)
	if not air then Splash.Plankton(pos, count * 0.6) end   -- V7: stirred water glows at night
	local p = fxPart("Splash")
	p.CFrame = CFrame.new(pos)
	local a = Instance.new("Attachment")
	a.Parent = p
	local pe = Instance.new("ParticleEmitter")
	pe.Texture = DROP
	pe.Color = ColorSequence.new(Color3.fromRGB(222, 232, 236), Color3.fromRGB(190, 208, 214))
	pe.LightEmission, pe.LightInfluence, pe.ZOffset = 0.12, 0.35, 3
	pe.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.12), NumberSequenceKeypoint.new(1, 0.34) })
	pe.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 1) })
	pe.Lifetime = NumberRange.new(0.35, 0.7)
	pe.Speed = NumberRange.new(speed * 0.6, speed)
	pe.SpreadAngle = Vector2.new(35, 35)
	pe.Acceleration = Vector3.new(0, -50, 0)
	pe.Rotation = NumberRange.new(0, 360)
	pe.Rate = 0
	pe.EmissionDirection = Enum.NormalId.Top
	pe.Parent = a
	pe:Emit(count)
	Debris:AddItem(p, 2)
	if sound then playAt(sound, pos, vol or 0.4, pitch) end
	if not air then ring(pos, 0.4, 1.2 + speed * 0.25, 1.1, 0.7) end
end

local function bubbles(pos: Vector3, n: number)
	if not BUBBLE then return end
	local p = fxPart("Bubbles")
	p.CFrame = CFrame.new(pos)
	local a = Instance.new("Attachment")
	a.Parent = p
	local pe = Instance.new("ParticleEmitter")
	pe.Texture = BUBBLE
	pe.Rate = 0
	pe.Lifetime = NumberRange.new(0.8, 1.6)
	pe.Speed = NumberRange.new(2, 5)
	pe.SpreadAngle = Vector2.new(180, 180)
	pe.Acceleration = Vector3.new(0, 6, 0)
	pe.Drag = 2
	pe.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 0.3) })
	pe.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 1) })
	pe.Parent = a
	pe:Emit(n)
	Debris:AddItem(p, 2.5)
end

local function sparks(pos: Vector3, n: number)   -- an electric fish's jolt
	local p = fxPart("Sparks")
	p.CFrame = CFrame.new(pos)
	local a = Instance.new("Attachment")
	a.Parent = p
	local pe = Instance.new("ParticleEmitter")
	pe.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	pe.Color = ColorSequence.new(Color3.fromRGB(170, 230, 255), Color3.fromRGB(90, 160, 255))
	pe.LightEmission, pe.LightInfluence = 1, 0
	pe.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 0) })
	pe.Lifetime = NumberRange.new(0.15, 0.35)
	pe.Speed = NumberRange.new(6, 14)
	pe.SpreadAngle = Vector2.new(180, 180)
	pe.Rate = 0
	pe.Parent = a
	pe:Emit(n)
	local l = Instance.new("PointLight")
	l.Color, l.Range, l.Brightness, l.Shadows = Color3.fromRGB(150, 210, 255), 16, 3, false
	l.Parent = p
	TweenService:Create(l, TweenInfo.new(0.35), { Brightness = 0 }):Play()
	Debris:AddItem(p, 1)
end

local function inkCloud(pos: Vector3)   -- a cuttlefish's ink
	local p = fxPart("Ink")
	p.CFrame = CFrame.new(pos)
	local a = Instance.new("Attachment")
	a.Parent = p
	local pe = Instance.new("ParticleEmitter")
	pe.Texture = "rbxasset://textures/particles/smoke_main.dds"
	pe.Color = ColorSequence.new(Color3.fromRGB(18, 16, 24))
	pe.LightInfluence, pe.LightEmission = 0.3, 0
	pe.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.5), NumberSequenceKeypoint.new(1, 6) })
	pe.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.15), NumberSequenceKeypoint.new(1, 1) })
	pe.Lifetime = NumberRange.new(2.5, 4)
	pe.Speed = NumberRange.new(1, 3)
	pe.Drag = 1.5
	pe.SpreadAngle = Vector2.new(180, 180)
	pe.Rate = 0
	pe.Parent = a
	pe:Emit(24)
	Debris:AddItem(p, 5)
end

local shakeAmp = 0   -- your camera: a short jolt (decays in cameraStep)
local function shakeCam(amp: number) shakeAmp = math.max(shakeAmp, amp) end

-- ================================================================ hook + bait
-- The Blender hook (ReplicatedStorage.FishingGear.Hook: eye loop, shank, bend, barbed point; RodModels.Gear) in the model's
-- own space, pivot = origin; three steel blocks stand in until it exists. HOOK_EYE = the eye's top (where the line ties),
-- HOOK_BEND = the bend (sits in a hooked fish's mouth), both in model units (x HOOK_SCALE in the world).
local HOOK_SCALE = 2.2   -- stylised: at the fishing camera's ~10 studs a life-size hook is a speck
local HOOK_EYE, HOOK_BEND = 0.29, -0.24
local BOB_TOP, BOB_EYE = 0.46, 0.64   -- the bobber's line clip above / leader eyelet below its waterline pivot (gear_bobber2)
-- the sinker (gear_gen.gear_sinker, pivot = its centre): SINK_GAP = its centre back from the hook's eye along the line
-- (clears the hook light, which hangs 0.48 above the eye: hookLampFor)
local SINK_GAP = 0.95
local function makeHook(): Model
	local m = Instance.new("Model")
	m.Name = "Hook"
	local function block(name: string, size: Vector3, cf: CFrame, color: Color3, mat: Enum.Material?): Part
		local p = Instance.new("Part")
		p.Name, p.Size, p.CFrame, p.Color = name, size, cf, color
		p.Material = mat or Enum.Material.SmoothPlastic
		p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
		p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
		p.Parent = m
		return p
	end
	local steel, worm = Color3.fromRGB(176, 184, 188), Color3.fromRGB(184, 100, 92)
	local root = block("Root", Vector3.one * 0.05, CFrame.identity, steel)
	root.Transparency = 1
	m.PrimaryPart = root
	local gear = RS:FindFirstChild("FishingGear")
	local mesh = gear and gear:FindFirstChild("Hook")
	local mp = mesh and mesh:FindFirstChildWhichIsA("MeshPart")
	if mp then
		local c = mp:Clone()
		c.Anchored, c.CanCollide, c.CanQuery, c.CanTouch, c.CastShadow = true, false, false, false, false
		c.Parent = m
	else
		block("Shank", Vector3.new(0.05, 0.5, 0.05), CFrame.new(0, 0.04, 0), steel)
		block("Bend", Vector3.new(0.05, 0.05, 0.2), CFrame.new(0, -0.24, 0.07), steel)
		block("Point", Vector3.new(0.05, 0.2, 0.05), CFrame.new(0, -0.14, 0.15), steel)
	end
	-- worm: three segments threaded on the point and the bend (FishingClient sets their CFrames)
	for i = 1, 3 do
		block("Worm" .. i, Vector3.new(0.07, 0.07, 0.15), CFrame.new(0, -0.1 - i * 0.1, 0.1), worm)
	end
	return m
end
-- worm segments along the wire (model units): up the point, round the bend, then a free tail; angle = tilt about X
-- (0 = lying along +Z, -90 deg = upright)
local WORM_AT = { { Vector3.new(0, -0.12, 0.147), math.rad(-90) }, { Vector3.new(0, -0.255, 0.125), math.rad(-45) },
	{ Vector3.new(0, -0.3, 0.03), math.rad(20) } }

-- Depth-mode gear (FishingConfig.Modes): the Shallow bobber and the Deep sinker. The Blender meshes come from
-- ReplicatedStorage.FishingGear (FishingServer builds it); these part stand-ins cover the seconds before it exists
-- and a mesh that fails to load. Pivots: the bobber's at its waterline, the sinker's at its centre; both stand on +Y.
local function gearPart(m: Model, size: Vector3, cf: CFrame, color: Color3, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Shape = shape or Enum.PartType.Block
	p.Size, p.CFrame, p.Color, p.Material = size, cf, color, Enum.Material.SmoothPlastic
	p.Parent = m
	return p
end
local GEAR_FALLBACK = {
	Bobber = function(m: Model)
		m.PrimaryPart = gearPart(m, Vector3.one * 0.62, CFrame.new(0, -0.08, 0), Color3.fromRGB(226, 220, 204), Enum.PartType.Ball)
		gearPart(m, Vector3.one * 0.6, CFrame.new(0, 0.1, 0), Color3.fromRGB(196, 52, 40), Enum.PartType.Ball)
		gearPart(m, Vector3.new(0.05, 0.45, 0.05), CFrame.new(0, 0.6, 0), Color3.fromRGB(40, 34, 30))
	end,
	Sinker = function(m: Model)
		m.PrimaryPart = gearPart(m, Vector3.new(0.26, 0.4, 0.26), CFrame.Angles(0, math.rad(45), 0), Color3.fromRGB(70, 72, 76))
	end,
}
local function makeGear(name: string): Model
	local folder = RS:FindFirstChild("FishingGear")
	local t = folder and folder:FindFirstChild(name)
	local m: Model
	if t and t:IsA("Model") then
		m = t:Clone()
	else
		m = Instance.new("Model")
		GEAR_FALLBACK[name](m)
	end
	m.Name = name
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") then d.Anchored, d.CanCollide, d.CanQuery, d.CanTouch, d.CastShadow = true, false, false, false, false end
	end
	m.Parent = fxFolder
	m:PivotTo(CFrame.new(0, -1e4, 0))
	return m
end
-- stand +Y along `up` at `pos` (any spin about it)
local function upCF(pos: Vector3, up: Vector3): CFrame
	local right = up:Cross(Vector3.zAxis)
	right = right.Magnitude > 0.1 and right.Unit or Vector3.xAxis
	return CFrame.fromMatrix(pos, right, up)
end

-- ================================================================ every fishing player's visuals
type Vis = {
	handPos: Vector3?, leftAt: Vector3?, lean: number, twist: number, shown: any, weight: number, line: Beam, l0: Attachment, l1: Attachment, hook: Model, hookPos: Vector3?,
	state: string?, t: number, castFrom: Vector3?, landed: boolean, pitch: number, pitchVel: number, voice: any?, rushEnd: number?,
	crank: number, crankSpin: number, tens: number, castLean: number, reelW: number, flex: number, reelSound: Sound?, zipSound: Sound?, fishVis: Model?, fishModel: Instance?, wasFleeing: boolean,
	lastPos: Vector3, castWind: any, lastPose: any, zap: number?, ink: number?, above: boolean?, rodFX: any, trailT: number,
	flexV: number, stance: number, castTwist: number, idleSince: number, walkPh: number, sfxSwish: boolean, sfxLine: boolean,
	creaked: boolean, leftW: number, moveW: number, caughtFX: boolean, holdL: number?, holdAt: Vector3?,
	rodTool: Tool?, fishing: boolean, wantHandle: CFrame?, lastFull: CFrame?, tF1: CFrame?, tF2: CFrame?, tCrank: CFrame?,
	sv: { [string]: number }, lookAt: Vector3?, headNod: number, headT: number?, headP: number, headY: number,
	bobber: Model, sinker: Model, leader: Beam, d0: Attachment, d1: Attachment, spray: ParticleEmitter, sprayAt: Attachment,
	nib: number, nibRing: number, dripAt: number?, sprayT: number?, thrashAt: number?, bobPos: Vector3?, sag: number, sagV: number, lineTip: Vector3?, bobY: number?, bobV: number, bobUp: Vector3?,
	mark: boolean, markAt: Attachment, markGui: BillboardGui, markScale: UIScale, markBang: TextLabel, markAsk: TextLabel,
	markRing: Frame, markRingStroke: UIStroke, markPaint: (Color3) -> (), markRarity: string?,
}
local vis: { [Player]: Vis } = {}
local localChargeStart = 0   -- your own charge starts the moment you press (the server's FishT arrives later)
local localAim: Vector3? = nil

local function newVis(): Vis
	local line = Instance.new("Beam")
	local l0, l1 = newAtt(), newAtt()
	line.Attachment0, line.Attachment1 = l0, l1
	line.Width0, line.Width1 = 0.032, 0.024
	line.FaceCamera, line.Segments = true, 32
	line.LightEmission, line.LightInfluence = 0.35, 0.4
	line.Transparency = NumberSequence.new(0.1)
	line.Enabled = false
	line.Parent = fxAnchor
	local hook = makeHook()
	hook:ScaleTo(HOOK_SCALE)
	hook.Parent = fxFolder
	-- the leader: the bobber's eyelet -> the hook's eye (Shallow), straight under the bait's weight
	local leader = Instance.new("Beam")
	local d0, d1 = newAtt(), newAtt()
	leader.Attachment0, leader.Attachment1 = d0, d1
	leader.Width0, leader.Width1 = 0.024, 0.022
	leader.FaceCamera, leader.Segments = true, 1
	leader.LightEmission, leader.LightInfluence = 0.35, 0.4
	leader.Color = ColorSequence.new(Color3.fromRGB(232, 228, 216))
	leader.Transparency = NumberSequence.new(0.15)
	leader.Enabled = false
	leader.Parent = fxAnchor
	-- tension spray: droplets torn off where a taut line cuts the surface
	local sprayAt = newAtt("Spray")
	local spray = Instance.new("ParticleEmitter")
	spray.Texture = DROP
	spray.Color = ColorSequence.new(Color3.fromRGB(222, 232, 236), Color3.fromRGB(190, 208, 214))
	spray.LightEmission, spray.LightInfluence, spray.ZOffset = 0.12, 0.35, 2
	spray.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.08), NumberSequenceKeypoint.new(1, 0.22) })
	spray.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 1) })
	spray.Lifetime = NumberRange.new(0.25, 0.5)
	spray.Speed = NumberRange.new(2.5, 5)
	spray.SpreadAngle = Vector2.new(30, 30)
	spray.Acceleration = Vector3.new(0, -40, 0)
	spray.EmissionDirection = Enum.NormalId.Top
	spray.Rate = 0
	spray.Parent = sprayAt
	-- bite mark over the bobber (Deep: the hook) from the hook-up until the reel first turns: a round dark badge with a rim
	-- and a "!" (Deep: "?") in the hooked fish's rarity colour (markPaint, Rarity.Info), and a ring that opens once at the
	-- pop-in. Studs-sized with a pixel floor, so it reads from the shore and up close; drawn on top.
	local markAt = newAtt("BiteMark")
	local markGui = Instance.new("BillboardGui")
	markGui.Name = "BiteMark"
	markGui.Size = UDim2.new(3, 26, 3, 26)
	markGui.AlwaysOnTop, markGui.LightInfluence, markGui.MaxDistance, markGui.Enabled = true, 0, 220, false
	markGui.Parent = markAt
	local box = UI.New("Frame", markGui, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 })
	local markScale = UI.New("UIScale", box, { Scale = 1 })
	local function disc(color: Color3, transparency: number): (Frame, UIStroke)
		local f = UI.New("Frame", box, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.56, 0.56), BackgroundColor3 = color, BackgroundTransparency = transparency })
		UI.New("UICorner", f, { CornerRadius = UDim.new(0.5, 0) })
		return f, UI.Stroke(f, C.cream, 0, 2)
	end
	local ring, ringStroke = disc(C.well, 1)
	local _, rim = disc(C.well, 0)
	local function glyph(name: string, text: string): TextLabel
		return UI.Label(box, text, 14, C.cream, UI.Font.Title, { Name = name, AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(0.42, 0.42), TextScaled = true, TextXAlignment = CENTER })
	end
	local ask, bang = glyph("Ask", "?"), glyph("Bang", "!")
	bang.Visible = false
	local function markPaint(c: Color3)
		rim.Color, ringStroke.Color, ask.TextColor3, bang.TextColor3 = c, c, c, c
	end
	return {
		markRing = ring, markRingStroke = ringStroke, markPaint = markPaint, markRarity = nil,
		bobber = makeGear("Bobber"), sinker = makeGear("Sinker"), leader = leader, d0 = d0, d1 = d1, spray = spray, sprayAt = sprayAt,
		nib = 0, nibRing = 0, bobPos = nil, sag = 0, sagV = 0, lineTip = nil, bobY = nil, bobV = 0, bobUp = nil,
		mark = false, markAt = markAt, markGui = markGui, markScale = markScale, markBang = bang, markAsk = ask,
		handPos = nil, leftAt = nil, lean = 0, twist = 0, shown = nil, weight = 0, line = line, l0 = l0, l1 = l1, hook = hook, hookPos = nil,
		state = nil, t = 0, castFrom = nil, landed = false, pitch = 40, pitchVel = 0, crank = 0, crankSpin = 0, reelW = 0, flex = 0,
		tens = 0, castLean = 0, reelSound = nil, zipSound = nil, fishVis = nil, fishModel = nil, wasFleeing = false, lastPos = Vector3.zero,
		castWind = nil, lastPose = nil, zap = nil, ink = nil, above = nil, rodFX = nil, trailT = 0,
		flexV = 0, stance = 0, castTwist = 0, idleSince = 0, walkPh = 0, sfxSwish = true, sfxLine = true, creaked = false, leftW = 1, moveW = 0, caughtFX = true,
		rodTool = nil, fishing = false, wantHandle = nil, lastFull = nil, tF1 = nil, tF2 = nil, tCrank = nil,
		sv = {}, lookAt = nil, headNod = 0, headT = nil, headP = 0, headY = 0,
		liveFish = nil, liveSp = nil, hookLamp = nil, hookLampId = nil,
	}
end

local function dropVis(p: Player)
	local v = vis[p]
	if not v then return end
	for _, inst in { v.line, v.l0, v.l1, v.hook, v.reelSound, v.zipSound, v.bobber, v.sinker, v.leader, v.d0, v.d1, v.sprayAt, v.markAt } do
		if inst then (inst :: Instance):Destroy() end
	end
	if v.liveFish then v.liveFish:Destroy() end
	if v.hookLamp then v.hookLamp:Destroy() end
	vis[p] = nil
end

-- the fishing light on the hook (GearConfig "Light", player attribute GearLight): the lamp from
-- ReplicatedStorage.GearPreviews.Light.<id> (server-built Blender housing, lens in the light's colour), scaled like the
-- hook. Pivot = the clamp on the line, -Y = down the line to the bait.
local LAMP_SCALE = 0.55   -- x HOOK_SCALE (0.85 dwarfed the hook, 2026-11-18 check)
local function hookLampFor(vv: any, id: string): Model?
	if vv.hookLampId == id and vv.hookLamp then return vv.hookLamp end
	local folder = RS:FindFirstChild("GearPreviews")
	local src = folder and folder:FindFirstChild("Light")
	src = src and src:FindFirstChild(id)
	if not src then return nil end   -- not built yet: try again next frame
	if vv.hookLamp then vv.hookLamp:Destroy() end
	local m = src:Clone() :: Model
	m:ScaleTo(HOOK_SCALE * LAMP_SCALE)
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") then d.CanCollide, d.CanQuery, d.CanTouch, d.CastShadow = false, false, false, false end
	end
	m.Name = "HookLamp"
	m.Parent = fxAnchor
	vv.hookLamp, vv.hookLampId = m, id
	return m
end

-- live bait (player attribute LiveBait = species, set by the server; key L): the fish, scaled down to bait size, hangs
-- on the hook by its mouth and wriggles. Every client draws every fisher's, like the worm.
local LIVE_LEN = 0.85  -- studs, nose to tail, on the hook (1.1 dwarfed the hook in the 2026-11-18 check)
local function liveFishFor(vv: any, species: string?): Model?
	if vv.liveSp == species then return vv.liveFish end
	if vv.liveFish then vv.liveFish:Destroy() end
	vv.liveFish, vv.liveSp = nil, species
	local m = species and FishBuilder.Get(species)
	if not m then return nil end
	local _, size = m:GetBoundingBox()
	pcall(function() m:ScaleTo(m:GetScale() * LIVE_LEN / math.max(size.X, size.Z, 0.1)) end)
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored, d.CanCollide, d.CanQuery, d.CanTouch, d.CastShadow = true, false, false, false, false
		end
	end
	m.Name = "LiveBait"
	m.Parent = fxAnchor
	vv.liveFish = m
	return m
end

-- Rod poses in the character's flat frame: grip position (studs, X right, Y up, -Z forward), rod pitch (degrees,
-- 0 = level, 90 = straight up, more = back over the shoulder), yaw (degrees added to the aim, + = to the left) and
-- roll (degrees about the rod).
type Pose = { pos: Vector3, pitch: number, yaw: number, roll: number }
local function P(x: number, y: number, z: number, pitch: number, yaw: number?, roll: number?): Pose
	return { pos = Vector3.new(x, y, z), pitch = pitch, yaw = yaw or 0, roll = roll or 0 }
end
local function lerpPose(a: Pose, b: Pose, k: number): Pose
	local dy = ((b.yaw - a.yaw + 180) % 360) - 180   -- the short way round
	local dr = ((b.roll - a.roll + 180) % 360) - 180   -- roll too: a hold's twirl ends a full turn on (RodHold)
	return { pos = a.pos:Lerp(b.pos, k), pitch = a.pitch + (b.pitch - a.pitch) * k, yaw = a.yaw + dy * k, roll = a.roll + dr * k }
end
local function addPose(a: Pose, dpos: Vector3, dpitch: number, dyaw: number?, droll: number?): Pose
	return { pos = a.pos + dpos, pitch = a.pitch + dpitch, yaw = a.yaw + (dyaw or 0), roll = a.roll + (droll or 0) }
end
-- grips held in toward the body's middle, so the left hand reaches the butt (an R6 arm reaches ~1.58 from the shoulder)
local HOLD = P(0.3, 0.35, -1.25, 40)
local LIFT = P(0.35, 1.3, -0.9, 62)   -- not upright: the tip stays out in front, so the hanging fish clears the rod
-- reeling: the rod comes down and in, the reel in front of the belly, so the left hand reaches the crank (mirrored to
-- the rod's left). The torso turns right and leans in (REEL_TWIST / REEL_LEAN) to bring the left shoulder to it, and
-- turns REEL_FOLLOW of the way round with the rod toward the hook (measured: a hook 60 deg off to the side left the
-- knob 0.5 studs past the hand one way and the arm 0.8 through it the other). The whole fight is in this stance, the
-- left hand on the crank: letting go of the reel only stops the crank and lifts the tip, so feathering does not flap.
local REEL = P(-0.1, -0.1, -0.6, 30)
local REEL_FIGHT = P(-0.05, 0.05, -0.65, 48)
local REEL_TWIST, REEL_LEAN, REEL_FOLLOW = math.rad(-15), math.rad(-6), 0.75

-- easing for a key: how the pose arrives at it
local EASE = {
	inOut = function(k: number): number return k < 0.5 and 4 * k * k * k or 1 - (-2 * k + 2) ^ 3 / 2 end,   -- the whip
	out = function(k: number): number return easeOut(k, 2) end,
	out3 = function(k: number): number return easeOut(k, 3) end,
	inQ = function(k: number): number return k ^ 3 end,                                            -- a slam
	sine = function(k: number): number return 0.5 - 0.5 * math.cos(math.pi * k) end,
}

-- Each rod's cast (FishingConfig.Rods[].Cast.Style). Wind0 -> Wind1 = the draw while charging (by power); Flourish
-- adds motion while held; Keys = { time after letting go, pose (or "wind" = the drawn pose), easing in }. The key at
-- the rod's Cast.Release is where the line leaves the tip. After the last key the rod settles back to HOLD.
-- Body (2026-11-21, user: "enhance casting animation"): every cast is thrown with the whole body, not only long ones.
-- Draw = degrees the body leans back at full draw (negative = forward), Follow = the lean at the end of the throw
-- (negative = forward), Turn = shoulder turn at full draw (negative = right shoulder back); the throw unwinds it to
-- -Turn * 0.6. Long casts still add their own extra lean on top (CastLong).
local STYLES: { [string]: any } = {
	-- Driftwood: a slow two-handed overhead lob
	Lob = { Body = { Draw = 11, Follow = -9, Turn = -12 }, Wind0 = P(0.6, 1.0, -0.6, 82), Wind1 = P(0.75, 1.95, 0.5, 135),
		Keys = { { 0.12, "back", "out" }, { 0.3, P(0.5, 1.45, -1.65, 28), "inOut" }, { 0.5, P(0.45, 0.75, -1.8, -4), "out" },
			{ 0.78, P(0.45, 0.55, -1.7, -12), "out" } } },
	-- Copperline: a side-arm flick across the body
	Flick = { Body = { Draw = 4, Follow = -6, Turn = -20 }, Wind0 = P(0.9, 0.6, -0.7, 32, -45), Wind1 = P(1.25, 0.75, 0.1, 22, -110, -45),
		Keys = { { 0.05, "back", "out" }, { 0.15, P(0.6, 0.9, -1.6, 18, 10, -15), "inOut" }, { 0.3, P(0.25, 0.65, -1.6, 6, 38, 5), "out" },
			{ 0.6, P(0.4, 0.5, -1.55, 12, 12), "out3" } } },
	-- Reefrunner: short draw, a hard snap and a quivering stop
	Snap = { Body = { Draw = 8, Follow = -12, Turn = -8 }, Wind0 = P(0.6, 1.1, -0.5, 95), Wind1 = P(0.72, 1.7, 0.2, 118),
		Keys = { { 0.04, "back", "out" }, { 0.11, P(0.5, 1.3, -1.7, 22), "inQ" }, { 0.17, P(0.5, 1.1, -1.75, 2), "out" },
			{ 0.24, P(0.5, 1.15, -1.72, 13), "out" }, { 0.32, P(0.5, 1.1, -1.72, 5), "out" }, { 0.55, P(0.5, 0.8, -1.6, 20), "out3" } } },
	-- Lanternfish: rod low, the lure swinging like a lantern, then an underhand sweep up
	Pendulum = { Body = { Draw = -7, Follow = 6, Turn = -6 }, Wind0 = P(0.55, 0.25, -1.4, -10), Wind1 = P(0.62, 0.0, -1.15, -26), Flourish = "Sway",
		Keys = { { 0.14, P(0.62, -0.12, -1.05, -32), "out" }, { 0.34, P(0.5, 1.0, -1.6, 52), "sine" },
			{ 0.52, P(0.5, 1.25, -1.4, 68), "out" }, { 0.9, P(0.5, 0.6, -1.4, 42), "out3" } } },
	-- Tidecaller: the tip whirls overhead while charging, then a long overhead cast
	Whirl = { Body = { Draw = 9, Follow = -11, Turn = -10 }, Wind0 = P(0.55, 1.45, -0.5, 96), Wind1 = P(0.6, 2.0, -0.25, 108), Flourish = "Whirl",
		Keys = { { 0.2, P(0.7, 1.9, 0.4, 132), "out" }, { 0.42, P(0.5, 1.3, -1.7, 24), "inOut" }, { 0.6, P(0.45, 0.6, -1.8, -6), "out" },
			{ 0.9, P(0.45, 0.5, -1.7, -10), "out" } } },
	-- Leviathan: rod raised high and held, then slammed down in a great overhead stroke
	Sunburst = { Body = { Draw = 13, Follow = -15, Turn = -10 }, Wind0 = P(0.4, 1.6, -0.6, 92), Wind1 = P(0.3, 2.3, -0.3, 100), Flourish = "Strain",
		Keys = { { 0.14, P(0.35, 2.45, -0.1, 114), "out" }, { 0.36, P(0.45, 1.0, -1.8, 15), "inQ" }, { 0.5, P(0.45, 0.35, -1.85, -18), "out" },
			{ 0.85, P(0.45, 0.4, -1.75, -14), "out3" } } },
}

local function styleOf(tool: Instance?): any
	local rod = F.RodById[tool and tool:GetAttribute("RodId") or ""] or F.RodById[F.StarterRod]
	return STYLES[rod.Cast.Style] or STYLES.Lob, rod
end

local function windPose(style: any, power: number, t: number): Pose
	local w = lerpPose(style.Wind0, style.Wind1, easeOut(power))
	local fl = style.Flourish
	if fl == "Sway" then          -- the lure swings like a lantern, wider with power
		w = addPose(w, Vector3.zero, math.sin(t * 5) * 6 * power, math.sin(t * 2.6) * 22 * power, 0)
	elseif fl == "Whirl" then     -- the tip circles overhead, faster with power
		-- a small circle of the tip (pitch and yaw a quarter turn apart). It used to add a full, ever-faster turn of
		-- yaw: the whole rod spun in the hand, and the cast then started from whatever angle it had reached.
		local a = t * 7   -- constant speed: a speed that grew with power, times os.clock(), jumped the phase every frame
		w = addPose(w, Vector3.zero, math.sin(a) * (5 + 7 * power), math.cos(a) * (8 + 12 * power), 0)
	else                          -- straining at full draw
		w = addPose(w, Vector3.zero, math.sin(t * 31) * power * (fl == "Strain" and 2.2 or 1.2), 0, 0)
	end
	return w
end

local function castPose(style: any, wind: Pose, age: number, long: number): Pose
	-- a long cast first draws the rod further back and up (LongWind x long seconds), then throws from there
	local extra = F.LongWind * long
	local deep = addPose(wind, Vector3.new(0, 0.12, 0.3) * long, 16 * long)
	if age < extra then return lerpPose(wind, deep, EASE.sine(age / extra)) end
	wind, age = deep, age - extra
	local back = addPose(wind, Vector3.new(0, 0.06, 0.1), 9)   -- anticipation: a last pull back
	-- 2026-11-24 (the user: every animation as dynamic as the boat bell): one smooth path through all the keys instead
	-- of an ease into and out of each one (the rod stopped dead on every key). The key times are unchanged, so the line
	-- still leaves the tip on the same frame. Each key's easing now says how much speed the rod carries through it:
	-- a whip ("inOut") runs straight through, a slam ("inQ") arrives at full speed and overshoots before the next key
	-- catches it, a soft arrival ("out", "out3") slows into the key but no longer stops.
	local ts, ps, es = { 0 }, { wind }, { "start" }
	for _, key in style.Keys do
		table.insert(ts, key[1])
		table.insert(ps, key[2] == "back" and back or key[2])
		table.insert(es, key[3])
	end
	local lastT = ts[#ts]
	table.insert(ts, lastT + 0.6)   -- then settle back to the holding pose
	table.insert(ps, HOLD)
	table.insert(es, "settle")
	-- yaw the short way round from key to key
	local yaws = { ps[1].yaw }
	for i = 2, #ps do yaws[i] = yaws[i - 1] + (((ps[i].yaw - yaws[i - 1]) + 180) % 360 - 180) end
	if age >= ts[#ts] then return HOLD end
	local i = 2
	while ts[i] <= age do i += 1 end
	local n = #ts
	local CARRY = { inOut = 1.0, sine = 0.85, out = 0.55, out3 = 0.4 }
	local function tangent(j: number, get: (number) -> any): any
		local z = get(j) - get(j)
		if j <= 1 or j >= n then return z end
		if es[j] == "inQ" then return (get(j) - get(j - 1)) * (1.15 / math.max(ts[j] - ts[j - 1], 1e-3)) end   -- the slam
		return (get(j + 1) - get(j - 1)) * ((CARRY[es[j]] or 0.8) / math.max(ts[j + 1] - ts[j - 1], 1e-3))
	end
	local h = ts[i] - ts[i - 1]
	local s = math.clamp((age - ts[i - 1]) / math.max(h, 1e-3), 0, 1)
	local s2, s3 = s * s, s * s * s
	local h00, h10, h01, h11 = 2 * s3 - 3 * s2 + 1, s3 - 2 * s2 + s, -2 * s3 + 3 * s2, s3 - s2
	local function herm(get: (number) -> any): any
		return get(i - 1) * h00 + tangent(i - 1, get) * (h * h10) + get(i) * h01 + tangent(i, get) * (h * h11)
	end
	local pose = {
		pos = herm(function(j) return ps[j].pos end),
		pitch = herm(function(j) return ps[j].pitch end),
		yaw = herm(function(j) return yaws[j] end),
		roll = herm(function(j) return ps[j].roll end),
	}
	if i == n then   -- the settle keeps its little bounce
		pose = addPose(pose, Vector3.zero, math.sin(s * math.pi * 1.5) * (1 - s) * 6)
	end
	return pose
end

-- ---------------------------------------------------------------- 2026-11-24: dynamic pass (the user: every animation as
-- dynamic as the boat bell). Keyed reactions on top of the stances, interpolated with non-uniform Catmull-Rom (`K`):
-- the hookset when a fish takes, the lift when it is landed. The body follows on springs (spring2) instead of the
-- first-order easing it had, so the throw overshoots and settles instead of easing in flat.
local function K(t: number, keys: { { number } }): number
	local n = #keys
	if t <= keys[1][1] then return keys[1][2] end
	if t >= keys[n][1] then return keys[n][2] end
	local i = 2
	while keys[i][1] <= t do i += 1 end
	local k0, k1 = keys[i - 1], keys[i]
	local h = k1[1] - k0[1]
	local function tan(j: number): number
		if j <= 1 or j >= n then return 0 end
		return (keys[j + 1][2] - keys[j - 1][2]) * 0.9 / (keys[j + 1][1] - keys[j - 1][1])
	end
	local m0, m1 = tan(i - 1), tan(i)
	local s = (t - k0[1]) / h
	local s2, s3 = s * s, s * s * s
	return k0[2] * (2 * s3 - 3 * s2 + 1) + m0 * h * (s3 - 2 * s2 + s) + k1[2] * (-2 * s3 + 3 * s2) + m1 * h * (s3 - s2)
end
-- the hookset: the tip dips (the anticipation), yanks up past the fight stance and settles; the grip comes up and in
-- (the fight stance holds the rod lower than the waiting one: the yank must clear the pre-bite rod by a good margin, at
-- +36 it peaked under it and read as a dip; measured in play)
local STRIKE_PITCH = { { 0, 0 }, { 0.07, -11 }, { 0.2, 60 }, { 0.36, 30 }, { 0.6, 8 }, { 0.95, 0 } }
local STRIKE_Y = { { 0, 0 }, { 0.07, -0.12 }, { 0.2, 0.32 }, { 0.4, 0.1 }, { 0.95, 0 } }
local STRIKE_Z = { { 0, 0 }, { 0.07, -0.08 }, { 0.22, 0.24 }, { 0.5, 0.08 }, { 0.95, 0 } }
local STRIKE_LEAN = { { 0, 0 }, { 0.07, -4 }, { 0.22, 15 }, { 0.5, 6 }, { 1.0, 0 } }   -- degrees, + = back
-- the landing: the fish swings up past the lift pose and settles while the body leans back to look at it
local LAND_LEAN = { { 0, 0 }, { 0.35, 9 }, { 0.7, 6 }, { 1.4, 4 }, { 2.2, 0 } }
local function backOut(x: number): number
	x = math.clamp(x, 0, 1) - 1
	return 1 + x * x * (2.70158 * x + 1.70158)
end
-- a second-order spring on vv.sv[key]: overshoot and settle (the old first-order easing only crept in)
local function spring2(sv: { [string]: number }, key: string, target: number, k: number, d: number, dt: number): number
	local x, v = sv[key] or target, sv[key .. "V"] or 0
	v += ((target - x) * k - v * d) * dt
	x += v * dt
	sv[key], sv[key .. "V"] = x, v
	return x
end

local function poseFor(style: any, st: string?, age: number, power: number, tension: number, reeling: boolean, castWind: Pose?): Pose
	if st == "Charge" then
		return windPose(style, power, os.clock())
	elseif st == "Cast" then
		return castPose(style, castWind or windPose(style, power, 0), age, F.CastLong(power))
	elseif st == "Fight" then
		local shake = tension > 0.6 and (tension - 0.6) * 4 or 0
		local noise = Vector3.new(math.noise(os.clock() * 9, 1) * 0.06 * shake, 0, 0)
		-- reel stance throughout: the load lifts the tip; off the reel the rod rides up a little more (eased by `shown`)
		local off = reeling and 0 or 1
		-- the hookset on top for the first second of the fight
		local strike = Vector3.new(0, K(age, STRIKE_Y), K(age, STRIKE_Z))
		return addPose(REEL_FIGHT, noise + strike + Vector3.new(0, tension * 0.1 + off * 0.08, 0),
			tension * 16 + off * 10 + math.noise(os.clock() * 11, 2) * 5 * shake + K(age, STRIKE_PITCH))
	elseif st == "Land" then
		-- raise the rod with the fish (past the lift and back: the weight swinging up), hold it up while the fish hangs,
		-- lower at the very end
		if age < F.LandLift then return lerpPose(REEL_FIGHT, LIFT, backOut(age / F.LandLift)) end
		return lerpPose(LIFT, HOLD, smooth((age - (F.LandTime - 0.35)) / 0.35))
	elseif st == "Snap" then
		local k = math.clamp(age / 0.6, 0, 1)
		return addPose(lerpPose(REEL_FIGHT, HOLD, easeOut(k)), Vector3.zero, math.sin(k * math.pi) * 35 * (1 - k))   -- springs up
	end
	if reeling and st == "Sink" then return REEL end
	return HOLD
end

-- ================================================================ holding the rod (2026-11-21, user: "add idle animation
-- when you're holding a fishing rod"). Before, a rod in hand with no line out fell back to Roblox's tool pose, the arm
-- held straight out. Now a relaxed one-handed hold, the rod up at the side: it breathes and the tip drifts; standing
-- still, every few seconds a small fidget (a flick of the tip, or a look up the rod at the line). Walking tilts the
-- rod upright like a staff and bobs it with the steps. The left arm is left to the walk / idle animation (leftW).
local IDLE = P(0.75, -0.6, -0.9, 58, -14)
local CARRY = P(0.85, -0.45, -0.75, 94, -8)
local LOOK = P(0.65, -0.3, -0.95, 86, -6)
local function breathe(pose: Pose, t: number, amt: number): Pose
	return addPose(pose, Vector3.new(0, math.sin(t * 1.7) * 0.035 * amt, 0),
		(math.sin(t * 1.7 + 0.7) * 1.6 + math.noise(t * 0.35, 3.1) * 3) * amt, math.noise(t * 0.27, 7.3) * 4 * amt, 0)
end
local function idlePose(seed: number, idleFor: number, move: number, walkPh: number): Pose
	local t = os.clock() + seed
	local pose = breathe(IDLE, t, 1)
	-- fidgets, standing still and settled in for a few seconds: a cycle of flick, rest, look up the line
	if move < 0.1 and idleFor > 4 then
		local C = 7.5 + seed % 4
		local u = t % C
		local kind = math.floor(t / C) % 3
		if kind == 0 and u < 1.2 then       -- flick: the tip snaps up and settles with a bounce, a twist of the wrist
			local k = u / 1.2
			local fl = 24 * math.sin(math.pi * math.min(k * 1.6, 1)) * (1 - k) + 6 * math.sin(k * math.pi * 3) * (1 - k)
			pose = addPose(pose, Vector3.new(0, 0.08 * math.sin(math.pi * k), 0), fl, 0, 10 * math.sin(k * math.pi * 2) * (1 - k))
		elseif kind == 2 and u < 2.6 then   -- look up the line: the rod comes near upright, sways slowly, goes back down
			local k = u / 2.6
			local up = smooth(k / 0.25) * (1 - smooth((k - 0.75) / 0.25))
			pose = lerpPose(pose, addPose(LOOK, Vector3.zero, 0, math.sin(k * math.pi * 2) * 9), up)
		end
	end
	if move > 0 then   -- walking: up like a staff, bobbing with the steps
		local carry = addPose(CARRY, Vector3.new(0, math.abs(math.sin(walkPh)) * 0.05, 0), math.sin(walkPh) * 3, 0, 0)
		pose = lerpPose(pose, carry, move)
	end
	return pose
end
-- self-check: the idle pose stays a sane rod angle through a whole fidget cycle, standing and walking
do
	for i = 0, 40 do
		local p1, p2 = idlePose(i * 0.37, 10, 0, i), idlePose(i * 0.37, 10, 1, i)
		assert(p1.pitch > 20 and p1.pitch < 110 and p2.pitch > 60 and p2.pitch < 110, "FishingClient: idle pose out of range")
	end
end

local function axisCF(pos: Vector3, dir: Vector3): CFrame
	local x = dir.Unit
	local ref = math.abs(x.Y) > 0.99 and Vector3.zAxis or UP
	return CFrame.fromMatrix(pos, x, (ref - x * ref:Dot(x)).Unit)
end
-- line from the rod tip to the hook (or the bobber's clip). `slack` = how loose it hangs (a share of the span): the sag
-- (studs at the middle) springs toward slack x span, so it settles with a little sway, and a jerk of the rod tip lifts
-- or drops the middle before it swings back. The curve is a symmetric cubic Bezier (both handles d/3 along the line and
-- 4/3 sag down: the middle hangs exactly `sag` low). A line lying toward a floating end never dips through the water.
local function setLine(v: Vis, tip: Vector3, hook: Vector3, slack: number, tension: number, dt: number): (Vector3?, Vector3?)
	local d = hook - tip
	local span = d.Magnitude
	if span < 0.2 then
		v.line.Enabled = false
		return
	end
	v.line.Enabled = true
	local dy = v.lineTip and (tip.Y - (v.lineTip :: Vector3).Y) or 0
	v.lineTip = tip
	if math.abs(dy) < 2 then v.sag += dy * 0.5 end   -- the middle stays put for a moment while the tip moves (not on teleports)
	v.sagV += (60 * (slack * span - v.sag) - 9 * v.sagV) * dt
	v.sag = math.clamp(v.sag + v.sagV * dt, 0, span * 0.45)
	local sag = v.sag
	local mid = (tip + hook) * 0.5
	if hook.Y >= surfaceY(hook.X, hook.Z, hook.Y) - 0.25 then   -- both ends in the air: a slack line rests on the water
		sag = math.min(sag, math.max(0, mid.Y - surfaceY(mid.X, mid.Z, mid.Y) - 0.04))
	end
	local k = sag * 4 / 3
	-- M7 (2026-12-06): a slack line also bows downwind (the wind's part across the line; Sunny barely, Windy and storms
	-- clearly), as far as it sags: a tight line stays straight
	local wnd = (workspace :: any).GlobalWind :: Vector3
	local across = Vector3.new(wnd.X, 0, wnd.Z) - d.Unit * Vector3.new(wnd.X, 0, wnd.Z):Dot(d.Unit)
	local side = across * (math.clamp((wnd.Magnitude - 4) / 24, 0, 1) / math.max(wnd.Magnitude, 1)) * k * 0.9
	local h0, h1 = d / 3 - UP * k + side, d / 3 + UP * k - side
	v.l0.CFrame, v.l1.CFrame = axisCF(tip, h0), axisCF(hook, h1)
	v.line.CurveSize0, v.line.CurveSize1 = h0.Magnitude, h1.Magnitude
	-- white -> yellow -> orange -> red with the tension
	local T = F.Tension
	local c
	if tension < T.Yellow then
		c = Color3.fromRGB(232, 228, 216)
	elseif tension < T.Orange then
		c = Color3.fromRGB(236, 210, 90)
	elseif tension < T.Critical then
		c = Color3.fromRGB(240, 140, 50)
	else
		c = Color3.fromRGB(226, 52, 40)
	end
	v.line.Color = ColorSequence.new(c)
	local thick = tension >= T.Critical and 1.4 or 1
	v.line.Width0, v.line.Width1 = 0.032 * thick, 0.024 * thick   -- a hair finer toward the far end
	return tip + h0, hook - h1   -- the curve's two inner control points (the sinker is placed on it)
end

local function findFishVisual(model: Instance): Model?
	local folder = workspace:FindFirstChild("FishVisuals")
	if not folder then return nil end
	for _, m in folder:GetChildren() do
		local src = m:FindFirstChild("Source")
		if src and src:IsA("ObjectValue") and src.Value == model and m:IsA("Model") then return m end
	end
	return nil
end

local function loopSound(v: Vis, key: string, name: string, parent: Instance, tone: any): Sound
	local s = (v :: any)[key] :: Sound?
	if not s or s.Parent ~= parent then
		if s then s:Destroy() end
		local ns = Instance.new("Sound")
		ns.Name = "Rod" .. name
		ns.SoundGroup = SoundService:FindFirstChild("SFX") :: SoundGroup?
		ns.SoundId = soundIds[name] or ""
		ns.Looped = true
		ns.Volume = 0
		if parent == SoundService then
			local eq = Instance.new("EqualizerSoundEffect")
			eq.LowGain, eq.MidGain, eq.HighGain = tone.Bass, -1, tone.Treble
			eq.Parent = ns
		end
		ns.RollOffMode = Enum.RollOffMode.InverseTapered
		ns.RollOffMinDistance, ns.RollOffMaxDistance = 8, 100
		s = ns;
		(v :: any)[key] = ns
	end
	local snd = s :: Sound
	if snd.Parent ~= parent then snd.Parent = parent end
	return snd
end

local function rodIn(char: Instance?): Tool?
	if not char then return nil end
	for _, c in char:GetChildren() do
		if F.IsRod(c) then return c :: Tool end
	end
	return nil
end

-- the rod's joints (Motor6Ds posed through Transform; see FishingServer "rods")
local function joints(rod: Tool): (Motor6D?, Motor6D?, Motor6D?, Motor6D?)
	local function m(name: string): Motor6D?
		local j = rod:FindFirstChild(name, true)
		return (j and j:IsA("Motor6D")) and j or nil
	end
	return m("Mount"), m("Flex1"), m("Flex2"), m("CrankJoint")
end

-- ability FX on a hooked fish (server counters Zap / Ink, and leaps through the surface)
local reelHeld = false   -- your own reel button (set by setReel below); read here so your crank turns on the press
local myCatchRarity: string? = nil   -- your last catch's tier, from the server's "Caught" (the fish model may be gone by then)

local function abilityFX(vv: Vis, p: Player, model: Instance, fv: Model?)
	local zap = model:GetAttribute("Zap") or 0
	if zap ~= vv.zap then
		if vv.zap ~= nil and fv and fv.PrimaryPart then
			local pos = fv.PrimaryPart.Position
			sparks(pos, 26)
			if p == player then playLocal("Creak", 0.5, 2.2) shakeCam(0.35) end
		end
		vv.zap = zap
	end
	local rfx = model:GetAttribute("RodFX")   -- a rod passive at work on this fish (FishingServer rodFX: "Kind#n")
	if rfx ~= vv.rodFX then
		if typeof(rfx) == "string" and fv and fv.PrimaryPart then
			local kind = rfx:match("^(%a+)") or ""
			local tool = p.Character and p.Character:FindFirstChildOfClass("Tool")
			local rd = F.RodById[tool and tool:GetAttribute("RodId") or ""]
			-- Mercy is the rod's doing: it shows at the rod tip, the others on the fish
			local tipA = (kind == "Mercy" or kind == "Bloom") and tool and tool:FindFirstChild("RodTip", true)
			local at = (tipA and tipA:IsA("Attachment")) and tipA.WorldPosition or fv.PrimaryPart.Position
			if rd then RodFX.Play(rd.Id, "Passive." .. kind, { pos = at }) end   -- the rod's own show of its passive (RodFX recipe)
			if p == player and kind == "Bolt" then shakeCam(0.2) end
			if p == player and kind == "Rush" and rd and rd.Passive and rd.Passive.SurgeReel then
				vv.rushEnd = os.clock() + rd.Passive.SurgeReel.Time
				Sfx.Play("LightClick", nil, 0.62, 1.24)
			elseif p == player and kind == "Assist" then
				Sfx.Play("Lamp", nil, 0.58, 1.3)
			end
		end
		vv.rodFX = rfx
	end
	local ink = model:GetAttribute("Ink") or 0
	if ink ~= vv.ink then
		if vv.ink ~= nil and fv and fv.PrimaryPart then inkCloud(fv.PrimaryPart.Position) end
		vv.ink = ink
	end
	-- F5 surface thrash (2026-12-06): a hooked fish fighting at the surface throws water now and then
	local act = model:GetAttribute("Act")
	if (act == "Struggle" or act == "Final") and fv and fv.PrimaryPart and os.clock() - (vv.thrashAt or 0) > 0.4 then
		local tp = fv.PrimaryPart.Position
		local w = surfaceY(tp.X, tp.Z, tp.Y)
		if tp.Y > w - 2.5 and tp.Y < w + 0.5 then
			vv.thrashAt = os.clock()
			local tl = (fv:GetAttribute("Len") or 2.5) :: number
			splash(tp, math.floor(6 + tl * 2), 5 + tl)
			Sfx.Play("Slap", tp, (p == player and 0.55 or 0.35), math.clamp(1.3 - tl * 0.06, 0.85, 1.2))
		end
	end
	if fv and fv.PrimaryPart then   -- a leap: splash where it breaks the surface, both ways
		local pos = fv.PrimaryPart.Position
		local above = pos.Y > surfaceY(pos.X, pos.Z, pos.Y) + 0.2
		if vv.above ~= nil and above ~= vv.above then
			local len = (fv:GetAttribute("Len") or 2.5) :: number
			splash(pos, math.floor(14 + len * 4), 7 + len)
			local at = Vector3.new(pos.X, surfaceY(pos.X, pos.Z, pos.Y), pos.Z)
			if vv.state ~= "Fight" then
				-- the landing lift: its crown and sound already played at the start of Land
			elseif above then
				Splash.Crown(at, 0.7 + len * 0.22, p == player)
				-- F7: the view opens a touch for your own fish's leap (a leap = in the fight; the landing lift crosses too)
				if p == player and vv.state == "Fight" then CamFX.Punch(-2, 0.12, 0.5) end
			else
				Splash.Slam(at, 0.6 + len * 0.25, p == player)
			end
			if vv.state == "Fight" then Sfx.Play(above and "Crown" or (len >= 4 and "Slam" or "Slap"), pos, (p == player and 1 or 0.6) * math.clamp(0.6 + len * 0.1, 0.6, 1.1),
				math.clamp(1.25 - len * 0.06, 0.8, 1.15)) end
		end
		vv.above = above
		-- F7: water runs off the fish's body while it is in the air
		if above and vv.state == "Fight" and os.clock() - (vv.dripAt or 0) > 0.07 then
			vv.dripAt = os.clock()
			splash(pos, 3, 2, nil, nil, nil, true)
		end
	end
end

-- ================================================================ winged rods (the Heartstar, 2026-12-06)
-- A rod whose FishingConfig entry says Wings = true opens frost wings on its holder's back and lifts them into a hover
-- (HeartstarFlight). One flyer per player with such a rod in hand, kept apart from vis: it outlives the rod in the hand
-- by the fold (unequip, sitting down, falling into water), and it is rebuilt when the character changes.
local flyers: { [Player]: any } = {}
task.spawn(function()
	local T = require(RS:WaitForChild("RodFX"):WaitForChild("Textures")) :: any
	HeartstarFlight.Preload({ "rbxassetid://" .. T.FrostStrands, "rbxassetid://" .. T.FrostFlow })
end)
local function dropFlyer(p: Player)
	local f = flyers[p]
	if f then f:Destroy() end
	flyers[p] = nil
end
local function stepFlyer(p: Player, dt: number, eye: Vector3)
	local char = p.Character
	local tool = rodIn(char)
	local def = tool and F.RodById[tool:GetAttribute("RodId") or ""]
	local on = def ~= nil and def.Wings == true
	local f = flyers[p]
	if f and f.char ~= char then
		dropFlyer(p)
		f = nil
	end
	if not f then
		if not (on and char) then return end
		f = HeartstarFlight.new(char, p == player)
		if not f then return end
		flyers[p] = f
	end
	f:Step(dt, on, eye)
	if f.done then dropFlyer(p) end
end

local function stepPlayer(p: Player, dt: number)
	local st = p:GetAttribute("FishState")
	local char = p.Character
	local tool = rodIn(char)
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local fishing = typeof(st) == "string" and tool ~= nil and root ~= nil and root:IsA("BasePart")
	-- a rod in hand with no line out: the idle hold (idlePose), not Roblox's arm-out tool pose
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local idle = not fishing and tool ~= nil and root ~= nil and root:IsA("BasePart") and hum ~= nil and hum.Health > 0
		and not (hum.SeatPart and hum.SeatPart:IsA("VehicleSeat"))   -- at the oars BoatClient poses the rower
	if idle then st = "Idle" end
	local v = vis[p]
	if not fishing and not idle then
		if v then
			v.fishing = false
			v.tF1, v.tF2, v.tCrank = nil, nil, nil
			v.weight = math.max(0, v.weight - dt * 4)   -- ease back into the normal tool pose
			v.lean, v.twist = v.lean * math.exp(-6 * dt), v.twist * math.exp(-6 * dt)
			v.line.Enabled, v.leader.Enabled, v.spray.Rate, v.markGui.Enabled = false, false, 0, false
			for _, m in { v.hook, v.bobber, v.sinker } do m:PivotTo(CFrame.new(0, -1e4, 0)) end
			for _, l in { v.reelSound, v.zipSound } do if l then l:Stop() end end
			if v.weight <= 0 then dropVis(p) end
		end
		return
	end
	local rod = tool :: Tool
	local rootPart = root :: BasePart
	if not v then
		v = newVis()
		vis[p] = v
	end
	local vv = v :: Vis
	local rings = p:GetAttribute("MarkBobber")
	local supporter = p:GetAttribute("Supporter")
	local finish = if rings then (if supporter then "GoldRings" else "Rings") elseif supporter then "Gold" else nil
	if finish and vv.bobber:GetAttribute("Finish") ~= finish then
		vv.bobber:SetAttribute("Finish", finish)
		for _, child in vv.bobber:GetChildren() do
			if child.Name == "BrassBand" then child:Destroy() end
		end
		local pivot = vv.bobber:GetPivot()
		for i = 1, (rings and 3 or 1) do
			local band = Instance.new("Part")
			band.Name = "BrassBand"
			band.Shape = Enum.PartType.Cylinder
			band.Size = Vector3.new(finish == "Gold" and 0.14 or 0.055, 0.68, 0.68)
			band.Color = if supporter then Color3.fromRGB(255, 195, 72) else Color3.fromRGB(93, 214, 193)
			band.Material = Enum.Material.SmoothPlastic
			band.Anchored, band.CanCollide, band.CanQuery, band.CanTouch, band.CastShadow = true, false, false, false, false
			band.CFrame = pivot * CFrame.new(0, i * 0.09, 0) * CFrame.Angles(0, 0, math.pi / 2)
			band.Parent = vv.bobber
		end
	end
	local style = styleOf(rod)
	local t0 = p:GetAttribute("FishT")
	local age = typeof(t0) == "number" and now() - t0 or 0
	local power = p:GetAttribute("FishPower")
	if st == "Charge" then
		power = powerAt(p == player and os.clock() - localChargeStart or age)
	end
	power = typeof(power) == "number" and power or 0
	local tension = p:GetAttribute("FishTension")
	tension = typeof(tension) == "number" and tension or 0
	local reeling = p:GetAttribute("FishReel") == true
	if p == player and st == "Fight" and reelHeld ~= reeling then
		tension = math.max(0, tension + (reelHeld and 0.12 or -0.12))   -- predicted until the server's answer arrives
	end
	if p == player then reeling = reelHeld and (st == "Sink" or st == "Fight") end
	vv.tens += (tension - vv.tens) * (1 - math.exp(-14 * dt))   -- the attribute steps (0.02, server ticks): glide over it
	tension = vv.tens
	local target = p:GetAttribute("FishTarget")
	local hookPart = hooksFolder:FindFirstChild(tostring(p.UserId))
	local rodDef = F.RodById[rod:GetAttribute("RodId") or ""] or F.RodById[F.StarterRod]
	local tone = RodVoices[rodDef.Id] or RodVoices.Driftwood
	if vv.voice ~= tone then
		vv.rushEnd = nil
		vv.voice = tone
		if vv.reelSound then vv.reelSound:Destroy() vv.reelSound = nil end
		if vv.zipSound then vv.zipSound:Destroy() vv.zipSound = nil end
	end
	local release = (rodDef.Cast.Release or F.Release) + F.LongWind * F.CastLong(power)   -- a long cast winds up longer
	local shallow = (p:GetAttribute("FishMode") or F.Modes.Default) == "Shallow"

	-- a new state began
	if vv.state ~= st or vv.t ~= t0 then
		if st == "Cast" then
			vv.castFrom, vv.landed = nil, false
			vv.castWind = vv.lastPose or windPose(style, power, os.clock())
			vv.sfxSwish, vv.sfxLine = false, false   -- the swish and the line going out are timed to the throw (below)
		elseif st == "Idle" then   -- the line is in: nothing of the last cast is aimed at any more
			vv.hookPos, vv.bobPos, vv.castFrom, vv.castWind = nil, nil, nil, nil
			vv.idleSince = os.clock()
		elseif st == "Charge" then
			vv.creaked = false
		elseif st == "Fight" and hookPart then
			splash(hookPart.Position, 18, 9)
			Sfx.Play("Take", hookPart.Position, p == player and 1 or 0.6)
			local fl = vv.fishModel and vv.fishModel:GetAttribute("Len")
			Splash.Crown(Vector3.new(hookPart.Position.X, surfaceY(hookPart.Position.X, hookPart.Position.Z, hookPart.Position.Y), hookPart.Position.Z),
				0.6 + (typeof(fl) == "number" and fl or 2) * 0.15, p == player)   -- F4
			bubbles(hookPart.Position, 14)
		elseif st == "Land" then
			if vv.hookPos then
				splash(vv.hookPos, 26, 12)
				local hp = vv.hookPos :: Vector3
				Sfx.Play("Crown", hp, p == player and 0.85 or 0.5)
				Splash.Crown(Vector3.new(hp.X, surfaceY(hp.X, hp.Z, hp.Y), hp.Z), 0.9, p == player)
			end
			vv.caughtFX = false   -- the burst and jingle wait for the fish to reach the rod tip (below)
		elseif st == "Snap" then
			local tipA = rod:FindFirstChild("RodTip", true)
			if tipA and tipA:IsA("Attachment") then playAt("Creak", tipA, p == player and 0.9 or 0.5, 1.9) end
			if vv.hookPos then bubbles(vv.hookPos, 10) end
		end
		vv.state, vv.t = st, t0 :: number
		-- a landed fish keeps its visual from the fight: the line stays tied to the mouth of the fish hanging under the tip
		if st ~= "Land" then vv.fishVis, vv.fishModel = nil, nil end
		vv.zap, vv.ink, vv.above, vv.rodFX = nil, nil, nil, nil
		-- the "?" bite marker: on at the hook-up (pops in), off at the first turn of the reel or any other state
		vv.mark = st == "Fight"
		if vv.mark then
			vv.markScale.Scale = 0.2
			TweenService:Create(vv.markScale, TweenInfo.new(0.2, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), { Scale = 1 }):Play()
			vv.markRing.Size, vv.markRingStroke.Transparency = UDim2.fromScale(0.56, 0.56), 0   -- the ring that opens once
			local burst = TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
			TweenService:Create(vv.markRing, burst, { Size = UDim2.fromScale(1, 1) }):Play()
			TweenService:Create(vv.markRingStroke, burst, { Transparency = 1 }):Play()
			vv.markRarity = nil   -- repaint for this fish
		end
	end
	if reeling then vv.mark = false end

	-- the catch moment (2026-11-21): the landed fish reaches the rod tip (LandLift). Its tier's particles burst round it and its
	-- jingle plays (yours flat, everyone else's from where it happened, quieter); your catch card pops at the same time.
	if st == "Land" and not vv.caughtFX and age >= F.LandLift - 0.05 then
		vv.caughtFX = true
		local fv = vv.fishVis
		local at = (fv and fv.PrimaryPart and fv.PrimaryPart.Position) or vv.hookPos or (rootPart.Position + UP * 4)
		local rar = (p == player and myCatchRarity) or (vv.fishModel and vv.fishModel:GetAttribute("Rarity"))
		if p == player then myCatchRarity = nil end
		CatchFX.Burst(at, typeof(rar) == "string" and rar or nil)
		CatchFX.Moment(typeof(rar) == "string" and rar or nil, at, p.Character, p == player, fv and fv:GetAttribute("Len") or nil)
		RodFX.Play(rodDef.Id, "Catch", { pos = at })   -- a late / endgame rod's own catch
		CatchFX.Jingle(typeof(rar) == "string" and rar or nil, p ~= player and at or nil, true)
	end

	-- rod frame: flat character frame, turned toward the bobber / fish / aim
	local look = flat(rootPart.CFrame.LookVector)
	look = look.Magnitude > 0.01 and look.Unit or Vector3.zAxis * -1
	local base = CFrame.lookAt(rootPart.Position, rootPart.Position + look)
	local aim: Vector3? = nil
	if st == "Idle" then
		aim = nil   -- straight ahead (FishTarget can outlive the session)
	elseif st == "Charge" then
		aim = p == player and localAim or nil
	elseif st == "Cast" and typeof(target) == "Vector3" then
		aim = target   -- not the hook: before the release it hangs at the tip, behind you
	elseif vv.hookPos then
		aim = vv.hookPos
	elseif typeof(target) == "Vector3" then
		aim = target
	end
	-- the head (applyRod): looks where the line goes, a beat late, with keyed nods (degrees, + = chin up): it follows the
	-- rod back and nods into the throw, flinches at the hookset, looks up at a landed fish
	vv.lookAt = st ~= "Idle" and (st == "Land" and (vv.hookPos or aim) or aim) or nil
	if st == "Cast" then
		vv.headNod = K(age - release, { { -0.35, 0 }, { -0.06, 7 }, { 0.08, -10 }, { 0.4, 5 }, { 1.0, 0 } })
	elseif st == "Fight" then
		vv.headNod = K(age, { { 0, 0 }, { 0.06, -6 }, { 0.2, 12 }, { 0.5, 3 }, { 1.0, 0 } })
	elseif st == "Land" then
		vv.headNod = K(age, { { 0, 0 }, { 0.45, 14 }, { 1.5, 8 }, { 2.5, 0 } })
	else
		vv.headNod = 0
	end
	local yaw = 0
	if aim then
		local rel = base:VectorToObjectSpace(flat(aim - rootPart.Position))
		if rel.Magnitude > 0.5 then yaw = math.clamp(math.atan2(-rel.X, -rel.Z), math.rad(-70), math.rad(70)) end
	end
	local seed = (p.UserId % 97) * 0.731   -- every player breathes and fidgets on their own clock
	local speed = flat(rootPart.AssemblyLinearVelocity).Magnitude
	vv.moveW += (math.clamp((speed - 1.5) / 7, 0, 1) - vv.moveW) * (1 - math.exp(-6 * dt))
	vv.walkPh += speed * dt * 0.55
	local pose: Pose
	-- a late / endgame rod's own hold (RodHold, 2026-12-06): its pose, body, left hand and glances; nil = the idle below
	local flyer = flyers[p]
	local walkW = vv.moveW * (1 - (flyer and flyer.air or 0))   -- hovering (a winged rod): no walk swing in the hold
	local hold = st == "Idle" and RodHold.Pose(rodDef.Id, seed, os.clock() - vv.idleSince, walkW, vv.walkPh) or nil
	if st == "Idle" then
		pose = hold and hold.pose or idlePose(seed, os.clock() - vv.idleSince, walkW, vv.walkPh)
		-- inertia (2026-11-24): the rod is not glued to the hand. Turning, the tip trails behind the turn; setting off it
		-- tips back, stopping it swings forward, each on a spring that overshoots and settles
		local angY = rootPart.AssemblyAngularVelocity.Y
		local fwdV = flat(rootPart.AssemblyLinearVelocity):Dot(look)
		local acc = (fwdV - (vv.sv.lastFwd or fwdV)) / math.max(dt, 1e-3)
		vv.sv.lastFwd = fwdV
		vv.sv.accF = (vv.sv.accF or 0) + (acc - (vv.sv.accF or 0)) * math.min(1, dt * 10)   -- low-passed: no twitch
		local lagYaw = spring2(vv.sv, "idleYaw", math.clamp(-angY * 6, -22, 22), 90, 9, dt)
		local lagPitch = spring2(vv.sv, "idlePitch", math.clamp(-vv.sv.accF * 0.9, -14, 14), 80, 8, dt)
		local lag = hold and hold.inertia or 1   -- a held head near the shoulder or the face swings less
		pose = addPose(pose, Vector3.zero, lagPitch * lag, lagYaw * lag, lagYaw * -0.3 * lag)
	else
		pose = poseFor(style, st, age, power, tension, reeling, vv.castWind)
		if st == "Sink" and not reeling then pose = breathe(pose, os.clock() + seed, 0.5) end   -- waiting for a bite: alive, quieter
	end
	-- outside the cast (which is keyed frame by frame) the rod eases from one stance to the next: at the hook it used
	-- to snap from the holding pose to the fighting one in a single frame (measured 25 degrees). The draw eases in too,
	-- faster: from the idle hold it would otherwise jump to the wind-up in one frame.
	-- (the hookset's keys are sharp: during the first second of the fight the ease follows much faster, or it ate them)
	local rate = (st == "Charge" and 16) or ((st == "Fight" and age < 1) and 24) or (hold and 14) or 9   -- (a hold's fidget keys)
	if st ~= "Cast" and vv.shown then pose = lerpPose(vv.shown :: Pose, pose, 1 - math.exp(-rate * dt)) end
	if st == "Charge" then vv.lastPose = pose end   -- the cast starts from the pose actually shown
	vv.shown = pose
	-- the reel: the left hand on the crank knob turns it forward over the top. It turns at the rod's reel speed and drags
	-- under load (a heavy fish slows the crank); each turn rocks the rod in the right hand.
	local cranking = reeling and (st == "Sink" or st == "Fight")
	vv.reelW += (((cranking or st == "Fight") and 1 or 0) - vv.reelW) * (1 - math.exp(-12 * dt))   -- the fight: hand stays on
	local spinWant = cranking and 11 * math.sqrt((rodDef.Stats.ReelSpeed or 8.5) / 8.5 * (st == "Sink" and F.EmptyReel or 1))
		* (1 - 0.55 * math.clamp(tension, 0, 1)) or 0   -- an empty line winds in faster (F.EmptyReel)
	vv.crankSpin += (spinWant - vv.crankSpin) * (1 - math.exp(-8 * dt))   -- spins up and coasts down
	vv.crank -= dt * vv.crankSpin
	local rw, ca = vv.reelW, vv.crank
	if rw > 0.01 then
		local load = 1 + tension
		pose = addPose(pose, Vector3.new(0, math.sin(ca) * 0.025, math.cos(ca) * 0.02) * rw * load, math.sin(ca) * 1.4 * rw * load, 0,
			math.cos(ca) * 2.5 * rw)
	end
	vv.pitchVel = (pose.pitch - vv.pitch) / math.max(dt, 1e-3)
	vv.pitch = pose.pitch
	-- R6: the right arm points at the pose's grip position and the rod's Mount joint turns the rod to the pose's angle;
	-- the left arm reaches for the fore grip (the crank while reeling) and the torso leans with the swing. All of it is
	-- written as Motor6D.Transform in PreSimulation (applyRod), worked out from this frame's own numbers.
	-- the cast is thrown with the whole body (2026-11-21: every cast, not only long ones). While drawing the body leans
	-- back and the shoulders turn the rod side back (the style's Body, by power); the throw whips the lean forward and
	-- unwinds the shoulders past square, then it settles. Long casts (CastLong) lean far further and wind up longer, as
	-- before. The grip and the rod turn about the hips with the body, so the arms stay on the rod.
	local lean, ctw = 0, 0
	local long = F.CastLong(power)
	local B = style.Body or { Draw = 8, Follow = -8, Turn = -10 }
	local drawn = math.rad(B.Draw) * easeOut(power) * (1 - 0.5 * long) + long * math.rad(28)
	local turned = math.rad(B.Turn) * easeOut(power)
	if st == "Charge" then
		lean, ctw = drawn, turned
	elseif st == "Cast" then
		local extra = F.LongWind * long
		local throw = (rodDef.Cast.Release or F.Release) + 0.08
		local back = drawn + long * math.rad(10)   -- the long wind-up draws a little further still
		local fwd = math.rad(B.Follow) - long * math.rad(12)
		if age < extra then
			lean, ctw = drawn + long * math.rad(10) * EASE.sine(age / extra), turned
		elseif age < extra + throw then
			local k = EASE.inOut((age - extra) / throw)
			lean, ctw = back + (fwd - back) * k, turned - 1.6 * turned * k
		else
			local k = easeOut((age - extra - throw) / 0.7, 2)
			lean, ctw = fwd * (1 - k), -0.6 * turned * (1 - k)
		end
	end
	-- the hookset jerks the body back (with a little lunge forward first); a fish pulling hard drags it forward; landing,
	-- it leans back to look at the catch
	if st == "Fight" then
		lean = math.rad(K(age, STRIKE_LEAN)) - math.clamp(tension - 0.5, 0, 0.5) * math.rad(14)
	elseif st == "Land" then
		lean = math.rad(K(age, LAND_LEAN))
	end
	-- springs, not first-order easing: the throw's lean and shoulder turn overshoot and settle (follow-through)
	vv.castLean = spring2(vv.sv, "castLean", lean, 260, 20, dt)
	vv.castTwist = spring2(vv.sv, "castTwist", ctw, 220, 19, dt)
	local gpos = pose.pos
	if math.abs(vv.castLean) > 1e-3 then
		local hips = Vector3.new(0, -1, 0)
		gpos = hips + CFrame.Angles(vv.castLean, 0, 0) * (gpos - hips)
		pose = addPose(pose, Vector3.zero, math.deg(vv.castLean))
	end
	if math.abs(vv.castTwist) > 1e-3 then   -- shoulders, arms and rod turn together about the spine
		gpos = CFrame.Angles(0, vv.castTwist, 0) * gpos
		pose = addPose(pose, Vector3.zero, 0, math.deg(vv.castTwist))
	end
	-- throwing stance for the draw and the throw: left foot forward, right foot back, planted (applyRod), never while walking
	local stanceWant = (st == "Charge" or (st == "Cast" and age < release + 0.9)) and 1 or 0
	vv.stance += (stanceWant * (1 - vv.moveW) - vv.stance) * (1 - math.exp(-7 * dt))
	-- idle: the left hand lets go of the rod, unless the rod's hold is two-handed
	vv.leftW += (((st == "Idle" and not (hold and hold.left)) and 0 or 1) - vv.leftW) * (1 - math.exp(-8 * dt))

	-- the cast's sounds, timed to the swing (2026-11-21): a creak as the rod loads at full draw, the rod's swish just
	-- before the line leaves the tip, the airy whoosh with it, then the line peeling off the spool for the whole flight
	local tipS = rod:FindFirstChild("RodTip", true)
	local own = p == player
	if st == "Charge" and power > 0.85 and not vv.creaked then
		vv.creaked = true
		playAt("Creak", (tipS and tipS:IsA("Attachment")) and tipS or rootPart.Position, own and 0.2 or 0.12, 1.45 * tone.Cast)
	elseif st == "Cast" then
		local light = ({ Flick = 1.12, Snap = 1.15, Pendulum = 1.02, Lob = 0.96, Whirl = 0.96, Sunburst = 0.86 })[rodDef.Cast.Style] or 1
		if not vv.sfxSwish and age >= release - 0.07 then
			vv.sfxSwish = true
			playAt("Swish", (tipS and tipS:IsA("Attachment")) and tipS or rootPart.Position, (own and 0.55 or 0.32) * (0.6 + 0.4 * power),
				light * tone.Cast * (0.94 + 0.14 * power + math.random() * 0.035))
			playAt("Cast", rootPart.Position, (own and 0.26 or 0.16) * (0.5 + 0.5 * power), (1.12 + power * 0.28) * tone.Cast)
		end
		if not vv.sfxLine and age >= release then
			vv.sfxLine = true
			Sfx.Play(tone.Accent, if own then nil else rootPart, (own and 0.5 or 0.24) * (0.6 + power * 0.4), tone.Reel)
			if tipS and tipS:IsA("Attachment") then RodFX.Play(rodDef.Id, "Cast", { pos = tipS.WorldPosition, dir = look }) end   -- a late / endgame rod's cast
			-- pitched so the buzz (1.3 s) lasts about as long as the bait flies
			local dist = typeof(target) == "Vector3" and flat(target - rootPart.Position).Magnitude or 30
			local flight = F.FlightBase + dist / F.FlightSpeed
			playAt("LineOut", (tipS and tipS:IsA("Attachment")) and tipS or rootPart.Position, (own and 0.3 or 0.18) * (0.6 + 0.4 * power),
				math.clamp(1.3 * tone.Reel / math.max(flight, 0.3), 0.75, 1.5))
		end
	end
	local turn = yaw * REEL_FOLLOW * rw   -- reel stance: grip and shoulders follow the rod round toward the hook
	local handPos = base * CFrame.Angles(0, turn, 0) * gpos
	local wantHandle = CFrame.new(handPos) * base.Rotation * CFrame.Angles(0, yaw + math.rad(pose.yaw), 0)
		* CFrame.Angles(math.rad(pose.pitch), 0, 0) * CFrame.Angles(0, 0, math.rad(pose.roll))
	vv.weight = math.min(1, vv.weight + dt * 5)
	local G = RodModels.Meta(rodDef.Id)
	vv.rodTool, vv.fishing, vv.wantHandle, vv.handPos = rod, true, wantHandle, handPos
	-- both hands on the rod: the left on the butt behind the right, or on the crank knob while reeling (the knob's point
	-- from this frame's crank angle, the same angle applyRod turns the crank to)
	local knob = G.Crank + CFrame.Angles(ca, 0, 0) * G.CrankGrip
	-- a two-handed hold's left hand slides there and back (holdL) instead of jumping to the butt when the cast starts
	vv.holdL = (vv.holdL or 0) + (((hold and hold.left) and 1 or 0) - (vv.holdL or 0)) * (1 - math.exp(-10 * dt))
	if hold and hold.left then vv.holdAt = hold.left end
	vv.leftAt = (G.ButtGrip :: Vector3):Lerp(knob, rw):Lerp(vv.holdAt or G.ButtGrip, vv.holdL)
	-- weight in the body: lean back with the draw (rod past upright), forward into the follow-through, and turn the
	-- shoulders with a side-arm swing; reeling turns the left shoulder to the crank and leans in, rocking with each turn
	-- (on springs: they arrive a beat after the rod and overshoot a little). A hold sets its own (a rod over the
	-- shoulder would otherwise lean the body back for as long as it is held).
	local leanWant = hold and math.rad(hold.lean) or math.clamp((pose.pitch - 55) / 75, -1, 1) * math.rad(9)
	local twistWant = hold and math.rad(hold.twist) or math.clamp(((pose.yaw + 180) % 360 - 180) / 110, -1, 1) * math.rad(16)
	vv.lean = spring2(vv.sv, "lean", leanWant + rw * (REEL_LEAN + math.sin(ca) * math.rad(1.5)), 140, 16, dt)
	vv.twist = spring2(vv.sv, "twist", twistWant + rw * (REEL_TWIST + math.cos(ca) * math.rad(2)) + turn + vv.castTwist, 140, 16, dt)
	if hold and hold.look then vv.lookAt = wantHandle * hold.look end   -- a glance at the rod's head (applyRod's head spring)
	local _, f1 = joints(rod)

	-- rod tip, hook position
	local tipA = rod:FindFirstChild("RodTip", true)
	local tip = (tipA and tipA:IsA("Attachment")) and tipA.WorldPosition or rootPart.Position + UP * 3
	local hookPos: Vector3? = nil
	local slack, lineTension = 0.05, 0
	if st == "Cast" and typeof(target) == "Vector3" then
		local fly = age - release
		local sea = surfaceY(target.X, target.Z, target.Y)
		local onLand = target.Y > sea + 0.6   -- the server put the target on the ground (a cast onto land)
		local rest = Vector3.new(target.X, onLand and target.Y + 0.15 or sea, target.Z)
		if fly < 0 then
			hookPos = tip - UP * 0.9
		else
			vv.castFrom = vv.castFrom or tip
			local from = vv.castFrom :: Vector3
			local dist = flat(rest - from).Magnitude
			local k = math.min(fly / (F.FlightBase + dist / F.FlightSpeed), 1)
			hookPos = from:Lerp(rest, k) + UP * (4 * (2 + dist * 0.15) * k * (1 - k))
			slack = 0.06   -- paying out behind the flying hook
			local rfx = rodDef.FX
			if rfx and rfx.Level >= 2 and k < 1 then   -- a late / endgame rod: its own wake behind the flying hook
				vv.trailT = (vv.trailT or 0) + dt
				if vv.trailT > 0.06 then
					vv.trailT = 0
					RodFX.Play(rodDef.Id, "Fly", { pos = hookPos :: Vector3 })
				end
			end
			if k >= 1 and not vv.landed then
				vv.landed = true
				if not onLand then RodFX.Play(rodDef.Id, "Land", { pos = rest, tip = tip }) end   -- endgame: where the hook lands
				if not onLand then
					splash(rest, 9, 6)
					Sfx.Play("FishPlip", rest, p == player and 1 or 0.6, 1.15)
				end
			end
		end
	elseif hookPart and hookPart:IsA("BasePart") then
		local want = hookPart.Position
		local prev = vv.hookPos
		vv.hookPos = prev and (prev :: Vector3):Lerp(want, 1 - math.exp(-14 * dt)) or want
		if shallow and st == "Sink" then
			-- the bait hangs Leader under the bobber on this client's own waves (the hook part moves at 15 Hz); the server's
			-- Y only matters where it holds the bait off a shallow seabed. Eased, so it sinks under the bobber on landing.
			local hp = vv.hookPos :: Vector3
			local y = math.max(surfaceY(hp.X, hp.Z, hp.Y) - F.Modes.Leader, want.Y - 1)
			vv.hookPos = Vector3.new(hp.X, prev and prev.Y + (y - prev.Y) * (1 - math.exp(-10 * dt)) or y, hp.Z)
		end
		hookPos = vv.hookPos
		if not vv.landed then   -- joined late / missed the flight: still mark the entry
			vv.landed = true
		end
		-- a hooked fish: the line ties into its (smoothed) mouth
		if st == "Fight" or st == "Land" then
			local ov = hookPart:FindFirstChild("Fish")
			local model = ov and ov:IsA("ObjectValue") and ov.Value
			if model and model ~= vv.fishModel then
				vv.fishModel, vv.fishVis = model, findFishVisual(model)
			elseif model and not vv.fishVis then
				vv.fishVis = findFishVisual(model)
			end
			local fv = vv.fishVis
			if fv and fv.PrimaryPart then
				local len = (fv:GetAttribute("Len") or 2.5) :: number
				-- the mouth: 0.48 of the length ahead of the body's middle (Off = the box centre's shift on hero fish; FishClient)
				local off = fv:GetAttribute("Off")
				hookPos = fv.PrimaryPart.CFrame * (Vector3.new(0, 0, -len * 0.48) - (typeof(off) == "Vector3" and off or Vector3.zero))
				vv.hookPos = hookPos
			end
			if model then
				vv.wasFleeing = model:GetAttribute("Fleeing") == true
				if st == "Fight" then abilityFX(vv, p, model, fv) end
			end
		end
		if st == "Fight" then   -- taut under load, a soft belly when the fish eases off
			slack, lineTension = 0.07 * math.clamp(1 - tension * 1.5, 0, 1), tension
			-- F5 (2026-12-06): under a high load a fine spray runs off the line where it cuts the water
			local hp = hookPos
			if hp and tension > 0.55 and os.clock() - (vv.sprayT or 0) > 0.09 then
				vv.sprayT = os.clock()   -- (was sprayAt, the spray Attachment's own name: it threw every frame over 0.55 tension)
				local w = surfaceY(hp.X, hp.Z, hp.Y)
				local k = (tip.Y - w) / math.max(tip.Y - hp.Y, 0.01)
				local cam = workspace.CurrentCamera
				if k > 0 and k < 1 then
					local at = tip:Lerp(hp, k)
					if p == player or (cam and (cam.CFrame.Position - at).Magnitude < 70) then
						splash(at + UP * 0.2, 2 + math.floor(tension * 3), 3 + tension * 4, nil, nil, nil, true)
					end
				end
			end
		elseif st == "Sink" then   -- reeling pulls it nearly straight; left alone it hangs loose (Shallow: lies on the water)
			slack = reeling and 0.012 or (shallow and 0.12 or 0.05)
		else
			slack = 0.015
		end
	end
	vv.hookPos = hookPos or vv.hookPos

	-- the line, the gear (Shallow: bobber + leader; Deep: sinker), the hook and the bait
	local HIDE = CFrame.new(0, -1e4, 0)
	vv.spray.Rate = 0
	if hookPos and st ~= "Snap" then
		local h = hookPos :: Vector3
		local dist = (tip - h).Magnitude
		local upLine = dist > 0.1 and (tip - h) / dist or UP
		local bob: Vector3? = nil
		local bobUp = UP
		local leadTop: Vector3? = nil   -- Shallow: the leader's top (the bobber's eyelet); nil = the main line runs to the hook
		local lineEnd: Vector3? = nil   -- Shallow: where the main line ties on (the bobber's clip)
		if shallow then
			local b: Vector3 = h
			local up = upLine
			local noRoom = false
			if st == "Cast" then          -- in flight the bait dangles under the bobber
				b, h = h, h - UP * 0.9
			elseif st == "Sink" then      -- afloat: rides the waves, leans to the line, dips when a fish noses the bait
				b = Vector3.new(h.X, surfaceY(h.X, h.Z, h.Y), h.Z)
				local e = 0.6
				local n = Vector3.new(surfaceY(b.X - e, b.Z, b.Y) - surfaceY(b.X + e, b.Z, b.Y), 2 * e, surfaceY(b.X, b.Z - e, b.Y) - surfaceY(b.X, b.Z + e, b.Y)).Unit
				local lean = flat(tip - b)
				local wnd = (workspace :: any).GlobalWind :: Vector3   -- M7: and a touch downwind (0.08 in a Windy 20)
				up = (n + (lean.Magnitude > 0.1 and lean.Unit or Vector3.zero) * (reeling and 0.5 or 0.12) + Vector3.new(wnd.X, 0, wnd.Z) * 0.004).Unit
				local nib = 0   -- 0 calm, ~0.35 a fish nosing the bait, up to 1 a fish taking it
				local nibLen = 1.5   -- the biggest fish at the bait: its ring is wider (F2)
				local folder = workspace:FindFirstChild("Fish")
				for _, m in folder and folder:GetChildren() or {} do
					local pp = m:IsA("Model") and m:GetAttribute("Lure") == p.UserId and (m :: Model).PrimaryPart or nil
					local act = pp and m:GetAttribute("Act")
					if pp and (act == "Inspect" or act == "Bite" or act == "Lunge") then
						local d = (pp.Position - h).Magnitude - pp.Size.Z * 0.5   -- gap from the bait to the nose
						if act == "Inspect" then   -- the server flags the moments a circling fish noses in (Nibble)
							if m:GetAttribute("Nibble") and d < 4 then nib = math.max(nib, 0.35) end
						elseif d < 3 then
							nib = math.max(nib, 1 - d / 6)
						end
						if nib > 0 then nibLen = math.max(nibLen, (m:GetAttribute("Len") or 2.5) :: number) end
					end
				end
				vv.nib += (nib - vv.nib) * (1 - math.exp(-(nib > vv.nib and 30 or 8) * dt))   -- snaps down, floats back up
				if nib >= 0.3 and os.clock() - vv.nibRing > 0.45 then
					vv.nibRing = os.clock()
					ring(b, 0.25, math.clamp(0.6 + nibLen * 0.2, 0.8, 2.6), 0.7, 0.55)
					if p == player then
						Sfx.Play("Nibble", nil, 0.7 + nib * 0.5, math.clamp(1.25 - nibLen * 0.07, 0.8, 1.2))
						Sfx.Buzz("Tick")
					end
				end
				-- heave: a spring on this client's wave height (plunges on landing, then bobs and settles); the nibble dip
				-- rides on top, unsprung, so a bite still snaps it under. Tilt eases toward the wave normal + the line.
				local sdt = math.min(dt, 1 / 30)
				if not vv.bobY then vv.bobY, vv.bobV = b.Y - 0.45, 0 end
				vv.bobV += (95 * (b.Y - (vv.bobY :: number)) - 7 * vv.bobV) * sdt
				vv.bobY = (vv.bobY :: number) + vv.bobV * sdt
				up = vv.bobUp and ((vv.bobUp :: Vector3):Lerp(up, 1 - math.exp(-6 * dt))).Unit or up
				vv.bobUp = up
				b = Vector3.new(b.X, (vv.bobY :: number) - vv.nib * (0.45 + 0.25 * math.sin(os.clock() * 24)), b.Z)
			else                          -- a fish on: dragged along the line, afloat again once it reaches the surface
				-- at least the hook (eye out of the mouth) + the eyelet + a short leader above the mouth, never past the rod tip
				local clear = (HOOK_EYE - HOOK_BEND) * HOOK_SCALE + BOB_EYE + 0.3
				local reach = math.max(F.Modes.Leader, clear)
				if dist - 0.5 < clear then
					noRoom = true   -- lifted right up to the tip: the float is wound against the tip-top (hidden)
				else
					b = h + upLine * math.min(reach, dist - 0.5)
					local sy = surfaceY(b.X, b.Z, b.Y)
					-- only while the fish is in the water: lifted out (landing, a leap) the bobber stays on the line above it.
					-- Afloat it slides out along the surface toward the rod, never nearer the mouth than the hook + leader.
					if b.Y > sy and h.Y < surfaceY(h.X, h.Z, h.Y) then
						local dy = sy - h.Y
						local out = flat(tip - h)
						out = out.Magnitude > 0.1 and out.Unit or Vector3.xAxis
						local r = math.sqrt(math.max(reach * reach - dy * dy, 0))
						b = Vector3.new(h.X, sy, h.Z) + out * r
					end
				end
				up = (tip - b).Magnitude > 0.1 and (tip - b).Unit or UP
			end
			if st ~= "Sink" then vv.bobY, vv.bobUp = nil, nil end
			if not noRoom then
				vv.bobber:PivotTo(upCF(b, up))
				bob = b
				bobUp = up
				leadTop, lineEnd = b - up * BOB_EYE, b + up * BOB_TOP   -- the leader hangs from the eyelet under the float
			end
		end   -- Deep: the line runs straight from the rod tip to the hook; the sinker goes on it once it is drawn (below)
		if leadTop then vv.d0.CFrame = CFrame.new(leadTop :: Vector3) end
		vv.leader.Enabled = leadTop ~= nil
		if not bob then vv.bobber:PivotTo(HIDE) end
		if shallow then vv.sinker:PivotTo(HIDE) end
		vv.bobPos = bob
		-- the bite marker floats over the bobber (kept above the surface while the fish drags it under) or the hook
		local mp = (bob or h) + UP * (2.6 + math.sin(os.clock() * 3) * 0.12)
		if shallow then mp = Vector3.new(mp.X, math.max(mp.Y, surfaceY(mp.X, mp.Z, mp.Y) + 1.6), mp.Z) end
		vv.markAt.CFrame = CFrame.new(mp)
		vv.markGui.Enabled = vv.mark and st == "Fight"
		vv.markBang.Visible, vv.markAsk.Visible = shallow, not shallow
		if vv.markGui.Enabled then   -- the hooked fish's rarity colour
			local r = vv.fishModel and vv.fishModel:GetAttribute("Rarity")
			local rarity = typeof(r) == "string" and r or "Common"
			if rarity ~= vv.markRarity then
				vv.markRarity = rarity
				vv.markPaint(Rarity.Get(rarity).Color)
			end
		end
		-- the hook: hung by its eye from the line's end; a fish on has the bend in its mouth and the eye out along the line
		-- (hung by the eye it dangled under the mouth, outside small fish: "not on the hook")
		local hooked = st == "Fight" or st == "Land"
		local hup = (leadTop or tip) - h
		hup = hup.Magnitude > 0.1 and hup.Unit or UP
		local hcf = CFrame.fromMatrix(h + hup * (hooked and -HOOK_BEND or -HOOK_EYE) * HOOK_SCALE,
			hup:Cross(Vector3.xAxis).Magnitude > 0.1 and hup:Cross(Vector3.xAxis).Unit or Vector3.zAxis, hup)
		local eye = hcf.Position + hup * HOOK_EYE * HOOK_SCALE
		if lineEnd then
			vv.d1.CFrame = CFrame.new(eye)
			setLine(vv, tip, lineEnd :: Vector3, slack, lineTension, dt)   -- main line to the float's clip
		else
			local c1, c2 = setLine(vv, tip, eye, slack, lineTension, dt)
			if not shallow then
				-- the sinker sits ON the drawn line, SINK_GAP back from the hook's eye along the curve (on the straight
				-- rod-hook chord it hung beside the sagging line), and always points straight down, heavy end low,
				-- whatever angle the line runs at (the user, 2026-11-21: only the sinker angled, the line straight)
				local at = eye + hup * SINK_GAP
				if c1 and c2 then
					local function bez(t: number): Vector3
						local u = 1 - t
						return tip * (u * u * u) + c1 * (3 * u * u * t) + c2 * (3 * u * t * t) + eye * (t * t * t)
					end
					local s = math.clamp(SINK_GAP / math.max(3 * (eye - c2).Magnitude, 1e-3), 0, 1)   -- |B'(1)| = 3|P3 - P2|
					local q = bez(1 - s)
					local got = (q - eye).Magnitude
					if got > 1e-3 then q = bez(1 - math.clamp(s * SINK_GAP / got, 0, 1)) end   -- one correction step
					at = q
				end
				vv.sinker:PivotTo(upCF(at, UP))
			end
		end
		-- a taut line cuts the surface and throws spray
		if st == "Fight" and lineTension >= F.Tension.Yellow then
			local sy = surfaceY(h.X, h.Z, h.Y)
			if tip.Y > sy and h.Y < sy then
				local c = tip:Lerp(h, (tip.Y - sy) / (tip.Y - h.Y))
				vv.sprayAt.CFrame = CFrame.new(c.X, surfaceY(c.X, c.Z, c.Y), c.Z)
				vv.spray.Rate = (lineTension - F.Tension.Yellow) * 90
			end
		end
		hookPos = h
		vv.hook:PivotTo(hcf)
		-- the fishing light, clipped on the line just above the hook's eye, lens down at the bait
		local lightId = p:GetAttribute(Gear.Attribute.Light)
		local lamp = hookLampFor(vv, Gear.Get("Light", lightId).Id)
		if lamp then
			local side = hup:Cross(Vector3.zAxis)
			side = side.Magnitude > 0.1 and side.Unit or Vector3.xAxis
			lamp:PivotTo(CFrame.fromMatrix(eye + hup * (0.22 * HOOK_SCALE), side, hup))
		end
		local wriggle = os.clock() * 7 + p.UserId % 5
		local baitOn = not hooked
		local liveSp = p:GetAttribute("LiveBait")
		local live = liveFishFor(vv, typeof(liveSp) == "string" and liveSp or nil)
		if live then   -- hung by the mouth on the point, body level, tail beating side to side
			local side = hup:Cross(Vector3.yAxis).Magnitude > 0.1 and hup:Cross(Vector3.yAxis).Unit or Vector3.xAxis
			local mouth = hcf.Position - hup * 0.05
			local beat = math.sin(os.clock() * 11 + p.UserId % 7) * 0.45
			live:PivotTo(baitOn and CFrame.lookAt(mouth, mouth - side) * CFrame.Angles(0, beat, math.sin(os.clock() * 5) * 0.2)
				* CFrame.new(0, 0, LIVE_LEN * 0.5) or HIDE)
		end
		for i = 1, 3 do
			local w = vv.hook:FindFirstChild("Worm" .. i)
			if w and w:IsA("BasePart") then
				w.Transparency = (baitOn and not live) and 0 or 1
				-- threaded on the point and round the bend; the free end (3) wriggles most
				local at = WORM_AT[i]
				w.CFrame = hcf * CFrame.new((at[1] + Vector3.new(math.sin(wriggle + i) * 0.012 * i, 0, 0)) * HOOK_SCALE)
					* CFrame.Angles(at[2] + math.sin(wriggle + i * 0.8) * 0.12 * i * i, 0, 0)
			end
		end
	else
		vv.line.Enabled, vv.leader.Enabled, vv.markGui.Enabled = false, false, false
		for _, m in { vv.hook, vv.bobber, vv.sinker } do m:PivotTo(HIDE) end
		if vv.liveFish then vv.liveFish:PivotTo(HIDE) end
		if vv.hookLamp then vv.hookLamp:PivotTo(HIDE) end
	end

	-- rod flex: bends toward the line with the tension, lags behind a fast swing (Motor6D Transform: no rebuild)
	local gripPart = f1 and f1.Part0
	if gripPart then
		local want = math.clamp(-vv.pitchVel * 0.0016, -0.22, 0.22)   -- whip
		local axis = Vector3.xAxis
		if hookPos and (st == "Fight" or st == "Sink" or st == "Land") then
			local dl = gripPart.CFrame:VectorToObjectSpace((hookPos - tip).Unit)
			local ax = Vector3.new(0, 0, -1):Cross(dl)
			if ax.Magnitude > 0.05 then axis = ax.Unit end
			want = (st == "Fight" and (0.08 + tension * 0.3) or 0.05)
		end
		if st == "Cast" then
			-- a springy whip (2026-11-21): the tip lags the swing harder, snaps through at the release and wobbles out
			local sdt = math.min(dt, 1 / 30)
			want = math.clamp(-vv.pitchVel * 0.0024, -0.32, 0.32)
			vv.flexV += ((want - vv.flex) * 320 - vv.flexV * 10) * sdt
			vv.flex = math.clamp(vv.flex + vv.flexV * sdt, -0.4, 0.4)
		else
			vv.flexV = 0
			vv.flex += (want - vv.flex) * (1 - math.exp(-12 * dt))
		end
		vv.tF1, vv.tF2 = CFrame.fromAxisAngle(axis, vv.flex * 0.6), CFrame.fromAxisAngle(axis, vv.flex)
	end
	vv.tCrank = CFrame.Angles(vv.crank, 0, 0)
	if tipA and tipA:IsA("Attachment") then
		-- soft reel clicks follow the crank (slower and lower under load); the drag buzzes while the fish takes line,
		-- louder the harder it pulls. Both fade, so nothing cuts in or out.
		local own = p == player and 1 or 0.65
		local k = 1 - math.exp(-10 * dt)
		-- The local camera follows the hook well beyond the spatial cutoff in Deep mode.
		local source = if p == player then SoundService else tipA
		local snd = loopSound(vv, "reelSound", "Reel", source, tone)
		local spin = math.clamp(vv.crankSpin / 11, 0, 1)
		local load = math.clamp(tension, 0, 1)
		local drive = 0.94 + 0.06 * math.sin(vv.crank * 2)
		snd.Volume += ((spin > 0.08 and (0.12 + 0.21 * spin) * own * drive or 0) - snd.Volume) * k
		local rush = st == "Fight" and (vv.rushEnd or 0) > os.clock()
		snd.PlaybackSpeed += ((0.84 + 0.32 * spin - 0.09 * load) * tone.Reel * (rush and 1.16 or 1) - snd.PlaybackSpeed) * k
		local zip = loopSound(vv, "zipSound", "Zip", source, tone)
		local running = st == "Fight" and vv.wasFleeing and not reeling
		zip.Volume += ((running and (0.12 + 0.2 * math.clamp(tension, 0, 1)) * own or 0) - zip.Volume) * k
		zip.PlaybackSpeed += ((0.78 + 0.4 * load) * tone.Cast - zip.PlaybackSpeed) * k
		for _, l in { snd, zip } do
			if l.Volume > 0.01 and not l.IsPlaying then l:Play() elseif l.Volume <= 0.01 and l.IsPlaying then l:Stop() end
		end
	end
end

Players.PlayerRemoving:Connect(dropVis)
Players.PlayerRemoving:Connect(dropFlyer)

-- ================================================================ underwater fishing camera (yours)
-- An overlay: whatever camera runs underneath (default or BoatCamera) keeps running; this blends the final view
-- toward a camera that follows the hook (and the hooked fish) under the surface. Nothing else is switched, so
-- the boat camera and controls are untouched, and leaving fishing in any way blends straight back.
-- It orbits the hook in the direction you turn your own camera (Deep mode: look around while you fish).
local camBlend = 0
local underlying: CFrame? = nil   -- what the camera underneath produced this frame, before the overlay
local camPos: Vector3? = nil
local camFocus: Vector3? = nil
local camDir: Vector3? = nil   -- from the focus out to the camera (follows your own camera's turn)
local camDist = 10
local camLightPart = fxPart("FishingLamp")
local camLight = Instance.new("PointLight")
camLight.Range, camLight.Brightness, camLight.Shadows = 22, 0, false
camLight.Color = Color3.fromRGB(190, 220, 235)
camLight.Parent = camLightPart
-- One local silhouette stays legible when the trench grade swallows point lights.
local hookRim = Instance.new("Highlight")
hookRim.Name = "DeepHook"
hookRim.DepthMode = Enum.HighlightDepthMode.Occluded
hookRim.FillColor = Color3.fromRGB(246, 182, 103)
hookRim.OutlineColor = Color3.fromRGB(155, 232, 255)
hookRim.Enabled = false
hookRim.Parent = fxFolder
local camParams = RaycastParams.new()
camParams.FilterType = Enum.RaycastFilterType.Include
camParams.RespectCanCollide = true
local function cameraStep(dt: number)
	local st = player:GetAttribute("FishState")
	local v = vis[player]
	local t0 = player:GetAttribute("FishT")
	local age = typeof(t0) == "number" and now() - t0 or 0
	-- when the session ends the hook goes away at once: keep looking where we were while the view blends back
	-- (cutting the overlay on that frame jumped the camera up to 35 studs in one frame when reeling in from a boat)
	local hookPos = (v and v.hookPos) or camFocus
	-- landing: hand the view back at once (slowly), so the lift and the hanging fish are seen from your own camera
	-- Deep Sea mode only: in Shallow mode you watch the bobber from your own camera (switching blends either way)
	local want = v ~= nil and v.hookPos ~= nil and player:GetAttribute("FishMode") == "Deep"
		and (st == "Sink" or st == "Fight" or (st == "Snap" and age < 0.7))
	camBlend = math.clamp(camBlend + (want and dt / 1.1 or -dt / 1.2), 0, 1)
	shakeAmp = math.max(0, shakeAmp - dt * 1.5)
	if camBlend <= 0 or not hookPos then
		camPos, camFocus, camDir = nil, nil, nil
		camLight.Brightness = 0
		hookRim.Enabled = false
		hookRim.Adornee = nil
		return
	end
	local focus = hookPos :: Vector3
	local dist = 10
	if st == "Fight" and v and v.fishVis and v.fishVis.PrimaryPart then
		local fv = v.fishVis
		local len = (fv:GetAttribute("Len") or 2.5) :: number
		focus = fv.PrimaryPart.Position
		dist = math.clamp(10 + len * 1.6, 10, 26)   -- big fish: pull back to see their runs
	end
	local sea = surfaceY(focus.X, focus.Z, focus.Y)
	local landing = st == "Land"   -- the fish leaves the water: the focus may follow it up while the view blends back
	if not landing then focus = Vector3.new(focus.X, math.min(focus.Y, sea - 1), focus.Z) end
	-- you steer it: the normal camera keeps running underneath (right-drag / touch drag / shift lock turn it, the wheel
	-- zooms), and this view orbits the hook from that same direction, its distance scaled by your zoom
	local under = cam.CFrame
	local look = under.LookVector
	local zoom = math.clamp((under.Position - cam.Focus.Position).Magnitude / 12.5, 0.5, 2.5)
	camDir = camDir and (camDir :: Vector3):Lerp(-look, 1 - math.exp(-14 * dt)).Unit or -look
	camDist += (dist * zoom - camDist) * (1 - math.exp(-8 * dt))
	camFocus = camFocus and (camFocus :: Vector3):Lerp(focus, 1 - math.exp(-6 * dt)) or focus
	-- The hook is already smoothed. Limit extra vertical lag at close zoom on a fast descent.
	if st == "Sink" and want then
		local lag = (camFocus :: Vector3).Y - focus.Y
		if lag > camDist * 0.15 then
			camFocus = (camFocus :: Vector3) - UP * (lag - camDist * 0.15)
		end
	end
	local world = workspace:FindFirstChild("World")
	if world then camParams.FilterDescendantsInstances = { world } end
	local to = (camFocus :: Vector3) + (camDir :: Vector3) * camDist
	if not landing then to = Vector3.new(to.X, math.min(to.Y, surfaceY(to.X, to.Z, to.Y) - 1.6), to.Z) end   -- stay under the surface
	local o = to - (camFocus :: Vector3)
	local hit = world and o.Magnitude > 0.1 and workspace:Spherecast(camFocus :: Vector3, 0.6, o, camParams)
	camPos = hit and (camFocus :: Vector3) + o.Unit * math.max(hit.Distance - 0.4, 1.5) or to   -- never behind rock
	local fishCF = CFrame.lookAt(camPos :: Vector3, camFocus :: Vector3)
	-- deep water is near black (UnderwaterConfig): a soft lamp at the camera keeps the hook and the fish readable
	local depth = sea - focus.Y
	local deep = math.clamp((depth - 100) / 240, 0, 1) * camBlend
	camLight.Brightness = math.clamp((depth - 25) / 60, 0, 1) * (1.6 + 3 * deep) * camBlend
	camLightPart.CFrame = CFrame.new((camPos :: Vector3):Lerp(camFocus :: Vector3, 0.35 + 0.42 * deep))
	hookRim.Enabled = deep > 0 and st == "Sink" and v ~= nil
	if hookRim.Enabled and v then
		hookRim.Adornee = v.hook
		hookRim.FillTransparency = 1 - deep * math.clamp(0.25 + camDist / 48, 0, 0.75)
		hookRim.OutlineTransparency = 1 - deep * 0.85
	end
	if shakeAmp > 0 then
		local c = os.clock() * 40
		fishCF *= CFrame.Angles(math.noise(c, 1) * shakeAmp * 0.12, math.noise(c, 2) * shakeAmp * 0.12, 0)
	end
	underlying = cam.CFrame
	cam.CFrame = cam.CFrame:Lerp(fishCF, smooth(camBlend))
end
-- The default camera builds each frame from cam.CFrame: hand it back its own last view first, or it would drift
-- toward the fishing camera's angle and come back pitched oddly after fishing.
-- Restored before Input, not just before Camera: the control scripts read the camera there to turn W/A/S/D into a
-- direction, and with the fishing view still in place walking went wherever the underwater camera happened to face.
RunService:BindToRenderStep("FishingCamRestore", Enum.RenderPriority.Input.Value - 1, function()
	if underlying then
		cam.CFrame = underlying
		underlying = nil
	end
end)

-- ================================================================ UI (yours), built new for V2
local gui = Instance.new("ScreenGui")
gui.Name = "FishingUI"
gui.ResetOnSpawn = false
gui.DisplayOrder = 4
gui.IgnoreGuiInset = true
gui.Parent = player:WaitForChild("PlayerGui")
local new = UI.New

-- power gauge: a tall bar beside your character while you draw the rod back
local power = new("Frame", gui, { Name = "Power", AnchorPoint = Vector2.new(0, 0.5), Size = UDim2.fromOffset(8, 132),
	BackgroundColor3 = C.well, BackgroundTransparency = 0.2, Visible = false })   -- slim (the user, 2026-11-17)
new("UICorner", power, { CornerRadius = UDim.new(0, 2) })
local powerFill = new("Frame", power, { AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1), Size = UDim2.fromScale(1, 0),
	BackgroundColor3 = C.cream })
new("UICorner", powerFill, { CornerRadius = UDim.new(0, 2) })

-- no panel: tension shows on the line's colour and as a soft glow at the screen edges (red, pulsing when critical);
-- a single quiet line of text says only what the player has to know right now (cue)
local edge = new("Frame", gui, { Name = "TensionEdge", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) })
local edges: { Frame } = {}
for i, e in { { 0, 0, 1, 0.16, 90 }, { 0, 0.84, 1, 0.16, -90 }, { 0, 0, 0.12, 1, 0 }, { 0.88, 0, 0.12, 1, 180 } } do
	local f = new("Frame", edge, { Position = UDim2.fromScale(e[1], e[2]), Size = UDim2.fromScale(e[3], e[4]),
		BackgroundColor3 = Color3.fromRGB(200, 40, 30), BackgroundTransparency = 1, BorderSizePixel = 0 })
	new("UIGradient", f, { Rotation = e[5], Transparency = NumberSequence.new(0, 1) })
	edges[i] = f
end
local cue = UI.Label(gui, "", 18, C.cream, UI.Font.Label, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -104),
	Size = UDim2.fromOffset(460, 22), TextXAlignment = CENTER, TextTransparency = 1, TextStrokeColor3 = C.well, TextStrokeTransparency = 1 })
-- (the big centre shouts FISH ON / SNAP / THROWN / SNAGGED were removed at the user's request, 2026-11-17)
-- the catch card, particles and jingle: shared/CatchFX (2026-11-21; the old toast with the fish viewport is gone)

-- touch buttons (phones / tablets): hold Reel, hold Give line, tap Cut. Tapping anywhere else also reels.
local touchUI = new("Frame", gui, { Name = "Touch", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Visible = false })
local function roundButton(name: string, text: string, size: number, pos: UDim2, face: Color3, ink: Color3): TextButton
	local b = new("TextButton", touchUI, { Name = name, Text = text, TextSize = size > 80 and 20 or 16, Font = UI.Font.Label, TextColor3 = ink,
		AutoButtonColor = false, AnchorPoint = Vector2.new(0.5, 0.5), Position = pos, Size = UDim2.fromOffset(size, size),
		BackgroundColor3 = face, BackgroundTransparency = 0.05 })
	new("UICorner", b, { CornerRadius = UDim.new(0.5, 0) })
	return b
end
-- depth switch, left of the hotbar while a rod is in hand. Click / tap it, or Q / D-pad up, to switch Shallow <-> Deep
-- (the server decides).
local modeBtn = new("TextButton", gui, { Name = "DepthMode", Text = "", AutoButtonColor = false, AnchorPoint = Vector2.new(1, 1),
	Position = UDim2.new(0.5, -300, 1, -10), Size = UDim2.fromOffset(150, 56), BackgroundColor3 = C.deck,
	BackgroundTransparency = UI.GLASS, Visible = false })
new("UICorner", modeBtn, { CornerRadius = UDim.new(0, 6) })
UI.Edge(modeBtn)
-- a phone (2026-12-01): the plaque and its deck ride in one row above the hotbar, a little smaller (the thumbstick owns
-- the corner left of the hotbar); PLAQUE_K is that size, the pulse on a mode switch springs back to it
local PHONE = UI.IsPhone()
local PLAQUE_K = PHONE and 0.78 or 1
local modeScale = new("UIScale", modeBtn, { Scale = PLAQUE_K })
-- the key, until you have switched a few times
local modeKey = new("Frame", modeBtn, { Position = UDim2.fromOffset(10, 11), Size = UDim2.fromOffset(20, 20), BackgroundColor3 = C.well })
new("UICorner", modeKey, { CornerRadius = UDim.new(0, 3) })
UI.Label(modeKey, "Q", 14, C.soft, UI.Font.Label, { Size = UDim2.fromScale(1, 1), TextXAlignment = CENTER })
local modeTitle = UI.Label(modeBtn, "Shallow", 17, C.cream, UI.Font.Label, { Position = UDim2.fromOffset(38, 10), Size = UDim2.new(1, -48, 0, 22) })
local modeSub = UI.Label(modeBtn, "", 15, C.soft, UI.Font.Body, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -10, 0, 10),
	Size = UDim2.fromOffset(60, 22), TextXAlignment = Enum.TextXAlignment.Right })   -- how deep this rod reaches
local modeSeg: { Frame } = {}
for i = 1, 2 do   -- the switch: left cell = Shallow, right cell = Deep
	modeSeg[i] = new("Frame", modeBtn, { Position = UDim2.new((i - 1) * 0.5, i == 1 and 10 or 2, 1, -14), Size = UDim2.new(0.5, -12, 0, 4),
		BackgroundColor3 = C.well })
	new("UICorner", modeSeg[i], { CornerRadius = UDim.new(0, 2) })
end
local modeShade = new("Frame", modeBtn, { Name = "Locked", Size = UDim2.fromScale(1, 1), ZIndex = 5,
	BackgroundColor3 = C.deck, BackgroundTransparency = 0.4, Visible = false })   -- greyed while the line is out
new("UICorner", modeShade, { CornerRadius = UDim.new(0, 6) })
local modeSwitches = 0
local shownMode: string? = nil
local function modeLocked(): boolean   -- the depth mode is chosen before the cast; reel in to change it
	local st = player:GetAttribute("FishState")
	return st ~= nil and st ~= "Charge"
end
local function toggleMode()
	if modeLocked() then
		Sfx.Play("Clack", nil, 0.6, 0.75)   -- a dull tick instead of a text
		return
	end
	modeSwitches += 1
	remote:FireServer("Mode", (player:GetAttribute("FishMode") or F.Modes.Default) == "Shallow" and "Deep" or "Shallow")
	Sfx.Play("Clack")
end
modeBtn.Activated:Connect(toggleMode)

-- ---------------------------------------------------------------- gear tiles (2026-11-18), a deck behind the depth plaque
-- The bait and the hook light in use, each with its real model; they open the Rod Rack on that page (again = close).
-- The user (2026-11-18): hidden like sheets behind the plaque, opening on hover. Collapsed, the three tuck behind the
-- plaque with only their top edges peeking (4 / 8 / 12 px); with the mouse over the plaque or the deck they fan out
-- above it, and fold back 0.3 s after it leaves. Touch / gamepad (no hover) keep them open. The plaque itself (the
-- protected DepthMode block) is untouched: the hover is read from the mouse position, not from events on it.
local gearTiles = new("Frame", gui, { Name = "GearTiles", AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(0.5, -300, 1, -10),
	Size = UDim2.fromOffset(150, 56), BackgroundTransparency = 1, Visible = false, ZIndex = -4 })   -- under the plaque (Global ZIndex)
local TILE_H, TILE_GAP, PEEK = 40, 6, 4
if PHONE then new("UIScale", gearTiles, { Scale = PLAQUE_K }) end
type GearTile = { button: TextButton, title: TextLabel, sub: TextLabel, pic: ViewportFrame?, picId: string?, k: number }
local function gearTile(name: string, k: number): GearTile   -- k = 1 nearest the plaque
	-- folded, a tile is only its own peeking strip (PEEK tall, clipped): the plaque is half see-through, so a full tile
	-- tucked behind it showed through as lines across the plaque (the user, 2026-11-18)
	local b = new("TextButton", gearTiles, { Name = name, Text = "", AutoButtonColor = false, Size = UDim2.fromOffset(150 - 6 * k, PEEK),
		Position = UDim2.fromOffset(3 * k, -PEEK * k), BackgroundColor3 = C.raised, BackgroundTransparency = 0.1,
		ClipsDescendants = true })
	new("UICorner", b, { CornerRadius = UDim.new(0, 6) })
	local t = UI.Label(b, "", 14, C.cream, UI.Font.Label, { Position = UDim2.fromOffset(48, 0), Size = UDim2.new(1, -51, 1, 0), TextWrapped = true,
		TextTruncate = Enum.TextTruncate.AtEnd })
	local s = UI.Label(b, "", 14, C.soft, UI.Font.Body, { Position = UDim2.fromOffset(48, 20), Size = UDim2.new(1, -51, 0, 16) })
	UI.Hover(b)
	-- FishingUI layers by Global ZIndex: the tile and everything on it sit under the plaque (ZIndex 1), the nearer sheet on top
	b.ZIndex = -k
	for _, d in b:GetDescendants() do
		if d:IsA("GuiObject") then d.ZIndex = -k end
	end
	return { button = b, title = t, sub = s, pic = nil, picId = nil, k = k }
end
local baitTile = gearTile("Bait", 1)
local lightTile = gearTile("HookLight", 2)
-- (the LIVE BAIT tile and key L were removed 2026-12-08, the user: "remove this feature")
local deck = { baitTile, lightTile }
local deckOpen, deckOverT = false, -math.huge
local DECK_TWEEN = TweenInfo.new(0.22, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
local function setDeck(open: boolean)
	if open == deckOpen then return end
	deckOpen = open
	for _, t in deck do
		local k = t.k
		-- (a phone lays the open deck out sideways, to the right of the plaque, bottoms in line: see PHONE above)
		local openAt = PHONE and UDim2.fromOffset((150 + TILE_GAP) * k, 56 - TILE_H) or UDim2.fromOffset(0, -(TILE_H + TILE_GAP) * k)
		TweenService:Create(t.button, DECK_TWEEN, {
			Position = open and openAt or UDim2.fromOffset(3 * k, -PEEK * k),
			Size = open and UDim2.fromOffset(150, TILE_H) or UDim2.fromOffset(150 - 6 * k, PEEK) }):Play()
		for _, l in { t.title, t.sub } do TweenService:Create(l, DECK_TWEEN, { TextTransparency = open and 0 or 1 }):Play() end
		if t.pic then TweenService:Create(t.pic, DECK_TWEEN, { ImageTransparency = open and 0 or 1 }):Play() end
	end
end
for _, t in deck do t.title.TextTransparency, t.sub.TextTransparency = 1, 1 end
-- hover = the mouse over the plaque (plus the peeking edges above it), or over a tile. Read from MouseEnter / MouseLeave
-- (they fire for every GuiObject under the cursor, covered or not): a non-Active hit zone under the plaque, and the tiles.
-- Comparing GetMouseLocation with AbsolutePosition broke on the top-bar inset (58 px off, 2026-11-18 check).
local hovered: { [Instance]: boolean } = {}
local function watchHover(g: GuiObject)
	g.MouseEnter:Connect(function() hovered[g] = true end)
	g.MouseLeave:Connect(function() hovered[g] = nil end)
end
local hitZone = new("Frame", gearTiles, { Name = "HoverZone", BackgroundTransparency = 1, Active = false, ZIndex = -5,
	Position = UDim2.fromOffset(0, -(PEEK * #deck + 2)), Size = UDim2.new(1, 0, 1, PEEK * #deck + 2) })
watchHover(hitZone)
for _, t in deck do watchHover(t.button) end
local function deckStep()
	local last = UIS:GetLastInputType()
	local hoverless = not UIS.MouseEnabled or last == Enum.UserInputType.Touch or last.Name:find("Gamepad") ~= nil
	if next(hovered) ~= nil then deckOverT = os.clock() end
	setDeck(hoverless or os.clock() - deckOverT < 0.3)
end
local baitCounts: { [string]: number } = {}
local function rackOpen(tab: string)
	local rack = player.PlayerGui:FindFirstChild("RodRack")
	local ev = rack and rack:FindFirstChild("SetOpen")
	if ev and ev:IsA("BindableEvent") then ev:Fire("Toggle", tab) end
end
baitTile.button.Activated:Connect(function() rackOpen("Baits") end)
lightTile.button.Activated:Connect(function() rackOpen("Lights") end)
local logEvent = RS:WaitForChild("FishLog") :: RemoteEvent
local function takeCounts(data: any)
	if typeof(data) == "table" and typeof(data.Baits) == "table" then baitCounts = data.Baits end
end
logEvent.OnClientEvent:Connect(takeCounts)
task.spawn(function()
	local ok, data = pcall(function() return (RS:WaitForChild("GetFishLog") :: RemoteFunction):InvokeServer() end)
	if ok then takeCounts(data) end
end)

-- what the tiles say (every frame while shown; cheap: text only changes when the gear does)
local function tilePicture(t: GearTile, slot: string, id: string)
	if t.picId == id then return end
	local folder = RS:FindFirstChild("GearPreviews")
	local src = folder and folder:FindFirstChild(slot)
	src = src and src:FindFirstChild(id)
	if t.pic then t.pic:Destroy() end
	t.pic, t.picId = nil, nil
	if not src then return end   -- not built yet: looked for again next frame
	t.picId = id
	t.pic = UI.Picture(t.button, src:Clone(), nil, { Position = UDim2.fromOffset(5, 3), Size = UDim2.fromOffset(40, 34), ZIndex = -t.k,
		ImageTransparency = deckOpen and 0 or 1 })
end
local function gearTilesStep()
	local bait = Gear.Get("Bait", player:GetAttribute(Gear.Attribute.Bait))
	local n = bait.Free and nil or baitCounts[bait.Id]
	baitTile.title.Text = bait.Name
	baitTile.title.Size = UDim2.new(1, -51, 1, n and -16 or 0)   -- room for the count under the name
	baitTile.sub.Text = n and string.format("%d left", n) or ""
	tilePicture(baitTile, "Bait", bait.Id)
	local light = Gear.Get("Light", player:GetAttribute(Gear.Attribute.Light))
	lightTile.title.Text = light.Name
	tilePicture(lightTile, "Light", light.Id)
end

-- gear sounds (S10): the server sets these when the player changes bait, hook light or lantern. The first
-- value (the profile loading) is silent.
for attr, role in { [Gear.Attribute.Bait] = "Bait", [Gear.Attribute.Light] = "LightClick", [Gear.Attribute.Lantern] = "Lamp" } do
	local was = player:GetAttribute(attr)
	player:GetAttributeChangedSignal(attr):Connect(function()
		local now = player:GetAttribute(attr)
		if was ~= nil then Sfx.Play(role) end
		was = now
	end)
end

local reelBtn = roundButton("Reel", "Reel", 96, UDim2.new(1, -90, 1, -220), C.lamp, C.ink)
local giveBtn = roundButton("Give", "Give\nline", 64, UDim2.new(1, -190, 1, -190), C.raised, C.cream)
local cutBtn = roundButton("Cut", "Cut", 52, UDim2.new(1, -170, 1, -280), C.buoy, C.cream)

-- ================================================================ input (yours)
local function myRoot(): BasePart?
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	return (root and root:IsA("BasePart")) and root or nil
end

-- where a cast would go: direction from the cursor (camera look on gamepad), distance from the power
local function aimTarget(root: BasePart, pw: number): Vector3
	local dir: Vector3? = nil
	if not UIS:GetLastInputType().Name:find("Gamepad") then
		local m = UIS:GetMouseLocation()
		local ray = cam:ViewportPointToRay(m.X, m.Y)
		local sea = surfaceY(root.Position.X, root.Position.Z, root.Position.Y)
		if ray.Direction.Y < -0.02 then
			local hit = ray.Origin + ray.Direction * ((sea - ray.Origin.Y) / ray.Direction.Y)
			local fl = flat(hit - root.Position)
			if fl.Magnitude > 1 then dir = fl.Unit end
		end
		if not dir then
			local fl = flat(ray.Direction)
			if fl.Magnitude > 0.01 then dir = fl.Unit end
		end
	end
	if not dir then
		local fl = flat(cam.CFrame.LookVector)
		dir = fl.Magnitude > 0.01 and fl.Unit or root.CFrame.LookVector
	end
	local a = dir :: Vector3
	-- the same distance the server will use (a heavy bait casts shorter)
	local bait = Gear.Get("Bait", player:GetAttribute(Gear.Attribute.Bait))
	local d = F.MinCast + pw * (F.MaxCast * Gear.Mod(bait, "Cast") - F.MinCast)
	local x, z = root.Position.X + a.X * d, root.Position.Z + a.Z * d
	return Vector3.new(x, surfaceY(x, z, root.Position.Y), z)
end

local msgText, msgUntil = "", 0
local function flash(text: string)
	if text == "" then return end
	msgText, msgUntil = text, os.clock() + 2.5
end

local charging = false
local function setReel(on: boolean)
	if reelHeld == on then return end
	reelHeld = on
	local v = vis[player]
	if on and v then   -- your own "?" clears on the press, not a round trip later (others see FishReel)
		v.mark = false
		v.markGui.Enabled = false
	end
	remote:FireServer("Reel", on)
end
local giveHeld = false
local function setGive(on: boolean)
	if giveHeld == on then return end
	giveHeld = on
	remote:FireServer("Give", on)
end

-- Facing the cast while standing: an AlignOrientation (physics), never a CFrame write on the root. Writing the root's
-- CFrame every frame teleported the character and broke its footing on a moving deck (measured: twice the slide on a
-- still boat while charging).
local faceAtt: Attachment? = nil
local faceAlign: AlignOrientation? = nil
local faceHum: Humanoid? = nil
local function setFacing(root: BasePart?, hum: Humanoid?, dir: Vector3?)
	if dir and root and hum and not hum.SeatPart then
		if not faceAlign or faceAlign.Parent ~= root then
			if faceAtt then faceAtt:Destroy() end
			if faceAlign then faceAlign:Destroy() end
			local a = Instance.new("Attachment")
			a.Name = "FishFace"
			a.Parent = root
			local al = Instance.new("AlignOrientation")
			al.Name = "FishFace"
			al.Mode = Enum.OrientationAlignmentMode.OneAttachment
			al.Attachment0 = a
			al.RigidityEnabled = false
			al.MaxTorque = 4e5
			al.Responsiveness = 30
			al.Parent = root
			faceAtt, faceAlign = a, al
		end
		local al = faceAlign :: AlignOrientation
		al.CFrame = CFrame.lookAt(Vector3.zero, dir)
		al.Enabled = true
		hum.AutoRotate = false
		faceHum = hum
	else
		if faceAlign then faceAlign.Enabled = false end
		if faceHum then
			faceHum.AutoRotate = true
			faceHum = nil
		end
	end
end

local function pressMain()
	local dialogue = player.PlayerGui:FindFirstChild("Dialogue")
	if dialogue and dialogue:IsA("ScreenGui") and dialogue.Enabled then return end
	if player:GetAttribute("HoverNotice") then return end   -- the click is for a quest-board notice (QuestBoard), not a cast
	local char = player.Character
	if not char then return end
	local st = player:GetAttribute("FishState")
	if st == "Sink" or st == "Fight" then
		setReel(true)
		return
	end
	if st then return end
	local why = F.Spot(char)
	if why then
		flash(why)
		return
	end
	charging, localChargeStart = true, os.clock()
	remote:FireServer("Charge")
end
local function releaseMain()
	if charging then
		charging = false
		local root = myRoot()
		local char = player.Character
		if not root or not char then return end
		local pw = powerAt(os.clock() - localChargeStart)
		remote:FireServer("Cast", aimTarget(root, pw), pw)   -- onto land too: it lands there and nothing bites
		return
	end
	setReel(false)
end

local bound: { [Tool]: boolean } = setmetatable({}, { __mode = "k" }) :: any
local equipped = false
local function onGive(_: string, state: Enum.UserInputState): Enum.ContextActionResult
	setGive(state == Enum.UserInputState.Begin)
	return Enum.ContextActionResult.Sink
end
local function onCut(_: string, state: Enum.UserInputState): Enum.ContextActionResult
	if state == Enum.UserInputState.Begin then
		if player:GetAttribute("FishState") then Sfx.Play("Cut") end
		remote:FireServer("Stop")
	end
	return Enum.ContextActionResult.Sink
end
local actionsBound = false
local function bindActions(on: boolean)
	if on == actionsBound then return end
	actionsBound = on
	if on then
		CAS:BindActionAtPriority("FishGiveLine", onGive, false, 3000, table.unpack(F.Controls.GiveLine))
		CAS:BindActionAtPriority("FishCutLine", onCut, false, 3000, table.unpack(F.Controls.CutLine))
	else
		CAS:UnbindAction("FishGiveLine")
		CAS:UnbindAction("FishCutLine")
		setGive(false)
	end
end

local function bindRod(tool: Tool)   -- (called each time the rod comes into the hand)
	equipped = true
	Sfx.Play("RodOut")
	if bound[tool] then return end
	bound[tool] = true
	tool.Activated:Connect(pressMain)
	tool.Deactivated:Connect(releaseMain)
	tool.Equipped:Connect(function() equipped = true end)
	tool.Unequipped:Connect(function()
		equipped = false
		Sfx.Play("RodAway")
		charging = false
		setReel(false)
		if player:GetAttribute("FishState") then remote:FireServer("Stop") end
	end)
end
local function watch(char: Model)
	for _, c in char:GetChildren() do
		if F.IsRod(c) then bindRod(c :: Tool) end
	end
	char.ChildAdded:Connect(function(c)
		if F.IsRod(c) then bindRod(c :: Tool) end
	end)
	char.ChildRemoved:Connect(function(c)
		if F.IsRod(c) and not rodIn(char) then equipped = false end
	end)
end
if player.Character then watch(player.Character) end
player.CharacterAdded:Connect(function(char)
	charging, equipped = false, false
	reelHeld, giveHeld = false, false
	faceAlign, faceAtt, faceHum = nil, nil, nil
	watch(char)
end)

-- touch buttons
reelBtn.InputBegan:Connect(function(i) if i.UserInputType == Enum.UserInputType.Touch then setReel(true) end end)
reelBtn.InputEnded:Connect(function(i) if i.UserInputType == Enum.UserInputType.Touch then setReel(false) end end)
giveBtn.InputBegan:Connect(function(i) if i.UserInputType == Enum.UserInputType.Touch then setGive(true) end end)
giveBtn.InputEnded:Connect(function(i) if i.UserInputType == Enum.UserInputType.Touch then setGive(false) end end)
cutBtn.Activated:Connect(function() remote:FireServer("Stop") end)
-- depth mode key (only with a rod in hand; the plaque is the touch button)
UIS.InputBegan:Connect(function(input: InputObject, processed: boolean)
	if not processed and equipped and table.find(F.Controls.Mode, input.KeyCode) then toggleMode() end
end)

-- ================================================================ server messages
local creakAt = 0
local buzzAt = 0
local singLine: Sound? = nil   -- F5: the line sings under load (own fight), from the feel sheet's SingLine loop
-- (2026-11-17, the user: "remove unnecessary fishing texts") sounds carry the events; the shouts, the advice lines after them
-- (snap / thrown / snagged / cut / heavy), the first-casts control hints and the snag warning ("On the bottom: REEL!",
-- player attribute FishSnag, still set by the server) are gone

remote.OnClientEvent:Connect(function(kind: any, data: any)
	if kind == "Error" and typeof(data) == "string" then
		flash(data)
		charging = false
	elseif kind == "FishOn" then
		local heavy = typeof(data) == "table" and data.Heavy
		Sfx.Play(heavy and "HooksetHeavy" or "Hookset")
		Sfx.Buzz(heavy and "Heavy" or "Medium")
		CamFX.Punch(heavy and 4 or 3, 0.08, 0.25)   -- F4: the take lands on one frame (off with Reduce camera motion)
		if heavy then   -- a heavy fish (it fights longer): the rod groans as it takes it
			playLocal("Creak", 0.45, 1.1)
			shakeCam(0.25)
		end
		-- heavier than the rod is built for (its Max Kg): the line is overloaded for this fight, and the player is told why
		if typeof(data) == "table" and typeof(data.Over) == "number" and typeof(data.Kg) == "number" then
			flash(string.format("Too heavy for this rod: %s, built for %s", F.StatText("MaxKg", math.max(1, math.floor(data.Kg + 0.5))),
				F.StatText("MaxKg", data.Over)))
			playLocal("Creak", 0.5, 0.85)
		end
	elseif kind == "Snap" then
		Sfx.Play("Snap")
		Sfx.Buzz("Medium")
	elseif kind == "Thrown" then
		Sfx.Play("Thrown")
		if data == true and player:GetAttribute("StoryStep") == "Shallow" and player:GetAttribute("Set_FirstShift") then
			flash("Missed the bite. Reel when you see !")
		end
	elseif kind == "Snagged" then
		Sfx.Play("Snag")
		Sfx.Buzz("Light")
	elseif kind == "Caught" and typeof(data) == "table" then
		local r = Rarity.Get(data.Rarity)
		myCatchRarity = r.Name   -- the burst and jingle at the rod tip use this for your own fish (stepPlayer, Land)
		-- (2026-12-10) a rare roll (CatchOdds: species x size x mutation) lifts the rod-tip burst, jingle, light and camera
		-- to a higher rung of the same ladder, and the fish rises out of the water on a rising tone
		local ot = CatchOdds.TierOf(tonumber(data.Odds))
		local lift = ({ [2] = "Epic", [3] = "Legendary", [4] = "Mythical", [5] = "Unique" } :: { [number]: string })[ot]
		if lift and r.Rank < 8 and Rarity.Get(lift).Rank > r.Rank then myCatchRarity = lift end
		if ot >= 2 then Sfx.Play("Rise", nil, 0.3 + 0.08 * ot, 0.85 + 0.06 * ot) end
		local secretSpot = false   -- a secret zone announces itself only on the catch
		if typeof(data.Zone) == "string" then
			for _, z in F.Zones do if z.Name == data.Zone and z.Secret then secretSpot = true end end
		end
		-- the simple catch card (CatchFX.Card), shown as the fish reaches the rod tip, with the burst and the jingle.
		-- Secret / Divine catches get the discovery banner instead (SpecialCatch.client).
		if r.Rank < 8 then
			task.delay(math.max(F.LandLift - 0.05, 0), CatchFX.Card, {
				Name = F.DisplayName(tostring(data.Species)), Species = data.Species, Rarity = r.Name, Weight = data.Weight, Variant = data.Variant,
				NewSpecies = data.NewSpecies, NewRecord = data.NewRecord, BagFull = data.BagFull, Unlocked = data.Unlocked, Twin = data.Twin,
				Fee = data.Fee, Bloom = data.Bloom, TinyGift = data.TinyGift,
				SecretSpot = secretSpot, Bag = data.Bag, Size = data.Size, Odds = data.Odds,
			})
		end
		playLocal("Splash", 0.35, 1.4)
	end
end)

-- ================================================================ per-frame HUD
-- No walking or jumping while the line is out (the user, 2026-11-18: "when you cast, you can't move your character"):
-- from the cast until the session ends (Cast / Sink / Fight / Land / Snap) the Humanoid's WalkSpeed and JumpHeight are
-- held at 0 and put back afterwards. (This place has no PlayerModule to switch the controls off: waiting for one hung
-- the whole script, 2026-11-18.) Reel, give line, cut and the camera still work; X (cut) or reeling in ends it.
-- (2026-12-14, the user: "move just a little bit while fishing, only in shallow mode") creep = a bobber in the water
-- (Sink / Fight in Shallow): a slow shuffle (F.Modes.Creep x walk speed) within F.Modes.CreepR of where you cast; at
-- the edge only steps back in are allowed. Never a jump.
local lockedHum: Humanoid? = nil
local savedWalk, savedJump, savedPower = 16, 7.2, 50   -- savedWalk: the dry-land speed (NeutralBuoyancy's wading slow taken out)
local anchor: Vector3? = nil
-- the ground test: a small box just under the feet 1.5 ahead (an overlap, not a ray: rays that start inside a rock's
-- convex hull miss it, and the cave islands are big hulls)
local creepProbe = Instance.new("Part")   -- (never parented: GetPartsInPart works on it outside workspace)
creepProbe.Anchored, creepProbe.CanCollide, creepProbe.CanQuery, creepProbe.CanTouch = true, false, false, false
creepProbe.Size = Vector3.new(0.6, 0.8, 0.6)
local creepOverlap = OverlapParams.new()
creepOverlap.FilterType = Enum.RaycastFilterType.Exclude
creepOverlap.RespectCanCollide = true
local function firmAhead(hum: Humanoid, root: BasePart): boolean
	local ahead = root.Position + hum.MoveDirection * 1.5
	local legs = hum.RigType == Enum.HumanoidRigType.R6 and 2 or hum.HipHeight   -- (R6: HipHeight is 0, the legs are 2)
	local feet = root.Position.Y - legs - root.Size.Y / 2
	if feet < CaveWater.Height(ahead.X, ahead.Z, ahead.Y) + 0.2 then return false end   -- wading: no shuffling out
	creepProbe.CFrame = CFrame.new(ahead.X, feet - 0.35, ahead.Z)
	creepOverlap.FilterDescendantsInstances = { hum.Parent :: Instance }
	for _, part in workspace:GetPartsInPart(creepProbe, creepOverlap) do
		if part.Anchored then return true end   -- fixed ground (a boat's hull is not: it drifts from the anchor)
	end
	return false
end
local lastWant = 0
-- shortcut: copies NeutralBuoyancy's WADE_SLOW 0.45 (its setWade scales WalkSpeed by this); move both together
local function wadeK(h: Humanoid): number
	local c = h.Parent
	return 1 - 0.45 * ((c and c:GetAttribute("Wading")) or 0)
end
local function lockMove(on: boolean, hum: Humanoid?, creep: boolean?, root: BasePart?)
	if on and hum then
		if lockedHum ~= hum then
			if lockedHum then lockMove(false, nil) end
			lockedHum = hum
			savedWalk, savedJump, savedPower = hum.WalkSpeed / wadeK(hum), hum.JumpHeight, hum.JumpPower
			anchor = root and root.Position
			hum.JumpHeight, hum.JumpPower = 0, 0   -- both: UseJumpPower characters ignore JumpHeight
		end
		local want = 0
		if creep and anchor and root then
			local off = root.Position - anchor
			off = Vector3.new(off.X, 0, off.Z)
			local back = off.Magnitude > 1e-3 and hum.MoveDirection:Dot(-off.Unit) > 0.2
			if off.Magnitude < F.Modes.CreepR or back then
				-- only onto firm, fixed ground above the water: never off a pier edge (the line would end) or on a moving hull
				if firmAhead(hum, root) then want = savedWalk * F.Modes.Creep end
			end
		end
		if hum.WalkSpeed ~= want then hum.WalkSpeed = want end   -- every frame: setWade rescales it while wading
		lastWant = want
	elseif not on and lockedHum then
		local h = lockedHum
		lockedHum = nil
		-- only put back what is still ours (an admin speed change meanwhile stands); /0.55: one frame of setWade's rescale
		if h.WalkSpeed <= lastWant / 0.55 + 0.01 then h.WalkSpeed = savedWalk * wadeK(h) end
		if h.JumpHeight == 0 then h.JumpHeight = savedJump end
		if h.JumpPower == 0 then h.JumpPower = savedPower end
	end
end

local edgeAlpha = 0
local function hudStep(dt: number)
	local st = player:GetAttribute("FishState")
	local char = player.Character
	local root = myRoot()
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local touch = UI.TouchOnly()   -- (touch with no keyboard; Studio: workspace ForceTouch)
	local pad = UIS:GetLastInputType().Name:find("Gamepad") ~= nil
	local active = typeof(st) == "string" and ACTIVE[st] == true
	local creep = (st == "Sink" or st == "Fight") and (player:GetAttribute("FishMode") or F.Modes.Default) == "Shallow"
	lockMove(active and hum ~= nil and hum.Health > 0, hum, creep, root)
	bindActions(active and (st == "Sink" or st == "Fight"))
	touchUI.Visible = touch and active

	-- gear tiles over the depth plaque
	gearTiles.Visible = equipped
	if not equipped and next(hovered) then table.clear(hovered) end   -- hidden frames get no MouseLeave
	if equipped then
		gearTilesStep()
		deckStep()
	end
	-- depth mode plaque, left of the hotbar
	modeBtn.Visible = equipped
	if equipped then
		modeShade.Visible = modeLocked()
		local mode = player:GetAttribute("FishMode") or F.Modes.Default
		local tool = rodIn(char)
		local rodD = F.RodById[tool and tool:GetAttribute("RodId") or ""] or F.RodById[F.StarterRod]
		if mode .. rodD.Id ~= shownMode then
			if shownMode and shownMode:sub(1, #mode) ~= mode then   -- a small pulse on a mode switch
				modeScale.Scale = 1.08 * PLAQUE_K
				TweenService:Create(modeScale, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = PLAQUE_K }):Play()
			end
			shownMode = mode .. rodD.Id
			modeTitle.Text = mode == "Deep" and "Deep sea" or "Shallow"
			modeSub.Text = mode == "Deep" and F.StatText("MaxDepth", rodD.Stats.MaxDepth) or ""
			for i, seg in modeSeg do
				local on = (i == 1) == (mode ~= "Deep")
				seg.BackgroundColor3 = on and C.cream or C.well
			end
		end
		modeKey.Visible = not touch and not pad and modeSwitches < 3
		modeTitle.Position = UDim2.fromOffset(modeKey.Visible and 38 or 11, 10)
		local fb = player.PlayerGui:FindFirstChild("FishBag")
		local hotbar = fb and fb:FindFirstChild("Bar")
		local w = (hotbar and hotbar:IsA("GuiObject")) and hotbar.AbsoluteSize.X or 560
		if PHONE then   -- the plaque and the three gear tiles in one centred row just above the hotbar
			local hh = (hotbar and hotbar:IsA("GuiObject")) and hotbar.AbsoluteSize.Y or 45
			local row = (150 * 4 + 6 * 3) * PLAQUE_K
			modeBtn.Position = UDim2.new(0.5, -row / 2 + 150 * PLAQUE_K, 1, -10 - hh - 6)
		else
			modeBtn.Position = UDim2.new(0.5, -w / 2 - 8, 1, -10)
		end
		gearTiles.Position = modeBtn.Position   -- the deck stayed at a fixed -300 and slid out from under the plaque (2026-11-21)
	else
		shownMode = nil   -- re-read the rod's depth when one is taken in hand again
	end

	-- power gauge beside the character
	power.Visible = st == "Charge" and root ~= nil
	local faceDir: Vector3? = nil
	if power.Visible and root then
		local pw = powerAt(os.clock() - localChargeStart)
		powerFill.Size = UDim2.fromScale(1, pw)
		local sp = cam:WorldToViewportPoint(root.Position + cam.CFrame.RightVector * 2.4 + UP * 0.8)
		power.Position = UDim2.fromOffset(sp.X, sp.Y)
		localAim = aimTarget(root, pw)
		local fl = flat((localAim :: Vector3) - root.Position)
		if fl.Magnitude > 0.5 then faceDir = fl.Unit end
	end
	local t0 = player:GetAttribute("FishT")
	local age = typeof(t0) == "number" and now() - t0 or 0
	if st == "Cast" and age < 0.5 and root and localAim then   -- hold the facing through the swing
		local fl = flat((localAim :: Vector3) - root.Position)
		if fl.Magnitude > 0.5 then faceDir = fl.Unit end
	end
	setFacing(root, hum, faceDir)

	-- tension on the screen edges: nothing below orange, a soft glow up to critical, a pulse at critical
	local myVis = vis[player]
	local tension = myVis and myVis.tens or 0   -- the same smoothed, press-predicted value the line and rod use
	local T = F.Tension
	local fight = st == "Fight"
	local critical = fight and tension >= T.Critical
	local want = 0
	if fight and tension > T.Orange then
		want = 0.35 * (tension - T.Orange) / (T.Critical - T.Orange)
		if critical then want = 0.4 + 0.25 * (0.5 + 0.5 * math.sin(os.clock() * 16)) end
	end
	edgeAlpha += (math.min(want, 0.65) - edgeAlpha) * (1 - math.exp(-10 * dt))
	for _, f in edges do f.BackgroundTransparency = 1 - edgeAlpha end
	if fight and tension >= T.Orange and os.clock() >= creakAt then   -- the rod groans under load, a little faster when critical
		creakAt = os.clock() + (critical and 0.9 or 1.8) * (0.8 + 0.4 * math.random())
		playLocal("Creak", 0.15 + tension * 0.2, (critical and 1.25 or 1.05) * (0.94 + 0.12 * math.random()))
	end
	-- (2026-12-06 game feel F5 / F6) a thin tone that rises with the load, and a light rumble while the tension is high
	if fight and tension >= 0.45 then
		local k = math.clamp((tension - 0.45) / 0.55, 0, 1)
		if not singLine then
			singLine = Sfx.Loop("SingLine")
			;(singLine :: Sound):Play()
		end
		local sl = singLine :: Sound
		sl.Volume = 0.04 + 0.14 * k
		sl.PlaybackSpeed = 0.8 + 0.45 * k
	elseif singLine then
		singLine.Volume *= 0.85
		if singLine.Volume < 0.004 then
			singLine:Destroy()
			singLine = nil
		end
	end
	if fight and tension >= 0.6 and os.clock() >= buzzAt then
		buzzAt = os.clock() + (critical and 0.22 or 0.45)
		Sfx.Buzz("Tick")
	end

	-- one quiet line: errors and the few things that change what you should do
	local alert = C.buoy:Lerp(C.cream, 0.35)   -- buoy itself is too dark over water
	local text, color = "", C.cream
	if os.clock() < msgUntil then
		text, color = msgText, alert
	elseif equipped and not st then
		local why = char and F.Spot(char)
		if why and why ~= "" then
			text, color = why, alert
		end
	elseif st == "Sink" or fight then
		local mode = player:GetAttribute("FishMode")
		local lesson = mode ~= nil and player:GetAttribute("StoryStep") == mode and player:GetAttribute("Set_FirstShift")
		if fight and lesson and myVis and myVis.mark and tension < T.Orange then
			text = if touch then "Bite! Hold Reel" elseif pad then "Bite! Hold RT" else "Bite! Hold left click"
			color = C.lamp
		elseif st == "Sink" and player:GetAttribute("FishNone") and not lesson then
			text = mode == "Deep" and "Nothing feeds at this depth here" or "Nothing bites at the surface here. Try Deep sea."
		end
	end
	if text ~= "" then cue.Text, cue.TextColor3 = text, color end
	local cueA = text ~= "" and 0 or 1
	cue.TextTransparency += (cueA - cue.TextTransparency) * (1 - math.exp(-8 * dt))
	cue.TextStrokeTransparency = 0.35 + 0.65 * cue.TextTransparency
end

-- ================================================================ body and rod joints (R6)
-- The character's Animator resets every Motor6D.Transform in the character (tool joints too) and applies them in a
-- batch after PreSimulation, so a value written in RenderStepped never shows: they are written here. Every joint is
-- worked out from the root part down in this one pass (root -> torso -> arm -> hand -> rod), so the rod points
-- exactly as the pose says on that very frame; nothing is read back from a part the animation has yet to move.

local aimArm = R6Pose.aimArm   -- shared with BoatClient (rowing)
-- feet of the throwing stance in the root's frame (R6: the root at the torso's middle, the ground 3 below it)
local STANCE = {
	{ hip = "Left Hip", leg = "Left Leg", att = "LeftFootAttachment", foot = Vector3.new(-0.62, -3, -0.55) },
	{ hip = "Right Hip", leg = "Right Leg", att = "RightFootAttachment", foot = Vector3.new(0.62, -3, 0.5) },
}

local function applyRod(v: Vis, move: CFrame?)
	local rod = v.rodTool
	local char = rod and rod.Parent
	if not rod or not char then return end
	local mount, f1, f2, cj = joints(rod)
	if f1 and v.tF1 then f1.Transform = v.tF1 :: CFrame end
	if f2 and v.tF2 then f2.Transform = v.tF2 :: CFrame end
	if cj and v.tCrank then cj.Transform = v.tCrank :: CFrame end
	local hrp, torso, arm = char:FindFirstChild("HumanoidRootPart"), char:FindFirstChild("Torso"), char:FindFirstChild("Right Arm")
	local rj = hrp and hrp:FindFirstChild("RootJoint")
	local rs, ls = torso and torso:FindFirstChild("Right Shoulder"), torso and torso:FindFirstChild("Left Shoulder")
	local gw = arm and arm:FindFirstChild("RightGrip")
	if not (hrp and hrp:IsA("BasePart") and rj and rj:IsA("Motor6D") and rs and rs:IsA("Motor6D") and gw and gw:IsA("Weld")
		and mount and v.wantHandle and v.handPos) then return end
	local w = v.weight
	-- torso: the animation's own pose, leaned and turned about the hips
	local rootCF = hrp.CFrame
	-- a winged rod's flight has already moved the torso (HeartstarFlight:Apply, just before this): the grip rides it,
	-- pitch, roll and bob, the way it rides the cast's lean
	local handPos, wantHandle = v.handPos :: Vector3, v.wantHandle :: CFrame
	if move then
		local m = rootCF * move * rootCF:Inverse()
		handPos, wantHandle = m * handPos, m * wantHandle
	end
	local torsoCF = rootCF * rj.C0 * rj.Transform * rj.C1:Inverse()
	local hips = rootCF.Position - rootCF.UpVector
	local sway = rootCF.Rotation * CFrame.Angles((v.lean + v.castLean) * w, v.twist * w, 0) * rootCF.Rotation:Inverse()
	torsoCF = CFrame.new(hips) * sway * CFrame.new(-hips) * torsoCF
	rj.Transform = (rootCF * rj.C0):Inverse() * torsoCF * rj.C1
	-- right arm at the grip, then the rod on the hand
	local armCF = aimArm(torsoCF, rs, handPos, w)
	local hand = armCF * gw.C0
	local want = CFrame.new(hand.Position) * wantHandle.Rotation * CFrame.new(0, 0, 0.25)   -- the hand sits 0.25 up the cork
	mount.Transform = CFrame.identity:Lerp((hand * gw.C1:Inverse()):Inverse() * want, w)
	if ls and ls:IsA("Motor6D") and v.leftAt and v.leftW > 0.01 then   -- leftW 0 = idle: the walk / idle animation has the arm
		local la = char:FindFirstChild("Left Arm")
		local lg = la and la:FindFirstChild("LeftGripAttachment")
		local grip = (lg and lg:IsA("Attachment")) and lg.Position or Vector3.new(0, -1, 0)
		aimArm(torsoCF, ls, want * (v.leftAt :: Vector3), w * 0.95 * v.leftW, grip - ls.C1.Position)
	end
	-- head (2026-11-24): toward lookAt as far as a neck turns, plus the keyed nod, on a spring so it arrives a beat after
	-- the body; with no line out (idle) the walk / idle animation keeps it
	local neck = torso and torso:FindFirstChild("Neck")
	if neck and neck:IsA("Motor6D") then
		local nowT = os.clock()
		local hdt = math.clamp(nowT - (v.headT or nowT), 0, 1 / 30)
		v.headT = nowT
		local wantP, wantY = math.rad(v.headNod), 0
		if v.lookAt then
			local pivot = (torsoCF * neck.C0).Position + torsoCF.UpVector * 0.5
			local d = torsoCF:VectorToObjectSpace((v.lookAt :: Vector3) - pivot)
			if d.Magnitude > 0.5 then
				wantY = math.clamp(math.atan2(-d.X, -d.Z), math.rad(-60), math.rad(60))
				wantP += math.clamp(math.atan2(d.Y, Vector2.new(d.X, d.Z).Magnitude), math.rad(-35), math.rad(35))
			end
		end
		local hw = v.lookAt and 1 or (v.headNod ~= 0 and 1 or 0)
		v.headP = spring2(v.sv, "headP", wantP * hw, 120, 13, hdt)
		v.headY = spring2(v.sv, "headY", wantY * hw, 90, 12, hdt)
		if hw > 0 or math.abs(v.headP) + math.abs(v.headY) > 0.01 then
			local c = neck.C0.Rotation
			neck.Transform = CFrame.identity:Lerp(c:Inverse() * CFrame.Angles(v.headP, v.headY, 0) * c, w)
		end
	end
	-- throwing stance (draw and throw): the left foot forward, the right foot back, both kept where they stand in the
	-- root's frame while the torso leans and turns above them (the hips move with the torso, the feet do not)
	if v.stance > 0.01 and torso then
		for _, leg in STANCE do
			local hip = torso:FindFirstChild(leg.hip)
			if hip and hip:IsA("Motor6D") then
				aimArm(torsoCF, hip, rootCF * leg.foot, w * v.stance, R6Pose.handOffset(char:FindFirstChild(leg.leg), hip, leg.att))
			end
		end
	end
end
RunService.PreSimulation:Connect(function()
	for _, f in flyers do   -- the flight's body joints first: the rod pose below builds on the torso they leave
		local ok, err = pcall(f.Apply, f)
		if not ok then warn("[FishingClient] flight: " .. tostring(err)) end
	end
	for p, v in vis do
		local f = flyers[p]
		local ok, err = pcall(applyRod, v, f and f.move)
		if not ok then warn("[FishingClient] rod: " .. tostring(err)) end
	end
end)

-- ================================================================ frame loop
RunService:BindToRenderStep("Fishing", Enum.RenderPriority.Camera.Value + 5, function(dt: number)
	local cam = workspace.CurrentCamera
	local eye = cam and cam.CFrame.Position or Vector3.zero
	for _, p in Players:GetPlayers() do
		local okF, errF = pcall(stepFlyer, p, dt, eye)   -- before stepPlayer: the rod's hold reads the flyer
		if not okF then warn("[FishingClient] flight: " .. tostring(errF)) end
		local ok, err = pcall(stepPlayer, p, dt)
		if not ok then warn("[FishingClient] " .. tostring(err)) end
	end
	stepRings(dt)
	cameraStep(dt)
	hudStep(dt)
end)
