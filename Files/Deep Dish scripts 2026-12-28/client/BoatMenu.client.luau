-- BoatMenu: the Shipwright (ScreenGui "BoatMenu", root frame "Shipwright"). Title and tabs on top, the boat on a stage
-- with plain labels pointing at its parts (rig, lantern, fish chest, anchor), a list on the right, details and the one action
-- below. Only real systems are shown (no durability or invented upgrades):
--   Boats     every boat you own or can buy (EconomyConfig.Boats): launch / recall (BoatRequest), the bell boat
--             (BoatRequest "Equip" on picking an owned boat), buying (EconomyRequest "BuyBoat", only at a boat seller:
--             the server checks the distance, the menu just says where to go)
--   Lanterns  the boat lanterns (GearConfig.Items.Lantern), earned from the catch log, fitted with FishingAction
--             ("Gear", "Lantern", id)
-- The B key, the top-bar button, the SetOpen event and UI.CloseOthers work as before.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local CS = game:GetService("CollectionService")

local BoatsRS = RS:WaitForChild("Boats")
local Configs = require(BoatsRS:WaitForChild("BoatConfig"))
local Request = BoatsRS:WaitForChild("BoatRequest")
local Previews = BoatsRS:WaitForChild("Previews")
local BoatFX = require(BoatsRS:WaitForChild("BoatFX")) :: any
local UI = require(RS:WaitForChild("UITheme"))
local Econ = require(RS:WaitForChild("EconomyConfig"))
local Gear = require(RS:WaitForChild("GearConfig"))
local FCfg = require(RS:WaitForChild("FishingConfig"))
local econRequest = RS:WaitForChild(Econ.Remote)
local econPush = RS:WaitForChild(Econ.Push)
local fishing = RS:WaitForChild(FCfg.Remote)
local logRemote = RS:WaitForChild("FishLog")
local logFn = RS:WaitForChild("GetFishLog")
local C, F, new = UI.Color, UI.Font, UI.New
local WARN = C.buoy:Lerp(C.cream, 0.35)   -- the buoy red, light enough to read as text on the dark panels

