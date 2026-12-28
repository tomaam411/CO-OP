--!strict
-- CookingClient v2 (2026-11-26, vault "Cooking System"): the cook's side of the FISH & DINE kitchen (CookingServer),
-- the user's brief "Complete Realistic Drag-and-Interact Cooking System" (v1 in backups/cooking_v1).
--   * the kitchen board on the bar, laid out from the user's sketch (2026-11-26: the tabs | the big scroller | the
--     ingredients scroller | the filters; the recipe top right; the main button over the bar's right end): Pans & Pots /
--     Plates / Utensils | the kitchen's things | the cook's own food | My Fish / Vegetables / Fruits / Herbs / Spices.
--     Every card is dragged onto the counter (Cooking/Interact). The recipe menu before it is gone (2026-12-09, the user):
--     START COOKING opens the board on the first order taken; the recipe sheet's arrow steps through the others
--   * the camera: the counter seen at an angle (the room's CookCam -> CookLook), framed above the bar; close-ups for
--     cutting (square on to the food) and for the pan on the stove, eased between; other GUIs hidden while cooking
--   * the speedrun clock from START COOKING (server time), the best time, the doneness gauge of the pan in use
-- Cooking/FX animates everything for every player in the room; Cooking/Interact is the cook's hands.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local StarterGui = game:GetService("StarterGui")
local CAS = game:GetService("ContextActionService")
local PPS = game:GetService("ProximityPromptService")
local GuiService = game:GetService("GuiService")
local UIS = game:GetService("UserInputService")

local Cook = require(RS:WaitForChild("CookingConfig")) :: any
local Rules = require(RS:WaitForChild("CookingRules")) :: any
local Econ = require(RS:WaitForChild("EconomyConfig")) :: any
local UI = require(RS:WaitForChild("UITheme")) :: any
local Rarity = require(RS:WaitForChild("Rarity")) :: any
local FishCFG = require(RS:WaitForChild("FishConfig")) :: any
local FX =require(script.Parent:WaitForChild("Cooking"):WaitForChild("FX")) :: any
local Interact = require(script.Parent:WaitForChild("Cooking"):WaitForChild("Interact")) :: any
local Board = require(script.Parent:WaitForChild("Cooking"):WaitForChild("Board")) :: any
local fn = RS:WaitForChild(Cook.Remote) :: RemoteFunction
local push = RS:WaitForChild(Cook.Push) :: RemoteEvent
local holdEv = RS:WaitForChild(Cook.Hold) :: UnreliableRemoteEvent
local KIT = RS:WaitForChild("CookingKit")

local player = Players.LocalPlayer
local camera = workspace.CurrentCamera
local new = UI.New

local state: { [string]: any } = {}
local ctx: any = { cooking = false, room = nil, L = nil }

-- ================================================================ the GUI
-- phones (2026-12-01, the user: "test all guis on mobile and make it more clean"): fitted whole, the board fell to 55 % on
-- a landscape phone (9 pt card titles, 7 pt lines, 26 pt tabs). On a phone the board and its controls (the board, the tool
-- rack, LEAVE / RECIPES, the cooking level, the main button, the oven slips) live on a layer of their own at UI.PhoneScale,
-- laid out for the low screen: a thinner frame, square icon tabs (the sign names the picked one), the picture beside the
-- words on the cards. The recipe paper, clock, gauge and pantry keep the fit below. On desktop that layer is
-- root itself: nothing changes there.
local PHONE = UI.IsPhone()
local gui = new("ScreenGui", player:WaitForChild("PlayerGui"), { Name = "Cooking", ResetOnSpawn = false, DisplayOrder = 40,
	IgnoreGuiInset = true, ZIndexBehavior = Enum.ZIndexBehavior.Sibling, Enabled = false })
local root = new("Frame", gui, { Name = "Root", BackgroundTransparency = 1 })
local fit = new("UIScale", root)
local function refit()
	local v = camera.ViewportSize
	fit.Scale = math.clamp(math.min(v.X / 1280, v.Y / 760), 0.55, 1.15)
	root.Size = UDim2.fromOffset(v.X / fit.Scale, v.Y / fit.Scale)
end
refit()
camera:GetPropertyChangedSignal("ViewportSize"):Connect(refit)
-- the board's layer (phone: under root's paper, which keeps drawing over the board as on desktop)
local broot = PHONE and new("Frame", gui, { Name = "PhoneBoard", BackgroundTransparency = 1, ZIndex = 0,
	Size = UDim2.fromScale(1 / UI.PhoneScale, 1 / UI.PhoneScale) }) or root
local bfit = PHONE and new("UIScale", broot, { Scale = UI.PhoneScale }) or fit

-- the bar is a wooden recipe board (2026-11-27 visual rework, Cooking/Board): oak planks in a framed edge, a parchment sign
-- over each section, recipe / tool / fish cards pinned on as parchment, the ingredients on a pinned parchment sheet with
-- a slot each, wooden tabs left and right. Same columns, buttons and callbacks as before; only the look changed.
local H = PHONE and 102 or 284   -- (phone 2026-12-13: was 166; 2026-12-14: was 118, with its signs ~29 % of a landscape phone, now ~26 %)
local BAR_POS = PHONE and UDim2.new(0, 8, 1, -H - 4) or UDim2.new(0, 16, 1, -H - 10)
-- phone: a thinner frame on a board (Board.Board), its height goes to what's pinned on it
local function thinFrame(b: Frame, ins: Frame)
	-- lihfolk-ignore: findfirstchild-chain (Board.Board made Edge just now)
	local edge = b:FindFirstChild("Edge") :: ImageLabel
	edge.SliceScale = 0.32
	ins.Position, ins.Size = UDim2.fromOffset(20, 14), UDim2.new(1, -40, 1, -28)   -- (2026-12-14: 14 top / bottom, was 16: the cards keep their height)
end
local panel, inside = Board.Board(broot, "Panel", BAR_POS, PHONE and UDim2.new(1, -16, 0, H) or UDim2.new(1, -32, 0, H))
if PHONE then
	thinFrame(panel, inside)
	inside.Position, inside.Size = UDim2.fromOffset(10, 14), UDim2.new(1, -20, 1, -28)
end
Board.Image(panel, "Rope", { Name = "Rope", Position = PHONE and UDim2.fromOffset(-12, -16) or UDim2.fromOffset(-14, -16),
	Size = PHONE and UDim2.fromOffset(40, 40) or UDim2.fromOffset(62, 62), ZIndex = 9 })   -- (phone: smaller, clear of the first tab)
local cols = new("Frame", inside, { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) })
new("UIListLayout", cols, { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, PHONE and 8 or 16), SortOrder = Enum.SortOrder.LayoutOrder })
local function column(order: number, frac: number): Frame
	return new("Frame", cols, { BackgroundTransparency = 1, LayoutOrder = order, Size = UDim2.new(frac, -12, 1, 0) })
end
local RACK_W = PHONE and 120 or 300   -- the tool rack's own column (knife, salt, pepper), taken from the cards' share
local leftCol, mainCol, ingCol, catCol = column(1, 0.13), column(2, 0.47), column(4, 0.28), column(5, 0.12)
-- phone: the tab columns are fixed (icon tabs in two rows: 3 tool tabs 2 across, 5 food tabs 3 across), the cards and the
-- ingredient sheet split the remaining width, with 14 extra units for the wider pan cards.
if PHONE then
	leftCol.Size, catCol.Size = UDim2.new(0, 104, 1, 0), UDim2.new(0, 156, 1, 0)
	local reserved = (104 + 156 + RACK_W + 4 * 8) / 2
	mainCol.Size = UDim2.new(0.5, -reserved + 7, 1, 0)
	ingCol.Size = UDim2.new(0.5, -reserved - 7, 1, 0)
else
	mainCol.Size = UDim2.new(0.47, -12 - RACK_W - 16, 1, 0)
end
local rackCol = new("Frame", cols, { Name = "Rack", BackgroundTransparency = 1, LayoutOrder = 3, Size = UDim2.new(0, RACK_W, 1, 0) })
local function scroller(parent: Instance, pos: UDim2?, size: UDim2?): ScrollingFrame
	local sf = new("ScrollingFrame", parent, { BackgroundTransparency = 1, Position = pos or UDim2.fromOffset(0, 0), Size = size or UDim2.fromScale(1, 1),
		ScrollBarThickness = 6, ScrollBarImageColor3 = Board.Gold, ScrollingDirection = Enum.ScrollingDirection.X, BorderSizePixel = 0,
		CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.X, VerticalScrollBarInset = Enum.ScrollBarInset.None })
	local list = new("UIListLayout", sf, { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, PHONE and 10 or 16), SortOrder = Enum.SortOrder.LayoutOrder,
		VerticalAlignment = Enum.VerticalAlignment.Center })
	local px, py = PHONE and 8 or 12, PHONE and 6 or 12
	new("UIPadding", sf, { PaddingLeft = UDim.new(0, px), PaddingRight = UDim.new(0, px), PaddingTop = UDim.new(0, py), PaddingBottom = UDim.new(0, py) })
	if PHONE then   -- (under the layer's UIScale AutomaticCanvasSize came out short: the last card was cut and couldn't scroll into view)
		sf.AutomaticCanvasSize, sf.ScrollBarThickness = Enum.AutomaticSize.None, 4   -- (2026-12-14: was 8; its 4 px went to the lower tray's cards)
		local function canvas() sf.CanvasSize = UDim2.fromOffset(list.AbsoluteContentSize.X / bfit.Scale + 2 * px, 0) end
		list:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(canvas)
		canvas()
	end
	return sf
end
local cards = scroller(mainCol)
-- the ingredients: a parchment sheet pinned to the board, the slots on it
local ingSheet = Board.Image(ingCol, "Sheet", { Name = "Sheet", Position = UDim2.fromOffset(-4, PHONE and 2 or 4), Size = UDim2.new(1, 8, 1, PHONE and -2 or -4) }, 0.5)
Board.Pin(ingSheet, UDim.new(0, 18), PHONE and 9 or 14)
Board.Pin(ingSheet, UDim.new(1, -18), PHONE and 9 or 14)
local ingCards = PHONE and scroller(ingSheet, UDim2.fromOffset(6, 8), UDim2.new(1, -12, 1, -10)) or scroller(ingSheet, UDim2.fromOffset(8, 22), UDim2.new(1, -16, 1, -30))
-- the signs: the section's name on a parchment banner over the board's top edge (just the name: the user had the little
-- "what to do" lines beside them removed, 2026-11-27)
local mainPlaque, mainTitle = Board.Plaque(mainCol, "RECIPES", "Hat", PHONE and { Position = UDim2.fromOffset(4, -30), Size = UDim2.fromOffset(150, 28) }
	or { Position = UDim2.fromOffset(8, -58), Size = UDim2.fromOffset(250, 52) })
local ingPlaque, ingTitle = Board.Plaque(ingCol, "INGREDIENTS", "Crate", PHONE and { Position = UDim2.fromOffset(-14, -30), Size = UDim2.fromOffset(150, 28) }   -- (phone: clear of the recipe sheet's edge)
	or { Position = UDim2.fromOffset(4, -54), Size = UDim2.fromOffset(220, 46) })
if PHONE then   -- (phone: low signs, the name beside a smaller icon)
	-- lihfolk-ignore: findfirstchild-chain (Board.Plaque made its Icon just now)
	for _, p in { mainPlaque, ingPlaque } do (p:FindFirstChild("Icon") :: ImageLabel).Size = UDim2.fromOffset(32, 32) end
	for _, l in { mainTitle, ingTitle } do l.Position, l.Size = UDim2.fromOffset(28, 0), UDim2.new(1, -36, 1, -4) end
end
local CARD_H = PHONE and H - 44 or H - 50 - 24 - 8       -- the board's inside, less the scroller's padding and its bar (phone: 102 - 28 - 12 - 4 = 58)
local SLOT_H = PHONE and CARD_H - 12 or CARD_H - 42      -- an ingredient's place on the sheet (phone: 74 - 2 - 10 - 12 - 4 = 46: a 16 px name over the 22 px count)
local function setTitles(main: string, ing: string)
	mainTitle.Text, ingTitle.Text = main, ing
end

-- the carry zone over the bar (a plate with food dragged down here goes to the pass): a lit parchment notice
local carry = Board.Image(panel, "Sheet", { Name = "Carry", Size = UDim2.new(0.5, 0, 1, -40), Position = UDim2.new(0.25, 0, 0, 20), Visible = false,
	ZIndex = 20 }, 0.5)
TweenService:Create(Board.Image(carry, "Glow", { Position = UDim2.fromOffset(-26, -26), Size = UDim2.new(1, 52, 1, 52), ImageColor3 = Board.Gold }, 0.6),
	TweenInfo.new(0.9, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), { ImageTransparency = 0.5 }):Play()
Board.Icon(carry, "Bell", 54, { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(0.5, -96, 0.5, 0), ZIndex = 21 })   -- (just left of the words)
Board.Label(carry, "SERVE HERE", 34, Board.Ink, { Size = UDim2.fromScale(1, 1), TextXAlignment = Enum.TextXAlignment.Center, ZIndex = 21 })
for _, d in carry:GetDescendants() do if d:IsA("GuiObject") and d.ZIndex < 20 then d.ZIndex = 20 end end

local DARK = Color3.fromRGB(34, 20, 10)   -- the outline round lettering over the 3D view
-- lettering over the 3D view sits on a soft dark pill with a faint brass edge (2026-12-02: readable over any part of the
-- kitchen), as wide as its words; no pill while it is empty, and it fades with its words
local TextService = game:GetService("TextService")
-- how wide a centred pill may be without reaching the top-left buttons or the recipe paper (set once they exist, below)
local pillRoom: () -> number = function() return 780 end
local function pill(l: TextLabel, padX: number, maxW: number?): TextLabel
	local h0 = l.Size.Y.Offset
	-- maxW: a long line wraps instead of running under the top-left buttons and the recipe paper (as wide as its widest
	-- line: AutomaticSize X can't size wrapped text)
	if maxW then l.AutomaticSize, l.TextWrapped = Enum.AutomaticSize.Y, true else l.AutomaticSize, l.Size = Enum.AutomaticSize.X, UDim2.fromOffset(0, h0) end
	l.BackgroundColor3, l.BorderSizePixel = Color3.fromRGB(26, 15, 8), 0
	new("UICorner", l, { CornerRadius = UDim.new(1, 0) })
	new("UIPadding", l, { PaddingLeft = UDim.new(0, padX), PaddingRight = UDim.new(0, padX) })
	local edge = new("UIStroke", l, { ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Color = Board.Gold, Thickness = 1 })
	local function sync()
		if maxW then
			local room = math.min(maxW, pillRoom())
			local w = TextService:GetTextSize(l.Text, l.TextSize, l.Font, Vector2.new(room - 2 * padX, 1e4)).X
			l.Size = UDim2.fromOffset(math.ceil(w) + 2 * padX + 2, h0)
		end
		local k = l.Text == "" and 1 or l.TextTransparency
		l.BackgroundTransparency, edge.Transparency = 0.42 + 0.58 * k, 0.72 + 0.28 * k
	end
	l:GetPropertyChangedSignal("Text"):Connect(sync)
	l:GetPropertyChangedSignal("TextTransparency"):Connect(sync)
	sync()
	return l
end
-- (the hint line under the clock is gone: 2026-12-07, the user: "delete the navigation texts". The toast took its place)
local toast = pill(new("TextLabel", root, { Name = "Toast", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 70),
	Size = UDim2.fromOffset(900, 28), Font = Board.Font, TextSize = 19, TextColor3 = Board.Gold, TextStrokeColor3 = DARK,
	TextStrokeTransparency = 0.4, Text = "", TextTransparency = 1 }), 14, 780)
local toastToken = 0
local function notice(text: string, bad: boolean?)
	if not text or text == "" then return end
	toastToken += 1
	local mine = toastToken
	gui.Enabled = true
	toast.Text = text
	toast.TextColor3 = bad and Color3.fromRGB(255, 150, 130) or Board.Gold
	toast.TextTransparency = 0
	task.delay(2.6, function()
		if toastToken == mine then TweenService:Create(toast, TweenInfo.new(0.5), { TextTransparency = 1 }):Play() end
	end)
end

-- the speedrun clock, top centre
local clock = pill(new("TextLabel", root, { Name = "Clock", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 8),
	Size = UDim2.fromOffset(400, 40), Font = Board.Font, TextSize = 30, TextColor3 = Board.Gold, TextStrokeColor3 = DARK,
	TextStrokeTransparency = 0.3, Text = "" }), 18)
local clockSub = new("TextLabel", root, { Name = "ClockSub", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 50),
	Size = UDim2.fromOffset(400, 18), Font = Board.Font, TextSize = 15, TextColor3 = Board.Cream, TextStrokeColor3 = DARK, TextStrokeTransparency = 0.35, Text = "" })
-- (phone: the clock keeps root's fit, 0.55 on a landscape phone: the PAR / BEST line at 22 draws at 12 pt)
if PHONE then clockSub.Position, clockSub.Size, clockSub.TextSize = UDim2.new(0.5, 0, 0, 48), UDim2.fromOffset(400, 24), 22 end

-- the STOP bar (kid-friendly pass, 2026-12-04; the user's reference, read for the idea only: one sweep bar, a wide forgiving
-- zone, one big button). The bar runs raw .. as done as food gets (CookingConfig.Doneness.Cap: food left on the heat stops
-- there, never burnt); yellow = cooked (STOP lights up), orange = perfect. A spatula rides it at the least-done side.
-- The pans' parchment slip at the top and the ovens' slips use the same bar
local SPAN = Cook.Doneness.Cap
local function zoneTrack(parent: Instance, props: { [string]: any }, markH: number): (Frame, Frame)
	local D = Cook.Doneness
	local YELLOW, ORANGE, CREAM_M = Color3.fromRGB(246, 220, 128), Color3.fromRGB(238, 142, 52), Color3.fromRGB(255, 248, 232)
	local track = new("Frame", parent, { Name = "Track", BackgroundColor3 = Color3.fromRGB(222, 204, 178), BorderSizePixel = 0 })
	for k, v in props do (track :: any)[k] = v end
	new("UICorner", track, { CornerRadius = UDim.new(1, 0) })
	UI.Stroke(track, Board.Ink, 0, 1.5)
	for _, z in { { D.Good, SPAN, YELLOW, 2, "Good" }, { D.Perfect, D.Over, ORANGE, 3, "Perfect" } } do
		local f = new("Frame", track, { Name = z[5], BackgroundColor3 = z[3], BorderSizePixel = 0, Position = UDim2.fromScale(z[1] / SPAN, 0),
			Size = UDim2.fromScale((z[2] - z[1]) / SPAN, 1), ZIndex = z[4] })
		new("UICorner", f, { CornerRadius = UDim.new(1, 0) })
	end
	-- the spatula: a cream blade standing up out of the bar on a short handle (its origin = where it meets the bar's middle)
	local mark = new("Frame", track, { Name = "Spatula", AnchorPoint = Vector2.new(0.5, 0.5), BackgroundTransparency = 1, Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.fromOffset(2, 2), ZIndex = 6 })
	local handle = new("Frame", mark, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0.5, -markH * 0.2), Size = UDim2.fromOffset(5, markH * 0.75),
		BackgroundColor3 = CREAM_M, BorderSizePixel = 0, ZIndex = 6 })
	new("UICorner", handle, { CornerRadius = UDim.new(1, 0) })
	UI.Stroke(handle, Board.Ink, 0, 1.5)
	local blade = new("Frame", mark, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 0.5, -markH * 0.15), Size = UDim2.fromOffset(markH * 0.62, markH * 0.8),
		BackgroundColor3 = CREAM_M, BorderSizePixel = 0, ZIndex = 7 })
	new("UICorner", blade, { CornerRadius = UDim.new(0.3, 0) })
	UI.Stroke(blade, Board.Ink, 0, 1.8)
	new("Frame", blade, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.fromScale(0.5, 0.22), Size = UDim2.new(0, 2, 0.5, 0), BackgroundColor3 = Board.InkSoft,
		BorderSizePixel = 0, ZIndex = 8 })   -- (the slot down the blade)
	new("UIScale", mark)   -- (keyed hop when it reaches the orange)
	return track, mark
