--!strict
-- GodRays: soft sun shafts with drifting dust under the islands' tree crowns, by day, above water (2026-11-21, user:
-- "soft volumetric light shafts streaming through tree canopies ... subtle floating dust particles in the light beams").
-- Finding the crowns: every tree on the islands stands on a round trunk box in its island's Colliders folder (1.7 x 8 x
-- 1.7 on the Fisch islands, other sizes on Mosswood). The crowns are Props meshes with CanQuery off, so when an island
-- first comes near, its Props are made queryable on this client for one probe batch at a time and each trunk is probed:
-- crown top straight down, radius on rings, underside from below. Their collision hulls are solid blobs (Default
-- fidelity, no gaps: tested 2026-11-21), which is all a size probe needs: shafts are placed inside each crown, not traced
-- through real gaps. Beams are see-through, so the UnderwaterFX rules hold: none close to the camera, all off once the
-- camera is under the sea, and no shaft ends below the water line.
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local RS = game:GetService("ReplicatedStorage")
local Ocean = require(RS:WaitForChild("OceanCore"))
local SkyState = require(RS:WaitForChild("SkyState"))
local DryZones = require(RS:WaitForChild("DryZones"))
local weather = RS:WaitForChild("Weather")
local ids = RS:WaitForChild("OceanAssets"):WaitForChild("TextureIds")
local camera = workspace.CurrentCamera
local islands = workspace:WaitForChild("World"):WaitForChild("Islands")

local PROBE_RANGE = 700     -- studs from an island's centre: its trees get probed
local SHOW = 130            -- studs: trees round the camera that get shafts
local MAX_TREES = 16
local CAM_CLEAR = 8         -- studs: a FaceCamera beam nearer than this fills the screen, so it fades out
local OPACITY = 0.32        -- peak opacity of a shaft in full sun
local DUST_RANGE = 55       -- studs: dust only in shafts this near
local RINGS = {2.5, 4, 6, 8, 10, 12}
local WARM, GOLD = Color3.fromRGB(255, 238, 205), Color3.fromRGB(255, 196, 140)

type Shaft = {beam: Beam, a0: Attachment, a1: Attachment, box: Part, pe: ParticleEmitter,
	top: Vector3, foot: Vector3, ok: boolean, op: number}
type Tree = {base: Vector3, top: number, bottom: number, r: number, seed: number, shafts: {Shaft}, sun: Vector3?, island: Instance}

