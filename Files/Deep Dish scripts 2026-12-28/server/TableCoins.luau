--!strict
-- TableCoins (2026-12-13, the user: "when customers are done with their food they pay you with gold coins, sacks etc.
-- They leave the money at the table" and "a sign closed / open so you won't immediately get customers"). Server only;
-- CustomerServer calls it. The client side (drop / pickup FX, the sign's spin) is TableCoins.client.
--
-- COIN PILES: one Model "Coins<table>" in room.CustomerDishes per paid table (never in room.Customers: the clients take
-- everything there for a diner; never in room.Dishes: the pass). Attributes Amount, Bill, Tip, Payee (UserId, 0 = none),
-- Table, Kit, At (server time); Collected = true once claimed. Drawn from ReplicatedStorage.CoinKit[Kit] (a MeshPart)
-- or, with no kit, a stand-in from Parts. E "Collect" (prompt CollectCoins) pays the pile's payee only, in the room;
-- the collector gets CoinFrom (Vector3) / CoinFromAt (server time) first, so EconomyHUD flies the coins from the
-- pile. A pile is claimed once (claim()), then destroyed 0.6 s later (the client's pickup FX). A pile nobody takes
-- credits its payee after PileAutoSecs, when its room empties, when the payee leaves the game, and at shutdown.
-- The table stays taken (tbl.coins) until its last pile is gone.
-- (2026-12-14 balance, the user: bill to the cook, tip to the carrier) a table can hold one pile per payee (Split):
-- "Coins<n>" and "Coins<n>_2"... Only the payee collects (others are refused here and see no prompt, TableCoins.client):
-- before, anyone in the room could grab the cook's bill. A payee who is gone never passes it on: a leaving payee is
-- credited on the way out (BeforeSave), a pile whose payee is not in the server (0, or a failed save) is dropped on the
-- sweep, paid to nobody. The same rule at billing: a cook no longer in the server gets nothing (as payCook).
--
-- OPEN SIGN: Model "OpenSign" in the room model, beside the door inside: OpenSignBracket + OpenSignBoard from the kit
-- (a Board named "Board"), else Parts. The room's attribute Open (false at start, CustomerServer closes an emptied
-- room) is the truth; both SurfaceGuis' text follows it. E "RestaurantSign" toggles it for anyone in the room.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")

local Econ = require(RS:WaitForChild("EconomyConfig")) :: any
local Data = require(script.Parent:WaitForChild("FishingData")) :: any
local Story = require(script.Parent:WaitForChild("Story"))
local Economy = require(script.Parent:WaitForChild("Economy")) :: any
local Currency = require(script.Parent:WaitForChild("Currency")) :: any

local M = {}

local RUNNER_Y = 2.49            -- room-local top of the tables' cloth runner
local FIT = Vector2.new(1.9, 1.3) -- a pile fits the plate's spot (X across the diner, Z toward it)
local SHARED_FIT = Vector2.new(1.03, 0.83) -- leave space between payees and for the centre tray
local GOLD = Color3.fromRGB(236, 186, 64)
local GOLD_DARK = Color3.fromRGB(196, 146, 44)
local LEATHER = Color3.fromRGB(122, 84, 50)
local CHEST = Color3.fromRGB(96, 62, 36)
local IRON = Color3.fromRGB(52, 50, 48)
local BOARD = Color3.fromRGB(66, 44, 30)
local SIGN_FONT = Font.new("rbxasset://fonts/families/Merriweather.json", Enum.FontWeight.Bold)
local PARCHMENT = Color3.fromRGB(235, 220, 190)
local OPEN_TINT = Color3.fromRGB(150, 210, 120)
local CLOSED_TINT = Color3.fromRGB(225, 110, 90)

local function now(): number return workspace:GetServerTimeNow() end

function M.Fmt(n: number): string   -- 1234567 -> "1,234,567"
	local s = tostring(math.floor(n))
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (out:gsub("^,", ""))
end
assert(M.Fmt(1234567) == "1,234,567" and M.Fmt(999) == "999" and M.Fmt(1000) == "1,000", "TableCoins: Fmt")

-- ================================================================ the pile's look
local function part(m: Model, name: string, size: Vector3, cf: CFrame, col: Color3, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Name = name
	if shape then p.Shape = shape end
	p.Size, p.CFrame, p.Color, p.Material = size, cf, col, Enum.Material.SmoothPlastic
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch = true, false, false, false
	p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
	p.Parent = m
	return p
end

-- the stand-in piles (no CoinKit yet), bottom centre at 0: coin = { x, z, count } stacks of 0.3 coins; body = a
-- leather ball (pouch, sack) or a box (chest); foot = its footprint (fits FIT), h = its height
type Fallback = { stacks: { { number } }, ball: number?, box: Vector3?, foot: Vector2, h: number }
local FALLBACK: { [string]: Fallback } = {
	CoinStack = { stacks = { { 0, 0, 3 } }, foot = Vector2.new(0.3, 0.3), h = 0.12 },
	CoinPile = { stacks = { { -0.2, 0, 4 }, { 0.15, 0.1, 3 }, { 0.12, -0.18, 1 }, { -0.05, 0.22, 1 } }, foot = Vector2.new(0.7, 0.7), h = 0.16 },
	CoinPouch = { stacks = { { 0.32, 0.12, 2 }, { 0.3, -0.16, 1 } }, ball = 0.45, foot = Vector2.new(0.8, 0.5), h = 0.45 },
	CoinSack = { stacks = { { 0.5, 0.15, 3 }, { 0.45, -0.2, 2 }, { -0.5, 0.1, 1 } }, ball = 0.78, foot = Vector2.new(1.3, 0.8), h = 0.78 },
	CoinChest = { stacks = { { -0.25, 0, 2 }, { 0.05, 0.08, 2 }, { 0.28, -0.06, 2 } }, box = Vector3.new(0.9, 0.5, 0.6), foot = Vector2.new(0.9, 0.6), h = 0.58 },
}

-- builds the pile standing on `base` (bottom centre, yawed); returns the model, its main part and its height
local function build(kit: string, scale: number, base: CFrame, fit: Vector2): (Model, BasePart, number)
	local m = Instance.new("Model")
	local lib = RS:FindFirstChild("CoinKit")
	local src = lib and lib:FindFirstChild(kit)
	if src and src:IsA("BasePart") then
		local p = src:Clone()
		local size = src.Size * scale
		size *= math.min(1, fit.X / size.X, fit.Y / size.Z)
		p.Size = size
		p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch = true, false, false, false
		p.CFrame = base * CFrame.new(0, size.Y / 2, 0)
		p.Parent = m
		m.PrimaryPart = p
		return m, p, size.Y
	end
	local f = FALLBACK[kit] or FALLBACK.CoinPile
	local k = math.min(scale, fit.X / f.foot.X, fit.Y / f.foot.Y)
	local main: BasePart? = nil
	if f.ball then
		main = part(m, "Bag", Vector3.one * f.ball * k, base * CFrame.new(0, f.ball * k / 2, 0), LEATHER, Enum.PartType.Ball)
		part(m, "Tie", Vector3.new(0.1, 0.12, 0.12) * k * f.ball / 0.45, base * CFrame.new(0, f.ball * k, 0), GOLD_DARK)
	elseif f.box then
		local b = f.box * k
		main = part(m, "Chest", b, base * CFrame.new(0, b.Y / 2, 0), CHEST)
		part(m, "Band", Vector3.new(b.X + 0.02, 0.06 * k, b.Z + 0.02), base * CFrame.new(0, b.Y * 0.75, 0), GOLD_DARK)
	end
	local topY = f.box and f.box.Y * k or 0   -- a chest's coins heap on its open top
	for _, st in f.stacks do
		for i = 1, st[3] do
			local c = part(m, "Coin", Vector3.new(0.04 * k, 0.3 * k, 0.3 * k),
				base * CFrame.new(st[1] * k, topY + (i - 0.5) * 0.04 * k, st[2] * k) * CFrame.Angles(0, i * 0.7, math.pi / 2), GOLD, Enum.PartType.Cylinder)
			main = main or c
		end
	end
	m.PrimaryPart = main
	return m, main :: BasePart, f.h * k
end

-- ================================================================ piles: spawn, claim, credit
type Pile = { model: Model, room: Model, tbl: any, amount: number, payee: number, claimed: boolean, prompt: ProximityPrompt?, at: number }
local piles: { [Model]: Pile } = {}

local function alive(p: Player): BasePart?
	local ch = p.Character
	local hum = ch and ch:FindFirstChildOfClass("Humanoid")
	-- lihfolk-ignore: findfirstchild-chain (a `::` cast of a stored result, checked on the next line)
	local root = ch and ch:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hum or not root or hum.Health <= 0 then return nil end
	return root
end

-- the one way a pile pays: claimed once (the flag first, the prompt gone before any coin moves), then destroyed
local function claim(pl: Pile, to: Player?)
	if pl.claimed then return end
	pl.claimed = true
	local m = pl.model
	m:SetAttribute("Collected", true)
	local pp = pl.prompt
	pl.prompt = nil
	if pp then
		pp.Enabled = false
		pp:Destroy()
	end
	if to then
		if to:GetAttribute("Interior") == pl.room.Name then   -- (EconomyHUD flies the coins from the pile)
			to:SetAttribute("CoinFrom", m:GetPivot().Position)
			to:SetAttribute("CoinFromAt", now())
		end
		Economy.Earn(to, pl.amount, "Sale", "Table", Econ.Customers.PileCap)
		if m:GetAttribute("FirstService") then
			if Story.Advance(to, "Payment") then to:SetAttribute("FirstShiftPaid", pl.amount) end
		elseif not to:GetAttribute("StoryStep") and to:GetAttribute("Set_FirstShift") == true then
			Data.SetSetting(to, "FirstShift", false)
			to:SetAttribute("Set_FirstShift", false)
			to:SetAttribute("FirstShiftPaid", pl.amount)
		end
		-- straight into the save too: on the way out of the game Currency.Changed may come too late for FishingData
		local prof = Data.Profile(to)
		if prof then
			prof.Money = Currency.Get(to)
			Data.Touch(to)
		end
	end
	task.delay(0.6, function() if m.Parent then m:Destroy() end end)
end

-- who a pile nobody collected goes to: its payee, else nobody (dropped; 2026-12-14: no longer anyone in its room, the
-- same hole as a bystander's E). Only with a live FishingData entry (locked / failed sessions too: they earn like
-- everywhere else; a leaver's entry is gone)
local function creditee(pl: Pile): Player?
	local payee = pl.payee ~= 0 and Players:GetPlayerByUserId(pl.payee) or nil
	return (payee and payee.Parent and Data.Profile(payee) ~= nil) and payee or nil
end

local function autoCredit(pl: Pile)
	if not pl.claimed then claim(pl, creditee(pl)) end
end

-- a pile on a table. room = the room model, folder = room.CustomerDishes, tbl = CustomerServer's table (tbl.coins
-- reserves it until the pile is gone), base = the plate's spot (its X / Z and yaw; the height is the runner's, from
-- floorY = the room's origin Y). Returns the model (nil if the amount is under 1)
function M.Spawn(room: Model, folder: Instance, tbl: any, base: CFrame, floorY: number, amount: number, bill: number, tip: number, payee: number, slot: number?): Model?
	amount = math.min(math.floor(amount), Econ.Customers.PileCap)
	if amount < 1 then return nil end
	local kit, scale = Econ.PileFor(amount)
	-- Two courses can have four payees. Place the first pair diagonally across the table.
	if slot then
		local x = if slot == 1 or slot == 3 then -0.6 else 0.6
		local z = if slot == 1 or slot == 4 then -0.66 else 0.66
		base = tbl.spot.CFrame * CFrame.new(x, 0, z)
	end
	local at = CFrame.new(base.X, floorY + RUNNER_Y, base.Z) * base.Rotation
	local m, main, h = build(kit, scale, at, if slot then SHARED_FIT else FIT)
	-- keep it on the cloth: the plate's spot sits near the table's corner, so a big pile hung over the edge (2026-12-13
	-- capture). Table = its Spot_Table (2x2 at the centre); the visible top reaches ~0.2 past it
	local spot = tbl.spot
	if typeof(spot) == "Instance" and spot:IsA("BasePart") then
		local cf, size = m:GetBoundingBox()
		local r = spot.CFrame.Rotation:Inverse() * cf.Rotation
		local ex = (math.abs(r.XVector.X) * size.X + math.abs(r.YVector.X) * size.Y + math.abs(r.ZVector.X) * size.Z) / 2
		local ez = (math.abs(r.XVector.Z) * size.X + math.abs(r.YVector.Z) * size.Y + math.abs(r.ZVector.Z) * size.Z) / 2
		local l = spot.CFrame:PointToObjectSpace(cf.Position)
		local lx, lz = math.max(0, spot.Size.X / 2 + 0.2 - ex), math.max(0, spot.Size.Z / 2 + 0.2 - ez)
		local nx, nz = math.clamp(l.X, -lx, lx), math.clamp(l.Z, -lz, lz)
		-- ... but never into the condiment tray in the middle (~0.6 x 0.22): push back out along the cheaper axis, even if
		-- that hangs it a touch over the edge again (a sack in the salt shaker reads worse)
		local TX, TZ = 0.32, 0.15
		local needX, needZ = ex + TX - math.abs(nx), ez + TZ - math.abs(nz)
		if needX > 0 and needZ > 0 then
			if needZ <= needX then
				nz += needZ * (if l.Z < 0 then -1 else 1)
			else
				nx += needX * (if l.X < 0 then -1 else 1)
			end
		end
		local shift = spot.CFrame:VectorToWorldSpace(Vector3.new(nx - l.X, 0, nz - l.Z))
		m:PivotTo(m:GetPivot() + shift)
		at += shift
	end
	m.Name = "Coins" .. tostring(tbl.n)
	local k = 1
	while folder:FindFirstChild(m.Name) do   -- (2026-12-14) a second payee's pile on the same table
		k += 1
		m.Name = "Coins" .. tostring(tbl.n) .. "_" .. k
	end
	m.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	for k, v in { Amount = amount, Bill = math.floor(bill), Tip = math.floor(tip), Payee = payee, Table = tbl.n, Kit = kit, At = now() } do
		m:SetAttribute(k, v)
	end
	local att = Instance.new("Attachment")
	att.Name = "CollectAt"
	att.Parent = main   -- parent first: WorldPosition on a loose attachment lands off by the part's CFrame
	att.WorldPosition = at.Position + Vector3.new(0, h + 0.4, 0)
	local pp = Instance.new("ProximityPrompt")
	pp.Name = "CollectCoins"
	pp.ActionText, pp.ObjectText = "Collect", M.Fmt(amount) .. " coins"
	pp.KeyboardKeyCode, pp.HoldDuration, pp.RequiresLineOfSight = Enum.KeyCode.E, 0, false
	pp.MaxActivationDistance = 7
	pp.Parent = att
	local pl: Pile = { model = m, room = room, tbl = tbl, amount = amount, payee = payee, claimed = false, prompt = pp, at = now() }
	m.Destroying:Connect(function()
		piles[m] = nil
		if tbl.coins == m then   -- (2026-12-14) another payee's pile still on it keeps the table taken
			tbl.coins = nil
			for o, op in piles do if op.tbl == tbl then tbl.coins = o break end end
		end
	end)
	pp.Triggered:Connect(function(p: Player) M.Collect(m, p, false) end)
	m.Parent = folder   -- last: the client's drop FX reads the attributes on ChildAdded
	piles[m] = pl   -- (2026-12-14) registered only once parented: a throw above leaves no pile the sweep could pay a second time
	tbl.coins = m
	return m
end

-- E on a pile (the debug hook passes skipDistance; every other check stays): true if it paid `p`
function M.Collect(m: Model, p: Player, skipDistance: boolean?): boolean
	local pl = piles[m]
	if not pl or pl.claimed or m.Parent == nil then return false end
	if p.UserId ~= pl.payee then return false end   -- (2026-12-14) only its payee: the cook's bill, the carrier's tip
	if p:GetAttribute("Interior") ~= pl.room.Name then return false end
	local root = alive(p)
	if not root then return false end
	if not skipDistance and (root.Position - m:GetPivot().Position).Magnitude > 10 then return false end
	claim(pl, p)
	return true
end

-- every room tick (CustomerServer step): an emptied room's piles, and the ones left too long, go to their payee
function M.Sweep(room: Model, active: boolean)
	local t = now()
	for _, pl in piles do
		if pl.room == room and not pl.claimed and (not active or t - pl.at >= Econ.Customers.PileAutoSecs) then autoCredit(pl) end
	end
end

-- the piles of a room (debug): { table, amount, kit, collected, payee }
function M.List(room: Model): { any }
	local out = {}
	for m, pl in piles do
		if pl.room == room then
			table.insert(out, { table = pl.tbl.n, amount = pl.amount, kit = m:GetAttribute("Kit"), collected = pl.claimed, payee = pl.payee })
		end
	end
	return out
end

-- a pile on that table; payee (UserId) picks that payee's one (2026-12-14: a table can hold two)
function M.On(room: Model, tableN: number, payee: number?): Model?
	for m, pl in piles do
		if pl.room == room and pl.tbl.n == tableN and (payee == nil or pl.payee == payee) then return m end
	end
	return nil
end

-- (2026-12-14 balance) who a diner's money goes to: each dish's bill (Pay) to its cook (UserId; 0 = no Cook attribute,
-- a debug dish: the tip's payee), the tip to each carrier by dish price, else the host. present(UserId) = still in
-- the server; a gone cook's bill is dropped (payCook's rule), so is anything for UserId 0. One entry per payee, in
-- first-seen order: one pile when the cook carried it, two when not.
type Share = { payee: number, bill: number, tip: number }
function M.Split(bills: { { cook: number, pay: number, carrier: number?, price: number? } }, host: number, tip: number, present: (number) -> boolean): { Share }
	local out: { Share } = {}
	local function add(who: number, bill: number, t: number)
		if who == 0 or bill + t < 1 or not present(who) then return end
		for _, s in out do
			if s.payee == who then
				s.bill += bill
				s.tip += t
				return
			end
		end
		table.insert(out, { payee = who, bill = bill, tip = t })
	end
	local total, subtotal, paid = 0, 0, 0
	for _, b in bills do total += b.price or 1 end
	for _, b in bills do
		local carrier = b.carrier
		local who = if carrier and present(carrier) then carrier else host
		add(if b.cook ~= 0 then b.cook else who, b.pay, 0)
		-- Cumulative rounding preserves the exact capped tip, including odd coins.
		subtotal += b.price or 1
		local due = if total > 0 then math.round(tip * subtotal / total) else 0
		add(who, 0, due - paid)
		paid = due
	end
	return out
end
do   -- self-check (2026-12-14): same player = one pile, cook + carrier = two, a gone cook is dropped, two cooks split
	local here = function(u: number): boolean return u ~= 9 end
	local s = M.Split({ { cook = 1, pay = 100 } }, 1, 20, here)
	assert(#s == 1 and s[1].payee == 1 and s[1].bill == 100 and s[1].tip == 20, "TableCoins: Split same payee")
	s = M.Split({ { cook = 1, pay = 100 } }, 2, 20, here)
	assert(#s == 2 and s[1].payee == 1 and s[1].bill == 100 and s[1].tip == 0 and s[2].payee == 2 and s[2].tip == 20, "TableCoins: Split cook + carrier")
	s = M.Split({ { cook = 9, pay = 100 } }, 2, 20, here)
	assert(#s == 1 and s[1].payee == 2 and s[1].bill == 0, "TableCoins: Split gone cook")
	s = M.Split({ { cook = 1, pay = 100 }, { cook = 3, pay = 50 }, { cook = 0, pay = 5 } }, 2, 0, here)
	assert(#s == 3 and s[2].payee == 3 and s[3].payee == 2 and s[3].bill == 5, "TableCoins: Split two cooks + a debug dish")
	s = M.Split({ { cook = 1, pay = 70, carrier = 2, price = 30 }, { cook = 1, pay = 80, carrier = 3, price = 70 } }, 1, 21, here)
	assert(#s == 3 and s[1].bill == 150 and s[2].tip == 6 and s[3].tip == 15, "TableCoins: two servers share one tip")
	s = M.Split({ { cook = 1, pay = 70, carrier = 9, price = 30 } }, 1, 11, here)
	assert(#s == 1 and s[1].bill == 70 and s[1].tip == 11, "TableCoins: absent carrier falls back to host")
end

-- a leaving payee (p, entry still live) or shutdown (nil): run by FishingData right before its final save, so the coins
-- are in the profile it writes (its own PlayerRemoving / BindToClose would otherwise race handlers bound here)
table.insert(Data.BeforeSave, function(p: Player?)
	for _, pl in table.clone(piles) do
		if pl.claimed then continue end
		if not p then
			autoCredit(pl)
		elseif pl.payee == p.UserId then
			claim(pl, if Data.Profile(p) ~= nil then p else nil)   -- (p itself: deferred signals may have unparented it)
		end
	end
end)

-- ================================================================ the OPEN / CLOSED sign
local debounce: { [Model]: number } = {}

local function label(board: BasePart, name: string, face: Enum.NormalId): TextLabel
	local g = Instance.new("SurfaceGui")
	g.Name, g.Face = name, face
	g.SizingMode, g.PixelsPerStud = Enum.SurfaceGuiSizingMode.PixelsPerStud, 120
	g.LightInfluence = 0.6
	local t = Instance.new("TextLabel")
	t.Name = "Text"
	t.BackgroundTransparency, t.Size = 1, UDim2.fromScale(1, 1)
	t.FontFace, t.TextScaled = SIGN_FONT, true
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft, pad.PaddingRight = UDim.new(0.08, 0), UDim.new(0.08, 0)
	pad.PaddingTop, pad.PaddingBottom = UDim.new(0.14, 0), UDim.new(0.14, 0)
	pad.Parent = t
	local edge = Instance.new("UIStroke")   -- a thin parchment frame round the word
	edge.Color, edge.Thickness, edge.Transparency = PARCHMENT, 3, 0.35
	edge.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	edge.Parent = t
	t.Parent = g
	g.Parent = board
	return t
end

-- builds the room's sign beside the door (Exit spot), on the room side; floorY = the room's floor (origin Y)
function M.Sign(room: Model, exit: BasePart, floorY: number)
	local old = room:FindFirstChild("OpenSign")
	if old then old:Destroy() end   -- (saved into the place by a test: stale)
	local look = exit.CFrame.LookVector
	local into = Vector3.new(-look.X, 0, -look.Z).Unit
	local side = into:Cross(Vector3.yAxis).Unit
	local wall = exit.Position + side * 2.6 + into * 0.15
	local centre = Vector3.new(wall.X, floorY + 4.6, wall.Z)
	local cf = CFrame.lookAt(centre, centre + into)   -- Front (-Z) faces into the room
	local m = Instance.new("Model")
	m.Name = "OpenSign"
	local lib = RS:FindFirstChild("CoinKit")
	local kb = lib and lib:FindFirstChild("OpenSignBoard")
	local kr = lib and lib:FindFirstChild("OpenSignBracket")
	local board: BasePart
	if kb and kb:IsA("BasePart") and kr and kr:IsA("BasePart") then
		board = kb:Clone()
		local bracket = kr:Clone()
		bracket.Name = "Bracket"
		-- coin_kit.json board_offset: board = bracket * (0, -0.6115, -0.055) -> the chains meet the board's rings and the
		-- bracket's back plate lands flat on the wall (the board hangs 0.15 off it)
		bracket.CFrame = cf * CFrame.new(0, 0.6115, 0.055)
		bracket.Anchored, bracket.CanCollide, bracket.CanQuery, bracket.CanTouch = true, false, false, false
		bracket.Parent = m
	else
		board = part(m, "Board", Vector3.new(1.5, 0.75, 0.08), cf, BOARD)
		board.MaterialVariant = "MatteWood"   -- (MatteWood.server: plain SmoothPlastic wood reads polished)
		part(m, "Arm", Vector3.new(1.7, 0.07, 0.07), cf * CFrame.new(0, 0.6, 0), IRON)
		for _, x in { -0.55, 0.55 } do part(m, "Hanger", Vector3.new(0.04, 0.2, 0.04), cf * CFrame.new(x, 0.47, 0), IRON) end
	end
	board.Name = "Board"
	board.CFrame = cf
	board.Anchored, board.CanCollide, board.CanQuery, board.CanTouch = true, false, false, false
	board.Parent = m
	m.PrimaryPart = board
	local front = label(board, "Front", Enum.NormalId.Front)
	local back = label(board, "Back", Enum.NormalId.Back)
	local att = Instance.new("Attachment")
	att.Name = "SignAt"
	att.Parent = board
	att.Position = Vector3.new(0, 0, -0.2)   -- (in front of the room face)
	local pp = Instance.new("ProximityPrompt")
	pp.Name = "RestaurantSign"
	pp.KeyboardKeyCode, pp.HoldDuration, pp.RequiresLineOfSight = Enum.KeyCode.E, 0, false
	pp.MaxActivationDistance = 8
	pp.Parent = att
	local function show()
		local open = room:GetAttribute("Open") == true
		front.Text, front.TextColor3 = open and "OPEN" or "CLOSED", open and OPEN_TINT or CLOSED_TINT
		back.Text, back.TextColor3 = front.Text, front.TextColor3   -- same word both sides: the client spins it 360, so mid-spin never shows the old state
		pp.ActionText = open and "Close restaurant" or "Open restaurant"
	end
	if room:GetAttribute("Open") == nil then room:SetAttribute("Open", false) end
	show()
	room:GetAttributeChangedSignal("Open"):Connect(show)
	pp.Triggered:Connect(function(p: Player)
		if p:GetAttribute("Interior") ~= room.Name then return end
		local root = alive(p)
		if not root or (root.Position - board.Position).Magnitude > 12 then return end
		local t = os.clock()
		if t - (debounce[room] or 0) < 0.5 then return end
		debounce[room] = t
		room:SetAttribute("Open", room:GetAttribute("Open") ~= true)
	end)
	m.Parent = room
end

return M