local player = Players.LocalPlayer
local FAST = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local function tween(o: Instance, info: TweenInfo, props: { [string]: any }) TweenService:Create(o, info, props):Play() end
local function fmt(n: number): string
	local s = tostring(math.floor(n))
	return (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

local gui = Instance.new("ScreenGui")
gui.Name = "BoatMenu"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.DisplayOrder = 7   -- above the HUD (6)

-- ================================================================ top-bar button (unchanged: a boat whose sails open on hover)
local tab = UI.TopButton("Boats", 1, "Boats (B)")
do
	local P = C.cream
	local function ln(x1, y1, x2, y2) return UI.Line(tab, x1, y1, x2, y2, P, 0, 2) end
	ln(10, 28, 34, 28); ln(10, 28, 15, 35); ln(15, 35, 29, 35); ln(29, 35, 34, 28)   -- hull
	ln(22, 28, 22, 9)                                                                -- mast
	local leech, foot, jib, jibFoot = ln(0, 0, 1, 1), ln(0, 0, 1, 1), ln(0, 0, 1, 1), ln(0, 0, 1, 1)
	local sail = Instance.new("NumberValue")   -- 0 = furled on the mast, 1 = set
	local function draw()
		local w = sail.Value
		UI.SetLine(leech, 23, 10, 23 + 10 * w, 25); UI.SetLine(foot, 23, 25, 23 + 10 * w, 25)       -- mainsail
		UI.SetLine(jib, 21, 13, 21 - 7 * w, 25); UI.SetLine(jibFoot, 21, 25, 21 - 7 * w, 25)        -- jib
		local shown = w > 0.03
		leech.Visible, foot.Visible, jib.Visible, jibFoot.Visible = shown, shown, shown, shown
	end
	sail.Changed:Connect(draw)
	draw()
	local info = TweenInfo.new(0.3, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
	tab.MouseEnter:Connect(function() TweenService:Create(sail, info, { Value = 1 }):Play() end)
	tab.MouseLeave:Connect(function() TweenService:Create(sail, info, { Value = 0 }):Play() end)
end

-- a flat coin beside a price
local function coin(parent: Instance, pos: UDim2): Frame
	local f = new("Frame", parent, { Name = "Coin", BackgroundColor3 = C.lamp, AnchorPoint = Vector2.new(0.5, 0.5), Position = pos, Size = UDim2.fromOffset(9, 9) })
	new("UICorner", f, { CornerRadius = UDim.new(0.5, 0) })
	UI.Stroke(f, C.lampLip, 0, 2)
	return f
end
local function panel(name: string, x: number, y: number, w: number, h: number, color: Color3): Frame
	local f = new("Frame", nil, { Name = name, BackgroundColor3 = color, Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h) })
	new("UICorner", f, { CornerRadius = UDim.new(0, 6) })
	return f
end

-- ================================================================ the window
-- a phone (2026-12-01) lays the yard out for its own screen (UI.MenuSize): tabs and purse in the slim head, the boat and
-- the list on top, the details and the deal one short row below; the four labels round the boat become one line under it
local W, H, PHONE = UI.MenuSize(1200, 712)
local win = UI.Window(gui, W, H, "Shipwright", nil, "Shipwright")
local root = win.Root
local body = win.Body   -- 1168 x 624 (a phone: W - 24 x H - 58)

-- ---------------------------------------------------------------- tabs, and the purse left of them
local TABS = { { "Boats", "Boats" }, { "Lanterns", "Lanterns" } }
local TAB_W, TAB_X, TAB_Y, TAB_H = 166, -60, 10, 40
if PHONE then TAB_W, TAB_X, TAB_Y, TAB_H = 128, -58, 2, 46 end   -- a phone: in the head row, left of the close button
local tabButtons: { [string]: TextButton } = {}
for i, t in TABS do
	local b = UI.DarkButton(root, t[2])
	b.Name, b.TextSize = "Tab" .. t[1], 17
	b.AnchorPoint, b.Position, b.Size = Vector2.new(1, 0), UDim2.new(1, TAB_X - (#TABS - i) * (TAB_W + 8), 0, TAB_Y), UDim2.fromOffset(TAB_W, TAB_H)
	tabButtons[t[1]] = b
end
local PURSE_X = TAB_X - #TABS * (TAB_W + 8) - 14
local purse = UI.Label(root, "", 17, C.cream, F.Label, { Name = "Purse", AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, PURSE_X - 14, 0, TAB_Y + TAB_H / 2),
	Size = UDim2.fromOffset(120, 20), TextXAlignment = Enum.TextXAlignment.Right })
coin(root, UDim2.new(1, PURSE_X, 0, TAB_Y + TAB_H / 2 + 1))

-- ---------------------------------------------------------------- layout
local SW, SH = 724, 424        -- stage
local RX, RW = SW + 16, 1168 - SW - 16   -- right column (428)
local BY, BH = SH + 14, 624 - SH - 14    -- bottom row (186)
if PHONE then   -- the boat a wide strip beside the list, the details and the deal one short row under them
	local bw, bh = W - 24, H - 58
	RW = math.floor(bw * 0.45)
	SW, BH = bw - 10 - RW, 118
	SH = bh - 10 - BH
	RX, BY = SW + 10, SH + 10
end

local stage = panel("Stage", 0, 0, SW, SH, C.well)
local side = panel("Upgrades", RX, 0, RW, SH, C.deck)
side.BackgroundTransparency = 1   -- the cards lie straight on the window
local info = panel("Info", 0, BY, SW, BH, C.raised)
local deal = panel("Deal", RX, BY, RW, BH, C.raised)
for _, f in { stage, side, info, deal } do f.Parent = body end
for _, f in { stage, info, deal } do UI.Card(f) end

-- ================================================================ stage: the boat in 3D
local VW, VH = SW - 12, SH - 12
local vp = new("ViewportFrame", stage, { Name = "Preview", BackgroundTransparency = 1, Position = UDim2.fromOffset(6, 6), Size = UDim2.fromOffset(VW, VH),
	Ambient = Color3.fromRGB(205, 195, 180), LightColor = Color3.fromRGB(255, 236, 200), LightDirection = Vector3.new(-0.55, -1, -0.35) })
local vcam = new("Camera", vp, { FieldOfView = 30 })
vp.CurrentCamera = vcam

-- drag to rotate (mouse or touch) over the open stage
local dragPad = new("TextButton", stage, { Name = "DragPad", Text = "", AutoButtonColor = false, BackgroundTransparency = 1, Position = UDim2.fromOffset(6, 6),
	Size = UDim2.fromOffset(VW, VH) })

-- callouts: plain words beside the boat, each with a thin line to the part it names
local CW, CH = 190, 44
local TOP_Y, LOW_Y = 18, SH - 18 - CH
type Callout = { frame: Frame, button: TextButton, value: TextLabel, sub: TextLabel, line: Frame, dot: Frame, side: string }
local callouts: { [string]: Callout } = {}
local function callout(key: string, x: number, y: number, sideName: string)
	local f = new("Frame", stage, { Name = "Callout" .. key, BackgroundTransparency = 1, Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(CW, CH), ZIndex = 3 })
	local b = new("TextButton", f, { Name = "Hit", Text = "", AutoButtonColor = false, BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = 4 })
	local align = sideName == "L" and Enum.TextXAlignment.Left or Enum.TextXAlignment.Right
	local value = UI.Label(f, "", 17, C.cream, F.Label, { Size = UDim2.new(1, 0, 0, 22), TextXAlignment = align, TextTruncate = Enum.TextTruncate.AtEnd })
	local sub = UI.Label(f, "", 15, C.soft, F.Body, { Position = UDim2.fromOffset(0, 22), Size = UDim2.new(1, 0, 0, 18), TextXAlignment = align,
		TextTruncate = Enum.TextTruncate.AtEnd })
	local line = UI.Line(stage, 0, 0, 1, 1, C.soft, 0.55, 1)
	line.ZIndex = 2
	local dot = new("Frame", stage, { BackgroundColor3 = C.cream, AnchorPoint = Vector2.new(0.5, 0.5), Size = UDim2.fromOffset(5, 5), ZIndex = 2 })
	new("UICorner", dot, { CornerRadius = UDim.new(0.5, 0) })
	b.MouseEnter:Connect(function() tween(line, FAST, { BackgroundTransparency = 0 }) end)
	b.MouseLeave:Connect(function() tween(line, FAST, { BackgroundTransparency = 0.55 }) end)
	callouts[key] = { frame = f, button = b, value = value, sub = sub, line = line, dot = dot, side = sideName }
end
-- the bow points left (the stage sways the boat around a three-quarter view), so the bow parts sit on the left
callout("Lantern", 20, TOP_Y, "L")
callout("Anchor", 20, LOW_Y, "L")
callout("Rig", SW - 20 - CW, TOP_Y, "R")
callout("Storage", SW - 20 - CW, LOW_Y, "R")
-- (a phone: four labels would cover the boat; their values go in one line along the foot of the stage, see renderCallouts)
local specs = PHONE and UI.Label(stage, "", 15, C.soft, F.Body, { Name = "Specs", Position = UDim2.new(0, 10, 1, -26), Size = UDim2.new(1, -20, 0, 18),
	TextXAlignment = Enum.TextXAlignment.Center, TextTruncate = Enum.TextTruncate.AtEnd, ZIndex = 3 }) or nil

-- ================================================================ right column: the list
local list = new("ScrollingFrame", side, { Name = "List", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1),
	ScrollBarThickness = 4, ScrollBarImageColor3 = C.mute, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
	ScrollingDirection = Enum.ScrollingDirection.Y })
new("UIListLayout", list, { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder })
new("UIPadding", list, { PaddingRight = UDim.new(0, 12) })

type Card = { b: TextButton, face: Frame, well: Frame, name: TextLabel, sub: TextLabel, detail: TextLabel, state: TextLabel, coin: Frame }
local cards: { [string]: Card } = {}
local CARD_H = PHONE and 64 or 92   -- a phone: lower cards, two in view
local PAD = PHONE and 8 or 10
local PIC = PHONE and Vector2.new(64, 48) or Vector2.new(86, 72)
local TX = PAD + PIC.X + 12         -- where the card's text starts
local STATE_W = PHONE and 72 or 80
local function makeCard(key: string, order: number): Card
	local b = new("TextButton", list, { Name = key, Text = "", AutoButtonColor = false, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, CARD_H),
		LayoutOrder = order })
	local face = panel("Face", 0, 0, 0, 0, C.raised)
	face.AnchorPoint, face.Position, face.Size = Vector2.new(0.5, 0.5), UDim2.fromScale(0.5, 0.5), UDim2.fromScale(1, 1)
	face.Parent = b
	UI.Card(face)
	local well = new("Frame", face, { Name = "Well", BackgroundColor3 = C.well, Position = UDim2.fromOffset(PAD, PAD), Size = UDim2.fromOffset(PIC.X, PIC.Y) })
	new("UICorner", well, { CornerRadius = UDim.new(0, 3) })
	local name = UI.Label(face, "", PHONE and 17 or 18, C.cream, F.Title, { Name = "Title", Position = UDim2.fromOffset(TX, PHONE and 6 or 11),
		Size = UDim2.new(1, -(TX + PAD + STATE_W + 6), 0, PHONE and 21 or 24), TextTruncate = Enum.TextTruncate.AtEnd })
	local sub = UI.Label(face, "", PHONE and 15 or 16, C.soft, F.Body, { Name = "Sub", Position = UDim2.fromOffset(TX, PHONE and 27 or 37),
		Size = UDim2.new(1, -(TX + PAD), 0, PHONE and 16 or 18), TextTruncate = Enum.TextTruncate.AtEnd })
	local detail = UI.Label(face, "", PHONE and 15 or 16, WARN, F.Body, { Name = "Detail", Position = UDim2.fromOffset(TX, PHONE and 44 or 59),
		Size = UDim2.new(1, -(TX + PAD), 0, PHONE and 16 or 18), TextTruncate = Enum.TextTruncate.AtEnd })
	local state = UI.Label(face, "", PHONE and 15 or 16, C.soft, F.Label, { Name = "State", AnchorPoint = Vector2.new(1, 0), Size = UDim2.fromOffset(STATE_W, 20),
		TextXAlignment = Enum.TextXAlignment.Right })
	local disc = coin(face, UDim2.new(1, -PAD - 6, 0, PHONE and 18 or 25))
	UI.Hover(b, nil, face)
	b.MouseEnter:Connect(function() if not b:GetAttribute("Selected") then face.BackgroundColor3 = C.rim end end)
	b.MouseLeave:Connect(function() if not b:GetAttribute("Selected") then face.BackgroundColor3 = C.raised end end)
	local c = { b = b, face = face, well = well, name = name, sub = sub, detail = detail, state = state, coin = disc }
	cards[key] = c
	return c
