--!strict
-- BoatTemplateBuilder (Studio only): assembles boat templates from the Blender meshes. The rowboat's data is this
-- module itself (M); other boats pass a spec from ServerStorage.Generated (BuildFromSpec).
-- Blender coordinates (metres, X = bow, Y = port, Z = up) -> Root (studs, -Z = bow, +X = starboard).
-- Usage: require(...).Build(meshes, rootCF)  ; meshes = {Body=, Oar_Port=, ...} already placed around rootCF
--        require(...).Rebuild()               ; rebuilds ServerStorage.BoatTemplates.StarterRowboat from its own meshes
local Configs = require(game.ReplicatedStorage.Boats.BoatConfig)

local M = {}
M.S = 4                 -- studs per metre
M.ORIGIN_Z = 0.2        -- Root height above the keel (m)
function M.B(x, y, z) return Vector3.new(-y * M.S, (z - M.ORIGIN_Z) * M.S, -x * M.S) end
local B = M.B

-- data from Blender
M.PIVOT = {Oar_Port = {-0.051, 0.6123, 0.4575}, Oar_Starboard = {-0.051, -0.6123, 0.4575}}
M.OAR_DROP = math.rad(14.6)
M.OAR_OUT, M.OAR_IN, M.GRIP_IN = 1.3, 0.7, 0.6
M.SEAT = {-0.6, 0, 0.27}
M.LANTERN = {1.395, 0, 0.755}
M.ANCHOR_TOP = {1.13, 0.31, 0.5}     -- stowed anchor hangs on the port bow

-- gloomy, weathered palette
M.COLORS = {
	Body = Color3.fromRGB(80, 60, 45), Oar_Port = Color3.fromRGB(90, 68, 50), Oar_Starboard = Color3.fromRGB(90, 68, 50),
	Hull = Color3.fromRGB(76, 57, 43), Trim = Color3.fromRGB(54, 40, 30), Deck = Color3.fromRGB(96, 77, 57),
	Oar_Port_Leather = Color3.fromRGB(42, 29, 21), Oar_Starboard_Leather = Color3.fromRGB(42, 29, 21),
	Oarlock_Port = Color3.fromRGB(66, 68, 70), Oarlock_Starboard = Color3.fromRGB(66, 68, 70),
	Lantern_Metal = Color3.fromRGB(78, 62, 38), Lantern_Glass = Color3.fromRGB(235, 214, 176), Lantern_Flame = Color3.fromRGB(255, 160, 72),
	Anchor = Color3.fromRGB(46, 47, 50), Rope = Color3.fromRGB(70, 60, 45),
}

local function hb(u)
	if u <= 0.45 then return 0.43 + 0.19 * math.sin(math.pi / 2 * u / 0.45) end
	local v = math.min((u - 0.45) / 0.55, 1)
	return 0.02 + 0.6 * math.cos(math.pi / 2 * v)
end
local function sheer(u)
	local a = math.max(0, 0.42 - u) / 0.42
	local f = math.max(0, u - 0.42) / 0.58
	return 0.40 + 0.05 * a * a + 0.21 * f * f
end
M.hb = hb

-- hull half widths (studs) stern -> bow, for the water mask
function M.HullWidths(n)
	local t = {}
	for i = 0, n - 1 do
		local u = i / (n - 1)
		t[i + 1] = hb(u) * M.S
	end
	return t
end

local function inv(p, name, size, cf)
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Transparency = 1
	p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = false, false, false, false
	p.Massless = true
	return p
end

local function oarFrame(S, name)
	local pv = S.PIVOT[name]
	local side = name == "Oar_Port" and 1 or -1        -- Blender Y
	local out = Vector3.new(0, side * math.cos(S.OAR_DROP), -math.sin(S.OAR_DROP))
	local P = Vector3.new(pv[1], pv[2], pv[3])
	local tip = P + out * S.OAR_OUT
	local grip = P - out * S.GRIP_IN
	local handle = P - out * S.OAR_IN
	return B(P.X, P.Y, P.Z), B(tip.X, tip.Y, tip.Z), B(grip.X, grip.Y, grip.Z), B(handle.X, handle.Y, handle.Z)
