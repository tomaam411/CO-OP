--!strict
-- Quests: the quest boards' server side (vault "Quest Boards"). Each paper on a board is one quest from QuestConfig;
-- a player takes it at that board, the server counts real gameplay (catches, places reached, fish in the bag) and the
-- reward is handed over at the same board. Replaced the old random contract board (2026-11-24).
--   Quests.Request(p, action, id) -> ok, message      "QAccept" | "QAbandon" | "QClaim" (EconomyServer routes them)
--   Quests.OnCatch(p, rec, flags)                     FishingServer.land, after Economy.OnCatch
--   Quests.Boards[id] = Vector3                       where each board stands (QuestServer builds and registers them)
-- Saved in the fishing profile (FishingData) as prof.Quests = { A = { [id] = { P = { n per goal } } }, D = { [id] = os.time
-- of the last hand-in } }. Safety: every take / hand-in needs a saved profile and the player at that board; the quest is
-- cleared and marked before anything is paid, with no yield in between; delivered fish leave the bag before the pay.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")

local Q = require(RS:WaitForChild("QuestConfig")) :: any
local Econ = require(RS:WaitForChild("EconomyConfig")) :: any
local F = require(RS:WaitForChild("FishingConfig")) :: any
local CFG = require(RS:WaitForChild("FishConfig")) :: any
local Gear = require(RS:WaitForChild("GearConfig")) :: any
local Rarity = require(RS:WaitForChild("Rarity")) :: any
local Waters = require(RS:WaitForChild("Waters")) :: any
local Biomes = require(RS:WaitForChild("Biomes")) :: any
local Data = require(script.Parent:WaitForChild("FishingData")) :: any
local Story = require(script.Parent:WaitForChild("Story"))
local Economy = require(script.Parent:WaitForChild("Economy")) :: any
local Badges = require(script.Parent:WaitForChild("Badges"))

local M = {}
M.Boards = {} :: { [string]: Vector3 }
local push: RemoteEvent? = nil

local function book(prof: any): any
	local qs = prof.Quests
	if type(qs) ~= "table" then
		qs = { A = {}, D = {} }
		prof.Quests = qs
	end
	return qs
end

local function rootPos(p: Player): Vector3?
	local char = p.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	return root and root:IsA("BasePart") and root.Position or nil
end

-- is the player at `at`: an island's waters, a named water, or a Biomes region
local function isAt(pos: Vector3, at: string): boolean
	local r = Q.IslandRadius[at]
	if r then
		local c = Economy.IslandAt[at]
		return c ~= nil and Vector2.new(pos.X - c.X, pos.Z - c.Z).Magnitude <= r
	end
	if not Biomes.InBounds(pos.X, pos.Z) then return false end
	return (Waters.ById[at] and Waters.At(pos.X, pos.Z) or Biomes.At(pos.X, pos.Z)) == at
end

-- fish in the bag a Deliver goal may take (never locked, hooked or held ones), cheapest first
local function deliverable(p: Player, prof: any, sp: string): { any }
	local out = {}
	for _, r in prof.Bag do
		if r.Sp == sp and not Economy.Protected(p, r) then table.insert(out, r) end
	end
	table.sort(out, function(a, b) return Econ.Value(a) < Econ.Value(b) end)
	return out
end