end
-- the picked card is cream with ink text
local function paintCard(c: Card, on: boolean)
	if c.b:GetAttribute("Selected") ~= on then c.face.BackgroundColor3 = on and C.cream or C.raised end
	c.b:SetAttribute("Selected", on)
	c.name.TextColor3 = on and C.ink or C.cream
	c.sub.TextColor3 = on and C.inkSoft or C.soft
	c.detail.TextColor3 = on and C.bad or WARN
end
-- what the card says at its right: a price with a coin, or one quiet word
local function setState(c: Card, text: string, isPrice: boolean?)
	local on = c.b:GetAttribute("Selected") == true
	c.state.Text = text
	c.state.TextColor3 = on and C.ink or (isPrice and C.lamp or (text == "Locked" and C.mute or C.soft))
	c.coin.Visible = isPrice == true
	c.state.Position = UDim2.new(1, -PAD - (isPrice and 17 or 0), 0, PHONE and 7 or 14)
end

-- the real models on the cards. A still is made once and kept while the list is rebuilt
local pictures: { [string]: ViewportFrame } = {}
local function makePicture(key: string, well: Frame): ViewportFrame?
	local gear = RS:FindFirstChild("GearPreviews")
	local lanterns = gear and gear:FindFirstChild("Lantern")
	local boat = Previews:FindFirstChild(key)
	local src = boat or (lanterns and lanterns:FindFirstChild(key))
	if not src then return nil end
	local m = src:Clone() :: Model
	if boat then m:PivotTo(CFrame.new()) end
	local pic = UI.Picture(well, m, nil, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(PIC.X - 4, PIC.Y - 4) })
	local cam = pic.CurrentCamera
	if boat and cam then   -- a boat is long and low: fill the width, from the stage's three-quarter side, bow left
		local cf, size = m:GetBoundingBox()
		local wide, high = size.X * 0.88 + size.Z * 0.48, size.Y + (size.X * 0.48 + size.Z * 0.88) * 0.28
		local dist = math.max(high, wide * (PIC.Y - 4) / (PIC.X - 4)) * 0.54 / math.tan(math.rad(cam.FieldOfView / 2)) + size.X * 0.2
		cam.CFrame = CFrame.lookAt(cf.Position + Vector3.new(-0.48, 0.28, 0.88).Unit * dist, cf.Position)
	end
	return pic
end
local function loadPictures(keys: { string })
	for _, key in keys do
		local c = cards[key]
		if not c then continue end   -- the other tab was opened meanwhile
		if pictures[key] then
			pictures[key].Parent = c.well
		else
			local pic = makePicture(key, c.well)
			if pic then
				pictures[key] = pic
				task.wait()   -- one new model a frame, so opening the menu does not stutter
			end
		end
	end
end

-- ================================================================ bottom left: about the selection
-- (a phone: the name on top, the bars under it, the words to the right)
local infoName = UI.Label(info, "", PHONE and 18 or 24, C.cream, F.Title, { Position = UDim2.fromOffset(PHONE and 12 or 20, PHONE and 8 or 14),
	Size = UDim2.fromOffset(PHONE and 200 or 300, PHONE and 26 or 30), TextTruncate = Enum.TextTruncate.AtEnd })
