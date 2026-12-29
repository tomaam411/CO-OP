--!strict
-- EconomyServer: the economy's remotes and the merchant (vault "Economy & Progression"). Rules live in the Economy module.
--   ReplicatedStorage.EconomyRequest (RemoteFunction): (action, a, b) -> ok, message      rate-limited per player
--   ReplicatedStorage.EconomyState (RemoteEvent): "State", state | "Notice", { Kind, ... } | "Quests", quest state
--   Quest actions "QAccept" / "QAbandon" / "QClaim", questId go to the Quests module (QuestServer builds the boards).
-- The merchants: Hemi the Fishmonger at the floating fish market (World.FishMarket, lagoon centre) trades everything;
-- each island merchant (World.Islands, vault "Islands & Merchants") keeps one trade (EconomyConfig.Roles). A ProximityPrompt
-- (attributes Merchant, Title, Pages) opens the Merchant GUI; Economy checks distance and trade on every request.
-- (Maren's island stall was removed on the user's request, 2026-11-19.)
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local CollectionService = game:GetService("CollectionService")

local Econ = require(RS:WaitForChild("EconomyConfig")) :: any
local F = require(RS:WaitForChild("FishingConfig")) :: any
local Economy = require(script.Parent:WaitForChild("Economy")) :: any
local Quests = require(script.Parent:WaitForChild("Quests")) :: any   -- the quest boards' requests ride the same remote
local Currency = require(script.Parent:WaitForChild("Currency")) :: any
local Data = require(script.Parent:WaitForChild("FishingData")) :: any

local fn = Instance.new("RemoteFunction")
fn.Name = Econ.Remote
fn.Parent = RS
local push = Instance.new("RemoteEvent")
push.Name = Econ.Push
push.Parent = RS

local bucket: { [Player]: { n: number, t: number } } = {}
local function allow(p: Player): boolean   -- 12 requests, refilling 4 per second
	local b = bucket[p] or { n = 12, t = os.clock() }
	bucket[p] = b
	b.n = math.min(12, b.n + (os.clock() - b.t) * 4)
	b.t = os.clock()
	if b.n < 1 then return false end
	b.n -= 1
	return true
end
Players.PlayerRemoving:Connect(function(p) bucket[p] = nil end)

