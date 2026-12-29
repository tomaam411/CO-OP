--!strict
-- BoatStorage (2026-12-29, the user: "add a storage to the ships, so you can store fish inside the boats"): the fish
-- chest or freezer of every boat whose model has one (Root attachment Storage, attribute StorageKind). Room for
-- BoatConfig Storage fish; the fish belong to the owner and that boat type, saved with their bag (FishingData.MoveFish),
-- so nothing that happens to the hull can lose them.
-- Boats.BoatStorage: client -> "Store" / "Take", FishId (nil = all; Store all leaves locked fish), or "Close".
--   -> client { Kind, Cap, Fish = records } opened, { Add = records } / { Remove = FishIds } moved, nothing = closed.
-- Boat attribute StorageOpen = the lid is up (every client animates it: BoatStorage.client).
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local BoatsRS = RS:WaitForChild("Boats")
local Configs = require(BoatsRS:WaitForChild("BoatConfig")) :: any
local event = BoatsRS:WaitForChild("BoatStorage") :: RemoteEvent
local Data = require(script.Parent:WaitForChild("FishingData")) :: any
local Economy = require(script.Parent:WaitForChild("Economy")) :: any

local REACH, LEAVE = 11, 15   -- studs from the lid: to open it, and where it falls shut behind you
local GAP = 0.08              -- s between two requests of one player

local open: { [Player]: Model } = {}
local last: { [Player]: number } = {}
local telling: { [Player]: boolean } = {}

local function room(boat: Model): number
	local cfg = Configs[boat:GetAttribute("BoatType")]
	return type(cfg) == "table" and cfg.Storage or 0
end

-- the owner, alive, within range of the lid of a boat that is on the water
local function within(p: Player, boat: Model, range: number): boolean
	if not boat.Parent or boat:GetAttribute("Owner") ~= p.UserId or boat:GetAttribute("Recalling") or boat:GetAttribute("Spawning") then return false end
	local root = boat.PrimaryPart
	local at = root and root:FindFirstChild("Storage")
	local char = p.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local hrp = hum and hum.RootPart
	return at ~= nil and at:IsA("Attachment") and hum ~= nil and hum.Health > 0 and hrp ~= nil and (hrp.Position - at.WorldPosition).Magnitude <= range
end

local function tooSoon(p: Player): boolean
	local now = os.clock()
	if now - (last[p] or 0) < GAP then return true end
	last[p] = now
	return false
end

local function close(p: Player)
	local boat = open[p]
	if not boat then return end
	open[p] = nil
	boat:SetAttribute("StorageOpen", nil)
	if p.Parent then event:FireClient(p) end
end

local function use(p: Player, boat: Model)
	if tooSoon(p) or open[p] == boat or not within(p, boat, REACH) then return end
	if not Data.Ready(p) then
		Economy.Notify(p, { Kind = "Bell", Good = false, Title = "It won't open", Lines = { "Your progress isn't saving right now" } })
		return
	end
	close(p)
	open[p] = boat
	boat:SetAttribute("StorageOpen", true)
	event:FireClient(p, { Kind = boat:GetAttribute("StorageKind"), Cap = room(boat), Fish = Data.Stored(p, boat:GetAttribute("BoatType")) })
end

-- quests that want fish in the bag follow the move; one push for a burst of taps
local function tell(p: Player)
	if telling[p] then return end
	telling[p] = true
	task.delay(0.4, function()
		telling[p] = nil
		if p.Parent then Data.LogChanged:Fire(p) end
	end)
end

event.OnServerEvent:Connect(function(p: Player, what: any, id: any)
	if what == "Close" then close(p) return end
	if (what ~= "Store" and what ~= "Take") or (id ~= nil and (type(id) ~= "string" or #id > 40)) then return end
	local boat, prof = open[p], Data.Profile(p)
	if not boat or not prof or tooSoon(p) then return end
	if not within(p, boat, LEAVE) then close(p) return end
	local bt, aboard = boat:GetAttribute("BoatType") :: string, what == "Store"
	local ids = { id }
	if id == nil then
		for _, r in if aboard then prof.Bag else Data.Stored(p, bt) do
			if not (aboard and r.Lock) then table.insert(ids, r.Id) end
		end
	end
	local moved = Data.MoveFish(p, bt, ids, aboard, room(boat))
	if #moved == 0 then return end
	if aboard then
		event:FireClient(p, { Add = moved })
	else
		local gone = {}
		for _, r in moved do table.insert(gone, r.Id) end
		event:FireClient(p, { Remove = gone })
	end
	tell(p)
end)

local function rig(boat: Instance)
	local root = boat:IsA("Model") and boat.PrimaryPart
	local at = root and root:FindFirstChild("Storage")
	if not at or not boat:GetAttribute("StorageKind") or room(boat :: Model) <= 0 or at:FindFirstChild("StoragePrompt") then return end
	-- Enabled and the keys are each client's own business (only the owner sees it), so they are never written here
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "StoragePrompt"
	prompt.ActionText, prompt.ObjectText = "Open", boat:GetAttribute("StorageKind") :: string
	prompt.MaxActivationDistance = 8
	prompt.RequiresLineOfSight = false
	prompt.Triggered:Connect(function(p: Player) use(p, boat :: Model) end)
	prompt.Parent = at
end
CollectionService:GetInstanceAddedSignal("Boat"):Connect(rig)
for _, boat in CollectionService:GetTagged("Boat") do rig(boat) end

Players.PlayerRemoving:Connect(function(p)
	close(p)
	last[p] = nil
end)

-- walked away, died, recalled, a new boat launched
while true do
	task.wait(0.3)
	for p, boat in open do
		if not within(p, boat, LEAVE) then close(p) end
	end
end
