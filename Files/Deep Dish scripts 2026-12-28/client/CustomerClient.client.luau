--!strict
-- CustomerClient (2026-12-08, vault "Restaurant Customers"): draws the FISH & DINE diners. The server (CustomerServer)
-- decides everything and makes ONE anchored model per diner in room.Customers; this script only poses it, every frame,
-- from the model's attributes (Mode / ModeT, Path / PathT / PathV / H0 / H1, Seat / Side, Act, Imp, Mood...). Walks are
-- sampled with the server's own timing (CustomerNav.At), so every client sees the diner in the same place.
--   where : the root's CFrame from the mode (walking a path, climbing on / off the stool, seated, standing)
--   how   : the species' animator (ReplicatedStorage.Customers.Anim.<Rig>): bones, body, held props (AI and drawing
--           stay apart: the animator only reads the state this script hands it)
-- Only diners in the room the camera is in are drawn (the rooms are 60 studs apart, far under the lagoon).
-- Also here: E prompts shown only when they make sense (Serve only with a dish in hand, Take at the pass only from the
-- dining side), and the doors (DoorSwing looks at models tagged DoorPusher with a DoorT).
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Folder = RS:WaitForChild("Customers")
local Nav = require(Folder:WaitForChild("CustomerNav")) :: any
local Species = require(Folder:WaitForChild("CustomerSpecies")) :: any
local Cfg = require(Folder:WaitForChild("CustomerConfig")) :: any
local Props = require(Folder:WaitForChild("CustomerProps")) :: any
local Interiors = require(RS:WaitForChild("Interiors")) :: any
local Sfx = require(RS:WaitForChild("Sfx")) :: any

local player = Players.LocalPlayer
local cam = workspace.CurrentCamera

-- ================================================================ one diner
type D = {
	model: Model, root: BasePart, o: Vector3, sp: any, anim: any?, state: any?,
	mode: string, modeT: number, mv: any?, pathT: number, h0: number, h1: number, yaw: number, yawVel: number,
	cf: CFrame, speed: number, dist: number, turn: number, alpha: number, parts: { BasePart }, lastPath: string?,
	crew: any?, crewBed: CFrame?, crewAlpha: number?, fx: any?, bell: any?,
}
local list: { [Model]: D } = {}

local function roomOrigin(m: Model): Vector3?
	local room = m.Parent and m.Parent.Parent
	local k = room and tonumber(room.Name:match("^Start(%d+)$"))
	return k and Interiors.Origin(k) or nil
end

local function angDiff(a: number, b: number): number return (a - b + math.pi) % (2 * math.pi) - math.pi end
local function yawOf(d: Vector2): number return math.atan2(-d.X, -d.Y) end

local function add(m: Instance)
	if not m:IsA("Model") or list[m] then return end
	local spId = m:GetAttribute("Species")
	local sp = spId and Species[spId]
	local root = m.PrimaryPart
	local o = roomOrigin(m)
	if not sp or not root or not o then return end
	local cf = m:GetPivot()
	local d: D = {
		model = m, root = root, o = o, sp = sp, anim = nil, state = nil, mode = "", modeT = 0, mv = nil, pathT = 0,
		h0 = 0, h1 = 0, yaw = select(2, cf:ToEulerAnglesYXZ()), yawVel = 0, cf = cf, speed = 0, dist = 0, turn = 0, alpha = 0,
		parts = {}, lastPath = nil,
	}
	for _, p in m:GetDescendants() do if p:IsA("BasePart") then table.insert(d.parts, p) end end
	local animFolder = Folder:FindFirstChild("Anim")
	local mod = animFolder and animFolder:FindFirstChild(sp.Rig)
	if mod and mod:IsA("ModuleScript") then
		local ok, A = pcall(require, mod)
		if ok then
			d.anim = A
			local ok2, st = pcall(A.New, m, d)
			if ok2 then d.state = st else warn("[CustomerClient] " .. sp.Rig .. ".New: " .. tostring(st)) d.anim = nil end
		else
			warn("[CustomerClient] " .. sp.Rig .. ": " .. tostring(A))
		end
	end
	list[m] = d
end

