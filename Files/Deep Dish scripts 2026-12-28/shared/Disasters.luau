--!strict
--!native
-- Disasters: what an event at sea does at a place and time. Pure maths of position + server time + the attributes
-- StormEvents sets once on ReplicatedStorage.Weather, so the server, every client and a late joiner agree to the frame.
--   EventKind ("" | Tornado | Hurricane | Maelstrom | RogueWave | Squall), EventT0, EventDur (server time, s),
--   EventA (start), EventV (studs/s), EventR (radius; RogueWave: half its length), EventSeed; Squall: StrikePos, StrikeT
-- OceanCore reads Sea / Height / Wind / Storm / Rain, so whoever asks the ocean gets the event for free.
-- Boats and swimmers also ask, once a step: Current(pos) = the water's own velocity, Twist(cf, pos, length) = yaw, roll, slack.
local D = {}

export type Safe = {x: number, z: number, r: number}
export type State = {
	active: boolean, kind: string, x: number, z: number, r: number, s: number, form: number, fade: number, age: number, dur: number,
	dx: number, dz: number, seed: number, sea: boolean, lift: boolean, isles: {Safe},
}

-- land no event may touch (centre, radius): the lagoon with the pier, market and restaurant, then the far islands.
-- StormEvents warns at the start of a server when an island is not covered.
D.SAFE = {
	{x = 0, z = 0, r = 390}, {x = 935, z = -821, r = 240}, {x = -1040, z = 957, r = 215},
	{x = -1266, z = -308, r = 255}, {x = 1546, z = 1744, r = 330}, {x = -2255, z = -1008, r = 370},
} :: {Safe}
local SHORE = {15, 120}   -- from these studs off a safe circle the sea starts to feel the event, until here fully

-- grow = the warning: the event shows but does little; fade = dying down (s); wander = studs it strays off its line
D.LIFE = {
	Tornado = {grow = 24, fade = 20, wander = 45, every = 21},
	Hurricane = {grow = 60, fade = 45, wander = 60, every = 90},
	Maelstrom = {grow = 26, fade = 22, wander = 0, every = 1},
	RogueWave = {grow = 14, fade = 12, wander = 0, every = 1},
	Squall = {grow = 14, fade = 14, wander = 20, every = 40},
}
D.WARN = 1.6        -- s between a strike's hiss and the strike
D.STRIKE_R = 9      -- studs a strike reaches

local WAVE = 14                   -- rogue wave: height
local FACE, BACK = 22, 42         -- its steep front and long back
local DIP, DIP_W = 16, 0.26       -- maelstrom: depth, width of the funnel (share of R)
local GALE = 58                   -- hurricane wind at the eye wall
local TWIST, CORE = 52, 16        -- tornado wind, radius of its core

local exp, sqrt, clamp, sin, cos = math.exp, math.sqrt, math.clamp, math.sin, math.cos
local function smooth(x: number): number
	x = clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end
D.Smooth = smooth

local NONE: State = {active = false, kind = "", x = 0, z = 0, r = 1, s = 0, form = 0, fade = 1, age = 0, dur = 0, dx = 1, dz = 0,
	seed = 0, sea = false, lift = false, isles = {}}
D.NONE = NONE

-- where an event that started at a with velocity v is after `age` seconds (StormEvents checks a path with it, too)
function D.PathAt(kind: string, a: Vector3, v: Vector3, seed: number, age: number): (number, number)
	local L = (D.LIFE :: any)[kind]
	local w = L.wander * math.noise(age / L.every, seed + 0.37)
	local m = math.max(sqrt(v.X * v.X + v.Z * v.Z), 1e-3)
	return a.X + v.X * age - v.Z / m * w, a.Z + v.Z * age + v.X / m * w
end

-- the event `age` seconds in
function D.Make(kind: string, a: Vector3, v: Vector3, r: number, seed: number, dur: number, age: number): State
	local L = (D.LIFE :: any)[kind]
	if not L or age < 0 or age >= dur then return NONE end
	local x, z = D.PathAt(kind, a, v, seed, age)
	local m = math.max(sqrt(v.X * v.X + v.Z * v.Z), 1e-3)
	local fade = 1 - smooth((age - (dur - L.fade)) / L.fade)
	local isles = {}
	for _, c in D.SAFE do
		if (Vector2.new(c.x - x, c.z - z)).Magnitude < c.r + SHORE[2] + r * 1.3 then table.insert(isles, c) end
	end
	return {
		active = true, kind = kind, x = x, z = z, r = r, dx = v.X / m, dz = v.Z / m, seed = seed, age = age, dur = dur,
		form = smooth(age / L.grow), fade = fade, s = smooth((age - L.grow * 0.4) / (L.grow * 0.6)) * fade,
		sea = kind == "Hurricane" or kind == "Tornado", lift = kind == "Maelstrom" or kind == "RogueWave", isles = isles,
	}