local bars = {}
for i = 1, PHONE and 2 or 3 do   -- (a phone has the storage in the line under the boat)
	local f, set = UI.StatBar(info, "", { Position = PHONE and UDim2.fromOffset(12, 40 + (i - 1) * 38) or UDim2.fromOffset(20, 56 + (i - 1) * 40),
		Size = UDim2.fromOffset(PHONE and 196 or 290, 32) })
	-- lihfolk-ignore: findfirstchild-chain (UI.StatBar always makes its label first)
	bars[i] = { frame = f, set = set, label = f:FindFirstChildWhichIsA("TextLabel") :: TextLabel }
end
local infoDesc = UI.Label(info, "", PHONE and 15 or 17, C.soft, F.Body, { Position = UDim2.fromOffset(PHONE and 232 or 352, PHONE and 8 or 20),
	Size = PHONE and UDim2.new(1, -244, 1, -16) or UDim2.fromOffset(352, 148), TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top,
	TextTruncate = PHONE and Enum.TextTruncate.AtEnd or nil })

-- ================================================================ bottom right: requirements, price and the action
-- (a phone: the requirements down the left, the price over the button on the right)
local ACT_W = PHONE and 176 or 212
local REQ_POS = UDim2.fromOffset(PHONE and 12 or 20, PHONE and 10 or 16)
local REQ_SIZE = PHONE and UDim2.new(1, -(12 + 10 + ACT_W + 10), 0, 100) or UDim2.new(1, -40, 0, 84)
local reqBox = new("Frame", deal, { BackgroundTransparency = 1, Position = REQ_POS, Size = REQ_SIZE })
new("UIListLayout", reqBox, { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder })
-- an answer from the server takes the requirements' place for a few seconds
local msg = UI.Label(deal, "", PHONE and 15 or 17, C.cream, F.Body, { Position = REQ_POS, Size = REQ_SIZE, TextWrapped = true,
	TextYAlignment = Enum.TextYAlignment.Top, Visible = false })
local price = new("Frame", deal, { BackgroundTransparency = 1, AnchorPoint = PHONE and Vector2.new(1, 0) or Vector2.new(0, 1),
	Position = PHONE and UDim2.new(1, -10, 0, 26) or UDim2.new(0, 20, 1, -24), Size = UDim2.fromOffset(PHONE and ACT_W or 160, 30) })
new("UIListLayout", price, { FillDirection = Enum.FillDirection.Horizontal, VerticalAlignment = Enum.VerticalAlignment.Center, Padding = UDim.new(0, 10),
	HorizontalAlignment = PHONE and Enum.HorizontalAlignment.Center or Enum.HorizontalAlignment.Left, SortOrder = Enum.SortOrder.LayoutOrder })
local priceText = UI.Label(price, "", PHONE and 20 or 24, C.lamp, F.Title, { AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 30), LayoutOrder = 1 })
coin(price, UDim2.new()).LayoutOrder = 2

-- the one action: yellow for the main thing to do, plain for a second-hand one (recall)
local mainButton, plainButton = UI.DarkButton(deal, "", true), UI.DarkButton(deal, "")
for i, b in { mainButton, plainButton } do
	b.Name, b.TextSize, b.Visible = i == 1 and "Action" or "ActionPlain", PHONE and 17 or 18, false
	b.AnchorPoint, b.Position, b.Size = Vector2.new(1, 1), UDim2.new(1, PHONE and -10 or -16, 1, PHONE and -8 or -16), UDim2.fromOffset(ACT_W, PHONE and 52 or 48)
end
local actionOn = false
local function setAction(text: string, look: string)   -- look: main, plain, off (not possible now)
	actionOn = text ~= "" and look ~= "off"
	mainButton.Visible, plainButton.Visible = text ~= "" and look ~= "plain", text ~= "" and look == "plain"
	mainButton.Text, plainButton.Text = text, text
	mainButton:SetAttribute("Off", look == "off")
end


-- ================================================================ state
local page = "Boats"
local selBoat: string? = nil       -- the boat on the stage (and the selected card on Boats)
local selLantern: string? = nil    -- the selected card on Lanterns
local busy, loading = false, false
local confirmUntil, confirmWhat = 0, ""
local econ: { [string]: any } = { XP = 0, Found = {} }
local fishState: { [string]: any } = { Gear = table.clone(Gear.Starter), GearOwned = {}, Log = {}, Total = 0 }
local setOpen, render

local function money(): number
	local n = player:GetAttribute("Money")
	return typeof(n) == "number" and n or 0
end
local function level(): number return (Econ.LevelOf(econ.XP or 0)) end
local function stats() return { level = level(), found = econ.Found or {}, log = fishState.Log or {}, total = fishState.Total or 0 } end
local function ownedBoats(): { string } return (player:GetAttribute("OwnedBoats") or ""):split(",") end
local function owns(bt: string): boolean return table.find(ownedBoats(), bt) ~= nil end
local function atSea(bt: string?): boolean return bt ~= nil and player:GetAttribute("ActiveBoat") == bt end
local function fittedLantern(): string
	local id = player:GetAttribute("GearLantern")
	return typeof(id) == "string" and Gear.ById.Lantern[id] and id or (fishState.Gear or {}).Lantern or Gear.Starter.Lantern
end
local function ownsLantern(id: string): boolean
	return id == Gear.Starter.Lantern or table.find((fishState.GearOwned or {}).Lantern or {}, id) ~= nil
end
local function seatsOf(cfg: any): number return 1 + #(cfg.PassengerSeats or {}) end

-- every boat you own or the yard sells, in Order
local function boatList(): { string }
	local out = {}
	for bt, cfg in Configs do
		if type(cfg) == "table" and (owns(bt) or Econ.Boats[bt]) then table.insert(out, bt) end
	end
	table.sort(out, function(a, b) return (Configs[a].Order or 99) < (Configs[b].Order or 99) end)
	return out
end

-- standing at a counter that sells boats (the server checks the same 22 studs before it sells)
local function nearBoatSeller(): boolean
	local char = player.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	if not hrp then return false end
	for _, p in CS:GetTagged("MerchantPrompt") do
		local pages, at = p:GetAttribute("Pages"), p.Parent
		if typeof(pages) == "string" and table.find(pages:split(","), "Boats") and at and at:IsA("Attachment")
			and (at.WorldPosition - hrp.Position).Magnitude <= Econ.TradeRange then
			return true
		end
	end
	return false