local function watchRoom(room: Instance)
	local f = room:WaitForChild("Customers", 30)
	if not f then return end
	for _, m in f:GetChildren() do add(m) end
	f.ChildAdded:Connect(function(m) task.defer(add, m) end)
	f.ChildRemoved:Connect(function(m)
		local d = list[m :: Model]
		if d and d.anim and d.anim.Remove then pcall(d.anim.Remove, d.state) end
		if d and d.crew then d.crew.folder:Destroy() end
		if d and d.fx then d.fx.folder:Destroy() end
		if d and d.bell then d.bell.gui:Destroy() end
		list[m :: Model] = nil
	end)
end
task.spawn(function()
	local interiors = workspace:WaitForChild("Interiors", 60)
	if not interiors then return end
	for _, r in interiors:GetChildren() do task.spawn(watchRoom, r) end
	interiors.ChildAdded:Connect(function(r) task.spawn(watchRoom, r) end)
end)

-- ================================================================ where the root is
local SEATED = { Menu = true, Think = true, MenuDown = true, Signal = true, Wait = true, Smell = true, Eat = true, Drink = true,
	Evaluate = true, React = true, Finish = true, Allergy = true, Rescued = true }
local WALKS = { Walk = true, Enter = true, Leave = true }

local function smooth(u: number): number return u * u * (3 - 2 * u) end

