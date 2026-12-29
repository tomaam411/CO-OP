--!strict
-- Economy: coins in and out, XP and levels, discoveries, Bestiary milestones, and every trade with a
-- merchant (vault "Economy & Progression"). The only writer of the economy fields in the fishing profile (FishingData).
-- Numbers: shared/EconomyConfig. Remotes and the merchant stall: EconomyServer.
--   Economy.OnCatch(p, rec, flags) -> { XP, Worth }      FishingServer.land calls it once per landed fish
--   Economy.Request(p, action, a, b) -> ok, message[, result]   every client request (EconomyServer's RemoteFunction);
--                                                        "Appraise" (2026-12-10) returns the result for the reveal
--   Economy.Earn / Spend / LogFlow                       coins with an AnalyticsService economy event per flow
-- Safety: every trade needs a saved profile (FishingData.Ready), a merchant within TradeRange (sell / buy), and is
-- checked and paid in one step with no yield in between; one-time rewards are marked before they pay.
local AnalyticsService = game:GetService("AnalyticsService")
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Econ = require(RS:WaitForChild("EconomyConfig")) :: any
local F = require(RS:WaitForChild("FishingConfig")) :: any
local CFG = require(RS:WaitForChild("FishConfig")) :: any
local Biomes = require(RS:WaitForChild("Biomes")) :: any
local Waters = require(RS:WaitForChild("Waters")) :: any
local CaveWater = require(RS:WaitForChild("CaveWater")) :: any
local VoidZone = require(RS:WaitForChild("VoidZone")) :: any
local Chart = require(RS:WaitForChild("SeaChart"))
local Data = require(script.Parent:WaitForChild("FishingData")) :: any
local Mutations = require(RS:WaitForChild("Mutations")) :: any   -- (2026-12-10) catch achievements
local Badges = require(script.Parent:WaitForChild("Badges"))
local Currency = require(script.Parent:WaitForChild("Currency")) :: any
local Appraisal = require(RS:WaitForChild("Appraisal")) :: any

local M = {}
M.Merchants = {} :: { { Pos: Vector3, Trades: { [string]: boolean }, Front: Vector3 } }   -- every counter and what it trades (EconomyServer registers them)
M.IslandAt = {} :: { [string]: Vector3 }   -- island centres (EconomyServer reads World.Islands)
M.RodStands = {} :: { [string]: Vector3 }   -- where a buyer stands at each rod on the rod stalls (EconomyServer builds them)

local push: RemoteEvent? = nil     -- set by Start

-- species per Bestiary section (depth zone), for "section complete"
local zoneSpecies: { [string]: { string } } = {}
for name, spec in CFG.Species do
	if spec.Event or spec.Void then continue end   -- (C1, 2026-12-13) the event Leviathan is owners-only: a section must be finishable (void fish are extra: old sections stay complete)
	local z = F.ZoneOf(spec)
	zoneSpecies[z] = zoneSpecies[z] or {}
	table.insert(zoneSpecies[z], name)
end
M.ZoneSpecies = zoneSpecies

-- reward lines without holes (a nil inside an array would break the remote's copy)
local function lines(...: string?): { string }
	local out = {}
	for i = 1, select("#", ...) do
		local v = select(i, ...)
		if v then table.insert(out, v) end
	end
	return out
end

local function fmtN(n: number): string   -- 1000 -> "1,000th", 100 -> "100th"
	return (tostring(n):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")) .. "th"
end
local function notify(p: Player, msg: { [string]: any })
	if push and p.Parent then (push :: RemoteEvent):FireClient(p, "Notice", msg) end
end
M.Notify = notify   -- (2026-11-27) the cooking level-up notice uses the HUD's corner notices

-- ================================================================ coins
local TX = { Sale = "Gameplay", Reward = "Gameplay", Shop = "Shop" }
function M.LogFlow(p: Player, source: boolean, amount: number, kind: string, sku: string?)
	if amount <= 0 then return end
	pcall(function()
		AnalyticsService:LogEconomyEvent(p, source and Enum.AnalyticsEconomyFlowType.Source or Enum.AnalyticsEconomyFlowType.Sink,
			Econ.Currency, amount, Currency.Get(p), TX[kind] or "Gameplay", sku)
	end)
end

function M.Earn(p: Player, coins: number, kind: string, sku: string?, cap: number?): number
	local n = math.clamp(math.floor(coins), 0, cap or Econ.MaxPayout)   -- cap: a dish of a rare fish may pass MaxPayout
	if n <= 0 then return 0 end
	Currency.Add(p, n)   -- Currency.Changed writes it into the profile
	M.LogFlow(p, true, n, kind, sku)
	return n
end

function M.Spend(p: Player, coins: number, sku: string): boolean
	local n = math.floor(coins)
	if n < 0 or Currency.Get(p) < n then return false end
	if n > 0 then
		Currency.Add(p, -n)
		M.LogFlow(p, false, n, "Shop", sku)
	end
	return true
end

-- ================================================================ state
local function levelOf(prof: any): number
	return (Econ.LevelOf(prof.XP))
end

function M.Level(p: Player): number
	local prof = Data.Profile(p)
	return prof and levelOf(prof) or 1
end

-- what EconomyConfig.Check reads
function M.Stats(p: Player): { [string]: any }
	local prof = Data.Profile(p)
	return { level = prof and levelOf(prof) or 1, found = prof and prof.Found or {}, log = Data.Log(p), total = Data.Total(p),
		quests = prof and type(prof.Quests) == "table" and prof.Quests.D or {} }
end

local function sync(p: Player)
	local prof = Data.Profile(p)
	if not prof then return end
	local level = levelOf(prof)
	if p:GetAttribute("XP") ~= prof.XP then p:SetAttribute("XP", prof.XP) end
	if p:GetAttribute("Level") ~= level then p:SetAttribute("Level", level) end
	local boats = {}
	for bt in prof.Boats do table.insert(boats, bt) end
	table.sort(boats)
	local list = table.concat(boats, ",")
	if p:GetAttribute("BoughtBoats") ~= list then p:SetAttribute("BoughtBoats", list) end   -- BoatServer adds these
end

-- the client's copy (Merchant, EconomyHUD): discoveries, paid rewards, locked fish
function M.State(p: Player): { [string]: any }
	local prof = Data.Profile(p)
	if not prof then return {} end
	local locks = {}
	for _, r in prof.Bag do
		if r.Lock then locks[r.Id] = true end
	end
	local done = {}   -- finished quests (the rod trials gate rods: EconomyConfig.Check)
	for id in (type(prof.Quests) == "table" and prof.Quests.D or {}) :: any do done[id] = true end
	return { Chart = prof.ChartV1, XP = prof.XP, LvPaid = prof.LvPaid, Found = table.clone(prof.Found), Claimed = table.clone(prof.Claimed),
		Locks = locks, Boats = table.clone(prof.Boats), Quests = done, Saving = Data.Ready(p), Now = os.time() }
end

function M.Push(p: Player)
	sync(p)
	if push and p.Parent then (push :: RemoteEvent):FireClient(p, "State", M.State(p)) end
end

-- ================================================================ XP and level rewards
-- levels are paid against the saved marker LvPaid, never on "the level changed", so a retuned curve can't pay twice
local function payLevels(p: Player, prof: any, from: number, gain: number?)   -- gain: the XP that did it (the HUD shows it)
	local level = levelOf(prof)
	if not Data.Ready(p) or prof.LvPaid >= level then return end
	local gotBait = false
	while prof.LvPaid < level do
		prof.LvPaid += 1
		local lv = prof.LvPaid
		local r = Econ.LevelReward(lv)
		M.Earn(p, r.Coins, "Reward", "Level" .. lv)
		for id, n in r.Baits or {} do
			prof.Baits[id] = (prof.Baits[id] or 0) + n
			gotBait = true
		end
	end
	Data.Touch(p)
	if gotBait then Data.LogChanged:Fire(p) end   -- bait counts reach the Rod Rack
	notify(p, { Kind = "Level", From = from, To = level, Title = Econ.Title(level), Gain = gain })   -- the HUD's centre level-up
end

function M.AddXP(p: Player, n: number, why: string?, quiet: boolean?)   -- quiet: the caller's own notice shows the XP
	local prof = Data.Profile(p)
	if not prof or n <= 0 then return end
	local before = levelOf(prof)
	prof.XP = math.min(prof.XP + math.floor(n), 1e15)   -- (2026-12-13, no level cap: was 1e9 = L2002; 1e15 = the save loader's sanity bound)
	Data.Touch(p)
	if not quiet then notify(p, { Kind = "XP", N = math.floor(n), Why = why }) end
	payLevels(p, prof, before, math.floor(n))
	sync(p)
end

-- a one-time reward: marked first, then paid (a second call finds the mark)
local function once(p: Player, key: string, coins: number, xp: number, title: string, line: string?, kind: string?)
	local prof = Data.Profile(p)
	if not prof or prof.Claimed[key] or not Data.Ready(p) then return false end
	prof.Claimed[key] = true
	Data.Touch(p)
	Badges.Award(p, key)
	local got = M.Earn(p, coins, "Reward", key)
	notify(p, { Kind = kind or "Reward", Title = title, Lines = lines(line, got > 0 and string.format("+%d coins", got) or nil, xp > 0 and string.format("+%d XP", xp) or nil) })
	M.AddXP(p, xp)
	return true
end
M.Once = once   -- (2026-11-27) cooking achievements use the same marked-then-paid one-time rewards

-- ================================================================ discoveries and Bestiary milestones
function M.Discover(p: Player, place: string)
	local prof = Data.Profile(p)
	local r = Econ.Discoveries[place]
	if not prof or not r or prof.Found[place] or not Data.Ready(p) then return end
	prof.Found[place] = true
	Data.Touch(p)
	if r.XP > 0 then   -- (2026-12-06, the user) the HUD names the place top centre with its XP; no coins, no corner notice
		notify(p, { Kind = "Discover", Place = place, Name = Econ.PlaceName[place] or place, XP = r.XP })
	end
	M.AddXP(p, r.XP, nil, true)
	M.Push(p)
end

local function milestones(p: Player)
	local log = Data.Log(p)
	local n = 0
	for _ in log do n += 1 end
	for _, m in Econ.SpeciesMilestones do
		if n >= m[1] then once(p, "Sp" .. m[1], m[2], m[3], "Bestiary milestone", string.format("%d species logged", m[1]), "Milestone") end
	end
	-- R6 (2026-12-06): the 100th and the 1,000th fish landed
	local total = Data.Total(p)
	for _, m in Econ.CatchMilestones do
		if total >= m[1] then once(p, "Catch" .. m[1], m[2], m[3], "Milestone", string.format("Your %s fish landed", fmtN(m[1])), "Milestone") end
	end
	for zone, pay in Econ.ZoneComplete do
		local all = zoneSpecies[zone] ~= nil
		for _, sp in zoneSpecies[zone] or {} do
			if not log[sp] then all = false break end
		end
		if all then
			local label = zone
			for _, z in F.DepthZones do if z.Id == zone then label = z.Label end end
			once(p, "Zone" .. zone, pay[1], pay[2], "Bestiary section complete", label .. ": every species logged", "Milestone")
		end
	end
end

-- (2026-12-10) mutation / size / odds / index achievements (EconomyConfig.CatchAchievements), with an optional badge
local function catchAchievements(p: Player, prof: any, rec: any)
	local R = prof.Records
	if not R then return end
	local nMut, nDex = 0, 0
	for id in R.Muts do if Mutations.ById[id] then nMut += 1 end end
	for _, cells in prof.Dex do for key in cells do
		local id = key:match("^(.-)|")
		if id == "N" or (id and Mutations.ById[id]) then nDex += 1 end
	end end
	local mu = Mutations.Get(rec.Va)
	for _, a in Econ.CatchAchievements do
		local ok = (a.Kind == "Mutations" and nMut >= a.N)
			or (a.Kind == "Tier" and mu ~= nil and Mutations.Tiers[mu.Tier].Rank >= Mutations.Tiers[a.Tier].Rank)
			or (a.Kind == "Size" and rec.Sz == a.Size) or (a.Kind == "Odds" and (rec.Od or 0) >= a.N) or (a.Kind == "Dex" and nDex >= a.N)
		if ok then once(p, "Ach" .. a.Id, a.Coins, a.XP, a.Title, a.Text, "Milestone") end
	end
end

-- (the random contract board lived here until 2026-11-24; the quest boards replaced it: Quests.luau)

-- ================================================================ catches (FishingServer.land)
function M.OnCatch(p: Player, rec: any, flags: any): { [string]: number }
	local prof = Data.Profile(p)
	local xp = Econ.CatchXPOf(rec, flags.NewSpecies == true)
	local worth = Econ.Value(rec)
	if not prof then return { XP = 0, Worth = worth } end
	Data.Touch(p)
	M.AddXP(p, xp, flags.NewSpecies and "New species" or nil)
	if Econ.LegendaryUp[rec.Ra or ""] then   -- R6: the first ever
		local m = Econ.FirstLegendary
		once(p, "FirstLegendary", m[1], m[2], "Milestone", "Your first Legendary or better", "Milestone")
	end
	milestones(p)
	local okA, errA = pcall(catchAchievements, p, prof, rec)
	if not okA then warn("[Economy] achievements: " .. tostring(errA)) end
	M.Push(p)
	return { XP = xp, Worth = worth }
end

-- ================================================================ client requests
-- a merchant in range who does this trade (a fish buyer's counter never sells a rod)
local function nearMerchant(p: Player, action: string): boolean
	local char = p.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then return false end
	for _, m in M.Merchants do
		if m.Trades[action] and (root.Position - m.Pos).Magnitude <= Econ.TradeRange then return true end
	end
	return false
end

-- a rod is sold at its own stand on its island's rod stall; a merchant with the BuyRod trade (none since the market
-- stopped selling rods, 2026-12-08) also sells Lagoon-stall rods, or every rod with EconomyConfig.MarketSellsAllRods
local function atRodSeller(p: Player, id: any): boolean
	local char = p.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local l = typeof(id) == "string" and Econ.Rods[id]
	if not root or not root:IsA("BasePart") or not l then return false end
	for _, other in Econ.RodsAt[l.At or ""] or {} do   -- any stand on the rod's stall: the window lists the whole stall
		local stand = M.RodStands[other]
		if stand and (root.Position - stand).Magnitude <= Econ.TradeRange then return true end
	end
	return (Econ.MarketSellsAllRods or l.At == "Lagoon") and nearMerchant(p, "BuyRod")
end

local function heldFish(p: Player): string?
	local char = p.Character
	local tool = char and char:FindFirstChildOfClass("Tool")
	local id = tool and tool:GetAttribute("FishId")
	return typeof(id) == "string" and id or nil
end

-- why a bag record may not be sold right now (nil = it may)
function M.Protected(p: Player, rec: any): string?
	if rec.Lock then return "Locked" end
	if rec.Cooking then return "Being cooked" end
	if rec.Id == p:GetAttribute("LiveBaitId") then return "On the hook" end
	if rec.Id == heldFish(p) then return "In your hand" end
	return nil
end

-- ids = a list of FishIds, or "All" (every fish that may be sold). Returns ok, message, sold, coins
local function sell(p: Player, ids: any): (boolean, string, number, number)
	local prof = Data.Profile(p)
	if not prof then return false, "Not ready", 0, 0 end
	local list = {}
	if ids == "All" then   -- everything below the BulkKeep tier / odds: rare catches are never swept out by one click
		for _, r in prof.Bag do
			if not Econ.BulkKept(r) then table.insert(list, r.Id) end
		end
	elseif type(ids) == "table" then
		local seen = {}
		for i, id in ids do
			if type(i) ~= "number" or #list > F.MaxBag then return false, "Too many", 0, 0 end
			if type(id) == "string" and #id <= 40 and not seen[id] then
				seen[id] = true
				table.insert(list, id)
			end
		end
	else
		return false, "Nothing to sell", 0, 0
	end
	local recs = {}
	for _, id in list do   -- check everything first, then remove and pay in one step (no yield)
		local rec = Data.FishRec(p, id)
		if rec and not M.Protected(p, rec) then table.insert(recs, rec) end
	end
	if #recs == 0 then return false, "Nothing here can be sold", 0, 0 end
	local total = 0
	for _, rec in recs do
		total += Econ.Value(rec)
		Data.ConsumeFish(p, rec.Id)   -- the record leaves the bag before the coins arrive: it can't be sold twice
	end
	Data.Touch(p)
	local got = math.clamp(total, 0, 1e9)
	Currency.Add(p, got)   -- not M.Earn: a full bag of rare fish may pass the single-reward cap legitimately
	M.LogFlow(p, true, got, "Sale", "Fish")
	prof.Claimed.FirstSale = true
	Badges.Award(p, "FirstSale")
	Data.LogChanged:Fire(p)
	return true, string.format("Sold %d fish for %d coins", #recs, got), #recs, got
end

-- (2026-12-14) Studio only, for FishingServer's FishingDebugBatch: sells the whole bag (locked and rare ones too) -> fish, coins
function M.DebugSellAll(p: Player): (number, number)
	local prof = Data.Profile(p)
	if not prof or game:GetService("RunService"):IsStudio() == false then return 0, 0 end
	local ids = {}
	for _, r in prof.Bag do table.insert(ids, r.Id) end
	local ok, _, n, coins = sell(p, ids)
	return ok and n or 0, ok and coins or 0
end

local function buyRod(p: Player, id: any): (boolean, string)
	local rod = typeof(id) == "string" and F.RodById[id]
	local listing = rod and Econ.Rods[id]
	if not rod or not listing or listing.Price <= 0 then return false, "That isn't for sale" end
	if Data.Bought(p, id) then return false, "You already own it" end
	local ok = Econ.Check(listing.Req, M.Stats(p))
	if not ok then return false, "Requirements not met" end
	if not M.Spend(p, listing.Price, "Rod" .. id) then return false, "Not enough coins" end
	Data.GrantRod(p, id)   -- fires LogChanged: FishingServer pushes the Rod Rack's copy
	return true, rod.Name .. " bought"
end

local function buyBoat(p: Player, bt: any): (boolean, string)
	local prof = Data.Profile(p)
	local listing = typeof(bt) == "string" and Econ.Boats[bt]
	local templates = ServerStorage:FindFirstChild("BoatTemplates")
	if not prof or not listing or listing.Price <= 0 or not (templates and templates:FindFirstChild(bt)) then return false, "That isn't for sale" end
	if prof.Boats[bt] then return false, "You already own it" end
	if not Econ.Check(listing.Req, M.Stats(p)) then return false, "Requirements not met" end
	if not M.Spend(p, listing.Price, "Boat" .. bt) then return false, "Not enough coins" end
	prof.Boats[bt] = true
	Data.Touch(p)
	sync(p)
	return true, "Boat bought"
end

-- ================================================================ appraisal (2026-12-10, shared/Appraisal)
-- a = FishId, b = true when the player confirmed losing the fish's mutation. Checked, paid, rolled and written in one
-- step with no yield in between; the record keeps its Id (nothing is copied), only its Tool is built anew.
local appraiseRnd = Random.new()
local appraiseNext: { [Player]: number } = {}
Players.PlayerRemoving:Connect(function(p) appraiseNext[p] = nil end)
local function appraise(p: Player, id: any, sure: any): (boolean, string, any)
	if typeof(id) ~= "string" or #id > 40 then return false, "Pick a fish first", nil end
	local rec = Data.FishRec(p, id)   -- (not one on a cutting board)
	if not rec then return false, "That fish isn't in your bag", nil end
	if rec.Id == p:GetAttribute("LiveBaitId") then return false, "Take it off your hook first", nil end
	if (appraiseNext[p] or 0) > os.clock() then return false, "One fish at a time", nil end
	if rec.Va and rec.Va ~= "Shiny" and sure ~= true then return false, "Confirm: its mutation is rolled again", nil end
	local price = Appraisal.Price(rec)
	local before = Appraisal.Brief(rec)
	local r = Appraisal.Roll(appraiseRnd, rec)   -- (before paying: a roll that throws costs nothing)
	if not M.Spend(p, price, "Appraise") then return false, "Not enough coins", nil end
	appraiseNext[p] = os.clock() + Econ.Appraise.Cooldown
	Appraisal.Write(rec, r)
	if rec.Sh then
		Data.Profile(p).Claimed.Shiny = true
		Badges.Award(p, "Shiny")
	end
	Data.Touch(p)
	Data.Refresh(p, rec.Id)   -- the Tool anew (size, look); a fish in the hand stays in the hand
	return true, "Appraised", { Id = rec.Id, Before = before, After = Appraisal.Brief(rec), Paid = price, Mod = r.Mod, Band = r.Band,
		NewShiny = r.NewShiny }
end

local TRADES = { Sell = true, BuyRod = true, BuyBait = true, BuyBoat = true, Appraise = true }
function M.Request(p: Player, action: any, a: any, b: any): (boolean, string, any?)
	if typeof(action) ~= "string" then return false, "" end
	if action == "State" then return true, "" end
	if not Data.Ready(p) then return false, "Your progress isn't saving right now, so trading is paused" end
	if action == "BuyRod" then
		if not atRodSeller(p, a) then
			local s = typeof(a) == "string" and Econ.Rods[a] and Econ.RodStallById[Econ.Rods[a].At or ""]
			return false, s and ("Sold at " .. s.Name) or "That isn't sold here"
		end
	elseif TRADES[action] and not nearMerchant(p, action) then
		return false, "No merchant here does that trade"
	end
	local ok, msg, extra = false, "", nil
	if action == "Appraise" then
		ok, msg, extra = appraise(p, a, b)
	elseif action == "Sell" then
		ok, msg = sell(p, a)
	elseif action == "BuyRod" then
		ok, msg = buyRod(p, a)
	elseif action == "BuyBait" then
		local cost
		ok, msg, cost = Data.BuyBait(p, a, b)
		if ok then
			M.LogFlow(p, false, cost, "Shop", "Bait" .. tostring(a))
			Data.LogChanged:Fire(p)
			msg = "Bait bought"
		end
	elseif action == "BuyBoat" then
		ok, msg = buyBoat(p, a)
	elseif action == "Lock" then   -- a = FishId, b = true / false: a locked fish is never sold
		ok = typeof(b) == "boolean" and Data.LockFish(p, a, b)
	end
	M.Push(p)
	return ok, msg, extra
end

-- ================================================================ lifecycle (EconomyServer)
function M.Start(pushEvent: RemoteEvent)
	push = pushEvent
	local function checkBadges(p: Player)
		local prof = Data.Profile(p)
		if prof and Data.Ready(p) then Badges.Check(p, prof, Data.Total(p)) end
	end
	for _, p in Players:GetPlayers() do checkBadges(p) end
	-- the profile loaded, merged or changed (catches, purchases): attributes, a fresh copy for the client
	Data.LogChanged.Event:Connect(function(p: Player)
		if not p.Parent then return end
		local prof = Data.Profile(p)
		if prof then
			payLevels(p, prof, prof.LvPaid)   -- levels earned while unsaved are paid once the profile saves
			milestones(p)
			checkBadges(p)
		end
		M.Push(p)
	end)
	-- discoveries: where each player is, every 2 s
	task.spawn(function()
		while true do
			task.wait(2)
			for _, p in Players:GetPlayers() do
				local char = p.Character
				local root = char and char:FindFirstChild("HumanoidRootPart")
				local prof = Data.Profile(p)
				if root and root:IsA("BasePart") and prof and Data.Ready(p) then
					local pos = root.Position
					-- Restaurant interiors sit below the ocean at unrelated coordinates.
					if p:GetAttribute("Interior") or p:GetAttribute("InMenu") then continue end
					if Biomes.InBounds(pos.X, pos.Z) then
						local bits = Chart.reveal(prof.ChartV1, pos, 2.2)
						if bits ~= prof.ChartV1 then
							prof.ChartV1 = bits
							Data.Touch(p)
							pushEvent:FireClient(p, "Chart", bits)
						end
						local place = Biomes.At(pos.X, pos.Z)
						if not prof.Found[place] then M.Discover(p, place) end
						local water = Waters.At(pos.X, pos.Z, place)
						if water and not prof.Found[water] then M.Discover(p, water) end
						if not prof.Found.Gloamfen and CaveWater.At(pos) then M.Discover(p, "Gloamfen") end
					elseif not prof.Found.Void and VoidZone.Region(pos.X, pos.Z) then
						M.Discover(p, "Void")
					end
					local here = ""
					for _, isl in Econ.Islands do
						local at = M.IslandAt[isl.Id]
						if at and Vector2.new(pos.X - at.X, pos.Z - at.Z).Magnitude < isl.Radius and pos.Y > (isl.MinY or -math.huge) then
							here = isl.Id
							if not prof.Found[isl.Id] then M.Discover(p, isl.Id) end
						end
					end
					if p:GetAttribute("Island") ~= here then p:SetAttribute("Island", here) end   -- the HUD names the island on arrival
				end
			end
		end
	end)
end

return M
