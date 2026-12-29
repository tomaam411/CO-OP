--!strict
-- BoatClient: driving (the physics runs on the driver), oar animation, anchor + rope, spray, wake,
-- launch / recall animation, water mask (keeps the sea out of the hull), driving HUD and wind FOV.
--   W/S = row forward / backward (stroke by stroke, the boat glides when you let go)
--   A/D = steer (one oar pulls harder; standing still, the oars work against each other)
--   R = anchor, L = lantern, F = right a capsized boat, Q / E = turn the sail (boats that have one), Space = leave the seat
-- Multiplayer: the driver sends its rowing state (BoatState) -> the server puts it on the boat as attributes ->
-- every client animates the oars and plays the same splashes for every boat nearby.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local CollectionService = game:GetService("CollectionService")
local CAS = game:GetService("ContextActionService")
local TweenService = game:GetService("TweenService")
local UIS = game:GetService("UserInputService")
local Debris = game:GetService("Debris")
local RS = game:GetService("ReplicatedStorage")

local BoatsRS = RS:WaitForChild("Boats")
local BoatPhysics = require(BoatsRS:WaitForChild("BoatPhysics"))
local Configs = require(BoatsRS:WaitForChild("BoatConfig"))
local WaterMask = require(BoatsRS:WaitForChild("WaterMask"))
local Action = BoatsRS:WaitForChild("BoatAction")
local State = BoatsRS:WaitForChild("BoatState")
local Ocean = require(RS:WaitForChild("OceanCore"))
local SkyState = require(RS:WaitForChild("SkyState"))
local OceanSurface = require(RS:WaitForChild("OceanSurface"))
local BoatFX = require(BoatsRS:WaitForChild("BoatFX"))
local WeatherIcons = require(RS:WaitForChild("WeatherIcons"))
local Sfx = require(RS:WaitForChild("Sfx"))   -- (S4, 2026-12-06: oars, hull, sail, rigging, anchor rope)
local Splash = require(RS:WaitForChild("Splash")) :: any   -- (V7: night plankton round the oars and the swimmer)
local BoatFeel = require(BoatsRS:WaitForChild("BoatFeel")) :: any   -- engine, hull, helm, lantern and sail sounds; smoke, prop wash, bow spray
local SwimmerGroup = require(BoatsRS:WaitForChild("SwimmerGroup"))
local VoidZone = require(RS:WaitForChild("VoidZone")) :: any
local R6Pose = require(RS:WaitForChild("R6Pose"))
local OceanAssets = RS:WaitForChild("OceanAssets")
local Tex = OceanAssets:WaitForChild("TextureIds")

local player = Players.LocalPlayer
local cam = workspace.CurrentCamera

local FX_DIST = 280
local MASK_DIST = 160
local OAR_SWEEP = math.rad(27)
local OAR_BASE = math.rad(22)      -- blades sit a bit forward, so the handles come back to the rower's hands
local SPAWN_RISE_TIME = 1.4       -- keep in sync with BoatServer
local RECALL_TIME = 1.1
local STATE_RATE = 0.1            -- how often the driver sends its rowing state
-- hull outlines per boat: BoatConfig HullWidths (deck, water mask), HullWaterline + WaterBow (where the foam lies)

local clamp, abs, sin, cos, pi = math.clamp, math.abs, math.sin, math.cos, math.pi
local function now() return workspace:GetServerTimeNow() end
local function smooth(t) return t * t * (3 - 2 * t) end

-- ================================================================ shared FX
local fxFolder = workspace:FindFirstChild("BoatFX_Local") or Instance.new("Folder")
fxFolder.Name = "BoatFX_Local"
fxFolder.Parent = workspace

local function texOr(id, fallback) return id ~= "" and id or fallback end
local DROP = texOr(BoatFX.Textures.Spray, "rbxasset://textures/particles/smoke_main.dds")
local FOAM_TEX = Tex:GetAttribute("FoamClusters") or Tex:GetAttribute("FoamScatter")
local RING_TEX = Tex:GetAttribute("RippleRing")
local RIBBON_TEX = texOr(BoatFX.Textures.WakeRibbon, FOAM_TEX)
local FOAM_COLOR = BoatFX.Colors.Foam

-- Everything that lies on the water sits on the sea exactly as Ocean3DClient draws it (OceanSurface), not on the
-- physics height: the drawn waves fade with camera distance and are flat triangles, so the physics height can be
-- under the drawn surface and FX sank into the waves. Flat FX are Beams, not decals: Beams have ZOffset, so they are
-- drawn in front of the transparent sea instead of randomly vanishing behind it.
local FX_LIFT = 0.07
local FX_ZOFFSET = 1
local RIB_LIFT = 0.12        -- the wake sits a touch higher: its curved segments can sag a little under a sharp crest
local SLOPE_PROBE = 0.5      -- half-distance (studs) over which the wave slope along the wake is measured
local RIB_ZOFFSET = 0.3      -- the wake runs right along the hull: a full FX_ZOFFSET would draw it through the planks
local function surfaceY(x: number, z: number): number
	return OceanSurface.Get and OceanSurface.Get(x, z) or BoatPhysics.WaterHeight(x, z)
end

-- spray / droplets; ZOffset keeps them in front of the (transparent) sea surface so they never flicker away
local function makeDroplets(parent, rate)
	local pe = Instance.new("ParticleEmitter")
	pe.Name = "BoatSpray"
	pe.Texture = DROP
	pe.Color = ColorSequence.new(Color3.fromRGB(222, 232, 236), Color3.fromRGB(190, 208, 214))
	pe.LightEmission = 0.12
	pe.LightInfluence = 0.35
	pe.ZOffset = 3
	pe.Size = NumberSequence.new({NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 0.42)})
	pe.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(0.6, 0.45), NumberSequenceKeypoint.new(1, 1)})
	pe.Lifetime = NumberRange.new(0.4, 0.7)
	pe.Speed = NumberRange.new(4, 7)
	pe.SpreadAngle = Vector2.new(30, 20)
	pe.Acceleration = Vector3.new(0, -50, 0)
	pe.Drag = 1
	pe.Rotation = NumberRange.new(0, 360)
	pe.Rate = rate or 0
	pe.EmissionDirection = Enum.NormalId.Top
	pe.Parent = parent
	return pe
end

local function fxPart(name)
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
	p.Transparency = 1
	p.Size = Vector3.new(0.2, 0.2, 0.2)
	p.Parent = fxFolder
	return p
end

local splashSound = OceanAssets:FindFirstChild("WeatherSounds") and OceanAssets.WeatherSounds:FindFirstChild("Splash")
local splashSmall = OceanAssets:FindFirstChild("WeatherSounds") and OceanAssets.WeatherSounds:FindFirstChild("SplashSmall")
-- all flat FX attachments live on one anchored part at the origin (attachment CFrame = world CFrame)
local fxAnchor = fxPart("FxAnchor")
fxAnchor.CFrame = CFrame.identity

local function newBeam(a0, a1, tex, color)
	local b = Instance.new("Beam")
	b.Attachment0, b.Attachment1 = a0, a1
	b.Texture = tex
	b.TextureMode = Enum.TextureMode.Stretch
	b.FaceCamera = false
	b.Segments = 1
	b.ZOffset = FX_ZOFFSET
	b.LightEmission = 0.08
	b.LightInfluence = 0.7
	b.Color = ColorSequence.new(color)
	b.Enabled = false
	b.Parent = fxAnchor
	return b
end
local function newAtt()
	local a = Instance.new("Attachment")
	a.Parent = fxAnchor
	return a
end

