-- BoatPhysics: boat physics on the OceanCore waves. Runs on whoever owns the boat:
--   * the driver (client, BoatClient) – instant response to input
--   * the server (BoatServer) when nobody rows – the boat keeps bobbing, drifting in the wind, holding on the anchor
-- Forces go through a VectorForce + Torque in Root (the physics engine integrates them every substep).
--
-- Features: buoyancy sampled at 10 hull points (bobbing, tilting on waves, surfing down swells),
-- stroke-by-stroke rowing (build-up, momentum when released), turning with the oars, lean in turns,
-- water drag (along / across the hull), wind, anchor rope, anti-capsize help, boat + crew mass.
local RS = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local Ocean = require(RS:WaitForChild("OceanCore"))
local Configs = require(script.Parent:WaitForChild("BoatConfig"))
local Disasters = require(RS:WaitForChild("Disasters"))

local P = {}
P.G_EFF = 60            -- "real" gravity for the boat (Roblox uses 196; the boat would bounce like a ball)
P.SURFACE_OFFSET = 0.1  -- Ocean3DClient draws the surface 0.1 above OceanCore

-- One force per frame, held through all its physics substeps: a damping rate near 2/dt overshoots and shakes the hull apart
-- (big hulls did at 15 fps, small ones capsized at 10). These cap rate * dt and stiffness * dt^2; at 60 fps nothing is capped.
local MAX_DAMP, MAX_RIGHT_DAMP, MAX_STIFF = 1.2, 0.4, 0.8
assert(MAX_DAMP + MAX_RIGHT_DAMP < 1.8 and MAX_STIFF / 2 < MAX_DAMP, "BoatPhysics: one step must not overshoot")
local RISE_RATE = 12           -- 1/s, smoothing of how fast the sea lifts under each float
local ROUGH_FROM, ROUGH_DRAG = 1.5, 0.025   -- a hull slamming through waves loses way: extra drag (1/s) per stud/s of rise above ROUGH_FROM

-- how far a hull follows the slope of the water: a dinghy all of it, a heavy ship cuts through and stays level
local RIDE_MASS, RIDE_POW = 350, 0.17
local SHOVE_MASS = 400          -- the heaviest hull one swimmer shoves at the full PushAccel

local clamp, abs, exp, sqrt = math.clamp, math.abs, math.exp, math.sqrt
local v3 = Vector3.new

function P.WaterHeight(x, z)
	return Ocean.GetHeight(x, z) + P.SURFACE_OFFSET
end

-- stroke force over the phase (0..1): 0..df = blade in the water (drive), df..1 = recovery (the boat glides)
-- mean over a whole stroke = 1
local GLIDE = 0.3
function P.StrokeCurve(ph, df)
	df = df or 0.4
	local raw = ph < df and math.sin(math.pi * ph / df) or GLIDE
	return raw / (df * 2 / math.pi + (1 - df) * GLIDE)
end

-- -1..1: how much the boat runs with the wind (1 = wind straight from behind), and 0..1 wind strength
function P.WindAlign(cf, pos, cfg)
	local w = Ocean.GetWindAt(pos)
	local flat = Vector3.new(w.X, 0, w.Z)
	local m = flat.Magnitude
	if m < 0.05 then return 0, 0 end
	local look = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z)
	if look.Magnitude < 0.05 then return 0, 0 end
	return look.Unit:Dot(flat / m), clamp(m / (cfg.WindRef or 22), 0, 1)
end

-- a sail turned to `a` (radians off the keel, + = boom end to starboard): how full the wind fills it, 0..1. Best at half the
-- wind's own angle off the stern line; nothing when it streams with the wind or is set on the wrong side.
P.SAIL_MAX = math.rad(65)   -- further out the filled cloth would lie on the shrouds
local function sailFill(ang, a)
	return clamp(math.sin(ang - a) * math.sin(a) / math.max(math.sin(ang / 2) ^ 2, 0.05) / math.sin(P.SAIL_MAX) ^ 2, 0, 1)   -- full at SAIL_MAX with the wind astern
end
function P.SailCatch(cf, pos, a)
	local w = Ocean.GetWindAt(pos)
	local lw = cf:VectorToObjectSpace(Vector3.new(w.X, 0, w.Z))
	return sailFill(math.atan2(lw.X, lw.Z), a)
