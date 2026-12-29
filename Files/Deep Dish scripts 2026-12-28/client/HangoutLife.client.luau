--!strict
-- HangoutLife: the little life round the hangout spots (2026-11-21, the user's brief: "string lights, bobbing buoys,
-- seagulls / butterflies ... so the world feels alive and welcoming"). Client only, decor, no remotes.
--  * night lights (PointLights with attribute NightLight) come on at dusk and go out at dawn (the string lights that
--    used it were removed 2026-11-21: they blocked the view)
--  * buoys (models with attribute Bob) ride the real waves (OceanCore), tilting with the surface
--  * gulls circle each Fisch island by day in fair weather; butterflies flutter round the fires and the picnic blankets
--    Gulls (2026-11-21, the user: "make these sea pigeons animated ... so they cannot fly trough wall"): head, beak,
--    tail and two-part wings whose tips trail the stroke, flapping and gliding, banked into the turn; each flies over a
--    height profile of its circle raycast against the islands (14 studs over whatever is below, climbing ahead of it).
-- Birds and butterflies move by the server clock, so every player sees the same one in the same place. Low-poly boxes,
-- flat colours, no collision, no shadows; only what is near the camera moves. The place streams: lights, buoys and
-- the butterflies' spots are tracked as their models stream in and out (HangoutBuilder makes them Atomic).
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local Ocean = require(RS:WaitForChild("OceanCore")) :: any
local weather = RS:WaitForChild("Weather")
local props = workspace:WaitForChild("HangoutProps")
local camera = workspace.CurrentCamera
local C = Color3.fromRGB

local FAIR = { Sunny = true, Calm = true, Mist = true, Cloudy = true, Windy = true, Overcast = true }
-- island centres (fixed: a far island has not streamed in, so its bounding box is no use), HangoutBuilder's offsets
local ISLANDS = { Vector3.new(945, 0, -820), Vector3.new(-1265, 0, -305), Vector3.new(-2315, 0, -1045) }

local folder = Instance.new("Folder")
folder.Name = "HangoutLife"
folder.Parent = workspace

local function part(parent: Instance, size: Vector3, col: Color3): Part
	local p = Instance.new("Part")
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
	p.Material = Enum.Material.SmoothPlastic
	p.Size, p.Color = size, col
	p.Parent = parent
	return p
end

-- ================================================================ string lights and buoys (as they stream in)
local lights: { [PointLight]: boolean } = {}
type Buoy = { model: Model, x: number, z: number, rest: number }
local buoys: { [Model]: Buoy } = {}
local spots: { [Model]: Vector3 } = {}   -- picnic blankets and fire cushions: where the butterflies are
local function added(d: Instance)
	if d:IsA("PointLight") and d:GetAttribute("NightLight") then
		lights[d] = true
	elseif d:IsA("Model") and d.Parent == props then
		if d:GetAttribute("Bob") then
			local p = d:GetPivot().Position
			buoys[d] = { model = d, x = p.X, z = p.Z, rest = p.Y }
		elseif d.Name == "Picnic" or d.Name == "Cushions" then
			local c = d:FindFirstChild("Click")
			if c and c:IsA("BasePart") then spots[d] = c.Position end
		end
	end
end
local function removed(d: Instance)
	if d:IsA("PointLight") then lights[d] = nil end
	if d:IsA("Model") then buoys[d], spots[d] = nil, nil end
end
props.DescendantAdded:Connect(added)
props.DescendantRemoving:Connect(removed)
for _, d in props:GetDescendants() do added(d) end

-- ================================================================ gulls and butterflies
type Flyer = { body: Part, wl: Part, wr: Part, size: number }

-- a gull: body, head, beak, tail; each wing an inner half and a dark-tipped outer half that trails the stroke
type Gull = { parts: { Part }, body: Part, head: Part, beak: Part, tail: Part, wi: { Part }, wo: { Part } }
local WHITE, GREY, TIP, BEAK = C(244, 244, 240), C(196, 202, 210), C(58, 60, 66), C(240, 168, 60)
local function seagull(): Gull
	local m = Instance.new("Model")
	m.Name = "Gull"
	m.Parent = folder
	local g: Gull = {
		parts = {}, body = part(m, Vector3.new(0.5, 0.44, 1.3), WHITE), head = part(m, Vector3.new(0.36, 0.34, 0.4), WHITE),
		beak = part(m, Vector3.new(0.1, 0.09, 0.3), BEAK), tail = part(m, Vector3.new(0.42, 0.06, 0.4), GREY),
		wi = { part(m, Vector3.new(1.0, 0.07, 0.6), GREY), part(m, Vector3.new(1.0, 0.07, 0.6), GREY) },
		wo = { part(m, Vector3.new(1.0, 0.06, 0.42), TIP), part(m, Vector3.new(1.0, 0.06, 0.42), TIP) },
	}
	for _, p in m:GetChildren() do table.insert(g.parts, p :: Part) end
	return g
end
-- the gull at cf (looking along -Z); flap = the inner wing's angle up, tip = the outer half's extra bend
local function placeGull(g: Gull, cf: CFrame, flap: number, tip: number)
	g.body.CFrame = cf
	g.head.CFrame = cf * CFrame.new(0, 0.12, -0.72)
	g.beak.CFrame = cf * CFrame.new(0, 0.08, -1.04) * CFrame.Angles(math.rad(-12), 0, 0)
	g.tail.CFrame = cf * CFrame.new(0, 0.04, 0.82) * CFrame.Angles(math.rad(6), 0, 0)
	for s = 1, 2 do
		local sg = s == 1 and -1 or 1
		local root = cf * CFrame.new(sg * 0.22, 0.1, -0.08) * CFrame.Angles(0, 0, sg * flap)
		g.wi[s].CFrame = root * CFrame.new(sg * 0.5, 0, 0)
		g.wo[s].CFrame = root * CFrame.new(sg * 1.0, 0, 0.06) * CFrame.Angles(0, sg * math.rad(-10), sg * tip) * CFrame.new(sg * 0.5, 0, 0)
	end
end
local function showGull(g: Gull, on: boolean)
	local t = on and 0 or 1
	if g.body.Transparency ~= t then
		for _, p in g.parts do p.Transparency = t end
	end
end
local function butterfly(col: Color3): Flyer
	local m = Instance.new("Model")
	m.Name = "Butterfly"
	m.Parent = folder
	local body = part(m, Vector3.new(0.06, 0.06, 0.3), C(50, 40, 34))
	local wl = part(m, Vector3.new(0.34, 0.02, 0.3), col)
	local wr = part(m, Vector3.new(0.34, 0.02, 0.3), col)
	return { body = body, wl = wl, wr = wr, size = 0.34 }
end
-- a body at cf with its wings opened by `flap` (radians) about its long axis
local function place(f: Flyer, cf: CFrame, flap: number)
	f.body.CFrame = cf
	f.wl.CFrame = cf * CFrame.new(-0.18, 0, 0) * CFrame.Angles(0, 0, flap) * CFrame.new(-f.size / 2, 0, 0)
	f.wr.CFrame = cf * CFrame.new(0.18, 0, 0) * CFrame.Angles(0, 0, -flap) * CFrame.new(f.size / 2, 0, 0)
end
local function show(f: Flyer, on: boolean)
	local t = on and 0 or 1
	if f.body.Transparency ~= t then
		f.body.Transparency, f.wl.Transparency, f.wr.Transparency = t, t, t
	end
end

type Circler = { f: Gull, c: Vector3, r: number, h: number, w: number, ph: number, prof: { number }?, at: number }
local gulls: { Circler } = {}
for i, c in ISLANDS do
	for k = 1, 3 do
		table.insert(gulls, { f = seagull(), c = c, r = 70 + k * 16, h = 34 + k * 6 + i * 2, w = 0.11 + k * 0.025, ph = i * 2.1 + k * 1.7, at = -1e9 })
	end
end

-- the height a gull flies at round its circle: N samples, each at least CLEAR over the highest thing within the
-- gull's reach (a ray down at the sample and at four points round it), then raised to the highest of the next LOOK
-- samples ahead and the one behind, so it climbs before a cliff and does not drop straight behind it. Only static
-- island geometry is hit and the motion is by server clock, so every client flies the same line.
local N, CLEAR, LOOK = 96, 14, 4
local down = RaycastParams.new()
down.FilterType = Enum.RaycastFilterType.Exclude
local function profile(g: Circler): { number }
	local skip: { Instance } = { folder }
	for _, pl in game:GetService("Players"):GetPlayers() do
		if pl.Character then table.insert(skip, pl.Character) end
	end
	down.FilterDescendantsInstances = skip
	local top = {}
	for i = 0, N - 1 do
		local a = i / N * math.pi * 2
		local x, z = g.c.X + math.cos(a) * g.r, g.c.Z + math.sin(a) * g.r
		local hi = 0
		for _, o in { Vector2.zero, Vector2.new(3, 0), Vector2.new(-3, 0), Vector2.new(0, 3), Vector2.new(0, -3) } do
			local hit = workspace:Raycast(Vector3.new(x + o.X, 600, z + o.Y), Vector3.new(0, -640, 0), down)
			if hit then hi = math.max(hi, hit.Position.Y) end
		end
		top[i] = math.max(g.h, hi + CLEAR)
	end
	local out = {}
	for i = 0, N - 1 do
		local m = top[i]
		for k = -1, LOOK do m = math.max(m, top[(i + k) % N]) end
		out[i] = m
	end
	return out
end
-- smooth height at angle a (cosine between samples)
local function heightAt(prof: { number }, a: number): number
	local u = (a / (math.pi * 2) % 1) * N
	local i0 = math.floor(u)
	local f = u - i0
	f = (1 - math.cos(f * math.pi)) / 2
	return prof[i0 % N] * (1 - f) + prof[(i0 + 1) % N] * f
end

-- six butterflies shared out over the spots nearest the camera
local WINGS = { C(250, 210, 80), C(246, 150, 70), C(250, 248, 236), C(120, 170, 236), C(236, 120, 150), C(250, 210, 80) }
local flies: { Flyer } = {}
for k = 1, 6 do flies[k] = butterfly(WINGS[k]) end

-- ================================================================ every frame
local NEAR_BUOY, NEAR_GULL, NEAR_FLY = 350, 700, 90
-- M2 (2026-12-06): a loud moment (a christened boat's slam: workspace attributes GullScare / GullScareT, local) sends
-- the gulls within 160 studs up for 4 s: 0 -> 1 -> 0
local function scareLift(at: Vector3): number
	local st, sp = workspace:GetAttribute("GullScareT"), workspace:GetAttribute("GullScare")
	if typeof(st) ~= "number" or typeof(sp) ~= "Vector3" or (at - sp).Magnitude > 160 then return 0 end
	local u = (os.clock() - st) / 4
	return if u >= 0 and u < 1 then math.sin(u * math.pi) else 0
end
RunService.RenderStepped:Connect(function()
	local cp = camera.CFrame.Position
	local t = workspace:GetServerTimeNow()
	local clock = Lighting.ClockTime
	local night = clock >= 18.3 or clock < 5.7
	local day = clock >= 6.5 and clock < 17.8
	local fair = FAIR[tostring(weather:GetAttribute("State"))] == true

	for l in lights do
		if l.Enabled ~= night then l.Enabled = night end
	end

	for _, b in buoys do
		if (Vector3.new(b.x, 0, b.z) - cp).Magnitude < NEAR_BUOY then
			local y = Ocean.GetHeight(b.x, b.z)
			local dx = Ocean.GetHeight(b.x + 1, b.z) - y
			local dz = Ocean.GetHeight(b.x, b.z + 1) - y
			b.model:PivotTo(CFrame.new(b.x, b.rest + y - 0.05, b.z) * CFrame.Angles(dz * 0.6, 0, -dx * 0.6))
		end
	end

	for _, g in gulls do
		local on = day and fair and (g.c - cp).Magnitude < NEAR_GULL + g.r
		showGull(g.f, on)
		if on then
			if not g.prof or t - g.at > 15 then   -- (re)built while near: islands stream in, so the first one may be bare
				g.prof, g.at = profile(g), t
			end
			local prof = g.prof :: { number }
			local a = t * g.w + g.ph
			local a2 = a + 0.06
			local y = heightAt(prof, a) + math.sin(t * 0.4 + g.ph) * 2.5
			local y2 = heightAt(prof, a2) + math.sin((t + 0.5) * 0.4 + g.ph) * 2.5
			local scared = scareLift(g.c + Vector3.new(math.cos(a) * g.r, y, math.sin(a) * g.r))   -- M2: startled up
			y, y2 = y + scared * 16, y2 + scared * 16 + scared * 3
			local p = g.c + Vector3.new(math.cos(a) * g.r, y, math.sin(a) * g.r)
			local ahead = g.c + Vector3.new(math.cos(a2) * g.r, y2, math.sin(a2) * g.r)
			-- bursts of flapping between long glides; climbing flaps harder
			local beat = math.clamp(math.sin(t * 0.35 + g.ph) * 1.6 + 0.3 + math.clamp((y2 - y) * 0.4, 0, 1), 0, 1)
			local s = t * 2 * math.pi * 2.6 + g.ph
			local flap = math.rad(8) + math.sin(s) * math.rad(38) * beat         -- gliding: wings held a little up
			local tip = math.sin(s - 0.9) * math.rad(30) * beat + math.rad(4)    -- the tips trail the stroke
			local bob = -math.sin(s) * 0.18 * beat                               -- the body dips as the wings come down
			local cf = CFrame.lookAt(p, ahead) * CFrame.Angles(0, 0, math.rad(-16)) + Vector3.yAxis * bob
			placeGull(g.f, cf, flap, tip)
		end
	end

	-- butterflies: two each at the (up to) three spots nearest the camera
	local near = {}
	for _, c in spots do
		if (c - cp).Magnitude < NEAR_FLY then table.insert(near, c) end
	end
	table.sort(near, function(a, b) return (a - cp).Magnitude < (b - cp).Magnitude end)
	for k, f in flies do
		local c = near[(k + 1) // 2]
		local on = day and fair and c ~= nil
		show(f, on)
		if on then
			local ph = k * 2.9 + (c :: Vector3).X * 0.01
			local u = t * 0.55 + ph
			local p = (c :: Vector3) + Vector3.new(math.sin(u) * 4.5, 1.6 + math.sin(u * 2.3) * 0.9, math.sin(u * 1.7) * 3.5)
			local q = (c :: Vector3) + Vector3.new(math.sin(u + 0.05) * 4.5, 1.6, math.sin((u + 0.05) * 1.7) * 3.5)
			local flap = math.rad(15 + 60 * (0.5 + 0.5 * math.sin(t * 22 + ph)))
			place(f, CFrame.lookAt(p, Vector3.new(q.X, p.Y, q.Z)), flap)
		end
	end
end)

-- ================================================================ M2: gulls that react (2026-12-06, vault "Game Feel Overhaul Plan")
--  * Hotspot divers: while an R1 hotspot is live (workspace HotspotPos), two gulls circle over it and take turns diving
--    in: a climb and wings up (anticipation), a folded plunge, a little crown on the water, then a hard-flapping climb
--    back. By the server clock, so everyone sees the same dives.
--  * A rail rider (your own boat, local): rowing by day in fair weather, now and then a gull follows the boat a while,
--    flares and lands on the bow, rides it, and lifts off when the boat speeds up or someone comes close.
local Splash = require(RS:WaitForChild("Splash")) :: any
local Sfx = require(RS:WaitForChild("Sfx")) :: any
local Players = game:GetService("Players")
local me = Players.LocalPlayer

-- wings folded along the body (a perched gull)
local function perchGull(g: Gull, cf: CFrame, bob: number)
	placeGull(g, cf, 0, 0)
	g.head.CFrame = cf * CFrame.new(0, 0.2 + bob, -0.66)
	g.beak.CFrame = cf * CFrame.new(0, 0.16 + bob, -0.98) * CFrame.Angles(math.rad(-12), 0, 0)
	for s = 1, 2 do
		local sg = s == 1 and -1 or 1
		local fold = CFrame.Angles(0, math.rad(90), 0) * CFrame.Angles(sg * math.rad(72), 0, 0)
		g.wi[s].CFrame = cf * CFrame.new(sg * 0.27, 0.06, 0.12) * fold
		g.wo[s].CFrame = cf * CFrame.new(sg * 0.22, 0.1, 0.62) * fold
	end
end

-- a diver's place over the hotspot `c` (y = sea level): position, wing flap, tip, and how far into a dive it is (-1 =
-- not diving). The user (2026-12-06): dives were too frequent and both gulls flew the same circle. So each gull has its
-- own lap (radius, height, speed, turning way) that slowly breathes in and out, and dives only now and then: at most
-- once per PERIOD, on a lap its hash picks (DIVE_CHANCE). By the server clock, so everyone sees the same gulls.
local GULLS = {
	{ r = 26, h = 19, w = 0.31, ph = 0.0, period = 17 },
	{ r = 37, h = 25, w = -0.22, ph = 2.1, period = 23 },
}
local DIVE_LEN = 2.2       -- anticipation 0.5 + plunge 0.6 + climb 1.1
local DIVE_HIT = 1.1       -- the plunge reaches the water
local DIVE_CHANCE = 0.45
local function hash01(n: number, i: number): number
	local x = math.sin(n * 12.9898 + i * 78.233) * 43758.5453
	return x - math.floor(x)
end
local function lapAt(c: Vector3, i: number, tt: number): Vector3
	local g = GULLS[i]
	local a = tt * g.w + g.ph
	local r = g.r + math.sin(tt * 0.17 + i * 1.7) * 7
	return c + Vector3.new(math.cos(a) * r, g.h + math.sin(tt * 0.29 + i) * 3, math.sin(a) * r)
end
local function diver(c: Vector3, t: number, i: number): (Vector3, number, number, number)
	local g = GULLS[i]
	local s = t * 2 * math.pi * 2.6 + i
	local tt = t + g.ph * 5
	local du = tt % g.period - (g.period - DIVE_LEN)   -- >= 0 inside this lap's dive window
	if du < 0 or hash01(math.floor(tt / g.period), i) >= DIVE_CHANCE then   -- circling, mostly gliding
		local beat = math.clamp(math.sin(t * 0.5 + i) * 1.4 + 0.2, 0, 1)
		return lapAt(c, i, t), math.rad(8) + math.sin(s) * math.rad(36) * beat, math.sin(s - 0.9) * math.rad(28) * beat, -1
	end
	local t0 = t - du   -- when this dive began
	local fwd = lapAt(c, i, t0 + 0.05) - lapAt(c, i, t0)
	fwd = Vector3.new(fwd.X, 0, fwd.Z).Unit
	local top = lapAt(c, i, t0) + Vector3.new(0, 3, 0)
	local bottom = Vector3.new(top.X, c.Y + 0.3, top.Z) + fwd * 6   -- plunges ahead along its flight
	if du < 0.5 then   -- anticipation: a little climb, wings raised high
		local k = du / 0.5
		return lapAt(c, i, t0):Lerp(top, math.sin(k * math.pi / 2)), math.rad(20 + 40 * k), math.rad(-10), du
	elseif du < DIVE_HIT then   -- the plunge: folded, speeding up
		local k = (du - 0.5) / (DIVE_HIT - 0.5)
		return top:Lerp(bottom, k * k), math.rad(-25), math.rad(-50), du
	end
	-- the climb out, hard strokes easing off, back onto its lap where the dive window ends
	local k = math.min(1, (du - DIVE_HIT) / (DIVE_LEN - DIVE_HIT))
	return bottom:Lerp(lapAt(c, i, t0 + DIVE_LEN), 1 - (1 - k) ^ 2), math.rad(8) + math.sin(s * 1.3) * math.rad(45), math.sin(s * 1.3 - 0.9) * math.rad(32), du
end
-- self-check: a dive ends back on the lap (no jump), and over 10 min each gull dives sometimes but not every lap
do
	local c = Vector3.zero
	for i = 1, #GULLS do
		local g, dives, seen = GULLS[i], 0, false
		for lap = 0, math.floor(600 / g.period) do
			if hash01(lap, i) < DIVE_CHANCE then
				dives += 1
				if not seen then
					seen = true
					local tEnd = (lap + 1) * g.period - g.ph * 5
					local a = diver(c, tEnd - 1e-3, i)
					local b = diver(c, tEnd + 1e-3, i)
					assert((a - b).Magnitude < 0.3, "[HangoutLife] dive rejoins the lap")
					local t0 = tEnd - DIVE_LEN   -- starts up on the lap, the plunge ends at the water
					assert(diver(c, t0 + 1e-3, i).Y > 12 and diver(c, t0 + DIVE_HIT - 1e-3, i).Y < 2, "[HangoutLife] dive reaches the water")
				end
			end
		end
		local laps = math.floor(600 / g.period) + 1
		assert(dives >= 2 and dives < laps, "[HangoutLife] dive rate")
	end
end

local divers = { seagull(), seagull() }
local lastU = { -1, -1 }
for _, g in divers do showGull(g, false) end

type Rider = { g: Gull, state: string, t0: number, p: Vector3, v: Vector3, nextAt: number, from: Vector3? }
local rider: Rider = { g = seagull(), state = "away", t0 = 0, p = Vector3.zero, v = Vector3.zero, nextAt = os.clock() + 60 }
showGull(rider.g, false)

local function myBoat(): (Model?, BasePart?)
	local char = me.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local seat = hum and hum.SeatPart
	local boats = workspace:FindFirstChild("Boats")
	if not (seat and boats and seat:IsDescendantOf(boats)) then return nil, nil end
	local m = seat:FindFirstAncestorWhichIsA("Model")
	while m and m.Parent ~= boats do m = m.Parent and m.Parent:FindFirstAncestorWhichIsA("Model") or nil end
	return m, m and m.PrimaryPart
end
local perchRay = RaycastParams.new()
perchRay.FilterType = Enum.RaycastFilterType.Include
local function perchCF(boat: Model, root: BasePart): CFrame?
	local _, size = boat:GetBoundingBox()
	local bow = root.CFrame * CFrame.new(0, 0, -size.Z * 0.42)
	perchRay.FilterDescendantsInstances = { boat }
	local hit = workspace:Raycast(bow.Position + Vector3.new(0, 8, 0), Vector3.new(0, -12, 0), perchRay)
	if not hit then return nil end
	return CFrame.new(hit.Position + Vector3.new(0, 0.3, 0)) * root.CFrame.Rotation * CFrame.Angles(0, math.rad(160), 0)
end

RunService.RenderStepped:Connect(function(dt: number)
	local cp = camera.CFrame.Position
	local t = workspace:GetServerTimeNow()
	local clock = Lighting.ClockTime
	local day = clock >= 6.5 and clock < 17.8
	local fair = FAIR[tostring(weather:GetAttribute("State"))] == true

	-- hotspot divers
	local hp = workspace:GetAttribute("HotspotPos")
	local onDivers = day and typeof(hp) == "Vector3" and (hp - cp).Magnitude < NEAR_GULL
	for i, g in divers do
		showGull(g, onDivers)
		if onDivers then
			local c = Vector3.new((hp :: Vector3).X, Ocean.WATER_LEVEL, (hp :: Vector3).Z)
			local p, flap, tip, du = diver(c, t, i)
			local q = diver(c, t + 0.05, i)
			placeGull(g, CFrame.lookAt(p, q + (if (q - p).Magnitude < 0.01 then Vector3.new(0, 0, -1) else Vector3.zero)), flap, tip)
			if lastU[i] < DIVE_HIT and du >= DIVE_HIT and (p - cp).Magnitude < 250 then   -- it hit the water: a small, quiet splash
				Splash.Crown(Vector3.new(p.X, Ocean.SurfaceAt(p), p.Z), 0.45)
				Sfx.Play("FishPlip", Vector3.new(p.X, Ocean.SurfaceAt(p), p.Z), 0.4)
			end
			lastU[i] = du
		end
	end

	-- the rail rider
	local r = rider
	local now = os.clock()
	local boat, root = myBoat()
	local ok = day and fair and boat ~= nil and root ~= nil and cp.Y > Ocean.SurfaceAt(cp)
	if r.state == "away" then
		showGull(r.g, false)
		if ok and now >= r.nextAt then
			local rr = root :: BasePart
			r.state, r.t0 = "follow", now
			r.p = rr.Position + Vector3.new(math.random(-60, 60), 40, math.random(-60, 60))
			r.v = Vector3.zero
		end
		return
	end
	if not ok then   -- off the boat, dusk, weather: it leaves
		if r.state ~= "leave" then r.state, r.t0, r.from = "leave", now, r.p end
	end
	showGull(r.g, true)
	local s = now * 2 * math.pi * 2.6
	if r.state == "follow" or r.state == "land" then
		local rr = root :: BasePart
		local look = Vector3.new(rr.CFrame.LookVector.X, 0, rr.CFrame.LookVector.Z)
		look = if look.Magnitude > 0.1 then look.Unit else Vector3.new(0, 0, -1)
		local perch = boat and perchCF(boat, rr)
		local goal = rr.Position - look * 7 + Vector3.new(math.sin(now * 0.7) * 3, 9 + math.sin(now * 1.1), 0)
		if r.state == "follow" and now - r.t0 > 18 and perch then r.state, r.t0, r.from = "land", now, r.p end
		if r.state == "land" and perch then
			local k = math.min(1, (now - r.t0) / 1.4)
			local e = 1 - (1 - k) ^ 3
			local arc = (r.from :: Vector3):Lerp(perch.Position, e) + Vector3.new(0, math.sin(k * math.pi) * 2.5, 0)
			r.p = arc
			local flare = k > 0.7   -- the last moment: wings wide and up, braking
			local dir = Vector3.new(perch.Position.X - (r.from :: Vector3).X, 0, perch.Position.Z - (r.from :: Vector3).Z)
			dir = if dir.Magnitude > 0.1 then dir.Unit else perch.LookVector
			placeGull(r.g, CFrame.lookAt(r.p, r.p + dir) * CFrame.Angles(math.rad(flare and 25 or 0), 0, 0),
				flare and math.rad(55) or math.rad(10) + math.sin(s) * math.rad(35), flare and math.rad(20) or math.sin(s - 0.9) * math.rad(25))
			if k >= 1 then r.state, r.t0 = "perch", now end
		else   -- spring after the boat, flapping
			r.v += ((goal - r.p) * 6 - r.v * 4) * math.min(dt, 1 / 30)
			r.p += r.v * math.min(dt, 1 / 30)
			local ahead = r.p + (if r.v.Magnitude > 0.5 then r.v.Unit else look)
			placeGull(r.g, CFrame.lookAt(r.p, ahead) * CFrame.Angles(0, 0, math.clamp(-r.v:Dot(look:Cross(Vector3.yAxis)) * 0.05, -0.4, 0.4)),
				math.rad(8) + math.sin(s) * math.rad(36), math.sin(s - 0.9) * math.rad(26))
		end
	elseif r.state == "perch" then
		local rr = root :: BasePart
		local perch = boat and perchCF(boat, rr)
		local speed = rr.AssemblyLinearVelocity.Magnitude
		local char = me.Character
		local head = char and char:FindFirstChild("Head")
		local close = head and head:IsA("BasePart") and perch and (head.Position - perch.Position).Magnitude < 3.5
		if not perch or speed > 7 or close or now - r.t0 > 30 then
			r.state, r.t0, r.from = "leave", now, r.p
		else
			r.p = perch.Position
			perchGull(r.g, perch, if math.sin(now * 1.7) > 0.85 then 0.06 else 0)   -- a little head bob now and then
		end
	end
	if r.state == "leave" then   -- a crouch, a jump, then away up and out on hard strokes
		local k = now - r.t0
		local from = r.from :: Vector3
		local away = from + Vector3.new(math.cos(r.t0) * 120, 70, math.sin(r.t0) * 120)
		if k < 0.15 then
			r.p = from - Vector3.new(0, 0.15 * k / 0.15, 0)
			placeGull(r.g, CFrame.lookAt(r.p, away), math.rad(60), math.rad(10))
		else
			local u = math.min(1, (k - 0.15) / 3)
			r.p = from:Lerp(away, u * u * (3 - 2 * u))
			placeGull(r.g, CFrame.lookAt(r.p, away), math.rad(8) + math.sin(s * 1.3) * math.rad(45), math.sin(s * 1.3 - 0.9) * math.rad(32))
		end
		if k > 3.2 then
			r.state, r.nextAt = "away", now + math.random(120, 240)
			showGull(r.g, false)
		end
	end
end)