-- Lays a point of a flat strip on the drawn sea. dir = horizontal unit direction of the strip, w = width.
-- Returns the attachment CFrame: X along the strip, Y (= Beam width axis) across it, tilted to the wave.
-- follow = X also follows the wave slope along the strip (the wake's curved Beams use it as their tangent).
local function stripFrame(x: number, z: number, dx: number, dz: number, w: number, follow: boolean?): CFrame
	local sx, sz = -dz, dx
	local hw = w * 0.5
	local hL, hR = surfaceY(x - sx * hw, z - sz * hw), surfaceY(x + sx * hw, z + sz * hw)
	local hC = surfaceY(x, z)
	local y = math.max(hC, (hL + hR) * 0.5) + (follow and RIB_LIFT or FX_LIFT)
	local along = Vector3.new(dx, 0, dz)
	if follow then
		local d = SLOPE_PROBE
		local slope = (surfaceY(x + dx * d, z + dz * d) - surfaceY(x - dx * d, z - dz * d)) / (2 * d)
		along = Vector3.new(dx, slope, dz).Unit
	end
	local across = Vector3.new(sx * w, hR - hL, sz * w)
	across = (across - along * across:Dot(along)).Unit
	return CFrame.fromMatrix(Vector3.new(x, y, z), along, across)
end

-- ripple rings: a square Beam (length = width) with the ring texture stretched over it once
local rings, ringPool = {}, {}
local function ring(pos, s0, s1, life, alpha)
	if not RING_TEX then return end
	local q = table.remove(ringPool)
	if not q then
		q = {a0 = newAtt(), a1 = newAtt()}
		q.b = newBeam(q.a0, q.a1, RING_TEX, Color3.fromRGB(190, 206, 212))
	end
	q.pos, q.t, q.life, q.s0, q.s1, q.a = pos, 0, life, s0, s1, alpha
	q.b.Enabled = true
	table.insert(rings, q)
end
local function playSound(src, pos, vol)
	if not src or src.SoundId == "" then return end
	local p = fxPart("SplashSound")
	p.CFrame = CFrame.new(pos)
	local s = src:Clone()
	s.Volume = vol
	s.RollOffMaxDistance = 120
	s.Parent = p
	s:Play()
	Debris:AddItem(p, 4)
end
-- one-shot splash at the water surface (launch, recall, anchor); silent = no sound (all but one of a hull's splashes)
local function splashAt(pos, size, count, big, silent)
	pos = Vector3.new(pos.X, surfaceY(pos.X, pos.Z), pos.Z)
	local p = fxPart("Splash")
	p.CFrame = CFrame.new(pos)
	local a = Instance.new("Attachment"); a.Parent = p
	local pe = makeDroplets(a, 0)
	pe.Speed = NumberRange.new(5, 9 + size)
	pe.SpreadAngle = Vector2.new(35, 35)
	pe.Lifetime = NumberRange.new(0.5, 0.9)
	pe:Emit(count)
	if not silent then playSound(big and splashSound or splashSmall, pos, big and 0.55 or 0.3) end
	ring(pos, size * 0.4, size * 2.2, 1.3, 0.75)
	Debris:AddItem(p, 3)
end

-- ================================================================ wake ribbons (chains of Beams on the drawn sea)
-- A ribbon is a list of points dropped behind the boat every SEG studs; point 1 is pinned to the emitter while the
-- boat makes way. Points drift outward (Kelvin arms), widen and fade; every frame each point is laid on the drawn
-- sea and tilted to its slope, and each Beam is a Bezier between two points with handles along those slopes, so a
-- segment bends over a crest like the sea mesh does instead of cutting through it. The ribbon texture is tileable
-- along its length; every other segment runs backwards (mirrored tile) so the repeat doesn't show.
local RIB_SEG = 1.5
local RIB_LIFE = 2.6
local RIB_MAX = 30
local RIB_CURVE_SEGMENTS = 6
-- the wake is a quiet detail: two thin foam lines peeling off the bow, faint at rowing speed
local WAKE_ALPHA, WAKE_ALPHA_FAST = 0.28, 0.38   -- opacity at a crawl / at WAKE_FULL_SPEED (kept close: the stroke surges must not make it flicker)
-- The wake ignores scene lighting (LightInfluence 0): lit, the lantern's PointLight made the foam near the bow glow
-- while the rest stayed dim. Its brightness follows the time of day instead.
local WAKE_NIGHT, WAKE_DAY = 0.55, 1      -- Beam.Brightness at night / at full sun
local wakeBrightness = WAKE_DAY
local WAKE_FULL_SPEED = 14
local WAKE_ENTRY = 0.35                            -- tangent of the angle the bow's waterline makes with the keel
local WAKE_SHOULDER = 1.2                          -- how far aft of the stem's water entry the shoulder point rides (studs)
local WAKE_SPREAD = 0.9                            -- how fast the arms drift apart (studs/s) + 0.35 x speed
local function newRibbon(tex)
	local r = {pts = {}, atts = {}, beams = {}, live = false}
	for i = 1, RIB_MAX do r.atts[i] = newAtt() end
	for i = 1, RIB_MAX - 1 do
		local flip = i % 2 == 0
		local b = flip and newBeam(r.atts[i + 1], r.atts[i], tex, FOAM_COLOR) or newBeam(r.atts[i], r.atts[i + 1], tex, FOAM_COLOR)
		b.Segments = RIB_CURVE_SEGMENTS
		b.ZOffset = RIB_ZOFFSET
		b.LightInfluence = 0
		b.LightEmission = 0
		r.beams[i] = b
	end
	return r
end
-- hull half-width at Root-space z from an outline table (cfg.HullWidths or cfg.HullWaterline: stern -> bow, even steps)
local function hullHalfWidth(cfg, lz: number, t: {number}): number
	local f = (cfg.Length / 2 - lz) / cfg.Length * (#t - 1) + 1
	if f < 1 or f > #t then return 0 end
	local i = math.min(math.floor(f), #t - 1)
	return t[i] + (t[i + 1] - t[i]) * (f - i)
end
-- Long hulls (2026-12-08, the user: "the splash effect on the bigger boats looks weird"): one flat ring the size of the
-- hull (up to 160 studs on the Fallen Star) cut through the waves and showed as loose arcs far out on the sea, and the
-- droplets fountained from mid-hull. Hulls over BIG_HULL studs splash along their sides instead: small bursts and rings
-- on the waterline outline, each riding its own patch of sea. Smaller boats keep the single splash.
local BIG_HULL = 24
-- a point on the sea just outside the waterline outline: Root-space z, side sgn, out = studs past the hull
local function hullPoint(cfg, cf: CFrame, lz: number, sgn: number, out: number): Vector3
	local p = cf:PointToWorldSpace(Vector3.new(sgn * (hullHalfWidth(cfg, lz, cfg.HullWaterline) + out), 0, lz))
	return Vector3.new(p.X, surfaceY(p.X, p.Z), p.Z)
end
-- k = 0..1 how hard, total = droplets over the whole hull, big = the big splash sound (played once)
local function hullSplash(cfg, cf: CFrame, k: number, total: number, big: boolean)
	local per = math.clamp(math.floor(cfg.Length / 12), 3, 7)   -- points a side
	for i = 1, per do
		local lz = cfg.Length * (0.4 - 0.8 * (i - 0.5) / per)
		for _, sgn in {1, -1} do
			splashAt(hullPoint(cfg, cf, lz, sgn, 0.6), 2.5 + 2.5 * k, math.max(3, math.floor(total / (2 * per))), big, i > 1 or sgn < 0)
		end
	end
end
do   -- self-check: the point lies on the outline + out, on the asked side
	local p = hullPoint({Length = 40, HullWaterline = {2, 2, 2}}, CFrame.identity, 5, -1, 0.6)
	assert(math.abs(p.X + 2.6) < 1e-6 and math.abs(p.Z - 5) < 1e-6, "[BoatClient] hullPoint")
end
-- Keeps the wake on the hull. Along the bow half (stem to midships) a point is held on the waterline outline, so the
-- foam runs along the planks with no water showing between; aft of midships it is only kept out of the hull and
-- drifts off into the V. The ribbon is pulled in by FOAM_LINE of its width so its inner foam line lies on the hull.
-- (The deck-level outline left a gap from the side and from below: the flared hull is narrower at the water.)
local FOAM_LINE = 0.05
local function hullPush(e, sgn: number)
	return function(p, width: number)
		local cf = e.root.CFrame
		local lp = cf:PointToObjectSpace(Vector3.new(p.x, cf.Position.Y, p.z))
		local hw = hullHalfWidth(e.cfg, lp.Z, e.cfg.HullWaterline)
		local edge = hw + width * (0.5 - FOAM_LINE)
		-- p.hull: this point lies on the hull. Its Beams get no ZOffset, or the foam is drawn through the thin planks
		-- and shows inside the boat from above.
		p.hull = hw > 0 and lp.Z < 0
		if hw > 0 and (lp.X * sgn < edge or lp.Z < 0) then
			local w = cf:PointToWorldSpace(Vector3.new(sgn * edge, lp.Y, lp.Z))
			p.x, p.z = w.X, w.Z
		end
	end
end
local function destroyRibbon(r)
	for _, b in r.beams do b:Destroy() end
	for _, a in r.atts do a:Destroy() end
end
local function hideRibbon(r)
	table.clear(r.pts)
	r.live = false
	for _, b in r.beams do b.Enabled = false end
end
-- emit = the boat makes way here; (hx, hz) emitter, w = width there, alpha = opacity there,
-- (vx, vz) = drift of dropped points, grow = widening (studs/s), push(p, width) = keeps a point out of the hull,
-- (hdx, hdz) = direction the ribbon arrives at the emitter from. The two arms share one emitter on the centreline and
-- arrive from opposite sides, so their foam lines join there into one U around the stem.
-- (sx, sz) = shoulder: a second point that rides with the boat, on the hull just aft of the emitter, heading (fdx, fdz).
-- Points are dropped from it, so the U between emitter and shoulder keeps one shape. Dropped straight from the
-- emitter, the first segment grew from 0 to RIB_SEG and snapped back at every drop, and the U wobbled with it.
local function stepRibbon(r, dt, emit, hx, hz, w, alpha, vx, vz, grow, push, hdx, hdz, sx, sz, fdx, fdz)
	local pts = r.pts
	local head = pts[1]
	if emit and not r.live and head and (head.x - hx) ^ 2 + (head.z - hz) ^ 2 > (RIB_SEG * 2) ^ 2 then
		emit = false   -- an old ribbon is still fading far away: let it die before starting a new one
	end
	if emit then
		if not r.live or not head then
			head = {}
			table.insert(pts, 1, head)
			table.insert(pts, 2, {})
			r.live = true
		end
		head.x, head.z, head.vx, head.vz, head.age, head.w0, head.a0, head.grow = hx, hz, 0, 0, 0, w, alpha, grow
		local sh = pts[2]
		sh.x, sh.z, sh.vx, sh.vz, sh.age, sh.w0, sh.a0, sh.grow = sx, sz, 0, 0, 0, w, alpha, grow
		local last = pts[3]
		if not last or (last.x - sx) ^ 2 + (last.z - sz) ^ 2 >= RIB_SEG * RIB_SEG then
			table.insert(pts, 3, {x = sx, z = sz, vx = vx, vz = vz, age = 0, w0 = w, a0 = alpha, grow = grow})
		end
	else
		r.live = false
	end
	local damp = 1 - math.min(dt * 0.35, 1)
	for i = #pts, 1, -1 do
		local p = pts[i]
		if not (i <= 2 and r.live) then
			p.age += dt
			p.x += p.vx * dt
			p.z += p.vz * dt
			p.vx *= damp
			p.vz *= damp
		end
		if p.age >= RIB_LIFE or i > RIB_MAX then table.remove(pts, i) end
	end
	local n = #pts
	if push then
		for i, p in pts do
			if not (i == 1 and r.live) then push(p, p.w0 + p.grow * p.age) end
		end
	end
	local widths, alphas = {}, {}
	for i = 1, n do
		local p = pts[i]
		local a, b = pts[math.max(i - 1, 1)], pts[math.min(i + 1, n)]
		local dx, dz = a.x - b.x, a.z - b.z
		local m = math.sqrt(dx * dx + dz * dz)
		if m < 1e-3 then dx, dz, m = 0, 1, 1 end
		if r.live and i == 1 then dx, dz, m = hdx, hdz, 1 elseif r.live and i == 2 then dx, dz, m = fdx, fdz, 1 end
		local width = p.w0 + p.grow * p.age
		widths[i] = width
		alphas[i] = p.a0 * (1 - p.age / RIB_LIFE) ^ 1.3
		r.atts[i].CFrame = stripFrame(p.x, p.z, dx / m, dz / m, width, true)
	end
	for i = 1, RIB_MAX - 1 do
		local b = r.beams[i]
		if i < n then
			-- handles a third of the way along each end's tangent (Attachment X points to the newer point):
			-- negative when the Beam runs from the newer point to the older one, positive on the flipped segments
			local len = (r.atts[i].Position - r.atts[i + 1].Position).Magnitude
			local c = len / 3
			local j, k = i, i + 1
			if i % 2 == 0 then j, k = i + 1, i else c = -c end
			b.Enabled = len > 0.1   -- a point just dropped sits on the shoulder: that stub would draw as a bright square
			-- the segment behind the shoulder grows from nothing: show that much of the tile, not the whole tile squashed
			b.TextureLength = (r.live and i == 2) and math.clamp(len / RIB_SEG, 0.05, 1) or 1
			b.ZOffset = (pts[i].hull or pts[i + 1].hull) and 0 or RIB_ZOFFSET
			b.CurveSize0, b.CurveSize1 = c, c
			if b.Brightness ~= wakeBrightness then b.Brightness = wakeBrightness end
			b.Width0, b.Width1 = widths[j], widths[k]
			b.Transparency = NumberSequence.new(1 - alphas[j], 1 - alphas[k])
		elseif b.Enabled then
			b.Enabled = false
		end
	end
end

-- droplets are tiny: farther from the camera they are drawn bigger so zooming out does not make them vanish
local function distScale(camDist)
	return math.floor(clamp(camDist / 18, 1, 3.5) * 4 + 0.5) / 4
end
local function scaleDroplets(pe, k)
	if pe:GetAttribute("K") == k then return end
	pe:SetAttribute("K", k)
	pe.Size = NumberSequence.new({NumberSequenceKeypoint.new(0, 0.2 * k), NumberSequenceKeypoint.new(1, 0.42 * k)})
end

local function updateFx(dt)
	for i = #rings, 1, -1 do
		local r = rings[i]
		r.t += dt
		local k = r.t / r.life
		if k >= 1 then
			r.b.Enabled = false
			table.insert(ringPool, r)
			table.remove(rings, i)
		else
			local s = r.s0 + (r.s1 - r.s0) * (1 - (1 - k) ^ 2)
			local x, z, hs = r.pos.X, r.pos.Z, s * 0.5
			r.a0.CFrame = stripFrame(x - hs, z, 1, 0, s)
			r.a1.CFrame = stripFrame(x + hs, z, 1, 0, s)
			r.b.Width0, r.b.Width1 = s, s
			r.b.Transparency = NumberSequence.new(1 - r.a * (1 - k))
		end
	end
end

BoatFeel.Init({surfaceY = surfaceY, ring = ring, droplets = makeDroplets, splashAt = splashAt, hullPoint = hullPoint})

-- ================================================================ boats
local entries = {}  -- [boat] = {...}

local function setupBoat(boat)
	if entries[boat] then return end
	local root = boat.PrimaryPart or boat:WaitForChild("Root", 10)
	if not root then return end
	local seat = boat:FindFirstChildWhichIsA("VehicleSeat", true)
	local cfg = Configs[boat:GetAttribute("BoatType") or "StarterRowboat"] or Configs.StarterRowboat
	local e = {
		boat = boat, root = root, seat = seat, cfg = cfg,
		sim = BoatPhysics.new(boat),
		oars = {}, ph = 0, thr = 0, str = 0, ampP = 0, ampS = 0,
		stateT = 0, peakFall = 0,
		lantern = {a = 0, b = 0, av = 0, bv = 0, acc = Vector3.zero, lastV = root.AssemblyLinearVelocity},
		anchorMotor = root:FindFirstChild("AnchorMotor"), rope = root:FindFirstChild("AnchorRope"),
		anchorDown = 0, anchorWasUnder = false,
		mask = {cf = CFrame.identity, inv = CFrame.identity, hl = cfg.Length / 2, w = cfg.HullWidths, floorY = cfg.FloorY, r2 = 0, x = 0, z = 0},
		masked = false,
	}
	local sm = root:FindFirstChild("SailMotor")
	if sm then
		local cloth = {}   -- the sail's bones: where across the sail they sit, which way is sideways for each, how far out they rest
		local sail = sm.Part1
		if sail then
			local side = (sm.C0 * sm.C1:Inverse()):VectorToObjectSpace(Vector3.xAxis)
			local spar = sail:FindFirstChild("Spar", true)
			for _, b in sail:GetDescendants() do
				local u, v = b.Name:match("Cloth_(%d)_(%d)$")
				if u and spar and b:IsA("Bone") then
					local at = sail.CFrame:ToObjectSpace(b.WorldCFrame)
					table.insert(cloth, {b = b, u = tonumber(u) / 4, v = tonumber(v) / 4, dir = at:VectorToObjectSpace(side),
						rest = (at.Position - sail.CFrame:PointToObjectSpace(spar.WorldPosition)):Dot(side)})
				end
			end
		end
		local size = sail and sail.Size or Vector3.one
		e.sail = {m = sm, a = 0, av = 0, seed = math.random() * 10, cloth = cloth, chord = math.max(size.X, size.Z), belly = 0, bv = 0, t = 0}
	end
	-- one splash emitter per oar, moved to the water surface where its blade enters (a shared one fired both
	-- bursts from wherever it was moved last, so only one oar ever splashed)
	for _, m in root:GetChildren() do
		if m:IsA("Motor6D") and m.Name:sub(1, 9) == "OarMotor_" then
			local oar = m.Part1
			local o = {m = m, side = m:GetAttribute("Side"), dir = m:GetAttribute("RestDir"), tip = oar and oar:FindFirstChild("BladeTip"), lastPh = 0}
			o.splashPart = fxPart("OarSplash")
			local sa = Instance.new("Attachment"); sa.Parent = o.splashPart
			o.splashPE = makeDroplets(sa, 0)
			o.splashPE.Speed = NumberRange.new(3, 6)
			o.splashPE.Lifetime = NumberRange.new(0.35, 0.6)
			if o.side < 0 then e.oars.port = o else e.oars.star = o end
		end
	end
	-- motor boats: the outboard / rudder / wheel / prop motors (BoatTemplateBuilder MOVERS) and the helm's hand target
	e.movers = {}
	for _, m in boat:GetDescendants() do
		if m:IsA("Motor6D") and m.Name:sub(1, 6) == "Motor_" then
			table.insert(e.movers, {m = m, kind = m:GetAttribute("Kind")})
		end
	end
	e.helmGrip = boat:FindFirstChild("HelmGrip_R", true)
	e.helmGripL = boat:FindFirstChild("HelmGrip_L", true)   -- wheel boats: both hands on the wheel
	for _, mv in e.movers do
		if e.helmGrip and mv.m.Part1 == e.helmGrip.Parent then e.helmMotor = mv.m end   -- the tiller's outboard or the wheel
	end
	e.ribbons = {port = newRibbon(RIBBON_TEX), star = newRibbon(RIBBON_TEX)}
	e.hullPush = {[-1] = hullPush(e, -1), [1] = hullPush(e, 1)}
	if boat:GetAttribute("Spawning") then
		e.spawnCF = boat:GetPivot()
		e.spawnT = boat:GetAttribute("SpawnT") or now()
	end
	entries[boat] = e
end

local function removeBoat(boat)
	local e = entries[boat]
	if not e then return end
	if e.masked then
		local i = table.find(WaterMask.list, e.mask)
		if i then table.remove(WaterMask.list, i) end
	end
	for _, o in e.oars do o.splashPart:Destroy() end
	for _, r in e.ribbons do destroyRibbon(r) end
	entries[boat] = nil
end

for _, b in CollectionService:GetTagged("Boat") do task.spawn(setupBoat, b) end
CollectionService:GetInstanceAddedSignal("Boat"):Connect(function(b) task.spawn(setupBoat, b) end)
CollectionService:GetInstanceRemovedSignal("Boat"):Connect(removeBoat)

-- ================================================================ oars
-- phase 0..df = drive (blade squared, in the water, sweeps back), df..1 = recovery (blade feathered flat, lifted just
-- above the water, carried forward, squared again just before the catch).
-- 2026-11-24 (the user: every animation as dynamic as the boat bell): the stroke is keyed like a rower's, not an even
-- ease both ways. Catch: the blade bites in a little deeper than it rows and settles. Drive: the power builds through
-- the middle and eases at the finish. Finish: a tap down and the blade pops out with a flick of the wrists that turns
-- it past flat. Recovery: hands away quickly, then a slower slide forward, a reach a touch past the catch (the
-- anticipation) and square again.
local function K(t, keys)   -- non-uniform Catmull-Rom through { {t, v}, ... }, at rest on the first and last key
	local n = #keys
	if t <= keys[1][1] then return keys[1][2] end
	if t >= keys[n][1] then return keys[n][2] end
	local i = 2
	while keys[i][1] <= t do i += 1 end
	local k0, k1 = keys[i - 1], keys[i]
	local h = k1[1] - k0[1]
	local function tan(j)
		if j <= 1 or j >= n then return 0 end
		return (keys[j + 1][2] - keys[j - 1][2]) * 0.9 / (keys[j + 1][1] - keys[j - 1][1])
	end
	local m0, m1 = tan(i - 1), tan(i)
	local s = (t - k0[1]) / h
	local s2, s3 = s * s, s * s * s
	return k0[2] * (2 * s3 - 3 * s2 + 1) + m0 * h * (s3 - 2 * s2 + s) + k1[2] * (-2 * s3 + 3 * s2) + m1 * h * (s3 - s2)
end
local D = math.rad
local DRIVE_SWEEP = { { 0, 0 }, { 0.12, 0.07 }, { 0.45, 0.55 }, { 0.8, 0.93 }, { 1, 1 } }   -- 0 = catch .. 1 = finish
local DRIVE_LIFT = { { 0, 0 }, { 0.08, D(-8.5) }, { 0.2, D(-6) }, { 0.85, D(-6.5) }, { 1, D(-2.5) } }
local REC_SWEEP = { { 0, 0 }, { 0.25, 0.4 }, { 0.7, 0.88 }, { 0.92, 1.05 }, { 1, 1 } }      -- 0 = finish .. 1 = catch
-- the pop out is quick but small, and the blade climbs once the hands are away: a big lift right at the finish dropped
-- the handle into the lap, where a straight R6 arm can't reach it
local REC_LIFT = { { 0, D(-2.5) }, { 0.1, D(3.5) }, { 0.3, D(7) }, { 0.6, D(6.5) }, { 0.86, D(5) }, { 0.95, D(1) }, { 1, 0 } }
-- 1 = squared; the flick at the release over ~0.13 s (0.08 s turned the blade 20 degrees a frame and read as a twitch)
local REC_FEATHER = { { 0, 1 }, { 0.12, -0.1 }, { 0.22, 0 }, { 0.72, 0 }, { 0.9, 1.05 }, { 1, 1 } }
local function oarPose(ph, eff, side, df)
	local dir = eff >= 0 and 1 or -1
	local yaw, lift, feather
	if ph < df then
		local p = ph / df
		yaw = side * OAR_SWEEP * (1 - 2 * K(p, DRIVE_SWEEP)) * dir
		lift = K(p, DRIVE_LIFT)
		feather = pi / 2
	else
		local p = (ph - df) / (1 - df)
		yaw = side * OAR_SWEEP * (-1 + 2 * K(p, REC_SWEEP)) * dir
		lift = K(p, REC_LIFT)
		feather = pi / 2 * K(p, REC_FEATHER)
	end
	return yaw, lift, feather
end

local function oarSplash(e, o, n)
	if not o.tip then return end
	local p = o.tip.WorldPosition
	local y = surfaceY(p.X, p.Z)
	o.splashPart.CFrame = CFrame.new(p.X, y + 0.05, p.Z)
	o.splashPE:Emit(n)
end

local function animateOar(e, o, ph, eff, amp)
	if not o then return end
	local df = e.cfg.DriveFraction or 0.4
	local yaw, lift, feather = oarPose(ph, eff, o.side, df)
	local scale = clamp(abs(eff) * 1.6, 0.35, 1)       -- light effort = shorter strokes
	local idle = sin(os.clock() * 1.1 + o.side) * math.rad(1)
	yaw = yaw * amp * scale + o.side * OAR_BASE
	feather *= amp
	lift = lift * amp + idle * (1 - amp)
	o.m.Transform = CFrame.Angles(0, yaw, 0) * CFrame.fromAxisAngle(Vector3.zAxis, o.side * lift)
		* CFrame.fromAxisAngle(o.dir, feather)
	if amp > 0.5 then
		if o.lastPh > 0.8 and ph < 0.2 then   -- catch: the blade bites, the oar creaks in its rowlock
			oarSplash(e, o, 4)
			if o.tip then
				Sfx.Play("OarDip", o.tip.WorldPosition, 0.6 + 0.4 * scale)
				Splash.Plankton(o.tip.WorldPosition, 5 + 6 * scale)   -- V7: the oar stirs the night plankton
			end
			if math.random() < 0.35 then Sfx.Play("OarCreak", o.m.Part0 or e.root, 0.5 + 0.5 * scale) end   -- not every stroke
		end
		if o.lastPh < df and ph >= df then    -- release: the blade lifts and drips
			oarSplash(e, o, 2)
			if o.tip then Sfx.Play("Drip", o.tip.WorldPosition, 1.4) end
		end
	end
	o.lastPh = ph
end

-- ================================================================ motor (cfg.Drive == "Motor")
-- the outboard / rudder swings with the steering (EngineYaw: tiller to starboard swings the leg to port and turns the
-- bow to port, so it follows str directly), the wheel turns with it (WheelTurn), the prop spins with the throttle
-- (PropSpin rad/s, kept low enough that 3 blades never strobe backwards). BoatFeel.Engine makes the noise and the smoke.
local function animateMotor(e, dt, own: boolean)
	local cfg = e.cfg
	local on = (e.boat:GetAttribute("Driver") or 0) ~= 0
	local thr, str = on and e.thr or 0, on and e.str or 0
	-- the rev (0 idle .. 1 full) lags the lever like an engine spooling up, and the prop and the sound follow it
	e.rev = (e.rev or 0) + ((on and abs(thr) or 0) - (e.rev or 0)) * math.min(dt * 2.5, 1)
	for _, mv in e.movers do
		if mv.kind == "Steer" then
			local yaw = cfg.EngineYaw or 0.3
			mv.m.Transform = CFrame.Angles(0, str * (str > 0 and cfg.EngineYawPos or yaw), 0)
		elseif mv.kind == "Wheel" then
			mv.m.Transform = CFrame.Angles(0, 0, -str * (cfg.WheelTurn or 2.4))
		elseif mv.kind == "Spin" then
			local rate = on and (cfg.PropSpin or 30) * (0.15 + 0.85 * e.rev) * (thr < -0.05 and -1 or 1) or 0
			e.propA = ((e.propA or 0) + rate * dt) % (2 * math.pi)
			mv.m.Transform = CFrame.Angles(0, 0, e.propA)
		end
	end
	BoatFeel.Engine(e, dt, on, thr, own)
end

-- ================================================================ anchor
local ANCHOR_GRAVITY = 30   -- the sinking anchor accelerates like a heavy weight in water
local function updateAnchor(e, dt)
	local m = e.anchorMotor
	if not m then return end
	local boat, root, cfg = e.boat, e.root, e.cfg
	local stowTop = root.CFrame * m.C0
	local anchored = boat:GetAttribute("Anchored")
	local target = boat:GetAttribute("AnchorPos")
	local yawCF = CFrame.lookAt(Vector3.zero, Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z))
	e.anchorPos = e.anchorPos or stowTop.Position
	if anchored and typeof(target) == "Vector3" then
		local aT = boat:GetAttribute("AnchorT") or 0
		-- the anchor falls from where it was released and stays there: a moving boat does not drag it along
		if e.dropT ~= aT then
			e.dropT = aT
			e.dropStart = e.anchorDown > 0 and e.anchorPos or stowTop.Position
			e.reelSound = nil
			if now() - aT < 3 then   -- (not for a boat that was anchored before we came near)
				Sfx.Play("RopeCreak", e.root, 1, 1.5)   -- the rope running out
				if cfg.Length > BIG_HULL then Sfx.Play("AnchorChain", e.root) end   -- a big hull's anchor hangs on chain
			end
		end
		local t = math.max(now() - aT, 0)
		local start = e.dropStart
		local total = (target - start).Magnitude
		local v0, vmax = cfg.AnchorDropSpeed or 4, cfg.AnchorSinkMax or 38
		local t1 = (vmax - v0) / ANCHOR_GRAVITY
		local fall = t <= t1 and v0 * t + 0.5 * ANCHOR_GRAVITY * t * t
			or v0 * t1 + 0.5 * ANCHOR_GRAVITY * t1 * t1 + vmax * (t - t1)
		local fallen = math.min(total, fall)
		local pos = total > 0.01 and start + (target - start).Unit * fallen or target
		local landed = fallen >= total - 0.05
		e.anchorPos = pos
		local rest = landed and boat:GetAttribute("AnchorHasBottom") and CFrame.Angles(0, 0, math.rad(68)) or CFrame.identity
		m.Transform = stowTop:Inverse() * (CFrame.new(pos + Vector3.new(0, landed and 0.35 or 0, 0)) * yawCF * rest)
		e.anchorDown = 1
	elseif e.anchorDown > 0 then
		local to = stowTop.Position
		local d = to - e.anchorPos
		e.reelSound = e.reelSound or Sfx.Play(cfg.Length > BIG_HULL and "AnchorReel" or "RopeCreak", e.root, 1, 1.2) or true
		-- reeling is faster than the boat can row away, so the anchor always catches up
		local v = root.AssemblyLinearVelocity
		local boatSpeed = Vector3.new(v.X, 0, v.Z).Magnitude
		local step = ((cfg.AnchorReelBase or 14) + (cfg.AnchorReelCatchUp or 1.5) * boatSpeed) * dt
		if d.Magnitude <= step + 0.05 then
			e.anchorDown = 0
			m.Transform = CFrame.identity
			e.anchorPos = to
			if typeof(e.reelSound) == "Instance" then e.reelSound:Stop() end
			e.reelSound = nil
			Sfx.Play("Clack", e.root, 0.6, 0.8)   -- home on the bow
		else
			e.anchorPos += d.Unit * step
			m.Transform = stowTop:Inverse() * (CFrame.new(e.anchorPos) * yawCF)
		end
	else
		m.Transform = CFrame.identity
		e.anchorPos = stowTop.Position
	end
	if e.rope then
		e.rope.Enabled = (e.anchorPos - stowTop.Position).Magnitude > 0.4
	end
	local water = BoatPhysics.WaterHeight(e.anchorPos.X, e.anchorPos.Z)
	local under = e.anchorPos.Y < water - 0.2
	if under ~= e.anchorWasUnder then
		if (e.anchorPos - stowTop.Position).Magnitude > 0.6 then
			local at = Vector3.new(e.anchorPos.X, water, e.anchorPos.Z)
			local plunge = under and now() - (boat:GetAttribute("AnchorT") or 0) < 6
			splashAt(at, 1.2, plunge and 14 or 5, false, plunge)
			if plunge then Sfx.Play("AnchorSplash", at, cfg.Length > BIG_HULL and 1 or 0.7) end
		end
		e.anchorWasUnder = under
	end
end

-- ================================================================ lantern pendulum
-- Visual only: every client derives the swing from the boat's replicated motion, so all players see the same sway.
-- The lantern hangs along the "apparent gravity" (gravity minus the boat's acceleration) in hull space, so it lags back
-- when the boat accelerates, swings forward when it brakes and sways with the waves (the hull tilts under it).
-- A damped spring on top gives the lag and overshoot.
local function updateLantern(e, dt)
	local L, root, cfg = e.lantern, e.root, e.cfg
	local m = L.m or root:FindFirstChild("LanternMotor")
	L.m = m
	local v = root.AssemblyLinearVelocity
	local acc = (v - L.lastV) / math.max(dt, 1e-3)
	L.lastV = v
	if not m then return end
	local G = cfg.LanternGravity
	L.acc = L.acc:Lerp(acc, math.min(dt * cfg.LanternAccelSmooth, 1))
	local a = L.acc
	-- free fall (wave jump) must not flip the lantern upwards: keep some downward pull
	local ay = clamp(a.Y, -0.8 * G, 2 * G)
	local h = root.CFrame:VectorToObjectSpace(Vector3.new(-a.X, -G - ay, -a.Z))
	h = h.Magnitude > 1e-3 and h.Unit or Vector3.new(0, -1, 0)
	local tb = math.asin(clamp(h.X, -1, 1))
	local ta = -math.asin(clamp(h.Z / math.max(math.cos(tb), 0.2), -1, 1))
	local w2, c, mx = cfg.LanternOmega ^ 2, cfg.LanternDamp, cfg.LanternMaxSwing
	L.av += (w2 * (ta - L.a) - c * L.av) * dt
	L.bv += (w2 * (tb - L.b) - c * L.bv) * dt
	-- negative a = aft; the post stops it there (no stored speed, so it swings straight back off the post)
	L.a = clamp(L.a + L.av * dt, -math.min(cfg.LanternMaxAft or mx, mx), mx)
	if L.a <= -(cfg.LanternMaxAft or mx) and L.av < 0 then L.av = 0 end
	L.b = clamp(L.b + L.bv * dt, -mx, mx)
	m.Transform = CFrame.Angles(L.a, 0, 0) * CFrame.Angles(0, 0, L.b)
end

-- the sail's own sounds: call once a frame with how full it is (0..1) and the wind speed (studs/s)
local sailSound = BoatFeel.Sail

-- ================================================================ launch / recall animation (local only)
-- the lugsail swings about the mast (SailMotor): trimmed (rowing forward) the boom sits at half the wind's angle, eased
-- it streams straight downwind and flutters; a gybe swings it across on the same spring. The true wind, not the
-- apparent one: a rowed boat outruns a light tailwind, and the sail must still show the push BoatPhysics gives it.
-- While someone sails, the driver's Q / E sets the boom (the Sail attribute for everybody else) and a sail that fills lifts:
-- the boom's end rises and the cloth leans away from the wind (2026-12-29).
local SAIL_MAX = BoatPhysics.SAIL_MAX
local SAIL_LIFT, SAIL_LEAN = math.rad(8), math.rad(6)
-- the cloth between the spars (bones in the sail mesh): a sail that draws swells out to leeward and only trembles;
-- a slack one hangs and shakes in waves that run from the mast to the loose edge, harder in more wind
local function updateCloth(s, fill: number, leeward: number, wind: number, dt: number)
	s.bv += ((leeward * fill - s.belly) * 70 - s.bv * 9) * dt   -- a little springy, so a gybe snaps the belly across
	s.belly += s.bv * dt
	local slack = 1 - math.min(abs(s.belly), 1)
	local gust = clamp(wind / 16, 0, 1.3)
	s.t += dt * (3 + 7 * gust)
	for _, c in s.cloth do
		local round = sin(math.pi * math.min(c.u * 1.2, 1) ^ 0.8) * sin(math.pi * c.v)
		local wave = sin(s.t - c.u * 6 + c.v * 1.7 + s.seed) + 0.4 * sin(s.t * 1.73 - c.u * 9 - c.v * 3)
		local out = s.chord * (0.17 * s.belly * round + wave * gust * (0.006 + 0.045 * slack) * (0.4 + c.u))
		c.b.Transform = CFrame.new(c.dir * (out - c.rest))
	end
end
local function updateSail(e, dt: number, trim: number, set: number?)
	local s = e.sail
	if not s then return end
	local w = Ocean.GetWindAt(e.root.Position)
	local lw = e.root.CFrame:VectorToObjectSpace(Vector3.new(w.X, 0, w.Z))
	local target = 0
	if lw.Magnitude > 0.5 then
		local ang = math.atan2(lw.X, lw.Z)   -- where the wind blows to, from aft (0 = wind on the nose, ±pi = from astern)
		if abs(ang) > math.rad(165) then ang = (s.a >= 0 and 1 or -1) * abs(ang) end   -- dead downwind: stay on this side
		local k = clamp(trim, 0, 1)
		target = (ang >= 0 and 1 or -1) * math.min(abs(ang) * (1 - 0.5 * k), SAIL_MAX) + sin(os.clock() * 7 + s.seed) * math.rad(4) * (1 - k)
	end
	local fill = 0
	if set then
		fill = BoatPhysics.SailCatch(e.root.CFrame, e.root.Position, set) * clamp(w.Magnitude / 12, 0, 1)
		target = set + sin(os.clock() * 7 + s.seed) * math.rad(3) * (1 - fill) * clamp(w.Magnitude / 10, 0, 1)   -- an empty sail flutters
		trim = fill
	end
	dt = math.min(dt, 0.05)
	s.av += if set then ((target - s.a) * 60 - s.av * 13) * dt else ((target - s.a) * 9 - s.av * 4) * dt
	s.a += s.av * dt
	s.lift = (s.lift or 0) + (fill * (1 + 0.12 * sin(os.clock() * 1.7 + s.seed)) - (s.lift or 0)) * (1 - math.exp(-dt * 3))
	updateCloth(s, fill, if lw.X * math.cos(s.a) - lw.Z * sin(s.a) >= 0 then 1 else -1, w.Magnitude, dt)
	sailSound(e, fill, w.Magnitude, dt)
	s.m.Transform = CFrame.Angles(0, s.a, 0) * CFrame.Angles(-SAIL_LIFT * s.lift, 0, (s.a >= 0 and -1 or 1) * SAIL_LEAN * s.lift)
	-- the cloth cracks when it swings fast (a gybe) and luffs now and then while eased in a fresh wind
	local now = os.clock()
	if now >= (s.flapAt or 0) and (abs(s.av) > 1.6 or (trim < 0.3 and w.Magnitude > 9 and math.random() < dt * 0.25)) then
		s.flapAt = now + 1.2
		Sfx.Play("SailFlap", e.root, clamp(0.5 + abs(s.av) * 0.2, 0.5, 1.1))
	end
end

local function easeOutBack(t)
	local c1 = 1.25
	local c3 = c1 + 1
	return 1 + c3 * (t - 1) ^ 3 + c1 * (t - 1) ^ 2
end
local function animateSpawn(e)
	local boat = e.boat
	if e.spawnCF then
		local t = (now() - e.spawnT) / SPAWN_RISE_TIME
		if t >= 1 or not boat:GetAttribute("Spawning") then
			if e.root.Anchored then boat:PivotTo(e.spawnCF) end
			e.spawnCF = nil
			return false
		end
		t = math.max(t, 0)
		local k = easeOutBack(t)
		local tilt = (1 - t) ^ 2
		boat:PivotTo(e.spawnCF * CFrame.new(0, -5.5 * (1 - k), 0) * CFrame.Angles(math.rad(14) * tilt, 0, math.rad(-8) * tilt * sin(t * 9)))
		if not e.spawnSplash and t > 0.28 then
			e.spawnSplash = true
			if e.cfg.Length > BIG_HULL then hullSplash(e.cfg, e.spawnCF, 1, 70, true)
			else splashAt(e.spawnCF.Position, e.cfg.Length * 0.6, 26, true) end
		end
		return true
	end
	if boat:GetAttribute("Recalling") then
		if not e.recallCF then
			e.recallCF = boat:GetPivot()
			e.recallT = boat:GetAttribute("RecallT") or now()
			if e.cfg.Length > BIG_HULL then hullSplash(e.cfg, e.recallCF, 0.8, 50, true)
			else splashAt(e.recallCF.Position, e.cfg.Length * 0.5, 18, true) end
		end
		local t = clamp((now() - e.recallT) / RECALL_TIME, 0, 1)
		local k = t * t
		boat:PivotTo(e.recallCF * CFrame.new(0, -6 * k, 0) * CFrame.Angles(math.rad(-10) * k, 0, math.rad(6) * k))
		return true
	end
	return false
end

-- ================================================================ HUD: two small icon tiles at the right edge (anchor, lantern)
-- Bare icons in the bottom-right corner. Click / tap one or press its key (R, L). Bright = anchor down / lantern lit,
-- faded = up / out; the lantern shows its flame only while lit. Hovering an icon shows its name under it.
local UI = require(RS:WaitForChild("UITheme"))
local TILE, GAP = 46, 6
-- touch-only screens have the jump button in the bottom-right corner: the icons sit above it there
local HUD_Y = UI.TouchOnly() and -190 or -26   -- room under the icons for the hover caption
-- touch-only screens get a third tile (Unflip: F has no key there), so the panel is wider and hides further out
local HUD_TILES = UI.TouchOnly() and 3 or 2
local HUD_HIDE_X = UI.TouchOnly() and 300 or 240
local hud = {}
local driving
local sailTurn = {[-1] = false, [1] = false}   -- Q / E or their tiles held down
local function tween(o, t, props, style, dir)
	local tw = TweenService:Create(o, TweenInfo.new(t, style or Enum.EasingStyle.Quint, dir or Enum.EasingDirection.Out), props)
	tw:Play()
	return tw
end

-- icons drawn from frames in a 46 x 46 box (no glyphs: the serif fonts have no anchor and fall back to emoji)
local function ring(parent, x, y, d)
	local r = UI.New("Frame", parent, {BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(d, d)})
	UI.New("UICorner", r, {CornerRadius = UDim.new(0.5, 0)})
	return UI.Stroke(r, UI.Color.cream, 0, 2)
end
local function drawAnchor(box)
	local function ln(x1, y1, x2, y2) UI.Line(box, x1, y1, x2, y2, UI.Color.cream, 0, 2) end
	ring(box, 23, 10, 7)
	ln(16, 16, 30, 16)                          -- stock
	ln(23, 14, 23, 36)                          -- shank
	ln(23, 36, 17, 34); ln(17, 34, 13, 29)      -- arms
	ln(23, 36, 29, 34); ln(29, 34, 33, 29)
	ln(13, 29, 11, 32); ln(33, 29, 35, 32)      -- flukes
end
local function drawLantern(box)
	local P = UI.Color.cream
	ring(box, 23, 9, 8)                                                                                              -- handle
	UI.New("Frame", box, {BackgroundColor3 = P, Position = UDim2.fromOffset(16, 12), Size = UDim2.fromOffset(14, 3)})  -- cap
	local glass = UI.New("Frame", box, {BackgroundTransparency = 1, Position = UDim2.fromOffset(17, 16), Size = UDim2.fromOffset(12, 15)})
	UI.Stroke(glass, P, 0, 2)
	UI.New("Frame", box, {BackgroundColor3 = P, Position = UDim2.fromOffset(15, 32), Size = UDim2.fromOffset(16, 3)})  -- base
	return UI.New("Frame", box, {BackgroundColor3 = P, AnchorPoint = Vector2.new(0.5, 0.5),            -- flame
		Position = UDim2.fromOffset(23, 24), Size = UDim2.fromOffset(4, 7)})
end
local function drawUnflip(box)   -- a keel-up hull over a turn arrow
	local function ln(x1, y1, x2, y2) UI.Line(box, x1, y1, x2, y2, UI.Color.cream, 0, 2) end
	ln(10, 26, 36, 26); ln(10, 26, 15, 19); ln(15, 19, 31, 19); ln(31, 19, 36, 26)
	ln(14, 34, 32, 34); ln(32, 34, 28, 31); ln(32, 34, 28, 37)
end

local function makeHud()
	local g = UI.New("ScreenGui", nil, {Name = "BoatHUD", ResetOnSpawn = false})
	local f = UI.New("Frame", g, {Name = "Panel", BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, HUD_HIDE_X, 1, HUD_Y), Size = UDim2.fromOffset(TILE * HUD_TILES + GAP * (HUD_TILES - 1) + 4, TILE + 4), Visible = false})
	UI.New("UIListLayout", f, {SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, GAP), FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center, VerticalAlignment = Enum.VerticalAlignment.Center})
	local function tile(order, action, key, draw, hold)
		local b = UI.New("TextButton", f, {Name = action, AutoButtonColor = false, Text = "", BackgroundTransparency = 1,
			Size = UDim2.fromOffset(TILE, TILE), LayoutOrder = order})
		local extra = draw(b)
		local parts = {}   -- every drawn piece except the flame: faded together when the control is off
		for _, d in b:GetDescendants() do
			if d ~= extra and (d:IsA("UIStroke") or (d:IsA("Frame") and d.BackgroundTransparency < 1)) then table.insert(parts, d) end
		end
		local tip = UI.Label(b, action, 14, UI.Color.cream, UI.Font.Label, {Name = "Tip", Visible = false, AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, 0, 1, 1), Size = UDim2.fromOffset(120, 16), TextXAlignment = Enum.TextXAlignment.Right,
			TextStrokeColor3 = UI.Color.well, TextStrokeTransparency = 0.3})
		b.MouseEnter:Connect(function() tip.Visible = true end)
		b.MouseLeave:Connect(function() tip.Visible = false end)
		if hold then
			b.InputBegan:Connect(function(input)
				if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
					hold(true)
					input.Changed:Connect(function() if input.UserInputState == Enum.UserInputState.End then hold(false) end end)
				end
			end)
		else
			b.Activated:Connect(function() if driving then Action:FireServer(driving.boat, action) end end)
		end
		-- the hotbar's tile (2026-11-21, the user's brief: the boat GUI in the game's own style): a sunken face under the
		-- icon and its key in the corner
		local face = UI.New("Frame", b, {Name = "Face", ZIndex = 0, Size = UDim2.fromScale(1, 1), BackgroundColor3 = UI.Color.well,
			BackgroundTransparency = 0.45})
		UI.New("UICorner", face, {CornerRadius = UDim.new(0, 5)})
		UI.Hover(b)
		UI.Label(b, key, 14, UI.Color.soft, UI.Font.Label, {Name = "Key", Position = UDim2.fromOffset(5, 2), Size = UDim2.fromOffset(12, 14),
			Visible = not UI.TouchOnly()})   -- (no keys on a touch screen)
		return {parts = parts, extra = extra, button = b}
	end
	local function sailTile(order, name, key, icon, side)   -- hold to turn the sail; bright while it is full
		local t = tile(order, name, key, function(b)
			return WeatherIcons.New(b, icon, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.54), Size = UDim2.fromOffset(38, 38) })
		end, function(on) sailTurn[side] = on end)
		t.button.Visible = false
		return t
	end
	hud.sailQ = sailTile(-1, "Sail left", "Q", "q", -1)
	hud.sailE = sailTile(0, "Sail right", "E", "e", 1)
	hud.anchor = tile(1, "Anchor", "R", drawAnchor)
	hud.lantern = tile(2, "Lantern", "L", drawLantern)
	if HUD_TILES == 3 then hud.unflip = tile(3, "Unflip", "F", drawUnflip) end
	hud.panel = f
	g.Parent = player:WaitForChild("PlayerGui")
