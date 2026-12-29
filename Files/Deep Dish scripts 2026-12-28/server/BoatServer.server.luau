--!strict
-- BoatServer: launching / recalling boats, boarding, anchor, lantern, physics of empty boats.
--  * Players launch their boats from the "Your Boats" menu (BoatRequest). A boat only spawns on open
--    water near the player with enough room around it; it rises out of the water (animated on clients).
--  * E near your boat = take the rower / helm seat (the boat is handed to you -> no input lag); anyone can take the passenger seat.
--  * Space = leave the seat. The anchor is fully manual: boarding does not raise it, leaving does not drop it.
--  * R = anchor, L = lantern, F = right a capsized boat (sent by BoatClient through BoatAction).
--  * Empty boats are simulated here (bobbing on the waves, drifting in the wind, holding on the anchor).
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local RS = game:GetService("ReplicatedStorage")
local SS = game:GetService("ServerStorage")

local BoatsRS = RS:WaitForChild("Boats")
local BoatPhysics = require(BoatsRS:WaitForChild("BoatPhysics"))
local Configs = require(BoatsRS:WaitForChild("BoatConfig"))
local BoatFX = require(BoatsRS:WaitForChild("BoatFX"))
local Action = BoatsRS:WaitForChild("BoatAction")
local Request = BoatsRS:WaitForChild("BoatRequest")
local State = BoatsRS:WaitForChild("BoatState")   -- driver -> server: rowing effort + stroke phase (for everyone's oars/FX)
local Templates = SS:WaitForChild("BoatTemplates")
local SwimmerGroup = require(BoatsRS:WaitForChild("SwimmerGroup"))
local Admin = require(script.Parent:WaitForChild("AdminService"))
local Story = require(script.Parent:WaitForChild("Story"))
local Quests = require(script.Parent:WaitForChild("Quests"))
local DryZones = require(RS:WaitForChild("DryZones")) :: any   -- air pockets below sea level (the cavern, the rooms)
local VoidZone = require(RS:WaitForChild("VoidZone"))
local Disasters = require(RS:WaitForChild("Disasters"))
local Gear = require(RS:WaitForChild("GearConfig")) :: any   -- the owner's boat lantern (attribute GearLantern)

local PhysicsService = game:GetService("PhysicsService")
local GROUP_HULL, GROUP_SWIMMER = SwimmerGroup.HULL, SwimmerGroup.SWIMMER
for _, g in {GROUP_HULL, GROUP_SWIMMER} do pcall(PhysicsService.RegisterCollisionGroup, PhysicsService, g) end
-- swimmers pass through hulls: a player under a boat holding jump can no longer lift or flip it
PhysicsService:CollisionGroupSetCollidable(GROUP_SWIMMER, GROUP_HULL, false)

local BOAT_FOLDER = workspace:FindFirstChild("Boats") or Instance.new("Folder")
BOAT_FOLDER.Name = "Boats"
BOAT_FOLDER.Parent = workspace

local STARTER_BOATS = "StarterRowboat"   -- every player owns these (comma separated)
local SPAWN_RISE_TIME = 1.4                -- keep in sync with BoatClient
local RECALL_TIME = 1.1
local SPAWN_COOLDOWN = 3
local SEARCH_RADII = {10, 14, 18, 23, 29, 36}
local FAR_RADII = {46, 58, 72, 90, 112, 140, 175}   -- when there is no water within 36 and no island pier near: the reworked islands are 400 across
local DOCK_RANGE = 340                     -- an island pier counts as "near" within this (the islands' radius is 300)
local MIN_DEPTH = 3.5                      -- water must be at least this deep under the whole hull
local CLICK_RANGE = 16                     -- jak daleko od sedadla se na něj dá kliknout
local SEIZE_TIME = 1                       -- s the server keeps a driven boat after it reported impossible motion
local SEIZE_AFTER = 0.4                    -- s the motion must stay impossible: one bump, a wave or a hitch is not cheating
local LEAP_BUDGET = 4                      -- s of flat-out sailing a hull may cover at once (a lagging driver catching up); more is a teleport
local WORLD_LIMIT = 60000                -- horizontal distance from the origin after which a boat is considered lost (was 4000: boats vanished there)

local boats = {}        -- [model] = {sim=, seat=, prompt=, owner=, flipT=}
local active = {}       -- [player] = model
local lastRequest = {}
local swimming = {}     -- [player] = character that is currently in the swimmer group

-- ---------------------------------------------------------------- helpers
local function setLantern(boat, on)
	boat:SetAttribute("LanternOn", on)
	local lp = boat:FindFirstChild("LanternLight", true)
	if lp then
		for _, l in lp:GetChildren() do
			if l:IsA("Light") then l.Enabled = on end
		end
	end
	local flame = boat:FindFirstChild("Lantern_Flame", true)
	if flame then
		flame.Material = on and Enum.Material.Neon or Enum.Material.SmoothPlastic
		flame.Transparency = on and 0 or 0.6
	end
end

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
local function refreshRayFilter()
	local ex = {BOAT_FOLDER}
	for _, p in Players:GetPlayers() do
		if p.Character then table.insert(ex, p.Character) end
	end
	local fx = workspace:FindFirstChild("BoatFX_Local")
	if fx then table.insert(ex, fx) end
	rayParams.FilterDescendantsInstances = ex
	return ex
end

-- a lightning strike puts out the lanterns next to it
RS:WaitForChild("WeatherEvents"):WaitForChild("LightningServer").Event:Connect(function(pos)
	if typeof(pos) ~= "Vector3" then return end
	for _, boat in BOAT_FOLDER:GetChildren() do
		local root = boat:IsA("Model") and boat.PrimaryPart
		if root and ((root.Position - pos) * Vector3.new(1, 0, 1)).Magnitude < Disasters.STRIKE_R then setLantern(boat, false) end
	end
end)

local function setAnchor(boat, on)
	local root = boat.PrimaryPart
	local cfg = Configs[boat:GetAttribute("BoatType")] or Configs.StarterRowboat
	if on and root then
		refreshRayFilter()
		local bow = root.CFrame:PointToWorldSpace(cfg.BowPoint)
		local hit = workspace:Raycast(bow, Vector3.new(0, -cfg.AnchorMaxDepth, 0), rayParams)
		local pos = hit and hit.Position or (bow - Vector3.new(0, cfg.AnchorMaxDepth, 0))
		boat:SetAttribute("AnchorPos", pos)
		boat:SetAttribute("AnchorHasBottom", hit ~= nil)
		boat:SetAttribute("AnchorT", workspace:GetServerTimeNow())
	elseif root then
		boat:SetAttribute("AnchorT", workspace:GetServerTimeNow())
	end
	boat:SetAttribute("Anchored", on)
end

local function setOwner(root, plr)
	pcall(function() root:SetNetworkOwner(plr) end)
end

-- The lantern hangs from an iron bracket on the starboard side of the bow, on a Motor6D; clients swing it
-- (BoatClient.updateLantern). With the Blender meshes uploaded (BoatFX) the old bow-post lantern is replaced,
-- otherwise the old pieces are just moved to the bracket point.
-- a welded part must be unwelded BEFORE it is moved, or setting its CFrame drags the whole assembly along
local function unweld(p: BasePart)
	for _, c in p:GetChildren() do
		if c:IsA("WeldConstraint") then c:Destroy() end
	end
end
local function weldTo(p0: BasePart, p: BasePart)
	unweld(p)
	local w = Instance.new("WeldConstraint")
	w.Part0, w.Part1, w.Parent = p0, p, p
end
local function rigLantern(boat, root, cfg)
	local cf = root.CFrame
	local pivot = cf * CFrame.new(cfg.LanternMount)
	local light = boat:FindFirstChild("LanternLight")
	-- fetch every piece before placing any: MakePart yields, and a placed unjointed piece would fall meanwhile
	local metal = BoatFX.MakePart("Lantern_Metal")
	local newGlass, newFlame, newBracket = BoatFX.MakePart("Lantern_Glass"), BoatFX.MakePart("Lantern_Flame"), BoatFX.MakePart("Lantern_Bracket")
	local swing = {}
	if metal then
		for _, n in {"Lantern_Metal", "Lantern_Glass", "Lantern_Flame"} do
			local old = boat:FindFirstChild(n)
			if old then old:Destroy() end
		end
		local C = BoatFX.Colors
		local function place(p: MeshPart?, color: Color3, mat: Enum.Material): MeshPart?
			if not p then return nil end
			p.CFrame = pivot * CFrame.new(BoatFX.Pieces[p.Name].Center) * BoatFX.MeshRot
			p.Color, p.Material = color, mat
			p.Parent = boat
			return p
		end
		place(metal, C.Metal, Enum.Material.Metal)
		local glass = place(newGlass, C.Glass, Enum.Material.SmoothPlastic)
		local flame = place(newFlame, C.Flame, Enum.Material.Neon)
		local bracket = place(newBracket, C.Bracket, Enum.Material.Metal)
		if bracket then
			-- the arm points forward over the stem, the post stands on the stem head
			local stretch = Vector3.new(1, cfg.LanternPostStretch, 1)
			bracket.Size = BoatFX.Pieces.Lantern_Bracket.Size * stretch
			bracket.CFrame = pivot * CFrame.Angles(0, math.rad(cfg.LanternBracketYaw), 0) * CFrame.new(BoatFX.Pieces.Lantern_Bracket.Center * stretch) * BoatFX.MeshRot
		end
		-- plain tinted pane: the Glass material refracts the flame and the sky and looks wrong from some angles
		if glass then glass.Transparency = 0.55; glass.Reflectance = 0; glass.CastShadow = false; table.insert(swing, glass) end
		if flame then flame.CastShadow = false; table.insert(swing, flame) end
		if bracket then weldTo(root, bracket) end
		if light then
			unweld(light)
			light.CFrame =CFrame.new((pivot * CFrame.new(BoatFX.Pieces.Lantern_Flame.Center)).Position) * light.CFrame.Rotation
			table.insert(swing, light)
		end
	else
		metal = boat:FindFirstChild("Lantern_Metal")
		if not metal then return end
		local delta = pivot.Position - cf:PointToWorldSpace(cfg.LanternTop)
		for _, p in {metal, boat:FindFirstChild("Lantern_Glass"), boat:FindFirstChild("Lantern_Flame"), light} do
			unweld(p)
			p.CFrame += delta
			if p ~= metal then table.insert(swing, p) end
		end
	end
	for _, p in swing do weldTo(metal, p) end
	local m = Instance.new("Motor6D")
	m.Name = "LanternMotor"
	m.Part0, m.Part1 = root, metal
	m.C0 = CFrame.new(cfg.LanternMount)
	m.C1 = metal.CFrame:ToObjectSpace(cf * CFrame.new(cfg.LanternMount))
	m.Parent = root
end

-- the template's deck mesh still has the old bow lantern shelf; swap in the shelf-less mesh (BoatFX.Pieces.Deck)
local function swapDeck(boat: Model, root: BasePart)
	if boat:GetAttribute("BoatType") ~= "StarterRowboat" then return end
	local old = boat:FindFirstChild("Deck")
	local new = old and old:IsA("BasePart") and BoatFX.MakePart("Deck")   -- yields the first time (mesh download)
	if not old or not new then return end
	new.CFrame = old.CFrame * CFrame.new(BoatFX.Pieces.Deck.Center)
	new.Color, new.Material, new.CastShadow = old.Color, old.Material, old.CastShadow
	new.Parent = boat
	weldTo(root, new)
	old:Destroy()
end

-- The owner's lantern (GearConfig "Lantern"): Range / Bright scale the template's own lights, Color tints them and the
-- flame (nil = the template's colours). The template values are kept as attributes so every lantern scales from them;
-- the starter lantern leaves the boat exactly as it was.
local function applyLanternGear(boat: Model, owner: Player)
	local g = Gear.Get("Lantern", owner:GetAttribute(Gear.Attribute.Lantern))
	local lp = boat:FindFirstChild("LanternLight", true)
	if lp then
		for _, l in lp:GetChildren() do
			if l:IsA("Light") and l.Name ~= "Soft" then
				if l:GetAttribute("BaseBrightness") == nil then
					l:SetAttribute("BaseBrightness", l.Brightness)
					l:SetAttribute("BaseColor", l.Color)
					if l:IsA("PointLight") or l:IsA("SpotLight") or l:IsA("SurfaceLight") then l:SetAttribute("BaseRange", (l :: any).Range) end
				end
				l.Brightness = (l:GetAttribute("BaseBrightness") :: number) * g.Bright
				l.Color = g.Color or (l:GetAttribute("BaseColor") :: Color3)
				local base = l:GetAttribute("BaseRange")
				if typeof(base) == "number" then (l :: any).Range = math.min(base * g.Range, 60) end   -- 60 = Roblox's Range cap
				l:SetAttribute("Lit", l.Brightness)   -- BoatClient flickers and gutters every light from this
			end
		end
		-- the lamp's own spread over the water: the beam is at the Range cap already, this one still grows
		local soft = lp:FindFirstChild("Soft") or Instance.new("PointLight")
		soft.Name, soft.Shadows, soft.Range, soft.Brightness = "Soft", false, math.min(10 + g.Sight / 6, 60), 0.9 * (g.Range - 1)
		local glow = lp:FindFirstChild("Glow")
		soft.Color = g.Color or glow and glow.Color or Color3.fromRGB(255, 170, 90)
		soft.Enabled = boat:GetAttribute("LanternOn") == true
		soft:SetAttribute("Lit", soft.Brightness)
		soft.Parent = lp
		boat:SetAttribute("LanternColor", soft.Color)
	end
	boat:SetAttribute("LanternReach", g.Reach)   -- how far into the edge fog it carries the boat (VoidServer, VoidFog)
	boat:SetAttribute("LanternSight", g.Sight)
	local flame = boat:FindFirstChild("Lantern_Flame", true)
	if flame and flame:IsA("BasePart") then
		if flame:GetAttribute("BaseColor") == nil then flame:SetAttribute("BaseColor", flame.Color) end
		flame.Color = g.Color or (flame:GetAttribute("BaseColor") :: Color3)
	end
end

-- ---------------------------------------------------------------- boat lifecycle
local function setupBoat(boat, owner)
	local root = boat.PrimaryPart
	swapDeck(boat, root)
	local seat = boat:FindFirstChildWhichIsA("VehicleSeat", true)
	local cfg = Configs[boat:GetAttribute("BoatType")] or Configs.StarterRowboat
	seat.CanTouch = false   -- seats are taken only by clicking (ClickZone); touching must not sit a swimmer surfacing under the hull
	for _, d in boat:GetDescendants() do
		if d:IsA("BasePart") then d.CollisionGroup = GROUP_HULL end
	end
	-- hulls neither bounce off piers, rocks and each other nor stick fast on sand
	local colliders = boat:FindFirstChild("Collision")
	for _, p in colliders and colliders:GetChildren() or {} do
		if p:IsA("BasePart") then p.CustomPhysicalProperties = PhysicalProperties.new(p.CurrentPhysicalProperties.Density, 0.1, 0, 100, 100) end
	end
	local wheel = boat:FindFirstChild("Wheel", true)
	if wheel and wheel:IsA("BasePart") then wheel.CanQuery = false end   -- clicks pass through it to the helm's ClickZone behind
	-- camera blockers (BoatConfig.CameraBlockers, collider names), as in the house rooms: black ForceField draws nothing but
	-- is opaque to the default camera's occlusion, so the camera stays inside a walk-in pilothouse (seeing the player, and
	-- clicking the helm without an invisible wall collider in the way). Colliders are Massless: no change to the physics.
	local blockers = cfg.CameraBlockers
	local cols = blockers and boat:FindFirstChild("Collision")
	for _, p in cols and cols:GetChildren() or {} do
		if p:IsA("BasePart") and table.find(blockers, p.Name) then
			p.Transparency, p.Material, p.Color = 0, Enum.Material.ForceField, Color3.new(0, 0, 0)
		end
	end
	rigLantern(boat, root, cfg)
	CollectionService:AddTag(boat, "Boat")
	boat:SetAttribute("Driver", 0)
	boat:SetAttribute("Owner", owner.UserId)
	applyLanternGear(boat, owner)
	local gearConn = owner:GetAttributeChangedSignal(Gear.Attribute.Lantern):Connect(function()
		if boat.Parent then applyLanternGear(boat, owner) end
	end)
	boat.Destroying:Connect(function() gearConn:Disconnect() end)
	boat:SetAttribute("DesignMass", root.AssemblyMass)

	-- sedadla se používají kliknutím myši na lavici (ClickDetector na neviditelné zóně), žádné E
	local function makeZone(seatPart: BasePart, label: string): ClickDetector
		local size = Vector3.new(3, 3.4, 2.6)
		local zone = Instance.new("Part")
		zone.Name = "ClickZone"
		zone.Size = size
		zone.Transparency = 1
		zone.CanCollide, zone.CanTouch, zone.CastShadow, zone.Massless, zone.CanQuery = false, false, false, true, true
		zone.CFrame = seatPart.CFrame * CFrame.new(0, size.Y / 2 - 0.2, 0)
		local zw = Instance.new("WeldConstraint")
		zw.Part0, zw.Part1, zw.Parent = root, zone, zone
		local cd = Instance.new("ClickDetector")
		cd.MaxActivationDistance = 0   -- 0 = vypnuto (zapíná refreshPrompts)
		cd.Parent = zone
		local hint = Instance.new("BillboardGui")   -- nápis při najetí myší (zapíná klient)
		hint.Name = "SeatHint"
		hint.Adornee = zone
		hint.AlwaysOnTop = true
		hint.Size = UDim2.fromOffset(60, 28)
		hint.StudsOffsetWorldSpace = Vector3.new(0, 2, 0)
		hint.Enabled = false
		hint.Parent = zone
		local t = Instance.new("TextLabel")
		t.BackgroundColor3 = Color3.fromRGB(61, 42, 30)   -- UITheme deck, cream
		t.BorderSizePixel = 0
		t.Size = UDim2.fromScale(1, 1)
		t.Text = label
		t.TextColor3 = Color3.fromRGB(243, 230, 200)
		t.Font = Enum.Font.SourceSansSemibold
		t.TextSize = 18
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 4)
		corner.Parent = t
		t.Parent = hint
		zone.Parent = seatPart.Parent
		return cd
	end
	local prompt = makeZone(seat, cfg.Drive == "Motor" and "Drive" or "Row")

	-- passenger seats (BoatConfig.PassengerSeats, Root space): anyone can sit, only the owner rows
	local pseats = {}
	for i, scf in cfg.PassengerSeats do
		local pseat = Instance.new("Seat")
		pseat.Name = "PassengerSeat"
		pseat.Size = Vector3.new(2, 0.3, 1.6)
		pseat.Transparency = 1
		pseat.CanCollide, pseat.CanQuery, pseat.CanTouch, pseat.CastShadow, pseat.Massless = false, false, false, false, true
		pseat.CFrame = root.CFrame * scf
		local pweld = Instance.new("WeldConstraint")
		pweld.Part0, pweld.Part1, pweld.Parent = root, pseat, pseat
		pseat.Parent = boat
		pseats[i] = {seat = pseat, prompt = makeZone(pseat, "Sit"), attr = i == 1 and "Passenger" or "Passenger" .. i}
	end

	local entry = {sim = BoatPhysics.new(boat), seat = seat, pseats = pseats, prompt = prompt, owner = owner, flipT = 0}
	boats[boat] = entry

	local function canBoard(plr: Player, detector: ClickDetector): Humanoid?
		if boat:GetAttribute("Recalling") or boat:GetAttribute("Spawning") then return nil end
		local char = plr.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if not hum or hum.Health <= 0 or hum.SeatPart then return nil end
		local hrp, zone = hum.RootPart, detector.Parent
		if not hrp or not zone or not zone:IsA("BasePart") or detector.MaxActivationDistance <= 0 then return nil end
		if (hrp.Position - zone.Position).Magnitude > CLICK_RANGE then return nil end
		return hum
	end

	prompt.MouseClick:Connect(function(plr)
		if plr ~= owner or seat.Occupant then return end
		local hum = canBoard(plr, prompt)
		if hum then seat:Sit(hum) end
	end)
	for _, ps in pseats do
		ps.prompt.MouseClick:Connect(function(plr)
			if ps.seat.Occupant then return end
			local hum = canBoard(plr, ps.prompt)
			if hum then ps.seat:Sit(hum) end
		end)
	end

	local function refreshPrompts()
		local ready = not boat:GetAttribute("Recalling") and not boat:GetAttribute("Spawning")
		prompt.MaxActivationDistance = (ready and seat.Occupant == nil) and CLICK_RANGE or 0
		for _, ps in pseats do
			ps.prompt.MaxActivationDistance = (ready and ps.seat.Occupant == nil) and CLICK_RANGE or 0
		end
	end
	entry.refreshPrompts = refreshPrompts

	for _, ps in pseats do
		ps.seat:GetPropertyChangedSignal("Occupant"):Connect(function()
			local hum = ps.seat.Occupant
			local plr = hum and Players:GetPlayerFromCharacter(hum.Parent)
			boat:SetAttribute(ps.attr, plr and plr.UserId or 0)
			refreshPrompts()
		end)
	end

	-- The anchor is manual: boarding does not raise it, leaving does not drop it (R, handled in BoatAction).
	seat:GetPropertyChangedSignal("Occupant"):Connect(function()
		local hum = seat.Occupant
		local plr = hum and Players:GetPlayerFromCharacter(hum.Parent)
		if hum and plr == owner then
			boat:SetAttribute("Driver", plr.UserId)
			if boat:GetAttribute("BoatType") == "StarterRowboat" then
				Story.Advance(plr, "Launch") -- a rowboat launched before collecting the bill
				Story.Advance(plr, "Board")
			end
			-- the last forces stay on: they float the hull until the driver's client takes its first step
			setOwner(root, plr)
		elseif hum then
			hum.Sit = false   -- not your boat
		else
			task.spawn(Quests.CheckArrival, owner, boat)   -- before Driver is cleared; an error there must not keep the boat from the server
			boat:SetAttribute("Driver", 0)
			boat:SetAttribute("RowThr", 0)
			boat:SetAttribute("RowStr", 0)
			setOwner(root, nil)
			entry.sim:Step(1 / 60, 0, 0)   -- the server's forces are as old as the last boarding
		end
		refreshPrompts()
	end)
	return entry
end

local function destroyBoat(boat)
	local e = boats[boat]
	boats[boat] = nil
	if e and e.seat and e.seat.Occupant then e.seat.Occupant.Sit = false end
	for _, ps in e and e.pseats or {} do
		if ps.seat.Occupant then ps.seat.Occupant.Sit = false end
	end
	boat:Destroy()
end

local function recall(boat, instant)
	if not boat or not boat.Parent or boat:GetAttribute("Recalling") then return end
	local e = boats[boat]
	if e and e.seat.Occupant then e.seat.Occupant.Sit = false end
	for _, ps in e and e.pseats or {} do
		if ps.seat.Occupant then ps.seat.Occupant.Sit = false end
	end
	if instant then destroyBoat(boat) return end
	boat:SetAttribute("Recalling", true)
	boat:SetAttribute("RecallT", workspace:GetServerTimeNow())
	if e then e.refreshPrompts() end
	local root = boat.PrimaryPart
	if root then
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
		root.Anchored = true
	end
	task.delay(RECALL_TIME, function()
		if boat.Parent then destroyBoat(boat) end
	end)
end

-- ---------------------------------------------------------------- finding a spot on the water
local overlap = OverlapParams.new()
overlap.FilterType = Enum.RaycastFilterType.Exclude
overlap.RespectCanCollide = true
-- precise shape test (GetPartBoundsInBox only checks bounding boxes, and the big seabed meshes have huge ones)
local probe = Instance.new("Part")
probe.Name = "BoatSpawnProbe"
probe.Anchored, probe.CanCollide, probe.CanQuery, probe.CanTouch, probe.CastShadow = true, false, false, false, false
probe.Transparency = 1
probe.Archivable = false
probe.CFrame = CFrame.new(0, -500, 0)
probe.Parent = workspace
local function blocked(cf, size)
	probe.Size = size
	probe.CFrame = cf
	local hits = workspace:GetPartsInPart(probe, overlap)
	probe.CFrame = CFrame.new(0, -500, 0)
	return #hits > 0
end

local function deepEnough(x, z)
	local hit = workspace:Raycast(Vector3.new(x, 8, z), Vector3.new(0, -80, 0), rayParams)
	return not hit or hit.Position.Y < -MIN_DEPTH
end

-- returns CFrame or nil, reason
local function findSpot(player, cfg)
	local char = player.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	if not hrp then return nil, "You need to be in the world to launch a boat." end
	local ex = refreshRayFilter()
	table.insert(ex, probe)
	overlap.FilterDescendantsInstances = ex
	local p = hrp.Position
	local look = Vector3.new(hrp.CFrame.LookVector.X, 0, hrp.CFrame.LookVector.Z)
	if look.Magnitude < 0.1 then look = Vector3.zAxis end
	look = look.Unit
	local halfL, halfW = cfg.Length / 2 + 1, cfg.Beam / 2 + 1
	local sawWater = false
	-- rings round a centre, every step degrees either side of a heading; the first spot where the whole hull floats in
	-- deep water with nothing in the way
	local function search(c0, head, radii, step)
		for _, r in radii do
			local n = math.max(8, math.ceil(180 / math.min(step, 360 * 6 / (2 * math.pi * r))))   -- about 6 studs apart on big rings
			for i = 0, n do
				for _, sgn in (i == 0 or i == n) and {1} or {1, -1} do
					local dir = CFrame.Angles(0, math.rad(sgn * i * 180 / n), 0) * head
					local c = Vector3.new(c0.X + dir.X * r, 0, c0.Z + dir.Z * r)
					if deepEnough(c.X, c.Z) then
						sawWater = true
						local cf = CFrame.lookAt(Vector3.new(c.X, cfg.RestHeight, c.Z), Vector3.new(c.X, cfg.RestHeight, c.Z) + dir)
						-- the whole hull must float in deep water...
						local ok = true
						for _, o in {Vector3.new(halfW, 0, halfL), Vector3.new(-halfW, 0, halfL), Vector3.new(halfW, 0, -halfL), Vector3.new(-halfW, 0, -halfL), Vector3.new(0, 0, halfL + 1), Vector3.new(0, 0, -halfL - 1)} do
							local q = cf:PointToWorldSpace(o)
							if not deepEnough(q.X, q.Z) then ok = false break end
						end
						-- ...with nothing in the way (rocks, piers, other boats, swimmers)
						if ok and blocked(cf + Vector3.new(0, 0.6, 0), Vector3.new(cfg.Beam + 2.5, 6, cfg.Length + 2.5)) then
							ok = false
						end
						if ok then
							for other in boats do
								local rp = other.PrimaryPart
								if rp and (rp.Position - cf.Position).Magnitude < cfg.Length + 2 then ok = false break end
							end
						end
						if ok then return cf end
					end
				end
			end
		end
		return nil
	end
	-- the nearest island pier (World.Islands.<Id>.Dock, facing out to sea), whether or not Economy has already set the
	-- player's Island attribute (it updates every 2 s, and only for islands in EconomyConfig.Islands)
	local dock, dockD = nil, DOCK_RANGE
	local islands = workspace.World:FindFirstChild("Islands")
	for _, m in islands and islands:GetChildren() or {} do
		local d = m:FindFirstChild("Dock")
		if d and d:IsA("BasePart") then
			local dd = Vector2.new(p.X - d.Position.X, p.Z - d.Position.Z).Magnitude
			if dd < dockD then dock, dockD = d, dd end
		end
	end
	-- 1. open water right beside the player, the way they face first
	local cf = search(p, look, SEARCH_RADII, 22.5)
	if cf then return cf end
	-- 2. inland on an island with a pier: at the pier head, or round it if that spot is taken
	if dock and dockD > 30 then
		cf = search(dock.Position, dock.CFrame.LookVector, {0, 10, 18, 28, 40}, 30)
		if cf then return cf, " It's waiting at the pier." end
	end
	-- 3. anywhere else on land (the start island, the fish market, rock shelves): the nearest open water further out
	cf = search(p, look, FAR_RADII, 15)
	if cf then return cf, " It's waiting on the nearest open water." end
	if sawWater then
		return nil, "Not enough room here. Find more open water."
	end
	return nil, "No open water nearby. Get closer to the sea."
end

local function launch(player, boatType)
	local tpl = Templates:FindFirstChild(boatType)
	local cfg = Configs[boatType]
	if not tpl or not cfg then return false, "Unknown boat." end
	local owned = (player:GetAttribute("OwnedBoats") or ""):split(",")
	if not table.find(owned, boatType) then return false, "You don't own this boat." end
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if hum and hum.SeatPart then return false, "Leave your seat first." end
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") and DryZones.Contains(root.Position) then   -- Gloamfen / the rooms: no sea here (the search would find the sea above)
		return false, "There is no water to launch a boat from in here."
	end

	local old = active[player]
	if old and old.Parent then
		active[player] = nil
		destroyBoat(old)   -- frees the space before we search
	end
	local cf, why = findSpot(player, cfg)
	local where = cf and why or nil       -- on success findSpot says where the boat waits, when it is not right by the player
	if not cf then
		player:SetAttribute("ActiveBoat", "")
		return false, why
	end

	local boat = tpl:Clone()
	boat.Name = boatType
	boat:SetAttribute("BoatType", boatType)
	boat:SetAttribute("Spawning", true)
	boat:SetAttribute("SpawnT", workspace:GetServerTimeNow())
	-- with StreamingEnabled a far boat would otherwise be streamed out of every client's world
	boat.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	local root = boat.PrimaryPart
	root.Anchored = true
	boat:PivotTo(cf)
	boat.Parent = BOAT_FOLDER
	local e = setupBoat(boat, player)
	if not player.Parent then   -- left while the boat was being rigged (mesh downloads)
		destroyBoat(boat)
		return false, ""
	end
	setLantern(boat, true)
	setAnchor(boat, false)
	active[player] = boat
	player:SetAttribute("ActiveBoat", boatType)
	if boatType == "StarterRowboat" then Story.Advance(player, "Launch") end
	player:SetAttribute("EquippedBoat", boatType)   -- the boat the bell calls

	-- clients animate the boat rising out of the water; physics starts once it has surfaced
	task.delay(SPAWN_RISE_TIME, function()
		if not boat.Parent or boat:GetAttribute("Recalling") then return end
		boat:PivotTo(cf)
		root.Anchored = false
		boat:SetAttribute("Spawning", false)
		setOwner(root, nil)
		boat:SetAttribute("DesignMass", root.AssemblyMass)
		setAnchor(boat, true)          -- waits for you where it surfaced (after that the anchor is manual)
		e.refreshPrompts()
	end)
	return true, cfg.DisplayName .. " launched." .. (where or "")
end

-- lihfolk-ignore: remote-unvalidated-args (what is only compared to literals; boatType goes through tostring + ownership)
Request.OnServerInvoke = function(player, what, boatType)
	local now = os.clock()
	if what == "Launch" then
		if lastRequest[player] and now - lastRequest[player] < SPAWN_COOLDOWN then
			return false, "The crew needs a moment…"
		end
		lastRequest[player] = now
		return launch(player, tostring(boatType))
	elseif what == "Recall" then
		local b = active[player]
		if not b or not b.Parent then
			player:SetAttribute("ActiveBoat", "")
			return false, "No boat at sea."
		end
		active[player] = nil
		player:SetAttribute("ActiveBoat", "")
		recall(b)
		return true, "Boat recalled to the harbor."
	elseif what == "Equip" then   -- picking a boat in the Shipwright makes it the one the bell calls
		boatType = tostring(boatType)
		if not table.find((player:GetAttribute("OwnedBoats") or ""):split(","), boatType) then return false, "You don't own this boat." end
		player:SetAttribute("EquippedBoat", boatType)
		return true, ""
	end
	return false, "?"
end

-- ---------------------------------------------------------------- rowing state from the driver (replicated to all clients)
local lastState = {}
State.OnServerEvent:Connect(function(plr, boat, thr, str, ph, sail)
	if typeof(boat) ~= "Instance" or not boats[boat] or boat:GetAttribute("Driver") ~= plr.UserId then return end
	if type(thr) ~= "number" or type(str) ~= "number" or type(ph) ~= "number" then return end
	if thr ~= thr or str ~= str or ph ~= ph then return end   -- NaN
	local now = os.clock()
	if lastState[plr] and now - lastState[plr] < 0.06 then return end
	lastState[plr] = now
	boat:SetAttribute("RowThr", math.clamp(thr, -1, 1))
	boat:SetAttribute("RowStr", math.clamp(str, -1, 1))
	boat:SetAttribute("RowPh", ph % 1)
	boat:SetAttribute("RowT", workspace:GetServerTimeNow())
	if type(sail) == "number" and sail == sail and boat.PrimaryPart and boat.PrimaryPart:FindFirstChild("SailMotor") then
		boat:SetAttribute("Sail", math.clamp(sail, -BoatPhysics.SAIL_MAX, BoatPhysics.SAIL_MAX))
	end
end)

-- ---------------------------------------------------------------- actions from the driver
local lastAction = {}
Action.OnServerEvent:Connect(function(plr, boat, what)
	local entry = typeof(boat) == "Instance" and boats[boat]
	if not entry or type(what) ~= "string" or boat:GetAttribute("Driver") ~= plr.UserId then return end
	local now = os.clock()
	if lastAction[plr] and now - lastAction[plr] < 0.35 then return end
	lastAction[plr] = now
	if what == "Anchor" then
		setAnchor(boat, not boat:GetAttribute("Anchored"))
	elseif what == "Lantern" then
		setLantern(boat, not boat:GetAttribute("LanternOn"))
	elseif what == "Unflip" then
		local root = boat.PrimaryPart
		if root.CFrame.UpVector.Y < 0.5 then
			local look = root.CFrame.LookVector
			local flat = Vector3.new(look.X, 0, look.Z)
			if flat.Magnitude < 0.1 then flat = Vector3.zAxis end
			local pos = root.Position + Vector3.new(0, 2, 0)
			boat:PivotTo(CFrame.lookAt(pos, pos + flat))
		end
	end
end)

-- owners (AdminService) own every boat type that has a template; everyone else the starter boats plus the boats they
-- bought from the merchant (player attribute BoughtBoats, set by Economy from the saved profile). Studio test hook:
-- ServerStorage attribute DevNoOwnerBypass = true treats owners like everyone else.
local function ownedBoats(plr: Player): string
	local noBypass = RunService:IsStudio() and game:GetService("ServerStorage"):GetAttribute("DevNoOwnerBypass") == true
	if not Admin.IsOwner(plr) or noBypass then
		local list = STARTER_BOATS
		for _, bt in (plr:GetAttribute("BoughtBoats") or ""):split(",") do
			if bt ~= "" and Configs[bt] and Templates:FindFirstChild(bt) and not table.find(list:split(","), bt) then list ..= "," .. bt end
		end
		return list
	end
	local all = {}
	for bt, cfg in Configs do
		if type(cfg) == "table" and Templates:FindFirstChild(bt) then table.insert(all, bt) end
	end
	return table.concat(all, ",")
end
-- the bell calls EquippedBoat: the last boat picked in the Shipwright or launched; until then (and when it is no
-- longer owned) the best boat owned (highest Order). Not saved: a new session starts on the best boat.
local function checkEquipped(plr: Player)
	local owned = (plr:GetAttribute("OwnedBoats") or ""):split(",")
	if table.find(owned, plr:GetAttribute("EquippedBoat") or "") then return end
	local best
	for _, bt in owned do
		if Configs[bt] and (not best or (Configs[bt].Order or 0) > (Configs[best].Order or 0)) then best = bt end
	end
	plr:SetAttribute("EquippedBoat", best or "")
end
local function onPlayer(plr: Player)
	plr:SetAttribute("OwnedBoats", ownedBoats(plr))
	plr:SetAttribute("ActiveBoat", "")
	checkEquipped(plr)
	plr:GetAttributeChangedSignal("BoughtBoats"):Connect(function() plr:SetAttribute("OwnedBoats", ownedBoats(plr)) end)
	plr:GetAttributeChangedSignal("OwnedBoats"):Connect(function() checkEquipped(plr) end)
end
Players.PlayerAdded:Connect(onPlayer)
for _, plr in Players:GetPlayers() do onPlayer(plr) end
Players.PlayerRemoving:Connect(function(plr)
	lastAction[plr] = nil
	lastRequest[plr] = nil
	lastState[plr] = nil
	swimming[plr] = nil
	local b = active[plr]
	active[plr] = nil
	if b and b.Parent then destroyBoat(b) end
end)

-- ---------------------------------------------------------------- the boat bell (2026-11-24, the user)
-- A hand bell in every Backpack: ring it (click while held) and your equipped boat is launched next to you, the same
-- launch as the Shipwright's (rules, messages, 3 s cooldown); a boat already at sea is sunk and called to you.
-- 2026-11-24 (b): its own cooldown (hotbar sweep). (c): the whole ring is drawn by BoatBell.client from RingT: the
-- keyed arm / body animation, the swinging clapper and a strike sound per stroke (each client plays its own).
-- Mesh: assets/blender/BoatBell.blend -> BoatBell.fbx -> Open Cloud model (group 57726701, revision 3), vertex colours:
-- two MeshParts, "BoatBell" (the body + handle, becomes the Handle) and "Clapper" (hangs on ClapperJoint).
local BELL_ASSET = 106967036695093
local BELL_GRIP = CFrame.new(0, 0.345, 0)        -- the hand on the wooden handle, bell hanging below
local Econ = require(RS:WaitForChild("EconomyConfig")) :: any
local bellTemplate: Tool? = nil
do
	local ok, model = pcall(function() return game:GetService("InsertService"):LoadAsset(BELL_ASSET) end)
	local body, clapper   -- MeshParts by name (the import also wraps them in a Model called BoatBell)
	for _, d in ok and model:GetDescendants() or {} do
		if d:IsA("MeshPart") and d.Name == "BoatBell" then body = d end
		if d:IsA("MeshPart") and d.Name == "Clapper" then clapper = d end
	end
	if body and clapper then
		local tool = Instance.new("Tool")
		tool.Name = "Boat Bell"
		tool.ToolTip = "Ring to call your boat"
		tool.CanBeDropped = false
		tool.Grip = BELL_GRIP
		tool:SetAttribute("BoatBell", true)
		for _, p in { body, clapper } do
			p.Color, p.Material = Color3.new(1, 1, 1), Enum.Material.SmoothPlastic   -- vertex colours carry the look
			p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.Massless = false, false, false, false, true
			p.Parent = tool
		end
		body.Name = "Handle"
		-- the clapper hangs from the top of its rod (the top of its box), inside the crown
		local pivot = CFrame.new(clapper.Position + Vector3.new(0, clapper.Size.Y / 2, 0))
		local joint = Instance.new("Motor6D")
		joint.Name = "ClapperJoint"
		joint.Part0, joint.Part1 = body, clapper
		joint.C0, joint.C1 = body.CFrame:ToObjectSpace(pivot), clapper.CFrame:ToObjectSpace(pivot)
		joint.Parent = body
		bellTemplate = tool
	else
		warn("[BoatServer] boat bell asset failed to load: " .. tostring(model))
	end
	if ok and model then model:Destroy() end
end

local function bellNotice(plr: Player, good: boolean, text: string)
	local push = RS:FindFirstChild(Econ.Push)
	if push and plr.Parent then
		(push :: RemoteEvent):FireClient(plr, "Notice", { Kind = "Bell", Good = good, Title = good and "Boat called" or "No boat", Lines = { text } })
	end
end

-- cooldown: a ring that called a boat rests the bell BELL_COOLDOWN s, a ring that could not (no water, menu cooldown)
-- only BELL_FAIL_COOLDOWN. Kept per player (not per Tool) so dying, which gives a new bell, does not reset it. The tool
-- attribute ReadyAt (server time) drives the hotbar sweep (FishBag); RingT starts the arm's ring (BoatBell.client).
local BELL_COOLDOWN, BELL_FAIL_COOLDOWN = 10, 2
local bellReady: { [Player]: number } = {}
local Oddities = require(script.Parent.Oddities)
task.spawn(Oddities.Start)
local function ring(plr: Player, tool: Tool)
	local now = workspace:GetServerTimeNow()
	if now < (bellReady[plr] or 0) then return end   -- resting: the hotbar tile shows how long
	bellReady[plr] = now + BELL_FAIL_COOLDOWN
	tool:SetAttribute("RingT", now)   -- every client animates and sounds the ring from this (BoatBell.client)
	if Oddities.Bell(plr) then return end
	local ok, msg
	local bt = plr:GetAttribute("EquippedBoat")
	if lastRequest[plr] and os.clock() - lastRequest[plr] < SPAWN_COOLDOWN then
		ok, msg = false, "The crew needs a moment…"
	elseif type(bt) ~= "string" or bt == "" then
		ok, msg = false, "You don't own a boat yet."
	else
		lastRequest[plr] = os.clock()
		ok, msg = launch(plr, bt)
	end
	bellNotice(plr, ok, msg)
	if ok then bellReady[plr] = now + BELL_COOLDOWN end
	tool:SetAttribute("ReadyAt", bellReady[plr])
end

local function giveBell(plr: Player)
	local bp = plr:FindFirstChildOfClass("Backpack")
	if not bellTemplate or not bp then return end
	for _, holder in { bp, plr.Character } do
		for _, t in holder and holder:GetChildren() or {} do
			if t:IsA("Tool") and t:GetAttribute("BoatBell") then return end
		end
	end
	local tool = (bellTemplate :: Tool):Clone()
	tool:SetAttribute("ReadyAt", bellReady[plr] or 0)
	tool.Activated:Connect(function()
		local owner = tool.Parent and Players:GetPlayerFromCharacter(tool.Parent)
		if owner == plr then ring(plr, tool) end
	end)
	tool.Parent = bp
end
local function bellFor(plr: Player)
	plr.CharacterAdded:Connect(function()   -- the Backpack is new each life
		task.wait(0.5)
		if plr.Parent then giveBell(plr) end
	end)
	if plr.Character then task.defer(giveBell, plr) end
end
Players.PlayerAdded:Connect(bellFor)
for _, plr in Players:GetPlayers() do bellFor(plr) end
Players.PlayerRemoving:Connect(function(plr) bellReady[plr] = nil end)

-- ---------------------------------------------------------------- swimmers vs hulls
-- Swimming is driven by a LinearVelocity, so a swimmer pushing up would lift a light hull.
-- Every player in the water gets the BoatSwimmer collision group (passes through hulls); see SwimmerGroup.
-- The owning client applies the same rule every physics step for its own character (BoatClient), this copy is what
-- the server's physics (empty boats) sees.
local function updateSwimmers()
	for _, plr in Players:GetPlayers() do
		local char = plr.Character
		if char then
			local want = SwimmerGroup.Want(char, swimming[plr] == char)
			if want ~= (swimming[plr] == char) then
				swimming[plr] = want and char or nil   -- keyed by character, so a respawn starts clean
				SwimmerGroup.Apply(char, want)
			end
		end
	end
end

-- ---------------------------------------------------------------- physics of empty boats + watchdog
local checkT, swimT = 0, 0
RunService.Heartbeat:Connect(function(dt)
	for boat, e in boats do
		if not boat.Parent then
			boats[boat] = nil
		else
			if boat:GetAttribute("Driver") == 0 or e.seized then
				e.sim:Step(dt, 0, 0)
			end
			-- Any joint change in the assembly (a passenger equipping a rod or a fish adds a RightGrip weld) resets the
			-- boat to automatic ownership, which hands it to the passenger: the driver's client then simulates a boat it
			-- does not own (jitter, tilt, launch). Measured 2026-11-18; re-assert the owner the moment that happens.
			local r = boat.PrimaryPart
			if r and not r.Anchored then
				local okAuto, isAuto = pcall(r.GetNetworkOwnershipAuto, r)
				if okAuto and isAuto then
					setOwner(r, not e.seized and Players:GetPlayerByUserId(boat:GetAttribute("Driver") or 0) or nil)
				end
			end
			-- anti-exploit: a driven boat is simulated by the driver's client. If it reports an impossible speed or
			-- height, the server takes the boat back for a moment and clamps it (a velocity write alone is ignored
			-- on a client-owned part).
			local root, cfg = boat.PrimaryPart, e.sim.cfg
			local driver = boat:GetAttribute("Driver")
			if not root or root.Anchored or driver == 0 or e.seized then
				e.lastP, e.budget, e.badT = nil, nil, 0
			elseif not Admin.IsOwner(Players:GetPlayerByUserId(driver or 0)) then   -- owners are exempt
				local v, p = root.AssemblyLinearVelocity, root.Position
				local hv = Vector3.new(v.X, 0, v.Z)
				local maxS, maxV = cfg.MaxSpeed * 1.25, cfg.MaxVertSpeed * 1.25
				local tooHigh = p.Y - BoatPhysics.WaterHeight(p.X, p.Z) > cfg.MaxAirHeight
				e.badT = (hv.Magnitude > maxS or math.abs(v.Y) > maxV or (tooHigh and v.Y > 0)) and (e.badT or 0) + dt or 0
				-- distance covered against what the hull could have sailed; the edge fog's own crossing (VoidServer) is free
				local from = e.lastP or p
				local moved = Vector3.new(p.X - from.X, 0, p.Z - from.Z)
				local fog = VoidZone.Contains(p.X, p.Z) and VoidZone.Contains(from.X, from.Z) and moved.Magnitude > 400
				e.budget = math.min((e.budget or math.huge) + maxS * dt, maxS * LEAP_BUDGET) - (fog and 0 or moved.Magnitude)
				e.lastP = p
				if e.badT > SEIZE_AFTER or e.budget < 0 then
					e.seized = true
					setOwner(root, nil)
					if e.budget < 0 then boat:PivotTo(boat:GetPivot() + (from - p)) end
					e.sim:Step(dt, 0, 0)
					local nh = hv.Magnitude > maxS and hv.Unit * maxS or hv
					root.AssemblyLinearVelocity = Vector3.new(nh.X, tooHigh and math.min(v.Y, 0) or math.clamp(v.Y, -maxV, maxV), nh.Z)
					task.delay(SEIZE_TIME, function()
						e.seized = false
						local plr = Players:GetPlayerByUserId(boat:GetAttribute("Driver") or 0)
						if boat.Parent and plr then setOwner(root, plr) end
					end)
				end
			end
		end
	end
	swimT += dt
	if swimT >= 0.1 then
		swimT = 0
		updateSwimmers()
	end
	checkT += dt
	if checkT < 1 then return end
	checkT = 0
	for boat, e in boats do
		local root = boat.PrimaryPart
		if root and not root.Anchored then
			local up = root.CFrame.UpVector
			if up.Y < 0.25 then e.flipT += 1 else e.flipT = 0 end
			if e.flipT >= 5 and boat:GetAttribute("Driver") == 0 then
				local look = root.CFrame.LookVector
				local flat = Vector3.new(look.X, 0, look.Z)
				if flat.Magnitude < 0.1 then flat = Vector3.zAxis end
				local pos = Vector3.new(root.Position.X, BoatPhysics.WaterHeight(root.Position.X, root.Position.Z) + 1.5, root.Position.Z)
				boat:PivotTo(CFrame.lookAt(pos, pos + flat))
				e.flipT = 0
			end
			local p = root.Position
			if p ~= p or p.Y < -60 or p.Y > 300 or Vector3.new(p.X, 0, p.Z).Magnitude > WORLD_LIMIT then
				if active[e.owner] == boat then
					active[e.owner] = nil
					e.owner:SetAttribute("ActiveBoat", "")
				end
				destroyBoat(boat)
			end
		end
	end
end)
