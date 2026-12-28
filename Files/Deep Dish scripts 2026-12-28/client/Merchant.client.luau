--!strict
-- Merchant: the shop window every merchant shares (vault "Economy & Progression"). Opened by a merchant's
-- ProximityPrompt (attribute Merchant), or for a keeper who talks first (attribute Npc too) by the dialogue's shop reply
-- (SetOpen, vault "NPCs & Dialogue"); closes when you walk away. House style (UI.Window): tabs along the top, a list on
-- the left with the real model of each thing on its row, the inspection panel on the right (3D preview, stats, what is
-- still missing to unlock it, price, the one action). Pages: sell, rods, bait, lights and lanterns, boats. A merchant
-- shows only the pages of its trade (the prompt's Pages attribute, EconomyConfig.Roles).
-- Buying a rod or a boat takes a second click (Confirm), like selling.
-- The server decides everything (Economy): this asks EconomyRequest ("Sell", ids | "All"), ("Lock", id, on),
-- ("BuyRod", id), ("BuyBait", id, packs), ("BuyBoat", type), and FishingAction ("Rod", id) / ("Gear", slot, id) to equip.
-- Prices and values shown come from the same EconomyConfig the server charges by.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")
local PPS = game:GetService("ProximityPromptService")

local UI = require(RS:WaitForChild("UITheme")) :: any
local Econ = require(RS:WaitForChild("EconomyConfig")) :: any
local F = require(RS:WaitForChild("FishingConfig")) :: any
local Gear = require(RS:WaitForChild("GearConfig")) :: any
local Rarity = require(RS:WaitForChild("Rarity")) :: any
local FishBuilder = require(RS:WaitForChild("FishBuilder")) :: any
local MutationLook = require(RS:WaitForChild("MutationLook")) :: any
local BoatConfig = require(RS:WaitForChild("Boats"):WaitForChild("BoatConfig")) :: any
local request = RS:WaitForChild(Econ.Remote) :: RemoteFunction
local push = RS:WaitForChild(Econ.Push) :: RemoteEvent
local fishing = RS:WaitForChild(F.Remote) :: RemoteEvent
local logRemote = RS:WaitForChild("FishLog") :: RemoteEvent
local logFn = RS:WaitForChild("GetFishLog") :: RemoteFunction

local player = Players.LocalPlayer
local C, new = UI.Color, UI.New
local GOOD, BAD = C.leaf, Color3.fromRGB(232, 131, 106)   -- (buoy, lighter: as text on the dark board it was hard to read)
-- a phone (2026-12-01) lays the shop out for its own screen (UI.MenuSize): a narrower list with two-line rows
local W, H, PHONE = UI.MenuSize(1180, 610)
local LIST_W = PHONE and math.floor((W - 24) * 0.4) or 540
local BELL = "rbxassetid://9125485591"   -- Pro Sound Effects: desk bell, one ring (a sale or a purchase)

local fishState: { [string]: any } = { Rod = F.StarterRod, Owned = { F.StarterRod }, Gear = table.clone(Gear.Starter), GearOwned = {}, Log = {}, Total = 0, Baits = {} }
local econ: { [string]: any } = { XP = 0, Found = {}, Locks = {}, Boats = {} }
local prompt: ProximityPrompt? = nil

local function fmt(n: number): string
	local s = tostring(math.floor(n))
	return (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

local gui = new("ScreenGui", nil, { Name = "Merchant", ResetOnSpawn = false, DisplayOrder = 7, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
local win = UI.Window(gui, W, H, "Lagoon fish market", "", "Shop")
win.Sub.Visible = false
local function coin(parent: Instance, order: number)
	local d = new("Frame", parent, { Name = "Coin", BackgroundColor3 = C.lampLip, Size = UDim2.fromOffset(16, 16), LayoutOrder = order })
	new("UICorner", d, { CornerRadius = UDim.new(1, 0) })
	local face = new("Frame", d, { BackgroundColor3 = C.lamp, Position = UDim2.fromOffset(2, 2), Size = UDim2.fromOffset(12, 12) })
	new("UICorner", face, { CornerRadius = UDim.new(1, 0) })
end
-- a coin and an amount side by side
local function amount(parent: Instance, size: number, props: { [string]: any }): (Frame, TextLabel)
	local f = new("Frame", parent, props)
	f.BackgroundTransparency = 1
	new("UIListLayout", f, { FillDirection = Enum.FillDirection.Horizontal, VerticalAlignment = Enum.VerticalAlignment.Center, Padding = UDim.new(0, 6),
		HorizontalAlignment = f.AnchorPoint.X == 1 and Enum.HorizontalAlignment.Right or Enum.HorizontalAlignment.Left, SortOrder = Enum.SortOrder.LayoutOrder })
	coin(f, 2)
	return f, UI.Label(f, "", size, C.lamp, UI.Font.Label, { AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.new(0, 0, 1, 0), LayoutOrder = 3 })
end
local purseRow, purse = amount(win.Root, 20, { Name = "Purse", AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -62, 0, PHONE and 10 or 18), Size = UDim2.fromOffset(320, 24) })
local levelL = UI.Label(purseRow, "", 16, C.soft, UI.Font.Body, { AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.new(0, 0, 1, 0), LayoutOrder = 1 })
new("UIPadding", levelL, { PaddingRight = UDim.new(0, 12) })
local function money(): number
	local n = player:GetAttribute("Money")
	return typeof(n) == "number" and n or 0
end
local function level(): number
	return (Econ.LevelOf(econ.XP or 0))
end
local function showPurse() purse.Text, levelL.Text = fmt(money()), "Level " .. level() end

-- ================================================================ layout
local TOP = PHONE and 50 or 46   -- the list and the panel start under the tabs (taller on a phone)
local tabs = new("Frame", win.Body, { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 34) })
new("UIListLayout", tabs, { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder })
local list = UI.DarkList(win.Body)
list.Name, list.Position, list.Size = "List", UDim2.fromOffset(0, TOP), UDim2.new(0, LIST_W, 1, -TOP)
;(list:FindFirstChildOfClass("UIListLayout") :: UIListLayout).Padding = UDim.new(0, 2)
new("UIPadding", list, { PaddingTop = UDim.new(0, 6), PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 10), PaddingBottom = UDim.new(0, 6) })

local GAP = PHONE and 12 or 16
local BH = PHONE and 44 or 40   -- the buttons' height (a thumb on a phone)
local panel = new("Frame", win.Body, { Name = "Inspect", BackgroundTransparency = 1, Position = UDim2.fromOffset(LIST_W + GAP, TOP),
	Size = UDim2.new(1, -(LIST_W + GAP), 1, -TOP) })
local PW = W - (PHONE and 24 or 32) - LIST_W - GAP - 8
-- the inspect pieces: one scrolling column above the status line and the buttons
local col = new("ScrollingFrame", panel, { Name = "Column", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, -(BH + 28)), CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollingDirection = Enum.ScrollingDirection.Y, ScrollBarThickness = 4, ScrollBarImageColor3 = C.mute })
new("UIListLayout", col, { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder })
new("UIPadding", col, { PaddingRight = UDim.new(0, 8) })
local vp = new("ViewportFrame", col, { Name = "Preview", BackgroundColor3 = C.well, Size = UDim2.new(1, 0, 0, 170), LayoutOrder = 1,
	Ambient = Color3.fromRGB(176, 168, 156), LightColor = Color3.fromRGB(255, 240, 214), LightDirection = Vector3.new(-0.5, -0.8, -0.35) })