local function place(d: D, dt: number, st: number)
	local m = d.model
	local mode = m:GetAttribute("Mode") or ""
	local modeT = m:GetAttribute("ModeT") or st
	if mode ~= d.mode then d.mode, d.modeT = mode, modeT end
	d.modeT = modeT
	local t = st - d.modeT
	local target = d.yaw
	d.speed, d.turn = 0, 0
	if WALKS[mode] then
		local path = m:GetAttribute("Path")
		if path ~= d.lastPath then
			d.lastPath = path
			d.mv = Nav.Prepare(Nav.Decode(path or ""), m:GetAttribute("PathV") or d.sp.Speed, d.sp.Accel)
			d.dist = d.dist   -- (the gait keeps its phase across legs)
		end
		d.pathT = m:GetAttribute("PathT") or st
		d.h0, d.h1 = m:GetAttribute("H0") or d.yaw, m:GetAttribute("H1") or d.yaw
		if d.mv and #d.mv.pts > 0 then
			local p, s, v, dir, done = Nav.At(d.mv, st - d.pathT)
			local prevS = d.state and d.state.pathS or 0
			if d.state then d.state.pathS = s end
			if s >= prevS then d.dist += (s - prevS) end
			d.speed = v
			target = if st < d.pathT then d.h0 elseif done then d.h1 else yawOf(dir)
			d.cf = CFrame.new(d.o + Vector3.new(p.X, 0, p.Y))
		end
	elseif mode == "Sit" or mode == "Stand" then
		local seat, side = m:GetAttribute("Seat"), m:GetAttribute("Side")
		if typeof(seat) == "CFrame" and typeof(side) == "CFrame" then
			local dur = if mode == "Sit" then d.sp.SitTime else d.sp.StandTime
			local u = math.clamp(t / dur, 0, 1)
			if mode == "Stand" then u = 1 - u end
			local e = smooth(u)
			local pos = side.Position:Lerp(seat.Position, e)
			d.cf = CFrame.new(pos)
			local ys, ye = select(2, side:ToEulerAnglesYXZ()), select(2, seat:ToEulerAnglesYXZ())
			target = ys + angDiff(ye, ys) * smooth(math.clamp(u * 1.4, 0, 1))
			d.yaw = target   -- (the climb owns the turn)
		end
	elseif mode == "Carried" then   -- off the stool onto the ambulance's stretcher, then carried out on it
		local seat, bed = m:GetAttribute("Seat"), d.crewBed
		if typeof(seat) == "CFrame" and bed then
			local C = Cfg.Crew
			local u = st - (m:GetAttribute("CrewLoad") or st)
			local k = smooth(math.clamp((u - C.Hop[1]) / (C.Hop[2] - C.Hop[1]), 0, 1))
			d.cf = CFrame.new(seat.Position:Lerp(bed.Position, k) + Vector3.new(0, math.sin(k * math.pi) * 0.7, 0))
			local ys, yb = select(2, seat:ToEulerAnglesYXZ()), select(2, bed:ToEulerAnglesYXZ())
			target = ys + angDiff(yb, ys) * k
			if k > 0 then d.yaw = target end   -- (it rides the stretcher's turns)
		end
	elseif SEATED[mode] then
		local seat = m:GetAttribute("Seat")
		if typeof(seat) == "CFrame" then
			d.cf = CFrame.new(seat.Position)
			target = select(2, seat:ToEulerAnglesYXZ())
		end
	end
	-- the heading: a spring toward the target, capped at the species' turn rate (no snapping round)
	local diff = angDiff(target, d.yaw)
	local k, c = 60, 2 * math.sqrt(60)
	d.yawVel += (k * diff - c * d.yawVel) * dt
	d.yawVel = math.clamp(d.yawVel, -d.sp.TurnRate * 1.25, d.sp.TurnRate * 1.25)
	d.yaw += d.yawVel * dt
	d.turn = d.yawVel
	d.cf = CFrame.new(d.cf.Position) * CFrame.Angles(0, d.yaw, 0)
	-- fading through the door's glow: in after the leaves give, out over the last steps
	local a = 1
	if mode == "Outside" or mode == "" then
		a = 0
	elseif mode == "Enter" then
		a = math.clamp((st - d.pathT + 0.15) / 0.4, 0, 1)
	elseif mode == "Leave" and d.mv then
		a = math.clamp(1 - ((st - d.pathT) - (d.mv.dur - 0.45)) / 0.4, 0, 1)
	elseif mode == "Carried" then
		a = d.crewAlpha or 1
	end
	d.alpha = a
end


-- ================================================================ the reef ambulance (an allergy rescue)
-- CustomerServer.crewRescue sets CrewPath / CrewT (in), CrewLoad, CrewOutPath / CrewOutT (out) on the diner; two turtle
-- medics (ReplicatedStorage.CustomerRigs.TurtleMedic, animated by Anim.TurtleMedic) carry the stretcher in a line:
-- in, medic A leads at arc s and B follows at s - 2 Gap; out, back the same way, B leads at s + 2 Gap. The stretcher
-- hangs between them (its -Z end always A's), set down by the stool, the diner hops on, up, away.
local CREW = Cfg.Crew

local function polyline(raw: { Vector2 }): any
	local p, arcs = {}, { 0 }
	for _, q in raw do
		if #p == 0 or (q - p[#p]).Magnitude > 1e-3 then table.insert(p, q) end
	end
	if #p < 2 then table.insert(p, (p[1] or Vector2.zero) + Vector2.new(0, 0.01)) end
	for i = 2, #p do arcs[i] = arcs[i - 1] + (p[i] - p[i - 1]).Magnitude end
	return { pts = p, arcs = arcs, total = arcs[#p] }
end

-- the point and heading at arc s, carried on straight past either end
local function along(pl: any, s: number): (Vector2, Vector2)
	local p, a = pl.pts, pl.arcs
	local n = #p
	if s <= 0 then
		local dir = (p[2] - p[1]).Unit
		return p[1] + dir * s, dir
	end
	if s >= pl.total then
		local dir = (p[n] - p[n - 1]).Unit
		return p[n] + dir * (s - pl.total), dir
	end
	for i = 2, n do
		if s <= a[i] then
			local seg = p[i] - p[i - 1]
			return p[i - 1] + seg * ((s - a[i - 1]) / (a[i] - a[i - 1])), seg.Unit
		end
	end
	return p[n], (p[n] - p[n - 1]).Unit
end

local function crewMake(d: D): any?
	local rigs = RS:FindFirstChild("CustomerRigs")
	local tpl = rigs and rigs:FindFirstChild("TurtleMedic")
	local animFolder = Folder:FindFirstChild("Anim")
	local mod = animFolder and animFolder:FindFirstChild("TurtleMedic")
	local room = d.model.Parent and d.model.Parent.Parent
	if not tpl or not mod or not mod:IsA("ModuleScript") or not room then return nil end
	local ok, Anim = pcall(require, mod)
	if not ok then warn("[CustomerClient] TurtleMedic: " .. tostring(Anim)) return nil end
	local folder = Instance.new("Folder")
	folder.Name = "Crew_" .. d.model.Name
	folder.Parent = room
	local cr: any = { folder = folder, Anim = Anim, medics = {}, inKey = nil, outKey = nil }
	for i, key in { "A", "B" } do
		local m = tpl:Clone() :: Model
		m.Name = "Medic" .. key
		m:SetAttribute("Seed", i * 37)
		m.Parent = folder
		local okN, st = pcall(Anim.New, m, {})
		if not okN then warn("[CustomerClient] TurtleMedic.New: " .. tostring(st)) folder:Destroy() return nil end
		cr.medics[key] = { model = m, state = st, yaw = nil, yawVel = 0, dist = 0, last = nil }
	end
	cr.stretcher = Props.Make("Stretcher", folder, "TurtleMedic")
	return cr
end

-- where the crew is this frame; sets d.crewBed (the stretcher's bed, world) and d.crewAlpha for the diner riding it
local function crewStep(d: D, dt: number, st: number, parts: { BasePart }, cfs: { CFrame })
	local m = d.model
	local inS, t0 = m:GetAttribute("CrewPath"), m:GetAttribute("CrewT")
	if type(inS) ~= "string" or type(t0) ~= "number" then return end
	local cr = d.crew
	if cr == nil then
		cr = crewMake(d) or false
		d.crew = cr
	end
	if not cr then return end
	if cr.inKey ~= inS then
		cr.inKey = inS
		local raw = Nav.Decode(inS)
		cr.inPl, cr.inMv = polyline(raw), Nav.Prepare(raw, CREW.Speed, CREW.Accel)
		cr.inEnd = select(2, Nav.At(cr.inMv, cr.inMv.dur + 1))
	end
	local outS, tOut = m:GetAttribute("CrewOutPath"), m:GetAttribute("CrewOutT")
	if type(outS) == "string" and cr.outKey ~= outS then
		cr.outKey = outS
		local raw = Nav.Decode(outS)
		cr.outPl, cr.outMv = polyline(raw), Nav.Prepare(raw, CREW.Speed, CREW.Accel)
		cr.outDoor = cr.outPl.arcs[#cr.outPl.pts - 1]   -- the doorOut point (then the leg outside)
	end
	local loadT = m:GetAttribute("CrewLoad")
	local G = CREW.Gap
	local A, B = cr.medics.A, cr.medics.B
	local pA, pB
	local sA, sB, alphaOf
	local u = if type(loadT) == "number" then st - loadT else -1
	local phase = "In"
	if cr.outPl and type(tOut) == "number" and st >= tOut then
		phase = "Out"
		local _, s = Nav.At(cr.outMv, st - tOut)
		sA, sB = s, s + 2 * G
		pA, pB = along(cr.outPl, sA), along(cr.outPl, sB)
		alphaOf = function(x: number): number return math.clamp((cr.outDoor - x + 0.2) / 0.7, 0, 1) end
	else
		local s = if u >= 0 then cr.inEnd else select(2, Nav.At(cr.inMv, st - t0))
		if u >= 0 then phase = "Load" end
		sA, sB = s, s - 2 * G
		pA, pB = along(cr.inPl, sA), along(cr.inPl, sB)
		alphaOf = function(x: number): number return math.clamp((x - 0.2) / 0.7, 0, 1) end
	end
	-- the load: down, round, on, up (CustomerConfig.Crew)
	local function seg(k: { number }): number return math.clamp((u - k[1]) / (k[2] - k[1]), 0, 1) end
	local grip, squat, heave, height = 1, 0, 0, CREW.Carry
	if phase == "Load" then
		local down, lift = smooth(seg(CREW.Lower)), smooth(seg(CREW.Lift))
		height = CREW.Carry + (CREW.Floor - CREW.Carry) * down * (1 - lift)
		local up = smooth(math.clamp((u - CREW.Turn[1]) / 0.4, 0, 1))
		local grab = smooth(seg(CREW.Grab))
		squat = math.max(down * (1 - up), grab * (1 - lift))
		grip = math.max(1 - smooth(math.clamp((u - CREW.Turn[1]) / 0.25, 0, 1)), grab)
		heave = math.sin(seg(CREW.Lift) * math.pi)
	end
	local o = d.o
	local mid = (pA + pB) / 2
	local axis = pA - pB
	axis = if axis.Magnitude > 1e-3 then axis.Unit else Vector2.new(0, -1)
	-- the medics ride rigidly in the cot's frame (inside its poles: never through them), A at its -Z end, B at +Z,
	-- both facing the way they walk: in, toward A's end; turned round at the load, and out, toward B's
	local back = phase == "Out" or (phase == "Load" and u >= CREW.Turn[1])
	local face = if back then -axis else axis
	pA, pB = mid + axis * G, mid - axis * G
	local walking = (phase ~= "Load")
	local bob = if walking then math.abs(math.sin((A.dist + B.dist) / 2 / 0.55 * math.pi)) * 0.025 else 0
	local sc = CFrame.lookAt(o + Vector3.new(mid.X, height + bob, mid.Y), o + Vector3.new(mid.X + axis.X, height + bob, mid.Y + axis.Y))
	-- the cot and its rider show with medic A: the first through the door coming in, the last going out (keyed to the
	-- cot's middle, A walked a gap alone before / after it; 2026-12-09 test)
	local sAlpha = alphaOf(sA)
	d.crewBed = sc * CFrame.new(0, 0.05, 0) * CFrame.Angles(0, math.pi, 0)
	d.crewAlpha = sAlpha
	if cr.stretcher then
		Props.Place(cr.stretcher, sc, parts, cfs)
		Props.Fade(cr.stretcher, 1 - sAlpha)
	end
	local head = d.cf.Position + Vector3.new(0, 1.6, 0)   -- the diner, for the medics to look at while loading
	for key, md in { A = A, B = B } do
		local p2 = if key == "A" then pA else pB
		local f2 = face
		local pos = o + Vector3.new(p2.X, 0, p2.Y)
		local want = if f2.Magnitude > 1e-3 then math.atan2(-f2.X, -f2.Y) else (md.yaw or 0)
		if md.yaw == nil then md.yaw = want end
		local diff = angDiff(want, md.yaw)
		md.yawVel += (40 * diff - 2 * math.sqrt(40) * md.yawVel) * dt
		md.yawVel = math.clamp(md.yawVel, -4.5, 4.5)
		md.yaw += md.yawVel * dt
		-- the gait runs on distance walked, plus a shuffle while turning on the spot (0.4 studs of steps per radian)
		local speed = 0
		if md.last then
			local step = (pos - md.last).Magnitude + math.abs(md.yawVel) * dt * 0.4
			if step < 3 then md.dist += step speed = step / math.max(dt, 1e-3) end
		end
		md.last = pos
		md.speed = (md.speed or 0) + (speed - (md.speed or 0)) * math.min(1, dt * 8)
		local cf = CFrame.new(pos) * CFrame.Angles(0, md.yaw, 0)
		-- the handles at its end of the stretcher (A: -Z, B: +Z), left / right by which side of it they are
		local z = if key == "A" then -1.24 else 1.24   -- (customer_props_gen.Stretcher: grips 1.12..1.36 on poles at +-0.68)
		local h1, h2 = cf:PointToObjectSpace(sc * Vector3.new(-0.68, 0, z)), cf:PointToObjectSpace(sc * Vector3.new(0.68, 0, z))
		local hands = if h1.X < h2.X then { L = h1, R = h2 } else { L = h2, R = h1 }   -- (its left = -X in its own frame)
		local look = if phase == "Load" then cf:PointToObjectSpace(head) else nil
		local ok, err = pcall(cr.Anim.Step, md.state, {
			cf = cf, speed = md.speed, dist = md.dist, hands = hands, grip = grip, squat = squat, heave = heave,
			look = look, alpha = alphaOf(if key == "A" then sA else sB),
		}, dt, st, parts, cfs)
		if not ok then warn("[CustomerClient] TurtleMedic.Step: " .. tostring(err)) d.crew = false cr.folder:Destroy() return end
	end
end

-- ================================================================ the allergy, drawn (cartoon: hiccup puffs, dizzy stars)
-- Puffs burst from the diner's face at each hiccup of its Allergy clip (peaks at (k + 0.25) / Hiccup s: CustomerSpecies,
-- matching the species' clip); three stars circle its head while it's woozy (Rescued) and on the stretcher until a little
-- after the lift. Meshes: ReplicatedStorage.CustomerProps.TurtleMedic.{Puff, DizzyStar} (customer_props_gen.py).

local function fxProp(fx: any, name: string): any?
	local p = Props.Make(name, fx.folder, "TurtleMedic")
	if not p or not p.parts[1] then
		if p then p.model:Destroy() end
		return nil
	end
	p.size = p.parts[1].Size
	return p
end

local function allergyFx(d: D, st: number, parts: { BasePart }, cfs: { CFrame })
	local mode = d.mode
	local fx = d.fx
	if not fx then
		if mode ~= "Allergy" and mode ~= "Rescued" and mode ~= "Carried" then return end
		local room = d.model.Parent and d.model.Parent.Parent
		if not room then return end
		local folder = Instance.new("Folder")
		folder.Name = "Fx_" .. d.model.Name
		folder.Parent = room
		local body = d.model:FindFirstChild("Body")
		local c = d.model:GetAttribute("Center")
		local top = (if typeof(c) == "Vector3" then c.Y else 1.5) + (if body and body:IsA("BasePart") then body.Size.Y / 2 else 1.5)
		fx = { folder = folder, puffs = {}, stars = {}, hic = 0, top = top, starK = 0, last = st }
		d.fx = fx
	end
	local dt = math.clamp(st - fx.last, 0, 0.1)
	fx.last = st
	-- a hiccup: three puffs out of the face (none for hiccups long past: a late joiner sees only new ones)
	if mode == "Allergy" then
		local t = st - d.modeT
		local hz = d.sp.Hiccup or 1.3
		while (fx.hic + 0.25) / hz <= t do
			local late = t - (fx.hic + 0.25) / hz
			fx.hic += 1
			if late > 0.3 then continue end
			local from = d.cf * (d.sp.Face or Vector3.new(0, fx.top - 0.75, -0.5))
			Sfx.Play("Plip", from, 0.5, 0.75 + math.random() * 0.25)
			for _ = 1, 3 do
				local pf = fxProp(fx, "Puff")
				if not pf then break end
				table.insert(fx.puffs, {
					p = pf, t0 = st, dur = 0.9 + math.random() * 0.35, from = from,
					vel = d.cf:VectorToWorldSpace(Vector3.new((math.random() - 0.5) * 1.4, 0.8 + math.random() * 0.7, -0.9 - math.random() * 0.7)),
					s1 = 0.9 + math.random() * 0.5, spin = math.random() * 6,
				})
			end
		end
	end
	for i = #fx.puffs, 1, -1 do   -- drifting up, slowing, swelling, thinning out
		local q = fx.puffs[i]
		local age = st - q.t0
		local u = age / q.dur
		if u >= 1 then
			q.p.model:Destroy()
			table.remove(fx.puffs, i)
			continue
		end
		local pos = q.from + q.vel * ((1 - math.exp(-2.6 * age)) / 2.6) + Vector3.new(0, 0.25 * age, 0)
		local k = 0.3 + (q.s1 - 0.3) * (1 - (1 - u) ^ 3)
		local part = q.p.parts[1]
		part.Size = q.p.size * k
		part.LocalTransparencyModifier = 1 - d.alpha * (1 - math.clamp((u - 0.35) / 0.65, 0, 1))
		Props.Place(q.p, CFrame.new(pos) * CFrame.Angles(q.spin + age * 1.5, q.spin * 0.7, 0), parts, cfs)
	end
	-- the stars: in while woozy, out a little after the lift
	local loadT = d.model:GetAttribute("CrewLoad")
	local want = mode == "Rescued"
		or (mode == "Carried" and type(loadT) == "number" and st - loadT < Cfg.Crew.Lift[2] + 1.2)
	fx.starK = math.clamp(fx.starK + (if want then dt * 2.5 else -dt * 2), 0, 1)
	if want and #fx.stars == 0 then
		for i = 1, 3 do
			local sp = fxProp(fx, "DizzyStar")
			if sp then fx.stars[i] = sp end
		end
	elseif fx.starK <= 0 and #fx.stars > 0 then
		for _, sp in fx.stars do sp.model:Destroy() end
		table.clear(fx.stars)
	end
	local seated = if mode == "Rescued" or mode == "Carried" then (d.sp.Sink or 0) else 0   -- (those clips sink the body)
	local centre = d.cf.Position + Vector3.new(0, fx.top + 0.12 - seated, 0)
	for i, sp in fx.stars do
		local ang = st * 2.6 + i * math.pi * 2 / 3
		local pos = centre + Vector3.new(math.cos(ang) * 0.62, math.sin(st * 3.1 + i * 2) * 0.08, math.sin(ang) * 0.62)
		local part = sp.parts[1]
		local k = fx.starK * (1 + 0.12 * math.sin(st * 7 + i))
		part.Size = sp.size * math.max(k, 0.01)
		part.LocalTransparencyModifier = 1 - d.alpha
		Props.Place(sp, CFrame.new(pos) * CFrame.Angles(0, -ang, 0) * CFrame.Angles(0, 0, st * 5 + i), parts, cfs)
	end
end

-- ================================================================ ready to order (2026-12-10)
-- The user: a symbol over the diners waving at you, to say they have picked their food. While the mode is Signal a dark
-- disc with the service bell (the cooking board's own icon) floats over the head: it grows in,
-- bobs, and the bell rings every couple of seconds (a kick, then a damped swing). On top of everything, so it reads across
-- the room; gone the moment the order is taken (the server's next mode is Wait).
local Board = require(script.Parent:WaitForChild("Cooking"):WaitForChild("Board")) :: any
local UI = require(game:GetService("ReplicatedStorage"):WaitForChild("UITheme")) :: any
local BELL_EVERY, POP = 1.8, 0.35
-- the diners whose E prompt this player sees (2026-12-10, the user: "over the bells I can't see to press E"): their bell, and
-- a table-mate's within NEAR studs, shrink away while it shows and come back after
local PPS = game:GetService("ProximityPromptService")
local promptOn: { [Model]: BasePart } = {}
PPS.PromptShown:Connect(function(pp: ProximityPrompt)
	local m = pp.Name == "CustomerPrompt" and pp:FindFirstAncestorWhichIsA("Model")
	local at = pp.Parent
	local root = at and at.Parent
	if m and root and root:IsA("BasePart") then promptOn[m] = root end
end)
PPS.PromptHidden:Connect(function(pp: ProximityPrompt)
	local m = pp:FindFirstAncestorWhichIsA("Model")
	if m then promptOn[m] = nil end
end)
local NEAR = 5
local function promptNear(d: D): boolean
	for m, root in promptOn do
		if not m.Parent then promptOn[m] = nil
		elseif (root.Position - d.root.Position).Magnitude < NEAR then return true end
	end
	return false
end

local function bellStep(d: D, st: number)
	local b = d.bell
	if d.mode == "Signal" and not b then
		local body = d.model:FindFirstChild("Body")
		local c = d.model:GetAttribute("Center")
		local top = (if typeof(c) == "Vector3" then c.Y else 1.5) + (if body and body:IsA("BasePart") then body.Size.Y / 2 else 1.5)
		local gui = Instance.new("BillboardGui")
		gui.Name = "OrderBell_" .. d.model.Name
		gui.Size, gui.AlwaysOnTop, gui.LightInfluence, gui.MaxDistance, gui.ResetOnSpawn = UDim2.new(1.1, 16, 1.35, 20), true, 0, 45, false   -- (+ px: still readable across the room)
		gui.Adornee = d.root
		local scale = Instance.new("UIScale")
		scale.Scale = 0
		scale.Parent = gui
		local ball = Instance.new("Frame")
		ball.AnchorPoint, ball.Position, ball.Size, ball.ZIndex = Vector2.new(0.5, 0), UDim2.fromScale(0.5, 0), UDim2.fromScale(1, 0.8125), 2
		ball.BackgroundColor3, ball.BorderSizePixel = UI.Color.deck, 0
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(1, 0)
		corner.Parent = ball
		ball.Parent = gui
		local icon = Board.Icon(ball, "Bell", 0, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.8, 0.8), ZIndex = 3 })
		gui.Parent = player:WaitForChild("PlayerGui")
		b = { gui = gui, scale = scale, icon = icon, top = top, t0 = st, out = nil :: number?, vis = 1, last = st }
		d.bell = b
	end
	if not b then return end
	if d.mode ~= "Signal" and not b.out then b.out = st end
	local k
	if b.out then   -- (shrinks away fast, then goes)
		k = 1 - math.clamp((st - b.out) / 0.15, 0, 1)
		if k <= 0 then
			b.gui:Destroy()
			d.bell = nil
			return
		end
	else
		k = 1 - (1 - math.clamp((st - b.t0) / POP, 0, 1)) ^ 3
	end
	-- (out of the way of an E prompt, and gone while the player stands close to its diner: 2026-12-10, the user: the bell
	-- is for spotting who's ready from across the room; shrinks in 0.15 s, comes back the same on walking off)
	local ch = player.Character
	local me = ch and ch:FindFirstChild("HumanoidRootPart") :: BasePart?
	local close = me ~= nil and (me.Position - d.root.Position).Magnitude < 9
	b.vis = math.clamp(b.vis + ((close or promptNear(d)) and -1 or 1) * (st - b.last) / 0.15, 0, 1)
	b.last = st
	local ring = (st - b.t0 - POP) % BELL_EVERY   -- (time since this ring started)
	local swing = math.exp(-ring * 5)
	b.icon.Rotation = 18 * math.sin(ring * 26) * swing
	b.scale.Scale = k * b.vis * (1 + 0.08 * math.exp(-ring * 9))
	local bob = 0.08 * math.sin(st * 2.4)
	b.gui.StudsOffsetWorldSpace = d.cf.Position + Vector3.new(0, b.top + 1.35 + bob, 0) - d.root.Position
end

-- ================================================================ the frame
local function cameraRoom(): Vector3?
	local cp = cam.CFrame.Position
	if cp.Y > Interiors.FloorY + 40 then return nil end   -- not under the lagoon: no room in view
	return cp
end

RunService.RenderStepped:Connect(function(dt: number)
	dt = math.min(dt, 1 / 15)
	local cp = cameraRoom()
	if not cp then return end
	local st = workspace:GetServerTimeNow()
	local parts, cfs = {}, {}
	for m, d in list do
		if (d.o - cp).Magnitude > 45 then continue end   -- another room
		if not m.Parent then
			if d.crew then d.crew.folder:Destroy() end
			if d.fx then d.fx.folder:Destroy() end
			if d.bell then d.bell.gui:Destroy() end
			list[m] = nil
			continue
		end
		crewStep(d, dt, st, parts, cfs)
		place(d, dt, st)
		if d.anim and d.state then
			local ok, err = pcall(d.anim.Step, d.state, d, dt, st, parts, cfs)
			if not ok then
				warn("[CustomerClient] animate: " .. tostring(err))
				d.anim = nil
			end
		else   -- a stand-in body: placed, a small bob while walking
			table.insert(parts, d.root)
			table.insert(cfs, d.cf)
			-- lihfolk-ignore: findfirstchild-chain (a `::` cast, checked on the next line)
			local proxy = m:FindFirstChild("Proxy") :: BasePart?
			if proxy then
				table.insert(parts, proxy)
				table.insert(cfs, d.cf * CFrame.new(0, d.sp.Radius + math.abs(math.sin(d.dist * 2.4)) * 0.25, 0))
			end
		end
		allergyFx(d, st, parts, cfs)
		bellStep(d, st)
		local lt = 1 - d.alpha
		for _, p in d.parts do
			if p.LocalTransparencyModifier ~= lt then p.LocalTransparencyModifier = lt end
		end
	end
	if #parts > 0 then workspace:BulkMoveTo(parts, cfs, Enum.BulkMoveMode.FireCFrameChanged) end
end)

-- ================================================================ prompts that only show when they make sense
local function holdingDish(): boolean
	local ch = player.Character
	local t = ch and ch:FindFirstChildOfClass("Tool")
	return t ~= nil and t:GetAttribute("CustDish") == true
end
task.spawn(function()
	while true do
		task.wait(0.2)
		local interior = player:GetAttribute("Interior")
		local interiors = workspace:FindFirstChild("Interiors")
		local room = interior and interiors and interiors:FindFirstChild(interior)
		if not room then continue end
		local k = tonumber(room.Name:match("^Start(%d+)$"))
		local ch = player.Character
		local r = ch and ch:FindFirstChild("HumanoidRootPart")
		if not k or not r or not r:IsA("BasePart") then continue end
		local o = Interiors.Origin(k)
		local pass = nil
		for _, s in room:GetChildren() do
			if s:IsA("BasePart") and s:GetAttribute("Kind") == "Pass" then pass = s break end
		end
		local dining = pass == nil or (r.Position.Z - o.Z) < (pass.Position.Z - o.Z) + 0.6
		local hold = holdingDish()
		local dishes = room:FindFirstChild("Dishes")
		for _, d in dishes and dishes:GetChildren() or {} do
			for _, pp in d:GetDescendants() do
				if pp:IsA("ProximityPrompt") and pp.Name == "TakeDish" then pp.Enabled = dining and not hold end
			end
		end
		local custs = room:FindFirstChild("Customers")
		for _, m in custs and custs:GetChildren() or {} do
			local pp = m:FindFirstChild("CustomerPrompt", true)
			if pp and pp:IsA("ProximityPrompt") and m:GetAttribute("Mode") == "Wait" then pp.Enabled = hold end
		end
		local bills = room:FindFirstChild("CustomerDishes")   -- coin piles: no Collect while a dish is in hand (E serves)
		for _, m in bills and bills:GetChildren() or {} do
			local pp = m:FindFirstChild("CollectCoins", true)
			-- (2026-12-14) payee only, or this loop re-enables what TableCoins.client hid from everyone else
			if pp and pp:IsA("ProximityPrompt") and not m:GetAttribute("Collected") then pp.Enabled = not hold and m:GetAttribute("Payee") == player.UserId end
		end
	end
end)