end
assert(sailFill(math.pi, P.SAIL_MAX) > 0.95 and sailFill(math.pi / 2, math.pi / 4) > 0.99 and sailFill(math.pi / 2, -math.pi / 4) == 0
	and sailFill(1, 1) == 0, "BoatPhysics: sail trim")

-- effort of each oar from throttle and steer (A = steer -1 = left -> the starboard oar pulls harder)
function P.OarEfforts(throttle, steer)
	return clamp(throttle + steer, -1, 1), clamp(throttle - steer, -1, 1)   -- port, starboard
end

-- one shared stroke phase so both oars always move together (like a real rower)
function P.AdvancePhase(ph, dt, eP, eS, rate)
	local e = math.max(abs(eP), abs(eS))
	return (ph + dt * rate * clamp(e * 1.5, 0, 1)) % 1
end

local Sim = {}
Sim.__index = Sim

function P.new(boat)
	local root = boat.PrimaryPart
	local cfg = Configs[boat:GetAttribute("BoatType") or "StarterRowboat"] or Configs.StarterRowboat
	local fx2, fz2 = 0, 0
	for _, f in cfg.Floats do fx2 += f.X * f.X; fz2 += f.Z * f.Z end
	return setmetatable({
		boat = boat, root = root, cfg = cfg,
		fx2 = fx2 / #cfg.Floats, fz2 = fz2 / #cfg.Floats,   -- mean squared float arms: heave damping counts this much more in roll / pitch
		seaY = {}, rise = {},   -- per float: water height last step, smoothed speed of the water surface under it
		vf = root:WaitForChild("BoatForce"), tq = root:WaitForChild("BoatTorque"),
		thr = 0, str = 0, ph = 0, eP = 0, eS = 0, sail = 0, catch = 0,
		wet = 0, speed = 0,
	}, Sim)
end

function Sim:Stop()
	self.vf.Force = Vector3.zero
	self.tq.Torque = Vector3.zero
end