new("UICorner", vp, { CornerRadius = UDim.new(0, 6) })
local cam = Instance.new("Camera")
cam.FieldOfView = 20
cam.Parent = vp
vp.CurrentCamera = cam
local AUTO = Enum.AutomaticSize.Y
local pTitle = UI.Label(col, "", PHONE and 21 or 24, C.cream, UI.Font.Title, { Size = UDim2.new(1, 0, 0, 30), TextTruncate = Enum.TextTruncate.AtEnd, LayoutOrder = 2 })
local pDesc = UI.Label(col, "", 17, C.soft, UI.Font.Body, { Size = UDim2.new(1, 0, 0, 0), TextWrapped = true, LayoutOrder = 3, AutomaticSize = AUTO })
local pStats = new("Frame", col, { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), LayoutOrder = 4, AutomaticSize = AUTO })
local statGrid = new("UIGridLayout", pStats, { CellPadding = UDim2.fromOffset(24, 6), SortOrder = Enum.SortOrder.LayoutOrder })
local pReq = new("Frame", col, { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), LayoutOrder = 5, AutomaticSize = AUTO })
new("UIListLayout", pReq, { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder })
local pStatus = UI.Label(panel, "", 16, C.mute, UI.Font.Body, { AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 0, 1, -(BH + 6)),
	Size = UDim2.new(1, 0, 0, 18), TextTruncate = Enum.TextTruncate.AtEnd })
local priceRow, pPrice = amount(panel, 22, { Name = "Price", AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 0, 1, 0), Size = UDim2.fromOffset(200, BH) })
local function price(n: number?)
	priceRow.Visible = n ~= nil
	pPrice.Text = n == 0 and "Free" or fmt(n or 0)
end

type Act = { b: TextButton, set: (string, string) -> () }
-- look: go = can be pressed, on = armed (press again to confirm), off = cannot be used now
local function act(parent: Instance, name: string, pos: UDim2, w: number, primary: boolean?): Act
	local b = UI.DarkButton(parent, "", primary)
	b.Name, b.AnchorPoint, b.Position, b.Size = name, Vector2.new(1, 1), pos, UDim2.fromOffset(w, BH)
	return { b = b, set = function(t: string, look: string)
		b.Visible = t ~= ""
		b.Text = t
		b.Active = look ~= "off"
		b:SetAttribute("Selected", look == "on")
		b:SetAttribute("Off", look == "off")
	end }
end
local MAIN_W = PHONE and 170 or 190
local SIDE = UDim2.new(1, -(MAIN_W + (PHONE and 8 or 10)), 1, 0)
local mainAct = act(panel, "Main", UDim2.fromScale(1, 1), MAIN_W, true)
local sideAct = act(panel, "Side", SIDE, PHONE and 150 or 190)
-- bait quantity: minus, amount, plus
local qty = new("Frame", panel, { Name = "Qty", BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 1), Position = SIDE,
	Size = UDim2.fromOffset(PHONE and 136 or 150, BH), Visible = false })
local qMinus = act(qty, "Minus", UDim2.fromOffset(BH, BH), BH)
local qPlus = act(qty, "Plus", UDim2.new(1, 0, 0, BH), BH)
local qLabel = UI.Label(qty, "1", 20, C.cream, UI.Font.Label, { Position = UDim2.fromOffset(BH, 0), Size = UDim2.new(1, -2 * BH, 1, 0),
	TextXAlignment = Enum.TextXAlignment.Center })
qMinus.set("−", "go")
qPlus.set("+", "go")
for _, a in { qMinus, qPlus } do a.b.TextSize = 24 end

local function clearStats()
	for _, c in pStats:GetChildren() do if c:IsA("Frame") then c:Destroy() end end
	for _, c in pReq:GetChildren() do if c:IsA("TextLabel") then c:Destroy() end end
end
local function cells(cols: number)
	local n = PHONE and 2 or cols
	statGrid.CellSize = UDim2.fromOffset(math.floor((PW - 24 * (n - 1)) / n), 22)
