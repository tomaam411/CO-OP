--!strict
-- Anti-lift: swimmers pass through boat hulls (BoatSwimmer group) so the swim LinearVelocity can't lift or flip a boat.
-- The server runs this (what everyone else's physics sees) and the owning client runs it every physics step
-- (its own character), so after a jump the deck is solid again the moment the feet clear it.
local CollectionService = game:GetService("CollectionService")
local BoatPhysics = require(script.Parent:WaitForChild("BoatPhysics"))
local Configs = require(script.Parent:WaitForChild("BoatConfig"))

local SwimmerGroup = {}
SwimmerGroup.HULL = "BoatHull"
SwimmerGroup.SWIMMER = "BoatSwimmer"

local SWIM_ABOVE = 1.5   -- a root this close above the water counts as swimming (surface float sits at -1.7)
local FOOT_CLEAR = 0.15  -- the body box starts this far above the feet, so standing on the deck is not an overlap
local HEAD = 1.3         -- head + neck above the top of the root part
local DECK_DEEP = 3.5    -- a deck counts until the root on it is this far under water (then you float off it)
local MAX_RISE = 18      -- the highest a jump out of the water lifts the feet (a hull pitched on a swell asks for more)

local function boatFolder(): Instance?
	return workspace:FindFirstChild("Boats")
end

local overlap = OverlapParams.new()
overlap.FilterType = Enum.RaycastFilterType.Include
overlap.CollisionGroup = "Default"   -- only parts a Default character would hit
overlap.RespectCanCollide = true     -- the collision boxes, not the visual meshes
local ray = RaycastParams.new()
ray.FilterType = Enum.RaycastFilterType.Include
ray.CollisionGroup = "Default"
ray.RespectCanCollide = true

local function feetY(hrp: BasePart, hum: Humanoid, exact: boolean?): number
	-- R6 has HipHeight 0 (its legs hang 2 studs below the torso), so this reads its feet 2 studs high. The older boats'
	-- DeckJumpClear values are tuned around that; DeckJumpLift boats ask for the exact feet.
	local legs = (exact and hum.RigType == Enum.HumanoidRigType.R6) and 2 or hum.HipHeight
	return hrp.Position.Y - (legs + hrp.Size.Y / 2)
end

local rayFolder: Instance? = nil
-- standing on (or a step above) a boat, even with a swell washing over it. surf = the water's height there
function SwimmerGroup.OnDeck(hrp: BasePart, hum: Humanoid, surf: number): boolean
	local folder = boatFolder()
	local p = hrp.Position
	if not folder or p.Y < surf - DECK_DEEP then return false end
	if rayFolder ~= folder then
		rayFolder = folder
		ray.FilterDescendantsInstances = {folder}
	end
	return workspace:Raycast(p, Vector3.new(0, feetY(hrp, hum, true) - p.Y - 0.5, 0), ray) ~= nil
end

-- should this character be in the swimmer group? current = it is in it now
function SwimmerGroup.Want(char: Model, current: boolean): boolean
	if char:GetAttribute("MenuParked") then return current end   -- the menu has it in a group of its own
	-- lihfolk-ignore: findfirstchild-chain (cast to BasePart?, nil-checked below)
	local hrp = char:FindFirstChild("HumanoidRootPart") :: BasePart?
	local hum = char:FindFirstChildOfClass("Humanoid")
	local folder = boatFolder()
	if not hrp or not hum or hum.SeatPart or not folder then return false end
	local p = hrp.Position
	local feet = feetY(hrp, hum)
	local surf = BoatPhysics.WaterHeight(p.X, p.Z)
	if p.Y < surf + SWIM_ABOVE then
		-- standing on a deck that dips in a swell is not swimming
		if not SwimmerGroup.OnDeck(hrp, hum, surf) then return true end
		if not current then return false end
		-- a jump aboard while a swell covers the deck lands on it. Swimming through a hull or still rising: stay a swimmer
		-- (InWater is set by the owning client only, so the server's copy keeps to the plain rule)
		if char:GetAttribute("InWater") ~= false or hrp.AssemblyLinearVelocity.Y > 1 then return true end
	elseif not current then
		return false
	end
	overlap.FilterDescendantsInstances = {folder}
	-- stay a swimmer only while the body is still inside a hull (switching back then would fling the boat)
	local top = p.Y + hrp.Size.Y / 2 + HEAD
	local bottom = feet + FOOT_CLEAR
	local box = CFrame.new(p.X, (top + bottom) / 2, p.Z) * hrp.CFrame.Rotation
	return #workspace:GetPartBoundsInBox(box, Vector3.new(2, top - bottom, 1.2), overlap) > 0
end

function SwimmerGroup.IsOn(char: Model): boolean
	-- lihfolk-ignore: findfirstchild-chain (cast to BasePart?, nil-checked below)
	local hrp = char:FindFirstChild("HumanoidRootPart") :: BasePart?
	return hrp ~= nil and hrp.CollisionGroup == SwimmerGroup.SWIMMER
end

function SwimmerGroup.Apply(char: Model, on: boolean)
	local g = on and SwimmerGroup.SWIMMER or "Default"
	for _, d in char:GetDescendants() do
		if d:IsA("BasePart") and d.CollisionGroup ~= g then d.CollisionGroup = g end
	end
end

-- our own character, every physics step (BoatClient). The full pass over its parts runs on a change, and 4 times a second
-- for parts that came later (a tool, a hat).
local swept = 0
function SwimmerGroup.Step(char: Model, dt: number)
	if char:GetAttribute("MenuParked") then return end
	local on = SwimmerGroup.IsOn(char)
	local want = SwimmerGroup.Want(char, on)
	swept += dt
	if want ~= on or swept > 0.25 then
		swept = 0
		SwimmerGroup.Apply(char, want)
	end
end

-- velocity for a jump out of the water next to / under a boat: high enough for the feet to clear the gunwale, plus a
-- small inboard push so a jump from beside the hull or off its ends lands on the floorboards. Also returns the airtime
-- (the caller holds the push that long: Humanoid air control brakes it when no key is held). nil = no boat in reach.
-- DeckJumpLift (tall-sided boats): straight up to the clear height first, then the third value is the push to hold from
-- the apex down (an inboard push from the start hits a tall bulwark before the swimmer has risen above it).
function SwimmerGroup.DeckJump(hrp: BasePart, hum: Humanoid, minVy: number): (Vector3?, number, Vector3?)
	local g = workspace.Gravity
	for _, boat in CollectionService:GetTagged("Boat") do
		local root = (boat :: Model).PrimaryPart
		local cfg = Configs[boat:GetAttribute("BoatType") or "StarterRowboat"] or Configs.StarterRowboat
		if root and root.CFrame.UpVector.Y > 0.5 then   -- a capsized boat has no deck to land on
			local lp = root.CFrame:PointToObjectSpace(hrp.Position)
			-- BoardZMin (optional, Root-space Z, + = aft): tall-cabin boats lift swimmers aboard only from there aft
			if math.abs(lp.X) < cfg.Beam / 2 + cfg.BoardReach and math.abs(lp.Z) < cfg.Length / 2 + cfg.BoardReach
				and lp.Z >= (cfg.BoardZMin or -math.huge) then
				local target = root.CFrame:PointToWorldSpace(Vector3.new(lp.X, cfg.DeckJumpClear, lp.Z)).Y
				local feet = feetY(hrp, hum, cfg.DeckJumpLift)
				local rise = math.clamp(target - feet, 0, MAX_RISE)
				local vy = math.max(math.sqrt(2 * g * rise), minVy)   -- at most ~84 studs/s
				-- airtime: up to the apex, then down to the floorboards
				local floorY = root.CFrame:PointToWorldSpace(Vector3.new(lp.X, cfg.FloorY, lp.Z)).Y
				local apexFeet = feet + vy * vy / (2 * g)
				local tDown = math.sqrt(2 * math.max(apexFeet - floorY, 0) / g)
				local t = vy / g + tDown
				local z0 = cfg.DeckLandZ0 or 0   -- centre of the landing box (cabin boats: the open cockpit aft)
				local land = Vector3.new(math.clamp(lp.X, -cfg.DeckLandX, cfg.DeckLandX), lp.Y, math.clamp(lp.Z, z0 - cfg.DeckLandZ, z0 + cfg.DeckLandZ))
				local bv = Vector3.new(root.AssemblyLinearVelocity.X, 0, root.AssemblyLinearVelocity.Z)
				if cfg.DeckJumpLift then
					local push = root.CFrame:VectorToWorldSpace(land - lp) / math.max(tDown, 0.1)
					return bv + Vector3.new(0, vy, 0), t, Vector3.new(push.X, 0, push.Z) + bv
				end
				local push = root.CFrame:VectorToWorldSpace(land - lp) / math.max(t, 0.1)
				return Vector3.new(push.X, vy, push.Z) + bv, t
			end
		end
	end
	return nil, 0
end

return SwimmerGroup