end

-- small low-poly anchor (iron), returns the shank (main part); top of the ring = origin of `topCF`
local function buildAnchor(model, topCF)
	local col = M.COLORS.Anchor
	local parts = {}
	local K = 0.7   -- overall anchor scale
	local function p(name, size, localCF)
		local x = Instance.new("Part")
		x.Name = name
		x.Size = size * K
		x.CFrame = topCF * (localCF - localCF.Position + localCF.Position * K)
		x.Color = col
		x.Material = Enum.Material.Metal
		x.Reflectance = 0
		x.CanCollide, x.CanQuery, x.CanTouch = false, false, false
		x.Massless = true
		table.insert(parts, x)
		return x
	end
	local shank = p("AnchorShank", Vector3.new(0.16, 1.5, 0.16), CFrame.new(0, -1.0, 0))
	-- square ring
	p("AnchorRing", Vector3.new(0.07, 0.07, 0.36), CFrame.new(0, -0.02, 0))
	p("AnchorRing", Vector3.new(0.07, 0.07, 0.36), CFrame.new(0, -0.3, 0))
	p("AnchorRing", Vector3.new(0.07, 0.35, 0.07), CFrame.new(0, -0.16, 0.16))
	p("AnchorRing", Vector3.new(0.07, 0.35, 0.07), CFrame.new(0, -0.16, -0.16))
	-- stock (crossbar), perpendicular to the flukes
	p("AnchorStock", Vector3.new(0.7, 0.11, 0.11), CFrame.new(0, -0.42, 0))
	-- arms + flukes
	for s = -1, 1, 2 do
		local arm = CFrame.new(0, -1.62, s * 0.24) * CFrame.Angles(s * math.rad(-55), 0, 0)
		p("AnchorArm", Vector3.new(0.14, 0.62, 0.14), arm)
		p("AnchorFluke", Vector3.new(0.07, 0.34, 0.3), arm * CFrame.new(0, 0.3, s * 0.06) * CFrame.Angles(s * math.rad(20), 0, 0))
	end
	p("AnchorCrown", Vector3.new(0.18, 0.18, 0.3), CFrame.new(0, -1.78, 0))
	for _, x in parts do
		x.Parent = model
		if x ~= shank then
			local w = Instance.new("WeldConstraint"); w.Part0 = shank; w.Part1 = x; w.Parent = x
		end
	end
	return shank
end