fn.OnServerInvoke = function(p: Player, action: any, a: any, b: any)
	if typeof(action) ~= "string" or #action > 20 then return false, "" end   -- a and b are checked per action in Economy
	if not allow(p) then return false, "Slow down" end
	local quest = action == "QAccept" or action == "QAbandon" or action == "QClaim"
	local ok, res, msg, extra
	if quest then
		ok, res, msg = pcall(Quests.Request, p, action, a)
	else
		ok, res, msg, extra = pcall(Economy.Request, p, action, a, b)
	end
	if not ok then
		warn("[EconomyServer] " .. p.Name .. " " .. tostring(action) .. ": " .. tostring(res))
		return false, "Something went wrong"
	end
	if quest then
		Economy.Push(p)
		Quests.Push(p)
		return res, msg, nil
	end
	return res, msg, action == "State" and Economy.State(p) or extra   -- (extra: an appraisal's result)
end

Economy.Start(push)

-- ================================================================ the merchant figure
-- A merchant is a real R6 avatar (Keepers.Build: only its root anchored; MerchantLife moves its joints), dressed in its
-- catalog outfit (NpcConfig.Outfits) plus its Blender props (NpcWearData, Keepers.Dress). Without an outfit: island
-- merchants wear their Blender pieces (World.Islands.<Id>.Wear.W_<name>_<BodyPart>), Hemi the old code-built cap and apron.
local Keepers = require(script.Parent:WaitForChild("Keepers")) :: any
local NpcWear = require(script.Parent:WaitForChild("NpcWearData")) :: any
local function buildKeeper(parent: Instance, spot: BasePart, name: string, role: string, look: { [string]: Color3 }, wear: Instance?): Model?
	local rig = Keepers.Build(parent, spot.CFrame, name, Econ.Roles[role].Label, look, wear)
	if not rig then return nil end
	if NpcWear[name] then
		task.spawn(Keepers.Dress, rig, NpcWear[name])
	elseif not wear and not rig:GetAttribute("Outfit") then   -- Hemi's old look: a low brimmed cap and an apron, flat colours like the rest
		local head, torso = rig:FindFirstChild("Head") :: BasePart?, rig:FindFirstChild("Torso") :: BasePart?
		if head and torso then
			local top = head.CFrame * CFrame.new(0, head.Size.Y * 0.5, 0)
			Keepers.Attach(rig, Keepers.Part(rig, top * CFrame.new(0, 0.05, 0) * CFrame.Angles(0, 0, math.rad(90)), Vector3.new(0.18, 1.75, 1.75),
				Color3.fromRGB(40, 32, 26), { Shape = Enum.PartType.Cylinder, Name = "Brim" }), "Head")
			Keepers.Attach(rig, Keepers.Part(rig, top * CFrame.new(0, 0.3, 0) * CFrame.Angles(0, 0, math.rad(90)), Vector3.new(0.5, 1.2, 1.2),
				Color3.fromRGB(52, 40, 30), { Shape = Enum.PartType.Cylinder, Name = "Crown" }), "Head")
			Keepers.Attach(rig, Keepers.Part(rig, torso.CFrame * CFrame.new(0, -0.35, -0.52), Vector3.new(1.7, 1.6, 0.08), Color3.fromRGB(176, 160, 128),
				{ Name = "Apron" }), "Torso")
		end
	end
	return rig
end

-- An island merchant fishes in front of the hut: one of the game's own rods (ReplicatedStorage.RodPreviews, built by
-- FishingServer a moment after start) welded into the right hand, and a line from its tip to the float on the water
-- (World.Islands.<Id>.Float_<name>). MerchantLife holds the arms in the fishing pose (rig attribute Fishing).
local RodModels = require(RS:WaitForChild("RodModels")) :: any
local HAND = CFrame.new(0, -0.95, -0.1) * CFrame.Angles(math.rad(-20), 0, 0)   -- rod space (blank along -Z) in the arm's frame
local function giveRod(rig: Model, rodId: string, float: Instance?)
	local arm = rig:FindFirstChild("Right Arm")
	if not arm or not arm:IsA("BasePart") then return end
	rig:SetAttribute("Fishing", true)
	task.spawn(function()
		-- (the folder fills rod by rod since 2026-12-01: wait for this rod, not only for the folder)
		local folder = RS:WaitForChild("RodPreviews", 60)
		local src = folder and folder:WaitForChild(rodId, 60)
		if not src or not rig.Parent then return end
		local m = src:Clone() :: Model
		m.Name = "Rod"
		m.WorldPivot = CFrame.identity   -- rod space: the hand on the cork at the origin
		for _, d in m:GetDescendants() do
			if d:IsA("BasePart") then d.Anchored, d.CanCollide, d.CanQuery, d.CanTouch, d.Massless = false, false, false, false, true end
		end
		m:PivotTo(arm.CFrame * HAND)
		for _, d in m:GetDescendants() do
			if d:IsA("BasePart") then
				local w = Instance.new("WeldConstraint")
				w.Part0, w.Part1, w.Parent = arm, d, d
			end
		end
		m.Parent = rig
		local line = float and float:FindFirstChild("Line")
		if line and line:IsA("Attachment") then
			local tip = Instance.new("Attachment")
			tip.Name = "RodTip"
			tip.CFrame = HAND * CFrame.new(RodModels.Meta(rodId).TipPos)
			tip.Parent = arm
			local beam = Instance.new("Beam")
			beam.Attachment0, beam.Attachment1 = tip, line
			beam.Width0, beam.Width1, beam.FaceCamera, beam.Segments = 0.05, 0.05, true, 1
			beam.Color, beam.Transparency = ColorSequence.new(Color3.fromRGB(226, 222, 206)), NumberSequence.new(0.25)
			beam.LightInfluence = 1
			beam.Parent = arm
		end
	end)
end