end
makeHud()

local function showHud(v)
	local f = hud.panel
	if v then
		f.Visible = true
		f.Position = UDim2.new(1, HUD_HIDE_X, 1, HUD_Y)
		tween(f, 0.5, {Position = UDim2.new(1, -14, 1, HUD_Y)})
	else
		local tw = tween(f, 0.3, {Position = UDim2.new(1, HUD_HIDE_X, 1, HUD_Y)}, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
		tw.Completed:Connect(function(st) if st == Enum.PlaybackState.Completed then f.Visible = false end end)
	end
end

local baseFov
local DEFAULT_FOV = cam.FieldOfView   -- zapamatovaný základ; nebereme ho za jízdy (jinak se při rychlém nasednutí/sesednutí FOV "ujíždí")
local fovTween

local function onAction(name, state)
	if state ~= Enum.UserInputState.Begin or not driving then return Enum.ContextActionResult.Pass end
	if name == "BoatAnchor" then Action:FireServer(driving.boat, "Anchor")
	elseif name == "BoatLantern" then Action:FireServer(driving.boat, "Lantern")
	elseif name == "BoatUnflip" then Action:FireServer(driving.boat, "Unflip") end
	return Enum.ContextActionResult.Sink
end

local SAIL_KEYS = {[Enum.KeyCode.Q] = -1, [Enum.KeyCode.DPadLeft] = -1, [Enum.KeyCode.E] = 1, [Enum.KeyCode.DPadRight] = 1}
local SAIL_RATE = math.rad(55)   -- a second
local function onSail(_, state, input)
	local side = SAIL_KEYS[input.KeyCode]
	if side then sailTurn[side] = state == Enum.UserInputState.Begin end
	return Enum.ContextActionResult.Sink
end

local function startDriving(e)
	driving = e
	e.sim.thr, e.sim.str, e.sim.ph = 0, 0, e.ph
	if fovTween then fovTween:Cancel() fovTween = nil end
	baseFov = DEFAULT_FOV
	-- no CAS touch buttons: the HUD tiles are the touch controls
	CAS:BindAction("BoatAnchor", onAction, false, Enum.KeyCode.R, Enum.KeyCode.ButtonX)
	CAS:BindAction("BoatLantern", onAction, false, Enum.KeyCode.L, Enum.KeyCode.ButtonY)
	CAS:BindAction("BoatUnflip", onAction, false, Enum.KeyCode.F)
	local sails = e.sail ~= nil and e.cfg.SailBonus ~= nil
	if sails then
		e.sim.sail = clamp(e.sail.a, -SAIL_MAX, SAIL_MAX)
		CAS:BindAction("BoatSail", onSail, false, Enum.KeyCode.Q, Enum.KeyCode.E, Enum.KeyCode.DPadLeft, Enum.KeyCode.DPadRight)
	end
	hud.sailQ.button.Visible, hud.sailE.button.Visible = sails, sails
	local n = HUD_TILES + (sails and 2 or 0)
	hud.panel.Size = UDim2.fromOffset(TILE * n + GAP * (n - 1) + 4, TILE + 4)
	showHud(true)
end

local function stopDriving()
	if driving then
		driving.sim:Stop()
		State:FireServer(driving.boat, 0, 0, driving.sim.ph)
	end
	driving = nil
	CAS:UnbindAction("BoatAnchor")
	CAS:UnbindAction("BoatLantern")
	CAS:UnbindAction("BoatUnflip")
	CAS:UnbindAction("BoatSail")
	sailTurn[-1], sailTurn[1] = false, false
	if baseFov then fovTween = tween(cam, 0.6, {FieldOfView = baseFov}, Enum.EasingStyle.Sine) end
	baseFov = nil
	showHud(false)
end

local function styleTile(t, on)
	if t.on == on then return end
	t.on = on
	for _, d in t.parts do
		if d:IsA("UIStroke") then d.Transparency = on and 0 or 0.6 else d.BackgroundTransparency = on and 0 or 0.6 end
	end
end
local function updateHud(e)
	styleTile(hud.anchor, e.boat:GetAttribute("Anchored") == true)
	local lit = e.boat:GetAttribute("LanternOn") == true
	styleTile(hud.lantern, lit)
	hud.lantern.extra.BackgroundTransparency = lit and 0 or 1   -- flame only while lit
	-- bright only while capsized (the server's own Unflip threshold), faded otherwise: no layout jump
	if e.sail then
		local dim = 0.55 * (1 - clamp((e.sail.lift or 0) / 0.8, 0, 1))
		hud.sailQ.extra.ImageTransparency, hud.sailE.extra.ImageTransparency = dim, dim
	end
	if hud.unflip then styleTile(hud.unflip, e.root.CFrame.UpVector.Y < 0.5) end
end

-- ================================================================ driver physics (before the simulation)
local leaving, leaveT = nil, 0   -- the boat we just left: ours to float until the server has taken it over
RunService.PreSimulation:Connect(function(dt)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	-- anti-lift for our own character, every step (the server's copy lags): the deck turns solid the moment we clear it
	if char then SwimmerGroup.Step(char, dt) end
	local mine
	if hum and hum.SeatPart then
		for _, e in entries do
			if e.seat == hum.SeatPart and e.boat:GetAttribute("Driver") == player.UserId then mine = e break end
		end
	end
	if mine ~= driving then
		if driving then
			leaving, leaveT = driving, 2
			stopDriving()
		end
		if mine then
			if mine == leaving then leaving = nil end
			startDriving(mine)
		end
	end
	if leaving then
		leaveT -= dt
		if leaveT > 0 and leaving.root.Parent and leaving.root.ReceiveAge == 0 then   -- 0 = still simulated here
			leaving.sim:Step(dt, 0, 0)
		else
			leaving.sim:Stop()
			leaving = nil
		end
	end
	if driving and not driving.root.Anchored then
		local s = driving.seat
		local turn = (sailTurn[1] and 1 or 0) - (sailTurn[-1] and 1 or 0)
		driving.sim.sail = clamp(driving.sim.sail + turn * SAIL_RATE * dt, -SAIL_MAX, SAIL_MAX)
		driving.sim:Step(dt, s.ThrottleFloat, s.SteerFloat)
		-- share the rowing state so every player sees the same oars and splashes
		driving.stateT -= dt
		if driving.stateT <= 0 then
			driving.stateT = STATE_RATE
			State:FireServer(driving.boat, driving.sim.thr, driving.sim.str, driving.sim.ph, driving.sim.sail)
		end
	end
end)

-- ================================================================ rower pose (R6, every client poses every rower)
-- Hands on the oar grips, the torso rocking about the hips so the rigid R6 arms just reach them (forward at the catch,
-- back at the finish); the legs are turned back so they stay planted. Written in PreSimulation (R6Pose).
local ARM = 1.55              -- shoulder -> hand on R6 (1.58), a hair short so the fist closes round the handle
-- back to -32 (was -22): at the finish the keyed stroke brings the handles into the lap, and a rigid R6 arm only reaches
-- them leaning back like a real rower (at -22 the lean pinned and the hands hung 0.3-0.5 studs off the grips)
local LEAN_MIN, LEAN_MAX = math.rad(-32), math.rad(34)
local function poseRower(e, char, dt)
	local hrp, torso = char:FindFirstChild("HumanoidRootPart"), char:FindFirstChild("Torso")
	local rj = hrp and hrp:FindFirstChild("RootJoint")
	if not (torso and rj and e.oars.port and e.oars.star) then return end
	local rootCF = hrp.CFrame
	local sides = {}
	for _, s in {{e.oars.port, "Left", -1}, {e.oars.star, "Right", 1}} do
		local o = s[1]
		local grip = o.m.Part1 and o.m.Part1:FindFirstChild("Grip")
		local sh = torso:FindFirstChild(s[2] .. " Shoulder")
		if not (grip and sh) then return end
		-- the oar's frame from its motor (this frame's Transform; the part itself moves only after the step)
		local oarCF = o.m.Part0.CFrame * o.m.C0 * o.m.Transform * o.m.C1:Inverse()
		local g = oarCF * grip.CFrame.Position
		sides[#sides + 1] = {sh = sh, arm = char:FindFirstChild(s[2] .. " Arm"), at = g, local_ = rootCF:PointToObjectSpace(g), x = s[3]}
	end
	-- lean (forward +) that puts both shoulders an arm's length from their grips (ternary search, the error is unimodal)
	local function err(th)
		local c, sn, sum = cos(th), sin(th), 0
		for _, s in sides do sum += abs((Vector3.new(s.x, -1 + 1.5 * c, -1.5 * sn) - s.local_).Magnitude - ARM) end
		return sum
	end
	local lo, hi = LEAN_MIN, LEAN_MAX
	for _ = 1, 14 do
		local m1, m2 = lo + (hi - lo) / 3, hi - (hi - lo) / 3
		if err(m1) < err(m2) then hi = m2 else lo = m1 end
	end
	e.lean = (e.lean or 0) + ((lo + hi) / 2 - (e.lean or 0)) * (1 - math.exp(-18 * dt))
	e.poseW = math.min((e.poseW or 0) + dt * 4, 1)
	local w = e.poseW

	-- secondary motion (2026-11-24: every animation as dynamic as the boat bell). The lean above is solved so the hands
	-- stay on the grips; these ride on top, each on its own spring so they arrive after the stroke:
	--  * the torso twists toward the oar that pulls harder while steering, and sways a little when idle (breathing);
	--  * the head lags the lean (stays more level than the back), dips into each catch with the effort and comes up
	--    through the drive; idle, it looks round slowly.
	local effort = clamp(((e.ampP or 0) + (e.ampS or 0)) / 2, 0, 1)
	local idle = 1 - effort
	local t = os.clock()
	local steer = clamp(((e.eP or 0) - (e.eS or 0)) * 0.6, -1, 1)
	local ph = e.ph or 0
	local catchNod = effort * (K(ph, { { 0, 0.4 }, { 0.06, 1 }, { 0.3, 0.1 }, { 0.5, -0.3 }, { 0.85, 0 }, { 1, 0.4 } }))
	local function spring(key, target, k, d)
		local x, v = e[key] or 0, e[key .. "V"] or 0
		v += ((target - x) * k - v * d) * dt
		x += v * dt
		e[key], e[key .. "V"] = x, v
		return x
	end
	local twist = spring("twistS", steer * D(8) + idle * D(4) * sin(t * 0.37), 70, 10)
	local roll = spring("rollS", idle * D(2.2) * sin(t * 0.9 + 1.3), 60, 9)
	local headPitch = spring("headP", e.lean * 0.55 - D(7) * catchNod + idle * D(3) * sin(t * 0.6), 110, 11)   -- + = chin up
	local headYaw = spring("headY", -steer * D(10) + idle * D(28) * sin(t * 0.23) * smooth(clamp(sin(t * 0.11) * 3, 0, 1)), 50, 9)

	local torsoOld = rootCF * rj.C0 * rj.Transform * rj.C1:Inverse()
	local hips = rootCF.Position - rootCF.UpVector
	local sway = rootCF.Rotation * CFrame.Angles(-e.lean * w, twist * w, roll * w) * rootCF.Rotation:Inverse()
	local torsoCF = CFrame.new(hips) * sway * CFrame.new(-hips) * torsoOld
	rj.Transform = (rootCF * rj.C0):Inverse() * torsoCF * rj.C1
	-- legs: seated (thighs forward along the bench) in the root's frame, so the lean never lifts them. Set here, not
	-- kept from the sit animation: in PreSimulation the Animator has reset the joints, so "keep" meant straight legs
	-- hanging under the bench (the rower looked like it hovered).
	local seated = rootCF.Rotation * CFrame.Angles(math.rad(88), 0, 0) * rootCF.Rotation:Inverse()
	for _, n in {"Left Hip", "Right Hip"} do
		local hip = torso:FindFirstChild(n)
		if hip then
			local pivot = (torsoOld * hip.C0).Position
			local leg = CFrame.new(pivot) * seated * CFrame.new(-pivot) * torsoOld * hip.C0 * hip.C1:Inverse()
			hip.Transform = (torsoCF * hip.C0):Inverse() * leg * hip.C1
		end
	end
	for _, s in sides do
		R6Pose.aimArm(torsoCF, s.sh, s.at, w, R6Pose.handOffset(s.arm, s.sh, s.x < 0 and "LeftGripAttachment" or "RightGripAttachment"))
	end
	-- head (Transform sits in the neck's C0 frame: a torso-space turn conjugated by it)
	local neck = torso:FindFirstChild("Neck")
	if neck and neck:IsA("Motor6D") then
		local c = neck.C0.Rotation
		local want = c:Inverse() * CFrame.Angles(headPitch, headYaw, 0) * c
		neck.Transform = CFrame.identity:Lerp(want, w)
	end
end

-- ================================================================ helm pose (motor boats, R6, every client poses every driver)
-- Seated like the rower; the right hand rides the tiller / wheel grip (HelmGrip_R, on the steering part, so it follows
-- the helm as it swings), the left rests on the thigh, or on a wheel takes HelmGrip_L (both hands turn with it). The body is a passenger of the boat, each part on its own spring
-- so it arrives late: thrown back when the boat surges and forward when it slows, leaning into turns, the head looking
-- into the turn first (anticipation) and staying more level than the back; at rest it breathes and looks round. The
-- sideways lean toward the grip is solved each frame so the rigid R6 arm just reaches it, like the rower's lean.
local HELM_REACH_MIN, HELM_REACH_MAX = math.rad(-34), math.rad(30)   -- roll toward the grip (- = to the right)
local HELM_PITCH_MIN, HELM_PITCH_MAX = math.rad(-12), math.rad(34)   -- and forward (+) / back
local function poseHelm(e, char, dt)
	local hrp, torso = char:FindFirstChild("HumanoidRootPart"), char:FindFirstChild("Torso")
	local rj = hrp and hrp:FindFirstChild("RootJoint")
	local grip, helmM = e.helmGrip, e.helmMotor
	local shR, shL = torso and torso:FindFirstChild("Right Shoulder"), torso and torso:FindFirstChild("Left Shoulder")
	if not (rj and grip and helmM and shR and shL) then return end
	dt = math.max(dt, 1 / 240)
	local rootCF = hrp.CFrame
	-- the grips from this frame's helm Transform (the part itself only moves after the step)
	local helmCF = helmM.Part0.CFrame * helmM.C0 * helmM.Transform * helmM.C1:Inverse()
	local g = helmCF * grip.CFrame.Position
	local gl = rootCF:PointToObjectSpace(g)
	local gL = e.helmGripL and helmCF * e.helmGripL.CFrame.Position
	local gll = gL and rootCF:PointToObjectSpace(gL)

	local function spring(key, target, k, d)
		local x, v = e[key] or 0, e[key .. "V"] or 0
		v += ((target - x) * k - v * d) * dt
		x += v * dt
		e[key], e[key .. "V"] = x, v
		return x
	end
	-- what the boat does to the body: surge (smoothed fore-aft acceleration), turn (yaw rate x speed), heave
	local bcf = e.root.CFrame
	local fwd = -bcf:VectorToObjectSpace(e.root.AssemblyLinearVelocity).Z
	local acc = (fwd - (e.helmF or fwd)) / dt
	e.helmF = fwd
	e.helmAcc = (e.helmAcc or 0) + (clamp(acc, -40, 40) - (e.helmAcc or 0)) * (1 - math.exp(-6 * dt))
	local yawRate = bcf:VectorToObjectSpace(e.root.AssemblyAngularVelocity).Y
	local under = clamp(abs(fwd) / 10, 0, 1)
	local idle = 1 - clamp(abs(e.thr or 0) * 2, 0, 1)
	local t = os.clock()
	local str = e.str or 0
	local pitch = spring("hPitch", D(7) * under - clamp(e.helmAcc * D(0.55), D(-8), D(12)) + idle * D(1.5) * sin(t * 0.8), 60, 7)
	local roll = spring("hRoll", clamp(yawRate * fwd * 0.012, -D(10), D(10)), 45, 7)   -- into the turn (+ = to the left)
	local twist = spring("hTwist", -str * D(9) + idle * D(5) * sin(t * 0.31), 55, 9)
	local headYaw = spring("hHeadY", -str * D(22) + idle * D(30) * sin(t * 0.21) * smooth(clamp(sin(t * 0.09) * 3, 0, 1)), 90, 11)
	local headPitch = spring("hHeadP", -pitch * 0.6 + D(3) * under, 110, 12)

	-- reach: the extra lean (sideways r, forward p) that puts the right shoulder an arm's length from the grip, the
	-- smallest that does (a grid, refined twice). At full lock toward the driver the tiller comes across the lap and low,
	-- and a sideways lean alone left the hand 0.66 studs short.
	local hips = Vector3.new(0, -1, 0)
	local shoulder = shR.C0.Position + Vector3.new(0, 1, 0)   -- from the hips
	local shoulderL = shL.C0.Position + Vector3.new(0, 1, 0)
	local function err(r, p)
		local rot = CFrame.Angles(-(pitch + p), twist, roll + r)
		local x = abs((hips + rot * shoulder - gl).Magnitude - ARM)
		if gll then x += abs((hips + rot * shoulderL - gll).Magnitude - ARM) end   -- a wheel: both arms must reach
		return x + 0.08 * (abs(r) + abs(p))
	end
	local bestR, bestP, bestE = 0, 0, math.huge
	local cR, cP, sR, sP = (HELM_REACH_MIN + HELM_REACH_MAX) / 2, D(7), (HELM_REACH_MAX - HELM_REACH_MIN) / 8, D(6)
	for _ = 1, 3 do
		for i = -4, 4 do
			for j = -3, 3 do
				local r, p = clamp(cR + i * sR, HELM_REACH_MIN, HELM_REACH_MAX), clamp(cP + j * sP, HELM_PITCH_MIN, HELM_PITCH_MAX)
				local x = err(r, p)
				if x < bestE then bestR, bestP, bestE = r, p, x end
			end
		end
		cR, cP, sR, sP = bestR, bestP, sR / 3, sP / 3
	end
	local k = 1 - math.exp(-16 * dt)
	e.hReach = (e.hReach or 0) + (bestR - (e.hReach or 0)) * k
	e.hReachP = (e.hReachP or 0) + (bestP - (e.hReachP or 0)) * k
	e.poseW = math.min((e.poseW or 0) + dt * 4, 1)
	local w = e.poseW

	local torsoOld = rootCF * rj.C0 * rj.Transform * rj.C1:Inverse()
	local hipsW = rootCF.Position - rootCF.UpVector
	local sway = rootCF.Rotation * CFrame.Angles(-(pitch + e.hReachP) * w, twist * w, (roll + e.hReach) * w) * rootCF.Rotation:Inverse()
	local torsoCF = CFrame.new(hipsW) * sway * CFrame.new(-hipsW) * torsoOld
	rj.Transform = (rootCF * rj.C0):Inverse() * torsoCF * rj.C1
	local seated = rootCF.Rotation * CFrame.Angles(math.rad(88), 0, 0) * rootCF.Rotation:Inverse()
	for _, n in {"Left Hip", "Right Hip"} do
		local hip = torso:FindFirstChild(n)
		if hip then
			local pivot = (torsoOld * hip.C0).Position
			local leg = CFrame.new(pivot) * seated * CFrame.new(-pivot) * torsoOld * hip.C0 * hip.C1:Inverse()
			hip.Transform = (torsoCF * hip.C0):Inverse() * leg * hip.C1
		end
	end
	R6Pose.aimArm(torsoCF, shR, g, w, R6Pose.handOffset(char:FindFirstChild("Right Arm"), shR, "RightGripAttachment"))
	-- left hand on the thigh, a little above the knee; bumps lift it off and it settles back
	local vy = e.root.AssemblyLinearVelocity.Y
	e.hBumpV = (e.hBumpV or 0) - clamp(vy - (e.helmVY or vy), -4, 4) * 0.5   -- the hull drops away: the hand floats up
	e.helmVY = vy
	local bump = clamp(spring("hBump", 0, 140, 9), -0.15, 0.3)
	local thigh = rootCF * Vector3.new(-0.5, -0.4 + bump, -1.1)
	R6Pose.aimArm(torsoCF, shL, gL or thigh, w, R6Pose.handOffset(char:FindFirstChild("Left Arm"), shL, "LeftGripAttachment"))
	local neck = torso:FindFirstChild("Neck")
	if neck and neck:IsA("Motor6D") then
		local c = neck.C0.Rotation
		local want = c:Inverse() * CFrame.Angles(headPitch, headYaw, -(roll + e.hReach) * 0.6) * c
		neck.Transform = CFrame.identity:Lerp(want, w)
	end
end

RunService.PreSimulation:Connect(function(dt)
	for boat, e in entries do
		local id = boat:GetAttribute("Driver") or 0
		local plr = id ~= 0 and Players:GetPlayerByUserId(id)
		local char = plr and plr.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if hum and hum.SeatPart == e.seat and e.seat then
			local ok, err = pcall(e.cfg.Drive == "Motor" and poseHelm or poseRower, e, char, dt)
			if not ok then warn("[BoatClient] rower: " .. tostring(err)) end
		else
			e.poseW = 0
		end
	end
end)

-- ================================================================ visuals for every boat
local hudT = 0
RunService.RenderStepped:Connect(function(dt)
	-- quantised so the beams are only touched when the light really changes
	local sun = SkyState.SunFactor(Lighting.ClockTime)
	wakeBrightness = math.floor((WAKE_NIGHT + (WAKE_DAY - WAKE_NIGHT) * sun) * 20 + 0.5) / 20
	dt = math.min(dt, 0.1)
	local cp = cam.CFrame.Position
	for boat, e in entries do
		local root = e.root
		if not boat.Parent or not root.Parent then
			removeBoat(boat)
			continue
		end
		-- sedadlo řidiče smí použít jen majitel; nápis (Row / Sit) se ukáže při najetí myší na lavici
		if not e.zonesHooked then
			e.seat = e.seat or boat:FindFirstChildWhichIsA("VehicleSeat", true)
			local n = 0
			local children = boat:GetChildren()
			for _, z in children do
				if z.Name == "ClickZone" and z:FindFirstChildOfClass("ClickDetector") and z:FindFirstChild("SeatHint") then
					n += 1
				end
			end
			e.zonesHooked = e.seat ~= nil and n >= 1 + #e.cfg.PassengerSeats
			for _, z in e.zonesHooked and children or {} do
				local cd = z.Name == "ClickZone" and z:FindFirstChildOfClass("ClickDetector")
				local hint = z:FindFirstChild("SeatHint")
				if cd and hint then
					local isRower = (z.Position - e.seat.Position).Magnitude < 2
					cd.MouseHoverEnter:Connect(function()
						if isRower and boat:GetAttribute("Owner") ~= player.UserId then return end
						hint.Enabled = true
					end)
					cd.MouseHoverLeave:Connect(function() hint.Enabled = false end)
				end
			end
		end

		local animating = animateSpawn(e)
		local pos = root.Position
		-- taken across the map by the edge fog (VoidServer): the wake must not stretch from one side to the other
		if e.lastPos and (pos - e.lastPos).Magnitude > 400 then
			for _, r in e.ribbons do hideRibbon(r) end
			e.anchorPos = nil
		end
		e.lastPos = pos
		local camDist = (pos - cp).Magnitude
		-- effects depend on how close the PLAYER is to the boat, not on the camera (zooming out must not switch them off)
		local charRoot = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
		local dist = charRoot and math.min(camDist, (pos - charRoot.Position).Magnitude) or camDist
		local sizeK = distScale(camDist)
		local cf = root.CFrame
		local cfg = e.cfg

		-- water mask: keep the sea below the floorboards while the hull is at the surface
		local floorC = cf:PointToWorldSpace(Vector3.new(0, cfg.FloorY, 0))
		local atSurface = floorC.Y > BoatPhysics.WaterHeight(floorC.X, floorC.Z) - 1.2
		if dist < MASK_DIST and atSurface then
			local m = e.mask
			m.cf, m.inv, m.x, m.z = cf, cf:Inverse(), pos.X, pos.Z
			m.r2 = (cfg.Length / 2 + WaterMask.MARGIN + 1) ^ 2
			if not e.masked then table.insert(WaterMask.list, m); e.masked = true end
		elseif e.masked then
			local i = table.find(WaterMask.list, e.mask)
			if i then table.remove(WaterMask.list, i) end
			e.masked = false
		end

		if dist > FX_DIST then
			for _, r in e.ribbons do hideRibbon(r) end
			BoatFeel.Hide(e)
			continue
		end
		for _, o in e.oars do scaleDroplets(o.splashPE, sizeK) end

		-- rowing state: the driver uses its own physics, everyone else follows the replicated attributes
		local eP, eS, ph
		local motor = cfg.Drive == "Motor"
		local rowing = (boat:GetAttribute("Driver") or 0) ~= 0
		if driving == e then
			eP, eS, ph = e.sim.eP, e.sim.eS, e.sim.ph
			e.ph = ph
			if motor then e.thr, e.str = e.sim.thr, e.sim.str end
		else
			local thr = rowing and (boat:GetAttribute("RowThr") or 0) or 0
			local str = rowing and (boat:GetAttribute("RowStr") or 0) or 0
			e.thr += (thr - e.thr) * math.min(dt * 6, 1)
			e.str += (str - e.str) * math.min(dt * 6, 1)
			eP, eS = BoatPhysics.OarEfforts(e.thr, e.str)
		end
		if motor then
			eP, eS, ph = 0, 0, 0
		elseif driving ~= e then
			e.ph = BoatPhysics.AdvancePhase(e.ph, dt, eP, eS, cfg.StrokeRate)
			-- pull towards the driver's phase (extrapolated from the last update)
			local rp, rt = boat:GetAttribute("RowPh"), boat:GetAttribute("RowT")
			if rp and rt and rowing then
				local target = BoatPhysics.AdvancePhase(rp, math.min(now() - rt, 0.5), eP, eS, cfg.StrokeRate)
				local d = (target - e.ph + 0.5) % 1 - 0.5
				e.ph = (e.ph + d * math.min(dt * 4, 1)) % 1
			end
			ph = e.ph
		end
		e.eP, e.eS = eP, eS   -- the rower's pose reads them (steering twist, effort)
		e.ampP += ((abs(eP) > 0.05 and 1 or 0) - e.ampP) * math.min(dt * 2.2, 1)
		e.ampS += ((abs(eS) > 0.05 and 1 or 0) - e.ampS) * math.min(dt * 2.2, 1)
		animateOar(e, e.oars.port, ph, eP, e.ampP)
		animateOar(e, e.oars.star, ph, eS, e.ampS)

		updateAnchor(e, dt)
		updateLantern(e, dt)
		updateSail(e, dt, driving == e and e.sim.thr or e.thr, if driving == e then e.sim.sail elseif rowing then boat:GetAttribute("Sail") else nil)
		if motor then animateMotor(e, dt, driving == e) end
		-- hull wash (foley_v1, 2026-12-07): water running along the hull, louder and a little brighter with speed,
		-- stopped at rest; the roll-off keeps far boats quiet
		local hv = e.root.AssemblyLinearVelocity
		local hk = clamp((Vector3.new(hv.X, 0, hv.Z).Magnitude - 1.5) / 14, 0, 1)
		local wash = e.wash
		if not wash then
			wash = Sfx.Loop(Sfx.HULL_WASH, e.root)
			wash.Looped = true
			wash.RollOffMode, wash.RollOffMinDistance, wash.RollOffMaxDistance = Enum.RollOffMode.InverseTapered, 10, 90
			e.wash = wash
		end
		wash.Volume += (0.55 * hk - wash.Volume) * math.min(dt * 3, 1)
		wash.PlaybackSpeed = 0.85 + 0.3 * hk
		if wash.Volume > 0.004 then
			if not wash.IsPlaying then wash:Play() end
		elseif wash.IsPlaying and hk == 0 then
			wash:Stop()
		end
		-- hull slap (more often when moving or in rough water) and the rigging's creak (S4)
		local clk = os.clock()
		local camAt = workspace.CurrentCamera and workspace.CurrentCamera.CFrame.Position or e.root.Position
		if (e.root.Position - camAt).Magnitude > 90 then
			e.slapAt, e.ropeAt = math.max(e.slapAt or 0, clk + 1), math.max(e.ropeAt or 0, clk + 1)   -- out of earshot
		elseif clk >= (e.glowAt or 0) then   -- V7: a moving hull stirs the night plankton at its bow
			e.glowAt = clk + 0.18
			local vel = e.root.AssemblyLinearVelocity
			local sp = Vector3.new(vel.X, 0, vel.Z).Magnitude
			if sp > 2.5 then
				Splash.Plankton(e.root.Position + e.root.CFrame.LookVector * (e.root.Size.Z * 0.45), math.min(10, 2 + sp * 0.4))
			elseif sp < 1 and clk >= (e.driftAt or 0) and not animating then   -- V5: a drifting hull sends a slow ring out
				if e.cfg.Length > BIG_HULL then   -- a long hull: small rings lapping off its sides (see hullSplash)
					e.driftAt = clk + 1 + math.random() * 1.2
					for _ = 1, 2 do
						local lz = (math.random() - 0.5) * e.cfg.Length * 0.8
						Splash.Ring(hullPoint(e.cfg, e.root.CFrame, lz, math.random() < 0.5 and -1 or 1, 1.2), 1.5, 6 + math.random() * 3, 2.4, 0.28)
					end
				else
					e.driftAt = clk + 3.5 + math.random() * 2.5
					Splash.Ring(e.root.Position, e.cfg.Length * 1.1, e.cfg.Length * 2.1, 2.6, 0.32)   -- (starts clear of the hull)
				end
			end
		end
		if clk >= (e.slapAt or 0) then
			local wth = Ocean.GetWeather()
			local rough = clamp((wth.WaveScale - 1) + wth.Swell * 0.7, 0, 1)
			local busy = math.max(rough, hk)   -- a calm hull at rest only laps now and then
			e.slapAt = clk + (6 + math.random() * 8) * (1 - 0.65 * busy)
			Sfx.Play("HullSlap", e.root, 0.45 + 0.6 * busy)
		end
		if clk >= (e.ropeAt or 0) then
			e.ropeAt = clk + 7 + math.random() * 9
			if e.sail or e.boat:GetAttribute("Anchored") then Sfx.Play("RopeCreak", e.root, 0.7) end
		end

		if animating then
			for _, r in e.ribbons do hideRibbon(r) end
			continue
		end

		BoatFeel.Step(e, dt, dist, driving == e)
		local v = root.AssemblyLinearVelocity
		local lv = cf:VectorToObjectSpace(v)
		local fwd = -lv.Z
		local spd = abs(fwd)
		local water = surfaceY(pos.X, pos.Z)
		local height = pos.Y - water
		local inWater = height < 2.5
		-- wave jump: while airborne remember the fastest fall, on touchdown splash in proportion to it
		local airNow = height > cfg.AirClear
		if airNow then
			e.peakFall = math.min(e.peakFall, v.Y)
		elseif e.peakFall < -5 then
			local impact = -e.peakFall
			e.peakFall = 0
			if cfg.Length > BIG_HULL then hullSplash(cfg, cf, clamp(impact / 18, 0.3, 1), math.floor(clamp(impact * 2, 10, 60)), impact > 12)
			else splashAt(Vector3.new(pos.X, water, pos.Z), cfg.Length * 0.5 * clamp(impact / 18, 0.3, 1), math.floor(clamp(impact * 2, 10, 60)), impact > 12) end
			-- the landing crown: particle VFX, no mesh (the user, 2026-12-06: "use vfx make it simple")
			Splash.Slam(Vector3.new(pos.X, water, pos.Z), clamp(impact / 10, 0.8, 2.6))
		else
			e.peakFall = 0
		end

		-- wake: two thin foam lines start where the stem meets the water, run along the hull at the waterline and peel
		-- off into a V behind the boat (Kelvin angle); hullPush keeps them out from under the floorboards
		do
			local emit = inWater and not airNow and fwd > 1.5
			local flat = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z)
			flat = flat.Magnitude > 0.05 and flat.Unit or Vector3.zAxis
			local right = Vector3.new(-flat.Z, 0, flat.X)
			local k = clamp(spd / WAKE_FULL_SPEED, 0, 1)
			local alpha = WAKE_ALPHA + (WAKE_ALPHA_FAST - WAKE_ALPHA) * k
			-- both arms start at one point just ahead of where the stem meets the water
			local h = cf:PointToWorldSpace(Vector3.new(0, 0, cfg.Length * (0.5 - cfg.WaterBow) - 0.3))
			for sgn, r in {[-1] = e.ribbons.port, [1] = e.ribbons.star} do
				local s = cf:PointToWorldSpace(Vector3.new(sgn * 0.3, 0, cfg.Length * (0.5 - cfg.WaterBow) + WAKE_SHOULDER))
				local along = (flat - right * (sgn * WAKE_ENTRY)).Unit   -- the hull's own direction at the shoulder
				local drift = right * sgn * (WAKE_SPREAD + spd * 0.35)
				stepRibbon(r, dt, emit, h.X, h.Z, 0.7 + spd * 0.04, alpha, drift.X, drift.Z, 0.3 + spd * 0.04, e.hullPush[sgn], -right.X * sgn, -right.Z * sgn, s.X, s.Z, along.X, along.Z)
			end
		end

		-- lantern flicker (each light from its own brightness, attribute Lit); out in the edge fog the flame gutters
		-- before its reach ends (VoidZone)
		if boat:GetAttribute("LanternOn") then
			local lp = e.lanternLight or boat:FindFirstChild("LanternLight", true)
			e.lanternLight = lp
			local glow = lp and lp:FindFirstChild("Glow")
			if glow then
				local t = os.clock()
				local owner = boat:GetAttribute("Owner") or 0
				local lit = 1 + 0.17 * math.noise(t * 3.1, owner) + 0.07 * sin(t * 17)
				local out = VoidZone.GutterK(VoidZone.Depth(e.root.Position.X, e.root.Position.Z), VoidZone.BoatReach(boat))
				if out > 0 or e.guttering then
					e.guttering = out > 0
					lit *= 1 - out * (0.65 + 0.5 * math.noise(t * 7, owner + 9))
					local flame = boat:FindFirstChild("Lantern_Flame", true)
					if flame then flame.Transparency = math.clamp(1 - lit, 0, 0.6) * out end
					for _, l in lp:GetChildren() do
						if l:IsA("Light") then l.Brightness = (l:GetAttribute("Lit") or l.Brightness) * lit end
					end
				else
					glow.Brightness = (glow:GetAttribute("Lit") or 1.2) * lit
				end
			end
		end
	end
	updateFx(dt)

	if driving then
		-- running with the wind: the camera opens up a touch (tiny for a boat without a sail)
		local e = driving
		local align = math.max(e.sim.windAlign or 0, 0)
		local speedK = clamp(abs(e.sim.speed) / 12, 0, 1)
		local target = (baseFov or 70) + (e.cfg.FovBoost or 0) * align * (e.sim.windStrength or 0) * speedK
		cam.FieldOfView += (target - cam.FieldOfView) * math.min(dt * 1.5, 1)
		hudT -= dt
		if hudT <= 0 then hudT = 0.12; updateHud(e) end
	end
end)
