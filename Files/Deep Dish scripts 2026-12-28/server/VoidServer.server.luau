--!strict
-- VoidServer: the edge fog takes you across (see ReplicatedStorage.VoidZone). A boat or a swimmer deeper than their
-- reach (a lit lantern's; VoidZone.WrapAt without one) is moved to the opposite edge of the map, still inside the fog, with the same heading and speed: you
-- ride into the fog and come out riding into the map again.
--  * a boat goes with everyone seated in it and everyone standing on its deck
--  * an anchored boat stays where it is (its anchor holds); a swimmer held by a fish is left to the fish
--  * the player attribute InVoid is true while they are outside the map (for void fish, music, quests)
--  * the player attributes FogReach and FogSight are what the lit lantern of the nearest boat gives them (its crew, and a
--    swimmer inside VoidZone.LightRadius): VoidFog draws the fog by them, FishingServer picks the void fish by them
--  * a light put out does not drop you at once: the reach shrinks at VoidZone.ReachFall
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local RS = game:GetService("ReplicatedStorage")
local VoidZone = require(RS:WaitForChild("VoidZone"))
local DryZones = require(RS:WaitForChild("DryZones")) :: any
local BoatPhysics = require(RS:WaitForChild("Boats"):WaitForChild("BoatPhysics")) :: any
local Configs = require(RS.Boats:WaitForChild("BoatConfig")) :: any

local STEP = 0.1
local REST = 1.5              -- s before the same boat or swimmer can be taken again (late physics from its owner)
local STREAM_AT = 5          -- depth at which the far side starts to stream in, on the short reach (the same way before a longer one)
local STREAM_EVERY = 12
local BERTH = 90              -- studs kept between a landing boat and any other
local last: {[Instance]: number} = setmetatable({}, {__mode = "k"}) :: any
local reach: {[Instance]: number} = setmetatable({}, {__mode = "k"}) :: any
local streamed: {[Player]: number} = {}
Players.PlayerRemoving:Connect(function(p) streamed[p] = nil end)

local function rootOf(char: Model?): (BasePart?, Humanoid?)
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not hum or hum.Health <= 0 or not root or not root:IsA("BasePart") then return nil, nil end
	return root, hum
end

-- on (or just above) the boat's deck
local function aboard(boat: Model, pos: Vector3): boolean
	local root = boat.PrimaryPart
	if not root then return false end
	local cfg = Configs[boat:GetAttribute("BoatType")] or Configs.StarterRowboat
	local p = root.CFrame:PointToObjectSpace(pos)
	return math.abs(p.X) < cfg.Beam / 2 + 1 and math.abs(p.Z) < cfg.Length / 2 + 1 and p.Y > 0 and p.Y < 40
end

-- the landing, slid along the edge until no other boat is in the way
local function berth(x: number, z: number, boats: {Instance}, me: Instance?): (number, number)
	local R = VoidZone.Rect
	local alongZ = x < R.MinX or x > R.MaxX
	for _, off in {0, 1, -1, 2, -2, 3, -3} do
		local px, pz = alongZ and x or x + off * BERTH, alongZ and z + off * BERTH or z
		local free = true
		for _, b in boats do
			local r = b ~= me and b:IsA("Model") and b.PrimaryPart
			if r and Vector2.new(r.Position.X - px, r.Position.Z - pz).Magnitude < BERTH then free = false break end
		end
		if free then return px, pz end
	end
	return x, z
end

-- the shift across, riding at the same height over the waves there as here
local function shift(p: Vector3, x: number, z: number): Vector3
	return Vector3.new(x - p.X, BoatPhysics.WaterHeight(x, z) - BoatPhysics.WaterHeight(p.X, p.Z), z - p.Z)
end

-- the reach grows at once and shrinks slowly
local function ease(who: Instance, want: number, dt: number): number
	local r = math.max(want, (reach[who] or want) - VoidZone.ReachFall * dt)
	reach[who] = r
	return r
end
local function set(plr: Player, name: string, v: number)
	if plr:GetAttribute(name) ~= v then plr:SetAttribute(name, v) end
end

local acc = 0
RunService.Heartbeat:Connect(function(dt: number)
	acc += dt
	if acc < STEP then return end
	local step = acc
	acc = 0
	local now = os.clock()
	local folder = workspace:FindFirstChild("Boats")
	local boats: {Instance} = folder and folder:GetChildren() or {}

	for _, b in boats do
		local root = b:IsA("Model") and b.PrimaryPart
		if not root then continue end
		local far = ease(b, VoidZone.BoatReach(b), step)
		if root.Anchored or b:GetAttribute("Anchored") or now - (last[b] or -REST) < REST then continue end
		local p = root.Position
		local x, z = VoidZone.Wrap(p.X, p.Z, far)
		if not x or not z then continue end
		x, z = berth(x, z, boats, b)
		local d = shift(p, x, z)
		local crew: {Model} = {}
		for _, plr in Players:GetPlayers() do
			local char = plr.Character
			local r, hum = rootOf(char)
			if char and r and hum and not hum.SeatPart and aboard(b :: Model, r.Position) then table.insert(crew, char) end
		end
		last[b] = now
		local m = b :: Model
		m:PivotTo(m:GetPivot() + d)
		for _, char in crew do
			last[char] = now
			char:PivotTo(char:GetPivot() + d)
		end
	end

	for _, plr in Players:GetPlayers() do
		local char = plr.Character
		local root, hum = rootOf(char)
		if not char or not root or not hum then continue end
		local p = root.Position
		local depth = VoidZone.Depth(p.X, p.Z)
		local inVoid = depth > 0
		if (plr:GetAttribute("InVoid") == true) ~= inVoid then plr:SetAttribute("InVoid", inVoid) end
		local far, sight = VoidZone.WrapAt, VoidZone.DarkSight
		for _, b in boats do
			local r = b:IsA("Model") and b.PrimaryPart
			if r and Vector2.new(r.Position.X - p.X, r.Position.Z - p.Z).Magnitude < VoidZone.LightRadius then
				far = math.max(far, reach[b] or 0)
				if b:GetAttribute("LanternOn") then sight = math.max(sight, tonumber(b:GetAttribute("LanternSight")) or 0) end
			end
		end
		far = ease(plr, far, step)
		set(plr, "FogReach", math.floor(far / 5 + 0.5) * 5)
		set(plr, "FogSight", sight)
		if depth > far - VoidZone.WrapAt + STREAM_AT and now - (streamed[plr] or -STREAM_EVERY) > STREAM_EVERY then
			streamed[plr] = now
			local sx, sz = VoidZone.Wrap(p.X, p.Z, STREAM_AT)
			if sx and sz then task.spawn(pcall, plr.RequestStreamAroundAsync, plr, Vector3.new(sx, 0, sz), 8) end
		end
		if depth <= far or hum.SeatPart or root.Anchored or DryZones.Contains(p) then continue end
		if now - (last[char] or -REST) < REST then continue end
		local held = plr:GetAttribute("Grabbed")
		if typeof(held) == "number" and held > workspace:GetServerTimeNow() then continue end
		local onDeck = false
		for _, b in boats do
			if b:IsA("Model") and aboard(b, p) then onDeck = true break end   -- goes across with the boat
		end
		if onDeck then continue end
		local x, z = VoidZone.Wrap(p.X, p.Z, far)
		if x and z then
			x, z = berth(x, z, boats)
			last[char] = now
			char:PivotTo(char:GetPivot() + shift(p, x, z))
		end
	end
end)