end

local folder: Instance? = nil
local cache, cacheAt = NONE, -1
-- the event now (kept for a frame), or at server time t
function D.Get(t: number?): State
	local now = os.clock()
	if not t and now - cacheAt < 0.015 then return cache end
	local w = folder or game:GetService("ReplicatedStorage"):WaitForChild("Weather")
	folder = w
	local kind = w:GetAttribute("EventKind")
	local S = NONE
	if type(kind) == "string" and kind ~= "" then
		local a, v = w:GetAttribute("EventA"), w:GetAttribute("EventV")
		local T: number = t or workspace:GetServerTimeNow()
		if typeof(a) == "Vector3" and typeof(v) == "Vector3" then
			S = D.Make(kind, a, v, math.max((w:GetAttribute("EventR") :: any) or 0, 1), (w:GetAttribute("EventSeed") :: any) or 0,
				(w:GetAttribute("EventDur") :: any) or 0, T - ((w:GetAttribute("EventT0") :: any) or T))
		end
	end
	if not t then cache, cacheAt = S, now end
	return S
end

-- 0 at an island's shore, 1 in open water
local function open(S: State, x: number, z: number): number
	local m = 1
	for _, c in S.isles do
		local dx, dz = x - c.x, z - c.z
		m = math.min(m, smooth((sqrt(dx * dx + dz * dz) - c.r - SHORE[1]) / (SHORE[2] - SHORE[1])))
	end
	return m
end

-- hurricane: how hard it blows at q = distance / R (0 in the eye, 1 at the wall, dying outward) and how calm the eye is
local EYE, WALL = 0.10, 0.25
D.EYE, D.WALL = EYE, WALL
local function ring(q: number): number
	return smooth((q - EYE) / (WALL - EYE)) * (1 - smooth((q - WALL) / 0.95))
end
local function eye(q: number): number
	return 1 - smooth((q - EYE * 0.7) / 0.09)
end
D.Eye = eye

-- multiplier of the common waves, extra swell, share of the weather's own swell that is left
function D.Sea(S: State, x: number, z: number): (number, number, number)
	local dx, dz = x - S.x, z - S.z
	local q = sqrt(dx * dx + dz * dz) / S.r
	if q > 1.25 then return 1, 0, 1 end
	if S.kind == "Hurricane" then
		local k = ring(q) * S.s * open(S, x, z)
		local calm = 1 - 0.75 * eye(q) * S.s
		return (1 + 1.4 * k) * calm, 1.5 * k, calm
	end
	return 1 + 0.8 * S.s * exp(-2.5 * q * q) * open(S, x, z), 0, 1   -- tornado: a chop round its foot
end

-- the sea surface lifted or sunk by the event, and its slope (dh/dx, dh/dz)
function D.Height(S: State, x: number, z: number): (number, number, number)
	local dx, dz = x - S.x, z - S.z
	if S.kind == "Maelstrom" then
		local r2, R = dx * dx + dz * dz, S.r
		if r2 >= R * R then return 0, 0, 0 end
		local r = sqrt(r2)
		local a2 = (R * DIP_W) ^ 2
		local q = 1 / (1 + r2 / a2)
		local k = clamp((r / R - 0.6) / 0.4, 0, 1)
		local e = 1 - k * k * (3 - 2 * k)
		local d = DIP * S.s
		if r < 0.01 then return -d, 0, 0 end
		local g = -d * (-2 * r / a2 * q * q * e - q * 6 * k * (1 - k) / (0.4 * R)) / r
		return -d * q * e, g * dx, g * dz
	elseif S.kind == "RogueWave" then
		local u, v = dx * S.dx + dz * S.dz, math.abs(dz * S.dx - dx * S.dz)   -- ahead of the crest, along it
		if v >= S.r or u > 80 or u < -170 then return 0, 0, 0 end
		local w = u > 0 and FACE or BACK
		local c = 2 / (exp(u / w) + exp(-u / w))
		local h = WAVE * S.s * c * c * (1 - smooth((v / S.r - 0.55) / 0.45)) * (1 + 0.12 * sin(v / 37 + S.seed)) * open(S, x, z)
		local g = -2 * h * math.tanh(u / w) / w
		return h, g * S.dx, g * S.dz
	end
	return 0, 0, 0
end
D.HEIGHT_MAX = math.max(WAVE * 1.12, DIP)