end

-- the pans' slip (phone: taller, the line may wrap onto two lines at 22, 12 pt at root's fit)
local gauge = Board.Image(root, "Sheet", { Name = "Doneness", Position = UDim2.new(0.5, -240, 0, 136), Size = PHONE and UDim2.fromOffset(480, 104)
	or UDim2.fromOffset(480, 84), Visible = false }, 0.4)
local _, gMark = zoneTrack(gauge, { Position = PHONE and UDim2.fromOffset(28, 76) or UDim2.fromOffset(28, 52), Size = UDim2.new(1, -56, 0, PHONE and 16 or 14) }, PHONE and 30 or 26)
local gLabel = Board.Label(gauge, "", 14, Board.Ink, { Position = UDim2.fromOffset(20, PHONE and 6 or 8), Size = UDim2.new(1, -40, 0, PHONE and 48 or 18),
	TextXAlignment = Enum.TextXAlignment.Center, TextScaled = true, TextWrapped = PHONE })
new("UITextSizeConstraint", gLabel, { MaxTextSize = PHONE and 22 or 15 })
local gaugeModel: Model? = nil

-- the oven panel (2026-11-30, cooking v5): one parchment slip per oven while a tray bakes in it, under the cooking level on
-- the left. The pans' STOP bar (2026-12-04: yellow cooked, orange perfect, the spatula = the tray's least-done side). One
-- plain line says what to do, the brass TAKE OUT (the oven's STOP) takes the tray out (or click the oven's door). Nothing
-- cooks on once it is out, nothing burns in it
local ovenRows: { any } = {}
local function ovenRow(k: number): any
	local r = ovenRows[k]
	if r then return r end
	-- (phone: a low slip on the board's layer, in the gap between the cooking level and the board's signs: the bar and the
	-- line beside a big TAKE OUT)
	local slip = Board.Image(broot, "Sheet", { Name = "Oven" .. k, Size = PHONE and UDim2.fromOffset(300, 58) or UDim2.fromOffset(340, 112), Visible = false }, 0.4)
	local title = Board.Label(slip, "", PHONE and 14 or 17, Board.Ink, { Position = PHONE and UDim2.fromOffset(12, 3) or UDim2.fromOffset(18, 10),
		Size = UDim2.new(1, PHONE and -24 or -36, 0, PHONE and 18 or 20), TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd })
	local _, mark = zoneTrack(slip, { Position = PHONE and UDim2.fromOffset(12, 27) or UDim2.fromOffset(18, 44),
		Size = PHONE and UDim2.new(1, -134, 0, 10) or UDim2.new(1, -36, 0, 14) }, PHONE and 12 or 22)
	local line = Board.Label(slip, "", PHONE and 14 or 15, Board.Ink, { Position = PHONE and UDim2.fromOffset(12, 39) or UDim2.fromOffset(18, 66),
		Size = PHONE and UDim2.new(1, -134, 0, 18) or UDim2.new(1, -150, 0, 40), TextXAlignment = Enum.TextXAlignment.Left, TextWrapped = true })
	if PHONE then   -- one line: the longest messages shrink a little instead of running out
		line.TextScaled = true
		new("UITextSizeConstraint", line, { MaxTextSize = 14, MinTextSize = 11 })
	end
	local take = Board.Button(slip, "TAKE OUT", nil, 15)
	take.AnchorPoint, take.Position, take.Size = Vector2.new(1, 0), UDim2.new(1, -14, 0, 60), UDim2.fromOffset(118, 40)
	if PHONE then take.Position, take.Size = UDim2.new(1, -8, 0, 9), UDim2.fromOffset(106, 40) end
	take.Activated:Connect(function() task.spawn(ctx.ask, "OvenOut", k) end)
	r = { slip = slip, title = title, mark = mark, line = line, take = take }
	ovenRows[k] = r
	return r
end

-- the cut's / the whisk's progress beside the work: a dark wooden track, the fill coloured by the pace
local cutBar = new("Frame", root, { Name = "CutBar", BackgroundColor3 = Color3.fromRGB(46, 28, 16), BackgroundTransparency = 0.05,
	AnchorPoint = Vector2.new(0.5, 1), Size = UDim2.fromOffset(120, 14), Visible = false, BorderSizePixel = 0 })
new("UICorner", cutBar, { CornerRadius = UDim.new(0, 7) })
UI.Stroke(cutBar, Color3.fromRGB(196, 150, 70), 0, 1.5)
local cutFill = new("Frame", cutBar, { BackgroundColor3 = Board.Gold, Size = UDim2.fromScale(0, 1), BorderSizePixel = 0 })
new("UICorner", cutFill, { CornerRadius = UDim.new(0, 7) })

-- the recipe, top right: a torn sheet of white paper (2026-11-27, the user: "display the cooking instructions as a
-- realistic-looking white piece of torn paper ... ONLY the recipe name at the top, the individual cooking steps
-- underneath"; a finished step turns green). A user-asked exception to the dark house style, like the quest notice.
-- The texture (assets/ui/recipe_paper_gen.py) is 9-sliced: its torn borders stay crisp whatever the list's height.
local PAPER_W = PHONE and 260 or 345   -- (phone 2026-12-13: narrower, it covered a fifth of the screen; folds below)
local PAPER_IMG = "rbxassetid://139947455528250"
local INK, INK_DONE = Color3.fromRGB(46, 40, 44), Color3.fromRGB(34, 128, 54)
local req = new("ImageLabel", root, { Name = "RecipePaper", BackgroundTransparency = 1, Image = PAPER_IMG, ScaleType = Enum.ScaleType.Slice,
	SliceCenter = Rect.new(64, 72, 448, 696), SliceScale = 0.6, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -14, 0, 18),   -- (18: the sheet's top, also below and in paperStep; was 58, a long recipe covered the MY FISH tab, 2026-12-10)
	Size = UDim2.fromOffset(PAPER_W, 0), AutomaticSize = Enum.AutomaticSize.Y, Rotation = 1.1 })
new("UIPadding", req, { PaddingLeft = UDim.new(0, 28), PaddingRight = UDim.new(0, 28), PaddingTop = UDim.new(0, 40), PaddingBottom = UDim.new(0, 44) })
new("UIListLayout", req, { Padding = UDim.new(0, 7), SortOrder = Enum.SortOrder.LayoutOrder })
local reqHeading = UI.Label(req, "", 34, INK, Enum.Font.PermanentMarker, { LayoutOrder = 0, Size = UDim2.new(1, 0, 0, 0),
	AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left })
-- the rule under the name is the progress (2026-12-02): it fills green as steps get done, "3 / 8" at its end (before the
-- recipe is started: how many steps it has)
local reqRule = new("Frame", req, { Name = "Progress", LayoutOrder = 1, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 22) })
local ruleTrack = new("Frame", reqRule, { BackgroundColor3 = INK, BackgroundTransparency = 0.72, BorderSizePixel = 0, AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.fromScale(0, 0.5), Size = UDim2.new(1, -78, 0, 4), Rotation = -0.6 })
new("UICorner", ruleTrack, { CornerRadius = UDim.new(1, 0) })
local ruleFill = new("Frame", ruleTrack, { BackgroundColor3 = Color3.fromRGB(70, 160, 66), BorderSizePixel = 0, Size = UDim2.fromScale(0, 1) })
new("UICorner", ruleFill, { CornerRadius = UDim.new(1, 0) })
local ruleCount = UI.Label(reqRule, "", 22, INK, Enum.Font.PatrickHand, { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.fromScale(1, 0.5),
	Size = UDim2.fromOffset(74, 24), TextXAlignment = Enum.TextXAlignment.Right, TextTransparency = 0.25 })
local reqList = new("Frame", req, { LayoutOrder = 2, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y })
new("UIListLayout", reqList, { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder })
-- a soft shadow under the sheet and a brass pin holding it up (siblings: the sheet's own list lays out its children)
local reqShadow = Board.Image(root, "Shadow", { Name = "PaperShadow", AnchorPoint = Vector2.new(1, 0), ImageTransparency = 0.4, Rotation = 1.1,
	ZIndex = 0, Visible = false }, 1)
local reqPin = Board.Image(root, "Pin", { Name = "PaperPin", AnchorPoint = Vector2.new(0.5, 0.5), Size = UDim2.fromOffset(26, 26), ZIndex = 3, Visible = false })
local function placePaperDecor()
	-- Use the resting tray edge even while it slides away during a drag.
	local k = (req:FindFirstChild("Shrink") or new("UIScale", req, { Name = "Shrink" })) :: UIScale
	local top, below = req.AbsolutePosition.Y, catCol.AbsolutePosition.Y
	if PHONE then below = broot.AbsolutePosition.Y + broot.AbsoluteSize.Y - (H + 4) * bfit.Scale end
	if catCol.AbsoluteSize.Y > 0 and below > top then
		local want = math.clamp((below - 6 - top) / math.max(req.AbsoluteSize.Y / k.Scale, 1), 0.6, 1)
		if math.abs(want - k.Scale) > 0.01 then k.Scale = want end
	end
	if PHONE then
		local fold = reqRule:FindFirstChild("Fold") :: TextButton?
		if fold then fold.Size = UDim2.new(1, 4, 0, math.ceil(45 / (fit.Scale * k.Scale))) end
	end
	local h = req.AbsoluteSize.Y / fit.Scale
	local dx = ctx.paperDX or 0   -- (stepped aside from a drag: ctx.paperStep)
	reqShadow.Position, reqShadow.Size = UDim2.new(1, -14 + 16 + dx, 0, 18 - 10), UDim2.fromOffset(PAPER_W * k.Scale + 28, h + 30)
	reqPin.Position = UDim2.new(1, -14 - PAPER_W * k.Scale / 2 + dx, 0, 18 + 20)
	reqShadow.Visible, reqPin.Visible = req.Visible and not PHONE, req.Visible   -- (phone: the sheet overlaps the board's signs, a shadow would darken them)
end
req:GetPropertyChangedSignal("AbsoluteSize"):Connect(placePaperDecor)
req:GetPropertyChangedSignal("Visible"):Connect(placePaperDecor)
catCol:GetPropertyChangedSignal("AbsolutePosition"):Connect(placePaperDecor)
task.spawn(function()   -- fetched now, so the sheet is there the first time a recipe is picked (not dark ink on nothing)
	pcall(function() game:GetService("ContentProvider"):PreloadAsync({ req }) end)
end)
-- phone: a wooden tab drawn as its icon alone (the board's tabs, whose sign names the picked one; the RECIPES book)
local function iconOnly(b: ImageButton)
	local t, icon = (b :: any).Text :: TextLabel, (b :: any).Icon :: ImageLabel
	t.Visible = false
	icon.AnchorPoint, icon.Position, icon.Size = Vector2.new(0.5, 0.5), UDim2.fromScale(0.5, 0.5), UDim2.fromOffset(22, 22)
end
local leave = Board.Tab(broot, "LEAVE", "Door", false)
leave.Name, leave.Position, leave.Size = "Leave", UDim2.fromOffset(14, 14), UDim2.fromOffset(136, 48)
if PHONE then   -- the row ends short of the pan's doneness gauge (Root's layer, top centre, drawn over this one)
	leave.Size = UDim2.fromOffset(136, 52)
end
panel.Visible, leave.Visible, req.Visible = false, false, false

-- the cooking level (2026-12-13, the user: the big COOKING LEVEL box goes): a small dark chip with a brass edge, the chef's
-- hat, the level and a thin XP line under it. Level-ups show their own notice, so it only says where the cook is now
local lvBox = new("Frame", broot, { Name = "CookLevel", BackgroundColor3 = Color3.fromRGB(26, 15, 8), BackgroundTransparency = 0.25,
	BorderSizePixel = 0, Size = PHONE and UDim2.fromOffset(76, 26) or UDim2.fromOffset(96, 30), Visible = false })
new("UICorner", lvBox, { CornerRadius = UDim.new(0, 8) })
new("UIStroke", lvBox, { Color = Board.Gold, Thickness = 1, Transparency = 0.45 })
Board.Icon(lvBox, "Hat", PHONE and 22 or 26, { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 3, 0.5, -1) })
local lvNum = Board.OnWood(Board.Label(lvBox, "", PHONE and 16 or 19, Board.Gold, { Name = "Level", Position = UDim2.fromOffset(PHONE and 26 or 30, 0),
	Size = UDim2.new(1, PHONE and -30 or -36, 1, -6), TextXAlignment = Enum.TextXAlignment.Center }))
local lvFill: Frame
do
	local track = new("Frame", lvBox, { Name = "XP", BackgroundColor3 = Color3.fromRGB(70, 44, 22), BorderSizePixel = 0, AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, PHONE and 26 or 30, 1, -4), Size = UDim2.new(1, PHONE and -32 or -38, 0, 3) })
	new("UICorner", track, { CornerRadius = UDim.new(1, 0) })
	lvFill = new("Frame", track, { BackgroundColor3 = Board.Gold, BorderSizePixel = 0, Size = UDim2.fromScale(0, 1) })
	new("UICorner", lvFill, { CornerRadius = UDim.new(1, 0) })
end
pillRoom = function(): number   -- (root space: the pills are centred on root)
	local s, x0 = fit.Scale, root.AbsolutePosition.X
	local w = root.AbsoluteSize.X / s
	local left, right = 0, req.Visible and (req.AbsolutePosition.X - x0) / s - (ctx.paperDX or 0) or w   -- (where it hangs)
	for _, b in { leave, lvBox } :: { GuiObject } do   -- (the level chip stands on LEAVE's row)
		if b.Visible then left = math.max(left, (b.AbsolutePosition.X + b.AbsoluteSize.X - x0) / s) end
	end
	return math.max(320, 2 * math.min(w / 2 - left, right - w / 2) - 24)
end
-- the top-left buttons and the level sit just under Roblox's own top bar (its menu / chat / mic buttons covered them:
-- this GUI ignores the inset), measured from the bar's real height
local function placeTopLeft()
	local top = GuiService:GetGuiInset().Y / bfit.Scale + 6
	leave.Position = UDim2.fromOffset(14, top)
	-- the level chip's place (one line to move it): on LEAVE's row, just right of it, centred on its height
	lvBox.Position = UDim2.fromOffset(14 + leave.Size.X.Offset + 8, top + (leave.Size.Y.Offset - lvBox.Size.Y.Offset) / 2)
	-- (a phone: beside LEAVE it would run under the doneness gauge on a narrow screen, so it goes just under LEAVE)
	if PHONE then lvBox.Position = UDim2.fromOffset(14, top + leave.Size.Y.Offset + 6) end
end
placeTopLeft()
camera:GetPropertyChangedSignal("ViewportSize"):Connect(placeTopLeft)
local function drawLevel()
	local lv = state.CookLv or 1
	local maxed = lv >= Cook.MaxCookLevel
	lvNum.Text = tostring(lv)
	lvFill.Size = UDim2.fromScale(maxed and 1 or math.clamp((state.CookInto or 0) / math.max(1, state.CookNeed or 100), 0, 1), 1)
end

