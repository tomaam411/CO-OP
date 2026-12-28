--!strict
-- SharkCinematic (client): the ~35 s vertical (9:16) shark teaser for TikTok / Shorts, ending on a "Coming soon" card.
-- Studio only, and only while Workspace has the attribute SharkCinematic = true. Press K in Play to run it (again).
-- The server half (SharkCinematic.server.luau) builds the avatars, rod and boat; everything here is client-local.
--
-- Mood (user brief v2): a lazy, golden afternoon -> tension that creeps in (a shape far below, a fin) -> an understated,
-- believable attack -> silence -> title. One clock: r = real seconds (cuts, music, camera), T = scene time (motion).
-- T runs slower than r inside the slow-motion window (SPEED), so the breach is a speed ramp, not a separate edit.
-- Workspace attributes:
--   CineSeek = r      freeze the film at that moment (no audio) - for stills
--   CineCam = CFrame  override the camera (debug)
--   CinePlay = true   start it from a script (the export does this)
--   CineRoll = true   export mode: the camera is rolled 90 deg so the 9:16 frame fills the whole landscape viewport
--                     (~1071 x 1904 px); the GUI rolls with it and the recording is turned upright afterwards
local RunService = game:GetService("RunService")
if not RunService:IsStudio() or workspace:GetAttribute("SharkCinematic") ~= true then return end

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local Lighting = game:GetService("Lighting")
local SoundService = game:GetService("SoundService")
local StarterGui = game:GetService("StarterGui")
local ContentProvider = game:GetService("ContentProvider")
local AssetService = game:GetService("AssetService")
local Ocean = require(RS:WaitForChild("OceanCore"))
local RigAnim = require(RS:WaitForChild("FishRigAnimations")) :: any
local player = Players.LocalPlayer
local cam = workspace.CurrentCamera

-- ================================================================ config
-- the boat's rest point on calm water (bow = -Z, starboard = +X), turned so the 16:12 sun (server CLOCK) is behind the
-- surface cameras; the deep side of the drop-off is local +Z, so the shark leaves that way
local SCENE = CFrame.new(780, 0, 300) * CFrame.Angles(0, math.rad(109), 0)
local FISHER, VICTIM = "Mateyxs", "Zeevyakir"   -- swap the two names to swap the roles
local SHARK_RIG, SHARK_SCALE = "Megalodon", 0.8 -- 34-stud rig -> ~28 studs, about twice the boat
local LENGTH = 35                               -- the film ends on the title card
local LEAD = 1.0                                -- black before frame 0 (the export finds the start from it)
local KEY = Enum.KeyCode.K
local VERTICAL_BARS = true                      -- black bars outside the centre 9:16 column (crop guide when not rolled)
local BOAT_REST = 0.45                          -- BoatConfig.RestHeight
local JAW_MAX = 0.55                            -- jaw bone rotation fully open (Bite clip peaks at 0.44)

local SND = {                                   -- Creator Store audio (APM Music / Pro Sound Effects)
	Calm = 9112865432,       -- "Salton Sea 2": open air, occasional water movement, distant waterfowl
	Lap = 9120570887,        -- "Water Lap Active 2": small waves against the hull
	Music = 1840028287,      -- "Evasion (60)": thriller strings that build
	Heartbeat = 9043365842,  -- "HEARTBEAT 02 96BPM"
	Underwater = 9112889907, -- "Underwater Ambience 2"
	Boom = 1843025542,       -- "Deep Impact"
	Slam = 1843023670,       -- "Rumble Slam"
	Splash = 9120585252,     -- "Water Splash Big ... 1"
	SplashBig = 9120586063,  -- "Water Splash Big ... 6"
}
local MUSIC_PEAK_AT = 38 -- seconds into the music track where the payoff restarts it (shortcut: guessed, retime by ear)

-- real time -> playback speed (piecewise linear): the breach runs at 0.3x
local SPEED = { { 0, 1 }, { 19.6, 1 }, { 20.0, 0.3 }, { 24.0, 0.3 }, { 24.6, 1 }, { 99, 1 } }

-- scene time events
local T_GRAB = 20.78
local T_SCARE = 20.35     -- the victim wakes up and sees it
local T_FIN = { 15.55, 17.75 } -- the dorsal fin is out of the water

-- shark path: scene time -> mouth position (scene space). Hermite spline, tangents from the neighbours.
local V = Vector3.new
local PATH = {
	-- far off and deep while the afternoon plays out
	{ 0, V(-70, -50, -70) }, { 3, V(-55, -48, -58) }, { 6, V(-44, -44, -46) }, { 9.4, V(-34, -40, -36) },
	-- a shape in the deep, then straight under the hull
	{ 11.2, V(-14, -38, -32) }, { 12.6, V(16, -30, -10) }, { 13.6, V(0, -24, 4) }, { 14.4, V(-18, -20, 10) },
	-- surfaces off the port quarter: the fin glides in, slow, then slips under
	{ 15.2, V(-31, -11, 22) }, { 15.6, V(-33, -5.5, 28) }, { 16.5, V(-26, -5.5, 24) }, { 17.4, V(-16, -5.5, 18) },
	-- slips under at a shallow angle (a steep dive lifts half the body out of the water), circles down for its run-up
	{ 18.5, V(-7, -10, 12) }, { 19.3, V(-9, -19, 20) },
	-- the strike
	{ 19.7, V(-7, -22, 20) }, { 20.0, V(-3, -8, 13) }, { 20.15, V(-1.5, 1, 9) }, { 20.4, V(-0.5, 12, 5.5) },
	{ 20.55, V(0, 13.5, 3.5) }, { 20.7, V(0.2, 6.5, 2.6) }, { T_GRAB, V(0.3, 3, 2.4) }, { 21.0, V(3, -1, 1.5) },
	-- then down and away into the deep
	{ 21.4, V(7, -9, -1) }, { 22.4, V(10, -20, 6) }, { 24.4, V(12, -40, 18) }, { 27.4, V(14, -72, 34) },
	{ 30.4, V(15, -105, 48) }, { 33.4, V(16, -135, 58) },
}

-- ================================================================ small maths
local function lerp(a: number, b: number, t: number): number return a + (b - a) * t end
local function clamp01(x: number): number return math.clamp(x, 0, 1) end
local function smooth(x: number): number x = clamp01(x) return x * x * (3 - 2 * x) end
local function outCubic(x: number): number x = clamp01(x) return 1 - (1 - x) ^ 3 end
local function window(t: number, a: number, b: number, fade: number): number  -- 0 outside [a,b], 1 inside, eased edges
	return smooth((t - a) / fade) * smooth((b - t) / fade)
end

local function speedAt(r: number): number
	for i = 1, #SPEED - 1 do
		local a, b = SPEED[i], SPEED[i + 1]
		if r < b[1] then return lerp(a[2], b[2], (r - a[1]) / (b[1] - a[1])) end
	end
	return 1
end
local function sceneTime(r: number): number  -- integral of speedAt
	local T = 0
	for i = 1, #SPEED - 1 do
		local a, b = SPEED[i], SPEED[i + 1]
		if r <= a[1] then break end
		local r1 = math.min(r, b[1])
		local s1 = lerp(a[2], b[2], (r1 - a[1]) / (b[1] - a[1]))
		T += (r1 - a[1]) * (a[2] + s1) / 2
	end
	return T
end