end
local function stat(label: string, value: string, color: Color3?)
	local f = new("Frame", pStats, { BackgroundTransparency = 1 })
	UI.Label(f, label, 16, C.soft, UI.Font.Body, { Size = UDim2.fromScale(1, 1) })
	UI.Label(f, value, 17, color or C.cream, UI.Font.Label, { Size = UDim2.fromScale(1, 1), TextXAlignment = Enum.TextXAlignment.Right })
end
local function note(text: string, color: Color3?): TextLabel
	return UI.Label(pReq, text, 17, color or C.soft, UI.Font.Body, { Size = UDim2.new(1, 0, 0, 20), TextWrapped = true, AutomaticSize = AUTO })
end
-- a drawn tick or cross, about 12 px, its top left corner at x, y
local function mark(parent: Instance, x: number, y: number, ok: boolean, color: Color3)
	if ok then
		UI.Line(parent, x, y + 6, x + 4, y + 10, color, 0, 2)
		UI.Line(parent, x + 4, y + 10, x + 12, y + 2, color, 0, 2)
	else
		UI.Line(parent, x + 1, y + 1, x + 11, y + 11, color, 0, 2)
		UI.Line(parent, x + 1, y + 11, x + 11, y + 1, color, 0, 2)
	end
end
local function reqLine(text: string, ok: boolean)
	local l = note((text:gsub("^Requires Level", "Level")), ok and GOOD or BAD)
	new("UIPadding", l, { PaddingLeft = UDim.new(0, 22) })
	mark(l, -21, 4, ok, l.TextColor3)
end
local function reqLines(req: any, st: any): boolean   -- what an item needs, listed only while something is missing
	local ok, lines = Econ.Check(req, st)
	if not ok then for _, ln in lines do reqLine(ln.Text, ln.Ok) end end
	return ok
end
-- the first sentence of a rod's or a boat's description
local function short(text: string?): string
	return text and (text:match("^.-%.%f[%s]") or text) or ""
end

-- the item in 3D, framed by its bounding sphere (`k` closer or farther); it turns slowly, or stands still seen from `how`.
-- `key` says what is shown: the same key again keeps the model that is already there
local spin, center, reach, view, turning = 0, Vector3.zero, 1, CFrame.new(), true
local shownKey: any = nil
local function preview(key: any, make: (() -> Instance?)?, height: number?, k: number?, how: CFrame?)
	vp.Size = UDim2.new(1, 0, 0, PHONE and 110 or height or 170)
	if key ~= nil and key == shownKey then return end
	shownKey = nil
	for _, c in vp:GetChildren() do if c:IsA("Model") or c:IsA("BasePart") then c:Destroy() end end
	local m = key ~= nil and make and make() or nil
	vp.Visible = m ~= nil
	if not m then return end
	shownKey = key
	turning, spin = how == nil, math.rad(40)
	view = how or CFrame.Angles(0, math.rad(35), 0) * CFrame.Angles(math.rad(-20), 0, 0)
	m.Parent = vp
	if m:IsA("Model") then
		local cf, size = m:GetBoundingBox()
		center, reach = cf.Position, math.max(size.Magnitude * 0.5, 0.1) * (k or 1)
	end
end
local function previewOf(src: Instance?, height: number?, k: number?, how: CFrame?)
	preview(src, src and function() return src:Clone() end, height, k, how)
end

-- the small models on the rows. The rows are rebuilt on every change, the pictures are kept (parked on `shelf`: a
-- mutated fish loses its look when it leaves the game). Built one a frame, and only for rows on screen or near it.
type Pic = { key: string, make: (Instance) -> ViewportFrame?, tile: Frame?, failed: boolean? }
local PIC = PHONE and Vector2.new(46, 42) or Vector2.new(62, 44)
local shelf = new("Frame", gui, { Name = "Shelf", BackgroundTransparency = 1, Size = UDim2.new(), Visible = false })
local pics: { [string]: ViewportFrame } = {}
local wanted: { Pic } = {}
local picsWait: number? = nil   -- frames until the rows are looked over again (new rows need a moment to get their place)
local function still(key: string, src: Instance?, kind: string?): Pic
	return { key = key, make = function(tile)
		return src and UI.Picture(tile, src:Clone(), kind, { Size = UDim2.fromOffset(PIC.X, PIC.Y) }) or nil
	end }
end
list:GetPropertyChangedSignal("CanvasPosition"):Connect(function() picsWait = picsWait or 0 end)
local function stepPics()
	if not picsWait then return end
	if picsWait > 0 then picsWait -= 1 return end
	local top, h = list.AbsolutePosition.Y, list.AbsoluteSize.Y
	local used: { [string]: boolean } = {}
	local build: Pic? = nil
	for _, w in wanted do
		local y = (w.tile :: Frame).AbsolutePosition.Y - top
		if y > -h and y < 2 * h then
			used[w.key] = true
			if not pics[w.key] and not w.failed then build = build or w end
		end
	end
	for key, v in pics do
		if not used[key] then
			v:Destroy()
			pics[key] = nil
		end
	end
	if not build then picsWait = nil return end
	local v = build.make(build.tile :: Frame)
	if v then pics[build.key] = v else build.failed = true end
end
win.Opened.Event:Connect(function(on: boolean)
	if on then return end
	task.delay(0.15, function()   -- closed for good: let the models go
		if win.IsOpen() then return end
		preview(nil)
		wanted, picsWait = {}, nil
		for _, v in pics do v:Destroy() end
		pics = {}
	end)
end)

RunService.RenderStepped:Connect(function(dt: number)
	if not win.IsOpen() then return end
	stepPics()
	if not vp.Visible then return end
	if turning then spin += dt * 0.5 end
	cam.CFrame = CFrame.new(center) * CFrame.Angles(0, turning and spin or 0, 0) * view * CFrame.new(0, 0, reach * 5.4)
end)

