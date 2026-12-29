--!strict
-- FishingServer: rod fishing V2 (vault "Fishing System"). The server owns every session, every fish around a hook,
-- the hooked fish's hidden stamina, the line tension, snaps and catches. Clients only send button changes.
--
-- Session states (Player attribute FishState):
--   Charge (rod drawn back, power swinging) -> Cast (hook flying) -> Sink (hook in the water, fish come and look)
--   -> Fight (a fish took the bait) -> Land (fish lifted out) | Snap (line broke) ; leaving any state ends cleanly.
-- Other Player attributes: FishT (server time the state began), FishTarget (landing point), FishPower (0..1 at release),
--   FishTension (0..1+, quantised), FishReel (reel held), FishNone (no fish live at this depth here),
--   FishDepthCap (the hook hangs at the rod's depth range), FishMode ("Shallow" bobber | "Deep" sinker, set here only).
-- Rods: the chosen rod (FishingData.Rod) is a Tool given on every spawn; its stats are attributes (FishingConfig.Rods).
-- Fish around the hook carry "Act" (their animation state), "Nibble" (nosing the bait: clients dip the bobber) and,
-- while fighting, Zap / Ink counters for ability FX.
-- The hook is an invisible anchored part workspace.FishingHooks.<UserId> (ObjectValue "Fish" = hooked fish model).
-- Fish around a hook are hitbox Models in workspace.Fish (attribute Lure = UserId), drawn by FishClient like the
-- wild schools. They swim in from SpawnDist (beyond what the fishing camera sees) and swim away again.
-- Remote ReplicatedStorage.FishingAction:
--   client -> server: "Charge" | "Cast", target, power | "Reel", bool | "Give", bool | "Stop" | "Rod", id
--                     | "Mode", "Shallow" | "Deep"
--   server -> owner:  "Error", text | "Info", text | "FishOn", { Kg, Heavy, Over } | "Snap" | "Cut" | "Thrown" | "Snagged"
--                     | "Caught", info
-- Weight: each fish's kg is rolled at spawn (model attribute "Weight") and sets its fight (FishingConfig.Heavy); the same
-- kg goes into the bag.
-- Event fish (FishConfig Event = true, the Abyssal Leviathan): one catcher per server at a time (see "event fish" below).
local RS = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local AssetService = game:GetService("AssetService")
local F = require(RS:WaitForChild("FishingConfig")) :: any
local Waters = require(RS:WaitForChild("Waters")) :: any
local VoidZone = require(RS:WaitForChild("VoidZone")) :: any
local RodModels = require(RS:WaitForChild("RodModels")) :: any
local CFG = require(RS:WaitForChild("FishConfig")) :: any
local Rarity = require(RS:WaitForChild("Rarity")) :: any
local Special = require(RS:WaitForChild("SpecialFish")) :: any   -- Secret / Divine fish: their own roll (spawnFish)
local specialWeather = RS:WaitForChild("Weather")
local Lighting = game:GetService("Lighting")
local Ocean = require(RS:WaitForChild("OceanCore")) :: any
local Disasters = require(game:GetService("ReplicatedStorage"):WaitForChild("Disasters")) :: any
local CaveWater = require(RS:WaitForChild("CaveWater")) :: any   -- the cavern's swamp water: its own surface, bobber only
local FishBuilder = require(RS:WaitForChild("FishBuilder")) :: any
local FishService = require(script.Parent:WaitForChild("FishService")) :: any
local Data = require(script.Parent:WaitForChild("FishingData")) :: any
local Story = require(script.Parent:WaitForChild("Story"))
local Economy = require(script.Parent:WaitForChild("Economy")) :: any   -- XP and milestones per catch
local Quests = require(script.Parent:WaitForChild("Quests")) :: any     -- quest-board goals per catch
local Gear = require(RS:WaitForChild("GearConfig")) :: any
local Econ = require(RS:WaitForChild("EconomyConfig")) :: any   -- StormStates (weather passives)
local BoatFX = require(RS:WaitForChild("Boats"):WaitForChild("BoatFX")) :: any   -- the lantern meshes (Rod Rack previews)
local Mutations = require(RS:WaitForChild("Mutations")) :: any   -- (2026-12-10) the catch's mutation, size class and odds
local FishSizes = require(RS:WaitForChild("FishSizes")) :: any
local CatchOdds = require(RS:WaitForChild("CatchOdds")) :: any
local RareAnnounce = require(script.Parent:WaitForChild("RareAnnounce")) :: any   -- 1-in-10M+ catches to every server

local function remoteOf(class: string, name: string): any
	local r = RS:FindFirstChild(name) or Instance.new(class)
	r.Name = name
	r.Parent = RS
	return r
end
local remote = remoteOf("RemoteEvent", F.Remote)
local logRemote = remoteOf("RemoteEvent", "FishLog")
local logFn = remoteOf("RemoteFunction", "GetFishLog")
local rareCast = remoteOf("UnreliableRemoteEvent", "RareCatch")   -- R2: (userId, fish name, rarity, where) to everyone

local hooks = workspace:FindFirstChild("FishingHooks") or Instance.new("Folder")
hooks.Name = "FishingHooks"
hooks.Parent = workspace
local fishFolder = workspace:FindFirstChild("Fish") or Instance.new("Folder")
fishFolder.Name = "Fish"
fishFolder.Parent = workspace

local rnd = Random.new()
local RATE = 1 / 15          -- simulation step (s)
local LATENCY_GRACE = 1.5    -- off a valid spot this long (a jump) before the session ends
local FAT = F.Fatigue
-- a one-off stamina cost of a manoeuvre (FishingConfig.Fatigue.Spend, share of the full pool)
local function spend(f: any, what: string)
	f.S = math.max(0, f.S - math.min(f.S0, FAT.SpendCap) * (FAT.Spend[what] or 0))
end

local function now(): number return workspace:GetServerTimeNow() end
local function flat(v: Vector3): Vector3 return Vector3.new(v.X, 0, v.Z) end
local function unitOr(v: Vector3, fallback: Vector3): Vector3
	return v.Magnitude > 1e-3 and v.Unit or fallback
end
local function rotY(v: Vector3, deg: number): Vector3
	return CFrame.Angles(0, math.rad(deg), 0):VectorToWorldSpace(v)
end
local function range(t: { number }): number return rnd:NextNumber(t[1], t[2]) end
local function floorAt(x: number, z: number, fromY: number?): number
	return FishService.FloorAt and FishService.FloorAt(x, z, fromY) or -600
end

-- an empty hook reeled in is dragged, not teleported: a move `mv` that would enter rock slides along the face, and a
-- wall it meets head-on lifts it up and over (it went straight through the blocks to the rod, 2026-11-21 report).
-- Returns the move to make (zero = boxed in).
local HOOK_R = 0.35
local function reelMove(h: Vector3, mv: Vector3): Vector3
	local params = FishService.WorldParams
	local len = mv.Magnitude
	if not params or len < 1e-3 then return mv end
	local hit = workspace:Spherecast(h, HOOK_R, mv, params)
	if not hit then return mv end
	local n = hit.Normal
	local slide = mv - n * math.min(mv:Dot(n), 0)
	if n.Y < 0.7 then   -- a wall or a steep face: climb it with what the slide does not use
		slide += Vector3.yAxis * math.max(len - slide.Magnitude, len * 0.5)
	end
	if slide.Magnitude < 1e-4 then return Vector3.zero end
	slide = slide.Unit * math.min(slide.Magnitude, len)
	if workspace:Spherecast(h, HOOK_R, slide, params) then
		local up = Vector3.yAxis * len   -- wedged in a corner: straight up and out
		return workspace:Spherecast(h, HOOK_R, up, params) and Vector3.zero or up
	end
	return slide
end
-- is the straight move `mv` from h free of rock (the hook-sized sphere)?
local function reelFree(h: Vector3, mv: Vector3): boolean
	local params = FishService.WorldParams
	return not params or mv.Magnitude < 1e-3 or workspace:Spherecast(h, HOOK_R, mv, params) == nil
end

-- ================================================================ rods
-- Rod rig (every rod): Handle (invisible, in the hand) -Mount-> Grip (cork, reel seat, reel, butt of the blank)
-- -Flex1-> Mid -Flex2-> Tip, and Grip -CrankJoint-> Crank. The four joints are Motor6Ds that clients pose through
-- Transform (the animation channel). Writing Weld C0 / Tool.Grip every frame instead rebuilt the whole assembly, which
-- for a passenger seated on a boat is the boat itself. Attachments: RodTip (line), ForeGrip and CrankGrip (left hand).
-- Pieces come from the Blender rods (RodModels: mesh ids + rod-space placement) or, until those exist, from parts.
-- Rod space: the hand on the cork at the origin, the blank along -Z, reel below (-Y), crank on -X (the left hand reels).
local function setPhys(p: BasePart)
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.Massless, p.CastShadow = false, false, false, false, true, false
end
local function weld(a: BasePart, b: BasePart)
	local w = Instance.new("WeldConstraint")
	w.Part0, w.Part1 = a, b
	w.Parent = b
end
-- a joint at rod-space point `at` between two pieces placed at rod-space CFrames
local function motor(name: string, p0: BasePart, cf0: CFrame, p1: BasePart, cf1: CFrame, at: Vector3)
	local m = Instance.new("Motor6D")
	m.Name = name
	m.Part0, m.Part1 = p0, p1
	m.C0, m.C1 = cf0:Inverse() * CFrame.new(at), cf1:Inverse() * CFrame.new(at)
	m.Parent = p0
end

-- a piece that turns for ever (RodModels Spin = { At, Axis, Speed in rad/s }): a motor about that rod-space axis, driven
-- by the Motor's own angle (MaxVelocity = radians a frame towards DesiredAngle), so no script turns it and every client
-- sees it. Previews drop the joint with the others: there the piece stands still.
local function spinJoint(root: { part: BasePart, cf: CFrame }, p: BasePart, pc: any)
	local axis = pc.Spin.Axis
	local at = CFrame.lookAlong(pc.Spin.At, axis, math.abs(axis.Y) > 0.9 and Vector3.xAxis or Vector3.yAxis)
	local m = Instance.new("Motor6D")
	m.Name = "Spin"
	m.Part0, m.Part1 = root.part, p
	m.C0, m.C1 = root.cf:Inverse() * at, pc.CF:Inverse() * at
	m.MaxVelocity, m.DesiredAngle = pc.Spin.Speed / 60, 1e9
	m.Parent = p
end

-- part-built stand-in, in the rod's own colours (also the fallback if a mesh fails to load)
local function partPieces(rod: { [string]: any }, folder: Instance): { [string]: { part: BasePart, cf: CFrame } }
	local c = rod.Colors
	local G = RodModels.Meta(rod.Id)
	local pieces = {}
	local function part(piece: string, name: string, size: Vector3, cf: CFrame, color: Color3, neon: boolean?): BasePart
		local p = Instance.new("Part")
		p.Name, p.Size, p.CFrame, p.Color = name, size, cf, color
		p.Material = neon and Enum.Material.Neon or Enum.Material.SmoothPlastic
		p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
		setPhys(p)
		p.Parent = folder
		local root = pieces[piece]
		if root then weld(root.part, p) else pieces[piece] = { part = p, cf = cf } end
		return p
	end
	local function z(v: number): CFrame return CFrame.new(0, 0, v) end
	local f1, f2, tip = G.Flex1, G.Flex2, G.Tip
	part("Grip", "Cork", Vector3.new(0.24, 0.24, 1.3), z(0), c.Grip)
	part("Grip", "ButtCap", Vector3.new(0.3, 0.3, 0.16), z(0.72), c.Reel)
	if rod.Id == "Plumb" then
		part("Grip", "Stone", Vector3.one * 0.42, z(0.99) * CFrame.Angles(0, math.pi / 4, 0), c.Reel)
		for i = 1, 3 do
			local ring = part("Grip", "Brass", Vector3.new(0.045, 0.63, 0.63),
				z(0.76 + i * 0.105) * CFrame.Angles(0, math.pi / 2, 0), c.Trim)
			ring.Shape = Enum.PartType.Cylinder
		end
	end
	part("Grip", "ReelSeat", Vector3.new(0.2, 0.2, 0.5), z(-0.85), c.Reel)
	part("Grip", "Reel", Vector3.new(0.3, 0.34, 0.34), CFrame.new(0, -0.3, -0.85), c.Reel)
	part("Grip", "Blank1", Vector3.new(0.14, 0.14, -f1 - 1.1), z((f1 - 1.1) / 2), c.Blank)
	part("Grip", "Wrap1", Vector3.new(0.19, 0.19, 0.08), z(-1.12), c.Trim, rod.FX ~= nil or rod.Glow ~= nil)   -- lit only on rods with effects
	part("Mid", "Blank2", Vector3.new(0.1, 0.1, f1 - f2), z((f1 + f2) / 2), c.Blank)
	part("Mid", "Wrap2", Vector3.new(0.12, 0.12, 0.07), z(f2 + 0.12), c.Trim)
	part("Tip", "Blank3", Vector3.new(0.06, 0.06, f2 - tip), z((f2 + tip) / 2), c.Blank)
	part("Tip", "TipGuide", Vector3.new(0.1, 0.1, 0.1), z(tip + 0.05), c.Trim, rod.FX ~= nil or rod.Glow ~= nil)
	local axle = G.Crank
	part("Crank", "CrankArm", Vector3.new(0.05, 0.24, 0.05), CFrame.new(axle + Vector3.new(0, 0.11, 0)), c.Trim)
	part("Crank", "CrankKnob", Vector3.new(0.12, 0.07, 0.07), CFrame.new(axle + Vector3.new(math.sign(axle.X) * 0.06, 0.22, 0)), c.Grip)
	return pieces
end

-- the Blender rod: one MeshPart per piece (vertex colours, Colour white); Neon glow pieces ride on their section
local function meshPieces(rod: { [string]: any }, folder: Instance): { [string]: { part: BasePart, cf: CFrame } }?
	local spec = RodModels.Rods[rod.Id]
	if not spec then return nil end
	local pieces = {}
	local ok, err = pcall(function()
		for _, pc in spec.Pieces do
			local p = AssetService:CreateMeshPartAsync(Content.fromUri(pc.Mesh), { CollisionFidelity = Enum.CollisionFidelity.Box })
			p.Name = pc.Name
			p.Size = pc.Size
			p.Color = pc.Color or Color3.new(1, 1, 1)
			p.Material = pc.Neon and Enum.Material.Neon or Enum.Material.SmoothPlastic
			setPhys(p)
			p.CFrame = pc.CF
			p.Parent = folder
			local section = pc.On or pc.Name
			local root = pieces[section]
			if root and pc.Spin then
				spinJoint(root, p, pc)
			elseif root then
				weld(root.part, p)
			else
				pieces[section] = { part = p, cf = pc.CF }
			end
		end
	end)
	if not ok or not (pieces.Grip and pieces.Mid and pieces.Tip and pieces.Crank) then
		warn("[FishingServer] rod mesh " .. rod.Id .. " failed, using parts: " .. tostring(err))
		folder:ClearAllChildren()
		return nil
	end
	return pieces
end

-- A rod's own effects are the client's (2026-12-02): RodFXClient dresses every rod Tool tagged "RodTool" with its RodFX
-- recipe (textured particles, beams, wisps, lights) and culls them by distance, so the server builds and replicates none.
local rodTemplates: { [string]: Tool } = {}
local building: { [string]: boolean } = {}
local function rodTemplate(id: string): Tool
	while building[id] do task.wait() end   -- another call is loading this rod's meshes
	if rodTemplates[id] then return rodTemplates[id] end
	building[id] = true
	local rod = F.RodById[id] or F.RodById[F.StarterRod]
	local G = RodModels.Meta(rod.Id)
	local tool = Instance.new("Tool")
	tool.Name = rod.Name
	tool.ToolTip = rod.Name
	tool.CanBeDropped = false
	tool.RequiresHandle = true
	tool.Grip = CFrame.new(0, -0.1, 0.35) * CFrame.Angles(math.rad(-35), 0, 0)
	tool:SetAttribute("RodId", rod.Id)
	tool:AddTag("RodTool")   -- RodFXClient finds rods by this
	for k, v in F.Rod do tool:SetAttribute(k, rod.Stats[k] or v) end
	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(0.2, 0.2, 0.2)
	handle.Transparency = 1
	setPhys(handle)
	handle.CFrame = CFrame.identity
	handle.Parent = tool
	local folder = Instance.new("Folder")
	folder.Name = "Rod"
	folder.Parent = tool
	local pieces = meshPieces(rod, folder) or partPieces(rod, folder)
	local grip, mid, tip, crank = pieces.Grip, pieces.Mid, pieces.Tip, pieces.Crank
	motor("Mount", handle, CFrame.identity, grip.part, grip.cf, Vector3.zero)
	motor("Flex1", grip.part, grip.cf, mid.part, mid.cf, Vector3.new(0, 0, G.Flex1))
	motor("Flex2", mid.part, mid.cf, tip.part, tip.cf, Vector3.new(0, 0, G.Flex2))
	motor("CrankJoint", grip.part, grip.cf, crank.part, crank.cf, G.Crank)
	local function att(name: string, on: { part: BasePart, cf: CFrame }, pos: Vector3): Attachment
		local a = Instance.new("Attachment")
		a.Name = name
		a.CFrame = on.cf:Inverse() * CFrame.new(pos)
		a.Parent = on.part
		return a
	end
	local tipA = att("RodTip", tip, G.TipPos)
	att("ForeGrip", grip, G.ForeGrip)
	att("CrankGrip", crank, G.Crank + G.CrankGrip)
	-- glow (the admin rod; the sold rods carry FX above): a light and sparkles at the tip
	if rod.Glow then
		local l = Instance.new("PointLight")
		l.Color, l.Range, l.Brightness, l.Shadows = rod.Colors.Trim, rod.Glow.Range, rod.Glow.Brightness, false
		l.Parent = tipA
		if rod.Glow.Sparkle then
			local pe = Instance.new("ParticleEmitter")
			pe.Name = "Sparkle"
			pe.Texture = "rbxasset://textures/particles/sparkles_main.dds"
			pe.Color = ColorSequence.new(rod.Colors.Trim)
			pe.LightEmission, pe.LightInfluence = 1, 0
			pe.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.12), NumberSequenceKeypoint.new(1, 0) })
			pe.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 1) })
			pe.Lifetime = NumberRange.new(0.4, 0.8)
			pe.Rate = rod.Glow.Sparkle
			pe.Speed = NumberRange.new(0.3, 1)
			pe.SpreadAngle = Vector2.new(180, 180)
			pe.Parent = tipA
		end
	end
	rodTemplates[id] = tool
	building[id] = nil
	return tool