local function pathAt(T: number): (Vector3, Vector3)
	local n = #PATH
	T = math.clamp(T, PATH[1][1], PATH[n][1])
	local i = 1
	while i < n - 1 and T > PATH[i + 1][1] do i += 1 end
	local t0, p0, t1, p1 = PATH[i][1], PATH[i][2], PATH[i + 1][1], PATH[i + 1][2]
	local function tangent(k: number): Vector3
		local a, b = PATH[math.max(k - 1, 1)], PATH[math.min(k + 1, n)]
		return (b[2] - a[2]) / (b[1] - a[1])
	end
	local h = t1 - t0
	local m0, m1 = tangent(i) * h, tangent(i + 1) * h
	local s = (T - t0) / h
	local s2, s3 = s * s, s * s * s
	local pos = (2 * s3 - 3 * s2 + 1) * p0 + (s3 - 2 * s2 + s) * m0 + (-2 * s3 + 3 * s2) * p1 + (s3 - s2) * m1
	local vel = ((6 * s2 - 6 * s) * p0 + (3 * s2 - 4 * s + 1) * m0 + (-6 * s2 + 6 * s) * p1 + (3 * s2 - 2 * s) * m1) / h
	return pos, vel
end

-- mouth frame in scene space: looks along the path, banks into turns
local function mouthFrame(T: number): CFrame
	local pos, vel = pathAt(T)
	local dir = vel.Magnitude > 1e-3 and vel.Unit or Vector3.new(0, 0, -1)
	local _, vel2 = pathAt(T + 0.1)
	local turn = vel.Magnitude > 1e-3 and vel2.Magnitude > 1e-3 and dir:Cross(vel2.Unit).Y or 0
	return CFrame.lookAlong(pos, dir, Vector3.yAxis) * CFrame.Angles(0, 0, math.clamp(-turn * 6, -0.5, 0.5))
end

-- ================================================================ actors
local actors = RS:WaitForChild("SharkCinematicActors", 60)
if not actors then warn("[SharkCinematic] no actors (server half missing)") return end
local stage = Instance.new("Folder")
stage.Name = "SharkCinematicStage"
stage.Parent = workspace

local function prep(m: Instance)
	for _, p in m:GetDescendants() do
		if p:IsA("BasePart") then p.CanCollide, p.CanQuery, p.CanTouch = false, false, false end
		if p:IsA("VehicleSeat") or p:IsA("Seat") then p.Disabled = true end
	end
end
local function need(parent: Instance, name: string): any
	local c = parent:FindFirstChild(name)
	if not c then error("[SharkCinematic] missing " .. name .. " in " .. parent:GetFullName()) end
	return c
end

-- boat
local boat = (actors:WaitForChild("StarterRowboat") :: Model):Clone()
prep(boat)
for _, p in boat:GetDescendants() do
	if p:IsA("BasePart") then p.Anchored = true end           -- PivotTo carries them all; loose ones (the anchor) would sink
	if p:IsA("Beam") and p.Name == "AnchorRope" then p.Enabled = false end
end
boat:PivotTo(SCENE)
boat.Parent = stage

-- deck heights (boat space), measured once on the resting boat
local function deckY(x: number, z: number): number
	local rp = RaycastParams.new()
	rp.FilterType = Enum.RaycastFilterType.Include
	rp.FilterDescendantsInstances = { boat }
	local hit = workspace:Raycast(SCENE * Vector3.new(x, 8, z), Vector3.new(0, -16, 0), rp)
	return hit and SCENE:PointToObjectSpace(hit.Position).Y or 0.4
end
for _, p in boat:GetDescendants() do if p:IsA("BasePart") then p.CanQuery = true end end
local FLOOR_Y = deckY(0.9, -3.0)
local SEAT_Y = deckY(0, 2.4)
for _, p in boat:GetDescendants() do if p:IsA("BasePart") then p.CanQuery = false end end

-- characters
type Rig = { model: Model, root: BasePart, rj: Motor6D, neck: Motor6D, rs: Motor6D, ls: Motor6D, rh: Motor6D, lh: Motor6D, rarm: BasePart }
local function rig(name: string): Rig?
	local src = actors:WaitForChild(name, 30)
	if not src then warn("[SharkCinematic] missing avatar " .. name) return nil end
	local m = (src :: Model):Clone()
	prep(m)
	local root, torso = need(m, "HumanoidRootPart"), need(m, "Torso")
	root.Anchored = true
	local fill = Instance.new("PointLight") -- soft fill so faces read against the bright sky
	fill.Brightness, fill.Range, fill.Shadows = 0.7, 7, false
	fill.Color = Color3.fromRGB(255, 232, 205)
	fill.Parent = torso
	m.Parent = stage
	return {
		model = m, root = root, rj = need(root, "RootJoint"), neck = need(torso, "Neck"),
		rs = need(torso, "Right Shoulder"), ls = need(torso, "Left Shoulder"),
		rh = need(torso, "Right Hip"), lh = need(torso, "Left Hip"), rarm = need(m, "Right Arm"),
	}
end
local fisher, victim = rig(FISHER), rig(VICTIM)
if not (fisher and victim) then return end

type Pose = { lean: number?, twist: number?, nod: number?, tilt: number?, look: number?, rs: number?, rsOut: number?, ls: number?, lsOut: number?, rh: number?, lh: number?, rhOut: number?, lhOut: number? }
-- R6 joint frames: Angles(-out, 0, side * fwd) swings a limb forward / outward (side +1 right, -1 left);
-- RootJoint: Angles(forward lean, 0, yaw); Neck: Angles(nod down, tilt to the shoulder, look left)
local function limb(m: Motor6D, side: number, fwd: number?, out: number?)
	m.Transform = CFrame.Angles(-(out or 0), 0, side * (fwd or 0))
end
local function pose(g: Rig, rootCF: CFrame, p: Pose)
	g.root.CFrame = rootCF
	g.rj.Transform = CFrame.Angles(p.lean or 0, 0, p.twist or 0)
	g.neck.Transform = CFrame.Angles(p.nod or 0, p.tilt or 0, p.look or 0)
	limb(g.rs, 1, p.rs, p.rsOut)
	limb(g.ls, -1, p.ls, p.lsOut)
	limb(g.rh, 1, p.rh, p.rhOut)
	limb(g.lh, -1, p.lh, p.lhOut)
end

-- rod
local rodParts: { { part: BasePart, cf: CFrame } } = {}
local rodSrc = actors:WaitForChild("Rod")
for _, p in rodSrc:GetChildren() do
	if p:IsA("BasePart") then
		local c = p:Clone()
		c.Parent = stage
		table.insert(rodParts, { part = c, cf = p:GetAttribute("RodCF") :: CFrame })
	end
end
local ROD_TIP = (rodSrc:GetAttribute("TipZ") :: number?) or -5.25

