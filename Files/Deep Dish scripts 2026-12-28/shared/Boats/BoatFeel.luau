--!strict
-- BoatFeel (2026-12-29): what a boat sounds like and throws up while it works, for every boat near the player: the engine
-- (start, idle, load, stop, exhaust smoke, prop wash), the hull (creaks, groans, bow slaps, bumps), the helm, the
-- lantern and the sail. Everything is worked out from the replicated motion and the Driver / RowThr / RowStr attributes,
-- so all players hear the same boat. BoatClient calls it once a frame; the sounds are roles in Sfx, the engine of each
-- boat is in BoatConfig (EngineSound, EnginePitch, EngineVolume, EngineStart, Exhaust).
local RS = game:GetService("ReplicatedStorage")
local Ocean = require(RS:WaitForChild("OceanCore")) :: any
local Sfx = require(RS:WaitForChild("Sfx")) :: any
local Splash = require(RS:WaitForChild("Splash")) :: any
local FxQ = require(RS:WaitForChild("FxQuality")) :: any
local Tex = require(RS:WaitForChild("RodFX"):WaitForChild("Textures")) :: any

local M = {}

local RIG_HUM = "rbxassetid://9113203785"   -- "Attic Wind Whistley Cold Hollow 1", slowed down: wind in the shrouds
local EAR = 110            -- studs: past this the hull makes no sound of its own
local SMOKE_EVERY = 0.25   -- s between updates of the smoke's drift and thickness
local clamp, abs = math.clamp, math.abs

-- BoatClient's own water effects, handed over by M.Init: the drawn sea height, ripple ring, droplets, splash, hull outline
local fx: any = nil
function M.Init(deps: any)
	fx = deps
end

local function flat(v: Vector3): number
	return math.sqrt(v.X * v.X + v.Z * v.Z)
end
local function feel(e: any): any
	local f = e.feel
	if not f then
		f = { load = 0, spool = 0, strain = 0, rock = 0, helm = 0, slam = { v = 0, low = 0 } }
		e.feel = f
	end
	return f
end
-- a long hull sounds deeper: 1 for the dinghies, 0 for the biggest
local function small(cfg: any): number
	return 1 - clamp((cfg.Length - 12) / 45, 0, 1)
end

-- the camera's head under water: the SFX group's equaliser takes the highs, this the engine's lows
local headUnder, headAt = false, 0
local function underK(clk: number): number
	if clk >= headAt then
		headAt = clk + 0.2
		local cam = workspace.CurrentCamera
		headUnder = cam ~= nil and Ocean.IsUnderwater(cam.CFrame.Position)
	end
	return headUnder and 0.45 or 1
end

-- ================================================================ engine
local function makeSmoke(e: any): any
	local a = Instance.new("Attachment")
	a.Name = "Exhaust"
	a.Position = e.cfg.Exhaust
	a.Parent = e.root
	local k = 0.45 + e.cfg.Length / 45
	local pe = Instance.new("ParticleEmitter")
	pe.Texture = "rbxassetid://" .. Tex.Smoke2[1]
	pe.FlipbookLayout, pe.FlipbookMode = Enum.ParticleFlipbookLayout.Grid2x2, Enum.ParticleFlipbookMode.OneShot
	pe.Color = ColorSequence.new(Color3.fromRGB(92, 88, 84), Color3.fromRGB(134, 132, 128))
	pe.LightEmission, pe.LightInfluence = 0, 1
	pe.Size = NumberSequence.new(0.4 * k, 2.1 * k)
	pe.Lifetime = NumberRange.new(1.4, 2.4)
	pe.Speed = NumberRange.new(1.2, 2.2)
	pe.SpreadAngle = Vector2.new(14, 14)
	pe.Rotation, pe.RotSpeed = NumberRange.new(0, 360), NumberRange.new(-25, 25)
	pe.Drag = 0.7
	pe.Rate = 0
	pe.Parent = a
	return { a = a, pe = pe, at = 0, thick = -1, show = 0 }
end

local function smoke(e: any, f: any, clk: number, own: boolean, rev: number)
	local s = f.smoke
	if not s then
		s = makeSmoke(e)
		f.smoke = s
	end
	if clk >= s.at then
		s.at = clk + SMOKE_EVERY
		local at = s.a.WorldPosition
		-- nothing rises from an exhaust a wave has just covered
		s.show = if FxQ.Detail(at, own) > 0 and at.Y > fx.surfaceY(at.X, at.Z) then FxQ.Scale() else 0
		local w = Ocean.GetWindAt(at)
		s.pe.Acceleration = Vector3.new(w.X * 0.35, 1, w.Z * 0.35)
		local thick = math.floor(clamp(0.25 + 0.35 * rev + 0.5 * f.load, 0, 1) * 4 + 0.5)
		if thick ~= s.thick then
			s.thick = thick
			local t = 0.86 - 0.08 * thick
			s.pe.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.12, t),
				NumberSequenceKeypoint.new(0.5, (1 + t) / 2), NumberSequenceKeypoint.new(1, 1) })
		end
	end
	s.pe.Rate = (2.5 + 6 * rev + 6 * f.load) * f.spool * s.show