-- a tornado drags in gusts: for a few seconds of every 13 it hardly pulls, and whoever is in it can get away
local function breath(S: State): number
	return smooth(0.7 + 1.4 * sin(S.age * 2 * math.pi / 13))
end

-- wind the event adds (x, z), and the share of the weather's own wind that is left
function D.Wind(S: State, x: number, z: number): (number, number, number)
	local dx, dz = x - S.x, z - S.z
	local d = sqrt(dx * dx + dz * dz)
	if d < 0.1 or d > S.r * 1.25 then return 0, 0, 1 end
	local v, inward, keep = 0, 0, 1
	if S.kind == "Hurricane" then
		v, inward = GALE * S.s * ring(d / S.r), 0.25
		keep = 1 - 0.85 * eye(d / S.r) * S.s
	elseif S.kind == "Tornado" then
		local q = d / CORE
		v = TWIST * S.s * 2 * q / (1 + q * q) * (1 - smooth((d / S.r - 0.6) / 0.4))
		inward = 0.35 * breath(S) * smooth((q - 0.7) / 0.6)
	end
	return (-dz - dx * inward) / d * v, (dx - dz * inward) / d * v, keep
end

-- 0..1 how much storm there is at a place (dark picture, rough sound)
function D.Storm(S: State, x: number, z: number): number
	if not S.active or S.lift then return 0 end
	local dx, dz = x - S.x, z - S.z
	local q = sqrt(dx * dx + dz * dz) / S.r
	if S.kind == "Hurricane" then return ring(q) * S.s end
	if S.kind == "Tornado" then return exp(-1.2 * q * q) * S.form * S.fade end
	return 0.7 * (1 - smooth((q - 0.7) / 0.6)) * S.form * S.fade
end

-- rain 0..1.3: a hurricane's comes in two spiral bands outside the wall, solid in the wall, none in the eye
function D.Rain(S: State, x: number, z: number): number
	if S.kind ~= "Hurricane" then return 1.2 * D.Storm(S, x, z) end
	local dx, dz = x - S.x, z - S.z
	local q = sqrt(dx * dx + dz * dz) / S.r
	local band = math.max(0, cos(2 * math.atan2(dz, dx) + 5 * math.log(q + 0.1) - S.age * 0.05))
	return 1.3 * S.s * math.max(ring(q), 0.75 * band * smooth((q - WALL) / 0.1)) * (1 - smooth((q - 0.95) / 0.3)) * smooth((q - EYE) / 0.1)
end

-- the water's own velocity at a point: boats drag against it, swimmers are carried by it. Dies out with depth.
function D.CurrentIn(S: State, p: Vector3): Vector3
	if not S.active or S.s <= 0 or p.Y < -50 then return Vector3.zero end
	local dx, dz = p.X - S.x, p.Z - S.z
	local deep = 1 - smooth((-p.Y - 20) / 30)
	if S.kind == "RogueWave" then
		return Vector3.new(S.dx, 0, S.dz) * (7 * deep * D.Height(S, p.X, p.Z) / WAVE)
	end
	local d = sqrt(dx * dx + dz * dz)
	if d < 0.1 or d >= S.r then return Vector3.zero end
	local round, inward = 0, 0
	if S.kind == "Maelstrom" then
		local q = d / (0.32 * S.r)
		round = 13 * S.s * q * exp(1 - q) * (1 - smooth((d / S.r - 0.75) / 0.25))
		inward = 0.3 * round * smooth((d - 12) / 20)   -- nothing pulls in the middle: you can always start outward
	elseif S.kind == "Tornado" then
		local q = d / CORE
		round = 13 * S.s * 2 * q / (1 + q * q) * (1 - smooth((d / S.r - 0.5) / 0.5))
		inward = (if d < 8 then -4 else 11 * breath(S) * (1 - smooth((d / S.r - 0.4) / 0.6))) * S.s
	end
	return Vector3.new((-dz * round - dx * inward) / d, 0, (dx * round - dz * inward) / d) * deep
end
function D.Current(p: Vector3): Vector3
	return D.CurrentIn(D.Get(), p)
end