local function anchorPart(name: string, size: Vector3, color: Color3?, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
	p.Size = size
	p.Material = Enum.Material.SmoothPlastic
	p.Transparency = color and 0 or 1
	if color then p.Color = color end
	if shape then p.Shape = shape end
	p.Parent = stage
	return p
end
local tipPart = anchorPart("RodTip", Vector3.one * 0.1)
local bobber = anchorPart("Bobber", Vector3.one * 0.38, Color3.fromRGB(214, 52, 44), Enum.PartType.Ball)
local tipA, bobA = Instance.new("Attachment"), Instance.new("Attachment")
tipA.Parent, bobA.Parent = tipPart, bobber
local line = Instance.new("Beam")
line.Attachment0, line.Attachment1 = tipA, bobA
line.Width0, line.Width1 = 0.035, 0.035
line.Color = ColorSequence.new(Color3.fromRGB(235, 235, 225))
line.LightInfluence, line.FaceCamera, line.Segments = 1, true, 12
line.CurveSize0 = -0.6
line.Parent = bobber

-- shark: the rig's teeth are taken out of this copy of the mesh (user: no teeth). EditableMesh keeps the bones and
-- skin weights; the teeth are the small near-white loose cones (the eyes are small too, but black). In Play an
-- EditableMesh is fixed-size, so each tooth is collapsed to a point (zero-area faces draw nothing) instead of removed.
local function removeTeeth(part: MeshPart)
	local ok, err = pcall(function()
		local em = AssetService:CreateEditableMeshAsync(part.MeshContent)
		local parent, owner = {}, {}
		local function find(a: number): number
			while parent[a] ~= a do parent[a] = parent[parent[a]]; a = parent[a] end
			return a
		end
		local faces = em:GetFaces()
		for _, f in faces do
			parent[f] = f
			for _, v in em:GetFaceVertices(f) do
				local p = em:GetPosition(v)
				local k = string.format("%.3f,%.3f,%.3f", p.X, p.Y, p.Z)
				local o = owner[k]
				if o then local a, b = find(f), find(o); if a ~= b then parent[a] = b end else owner[k] = f end
			end
		end
		local groups = {}
		for _, f in faces do local g = find(f); groups[g] = groups[g] or {}; table.insert(groups[g], f) end
		local removed = 0
		for _, list in groups do
			if #list <= 12 then
				local bright = 0
				for _, f in list do local c = em:GetColor(em:GetFaceColors(f)[1]); bright += (c.R + c.G + c.B) / 3 end
				if bright / #list > 0.8 then
					local verts, sum, n = {}, Vector3.zero, 0
					for _, f in list do
						for _, v in em:GetFaceVertices(f) do
							if not verts[v] then verts[v] = true; sum += em:GetPosition(v); n += 1 end
						end
					end
					for v in verts do em:SetPosition(v, sum / n) end
					removed += 1
				end
			end
		end
		part:ApplyMesh(AssetService:CreateMeshPartAsync(Content.fromObject(em)))
		assert(removed > 0, "no teeth found")
	end)
	if not ok then warn("[SharkCinematic] could not remove the teeth: " .. tostring(err)) end
end

local sharkSrc = RS:WaitForChild("FishRigs"):WaitForChild(SHARK_RIG) :: Model
local shark = sharkSrc:Clone()
prep(shark)
shark:PivotTo(CFrame.new(0, -500, 0))
local body: BasePart = shark.PrimaryPart or need(shark, "Body")
if body:IsA("MeshPart") then removeTeeth(body) end
shark:ScaleTo(SHARK_SCALE)
shark.Parent = stage
body.Anchored = true
local bones = {}
do
	local inv = body.CFrame:Inverse()
	for _, b in body:GetDescendants() do
		if b:IsA("Bone") then
			local C = (inv * b.WorldCFrame).Rotation
			table.insert(bones, { bone = b, name = b.Name, C = C, Ci = C:Inverse() })
		end
	end
end
-- lihfolk-ignore: findfirstchild-chain (typed optional, checked below)
local jaw = body:FindFirstChild("Jaw", true) :: Bone?
-- mouth point in body space: just ahead of / below the jaw hinge
local MOUTH = jaw and (body.CFrame:PointToObjectSpace(jaw.WorldPosition) + Vector3.new(0, -0.6, -2.2))
	or Vector3.new(0, -1, -body.Size.Z * 0.42)
local FIN = Vector3.new(0, body.Size.Y * 0.4, -body.Size.Z * 0.08) -- near the dorsal tip, body space
local plan = RigAnim.Plans.predator
local function sample(clip: any, t: number, w: number, out: { [string]: Vector3 })
	local n = clip.Frames
	local x = (t * RigAnim.Fps) % (n - 1)
	local i0 = math.floor(x)
	local i1 = math.min(i0 + 1, n - 1)
	local a = x - i0
	for name, arr in clip.Bones do
		local k0, k1 = i0 * 3, i1 * 3
		local v = Vector3.new(lerp(arr[k0 + 1], arr[k1 + 1], a), lerp(arr[k0 + 2], arr[k1 + 2], a), lerp(arr[k0 + 3], arr[k1 + 3], a))
		out[name] = (out[name] or Vector3.zero) + v * w
	end
end
local function animateShark(T: number, fast: number, jawOpen: number)
	local p: { [string]: Vector3 } = {}
	sample(plan.Swim, T * 0.8, 1 - fast, p)
	sample(plan.Fast, T, fast, p)
	p.Jaw = Vector3.new(-JAW_MAX * jawOpen, 0, 0)
	for _, b in bones do
		local v = p[b.name]
		if v then
			local m = v.Magnitude
			b.bone.Transform = m > 1e-5 and (b.Ci * CFrame.fromAxisAngle(v / m, m) * b.C) or CFrame.identity
		end
	end
end

-- ================================================================ water effects (kept small and few: user brief v2)
local ids = RS:WaitForChild("OceanAssets"):WaitForChild("TextureIds")
local SPRAY = "rbxassetid://133705554314975"   -- BoatFX.Textures.Spray (droplet cluster)
local BUBBLE = ids:GetAttribute("Bubble") :: string
local FOAM = ids:GetAttribute("FoamClusters") :: string
local MIST = "rbxasset://textures/particles/smoke_main.dds"

local emitters: { ParticleEmitter } = {}
local function emitter(parent: Instance, props: { [string]: any }): ParticleEmitter
	local pe = Instance.new("ParticleEmitter")
	pe.Rate = 0
	pe.LightInfluence = 0.8
	pe.EmissionDirection = Enum.NormalId.Top
	for k, v in props do (pe :: any)[k] = v end
	pe.Parent = parent
	table.insert(emitters, pe)
	return pe
end
local NS, CS = NumberSequence.new, ColorSequence.new
local function fade(a: number): NumberSequence
	return NS({ NumberSequenceKeypoint.new(0, a), NumberSequenceKeypoint.new(0.6, lerp(a, 1, 0.4)), NumberSequenceKeypoint.new(1, 1) })
end
local WATER = CS(Color3.fromRGB(240, 248, 252), Color3.fromRGB(196, 222, 236))
-- foam that lies flat on the water: slow upward velocity + VelocityPerpendicular
local function foamProps(sizeA: number, sizeB: number, life: number): { [string]: any }
	return {
		Texture = FOAM, Size = NS(sizeA, sizeB), Transparency = fade(0.35), Color = CS(Color3.new(1, 1, 1)),
		Orientation = Enum.ParticleOrientation.VelocityPerpendicular, Speed = NumberRange.new(0.05),
		SpreadAngle = Vector2.zero, Lifetime = NumberRange.new(life * 0.7, life), Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-8, 8), LightInfluence = 1, ZOffset = 0.2,
	}
end