-- the rowboat's fish chest: boards and iron straps in the stern behind the rower, its lid hinged on the transom side.
-- The other boats have theirs modelled in Blender (spec.STORAGE and the mover "Lid").
local function buildChest(model, root)
	local W, D, H = 1.9, 1.0, 0.72                                 -- outside, without the lid
	local base = root.CFrame * CFrame.new(0, -0.37, 4.85)           -- bottom centre, on the floorboards; -Z = the front
	local wood = {Color3.fromRGB(104, 82, 59), Color3.fromRGB(95, 74, 53), Color3.fromRGB(110, 88, 64)}
	local iron = M.COLORS.Anchor
	local function p(name, size, cf, color, main)
		local x = Instance.new("Part")
		x.Name = name
		x.Size, x.CFrame, x.Color = size, base * cf, color
		x.Material = Enum.Material.SmoothPlastic
		x.TopSurface, x.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
		x.CanCollide, x.CanQuery, x.CanTouch = false, false, false
		x.Massless = true
		x.Parent = model
		if main then
			local w = Instance.new("WeldConstraint"); w.Part0 = main; w.Part1 = x; w.Parent = x
		end
		return x
	end
	for i = 0, 1 do   -- two boards to a side
		local h = H / 2
		local y = h * (i + 0.5)
		for k = -1, 1, 2 do
			p("Chest", Vector3.new(W, h - 0.02, 0.1), CFrame.new(0, y, k * (D / 2 - 0.05)), wood[(i + k) % 3 + 1], root)
			p("Chest", Vector3.new(0.1, h - 0.02, D - 0.2), CFrame.new(k * (W / 2 - 0.05), y, 0), wood[(i + k + 1) % 3 + 1], root)
		end
	end
	p("ChestInside", Vector3.new(W - 0.2, 0.06, D - 0.2), CFrame.new(0, 0.34, 0), Color3.fromRGB(50, 39, 29), root)
	local lid = p("Lid", Vector3.new(W + 0.08, 0.1, D + 0.08), CFrame.new(0, H + 0.05, 0), wood[1])
	p("LidBoard", Vector3.new(W + 0.04, 0.08, D * 0.56), CFrame.new(0, H + 0.13, 0), wood[3], lid)
	for k = -1, 1, 2 do
		p("ChestIron", Vector3.new(0.13, H, 0.03), CFrame.new(k * 0.6, H / 2, -D / 2 - 0.01), iron, root)
		p("LidIron", Vector3.new(0.13, 0.03, D * 0.56 + 0.04), CFrame.new(k * 0.6, H + 0.18, 0), iron, lid)
		p("LidIron", Vector3.new(0.13, 0.13, 0.03), CFrame.new(k * 0.6, H + 0.045, -D / 2 - 0.05), iron, lid)
		p("ChestRope", Vector3.new(0.06, 0.07, 0.4), CFrame.new(k * (W / 2 + 0.03), H * 0.62, 0), M.COLORS.Rope, root)
	end
	p("LidIron", Vector3.new(0.16, 0.24, 0.04), CFrame.new(0, H, -D / 2 - 0.06), iron, lid)
	local hinge = base * CFrame.new(0, H, D / 2) * CFrame.Angles(0, math.rad(90), 0)
	local m = Instance.new("Motor6D")
	m.Name = "Motor_Lid"
	m.Part0, m.Part1 = root, lid
	m.C0 = root.CFrame:ToObjectSpace(hinge)
	m.C1 = lid.CFrame:ToObjectSpace(hinge)
	m:SetAttribute("Kind", "Lid")
	m.Parent = root
	local a = Instance.new("Attachment")
	a.Name = "Storage"
	a.Parent = root
	a.WorldPosition = base * Vector3.new(0, H + 0.18, 0)
	model:SetAttribute("StorageKind", "Chest")
	return base * CFrame.new(0, (H + 0.17) / 2, 0), Vector3.new(W, H + 0.17, D)
end