end

local function clearMessage()
	msg:SetAttribute("Stamp", nil)
	msg.Visible, reqBox.Visible = false, true
end
local function setMessage(text: string?, isError: boolean?)
	msg.Text = text or ""
	msg.TextColor3 = isError and WARN or C.cream
	msg.Visible, reqBox.Visible = true, false
	local stamp = os.clock()
	msg:SetAttribute("Stamp", stamp)
	task.delay(4, function() if msg:GetAttribute("Stamp") == stamp then clearMessage() end end)
end

-- ================================================================ the 3D preview
local model: Model? = nil
local shownBoat: string? = nil
local anchors: { [string]: Vector3 } = {}          -- callout targets in the model's own space
local flameParts: { { part: BasePart, color: Color3 } } = {}
local yaw, yawVel, rise = 0.6, 0, 1
-- zoom: the mouse wheel or a pinch over the stage scales the camera's distance (1 = framed to fit)
local ZOOM_MIN, ZOOM_MAX = 0.45, 1.6
local zoom, zoomNow = 1, 1
local camLook, camDist = Vector3.zero, 20
local dragging, dragX, lastDrag = false, 0, 0

-- model space -> stage pixels (the viewport camera is a plain perspective camera)
local function project(p: Vector3): Vector2?
	local lp = vcam.CFrame:PointToObjectSpace(p)
	if lp.Z > -0.1 then return nil end
	local t = math.tan(math.rad(vcam.FieldOfView / 2))
	local sx = (lp.X / -lp.Z) / (t * VW / VH)
	local sy = (lp.Y / -lp.Z) / t
	return Vector2.new(6 + (0.5 + sx / 2) * VW, 6 + (0.5 - sy / 2) * VH)
end

local function tintLantern(item: any)
	for _, fp in flameParts do
		fp.part.Color = item and item.Color or fp.color   -- nil Color = the template's own warm flame
	end
end

local function showBoat(bt: string?)
	if bt == shownBoat then return end
	shownBoat = bt
	if model then model:Destroy() model = nil end
	table.clear(flameParts)
	local pv = bt and Previews:FindFirstChild(bt)
	if not pv then return end
	local m = pv:Clone() :: Model
	m:PivotTo(CFrame.new())
	m.Parent = vp
	model = m
	local cfg, root = Configs[bt], m:GetAttribute("RootFrame") :: CFrame   -- where the boat's own frame lies in the preview
	-- the lantern on its bow bracket, as BoatServer.rigLantern hangs it
	local gear = RS:FindFirstChild("GearPreviews")
	local lamps, arm = gear and gear:FindFirstChild("Lantern"), gear and gear:FindFirstChild("Lantern_Bracket")
	local lamp = lamps and lamps:FindFirstChild(Gear.Starter.Lantern)
	if lamp and arm then
		for _, n in { "Lantern_Metal", "Lantern_Glass", "Lantern_Flame" } do
			local old = m:FindFirstChild(n, true)
			if old then old:Destroy() end
		end
		local hang, P = root * CFrame.new(cfg.LanternMount), BoatFX.Pieces
		local l, b, stretch = lamp:Clone(), arm:Clone(), Vector3.new(1, cfg.LanternPostStretch, 1)
		l:PivotTo(hang * CFrame.new(P.Lantern_Metal.Center))
		b.Size = P.Lantern_Bracket.Size * stretch
		b.CFrame = hang * CFrame.Angles(0, math.rad(cfg.LanternBracketYaw), 0) * CFrame.new(P.Lantern_Bracket.Center * stretch) * BoatFX.MeshRot
		l.Parent, b.Parent = m, m
	end
	-- callout targets (preview space: bow towards -X)
	local hullInst = m:FindFirstChild("Hull", true)
	local hull = hullInst and hullInst:IsA("BasePart") and hullInst or nil
	local hc = hull and hull.Position or Vector3.zero
	local hs = hull and hull.Size or Vector3.new(12, 2, 5)
	local top = hc.Y + hs.Y / 2
	local function at(name: string): Vector3?
		local p = m:FindFirstChild(name, true)
		return p and p:IsA("BasePart") and p.Position or nil
	end
	anchors.Lantern = at("Lantern_Glass") or root * cfg.LanternTop
	anchors.Rig = at("Sail") or at("Oarlock_Port") or at("Engine") or at("EngineS") or at("Wheel") or Vector3.new(hc.X, top, 0)
	anchors.Storage = at("Lid") or root * cfg.PassengerSeats[1].Position
	anchors.Anchor = at("AnchorRing") or Vector3.new(hc.X - hs.X * 0.35, top, 0)
	for _, n in { "Lantern_Flame", "Lantern_Glass" } do
		local p = m:FindFirstChild(n, true)
		if p and p:IsA("BasePart") then table.insert(flameParts, { part = p, color = p.Color }) end
	end
	-- frame the boat in the middle of the stage (the callouts take the sides): fit its width and its height
	local cf, size = m:GetBoundingBox()
	local tanV = math.tan(math.rad(vcam.FieldOfView / 2))
	local tanH = tanV * (VW * 0.8) / VH
	local horiz, vert = math.max(size.X, size.Z), size.Y
	local dist = math.max((horiz / 2) / tanH, (vert / 2) / (tanV * 0.92)) + horiz * 0.1
	local look = Vector3.new(0, cf.Position.Y, 0)
	vcam.CFrame = CFrame.lookAt(look + Vector3.new(0, 0.3, 1).Unit * dist, look)
	camLook, camDist, zoom, zoomNow = look, dist, 1, 1
	-- on each side the label whose part sits higher on screen goes on top, so the two leader lines never cross
	local rest = CFrame.Angles(0, 0.5, 0)
	for _, pair in { { "Lantern", "Anchor", 20 }, { "Rig", "Storage", SW - 20 - CW } } do
		local a, b = project(rest * anchors[pair[1]]), project(rest * anchors[pair[2]])
		local aTop = not (a and b) or a.Y <= b.Y
		callouts[pair[1]].frame.Position = UDim2.fromOffset(pair[3], aTop and TOP_Y or LOW_Y)
		callouts[pair[2]].frame.Position = UDim2.fromOffset(pair[3], aTop and LOW_Y or TOP_Y)
	end
	rise = 0
	if page == "Lanterns" and selLantern then tintLantern(Gear.ById.Lantern[selLantern]) else tintLantern(Gear.ById.Lantern[fittedLantern()]) end