type Splash = { part: Part, spray: ParticleEmitter, mist: ParticleEmitter, foam: ParticleEmitter, fired: boolean }
local function splash(): Splash
	local part = anchorPart("Splash", Vector3.one)
	local att = Instance.new("Attachment")
	att.Parent = part
	return {
		part = part, fired = false,
		spray = emitter(att, {
			Texture = SPRAY, Size = NS(0.5, 1.5), Transparency = fade(0.15), Color = WATER,
			Speed = NumberRange.new(14, 32), SpreadAngle = Vector2.new(18, 18), Acceleration = Vector3.new(0, -60, 0),
			Drag = 0.4, Lifetime = NumberRange.new(1.0, 1.7), Rotation = NumberRange.new(0, 360), RotSpeed = NumberRange.new(-40, 40),
		}),
		mist = emitter(att, {
			Texture = MIST, Size = NS(2, 5), Transparency = fade(0.65), Color = CS(Color3.fromRGB(235, 244, 250)),
			Speed = NumberRange.new(3, 8), SpreadAngle = Vector2.new(60, 60), Acceleration = Vector3.new(0, -3, 0),
			Drag = 1.2, Lifetime = NumberRange.new(1.2, 2.0), Rotation = NumberRange.new(0, 360),
		}),
		foam = emitter(att, foamProps(3, 7, 5)),
	}
end

-- where the mouth crosses the surface going up and coming down (scene space)
local function crossing(from: number, to: number, up: boolean): (number, Vector3)
	local prev = pathAt(from).Y
	for T = from, to, 0.002 do
		local y = pathAt(T).Y
		if (up and prev < 0 and y >= 0) or (not up and prev > 0 and y <= 0) then return T, pathAt(T) end
		prev = y
	end
	return from, pathAt(from)
end
local T_EMERGE, P_EMERGE = crossing(19.7, 20.6, true)
local T_REENTER, P_REENTER = crossing(20.7, 21.6, false)
local emergeFX, reenterFX, sternFX = splash(), splash(), splash()

-- the fin's wake: a thin trail of foam and a few droplets where the fin cuts the surface
local wakePart = anchorPart("FinWake", Vector3.one)
local wakeAtt = Instance.new("Attachment")
wakeAtt.Parent = wakePart
local wakeFoam = emitter(wakeAtt, foamProps(0.8, 3.2, 2.6))
local wakeSpray = emitter(wakeAtt, {
	Texture = SPRAY, Size = NS(0.25, 0.6), Transparency = fade(0.3), Color = WATER, Speed = NumberRange.new(1.5, 3),
	SpreadAngle = Vector2.new(35, 35), Acceleration = Vector3.new(0, -25, 0), Lifetime = NumberRange.new(0.4, 0.7),
})
-- a little water running off the airborne shark, and the victim's last breath once under
local drip = emitter(body, {
	Texture = SPRAY, Size = NS(0.3, 0.9), Transparency = fade(0.4), Color = WATER, Speed = NumberRange.new(1, 4),
	SpreadAngle = Vector2.new(180, 180), Acceleration = Vector3.new(0, -60, 0), Lifetime = NumberRange.new(0.5, 0.9),
})
local mouthAtt = Instance.new("Attachment")
mouthAtt.Position = MOUTH
mouthAtt.Parent = body
local bubbles = emitter(mouthAtt, {
	Texture = BUBBLE, Size = NS(0.3, 0.8), Transparency = fade(0.2), Color = CS(Color3.new(1, 1, 1)),
	Speed = NumberRange.new(1.5, 3.5), SpreadAngle = Vector2.new(50, 50), Acceleration = Vector3.new(0, 12, 0),
	Lifetime = NumberRange.new(1.5, 2.5), LightEmission = 0.2,
})

-- ================================================================ audio
local sounds: { [string]: Sound } = {}
for name, id in SND do
	local s = Instance.new("Sound")
	s.Name = "Cine_" .. name
	s.SoundId = "rbxassetid://" .. id
	s.Volume = 0
	s.Looped = name == "Underwater" or name == "Heartbeat" or name == "Calm" or name == "Lap"
	s.Parent = SoundService
	sounds[name] = s
end
task.spawn(function()
	local list = {}
	for _, s in sounds do table.insert(list, s) end
	ContentProvider:PreloadAsync(list)
	for name, s in sounds do
		if not s.IsLoaded or s.TimeLength <= 0 then warn("[SharkCinematic] sound did not load: " .. name) end
	end
end)
-- one-shots: { r, sound, volume, playback speed, start position }
local CUES = {
	{ 0.0, "Calm", 0, 1, 0 },
	{ 0.0, "Lap", 0, 1, 0 },
	{ 9.4, "Music", 0, 1, 0 },
	{ 12.8, "Heartbeat", 0, 1, 0 },
	{ 19.6, "Slam", 0.7, 0.9, 0 },
	{ 19.6, "Music", 0, 1, MUSIC_PEAK_AT },
	{ 20.95, "Splash", 0.9, 0.8, 0 },     -- the surface break (T_EMERGE ~20.15)
	{ 23.02, "Boom", 0.45, 1.2, 0 },      -- the jaws close
	{ 23.6, "SplashBig", 0.9, 0.85, 0 },  -- back in (T_REENTER)
	{ 31.0, "Boom", 0.6, 0.75, 0 },       -- the title
}
-- levels: the ambience recordings are very quiet, so they sit far above 1 (the first export measured -52 dB in the
-- opening against -19 dB for the attack)
local function musicVolume(r: number): number
	if r < 9.4 then return 0 end
	if r < 15.6 then return lerp(0.3, 0.7, smooth((r - 9.4) / 6)) end
	if r < 19.6 then return lerp(0.55, 0, smooth((r - 15.6) / 0.8)) end  -- the fin comes in on silence
	if r < 26.2 then return 0.85 end
	return lerp(0.85, 0, (r - 26.2) / 0.2)                               -- sudden silence
end
local function calmVolume(r: number): number
	if r < 19.6 then return lerp(6, 3.3, smooth((r - 12) / 4)) end
	if r < 26.4 then return 0 end
	if r < 29.0 then return 3.8 end                                      -- the sea, as if nothing happened
	return 0
end

-- the game's own sounds are muted while the film runs (its ambience would double ours)
local mutedSounds: { [Instance]: number } = {}
local function muteGame(on: boolean)
	if on then
		for _, root in { SoundService, workspace } do
			for _, s in root:GetDescendants() do
				if (s:IsA("Sound") and not s.Name:match("^Cine_")) or s:IsA("SoundGroup") then
					if mutedSounds[s] == nil then mutedSounds[s] = (s :: any).Volume; (s :: any).Volume = 0 end
				end
			end
		end
	else
		for s, v in mutedSounds do if s.Parent then (s :: any).Volume = v end end
		table.clear(mutedSounds)
	end
end

-- ================================================================ boat motion
local function waterAt(p: Vector3): number return Ocean.GetHeight(p.X, p.Z) end
local function impulse(t: number, rate: number, freq: number): number
	return t > 0 and math.exp(-rate * t) * math.sin(freq * t) or 0
end
local function boatFrame(T: number): CFrame
	local bow, stern = SCENE * Vector3.new(0, 0, -5.5), SCENE * Vector3.new(0, 0, 5.5)
	local port, star = SCENE * Vector3.new(-2.2, 0, 0), SCENE * Vector3.new(2.2, 0, 0)
	local h = (waterAt(bow) + waterAt(stern) + waterAt(port) + waterAt(star)) / 4
	local pitch = math.atan((waterAt(bow) - waterAt(stern)) / 11)
	local roll = math.atan((waterAt(star) - waterAt(port)) / 4.4)
	-- a lazy rock on top of the waves, and the weight of two people shifting
	pitch += 0.014 * math.sin(T * 0.6 + 1.3)
	roll += 0.022 * math.sin(T * 0.8 + 0.4) + 0.01 * math.noise(T * 0.3, 9.2)
	local hit = impulse(T - T_GRAB, 1.6, 6)
	local wake = impulse(T - T_EMERGE, 2.5, 7)
	pitch += 0.26 * hit + 0.05 * wake
	roll += -0.2 * hit - 0.06 * wake
	h += -0.9 * math.abs(hit)
	return SCENE * CFrame.new(0, h + BOAT_REST, 0) * CFrame.Angles(pitch, 0, roll)
