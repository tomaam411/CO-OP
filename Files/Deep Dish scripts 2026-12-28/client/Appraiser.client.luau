--!strict
-- Appraiser (2026-12-10, the user: an appraisal like Fisch's; vault "Fish Appraisal"). Orrin's window at the fish market,
-- opened by his "Appraise a fish." reply (Dialogue.client -> SetOpen with his prompt, prompt attribute Window).
-- (2026-12-11: NOT opened any more. The user wanted the fish in hand appraised at once in the talk, then "Again?", so
-- Dialogue.client's AppraiseHeld does it and Orrin has no window reply. Kept for its reveal show, in case it comes back.)
-- House style (UI.Window): the bag's fish on the left with their real models (FishBag stays as it is: the pick is made
-- here), the picked fish on a stage on the right with its weight, size, mutation and value, and the button with the fee.
-- The server decides everything (Economy "Appraise", shared/Appraisal): this sends ("Appraise", FishId, confirmed) and
-- only animates the result that comes back. A fish whose mutation would be rolled again asks for a second click.
-- The reveal: the fish rocks on the scale while the numbers spin (at least WEIGH s), then a short flash, the new fish,
-- the weight and value tick to their new numbers, and the result is written under it with its jingle.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local UI = require(RS:WaitForChild("UITheme")) :: any
local Econ = require(RS:WaitForChild("EconomyConfig")) :: any
local F = require(RS:WaitForChild("FishingConfig")) :: any
local Rarity = require(RS:WaitForChild("Rarity")) :: any
local Mutations = require(RS:WaitForChild("Mutations")) :: any
local FishSizes = require(RS:WaitForChild("FishSizes")) :: any
local FishBuilder = require(RS:WaitForChild("FishBuilder")) :: any
local MutationLook = require(RS:WaitForChild("MutationLook")) :: any
local Appraisal = require(RS:WaitForChild("Appraisal")) :: any
local CatchFX = require(RS:WaitForChild("CatchFX")) :: any
local Sfx = require(RS:WaitForChild("Sfx")) :: any
local request = RS:WaitForChild(Econ.Remote) :: RemoteFunction

local player = Players.LocalPlayer
local C, new = UI.Color, UI.New
local W, H, PHONE = UI.MenuSize(1100, 620)
local LIST_W = PHONE and math.floor((W - 24) * 0.4) or 380
local WEIGH = 1.3   -- seconds the fish rocks on the scale before the result shows (the server answers sooner)
local GOOD, BAD = C.leaf, Color3.fromRGB(232, 131, 106)   -- (buoy, lighter: as text on the dark board it was hard to read)
local SHINE = Color3.fromRGB(255, 240, 196)
local A = Econ.Appraise
local MUT_JINGLE = { Uncommon = "Uncommon", Rare = "Rare", VeryRare = "Legendary", Ultra = "Mythical" }

local function fmt(n: number): string
	local s = tostring(math.floor(n + 0.5))
	return (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end
local function money(): number
	local n = player:GetAttribute("Money")
	return typeof(n) == "number" and n or 0
end
local function sentence(s: string): string return s:sub(1, 1):upper() .. s:sub(2):lower() end   -- (the configs label in capitals)
local function bandOf(id: string?): any
	for _, b in A.Sizes do if b.Id == id then return b end end
	return nil
end

-- ================================================================ layout
local gui = new("ScreenGui", player:WaitForChild("PlayerGui"), { Name = "Appraiser", ResetOnSpawn = false, DisplayOrder = 7,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
local win = UI.Window(gui, W, H, "Orrin's appraisal desk", "", "Appraisal")
win.Sub.Visible = false
local purseRow = new("Frame", win.Root, { Name = "Purse", BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -62, 0, PHONE and 10 or 18),
	Size = UDim2.fromOffset(300, 24) })
new("UIListLayout", purseRow, { FillDirection = Enum.FillDirection.Horizontal, HorizontalAlignment = Enum.HorizontalAlignment.Right,
	VerticalAlignment = Enum.VerticalAlignment.Center, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder })
local coin = new("Frame", purseRow, { Name = "Coin", BackgroundColor3 = C.lampLip, Size = UDim2.fromOffset(16, 16), LayoutOrder = 1 })
new("UICorner", coin, { CornerRadius = UDim.new(1, 0) })
new("UICorner", new("Frame", coin, { BackgroundColor3 = C.lamp, Position = UDim2.fromOffset(2, 2), Size = UDim2.fromOffset(12, 12) }), { CornerRadius = UDim.new(1, 0) })
local purse = UI.Label(purseRow, "", 20, C.lamp, UI.Font.Label, { AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.new(0, 0, 1, 0), LayoutOrder = 2 })

-- the bag, left
local listHolder = new("Frame", win.Body, { BackgroundTransparency = 1, Size = UDim2.new(0, LIST_W, 1, 0) })
local list = UI.DarkList(listHolder)
;(list:FindFirstChildOfClass("UIListLayout") :: UIListLayout).Padding = UDim.new(0, 2)
new("UIPadding", list, { PaddingTop = UDim.new(0, 6), PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 10), PaddingBottom = UDim.new(0, 6) })

-- the stage and the numbers, right
local GAP = PHONE and 12 or 18
local PW = W - (PHONE and 24 or 32) - LIST_W - GAP
local panel = new("Frame", win.Body, { BackgroundTransparency = 1, Position = UDim2.fromOffset(LIST_W + GAP, 0), Size = UDim2.new(1, -(LIST_W + GAP), 1, 0) })
local SH = PHONE and math.floor(H * 0.36) or 260
local stage = new("Frame", panel, { Name = "Stage", BackgroundColor3 = C.well, Size = UDim2.new(1, 0, 0, SH), ClipsDescendants = true })
new("UICorner", stage, { CornerRadius = UDim.new(0, 6) })
local vp = new("ViewportFrame", stage, { Name = "Fish", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = 2,
	Ambient = Color3.fromRGB(176, 168, 156), LightColor = Color3.fromRGB(255, 240, 214), LightDirection = Vector3.new(-0.5, -0.8, -0.35) })
local cam = Instance.new("Camera")
cam.FieldOfView = 22
cam.Parent = vp
vp.CurrentCamera = cam
local flash = new("Frame", stage, { BackgroundColor3 = Color3.new(1, 1, 1), BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = 5 })
new("UICorner", flash, { CornerRadius = UDim.new(0, 6) })
local banner = UI.Label(stage, "", PHONE and 22 or 28, C.cream, UI.Font.Title, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.86),
	Size = UDim2.new(1, 0, 0, 46), TextXAlignment = Enum.TextXAlignment.Center, ZIndex = 6 })