-- one merchant: the figure at `spot` (a part whose front faces the customer), the Trade prompt at its PromptSpot, and
-- the counter registered with what it trades (Economy checks every request against it).
local function openShop(parent: Instance, spot: Instance?, name: string, role: string, title: string, look: { [string]: Color3 }, wear: Instance?, rodId: string?)
	local at = spot and spot:FindFirstChild("PromptSpot")
	if not (spot and spot:IsA("BasePart") and at and at:IsA("Attachment")) then return end
	local rig = buildKeeper(parent, spot, name, role, look, wear)
	local root = rig and rig:FindFirstChild("HumanoidRootPart")
	if rig and rodId and root and root:IsA("BasePart") then   -- on the sloping bank: settle the feet onto the ground under them
		local rp = RaycastParams.new()
		rp.FilterType = Enum.RaycastFilterType.Exclude
		rp.FilterDescendantsInstances = { rig }
		local hit = workspace:Raycast(root.Position, Vector3.new(0, -8, 0), rp)
		if hit then root.CFrame += Vector3.new(0, hit.Position.Y - (root.Position.Y - 3) - 0.08, 0) end
	end
	if rig and rodId then giveRod(rig, rodId, parent:FindFirstChild("Float_" .. name)) end
	if rig and not rodId then rig:SetAttribute("Pose", "Counter") end   -- Hemi: hands on the counter (MerchantLife)
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText, prompt.ObjectText = "Talk", name
	prompt.HoldDuration, prompt.MaxActivationDistance, prompt.RequiresLineOfSight = 0, 12, false
	prompt:SetAttribute("Merchant", name)
	prompt:SetAttribute("Npc", name)   -- talk first (Dialogue.client, NpcConfig.Keepers); its "show me" reply opens the shop
	prompt:SetAttribute("Title", title)
	prompt:SetAttribute("Role", (Econ.Roles[role].Label:match("^(.-)%s+·") or Econ.Roles[role].Label))   -- the talk box's tab ("Appraiser")
	prompt:SetAttribute("Pages", Econ.Roles[role].Pages)
	prompt:SetAttribute("Window", Econ.Roles[role].Window)   -- (2026-12-10) the appraiser's own window instead of the shop
	if Econ.Roles[role].Trades.BuyRod and not Econ.MarketSellsAllRods then   -- the rest stand on their island stalls only
		prompt:SetAttribute("Rods", table.concat(Econ.RodsAt.Lagoon, ","))
	end
	prompt.Parent = at
	CollectionService:AddTag(prompt, "MerchantPrompt")   -- the Shipwright (BoatMenu) checks if you stand at a boat seller
	Quests.Boards[name] = at.WorldPosition   -- a keeper's own job (QuestConfig) is taken and handed in at the counter
	table.insert(Economy.Merchants, { Pos = at.WorldPosition, Trades = Econ.Roles[role].Trades, Front = spot.CFrame.LookVector })
end

-- (2026-12-10) the appraiser's kiosk (ServerStorage.KioskBuilder, from the user's photo of a wooden market kiosk), built
-- from code at every start like the rod stalls. (2026-12-11, the user: "next to the fish market, so it links up nicely")
-- it stands outside the hall on its own small log raft in the corner between the deck's west end and the west landing,
-- its front on the deck edge (x -30.2) facing +X into the hall, the door side on the landing; the customer stands on the
-- deck (x -27.7). The raft stays inside the market's bounding box (x > -45.9), so the market's pivot never moves.
-- Colours are the market's own (fish_market_gen.py DECK, DECK2, LOG, CUT, BEAM). Returns Orrin's spot.
local Kiosk = require(ServerStorage:WaitForChild("KioskBuilder")) :: any
local function appraiserDesk(market: Instance): BasePart
	local old = market:FindFirstChild("AppraiserDesk")
	if old then old:Destroy() end
	local X0, X1, Z0, Z1 = -39.0, -30.2, -13.35, -3.75   -- the raft: west edge, the deck edge, the deck's step, the landing's edge
	local floor = CFrame.lookAt(Vector3.new(X1 - 3.4, 2.9, (Z0 + Z1) / 2), Vector3.new(X1, 2.9, (Z0 + Z1) / 2))   -- floor boards on the raft (2.6)
	local model, spot = Kiosk.Build(market, floor, "Appraiser", "AppraiserDesk")
	local function part(cf: CFrame, size: Vector3, col: Color3, solid: boolean, shape: Enum.PartType?)
		local p = Instance.new("Part")
		p.Anchored, p.CanTouch, p.CanCollide, p.CanQuery = true, false, solid, solid
		p.Material, p.Color, p.Size, p.CFrame = Enum.Material.SmoothPlastic, col, size, cf
		if shape then p.Shape = shape end
		p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
		p.Parent = model
	end
	local DECK = { Color3.new(0.62, 0.52, 0.40), Color3.new(0.55, 0.47, 0.38) }
	local n = math.round(X1 - X0)   -- planks about a stud wide, running out from the landing like its own
	for i = 1, n do
		part(CFrame.new(X0 + (i - 0.5) * (X1 - X0) / n, 2.45, (Z0 + Z1) / 2), Vector3.new((X1 - X0) / n - 0.06, 0.3, Z1 - Z0), DECK[i % 2 + 1], true)
	end
	local BEAM = Color3.new(0.50, 0.40, 0.30)
	part(CFrame.new((X0 + X1) / 2, 2.05, Z0 + 0.2), Vector3.new(X1 - X0, 0.6, 0.4), BEAM, false)   -- fascia under the open edges
	part(CFrame.new(X0 + 0.2, 2.05, (Z0 + Z1) / 2), Vector3.new(0.4, 0.6, Z1 - Z0), BEAM, false)
	for _, z in { Z0 + 1.8, (Z0 + Z1) / 2, Z1 - 1.8 } do   -- three logs floating in the water (sea level 0), cut ends to the west like the market's
		part(CFrame.new((X0 + X1) / 2 - 0.6, 0.45, z), Vector3.new(X1 - X0, 3.5, 3.5), Color3.new(0.36, 0.27, 0.20), false, Enum.PartType.Cylinder)
		part(CFrame.new(X0 - 0.63, 0.45, z), Vector3.new(0.06, 3.1, 3.1), Color3.new(0.74, 0.62, 0.44), false, Enum.PartType.Cylinder)   -- the cut end
	end
	return spot