end

-- ================================================================ performances
-- Mateyxs: relaxed fishing - weight shifts, looks about, checks on his dozing friend, peers at the twitching line
local function fisherPose(T: number): (CFrame, Pose)
	local sway = math.sin(T * 0.9)
	local breathe = math.sin(T * 1.6)
	local scan = math.noise(T * 0.22, 3.1)
	local glance = window(T, 4.0, 5.1, 0.3)                              -- looks back at Zeevyakir
	local peer = window(T, 14.6, 16.6, 0.45)                             -- leans to look at the water
	local twitch = window(T, 14.45, 14.75, 0.08)
	local turn = smooth((T - 20.5) / 0.35)                               -- spins round when the shark hits
	local drop = smooth((T - 22.0) / 1.5)                                -- then just stands there, rod sagging
	local calm = (1 - peer) * (1 - glance) * (1 - turn)
	return CFrame.new(0.9 + 0.04 * sway, FLOOR_Y + 3, -3.0) * CFrame.Angles(0, -math.pi / 2 + 0.04 * sway, 0), {
		lean = 0.04 + 0.015 * breathe + 0.18 * peer - 0.1 * turn, twist = -0.25 * glance - 0.55 * turn,
		nod = 0.12 + 0.32 * peer - 0.1 * glance - 0.2 * turn + 0.05 * drop, tilt = 0.05 * scan * calm,
		look = 0.35 * scan * calm - 0.85 * glance - 0.95 * turn,
		rs = 1.05 + 0.02 * sway + 0.12 * twitch - 0.45 * drop, rsOut = -0.12,
		ls = 0.85 + 0.02 * sway - 0.2 * turn - 0.5 * drop - 0.3 * glance, lsOut = -0.38 + 0.3 * turn,
		rh = 0.03 * sway + 0.04 * turn, lh = -0.04 * turn,
	}
end

-- Zeevyakir: slouched and sleepy - nods off and jerks awake, one slow yawn, then dozes off for good
local function dozing(T: number): number  -- 0 awake .. 1 chin on his chest
	local first = smooth((T - 5.6) / 1.6) * (1 - smooth((T - 7.2) / 0.22))
	local second = smooth((T - 15.8) / 2.4) * (1 - smooth((T - T_SCARE) / 0.12))
	return math.max(first, 0.12 * smooth((T - 7.6) / 1.5), second)       -- after the first nod, eyes stay heavy
end
local function victimPose(T: number): (CFrame, Pose)
	local breathe = math.sin(T * 1.3)
	local d = dozing(T)
	local startle = window(T, 7.2, 7.75, 0.1)
	local yawn = window(T, 11.5, 12.9, 0.5)
	local scare = smooth((T - T_SCARE) / 0.15)
	local shift = math.noise(T * 0.15, 4.4)
	local seat = CFrame.new(0, SEAT_Y + 1.45, 2.4) * CFrame.Angles(0, math.pi + 0.06 * shift, 0)
	if T < T_GRAB then
		return seat, {
			lean = -0.3 + 0.015 * breathe + 0.08 * d - 0.12 * yawn + 0.05 * startle - 0.1 * scare,
			twist = 0.04 * shift,
			nod = 0.1 + 0.6 * d - 0.15 * startle - 0.5 * yawn - 0.6 * scare,
			tilt = 0.2 * d + 0.06 * yawn,
			look = 0.15 + 0.08 * shift - 0.45 * scare,
			rs = lerp(lerp(-0.25, 2.0, yawn), 2.3, scare), rsOut = lerp(lerp(0.12, -0.55, yawn), 0.35, scare),
			ls = lerp(lerp(-0.25, 0.5, yawn), 2.5, scare), lsOut = lerp(lerp(0.16, 0.55, yawn), 0.4, scare),
			rh = 1.5, lh = 1.5, rhOut = 0.08 + 0.05 * d, lhOut = 0.1 + 0.05 * d,
		}
	end
	local f = T * 17
	return CFrame.identity, { -- placed in the jaws by the caller
		lean = 0.3 * math.sin(f * 0.7), nod = -0.4, look = 0.4 * math.sin(f * 0.5),
		rs = 2.4 + 0.7 * math.sin(f), rsOut = 0.6, ls = 2.2 + 0.7 * math.sin(f + 2), lsOut = 0.6,
		rh = 0.5 + 0.6 * math.sin(f * 0.9 + 1), lh = 0.5 + 0.6 * math.sin(f * 0.9 + 3),
	}
end

-- ================================================================ shots
-- each shot: start (real time), portrait vertical field of view, camera(r, T, k, ctx) -> CFrame. k = 0..1 through it.
-- dark = how much the grade pulls the brightness down in that shot
type Ctx = { boat: CFrame, mouth: CFrame, body: Vector3, fin: Vector3, bobber: Vector3 }
local function onBoat(ctx: Ctx, x: number, y: number, z: number): Vector3 return ctx.boat * Vector3.new(x, y, z) end
local function sceneV(x: number, y: number, z: number): Vector3 return SCENE * Vector3.new(x, y, z) end
local function lv(a: Vector3, b: Vector3, t: number): Vector3 return a:Lerp(b, t) end
local function mouthW(ctx: Ctx, x: number, y: number, z: number): Vector3 return ctx.mouth * Vector3.new(x, y, z) end
-- waterline cameras: never let a crest swallow the lens
local function above(p: Vector3, margin: number): Vector3 return Vector3.new(p.X, math.max(p.Y, waterAt(p) + margin), p.Z) end