local scaleBar = new("Frame", stage, { BackgroundColor3 = C.cream, AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 0, 1, 0),
	Size = UDim2.new(0, 0, 0, 3), ZIndex = 6 })
local empty = UI.Label(stage, "Pick a fish.", 17, C.mute, UI.Font.Body, { Size = UDim2.fromScale(1, 1), TextXAlignment = Enum.TextXAlignment.Center, ZIndex = 3 })

local y = SH + 10
local nameL = UI.Label(panel, "", PHONE and 20 or 24, C.cream, UI.Font.Title, { Position = UDim2.fromOffset(0, y), Size = UDim2.new(1, 0, 0, 30),
	TextTruncate = Enum.TextTruncate.AtEnd })
y += PHONE and 30 or 36
local grid = new("Frame", panel, { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, y), Size = UDim2.new(1, 0, 0, 54) })
new("UIGridLayout", grid, { CellSize = UDim2.fromOffset(math.floor((PW - 32) / 2), 24), CellPadding = UDim2.fromOffset(32, 6), SortOrder = Enum.SortOrder.LayoutOrder })
local function cell(key: string, order: number): TextLabel
	local f = new("Frame", grid, { BackgroundTransparency = 1, LayoutOrder = order })
	UI.Label(f, key, 16, C.soft, UI.Font.Body, { Size = UDim2.fromScale(1, 1) })
	return UI.Label(f, "", 18, C.cream, UI.Font.Label, { Position = UDim2.fromOffset(76, 0), Size = UDim2.new(1, -76, 1, 0), TextXAlignment = Enum.TextXAlignment.Right,
		TextTruncate = Enum.TextTruncate.AtEnd })