-- ---------------------------------------------------------------- 3D pictures
local function picture(parent: Instance, obj: Instance, size: number, yaw: number?, zoom: number?, up: number?): ViewportFrame
	local vp = new("ViewportFrame", parent, { Name = "Pic", BackgroundTransparency = 1, Size = UDim2.fromOffset(size, size),
		Ambient = Color3.fromRGB(150, 140, 128), LightColor = Color3.fromRGB(255, 236, 210), LightDirection = Vector3.new(-0.4, -1, -0.5) })
	local m = obj:Clone()
	m.Parent = vp
	local cf, ext
	if m:IsA("Model") then cf, ext = m:GetBoundingBox() else cf, ext = (m :: BasePart).CFrame, (m :: BasePart).Size end
	local cam = new("Camera", vp, { FieldOfView = 30 })
	local r = ext.Magnitude * 0.5 / math.tan(math.rad(15)) * 1.05 / (zoom or 1)   -- (zoom > 1: fills more of the frame)
	local dir = (CFrame.Angles(0, yaw or 0.6, 0) * Vector3.new(0, up or 0.75, 1)).Unit   -- (up: steeper, for the sheet's flat little icons)
	cam.CFrame = CFrame.lookAt(cf.Position + dir * r, cf.Position)
	vp.CurrentCamera = cam
	return vp
end

local function kit(name: string): BasePart
	local p = KIT:FindFirstChild(name)
	assert(p and p:IsA("BasePart"), "CookingKit." .. name .. " missing")
	return p
end

-- ---------------------------------------------------------------- cards
-- a card pinned to the board (2026-11-27 visual rework; 2026-12-02 "collectible" look): cream card stock in an inked double
-- border with a brass pin, the thing's 3D picture large on a soft light (a fish's in its rarity's colour), its name in
-- bold ink, the small lines under it in Builder Sans. opts:
--   slot = an ingredient's place on the inventory sheet (no pin, smaller type); h = its height; foot = room for a button
--   badge (+ badgeIcon, badgeColor, badgeTop) = a pill on the picture's corner (stock, weight, par / best, steps done)
--   tag = how it is cooked, a brass tag on the picture; stars = the stars won, over the picture's foot
--   lock = a padlock over the picture; rarity + rarityName = the fish's tier under its name
--   need = a rich-text line of what a recipe needs (green: in stock, red: out); mark = "have" / "missing": a ring and a
--   corner marker on an ingredient the picked recipe needs
-- Selected = the gold glow + seal; dim = locked / none left (darker card, faded picture). Hover lifts and brightens it.
-- onPress: the card was pressed (a drag starts there); onClick: it was clicked
local WARM = Color3.fromRGB(255, 222, 160)   -- the light behind food and tools
-- a card's look updater (card) and, on the board's columns, how to bring it up to date (column); both dropped when it goes
local cardLook: { [Instance]: (m: { [string]: any }, dimmed: boolean?) -> () } = {}
local refresh: { [Instance]: () -> () } = {}
local function card(parent: Instance, w: number, title: string, sub: string?, obj: Instance?, onClick: (() -> ())?, selected: boolean?,
	dim: boolean?, order: number?, onPress: (() -> ())?, opts: { [string]: any }?): ImageButton
	local o = opts or {}
	local slot = o.slot == true
	local h = o.h or (slot and SLOT_H or CARD_H)
	-- phone: the picture on the left, the name and its lines beside it (the low board has no height for picture over name);
	-- a foot (the pantry's BUY) then runs under the words, beside the picture. The small slots too (2026-12-13): their
	-- count / weight then sits under the name, never over the picture's edge
	local side = PHONE
	-- (a phone's small slot has no line to spare for the tier's name: a dot in its colour, in the corner)
	local tierName = not (PHONE and slot) and o.rarityName or nil
	local b = new("ImageButton", parent, { Name = "Card", AutoButtonColor = false, Size = UDim2.fromOffset(w, h), LayoutOrder = order or 0 })
	Board.Apply(b, slot and "Slot" or "Card", slot and 0.42 or 0.4)
	b.ImageColor3 = Board.Rest
	local vp: ViewportFrame? = nil
	if not slot then Board.Pin(b, UDim.new(0.5, 0), 10) end
	local top = side and 6 or (slot and 8 or 20)
	local nameH, subH, tierH = slot and 17 or 21, PHONE and 16 or (slot and 15 or 17), slot and 15 or 17
	local below = (sub and subH or 0) + (tierName and tierH or 0) + (o.need and 32 or 0)
	local pic = side and h - 2 * top or math.max(40, math.min(w - (slot and 14 or 20), h - top - nameH - below - 10 - (o.foot or 0)))
	local mid = side and UDim.new(0, top + pic / 2) or UDim.new(0.5, 0)   -- the picture's centre line across
	if obj or o.picFn then   -- (picFn: a picture of its own, the recipe cards' fixed dish camera)
		Board.Spot(b, o.rarity or WARM, o.rarity and 0.45 or 0.35, { Position = UDim2.new(mid, UDim.new(0, top + pic * 0.5)),
			Size = UDim2.fromOffset(pic * 1.15, pic * 1.05) })
		if o.picFn then   -- a soft round shadow on the card under the dish
			local sh = new("Frame", b, { Name = "Shade", BackgroundColor3 = Color3.fromRGB(120, 84, 48), BackgroundTransparency = 0.82,
				BorderSizePixel = 0, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(mid, UDim.new(0, top + pic * 0.62)), Size = UDim2.fromOffset(pic * 0.86, pic * 0.42),
				ZIndex = 1 })
			new("UICorner", sh, { CornerRadius = UDim.new(1, 0) })
		end
		local v = o.picFn and o.picFn(b, pic) or picture(b, obj :: Instance, pic, nil, o.zoom or (slot and 1.2 or 1.25))
		v.AnchorPoint, v.Position = Vector2.new(0.5, 0), UDim2.new(mid, UDim.new(0, top))
		v.ZIndex = 2
		vp = v
	end
	if o.tag then   -- how it is cooked, a small brass tag on the picture's top left corner
		-- (phone: its bottom left corner, the picked seal covers the top right there)
		Board.Badge(b, o.tag, { AnchorPoint = Vector2.new(0, 0), Position = side and UDim2.fromOffset(8, top + pic - 22) or UDim2.fromOffset(8, top),
			ZIndex = 4 })
	end
	local y = top + pic + 2
	local words: Instance = b   -- where the name and its lines go (phone: a column beside the picture, centred top to bottom)
	if side then
		words = new("Frame", b, { Name = "Words", BackgroundTransparency = 1, ZIndex = 3, Position = UDim2.fromOffset(top + pic + 8, 4),
			Size = UDim2.new(1, -(top + pic + 14), 1, -8 - (o.foot or 0) - (slot and 22 or 0)) })   -- (a slot: its count pill under the words)
		new("UIListLayout", words, { SortOrder = Enum.SortOrder.LayoutOrder, VerticalAlignment = Enum.VerticalAlignment.Center, Padding = UDim.new(0, 3) })
	end
	local stars = o.stars and o.stars > 0 and ('<font color="#FFC844">' .. string.rep("★", o.stars) .. '</font><font color="#E8D8B6">'
		.. string.rep("★", 5 - o.stars) .. "</font>") or nil
	if stars and not side then   -- the stars won, over the picture's foot
		Board.Label(b, stars, 17, Board.Gold, { Name = "Stars", RichText = true, AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromOffset(10, top + pic + 1),
			Size = UDim2.fromOffset(96, 19), TextStrokeColor3 = Color3.fromRGB(70, 42, 20), TextStrokeTransparency = 0.35, ZIndex = 5 })
	end
	-- (phone: one line that shrinks, then ends "..."; it ran off the card wrapped)
	local name = Board.Label(words, title, slot and 15 or 17, Board.Ink, side and { Name = "Title", LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, slot and 16 or 19), TextScaled = true, TextTruncate = Enum.TextTruncate.AtEnd } or { Name = "Title", Position = UDim2.fromOffset(8, y),
		Size = UDim2.new(1, -16, 0, nameH), TextXAlignment = Enum.TextXAlignment.Center, TextScaled = true, TextTruncate = Enum.TextTruncate.AtEnd })
	new("UITextSizeConstraint", name, side and { MaxTextSize = slot and 14 or 16, MinTextSize = 9 } or { MaxTextSize = slot and 15 or 17, MinTextSize = slot and 11 or 12 })
	y += nameH
	if tierName then   -- the fish's rarity
		Board.Rarity(words, o.rarity, tierName, slot and 12 or 13, side and { LayoutOrder = 2, Size = UDim2.new(1, 0, 0, 15) }
			or { Position = UDim2.fromOffset(4, y), Size = UDim2.new(1, -8, 0, tierH) }, side)
		y += tierH
	elseif o.rarity then
		local dot = new("Frame", b, { Name = "RarityDot", BackgroundColor3 = o.rarity, BorderSizePixel = 0, AnchorPoint = Vector2.new(1, 0),
			Position = side and UDim2.fromOffset(top + pic, top) or UDim2.new(1, -6, 0, 7), Size = UDim2.fromOffset(10, 10), ZIndex = 5 })   -- (phone: the picture's corner, clear of the name)
		new("UICorner", dot, { CornerRadius = UDim.new(1, 0) })
		UI.Stroke(dot, Board.Ink, 0.3, 1)
	end
	if stars and side then
		Board.Label(words, stars, 16, Board.Gold, { Name = "Stars", LayoutOrder = 3, RichText = true, Size = UDim2.new(1, 0, 0, 18),
			TextStrokeColor3 = Color3.fromRGB(70, 42, 20), TextStrokeTransparency = 0.35 })
	end
	if sub then   -- (phone: two lines at most, shrinking to fit: "shake and toss" ran off the card)
		local sl = Board.Label(words, sub, PHONE and 14 or (slot and 13 or 14), o.subColor or Board.InkSoft, side and { Name = "Sub", LayoutOrder = 4,
			Size = UDim2.new(1, 0, 0, 24), TextWrapped = true, TextScaled = true, RichText = true, FontFace = Board.Text }   -- (2026-12-14: 24, was 28: two lines overflowed the 58 px card)
			or { Name = "Sub", Position = UDim2.fromOffset(6, y), Size = UDim2.new(1, -12, 0, subH), TextXAlignment = Enum.TextXAlignment.Center,
			TextTruncate = Enum.TextTruncate.AtEnd, RichText = true, FontFace = Board.Text })
		if side then new("UITextSizeConstraint", sl, { MaxTextSize = 13, MinTextSize = 9 }) end
		y += subH
	end
	if o.need then   -- what the recipe needs, each in green (in stock) or red (out), up to two lines
		Board.Label(words, o.need, 14, Board.InkSoft, side and { Name = "Need", LayoutOrder = 5, Size = UDim2.fromScale(1, 0),
			AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true, RichText = true, FontFace = Board.Text }
			or { Name = "Need", Position = UDim2.fromOffset(10, y), Size = UDim2.new(1, -20, 0, 32), TextXAlignment = Enum.TextXAlignment.Center,
			TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true, RichText = true, FontFace = Board.Text })
	end
	if o.lock then
		local lk = side and math.floor(pic * 0.7) or 52
		Board.Image(b, "Lock", { Name = "Lock", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(mid, UDim.new(0, top + pic * 0.5)), Size = UDim2.fromOffset(lk, lk), ZIndex = 4 })
	end
	if selected then
		Board.Selected(b)
		b.ImageColor3 = Board.Lit   -- (the halo lies over the card: a shade brighter keeps it clean)
	end
	if onClick or onPress then Board.Hover(b, 0.04) end   -- (before the dim look: Hover keeps the shade it finds as its rest)
	-- what can change without a rebuild (2026-12-10, the user: "everything blinks, the pictures load again" on every click):
	-- greyed out, the count pill, the need ring. A redraw for a new count or a new recipe calls this again on the same
	-- card (cardLook), so its 3D picture isn't made again (a new ViewportFrame draws a few frames too bright)
	local badgeAt = side and (slot and { AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromOffset(top + pic + 8, h - 4) }   -- (a slot: under its name)
		or o.badgeTop and { AnchorPoint = Vector2.zero, Position = UDim2.fromOffset(top + 3, top + 3) }
		or { AnchorPoint = Vector2.new(1, 1), Position = UDim2.fromOffset(top + pic - 2, top + pic + 2) })
		or { AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, -6, 0, top + pic + 2) }
	badgeAt.Name = "Count"
	local wasDim: boolean? = nil
	local function look(m: { [string]: any }, dimmed: boolean?)
		for _, n in { "Count", "Need", "NeedMark" } do
			local c = b:FindFirstChild(n)
			if c then c:Destroy() end
		end
		if (dimmed == true) ~= wasDim then   -- (only when it flips: a refresh while hovered would undo the hover's tint)
			wasDim = dimmed == true
			b:SetAttribute("Off", dimmed or nil)   -- (greyed: no hover lift, no tint)
			b.ImageColor3 = selected and Board.Lit or (dimmed and Board.Dim or Board.Rest)
			if vp then vp.ImageTransparency, vp.ImageColor3 = dimmed and 0.4 or 0, dimmed and Color3.fromRGB(180, 168, 150) or Color3.new(1, 1, 1) end
			name.TextColor3 = dimmed and Board.InkSoft or Board.Ink
		end
		if m.badge then Board.Badge(b, m.badge, badgeAt, m.badgeIcon, m.badgeColor, slot and (PHONE and 12 or 13) or nil) end
		if m.mark then   -- the picked recipe needs this: a gold ring and a tick, or red and "!" when there is none left
			local c = m.mark == "missing" and Board.Missing or Color3.fromRGB(226, 166, 44)
			local ring = new("Frame", b, { Name = "Need", BackgroundTransparency = 1, Position = UDim2.fromOffset(2, 2), Size = UDim2.new(1, -4, 1, -4), ZIndex = 5 })
			new("UICorner", ring, { CornerRadius = UDim.new(0, 8) })
			new("UIStroke", ring, { Color = c, Thickness = 2.5 })
			local dot = new("TextLabel", b, { Name = "NeedMark", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(10, 10), Size = UDim2.fromOffset(24, 24),
				BackgroundColor3 = c, Text = m.mark == "missing" and "!" or "✓", Font = Board.Font, TextSize = 17, TextColor3 = Color3.new(1, 1, 1), ZIndex = 6 })
			new("UICorner", dot, { CornerRadius = UDim.new(1, 0) })
			new("UIStroke", dot, { Color = Color3.fromRGB(56, 30, 12), Thickness = 1.5 })
		end
	end
	look(o, dim)
	cardLook[b] = look
	b.Destroying:Connect(function() cardLook[b], refresh[b] = nil, nil end)
	name.ZIndex = 3
	if onClick then b.Activated:Connect(onClick) end
	if onPress then
		b.InputBegan:Connect(function(input: InputObject)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then onPress() end
		end)
	end
	return b
end

local function ask(op: string, ...: any): (boolean, any, any)
	local ok, a, b = fn:InvokeServer(op, ...)
	if op ~= "Move" and op ~= "Grab" and op ~= "Toss" and op ~= "Season" and op ~= "Swirl" and op ~= "CutStart" and op ~= "CutDone" and op ~= "Arrange" then
		if not ok and typeof(a) == "string" and a ~= "" then notice(a, true)
		elseif ok and typeof(a) == "string" and a ~= "" and op == "Buy" then notice(a) end
	end
	return ok, a, b
end

-- (the recipe menu is gone, 2026-12-09, the user: "completely remove this gui": START COOKING opens the kitchen board on the
-- first order taken, and the recipe sheet's arrow steps through the others; backups: scratchpad, vault "Cooking System")
local toolCat = Cook.ToolCats[1]  -- the board's big scroller
local foodCat = "My Fish"         -- the board's ingredients scroller
local redraw: () -> ()
-- the recipe sheet's done steps for this go at the recipe (sticky: drawReq), read by the recipe cards' progress too
local doneRun, doneSteps = "", {} :: { [string]: boolean }

local function clear(sf: Instance)
	for _, c in sf:GetChildren() do
		if c:IsA("GuiObject") then c:Destroy() end
	end
	if sf:IsA("ScrollingFrame") then sf.CanvasPosition = Vector2.zero end
end

-- the tabs' icons (atlas names, Cooking/Board)
local TAB_ICON = { ["My Fish"] = "Fish", Recipes = "Book", ["Pans & Pots"] = "Pan", ["Boards & Plates"] = "Plate", Utensils = "Whisk",
	Vegetables = "Carrot", Fruits = "Lemon", Herbs = "Leaf", Spices = "Shaker" }

-- ---------------------------------------------------------------- what the picked recipe needs (2026-12-02)
-- The recipe being looked at (the recipe menu: the picked card; the kitchen: the dish being cooked) marks what it needs
-- everywhere: its card lists the ingredients in green (in stock) or red (out), the ingredient and tool cards it needs get
-- a ring, and a tab holding one of them gets a pip (red when something in it has run out). Looks only.
local function pickedNeeds(): ({ [string]: boolean }, any?)
	local r = state.Recipe and Cook.RecipeById[state.Recipe]
	local set = {}
	if r then for _, id in Cook.NeedsOf(r) do set[id] = true end end
	return set, r
end
local function hasFishFor(r: any): boolean
	for _, f in state.Fish or {} do
		if Cook.FishFits(r, f.Sp, FishCFG.Species[f.Sp]) then return true end
	end
	return false
end
local function stock(id: string): number return state.Pantry and state.Pantry[id] or 0 end
local function toolNeeds(r: any?): { [string]: boolean }
	if not r then return {} end
	local t = { [r.Cookware] = true, [r.Serveware] = true, CuttingBoard = true }
	if r.Pre then t[r.Pre.In] = true end
	if r.Sauce then t.MixingBowl, t.Whisk = true, true end
	return t
end
-- a tab's pip: false = it holds something the recipe needs, true = and some of it has run out (nil: no pip)
local function tabPips(names: { string }, needs: { [string]: boolean }, r: any?): { [string]: boolean }
	local pips = {}
	if not r then return pips end
	for _, cat in names do
		if cat == "My Fish" then
			if r.Fish then pips[cat] = not hasFishFor(r) end
		else
			for id in needs do
				if Cook.IngredientById[id].Cat == cat then pips[cat] = pips[cat] == true or stock(id) == 0 end
			end
		end
	end
	return pips
end
-- a column of wooden tabs; the picked one is the honey plank, nudged out toward the cards. A newly picked tab slides out
-- with its inlay drawing in (once: lastPick remembers each column's pick, a redraw of the same pick doesn't replay it)
local lastPick: { [Instance]: string } = {}
local function sideButtons(parent: Instance, names: { string }, selected: string, onPick: (string) -> (), pips: { [string]: boolean }?)
	if lastPick[parent] == selected and parent:FindFirstChild("Tab") then   -- the same pick: only the pips change (rebuilt, the
		for _, b in parent:GetChildren() do                                    -- picked tab's glow restarted bright: a flash per click)
			local tab = b:GetAttribute("Tab")
			if tab then
				local old = b:FindFirstChild("Pip")
				if old then old:Destroy() end
				if pips and pips[tab] ~= nil then Board.Pip(b :: GuiObject, pips[tab]) end
			end
		end
		return
	end
	clear(parent)
	local fresh = lastPick[parent] ~= selected
	lastPick[parent] = selected
	local n, gap = #names, 8
	for i, name in names do
		local on = name == selected
		local b = Board.Tab(parent, name:upper(), TAB_ICON[name], on)
		b:SetAttribute("Tab", name)
		if PHONE then   -- a grid of square icon tabs in two rows (2026-12-13: three rows on the low tray were 20 pt to tap); the sign over the cards names the picked one
			local across = math.max(1, math.ceil(n / 2))
			local c, r = (i - 1) % across, (i - 1) // across
			-- Two rows of 52 units use the tray border as touch padding.
			b.Size = UDim2.fromOffset(52, 52)
			b.Position = UDim2.new(0, c * 52, 0.5, (r - 1) * 52)
			iconOnly(b)
		else
			b.Size = UDim2.new(1, 0, 1 / n, -gap * (n - 1) / n)
			b.Position = UDim2.new(0, on and 6 or 0, (i - 1) / n, gap * (i - 1) / n)
		end
		if pips and pips[name] ~= nil then Board.Pip(b, pips[name]) end
		if on and fresh then
			Board.TabEnter(b)
			if not PHONE then
				local to = b.Position
				b.Position = UDim2.new(0, 0, to.Y.Scale, to.Y.Offset)
				TweenService:Create(b, TweenInfo.new(0.26, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Position = to }):Play()
			end
		end
		b.Activated:Connect(function() onPick(name) end)
	end
end

-- a column of cards is rebuilt only when what it lists changed; otherwise each card brings its look up to date (refresh)
local colSig: { [Instance]: string } = {}
local function column(sf: Instance, sig: string, build: () -> ())
	if colSig[sf] == sig then
		for _, c in sf:GetChildren() do
			local f = refresh[c]
			if f then f() end
		end
		return
	end
	colSig[sf] = sig
	clear(sf)
	build()
end

local function fishCards(parent: Instance, draggable: boolean, slot: boolean?, r: any?)
	local list = state.Fish or {}
	local rigs = RS:FindFirstChild("FishRigs")
	if #list == 0 then
		Board.Label(parent, "No fish to cook. Catch one first (locked fish stay out).", 17, slot and Board.InkSoft or Board.Cream,
			{ Size = UDim2.fromOffset(slot and 300 or 480, 40), TextWrapped = true })
	end
	for i, f in list do
		local ri = Rarity.Get(f.Rarity)
		-- (ringed only when the recipe wants a kind of fish: a shark, a deep one; any fish fits the rest)
		local function marks(rr: any?): { [string]: any }
			local fits = rr and rr.Fish and rr.FishKind and Cook.FishFits(rr, f.Sp, FishCFG.Species[f.Sp])
			return { badge = string.format("%.2f kg", f.Kg or 0), mark = fits and "have" or nil }
		end
		local m = marks(r)
		local b = card(parent, PHONE and (slot and 130 or 200) or (slot and 108 or 140), f.Name, nil, rigs and rigs:FindFirstChild(f.Sp), nil, false, false, i,
			draggable and function() Interact.FromMenu("Fish", f.Id, f.Sp) end or nil, { slot = slot, rarity = ri.Color, rarityName = ri.Name,
				badge = m.badge, mark = m.mark })
		refresh[b] = function()
			local _, rr = pickedNeeds()
			cardLook[b](marks(rr), false)
		end
	end
end

-- an ingredient's slot on the sheet: picture, name, the stock as a pill on the picture's corner (red when none left);
-- `need` = the picked recipe needs it
local function ingredientSlot(parent: Instance, it: any, order: number, onPress: () -> ())
	local function marks(): { [string]: any }
		local n, need = stock(it.Id), pickedNeeds()[it.Id]
		return { slot = true, badge = "x" .. n, badgeColor = n == 0 and Color3.fromRGB(255, 150, 130) or nil,
			mark = need and (n > 0 and "have" or "missing") or nil }
	end
	-- (a seasoning shows its jar; anything else its whole self from the cut kit)
	local vm = it.Spice and KIT:FindFirstChild(it.Id .. "Jar") or (KIT:FindFirstChild("Cuts") and (KIT :: any).Cuts:FindFirstChild(it.Id))
	local b = card(parent, PHONE and 116 or 108, it.Name, nil, vm, nil, false, stock(it.Id) == 0, order,
		function() if stock(it.Id) > 0 then onPress() end end, marks())   -- (none left: greyed, a press does nothing)
	refresh[b] = function() cardLook[b](marks(), stock(it.Id) == 0) end
end

local function drawMenu2()
	local needs, pr = pickedNeeds()
	local tools = toolNeeds(pr)
	local toolPips = {}
	for _, it in Cook.Items do
		if tools[it.Id] and table.find(Cook.ToolCats, it.Cat) then toolPips[it.Cat] = false end
	end
	sideButtons(leftCol, Cook.ToolCats, toolCat, function(cat)
		toolCat = cat
		redraw()
	end, toolPips)
	setTitles(toolCat:upper(), foodCat:upper())
	column(cards, toolCat .. "#" .. tostring(state.CookLv or 1), function()
		local i = 0
		for _, it in Cook.Items do
			if it.Cat == toolCat then
				i += 1
				local locked = (it.Level or 1) > (state.CookLv or 1)
				local b = card(cards, PHONE and 152 or 150, it.Name, locked and string.format("Cooking level %d", it.Level) or it.Sub, KIT:FindFirstChild(it.Id), nil, false, locked, i,
					not locked and function() Interact.FromMenu("Item", it.Id) end or nil, { lock = locked, subColor = locked and Board.Red or nil,
						mark = tools[it.Id] and not locked and "have" or nil })
				refresh[b] = function()
					local _, rr = pickedNeeds()
					cardLook[b]({ mark = toolNeeds(rr)[it.Id] and not locked and "have" or nil }, locked)
				end
			end
		end
	end)
	local fishIds = {}
	for _, f in (foodCat == "My Fish" and state.Fish or {}) :: { any } do table.insert(fishIds, tostring(f.Id)) end
	column(ingCards, foodCat .. "#" .. table.concat(fishIds, ","), function()
		if foodCat == "My Fish" then
			fishCards(ingCards, true, true, pr)
		else
			local i = 0
			for _, it in Cook.Ingredients do
				if it.Cat == foodCat then
					i += 1
					ingredientSlot(ingCards, it, i, function() Interact.FromMenu(it.Spice and "Spice" or "Veg", it.Id) end)
				end
			end
		end
	end)
	sideButtons(catCol, Cook.FoodCats, foodCat, function(cat)
		foodCat = cat
		redraw()
	end, tabPips(Cook.FoodCats, needs, pr))
end

-- ---------------------------------------------------------------- the tool rack: knife, salt, pepper (2026-11-27)
-- The user: one permanent knife next to the salt and pepper, always visible while cooking, never in a tab; then (their
-- sketches) no sign, no tray, no boxes: the three just stand as big 3D objects laid over the board, the knife upright and
-- reaching up past the board's top edge. Built once here and never redrawn: switching tabs can't hide, move or recreate
-- them. A frame of its own on the screen (not part of the sliding board) over the board's empty Rack column, so it stays
-- put when the board slides away for the close-ups. Drag the knife onto food to cut (it comes back when put down); drag
-- salt or pepper over food and shake.
local rack = new("Frame", broot, { Name = "ToolRack", BackgroundTransparency = 1, ZIndex = 5, Visible = false, Size = UDim2.fromOffset(RACK_W, 220) })
local rackRow = new("Frame", rack, { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, -6) })
new("UIListLayout", rackRow, { FillDirection = Enum.FillDirection.Horizontal, HorizontalAlignment = Enum.HorizontalAlignment.Center,
	VerticalAlignment = Enum.VerticalAlignment.Bottom, Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder })
local TOOL_SIZE = PHONE and { Knife = Vector2.new(40, 104), SaltShaker = Vector2.new(31, 64), PepperMill = Vector2.new(31, 72) }   -- (phone: ~0.67 of 2026-12-01's, the low tray; 2026-12-14 lower with it)
	or { Knife = Vector2.new(112, 300), SaltShaker = Vector2.new(90, 186), PepperMill = Vector2.new(90, 206) }
-- a tool as a real 3D object standing on the board: the knife upright, handle up and the blade's flat side to you (drawn
-- broader than the counter's knife, like the user's sketch), the salt shaker and pepper mill standing and turned a little so
-- they read as solid; seen from the front, a touch from above, lit warm from the upper left
local function standUp(parent: Instance, src: BasePart, id: string, w: number, h: number): ViewportFrame
	local vp = new("ViewportFrame", parent, { Name = "Pic", BackgroundTransparency = 1, Size = UDim2.fromOffset(w, h),
		Ambient = Color3.fromRGB(150, 136, 120), LightColor = Color3.fromRGB(255, 232, 200), LightDirection = Vector3.new(0.55, -0.6, -0.6) })
	local p = src:Clone()
	local half: Vector2
	if id == "Knife" then   -- the rack's chef's knife (kit RackKnife): handle toward its +X, the flat of the blade facing its Y
		if p.Name ~= "RackKnife" then p.Size = Vector3.new(p.Size.X, p.Size.Y, p.Size.Z * 2.3) end   -- (older kit: widen the counter knife)
		p.CFrame = CFrame.Angles(0, 0, math.rad(-6)) * CFrame.fromMatrix(Vector3.zero, Vector3.yAxis, Vector3.zAxis)
		half = Vector2.new(p.Size.Z, p.Size.X) / 2
	else
		p.CFrame = CFrame.Angles(0, math.rad(25), 0)
		half = Vector2.new(math.max(p.Size.X, p.Size.Z), p.Size.Y) / 2
	end
	p.Parent = vp
	local cam = new("Camera", vp, { FieldOfView = 26 })
	local tanV = math.tan(math.rad(13))
	local d = math.max(half.Y / tanV, half.X / (tanV * w / h)) * 1.1 + half.X
	cam.CFrame = CFrame.lookAt(Vector3.new(0, 0.3, 1).Unit * d, Vector3.zero)
	vp.CurrentCamera = cam
	return vp
end

for i, id in Cook.Rack do
	local size = TOOL_SIZE[id]
	local cell = new("Frame", rackRow, { Name = id, BackgroundTransparency = 1, LayoutOrder = i, Size = UDim2.fromOffset(size.X, size.Y) })
	local slot = new("ImageButton", cell, { Name = "Slot", AutoButtonColor = false, BackgroundTransparency = 1, Image = "", Size = UDim2.fromScale(1, 1) })
	local shadow = new("Frame", slot, { Name = "Shadow", BackgroundColor3 = Color3.fromRGB(30, 16, 6), BackgroundTransparency = 0.55, BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 1, -6), Size = PHONE and UDim2.fromOffset(id == "Knife" and 18 or 32, 7)
			or UDim2.fromOffset(id == "Knife" and 34 or 62, 12) })
	new("UICorner", shadow, { CornerRadius = UDim.new(1, 0) })
	-- lihfolk-ignore: findfirstchild-chain (a `::` cast of an optional, nil-checked on the next line)
	local src = KIT:FindFirstChild(id == "Knife" and "RackKnife" or id) or KIT:FindFirstChild(id)
	if src and src:IsA("BasePart") then standUp(slot, src, id, size.X, size.Y) end
	Board.Hover(slot, 0.05)
	slot.InputBegan:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			Interact.FromMenu("Item", id)
		end
	end)
end
-- the tools step aside in the cutting and frying close-ups (the user, 2026-11-27): set with the board's slide (setBarHidden)
local rackAway = false
local carrying = false   -- a plate with food over the bar: the CARRY TO THE PASS notice takes the rack's place
-- over the board's Rack column while the board is in place (re-measured if the screen changes; not while it slides)
local function placeRack()
	if panel.Position ~= BAR_POS then return end
	local p = (rackCol.AbsolutePosition - broot.AbsolutePosition) / bfit.Scale
	local s = rackCol.AbsoluteSize / bfit.Scale
	rack.Position, rack.Size = UDim2.fromOffset(p.X, p.Y), UDim2.fromOffset(s.X, s.Y)   -- (the knife stands up past its top)
end
rackCol:GetPropertyChangedSignal("AbsolutePosition"):Connect(placeRack)
rackCol:GetPropertyChangedSignal("AbsoluteSize"):Connect(placeRack)

-- ---------------------------------------------------------------- the main button and the recipe panel
local actionFn: (() -> ())? = nil
local actionBtn = Board.Button(broot, "", "Hat", 20)
-- left of the recipe sheet's column (a long sheet reaches down to the bar and would cover it), clear of the board's signs
actionBtn.Name = "Action"
actionBtn.AnchorPoint, actionBtn.Position, actionBtn.Size = Vector2.new(1, 1), UDim2.new(1, -PAPER_W - 34, 1, -H - 52), UDim2.fromOffset(290, 62)
if PHONE then   -- (the sheet keeps root's fit: its width in this layer's pixels)
	actionBtn.Position, actionBtn.Size = UDim2.new(1, -PAPER_W * fit.Scale / bfit.Scale - 30, 1, -H - 38), UDim2.fromOffset(190, 40)
end
actionBtn.Visible = false
local actionText = actionBtn:WaitForChild("Text") :: TextLabel   -- (Board.Button made it just now)
actionBtn.Activated:Connect(function() if actionFn then actionFn() end end)

local function mainAction(): (string?, (() -> ())?)
	-- touch screens only (2026-12-07, the user: on PC right-click puts the knife down; a touch screen has no right button)
	if Interact.Mode() == "cut" and UI.TouchOnly() then return "PUT THE KNIFE DOWN", function() Interact.CutExit() end end
	-- (2026-12-13: and no Escape either: something held or pressed is put back from here)
	local m = Interact.Mode()
	-- (2026-12-14, the user: PUT BACK only where nothing else lets go. A carry on touch ends when its finger lifts, so the
	-- button is only the way out of a carry left with no finger down; the knife keeps its own button above)
	if m == "drag" and UI.TouchOnly() and Interact.Cancel and not Interact.FingerDown() then return "PUT BACK", function() Interact.Cancel() end end
	return nil, nil
end

-- every frame while cooking (and on redraw): the main button's words; touch only (2026-12-13, phone pass: no Q / E) two
-- round turn buttons over the tray's right end while what's held can be turned; a phone's recipe sheet folds to its
-- current step (folded by default, its - / + line opens it until the next recipe).
-- touchStep(false): all of it away (left the kitchen; the GUI may stay on while carrying)
local touchStep = (function()
	local SZ = PHONE and 50 or 64
	local turn: { TextButton } = {}
	for i, dir in { 1, -1 } do   -- left = like Q, right = like E
		local b = new("TextButton", broot, { Name = i == 1 and "TurnLeft" or "TurnRight", AutoButtonColor = false, Text = "", AnchorPoint = Vector2.new(1, 1),
			Position = UDim2.new(1, -14 - (2 - i) * (SZ + 10), 1, -H - (PHONE and 16 or 24)), Size = UDim2.fromOffset(SZ, SZ),
			BackgroundColor3 = Color3.fromRGB(176, 124, 52), BorderSizePixel = 0, Visible = false, ZIndex = 12 })
		new("UICorner", b, { CornerRadius = UDim.new(1, 0) })
		new("UIStroke", b, { Color = Color3.fromRGB(46, 26, 12), Thickness = 2 })
		Board.OnWood(Board.Label(b, i == 1 and "<" or ">", math.floor(SZ * 0.6), Board.Cream, { Size = UDim2.fromScale(1, 1),
			TextXAlignment = Enum.TextXAlignment.Center, ZIndex = 13 }))   -- (the board's face has no arrow glyph)
		Board.Hover(b, 0.08)
		b.Activated:Connect(function() if Interact.Rotate then Interact.Rotate(dir) end end)
		turn[i] = b
	end
	local fold: boolean?, foldRun = nil, ""   -- nil: by itself
	local foldBtn: TextButton?, foldSign: TextLabel? = nil, nil
	if PHONE then   -- the - / + at the progress line's end (the count steps left for it); the whole line is the button
		reqHeading.TextSize = 28   -- (the narrower phone sheet: a long name on two lines, not three)
		ruleTrack.Size = UDim2.new(1, -116, 0, 4)
		ruleCount.Position = UDim2.new(1, -38, 0.5, 0)
		local fb = new("TextButton", reqRule, { Name = "Fold", AutoButtonColor = false, Text = "", BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.fromScale(0, 0.5), Size = UDim2.new(1, 4, 0, 82), ZIndex = 3 })
		local chip = new("Frame", fb, { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.fromScale(1, 0.5), Size = UDim2.fromOffset(34, 34),
			BackgroundColor3 = INK, ZIndex = 3 })
		new("UICorner", chip, { CornerRadius = UDim.new(1, 0) })
		foldSign = UI.Label(chip, "-", 28, Color3.new(1, 1, 1), Board.Font, { Position = UDim2.fromOffset(0, -1), Size = UDim2.fromScale(1, 1),
			TextXAlignment = Enum.TextXAlignment.Center, TextStrokeTransparency = 1, ZIndex = 4 })
		fb.Activated:Connect(function()
			local folded = false
			for _, c in reqList:GetChildren() do
				if c:IsA("GuiObject") and not c.Visible then folded = true end   -- (a row hidden: it is folded now)
			end
			fold = not folded
		end)
		foldBtn = fb
	end
	return function(on: boolean)
		local turnOn = on and UI.TouchOnly() and Interact.CanRotate ~= nil and Interact.CanRotate() == true
		turn[1].Visible, turn[2].Visible = turnOn, turnOn
		if not on then return end
		local text, act = mainAction()
		actionText.Text, actionBtn.Visible, actionFn = text or "", text ~= nil, act
		if foldBtn and foldSign then
			if doneRun ~= foldRun then foldRun, fold = doneRun, nil end
			-- (folded unless opened; always while the turn buttons show: an open sheet reaches down over them)
			local folded = turnOn or fold ~= false
			local hid = false
			for _, c in reqList:GetChildren() do
				if c:IsA("GuiObject") then
					c.Visible = not folded or c:GetAttribute("Now") == true
					hid = hid or not c.Visible
				end
			end
			foldSign.Text = hid and "+" or "-"
		end
	end
end)()

-- the recipe sheet (2026-11-30, the user: "highlight the current step in GREEN ... the highlight moves to the next step as
-- each is done; completed steps look different; the player always knows what's next; it never gets stuck"):
--   done     : soft ink, ticked and struck through
--   current  : the first step not done yet, on a green highlighter stroke with a green arrow; the stroke sweeps in when the
--              current step changes
--   to come  : plain ink with its number
-- A step once done stays done for this go at the recipe (a pan leaving its burner doesn't undo "light it"). The current
-- step is always the first one not done, so done-out-of-order steps never block it. Steps come from
-- CookingConfig.StepsOf, the same list the server's checks answer
local HILITE, INK_SOFT = Color3.fromRGB(122, 206, 96), Color3.fromRGB(128, 120, 112)
function ctx.firstDish()
	local chapter = player:GetAttribute("StoryStep")
	return ctx.cooking and player:GetAttribute("Set_FirstShift") and (chapter == "Dish"
		or (chapter == "Quest" and player:GetAttribute("StoryCatch") and not player:GetAttribute("StoryCook")))
end
function ctx.lesson(key: string, text: string)
	if ctx.lessons[key] then return end
	ctx.lessons[key] = true
	notice("Pip: " .. text)
end
-- the order the sheet is for (2026-12-09, the user: no recipe menu; the orders taken stick on the kitchen's ticket rail,
-- START COOKING opens on the first, and an arrow on the recipe sheet gives "another customer's recipe"): one line over the
-- name, the table and the diner's wish, and a round green arrow to the next order (oldest first, round again). No orders:
-- no line (the kitchen doesn't open without one: CookingServer firstOrder / open; 2026-12-10, the recipes the arrow used to
-- step through under "No orders yet" read as left over from last time)
local orderLine = (function()
	local row = new("Frame", req, { Name = "Order", LayoutOrder = -1, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 34) })
	local Diner = require(script.Parent:WaitForChild("DinerIcon")) :: any   -- who ordered it (2026-12-10)
	local face = Diner.Make(row, 34, { ZIndex = 3, Visible = false })
	local faceFor: Instance? = nil
	local label = UI.Label(row, "", 23, INK, Enum.Font.PatrickHand, { Size = UDim2.new(1, -52, 1, 0), TextXAlignment = Enum.TextXAlignment.Left,
		TextStrokeTransparency = 1, TextTruncate = Enum.TextTruncate.AtEnd, ZIndex = 3 })
	if PHONE then
		label.TextTruncate, label.TextWrapped, label.TextScaled = Enum.TextTruncate.None, true, true
		new("UITextSizeConstraint", label, { MaxTextSize = 23 })
	end
	local nextBtn = new("TextButton", row, { Name = "Next", AutoButtonColor = false, Text = "", AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 2, 0.5, 0), Size = UDim2.fromOffset(40, 40), BackgroundColor3 = Color3.fromRGB(28, 116, 48), ZIndex = 3 })
	new("UICorner", nextBtn, { CornerRadius = UDim.new(1, 0) })
	local edge = new("UIStroke", nextBtn, { Color = Color3.fromRGB(16, 78, 30), Thickness = 1.6 })
	UI.Label(nextBtn, ">", 30, Color3.new(1, 1, 1), Board.Font, { Position = UDim2.fromOffset(2, -1), Size = UDim2.fromScale(1, 1),
		TextXAlignment = Enum.TextXAlignment.Center, TextStrokeTransparency = 1, ZIndex = 4 })   -- (the board's face has no arrow glyph)
	Board.Hover(nextBtn, 0.1)
	-- the orders the arrow steps through
	local function entries(): { { id: string, ticket: string?, text: string, inst: Instance? } }
		local list = {}
		local f = ctx.room and ctx.room:FindFirstChild("Tickets")
		local ts = {}
		for _, t in f and f:GetChildren() or {} do
			if t:IsA("Configuration") and Cook.RecipeById[t:GetAttribute("Recipe") or ""] then table.insert(ts, t) end
		end
		table.sort(ts, function(a, b) return (a:GetAttribute("At") or 0) < (b:GetAttribute("At") or 0) end)
		for _, t in ts do
			local note = tostring(t:GetAttribute("Note") or "")
			if PHONE then note = note:gsub(", please$", ""):gsub("^nice and crispy$", "crispy") end
			table.insert(list, { id = t:GetAttribute("Recipe"), ticket = t.Name, inst = t,
				text = "Table " .. tostring(t:GetAttribute("Table") or "?") .. (note ~= "" and ((PHONE and "\n" or ", ") .. note) or "") })
		end
		return list
	end
	local list: { { id: string, ticket: string?, text: string, inst: Instance? } }, cur, busy = {}, 0, false
	nextBtn.Activated:Connect(function()
		if busy or #list == 0 then return end
		local e = list[cur % #list + 1]
		busy = true
		task.spawn(function()
			ask("Recipe", e.id, e.ticket)
			busy = false
		end)
	end)
	return function()
		list, cur = entries(), 0
		local hasFishOrder = false
		for i, e in list do
			if e.id == "PanFried" then hasFishOrder = true end
			if (state.Ticket and e.ticket == state.Ticket) or (not state.Ticket and not e.ticket and e.id == state.Recipe) then cur = i end
		end
		local e = list[cur]
		-- (an order served or gone mid-cook: the recipe stays, its line goes)
		label.Text = e and (e.text .. (#list > 1 and string.format("  (%d/%d)", cur, #list) or "")) or (#list > 0 and (list[1].ticket and "More orders waiting" or "No orders left") or "")
		nextBtn.Visible = #list > 1 or (e == nil and #list > 0)
		local guide = ctx.firstDish() and hasFishOrder and nextBtn.Visible and (not e or e.id ~= "PanFried")
		edge.Color = if guide then Board.Gold else Color3.fromRGB(16, 78, 30)
		edge.Thickness = if guide then 3 else 1.6
		if guide then ctx.lesson("Order", "Use the green arrow to find Pan-Fried Fish.") end
		row.Visible = label.Text ~= ""
		local t = e and e.inst
		if t ~= faceFor then faceFor = t; face.Visible = t ~= nil and Diner.Fill(face, t) end
		label.Position = UDim2.fromOffset(face.Visible and 42 or 0, 0)
		label.Size = UDim2.new(1, -(face.Visible and 42 or 0) - ((not PHONE or nextBtn.Visible) and 52 or 0), 1, 0)
		if PHONE then row.Size = UDim2.new(1, 0, 0, label.Text:find("\n") and 50 or 34) end
		return e and e.id == "PanFried"
	end
end)()
local cardsSig = ""   -- what the cards were last drawn from (redraw skips them when it is unchanged)
-- what a step's need (CookingConfig.StepsOf Needs) is pictured by: the cook's first fish that fits, a seasoning's jar, a
-- vegetable's whole self from the cut kit, a kitchen item; nil = no picture (a missing model leaves the icon out)
local function needModel(id: string, r: any): Instance?
	if id == "Fish" then
		local rigs = RS:FindFirstChild("FishRigs")
		for _, f in state.Fish or {} do
			if Cook.FishFits(r, f.Sp, FishCFG.Species[f.Sp]) then return rigs and rigs:FindFirstChild(f.Sp) end
		end
		return nil
	end
	if id == "Knife" then return KIT:FindFirstChild("RackKnife") or KIT:FindFirstChild("Knife") end   -- (the big knife on the board's rack)
	local ing = Cook.IngredientById[id]
	local cuts = KIT:FindFirstChild("Cuts")
	if ing and ing.Spice then return KIT:FindFirstChild(id .. "Jar") end
	return ing and cuts and cuts:FindFirstChild(id) or KIT:FindFirstChild(id)
end
local HttpService = game:GetService("HttpService")
local lastCurrent = ""
local reqSig = ""   -- what the sheet's rows were last drawn from
local function drawReq()
	local r = state.Recipe and Cook.RecipeById[state.Recipe]
	req.Visible = r ~= nil
	if not r then reqSig = "" return end
	local fishOrder = orderLine()
	reqHeading.Text = r.Name
	local active = state.Recipe == r.Id
	local ck = active and (state.Checks or {}) or {}
	local run = tostring(state.Recipe) .. "@" .. tostring(state.T0)
	if doneRun ~= run then
		doneRun, doneSteps = run, {}
		ctx.lessons = {}
	end
	local steps = Cook.StepsOf(r, active and state.Missing or nil)
	local current: number? = nil
	local nDone = 0
	for i, st in steps do
		doneSteps[st.Key] = (active and ck[st.Key] == true) or nil   -- (the server keeps steps done per run itself, 2026-12-10, and may untick one: raw food went in)
		if active and doneSteps[st.Key] then nDone += 1 end
		if not current and not (active and doneSteps[st.Key]) then current = i end
	end
	ruleCount.Text = active and string.format("%d / %d", nDone, #steps) or string.format("%d steps", #steps)
	TweenService:Create(ruleFill, TweenInfo.new(0.45, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), { Size = UDim2.fromScale(nDone / #steps, 1) }):Play()
	-- (done steps are sticky per run, so run + count + current pin every row; the server pushes State on most moves and
	-- remaking the AutomaticSize rows each time laid them out a frame late: the sheet blinked)
	local sig = run .. "#" .. tostring(active) .. "#" .. nDone .. "#" .. tostring(current) .. "#" .. (current and steps[current].Text or "")
	if sig == reqSig then return end
	reqSig = sig
	if fishOrder and current and ctx.firstDish() then
		local key = steps[current].Key
		local tip = ({
			FishCut = "Drag a catch from MY FISH onto the counter. Drag the knife onto it.",
			Chopped = "Chop tomato and parsley. Keep the parsley out of the pan.",
			Lit = "Set a frying pan on the burner and turn it on.",
			InPan = "Add the fillet and tomato to the pan.",
			Cooked = "Press STOP when the gauge turns orange.",
			Plated = "Drag a plate out, then tip the pan over it.",
			Garnish = "Top with chopped parsley. Shake salt over the plate if you like.",
			Pass = "Slide your plate down to SERVE HERE.",
		})[key]
		if ctx.lastLesson ~= key then
			ctx.lastLesson = key
			ctx.lessons[key] = nil
		end
		if tip then ctx.lesson(key, tip) end
	end
	for _, c in reqList:GetChildren() do
		if c:IsA("GuiObject") then c:Destroy() end
	end
	local size = #steps > 8 and 21 or (#steps > 7 and 23 or 26)
	local d = math.floor(size * 0.96)   -- a step's marker
	local fits, fitLabels = {} :: { () -> () }, {} :: { Instance }
	for i, st in steps do
		local done = active and doneSteps[st.Key] == true
		local isNow = active and i == current
		local row = new("Frame", reqList, { Name = "Step" .. i, LayoutOrder = i, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y })
		row:SetAttribute("Now", isNow or nil)   -- (the one row a folded phone sheet keeps: touchStep)
		new("UIPadding", row, { PaddingLeft = UDim.new(0, d + 7) })
		local text = done and ("<s>" .. st.Text .. "</s>") or st.Text
		local lbl = UI.Label(row, text, size, done and INK_SOFT or (isNow and Color3.fromRGB(22, 92, 34) or INK), Enum.Font.PatrickHand,
			{ Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true, RichText = true, ZIndex = 3,
				TextXAlignment = Enum.TextXAlignment.Left, TextStrokeTransparency = 1, TextTransparency = done and 0.15 or 0,
				TextYAlignment = Enum.TextYAlignment.Top })
		-- (its height from the drawn text: AutomaticSize under the screen's UIScale (fit) gave a one-line step two lines of
		-- height, its words sinking below their number. TextBounds is in screen pixels; it is measured again once the hand
		-- font has loaded (the first open measures a wider stand-in font, and TextBounds fires no change) and when the
		-- screen's size changes)
		lbl.AutomaticSize = Enum.AutomaticSize.None
		local strip: Frame? = nil   -- the current step's pictures: after its words when the line has room, else under them
		local icon = math.floor(size * 1.2)
		local function fitH()
			-- TextBounds includes both the viewport scale and the recipe's own shrink.
			local sc = if PHONE and req.AbsoluteSize.X > 0 then req.AbsoluteSize.X / PAPER_W else fit.Scale
			lbl.Size = UDim2.new(1, 0, 0, math.ceil(lbl.TextBounds.Y / sc))
			if strip then
				local lineH, textW = lbl.TextBounds.Y / sc, lbl.TextBounds.X / sc
				if lineH < size * 1.6 and textW + 8 + strip.Size.X.Offset <= lbl.AbsoluteSize.X / sc then
					strip.Position = UDim2.fromOffset(math.ceil(textW) + 8, math.floor((lineH - icon) / 2))
				else   -- (a long sheet would run down over the board's tabs if every current step took a line more)
					strip.Position = UDim2.fromOffset(0, lbl.Size.Y.Offset + 3)
				end
			end
		end
		fitH()
		lbl:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitH)
		table.insert(fits, fitH)
		table.insert(fitLabels, lbl)
		-- the marker left of the line (2026-12-02): to come = an inked ring with its number, done = a green disc with a tick,
		-- now = a dark green disc with its number (on the highlighter)
		local lit = done or isNow
		local mk = new("Frame", row, { Name = "Mark", AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, -(d + 7), 0, math.floor(size * 0.62)),
			Size = UDim2.fromOffset(d, d), BackgroundColor3 = done and Color3.fromRGB(88, 168, 76) or Color3.fromRGB(28, 116, 48),
			BackgroundTransparency = lit and 0 or 1, ZIndex = 3 })
		new("UICorner", mk, { CornerRadius = UDim.new(1, 0) })
		new("UIStroke", mk, { Color = done and Color3.fromRGB(52, 124, 48) or (isNow and Color3.fromRGB(16, 78, 30) or INK), Thickness = 1.6,
			Transparency = lit and 0 or 0.3 })
		UI.Label(mk, done and "✓" or tostring(i), math.floor(d * (done and 0.74 or 0.72)), lit and Color3.new(1, 1, 1) or INK, Board.Font, { Size = UDim2.fromScale(1, 1), TextXAlignment = Enum.TextXAlignment.Center, ZIndex = 4,
				TextStrokeTransparency = 1, TextTransparency = done and 0.05 or (isNow and 0 or 0.2) })
		if isNow then   -- the highlighter: a soft green stroke behind the line, a hair crooked like a real one
			local band = new("Frame", row, { Name = "Highlight", BackgroundColor3 = HILITE, BackgroundTransparency = 0.45, BorderSizePixel = 0,
				AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, -(d + 14), 0.5, 1), Size = UDim2.new(1, d + 20, 1, 4), Rotation = -0.6, ZIndex = 2 })
			new("UICorner", band, { CornerRadius = UDim.new(0, 6) })
			lbl.TextStrokeTransparency = 1
			if lastCurrent ~= run .. "#" .. st.Key then   -- a new current step: the stroke sweeps across, the line nudges in
				lastCurrent = run .. "#" .. st.Key
				band.Size = UDim2.new(0, 0, 1, 4)
				TweenService:Create(band, TweenInfo.new(0.45, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), { Size = UDim2.new(1, d + 20, 1, 4) }):Play()
				Board.Pop(mk)
				local pad = new("UIPadding", lbl, { PaddingLeft = UDim.new(0, 14) })
				local tw = TweenService:Create(pad, TweenInfo.new(0.5, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { PaddingLeft = UDim.new(0, 0) })
				tw.Completed:Connect(fitH)   -- (measured with the nudge in, a long line might count one line too many)
				tw:Play()
			end
			-- what this step uses (2026-12-10, the user: "tiny icons of the things you need right now"): small cream
			-- chips, each the thing's own 3D model, only on the current step (a few viewports, not one per thing on
			-- the sheet). They fade in, which also hides a new ViewportFrame's too-bright first frames
			local made = 0
			for j, id in st.Needs or {} do
				local obj = needModel(id, r)
				if obj or id == "Fish" then
					if not strip then
						strip = new("Frame", row, { Name = "Needs", BackgroundTransparency = 1, Size = UDim2.fromOffset(0, icon), ZIndex = 3 })
						new("UIListLayout", strip, { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 5),
							SortOrder = Enum.SortOrder.LayoutOrder, VerticalAlignment = Enum.VerticalAlignment.Center })
					end
					made += 1
					strip.Size = UDim2.fromOffset(made * icon + (made - 1) * 5, icon)
					local chip = new("Frame", strip, { Name = id, LayoutOrder = j, Size = UDim2.fromOffset(icon, icon),
						BackgroundColor3 = Color3.fromRGB(252, 247, 232), BackgroundTransparency = 1, ZIndex = 3 })
					new("UICorner", chip, { CornerRadius = UDim.new(0.3, 0) })
					local ring = new("UIStroke", chip, { Color = Color3.fromRGB(16, 78, 30), Thickness = 1.2, Transparency = 1 })
					local delay = 0.05 + made * 0.05
					local info = TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, false, delay)
					TweenService:Create(chip, info, { BackgroundTransparency = 0.05 }):Play()
					TweenService:Create(ring, info, { Transparency = 0.45 }):Play()
					if obj then
						local vp = picture(chip, obj, icon - 2, 0.8, 1.3, 1.7)   -- (from above and turned: long things lie corner to corner)
						vp.Position, vp.ZIndex, vp.ImageTransparency = UDim2.fromOffset(1, 1), 4, 1
						TweenService:Create(vp, info, { ImageTransparency = 0 }):Play()
					else   -- (no fish caught that fits: the board's drawn fish)
						local ic = Board.Icon(chip, "Fish", icon - 8, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
							ZIndex = 4, ImageTransparency = 1 })
						TweenService:Create(ic, info, { ImageTransparency = 0.1 }):Play()
					end
				end
			end
			fitH()
		end
	end
	task.spawn(function()   -- (returns at once when the font is already loaded)
		pcall(function() game:GetService("ContentProvider"):PreloadAsync(fitLabels) end)
		for _, f in fits do f() end
	end)
end

redraw = function()
	if not ctx.cooking then return end
	-- the tool rack (the user, 2026-11-27: "only put it to the gui when you press start cooking"): never touched by a tab
	local showTools = not rackAway and not carrying
	if rack.Visible ~= showTools then
		rack.Visible = showTools
		if showTools then
			placeRack()
			task.defer(placeRack)   -- (the columns lay out on the next frame)
		end
	end
	-- the cards (and their 3D pictures) are rebuilt only when what they show changed: the server pushes State on most moves,
	-- and rebuilding every ViewportFrame each time reset the scroll and slowed the frame (2026-11-30)
	local sig = HttpService:JSONEncode({ toolCat, foodCat, state.Recipe or "", state.CookLv or 1, state.Pantry or {}, state.Fish or {} })
	if sig ~= cardsSig then
		cardsSig = sig
		drawMenu2()
	end
	drawLevel()
	drawReq()
	touchStep(true)   -- (the main button; also every frame, Interact's hands change between pushes)
end

-- ================================================================ the camera
local FOV = 50
local camTarget: CFrame? = nil
local camMode, camObj = "Overview", nil :: Model?
local camAnchor: CFrame? = nil   -- the Pan close-up frames where the pan sat, not where the shake has it
local barHidden = false

local function setBarHidden(on: boolean)
	if barHidden == on then return end
	barHidden = on
	TweenService:Create(panel, TweenInfo.new(0.35, Enum.EasingStyle.Quad), { Position = on and UDim2.new(BAR_POS.X, UDim.new(1, 70)) or BAR_POS }):Play()   -- (its signs stand up above it)
	rackAway = on   -- the knife, salt and pepper leave with the board (cutting / frying close-ups) and come back with it
	rack.Visible = ctx.cooking and not on and not carrying
end

-- a camera looking along `dir` that fits `points` into the screen above the bar (or all of it when the bar is away),
-- kept under the kitchen's ceiling: where it would have to back out through the roof, it widens its view instead
local ceiling = math.huge
local camFov = FOV
local function frame(points: { Vector3 }, dir: Vector3, margin: number?, zoom: number?): CFrame
	local look = CFrame.lookAt(Vector3.zero, dir)
	local R, U, D = look.RightVector, look.UpVector, look.LookVector
	local vp = camera.ViewportSize
	local s, bs = fit.Scale, bfit.Scale   -- (bs: the board's layer)
	local top = 70 * s
	-- above the board and its signs; with the board away, above the tool rack (it stays on screen)
	local bottom = barHidden and vp.Y - (rack.Visible and rack.AbsoluteSize.Y + 110 * bs or 20 * s) or vp.Y - (H + 52) * bs   -- (+ the tall knife)
	local y0, y1 = 1 - bottom / vp.Y * 2, 1 - top / vp.Y * 2   -- bottom, top in normalised screen space (up = +1)
	local x0, x1 = -1 + 30 * s / vp.X * 2, 1 - (margin or 30) * s / vp.X * 2
	local cx, cy, sx, sy = (x0 + x1) / 2, (y0 + y1) / 2, (x1 - x0) / 2, (y1 - y0) / 2
	local c = Vector3.zero
	for _, p in points do c += p end
	c /= #points
	local pos = c
	for fov = FOV, 80, 4 do
		local tanV = math.tan(math.rad(fov / 2))
		local tanH = tanV * vp.X / vp.Y
		local dist = 1
		for _, p in points do
			local v = p - c
			local x, y, z = v:Dot(R), v:Dot(U), v:Dot(D)
			dist = math.max(dist, math.abs(x) / (tanH * sx) - z, math.abs(y) / (tanV * sy) - z)
		end
		-- (zoom < 1: closer in, the edges may crop. 2026-12-14, the user: on a phone holding a pot "the camera is zoomed too
		-- much": every framing stands 20 % further back there, the overview's cropped counter ends come back into view)
		dist *= 1.04 * (zoom or 1) * (PHONE and 1.2 or 1)
		pos = c - D * dist - R * (cx * dist * tanH) - U * (cy * dist * tanV)
		camFov = fov
		if pos.Y < ceiling then break end
	end
	if pos.Y > ceiling then pos -= D * ((pos.Y - ceiling) / math.max(-D.Y, 0.2)) end   -- still too high: come in along the view
	return CFrame.lookAt(pos, pos + D)
end

local function boxPoints(cf: CFrame, half: Vector3): { Vector3 }
	local out = {}
	for _, sx in { -1, 1 } do
		for _, sy in { -1, 1 } do
			for _, sz in { -1, 1 } do table.insert(out, cf * Vector3.new(half.X * sx, half.Y * sy, half.Z * sz)) end
		end
	end
	return out
end

local function viewDir(): Vector3
	local L = ctx.L
	if L and L.cam and L.look then return (L.look - L.cam).Unit end
	return Vector3.new(0, -0.7, 0.7).Unit
end

-- the recipe paper takes the right edge: the counter is framed in the rest of the screen
local function paperMargin(): number
	return req.Visible and PAPER_W + 36 or 30
end

-- a close-up camera never sits behind a wall or a cupboard (2026-11-27, the user: a board turned 90 degrees put the
-- cutting camera inside the wall): if the room is in the way between what it looks at and where it stands, it comes in
-- along that line to just in front of it (the food stays in the middle of the view). Invisible parts don't count
local wallRay = RaycastParams.new()
wallRay.FilterType = Enum.RaycastFilterType.Exclude
local function clearOfWalls(cf: CFrame, target: Vector3): CFrame
	local room = ctx.room
	if not room then return cf end
	local skip: { Instance } = { player.Character :: Instance }
	local f = room:FindFirstChild("Cooking")
	if f then table.insert(skip, f) end
	local to = cf.Position - target
	for _ = 1, 6 do
		wallRay.FilterDescendantsInstances = skip
		local hit = workspace:Raycast(target, to, wallRay)
		if not hit then return cf end
		if hit.Instance.Transparency < 0.9 then
			return CFrame.new(hit.Position - to.Unit * 0.35) * cf.Rotation
		end
		table.insert(skip, hit.Instance)
	end
	return cf
end

local function cameraFor(mode: string, obj: Model?): CFrame
	local L = ctx.L
	if mode == "Cut" and obj and obj.Parent then
		local F = obj:GetPivot()
		local ext = (obj:GetAttribute("Ext") :: Vector3?) or Vector3.one
		local low = (obj:GetAttribute("Low") :: number?) or 0
		-- square on to the food: its length across the screen, looking down at it steeply, always from the cook's side.
		-- Food lying front to back (a board turned a quarter) can't be seen square on from there: then from the cook's side,
		-- turned 30 degrees (looking square on would have put the camera in the side wall)
		local side = Vector3.yAxis:Cross(F.ZVector).Unit
		if side:Dot(L.forward) < 0 then side = -side end
		if side:Dot(L.forward) < 0.45 then
			side = (CFrame.Angles(0, math.rad(30), 0) * L.forward).Unit
		else
			side = (CFrame.Angles(0, math.rad(25), 0) * side).Unit   -- a little from the side: the blade reads as a blade, not a line
		end
		local dir = (side * math.cos(math.rad(58)) - Vector3.yAxis * math.sin(math.rad(58))).Unit
		local mid = F * CFrame.new(0, low + ext.Y / 2 + 0.3, 0)
		local cf = frame(boxPoints(mid, Vector3.new(ext.X + 0.6, ext.Y / 2 + 0.8, ext.Z + 0.7)), dir)   -- (a close-up in the middle: clear of the paper)
		return clearOfWalls(cf, mid.Position)
	elseif mode == "Pan" and obj and obj.Parent then
		-- the pan in hand on its burner (2026-11-30, the user: "the camera moves smoothly and much closer to the pan"): framed
		-- tight on the pan's bowl, anchored where the pan sat (camAnchor: a framing that rode the shake would wobble), a
		-- little from the cook's right so the flick reads as a lift
		local sp = Cook.ItemById[obj:GetAttribute("Kind") :: string]
		local b = (camAnchor or obj:GetPivot()) * (sp and sp.Bowl or Vector3.zero)
		local side = (CFrame.Angles(0, math.rad(-12), 0) * L.forward).Unit
		local dir = (side * math.cos(math.rad(48)) - Vector3.yAxis * math.sin(math.rad(48))).Unit
		local mid = b + Vector3.yAxis * 0.4
		return clearOfWalls(frame(boxPoints(CFrame.new(mid), Vector3.new(0.95, 0.6, 0.95)), dir, nil, 0.9), mid)
	elseif mode == "Oven" and camAnchor then
		-- a tray at an oven (2026-11-30): the tray waiting in front of the door through to the rack inside. 2026-12-07 (the
		-- user: "your view gets blocked by the pass"): from 26 degrees the camera stood back over the pass behind the cook and
		-- its edge filled the bottom of the view; from 40 it stands in front of it. Kept clear along the line to the tray (the
		-- bottom of the view) too, not only the middle (in front of the door: the rack's line goes through the shut door)
		local tray = camAnchor.Position
		local mid = tray + L.forward * 1.15 + Vector3.yAxis * 0.45
		local dir = (L.forward * math.cos(math.rad(40)) - Vector3.yAxis * math.sin(math.rad(40))).Unit
		local cf = frame(boxPoints(CFrame.new(mid) * camAnchor.Rotation, Vector3.new(1.6, 0.85, 1.45)), dir, paperMargin())
		-- never behind the pass: its meshes take no raycasts, so clearOfWalls can't see it (the docked camera stood behind
		-- it and the view was all its dark back). In along the line to the middle, which stays where it is on screen
		if L.serveAt then
			local limit = L.serveAt.Position:Dot(L.forward) + 0.6
			local pf, mf = cf.Position:Dot(L.forward), mid:Dot(L.forward)
			if pf < limit and mf > limit then cf = CFrame.new(mid + (cf.Position - mid) * ((mf - limit) / (mf - pf))) * cf.Rotation end
		end
		return clearOfWalls(clearOfWalls(cf, tray), mid)
	elseif mode == "Carry" and obj and obj.Parent then
		-- a pan being carried (2026-11-30): the camera comes in on the stove, where the pan was picked up (camAnchor, kept on
		-- the counter) and everything it can be poured into. Framed from where things stand, never from where the pan is now
		-- (2026-12-07, the user: "the camera gets flying": a framing that followed the pan moved the cursor's point on the
		-- counter, which moved the pan, which moved the framing: dragged down off the counter it flew out of the room, and with
		-- the mouse held still it crept along the counter burner by burner)
		-- (kept at the counter tops' height too: a pan pulled off the board was anchored where the cursor's ray met the
		-- floor in front of the counter, and the framing backed up under the ceiling beams: a black band across the view)
		local a = (camAnchor or obj:GetPivot()).Position
		local pts = boxPoints(CFrame.new(math.clamp(a.X, L.lo.X, L.hi.X), math.clamp(a.Y, L.lo.Y, L.hi.Y) + 0.4, math.clamp(a.Z, L.lo.Z, L.hi.Z)), Vector3.new(1, 0.5, 1))
		local function add(p: Vector3) for _, q in boxPoints(CFrame.new(p + Vector3.yAxis * 0.4), Vector3.new(0.85, 0.5, 0.85)) do table.insert(pts, q) end end
		for _, bp in L.burners do add(bp) end
		local sp = Cook.ItemById[obj:GetAttribute("Kind") :: string]
		local f = ctx.room and ctx.room:FindFirstChild("Cooking")
		for _, m in f and f:GetChildren() or {} do
			local ms = m ~= obj and m:IsA("Model") and Cook.ItemById[(m:GetAttribute("Kind") :: string?) or ""]
			if ms and m:GetAttribute("In") == 0 and not m:GetAttribute("Oven") and Rules.CanPour(sp, ms) then add(m:GetPivot().Position) end
		end
		local mid = Vector3.zero
		for _, q in pts do mid += q end
		mid /= #pts
		return clearOfWalls(frame(pts, viewDir(), paperMargin(), 0.95), mid)
	elseif mode == "Plate" and obj and obj.Parent then
		local b = obj:GetPivot().Position
		-- (2026-12-07: with the board up it backed off, and at the counter's end by the wall the wall filled a third of it)
		return clearOfWalls(frame(boxPoints(CFrame.new(b + Vector3.yAxis * 0.6), Vector3.new(2.4, 0.9, 1.8)), viewDir(), paperMargin()), b)
	end
	-- the overview: the desk and the stove (the rectangles round where the cook stands)
	local pts = {}
	local stand = L.stand and L.stand.Position or (L.lo + L.hi) / 2
	for _, r in L.rects do
		if math.abs((r.cf.Position - stand):Dot(L.right)) < 10 then
			for _, sx in { -1, 1 } do
				for _, sz in { -1, 1 } do
					local w = r.cf * Vector3.new(sx * r.half.X, 0, sz * r.half.Y)
					table.insert(pts, w)
					table.insert(pts, w + Vector3.yAxis * 1.1)
				end
			end
		end
	end
	if #pts == 0 then return camera.CFrame end
	-- a little closer than "everything fits" (the user, 2026-11-27: zoom in; from further back a ceiling beam cut across)
	return frame(pts, viewDir(), paperMargin(), 0.82)
end

function ctx.focus(mode: string, obj: Model?, anchor: CFrame?)
	if mode == "Cut" and state.Recipe == "PanFried" and ctx.firstDish() then
		ctx.lesson("Knife", "Hold and move up and down to cut. Release between cuts.")
	end
	if mode == "Carry" and not anchor and obj then anchor = obj:GetPivot() end   -- (where it was picked up: the framing's anchor)
	camMode, camObj, camAnchor = mode, obj, anchor
	-- (the oven and plate close-ups need the whole screen: with the board up they backed out behind the pass / into the wall)
	setBarHidden(mode == "Cut" or mode == "Pan" or mode == "Oven" or mode == "Plate")
	camTarget = nil   -- recomputed next frame (the bar's slide changes the frame)
end
-- a small camera kick (a flip landing, a swirl): eased back with a spring, never more than a few hundredths of a stud
local kick, kickV = Vector3.zero, Vector3.zero
function ctx.kick(v: Vector3)
	kickV += v
end

-- ================================================================ the context Interact works in
ctx.ask = ask
ctx.notice = notice
-- mouse points are screen points; AbsolutePosition sits below the top bar's inset even in an IgnoreGuiInset GUI
local function guiPoint(mp: Vector2): Vector2 return mp - GuiService:GetGuiInset() end
-- A fixed drop target stays reachable in the knife close-up and in the overhead view.
do
	local bin = new("TextButton",gui,{Name="ScrapBin",Visible=false,Size=UDim2.fromOffset(if PHONE then 124 else 156,54),
		Position=UDim2.new(0,12,0.35,0),BackgroundColor3=Color3.fromRGB(74,44,28),Text="",ZIndex=12})
	new("UICorner",bin,{CornerRadius=UDim.new(0,9)})
	new("UIStroke",bin,{ApplyStrokeMode=Enum.ApplyStrokeMode.Border,Color=Board.Gold,Thickness=2})
	local function mark(x:number,y:number,w:number,h:number,tint:Color3)
		new("Frame",bin,{Size=UDim2.fromOffset(w,h),Position=UDim2.fromOffset(x,y),BorderSizePixel=0,BackgroundColor3=tint})
	end
	mark(13,20,20,21,Board.Cream)
	mark(10,15,26,3,Board.Gold)
	mark(19,11,8,4,Board.Gold)
	for x=17,27,5 do mark(x,23,2,14,Board.InkSoft) end
	local label = new("TextLabel",bin,{BackgroundTransparency=1,Position=UDim2.fromOffset(41,4),Size=UDim2.new(1,-46,1,-8),
		Text="",TextWrapped=true,TextColor3=Board.Cream,TextSize=if PHONE then 14 else 17,Font=Board.Font})
	local selected: Model? = nil
	local busy = false
	function ctx.overBin(mp:Vector2): boolean
		local d = guiPoint(mp)-bin.AbsolutePosition
		return bin.Visible and d.X>=0 and d.Y>=0 and d.X<=bin.AbsoluteSize.X and d.Y<=bin.AbsoluteSize.Y
	end
	function ctx.binStep()
		local folder = ctx.room and ctx.room:FindFirstChild("Cooking")
		selected = nil
		for _,m in folder and folder:GetChildren() or {} do
			local piece=m:GetAttribute("Piece")
			if (piece=="Head" or piece=="Tail") and not m:GetAttribute("Oven") then
				local parent = m:GetAttribute("In") or 0
				local board = parent~=0 and folder:FindFirstChild("O"..parent)
				if parent==0 or (board and (Cook.ItemById[board:GetAttribute("Kind")] or {}).Half) then
					selected=m
					label.Text="Discard "..string.lower(piece)
					break
				end
			end
		end
		bin.Visible = selected~=nil
	end
	bin.Activated:Connect(function()
		local scrap=selected
		if busy or not ctx.cooking or not scrap or not scrap.Parent or Interact.Mode()=="drag" then return end
		busy=true
		local ok=ask("Scrap",scrap:GetAttribute("Id"))
		if ok then notice("Scrap discarded") end
		busy=false
	end)
	function ctx.hideBin() bin.Visible=false selected=nil end
end
function ctx.overBar(mp: Vector2): boolean
	if not panel.Visible or barHidden then return false end
	mp = guiPoint(mp)
	local p, s = panel.AbsolutePosition, panel.AbsoluteSize
	return mp.X >= p.X and mp.X <= p.X + s.X and mp.Y >= p.Y and mp.Y <= p.Y + s.Y
end
function ctx.carryZone(on: boolean)
	if carry.Visible == on then return end
	carry.Visible, carrying = on, on
	rack.Visible = ctx.cooking and not rackAway and not on
end
-- a rack tool's slot on screen (viewport point), where it flies home to
function ctx.rackPoint(id: string): Vector2?
	local cell = rackRow:FindFirstChild(id)
	-- lihfolk-ignore: findfirstchild-chain (nil-safe `and`, checked on the next line)
	local slot = cell and cell:FindFirstChild("Slot") :: GuiObject?
	if not slot or not rack.Visible then return nil end
	return slot.AbsolutePosition + slot.AbsoluteSize / 2 + GuiService:GetGuiInset()
end
function ctx.overCarry(mp: Vector2): boolean
	if not carry.Visible then return false end
	mp = guiPoint(mp)
	local p, s = carry.AbsolutePosition, carry.AbsoluteSize
	return mp.X >= p.X and mp.X <= p.X + s.X and mp.Y >= p.Y and mp.Y <= p.Y + s.Y
end
-- the progress bar by the knife / over the mixing bowl; tone = how the pace is going (Clean green, Rough amber, Ragged red)
local TONE = { Clean = Color3.fromRGB(150, 206, 120), Rough = Color3.fromRGB(232, 182, 92), Ragged = Color3.fromRGB(226, 104, 86) }
function ctx.cutBar(at: Vector2?, p: number, tone: string?)
	cutBar.Visible = at ~= nil and p > 0
	if at then
		cutBar.Position = UDim2.fromOffset(at.X / fit.Scale, at.Y / fit.Scale)
		cutFill.Size = UDim2.fromScale(math.clamp(p, 0, 1), 1)
		cutFill.BackgroundColor3 = tone and TONE[tone] or Board.Gold
	end
end
function ctx.gauge(m: Model?) gaugeModel = m end

-- ================================================================ GUIs and controls while cooking
local held: { [LayerCollector]: boolean } = {}
local holdConns: { RBXScriptConnection } = {}
local coreWas: { [Enum.CoreGuiType]: boolean } = {}

local function holdOne(d: Instance)
	if d == gui or not d:IsA("ScreenGui") or held[d :: LayerCollector] ~= nil then return end
	local lc = d :: LayerCollector
	held[lc] = lc.Enabled
	lc.Enabled = false
	table.insert(holdConns, lc:GetPropertyChangedSignal("Enabled"):Connect(function()
		if lc.Enabled and ctx.cooking then held[lc] = true; lc.Enabled = false end
	end))
end

local function hideGuis(on: boolean)
	local pg = player:FindFirstChild("PlayerGui")
	if on then
		for _, t in Enum.CoreGuiType:GetEnumItems() do
			if t ~= Enum.CoreGuiType.All and t ~= Enum.CoreGuiType.Chat then coreWas[t] = StarterGui:GetCoreGuiEnabled(t) end
		end
		for t in coreWas do pcall(function() StarterGui:SetCoreGuiEnabled(t, false) end) end
		if pg then
			for _, d in pg:GetChildren() do holdOne(d) end
			table.insert(holdConns, pg.ChildAdded:Connect(holdOne))
		end
	else
		for _, c in holdConns do c:Disconnect() end
		table.clear(holdConns)
		for lc, was in held do if lc.Parent then lc.Enabled = was end end
		table.clear(held)
		for t, was in coreWas do pcall(function() StarterGui:SetCoreGuiEnabled(t, was) end) end
		table.clear(coreWas)
	end
end

local SINK = "CookingSink"
local function controls(on: boolean)
	if on then
		CAS:UnbindAction(SINK)
	else   -- the hotbar keys and Backspace would take a rod out mid-recipe; Q / E turn what's held
		CAS:BindActionAtPriority(SINK, function() return Enum.ContextActionResult.Sink end, false, Enum.ContextActionPriority.High.Value + 50,
			Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three, Enum.KeyCode.Four, Enum.KeyCode.Five, Enum.KeyCode.Six, Enum.KeyCode.Seven,
			Enum.KeyCode.Eight, Enum.KeyCode.Nine, Enum.KeyCode.Backquote, Enum.KeyCode.Backspace, Enum.KeyCode.Space)
	end
	PPS.Enabled = on   -- the Cook / Serve prompts would take E
end

local fovWas = 70
local camBase: CFrame? = nil        -- the camera before its lean toward the cursor
local camSway = Vector2.zero        -- the eased lean (-1..1 each way)
local leaving: { t0: number, from: CFrame, to: CFrame }? = nil
local carryingIn: string? = nil   -- the room whose pass this player carries a dish to

local closePantryHook: () -> () = function() end
local function enter(roomName: string)
	closePantryHook()
	camBase, camSway = nil, Vector2.zero
	placeTopLeft()   -- (the top bar's height is known by now)
	-- lihfolk-ignore: findfirstchild-chain (a `::` cast of an optional, checked right after)
	local room = workspace:WaitForChild("Interiors"):FindFirstChild(roomName) :: Model?
	if not room then return end
	ctx.room = room
	ctx.L = Rules.Layout(room)
	do   -- the ceiling over the cook (the camera stays under it)
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = { room }
		local from = ctx.L.stand and ctx.L.stand.Position + Vector3.yAxis * 4 or room:GetPivot().Position
		local hit = workspace:Raycast(from, Vector3.yAxis * 40, params)
		ceiling = hit and hit.Position.Y - 0.6 or math.huge
	end
	-- nothing hangs over the counters while cooking (2026-12-07, the user: "make everything on the ceiling invisible when
	-- cooking so it prevent any future bugs"): the room's loose meshes wholly above the counter tops (the hanging lanterns
	-- and the decor over the pass, the rail and lamp shades over the work area) are hidden on this screen. Their lamps
	-- stay lit (the lights live on the Lights part); walls and the ceiling slab (they collide) stay
	ctx.hidden = {}
	for _, p in room:GetChildren() do
		if p:IsA("MeshPart") and not p.CanCollide and p.Position.Y - p.Size.Y / 2 > ctx.L.hi.Y + 0.3 then
			p.LocalTransparencyModifier = 1
			table.insert(ctx.hidden, p)
		end
	end
	ctx.lessons = {}
	ctx.cooking = true
	do   -- an order taken or served while cooking: the sheet's order line and arrow follow
		local f = room:FindFirstChild("Tickets")
		ctx.ticketCons = f and { f.ChildAdded:Connect(function() redraw() end), f.ChildRemoved:Connect(function() redraw() end) } or {}
	end
	fovWas = camera.FieldOfView
	leaving = nil
	camera.CameraType = Enum.CameraType.Scriptable
	ctx.focus("Overview")
	hideGuis(true)
	-- (a phone: the thumbstick and jump button go, as under any menu; after hideGuis, which keeps their GUI's own state)
	if PHONE then UI.MenuShown("Cooking", true) end
	controls(false)
	gui.Enabled = true
	panel.Visible, leave.Visible, lvBox.Visible = true, true, true
	panel.Position = BAR_POS
	barHidden = false
	local cursor = game:GetService("GamepadService")
	if UIS.PreferredInput == Enum.PreferredInput.Gamepad and not cursor.GamepadCursorEnabled then
		ctx.cursorMode = StarterGui.VirtualCursorMode
		StarterGui.VirtualCursorMode = Enum.VirtualCursorMode.Enabled
		cursor:EnableGamepadCursor()
		ctx.openedCursor = cursor.GamepadCursorEnabled
	end
	redraw()
end

local function leaveKitchen(carrying: boolean)
	if not ctx.cooking then return end
	ctx.hideBin()
	ctx.cooking = false
	if ctx.openedCursor then
		ctx.openedCursor = nil
		game:GetService("GamepadService"):DisableGamepadCursor()
	end
	if ctx.cursorMode then
		StarterGui.VirtualCursorMode = ctx.cursorMode
		ctx.cursorMode = nil
	end
	for _, c in ctx.ticketCons or {} do c:Disconnect() end
	ctx.ticketCons = nil
	for _, p in ctx.hidden or {} do p.LocalTransparencyModifier = 0 end
	ctx.hidden = nil
	Interact.Reset()
	local char = player.Character
	-- lihfolk-ignore: findfirstchild-chain (a `::` cast of an optional, checked right after)
	local head = char and char:FindFirstChild("Head") :: BasePart?
	leaving = { t0 = os.clock(), from = camera.CFrame,
		to = head and CFrame.lookAt(head.Position - head.CFrame.LookVector * 9 + Vector3.yAxis * 3.5, head.Position) or camera.CFrame }
	local cc = char
	task.delay(0.95, function()
		if ctx.cooking or not cc then return end
		for _, d in cc:GetDescendants() do
			if d:IsA("BasePart") or d:IsA("Decal") then (d :: any).LocalTransparencyModifier = 0 end
		end
	end)
	hideGuis(false)
	if PHONE then UI.MenuShown("Cooking", false) end   -- (after hideGuis: the HUD it gave back then steps in again)
	controls(true)
	touchStep(false)
	panel.Visible, leave.Visible, req.Visible, gauge.Visible, actionBtn.Visible = false, false, false, false, false
	cutBar.Visible = false
	ctx.carryZone(false)
	lvBox.Visible, rack.Visible = false, false
	for _, r in ovenRows do r.slip.Visible = false end
	clock.Text, clockSub.Text = "", ""
	gui.Enabled = carrying
end

leave.Activated:Connect(function() task.spawn(ask, "Cancel") end)

-- ================================================================ the walk-in pantry (2026-11-27)
-- Walking into the room's pantry (its PantryZone) eases the camera up to the ceiling (PantryCam -> PantryLook, zoomed
-- to fit the stand) and opens the shop over the bottom of the screen: every ingredient with what the player has, the
-- pack and its price, BUY. Ingredients are only bought here, before cooking (the server checks the player stands in the
-- pantry and isn't cooking). Walking out, or LEAVE, eases the camera back.
local PH = PHONE and 118 or 250   -- (phone 2026-12-13: was 172, as low as the cooking tray now)
-- the pantry shop: the same oak board, its sign, the coins on the frame, each ingredient a pinned card with a brass BUY
-- (phone: on the board's layer, full width and low, like the cooking board)
local shop, shopInside = Board.Board(broot, "Pantry", PHONE and UDim2.new(0, 8, 1, -PH - 4) or UDim2.new(0.5, -460, 1, -PH - 10),
	PHONE and UDim2.new(1, -16, 0, PH) or UDim2.fromOffset(920, PH))
if PHONE then thinFrame(shop, shopInside) end
shop.Visible = false
do   -- (phone: a low sign, as on the cooking board)
	local p, l = Board.Plaque(shop, "THE PANTRY", "Crate", PHONE and { Position = UDim2.fromOffset(24, -22), Size = UDim2.fromOffset(170, 30) }
		or { Position = UDim2.fromOffset(40, -30), Size = UDim2.fromOffset(260, 52) })
	if PHONE then
		-- lihfolk-ignore: findfirstchild-chain (Board.Plaque made its Icon just now)
		(p:FindFirstChild("Icon") :: ImageLabel).Size = UDim2.fromOffset(34, 34)
		l.Position, l.Size = UDim2.fromOffset(30, 0), UDim2.new(1, -38, 1, -4)
	end
end
local coinsBox = Board.Image(shop, "Tab", { AnchorPoint = Vector2.new(1, 0), Position = PHONE and UDim2.new(1, -24, 0, -20) or UDim2.new(1, -40, 0, -26),
	Size = PHONE and UDim2.fromOffset(150, 34) or UDim2.fromOffset(210, 48), ZIndex = 6 }, 0.36)
Board.Icon(coinsBox, "Coins", PHONE and 26 or 36, { Position = PHONE and UDim2.fromOffset(8, 3) or UDim2.fromOffset(10, 3), ZIndex = 7 })
local coinsLabel = Board.OnWood(Board.Label(coinsBox, "", 20, Board.Gold, { Position = UDim2.fromOffset(PHONE and 38 or 52, 0), Size = UDim2.new(1, PHONE and -48 or -64, 1, -4),
	TextXAlignment = Enum.TextXAlignment.Right, ZIndex = 7, TextScaled = PHONE }))
if PHONE then new("UITextSizeConstraint", coinsLabel, { MaxTextSize = 18, MinTextSize = 10 }) end
local shopCards = scroller(shopInside)
local shopLeave = Board.Tab(broot, "LEAVE", "Door", false)
shopLeave.Name = "LeavePantry"   -- (over the coins plank, clear of it; phone: top left under Roblox's bar, where the kitchen's LEAVE stands)
shopLeave.AnchorPoint, shopLeave.Position, shopLeave.Size, shopLeave.Visible = Vector2.new(1, 1), UDim2.new(0.5, 420, 1, -PH - 46), UDim2.fromOffset(136, 48), false
if PHONE then shopLeave.AnchorPoint, shopLeave.Size = Vector2.zero, UDim2.fromOffset(136, 38) end

local pantry = { open = false, dismissed = false, room = nil :: Model?, zone = nil :: BasePart?, target = nil :: CFrame?, fov = 50,
	fovWas = 70, stock = {} :: { [string]: number }, busy = false }

-- a BUY the player can't afford rests greyed (it still asks the server, whose answer says why)
local shopBuys: { { btn: ImageButton, price: number } } = {}
local function refreshBuys()
	local money = (player:GetAttribute("Money") :: number?) or 0
	for _, e in shopBuys do Board.SetEnabled(e.btn, money >= e.price) end
end

local function drawShop()
	for _, c in shopCards:GetChildren() do
		if c:IsA("GuiObject") then c:Destroy() end
	end
	table.clear(shopBuys)
	coinsLabel.Text = string.format("%d", (player:GetAttribute("Money") :: number?) or 0)
	local order = 0
	for _, cat in Cook.Categories do
		for _, it in Cook.Ingredients do
			local listing = Econ.Ingredients[it.Id]
			if it.Cat == cat and listing then
				order += 1
				local n = pantry.stock[it.Id] or 0
				local vm = it.Spice and KIT:FindFirstChild(it.Id .. "Jar") or (KIT:FindFirstChild("Cuts") and (KIT :: any).Cuts:FindFirstChild(it.Id))
				local b = card(shopCards, PHONE and 220 or 124, it.Name, nil, vm, nil, false, false, order, nil,
					{ h = PHONE and PH - 52 or PH - 50 - 32, badge = "x" .. n, foot = PHONE and 34 or 38 })
				local buy = Board.Button(b, string.format("%d for %d", listing.Pack, listing.Price), "Coins", 14)
				buy.Size, buy.Position = UDim2.new(1, -8, 0, 38), UDim2.new(0, 4, 1, -42)
				if PHONE then buy.Size, buy.Position = UDim2.new(1, -82, 0, 30), UDim2.new(0, 76, 1, -34) end   -- (under the name, beside the picture)
				table.insert(shopBuys, { btn = buy, price = listing.Price })
				buy.Activated:Connect(function()
					if pantry.busy then return end
					pantry.busy = true
					task.spawn(function()
						local ok, msg, stock = fn:InvokeServer("Buy", it.Id)
						pantry.busy = false
						if typeof(stock) == "table" then pantry.stock = stock end
						notice(msg or "", not ok)
						if ok then FX.Sound("Pickup", nil, 0.5) end
						if pantry.open then drawShop() end
					end)
				end)
			end
		end
	end
	refreshBuys()
end

-- the ceiling camera: fixed at PantryCam (just under the pantry's ceiling), looking down at the produce stand (PantryLook
-- is its middle), pitched so the stand shows in the screen above the shop, with the narrowest view that shows all of it
local function pantryView(room: Model, zone: BasePart): (CFrame?, number)
	local cam, look = Rules.ByKind(room, "PantryCam")[1], Rules.ByKind(room, "PantryLook")[1]
	if not cam or not look then return nil, 50 end
	local box = CFrame.new(look.Position + Vector3.yAxis * 0.2) * zone.CFrame.Rotation * CFrame.new(-0.35, 0, 0)
	local pts = boxPoints(box, Vector3.new(1.15, 1.3, 2.05))
	local vp = camera.ViewportSize
	local s = fit.Scale
	local top, bottom = 1 - 24 * s / vp.Y * 2, 1 - (vp.Y - (PH + 50) * bfit.Scale) / vp.Y * 2   -- NDC y the stand must stay within (above the board's sign)
	local mid = (top + bottom) / 2
	local d0 = (look.Position - cam.Position).Unit
	local axis = d0:Cross(Vector3.yAxis).Unit
	for fov = 26, 80, 2 do
		local tanV = math.tan(math.rad(fov / 2))
		local tanH = tanV * vp.X / vp.Y
		for _, sign in { 1, -1 } do
			local d = CFrame.fromAxisAngle(axis, sign * math.atan(mid * tanV)) * d0
			local cf = CFrame.lookAt(cam.Position, cam.Position + d)
			local c = cf:PointToObjectSpace(look.Position)
			if (c.Y / (-c.Z * tanV) - mid) ^ 2 < 0.01 then   -- this way round the stand's middle sits in the region's middle
				local inside = true
				for _, p in pts do
					local l = cf:PointToObjectSpace(p)
					local x, y = l.X / (-l.Z * tanH), l.Y / (-l.Z * tanV)
					if l.Z > -0.1 or math.abs(x) > 0.95 or y > top or y < bottom then inside = false break end
				end
				if inside then return cf, fov end
			end
		end
	end
	return CFrame.lookAt(cam.Position, look.Position), 70
end

local function openPantry(room: Model, zone: BasePart)
	local cf, fov = pantryView(room, zone)
	if not cf then return end
	pantry.open, pantry.room, pantry.zone, pantry.target, pantry.fov = true, room, zone, cf, fov
	pantry.fovWas = camera.FieldOfView
	leaving = nil
	UI.CloseOthers("Pantry")
	hideGuis(true)
	gui.Enabled = true
	shop.Visible, shopLeave.Visible = true, true
	if PHONE then shopLeave.Position = UDim2.fromOffset(14, GuiService:GetGuiInset().Y / bfit.Scale + 6) end
	drawShop()
	task.spawn(function()
		local ok, _, stock = fn:InvokeServer("Pantry")
		if ok and typeof(stock) == "table" then pantry.stock = stock end
		if pantry.open then drawShop() end
	end)
end

local function closePantry()
	if not pantry.open then return end
	pantry.open = false
	shop.Visible, shopLeave.Visible = false, false
	hideGuis(false)
	gui.Enabled = false
	local char = player.Character
	-- lihfolk-ignore: findfirstchild-chain (a `::` cast of an optional, checked right after)
	local head = char and char:FindFirstChild("Head") :: BasePart?
	camFov, fovWas = camera.FieldOfView, pantry.fovWas
	local cc = char
	task.delay(0.95, function()
		if ctx.cooking or pantry.open or not cc then return end
		for _, d in cc:GetDescendants() do
			if d:IsA("BasePart") or d:IsA("Decal") then (d :: any).LocalTransparencyModifier = 0 end
		end
	end)
	leaving = { t0 = os.clock(), from = camera.CFrame,
		to = head and CFrame.lookAt(head.Position - head.CFrame.LookVector * 9 + Vector3.yAxis * 3.5, head.Position) or camera.CFrame }
end

closePantryHook = closePantry
shopLeave.Activated:Connect(function()
	pantry.dismissed = true   -- until the player walks out and in again
	closePantry()
end)
player:GetAttributeChangedSignal("Money"):Connect(function()
	if pantry.open then
		coinsLabel.Text = string.format("%d", (player:GetAttribute("Money") :: number?) or 0)
		refreshBuys()
	end
end)

-- is the player standing in their room's pantry? (`grow` widens the rectangle: in just past the curtain, out at +0.5)
local function inPantryZone(grow: number): (Model?, BasePart?)
	local name = player:GetAttribute("Interior")
	local folder = workspace:FindFirstChild("Interiors")
	local room = typeof(name) == "string" and folder and folder:FindFirstChild(name)
	local char = player.Character
	-- lihfolk-ignore: findfirstchild-chain (nil-safe `and`, checked before use)
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not room or not room:IsA("Model") or not hrp then return nil, nil end
	local zone = Rules.ByKind(room, "PantryZone")[1]
	local sz = zone and zone:GetAttribute("Size") :: Vector3?
	if not zone or not sz then return nil, nil end
	local l = zone.CFrame:PointToObjectSpace(hrp.Position)
	if math.abs(l.X) <= sz.X / 2 + grow and math.abs(l.Z) <= sz.Z / 2 + grow and math.abs(l.Y) < 6 then return room, zone end
	return nil, nil
end

task.spawn(function()
	while true do
		task.wait(0.15)
		if ctx.cooking or carryingIn then
			if pantry.open then closePantry() end
		elseif pantry.open then
			if not inPantryZone(0.5) then closePantry() end
		else
			local room, zone = inPantryZone(-0.05)
			if not room then
				pantry.dismissed = false
			elseif not pantry.dismissed then
				openPantry(room :: Model, zone :: BasePart)
			end
		end
	end
end)

-- ================================================================ STOP (kid-friendly pass, 2026-12-04)
-- One big round button under the pans' bar (the reference's idea, the board's look: a brass rim, a honey face, an inked stop
-- square, the word under it). Grey and still until the food in the shown pan / pot is cooked (the bar's yellow), then it
-- wakes with a keyed pop and breathes; a press squashes it and turns that burner off at once (CookingServer ops.Stop).
-- Hand-keyed like the pan's flip: keys { time, value }, Catmull-Rom between them. One local (`stop`): this script is at
-- Luau's 200-registers limit, so the rest lives in a function of its own
local stop: any = (function()
	local stop: any = {}
	local function keyed(K: { { number } }, t: number): number
		if t <= K[1][1] then return K[1][2] end
		if t >= K[#K][1] then return K[#K][2] end
		local i = 1
		while K[i + 1][1] < t do i += 1 end
		local p0, p1, p2, p3 = K[math.max(1, i - 1)], K[i], K[i + 1], K[math.min(#K, i + 2)]
		local u = (t - p1[1]) / (p2[1] - p1[1])
		local a, b, c, d = p0[2], p1[2], p2[2], p3[2]
		return 0.5 * (2 * b + (-a + c) * u + (2 * a - 5 * b + 4 * c - d) * u * u + (-a + 3 * b - 3 * c + d) * u * u * u)
	end
	local WAKE = { { 0, 1 }, { 0.07, 0.9 }, { 0.2, 1.16 }, { 0.32, 0.95 }, { 0.44, 1.04 }, { 0.58, 1 } }   -- dips, springs up, settles
	local PRESS = { { 0, 1 }, { 0.05, 0.84 }, { 0.17, 1.08 }, { 0.29, 0.97 }, { 0.4, 1 } }                 -- squashed, bounces back
	local HOP = { { 0, 1 }, { 0.06, 0.82 }, { 0.18, 1.32 }, { 0.32, 0.93 }, { 0.46, 1.05 }, { 0.6, 1 } }    -- the spatula reaches the orange
	local D = Cook.Doneness
	local SIZE = PHONE and 84 or 92
	local btn = new("TextButton", broot, { Name = "Stop", AnchorPoint = Vector2.new(0.5, 0), Size = UDim2.fromOffset(SIZE, SIZE + 26),
		BackgroundTransparency = 1, Text = "", AutoButtonColor = false, Visible = false, ZIndex = 12 })
	local scale = new("UIScale", btn)
	local glow = Board.Image(btn, "Glow", { Name = "Glow", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(SIZE / 2, SIZE / 2),
		Size = UDim2.fromOffset(SIZE + 70, SIZE + 70), ImageColor3 = Board.Gold, ImageTransparency = 1, ZIndex = 11 }, 0.6)
	local rim = new("Frame", btn, { Name = "Rim", Size = UDim2.fromOffset(SIZE, SIZE), BackgroundColor3 = Color3.fromRGB(176, 124, 52), BorderSizePixel = 0, ZIndex = 12 })
	new("UICorner", rim, { CornerRadius = UDim.new(1, 0) })
	new("UIStroke", rim, { Color = Color3.fromRGB(46, 26, 12), Thickness = 2.5 })
	local face = new("Frame", rim, { Name = "Face", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(1, -14, 1, -14),
		BackgroundColor3 = Color3.fromRGB(244, 186, 84), BorderSizePixel = 0, ZIndex = 13 })
	new("UICorner", face, { CornerRadius = UDim.new(1, 0) })
	new("UIStroke", face, { Color = Color3.fromRGB(120, 72, 26), Thickness = 1.5 })
	local square = new("Frame", face, { Name = "Square", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(0.36, 0.36),
		BackgroundColor3 = Board.Ink, BorderSizePixel = 0, ZIndex = 14 })
	new("UICorner", square, { CornerRadius = UDim.new(0.18, 0) })
	local word = Board.OnWood(Board.Label(btn, "STOP", 22, Board.Cream, { Name = "Word", AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, SIZE + 1), Size = UDim2.fromOffset(SIZE + 40, 24), TextXAlignment = Enum.TextXAlignment.Center, ZIndex = 12 }))
	local breathe = TweenService:Create(glow, TweenInfo.new(1.1, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), { ImageTransparency = 0.72 })
	local on: boolean? = nil
	local t0, keys = -10, WAKE
	local shown: Model? = nil   -- the pan / pot the bar shows (a press stops this one: a two-stage dish has two hot)
	local x, v, rot, rotV, hopT, wasOrange = 0, 0, 0, 0, -10, false
	local function setOn(want: boolean)
		if on == want then return end
		on = want
		if want then t0, keys = os.clock(), WAKE end
		face.BackgroundColor3 = want and Color3.fromRGB(244, 186, 84) or Color3.fromRGB(176, 166, 152)
		square.BackgroundTransparency = want and 0 or 0.45
		word.TextTransparency = want and 0 or 0.4
		if want then glow.ImageTransparency = 0.25; breathe:Play() else breathe:Cancel(); glow.ImageTransparency = 1 end
	end
	setOn(false)
	stop.btn = btn
	btn.Activated:Connect(function()
		local pan = shown
		if not pan or not pan.Parent then return end
		t0, keys = os.clock(), PRESS
		local id = pan:GetAttribute("Id")
		local perfect = x * SPAN >= D.Perfect and x * SPAN <= D.Over
		local sp = Cook.ItemById[pan:GetAttribute("Kind") :: string]
		task.spawn(function()
			local ok, msg = ask("Stop", id)
			if not ok then
				if msg and msg ~= "" then notice(msg, true) end
				return
			end
			local at = pan:GetPivot() * (sp and sp.Bowl or Vector3.zero) + Vector3.yAxis * 1.1
			FX.Pop(perfect and "PERFECT!" or "COOKED!", at, perfect and Color3.fromRGB(255, 170, 70) or Color3.fromRGB(255, 226, 130))
			FX.Sound("Success", at, 0.5, perfect and 1.1 or 0.95)
			-- what comes next: a two-stage dish's first pan is tipped into its second cookware, anything else is served
			local r = Cook.RecipeById[tostring(state.Recipe)]
			local kind = pan:GetAttribute("Kind")
			local nextStep = if r and r.Pre and r.Pre.In == kind and r.Cookware ~= kind
				then "tip it " .. (r.Cookware == "BakingTray" and "onto" or "into") .. " the " .. Cook.ItemById[r.Cookware].Name:lower()
				else "pour it " .. (((r and r.Serveware == "Bowl") or (sp and sp.Soup)) and "into a bowl" or "onto a plate")
			notice("Now " .. nextStep)
		end)
	end)
	-- every frame while cooking: `pan` = what the bar shows (nil: no bar, no button)
	function stop.frame(dt: number, pan: Model?)
		shown = pan
		btn.Visible = pan ~= nil
		if not pan then return end
		local id = pan:GetAttribute("Id")
		local f = ctx.room:FindFirstChild("Cooking")
		local lo = math.huge
		for _, m in f and f:GetChildren() or {} do
			if m:IsA("Model") and m:GetAttribute("In") == id and m:GetAttribute("Kind") == "Food" then
				lo = math.min(lo, (m:GetAttribute("DA") :: number?) or 0, (m:GetAttribute("DB") :: number?) or 0)
			end
		end
		if lo == math.huge then lo = 0 end
		local now = os.clock()
		-- the spatula follows the food on a spring (a little overshoot), leans back as it slides, then settles upright
		local target = math.clamp(lo / SPAN, 0, 1)
		if pan ~= stop.pan then stop.pan, x, v, rot, rotV = pan, target, 0, 0, 0 end
		v += ((target - x) * 160 - v * 18) * dt
		x += v * dt
		rotV += ((-v * 40 - rot) * 120 - rotV * 12) * dt
		rot += rotV * dt
		gMark.Position = UDim2.fromScale(math.clamp(x, 0, 1), 0.5)
		gMark.Rotation = math.clamp(rot, -25, 25)
		local orange = lo >= D.Perfect and lo <= D.Over
		if orange and not wasOrange then hopT = now end
		wasOrange = orange;
		(gMark:FindFirstChildOfClass("UIScale") :: UIScale).Scale = keyed(HOP, now - hopT)
		local ready = pan:GetAttribute("Ready") == true
		setOn(ready)
		if not ready then
			gLabel.Text = pan:GetAttribute("Catch") and "Click the pot to swirl it" or "Wait for the yellow"
		elseif orange then
			gLabel.Text = "Perfect! Press STOP now"
		elseif lo < D.Perfect then
			gLabel.Text = "Cooked. Press STOP, or wait for the orange"
		else
			gLabel.Text = "All done. Press STOP"
		end
		-- beside the slip, level with the bar, where there is room before the recipe paper / the screen edge (under the
		-- slip it hides the pan); else under the slip like a medallion (phones: its own layer, big enough to tap)
		local a, sz, o = gauge.AbsolutePosition, gauge.AbsoluteSize, broot.AbsolutePosition
		local edge = math.min(req.Visible and req.AbsolutePosition.X - ctx.paperDX * fit.Scale or math.huge, workspace.CurrentCamera.ViewportSize.X)
		btn.Position = if edge - (a.X + sz.X) >= (SIZE + 24) * bfit.Scale
			then UDim2.fromOffset((a.X + sz.X - o.X) / bfit.Scale + SIZE / 2 + 14, (a.Y + sz.Y / 2 - o.Y) / bfit.Scale - SIZE / 2)
			else UDim2.fromOffset((a.X + sz.X / 2 - o.X) / bfit.Scale, (a.Y + sz.Y - o.Y) / bfit.Scale - 8)
		scale.Scale = keyed(keys, now - t0)
	end
	return stop
end)()

-- the recipe paper steps aside while something is dragged over it (2026-12-07, the user: "when you're dragging something
-- over the recipe hide it"): it slides off the right edge while the cursor is over where it hangs, and comes back when the
-- cursor leaves or the thing is let go. Only its place moves (req.Visible still says a recipe is shown: the camera's
-- framing keeps its margin, nothing reframes mid-drag). ctx.paperDX = how far out it is now (offset units)
ctx.paperDX = 0
ctx.paperStep = (function()
	local away = 0
	local home: { Vector2 }? = nil   -- its box on screen (top-left, size) when last all the way in
	return function(dt: number)
		if away < 0.002 then home = { req.AbsolutePosition, req.AbsoluteSize } end
		local want = 0
		if home and req.Visible and Interact.Mode() == "drag" then
			local mp = (Interact.Cursor and Interact.Cursor() or UIS:GetMouseLocation()) - GuiService:GetGuiInset()   -- (the finger on touch)
			local p, sz, pad = home[1], home[2], 16 * fit.Scale
			if mp.X >= p.X - pad and mp.X <= p.X + sz.X + pad and mp.Y >= p.Y - pad and mp.Y <= p.Y + sz.Y + pad then want = 1 end
		end
		away += (want - away) * (1 - math.exp(-dt * (want > away and 16 or 9)))
		if want == 0 and away < 0.002 then away = 0 end
		local dx = away * (PAPER_W + 60)
		if dx == ctx.paperDX then return end
		ctx.paperDX = dx
		req.Position = UDim2.new(1, -14 + dx, 0, 18)
		placePaperDecor()   -- (its shadow and pin follow)
	end
end)()

-- ================================================================ every frame: camera, clock, gauge
RunService:BindToRenderStep("CookCamera", Enum.RenderPriority.Camera.Value + 20, function(dt: number)
	if not ctx.cooking then stop.btn.Visible = false end   -- (left the kitchen, maybe carrying: the GUI stays on)
	if leaving then
		local u = math.clamp((os.clock() - leaving.t0) / 0.9, 0, 1)
		local e = u < 0.5 and 4 * u * u * u or 1 - (-2 * u + 2) ^ 3 / 2
		camera.CameraType = Enum.CameraType.Scriptable
		camera.CFrame = leaving.from:Lerp(leaving.to, e)
		camera.FieldOfView = camFov + (fovWas - camFov) * e
		if u >= 1 then
			leaving = nil
			camera.CameraType = Enum.CameraType.Custom
			camera.FieldOfView = fovWas
		end
		return
	end
	if pantry.open and pantry.target then
		camera.CameraType = Enum.CameraType.Scriptable
		local k = 1 - math.exp(-dt * 4)
		camera.CFrame = camera.CFrame:Lerp(pantry.target :: CFrame, k)
		camera.FieldOfView = camera.FieldOfView + (pantry.fov - camera.FieldOfView) * k
		local char = player.Character   -- the player stands right under the ceiling camera: out of their own view
		if char then
			for _, d in char:GetDescendants() do
				if d:IsA("BasePart") or d:IsA("Decal") then (d :: any).LocalTransparencyModifier = 1 end
			end
		end
		return
	end
	if not ctx.cooking then return end
	ctx.paperStep(dt)
	ctx.binStep()
	camera.CameraType = Enum.CameraType.Scriptable
	if camMode ~= "Cut" or not camTarget then camTarget = cameraFor(camMode, camObj) end
	camera.FieldOfView = camera.FieldOfView + (camFov - camera.FieldOfView) * (1 - math.exp(-dt * 6))
	camBase = (camBase or camera.CFrame):Lerp(camTarget :: CFrame, 1 - math.exp(-dt * 6))
	-- a living camera (the user, 2026-11-27): in the overview it leans a little toward the cursor (a few degrees each
	-- way, eased). The close-ups (cutting, the pan, pouring) stay steady: they need the mouse precise
	local want = Vector2.zero
	if camMode == "Overview" then
		local m, vp = UIS:GetMouseLocation(), camera.ViewportSize
		want = Vector2.new(math.clamp(m.X / vp.X * 2 - 1, -1, 1), math.clamp(m.Y / vp.Y * 2 - 1, -1, 1))
	end
	camSway = camSway:Lerp(want, 1 - math.exp(-dt * 2.5))
	-- the kick: a damped spring (stiff, a little bounce) so a flip or a swirl is felt, then settles
	kickV += (-kick * 220 - kickV * 18) * dt
	kick += kickV * dt
	camera.CFrame = (camBase :: CFrame) * CFrame.new(kick) * CFrame.Angles(-camSway.Y * math.rad(2), -camSway.X * math.rad(3.5), 0)
	-- the cook's own body stays out of the way
	local char = player.Character
	if char then
		for _, d in char:GetDescendants() do
			if d:IsA("BasePart") or d:IsA("Decal") then (d :: any).LocalTransparencyModifier = 1 end
		end
	end
	-- the clock
	if state.T0 then
		local secs = math.max(0, workspace:GetServerTimeNow() - state.T0)
		clock.Text = string.format("%d:%02d", secs // 60, math.floor(secs % 60))
		local r = Cook.RecipeById[state.Recipe or ""]
		local best = state.Best and state.Best[state.Recipe or ""]
		clockSub.Text = r and (string.format("Par %d:%02d", r.Par // 60, r.Par % 60) .. (best and string.format("    Best %d:%02d", best // 60, math.floor(best % 60)) or "")) or ""
		clock.TextColor3 = r and secs > r.Par and Color3.fromRGB(240, 170, 140) or Board.Gold
	else
		clock.Text, clockSub.Text = "", ""
	end
	-- the oven slips (2026-11-30): one per oven that has a tray in it, stacked under LEAVE (desktop) / the level chip (phone)
	do
		local f = ctx.room and ctx.room:FindFirstChild("Cooking")
		local trays: { [number]: Model } = {}
		for _, m in f and f:GetChildren() or {} do
			local k = m:GetAttribute("Oven")
			if typeof(k) == "number" and m:IsA("Model") then trays[k] = m end
		end
		-- (phone: one row of low slips just under the cooking level, the second beside the first: below them are the board's signs)
		local y = GuiService:GetGuiInset().Y / bfit.Scale + 6 + 52 + (PHONE and 59 or 4)   -- (desktop: the level box under LEAVE is now a chip beside it)
		-- (a short phone has no gap there: the row rises over the cooking level, clear of the signs 28 over the board)
		if PHONE then y = math.min(y, broot.AbsoluteSize.Y / bfit.Scale - H - 4 - 28 - 61) end
		local x = 14
		for k = 1, 2 do
			local tm = trays[k]
			local row = (tm or ovenRows[k]) and ovenRow(k) or nil
			if row then
				row.slip.Visible = tm ~= nil
				if tm then
					row.slip.Position = UDim2.fromOffset(x, y)
					if PHONE then x += 308 else y += 120 end
					local id = tm:GetAttribute("Id")
					local lo, hi, names, seen = math.huge, 0, {}, {}
					for _, m in f and f:GetChildren() or {} do
						if m:GetAttribute("In") == id and m:GetAttribute("Kind") == "Food" then
							local a, b = (m:GetAttribute("DA") :: number?) or 0, (m:GetAttribute("DB") :: number?) or 0
							lo, hi = math.min(lo, a, b), math.max(hi, a, b)
							local src = m:GetAttribute("Src") :: string?
							local nm = m:GetAttribute("Food") == "Fish" and "fish" or (src and Cook.IngredientById[src] and Cook.IngredientById[src].Name:lower()) or "food"
							if not seen[nm] then seen[nm] = true; table.insert(names, nm) end
						end
					end
					if lo == math.huge then lo = 0 end
					local bake = (tm:GetAttribute("Bake") :: number?) or Cook.Oven.Default
					local heat = math.max((tm:GetAttribute("Heat") :: number?) or 0, 0.05)
					local D = Cook.Doneness
					row.title.Text = "Oven " .. k .. ": " .. (#names > 0 and table.concat(names, ", ") or "empty tray")
					row.mark.Position = UDim2.fromScale(math.clamp(lo / SPAN, 0, 1), 0.5)
					local function secs(to: number, d: number): number return math.max(0, math.ceil((to - d) * bake / heat)) end
					Board.SetEnabled(row.take, lo >= D.Good)
					if lo >= D.Over then
						row.line.Text, row.line.TextColor3 = "All done: take it out", Board.Ink
					elseif lo >= D.Perfect then
						row.line.Text, row.line.TextColor3 = "Perfect! Take it out now", Color3.fromRGB(196, 96, 20)
					elseif lo >= D.Good then
						row.line.Text, row.line.TextColor3 = string.format("Baked! Orange in %ds", secs(D.Perfect, lo)), Board.Green
					elseif heat < 0.95 and lo < 0.05 then
						row.line.Text, row.line.TextColor3 = "Heating up...", Board.InkSoft
					else
						row.line.Text, row.line.TextColor3 = string.format("Baking: ready in %ds", secs(D.Good, lo)), Board.Ink
					end
				end
			end
		end
	end
	-- the gauge: the pan being shaken, else the hottest pan with food in it (not a tray baking in the oven: its own slip)
	local pan = gaugeModel
	if not pan or not pan.Parent then
		pan = nil
		local f = ctx.room and ctx.room:FindFirstChild("Cooking")
		local hot = 0.05
		for _, m in f and f:GetChildren() or {} do
			local heat = m:GetAttribute("Heat") :: number?
			if m:IsA("Model") and heat and heat > hot and ((m:GetAttribute("Food") :: number?) or 0) > 0 and not m:GetAttribute("Oven") then pan, hot = m, heat end
		end
	end
	gauge.Visible = pan ~= nil
	stop.frame(dt, gauge.Visible and pan or nil)
	touchStep(true)
end)

-- the pass's Serve prompt shows (on this client) only while carrying a dish: it shares E with the Cook prompt
local function servePrompts()
	for _, r in workspace:WaitForChild("Interiors"):GetChildren() do
		for _, d in r:GetDescendants() do
			if d:IsA("ProximityPrompt") and d.Name == "ServePrompt" then d.Enabled = carryingIn == r.Name end
			if d:IsA("ProximityPrompt") and d.Parent and d.Parent.Name == "CookPrompt" then d.Enabled = carryingIn == nil end
		end
	end
end
task.spawn(function()
	task.wait(3)   -- the server wires the rooms after they load
	servePrompts()
end)
workspace:WaitForChild("Interiors").DescendantAdded:Connect(function(d)
	if d:IsA("ProximityPrompt") and d.Name == "ServePrompt" then task.defer(servePrompts) end
end)

-- ================================================================ the server
push.OnClientEvent:Connect(function(kind: string, data: any)
	if kind == "FX" then
		if data.Kind == "Notice" then notice(data.Text or "") return end
		FX.OnFX(data)
	elseif kind == "State" then
		state = data
		if ctx.cooking then redraw() end
	elseif kind == "Open" then
		enter(data.Room)
	elseif kind == "Close" or kind == "Carry" then
		carryingIn = kind == "Carry" and data.Room or nil
		servePrompts()
		leaveKitchen(kind == "Carry")
	elseif kind == "Result" then
		carryingIn = nil
		servePrompts()   -- (no DISH SERVED card since 2026-12-09, the user: "remove this gui"; level-ups notify on their own)
	end
end)

holdEv.OnClientEvent:Connect(function(roomName: string, id: number, cf: CFrame)
	FX.OnHold(roomName, id, cf)
end)

Interact.Init(ctx)
player.CharacterRemoving:Connect(function() if ctx.cooking then leaveKitchen(false) end end)

-- ================================================================ preload (2026-11-30)
-- The user: "preload all fish models used in cooking ... with ContentProvider:PreloadAsync", no delay or pop-in when a fish
-- goes on the counter, without freezing the loading screen or loading anything twice. After the loading screen is done
-- (it runs its own staged preload), in the background: first the slices of every fish in this player's bag (the server
-- copies them into PlayerGui.CookPreload, new catches as they come), then the kitchen's kit (pans, plates, vegetables and
-- their slices). Each mesh once (by MeshId), a few at a time. The folder's attributes say how far it got (Studio checks)
task.spawn(function()
	local RF = game:GetService("ReplicatedFirst")
	local CP = game:GetService("ContentProvider")
	local t0 = os.clock()
	while not RF:GetAttribute("LoadingDone") and os.clock() - t0 < 60 do task.wait(0.5) end
	local pg = player:WaitForChild("PlayerGui")
	local seen: { [string]: boolean } = {}
	local fishQ, kitQ = {} :: { Instance }, {} :: { Instance }
	local done, failed = 0, 0
	local function want(inst: Instance, q: { Instance })
		for _, d in inst:GetDescendants() do
			if d:IsA("MeshPart") and d.MeshId ~= "" and not seen[d.MeshId] then
				seen[d.MeshId] = true
				table.insert(q, d)
			end
		end
	end
	local folder = pg:WaitForChild("CookPreload", 120)
	if folder then
		want(folder, fishQ)
		folder.ChildAdded:Connect(function(c) task.defer(want, c, fishQ) end)
	end
	want(KIT, kitQ)
	while true do
		local q = #fishQ > 0 and fishQ or kitQ
		if #q == 0 then
			task.wait(1)
		else
			local batch = {}
			for _ = 1, 8 do
				if #q == 0 then break end
				table.insert(batch, table.remove(q, 1))
			end
			local answered, last = false, os.clock()
			task.spawn(function()   -- PreloadAsync has no timeout: a request that never answers must not stop the rest
				pcall(function()
					CP:PreloadAsync(batch, function(_: string, st: Enum.AssetFetchStatus)
						last = os.clock()
						if st == Enum.AssetFetchStatus.Success then done += 1 elseif st ~= Enum.AssetFetchStatus.None then failed += 1 end
					end)
				end)
				answered = true
			end)
			while not answered and os.clock() - last < 15 do task.wait(0.1) end
			if folder then
				folder:SetAttribute("Loaded", done)
				folder:SetAttribute("Failed", failed)
				folder:SetAttribute("Left", #fishQ + #kitQ)
			end
		end
	end
end)