local SHOTS: { { at: number, fov: number, dark: number?, cam: (number, number, number, Ctx) -> CFrame } } = {
	-- 0-9.4 A LAZY AFTERNOON
	{ at = 0.0, fov = 52, cam = function(r, T, k, c) -- golden wide, drifting in: low, the boat in the lower third, sky above
		return CFrame.lookAt(above(lv(sceneV(24, 3.6, -28), sceneV(19, 3.2, -22), smooth(k)), 1), onBoat(c, 0, 4.2, 0))
	end },
	{ at = 3.0, fov = 45, cam = function(r, T, k, c) -- Mateyxs fishing; he glances back at his friend
		return CFrame.lookAt(lv(sceneV(8, 4.8, -13), sceneV(7.2, 4.6, -11.8), k), onBoat(c, 1.6, 3.9, -3.0))
	end },
	{ at = 5.2, fov = 45, cam = function(r, T, k, c) -- Zeevyakir nods off... and jerks awake
		return CFrame.lookAt(lv(sceneV(1.9, 3.7, 9.8), sceneV(1.3, 3.45, 8.7), k), onBoat(c, 0, 2.7, 2.7))
	end },
	{ at = 7.8, fov = 50, cam = function(r, T, k, c) -- side-on in the warm light: the two of them, the line, the calm sea
		return CFrame.lookAt(above(lv(sceneV(16.5, 3.8, 0.8), sceneV(15, 3.6, 2), k), 1), onBoat(c, 0.2, 3.0, -0.3))
	end },
	-- 9.4-19.6 SOMETHING DOWN THERE
	{ at = 9.4, fov = 62, dark = 0.06, cam = function(r, T, k, c) -- a shape far down in the blue
		return CFrame.lookAt(sceneV(-6, -14, -8), c.body)
	end },
	{ at = 11.2, fov = 48, cam = function(r, T, k, c) -- a long, slow yawn
		return CFrame.lookAt(lv(sceneV(-2.9, 3.6, 8.2), sceneV(-2.4, 3.45, 7.4), k), onBoat(c, 0, 3.1, 2.6))
	end },
	{ at = 12.8, fov = 70, cam = function(r, T, k, c) -- straight up: it crosses right under the hull
		local p = sceneV(0, -52, 2)
		return CFrame.lookAlong(p, SCENE:VectorToWorldSpace(Vector3.new(0, 1, 0)), SCENE:VectorToWorldSpace(Vector3.new(math.sin(k * 0.3), 0, -1)))
	end },
	{ at = 14.4, fov = 40, cam = function(r, T, k, c) -- the line twitches; Mateyxs leans over to look
		return CFrame.lookAt(lv(sceneV(7.8, 5.3, -0.6), sceneV(7.2, 5.0, -1.2), k), onBoat(c, 1.4, 4.0, -3.0))
	end },
	{ at = 15.6, fov = 44, cam = function(r, T, k, c) -- over the dozing Zeevyakir: a fin, gliding in. Silence.
		local head = onBoat(c, 0, 3.6, 2.4)
		local finAt = Vector3.new(c.fin.X, waterAt(c.fin) + 1.2, c.fin.Z)
		local d = (finAt - head) * Vector3.new(1, 0, 1)
		d = d.Magnitude > 0.1 and d.Unit or Vector3.zAxis
		-- up and behind him, a little to the side: his drooping head low in the frame, the fin above it, never behind it
		local p = head - d * 4.0 + Vector3.new(0, 1.7, 0) + Vector3.new(d.Z, 0, -d.X) * 0.6
		local aim = (finAt - p).Unit * 0.55 + (head - p).Unit * 0.45
		return CFrame.lookAt(p, p + aim)
	end },
	{ at = 17.4, fov = 40, cam = function(r, T, k, c) -- still asleep
		return CFrame.lookAt(sceneV(0.9, 4.0, 7.6), onBoat(c, 0, 3.3, 2.3))
	end },
	{ at = 18.4, fov = 45, cam = function(r, T, k, c) -- where the fin went under: only foam, and quiet
		return CFrame.lookAt(above(lv(sceneV(-4.5, 1.1, 3.5), sceneV(-4.8, 1.0, 4.2), k), 0.8), sceneV(-12, 0, 16))
	end },
	-- 19.6-26.4 THE STRIKE (slow motion 20.0-24.0)
	{ at = 19.6, fov = 64, cam = function(r, T, k, c) -- from below: it rushes up at the stern
		return CFrame.lookAt(sceneV(6, -34, 30), c.mouth.Position:Lerp(onBoat(c, 0, 0, 5), 0.2))
	end },
	{ at = 20.6, fov = 62, cam = function(r, T, k, c)
		local p = lv(sceneV(22, 1.6, 27), sceneV(19.5, 2.8, 24), smooth(k))
		return CFrame.lookAt(above(p, 1.2), onBoat(c, -3, lerp(3, 10, smooth(k * 1.3)), 6))
	end },
	{ at = 22.0, fov = 60, cam = function(r, T, k, c) -- over the fisherman as the jaws come down
		return CFrame.lookAt(lv(sceneV(-1.8, 11.5, -10.5), sceneV(-1.6, 11, -9.8), k), onBoat(c, -0.2, lerp(7.5, 3.6, smooth(k)), 2.8))
	end },
	{ at = 23.7, fov = 60, cam = function(r, T, k, c) -- back into the sea on the near side
		return CFrame.lookAt(above(lv(sceneV(18, 1.3, -14), sceneV(17, 1.7, -13), k), 1.0), sceneV(5, lerp(3, 1, k), 0))
	end },
	{ at = 25.4, fov = 60, dark = 0.05, cam = function(r, T, k, c) -- under: gone, with him
		return CFrame.lookAt(mouthW(c, 14, -3, 5), mouthW(c, 0, 0, 2.5))
	end },
	-- 26.4-30.6 AFTER
	{ at = 26.4, fov = 50, cam = function(r, T, k, c) -- Mateyxs, alone
		return CFrame.lookAt(lv(sceneV(12, 8, -14), sceneV(8.5, 6.4, -10), smooth(k)), onBoat(c, 0.3, 2.4, 0.5))
	end },
	{ at = 29.0, fov = 55, dark = 0.28, cam = function(r, T, k, c) -- last glimpse, sinking into the deep
		local hold = SCENE * (pathAt(sceneTime(29.0))) + SCENE:VectorToWorldSpace(Vector3.new(3, 20, 11))
		return CFrame.lookAt(hold, c.mouth.Position)
	end },
}
local FADE_OUT = { 30.0, 30.6 }   -- to black
local TITLE_IN = { 31.0, 32.3 }   -- COMING SOON fades up, holds to the end
local function shotAt(r: number): (number, number)
	local i = 1
	while i < #SHOTS and r >= SHOTS[i + 1].at do i += 1 end
	local s, e = SHOTS[i].at, (SHOTS[i + 1] and SHOTS[i + 1].at or FADE_OUT[2])
	return i, clamp01((r - s) / (e - s))
end

-- camera shake: { real time, strength, duration } - only the three physical hits, and small
local SHAKES = { { 20.97, 0.25, 0.8 }, { 23.02, 0.35, 0.7 }, { 23.6, 0.4, 1.0 } }
local function shakeAt(r: number): CFrame
	local a = 0
	for _, s in SHAKES do
		local t = r - s[1]
		if t >= 0 and t < s[3] then a += s[2] * (1 - t / s[3]) ^ 2 end
	end
	if a <= 0 then return CFrame.identity end
	return CFrame.Angles(math.noise(r * 12, 1.3) * 0.04 * a, math.noise(r * 12, 7.1) * 0.04 * a, math.noise(r * 8, 3.7) * 0.02 * a)
end

-- ================================================================ screen
local function rolled(): boolean return workspace:GetAttribute("CineRoll") == true end
local ROLL = math.rad(90)        -- camera roll in export mode; the GUI turns the same way (Rotation is clockwise)
local ROLL_GUI = 90
-- export mode keeps the 9:16 frame out of a strip at the top and bottom of the viewport: Roblox's own top-left
-- buttons (menu, mic) can't be hidden and sit there. CineInset = strip height in GUI units (tools/cinematic_export.py)
local function inset(): number
	local v = workspace:GetAttribute("CineInset")
	return (rolled() and typeof(v) == "number") and v or 0
end

local gui = Instance.new("ScreenGui")
gui.Name = "SharkCinematicGui"
gui.IgnoreGuiInset = true
gui.DisplayOrder = 1000
gui.ResetOnSpawn = false
gui.Enabled = false
local black = Instance.new("Frame")
black.Size = UDim2.fromScale(1, 1)
black.BackgroundColor3 = Color3.fromRGB(3, 6, 11)
black.BorderSizePixel = 0
black.ZIndex = 5
black.Parent = gui
local bars = {}
for i = 1, 2 do
	local f = Instance.new("Frame")
	f.BackgroundColor3 = Color3.new(0, 0, 0)
	f.BorderSizePixel = 0
	f.ZIndex = 20
	f.Parent = gui
	bars[i] = f