end

-- the props stir the water behind the stern: a few low droplets and small ripples left in the boat's track
local function propWash(e: any, f: any, clk: number, own: boolean, rev: number)
	if rev < 0.12 or clk < (f.washAt or 0) then return end
	f.washAt = clk + 0.16
	if FxQ.Detail(e.root.Position, own) < 2 then return end
	f.washN = (f.washN or 0) + 1
	local aft = -e.root.CFrame.LookVector
	for _, mv in e.movers do
		if mv.kind == "Spin" and mv.m.Part1 then
			local p = mv.m.Part1.Position + aft * 1.2
			local y = fx.surfaceY(p.X, p.Z)
			if y - p.Y > -1 and y - p.Y < 5 then   -- not while the stern is out of the water
				local pe = mv.wash
				if not pe then
					local a = Instance.new("Attachment")
					a.Name = "PropWash"
					a.Parent = e.root
					pe = fx.droplets(a, 0)
					pe.Speed, pe.SpreadAngle = NumberRange.new(2.5, 5), Vector2.new(50, 50)
					pe.Lifetime = NumberRange.new(0.2, 0.35)
					mv.wash = pe
				end
				pe.Parent.WorldCFrame = CFrame.new(p.X, y + 0.05, p.Z)
				pe:Emit(math.floor((1 + 3 * rev) * FxQ.Scale() + 0.5))
				if f.washN % 2 == 0 then fx.ring(Vector3.new(p.X, y, p.Z), 0.9, 2 + 2.4 * rev, 1, 0.25 + 0.25 * rev) end
			end
		end
	end
end

-- on = somebody is at the helm, thr = the lever -1..1; e.rev = the engine's own lagging rev (BoatClient.animateMotor)
function M.Engine(e: any, dt: number, on: boolean, thr: number, own: boolean)
	local cfg, root, f = e.cfg, e.root, feel(e)
	if not cfg.EngineSound then return end
	local clk = os.clock()
	local rev = e.rev or 0
	if f.on == nil then   -- first seen (a late joiner, or back in range): it is running or it isn't, no start to hear
		f.on, f.spool = on, on and 1 or 0
	elseif f.on ~= on then
		f.on = on
		local pitch = 0.75 + 0.35 * small(cfg)
		if on then
			Sfx.Play(cfg.EngineStart or "EngineCrank", root, 1, pitch)
			if f.smoke then f.smoke.pe:Emit(math.floor(5 * f.smoke.show + 0.5)) end   -- it coughs
		elseif f.spool > 0.5 then
			Sfx.Play("EngineStop", root, 1, pitch)
		end
	end
	f.spool = clamp(f.spool + (on and dt / 1.2 or -dt / 0.9), 0, 1)

	-- load: the lever is open but the hull isn't moving yet, or it is climbing a wave (the trim of a planing hull is no climb)
	local cf = root.CFrame
	local fwd = root.AssemblyLinearVelocity:Dot(cf.LookVector)
	local climb = cf.LookVector.Y * (thr < 0 and -1 or 1) - math.rad(cfg.PlaneTrim or 0)
	local want = on and clamp(abs(thr) * (0.5 * (1 - abs(fwd) / cfg.MaxSpeed) + 3 * math.max(climb, 0)), 0, 1) or 0
	f.load += (want - f.load) * math.min(dt * 4, 1)

	local eng = e.engine
	if not eng then
		eng = Sfx.Loop(cfg.EngineSound, root)
		eng.Looped = true
		eng.RollOffMode, eng.RollOffMinDistance, eng.RollOffMaxDistance = Enum.RollOffMode.InverseTapered, 12, 110 + cfg.Length * 1.5
		e.engine = eng
	end
	eng.Volume = (cfg.EngineVolume or 0.5) * (0.35 + 0.5 * rev + 0.25 * f.load) * f.spool * f.spool * underK(clk)
	-- under load it labours, and with the props out of the water it races
	eng.PlaybackSpeed = (cfg.EnginePitch or 1) * (0.75 + 0.5 * rev - 0.1 * f.load + (f.air and 0.2 * rev or 0)) * (0.6 + 0.4 * f.spool)
	if f.spool > 0 then
		if not eng.IsPlaying then eng:Play() end
	elseif eng.IsPlaying then
		eng:Stop()
	end
	if cfg.Exhaust then smoke(e, f, clk, own, rev) end
	propWash(e, f, clk, own, on and rev or 0)
end