end

-- previews for the rod rack GUI: each rod's pieces as a plain anchored Model (ReplicatedStorage.RodPreviews.<Id>),
-- built once from the same templates (clients cannot build mesh rods themselves)
task.spawn(function()
	-- (2026-12-01: 20 rods, ~130 meshes. Loaded four rods at a time in line-up order and published one by one, so the
	-- first rods show at once and a rod a player joins with is never queued behind the whole line-up: giveRod builds
	-- its template on demand. Clients watch the folder for late arrivals.)
	local old = RS:FindFirstChild("RodPreviews")
	if old then old:Destroy() end
	local folder = Instance.new("Folder")
	folder.Name = "RodPreviews"
	folder.Parent = RS
	local nextRod, workers = 1, 4
	local function publish(r: any)
		local t = rodTemplate(r.Id)
		local m = Instance.new("Model")
		m.Name = r.Id
		-- lihfolk-ignore: findfirstchild-chain (rodTemplate always creates the "Rod" folder)
		for _, d in (t:FindFirstChild("Rod") :: Instance):GetChildren() do
			if d:IsA("BasePart") then
				local c = d:Clone()
				for _, j in c:GetDescendants() do
					if j:IsA("JointInstance") or j:IsA("WeldConstraint") or j:IsA("ParticleEmitter") or j:IsA("PointLight") or j.Name == "FXShell" then j:Destroy() end
				end
				c.Anchored = true
				c.Parent = m
			end
		end
		m.Parent = folder
	end
	for _ = 1, workers do
		task.spawn(function()
			while nextRod <= #F.Rods do
				local r = F.Rods[nextRod]
				nextRod += 1
				local ok, err = pcall(publish, r)
				if not ok then warn("[FishingServer] rod preview " .. r.Id .. ": " .. tostring(err)) end
			end
		end)
	end
end)

-- depth-mode gear for every client to clone (ReplicatedStorage.FishingGear.Bobber / .Sinker; RodModels.Gear)
task.spawn(function()
	local folder = Instance.new("Folder")
	folder.Name = "FishingGear"
	for name, g in RodModels.Gear do
		local ok, p = pcall(AssetService.CreateMeshPartAsync, AssetService, Content.fromUri(g.Mesh),
			{ CollisionFidelity = Enum.CollisionFidelity.Box })
		if ok and p then
			p.Name, p.Size, p.Color, p.Material = name, g.Size, Color3.new(1, 1, 1), Enum.Material.SmoothPlastic
			setPhys(p)
			p.Anchored = true
			p.CFrame = g.CF
			local m = Instance.new("Model")
			m.Name = name
			p.Parent = m
			m.WorldPivot = CFrame.identity   -- the bobber's waterline / the sinker's centre
			m.Parent = folder
		else
			warn("[FishingServer] gear mesh " .. name .. " failed, clients keep the part stand-in: " .. tostring(p))
		end
	end
	local old = RS:FindFirstChild("FishingGear")
	if old then old:Destroy() end
	folder.Parent = RS
end)

-- the rod a player has in hand (any rod)
local function rodOf(p: Player): Tool?
	local char = p.Character
	if not char then return nil end
	for _, t in char:GetChildren() do
		if F.IsRod(t) then return t :: Tool end
	end
	return nil
end
local function rodStat(p: Player, key: string): number
	local t = rodOf(p)
	local v = t and t:GetAttribute(key)
	return typeof(v) == "number" and v or F.Rod[key]
end
local function rodDef(p: Player): { [string]: any }
	local t = rodOf(p)
	return F.RodById[t and t:GetAttribute("RodId") or ""] or F.RodById[F.StarterRod]
end
-- the player's depth mode (FishingConfig.Modes)
local function modeOf(p: Player): string
	local m = p:GetAttribute("FishMode")
	return (m == "Shallow" or m == "Deep") and m or F.Modes.Default
end

-- ================================================================ the fishing light (GearConfig "Light", 2026-11-18)
-- It sits on the HOOK (the user, 2026-11-18: "lights on the hook; lanterns are hand-held or on boats"): a small lamp
-- clipped on the line just above the hook, lens down at the bait, and its PointLight on the server hook part (makeHook).
-- The lamp is the Blender housing (RodModels.Gear.RodLightBody / RodLightLens; parts if the meshes fail), built here into
-- ReplicatedStorage.GearPreviews.Light; every client draws it on every fisher's hook (FishingClient, attribute GearLight).
local rodLightKit: Model? = nil
local lightBuilding = false
local function rodLightTemplate(): Model
	while lightBuilding do task.wait() end   -- another call is loading the meshes (CreateMeshPartAsync yields)
	if rodLightKit then return rodLightKit end
	lightBuilding = true
	local m = Instance.new("Model")
	m.Name = "RodLight"
	local G = RodModels.Gear
	local ok = G.RodLightBody ~= nil and G.RodLightLens ~= nil and pcall(function()
		for _, key in { "RodLightBody", "RodLightLens" } do
			local g = G[key]
			local p = AssetService:CreateMeshPartAsync(Content.fromUri(g.Mesh), { CollisionFidelity = Enum.CollisionFidelity.Box })
			p.Name = key == "RodLightBody" and "Body" or "Lens"
			p.Size = g.Size
			p.CFrame = g.CF   -- housing space: the clamp centre on the blank at the origin, the lens facing -Z (toward the tip)
			p.Color = key == "RodLightBody" and Color3.new(1, 1, 1) or Color3.fromRGB(255, 220, 170)
			p.Material = key == "RodLightBody" and Enum.Material.SmoothPlastic or Enum.Material.Neon
			setPhys(p)
			p.Parent = m
		end
	end)
	if not ok then   -- part stand-in: a dark brass can under the blank with a glowing lens
		m:ClearAllChildren()
		local body = Instance.new("Part")
		body.Name, body.Shape, body.Size = "Body", Enum.PartType.Cylinder, Vector3.new(0.34, 0.2, 0.2)
		body.CFrame = CFrame.new(0, -0.15, 0) * CFrame.Angles(0, math.rad(90), 0)
		body.Color, body.Material = Color3.fromRGB(58, 48, 36), Enum.Material.SmoothPlastic
		local lens = Instance.new("Part")
		lens.Name, lens.Shape, lens.Size = "Lens", Enum.PartType.Cylinder, Vector3.new(0.04, 0.16, 0.16)
		lens.CFrame = CFrame.new(0, -0.15, -0.18) * CFrame.Angles(0, math.rad(90), 0)
		lens.Color, lens.Material = Color3.fromRGB(255, 220, 170), Enum.Material.Neon
		for _, p in { body, lens } do
			p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
			setPhys(p)
			p.Parent = m
		end
	end
	m.WorldPivot = CFrame.identity   -- the pivot is the clamp on the blank (housing-space origin), whichever pieces were built
	local glow = Instance.new("PointLight")   -- the housing's own small glow (the hook light does the fishing)
	glow.Name, glow.Range, glow.Brightness, glow.Shadows = "Glow", 5, 0.8, false
	glow.Parent = m:FindFirstChild("Lens")
	rodLightKit = m
	lightBuilding = false
	return m
end