end
-- the title card lives on a portrait canvas, so it reads upright in the 9:16 frame in both modes
local canvas = Instance.new("Frame")
canvas.BackgroundTransparency = 1
canvas.AnchorPoint = Vector2.new(0.5, 0.5)
canvas.Position = UDim2.fromScale(0.5, 0.5)
canvas.ZIndex = 10
canvas.Parent = gui
local titleScale = Instance.new("UIScale")
titleScale.Parent = canvas
local title = Instance.new("TextLabel")
title.BackgroundTransparency = 1
title.AnchorPoint = Vector2.new(0.5, 0.5)
title.Position = UDim2.fromScale(0.5, 0.5)
title.Size = UDim2.fromScale(1, 0.1)
title.FontFace = Font.new("rbxasset://fonts/families/Merriweather.json", Enum.FontWeight.Bold)   -- as UITheme.Bold
title.Text = "Coming soon"
title.TextColor3 = Color3.fromRGB(243, 230, 200)
title.ZIndex = 11
title.Parent = canvas
gui.Parent = player:WaitForChild("PlayerGui")

local function layoutGui()
	local vs = cam.ViewportSize
	local pw, ph
	if rolled() then
		pw = vs.Y - 2 * inset()
		ph = math.min(vs.X, pw * 16 / 9)
		canvas.Rotation = ROLL_GUI
	else
		ph = vs.Y
		pw = math.min(vs.X, vs.Y * 9 / 16)
		canvas.Rotation = 0
	end
	canvas.Size = UDim2.fromOffset(pw, ph)
	title.TextSize = math.floor(pw * 0.075)
	local side = (vs.X - pw) / 2
	bars[1].Size, bars[1].Position = UDim2.fromOffset(side, vs.Y), UDim2.fromOffset(0, 0)
	bars[2].Size, bars[2].Position = UDim2.fromOffset(side + 1, vs.Y), UDim2.fromOffset(vs.X - side, 0)
	for _, b in bars do b.Visible = VERTICAL_BARS and not rolled() end
end
local function showTitle(r: number)
	local a = smooth((r - TITLE_IN[1]) / (TITLE_IN[2] - TITLE_IN[1]))
	title.TextTransparency = 1 - a
	titleScale.Scale = lerp(1.05, 1, outCubic((r - TITLE_IN[1]) / 2.2))
end

local grade = Instance.new("ColorCorrectionEffect")
grade.Name = "SharkCinematicGrade"
grade.Enabled = false
grade.Parent = Lighting
local WARM, COOL = Color3.fromRGB(255, 228, 196), Color3.fromRGB(226, 236, 255)

-- ================================================================ frame
local lastT = -1
-- export at a slowed clock (CineRate, e.g. 0.4): the screen recorder only manages ~24 fps at this size, so the film runs
-- at 0.4x and every captured frame is 1/60 s of film. Particles and the ocean's wave clock slow down with it.
local clockRate = 1
local realOceanNow = Ocean.Now
local function slowOcean(rate: number)
	if rate == 1 then Ocean.Now = realOceanNow return end
	local base, start = realOceanNow(), os.clock()
	Ocean.Now = function() return base + (os.clock() - start) * rate end   -- Ocean3DClient reads this every frame
end
local function render(r: number)
	local T = sceneTime(r)
	local speed = speedAt(r)
	local bf = boatFrame(T)
	boat:PivotTo(bf)

	-- shark
	local mouth = SCENE * mouthFrame(T)
	body.CFrame = mouth * CFrame.new(-MOUTH)
	local fast = smooth((T - 18.6) / 0.8) * (1 - smooth((T - 22.9) / 1.5))
	local jawOpen = 0.1
	if T > 20.25 and T < T_GRAB then jawOpen = smooth((T - 20.25) / 0.3) end
	if T >= T_GRAB then jawOpen = lerp(0.95, 0.2, smooth((T - T_GRAB) / 0.05)) end
	animateShark(T, fast, jawOpen)

	-- people
	local fcf, fp = fisherPose(T)
	pose(fisher, bf * fcf, fp)
	local vcf, vp = victimPose(T)
	if T < T_GRAB then
		pose(victim, bf * vcf, vp)
	else
		pose(victim, mouth * CFrame.new(0, 0.1, 1.4) * CFrame.Angles(0, 0, -math.pi / 2) * CFrame.Angles(0.3, 0, 0), vp)
	end

	-- rod in the right hand: blank rises 50 deg off the forearm line
	local rodCF = fisher.rarm.CFrame * CFrame.new(0, -1, 0) * CFrame.Angles(math.rad(-90 + 50), 0, 0)
	for _, p in rodParts do p.part.CFrame = rodCF * p.cf end
	tipPart.CFrame = rodCF * CFrame.new(0, 0, ROD_TIP)
	local bob = SCENE * Vector3.new(7.2, 0, -3.0)
	local dip = -0.25 * window(T, 14.45, 14.75, 0.06)
	bob = Vector3.new(bob.X, waterAt(bob) + 0.12 + dip, bob.Z)
	bobber.Position = bob

	-- splashes fire when the clock crosses them (also while scrubbing with CineSeek)
	local function fire(s: Splash, at: number, spray: number, mist: number, foam: number)
		if T < at then s.fired = false return end
		if s.fired or lastT >= at then s.fired = true return end
		s.fired = true
		s.spray:Emit(spray); s.mist:Emit(mist); s.foam:Emit(foam)
	end
	local pe, pr = SCENE * P_EMERGE, SCENE * P_REENTER
	emergeFX.part.Position = Vector3.new(pe.X, waterAt(pe), pe.Z)
	reenterFX.part.Position = Vector3.new(pr.X, waterAt(pr), pr.Z)
	sternFX.part.Position = bf * Vector3.new(0, -0.3, 4.5)
	fire(emergeFX, T_EMERGE, 80, 10, 12)
	fire(sternFX, T_GRAB, 35, 4, 6)
	fire(reenterFX, T_REENTER, 120, 14, 20)
	-- the fin's wake
	local finW = body.CFrame * FIN
	local finWater = waterAt(finW)
	wakePart.Position = Vector3.new(finW.X, finWater + 0.05, finW.Z)
	local finOut = T > T_FIN[1] and T < T_FIN[2] and finW.Y > finWater + 0.3
	wakeFoam.Rate = finOut and 24 or 0
	wakeSpray.Rate = finOut and 10 or 0
	drip.Rate = (T > T_EMERGE and T < T_REENTER + 0.3) and 25 or 0
	bubbles.Rate = (T > T_REENTER + 0.1 and mouth.Y < -2) and lerp(30, 6, clamp01((T - T_REENTER) / 6)) or 0
	for _, e in emitters do e.TimeScale = speed * clockRate end

	-- camera
	local i, k = shotAt(r)
	local shot = SHOTS[i]
	local ctx: Ctx = { boat = bf, mouth = mouth, body = body.Position, fin = finW, bobber = bob }
	local cf = shot.cam(r, T, k, ctx) * shakeAt(r)
	local dbg = workspace:GetAttribute("CineCam") -- debug: a CFrame here overrides the shot camera
	if typeof(dbg) == "CFrame" then cf = dbg end
	if rolled() then
		cam.CFrame = cf * CFrame.Angles(0, 0, ROLL)
		-- portrait width = the screen height minus the inset strips
		local vy = cam.ViewportSize.Y
		local widen = vy / math.max(vy - 2 * inset(), 1)
		cam.FieldOfView = math.deg(2 * math.atan(math.tan(math.rad(shot.fov) / 2) * 9 / 16 * widen))
	else
		cam.CFrame = cf
		cam.FieldOfView = shot.fov
	end

	-- grade: warm and soft in the afternoon, cooler as it turns; underwater stays blue
	local under = cf.Position.Y < waterAt(cf.Position)
	local warm = (1 - smooth((r - 9.0) / 7.0)) * (under and 0.25 or 1)
	grade.TintColor = COOL:Lerp(WARM, warm)
	grade.Saturation = lerp(0.06, 0.2, warm)
	grade.Contrast = lerp(0.12, 0.04, warm)
	grade.Brightness = -(shot.dark or 0) + 0.06 * warm

	-- fade out and title
	local f = smooth((r - FADE_OUT[1]) / (FADE_OUT[2] - FADE_OUT[1]))
	black.Visible = f > 0
	black.BackgroundTransparency = 1 - f
	canvas.Visible = r >= TITLE_IN[1]
	if canvas.Visible then showTitle(r) end
	lastT = T
	return T