-- ================================================================ hull
-- the bow falling onto the water: h = its height over the sea each frame. Returns how fast it was falling (studs/s) on the
-- frame the water stops it, else nil.
local SLAM_MIN = 5
local function slamStep(s: any, h: number, dt: number): number?
	local v = (h - (s.h or h)) / math.max(dt, 1e-3)
	s.h = h
	s.v += (v - s.v) * math.min(dt * 14, 1)
	if s.v < s.low then
		s.low = s.v
	elseif s.v > s.low * 0.4 then
		local hit = -s.low
		s.low = 0
		if hit >= SLAM_MIN then return hit end
	end
	return nil
end
do   -- self-check: a fast drop that stops is one slam, bobbing is none
	local function run(drop: number): number
		local s, h, n = { v = 0, low = 0 } :: any, 3, 0
		for i = 1, 60 do
			if i <= 20 then h -= drop / 60 end
			if slamStep(s, h, 1 / 60) then n += 1 end
		end
		return n
	end
	assert(run(9) == 1 and run(2) == 0, "[BoatFeel] slam")
end

local function slam(e: any, f: any, hit: number, own: boolean)
	local cfg, cf = e.cfg, e.root.CFrame
	local k = clamp((hit - SLAM_MIN) / 12, 0, 1)
	local s = small(cfg)
	local bow = -cfg.Length * 0.36
	Sfx.Play("BowSlap", fx.hullPoint(cfg, cf, bow, 1, 0), 0.4 + 0.6 * k, 0.85 + 0.4 * s)
	if k > 0.35 then f.strain += 1 end   -- and the planks answer
	if k > 0.5 and cfg.Length >= 30 then Sfx.Play("HullGroan", e.root, k) end
	if own and k > 0.3 then Sfx.Buzz(k > 0.7 and "Medium" or "Light") end
	if FxQ.Detail(e.root.Position, own) < 1 then return end
	for _, side in { -1, 1 } do
		fx.splashAt(fx.hullPoint(cfg, cf, bow, side, 0.4), 1.6 + 2.6 * k, math.floor((5 + 14 * k) * FxQ.Scale() + 0.5), false, true)
	end
	f.dripTo = os.clock() + 0.6 + k   -- the bow runs off
end

local overlap = OverlapParams.new()
overlap.RespectCanCollide = true
overlap.MaxParts = 12
-- is the hull against something that isn't its own crew or a swimmer
local function against(e: any): boolean
	overlap.FilterDescendantsInstances = { e.boat }
	local cfg = e.cfg
	local box = Vector3.new(cfg.Beam + 1.5, 6, cfg.Length + 2)
	for _, p in workspace:GetPartBoundsInBox(e.root.CFrame, box, overlap) do
		local m = p:FindFirstAncestorOfClass("Model")
		if not (m and m:FindFirstChildOfClass("Humanoid")) then return true end
	end
	return false
end