end
local cWeight, cSize, cMut, cValue = cell("Weight", 1), cell("Size", 2), cell("Mutation", 3), cell("Value", 4)
y += 64
local BH = PHONE and 44 or 40
local infoL = UI.Label(panel, "", 16, C.soft, UI.Font.Body, { Position = UDim2.fromOffset(0, y), Size = UDim2.new(1, 0, 0, 20), TextTruncate = Enum.TextTruncate.AtEnd })
local statusL = UI.Label(panel, "", 16, C.mute, UI.Font.Body, { AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1),
	Size = UDim2.new(1, -(PHONE and 220 or 290), 0, BH), TextWrapped = true })
local go = UI.DarkButton(panel, "Appraise", true)
go.Name, go.AnchorPoint, go.Position, go.Size = "Appraise", Vector2.new(1, 1), UDim2.fromScale(1, 1), UDim2.fromOffset(PHONE and 210 or 280, BH)

-- ================================================================ state
type Fish = { id: string, rec: { [string]: any }, value: number, price: number, rarity: string, held: boolean }
local fishes: { Fish } = {}
local sel: string? = nil
local busy = false
local confirmUntil = 0
local prompt: ProximityPrompt? = nil
local rows: { [string]: TextButton } = {}

local function bag(): { Fish }
	local out = {}
	local hand = player.Character and player.Character:FindFirstChildOfClass("Tool")
	for _, holder in { player:FindFirstChildOfClass("Backpack"), player.Character } do
		for _, t in holder and holder:GetChildren() or {} do
			local rec = Appraisal.RecOf(t)
			if rec then
				table.insert(out, { id = rec.Id, rec = rec, value = Econ.Value(rec), price = Appraisal.Price(rec),
					rarity = tostring(t:GetAttribute("Rarity") or "Common"), held = t == hand })
			end
		end
	end
	table.sort(out, function(a, b) return a.value > b.value or (a.value == b.value and a.id < b.id) end)
	return out
end
local function current(): Fish?
	for _, f in fishes do if f.id == sel then return f end end
	return nil
end

local function fishName(rec: any): string
	local words = Appraisal.Name(rec)
	return (words ~= "" and (words .. " ") or "") .. F.DisplayName(rec.Sp)
end
-- the picked fish's name, size and mutation
local function describe(rec: any)
	nameL.Text = fishName(rec)
	local cls = FishSizes.Classes[FishSizes.Norm(rec.Sz)]
	cSize.Text, cSize.TextColor3 = cls and sentence(cls.Label) or "Normal", cls and cls.Color or C.cream
	local mu = rec.Va ~= "Shiny" and Mutations.Get(rec.Va)
	local words = Appraisal.Name(rec)
	cMut.Text = words ~= "" and words or "None"
	cMut.TextColor3 = Appraisal.IsShiny(rec) and SHINE or (mu and Mutations.Tiers[mu.Tier].Color or C.mute)
end