end
-- and the chandler's kiosk of the FarHut islet (no keeper): since the islet's v2 (2026-12-11, far_hut_gen.py) it
-- stands on the stone terrace pad K0 = (6, -8) behind the plank apron, facing the lagoon and Jory's jetty
do
	local farHut = workspace:FindFirstChild("World") and workspace.World:FindFirstChild("Buildings") and workspace.World.Buildings:FindFirstChild("FarHut")
	if farHut and not farHut:FindFirstChild("HouseDoor1") then   -- the house is back (IslandBuilder rebuilt FarHut): no kiosk inside it
		local old = farHut:FindFirstChild("RockKiosk")
		if old then old:Destroy() end
		Kiosk.Build(farHut, CFrame.lookAt(Vector3.new(324, 3.7, -68), Vector3.new(323, 3.7, -68)), "Supplies", "RockKiosk")   -- floor boards 3.4..3.7 on the terrace
	end
end

do
	local world = workspace:FindFirstChild("World")
	-- the floating market in the lagoon centre (World.FishMarket, ServerStorage.MarketBuilder): Hemi sells everything
	local market = world and world:FindFirstChild("FishMarket")
	if market then
		openShop(market, market:FindFirstChild("MerchantSpot"), "Hemi", "Market", "LAGOON FISH MARKET",
			{ Skin = Color3.fromRGB(198, 150, 116), Shirt = Color3.fromRGB(44, 52, 62), Pants = Color3.fromRGB(64, 48, 36) })
		-- (2026-12-10) Orrin the appraiser at his kiosk beside the market's west end (Appraiser.client, shared/Appraisal)
		openShop(market, appraiserDesk(market), "Orrin", "Appraise", "ORRIN'S APPRAISAL DESK",
			{ Skin = Color3.fromRGB(164, 118, 88), Shirt = Color3.fromRGB(58, 44, 40), Pants = Color3.fromRGB(46, 42, 40) })
	end
	-- the islands (World.Islands.<Id>, ServerStorage.IslandBuilder): each merchant keeps one trade
	-- and the lone buildings (World.Buildings, built the same way): Jory's boatyard on the FarHut islet's jetty, 2026-12-08
	local islands = world and world:FindFirstChild("Islands")
	local buildings = world and world:FindFirstChild("Buildings")
	local sites = table.clone(islands and islands:GetChildren() or {})
	for _, b in (buildings and buildings:GetChildren() or {}) :: { Instance } do table.insert(sites, b) end
	for _, isl in sites :: { Instance } do
		if isl:IsA("Model") then
			if isl.Parent == islands then Economy.IslandAt[isl.Name] = isl:GetPivot().Position end
			for _, spot in isl:GetChildren() do
				local name, role = spot:GetAttribute("Merchant"), spot:GetAttribute("Role")
				if typeof(name) == "string" and typeof(role) == "string" and Econ.Roles[role] then
					openShop(isl, spot, name, role, string.upper(name) .. "'S " .. Econ.Roles[role].Shop,
						{ Skin = spot:GetAttribute("Skin"), Shirt = spot:GetAttribute("Shirt"), Pants = spot:GetAttribute("Pants") }, isl:FindFirstChild("Wear"),
						F.Rods[#Economy.Merchants % 4 + 1].Id)   -- each merchant one of the four plain rods (the fancy ones are the players')
				end
			end
		end
	end
end

-- ================================================================ rod stalls (EconomyConfig.RodStalls, ServerStorage.RodStallBuilder)
-- built fresh at every server start into World.RodStalls, placed like the quest boards: anchor pivot + Offset, on the ground
do
	local world = workspace:WaitForChild("World")
	local Builder = require(ServerStorage:WaitForChild("RodStallBuilder")) :: any
	local old = world:FindFirstChild("RodStalls")
	if old then old:Destroy() end
	local folder = Instance.new("Folder")
	folder.Name = "RodStalls"
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { world }
	local function ground(pos: Vector3): number?   -- same rule as QuestServer: the first colliding surface under the point
		local origin = pos + Vector3.new(0, 60, 0)
		for _ = 1, 8 do
			local hit = workspace:Raycast(origin, Vector3.new(0, -160, 0), params)
			if not hit then return nil end
			if hit.Instance.CanCollide then return hit.Position.Y end
			origin = hit.Position - Vector3.new(0, 0.05, 0)
		end
		return nil
	end
	for _, s in Econ.RodStalls do
		local anchor = s.Anchor == "Market" and world:FindFirstChild("FishMarket") or (world:FindFirstChild("Islands") and (world :: any).Islands:FindFirstChild(s.Anchor))
		if not anchor or not anchor:IsA("Model") then
			warn("[EconomyServer] no " .. tostring(s.Anchor) .. " in the world: the " .. s.Id .. " rod stall is not built")
			continue
		end
		local base = anchor:GetPivot().Position + s.Offset
		local y = ground(base)
		if not y then warn("[EconomyServer] no ground under the " .. s.Id .. " rod stall") end
		local cf = CFrame.new(base.X, y or base.Y, base.Z) * CFrame.Angles(0, math.rad(s.Yaw), 0)
		local model, stands = Builder.Build(s, cf, Econ.RodsAt[s.Id])
		model.Parent = folder
		for id, pos in stands do Economy.RodStands[id] = pos end
	end
	folder.Parent = world
end

-- ================================================================ Studio test hooks (never on a live server)
-- ServerStorage.EconomyDebug:Invoke(player, action, a): runs on the game's own copies of the modules (an MCP require
-- would get separate ones). Actions: "State", "Coins" n (set), "XP" n (add), "Discover" place, "ToMerchant" (stand at
-- the counter), "ShinyOdds" n / "MutationLuck" n (the appraisal's Shiny chance / mutation luck until the server stops;
-- to see those reveals).
-- Quest test actions: ServerStorage.QuestDebug (QuestServer).
if RunService:IsStudio() then
	local dbg = Instance.new("BindableFunction")
	dbg.Name = "EconomyDebug"
	dbg.OnInvoke = function(p: Player, action: string, a: any, ...: any): any
		local prof = Data.Profile(p)
		if action == "State" then
			local s = Economy.State(p)
			s.Money, s.Level, s.Bag, s.Rods, s.Baits, s.Ready = Currency.Get(p), Economy.Level(p), prof and #prof.Bag or 0,
				prof and prof.Rods or {}, prof and prof.Baits or {}, Data.Ready(p)
			return s
		elseif action == "Coins" then
			return Currency.Set(p, a)
		elseif action == "XP" then
			Economy.AddXP(p, a, "Test")
			return prof and prof.XP
		elseif action == "Discover" then
			Economy.Discover(p, a)
			return prof and prof.Found
		elseif action == "ShinyOdds" and typeof(a) == "number" then
			Econ.Appraise.ShinyChance = math.clamp(a, 0, 1)
			return Econ.Appraise.ShinyChance
		elseif action == "MutationLuck" and typeof(a) == "number" then
			Econ.Appraise.MutationLuck = math.clamp(a, 0, 50)
			return Econ.Appraise.MutationLuck
		elseif action == "ToMerchant" then   -- a = which merchant (1 = the market)
			local char = p.Character
			local m = Economy.Merchants[tonumber(a) or 1]
			if char and m then
				local spot = m.Pos + m.Front * 4   -- in front of the counter
				char:PivotTo(CFrame.lookAt(spot + Vector3.new(0, 1, 0), Vector3.new(m.Pos.X, spot.Y + 1, m.Pos.Z)))
			end
			return m and m.Pos
		end
		return nil
	end
	dbg.Parent = ServerStorage
end