-- once a frame for every boat in effect range that isn't being launched or recalled
function M.Step(e: any, dt: number, dist: number, own: boolean)
	local root, cfg, f = e.root, e.cfg, feel(e)
	local clk = os.clock()
	local cf, v = root.CFrame, root.AssemblyLinearVelocity
	if clk - (f.seen or 0) > 0.3 then   -- after a gap the last height and speed mean nothing
		f.v, f.slam.h, f.slam.v, f.slam.low, f.str = v, nil, 0, 0, e.str
	end
	f.seen = clk
	if dist > EAR then
		f.v, f.slam.h = v, nil
		return
	end

	-- the bow over the sea
	local b = cf:PointToWorldSpace(Vector3.new(0, 0, -cfg.Length * 0.42))
	f.air = cf.Position.Y - fx.surfaceY(cf.X, cf.Z) > (cfg.AirClear or 2)
	local hit = slamStep(f.slam, b.Y - fx.surfaceY(b.X, b.Z), dt)
	if hit and clk >= (f.slamAt or 0) and not root.Anchored then
		f.slamAt = clk + 0.9
		slam(e, f, hit, own)
	end
	if clk < (f.dripTo or 0) and clk >= (f.dripAt or 0) then
		f.dripAt = clk + 0.18
		local pe = f.drip
		if not pe then
			local a = Instance.new("Attachment")
			a.Name, a.Position = "BowDrip", cfg.BowPoint
			a.Parent = root
			pe = fx.droplets(a, 0)
			pe.Speed, pe.Lifetime = NumberRange.new(0.2, 0.6), NumberRange.new(0.2, 0.3)
			f.drip = pe
		end
		pe:Emit(1)
		if own then Sfx.Play("Drip", pe.Parent, 1) end
	end

	-- the timbers work as the hull rolls and pitches: the strain adds up and comes out as a creak, so a calm boat creaks
	-- now and then and a boat in a storm all the time; long hulls lower and louder
	local w = cf:VectorToObjectSpace(root.AssemblyAngularVelocity)
	local rock = abs(w.X) + abs(w.Z)
	f.rock += (rock - f.rock) * math.min(dt * 2, 1)
	f.strain += rock * dt
	if f.strain > 1.1 and clk >= (f.creakAt or 0) then
		f.strain = math.random() * 0.4
		f.creakAt = clk + 2.5 + math.random() * 2.5
		local s = small(cfg)
		local vol = (0.3 + 0.7 * clamp(f.rock / 0.6, 0, 1)) * (1 - 0.5 * s)
		Sfx.Play("HullCreak", root, vol, 0.8 + 0.55 * s)
		if e.sail then Sfx.Play("RigGroan", root, vol, 0.9 + 0.2 * s) end
		if cfg.Length >= 30 and f.rock > 0.35 and clk >= (f.groanAt or 0) then
			f.groanAt = clk + 14 + math.random() * 10
			Sfx.Play("HullGroan", root, 0.7)
		end
	end

	-- helm: the wheel (or the tiller's pin) complains when it has been turned a good way
	local str = e.str or 0
	f.helm += abs(str - (f.str or str))
	f.str = str
	if f.helm > 0.9 and clk >= (f.helmAt or 0) then
		f.helm, f.helmAt = 0, clk + 3 + math.random() * 3
		if cfg.WheelTurn then
			Sfx.Play("HelmCreak", e.helmMotor and e.helmMotor.Part1 or root, 1)
		elseif cfg.Drive == "Motor" then
			Sfx.Play("RopeCreak", root, 0.5, 1.4)
		end
	end

	-- the lantern squeaks on its hook in a rough sea
	local L = e.lantern
	if L and L.m and abs(L.av) + abs(L.bv) > 1.4 and clk >= (f.squeakAt or 0) then
		f.squeakAt = clk + 11 + math.random() * 16
		Sfx.Play("LanternSqueak", L.m.Part1 or root, 1)
	end

	-- bumps: the hull loses speed far faster than water or the engine could take it, with something solid alongside
	local lost = f.v
	f.v = v
	if clk >= (f.bumpAt or 0) and not root.Anchored then
		local d = flat(v - lost)
		if d > 3.5 and flat(v) < flat(lost) then
			f.bumpAt = clk + 0.6
			if against(e) then
				local k = clamp(d / 14, 0.25, 1)
				Sfx.Play("HullBump", root, k, 0.8 + 0.4 * small(cfg))
				f.strain += k * 1.5
				if own then Sfx.Buzz(k > 0.5 and "Heavy" or "Medium") end
			end
		end
	end
end

-- ================================================================ sail
-- fill = how full the sail is 0..1, w = wind speed (studs/s). Once a frame while the boat is in effect range.
function M.Sail(e: any, fill: number, w: number, dt: number)
	local f = feel(e)
	local clk = os.clock()
	local windK = clamp((w - 3) / 20, 0, 1)
	-- the cloth fills with a crack (once: it must empty again first), and flutters on and off while it is slack
	if fill > 0.6 and not f.full then
		f.full = true
		if windK > 0.05 then Sfx.Play("SailFill", e.root, 0.45 + 0.55 * windK, 1.05 - 0.25 * (1 - small(e.cfg))) end
	elseif fill < 0.3 then
		f.full = false
		if windK > 0.1 and clk >= (f.luffAt or 0) then
			local manned = (e.boat:GetAttribute("Driver") or 0) ~= 0
			f.luffAt = clk + (3 + math.random() * 2) * (manned and 1 or 3)
			Sfx.Play("SailLuff", e.root, (0.35 + 0.65 * windK) * (1 - fill), 0.85 + 0.2 * windK)
		end
	end
	local hum = f.hum
	if not hum then
		hum = Sfx.Loop(RIG_HUM, e.root)
		hum.Looped = true
		hum.RollOffMode, hum.RollOffMinDistance, hum.RollOffMaxDistance = Enum.RollOffMode.InverseTapered, 10, 70
		f.hum = hum
	end
	hum.Volume += (2 * fill * windK - hum.Volume) * math.min(dt * 1.5, 1)
	hum.PlaybackSpeed = 0.5 + 0.25 * windK
	if hum.Volume > 0.02 then
		if not hum.IsPlaying then hum:Play() end
	elseif hum.IsPlaying then
		hum:Stop()
	end
end

-- out of effect range: everything that runs on its own stops until the boat comes back
function M.Hide(e: any)
	local f = e.feel
	if not f or f.on == nil and not (f.hum and f.hum.IsPlaying) then return end
	f.on = nil
	if e.engine then e.engine:Stop() end
	if f.hum then f.hum:Stop() end
	if f.smoke then f.smoke.pe.Rate = 0 end
end

return M