-- ================================================================ the fish on the stage
local stageModel: Model? = nil
local frameC, frameDist, swayT0 = Vector3.zero, 10, os.clock()
local weighing = false
local function showFish(rec: any?)
	if stageModel then stageModel:Destroy() stageModel = nil end
	empty.Visible = rec == nil
	if not rec then return end
	local m = FishBuilder.Get(rec.Sp)
	if not m then return end
	for _, d in m:GetDescendants() do
		if d:IsA("Light") or d:IsA("ParticleEmitter") or d:IsA("Beam") or d:IsA("Trail") then d:Destroy() end
	end
	m:PivotTo(CFrame.identity)
	local _, size1 = m:GetBoundingBox()
	local sc = tonumber(rec.Sc) or 1
	pcall(function() m:ScaleTo(sc) end)
	m:PivotTo(CFrame.identity)
	local cf, size = m:GetBoundingBox()
	MutationLook.Apply(m, rec.Va, math.max(size.X, size.Y, size.Z), true, false, rec.Sh == true)
	-- framed for the weight it was caught at, with room to grow: a fish appraised bigger fills more of the stage
	local kg, kg0 = tonumber(rec.Kg) or 1, tonumber(rec.Kg0) or tonumber(rec.Kg) or 1
	local s0 = sc * (kg0 / math.max(kg, 1e-6)) ^ (1 / 3)
	local len = math.max(size1.Z, size1.X * 0.6, size1.Y * 1.2) * s0 * 1.75
	local aspect = math.max(stage.AbsoluteSize.X, 1) / math.max(stage.AbsoluteSize.Y, 1)
	local tanV = math.tan(math.rad(cam.FieldOfView / 2))
	frameDist = math.max(len / 2 / (tanV * aspect), size.Y * 0.9 / tanV, 0.5)
	frameC = cf.Position + Vector3.new(0, size.Y * 0.08, 0)
	cam.CFrame = CFrame.lookAt(frameC + Vector3.new(1, 0.22, 0).Unit * frameDist, frameC)
	m.Parent = vp
	stageModel = m
	swayT0 = os.clock()
end

-- ================================================================ the panel for the picked fish
local function setGo(text: string, look: string)   -- look: go, off, warn (armed: press again to confirm)
	go.Text = text
	go.Active = look ~= "off"
	go:SetAttribute("Off", look == "off")
	go:SetAttribute("Selected", look == "warn")
end
local function renderPanel(keepStage: boolean?)
	local f = current()
	purse.Text = fmt(money())
	grid.Visible = f ~= nil
	if not f then
		nameL.Text, infoL.Text = "", ""
		if not keepStage then showFish(nil) end
		setGo("Appraise", "off")
		return
	end
	local rec = f.rec
	describe(rec)
	cWeight.Text, cValue.Text = FishSizes.FormatKg(rec.Kg), fmt(f.value)
	local mu = rec.Va ~= "Shiny" and Mutations.Get(rec.Va)
	local times = tonumber(rec.Ap) or 0
	if mu then
		infoL.Text, infoL.TextColor3 = mu.Name .. " will most likely be lost.", BAD
	elseif times > 0 then
		infoL.Text, infoL.TextColor3 = string.format("Caught at %s, appraised %s", FishSizes.FormatKg(tonumber(rec.Kg0) or rec.Kg), times == 1 and "once" or times .. " times"), C.soft
	else
		infoL.Text, infoL.TextColor3 = "Rolls a new weight, and maybe a mutation.", C.mute
	end
	if not keepStage then showFish(rec) end
	if busy then
		setGo("Weighing", "off")
	elseif money() < f.price then
		setGo(string.format("Needs %s coins", fmt(f.price)), "off")
	elseif mu and os.clock() < confirmUntil then
		setGo(string.format("Lose %s for %s?", mu.Name, fmt(f.price)), "warn")
	else
		setGo("Appraise for " .. fmt(f.price), "go")
	end
end

-- the small models on the rows: built one a frame, only for rows on screen or near it
local PIC = Vector2.new(52, 42)
local unbuilt: { { tile: Frame, rec: any } } = {}
local function stepPics()
	local top, h = list.AbsolutePosition.Y, list.AbsoluteSize.Y
	for i, u in unbuilt do
		local y = u.tile.AbsolutePosition.Y - top
		if y > -h and y < 2 * h then
			table.remove(unbuilt, i)
			local m = FishBuilder.Get(u.rec.Sp)
			if not m then return end
			m:PivotTo(CFrame.identity)
			local _, size = m:GetBoundingBox()
			MutationLook.Apply(m, u.rec.Va, math.max(size.X, size.Y, size.Z), true, false, u.rec.Sh == true)
			UI.Picture(u.tile, m, "fish", { Size = UDim2.fromOffset(PIC.X, PIC.Y) })
			return
		end
	end
end