end

dragPad.InputChanged:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseWheel then
		zoom = math.clamp(zoom * (input.Position.Z > 0 and 0.88 or 1 / 0.88), ZOOM_MIN, ZOOM_MAX)
	end
end)
local pinchFrom = 1
UIS.TouchPinch:Connect(function(points, scale, _, state)
	if not win.IsOpen() or not points[1] then return end
	local a, sz = dragPad.AbsolutePosition, dragPad.AbsoluteSize
	local p = points[1]
	if state == Enum.UserInputState.Begin then
		if p.X < a.X or p.Y < a.Y or p.X > a.X + sz.X or p.Y > a.Y + sz.Y then pinchFrom = -1 return end
		pinchFrom = zoom
	elseif pinchFrom > 0 and scale > 0 then
		zoom = math.clamp(pinchFrom / scale, ZOOM_MIN, ZOOM_MAX)
		dragging = false   -- two fingers: zoom, not turn
	end
end)
dragPad.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		dragging, dragX, yawVel = true, input.Position.X, 0
	end
end)
UIS.InputChanged:Connect(function(input)
	if not dragging then return end
	if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
		local dx = input.Position.X - dragX
		dragX = input.Position.X
		yaw += dx * 0.012
		yawVel = dx * 0.6
		lastDrag = os.clock()
	end
end)
UIS.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then dragging = false end
end)

RunService.RenderStepped:Connect(function(dt)
	if not win.IsOpen() or not model then return end
	dt = math.min(dt, 0.1)
	local t = os.clock()
	if not dragging then
		yawVel *= math.exp(-dt * 3)
		yaw += yawVel * dt
		if t - lastDrag > 2.5 then   -- left alone: drift back to the three-quarter view, bow left, and sway gently
			local target = 0.5 + math.sin(t * 0.35) * 0.3
			local diff = (target - yaw + math.pi) % (2 * math.pi) - math.pi
			yaw += diff * (1 - math.exp(-dt * 1.2))
		end
	end
	rise = math.min(rise + dt / 0.7, 1)
	local e = 1 - (1 - rise) ^ 3   -- ease out: the boat surfaces into place
	local bob = (math.sin(t * 1.4) + 1) * 0.06 + (1 - e) * 1.6   -- settles into place on change
	if math.abs(zoom - zoomNow) > 1e-3 then
		zoomNow += (zoom - zoomNow) * (1 - math.exp(-dt * 10))
		vcam.CFrame = CFrame.lookAt(camLook + Vector3.new(0, 0.3, 1).Unit * camDist * zoomNow, camLook)
	end
	model:PivotTo(CFrame.new(0, bob, 0) * CFrame.Angles(math.sin(t * 1.1) * 0.03, yaw, math.sin(t * 0.9) * 0.02))
	local pivot = model:GetPivot()
	local k = math.max(stage.AbsoluteSize.X / SW, 0.01)   -- the window's scale: TextBounds is in screen pixels
	for key, c in callouts do
		local a = anchors[key]
		local p = a and project(pivot * a)
		local f = c.frame
		local textW = math.max(c.value.TextBounds.X, c.sub.TextBounds.X) / k + 10   -- the line starts where the words end
		local sx = c.side == "L" and f.Position.X.Offset + textW or f.Position.X.Offset + CW - textW
		local sy = f.Position.Y.Offset + (c.sub.Text == "" and 12 or 22)
		if p and (p.X < 6 or p.Y < 6 or p.X > VW + 6 or p.Y > VH + 6) then p = nil end   -- zoomed past the stage edge
		if not f.Visible then p = nil end   -- (a phone hides the labels)
		c.line.Visible, c.dot.Visible = p ~= nil, p ~= nil
		if p then
			UI.SetLine(c.line, sx, sy, p.X, p.Y)
			c.dot.Position = UDim2.fromOffset(p.X, p.Y)
		end
	end
end)

-- ================================================================ rendering
local function reqLine(text: string, ok: boolean?)
	UI.Label(reqBox, (ok and "✓  " or "") .. text, PHONE and 15 or 17, ok == nil and C.soft or (ok and C.leaf or WARN), F.Body, {
		Size = UDim2.new(1, 0, 0, PHONE and 16 or 20), TextWrapped = true, AutomaticSize = Enum.AutomaticSize.Y })
end
local function clearReq() for _, ch in reqBox:GetChildren() do if ch:IsA("TextLabel") then ch:Destroy() end end end

local function setBar(i: number, label: string, frac: number, text: string)
	if not bars[i] then return end
	bars[i].frame.Visible = true
	bars[i].label.Text = label
	bars[i].set(0, "")
	task.defer(bars[i].set, frac, text)
end

local function fillBoatCard(bt: string, c: Card)
	local cfg, listing = Configs[bt], Econ.Boats[bt]
	c.name.Text = cfg.DisplayName or bt
	c.sub.Text = string.format("%d seats, room for %d fish", seatsOf(cfg), cfg.Storage)
	c.detail.Text = ""
	if owns(bt) then
		setState(c, atSea(bt) and "At sea" or (player:GetAttribute("EquippedBoat") == bt and "Equipped" or "Owned"))
		return
	end
	local ok, lines = Econ.Check(listing and listing.Req, stats())
	for _, ln in lines do
		if not ln.Ok then c.detail.Text = ln.Text break end
	end
	if ok then setState(c, fmt(listing.Price), true) else setState(c, "Locked") end
end

local function lanternGoal(item: any): string
	local have, need = Gear.Progress(item, fishState.Log or {}, fishState.Total or 0)
	return Gear.Hint(item) .. (need > 1 and string.format("  (%d / %d)", have, need) or "")
end