local function smooth(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end
local function kp(t: number, v: number): NumberSequenceKeypoint
	return NumberSequenceKeypoint.new(t, v)
end

local folder = Instance.new("Folder")
folder.Name = "GodRays"
folder.Parent = workspace
local anchor = Instance.new("Part")
anchor.Name = "ShaftAnchor"
anchor.Anchored, anchor.CanCollide, anchor.CanQuery, anchor.CanTouch, anchor.CastShadow = true, false, false, false, false
anchor.Transparency = 1
anchor.Size = Vector3.one
anchor.CFrame = CFrame.new()   -- at the origin: attachment Position = world position
anchor.Parent = folder

-- ===== shaft pool (one beam + one dust box each)
local pool: {Shaft} = {}
local function newShaft(): Shaft
	local a0, a1 = Instance.new("Attachment"), Instance.new("Attachment")
	a0.Parent, a1.Parent = anchor, anchor
	local b = Instance.new("Beam")
	b.Attachment0, b.Attachment1 = a0, a1
	b.FaceCamera = true
	b.Texture = ids:GetAttribute("LightShaft")   -- soft across the width (untextured beams read as hard stripes)
	b.TextureMode = Enum.TextureMode.Stretch
	b.TextureLength = 1
	b.LightEmission, b.LightInfluence = 1, 0
	b.Segments = 10   -- the fade at both ends needs the middle keypoints sampled
	b.Enabled = false
	b.Parent = anchor
	local box = Instance.new("Part")
	box.Name = "Dust"
	box.Anchored, box.CanCollide, box.CanQuery, box.CanTouch, box.CastShadow = true, false, false, false, false
	box.Transparency = 1
	box.Parent = folder
	local pe = Instance.new("ParticleEmitter")
	pe.Shape = Enum.ParticleEmitterShape.Box
	pe.ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume
	pe.Lifetime = NumberRange.new(4, 7)
	pe.Speed = NumberRange.new(0.1, 0.35)
	pe.SpreadAngle = Vector2.new(180, 180)
	pe.Acceleration = Vector3.new(0, -0.04, 0)
	pe.Drag = 0.4
	pe.Size = NumberSequence.new({kp(0, 0.06), kp(1, 0.11)})
	pe.Transparency = NumberSequence.new({kp(0, 1), kp(0.25, 0.35), kp(0.75, 0.35), kp(1, 1)})
	pe.LightEmission, pe.LightInfluence = 1, 0
	pe.Enabled = false
	pe.Parent = box
	return {beam = b, a0 = a0, a1 = a1, box = box, pe = pe, top = Vector3.zero, foot = Vector3.zero, ok = false, op = -1}
end
local function take(): Shaft
	return table.remove(pool) or newShaft()
end
local function give(s: Shaft)
	s.beam.Enabled, s.pe.Enabled, s.ok, s.op = false, false, false, -1
	table.insert(pool, s)
end

-- ===== finding the crowns
local trees: {Tree} = {}
local seen: {[Instance]: boolean} = {}
local propsOf: {[Instance]: {BasePart}} = {}   -- each probed island's Props meshes (made queryable only while casting)
local groundRP = RaycastParams.new()   -- shaft feet: everything queryable but the invisible collider boxes
groundRP.FilterType = Enum.RaycastFilterType.Exclude
local excluded: {Instance} = {folder}
groundRP.FilterDescendantsInstances = excluded
local wallOP = OverlapParams.new()   -- what a shaft must stay clear of (see inBuilding)
wallOP.FilterType = Enum.RaycastFilterType.Include

local function isTrunk(b: Instance): boolean
	if not b:IsA("BasePart") then return false end
	local s = b.Size
	return s.Y > 5.5 and s.X >= 1 and s.X <= 4.2 and math.abs(s.X - s.Z) < 0.15   -- 0.8 posts and square boxes are not
end

local function probeIsland(m: Instance)
	local cols = m:FindFirstChild("Colliders")
	if not cols then return end
	local crowns: {BasePart} = {}
	for _, d in m:GetChildren() do
		if d:IsA("MeshPart") and d.Name:match("^Props") then table.insert(crowns, d) end
	end
	if #crowns == 0 then return end   -- not streamed in yet: next round
	propsOf[m] = crowns
	local todo: {BasePart} = {}
	for _, b in cols:GetChildren() do
		if not seen[b] and isTrunk(b) then table.insert(todo, b :: BasePart) end
	end
	if #todo == 0 then return end
	if not table.find(excluded, cols) then
		table.insert(excluded, cols)
		groundRP.FilterDescendantsInstances = excluded
	end
	local rp = RaycastParams.new()
	rp.FilterType = Enum.RaycastFilterType.Include
	rp.FilterDescendantsInstances = crowns
	for i = 1, #todo, 20 do
		-- shortcut: the Props are queryable only inside this loop, which never yields, so no other script's query sees them
		for _, p in crowns do p.CanQuery = true end
		for j = i, math.min(i + 19, #todo) do
			local b = todo[j]
			seen[b] = true
			local base = b.Position - Vector3.new(0, b.Size.Y / 2, 0)
			local hit = workspace:Raycast(base + Vector3.new(0, 80, 0), Vector3.new(0, -74, 0), rp)   -- a crown 6+ above the foot
			if hit then
				local top = hit.Position.Y
				local r = 0
				for _, ring in RINGS do
					local n = 0
					for k = 0, 5 do
						local a = k * math.pi / 3 + ring
						local o = Vector3.new(base.X + math.cos(a) * ring, top + 2, base.Z + math.sin(a) * ring)
						if workspace:Raycast(o, Vector3.new(0, base.Y + 4 - o.Y, 0), rp) then n += 1 end
					end
					if n < 4 then break end
					r = ring
				end
				if r > 0 then
					local bottom = top
					for k = 0, 2 do   -- underside from below, outside the trunk
						local a = k * 2.094
						local rr = math.max(r * 0.7, 3)
						local o = Vector3.new(base.X + math.cos(a) * rr, base.Y + 3, base.Z + math.sin(a) * rr)
						local h = workspace:Raycast(o, Vector3.new(0, top - o.Y, 0), rp)
						if h then bottom = math.min(bottom, h.Position.Y) end
					end
					if bottom >= top then bottom = base.Y + (top - base.Y) * 0.5 end
					table.insert(trees, {base = base, top = top, bottom = math.max(bottom, base.Y + 3), r = r,
						seed = math.floor(base.X * 7 + base.Z * 13) % 100000, shafts = {}, sun = nil, island = m})
				end
			end
		end
		for _, p in crowns do p.CanQuery = false end
		task.wait()
	end
end

task.spawn(function()
	while true do
		local cp = camera.CFrame.Position
		for _, m in islands:GetChildren() do
			if m:IsA("Model") then
				local p = m:GetPivot().Position
				if Vector2.new(p.X - cp.X, p.Z - cp.Z).Magnitude < PROBE_RANGE then probeIsland(m) end
			end
		end
		task.wait(3)
	end
end)

-- a shaft is a flat see-through sheet, so one that touches a house is drawn across its wall and into the room: such a
-- shaft is not shown at all (2026-12-29, the user: "sun beams should never pass through walls"). The whole width counts,
-- from the crown to 2 studs above the foot (the ground, a deck and steps are where a shaft may end).
local function inBuilding(m: Instance, top: Vector3, foot: Vector3, w: number): boolean
	local ab = foot - top
	local len = ab.Magnitude - 2
	if len <= 0 then return false end
	wallOP.FilterDescendantsInstances = {m}
	for _, p in workspace:GetPartBoundsInBox(CFrame.lookAt(top + ab.Unit * len / 2, foot), Vector3.new(w, w, len), wallOP) do
		if p.Name:match("^Props_L?H") then return true end   -- a house or the lighthouse: its whole outline
		if p.Parent and p.Parent.Name == "Colliders" and p.Size.Y > 4 and math.max(p.Size.X, p.Size.Z) > 2 and not isTrunk(p) then return true end
	end
	return false
end

-- ===== shafts: from a seeded spot inside the crown along the sun to the ground
local function place(t: Tree, sun: Vector3, col: Color3)
	local rng = Random.new(t.seed)
	local seq = ColorSequence.new(col)
	for _, s in t.shafts do
		local a, u, w = rng:NextNumber(0, 2 * math.pi), rng:NextNumber(), rng:NextNumber(2.2, 3.8)
		local dist = t.r * 0.7 * math.sqrt(u)
		local top = Vector3.new(t.base.X + math.cos(a) * dist, t.bottom + (t.top - t.bottom) * 0.35, t.base.Z + math.sin(a) * dist)
		-- the foot: from just under this crown along the sun to the first thing in the way (ground, a roof, another
		-- crown, a trunk). The Props are queryable during place() (see the caller), so the light stops on roofs and
		-- trees instead of passing through them (user, 2026-11-21)
		local under = top - sun * ((top.Y - t.bottom + 0.5) / math.max(sun.Y, 0.05))
		local hit = workspace:Raycast(under, -sun * 90, groundRP)
		s.ok = hit ~= nil and hit.Position.Y > Ocean.WATER_LEVEL + 0.3 and not inBuilding(t.island, top, hit.Position, w * 1.3)
		if hit and s.ok then
			local foot = hit.Position
			s.top, s.foot = top, foot
			s.a0.Position, s.a1.Position = top, foot
			s.beam.Width0, s.beam.Width1 = w, w * 1.3
			s.beam.Color, s.pe.Color = seq, seq
			local len = (foot - top).Magnitude
			s.box.Size = Vector3.new(w * 0.6, w * 0.6, len * 0.8)
			s.box.CFrame = CFrame.lookAt((top + foot) / 2, foot)
			s.pe.Rate = len * 0.15
		end
	end
	t.sun = sun
end

local active: {[Tree]: boolean} = {}
local assignT, airK = 0, 0
RunService.RenderStepped:Connect(function(dt: number)
	local cp = camera.CFrame.Position
	local sun = Lighting:GetSunDirection()
	local clock = Lighting.ClockTime
	local gloom: number = weather:GetAttribute("Gloom") or 0
	local cover: number = weather:GetAttribute("CloudCover") or 0.5
	local inAir = cp.Y > Ocean.SurfaceAt(cp) + 0.3 and not DryZones.Contains(cp)
	airK += ((inAir and 1 or 0) - airK) * math.min(dt * 6, 1)
	local strength = SkyState.SunFactor(clock) * smooth((sun.Y - 0.12) / 0.15) * (1 - 0.85 * gloom) * (1 - 0.25 * cover) * airK
		* (1 - ((Lighting:GetAttribute("SunCover") :: number?) or 0))   -- a cloud in front of the sun (SkyClouds)
		* (if game:GetService("Players").LocalPlayer:GetAttribute("Set_SunShafts") == false then 0 else 1)   -- GameSettings

	assignT -= dt
	if assignT <= 0 then
		assignT = 0.5
		local near: {{any}} = {}
		if strength > 0.01 then
			for _, t in trees do
				local d = (t.base - cp).Magnitude
				if d < SHOW + t.r then table.insert(near, {t, d}) end
			end
			table.sort(near, function(a, b) return a[2] < b[2] end)
		end
		local want: {[Tree]: boolean} = {}
		for i = 1, math.min(#near, MAX_TREES) do want[near[i][1]] = true end
		for t in active do
			if not want[t] then
				for _, s in t.shafts do give(s) end
				t.shafts, t.sun = {}, nil
				active[t] = nil
			end
		end
		local golden = math.max(math.exp(-((clock - 6.7) / 1.1) ^ 2), math.exp(-((clock - 17.4) / 1.1) ^ 2))
		local col = WARM:Lerp(GOLD, golden)
		local aim: {Tree} = {}
		for t in want do
			if not active[t] then
				active[t] = true
				for i = 1, math.clamp(math.round(t.r / 3), 2, 4) do t.shafts[i] = take() end
			end
			-- the sun moves ~6 degrees a minute: re-aim every ~2 degrees
			if not t.sun or (t.sun :: Vector3):Dot(sun) < 0.9995 then table.insert(aim, t) end
		end
		if #aim > 0 then
			-- shortcut: Props queryable only inside this block, which never yields (same rule as the probe)
			local flipped: {BasePart} = {}
			for _, t in aim do
				for _, p in propsOf[t.island] or {} do
					if not p.CanQuery then
						p.CanQuery = true
						table.insert(flipped, p)
					end
				end
			end
			for _, t in aim do place(t, sun, col) end
			for _, p in flipped do p.CanQuery = false end
		end
	end

	for t in active do
		local td = (t.base - cp).Magnitude
		local fade = strength * (1 - smooth((td - (SHOW - 35)) / 35))
		local dustOn = fade > 0.15 and td < DUST_RANGE
		for _, s in t.shafts do
			local op = 0
			if s.ok and fade > 0.005 then
				local ab = s.foot - s.top
				local k = math.clamp((cp - s.top):Dot(ab) / ab:Dot(ab), 0, 1)
				local dc = (s.top + ab * k - cp).Magnitude
				op = OPACITY * fade * smooth((dc - CAM_CLEAR * 0.5) / CAM_CLEAR)
			end
			if math.abs(op - s.op) > 0.004 then
				s.op = op
				s.beam.Enabled = op > 0.003
				s.beam.Transparency = NumberSequence.new({kp(0, 1), kp(0.3, 1 - op), kp(0.8, 1 - op * 0.7), kp(1, 1)})
			end
			local d = s.ok and dustOn
			if s.pe.Enabled ~= d then s.pe.Enabled = d end
		end
	end
end)