local function renderList()
	fishes = bag()
	for _, c in list:GetChildren() do if c:IsA("GuiObject") then c:Destroy() end end
	rows = {}
	if sel and not current() then sel = nil end
	if not sel and fishes[1] then sel = fishes[1].id end
	unbuilt = {}
	for i, f in fishes do
		local b = UI.DarkRow(list, "", i)
		b.Size = UDim2.new(1, 0, 0, 52)
		new("UICorner", b, { CornerRadius = UDim.new(0, 4) })
		local tile = new("Frame", b, { Name = "Pic", BackgroundColor3 = C.well, AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, -4, 0.5, 0), Size = UDim2.fromOffset(PIC.X, PIC.Y) })
		new("UICorner", tile, { CornerRadius = UDim.new(0, 3) })
		table.insert(unbuilt, { tile = tile, rec = f.rec })
		local x = PIC.X + 8
		local cut = Enum.TextTruncate.AtEnd
		local name = UI.Label(b, fishName(f.rec), 18, C.cream, UI.Font.Body, { Position = UDim2.fromOffset(x, 4), Size = UDim2.new(1, -(x + 80), 0, 22), TextTruncate = cut })
		local kg = UI.Label(b, FishSizes.FormatKg(f.rec.Kg) .. (f.held and ", in hand" or ""), 15, C.soft, UI.Font.Body, { Position = UDim2.fromOffset(x, 26), Size = UDim2.new(1, -(x + 80), 0, 18), TextTruncate = cut })
		local value = UI.Label(b, fmt(f.value), 17, C.lamp, UI.Font.Label, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -4, 0, 0), Size = UDim2.new(0, 72, 1, 0),
			TextXAlignment = Enum.TextXAlignment.Right })
		local function paint()   -- ink on the cream of the picked row
			local on = b:GetAttribute("Selected") == true
			name.TextColor3 = on and C.ink or Rarity.Get(f.rarity).Color
			kg.TextColor3, value.TextColor3 = on and C.inkSoft or C.soft, on and C.ink or C.lamp
		end
		b.BackgroundTransparency = f.id == sel and 0 or 1   -- (a new row: no fade in)
		UI.SelectRow(b, f.id == sel)
		paint()
		b:GetAttributeChangedSignal("Selected"):Connect(paint)
		UI.Hover(b)
		b.Activated:Connect(function()
			if busy or sel == f.id then return end
			sel = f.id
			confirmUntil = 0
			statusL.Text = ""
			for id, row in rows do UI.SelectRow(row, id == sel) end
			renderPanel()
		end)
		rows[f.id] = b
	end
	if #fishes == 0 then
		UI.Label(list, "Your bag is empty.", 17, C.mute, UI.Font.Body, { Size = UDim2.new(1, 0, 0, 44), TextXAlignment = Enum.TextXAlignment.Center })
	end
end

local function render(keepStage: boolean?)
	local was = sel
	renderList()
	renderPanel(keepStage and was == sel)
end

-- ================================================================ the reveal
local function pop(text: string, col: Color3)
	banner.Text, banner.TextColor3, banner.TextTransparency = text, col, 0
	task.delay(2.2, function()
		if banner.Text == text then TweenService:Create(banner, TweenInfo.new(0.5), { TextTransparency = 1 }):Play() end
	end)
end
local function tick(cellV: TextLabel, from: number, to: number, show: (number) -> string, col: Color3?)
	local nv = Instance.new("NumberValue")
	nv.Value = from
	nv.Changed:Connect(function(v) cellV.Text = show(v) end)
	TweenService:Create(nv, TweenInfo.new(0.7, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), { Value = to }):Play()
	task.delay(0.8, function() nv:Destroy() cellV.Text = show(to) end)
	if col then
		cellV.TextColor3 = col
		task.delay(1.6, function() TweenService:Create(cellV, TweenInfo.new(0.6), { TextColor3 = C.cream }):Play() end)
	end
end