local function fillLanternCard(item: any, c: Card)
	local own = ownsLantern(item.Id)
	c.name.Text = item.Name
	c.sub.Text = string.format("%d m into the fog, glow %.1fx", FCfg.Metres(item.Reach), item.Bright)
	c.detail.Text = own and "" or lanternGoal(item)
	setState(c, fittedLantern() == item.Id and "Fitted" or (own and "Owned" or "Locked"))
end

-- (re)builds the card list; `animate` slides the cards in one after another (tab change, opening)
local function buildList(animate: boolean)
	for _, pic in pictures do pic.Parent = nil end
	for _, c in cards do c.b:Destroy() end
	table.clear(cards)
	local keys = {}
	if page == "Boats" then
		keys = boatList()
	else
		for _, it in Gear.Items.Lantern do if ownsLantern(it.Id) then table.insert(keys, it.Id) end end   -- (2026-12-29, the user: only what you own)
	end
	for i, key in keys do
		local c = makeCard(key, i)
		c.b.Activated:Connect(function()
			clearMessage()
			if page == "Boats" then
				selBoat = key
				confirmUntil = 0
				if owns(key) and player:GetAttribute("EquippedBoat") ~= key then   -- the boat bell calls the boat picked here
					task.spawn(function() pcall(Request.InvokeServer, Request, "Equip", key) end)
				end
			else
				selLantern = key
			end
			render()
		end)
		if animate then
			c.face.Position = UDim2.new(0.5, 36, 0.5, 0)
			tween(c.face, TweenInfo.new(0.38, Enum.EasingStyle.Quart, Enum.EasingDirection.Out, 0, false, 0.05 + i * 0.05), { Position = UDim2.fromScale(0.5, 0.5) })
		end
	end
	list.CanvasPosition = Vector2.zero
	task.spawn(loadPictures, keys)
end

local function renderCallouts()
	local cfg = selBoat and Configs[selBoat]
	local lan = Gear.ById.Lantern[page == "Lanterns" and selLantern or fittedLantern()] or Gear.ById.Lantern[Gear.Starter.Lantern]
	for _, c in callouts do c.frame.Visible = cfg ~= nil and not PHONE end
	if not cfg then
		if specs then specs.Text = "" end
		return
	end
	local function say(key: string, value: string, sub: string?) callouts[key].value.Text, callouts[key].sub.Text = value, sub or "" end
	local wind = cfg.SailBonus and string.format("+%d%% in a fair wind", math.floor(cfg.SailBonus * 100 + 0.5)) or nil
	say("Rig", cfg.Drive == "Motor" and (cfg.RigName or "Engine") or (cfg.SailBonus and "Sail" or "Oars"), wind)
	say("Lantern", lan.Name, string.format("%d m into the fog", FCfg.Metres(lan.Reach)))
	say("Storage", model and model:GetAttribute("StorageKind") or "Chest", string.format("%d fish", cfg.Storage))
	say("Anchor", string.format("%d m anchor rope", FCfg.Metres(cfg.AnchorMaxDepth or 70)))
	if specs then
		specs.Text = table.concat({ callouts.Rig.value.Text, callouts.Storage.sub.Text, callouts.Anchor.value.Text, callouts.Lantern.value.Text }, ", ")
	end
end

local MAX_STORAGE = 1
for _, c in Configs do MAX_STORAGE = math.max(MAX_STORAGE, type(c) == "table" and c.Storage or 0) end
local function renderBoatPanels()
	local bt = selBoat
	local cfg = bt and Configs[bt]
	clearReq()
	if not cfg then
		infoName.Text, infoDesc.Text = "No boat yet", ""
		price.Visible = false
		setAction("", "off")
		return
	end
	local ui = cfg.UiStats or {}
	infoName.Text = cfg.DisplayName or bt
	infoDesc.Text = cfg.Description or ""
	local own, sea = owns(bt), atSea(bt)

	local listing = Econ.Boats[bt]
	if own then
		price.Visible = false
		reqLine(string.format("%d seats", seatsOf(cfg)))
		if model and model:GetAttribute("Cabin") then reqLine("Cabin below deck") end
		setAction(loading and (sea and "Recalling" or "Launching") or (sea and "Recall" or "Launch"), loading and "off" or (sea and "plain" or "main"))
	else
		local ok, lines = Econ.Check(listing and listing.Req, stats())
		for _, ln in lines do reqLine(ln.Text, ln.Ok) end
		local near = nearBoatSeller()
		-- shortcut: names the two boat sellers by hand (the market stopped selling boats 2026-12-08); a third one goes here too
		if ok and not near then reqLine("Sold by Jory on the harbour jetty and Odalys on Greywacke.") end
		price.Visible = listing ~= nil
		priceText.Text = listing and fmt(listing.Price) or ""
		priceText.TextColor3 = listing and money() >= listing.Price and C.lamp or WARN
		local sure = os.clock() < confirmUntil and confirmWhat == bt
		if not listing then setAction("", "off")
		elseif not ok then setAction("Locked", "off")
		elseif money() < listing.Price then setAction("Not enough coins", "off")
		elseif not near then setAction("Buy", "off")   -- (the line above says where)
		else setAction(sure and "Confirm" or "Buy", "main") end
	end
	setBar(1, "Speed", ui.Speed or 0, string.format("%d", math.floor((ui.Speed or 0) * 10 + 0.5)))
	setBar(2, "Handling", ui.Handling or 0, string.format("%d", math.floor((ui.Handling or 0) * 10 + 0.5)))
	setBar(3, "Storage", cfg.Storage / MAX_STORAGE, string.format("%d fish", cfg.Storage))
end

local MAX_RANGE, MAX_BRIGHT = 1.6, 1.4
for _, it in Gear.Items.Lantern do MAX_RANGE, MAX_BRIGHT = math.max(MAX_RANGE, it.Reach), math.max(MAX_BRIGHT, it.Bright) end
local function renderLanternPanels()
	local item = Gear.ById.Lantern[selLantern or ""]
	clearReq()
	if not item then return end
	infoName.Text = item.Name
	infoDesc.Text = "Hangs from the bow of every boat you launch. Lit, it carries you past the edge of the chart, into the fog."
	local own, fitted = ownsLantern(item.Id), fittedLantern() == item.Id
	if item.Unlock then reqLine(lanternGoal(item), own) end
	price.Visible = false
	setAction(fitted and "Fitted" or (own and "Fit lantern" or "Locked"), own and not fitted and "main" or "off")
	setBar(1, "Reach", item.Reach / MAX_RANGE, string.format("%d m", FCfg.Metres(item.Reach)))
	setBar(2, "Glow", item.Bright / MAX_BRIGHT, string.format("%.1fx", item.Bright))
	if bars[3] then bars[3].frame.Visible = false end