local function bell()
	local s = Instance.new("Sound")
	s.SoundId, s.Volume = BELL, 0.35
	s.Parent = SoundService
	SoundService:PlayLocalSound(s)
	Debris:AddItem(s, 6)
end

local function say(msg: string, ok: boolean)
	pStatus.Text, pStatus.TextColor3 = msg, ok and GOOD or BAD
end

local busy = false
local function ask(action: string, a: any, b: any): boolean   -- a trade or a lock; a bell rings on a sale or purchase
	if busy then return false end
	busy = true
	local ok, res, msg = pcall(function() return request:InvokeServer(action, a, b) end)
	busy = false
	if not ok then say("The merchant didn't answer", false) return false end
	if msg and msg ~= "" then say(msg, res == true) end
	if res and action ~= "Lock" then bell() end
	return res == true
end

-- ================================================================ rows
local selected: string? = nil      -- the inspected item key
local page = "Sell"
local render: () -> () = function() end

local RH = PHONE and 56 or 52
type Row = { name: string, color: Color3?, value: string, price: boolean?, note: string?, dim: boolean?, on: boolean?, pic: Pic,
	lead: number?, tail: number?, click: (() -> ())? }   -- lead / tail: room kept free at the row's ends
-- one line: the model, the name, a note and the price or state (on a phone the last two go under the name)
local function row(key: string, order: number, r: Row): TextButton
	local on = if r.on == nil then key == selected else r.on
	local b = UI.DarkRow(list, "", order)
	b.Name, b.Size = key, UDim2.new(1, 0, 0, RH)
	b.BackgroundTransparency = on and 0 or 1   -- (the row is new on every render: no fade in)
	UI.SelectRow(b, on)
	UI.Hover(b)
	new("UICorner", b, { CornerRadius = UDim.new(0, 4) })
	local x = (r.lead or 0) - 4
	local tile = new("Frame", b, { Name = "Pic", BackgroundColor3 = C.well, AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, x, 0.5, 0),
		Size = UDim2.fromOffset(PIC.X, PIC.Y) })
	new("UICorner", tile, { CornerRadius = UDim.new(0, 3) })
	r.pic.tile = tile
	table.insert(wanted, r.pic)
	if pics[r.pic.key] then pics[r.pic.key].Parent = tile end
	x += PIC.X + 12
	local tail = r.tail or 4
	local nameC = on and C.ink or (r.dim and C.mute or r.color or C.cream)
	local valueC = on and C.ink or (r.dim and C.mute or (r.price and C.lamp or C.soft))
	local noteC = on and C.inkSoft or (r.dim and C.mute or C.soft)
	local cut = Enum.TextTruncate.AtEnd
	if PHONE then
		UI.Label(b, r.name, 17, nameC, UI.Font.Body, { Name = "Name", Position = UDim2.fromOffset(x, 6), Size = UDim2.new(1, -(x + tail), 0, 22), TextTruncate = cut })
		UI.Label(b, r.value .. (r.note and "    " .. r.note or ""), 15, valueC, UI.Font.Label, { Position = UDim2.fromOffset(x, 29), Size = UDim2.new(1, -(x + tail), 0, 20), TextTruncate = cut })
	else
		UI.Label(b, r.name, 18, nameC, UI.Font.Body, { Name = "Name", Position = UDim2.fromOffset(x, 0), Size = UDim2.new(1, -(x + tail + (r.note and 184 or 100)), 1, 0), TextTruncate = cut })
		UI.Label(b, r.value, 17, valueC, UI.Font.Label, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -tail, 0, 0), Size = UDim2.new(0, 90, 1, 0),
			TextXAlignment = Enum.TextXAlignment.Right })
		if r.note then
			UI.Label(b, r.note, 16, noteC, UI.Font.Body, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -(tail + 90), 0, 0), Size = UDim2.new(0, 90, 1, 0),
				TextXAlignment = Enum.TextXAlignment.Right })
		end
	end
	b.Activated:Connect(function()
		selected = key
		say("", true)
		if r.click then r.click() end
		render()
	end)
	return b
end

local function clearList()
	for _, v in pics do v.Parent = shelf end
	wanted, picsWait = {}, 2
	for _, c in list:GetChildren() do if c:IsA("GuiObject") then c:Destroy() end end
end

-- ---------------------------------------------------------------- SELL FISH
local picked: { [string]: boolean } = {}
local confirmUntil, confirmWhat = 0, ""
type FishItem = { id: string, sp: string, kg: number, rarity: string, variant: string?, value: number, why: string?, kept: boolean,
	va: string?, sh: boolean }
local function bagFish(): { FishItem }
	local out = {}
	local hand = player.Character and player.Character:FindFirstChildOfClass("Tool")
	for _, holder in { player:FindFirstChildOfClass("Backpack"), player.Character } do
		for _, t in holder and holder:GetChildren() or {} do
			local id = t:IsA("Tool") and t:GetAttribute("FishId")
			if typeof(id) == "string" then
				local rec = { Sp = t:GetAttribute("Species"), Kg = t:GetAttribute("Weight"), Sc = t:GetAttribute("Scale"), Va = t:GetAttribute("Variant"),
					Sz = t:GetAttribute("Size"), Od = t:GetAttribute("Odds"),   -- (2026-12-10: size class pays, odds keep it from Sell all)
					Sh = t:GetAttribute("Shiny"), Ap = t:GetAttribute("Appraised"), Dp = t:GetAttribute("Depth"), Fav = t:GetAttribute("Fav") }   -- (Dp: deep catches pay more, 12-13; appraisal: Shiny pays, appraised fish stay out of Sell all)
				local why = econ.Locks[id] and "Locked" or (t == hand and "In hand" or nil)
				table.insert(out, { id = id, sp = tostring(rec.Sp), kg = tonumber(rec.Kg) or 0, rarity = tostring(t:GetAttribute("Rarity") or "Common"),
					variant = (rec.Sh and rec.Va ~= "Shiny") and ("Shiny " .. (rec.Va or "")):gsub(" $", "") or rec.Va, value = Econ.Value(rec), why = why, kept = Econ.BulkKept(rec),
						va = rec.Va, sh = rec.Sh == true })
			end
		end
	end
	table.sort(out, function(a, b) return a.value > b.value end)
	return out