local function appraise()
	local f = current()
	if busy or not f then return end
	local mu = f.rec.Va ~= "Shiny" and Mutations.Get(f.rec.Va)
	if money() < f.price then return end
	if mu and os.clock() >= confirmUntil then   -- first click on a mutated fish: ask
		confirmUntil = os.clock() + 4
		Sfx.Play("UiTab")
		renderPanel(true)
		task.delay(4.05, function() if not busy then renderPanel(true) end end)
		return
	end
	confirmUntil = 0
	busy = true
	weighing = true
	statusL.Text = ""
	renderPanel(true)
	Sfx.Play("Clack", nil, 0.6, 0.8)
	scaleBar.Size = UDim2.new(0, 0, 0, 3)
	TweenService:Create(scaleBar, TweenInfo.new(WEIGH, Enum.EasingStyle.Linear), { Size = UDim2.new(1, 0, 0, 3) }):Play()
	local t0 = os.clock()
	local id = f.id
	-- the numbers spin while it weighs
	local spinning = true
	task.spawn(function()
		while spinning do
			cWeight.Text = FishSizes.FormatKg((tonumber(f.rec.Kg0) or f.rec.Kg) * (0.4 + math.random() * 2))
			task.wait(0.05)
		end
	end)
	local ok, res, msg, out = pcall(function() return request:InvokeServer("Appraise", id, mu ~= nil) end)
	task.wait(math.max(0, WEIGH - (os.clock() - t0)))
	spinning = false
	weighing = false
	scaleBar.Size = UDim2.new(0, 0, 0, 3)
	if not ok or not res or typeof(out) ~= "table" then
		busy = false
		statusL.Text = ok and tostring(msg or "Orrin can't do that right now") or "Something went wrong"
		statusL.TextColor3 = BAD
		Sfx.Play("Snag", nil, 0.5)
		render()
		return
	end
	-- the result
	local before, after = out.Before, out.After
	flash.BackgroundTransparency = 0.5
	TweenService:Create(flash, TweenInfo.new(0.55, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { BackgroundTransparency = 1 }):Play()
	local rec2 = { Sp = after.Sp, Kg = after.Kg, Kg0 = after.Kg0, Sc = after.Sc, Va = after.Va, Sh = after.Sh or nil, Sz = after.Sz, Ap = after.Ap }
	showFish(rec2)
	describe(rec2)
	tick(cWeight, before.Kg, after.Kg, function(v) return FishSizes.FormatKg(v) end, after.Kg > before.Kg * 1.001 and GOOD or (after.Kg < before.Kg * 0.999 and BAD or nil))
	tick(cValue, before.Value, after.Value, fmt, after.Value > before.Value and GOOD or (after.Value < before.Value and BAD or nil))
	local mu2 = after.Va ~= "Shiny" and Mutations.Get(after.Va)
	local band = bandOf(out.Band)
	local mod = out.Mod or 1
	if out.NewShiny then
		pop("Shiny", SHINE)
		CatchFX.Jingle("Legendary")
		Sfx.Play("Discover")
		task.delay(0.35, function() Sfx.Play("Milestone", nil, 0.7) end)
		statusL.Text, statusL.TextColor3 = "Shiny for good", SHINE
	elseif mu2 then
		local col = Mutations.Tiers[mu2.Tier].Color
		pop(mu2.Name, col)
		CatchFX.Jingle(MUT_JINGLE[mu2.Tier] or "Rare")
		statusL.Text, statusL.TextColor3 = string.format("%s, 1 in %s", mu2.Name, fmt(1 / (A.MutationLuck / mu2.N))), col
	else
		if band and (band.Id == "Giant" or band.Id == "Titan") then
			Sfx.Play("Record")
		else
			Sfx.Play(mod >= 1 and "Rise" or "Clack", nil, 0.7)
		end
		pop(band and string.format("%s, x%.2f", sentence(band.Label), mod) or "", mod > 1.15 and GOOD or (mod < 0.85 and BAD or C.cream))
		local lost = before.Va and before.Va ~= "Shiny" and (Mutations.Get(before.Va) or { Name = before.Va }).Name
		statusL.Text, statusL.TextColor3 = lost and lost .. " was lost" or "", C.soft
	end
	Sfx.Play("Coin", nil, 0.6)
	task.wait(0.9)
	local t1 = os.clock()   -- the rebuilt Tool (its Appraised count is the new one) before the list is read again
	while os.clock() - t1 < 3 do
		local found = false
		for _, holder in { player:FindFirstChildOfClass("Backpack"), player.Character } do
			for _, t in holder and holder:GetChildren() or {} do
				if t:IsA("Tool") and t:GetAttribute("FishId") == out.Id and t:GetAttribute("Appraised") == after.Ap then found = true end
			end
		end
		if found then break end
		task.wait(0.1)
	end
	busy = false
	render(true)
end
go.Activated:Connect(appraise)

-- every frame: the fish sways on the stage (rocks on the scale while weighing)
RunService.RenderStepped:Connect(function()
	if not win.IsOpen() then return end
	stepPics()
	local now = os.clock()
	local m = stageModel
	if m and m.Parent then
		local t = now - swayT0
		local ang = math.sin(t * 0.7) * 0.35
		local lift, rock = 0, 0
		if weighing then
			lift = math.abs(math.sin(t * 7)) * frameDist * 0.012
			rock = math.sin(t * 13) * 0.06
		end
		m:PivotTo(CFrame.new(frameC + Vector3.new(0, lift, 0)) * CFrame.Angles(rock, ang, 0) * CFrame.new(-frameC))
	end
end)

-- ================================================================ open / close
local function setOpen(v: boolean, which: ProximityPrompt?)
	if v then prompt = which or prompt end
	if v and prompt then
		local title = prompt:GetAttribute("Title")
		win.Title.Text = sentence(typeof(title) == "string" and title or "Orrin's appraisal desk")
	end
	if v == win.IsOpen() then return end
	if v then UI.CloseOthers("Appraiser") end
	win.SetOpen(v)
	if v then
		statusL.Text = ""
		confirmUntil = 0
		task.defer(render)   -- (after the window has its size: the stage frames the fish from it)
	else
		showFish(nil)
	end
end
-- SetOpen(open, prompt?, fishId?, go?): the talk (Dialogue.client) opens it on the fish in hand, and with go = true
-- ("Can you appraise this fish?", already confirmed there) the weighing starts at once
new("BindableEvent", gui, { Name = "SetOpen" }).Event:Connect(function(v: any, p: any, fishId: any, go: any)
	if v == true and typeof(fishId) == "string" and not busy then sel = fishId end
	setOpen(v == true, typeof(p) == "Instance" and p:IsA("ProximityPrompt") and p or nil)
	if v == true and go == true and typeof(fishId) == "string" then
		task.defer(function()   -- (after the open's own render)
			render()
			local f = current()
			if f and f.id == fishId and win.IsOpen() then
				confirmUntil = os.clock() + 4   -- (the talk asked about a mutation already)
				appraise()
			end
		end)
	end
end)

-- the bag changes (a fish caught, sold, dropped, an appraised one rebuilt): the list follows
local pending = false
local function changed()
	if pending or not win.IsOpen() then return end
	pending = true
	task.delay(0.15, function()
		pending = false
		if win.IsOpen() and not busy then render(true) end
	end)
end
local function watch(holder: Instance?)
	if not holder then return end
	holder.ChildAdded:Connect(changed)
	holder.ChildRemoved:Connect(changed)
end
watch(player:WaitForChild("Backpack"))
player.ChildAdded:Connect(function(c) if c:IsA("Backpack") then watch(c) end end)
if player.Character then watch(player.Character) end
player.CharacterAdded:Connect(watch)
player:GetAttributeChangedSignal("Money"):Connect(function() if win.IsOpen() and not busy then renderPanel(true) end end)

task.spawn(function()   -- walking off closes the window (the server refuses an appraisal from afar anyway)
	local away = 0   -- (two checks in a row: a character nudged or respawned for a moment doesn't shut it)
	while true do
		task.wait(0.5)
		if win.IsOpen() and prompt and not busy then
			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
			local at = prompt.Parent
			local pos = at and (at:IsA("Attachment") and at.WorldPosition or (at:IsA("BasePart") and at.Position))
			away = (not root or not pos or ((root :: BasePart).Position - pos).Magnitude > Econ.TradeRange) and away + 1 or 0
			if away >= 2 then setOpen(false) end
		else
			away = 0
		end
	end
end)
