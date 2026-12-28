--!strict
-- QuestServer: builds the quest boards (vault "Quest Boards") and starts the Quests module.
-- One board per QuestConfig.Boards entry, built fresh at every server start into workspace.World.QuestBoards (the
-- folder is cleared first, so a rebuild or a restart can never leave two). Each board stands at its anchor's pivot
-- (World.FishMarket for the Harbour, World.Islands.<Id> for the islands) + Offset, snapped down onto the ground.
-- An island that is missing from the world gets no board and a warning; nothing else is assumed.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

local Q = require(RS:WaitForChild("QuestConfig")) :: any
local Econ = require(RS:WaitForChild("EconomyConfig")) :: any
local Builder = require(ServerStorage:WaitForChild("QuestBoardBuilder")) :: any
local Quests = require(script.Parent:WaitForChild("Quests")) :: any
local Data = require(script.Parent:WaitForChild("FishingData")) :: any

Quests.Start(RS:WaitForChild(Econ.Push) :: RemoteEvent)

local world = workspace:WaitForChild("World")
local old = world:FindFirstChild("QuestBoards")
if old then old:Destroy() end
local folder = Instance.new("Folder")
folder.Name = "QuestBoards"

-- the ground under a point: the first surface below it a player stands on (the map only: never water, players, boats
-- or the board). Invisible colliders count: the market's walkable deck is one (its meshes don't collide).
local function ground(pos: Vector3, above: number): number?
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { world }
	local origin = pos + Vector3.new(0, above, 0)
	for _ = 1, 8 do
		local hit = workspace:Raycast(origin, Vector3.new(0, -160, 0), params)
		if not hit then return nil end
		local p = hit.Instance
		if p.CanCollide then return hit.Position.Y end
		origin = hit.Position - Vector3.new(0, 0.05, 0)
	end
	return nil
end

local built, people = 0, 0
for _, b in Q.Boards do
	if b.Npc then   -- a townsperson's job: no board (NpcServer registers where they stand)
		people += 1
		continue
	end
	local anchor = b.Anchor == "Market" and world:FindFirstChild("FishMarket") or (world:FindFirstChild("Islands") and (world :: any).Islands:FindFirstChild(b.Anchor))
	if not anchor or not anchor:IsA("Model") then
		warn("[QuestServer] no " .. tostring(b.Anchor) .. " in the world: the " .. b.Id .. " board is not built")
		continue
	end
	local base = anchor:GetPivot().Position + b.Offset
	local y = ground(base, b.Anchor == "Market" and 0 or 60)   -- the market has a roof: start under it (its pivot is 8 studs over the deck)
	if not y then
		warn("[QuestServer] no ground under the " .. b.Id .. " board at " .. tostring(base))
		y = base.Y
	end
	local cf = CFrame.new(base.X, y :: number, base.Z) * CFrame.Angles(0, math.rad(b.Yaw), 0)
	local model = Builder.Build(b, cf, Q.ByBoard[b.Id])
	model.Parent = folder
	Quests.Boards[b.Id] = cf.Position + cf.LookVector * 2 + Vector3.new(0, 3, 0)   -- where a reader stands
	built += 1
end
folder.Parent = world
if built + people ~= #Q.Boards then warn(string.format("[QuestServer] %d of %d quest boards built", built, #Q.Boards - people)) end

-- every player's first copy once their profile is in (Quests also pushes on every change)
local function first(p: Player)
	task.spawn(function()
		for _ = 1, 60 do
			if not p.Parent then return end
			if Data.Profile(p) then
				Quests.Push(p)
				return
			end
			task.wait(1)
		end
	end)
end
Players.PlayerAdded:Connect(first)
for _, p in Players:GetPlayers() do first(p) end

-- ================================================================ Studio test hooks (never on a live server)
-- ServerStorage.QuestDebug:Invoke(player, action, id, ...): "State"; "Board" id (stand at that board); "Progress" id
-- (fill every Catch / Visit goal of a carried quest); "Reset" (drop every quest and hand-in); "Level" n (sets XP to it).
if RunService:IsStudio() then
	local Economy = require(script.Parent:WaitForChild("Economy")) :: any
	local dbg = Instance.new("BindableFunction")
	dbg.Name = "QuestDebug"
	dbg.OnInvoke = function(p: Player, action: string, id: any): any
		local prof = Data.Profile(p)
		if action == "State" then
			return Quests.State(p), prof and prof.Quests
		elseif action == "Board" then
			local at = Quests.Boards[id]
			local char = p.Character
			local npcs = world:FindFirstChild("Npcs")   -- a townsperson's job: stand in front of them
			local model = folder:FindFirstChild(id) or (npcs and npcs:FindFirstChild(id))
			if at and char and model then
				local face = (model :: Model):GetPivot().Position
				char:PivotTo(CFrame.lookAt(at, Vector3.new(face.X, at.Y, face.Z)))
			end
			return at
		elseif action == "Progress" then
			local prog = prof and prof.Quests.A[id]
			local q = Q.ById[id]
			if prog and q then
				for i, g in q.Goals do
					if g.Kind ~= "Deliver" then prog.P[i] = g.N or 1 end
				end
				Quests.Push(p)
			end
			return prog
		elseif action == "Reset" then
			if prof then prof.Quests = { A = {}, D = {} } end
			Quests.Push(p)
			return true
		elseif action == "Level" then
			if prof then
				local xp = 0
				for l = 1, (tonumber(id) or 1) - 1 do xp += Econ.Need(l) end
				if xp > prof.XP then Economy.AddXP(p, xp - prof.XP, "Test") end
			end
			return prof and prof.XP
		end
		return nil
	end
	dbg.Parent = ServerStorage
end