end

render = function()
	if not win.IsOpen() then return end
	purse.Text = fmt(money())
	for name, b in tabButtons do b:SetAttribute("Selected", name == page) end
	-- keep selections valid
	local boats = boatList()
	if not (selBoat and table.find(boats, selBoat)) then
		local eq = player:GetAttribute("EquippedBoat")
		selBoat = (typeof(eq) == "string" and table.find(boats, eq)) and eq or boats[1]
	end
	if not (selLantern and Gear.ById.Lantern[selLantern]) then selLantern = fittedLantern() end
	-- cards
	for key, c in cards do
		paintCard(c, key == (if page == "Boats" then selBoat else selLantern))
		if page == "Boats" then fillBoatCard(key, c) else fillLanternCard(Gear.ById.Lantern[key], c) end
	end
	showBoat(selBoat)
	tintLantern(Gear.ById.Lantern[page == "Lanterns" and selLantern or fittedLantern()])
	renderCallouts()
	if page == "Boats" then renderBoatPanels() else renderLanternPanels() end
end

local function setPage(p: string, animate: boolean?)
	if p ~= page or animate then
		page = p
		confirmUntil = 0
		buildList(true)
	end
	render()
end
for name, b in tabButtons do b.Activated:Connect(function() clearMessage(); setPage(name) end) end
callouts.Lantern.button.Activated:Connect(function() selLantern = fittedLantern(); setPage("Lanterns") end)
callouts.Rig.button.Activated:Connect(function() setPage("Boats") end)
callouts.Storage.button.Activated:Connect(function() setPage("Boats") end)
callouts.Anchor.button.Activated:Connect(function() setPage("Boats") end)

-- ================================================================ the action button
local function act()
	if busy or not actionOn then return end
	if page == "Lanterns" then
		local id = selLantern
		if id and ownsLantern(id) and fittedLantern() ~= id then
			fishing:FireServer("Gear", "Lantern", id)
		end
		return
	end
	local bt = selBoat
	if not bt then return end
	if owns(bt) then   -- launch / recall (BoatRequest, unchanged)
		busy, loading = true, true
		render()
		local what = atSea(bt) and "Recall" or "Launch"
		local ok, res, text = pcall(function() return Request:InvokeServer(what, bt) end)
		busy, loading = false, false
		if not ok then setMessage("Something went wrong. Try again.", true) elseif not res or what == "Launch" then setMessage(text, not res) end
		render()
		if ok and res and what == "Launch" then
			task.delay(0.9, function() if player:GetAttribute("ActiveBoat") == bt then setOpen(false) end end)
		end
		return
	end
	-- buying: two clicks ("Confirm" for 3 s), like the merchant
	if not (os.clock() < confirmUntil and confirmWhat == bt) then
		confirmUntil, confirmWhat = os.clock() + 3, bt
		task.delay(3.05, render)
		render()
		return
	end
	confirmUntil = 0
	busy = true
	setAction("Buying", "off")
	local ok, res, text = pcall(function() return econRequest:InvokeServer("BuyBoat", bt) end)
	busy = false
	if ok and res then
		setMessage((Configs[bt].DisplayName or bt) .. " is yours.")
	else
		setMessage(ok and text or "Something went wrong. Try again.", true)
	end
	render()
end
mainButton.Activated:Connect(act)
plainButton.Activated:Connect(act)

-- ================================================================ open / close
function setOpen(v: boolean)
	if v == win.IsOpen() then return end
	if v then UI.CloseOthers("BoatMenu") end   -- one main menu at a time
	win.SetOpen(v)
	if v then
		task.spawn(function()
			local ok, _, _, s = pcall(function() return econRequest:InvokeServer("State") end)
			if ok and typeof(s) == "table" then econ = s; render() end
		end)
		setPage(page, true)
	end
end
-- other scripts can open/close the menu: PlayerGui.BoatMenu.SetOpen:Fire(true/false)
local setOpenEvent = Instance.new("BindableEvent")
setOpenEvent.Name = "SetOpen"
setOpenEvent.Parent = gui
setOpenEvent.Event:Connect(setOpen)

tab.Activated:Connect(function() setOpen(not win.IsOpen()) end)
UIS.InputBegan:Connect(function(input, processed)
	if processed or UIS:GetFocusedTextBox() then return end
	if input.KeyCode == Enum.KeyCode.B then setOpen(not win.IsOpen()) end
end)

-- ================================================================ keep in sync with the server
local function refresh() if not loading then render() end end
player:GetAttributeChangedSignal("OwnedBoats"):Connect(function() if win.IsOpen() and page == "Boats" then buildList(false) end refresh() end)
for _, a in { "ActiveBoat", "EquippedBoat", "GearLantern", "Money", "XP" } do player:GetAttributeChangedSignal(a):Connect(refresh) end
econPush.OnClientEvent:Connect(function(kind, s)
	if kind == "State" and typeof(s) == "table" then econ = s; refresh() end
end)
local function apply(data: any)
	if typeof(data) ~= "table" then return end
	for _, k in { "Gear", "GearOwned", "Log", "Total" } do
		if data[k] ~= nil then fishState[k] = data[k] end
	end
	refresh()
end
logRemote.OnClientEvent:Connect(apply)
task.spawn(function()
	local ok, data = pcall(function() return logFn:InvokeServer() end)
	if ok then apply(data) end
end)
-- walking up to (or away from) the boat counter changes what the Buy button can do
task.spawn(function()
	local was = false
	while true do
		task.wait(0.5)
		if win.IsOpen() and page == "Boats" and selBoat and not owns(selBoat) then
			local near = nearBoatSeller()
			if near ~= was then was = near; refresh() end
		end
	end
end)

gui.Parent = player:WaitForChild("PlayerGui")