end

-- ================================================================ playback
-- the server streams the shoot location to this player only while the film runs (SharkCinematic.server: Focus)
local focusRemote = actors:WaitForChild("Focus", 30) :: RemoteEvent?
local focusPing = 0
local function holdFocus(on: boolean)
	if not focusRemote then return end
	if on then
		if os.clock() - focusPing < 4 then return end
		focusPing = os.clock()
	else
		if focusPing == 0 then return end
		focusPing = 0
	end
	focusRemote:FireServer(on)
end

local playing = false
local startClock = 0
local lastR = 0
local savedGui: { [ScreenGui]: boolean } = {}

local function setHud(on: boolean)
	pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.All, on) end)
	UIS.MouseIconEnabled = on   -- Roblox draws its own cursor inside the viewport (a screen recorder can't hide it)
	local pg = player:FindFirstChild("PlayerGui")
	if not pg then return end
	if not on then
		table.clear(savedGui)
		for _, g in pg:GetChildren() do
			if g:IsA("ScreenGui") and g ~= gui then savedGui[g] = g.Enabled; g.Enabled = false end
		end
	else
		for g, was in savedGui do if g.Parent then g.Enabled = was end end
	end
end

-- the low-poly sun reads as a floating object in the tighter shots
local sky = Lighting:FindFirstChildOfClass("Sky")
local function setSky(cinema: boolean) if sky then sky.CelestialBodiesShown = not cinema end end

local function resetFx()
	for _, s in { emergeFX, reenterFX, sternFX } do s.fired = false end
	lastT = -1
	for _, e in emitters do e:Clear() end
	for _, s in sounds do s:Stop() end
end

local function stop()
	playing = false
	holdFocus(false)
	resetFx()
	grade.Enabled = false
	gui.Enabled = false
	setSky(false)
	setHud(true)
	muteGame(false)
	clockRate = 1
	slowOcean(1)
	cam.CameraType = Enum.CameraType.Custom
	cam.FieldOfView = 70
	local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	if hum then cam.CameraSubject = hum end
end

local function play()
	black.BackgroundColor3 = Color3.fromRGB(3, 6, 11)
	resetFx()
	setHud(false)
	muteGame(true)
	gui.Enabled = true
	layoutGui()
	black.Visible, black.BackgroundTransparency = true, 0
	canvas.Visible = false
	grade.Enabled = true
	setSky(true)
	cam.CameraType = Enum.CameraType.Scriptable
	local rate = workspace:GetAttribute("CineRate")
	clockRate = (typeof(rate) == "number" and rate > 0) and rate or 1
	slowOcean(clockRate)
	playing = true
	startClock = os.clock() + LEAD / clockRate
	lastR = -LEAD
end

RunService:BindToRenderStep("SharkCinematic", Enum.RenderPriority.Camera.Value + 10, function()
	local seek = workspace:GetAttribute("CineSeek")
	if typeof(seek) == "number" or playing then holdFocus(true) end
	if typeof(seek) == "number" then
		if not gui.Enabled then setHud(false); setSky(true); gui.Enabled = true; grade.Enabled = true end
		cam.CameraType = Enum.CameraType.Scriptable
		layoutGui()
		render(math.min(seek, LENGTH))
		-- export helper: CineMarker = true paints the viewport magenta so the recorder can find it on screen
		if workspace:GetAttribute("CineMarker") == true then
			black.Visible, black.BackgroundTransparency = true, 0
			black.BackgroundColor3 = Color3.fromRGB(255, 0, 255)
		else
			black.BackgroundColor3 = Color3.fromRGB(3, 6, 11)
		end
		return
	end
	if not playing then
		if gui.Enabled and lastR ~= -99 then stop(); lastR = -99 end
		return
	end
	if cam.CameraType ~= Enum.CameraType.Scriptable then cam.CameraType = Enum.CameraType.Scriptable end
	local r = (os.clock() - startClock) * clockRate
	layoutGui()
	if r < 0 then return end                            -- lead-in: black, silent
	if r >= LENGTH then
		black.Visible, black.BackgroundTransparency = true, 0
		canvas.Visible = false
		if r >= LENGTH + 1.0 then stop() end
		return
	end
	if clockRate ~= 1 then                              -- slowed export pass: picture only (audio is a real-time pass)
		render(r)
		if lastR < 26.4 and r >= 26.4 then
			for _, s in { emergeFX, reenterFX, sternFX } do s.spray:Clear(); s.mist:Clear() end
		end
		lastR = r
		return
	end
	render(r)
	if lastR < 26.4 and r >= 26.4 then                   -- the cut to "after" also cuts the airborne spray away
		for _, s in { emergeFX, reenterFX, sternFX } do s.spray:Clear(); s.mist:Clear() end
	end
	if math.floor(r * 2) ~= math.floor(lastR * 2) then muteGame(true) end   -- catch sounds the game started since

	-- audio
	for _, c in CUES do
		if lastR < c[1] and r >= c[1] then
			local s = sounds[c[2]]
			s.Volume, s.PlaybackSpeed, s.TimePosition = c[3], c[4], c[5]
			s:Play()
		end
	end
	local camPos = cam.CFrame.Position
	local under = camPos.Y < waterAt(camPos)
	sounds.Music.Volume = musicVolume(r)
	local hb = sounds.Heartbeat
	hb.Volume = (r >= 12.8 and r < 19.6) and lerp(0.08, 0.45, smooth((r - 12.8) / 6)) or 0
	hb.PlaybackSpeed = lerp(1, 1.35, smooth((r - 12.8) / 6.5))
	sounds.Calm.Volume = under and 0.9 or calmVolume(r)
	sounds.Lap.Volume = (not under and r < 29) and (r < 19.6 and 3.8 or (r >= 26.4 and 3.3 or 0)) or 0
	local uw = sounds.Underwater
	if under and r < 30.6 then
		if not uw.IsPlaying then uw:Play() end
		uw.Volume = 0.5
	else
		uw.Volume = 0
	end
	lastR = r
end)

UIS.InputBegan:Connect(function(input, processed)
	if processed or input.KeyCode ~= KEY then return end
	if workspace:GetAttribute("CineSeek") ~= nil then workspace:SetAttribute("CineSeek", nil) end
	play()
end)
workspace:GetAttributeChangedSignal("CinePlay"):Connect(function()
	if workspace:GetAttribute("CinePlay") == true then workspace:SetAttribute("CinePlay", false); play() end
end)
print("[SharkCinematic] ready: press K to roll")