end

local function fishModel(f: FishItem): Model?   -- the fish as it was caught: its species' model in its mutation's look
	local m = FishBuilder.Get(f.sp)
	if not m then return nil end
	m:PivotTo(CFrame.identity)
	local _, size = m:GetBoundingBox()
	MutationLook.Apply(m, f.va, math.max(size.X, size.Y, size.Z), true, false, f.sh)
	return m
end
local function fishName(f: FishItem): string return (f.variant and (tostring(f.variant) .. " ") or "") .. F.DisplayName(f.sp) end

local function renderSell()
	local fish = bagFish()
	clearList()
	local selN, selV, allN, allV = 0, 0, 0, 0
	local shown: FishItem? = nil
	for _, f in fish do if f.id == selected then shown = f end end
	shown = shown or fish[1]
	for i, f in fish do
		if f.why then picked[f.id] = nil end
		local on, locked = picked[f.id] == true, econ.Locks[f.id] == true
		local b = row(f.id, i, { name = fishName(f), color = Rarity.Get(f.rarity).Color, value = fmt(f.value), price = true, note = (f.why and not locked) and f.why or string.format("%.2f kg", f.kg),
			dim = f.why ~= nil, on = on, lead = 32, tail = PHONE and 50 or 44, pic = { key = table.concat({ "fish", f.id, tostring(f.va), tostring(f.sh) }, " "), make = function(tile)
				local m = fishModel(f)
				return m and UI.Picture(tile, m, "fish", { Size = UDim2.fromOffset(PIC.X, PIC.Y) }) or nil
			end }, click = function() if not f.why then picked[f.id] = not picked[f.id] or nil end end })
		local tick = new("Frame", b, { Name = "Tick", BackgroundColor3 = on and C.ink or C.raised, Visible = f.why == nil, AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.fromScale(0, 0.5), Size = UDim2.fromOffset(18, 18) })
		new("UICorner", tick, { CornerRadius = UDim.new(0, 3) })
		if on then mark(tick, 3, 3, true, C.cream) end
		-- the padlock at the right end: closed and cream when locked, open and quiet when not
		local lock = new("TextButton", b, { Name = "Lock", Text = "", AutoButtonColor = false, BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, 6, 0, 0), Size = UDim2.new(0, PHONE and 52 or 44, 1, 0) })   -- (52 = 44 points at phone scale)
		local lc = locked and C.cream or (on and C.inkSoft or C.mute)
		local shackle = new("Frame", lock, { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, locked and 0 or 5, 0.5, locked and -9 or -11), Size = UDim2.fromOffset(9, 12) })
		new("UICorner", shackle, { CornerRadius = UDim.new(0.5, 0) })
		UI.Stroke(shackle, lc, 0, 2)
		local case = new("Frame", lock, { BackgroundColor3 = lc, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0.5, -2), Size = UDim2.fromOffset(15, 11) })
		new("UICorner", case, { CornerRadius = UDim.new(0, 2) })
		lock.Activated:Connect(function()
			if ask("Lock", f.id, not econ.Locks[f.id]) then picked[f.id] = nil end
		end)
		if not f.why then
			if not f.kept then
				allN += 1
				allV += f.value
			end
			if on then
				selN += 1
				selV += f.value
			end
		end
	end
	if #fish == 0 then
		UI.Label(list, "Your bag is empty.", 17, C.mute, UI.Font.Body, { Size = UDim2.new(1, 0, 0, 44), TextXAlignment = Enum.TextXAlignment.Center })
	end
	clearStats()
	local s = shown
	preview(s and table.concat({ s.id, tostring(s.va), tostring(s.sh) }, " "), s and function() return fishModel(s) end, 250, 0.7)
	pTitle.Text, pTitle.TextColor3 = s and fishName(s) or "", s and Rarity.Get(s.rarity).Color or C.cream
	pDesc.Text = #fish > 0 and "Sell all skips locked fish and your rarest catches." or ""
	price(nil)
	qty.Visible = false
	local armed = os.clock() < confirmUntil and confirmWhat or ""
	if allN == 0 then mainAct.set("Sell all", "off")
	elseif armed == "All" then mainAct.set(string.format("Confirm %d fish", allN), "on")
	else mainAct.set("Sell all for " .. fmt(allV), "go") end
	if selN == 0 then sideAct.set("Sell ticked", "off")
	elseif armed == "Sel" then sideAct.set(string.format("Confirm %d fish", selN), "on")
	else sideAct.set(string.format("Sell %d for %s", selN, fmt(selV)), "go") end
end

local function sellClick(what: string)
	if os.clock() < confirmUntil and confirmWhat == what then
		confirmUntil = 0
		local ids: any = "All"
		if what == "Sel" then
			ids = {}
			for id in picked do table.insert(ids, id) end
		end
		if ask("Sell", ids) then picked = {} end
		task.delay(0.3, render)   -- the bag's tools leave a moment later
	else
		confirmUntil, confirmWhat = os.clock() + 3, what
		task.delay(3.05, function() if win.IsOpen() and page == "Sell" then render() end end)
	end
	render()
end

-- ---------------------------------------------------------------- RODS
local function stats(): { [string]: any }
	return { level = level(), found = econ.Found or {}, log = fishState.Log or {}, total = fishState.Total or 0, quests = econ.Quests or {} }