-- throttleIn/steerIn: -1..1 (VehicleSeat)
function Sim:Step(dt, throttleIn, steerIn)
	local root, cfg, boat = self.root, self.cfg, self.boat
	if not root or not root.Parent or root.Anchored then return end
	dt = math.min(dt, 0.1)
	local cf = root.CFrame
	local mass = root.AssemblyMass
	local designMass = boat:GetAttribute("DesignMass") or mass
	local com = root.AssemblyCenterOfMass
	local v = root.AssemblyLinearVelocity
	local w = root.AssemblyAngularVelocity
	local G = P.G_EFF
	local L, B = cfg.Length, cfg.Beam
	local Iyaw = mass * (L * L + B * B) / 12
	local Iroll = mass * (B * B + 2.5) / 12
	local Ipitch = mass * (L * L + 2.5) / 12
	local lw = cf:VectorToObjectSpace(w)

	local F = Vector3.zero
	local T = Vector3.zero

	-- --- buoyancy ---
	local floats = cfg.Floats
	local n = #floats
	local kPer = mass * G / (n * cfg.Draft)
	local spread = math.max(1, self.fx2 * mass / Iroll, self.fz2 * mass / Ipitch)
	local cPer = math.min(2 * cfg.HeaveDamping * sqrt(G / cfg.Draft), MAX_DAMP / (dt * spread)) * mass / n
	local seaY, rise, aRise, rough = self.seaY, self.rise, 1 - exp(-dt * RISE_RATE), 0
	local wet = 0
	local maxDepth = -math.huge
	local pts, seas, mean = {}, {}, 0
	for i = 1, n do
		pts[i] = cf:PointToWorldSpace(floats[i])
		seas[i] = P.WaterHeight(pts[i].X, pts[i].Z)
		mean += seas[i] / n
	end
	local ride = math.min((RIDE_MASS / designMass) ^ RIDE_POW, 1)
	local maxCut = L * 0.055   -- in monster waves she has to climb after all, or the deck would go under
	for i = 1, n do
		local p = pts[i]
		local sea = seas[i] - clamp((seas[i] - mean) * (1 - ride), -maxCut, maxCut)
		local depth = sea - p.Y
		-- damped against the moving water, not the still world: the hull rides the swell instead of lagging under it
		local ri = rise[i] or 0
		ri += (clamp((sea - (seaY[i] or sea)) / dt, -15, 15) - ri) * aRise
		seaY[i], rise[i] = sea, ri
		rough += abs(ri)
		if depth > maxDepth then maxDepth = depth end
		if depth > 0 then
			local r = p - com
			local pv = v + w:Cross(r)
			local f = kPer * math.min(depth, cfg.MaxSubmerge) - cPer * (pv.Y - ri)
			if f > 0 then
				local fv = v3(0, f, 0)
				F += fv
				T += r:Cross(fv)
			end
			wet += 1
		end
	end
	wet /= n
	self.wet = wet
	-- on the water the boat feels the "real" gravity G_EFF, blending to AirGravity over 3 studs of clearance (wave jumps)
	local air = clamp(-maxDepth / 3, 0, 1)
	F += v3(0, mass * (workspace.Gravity - (G + ((cfg.AirGravity or 90) - G) * air)), 0)
	self.air = air

	-- --- propulsion: oars (default) or an engine (cfg.Drive == "Motor") ---
	self.thr += (throttleIn - self.thr) * (1 - exp(-dt * cfg.ThrottleResponse))
	self.str += (steerIn - self.str) * (1 - exp(-dt * cfg.SteerResponse))
	-- wind behind the boat helps a little, wind on the nose costs a little
	local align, wstr = P.WindAlign(cf, com, cfg)
	self.windAlign, self.windStrength = align, wstr
	local look, up = cf.LookVector, cf.UpVector
	local lv = cf:VectorToObjectSpace(v - Disasters.Current(com))   -- speed through the water
	local yawA, rollA, slack = Disasters.Twist(cf, com, L)
	local fwd, lat = -lv.Z, lv.X
	self.speed = fwd
	-- sail (cfg.SailBonus): the driver turns it (Q / E, self.sail); the fuller it is, the more it pulls. It pulls while the driver holds the throttle forward, with the wind abeam or behind; nothing within
	-- ~60° of the wind's eye. Tied to the throttle, so an empty boat (server sim, throttle 0) never sails off.
	self.catch = cfg.SailBonus and P.SailCatch(cf, com, self.sail) or 0
	local sail = (cfg.SailBonus or 0) * cfg.ThrustAccel * designMass * math.max(self.thr, 0) * wstr * clamp((align + 0.5) / 0.5, 0, 1) * self.catch
	if cfg.Drive == "Motor" then
		-- engine: steady thrust while the throttle is held (no strokes), weaker astern. Steering is a rudder / swung
		-- outboard: it bites harder the faster water runs past it, with a little bite at rest from the prop wash (TurnLow),
		-- and turns the other way going astern.
		self.eP, self.eS = 0, 0
		local t = self.thr
		local thrust = cfg.ThrustAccel * designMass * (t >= 0 and t or t * (cfg.ReverseFrac or 0.45)) * (1 + (cfg.TailwindBonus or 0) * align * wstr)
		if wet > 0.05 then
			F += look * (thrust + sail) * clamp(wet * 2, 0, 1)
			local bite = clamp(abs(fwd) / cfg.TurnSpeed, cfg.TurnLow, 1) * (fwd < -0.5 and -1 or 1)
			T += up * ((-self.str) * cfg.TurnAccel * bite * Iyaw * (designMass / mass))
		end
	else
		local eP, eS = P.OarEfforts(self.thr, self.str)
		self.eP, self.eS = eP, eS
		self.ph = P.AdvancePhase(self.ph, dt, eP, eS, cfg.StrokeRate)
		local curve = P.StrokeCurve(self.ph, cfg.DriveFraction)
		local thrust = cfg.ThrustAccel * designMass * (1 + (cfg.TailwindBonus or 0) * align * wstr)
		local fP = thrust * eP * curve * 0.5
		local fS = thrust * eS * curve * 0.5
		if wet > 0.05 then
			F += look * (fP + fS + sail) * clamp(wet * 2, 0, 1)
			-- turning: difference of the oar forces (starboard pulls harder -> boat turns left = +Y)
			T += up * ((fS - fP) * cfg.OarLever + (-self.str) * cfg.TurnAssist * Iyaw * (designMass / mass))
		end
	end

	-- --- planing (cfg.PlaneSpeed): from half that speed the hull climbs onto its bottom: the bow lifts to PlaneTrim degrees
	-- (a torque sized from the floats' own pitch stiffness, so it is the same angle on any hull), the boat rises a little
	-- (PlaneLift of its weight) and the drag drops (PlaneDrag). Once well on top the bow settles a bit.
	local plane = 0
	if cfg.PlaneSpeed and wet > 0 then
		local ps = cfg.PlaneSpeed
		plane = clamp((fwd - ps * 0.5) / (ps * 0.5), 0, 1)
		local hump = plane * (1 - 0.45 * clamp((fwd - ps) / ps, 0, 1))
		local kPitch = self.fz2 * n * kPer
		-- about the LEVEL right axis: about the heeled one part of the torque points up and spins a leaning boat further
		-- into its turn (light planing boats went round in circles with the wheel centred)
		local rh = v3(cf.RightVector.X, 0, cf.RightVector.Z)
		if rh.Magnitude > 0.2 then T += rh.Unit * (kPitch * math.rad(cfg.PlaneTrim or 4) * hump) * wet end
		F += up * (mass * G * (cfg.PlaneLift or 0) * plane * wet)
	end
	self.plane = plane

	-- --- water drag ---
	if wet > 0 then
		local quad = cfg.DragQuad * (1 - (cfg.PlaneDrag or 0) * plane)
		local aF = -((cfg.DragLin + ROUGH_DRAG * math.max(rough / n - ROUGH_FROM, 0)) * fwd + quad * fwd * abs(fwd))
		local aL = -(cfg.LatLin * lat + cfg.LatQuad * lat * abs(lat))
		F += cf:VectorToWorldSpace(v3(aL, 0, -aF)) * mass * wet
		local yaw = lw.Y
		local tyaw = -(cfg.YawLin * yaw + cfg.YawQuad * yaw * abs(yaw)) * Iyaw
		local troll = -lw.Z * cfg.RollPitchDamp * Iroll
		local tpitch = -lw.X * cfg.RollPitchDamp * Ipitch
		T += cf:VectorToWorldSpace(v3(tpitch, tyaw, troll)) * wet
		T += (up * (yawA * Iyaw) + look * (rollA * Iroll)) * wet   -- a storm turning or tipping the hull
		-- lean into the turn
		T += cf.ZVector * (cfg.Lean * mass * clamp(yaw * fwd, -12, 12)) * wet
	end

	-- --- wind ---
	local wind = Ocean.GetWindAt(com)
	local rel = v3(wind.X - v.X, 0, wind.Z - v.Z)
	local rm = rel.Magnitude
	if rm > 0.05 then
		local fw = rel * rm * cfg.Windage * designMass * ride
		F += fw
		T += (look * cfg.WindArm):Cross(fw)
	end

	-- --- wave slope (surfing down a swell) ---
	if wet > 0 then
		local nrm = Ocean.GetNormal(com.X, com.Z)
		F += v3(nrm.X, 0, nrm.Z) * mass * G * cfg.SlopePush * wet

		-- wave launch: a fast boat is carried up the swell it climbs and keeps that vertical speed over the crest
		local minS = cfg.LaunchMinSpeed or 9
		local ramp = clamp((fwd - minS) / minS, 0, 1)
		if ramp > 0 then
			local probe = cfg.LaunchProbe or 4
			local fl = v3(look.X, 0, look.Z)
			if fl.Magnitude > 0.05 then
				fl = fl.Unit
				local dhds = (P.WaterHeight(com.X + fl.X * probe, com.Z + fl.Z * probe) - P.WaterHeight(com.X, com.Z)) / probe
				local gap = fwd * dhds - v.Y
				if gap > 0 then F += v3(0, mass * (cfg.LaunchGain or 5) * gap * ramp * wet, 0) end
			end
		end
	end
	-- airborne: no tumbling, so the boat lands on its keel
	if wet < 0.15 then
		T -= cf:VectorToWorldSpace(v3(lw.X * Ipitch, lw.Y * Iyaw, lw.Z * Iroll)) * (cfg.AirSpinDamp or 1.8) * (1 - wet / 0.15)
	end

	-- --- anchor: rope from the bow to the anchor, the boat can swing around it but not row away ---
	if boat:GetAttribute("Anchored") then
		local ap = boat:GetAttribute("AnchorPos")
		if typeof(ap) == "Vector3" then
			local bow = cf:PointToWorldSpace(cfg.BowPoint)
			local d = v3(bow.X - ap.X, 0, bow.Z - ap.Z)
			local dist = d.Magnitude
			if dist > cfg.AnchorRadius then
				local dir = d / dist
				local bv = v + w:Cross(bow - com)
				local outV = math.max(bv:Dot(dir), 0)
				local f = -dir * ((dist - cfg.AnchorRadius) * cfg.AnchorK + outV * cfg.AnchorDamp * 2) * mass
				F += f
				T += (bow - com):Cross(f)
			end
			F += -v3(v.X, 0, v.Z) * 0.25 * mass   -- the rope drags a little
		end
	end

	-- --- swimmers pushing the hull (a swimming player can shove the boat; walking on the deck does not) ---
	local reach = cfg.PushReach or 2.2
	for _, plr in Players:GetPlayers() do
		local ch = plr.Character
		local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
		local hum = ch and ch:FindFirstChildOfClass("Humanoid")
		if hrp and hrp:IsA("BasePart") and hum and not hum.SeatPart then
			local lp = cf:PointToObjectSpace(hrp.Position)
			local ox, oz = math.max(abs(lp.X) - B / 2, 0), math.max(abs(lp.Z) - L / 2, 0)
			-- only from outside the hull: a swimmer under the boat passes through it (BoatServer swimmer group)
			if (ox > 0 or oz > 0) and ox * ox + oz * oz < reach * reach and abs(lp.Y) < 6 and hrp.Position.Y < P.WaterHeight(hrp.Position.X, hrp.Position.Z) + 1.2 then
				local pv = hrp.AssemblyLinearVelocity
				local toBoat = v3(com.X - hrp.Position.X, 0, com.Z - hrp.Position.Z)
				if toBoat.Magnitude > 0.1 then
					local into = v3(pv.X, 0, pv.Z):Dot(toBoat.Unit)   -- how fast the swimmer moves towards the boat
					if into > 0.5 then
						local f = toBoat.Unit * clamp(into / 16, 0, 1) * (cfg.PushAccel or 2.6) * math.min(mass, SHOVE_MASS)
						F += f
						T += v3(hrp.Position.X - com.X, 0, hrp.Position.Z - com.Z):Cross(f)
					end
				end
			end
		end
	end

	-- --- anti-capsize: the boat leans (crew weight, waves, pushing) but the righting torque grows steeply past MaxLean ---
	local tilt = up:Cross(Vector3.yAxis)
	local over = math.max(math.acos(clamp(up.Y, -1, 1)) - (cfg.MaxLean or 0.5), 0)
	local base = cfg.Righting * mass * 10 / Iroll
	local k = math.min(base * (up.Y < 0.3 and 12 or 1) * (1 + 400 * over * over), math.max(base, MAX_STIFF / (dt * dt)))
	k *= 1 - slack   -- the event holds the righting help off
	T += tilt * k * Iroll
	-- the steep part brings its own damping, or it throws the hull back over to the other side
	if k > base then T -= v3(w.X, 0, w.Z) * Iroll * math.min(sqrt(k - base), MAX_RIGHT_DAMP / dt) end

	self.vf.Force = F
	self.tq.Torque = T

	-- --- safety caps: a collision or a swimmer can no longer fling the boat ---
	local maxS, maxV, maxW = cfg.MaxSpeed or 30, cfg.MaxVertSpeed or 22, cfg.MaxSpin or 3.5
	local hv = v3(v.X, 0, v.Z)
	local hm = hv.Magnitude
	if hm > maxS or abs(v.Y) > maxV then
		local nh = hm > maxS and hv * (maxS / hm) or hv
		root.AssemblyLinearVelocity = v3(nh.X, clamp(v.Y, -maxV, maxV), nh.Z)
	end
	if w.Magnitude > maxW then
		root.AssemblyAngularVelocity = w.Unit * maxW
	end
end

return P