-- previews for the Rod Rack gear pages (2026-11-18): ReplicatedStorage.GearPreviews.<Slot>.<Id>, plain anchored Models
-- like RodPreviews (clients cannot load meshes by id themselves). Bait = its Blender mesh (RodModels.Baits); Light = the
-- hook lamp or charm alone, the lens in the light's colour; Lantern = the boat lantern's own meshes
-- (BoatFX), flame in the lantern's colour and the pane tinted toward it so the cards tell them apart.
task.spawn(function()
	local root = Instance.new("Folder")
	root.Name = "GearPreviews"
	local function slot(name: string): Folder
		local f = Instance.new("Folder")
		f.Name = name
		f.Parent = root
		return f
	end
	local function settle(m: Model)   -- anchored, no joints or lights (a ViewportFrame draws neither)
		for _, d in m:GetDescendants() do
			if d:IsA("JointInstance") or d:IsA("WeldConstraint") or d:IsA("Light") then
				d:Destroy()
			elseif d:IsA("BasePart") then
				d.Anchored = true
			end
		end
	end
	local baits = slot("Bait")
	for _, item in Gear.Items.Bait do
		local spec = RodModels.Baits[item.Id]
		local ok, p = false, nil
		if spec then ok, p = pcall(AssetService.CreateMeshPartAsync, AssetService, Content.fromUri(spec.Mesh)) end
		if ok and p then
			local m = Instance.new("Model")
			m.Name = item.Id
			p.Name, p.Size, p.CFrame = "Bait", spec.Size, CFrame.identity
			p.Color, p.Material = Color3.new(1, 1, 1), Enum.Material.SmoothPlastic   -- vertex colours show through white
			p.Parent = m
			settle(m)
			m.Parent = baits
		elseif spec then
			warn("[FishingServer] bait preview mesh failed: " .. item.Id)
		end
	end
	-- the hook lamp alone, as it hangs in the water: lens down. Model pivot = the clamp, -Y = down the line (housing space
	-- has the lens toward -Z, turned here so -Z points down). No line or hook in the preview (the user, 2026-12-04: "put only
	-- the lights"); FishingClient clones the same model onto the hook.
	local lights, kit = slot("Light"), rodLightTemplate()
	-- a Light Charm (RodModels.Charms, 2026-11-21) hangs from its loop at the origin, down -Y; a light without one keeps the can
	local function charmFor(item: any): Model?
		local spec = RodModels.Charms and RodModels.Charms[item.Id]
		if not spec then return nil end
		local m = Instance.new("Model")
		m.Name = item.Id
		local ok = pcall(function()
			for _, key in { "Body", "Lens", "Loop" } do
				local g = spec[key]
				local p = AssetService:CreateMeshPartAsync(Content.fromUri(g.Mesh), { CollisionFidelity = Enum.CollisionFidelity.Box })
				p.Name, p.Size, p.CFrame = key, g.Size, g.CF
				p.Color = key == "Lens" and Color3.new(1, 1, 1):Lerp(item.Color, 0.6) or Color3.new(1, 1, 1)   -- vertex colours show through white
				p.Material = key == "Loop" and Enum.Material.Metal or Enum.Material.SmoothPlastic
				setPhys(p)
				p.Parent = m
			end
		end)
		if not ok then
			warn("[FishingServer] light charm meshes failed: " .. item.Id)
			return nil
		end
		m.WorldPivot = CFrame.identity
		local glow = Instance.new("PointLight")   -- a faint glow of its own (the hook light does the fishing)
		glow.Name, glow.Range, glow.Brightness, glow.Shadows, glow.Color = "Glow", 4, 0.6, false, item.Color
		glow.Parent = m:FindFirstChild("Lens")
		return m
	end
	for _, item in Gear.Items.Light do
		local charm = charmFor(item)
		local m = charm or kit:Clone()
		m.Name = item.Id
		if not charm then
			m:PivotTo(CFrame.Angles(math.rad(-90), 0, 0))
		end
		m.WorldPivot = CFrame.identity
		local lens = m:FindFirstChild("Lens")   -- lihfolk-ignore: findfirstchild-chain (checked on the next line)
		if lens and lens:IsA("BasePart") and not charm then lens.Color = item.Color end
		settle(m)
		m.Parent = lights
	end
	local lanterns, C = slot("Lantern"), BoatFX.Colors
	for _, item in Gear.Items.Lantern do
		local m = Instance.new("Model")
		m.Name = item.Id
		local tint = item.Color or C.Flame
		for _, piece in { { "Lantern_Metal", C.Metal, Enum.Material.Metal, 0 }, { "Lantern_Glass", C.Glass:Lerp(tint, 0.55), Enum.Material.SmoothPlastic, 0.35 },
			{ "Lantern_Flame", tint, Enum.Material.Neon, 0 } } do
			local p = BoatFX.MakePart(piece[1])
			if p then
				p.CFrame = CFrame.new(BoatFX.Pieces[piece[1]].Center) * BoatFX.MeshRot
				p.Color, p.Material, p.Transparency = piece[2], piece[3], piece[4]
				p.Parent = m
			end
		end
		settle(m)
		if #m:GetChildren() > 0 then m.Parent = lanterns end
	end
	local bracket = BoatFX.MakePart("Lantern_Bracket")   -- the Shipwright's preview hangs the lantern on its boat (BoatMenu)
	if bracket then
		bracket.Anchored, bracket.Color, bracket.Material = true, C.Bracket, Enum.Material.Metal
		bracket.Parent = root
	end
	local old = RS:FindFirstChild("GearPreviews")
	if old then old:Destroy() end
	root.Parent = RS
end)

-- give the player their chosen rod (replacing any other rod; keeps it in hand if a rod was in hand)
local function giveRod(p: Player)
	local profile = Data.Profile(p)
	if not profile or profile.StoryStep == "Intro" or p:GetAttribute("StarterPending") then return end
	local want = Data.Rod(p)
	-- build (or fetch) the template first: it can yield on mesh loading, and the check-and-replace below must not,
	-- or two calls at once (spawn + profile load) both find no rod and both give one (seen: two rods in the hotbar)
	local template = rodTemplate(want)
	local bp = p:FindFirstChildOfClass("Backpack")
	if not bp then return end
	local inHand = false
	for _, holder in { bp, p.Character } do
		for _, t in holder and holder:GetChildren() or {} do
			if F.IsRod(t) then
				if t:GetAttribute("RodId") == want then return end   -- already has it
				if t.Parent ~= bp then inHand = true end
				t:Destroy()
			end
		end
	end
	local tool = template:Clone()
	tool.Parent = bp
	local hum = p.Character and p.Character:FindFirstChildOfClass("Humanoid")
	if inHand and hum then hum:EquipTool(tool) end
end
-- ================================================================ the rod on your back (2026-11-18, the user)
-- While the rod Tool sits in the Backpack, a copy of it (ReplicatedStorage.RodPreviews.<RodId>) is welded across the
-- character's back, handle low on the right, tip over the left shoulder, reel facing out; it goes when the rod is taken
-- up. Server-side, so everyone sees it. Massless and non-colliding (a passenger's weld change is covered by BoatServer's
-- ownership re-assert). Checked a few times a second for every player (cheap: nothing is rebuilt unless it changed).
local BACK_CF = CFrame.new(0, 0, 0.62) * CFrame.Angles(0, 0, math.rad(40)) * CFrame.new(0, -1.9, 0)
	* CFrame.Angles(math.rad(90), 0, 0) * CFrame.Angles(0, 0, math.pi)   -- torso space; rod space: blank along -Z, reel -Y
local function updateBackRod(p: Player)
	local char = p.Character
	if not char then return end
	local torso = char:FindFirstChild("Torso") or char:FindFirstChild("UpperTorso")
	local hum = char:FindFirstChildOfClass("Humanoid")
	local old = char:FindFirstChild("BackRod")
	local bp = p:FindFirstChildOfClass("Backpack")
	local stowed: Tool? = nil
	for _, t in bp and bp:GetChildren() or {} do
		if F.IsRod(t) then stowed = t :: Tool end
	end
	local id = stowed and stowed:GetAttribute("RodId")
	local compact = p:GetAttribute("InMenu") == true or char:GetAttribute("MenuApproach") == true
	local want = torso ~= nil and torso:IsA("BasePart") and hum ~= nil and hum.Health > 0 and id ~= nil and rodOf(p) == nil
	if old and (not want or old:GetAttribute("RodId") ~= id or old:GetAttribute("Compact") ~= compact) then
		old:Destroy()
		old = nil
	end
	if not want or old then return end
	local folder = RS:FindFirstChild("RodPreviews")
	local src = folder and folder:FindFirstChild(id :: string)
	if not src then return end   -- previews still loading: the next check builds it
	local m = src:Clone() :: Model
	m.Name = "BackRod"
	m:SetAttribute("Compact", compact)
	m:SetAttribute("RodId", id)
	m.WorldPivot = CFrame.identity   -- rod space: the hand on the cork at the origin
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored, d.CanCollide, d.CanQuery, d.CanTouch, d.Massless = false, false, false, false, true
		end
	end
	local carry = BACK_CF
	if compact then
		-- Tuck the preview inside the porch posts. Keep the tool itself full size.
		local menu = require(RS:WaitForChild("MenuConfig"))
		m:ScaleTo(m:GetScale() * menu.BackRodScale)
		carry = menu.BackRodPose
	end
	m:PivotTo((torso :: BasePart).CFrame * carry)
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") then
			local w = Instance.new("WeldConstraint")
			w.Part0, w.Part1, w.Parent = torso, d, d
		end
	end
	m.Parent = char
end
task.spawn(function()
	while true do
		task.wait(0.25)
		for _, p in Players:GetPlayers() do
			local ok, err = pcall(updateBackRod, p)
			if not ok then warn("[FishingServer] back rod: " .. tostring(err)) end
		end
	end
end)

-- where the line leaves the rod (falls back to above the player)
local function rodTip(p: Player): Vector3
	local t = rodOf(p)
	local tip = t and t:FindFirstChild("RodTip", true)
	if tip and tip:IsA("Attachment") then return tip.WorldPosition end
	local root = p.Character and p.Character:FindFirstChild("HumanoidRootPart")
	return (root and root:IsA("BasePart")) and root.Position + Vector3.new(0, 3, 0) or Vector3.zero
end

-- ================================================================ fish around the hook
type Fish = { [string]: any }
type Session = { [string]: any }
local sessions: { [Player]: Session } = {}
local leaving: { Fish } = {}   -- fish swimming away after a session ended
local liveBait: { [Player]: string } = {}   -- FishId of the small fish on the hook (player attribute LiveBait = its species)
local function setLive(p: Player, id: string?)
	liveBait[p] = id
	local rec = id and Data.FishRec(p, id)
	p:SetAttribute("LiveBait", rec and rec.Sp or nil)
	p:SetAttribute("LiveBaitId", id)   -- Economy never sells the fish on the hook
end
local pushGear: (p: Player) -> () -- set below the remotes: equipped gear to attributes + the Rod Rack payload

local function setFlag(f: Fish, name: string, v: any)
	if f.model:GetAttribute(name) ~= v then f.model:SetAttribute(name, v) end
end
-- what the fish is doing, for its animation (FishClient): Inspect, Bite, Lunge, Struggle, Thrash, Leap, Tired, Final
local function setAct(f: Fish, act: string?)
	setFlag(f, "Act", act)
end

-- which species can be around this hook: the biome (with weather / night / rarity odds), alive near this depth,
-- landable on a rod; plus the special zone's own species
local LUCK_POW = { Common = 0, Uncommon = 0.3, Rare = 0.6, Epic = 0.8, Legendary = 1, Mythical = 1.25, Unique = 1.4, Secret = 0, Divine = 0 }   -- how strongly rod Luck lifts each rarity (specials: never)
Rarity.Check(CFG.Species, { LUCK_POW = LUCK_POW, RarityStrength = CFG.FishingDefaults.RarityStrength,
	RarityValue = CFG.RarityValue, ThrowRarity = F.Abilities.ThrowRarity })
local canLand = F.CanLand
-- rod passives (FishingConfig Rods[].Passive): NONE for a rod without one, so every read is a plain field
local NONE = {}
local streak: { [Player]: number } = {}   -- fish landed in a row without losing one (the Streak passive)
local caveForced: { [Player]: boolean } = {}   -- FishMode was switched to Shallow by the cave water (put back outside)
local bloom: { [Player]: number } = {}    -- the Bloom passive: luck x this on the next cast (set by a catch, spent by a cast)
local function stormy(): boolean
	return Econ.StormStates[specialWeather:GetAttribute("State") or ""] == true
end
-- the luck a passive adds for this cast: night / day / storm, the hook's depth, the streak
local function passiveLuck(s: Session, pv: any, night: boolean): number
	local k = 1
	if pv.NightLuck and night then k *= pv.NightLuck end
	if pv.DayLuck and not night then k *= pv.DayLuck end
	if pv.Solar then
		k *= F.SolarLuck(pv.Solar, Lighting.ClockTime, CFG.NightTo, CFG.NightFrom, specialWeather:GetAttribute("State") or "")
	end
	if pv.StormLuck and stormy() then k *= pv.StormLuck end
	if pv.DepthLuck and s.hookPos then
		k += pv.DepthLuck * math.max(0, CaveWater.Height(s.hookPos.X, s.hookPos.Z, s.hookPos.Y) - s.hookPos.Y) / 100
	end
	if pv.Streak then k += math.min(pv.Streak.Max, pv.Streak.Per * (s.streak or 0)) end
	if s.bloom then k *= s.bloom end   -- the cast after a bloom
	return k
end
-- a passive shows on the hooked fish: clients play it from the model's RodFX attribute ("Kind#n", FishingClient)
local function rodFX(f: Fish, kind: string)
	f.fxN = (f.fxN or 0) + 1
	f.model:SetAttribute("RodFX", kind .. "#" .. f.fxN)
end
-- live bait (a small fish from the bag on the hook, key L): only hunters come, from farther, and readily
local LIVE = { Weight = 4, Detect = 2, Lure = 1.5 }
local isHunter = Gear.IsHunter
-- how strongly a live fish draws the big ones (the user, 2026-11-18: rarer and bigger bait attracts bigger fish).
-- 1 = a small common fish; each rarity rank adds 0.35, each tenfold of weight past 0.1 kg adds 0.4 (a 0.05 kg Clownfish
-- = 1, a 3 kg Rare Barracuda ~2.3, a 17 kg Conger ~2.3 + its rank). Used three ways (candidates / spawnFish): bigger
-- species weigh more ((length / 3 studs) ^ (0.6 x (bias - 1))), the size roll leans to Big / Huge (x bias), and luck
-- rises 15 % per rank of the bait.
local function liveBias(rec: any): (number, number)   -- (big-fish bias, luck multiplier)
	local rank = math.max(0, ((rec and Rarity.Get(rec.Ra or "Common").Rank) or 1) - 1)   -- Common 0 .. Unique 6
	local kg = rec and tonumber(rec.Kg) or 0.1
	return math.clamp(1 + 0.35 * rank + 0.4 * math.max(0, math.log10(math.max(kg, 1e-3)) + 1), 1, 4), 1 + 0.15 * rank
end
local REF_LEN = 3   -- studs: a live fish's pull towards big species is measured against a 3-stud fish

-- reach: how far into the fog the angler's lantern carries them (VoidServer); void fish past it do not come
local function candidates(s: Session, mode: string, reach: number?): { [string]: any }
	local list = {}
	local y = s.hookPos.Y
	local zoneR = s.zone and s.zone.Rarity or {}
	local biomeR = s.bdata.Rarity or {}
	local bait = (not s.live and s.bait) or Gear.Get("Bait", nil)   -- a live fish replaces the bait (the Worm has no effects)
	local light = s.light or Gear.Get("Light", nil)
	local ctx = s.ctx or { night = Gear.IsNight(), mode = mode }
	local pv = s.pv or NONE
	local luck = (s.rod.Stats.Luck or 1) * Gear.Mod(bait, "Luck") * Gear.Mod(light, "Luck") * (s.liveLuck or 1)
		* Gear.Mod(pv, "Luck") * passiveLuck(s, pv, ctx.night == true)
	local now = os.time()
	local localBoost = now < (RS:GetAttribute("LuckBoostEnds") or 0) and RS:GetAttribute("LuckBoost") or 1
	local globalBoost = now < (RS:GetAttribute("GlobalLuckEnds") or 0) and RS:GetAttribute("GlobalLuck") or 1
	-- Never stack admin events or lower an already stronger natural roll.
	local boost = math.max(localBoost, globalBoost)
	if boost > 1 then luck = math.max(luck, math.min(25, luck * boost)) end
	local base, geared = 0, 0
	if FishService.SpeciesWeights then
		for name, e in FishService.SpeciesWeights(s.biome, s.water, math.min(VoidZone.Depth(s.hookPos.X, s.hookPos.Z), reach or VoidZone.WrapAt)) do
			local spec = e.spec
			if canLand(s.rod, name) and FishBuilder.Extent(name)
				and y >= spec.Depth[1] - F.SinkTolerance and y <= spec.Depth[2] + F.RiseTolerance then
				local r = spec.Rarity or "Common"
				local o = Rarity.Odds(r)   -- biome / zone tables key the odds class
				local w0 = e.Weight * (biomeR[o] or 1) * (zoneR[o] or 1) * luck ^ LUCK_POW[r]
				if F.ModeOf(spec) == mode then base += w0 end   -- what a plain worm with no light would draw here
				-- live bait: hunters only, whatever the depth mode (the depth band still applies)
				local fits = if s.live then isHunter(spec) else F.ModeOf(spec) == mode
				if fits then
					-- the bait draws fish by how much they like it, relative to the worm (so the worm keeps today's odds);
					-- a live fish is fish bait, and the bait's own effects step aside for it
					local likes = F.Profile(spec).Bait
					local draw = s.live and (likes.Fish or 0.5) / (likes[Gear.Starter.Bait] or 1) * LIVE.Weight
							* (FishBuilder.Extent(name).Magnitude / REF_LEN) ^ (0.6 * ((s.liveBig or 1) - 1))   -- big bait, big fish
						or (likes[bait.Kind] or 0.5) / (likes[Gear.Starter.Bait] or 1) * Gear.Weight(bait, spec, ctx)
					draw *= Gear.Weight(light, spec, ctx) * Gear.Weight(pv, spec, ctx)
					if draw > 0 then
						list[name] = { Weight = w0 * draw, spec = spec }
						geared += w0 * draw
					end
				end
			end
		end
	end
	-- Weights only set the odds between the fish that come; a factor every candidate shares (a light that repels all
	-- the bobber's surface fish, a live fish's x4) would cancel out. So the geared pool against the plain one also sets
	-- how often fish arrive (s.draw, used for the next arrival). The Worm with no light gives exactly 1.
	s.draw = base > 0 and math.clamp(geared / base, 0.15, 3) or 1
	if s.zone and s.zone.Species and not s.live then
		-- zone weights are percent of arrivals: the zone fills that share whatever the biome offers
		local native, share = 0, 0
		for _, e in list do native += e.Weight end
		for _, w in s.zone.Species do share += w end
		local unit = native > 0 and native / math.max(1, 100 - share) or 1
		for name, w in s.zone.Species do
			local spec = CFG.Species[name]
			if spec and FishBuilder.Extent(name) and F.ModeOf(spec) == mode and (not s.zone.Live or canLand(s.rod, name)) then
				local cur = list[name]
				list[name] = { Weight = (cur and cur.Weight or 0) + w * unit, spec = spec, zone = true }
			end
		end
	end
	return list
end

-- ================================================================ event fish: one catcher per server (FishConfig Event)
-- An Event species (the Abyssal Leviathan) is in at most one player's water at a time.
--   - It is that player's from the moment it swims in at their hook until its model is gone: caught, got away, or swam
--     off. Meanwhile nobody's hook can draw it, including the holder's next cast.
--   - Every exit ends in despawn() -> :Destroy(), so the lock is freed on Destroying.
--   - ReplicatedStorage attribute "EventFish_<species>" = the holder's UserId (nil = free).
--   - The whole server hears when it is hooked, landed or lost, on the admin banner.
--   - One player gets it for EVENT_HOLD seconds at most (stepSession). After that it swims off, or breaks free if
--     hooked: an idle or stalled line must not keep it from the whole server. Fights with it last well under a minute.
--     In Studio, ReplicatedStorage attribute DebugEventHold overrides the limit for tests.
local EVENT_HOLD = 180
local eventHeld: { [string]: Model } = {}
local function eventFree(name: string): boolean
	local m = eventHeld[name]
	return not (m and m.Parent)   -- (a model removed without :Destroy() frees it too)
end
local function holdEvent(name: string, m: Model, p: Player)
	eventHeld[name] = m
	RS:SetAttribute("EventFish_" .. name, p.UserId)
	m.Destroying:Once(function()
		if eventHeld[name] == m then
			eventHeld[name] = nil
			RS:SetAttribute("EventFish_" .. name, nil)
		end
	end)
end
local function announceEvent(f: Fish, p: Player, what: string)
	if not f.spec.Event then return end
	if what == "Landed" then remote:FireClient(p, "EventCinematic", f.name) end   -- the catcher only (client/LeviathanCatchCine)
	local folder = RS:FindFirstChild("Admin")
	local banner = folder and folder:FindFirstChild("Announcement")
	if not (banner and banner:IsA("RemoteEvent")) then return end
	local fish = f.spec.Name or f.name
	local text = if what == "Hooked" then string.format("%s has the %s on the line!", p.DisplayName, fish)
		elseif what == "Landed" then string.format("%s landed the %s!", p.DisplayName, fish)
		else string.format("The %s broke free of %s's line.", fish, p.DisplayName)
	banner:FireAllClients(text, if what == "Landed" then "LEGENDARY CATCH" else "THE TRENCH STIRS")
end

-- (2026-12-10) the island whose centre is within Mutations.NearRadius of the hook (the mutations' island mods)
local function nearIsland(pos: Vector3): string?
	local best, bd = nil, Mutations.NearRadius
	for id, c in Economy.IslandAt do
		local d = Vector3.new(pos.X - c.X, 0, pos.Z - c.Z).Magnitude
		if d < bd then best, bd = id, d end
	end
	return best
end

local function spawnFish(p: Player, s: Session)
	local pick = FishService.PickWeighted
	if not pick then return end
	local forced = s.force and CFG.Species[s.force]   -- Studio debug: this species, whatever the biome / depth
	local mode = modeOf(p)
	local list = forced and { [s.force] = { Weight = 1, spec = forced, zone = true } } or candidates(s, mode, p:GetAttribute("FogReach"))
	-- Secret / Divine fish: their own flat roll per arrival, only where the biome, the current weather, the hour and the
	-- hook's depth all meet that fish's conditions (shared/SpecialFish). Rod luck, bait, biome and zone odds do not apply.
	-- odds (CatchOdds): pList = the chance the arrival comes from the weighted list, pSp = this species' chance
	local pList, pSp = 1, nil :: number?
	if not forced and not s.live then
		local sctx = { biome = s.biome, state = specialWeather:GetAttribute("State") or "", clock = Lighting.ClockTime,
			y = s.hookPos.Y, tol = { F.SinkTolerance, F.RiseTolerance } }
		local sp = Special.Roll(rnd, sctx, "Rod", (s.pv or NONE).Special)
		local sprob = Special.Probabilities(sctx, "Rod", (s.pv or NONE).Special)
		for nm, pr in sprob do   -- a special this rod cannot hold falls through to the list (as below)
			if CFG.Species[nm] and canLand(s.rod, nm) and FishBuilder.Extent(nm) then pList -= pr end
		end
		if sp and CFG.Species[sp] and canLand(s.rod, sp) and FishBuilder.Extent(sp) then
			list = { [sp] = { Weight = 1, spec = CFG.Species[sp] } }
			pSp = sprob[sp]
		end
	end
	if RunService:IsStudio() then p:SetAttribute("FishDraw", s.draw) end   -- Studio only: the gear's arrival-rate factor, for tuning
	for nm, c in list do   -- an event fish already at someone's hook (this player's too) cannot come to another
		if c.spec and c.spec.Event and not eventFree(nm) then list[nm] = nil end
	end
	local name, e = pick(list)
	if name and not forced and not pSp then
		local sum = 0
		for _, c in list do sum += c.Weight end
		pSp = sum > 0 and pList * e.Weight / sum or nil
	end
	s.none = name == nil
	p:SetAttribute("FishNone", s.none or nil)
	if not name then return end
	local spec = e.spec
	local hook = s.hookPos
	local pos: Vector3? = nil
	-- the fishing camera looks at the hook from the player's side: arrivals start behind it (that side, +-75 deg)
	local toPlayer = flat(rodTip(p) - hook)
	local base = toPlayer.Magnitude > 1 and math.atan2(toPlayer.Z, toPlayer.X) or rnd:NextNumber(0, math.pi * 2)
	for try = 1, 16 do
		-- from the shore the player's side is land: then any direction, a bit farther out
		local a = try <= 8 and base + math.rad(rnd:NextNumber(-75, 75)) or rnd:NextNumber(0, math.pi * 2)
		local d = range(F.SpawnDist) + (try <= 8 and 0 or 12)
		local x, z = hook.X + math.cos(a) * d, hook.Z + math.sin(a) * d
		local cave = CaveWater.At(Vector3.new(x, hook.Y, z))   -- the cavern's swamp: shallow, a thin band under the film
		local lo = cave and floorAt(x, z, hook.Y + 2) + 0.3 or floorAt(x, z) + 2
		local hi = cave and cave - 0.5 or Ocean.GetHeight(x, z) - 2
		if cave and F.LandAt(x, z, {}, hook.Y) then hi = lo - 1 end   -- a bank, stone or rock there: another spot
		if not e.zone then lo, hi = math.max(lo, spec.Depth[1]), math.min(hi, spec.Depth[2]) end
		if lo <= hi then
			pos = Vector3.new(x, math.clamp(hook.Y + rnd:NextNumber(-6, 6), lo, hi), z)
			break
		end
	end
	if not pos then return end
	-- size class (shared/FishSizes): the bobber draws small fish, the sinker big ones; a heavy bait (chum ball) skews
	-- towards the big ones, a live fish by its own rarity and weight (liveBias). Then the kg inside the class.
	local big = (s.live and (s.liveBig or 1) or Gear.Mod(s.bait, "Big")) * Gear.Mod(s.pv or NONE, "Big")
	local cls, pSize = FishSizes.Pick(rnd, F.Modes[mode].Sizes, big)
	-- mutation (shared/Mutations): biome, weather, night, the island near the hook, a live starfall, the rod's passive
	local pv = s.pv or NONE
	local weather = specialWeather:GetAttribute("State") or ""
	local mctx = { biome = s.biome, state = weather, night = Gear.IsNight(),
		near = nearIsland(hook), starfall = s.zone ~= nil and s.zone.Live == "StarfallPos", mult = pv.Mutation,
		signature = pv.Signature, storm = Econ.StormStates[weather] == true }
	local modds, pNormal = Mutations.Odds(mctx)
	local mut = Mutations.Roll(rnd, mctx)
	if RunService:IsStudio() then   -- Studio tests: force a class / a mutation (the odds shown stay the real ones)
		local fc, fm = workspace:GetAttribute("SizeForce"), workspace:GetAttribute("MutationForce")
		if typeof(fc) == "string" and FishSizes.Classes[fc] then
			local w, sum = FishSizes.Weights(F.Modes[mode].Sizes, big)
			cls, pSize = fc, w[fc] / sum
		end
		if typeof(fm) == "string" then mut = Mutations.ById[fm] and fm or nil end
	end
	local kg, scale = FishSizes.RollKg(rnd, name, spec, cls)   -- rolled now: it sets the fight, and the same kg goes into the bag
	local size = { Name = cls, Scale = scale }
	local variant = mut and { Name = mut } or nil
	local odds = pSp and CatchOdds.N(pSp, pSize, mut and modds[mut] or pNormal) or nil
	local ext = FishBuilder.Extent(name) :: Vector3
	local prof = F.Profile(spec)
	local m = Instance.new("Model")
	m.Name = name
	local box = Instance.new("Part")
	box.Name = "Hitbox"
	box.Anchored, box.CanCollide, box.CanTouch, box.CanQuery, box.CastShadow = true, false, false, false, false
	box.Transparency = 1
	box.Size = ext * size.Scale * 0.85
	box.CFrame = CFrame.lookAt(pos, pos + flat(hook - pos))
	box.Parent = m   -- before the model enters workspace.Fish (FishClient waits for it)
	m.PrimaryPart = box
	local rarity = spec.Rarity or "Common"
	local len = math.max(ext.X, ext.Y, ext.Z) * size.Scale
	for k, v in { Species = name, Rarity = rarity, Size = size.Name, Scale = size.Scale, Variant = variant and variant.Name or nil, Weight = kg,
		Value = Econ.Value({ Sp = name, Kg = kg, Va = mut, Sz = cls }),
		Health = 1, MaxHealth = 1, Fleeing = false, Attacking = false, Biting = false, Dangerous = false,
		AnimPhase = rnd:NextNumber(0, math.pi * 2), Lure = p.UserId } do
		m:SetAttribute(k, v)
	end
	m.Parent = fishFolder
	if spec.Event then holdEvent(name, m, p) end
	table.insert(s.fish, {
		model = m, box = box, name = name, spec = spec, prof = prof, pos = pos, vel = Vector3.zero, len = len, r = len * 0.5,
		kg = kg, rel = scale ^ 3, odds = odds,   -- rel: this fish's weight over its species' at scale 1; odds: 1 in N (CatchOdds)
		state = "wander", t = 0, cool = rnd:NextNumber(0, 2), target = nil :: Vector3?, orbit = rnd:NextNumber() < 0.5 and -1 or 1,
		ang = rnd:NextNumber(0, math.pi * 2), rarity = rarity, rank = math.max(0, Rarity.Get(rarity).Rank - 1), size = size, variant = variant, floorT = 0, floor = -600,
		band = e.zone and { -1e4, 1e4 } or { spec.Depth[1] - F.SinkTolerance, spec.Depth[2] + F.RiseTolerance }, zone = e.zone,
		born = now(),   -- an event fish's hold limit counts from here
	})
end

-- steer toward target at speed; slides along rock, stays between the seabed and the surface
local function move(f: Fish, target: Vector3, speed: number, dt: number, turn: number?)
	local to = target - f.pos
	local want = to.Magnitude > 0.05 and to.Unit * math.min(speed, to.Magnitude / dt) or Vector3.zero
	f.vel = f.vel:Lerp(want, 1 - math.exp(-(turn or 3) * dt))
	local step = f.vel * dt
	local params = FishService.WorldParams
	if params and step.Magnitude > 1e-3 then
		local hit = workspace:Raycast(f.pos, step.Unit * (step.Magnitude + f.r * 0.6), params)
		if hit then
			step -= hit.Normal * step:Dot(hit.Normal)
			f.vel -= hit.Normal * f.vel:Dot(hit.Normal)
		end
	end
	local np = f.pos + step
	f.floorT -= dt
	if f.floorT <= 0 then
		f.floorT = 0.3
		f.floor = floorAt(np.X, np.Z, np.Y)
	end
	local hi = CaveWater.Height(np.X, np.Z, np.Y) - 0.8
	local lo = math.min(f.floor + 1, hi)
	f.pos = Vector3.new(np.X, math.clamp(np.Y, lo, hi), np.Z)
	local look = f.vel.Magnitude > 0.05 and f.vel or f.box.CFrame.LookVector
	f.box.CFrame = CFrame.lookAt(f.pos, f.pos + look)
end

-- toward: leave in this direction (behind the fishing camera) instead of straight away from `from`
local function sendAway(f: Fish, from: Vector3, scared: boolean, toward: Vector3?)
	f.state = "leave"
	f.awayDir = toward and unitOr(flat(rotY(toward, rnd:NextNumber(-60, 60))), Vector3.xAxis) or unitOr(flat(f.pos - from), Vector3.xAxis)
	f.leaveT = 0
	setFlag(f, "Attacking", false)
	setFlag(f, "Biting", false)
	setFlag(f, "Fleeing", scared)
	f.model:SetAttribute("HookedBy", nil)
	f.model:SetAttribute("Face", nil)
	f.model:SetAttribute("Tired", nil)
	f.model:SetAttribute("Act", nil)
	f.model:SetAttribute("Nibble", nil)
	f.ab = nil
end

local function despawn(f: Fish)
	if f.model.Parent then f.model:Destroy() end
end

-- ================================================================ sessions
local function publish(p: Player, s: Session?)
	p:SetAttribute("FishState", s and s.state or nil)
	p:SetAttribute("FishT", s and s.t or nil)
	p:SetAttribute("FishTarget", s and s.target or nil)
	p:SetAttribute("FishPower", s and s.power or nil)
	if not s then
		p:SetAttribute("FishTension", nil)
		p:SetAttribute("FishReel", nil)
		p:SetAttribute("FishSnag", nil)
		p:SetAttribute("FishNone", nil)
		p:SetAttribute("FishDepthCap", nil)
	end
end

local function setState(p: Player, s: Session, state: string)
	s.state, s.t = state, now()
	publish(p, s)
end

local function endSession(p: Player)
	local s = sessions[p]
	if not s then return end
	sessions[p] = nil
	if s.live and liveBait[p] ~= s.live then p:SetAttribute("LiveBait", nil) end   -- the cast live fish is gone with the line
	if s.hook then s.hook:Destroy() end
	if s.landing then despawn(s.landing) end
	if s.hooked then announceEvent(s.hooked, p, "Lost") end   -- stopped or left mid-fight
	for _, f in s.fish do
		if f ~= s.landing then
			sendAway(f, s.hookPos or f.pos, false, s.hookPos and flat(rodTip(p) - s.hookPos) or nil)
			table.insert(leaving, f)
		end
	end
	publish(p, nil)
end

local function makeHook(p: Player, pos: Vector3, light: any): BasePart
	local old = hooks:FindFirstChild(tostring(p.UserId))
	if old then old:Destroy() end
	local h = Instance.new("Part")
	h.Name = tostring(p.UserId)
	h.Size = Vector3.new(0.3, 0.3, 0.3)
	h.Anchored, h.CanCollide, h.CanQuery, h.CanTouch, h.CastShadow = true, false, false, false, false
	h.Transparency = 1
	h.CFrame = CFrame.new(pos)
	local ov = Instance.new("ObjectValue")
	ov.Name = "Fish"
	ov.Parent = h
	if light then   -- the hook light under water: the fish (and every player) see the bait in its colour
		local l = Instance.new("PointLight")
		l.Name, l.Color, l.Range, l.Brightness, l.Shadows = "RodLight", light.Color, light.Range, light.Bright, false
		l.Parent = h
	end
	h.Parent = hooks
	return h
end

-- Use the same local water surface for real bites and Studio catches that skip the fight.
local function biteDepth(p: Player, at: Vector3): number
	return modeOf(p) == "Shallow" and 0 or math.max(0, CaveWater.Height(at.X, at.Z, at.Y) - at.Y)
end

local function hookFish(p: Player, s: Session, f: Fish)
	s.biter = nil
	-- (2026-12-13, Fisch-scale F2) the hook's depth under the surface at the bite pays more (EconomyConfig.Depth); Shallow = 0
	s.hookDepth = biteDepth(p, s.hookPos or f.pos)
	s.trench = F.TrenchAssist(s.biome, s.hookDepth)
	f.floorT = 0
	s.hooked = f
	f.state = "hooked"
	local rarityStr = CFG.FishingDefaults.RarityStrength[f.rarity]
	local stamK, pullK = F.FightWeight(f.rel, f.kg)   -- heavier = more stamina, a little more pull
	f.tier = F.TierOf(f.spec)   -- deeper layers: more bursts, faster recovery, a slightly bigger pool
	f.S0 = f.prof.Stamina * F.StaminaScale * stamK * math.sqrt(rarityStr) * math.sqrt(f.tier)
	f.S0 /= 1 + (F.TrenchFatigue - 1) * s.trench
	local pv = s.pv or NONE
	f.S = f.S0 * (1 - (pv.Opening or 0))
	f.resist = f.prof.Resist * F.ResistScale * pullK * rarityStr ^ 0.35 * Gear.Mod(s.light, "Pull") * Gear.Mod(pv, "Pull")   -- UV light: angrier fish
	-- a fish over the rod's weight overloads the line for the whole fight (F.Overload); the passive's clocks start
	s.over = F.OverloadOf(f.kg, rodStat(p, "MaxKg"))
	s.mercy, f.pvT, f.frozen, f.collapsed = pv.Mercy or 0, 0, nil, false
	-- the bite took the bait: a bought bait loses one (or Use) from its stack (a live fish was already spent on the cast)
	if not s.live and not s.bait.Free and not (pv.BaitSave and rnd:NextNumber() < pv.BaitSave) then
		Data.UseBait(p, s.bait.Id, s.bait.Use or 1)
		task.defer(pushGear, p)   -- counts (and the Worm fallback once a stack runs out) to the client
	end
	f.move, f.moveT, f.effort, f.side, f.wig = "Rest", 0.3, range(F.Hold), 1, 0
	f.dir = unitOr(flat(f.pos - rodTip(p)), Vector3.xAxis)
	f.abil = F.AbilitiesOf(f.name, f.rarity, f.variant and f.variant.Name)
	f.lull = pv.Lull or 1   -- Lull: abilities and bursts come this many times less often (pickMove, stepFight)
	f.abT, f.ab, f.slack, f.inked = range(F.Abilities.Every) * 0.6 * f.lull, nil, 0, false
	-- Shallow mode: the strike window (F.ShallowReact by rarity) starts now; reeling before it ends sets the hook
	s.reactBy = modeOf(p) == "Shallow" and now() + (F.ShallowReact[f.rarity] or F.ShallowReact.Common) or nil
	if p:GetAttribute("StoryStep") == modeOf(p) and p:GetAttribute("Set_FirstShift") and s.rod.Id == F.StarterRod
		and (f.rarity == "Common" or f.rarity == "Uncommon") then
		-- Let a first-time angler read the strike cue and recover from one over-tight pull.
		if s.reactBy then s.reactBy += F.ShallowReact.Common end
		s.mercy = math.max(s.mercy, 1)
	end
	s.reacted = s.reel == true
	f.cover, f.coverT, f.toCover, f.snagT, f.age = nil, 0, false, 0, 0
	setAct(f, "Struggle")
	setFlag(f, "Attacking", false)
	setFlag(f, "Biting", true)
	f.model:SetAttribute("HookedBy", p.UserId)
	task.delay(0.5, function() if f.model.Parent then setFlag(f, "Biting", false) end end)
	s.line = (f.pos - rodTip(p)).Magnitude
	s.tension, s.crit = 0.3, 0
	if pv.Daze then   -- Daze: it hangs stunned for the first seconds (frozen, as the Freeze passive's fish)
		f.frozen = pv.Daze
		rodFX(f, "Daze")
	end
	local ov = s.hook and s.hook:FindFirstChild("Fish")
	if ov and ov:IsA("ObjectValue") then ov.Value = f.model end
	for _, o in s.fish do
		if o ~= f then sendAway(o, f.pos, true) end   -- the rest of the fish scatter
	end
	setState(p, s, "Fight")
	-- Heavy: a Big / Huge one or a heavy roll. Over: heavier than the rod is built for (its MaxKg, for the warning)
	remote:FireClient(p, "FishOn", { Kg = f.kg, Heavy = f.rel >= 2.2, Over = s.over > 1 and rodStat(p, "MaxKg") or nil })
	announceEvent(f, p, "Hooked")
end

-- the fish chooses its next manoeuvre; spent fish rest more and make shorter, weaker efforts. Every run (Dash, Run,
-- Dive, burst, final) heads for cover (f.toCover: stepFight steers it at f.cover); holds and thrashing pull away.
local function pickMove(f: Fish, sF: number, away: Vector3)
	local prof = f.prof
	f.toCover = true
	if f.move ~= "Rest" then
		f.toCover = false
		f.move, f.effort = "Rest", range(F.Hold)
		f.moveT = range(prof.Rest) * (1.6 - sF)
		f.dir = rotY(away, rnd:NextNumber(-30, 30))
		return
	end
	f.final = false
	if prof.Final and not f.finalUsed and sF < 0.15 then   -- final struggle
		f.finalUsed, f.final = true, true
		f.move, f.effort, f.moveT = "Run", 1.4, rnd:NextNumber(1.6, 2.4)
		spend(f, "Final")
		f.dir = rotY(away, rnd:NextNumber(-25, 25))
		return
	end
	if sF < 0.2 and rnd:NextNumber() < 0.65 then   -- exhausted: mostly drifts
		f.moveT, f.effort, f.toCover = range(prof.Rest), range(F.Hold), false
		return
	end
	local B = F.Burst
	if sF > B.MinStamina and rnd:NextNumber() < B.Chance * sF * (f.tier or 1) / (f.lull or 1) then   -- power burst straight away from the rod
		f.move, f.effort, f.moveT = "Run", B.Effort, range(B.Time)
		spend(f, "Burst")
		f.dir = rotY(away, rnd:NextNumber(-15, 15))
		return
	end
	local total = 0
	for _, w in prof.Moves do total += w end
	local r, name = rnd:NextNumber() * total, "Resist"
	for k, w in prof.Moves do
		r -= w
		if r <= 0 then name = k break end
	end
	local k = 0.6 + 0.4 * sF
	if name == "Dash" then
		f.effort, f.moveT = 1.3, rnd:NextNumber(0.5, 0.9) * k
		f.dir = rotY(away, rnd:NextNumber(15, 55) * (rnd:NextNumber() < 0.5 and -1 or 1))
	elseif name == "Run" then
		f.effort, f.moveT = 1.05, rnd:NextNumber(1.8, 3.2) * k
		f.dir = rotY(away, rnd:NextNumber(-30, 30))
	elseif name == "Dive" then
		f.effort, f.moveT = 1.0, rnd:NextNumber(1.0, 1.8) * k
		f.dir = (rotY(away, rnd:NextNumber(-20, 20)) + Vector3.new(0, -0.9, 0)).Unit
	else
		f.effort, f.moveT = 0.8, rnd:NextNumber(1.2, 2.2) * k
		f.dir = away
		f.toCover = false
	end
	f.move = name
	spend(f, name)
	if f.lastDir and f.dir:Dot(f.lastDir) < 0.5 then spend(f, "Turn") end   -- a hard change of direction costs too
	f.lastDir = f.dir
end

-- the nearest cover around a hooked fish: rays level, down-and-out and straight down against the seabed and rocks
local COVER_DIRS = { Vector3.new(0, -1, 0) }
for i = 0, 7 do
	local h = Vector3.new(math.cos(i * math.pi / 4), 0, math.sin(i * math.pi / 4))
	table.insert(COVER_DIRS, h)
	table.insert(COVER_DIRS, (h + Vector3.new(0, -1, 0)).Unit)
end
local function findCover(pos: Vector3): Vector3?
	local params = FishService.WorldParams
	if not params then return nil end
	local best, bestD = nil, math.huge
	for _, d in COVER_DIRS do
		local hit = workspace:Raycast(pos, d * F.Snag.Search, params)
		if hit and hit.Distance < bestD then best, bestD = hit.Position, hit.Distance end
	end
	return best
end

-- ================================================================ reeling round islands (2026-12-12)
-- A fish hooked under an island, a pier deck or an overhang must not be reeled straight up through it. While rock
-- blocks the line from the fish to the rod tip AND something is overhead, the line bends at an exit point (f.route) in
-- open water past the island's edge, found from the real geometry: a fan of headings at the fish's own depth, the first
-- point on each free run with nothing overhead; the one on the shortest path fish -> edge -> rod wins.
-- The leash pulls the fish to the exit, then round to the rod as soon as it can see past the edge. No island list.
local ROUTE_FAN, ROUTE_MAX, ROUTE_STEP = 16, 200, 5   -- headings, studs searched, studs between overhead checks
local ROUTE_DRAG = 30   -- studs/s: a routed fish is dragged at most this fast (no jump onto a new exit point)
local ROUTE_STUCK = 5   -- s wedged under an island (dragged, not moving) before a fresh plan, then a snag (stepFight)
-- Both checks cast a small sphere both ways: a thin ray slipped through the seams between Mosswood's column meshes
-- (it "saw" the rod through the island), and a cast never hits a part it starts in or touching (a fish on the underside).
local SEE_R = 0.5
local function roofOver(pos: Vector3, topY: number): boolean   -- anything between pos and topY straight above?
	local params = FishService.WorldParams
	if not params or topY <= pos.Y then return false end
	local up = Vector3.new(0, topY - pos.Y, 0)
	return workspace:Spherecast(pos, SEE_R, up, params) ~= nil
		or workspace:Spherecast(pos + up, SEE_R, -up, params) ~= nil
end
local function sees(a: Vector3, b: Vector3): boolean   -- a straight line from a to b free of rock?
	local params = FishService.WorldParams
	local d = b - a
	if not params or d.Magnitude < 0.5 then return true end
	return workspace:Spherecast(a, SEE_R, d, params) == nil and workspace:Spherecast(b, SEE_R, -d, params) == nil
end
local function roofY(pos: Vector3, R: Vector3): number   -- "overhead" = up to the rod tip or the surface, the higher
	return math.max(R.Y, CaveWater.Height(pos.X, pos.Z, pos.Y)) + 1
end
local function planExit(f: Fish, R: Vector3, topY: number): Vector3?
	local params = FishService.WorldParams
	if not params then return nil end
	local best, bestS, far, farRun = nil, math.huge, nil, 0
	for i = 0, ROUTE_FAN - 1 do
		local a = i * 2 * math.pi / ROUTE_FAN
		local h = Vector3.new(math.cos(a), 0, math.sin(a))
		local hit = workspace:Spherecast(f.pos, 0.6, h * ROUTE_MAX, params)
		local run = hit and math.max(hit.Distance - f.r, 0) or ROUTE_MAX
		if run > farRun then far, farRun = f.pos + h * run, run end
		local dist = ROUTE_STEP
		while dist <= run do
			if not roofOver(f.pos + h * dist, topY) then
				-- a body length past the lip, so the fish clears the edge before it turns up and in
				local w = f.pos + h * math.min(dist + f.r + 2, run)
				if roofOver(w, topY) then w = f.pos + h * dist end
				-- the shortest way round: fish -> edge -> rod. (Preferring an exit that can see the rod picked one 120 studs
				-- off past a wide deck, 2026-12-12 test; an edge the deck still hides is handled by the edge hold.)
				local sc = dist + (R - w).Magnitude
				if sc < bestS then best, bestS = w, sc end
				break
			end
			dist += ROUTE_STEP
		end
	end
	-- nothing open in reach: down the longest free run, planned again from there
	return best or (farRun > ROUTE_STEP and far or nil)
end
-- the bend in the line (f.route), checked a few times a second; s.line grows to the path when the line wraps round a
-- new edge, so the fish is never yanked
local function updateRoute(s: Session, f: Fish, R: Vector3)
	if sees(f.pos, R) then   -- open line to the rod: straight in, as everywhere else
		f.route, f.underRoof, f.edge, f.covered = nil, nil, nil, nil
		return
	end
	local w = f.route
	f.covered = roofOver(f.pos, roofY(f.pos, R))   -- under the island, rod hidden: never landed from here (stepFight)
	if f.covered then
		f.underRoof, f.edge = true, nil
		if w and ((w - f.pos).Magnitude < 2.5 or not sees(f.pos, w)) then w = nil end   -- reached, or a run took it away
		if not w then w = planExit(f, R, roofY(f.pos, R)) end
	elseif f.underRoof then
		-- out from under, the edge still between it and the rod: up to the surface and held there at the edge (f.edge;
		-- a straight pull would drag it back under the deck), to be lifted out over it (land)
		local up = Vector3.new(f.pos.X, CaveWater.Height(f.pos.X, f.pos.Z, f.pos.Y) - 1.5, f.pos.Z)
		if up.Y < f.pos.Y then up = f.pos end
		if sees(f.pos, up) then w, f.edge = up, true end
	end
	if w and w ~= f.route then
		s.line = math.max(s.line, (w - f.pos).Magnitude + (R - w).Magnitude)
	end
	f.route = w
end

-- Count only stored catches on the appropriate rod. A bonus never advances its own counter.
local gifts: { [Player]: number } = {}
local function catchBonus(p: Player, s: Session, f: Fish, info: any, gain: any, flags: any): (number?, boolean)
	if flags.BagFull then return nil, false end
	local pv = s.pv or NONE
	local share = pv.Fee
	if pv.ChainPay then
		streak[p] = (streak[p] or 0) + 1
		share = math.min(pv.ChainPay.Max, streak[p] * pv.ChainPay.Per)
	end
	local fee = math.floor((gain.Worth or 0) * (share or 0) + 0.5)
	if fee > 0 then Economy.Earn(p, fee, "RodFee", s.rod.Id) end
	local extra = false
	if not f.spec.Event and (pv.GiftEvery or (pv.Twin and pv.Twin > 0)) then
		if pv.GiftEvery then gifts[p] = math.min(pv.GiftEvery, (gifts[p] or 0) + 1) end
		local due = if pv.GiftEvery then gifts[p] == pv.GiftEvery else rnd:NextNumber() < pv.Twin
		local profile = due and Data.Profile(p)
		if profile and #profile.Bag < F.MaxBag then
			local bonus = table.clone(info)
			bonus.Odds = nil
			if pv.GiftEvery then
				local kg, scale = FishSizes.RollKg(rnd, f.name, f.spec, "Tiny")
				bonus.Kg, bonus.Scale, bonus.Size = kg, scale, "Tiny"
				bonus.Length, bonus.Variant, bonus.Value = nil, nil, nil
				gifts[p] = 0
			end
			local rec2, flags2 = Data.AddCatch(p, bonus, rnd)
			if not flags2.BagFull then
				extra = true
				Economy.OnCatch(p, rec2, flags2)
			end
		end
	end
	return if fee > 0 then fee else nil, extra
end

local function land(p: Player, s: Session, f: Fish)
	s.landing = f
	s.hooked = nil
	f.state = "landing"
	f.landFrom = f.pos
	-- rock between the water and the rod tip (an island's edge, a deck's railing): the lift goes straight up out of the
	-- water to f.liftVia, then across to the rod. Both legs are checked with a sphere near the fish's own size; the
	-- point goes higher, then a little out from the edge, until both are clear. (A curve through a high point still cut
	-- in across a railing on the first test: it drifts toward the rod from the start, and the rod moves while it lifts.)
	local liftTo = rodTip(p) - Vector3.new(0, f.len * 0.5 + 0.5, 0)
	f.liftVia = nil
	local params = FishService.WorldParams
	if params and not sees(f.pos, liftTo) then
		local rr = math.clamp(f.r * 0.6, SEE_R, 1.5)
		local function clear(a: Vector3, b: Vector3): boolean
			local d = b - a
			return d.Magnitude < 0.5 or (workspace:Spherecast(a, rr, d, params) == nil and workspace:Spherecast(b, rr, -d, params) == nil)
		end
		local outward = unitOr(flat(f.pos - liftTo), Vector3.xAxis)
		local top = math.max(liftTo.Y, f.pos.Y)
		for _, out in { 0, 1.5, 3 } do
			local from = f.pos + outward * out
			for rise = 1.5, 25, 1.5 do
				local via = Vector3.new(from.X, top + rise, from.Z)
				f.liftVia = via
				if clear(f.pos, from) and clear(from, via) and clear(via, liftTo) then break end
				f.liftVia = nil
			end
			if f.liftVia then break end
		end
		-- shortcut: nothing clear in reach (the rod pokes into a wall) = the highest path tried, the old hang below the tip
		f.liftVia = f.liftVia or Vector3.new(f.pos.X, top + 25, f.pos.Z)
	end
	setFlag(f, "Fleeing", false)
	f.model:SetAttribute("Tired", nil)
	f.model:SetAttribute("Face", Vector3.yAxis)
	f.model:SetAttribute("Hang", true)   -- FishClient hangs the visual from its mouth, swinging under the hook
	s.tension = 0
	p:SetAttribute("FishTension", 0)
	p:SetAttribute("FishSnag", nil)
	setState(p, s, "Land")
	local info = {
		Species = f.name, Rarity = f.rarity, Size = f.size.Name, Scale = f.size.Scale,
		Variant = f.variant and f.variant.Name or nil, Value = f.model:GetAttribute("Value"), Length = f.len, Kg = f.kg,
		Odds = f.odds,   -- 1 in N (CatchOdds); nil for forced / debug fish
		Depth = s.hookDepth,   -- studs under the surface at the bite (F2)
	}
	FishService.RecordCatch(p, info)   -- the fish system's own catch stats
	local before = Data.GearOwned(p)
	local rec, flags = Data.AddCatch(p, info, rnd)
	if not flags.BagFull then Story.Advance(p, modeOf(p)) end
	local unlocked = {}   -- gear this catch unlocked (named in the catch toast)
	for slot, ids in Data.GearOwned(p) do
		for _, id in ids do
			if not table.find(before[slot], id) then table.insert(unlocked, Gear.ById[slot][id].Name) end
		end
	end
	local gain = Economy.OnCatch(p, rec, flags)   -- XP, Bestiary milestones; Worth = what it sells for
	local pv = s.pv or NONE
	if pv.XP and gain.XP then   -- the XP passive: the catch's experience over again, in part
		local more = math.floor(gain.XP * (pv.XP - 1) + 0.5)
		if more > 0 then
			Economy.AddXP(p, more, "rod")
			gain.XP += more
		end
	end
	local fee, twin = catchBonus(p, s, f, info, gain, flags)
	if twin and pv.GiftEvery then rodFX(f, "Spirit") end
	if pv.Bloom and rnd:NextNumber() < pv.Bloom.Chance then   -- the Bloom passive: the next cast is luckier
		bloom[p] = pv.Bloom.Luck
		rodFX(f, "Bloom")
	end
	-- The bonus fish does not advance quest objectives.
	local qok, qerr = pcall(Quests.OnCatch, p, rec, flags)   -- quest-board goals (where the player stands, night, storm, species)
	if not qok then warn("[FishingServer] quests: " .. tostring(qerr)) end
	p:SetAttribute("CatchRa", rec.Ra)   -- replicated to everyone: nearby friends can react to the catch (Social)
	p:SetAttribute("CatchT", workspace:GetServerTimeNow())
	local prof = Data.Profile(p)
	remote:FireClient(p, "Caught", {
		Species = rec.Sp, Rarity = rec.Ra, Size = rec.Sz, Weight = rec.Kg, Variant = rec.Va, Id = rec.Id, Odds = rec.Od,
		Dex = flags.Dex, Records = flags.Records,   -- (2026-12-10) a new index cell / personal records this catch set
		NewSpecies = flags.NewSpecies, NewRecord = flags.NewRecord, BagFull = flags.BagFull, Saving = flags.Saving,
		Zone = s.zone and s.zone.Name or nil, Unlocked = unlocked, XP = gain.XP, Worth = gain.Worth,
		Bag = prof and #prof.Bag or nil,   -- fish carried now: the catch line's "(n/MaxBag)"
		Twin = twin and not pv.GiftEvery or nil, TinyGift = twin and pv.GiftEvery ~= nil or nil, Fee = fee, Bloom = bloom[p] ~= nil or nil,
	})
	if F.ServerNotice[rec.Ra or ""] and not f.spec.Event then   -- R2: the whole server sees a pillar (event fish have their banner)
		rareCast:FireAllClients(p.UserId, F.DisplayName(rec.Sp), rec.Ra, s.hookPos or f.pos)
	elseif Rarity.Get(rec.Ra).Rank >= 4 and not f.spec.Event then   -- R7: an Epic or better reaches the catcher's crew only
		local crewFn = game:GetService("ServerStorage"):FindFirstChild("SocialIsCrew")
		local name, ra, at = F.DisplayName(rec.Sp), rec.Ra, s.hookPos or f.pos
		if crewFn and crewFn:IsA("BindableFunction") then
			task.spawn(function()   -- (the friend check may yield)
				for _, q in Players:GetPlayers() do
					if q ~= p and crewFn:Invoke(p, q) == true then rareCast:FireClient(q, p.UserId, name, ra, at, true) end
				end
			end)
		end
	end
	-- (2026-12-10) a 1 in 100,000+ catch lights the pillar for everyone near; 1 in 10M+ reaches every server
	if rec.Od and rec.Od >= CatchOdds.LocalAt and not F.ServerNotice[rec.Ra or ""] and not f.spec.Event then
		local at = s.hookPos or f.pos
		for _, q in Players:GetPlayers() do
			local r = q.Character and q.Character:FindFirstChild("HumanoidRootPart")
			if q == p or (r and r:IsA("BasePart") and (r.Position - at).Magnitude < 400) then
				rareCast:FireClient(q, p.UserId, CatchOdds.Title(F.DisplayName(rec.Sp), rec.Sz, rec.Va) .. "  ·  " .. CatchOdds.Format(rec.Od), rec.Ra, at)
			end
		end
	end
	RareAnnounce.Consider(p, rec)
	if s.zone and s.zone.Live and s.zone.Species and s.zone.Species[rec.Sp] then   -- R4: one star fish per slick, then it fades
		RS:SetAttribute(s.zone.Live, nil)
	end
	announceEvent(f, p, "Landed")
end

local function snap(p: Player, s: Session, cut: boolean, reason: string?)
	local f = s.hooked
	s.hooked = nil
	if f then
		streak[p] = 0   -- a lost fish, however it was lost
		announceEvent(f, p, "Lost")
		sendAway(f, rodTip(p), true)
		f.awayDir = unitOr(flat(f.pos - rodTip(p)), Vector3.xAxis)
	end
	s.tension = 0
	p:SetAttribute("FishTension", 0)
	p:SetAttribute("FishSnag", nil)
	setState(p, s, "Snap")
	local missedStrike = reason == "Thrown" and s.reactBy ~= nil and not s.reacted
	remote:FireClient(p, reason or (cut and "Cut" or "Snap"), missedStrike)
end

-- an ability starts (FishingConfig.Abilities); returns true if one did
local function startAbility(s: Session, f: Fish, away: Vector3): boolean
	local list = {}
	local depth = CaveWater.Height(f.pos.X, f.pos.Z, f.pos.Y) - f.pos.Y
	-- a leap flies a fixed arc with no collision: never from under an island or a deck (it went up through them)
	local leapTop = f.pos.Y + depth + 3 + f.len * 0.45
	local leapEnd = f.pos + unitOr(flat(away), Vector3.xAxis) * (3 + f.len * 1.1)
	local leapOpen = not roofOver(f.pos, leapTop) and not roofOver(leapEnd, leapTop) and sees(f.pos, leapEnd)
	for k in f.abil do
		if k == "Leap" then
			if depth < 18 + f.len and leapOpen then table.insert(list, k) end
		elseif k ~= "Ink" then
			table.insert(list, k)
		end
	end
	if #list == 0 then return false end
	local kind = list[rnd:NextInteger(1, #list)]
	spend(f, kind)
	if kind == "Leap" then
		local dur = math.clamp(0.8 + f.len * 0.06, 0.8, 1.6)
		local fwd = unitOr(flat(rotY(away, rnd:NextNumber(-50, 50))), Vector3.xAxis)
		local fwdEnd = f.pos + fwd * (3 + f.len * 1.1)
		if roofOver(fwdEnd, leapTop) or not sees(f.pos, fwdEnd) then fwd = unitOr(flat(away), Vector3.xAxis) end   -- the checked way
		f.ab ={ kind = kind, t = 0, dur = dur, from = f.pos, dir = fwd, dist = 3 + f.len * 1.1, height = depth + 1.5 + f.len * 0.45 }
	elseif kind == "Shock" then
		s.tension = math.min(s.tension + 0.32 * (s.soak or 1), 1.3)
		f.ab = { kind = kind, t = 0, dur = 0.45 }
		f.model:SetAttribute("Zap", (f.model:GetAttribute("Zap") or 0) + 1)   -- clients: sparks and a jolt
	elseif kind == "Thrash" then
		f.ab = { kind = kind, t = 0, dur = 0.95, pulse = 0 }
	elseif kind == "Surge" then
		f.move, f.effort, f.moveT, f.toCover = "Run", 1.75, rnd:NextNumber(1.0, 1.4), true
		f.dir = rotY(away, rnd:NextNumber(-20, 20))
		f.ab = { kind = kind, t = 0, dur = f.moveT }
	end
	return true
end

-- that species takes the bait now (the hook must be sinking): the Studio debug bite and the admin event button
local eventNext: { [Player]: string } = {}   -- admin event: the event fish waiting for this player's next sinking hook
local function forceBite(p: Player, s: Session, species: string): (boolean, string)
	if s.state ~= "Sink" then return false, "the hook is not sinking" end
	if not CFG.Species[species] then return false, "no such species" end
	s.force = species
	spawnFish(p, s)
	s.force = nil
	local f = s.fish[#s.fish]
	if not f or f.name ~= species then return false, "spawn failed" end
	f.pos = s.hookPos + Vector3.new(2, 0, 0)
	f.box.CFrame = CFrame.new(f.pos)
	hookFish(p, s, f)
	return true, "hooked " .. species
end

-- one fight step: the fish swims by its manoeuvre, the reel shortens the line, tension follows both
local function stepFight(p: Player, s: Session, f: Fish, dt: number, R: Vector3)
	-- Shallow strike window: no reel before it closes = the fish spits the hook
	if s.reactBy and not s.reacted then
		if s.reel then
			s.reacted = true
		elseif now() > s.reactBy then
			snap(p, s, false, "Thrown")
			return
		end
	end
	local spec = f.spec
	local stats = s.rod.Stats
	local pv = s.pv or NONE
	local control = stats.Control or 0
	local sF = f.S / f.S0
	local strength = rodStat(p, "LineStrength") * s.strK / (s.over or 1)   -- a fish over the rod's MaxKg: a weaker line
	-- how much of a thrash or a shock reaches the line: the rod's Resilience soaks up to F.Soak of it, Calm more
	s.soak = (1 - F.Soak * (stats.Resilience or 0)) * (1 - (pv.Calm or 0))
	local stamF = f.final and 0.75 or (0.45 + 0.55 * sF)   -- even a spent fish keeps some pull
	-- under an island: the line bends at f.route (updateRoute); A = where the line runs from the fish
	f.routeT = (f.routeT or 0) - dt
	if f.routeT <= 0 then
		f.routeT = 0.25
		updateRoute(s, f, R)
	end
	local A = f.route or R
	-- away from the rod along the line (down and out from a boat), so a run pulls straight against the line
	local away = unitOr(f.pos - A + Vector3.new(0, -2, 0), f.dir)
	local ab = f.ab
	f.moveT -= dt
	if f.moveT <= 0 and not (ab and ab.kind == "Surge") then pickMove(f, sF, away) end
	-- abilities
	if ab then
		ab.t += dt
		if ab.t >= ab.dur then
			f.ab, ab = nil, nil
			f.abT = range(F.Abilities.Every) * (1.3 - 0.5 * sF) * (f.lull or 1)
		end
	else
		f.abT -= dt
		if f.abT <= 0 and sF > 0.12 and not f.final and not f.frozen then
			if not startAbility(s, f, away) then
				f.abT = 999
			elseif pv.Sear then   -- Sear: every trick burns it
				f.S = math.max(0, f.S - pv.Sear * f.S0)
				rodFX(f, "Sear")
			end
			ab = f.ab
		end
	end
	if f.abil.Ink and not f.inked and f.move == "Dash" then   -- first dash: an ink cloud and a hard break to one side
		f.inked, f.toCover = true, false
		f.dir = rotY(away, 90 * (rnd:NextNumber() < 0.5 and -1 or 1))
		f.model:SetAttribute("Ink", (f.model:GetAttribute("Ink") or 0) + 1)
	end
	-- cover: the nearest seabed / rock, re-found every Snag.Every s; runs steer straight at it
	f.coverT -= dt
	if f.coverT <= 0 then
		f.coverT = F.Snag.Every
		f.cover = findCover(f.pos)
	end
	if f.toCover and f.cover then f.dir = unitOr(f.cover - f.pos, f.dir) end
	local dir = f.dir
	if f.move == "Resist" then   -- thrashing side to side
		f.wig += dt
		if f.wig > 0.35 then f.wig, f.side = 0, -f.side end
		dir = rotY(away, 65 * f.side)
	end
	local thrash = ab ~= nil and ab.kind == "Thrash"
	if thrash then   -- head-shakes: the body whips side to side, three tension spikes
		f.wig += dt
		if f.wig > 0.15 then f.wig, f.side = 0, -f.side end
		dir = rotY(away, 80 * f.side)
		local pulse = math.floor(ab.t / 0.3)
		if pulse > ab.pulse then
			ab.pulse = pulse
			s.tension += 0.14 * (0.5 + 0.5 * sF) * s.soak / strength   -- a tired fish shakes weaker
			spend(f, "Thrash")
		end
	end
	local leaping = ab ~= nil and ab.kind == "Leap"
	-- rod passives with a clock (it runs with the fight): Freeze stops the fish dead, Bolt burns its stamina
	f.pvT += dt
	if pv.SurgeReel and f.pvT >= pv.SurgeReel.Every then
		f.pvT %= pv.SurgeReel.Every
		f.reelUntil = pv.SurgeReel.Time
		rodFX(f, "Rush")
	end
	if f.reelUntil then f.reelUntil = math.max(0, f.reelUntil - dt) end
	if f.frozen then
		f.frozen -= dt
		if f.frozen <= 0 then f.frozen = nil end
	elseif pv.Freeze and f.pvT >= pv.Freeze.Every and not leaping then
		f.pvT, f.frozen = 0, pv.Freeze.Time
		rodFX(f, "Freeze")
	elseif pv.Bolt and f.pvT >= pv.Bolt.Every then
		f.pvT = 0
		f.S = math.max(0, f.S - pv.Bolt.Drain * (stormy() and pv.Bolt.Storm or 1) * f.S0)
		rodFX(f, "Bolt")
	end
	-- Collapse: a fish this spent cannot run any more, and the reel takes it in fast (below)
	if pv.Collapse and not f.collapsed and sF < pv.Collapse.Below then
		f.collapsed = true
		rodFX(f, "Collapse")
	end
	local effort = f.frozen and 0 or (f.collapsed and math.min(f.effort, F.Hold[1]) or f.effort)
	if f.move == "Rest" then effort *= 1 + 0.15 * math.sin(os.clock() * 7) end   -- the hold is alive, not flat
	local swim = dir * (spec.Speed or 4) * F.FightSpeed * effort * stamF
	local out = f.pos - A
	local outU = unitOr(out, away)
	-- a run for cover loads the line even when the cover is not straight away from the rod
	local pull = effort * stamF * f.resist * math.max(f.toCover and 0.7 or 0.15, dir:Dot(outU))
	local lineLen = rodStat(p, "LineLength")
	local reeling = s.reel and not s.give
	local trench = s.trench
	local target
	if leaping then
		target = reeling and 1.2 or 0.02   -- a taut line on a leaping fish tears out: bow to it
	elseif s.give then
		target = 0
	elseif reeling then
		target = 0.18 + pull * 0.85
	else
		target = pull * 0.3
		if s.line >= lineLen - 0.5 then target = pull * 0.7 end   -- spool empty: the line holds the fish
	end
	target /= strength
	-- A strong rod can otherwise turn a resting fish's target into slack (<0.1)
	-- while the reel is actually winding in line.
	if reeling and trench > 0 then target = math.max(target, 0.14 * trench) end
	-- a better rod (Control) lets tension build more slowly; easing off drops it quickly (was 2.5/s: felt unresponsive)
	local rise = 4 * (1 - 0.45 * control)
	s.tension += (target - s.tension) * (1 - math.exp(-(target > s.tension and rise or 4.5) * dt))
	-- hidden stamina: efforts against a taut line tire the fish (more the harder it pulls); on a slack line it barely
	-- tires and recovers while resting, so waiting it out does not work: the player has to put pressure on it
	-- a slack line (or resting on a loose one) lets it get its breath back: give too much line and the fight drags on
	if s.tension < 0.1 or (not reeling and f.move == "Rest") then
		if not pv.NoRecover then f.S = math.min(f.S0, f.S + FAT.Recover * (f.tier or 1) * f.S0 * dt) end   -- NoRecover: no breath back
	else
		-- effort^2: holding costs little, bursts a lot (and still cost when the player eases off)
		f.S = math.max(0, f.S - (0.05 + 0.75 * effort * effort) * (reeling and (1 + s.tension) or 0.6) * (pv.Tire or 1) * dt)
	end
	local shocked = ab ~= nil and ab.kind == "Shock"
	if reeling and not shocked and not leaping then
		if s.rod.Companion == "Unicorn" and not f.assisted then
			f.assisted = true
			rodFX(f, "Assist")
		end
		-- the reel gains line only while it out-pulls the fish: a fresh fish's runs take line even as you reel
		-- (and the tension goes critical), a tiring fish gives a little, a spent one comes in fast
		-- a strong line (LineStrength > 1) also out-pulls big fish, or a giant's steady hold would stall the reel
		-- and a fresh fish gives line grudgingly (30 % speed): it has to be tired before it comes in fast
		local gain = rodStat(p, "ReelSpeed") * s.reelK * (0.85 - pull / math.max(1, strength)) * (0.3 + 0.7 * (1 - sF))
				* (f.collapsed and pv.Collapse.Reel or 1)
		if gain > 0 then
			gain *= 1 + (F.TrenchReel - 1) * trench
			gain *= pv.ReelBoost or 1
			if (f.reelUntil or 0) > 0 then gain *= pv.SurgeReel.Speed end
		end
		-- (upper bound: a line wrapped round an island can count past the spool; the cap must not haul the fish in)
		s.line = math.clamp(s.line - gain * dt, F.LandDist - 1, math.max(lineLen, s.line))
	end
	-- move: a leap flies a fixed arc out of the water; otherwise the line is a leash of length s.line around the rod tip
	local touched = false   -- on the seabed or against a rock this step (snag)
	if leaping then
		local k = math.clamp(ab.t / ab.dur, 0, 1)
		local np = ab.from + ab.dir * ab.dist * k + Vector3.new(0, ab.height * 4 * k * (1 - k), 0)
		dir = unitOr(ab.dir + Vector3.new(0, (1 - 2 * k) * 1.2, 0), ab.dir)
		local d = (np - R).Magnitude
		if d > s.line then s.line = math.min(d, lineLen) end
		f.pos = np
	else
		-- the line is a leash of s.line round the rod tip; routed, it runs fish -> A -> rod, so the fish's share is
		-- s.line less the bend's own leg (base)
		local base = f.route and (R - A).Magnitude or 0
		local np = f.pos + swim * dt
		local d = (np - A).Magnitude + base
		if d > s.line then
			if not (reeling or s.line >= lineLen) then s.line = math.min(d, lineLen) end   -- line runs off the spool
			if d > s.line then   -- held / dragged in
				local want = A + unitOr(np - A, -f.dir) * math.max(s.line - base, 0)
				if f.route or f.covered then   -- a stroke at a time toward the bend, never a jump onto it
					local mv = want - np
					if mv.Magnitude > ROUTE_DRAG * dt then want = np + mv.Unit * ROUTE_DRAG * dt end
				end
				np = want
			end
		end
		local params = FishService.WorldParams
		local step = np - f.pos
		local wanted = step.Magnitude
		if params and step.Magnitude > 1e-3 then
			local hit = workspace:Raycast(f.pos, step.Unit * (step.Magnitude + f.r * 0.6), params)
			if hit then
				step -= hit.Normal * step:Dot(hit.Normal)
				touched = true
				-- the slid step is cast again: sliding off one face must not carry it through the next (a corner)
				local hit2 = step.Magnitude > 1e-3 and workspace:Raycast(f.pos, step.Unit * (step.Magnitude + f.r * 0.6), params)
				if hit2 then step = step.Unit * math.max(hit2.Distance - f.r * 0.6, 0) end
			end
		end
		np = f.pos + step
		f.floorT -= dt
		local nearTrenchFloor = trench > 0 and np.Y < -350 and np.Y - f.floor < 24
		if f.floorT <= 0 or nearTrenchFloor then
			f.floorT = 0.3
			-- cast from 1 above the fish (floorAt adds 2): from 2 above, a fish under a thin deck read the deck's
			-- top as its seabed and the clamp below lifted it up through the planks
			f.floor = floorAt(np.X, np.Z, np.Y - 1)
		end
		local hi = CaveWater.Height(np.X, np.Z, np.Y) - 0.8
		-- On the steep trench walls one vertical stud can be less than the line
		-- probe's radius from rock. Keep the fish clear of the slope while hauling.
		local clearance = if reeling then 1 + 2.5 * trench else 1
		f.pos = Vector3.new(np.X, math.clamp(np.Y, math.min(f.floor + clearance, hi), hi), np.Z)
		-- (the Gloamfen swamp's invisible wading floor sits 1.4 under the film: a fish there is never on the seabed)
		if f.pos.Y <= f.floor + 1.3 and not CaveWater.At(f.pos) then touched = true end
		if f.route or f.covered then   -- the line only counts in what the fish has come: no landing it through the island
			s.line = math.max(s.line, (f.pos - A).Magnitude + base - 1)
			-- wedged: the move it was dragged was eaten by rock (a pocket with no way out the planner can reach). A fish
			-- holding straight away against the reel is not this: there the line leaves it no move to make at all.
			if reeling and wanted > 0.1 and step.Magnitude < wanted * 0.2 then
				f.stuckT = (f.stuckT or 0) + dt
			else
				f.stuckT = math.max(0, (f.stuckT or 0) - dt)
			end
		end
	end
	f.vel = swim
	f.box.CFrame = CFrame.lookAt(f.pos, f.pos + dir)
	-- what clients see: facing, the animation state, listing when spent (never a number)
	if not f.lastFace or f.lastFace:Dot(dir) < 0.94 then
		f.lastFace = dir
		f.model:SetAttribute("Face", dir)
	end
	local act
	if leaping then
		act = "Leap"
	elseif thrash or (ab ~= nil and (ab.kind == "Surge" or ab.kind == "Shock")) then
		act = "Thrash"
	elseif f.frozen then
		act = "Tired"
	elseif f.final then
		act = "Final"
	elseif f.move == "Rest" then
		act = sF < 0.35 and "Tired" or "Struggle"
	elseif f.move == "Resist" then
		act = "Struggle"
	else
		act = "Thrash"
	end
	setAct(f, act)
	setFlag(f, "Fleeing", effort >= 1 or leaping)
	-- shown (never as a number): rolls onto its side, slower tail beat (FishClient), from TiredBelow down
	local tb = FAT.TiredBelow
	setFlag(f, "Tired", sF < tb and math.floor((1 - sF / tb) * 5 + 0.5) / 5 or nil)
	-- hook rides in the fish's mouth
	if s.hook then s.hook.CFrame = CFrame.new(f.pos + dir * f.len * 0.45) end
	-- landed / snapped / thrown
	-- routed: not while under or round the island; held at its edge (f.edge), once the line is in to the edge. Never
	-- from under a roof (f.covered), even when no way out was found (no route)
	local liftable = not f.covered and (not f.route or (f.edge and (f.route - f.pos).Magnitude < 3))
	if s.line <= F.LandDist + (f.edge and (R - A).Magnitude or 0) and not leaping and liftable then
		land(p, s, f)
		return
	end
	-- wedged under the island for ROUTE_STUCK s (stepFight's move above): one fresh plan, then the line parts on the
	-- rock (the snag's message). A fish nothing can bring out is lost, never pulled through.
	if (f.stuckT or 0) >= ROUTE_STUCK then
		f.stuckT = 0
		if not f.replanned then
			f.replanned, f.route, f.routeT = true, nil, 0
		elseif s.rod.Admin ~= true then   -- (the admin rod never snaps: cut the line)
			snap(p, s, false, "Snagged")
			return
		end
	end
	if s.tension >= F.Tension.Critical and reeling then
		s.crit += dt * (leaping and 2 or 1)
	else
		s.crit = math.max(0, s.crit - dt * 1.5)
	end
	local unbreakable = s.rod.Admin == true   -- the admin rod (FishingConfig): no snap, snag or slack throw
	-- the Spirit passive: a fish about to be lost (snap, snag, thrown hook) may be landed anyway, if it was already worn
	-- down (a Megalodon snapped at once came home on the first test: breaking lines on purpose must not pay)
	local function saved(): boolean
		if not (pv.Spirit and sF < pv.Spirit.Below and rnd:NextNumber() < pv.Spirit.Chance) then return false end
		if roofOver(f.pos, roofY(f.pos, R)) then return false end   -- under an island: no lift up through it
		rodFX(f, "Spirit")
		land(p, s, f)
		return true
	end
	if s.crit >= F.SnapGrace * (1 + control) + 0.35 * trench and not unbreakable then
		if (s.mercy or 0) > 0 then   -- the Mercy passive: the line holds this once, the strain falls back
			s.mercy -= 1
			s.crit, s.tension = 0, math.min(s.tension, 0.45)
			rodFX(f, "Mercy")
		elseif saved() then
			return
		else
			snap(p, s, false)
			return
		end
	end
	-- snag: on cover while the reel is not turning breaks the line (not in the first Snag.Grace s: the bait lay on the
	-- seabed). The player attribute FishSnag is set the whole time the fish is snagging (the client warns).
	f.age += dt
	local snagging = touched and not reeling and f.age > F.Snag.Grace and not unbreakable and not pv.NoSnag
	if (p:GetAttribute("FishSnag") == true) ~= snagging then p:SetAttribute("FishSnag", snagging or nil) end
	if snagging then
		f.snagT += dt
		if f.snagT >= F.Snag.Touch + 0.75 * trench then
			if not saved() then snap(p, s, false, "Snagged") end
			return
		end
	else
		f.snagT = math.max(0, f.snagT - dt * 2)
	end
	-- a slack line while the fish works lets it throw the hook (sooner on weak rods and for rarer fish)
	if s.tension < 0.1 and f.move ~= "Rest" and not leaping then
		f.slack += dt
	else
		f.slack = math.max(0, f.slack - dt * 2)
	end
	local limit = 1.2 * (1 + 3 * (stats.Resilience or 0)) / (F.Abilities.ThrowRarity[f.rarity] or 1)
	if f.slack > limit and not unbreakable and not f.collapsed and not pv.NoThrow and not saved() then snap(p, s, false, "Thrown") end
end

-- ================================================================ per-tick session update
local function stepSession(p: Player, s: Session, dt: number)
	local char = p.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not char or not hum or hum.Health <= 0 or not rodOf(p) then
		endSession(p)   -- rod put away, died, respawned
		return
	end
	local t = now()
	local why = F.Spot(char)
	if why and s.state ~= "Land" and s.state ~= "Snap" then
		s.offSince = s.offSince or t
		if t - s.offSince > LATENCY_GRACE then
			if why ~= "" then remote:FireClient(p, "Error", why) end
			endSession(p)
			return
		end
	else
		s.offSince = nil
	end
	local R = rodTip(p)
	local lineLen = rodStat(p, "LineLength")
	local hold = RunService:IsStudio() and RS:GetAttribute("DebugEventHold") or EVENT_HOLD
	for _, f in s.fish do   -- an event fish's time with this player is up: it swims off / breaks free (see EVENT_HOLD)
		if f.spec.Event and t - f.born > hold and f.state ~= "leave" and f ~= s.landing then
			if f == s.hooked then snap(p, s, false) else sendAway(f, s.hookPos or f.pos, false) end
		end
	end
	if s.state == "Charge" then
		if t - s.t > 12 then endSession(p) end
		return
	elseif s.state == "Cast" then
		if s.onLand then
			if t >= s.landAt + 0.8 then
				local step = p:GetAttribute("StoryStep")
				if (step == "Shallow" or step == "Deep") and p:GetAttribute("Set_FirstShift") then
					remote:FireClient(p, "Error", "Missed the water. Aim beyond the pier.")
				end
				endSession(p)
			end
			return
		end
		if t >= s.landAt then
			local sea = CaveWater.Height(s.target.X, s.target.Z, s.target.Y)
			s.hookPos = Vector3.new(s.target.X, sea - (modeOf(p) == "Shallow" and F.Modes.Leader or 0.4), s.target.Z)
			s.hook = makeHook(p, s.hookPos, s.light)
			s.biome, s.bdata = F.BiomeAt(s.target.X, s.target.Z)
			s.water = Waters.At(s.target.X, s.target.Z, s.biome)
			s.zone = F.ZoneAt(s.hookPos)
			if CaveWater.At(s.hookPos) then   -- Gloamfen: only the cave's own fish (and its Secret), no sea biome, no zones
				s.biome, s.bdata, s.zone, s.water = "Gloamfen", F.Biomes.Gloamfen, nil, nil
			end
			-- gear lure for this cast (the mode is fixed once the line is out; night is read as the hook lands)
			s.ctx = { night = Gear.IsNight(), mode = modeOf(p) }
			s.lure = (s.live and LIVE.Lure or Gear.Lure(s.bait, s.ctx)) * Gear.Lure(s.light, s.ctx) * Gear.Lure(s.pv, s.ctx)
			do   -- a hook inside the hotspot (Hotspots.server, R1): fish come and bite faster there
				local hp, hr, he = workspace:GetAttribute("HotspotPos"), workspace:GetAttribute("HotspotR"), workspace:GetAttribute("HotspotEnd")
				if typeof(hp) == "Vector3" and typeof(hr) == "number" and typeof(he) == "number" and workspace:GetServerTimeNow() < he
					and Vector2.new(s.hookPos.X - hp.X, s.hookPos.Z - hp.Z).Magnitude < hr then
					s.lure *= 1.6
				end
				s.lure *= Disasters.Lure(s.hookPos.X, s.hookPos.Z)   -- the rim of a maelstrom
			end
			s.nextSpawn = t + rnd:NextNumber(0.3, 1)
			setState(p, s, "Sink")
			local ev = eventNext[p]
			if ev then   -- the admin event: it strikes a moment after the hook goes in
				eventNext[p] = nil
				task.delay(1.2, function()
					if sessions[p] == s and s.state == "Sink" and eventFree(ev) then forceBite(p, s, ev) end
				end)
			end
		end
		return
	end

	-- the hook (before a bite): reel draws it to the rod tip; let go and it glides, then sinks to the seabed, the end of
	-- the line or the rod's depth range (MaxDepth). Short taps of the reel hold it at a depth.
	if s.state == "Sink" then
		local h = s.hookPos
		local before = h
		local capped = false
		local shallow = modeOf(p) == "Shallow"
		if shallow then
			-- the bobber rides the waves; reeling skims it across the surface toward you, giving line does nothing
			if s.reel and not s.give then
				local to = flat(R - h)
				local step = math.min(to.Magnitude, rodStat(p, "ReelSpeed") * s.reelK * F.EmptyReel * dt)
				local mv = reelMove(h, unitOr(to, Vector3.xAxis) * step)
				h += mv   -- the bait climbs a rock it meets; its height is set again just below (leader depth or over the rock)
				-- against a wall up to the surface (a pier foot, a shore) the bobber makes no headway: the line comes in anyway
				s.stuckT = (Vector3.new(mv.X, 0, mv.Z).Magnitude < step * 0.25) and (s.stuckT or 0) + dt or 0
				if flat(R - h).Magnitude <= F.ReeledIn + 1 or s.stuckT > 0.6 then
					endSession(p)   -- reeled in beside you
					return
				end
			end
			local surf = CaveWater.Height(h.X, h.Z, h.Y)
			local y = math.max(surf - F.Modes.Leader, floorAt(h.X, h.Z, h.Y + 2) + F.FloorGap)
			if CaveWater.At(h) then y = math.min(y, surf - 1.1) end   -- under the film, where the cave fish (held at -0.8) reach it
			h = Vector3.new(h.X, y, h.Z)
		elseif s.reel and not s.give then
			s.glide = 0
			-- the hook comes in under the water (depth control, predators chase it) and only leaves it beside you
			local to = R - h
			local step = math.min(to.Magnitude, rodStat(p, "ReelSpeed") * s.reelK * F.EmptyReel * dt)   -- no fish on: F.EmptyReel
			h += reelMove(h, unitOr(to, Vector3.yAxis) * step)
			local near = flat(R - h).Magnitude < F.ReeledIn + 1
			if not near then   -- kept under the water on the way in, but never pushed down into the rock it is climbing
				local down = math.min(h.Y, CaveWater.Height(h.X, h.Z, h.Y) - 1) - h.Y
				if down < 0 and reelFree(h, Vector3.new(0, down, 0)) then h += Vector3.new(0, down, 0) end
			end
			-- held against rock it cannot climb (a shore or island wall up to the surface): the line comes in anyway
			s.stuckT = ((h - before).Magnitude < step * 0.25) and (s.stuckT or 0) + dt or 0
			if to.Magnitude <= F.ReeledIn or s.stuckT > 0.6 or (near and h.Y > CaveWater.Height(h.X, h.Z, h.Y) + 0.3) then
				endSession(p)   -- reeled out of the water
				return
			end
		else
			s.glide = math.min((s.glide or 1) + dt / F.SinkGlide, 1)
			local floor = floorAt(h.X, h.Z, h.Y + 2) + F.FloorGap
			local surface = CaveWater.Height(h.X, h.Z, h.Y)
			local cap = surface - rodStat(p, "MaxDepth")
			local speed = (s.give and F.GiveLineSpeed(surface - h.Y, s.biome) or F.SinkSpeed * s.glide * s.glide) * s.sinkK
			local y = math.max(floor, cap, h.Y - speed * dt)
			h = Vector3.new(h.X, math.min(y, h.Y), h.Z)
			capped = cap > floor and h.Y <= cap + 0.05
		end
		if (h - R).Magnitude > lineLen then h = R + (h - R).Unit * lineLen end   -- the boat drifted: the line drags the hook
		local moved = shallow and flat(h - before) or h - before   -- a bobber rising on a swell is not a lively bait
		s.speed = moved.Magnitude / math.max(dt, 1e-3)   -- how lively the bait is
		s.hookPos = h
		s.line = (h - R).Magnitude
		if p:GetAttribute("FishDepthCap") ~= (capped or nil) then p:SetAttribute("FishDepthCap", capped or nil) end
		if s.hook and (s.hook.Position - h).Magnitude > 0.03 then s.hook.CFrame = CFrame.new(h) end
		-- new arrivals (a better rod's lure brings them sooner)
		local alive = 0
		for _, f in s.fish do
			if f.state ~= "leave" then alive += 1 end
		end
		if t >= s.nextSpawn and s.give then
			-- a bait plunging on a loose line is passed over (2026-11-18): giving line takes it down to the deep bands
			-- before anything arrives (the trench fish sit 600-880 deep)
			s.nextSpawn = t + 0.5
		elseif t >= s.nextSpawn then
			if alive < s.bdata.MaxFish then spawnFish(p, s) end   -- first: it refreshes s.draw for the wait below
			s.nextSpawn = t + range(s.bdata.SpawnEvery) / ((s.rod.Stats.Lure or 1) * s.lure * (s.draw or 1))
		end
	end

	-- every fish around this hook
	local hook = s.hookPos
	for i = #s.fish, 1, -1 do
		local f = s.fish[i]
		local prof = f.prof
		local toHook = hook - f.pos
		local d = toHook.Magnitude
		if f.state == "hooked" then
			stepFight(p, s, f, dt, R)
		elseif f.state == "landing" then   -- lifted out of the water to the rod tip, flapping
			setAct(f, "Struggle")
			local k = math.min((t - s.t) / F.LandLift, 1)
			k = k * k * (3 - 2 * k)   -- eased at both ends: no jerk off the water, no stop-dead under the tip
			local to = R - Vector3.new(0, f.len * 0.5 + 0.5, 0)
			local via = f.liftVia   -- (land) up out of the water, then across over an island's edge
			local pos
			if via then   -- one ease over both legs by length: no stop at the corner
				local a, b = (via - f.landFrom).Magnitude, (to - via).Magnitude
				local split = a / math.max(a + b, 1e-3)
				pos = k < split and f.landFrom:Lerp(via, k / split) or via:Lerp(to, (k - split) / math.max(1 - split, 1e-3))
			else
				pos = f.landFrom:Lerp(to, k)
			end
			f.pos = pos
			f.box.CFrame = CFrame.lookAt(pos, pos + Vector3.new(0, 1, 0.01))
			if s.hook then s.hook.CFrame = CFrame.new(pos + Vector3.new(0, f.len * 0.45, 0)) end
		elseif f.state == "leave" then
			f.leaveT += dt
			move(f, f.pos + f.awayDir * 20 + Vector3.new(0, -2, 0), (f.spec.Speed or 4) * (f.model:GetAttribute("Fleeing") and 2.2 or 1.1), dt)
			if d > F.DespawnDist or f.leaveT > 25 then
				despawn(f)
				table.remove(s.fish, i)
			end
		else
			local like = (prof.Bait and prof.Bait[s.live and "Fish" or s.bait.Kind]) or 0.5
			local inBand = hook.Y >= f.band[1] and hook.Y <= f.band[2]
			-- reeling never scares fish off: a moving bait is seen from farther and excites predators; cautious
			-- fish keep circling until it slows down
			local lure = (s.rod.Stats.Lure or 1) * s.lure
			local lively = (s.speed or 0) > 1.5 or s.live ~= nil   -- a live fish on the hook is always lively
			local detect = prof.Detect * (lively and F.LivelyDetect or 1) * (s.live and LIVE.Detect or 1)
			local aggr = prof.Aggression * ((lively and prof.ChaseLure) and 1.5 or 1)
			-- rarer fish are warier (the user, 2026-11-18): their caution rises per rarity rank (F.RareWary), so they circle
			-- the bait longer, wait out a moving bait, bite less readily and swim off more often after a look
			local rank = f.rank or 0
			local caution = math.min(0.95, prof.Caution + F.RareWary.Caution * rank)
			local wary = lively and caution > 0.5 and (s.speed or 0) > rodStat(p, "ReelSpeed") * 0.6
			f.cool -= dt
			if f.state == "wander" then
				-- a fish that arrived while the sinker was still dropping can be left far above (or below) it; after a while
				-- it gives up, freeing its place at the hook for an arrival at the hook's real depth (2026-11-18: two
				-- Anglers 300 studs above a settled hook held both places for minutes)
				f.lost = math.abs(f.pos.Y - hook.Y) > 40 and (f.lost or 0) + dt or 0
				if f.lost > 12 then
					sendAway(f, hook, false)
					continue
				end
				f.t -= dt
				if not f.target or (f.target - f.pos).Magnitude < 2 or f.t <= 0 then
					local a = rnd:NextNumber(0, math.pi * 2)
					local r = rnd:NextNumber(6, 16)
					local y = math.clamp(hook.Y + rnd:NextNumber(-4, 4), f.band[1], f.band[2])
					f.target = Vector3.new(hook.X + math.cos(a) * r, y, hook.Z + math.sin(a) * r)
					f.t = rnd:NextNumber(3, 6)
				end
				move(f, f.target, (f.spec.Speed or 4) * 0.75, dt)
				if s.state == "Sink" and not s.biter and inBand and f.cool <= 0 and d < detect
					and rnd:NextNumber() < dt * 0.6 * like * aggr * lure then
					f.state, f.t = "inspect", range(prof.Inspect) * (1 + caution) * (1 + F.RareWary.Inspect * rank)
					setAct(f, "Inspect")
				end
			elseif f.state == "inspect" then   -- circles the bait, nosing in now and then
				if s.state ~= "Sink" or s.biter or not inBand then
					f.state, f.cool = "wander", 4
					setAct(f, nil)
					setFlag(f, "Nibble", nil)
				else
					f.ang += dt * 0.9 * f.orbit
					if not wary then f.t -= dt end
					local nose = not wary and math.sin(f.ang * 2.3) > 0.7   -- nosing the bait (clients dip the bobber)
					setFlag(f, "Nibble", nose or nil)
					local r = nose and 1.4 + f.r or (wary and 5 or 3) + f.r
					local tgt = hook + Vector3.new(math.cos(f.ang) * r, math.sin(f.ang * 1.7) * 0.6, math.sin(f.ang) * r)
					move(f, tgt, (f.spec.Speed or 4) * 0.6 * prof.Aggression, dt, 4)
					if f.t <= 0 then
						-- a weak rod's bait is easier to ignore (Lure < 1)
						setFlag(f, "Nibble", nil)
						if rnd:NextNumber() < (1 - caution * 0.6) * like * math.min(lure, 1.25) then
							f.state = "bite"
							s.biter = f
							setFlag(f, "Attacking", true)
							setAct(f, prof.ChaseLure and "Lunge" or "Bite")
						elseif caution > 0.5 and rnd:NextNumber() < 0.5 then
							sendAway(f, hook, false, flat(R - hook))
						else
							f.state, f.cool = "wander", 5
							setAct(f, nil)
						end
					end
				end
			elseif f.state == "bite" then   -- dart in and take it
				if s.state ~= "Sink" then
					f.state, f.cool = "wander", 4
					setFlag(f, "Attacking", false)
					setAct(f, nil)
				else
					move(f, hook, (f.spec.Speed or 4) * 2.2 * prof.Aggression, dt, 6)
					if (hook - f.pos).Magnitude < f.r * 0.6 + 0.8 then hookFish(p, s, f) end
				end
			end
		end
	end

	if (s.state == "Land" and t - s.t >= F.LandTime) or (s.state == "Snap" and t - s.t >= 0.9) then
		endSession(p)   -- also removes a landed fish (it is in the bag now)
		return
	end
	local q = math.floor(s.tension * 50 + 0.5) / 50
	if p:GetAttribute("FishTension") ~= q then p:SetAttribute("FishTension", q) end
end

-- ================================================================ input from clients
local bucket: { [Player]: { n: number, t: number } } = {}
local nextCast: { [Player]: number } = {}

local function allow(p: Player): boolean   -- 30 messages, refilling 15 per second
	local b = bucket[p] or { n = 30, t = os.clock() }
	bucket[p] = b
	b.n = math.min(30, b.n + (os.clock() - b.t) * 15)
	b.t = os.clock()
	if b.n < 1 then return false end
	b.n -= 1
	return true
end

local function characters(): { Instance }
	local list = {}
	for _, p in Players:GetPlayers() do
		if p.Character then table.insert(list, p.Character) end
	end
	return list
end

-- what the catalogue and the rod GUI show
-- the equipped gear as player attributes (GearBait / GearLight / GearLantern): every client and the boat server read
-- them, and an unset one means the starter
local function syncGear(p: Player)
	for _, slot in Gear.Slots do
		local id = Data.Gear(p, slot)
		if p:GetAttribute(Gear.Attribute[slot]) ~= id then p:SetAttribute(Gear.Attribute[slot], id) end
	end
end

local function payload(p: Player): { [string]: any }
	local gear = {}
	for _, slot in Gear.Slots do gear[slot] = Data.Gear(p, slot) end
	return { Log = Data.Log(p), Saving = Data.Ready(p), Rod = Data.Rod(p), Owned = Data.Owned(p), Total = Data.Total(p),
		Gear = gear, GearOwned = Data.GearOwned(p), Baits = Data.Baits(p), Order = Data.Order(p) }
end
logFn.OnServerInvoke = function(p: Player)
	return payload(p)
end
-- (2026-12-10) the collection index (species x mutation x size) and personal records, asked for when the log opens
-- (kept out of the FishLog payload, which seven clients receive after every catch)
remoteOf("RemoteFunction", "GetFishDex").OnServerInvoke = function(p: Player)
	local dex, records = Data.Dex(p)
	return { Dex = dex, Records = records }
end
pushGear = function(p: Player)
	if not p.Parent then return end
	syncGear(p)
	logRemote:FireClient(p, payload(p))
end

remote.OnServerEvent:Connect(function(p: Player, action: any, a: any, b: any)
	if typeof(action) ~= "string" or not allow(p) then return end
	local s = sessions[p]
	local char = p.Character
	if action == "Charge" then
		if s or (nextCast[p] or 0) > os.clock() or not char or not rodOf(p) then return end
		local why = F.Spot(char)
		if why then
			if why ~= "" then remote:FireClient(p, "Error", why) end
			return
		end
		local croot = char:FindFirstChild("HumanoidRootPart")
		if croot and croot:IsA("BasePart") and CaveWater.At(croot.Position) then
			if modeOf(p) ~= "Shallow" then   -- the cave water is too shallow for a sinker: bobber only there
				p:SetAttribute("FishMode", "Shallow")
				caveForced[p] = true
			end
		elseif caveForced[p] then   -- out of the cavern again: the sinker the player had chosen comes back
			caveForced[p] = nil
			p:SetAttribute("FishMode", "Deep")
		end
		-- the gear is read once per cast: changing it with a line out takes effect on the next cast. A live fish on the hook
		-- (L) replaces the bait: none of the bait's effects apply and none of it is used.
		local bait = Gear.Get("Bait", p:GetAttribute(Gear.Attribute.Bait))
		local light = Gear.Get("Light", p:GetAttribute(Gear.Attribute.Light))
		local live = liveBait[p]
		local liveRec = live and Data.FishRec(p, live)
		if live and not liveRec then   -- the fish left the bag some other way: no live bait after all
			setLive(p, nil)
			live = nil
		end
		local fx = live and Gear.Get("Bait", nil) or bait   -- the Worm has no effects
		local rod = rodDef(p)
		local pv = rod.Passive or NONE   -- the rod's passive: a third piece of gear beside the bait and the light
		local bloomK = pv.Bloom and bloom[p] or nil   -- a pending bloom rides this cast (spent when the hook flies)
		s = { state = "Charge", t = now(), fish = {}, reel = false, give = false, tension = 0, crit = 0, line = 0, rod = rod,
			bait = bait, light = light, live = live, liveBig = 1, liveLuck = 1, lure = 1, pv = pv, streak = streak[p] or 0, over = 1, bloom = bloomK,
			strK = Gear.Mod(fx, "Strength") * Gear.Mod(pv, "Strength"), reelK = Gear.Mod(fx, "Reel") * Gear.Mod(pv, "Reel"),
			sinkK = Gear.Mod(fx, "Sink") * Gear.Mod(pv, "Sink"), castK = Gear.Mod(fx, "Cast") * Gear.Mod(pv, "Cast") }
		if live then s.liveBig, s.liveLuck = liveBias(liveRec) end
		sessions[p] = s
		publish(p, s)
	elseif action == "Cast" then
		if not s or s.state ~= "Charge" or typeof(a) ~= "Vector3" or typeof(b) ~= "number" or b ~= b then return end
		local root = char and char:FindFirstChild("HumanoidRootPart")
		if not root or not root:IsA("BasePart") then return end
		local power = math.clamp(b, 0, 1)
		local dir = flat(a - root.Position)
		if not (dir.Magnitude > 0.5 and dir.Magnitude < 1e4) then return end   -- also rejects NaN / inf
		local dist = F.MinCast + power * (F.MaxCast * s.castK - F.MinCast)   -- the server decides the distance (heavy bait: shorter)
		local x, z = root.Position.X + dir.Unit.X * dist, root.Position.Z + dir.Unit.Z * dist
		local ground = F.LandAt(x, z, characters(), root.Position.Y)   -- land / rock / too shallow: the hook lands there, nothing bites
		local inCave = CaveWater.At(root.Position)
		if inCave and not CaveWater.At(Vector3.new(x, root.Position.Y, z)) then
			ground = inCave + 0.7   -- past the cavern's edge: it hits the cave wall (never the sea 168 studs up)
		end
		nextCast[p] = os.clock() + F.Cooldown
		s.onLand = ground ~= nil
		local sea = CaveWater.Height(x, z, root.Position.Y)   -- the cavern's swamp has its own level
		s.target = Vector3.new(x, ground and math.max(ground, sea) or sea, z)
		s.power = power
		s.landAt = now() + (s.rod.Cast.Release or F.Release) + F.LongWind * F.CastLong(power) + F.FlightBase + dist / F.FlightSpeed
		-- live bait is spent the moment it is cast (the user, 2026-11-18: a risk): caught, bitten and lost, or nothing at all,
		-- the fish is gone. LiveBait stays set for the session so every client still draws it on the hook (endSession clears it).
		if s.live and liveBait[p] == s.live then
			Data.ConsumeFish(p, s.live)
			liveBait[p] = nil
		end
		if s.bloom then bloom[p] = nil end
		setState(p, s, "Cast")
	elseif action == "Reel" then
		if s then
			s.reel = a == true
			p:SetAttribute("FishReel", s.reel or nil)
		end
	elseif action == "Give" then
		if s then s.give = a == true end
	elseif action == "Stop" then
		if s and s.state == "Fight" then
			snap(p, s, true)   -- cut the line: the fish keeps nothing of yours
		elseif s and s.state ~= "Land" and s.state ~= "Snap" then
			endSession(p)
		end
	elseif action == "Mode" then   -- Shallow (bobber) <-> Deep (sinker); only before the cast (the client greys the plaque)
		if (a ~= "Shallow" and a ~= "Deep") or a == modeOf(p) then return end
		if s and s.state ~= "Charge" then return end
		local mroot = p.Character and p.Character:FindFirstChild("HumanoidRootPart")
		if a == "Deep" and mroot and mroot:IsA("BasePart") and CaveWater.At(mroot.Position) then
			remote:FireClient(p, "Error", "Too shallow for a sinker here")
			return
		end
		caveForced[p] = nil   -- the player chose a mode themselves
		p:SetAttribute("FishMode", a)
	elseif action == "Gear" then   -- equip a bait / rod light / boat lantern (Rod Rack gear pages); a = slot, b = id
		if not Data.SetGear(p, a, b) then
			remote:FireClient(p, "Error", a == "Bait" and "Buy some of that bait first" or "You haven't unlocked that yet")
			return
		end
		pushGear(p)
	elseif action == "Order" then   -- the hotbar / bag order the player dragged into place (FishBag); a = { key }
		Data.SetOrder(p, a)   -- validated there; no reply (the client already shows it)
	elseif action == "BuyBait" then   -- one pack of a bait for coins (Rod Rack bait cards); a = bait id
		local ok, why, cost = Data.BuyBait(p, a)
		if not ok then
			remote:FireClient(p, "Error", why)
			return
		end
		Economy.LogFlow(p, false, cost, "Shop", "Bait" .. tostring(a))
		pushGear(p)
	-- (the "LiveBait" action is gone: live bait was removed 2026-12-08, the user: "remove this feature")
	-- shortcut: the live-bait internals (liveBait/setLive, hunter bites, the hook drawing) stay, inert since nothing sets
	-- them any more; delete them in the next fishing pass.
	elseif action == "Rod" then   -- switch rods (Rod Selection GUI)
		if typeof(a) ~= "string" or not F.RodById[a] then return end
		if s and (s.state == "Fight" or s.state == "Land") then
			remote:FireClient(p, "Error", "Land or lose this fish first")
			return
		end
		if not Data.SetRod(p, a) then
			remote:FireClient(p, "Error", "You haven't unlocked that rod yet")
			return
		end
		if s then endSession(p) end
		giveRod(p)
		logRemote:FireClient(p, payload(p))
	end
end)

Data.LogChanged.Event:Connect(function(p: Player)
	if not p.Parent then return end
	logRemote:FireClient(p, payload(p))
	giveRod(p)   -- the saved rod, once the profile has loaded
	syncGear(p)  -- the saved gear (and anything a catch just unlocked or locked)
end)
Data.Start()

-- Studio-only test hook: ServerStorage.FishingDebugBite:Invoke(player, "Sailfish") makes that species take the bait
-- now (the player's hook must be sinking). For testing fights and abilities without waiting for arrivals.
if RunService:IsStudio() then
	local dbg = Instance.new("BindableFunction")
	dbg.Name = "FishingDebugBite"
	dbg.OnInvoke = function(p: Player, species: string): string
		local s = sessions[p]
		if not s then return "the hook is not sinking" end
		local _, msg = forceBite(p, s, species)
		return msg
	end
	dbg.Parent = game:GetService("ServerStorage")
	-- (2026-12-10) ServerStorage.FishingDebugCatch:Invoke(player) -> summary: the next arrival rolled exactly as a real one
	-- (species, size class, kg, mutation, odds), then landed at once (no fight): tests the whole catch path (bag, index,
	-- records, achievements, the reveal, announcements). The hook must be sinking. Studio only.
	local dc = Instance.new("BindableFunction")
	dc.Name = "FishingDebugCatch"
	dc.OnInvoke = function(p: Player): any
		local s = sessions[p]
		if not s or s.state ~= "Sink" then return "the hook is not sinking" end
		local n0 = #s.fish
		spawnFish(p, s)
		local f = s.fish[#s.fish]
		if #s.fish == n0 or not f then return "nothing came" end
		s.hookDepth = biteDepth(p, s.hookPos or f.pos)
		land(p, s, f)
		return { Species = f.name, Size = f.size.Name, Kg = f.kg, Mutation = f.variant and f.variant.Name or nil, Odds = f.odds, Depth = s.hookDepth }
	end
	dc.Parent = game:GetService("ServerStorage")
	-- (2026-12-12) ServerStorage.FishingDebugPlace:Invoke(player, pos) -> moves the player's hooked fish to pos (the line
	-- lengthened to reach it): tests reeling a fish in from under an island. Returns its route point, if any.
	local dp = Instance.new("BindableFunction")
	dp.Name = "FishingDebugPlace"
	dp.OnInvoke = function(p: Player, pos: Vector3?): any
		local s = sessions[p]
		local f = s and s.hooked
		if not f then return "nothing hooked" end
		if typeof(pos) == "Vector3" then
			f.pos, f.route, f.routeT = pos, nil, 0
			f.box.CFrame = CFrame.new(pos)
			s.line = math.max(s.line, (pos - rodTip(p)).Magnitude)
		end
		return { Pos = f.pos, Route = f.route, Line = s.line }
	end
	dp.Parent = game:GetService("ServerStorage")
	-- (2026-12-14) ServerStorage.FishingDebugBatch:Invoke(player, n, opts) -> summary. n arrivals rolled by the real spawnFish and
	-- landed through the real catch path (bag, index, XP, quests, rod passives) with no wait, no fight, no client FX or
	-- announcements: for balance / pacing tests. The hook must be sinking. opts.Depth = studs under the surface the hook
	-- hangs at (default: where it is; held above the seabed), opts.Sell (default true) = sell the bag when it fills and at the end.
	local db = Instance.new("BindableFunction")
	db.Name = "FishingDebugBatch"
	db.OnInvoke = function(p: Player, n: number, opts: any): any
		local s = sessions[p]
		local prof = Data.Profile(p)
		if not s or s.state ~= "Sink" or not prof then return "the hook is not sinking" end
		opts = type(opts) == "table" and opts or {}
		local sell = opts.Sell ~= false
		local h = s.hookPos
		if typeof(opts.Depth) == "number" then
			local want = CaveWater.Height(h.X, h.Z, h.Y) - opts.Depth
			s.hookPos = Vector3.new(h.X, math.max(want, floorAt(h.X, h.Z, h.Y + 2) + F.FloorGap), h.Z)
		end
		s.hookDepth = biteDepth(p, s.hookPos)
		local out = { Catches = 0, None = 0, Depth = math.floor(s.hookDepth), Coins = 0, Sold = 0, XP = 0, NewSpecies = 0, Species = {}, Rarity = {}, BestWorth = 0, Best = "",
			Rod = s.rod.Id, Biome = s.biome, BulkKept = 0, KeptWorth = 0, RepeatXP = 0, Fees = 0 }
		local lvl0 = Economy.Level(p)
		local t0 = os.clock()
		for i = 1, math.clamp(math.floor(n), 1, 5000) do
			local n0 = #s.fish
			spawnFish(p, s)
			local f = s.fish[#s.fish]
			if #s.fish == n0 or not f then
				out.None += 1
				continue
			end
			table.remove(s.fish, #s.fish)
			despawn(f)
			if sell and #prof.Bag >= F.MaxBag - 2 then
				local k, c = Economy.DebugSellAll(p)
				out.Sold += k
				out.Coins += c
			end
			local info = {
				Species = f.name, Rarity = f.rarity, Size = f.size.Name, Scale = f.size.Scale,
				Variant = f.variant and f.variant.Name or nil, Value = f.model:GetAttribute("Value"), Length = f.len, Kg = f.kg,
				Odds = f.odds, Depth = s.hookDepth,
			}
			FishService.RecordCatch(p, info)
			local rec, flags = Data.AddCatch(p, info, rnd)
			local gain = Economy.OnCatch(p, rec, flags)
			local fee = catchBonus(p, s, f, info, gain, flags)
			out.Coins += fee or 0
			out.Fees += fee or 0
			-- DebugSellAll explicitly selects rare fish. Count what normal SELL ALL would leave behind.
			if not flags.BagFull and Econ.BulkKept(rec) then
				out.BulkKept += 1
				out.KeptWorth += gain.Worth
			end
			local pv = s.pv or NONE
			local repeatXP = Econ.CatchXPOf(rec, false)
			out.RepeatXP += repeatXP + math.max(0, math.floor(repeatXP * ((pv.XP or 1) - 1) + 0.5))
			if pv.XP and gain.XP then
				local more = math.floor(gain.XP * (pv.XP - 1) + 0.5)
				if more > 0 then Economy.AddXP(p, more, "rod") gain.XP += more end
			end
			-- Match the normal landing path for rod bonuses.
			pcall(Quests.OnCatch, p, rec, flags)
			out.Catches += 1
			out.XP += gain.XP or 0
			if flags.NewSpecies then out.NewSpecies += 1 end
			out.Species[f.name] = (out.Species[f.name] or 0) + 1
			out.Rarity[f.rarity] = (out.Rarity[f.rarity] or 0) + 1
			if (gain.Worth or 0) > out.BestWorth then out.BestWorth, out.Best = gain.Worth, string.format("%s %s %s %.1fkg 1in%s", f.name, f.size.Name, f.variant and f.variant.Name or "", f.kg, tostring(f.odds and math.floor(f.odds) or "?")) end
			if i % 40 == 0 then task.wait() end
		end
		if sell then
			local k, c = Economy.DebugSellAll(p)
			out.Sold += k
			out.Coins += c
		end
		out.Levels = Economy.Level(p) - lvl0
		assert(out.BulkKept <= out.Catches and out.RepeatXP <= out.XP and out.Fees <= out.Coins, "Invalid fishing batch totals")
		out.Seconds = os.clock() - t0
		return out
	end
	db.Parent = game:GetService("ServerStorage")
end

-- Admin event button (AdminService SpawnEvent, owners only; a Bindable, so clients never reach it):
-- ServerStorage.FishingEventBite:Invoke(player, species) -> ok, message. A sinking hook gets the event fish now;
-- otherwise it waits for that player's next cast. Its rod must be able to hold it.
do
	local evt = Instance.new("BindableFunction")
	evt.Name = "FishingEventBite"
	evt.OnInvoke = function(p: Player, species: string): (boolean, string)
		local spec = CFG.Species[species]
		if not (spec and spec.Event) then return false, "Not an event fish." end
		if not eventFree(species) then return false, "Someone already has it on the line." end
		local rod = rodOf(p) and rodDef(p)
		if not rod or not canLand(rod, species) then return false, "Hold a rod that can land it (the Leviathan Rod)." end
		local s = sessions[p]
		if s and s.state == "Sink" then
			local ok = forceBite(p, s, species)
			return ok, ok and "It took your bait! Reel it in." or "It wouldn't come. Try again."
		end
		eventNext[p] = species
		return true, "Cast your line: it takes the next bait."
	end
	evt.Parent = game:GetService("ServerStorage")
end

-- every spawn: the chosen rod in the Backpack (the Backpack is new each life)
local function onPlayer(p: Player)
	p:SetAttribute("FishMode", modeOf(p))
	p.CharacterAdded:Connect(function()
		setLive(p, nil)   -- the bag's Tools are rebuilt for the new life, the live-bait fish among them
		task.wait(0.5)
		if p.Parent then giveRod(p) end
	end)
	if p.Character then task.defer(giveRod, p) end
end
Players.PlayerAdded:Connect(onPlayer)
for _, p in Players:GetPlayers() do onPlayer(p) end

Players.PlayerRemoving:Connect(function(p)
	endSession(p)
	bucket[p] = nil
	nextCast[p] = nil
	liveBait[p] = nil   -- the fish never left the saved bag
	streak[p], gifts[p] = nil, nil
	bloom[p] = nil
	eventNext[p] = nil
	caveForced[p] = nil
end)

-- ================================================================ loop
local acc = 0
RunService.Heartbeat:Connect(function(dt: number)
	acc += dt
	if acc < RATE then return end
	local step = math.min(acc, 0.2)
	acc = 0
	for p, s in sessions do
		local ok, err = pcall(stepSession, p, s, step)
		if not ok then
			warn("[FishingServer] " .. p.Name .. ": " .. tostring(err))
			endSession(p)
		end
	end
	for i = #leaving, 1, -1 do
		local f = leaving[i]
		f.leaveT += step
		move(f, f.pos + f.awayDir * 20 + Vector3.new(0, -2, 0), (f.spec.Speed or 4) * 1.4, step)
		if f.leaveT > 12 then
			despawn(f)
			table.remove(leaving, i)
		end
	end
end)