end
local onlyRods: { [string]: boolean }? = nil   -- a rod stall's prompt lists its own rods only (attribute Rods, set on open)
local function owns(id: string): boolean return table.find(fishState.Owned or {}, id) ~= nil end

-- the main button of something for sale; `armKey` = it asks for a second click
local function buyButton(unlocked: boolean, cost: number, text: string, armKey: string?)
	if not unlocked then mainAct.set("Locked", "off")
	elseif money() < cost then mainAct.set("Not enough coins", "off")
	elseif armKey and os.clock() < confirmUntil and confirmWhat == armKey then mainAct.set("Confirm", "on")
	else mainAct.set(text, "go") end
end

local function renderRods()
	clearList()
	local folder = RS:FindFirstChild("RodPreviews")
	local first
	for _, rod in F.Rods do
		if not rod.Admin and not rod.Trial and (not onlyRods or onlyRods[rod.Id]) then first = first or rod.Id end
	end
	selected = selected and F.RodById[selected] and (not onlyRods or onlyRods[selected]) and selected or first or F.Rods[1].Id
	for _, rod in F.Rods do
		if rod.Admin or rod.Trial or (onlyRods and not onlyRods[rod.Id]) then continue end   -- admin rods are not sold; a stall shows its own
		local l = Econ.Rods[rod.Id]
		local own = owns(rod.Id)
		row(rod.Id, rod.Order, { name = rod.Name, value = fishState.Rod == rod.Id and "Equipped" or (own and "Owned" or (l.Price > 0 and fmt(l.Price) or "Free")),
			price = not own, dim = not own and not Econ.Check(l.Req, stats()), pic = still("rod " .. rod.Id, folder and folder:FindFirstChild(rod.Id), "rod") })
	end
	local rod = F.RodById[selected :: string]
	local l = Econ.Rods[rod.Id]
	-- seen from above its back, the tip to the right: the heads spread sideways, a flat side view would hide them. The
	-- frame is wide: 0.4 fits the rod's length across it
	previewOf(folder and folder:FindFirstChild(rod.Id), 140, 0.4, CFrame.Angles(0, math.rad(90), 0) * CFrame.Angles(math.rad(-52), 0, 0))
	pTitle.Text, pDesc.Text = rod.Name, short(rod.Desc)
	clearStats()
	cells(4)
	-- the five stats rods are compared by, then our own three; green / red against the rod in your hand
	local st, hand = rod.Stats, F.RodById[fishState.Rod].Stats
	for _, e in { { "Lure speed", "Lure" }, { "Luck", "Luck" }, { "Control", "Control" }, { "Resilience", "Resilience" }, { "Max weight", "MaxKg" },
		{ "Depth", "MaxDepth" }, { "Line", "LineStrength" }, { "Reel", "ReelSpeed" } } do
		local v, h = st[e[2]], hand[e[2]]
		stat(e[1], F.StatText(e[2], v), (v > h and GOOD) or (v < h and BAD) or nil)
	end
	if rod.Passive then note(rod.Passive.Name .. ": " .. rod.Passive.Desc, C.cream) end
	qty.Visible = false
	sideAct.set("", "off")
	local own = owns(rod.Id)
	local okAll = own or reqLines(l.Req, stats())
	price(if own then nil else l.Price)
	if fishState.Rod == rod.Id then
		mainAct.set("Equipped", "off")
	elseif own then
		mainAct.set("Equip", "go")
	else
		buyButton(okAll, l.Price, "Buy", rod.Id)
	end
end

-- ---------------------------------------------------------------- BAIT
local packs = 1
local function renderBait()
	clearList()
	local baits = {}
	for _, b in Gear.Items.Bait do if not b.Free then table.insert(baits, b) end end
	selected = selected and Gear.ById.Bait[selected] and not Gear.ById.Bait[selected].Free and selected or baits[1].Id
	local folder = RS:FindFirstChild("GearPreviews")
	local models = folder and folder:FindFirstChild("Bait")
	for i, b in baits do
		local have = fishState.Baits[b.Id] or 0
		row(b.Id, i, { name = b.Name, value = string.format("%d for %s", b.Pack, fmt(b.Price)), price = true, note = have > 0 and have .. " left" or nil,
			dim = not Econ.Check(Econ.Baits[b.Id] and Econ.Baits[b.Id].Req, stats()), pic = still("bait " .. b.Id, models and models:FindFirstChild(b.Id)) })
	end
	local b = Gear.ById.Bait[selected :: string]
	previewOf(models and models:FindFirstChild(b.Id))
	pTitle.Text, pDesc.Text = b.Name, ""
	clearStats()
	note(b.Perk, GOOD)
	note(b.Con, BAD)
	local okAll = reqLines(Econ.Baits[b.Id] and Econ.Baits[b.Id].Req, stats())
	if (fishState.Baits[b.Id] or 0) > 0 and fishState.Gear.Bait ~= b.Id then note("Put it on your hook in the rod rack.", C.mute) end
	packs = math.clamp(packs, 1, Econ.MaxPacks)
	qty.Visible = true
	qLabel.Text = tostring(packs * b.Pack)
	sideAct.set("", "off")
	price(b.Price * packs)
	buyButton(okAll, b.Price * packs, "Buy " .. packs * b.Pack)
end
qMinus.b.Activated:Connect(function() packs = math.max(1, packs - 1) render() end)
qPlus.b.Activated:Connect(function() packs = math.min(Econ.MaxPacks, packs + 1) render() end)

-- ---------------------------------------------------------------- LIGHTS & LANTERNS (earned from the catch log, not sold)
local function ownsGear(slot: string, id: string): boolean
	return table.find(fishState.GearOwned[slot] or {}, id) ~= nil or id == Gear.Starter[slot]