-- how the event turns and tips a hull: angular acceleration (rad/s²) about its up axis and its look axis, and slack 0..1 =
-- how much of the boat's anti-capsize help is gone meanwhile (it rights itself once the event lets go).
-- Small boats feel it most. The rogue wave rolls only a boat that lies across it.
function D.TwistIn(S: State, cf: CFrame, p: Vector3, length: number): (number, number, number)
	if not S.active or S.s <= 0 then return 0, 0, 0 end
	local small = clamp(16 / length, 0.3, 1.2)
	local look = cf.LookVector
	if S.kind == "RogueWave" then
		local h, gx, gz = D.Height(S, p.X, p.Z)
		if h < 1 or gx * S.dx + gz * S.dz > 0 then return 0, 0, 0 end   -- the back of the wave lets go
		local across = look.X * S.dz - look.Z * S.dx                 -- +-1 broadside, 0 bow or stern on
		return 0, 95 * small * across * math.abs(across) * h / WAVE, smooth((math.abs(across) - 0.6) / 0.25) * smooth(h / 6) * math.min(small * 1.3, 1)
	elseif S.kind == "Tornado" then
		local dx, dz = p.X - S.x, p.Z - S.z
		local k = S.s * exp(-(dx * dx + dz * dz) / (2.2 * CORE) ^ 2) * small
		return -1.8 * k, 45 * k * sin(S.age * 1.9), math.min(0.9 * k, 0.95)
	end
	return 0, 0, 0
end
function D.Twist(cf: CFrame, p: Vector3, length: number): (number, number, number)
	return D.TwistIn(D.Get(), cf, p, length)
end

-- the churned water at a maelstrom's rim is full of fish: lure of a hook there
function D.Lure(x: number, z: number): number
	local S = D.Get()
	if S.kind ~= "Maelstrom" then return 1 end
	local q = (Vector2.new(x - S.x, z - S.z)).Magnitude / S.r
	return if q > 0.5 and q < 1.1 then 1 + 0.7 * S.s else 1
end

-- self-check
do
	local far = Vector3.new(0, 0, 2600)
	local function at(kind: string, r: number, v: Vector3?): State return D.Make(kind, far, v or Vector3.zero, r, 3, 200, 100) end
	assert(D.Make("Tornado", far, Vector3.zero, 90, 1, 100, 100) == NONE and D.Make("Tornado", far, Vector3.zero, 90, 1, 100, 0).s == 0, "Disasters: life")
	-- the slope is the derivative of the height
	for _, S in {at("Maelstrom", 130), at("RogueWave", 500, Vector3.new(26, 0, 0))} do
		for _, o in {Vector2.new(30, 8), Vector2.new(-25, 14), Vector2.new(9, 3)} do
			local x, z = S.x + o.X, S.z + o.Y
			local _, gx = D.Height(S, x, z)
			local n = (D.Height(S, x + 0.05, z) - D.Height(S, x - 0.05, z)) / 0.1
			assert(math.abs(gx - n) < 0.01, "Disasters: slope of " .. S.kind)
		end
	end
	local m = at("Maelstrom", 130)
	assert(D.Height(m, m.x, m.z) < -15 and D.Height(m, m.x + 131, m.z) == 0, "Disasters: the dip closes at its rim")
	for r = 5, 130, 5 do   -- a swimmer (12 studs/s) can always beat the pull
		assert(-D.CurrentIn(m, Vector3.new(m.x + r, -10, m.z)).X < 5, "Disasters: maelstrom pull")
	end
	local w = at("RogueWave", 500, Vector3.new(26, 0, 0))
	assert(D.Height(w, w.x, w.z) > 12 and D.Height(w, w.x, w.z + 501) == 0, "Disasters: rogue wave")
	local _, broad = D.TwistIn(w, CFrame.lookAlong(Vector3.zero, Vector3.zAxis), Vector3.new(w.x + 8, 0, w.z), 13)
	local _, bow = D.TwistIn(w, CFrame.lookAlong(Vector3.zero, -Vector3.xAxis), Vector3.new(w.x + 8, 0, w.z), 13)
	assert(math.abs(broad) > 20 and math.abs(bow) < 1e-6, "Disasters: bow-on is safe")
	local l = D.Make("RogueWave", Vector3.new(-2600, 0, 0), Vector3.new(26, 0, 0), 500, 3, 200, 100)
	assert(D.Height(l, l.x, l.z) == 0, "Disasters: no wave on the lagoon")
	-- hurricane: calm eye, hard wall, opposite winds on its two sides
	local h = at("Hurricane", 420)
	local e, _, keep = D.Wind(h, h.x + 5, h.z)
	assert(math.abs(e) < 1 and keep < 0.2 and D.Rain(h, h.x + 5, h.z) == 0 and D.Storm(h, h.x + 420 * WALL, h.z) > 0.99, "Disasters: eye")
	local _, z1 = D.Wind(h, h.x + 105, h.z)
	local _, z2 = D.Wind(h, h.x - 105, h.z)
	assert(z1 > 50 and z2 < -50, "Disasters: the far side blows the other way")
end

return D