local function goalHave(p: Player, prof: any, g: any, prog: any, i: number): number
	if g.Kind == "Deliver" then return math.min(#deliverable(p, prof, g.Sp), g.N) end
	return math.min(prog.P[i] or 0, g.N or 1)
end

local function finished(p: Player, prof: any, q: any, prog: any): boolean
	for i, g in q.Goals do
		if goalHave(p, prof, g, prog, i) < (g.N or 1) then return false end
	end
	return true
end

-- ================================================================ the client's copy
-- per quest: S = Open | Locked | Active | Ready | Wait | Done, Have = { per goal }, W = seconds until posted again,
-- Lines = the requirement lines (EconomyConfig.Check)
function M.State(p: Player): { [string]: any }
	local prof = Data.Profile(p)
	if not prof then return {} end
	local qs = book(prof)
	local st = Economy.Stats(p)
	local now = os.time()
	local out = {}
	for _, q in Q.Quests do
		local e: { [string]: any } = {}
		local prog = qs.A[q.Id]
		if prog then
			e.Have = {}
			for i, g in q.Goals do e.Have[i] = goalHave(p, prof, g, prog, i) end
			e.S = finished(p, prof, q, prog) and "Ready" or "Active"
		elseif qs.D[q.Id] and not q.Every then
			e.S = "Done"
		elseif qs.D[q.Id] and qs.D[q.Id] + q.Every > now then
			e.S, e.W = "Wait", qs.D[q.Id] + q.Every - now
		else
			local ok, lines = Econ.Check(q.Req, st)
			e.S = ok and "Open" or "Locked"
			if not ok then
				e.Lines = {}
				for _, l in lines do if not l.Ok then table.insert(e.Lines, l.Text) end end
			end
		end
		out[q.Id] = e
	end
	return { Quests = out, Max = Q.MaxActive, Saving = Data.Ready(p) }
end

local function notify(p: Player, msg: { [string]: any })
	if push and p.Parent then (push :: RemoteEvent):FireClient(p, "Notice", msg) end
end

-- "Done, return to the board" when a carried quest turns Ready, whatever made it so (a catch, a visit, fish bought or
-- caught for a Deliver goal). The first push after joining only notes what is ready, so a rejoin doesn't repeat it.
local wasReady: { [Player]: { [string]: boolean } } = {}
Players.PlayerRemoving:Connect(function(p) wasReady[p] = nil end)

function M.Push(p: Player)
	Story.Quest(p)
	if not (push and p.Parent) then return end
	local st = M.State(p)
	local seen = wasReady[p]
	local now = {}
	for id, e in st.Quests or {} do
		if e.S == "Ready" then
			now[id] = true
			local q = Q.ById[id]
			if seen and not seen[id] and q then
				notify(p, { Kind = "Quest", Done = true, Title = q.Title, Lines = { "Done. Return to " .. Q.Where(q.Board) .. " to collect." } })
			end
		end
	end
	if st.Quests then wasReady[p] = now end
	(push :: RemoteEvent):FireClient(p, "Quests", st)
end

-- ================================================================ gameplay
local function counts(g: any, rec: any, flags: any, ctx: any): boolean
	if g.Kind ~= "Catch" then return false end
	local spec = CFG.Species[rec.Sp]
	if g.Sp and rec.Sp ~= g.Sp then return false end
	if g.Tier and not (spec and Rarity.Get(spec.Rarity).Rank >= Rarity.Get(g.Tier).Rank) then return false end
	if g.Zone and not (spec and F.ZoneOf(spec) == g.Zone) then return false end
	if g.New and flags.NewSpecies ~= true then return false end
	if g.Day and ctx.night then return false end
	if g.Night and not ctx.night then return false end
	if g.Storm and not ctx.storm then return false end
	if g.At and not (ctx.pos and isAt(ctx.pos, g.At)) then return false end
	return true
end

function M.OnCatch(p: Player, rec: any, flags: any)
	local prof = Data.Profile(p)
	if not prof or type(prof.Quests) ~= "table" or next(prof.Quests.A) == nil then
		M.Push(p)   -- a catch may have levelled the player up: locked notices open
		return
	end
	local weather = RS:FindFirstChild("Weather")
	local ctx = { night = Gear.IsNight(), storm = weather ~= nil and Econ.StormStates[weather:GetAttribute("State")] == true, pos = rootPos(p) }
	local changed = false
	for id, prog in prof.Quests.A do
		local q = Q.ById[id]
		if q then
			for i, g in q.Goals do
				if (prog.P[i] or 0) < (g.N or 1) and counts(g, rec, flags, ctx) then
					prog.P[i] = (prog.P[i] or 0) + 1
					changed = true
				end
			end
		end
	end
	if changed then Data.Touch(p) end
	M.Push(p)   -- Deliver goals follow the bag, so push after every catch
end

-- Cook goals (2026-11-27): a dish served at a kitchen's pass (CookingServer, once per dish, after it paid)
function M.OnCook(p: Player, recipeId: string, stars: number, match: boolean)
	local prof = Data.Profile(p)
	if not prof or type(prof.Quests) ~= "table" or not match then return end
	local changed = false
	for id, prog in prof.Quests.A do
		local q = Q.ById[id]
		if id == "N_FirstTide" and (prog.P[1] or 0) < 1 then continue end
		for i, g in q and q.Goals or {} do
			if g.Kind == "Cook" and (prog.P[i] or 0) < g.N and (not g.Recipe or g.Recipe == recipeId) and stars >= (g.Stars or 1) then
				prog.P[i] = (prog.P[i] or 0) + 1
				changed = true
			end
		end
	end
	if changed then
		Data.Touch(p)
		M.Push(p)
	end
end

-- Also checked on helm release, before BoatServer clears the previous driver.
function M.CheckArrival(p: Player, boat: Model)
	if p:GetAttribute("StoryStep") ~= "Sail" or boat:GetAttribute("Owner") ~= p.UserId
		or boat:GetAttribute("Driver") ~= p.UserId then return end
	local pos = rootPos(p)
	local helm = boat:FindFirstChildWhichIsA("VehicleSeat", true)
	if pos and helm and (pos - helm.Position).Magnitude <= 16 and isAt(pos, "PalmCay") then
		if Story.Advance(p, "Sail") then Story.Quest(p) end
	end
end

-- Visit goals: where each active quester stands, every 2 s
local function tickVisits()
	for _, p in Players:GetPlayers() do
		local prof = Data.Profile(p)
		local pos = rootPos(p)
		if prof and pos and type(prof.Quests) == "table" then
			if prof.StoryStep == "Sail" then
				local hum = p.Character and p.Character:FindFirstChildOfClass("Humanoid")
				local seat = hum and hum.SeatPart
				local boat = seat and seat:FindFirstAncestorOfClass("Model")
				if boat then M.CheckArrival(p, boat) end
			end
			local changed = false
			for id, prog in prof.Quests.A do
				local q = Q.ById[id]
				if q then
					for i, g in q.Goals do
						if g.Kind == "Visit" and (prog.P[i] or 0) < 1 and isAt(pos, g.At) then
							prog.P[i] = 1
							changed = true
							notify(p, { Kind = "Quest", Title = q.Title, Lines = { "Reached " .. Q.PlaceName(g.At) } })
						end
					end
				end
			end
			if changed then
				Data.Touch(p)
				M.Push(p)
			end
		end
	end
end

-- ================================================================ requests
local function atBoard(p: Player, boardId: string): boolean
	local pos, at = rootPos(p), M.Boards[boardId]
	return pos ~= nil and at ~= nil and (pos - at).Magnitude <= Q.Range
end

local function accept(p: Player, prof: any, q: any): (boolean, string)
	local qs = book(prof)
	if qs.A[q.Id] then return false, "You already carry this notice" end
	if qs.D[q.Id] and not q.Every then return false, "This job is already done" end
	if qs.D[q.Id] and qs.D[q.Id] + q.Every > os.time() then return false, "This notice isn't posted right now" end
	local n = 0
	for _ in qs.A do n += 1 end
	if n >= Q.MaxActive then return false, string.format("You already carry %d notices. Finish or drop one first", Q.MaxActive) end
	if not Econ.Check(q.Req, Economy.Stats(p)) then return false, "You don't meet the requirements yet" end
	local prog = { P = {} }
	for i in q.Goals do prog.P[i] = 0 end
	qs.A[q.Id] = prog
	if q.Id == "N_FirstTide" then Story.Quest(p) end
	Data.Touch(p)
	return true, "Taken: " .. q.Title
end

local function claim(p: Player, prof: any, q: any): (boolean, string)
	local qs = book(prof)
	local prog = qs.A[q.Id]
	if not prog then return false, "You don't carry this notice" end
	if not finished(p, prof, q, prog) then return false, "Not finished yet" end
	-- everything checked: take the delivered fish, clear the quest, mark the hand-in, then pay (no yield in between)
	local took = false
	for _, g in q.Goals do
		if g.Kind == "Deliver" then
			local list = deliverable(p, prof, g.Sp)
			for i = 1, g.N do Data.ConsumeFish(p, list[i].Id) end
			took = true
		end
	end
	qs.A[q.Id] = nil
	qs.D[q.Id] = os.time()
	if q.Id == "N_FirstTide" then Story.Quest(p) end
	Data.Touch(p)
	if q.Id == "T_Dawnbringer" then Badges.Award(p, "KeepersPupil") end
	local r = q.Reward
	if r.Rod then
		Data.GrantRod(p, r.Rod)
		local line = F.RodById[r.Rod].Name .. " unlocked"
		notify(p, { Kind = "Reward", Title = q.Title, Lines = {line} })
		return true, line
	end
	local got = Economy.Earn(p, r.Coins or 0, "Reward", "Quest" .. q.Id)
	local gotBait = false
	for id, n in r.Baits or {} do
		prof.Baits[id] = (prof.Baits[id] or 0) + n
		gotBait = true
	end
	if took or gotBait then Data.LogChanged:Fire(p) end   -- the bag and the Rod Rack's bait counts
	local lines = { string.format("+%d coins", got) }
	for id, n in r.Baits or {} do table.insert(lines, string.format("+%d %s", n, Gear.ById.Bait[id].Name)) end
	notify(p, { Kind = "Reward", Title = q.Title, Lines = lines })
	Economy.AddXP(p, r.XP or 0, "Quest")
	return true, string.format("+%d coins  +%d XP", got, r.XP or 0)
end

function M.Request(p: Player, action: string, id: any): (boolean, string)
	local q = typeof(id) == "string" and Q.ById[id]
	if not q then return false, "" end
	local prof = Data.Profile(p)
	if not prof then return false, "Not ready" end
	if action == "QAbandon" then   -- anywhere: dropping a notice costs nothing and pays nothing
		local qs = book(prof)
		if not qs.A[q.Id] then return false, "" end
		qs.A[q.Id] = nil
		if q.Id == "N_FirstTide" then Story.Quest(p) end
		Data.Touch(p)
		return true, "Dropped: " .. q.Title
	end
	if not Data.Ready(p) then return false, "Your progress isn't saving right now, so the board is closed to you" end
	if not atBoard(p, q.Board) then
		return false, Q.BoardById[q.Board].Npc and ("Talk to " .. Q.Where(q.Board)) or ("Stand at " .. Q.Where(q.Board))
	end
	if action == "QAccept" then return accept(p, prof, q) end
	if action == "QClaim" then return claim(p, prof, q) end
	return false, ""
end

-- ================================================================ lifecycle (QuestServer)
function M.Start(pushEvent: RemoteEvent)
	push = pushEvent
	Data.LogChanged.Event:Connect(function(p: Player)   -- loaded, sold, bought: Deliver progress follows the bag
		if p.Parent then M.Push(p) end
	end)
	task.spawn(function()
		while true do
			task.wait(2)
			local ok, err = pcall(tickVisits)
			if not ok then warn("[Quests] " .. tostring(err)) end
		end
	end)
	-- Wait quests come back on the board by themselves: refresh every client's copy each minute
	task.spawn(function()
		while true do
			task.wait(60)
			for _, p in Players:GetPlayers() do M.Push(p) end
		end
	end)
end

return M