end
local function renderGear()
	clearList()
	local items = {}
	for _, slot in { "Light", "Lantern" } do
		for _, it in Gear.Items[slot] do table.insert(items, it) end
	end
	local key = function(it: any): string return it.Slot .. ":" .. it.Id end
	local cur: any = nil
	local folder = RS:FindFirstChild("GearPreviews")
	local function model(it: any): Instance?
		local slot = folder and folder:FindFirstChild(it.Slot)
		return slot and slot:FindFirstChild(it.Id)
	end
	selected = selected or key(items[1])
	for i, it in items do
		if key(it) == selected then cur = it end
		local own = ownsGear(it.Slot, it.Id)
		row(key(it), i, { name = it.Name, value = fishState.Gear[it.Slot] == it.Id and "Equipped" or (own and "Owned" or "Locked"), dim = not own, pic = still(key(it), model(it)) })
	end
	cur = cur or items[1]
	selected = key(cur)
	previewOf(model(cur))
	pTitle.Text, pDesc.Text = cur.Name, ""
	clearStats()
	if cur.Perk then
		note(cur.Perk, GOOD)
		note(cur.Con, BAD)
	else
		cells(3)
		stat("Glow", string.format("%.2fx", cur.Bright))
		stat("Reach", string.format("%.2fx", cur.Range))
	end
	local own = ownsGear(cur.Slot, cur.Id)
	if cur.Unlock and not own then
		local have, need = Gear.Progress(cur, fishState.Log or {}, fishState.Total or 0)
		reqLine(Gear.Hint(cur) .. (need > 1 and string.format("  (%d / %d)", have, need) or ""), have >= need)
	end
	qty.Visible = false
	sideAct.set("", "off")
	price(nil)
	local on = fishState.Gear[cur.Slot] == cur.Id
	mainAct.set(on and "Equipped" or (own and "Equip" or "Locked"), own and not on and "go" or "off")
end

-- ---------------------------------------------------------------- BOATS
local function renderBoats()
	clearList()
	local types = {}
	for bt, cfg in BoatConfig do
		if type(cfg) == "table" and Econ.Boats[bt] then table.insert(types, bt) end
	end
	table.sort(types, function(a, b) return (BoatConfig[a].Order or 0) < (BoatConfig[b].Order or 0) end)
	local ownedList = (player:GetAttribute("OwnedBoats") or ""):split(",")
	selected = selected and table.find(types, selected) and selected or types[1]
	local previews = RS:FindFirstChild("Boats") and RS.Boats:FindFirstChild("Previews")
	for i, bt in types do
		local own = table.find(ownedList, bt) ~= nil
		row(bt, i, { name = BoatConfig[bt].DisplayName or bt, value = own and "Owned" or fmt(Econ.Boats[bt].Price), price = not own,
			dim = not own and not Econ.Check(Econ.Boats[bt].Req, stats()), pic = still("boat " .. bt, previews and previews:FindFirstChild(bt)) })
	end
	local bt = selected :: string
	local cfg, listing = BoatConfig[bt], Econ.Boats[bt]
	previewOf(previews and previews:FindFirstChild(bt), nil, 0.8)
	pTitle.Text, pDesc.Text = cfg.DisplayName or bt, short(cfg.Description)
	clearStats()
	cells(3)
	local ui = cfg.UiStats or {}
	for _, k in { "Speed", "Handling", "Stability", "Hull" } do
		if ui[k] then stat(k, tostring(math.floor(ui[k] * 100 + 0.5))) end
	end
	if ui.Divers then stat("Seats", tostring(ui.Divers)) end
	local own = table.find(ownedList, bt) ~= nil
	local okAll = own or reqLines(listing.Req, stats())
	qty.Visible = false
	sideAct.set(own and "Launch" or "", "go")
	price(if own then nil else listing.Price)
	if own then mainAct.set("Owned", "off") else buyButton(okAll, listing.Price, "Buy", bt) end
end

-- ================================================================ tabs and actions
local PAGES = { { "Sell", "Sell", renderSell }, { "Rods", "Rods", renderRods }, { "Bait", "Bait", renderBait },
	{ "Gear", "Lights and lanterns", renderGear }, { "Boats", "Boats", renderBoats } }
local tabButtons: { [string]: TextButton } = {}
local allowed: { [string]: boolean } = {}   -- this merchant's pages (set on open)
-- a purchase asks twice: the first click arms Confirm for 3 s, the second buys
local function sure(key: string): boolean
	if os.clock() < confirmUntil and confirmWhat == key then
		confirmUntil = 0
		return true
	end
	confirmUntil, confirmWhat = os.clock() + 3, key
	task.delay(3.05, function() if win.IsOpen() then render() end end)
	return false
end
render = function()
	if not win.IsOpen() then return end
	showPurse()
	pTitle.TextColor3 = C.cream   -- (the sell page colours it by rarity)
	for _, p in PAGES do
		if p[1] == page then p[3]() end
	end
	for n, b in tabButtons do
		b.Visible = allowed[n] == true
		b:SetAttribute("Selected", n == page)
	end
