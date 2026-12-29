--!strict
-- MainMenu.server (2026-11-29, vault "Main Menu & Loading Screen"): the server half of the start-of-session menu.
--  * Every player starts a session InMenu (player attribute, once per session: a later respawn never reopens the menu).
--  * While InMenu the character is parked on the menu pier's deck (MenuConfig.Stand): anchored (no walking, no falling),
--    in the MenuGhost collision group (nobody bumps into it), name tag off, tools put away. Every client hides InMenu
--    characters (MainMenu.client), so in-game players never see the waiting crowd.
--  * PLAY (remote MainMenu.Play) is honoured once: the character is released, walks itself to the door (client
--    MoveTo), and as it reaches the door (or after EnterTimeout) RestaurantDoors' own E trip takes it into the pier's
--    room: the same doors, pose, streaming and Interior attribute as pressing E.
--  * Settings: the saved values become Set_* player attributes; MainMenu.SaveSettings stores what a client changes.
-- Studio test switch: workspace attribute SkipMenu = true starts Play sessions straight in the game (spawn as before).
-- 2026-12-13 own piers: join gives each player the lowest free Start<k> (player attribute Pier; nil = a guest when all
-- Interiors.Count are taken, who uses MenuConfig.Pier's scene and owns nothing). The menu, PLAY and every later respawn
-- (death, Reset, admin LoadCharacter, SkipMenu) use that pier's deck; a respawn also clears a stale Interior.
-- Studio: workspace attribute TestPier = "Start<k>" asks for that pier when it is free.
local Players = game:GetService("Players")
local PhysicsService = game:GetService("PhysicsService")
local RunService = game:GetService("RunService")
local RS = game:GetService("ReplicatedStorage")

local MenuConfig = require(RS:WaitForChild("MenuConfig")) :: any
local GameSettings = require(RS:WaitForChild("GameSettings")) :: any
local FishingData = require(script.Parent:WaitForChild("FishingData")) :: any
local Interiors = require(RS:WaitForChild("Interiors")) :: any
local Story = require(script.Parent:WaitForChild("Story")) :: any

task.spawn(function()
	local templates = game.ServerStorage:WaitForChild("BoatTemplates", 15)
	local boat = templates and templates:WaitForChild("StarterRowboat", 15)
	if not boat then return end
	local preview = boat:Clone()
	preview.Name = "ArrivalBoat"
	for _, obj in preview:GetDescendants() do
		if obj:IsA("LuaSourceContainer") then obj:Destroy() end
	end
	preview.Parent = RS
end)

local GHOST = "MenuGhost"
pcall(PhysicsService.RegisterCollisionGroup, PhysicsService, GHOST)
-- not collidable with any group, including groups other scripts register later (checked again at every park)
local function ghostAll()
	for _, g in PhysicsService:GetRegisteredCollisionGroups() do
		if PhysicsService:CollisionGroupsAreCollidable(GHOST, g.name) then
			PhysicsService:CollisionGroupSetCollidable(GHOST, g.name, false)
		end
	end
end
ghostAll()

local folder = Instance.new("Folder")
folder.Name = "MainMenu"
local playEv = Instance.new("RemoteEvent")
playEv.Name = "Play"
playEv.Parent = folder
local saveEv = Instance.new("RemoteEvent")
saveEv.Name = "SaveSettings"
saveEv.Parent = folder
folder.Parent = RS

-- the menu's gulls (MenuConfig.Gulls): the model is loaded once into MainMenu.Gull for the clients' Menu/Gulls to clone.
-- Off the main path: a slow or failed load never holds up parking (the menu simply has no gulls)
task.spawn(function()
	local ok, model = pcall(function() return game:GetService("InsertService"):LoadAsset(MenuConfig.Gulls.Asset) end)
	if not ok then warn("[MainMenu] gull model didn't load: " .. tostring(model)) return end
	local gull = Instance.new("Model")
	gull.Name = "Gull"
	for _, d in model:GetDescendants() do
		if d:IsA("MeshPart") then
			d.Color, d.Material = Color3.new(1, 1, 1), Enum.Material.SmoothPlastic   -- vertex colours carry the look
			d.Anchored, d.CanCollide, d.CanQuery, d.CanTouch = true, false, false, false
			d.Parent = gull
		end
	end
	model:Destroy()
	gull.Parent = folder
end)

-- the door trip, from RestaurantDoors.server (same trip as pressing E at the door)
local doors = script.Parent:WaitForChild("RestaurantDoors")
local menuEnter = doors:WaitForChild("MenuEnter", 30) :: BindableFunction?

local skip = RunService:IsStudio() and workspace:GetAttribute("SkipMenu") == true

-- ------------------------------------------------------------------ parking
type Parked = { groups: { [BasePart]: string }, conns: { RBXScriptConnection } }
local parked: { [Model]: Parked } = {}

-- the player's own pier, or the shared fallback for a guest
local function pierOf(p: Player): string
	local pier = p:GetAttribute("Pier")
	return if type(pier) == "string" then pier else MenuConfig.Pier
end

local function standCF(door: BasePart?): CFrame?
	if not door then return nil end
	local sill = MenuConfig.Frame(door)
	local p = MenuConfig.Point(door, MenuConfig.Stand.Out, MenuConfig.Stand.Side)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { door.Parent :: Instance }
	local hit = workspace:Raycast(p + Vector3.new(0, 6, 0), Vector3.new(0, -14, 0), params)
	local root = Vector3.new(p.X, (hit and hit.Position.Y or sill.Y) + 3, p.Z)   -- R6: the root is 3 studs over the floor
	return CFrame.lookAt(root, Vector3.new(sill.X, root.Y, sill.Z)) * CFrame.Angles(0, math.rad(MenuConfig.Stand.Yaw), 0)
end

local function ghostPart(rec: Parked, d: Instance)
	if d:IsA("BasePart") and not rec.groups[d] then
		rec.groups[d] = d.CollisionGroup
		d.CollisionGroup = GHOST
	end
end

local function unpark(ch: Model)
	local rec = parked[ch]
	if not rec then return end
	parked[ch] = nil
	for _, c in rec.conns do c:Disconnect() end
	for part, g in rec.groups do
		if part.Parent then part.CollisionGroup = g end
	end
	local hrp = ch:FindFirstChild("HumanoidRootPart")
	if hrp and hrp:IsA("BasePart") then
		hrp.Anchored = false
		local p = Players:GetPlayerFromCharacter(ch)
		if p then pcall(function() hrp:SetNetworkOwner(p) end) end   -- the walk is the client's again at once
	end
	local hum = ch:FindFirstChildOfClass("Humanoid")
	if hum then hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.Viewer end
	ch:SetAttribute("MenuParked", nil)
end

local function park(p: Player, ch: Model)
	local hrp = ch:WaitForChild("HumanoidRootPart", 10)
	local hum = ch:WaitForChild("Humanoid", 10)
	if not (hrp and hrp:IsA("BasePart") and hum and hum:IsA("Humanoid")) or p.Character ~= ch
		or p:GetAttribute("InMenu") ~= true or parked[ch] then return end
	local cf = standCF(MenuConfig.Door(pierOf(p)))
	if not cf then
		warn("[MainMenu] no door for pier " .. pierOf(p) .. ": the character stays at the spawn")
		return
	end
	if not ch:IsDescendantOf(workspace) then ch.AncestryChanged:Wait() end
	task.wait()   -- after the engine's own spawn placement, or it would undo the pivot
	if p.Character ~= ch or p:GetAttribute("InMenu") ~= true or parked[ch] then return end
	ghostAll()
	local rec: Parked = { groups = {}, conns = {} }
	parked[ch] = rec
	for _, d in ch:GetDescendants() do ghostPart(rec, d) end
	table.insert(rec.conns, ch.DescendantAdded:Connect(function(d) ghostPart(rec, d) end))   -- the avatar dresses later
	table.insert(rec.conns, ch.ChildAdded:Connect(function(c)   -- no rods in the menu scene (the hotbar keys still work)
		if c:IsA("Tool") then task.defer(function() hum:UnequipTools() end) end
	end))
	hum:UnequipTools()
	hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	hrp.CFrame = cf   -- the root itself (the model's pivot sits 1.5 above it on this rig: PivotTo sank the legs into the deck)
	hrp.Anchored = true
	ch:SetAttribute("MenuParked", true)
end

-- ------------------------------------------------------------------ PLAY
local function landingCF(door: BasePart): CFrame
	local _, out = MenuConfig.Frame(door)
	local pos = MenuConfig.Landing(door) + Vector3.yAxis * 3
	return CFrame.lookAt(pos, pos - out)
end

local entering: { [Player]: boolean } = {}

local function flat(v: Vector3): Vector3 return Vector3.new(v.X, 0, v.Z) end

playEv.OnServerEvent:Connect(function(p: Player, action: any)
	if action == "Floor" then   -- the client has the deck under its feet (toDeck waits for it)
		if p.Character then p.Character:SetAttribute("SpawnHold", nil) end
		return
	end
	if p:GetAttribute("InMenu") ~= true or entering[p] then return end   -- once per session, however often it's clicked
	local ch = p.Character
	local hum = ch and ch:FindFirstChildOfClass("Humanoid")
	local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
	if not (ch and hum and hrp and hrp:IsA("BasePart")) or hum.Health <= 0 then return end
	local door = MenuConfig.Door(pierOf(p))
	if action == "Stage" or action == "Land" or p:GetAttribute("StoryStep") == "Intro" then
		if door then hrp.CFrame = landingCF(door) end
		if action == "Stage" then return end
		p:SetAttribute("InMenu", false)
		unpark(ch)
		if p:GetAttribute("StoryStep") == "Intro" then Story.Advance(p, "Intro") end
		return
	end
	entering[p] = true
	-- a replayed arrival left the character at the berth: the walk to the door starts from the menu's own spot
	local stand = standCF(door)
	if stand then hrp.CFrame = stand end
	-- Keep the menu's compact back rod until the door transition covers the player.
	ch:SetAttribute("MenuApproach", true)
	p:SetAttribute("InMenu", false)
	unpark(ch)
	local t0 = os.clock()
	if door then   -- the client walks the character to the door; the trip starts as it gets there
		local sill = MenuConfig.Frame(door)
		while os.clock() - t0 < MenuConfig.EnterTimeout and p.Parent and p.Character == ch and hum.Health > 0
			and flat(hrp.Position - sill).Magnitude > MenuConfig.EnterRadius do
			task.wait(0.05)
		end
	end
	if p.Parent and p.Character == ch and hum.Health > 0 then
		local ok = menuEnter and menuEnter:Invoke(p, pierOf(p))
		if not ok then warn("[MainMenu] the door trip was refused for " .. p.Name .. "; staying on the pier") end
	end
	task.delay(ch:GetAttribute("TripCover") or 0, function()
		if ch.Parent then ch:SetAttribute("MenuApproach", nil) end
	end)
	entering[p] = nil
end)

-- ------------------------------------------------------------------ settings
local function pushSettings(p: Player)
	local prof = FishingData.Profile(p)
	local saved = GameSettings.Clean(prof and prof.Settings)
	for _, d in GameSettings.Defs do
		local v = saved[d.Key]
		if v == nil then v = d.Default end
		p:SetAttribute(GameSettings.Attr(d.Key), v)
	end
end

saveEv.OnServerEvent:Connect(function(p: Player, batch: any)
	if type(batch) ~= "table" then return end
	local n = 0
	for k, v in batch do
		n += 1
		if n > #GameSettings.Defs then break end
		local ok = GameSettings.Valid(k, v)
		if ok ~= nil then
			p:SetAttribute(GameSettings.Attr(k), ok)
			FishingData.SetSetting(p, k, ok)
		end
	end
end)

-- ------------------------------------------------------------------ piers + respawn
-- 2026-12-13: the lowest Start<k> no live player holds. No yield from the scan to SetAttribute, so two joins can never
-- take the same pier; a leaver drops out of Players, which frees theirs. None free: Pier stays nil (a guest)
local function assignPier(p: Player)
	if type(p:GetAttribute("Pier")) == "string" then return end   -- already has one (join ran twice)
	local held: { [string]: boolean } = {}
	for _, o in Players:GetPlayers() do
		local h = o:GetAttribute("Pier")
		if type(h) == "string" then held[h] = true end
	end
	local want = if RunService:IsStudio() then workspace:GetAttribute("TestPier") else nil
	local wk = type(want) == "string" and tonumber(string.match(want, "^Start(%d+)$")) or nil
	if wk and wk >= 1 and wk <= Interiors.Count and not held["Start" .. wk] then
		p:SetAttribute("Pier", "Start" .. wk)
		return
	end
	for k = 1, Interiors.Count do
		if not held["Start" .. k] then
			p:SetAttribute("Pier", "Start" .. k)
			return
		end
	end
	warn("[MainMenu] no free pier for " .. p.Name .. ": a guest on " .. MenuConfig.Pier)
end

-- 2026-12-13: a spawn after the menu (death, Reset, admin LoadCharacter, Studio SkipMenu) lands on the player's own
-- deck, not the place's one SpawnLocation; and out of the room (a stale Interior after dying inside breaks many systems)
local function toDeck(p: Player, ch: Model)
	p:SetAttribute("Interior", nil)
	local hrp = ch:WaitForChild("HumanoidRootPart", 10)
	if not (hrp and hrp:IsA("BasePart")) or p.Character ~= ch then return end
	if not ch:IsDescendantOf(workspace) then ch.AncestryChanged:Wait() end
	task.wait()   -- after the engine's own spawn placement, or it would undo the move
	if p.Character ~= ch or p:GetAttribute("InMenu") == true then return end
	local door = MenuConfig.Door(pierOf(p))
	local step = p:GetAttribute("StoryStep")
	local guided = step and step ~= "Done" and p:GetAttribute("Set_FirstShift")
	local cf = if guided and door then landingCF(door) else standCF(door)
	if not cf then return end
	-- held until this player's client says it has the planks (MainMenu.client, "Floor"): it owns the physics, and fell
	-- through a pier it had not streamed in. RequestStreamAroundAsync alone returned too early
	hrp.Anchored = true
	hrp.CFrame = cf   -- the root (never PivotTo: the R6 pivot is 1.5 above it)
	ch:SetAttribute("SpawnHold", true)
	task.spawn(pcall, p.RequestStreamAroundAsync, p, cf.Position, 5)
	local t0 = os.clock()
	while ch:GetAttribute("SpawnHold") and ch.Parent and os.clock() - t0 < 30 do task.wait(0.05) end
	ch:SetAttribute("SpawnHold", nil)
	hrp.Anchored = false
	if p.Character == ch and ch.Parent then pcall(function() hrp:SetNetworkOwner(p) end) end
end

local function spawned(p: Player, ch: Model)
	if p:GetAttribute("InMenu") == true then park(p, ch) else toDeck(p, ch) end
end

-- ------------------------------------------------------------------ players
local function join(p: Player)
	if not p.Parent then return end
	assignPier(p)   -- before InMenu: the client and the loading screen start on it
	p:SetAttribute("InMenu", not skip)
	p.CharacterAdded:Connect(function(ch) spawned(p, ch) end)
	p.CharacterRemoving:Connect(function(ch) unpark(ch) end)
	if p.Character then task.spawn(spawned, p, p.Character) end
	-- the saved settings, once the profile is in (FishingData sets FishSaving when its load attempt is over)
	if p:GetAttribute("FishSaving") == nil then p:GetAttributeChangedSignal("FishSaving"):Wait() end
	if p.Parent then
		pushSettings(p)
		Story.Start(p)
		if skip and p:GetAttribute("StoryStep") == "Intro" then Story.Advance(p, "Intro") end
		p:SetAttribute("MenuProfileReady", true)
	end
end
Players.PlayerAdded:Connect(join)
for _, p in Players:GetPlayers() do task.spawn(join, p) end
Players.PlayerRemoving:Connect(function(p) entering[p] = nil end)