-- spec: a boat's build data (ServerStorage.Generated.<Boat>Assets); nil = the rowboat (this module's own values)
function M.Build(meshes, rootCF, name, spec)
	local S = spec or M
	local bt = S.TYPE or "StarterRowboat"
	local cfg = Configs[bt]
	local model = Instance.new("Model")
	model.Name = name or bt
	model:SetAttribute("BoatType", bt)

	local root = Instance.new("Part")
	inv(root, "Root", Vector3.new(cfg.Beam, 1.6, cfg.Length), rootCF)
	root.Massless = false
	root.RootPriority = 127
	root.CustomPhysicalProperties = PhysicalProperties.new(cfg.Mass / (cfg.Beam * 1.6 * cfg.Length), 0.4, 0.1, 1, 1)
	root.Parent = model
	model.PrimaryPart = root
	local att = Instance.new("Attachment"); att.Name = "BoatCenter"; att.Parent = root
	local vf = Instance.new("VectorForce")
	vf.Name = "BoatForce"; vf.Attachment0 = att; vf.RelativeTo = Enum.ActuatorRelativeTo.World
	vf.ApplyAtCenterOfMass = true; vf.Force = Vector3.zero; vf.Parent = root
	local tq = Instance.new("Torque")
	tq.Name = "BoatTorque"; tq.Attachment0 = att; tq.RelativeTo = Enum.ActuatorRelativeTo.World
	tq.Torque = Vector3.zero; tq.Parent = root

	local function weld(p)
		local w = Instance.new("WeldConstraint"); w.Part0 = root; w.Part1 = p; w.Parent = p
	end

	-- visual meshes
	for n, p in meshes do
		p.Name = n
		p.Anchored = false
		p.Massless = true
		p.CanCollide = false
		p.CanTouch = false
		p.CanQuery = (n == "Body" or n == "Hull" or n == "Hull2")
		p.Color = S.COLORS[n] or p.Color
		p.Material = Enum.Material.SmoothPlastic
		p.Reflectance = 0
		if n:find("Oarlock") or n == "Lantern_Metal" then p.Material = Enum.Material.Metal end
		if n == "Lantern_Glass" then p.Material = Enum.Material.SmoothPlastic; p.Transparency = 0.5; p.CastShadow = false end
		if n == "Glass" then p.Transparency = 0.72; p.CastShadow = false end   -- window panes
		if n == "Lantern_Flame" then p.Material = Enum.Material.Neon; p.CastShadow = false end
		for _, c in p:GetChildren() do if not c:IsA("Bone") then c:Destroy() end end   -- a soft sail keeps its bones
		p.Parent = model
		if n:find("_Leather") then
			-- leather collars ride on their oar
			local oar = meshes[n:gsub("_Leather", "")]
			local w = Instance.new("WeldConstraint"); w.Part0 = oar; w.Part1 = p; w.Parent = p
		elseif n ~= "Oar_Port" and n ~= "Oar_Starboard" and not (S.MOVERS and S.MOVERS[n]) then
			weld(p)
		end
	end

	-- motor rig (spec.MOVERS): moving meshes on Motor6Ds that BoatClient turns. Kind "Steer" = an outboard / rudder that
	-- swings about the vertical through Pivot; "Spin" = a propeller spinning about the fore-and-aft axis; "Wheel" = the
	-- helm wheel turning about its axle (the root's fore-and-aft axis tilted up by Tilt degrees). On = the part it rides
	-- on (a prop on its outboard), else Root; "Lid" = the fish storage's lid on its hinge, turned by Yaw. The C0 / C1 frames are aligned with Root, so a Transform turns about Root's axes.
	for n, mv in S.MOVERS or {} do
		local part = meshes[n]
		local p0 = mv.On and meshes[mv.On] or root
		local pivot = rootCF * CFrame.new(B(mv.Pivot[1], mv.Pivot[2], mv.Pivot[3])) * CFrame.Angles(math.rad(mv.Tilt or 0), math.rad(mv.Yaw or 0), 0)
		local m = Instance.new("Motor6D")
		m.Name = "Motor_" .. n
		m.Part0, m.Part1 = p0, part
		m.C0 = p0.CFrame:ToObjectSpace(pivot)
		m.C1 = part.CFrame:ToObjectSpace(pivot)
		m:SetAttribute("Kind", mv.Kind)
		m.Parent = p0 == root and root or part
	end
	if S.STORAGE then   -- the fish storage: "Chest" or "Freezer", opened at the middle of its lid
		local a = Instance.new("Attachment")
		a.Name = "Storage"
		a.Position = B(S.STORAGE.Pos[1], S.STORAGE.Pos[2], S.STORAGE.Pos[3])
		a.Parent = root
		model:SetAttribute("StorageKind", S.STORAGE.Kind)
	end
	-- closed rooms below deck: a warm lamp each, and the volume where BoatCabin takes the camera inside
	for _, p in S.LAMPS or {} do
		local a = Instance.new("Attachment"); a.Name = "CabinLamp"; a.Position = p; a.Parent = root
		local l = Instance.new("PointLight")
		l.Range, l.Brightness, l.Color, l.Shadows = 10, 0.9, Color3.fromRGB(255, 176, 104), true
		l.Parent = a
	end
	for _, c in S.CABINS or {} do
		local p = Instance.new("Part")
		inv(p, "Cabin", c[1], rootCF * CFrame.new(c[2]))
		p.Parent = model
		weld(p)
	end
	-- hand targets for the helm pose (spec.GRIPS: {name, part it rides on, Blender position}); parent first, then place
	for _, g in S.GRIPS or {} do
		local a = Instance.new("Attachment")
		a.Name = g[1]
		a.Parent = g[2] and meshes[g[2]] or root
		a.WorldCFrame = rootCF * CFrame.new(B(g[3][1], g[3][2], g[3][3]))
	end

	-- oars on Motor6Ds (pivot = oarlock); motor boats have none
	for _, n in {"Oar_Port", "Oar_Starboard"} do
		local oar = meshes[n]
		if not oar then continue end
		local pv, tip, grip = oarFrame(S, n)
		local m = Instance.new("Motor6D")
		m.Name = "OarMotor_" .. (n == "Oar_Port" and "Port" or "Starboard")
		m.Part0 = root; m.Part1 = oar
		m.C0 = CFrame.new(pv)
		m.C1 = oar.CFrame:ToObjectSpace(rootCF * CFrame.new(pv))
		m:SetAttribute("Side", n == "Oar_Port" and -1 or 1)
		m:SetAttribute("RestDir", (tip - pv).Unit)
		m.Parent = root
		-- parent first, then place (WorldCFrame of an unparented attachment is meaningless)
		local g = Instance.new("Attachment"); g.Name = "Grip"; g.Parent = oar
		g.WorldCFrame = CFrame.new(rootCF * grip) * rootCF.Rotation
		local b = Instance.new("Attachment"); b.Name = "BladeTip"; b.Parent = oar
		b.WorldCFrame = CFrame.new(rootCF * tip) * rootCF.Rotation
	end

	-- rower / helm seat (facing the bow); SEAT[2] = sideways offset (a tiller driver sits beside the engine)
	local seat = Instance.new("VehicleSeat")
	inv(seat, S.DRIVE == "Motor" and "HelmSeat" or "RowerSeat", Vector3.new(2, 0.3, 1.6),
		rootCF * CFrame.new(B(S.SEAT[1], S.SEAT[2] or 0, S.SEAT[3]) - Vector3.new(0, 0.15, 0)))   -- top flush with the thwart (R6 legs rest on the seat top)
	seat.MaxSpeed, seat.Torque, seat.TurnSpeed = 0, 0, 0
	seat.HeadsUpDisplay = false
	seat.Parent = model
	weld(seat)

	-- lantern light: lights the way ahead + a warm glow around the boat
	local L = S.LANTERN
	local lp = Instance.new("Part")
	local lpos = rootCF * B(L[1], L[2], L[3])
	inv(lp, "LanternLight", Vector3.new(0.2, 0.2, 0.2), CFrame.lookAt(lpos, lpos + rootCF.LookVector - rootCF.UpVector * 0.12))
	lp.Parent = model
	weld(lp)
	local glow = Instance.new("PointLight")
	glow.Name = "Glow"; glow.Range = 14; glow.Brightness = 1.2; glow.Color = Color3.fromRGB(255, 164, 82); glow.Shadows = true
	glow.Parent = lp
	local beam = Instance.new("SpotLight")
	beam.Name = "Beam"; beam.Face = Enum.NormalId.Front; beam.Angle = 68; beam.Range = 48; beam.Brightness = 2.2
	beam.Color = Color3.fromRGB(255, 190, 122); beam.Shadows = true
	beam.Parent = lp

	-- effect points (in Root)
	local function rootAtt(nm, pos, dir)
		local a = Instance.new("Attachment"); a.Name = nm
		if dir then
			local up = dir.Unit
			local r = up:Cross(Vector3.zAxis)
			if r.Magnitude < 0.1 then r = Vector3.xAxis end
			a.CFrame = CFrame.fromMatrix(pos, r.Unit, up)
		else
			a.Position = pos
		end
		a.Parent = root
		return a
	end
	rootAtt("BowSplash_L", B(1.12, 0.32, 0.08), Vector3.new(-0.75, 0.65, -0.35))
	rootAtt("BowSplash_R", B(1.12, -0.32, 0.08), Vector3.new(0.75, 0.65, -0.35))
	rootAtt("SternWake", B(-1.55, 0, 0.05))
	local ropeStart = rootAtt("RopeStart", cfg.BowPoint)

	-- anchor: hangs on the port bow, Motor6D lets clients animate it down to the seabed
	local A = S.ANCHOR_TOP
	local topCF = rootCF * CFrame.new(B(A[1], A[2], A[3]))
	local shank = buildAnchor(model, topCF)
	local am = Instance.new("Motor6D")
	am.Name = "AnchorMotor"
	am.Part0 = root; am.Part1 = shank
	am.C0 = rootCF:ToObjectSpace(topCF)
	am.C1 = shank.CFrame:ToObjectSpace(topCF)
	am.Parent = root
	local ropeEnd = Instance.new("Attachment"); ropeEnd.Name = "RopeEnd"; ropeEnd.Parent = shank
	ropeEnd.WorldCFrame = topCF * CFrame.new(0, -0.11, 0)
	local rope = Instance.new("Beam")
	rope.Name = "AnchorRope"
	rope.Attachment0 = ropeStart; rope.Attachment1 = ropeEnd
	rope.Width0, rope.Width1 = 0.09, 0.09
	rope.Color = ColorSequence.new(M.COLORS.Rope)
	rope.Transparency = NumberSequence.new(0)
	rope.LightInfluence = 1
	rope.LightEmission = 0
	rope.FaceCamera = true
	rope.Segments = 12
	rope.Parent = root

	-- collision: floor + sides + transom (simple boxes, cheap and reliable)
	local cfold = Instance.new("Folder"); cfold.Name = "Collision"; cfold.Parent = model
	local function cbox(nm, size, cf)
		local p = Instance.new("Part")
		inv(p, nm, size, rootCF * cf)
		p.CanCollide = true
		p.Parent = cfold
		weld(p)
	end
	if S.COLLISION then
		for _, c in S.COLLISION do cbox(c[1], c[2], c[4] and CFrame.lookAt(c[3], c[4], c[5] or Vector3.yAxis) or CFrame.new(c[3])) end
		return model
	end
	cbox("Floor", Vector3.new(2.7, 0.43, 9.8), CFrame.new(B(-0.27, 0, 0.054)))
	local xsP = {-1.5, -0.6, 0.3, 0.9, 1.52}
	for sgn = -1, 1, 2 do
		for i = 1, #xsP - 1 do
			local x0, x1 = xsP[i], xsP[i + 1]
			local u0, u1 = (x0 + 1.5) / 3, math.min((x1 + 1.5) / 3, 1)
			local y0, y1 = hb(u0) - 0.03, hb(u1) - 0.03
			local ztop = (sheer(u0) + sheer(u1)) / 2 + 0.01
			local zb = 0.03
			local a = B(x0, sgn * y0, (ztop + zb) / 2)
			local b = B(x1, sgn * y1, (ztop + zb) / 2)
			cbox("Side", Vector3.new(0.3, (ztop - zb) * M.S, (b - a).Magnitude + 0.25), CFrame.lookAt((a + b) / 2, b))
		end
	end
	cbox("Transom", Vector3.new(0.86 * M.S, 0.4 * M.S, 0.3), CFrame.new(B(-1.49, 0, 0.24)))
	local at, size = buildChest(model, root)
	cbox("Storage", size, rootCF:ToObjectSpace(at))

	return model
end

local MESHES = {"Hull", "Trim", "Deck", "Oar_Port", "Oar_Starboard", "Oar_Port_Leather", "Oar_Starboard_Leather",
	"Oarlock_Port", "Oarlock_Starboard", "Lantern_Metal", "Lantern_Glass", "Lantern_Flame"}

-- bounding box centres of the exported meshes in Blender (boat_v2_meta.json)
M.CENTERS = {
	Hull = {0.0702, 0, 0.305}, Trim = {0.0768, 0, 0.2977}, Deck = {0.0151, 0, 0.3576},
	Oar_Port = {-0.051, 0.9017, 0.3861}, Oar_Starboard = {-0.051, -0.9017, 0.3861},
	Oar_Port_Leather = {-0.051, 0.6123, 0.4575}, Oar_Starboard_Leather = {-0.051, -0.6123, 0.4575},
	Oarlock_Port = {-0.051, 0.6123, 0.4667}, Oarlock_Starboard = {-0.051, -0.6123, 0.4667},
	Lantern_Metal = {1.3947, 0, 0.7839}, Lantern_Glass = {1.3947, 0, 0.7596}, Lantern_Flame = {1.3947, 0, 0.7536},
}
-- imported FBX meshes: local X = Blender -X, Y = up, Z = Blender Y, 100 studs per metre
M.IMPORT_R = CFrame.fromMatrix(Vector3.zero, Vector3.new(0, 0, 1), Vector3.new(0, 1, 0), Vector3.new(-1, 0, 0))
M.IMPORT_SCALE = 100

-- build the template straight from an inserted FBX model (replaces ServerStorage.BoatTemplates.StarterRowboat)
function M.FromImport(imp)
	local folder = game.ServerStorage.BoatTemplates
	local rootCF = CFrame.new(0, 50, 0)
	local meshes = {}
	for _, d in imp:GetDescendants() do
		if d:IsA("MeshPart") then
			local n = d.Name:gsub("^X_", ""):gsub("%.%d+$", "")
			local c = M.CENTERS[n]
			if c then
				d.Size = d.Size * (M.S / M.IMPORT_SCALE)
				d.CFrame = rootCF * CFrame.new(B(c[1], c[2], c[3])) * M.IMPORT_R
				meshes[n] = d
			end
		end
	end
	for _, n in MESHES do assert(meshes[n], "missing mesh " .. n) end
	local old = folder:FindFirstChild("StarterRowboat")
	if old then old:Destroy() end
	local model = M.Build(meshes, rootCF)
	model.Parent = folder
	M.MakePreview(model)
	return model
end

-- rebuild the template from the meshes already inside it (keeps their exact placement)
function M.Rebuild()
	local folder = game.ServerStorage.BoatTemplates
	local old = folder:FindFirstChild("StarterRowboat")
	assert(old, "no template to rebuild")
	local rootCF = old.PrimaryPart.CFrame
	-- oars: take their rest placement from the motors, not from any posed CFrame
	local meshes = {}
	for _, n in MESHES do
		local src = old:FindFirstChild(n)
		local c = src:Clone()
		c:ClearAllChildren()
		local mot = old.PrimaryPart:FindFirstChild("OarMotor_" .. (n == "Oar_Port" and "Port" or "Starboard"))
		if (n == "Oar_Port" or n == "Oar_Starboard") and mot then
			c.CFrame = rootCF * mot.C0 * mot.C1:Inverse()
		end
		meshes[n] = c
	end
	local model = M.Build(meshes, rootCF)
	old:Destroy()
	model.Parent = folder
	M.MakePreview(model)
	return model
end

-- visual-only copy for the Your Boats menu (clients can't see ServerStorage)
function M.MakePreview(model)
	local previews = game.ReplicatedStorage.Boats:FindFirstChild("Previews") or Instance.new("Folder")
	previews.Name = "Previews"
	previews.Parent = game.ReplicatedStorage.Boats
	local pv = previews:FindFirstChild(model.Name)
	if pv then pv:Destroy() end
	pv = Instance.new("Model")
	pv.Name = model.Name
	for _, d in model:GetChildren() do
		if d:IsA("BasePart") and d.Transparency < 1 then
			local c = d:Clone()
			c:ClearAllChildren()
			c.Anchored = true
			c.Parent = pv
		end
	end
	pv:PivotTo(CFrame.new())
	pv:SetAttribute("RootFrame", pv.Hull.CFrame * model.Hull.CFrame:ToObjectSpace(model.PrimaryPart.CFrame))   -- BoatMenu's labels point with it
	pv:SetAttribute("StorageKind", model:GetAttribute("StorageKind"))
	pv:SetAttribute("Cabin", model:FindFirstChild("Cabin") ~= nil)
	pv.Parent = previews
	return model
end

-- (Re)build a boat's template + menu preview from its Generated spec (uploaded model id + mesh centres), replacing
-- ServerStorage.BoatTemplates.<TYPE>. A Sail mesh goes on a SailMotor about spec.SAIL_PIVOT (BoatClient swings it).
function M.BuildFromSpec(spec)
	local imp = game:GetService("InsertService"):LoadAsset(spec.ModelId)
	local rootCF = CFrame.new(0, 50, 0)
	local meshes, sparAt = {}, {}
	for _, d in imp:GetDescendants() do
		if d.Name == "Spar" and d:IsA("Bone") then   -- its place on the sail, before the sail is moved
			sparAt[d] = imp:FindFirstChild("Sail", true).CFrame:ToObjectSpace(d.WorldCFrame)
		end
	end
	for _, d in imp:GetDescendants() do
		local n = d.Name:gsub("%.%d+$", "")   -- Blender names are global: a later boat's "Hull" exports as "Hull.001"
		local c = d:IsA("MeshPart") and spec.CENTERS[n]
		if c then
			d.Name = n
			if spec.IMPORT_SCALE ~= M.S then d.Size = d.Size * (M.S / (spec.IMPORT_SCALE or M.IMPORT_SCALE)) end
			d.PivotOffset = CFrame.new()
			d.CFrame = rootCF * CFrame.new(B(c[1], c[2], c[3])) * M.IMPORT_R
			meshes[n] = d
		end
	end
	for n in spec.CENTERS do assert(meshes[n], "missing mesh " .. n) end
	local spar = imp:FindFirstChild("Spar", true)   -- the import hangs the sail's bones on an extra RootPart
	if spar and meshes.Sail then
		local at = sparAt[spar]
		spar.Parent = meshes.Sail
		spar.CFrame = at
	end
	local model = M.Build(meshes, rootCF, spec.TYPE, spec)
	imp:Destroy()
	local sail = meshes.Sail
	if sail and spec.SAIL_PIVOT then
		for _, w in sail:GetChildren() do if w:IsA("WeldConstraint") then w:Destroy() end end   -- its weld to Root
		local pv = B(spec.SAIL_PIVOT[1], spec.SAIL_PIVOT[2], spec.SAIL_PIVOT[3])
		local m = Instance.new("Motor6D")
		m.Name = "SailMotor"
		m.Part0, m.Part1 = model.PrimaryPart, sail
		m.C0 = CFrame.new(pv)
		m.C1 = sail.CFrame:ToObjectSpace(rootCF * CFrame.new(pv))
		m.Parent = model.PrimaryPart
		if spec.SHEET then   -- the mainsheet, from the block under the boom to its cleat
			local a, b = Instance.new("Attachment"), Instance.new("Attachment")
			a.Name, b.Name = "SheetBlock", "SheetCleat"
			a.Parent, b.Parent = sail, model.PrimaryPart
			a.WorldPosition, b.Position = rootCF * spec.SHEET[1], spec.SHEET[2]
			local r = (model.PrimaryPart :: any).AnchorRope:Clone()
			r.Name, r.Attachment0, r.Attachment1, r.Segments = "MainSheet", a, b, 1
			r.Parent = model.PrimaryPart
		end
	end
	local folder = game.ServerStorage.BoatTemplates
	local old = folder:FindFirstChild(spec.TYPE)
	if old then old:Destroy() end
	model.Parent = folder
	M.MakePreview(model)
	return model
end

return M