end
for i, p in PAGES do
	-- (a phone narrows the five tabs to share the body's width)
	local tk = PHONE and math.min(1, (W - 24 - 32) / 760) or 1
	local b = UI.DarkButton(tabs, p[2])
	b.Name, b.Size, b.LayoutOrder = p[1], UDim2.fromOffset(math.floor((i == 4 and 200 or 140) * tk), PHONE and 44 or 36), i
	b.Activated:Connect(function()
		if page ~= p[1] then
			page, selected = p[1], nil
			say("", true)
			list.CanvasPosition = Vector2.zero
		end
		render()
	end)
	tabButtons[p[1]] = b
end

mainAct.b.Activated:Connect(function()
	if page == "Sell" then sellClick("All") return end
	local key = selected
	if not key then return end
	if page == "Rods" then
		if owns(key) then
			if fishState.Rod ~= key then fishing:FireServer("Rod", key) end
		elseif mainAct.b.Active and sure(key) and ask("BuyRod", key) then
			fishing:FireServer("Rod", key)   -- a new rod goes straight into your hand
		end
	elseif page == "Bait" then
		ask("BuyBait", key, packs)
	elseif page == "Gear" then
		local slot, id = key:match("^(%w+):(.+)$")
		if slot and id and ownsGear(slot, id) then fishing:FireServer("Gear", slot, id) end
	elseif page == "Boats" then
		if mainAct.b.Active and not table.find((player:GetAttribute("OwnedBoats") or ""):split(","), key) and sure(key) then ask("BuyBoat", key) end
	end
	render()
end)
sideAct.b.Activated:Connect(function()
	if page == "Sell" then
		sellClick("Sel")
	elseif page == "Boats" then   -- the launch scroll (BoatMenu) takes over
		local menu = player.PlayerGui:FindFirstChild("BoatMenu")
		local ev = menu and menu:FindFirstChild("SetOpen")
		if ev and ev:IsA("BindableEvent") then ev:Fire(true) end
	end
end)

-- ================================================================ open / close
local function setOpen(v: boolean, which: ProximityPrompt?)
	if v and which and which ~= prompt and win.IsOpen() then win.SetOpen(false) end   -- another seller (or rod): open afresh
	if v then prompt = which or prompt end
	if v and prompt then   -- each merchant's own name over the same shop
		local title = prompt:GetAttribute("Title")
		title = typeof(title) == "string" and title or "Lagoon fish market"
		for _, s in Econ.RodStalls do if s.Name:upper() == title then title = s.Name end end   -- (a place name keeps its capitals)
		win.Title.Text = title == title:upper() and title:sub(1, 1) .. title:sub(2):lower() or title   -- (the server sends capitals)
	end
	if v == win.IsOpen() then return end
	if v then UI.CloseOthers("Merchant") end
	win.SetOpen(v)
	if v then
		local pages = prompt and prompt:GetAttribute("Pages")
		local list = (typeof(pages) == "string" and pages or "Sell,Rods,Bait,Gear,Boats"):split(",")
		allowed = {}
		for _, n in list do allowed[n] = true end
		local rods, pick = prompt and prompt:GetAttribute("Rods"), prompt and prompt:GetAttribute("Pick")
		onlyRods = nil
		if typeof(rods) == "string" then
			onlyRods = {}
			for _, id in rods:split(",") do (onlyRods :: any)[id] = true end
		end
		page, selected, picked, confirmUntil = list[1], typeof(pick) == "string" and pick or nil, {}, 0
		say("", true)
		task.spawn(function()
			local ok, res, _, s = pcall(function() return request:InvokeServer("State") end)
			if ok and res and typeof(s) == "table" then econ = s end
			render()
		end)
		render()
	end
end
-- SetOpen(open, prompt?): the dialogue (Dialogue.client) opens a keeper's shop with that keeper's prompt
new("BindableEvent", gui, { Name = "SetOpen" }).Event:Connect(function(v: any, p: any)
	setOpen(v == true, typeof(p) == "Instance" and p:IsA("ProximityPrompt") and p or nil)
end)
PPS.PromptTriggered:Connect(function(p: ProximityPrompt)
	if p:GetAttribute("Merchant") and not p:GetAttribute("Npc") then setOpen(true, p) end   -- a keeper talks first (Npc)
end)
task.spawn(function()   -- walking off closes the shop (the server refuses trades from afar anyway)
	while true do
		task.wait(0.5)
		if win.IsOpen() and prompt then
			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
			local at = prompt.Parent
			local pos = at and (at:IsA("Attachment") and at.WorldPosition or (at:IsA("BasePart") and at.Position))
			if not root or not pos or (root :: BasePart).Position.Y < -1e5 or ((root :: BasePart).Position - pos).Magnitude > Econ.TradeRange then setOpen(false) end
		end
	end
end)

-- ================================================================ data
push.OnClientEvent:Connect(function(kind: string, s: any)
	if kind == "State" and typeof(s) == "table" then
		econ = s
		econ.Locks, econ.Found = s.Locks or {}, s.Found or {}
		render()
	end
end)
local function apply(data: any)
	if typeof(data) ~= "table" then return end
	for _, k in { "Rod", "Owned", "Gear", "GearOwned", "Log", "Total", "Baits" } do
		if data[k] ~= nil then fishState[k] = data[k] end
	end
	render()
end
logRemote.OnClientEvent:Connect(apply)
task.spawn(function()
	local ok, data = pcall(function() return logFn:InvokeServer() end)
	if ok then apply(data) end
end)
-- the server publishes the rod previews one by one after it starts: draw the ones that arrive while the page is open
task.spawn(function()
	local folder = RS:WaitForChild("RodPreviews", 120)
	if not folder then return end
	folder.ChildAdded:Connect(function()
		if win.IsOpen() and page == "Rods" then task.defer(render) end
	end)
end)
player:GetAttributeChangedSignal("Money"):Connect(render)
player:GetAttributeChangedSignal("XP"):Connect(render)
player:GetAttributeChangedSignal("OwnedBoats"):Connect(render)
local function watchBag(holder: Instance?)
	if not holder then return end
	holder.ChildAdded:Connect(function() if page == "Sell" then render() end end)
	holder.ChildRemoved:Connect(function() if page == "Sell" then render() end end)
end
watchBag(player:FindFirstChildOfClass("Backpack"))
player.ChildAdded:Connect(function(c) if c:IsA("Backpack") then watchBag(c) end end)

gui.Parent = player:WaitForChild("PlayerGui")
