--!strict
-- RodRack: the Rod Selection GUI (vault "Fishing System"). A rod icon in the top bar between the boats and the map
-- (key T). Rods are bought at the market, never unlocked here.
-- Layout (2026-12-04, the user: "like fisch menu"): a horizontal carousel of tall rod cards (name on top, the whole rod on
-- a diagonal behind eight plain numbers, a short lore and the passive, the button at the foot); a search box and the count
-- in the head; the gear (baits, hook lights, lanterns) docked on the right with its category rail beside it. Your rods
-- come first, the one in your hand leads; the rods at the stalls follow with their price. A phone shows one page at a time
-- (Rods is on its rail too) and keeps the rod upright in a small frame. Look: Figma "Fishing rods" (3:67), 2026-12-28.
-- The server owns everything (FishingData); this only asks: ("Rod", id), ("Gear", slot, id), ("BuyBait", id).
-- SetOpen (BindableEvent): Fire(false) closes, Fire(true) opens, Fire("Toggle", page) opens on that gear page (or
-- closes it if it is already showing: the BAIT / ROD LIGHT tiles of the fishing HUD).
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local F = require(RS:WaitForChild("FishingConfig")) :: any
local UI = require(RS:WaitForChild("UITheme")) :: any
local Sfx = require(RS:WaitForChild("Sfx")) :: any
local Gear = require(RS:WaitForChild("GearConfig")) :: any
local Econ = require(RS:WaitForChild("EconomyConfig")) :: any   -- rod prices, bait level gates (the server refuses below them)
local remote = RS:WaitForChild(F.Remote) :: RemoteEvent
local logRemote = RS:WaitForChild("FishLog") :: RemoteEvent
local logFn = RS:WaitForChild("GetFishLog") :: RemoteFunction

local player = Players.LocalPlayer
local C, new = UI.Color, UI.New
-- desktop: the Body (1208 x 552) holds the rod carousel, the gear panel and the rail side by side. A phone (UI.MenuSize,
-- a ~838 x 309 body) shows one page at a time beside its rail: the carousel, or the gear cards two across
local W, H, PHONE = UI.MenuSize(1240, 700)
local BODY_W, BODY_H = W - (PHONE and 24 or 32), H - (PHONE and 58 or 88)
local GAP = 10
local RAIL_W = PHONE and 60 or 84
local PANEL_W = PHONE and 0 or 300                     -- the docked gear panel (desktop)
local ROWS_W = BODY_W - RAIL_W - GAP - (PHONE and 0 or PANEL_W + 14)   -- the carousel (a phone: the gear pages too)
local FOOT = PHONE and 8 or 12                         -- room under the cards for the scroll bar
local CARD_W = PHONE and 232 or (ROWS_W - 2 * GAP) // 3   -- desktop: exactly three cards
local CARD_H = BODY_H - FOOT
local GEAR_W = PHONE and math.floor((ROWS_W - 12 - GAP) / 2) or PANEL_W - 12
local GEAR_H = PHONE and 178 or 186
local RED = Color3.fromRGB(232, 143, 120)              -- buoy lightened, to read as text on a card
local GLASS = 0.12                                     -- window and cards slightly see-through (the user, 2026-12-04 c)
local function commas(n: number): string
	local s = tostring(math.floor(n))
	return (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

local state: { [string]: any } = { Rod = F.StarterRod, Owned = { F.StarterRod }, Gear = table.clone(Gear.Starter), GearOwned = {}, Log = {},
	Total = 0, Baits = {} }

local gui = new("ScreenGui", nil, { Name = "RodRack", ResetOnSpawn = false, DisplayOrder = 7, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })

-- top bar icon: a rod on a diagonal with its reel, the line hanging from the tip. Hovering is a bite (2026-11-18): the
-- rod bows towards the water with a springy shake, the line runs out and the reel handle turns; leaving lets it
-- straighten. The lines move only while it animates (RenderStepped is dropped once it is back at rest).
local tab = UI.TopButton("Rods", 2, "Rods (T)")
do
	local P = C.cream
	local segs = { UI.Line(tab, 0, 0, 1, 1, P, 0, 2), UI.Line(tab, 0, 0, 1, 1, P, 0, 2), UI.Line(tab, 0, 0, 1, 1, P, 0, 1.6) }
	UI.Line(tab, 8, 36, 13, 31, P, 0, 3.5)
	local reel = new("Frame", tab, { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(15, 33),
		Size = UDim2.fromOffset(7, 7) })
	new("UICorner", reel, { CornerRadius = UDim.new(0.5, 0) })
	UI.Stroke(reel, P, 0, 1.5)
	local handle = UI.Line(tab, 0, 0, 1, 1, P, 0, 1)
	local line = UI.Line(tab, 0, 0, 1, 1, P, 0.35, 1)
	local hook = UI.Line(tab, 0, 0, 1, 1, P, 0.35, 1)
	local BEND = { 0.15, 0.45, 1 }            -- how much of the bow each third of the rod takes (the tip bends most)
	local SEG = 24 * math.sqrt(2) / 3         -- the straight rod runs (10, 34) -> (34, 10)
	local hover, h, enterT, spin = false, 0, -math.huge, 0
	local function draw()
		local t = os.clock() - enterT
		local bow = 0.35 * h + (hover and 0.25 * math.exp(-3.5 * t) * math.sin(16 * t) or 0)
		local x, y = 10, 34
		for i, s in segs do
			local a = -math.pi / 4 + bow * BEND[i]
			local nx, ny = x + SEG * math.cos(a), y + SEG * math.sin(a)
			UI.SetLine(s, x, y, nx, ny)
			x, y = nx, ny
		end
		local drop = 14 + 5 * h + (hover and 2 * math.exp(-2 * t) * math.sin(10 * t) or 0)
		UI.SetLine(line, x, y, x, y + drop)
		UI.SetLine(hook, x, y + drop, x - 2, y + drop + 3)
		UI.SetLine(handle, 15, 33, 15 + 3 * math.cos(spin), 33 + 3 * math.sin(spin))
	end
	draw()
	local conn: RBXScriptConnection? = nil
	local function run()
		if conn then return end
		conn = RunService.RenderStepped:Connect(function(dt: number)
			h += ((hover and 1 or 0) - h) * math.min(dt * 8, 1)
			spin += dt * 14 * h
			if not hover and h < 0.002 then
				h = 0
				local c = conn
				conn = nil
				if c then c:Disconnect() end
			end
			draw()
		end)
	end
	tab.MouseEnter:Connect(function()
		hover, enterT = true, os.clock()
		run()
	end)
	tab.MouseLeave:Connect(function()
		hover = false
		run()
	end)
end

-- "Rack" is the name the treasure map and the bestiary watch to roll themselves up
local win = UI.Window(gui, W, H, PHONE and "Rods" or "Fishing rods", nil, "Rack")
win.Root.BackgroundTransparency = GLASS

-- the head: the search box left of the close button, "3 of 33 owned" left of the search
local SEARCH_W = PHONE and math.clamp(W - 566, 80, 170) or 240   -- (a small phone: the title and the toggles need the rest)
local search = UI.DarkInput(win.Root, "Search")
search.Name = "Search"
search.AnchorPoint = Vector2.new(1, 0)
search.Position = UDim2.new(1, -56, 0, PHONE and 7 or 14)
search.Size = UDim2.fromOffset(SEARCH_W, 34)
local unlocked = UI.Label(win.Root, "", 16, C.soft, UI.Font.Body, { Name = "Unlocked", AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -56 - SEARCH_W - 16, 0, 21), Size = UDim2.fromOffset(160, 20), TextXAlignment = Enum.TextXAlignment.Right,
	Visible = not PHONE })   -- (a phone: the toggles stand there)
-- the rods' toggles (2026-12-28, the user), between the title and the search: which rods, then what they are sorted by
local toggles = new("Frame", win.Root, { Name = "Toggles", BackgroundTransparency = 1, AnchorPoint = Vector2.new(PHONE and 1 or 0, 0),
	Position = PHONE and UDim2.new(1, -56 - SEARCH_W - 10, 0, 4) or UDim2.fromOffset(214, 14), Size = UDim2.fromOffset(PHONE and 410 or 480, PHONE and 40 or 34) })

-- shortcut: a worm on a hook, drawn, for the baits that have no 3D model yet (TrenchFillet, StarRoe). Drop it once
-- RodModels.Baits has them
local function baitIcon(parent: Instance, size: number, color: Color3, props: { [string]: any }): Frame
	local box = new("Frame", parent, { Name = "Icon", BackgroundTransparency = 1, Size = UDim2.fromOffset(44, 44) })
	for k, v in props do (box :: any)[k] = v end
	new("UIScale", box, { Scale = size / 44 })
	UI.Line(box, 30, 6, 30, 30, color, 0, 1.5)
	UI.Line(box, 30, 30, 26, 35, color, 0, 1.5)
	UI.Line(box, 26, 35, 21, 32, color, 0, 1.5)
	UI.Line(box, 21, 32, 21, 28, color, 0, 1.5)
	local prev = Vector2.new(7, 24)
	for i = 0, 14 do   -- short segments with round joints, so it reads as a soft body even when drawn large
		local p = Vector2.new(7 + i * 1.6, 24 + 4 * math.sin(i * 0.62))
		if i > 0 then UI.Line(box, prev.X, prev.Y, p.X, p.Y, color, 0, 3) end
		local dot = new("Frame", box, { BackgroundColor3 = color, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(p.X, p.Y),
			Size = UDim2.fromOffset(3, 3) })
		new("UICorner", dot, { CornerRadius = UDim.new(0.5, 0) })
		prev = p
	end
	return box
end

-- ---------------------------------------------------------------- the rod carousel (left), the gear panel, the rail (right)
local rodsPage = new("ScrollingFrame", win.Body, { Name = "Rods", BackgroundTransparency = 1, Size = UDim2.new(0, ROWS_W, 1, 0),
	ScrollingDirection = Enum.ScrollingDirection.X, AutomaticCanvasSize = Enum.AutomaticSize.X, CanvasSize = UDim2.new(),
	ScrollBarThickness = 4, ScrollBarImageColor3 = C.mute, ElasticBehavior = Enum.ElasticBehavior.Always })
new("UIListLayout", rodsPage, { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, GAP), SortOrder = Enum.SortOrder.LayoutOrder })

local gearHost = new("Frame", win.Body, { Name = "Gear", BackgroundTransparency = 1, ClipsDescendants = true,
	Position = UDim2.fromOffset(PHONE and 0 or ROWS_W + 14, 0), Size = UDim2.new(0, PHONE and ROWS_W or PANEL_W, 1, 0) })
-- desktop: the panel's own head, the page's name
local panelHead: TextLabel? = nil
if not PHONE then
	panelHead = UI.Label(gearHost, "", 19, C.cream, UI.Font.Title, { Position = UDim2.fromOffset(2, 2), Size = UDim2.new(1, -4, 0, 24) })
end
local LIST_Y = PHONE and 0 or 36
local GEAR_CATS = { "Baits", "Lights", "Lanterns" }
local pageOf: { [string]: GuiObject } = { Rods = rodsPage }
for _, cat in GEAR_CATS do
	local p = new("ScrollingFrame", gearHost, { Name = cat, BackgroundTransparency = 1, Position = UDim2.fromOffset(0, LIST_Y), Size = UDim2.new(1, 0, 1, -LIST_Y),
		Visible = false, ScrollingDirection = Enum.ScrollingDirection.Y, AutomaticCanvasSize = Enum.AutomaticSize.Y, CanvasSize = UDim2.new(),
		ScrollBarThickness = 4, ScrollBarImageColor3 = C.mute, ElasticBehavior = Enum.ElasticBehavior.Always })
	new("UIPadding", p, { PaddingRight = UDim.new(0, 12), PaddingBottom = UDim.new(0, 4) })
	new("UIGridLayout", p, { CellSize = UDim2.fromOffset(GEAR_W, GEAR_H), CellPadding = UDim2.fromOffset(GAP, GAP), SortOrder = Enum.SortOrder.LayoutOrder })
	pageOf[cat] = p
end

local rail = new("Frame", win.Body, { Name = "Rail", BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0),
	Size = UDim2.new(0, RAIL_W, 1, 0) })
local CATEGORIES = PHONE and { "Rods", "Baits", "Lights", "Lanterns" } or GEAR_CATS
local TITLES = { Rods = "Rods", Baits = "Baits", Lights = "Hook lights", Lanterns = "Lanterns" }
type Tab = { face: Frame, label: TextLabel, icon: ViewportFrame? }
local tabs: { [string]: Tab } = {}
local current = PHONE and "Rods" or "Baits"
local function setTab(cat: string)
	local was = current
	current = cat
	if PHONE then win.Title.Text = TITLES[cat] end
	if panelHead then panelHead.Text = TITLES[cat] end
	toggles.Visible = not PHONE or cat == "Rods"
	for name, t in tabs do
		local on = name == cat
		t.face.BackgroundColor3 = on and C.cream or C.raised
		t.label.TextColor3 = on and C.ink or C.soft
	end
	for name, p in pageOf do p.Visible = name == cat or (name == "Rods" and not PHONE) end
	if was ~= cat then   -- the new page slides in from the side it comes from, back at the top
		local dir = (table.find(CATEGORIES, cat) or 0) > (table.find(CATEGORIES, was) or 0) and 1 or -1
		local p = pageOf[cat] :: any
		local home = cat == "Rods" and UDim2.new() or UDim2.fromOffset(0, LIST_Y)
		if p:IsA("ScrollingFrame") and cat ~= "Rods" then p.CanvasPosition = Vector2.zero end
		p.Position = home + UDim2.fromOffset(0, 28 * dir)
		TweenService:Create(p, TweenInfo.new(0.28, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), { Position = home }):Play()
	end
end
local TAB_H = PHONE and 66 or 88
for i, cat in CATEGORIES do
	local b = new("TextButton", rail, { Name = cat, Text = "", AutoButtonColor = false, BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, (i - 1) * (TAB_H + 8)), Size = UDim2.fromOffset(RAIL_W, TAB_H) })
	local face = new("Frame", b, { Name = "Face", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = C.raised })
	new("UICorner", face, { CornerRadius = UDim.new(0, 6) })
	UI.Hover(b, nil, face)
	-- a phone: the picture alone (the window's title names the page); desktop: the picture over its name
	local label = UI.Label(face, cat, 16, C.soft, UI.Font.Label, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -8),
		Size = UDim2.new(1, -4, 0, 18), TextXAlignment = Enum.TextXAlignment.Center, Visible = not PHONE })
	b.MouseEnter:Connect(function() if current ~= cat then label.TextColor3 = C.cream end end)
	b.MouseLeave:Connect(function() if current ~= cat then label.TextColor3 = C.soft end end)
	b.Activated:Connect(function() setTab(cat) end)
	tabs[cat] = { face = face, label = label }
end
-- the tabs' pictures are the starter rod, bait, light and lantern themselves, once the server has built the previews
local TAB_MODEL = { Rods = { "RodPreviews", F.StarterRod }, Baits = { "GearPreviews", "Bait", Gear.Starter.Bait },
	Lights = { "GearPreviews", "Light", Gear.Starter.Light }, Lanterns = { "GearPreviews", "Lantern", Gear.Starter.Lantern } }
local function loadTabs()
	for cat, t in tabs do
		if t.icon then continue end
		local src: Instance? = RS
		for _, step in TAB_MODEL[cat] do src = src and src:FindFirstChild(step) end
		if src then
			t.icon = UI.Picture(t.face, src:Clone(), cat == "Rods" and "rod" or nil, { Size = UDim2.fromOffset(50, 50), AnchorPoint = Vector2.new(0.5, 0.5),
				Position = PHONE and UDim2.fromScale(0.5, 0.5) or UDim2.new(0.5, 0, 0, 33) })
		end
	end
end

local function owns(id: string): boolean
	return table.find(state.Owned, id) ~= nil
end

-- ---------------------------------------------------------------- card pieces
-- the card: one flat raised tile. In use, its name strip turns cream (the face stays dark behind the model). Returns the
-- button, the face (content goes there) and the strip.
local function card(parent: Instance, id: string, order: number, w: number, h: number, stripH: number): (TextButton, Frame, Frame)
	local b = new("TextButton", parent, { Name = id, Text = "", AutoButtonColor = false, BackgroundTransparency = 1, LayoutOrder = order,
		Size = UDim2.fromOffset(w, h) })
	local face = new("Frame", b, { Name = "Holder", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1), BackgroundColor3 = C.raised, BackgroundTransparency = GLASS, ClipsDescendants = true })
	new("UICorner", face, { CornerRadius = UDim.new(0, 6) })
	local strip = new("Frame", face, { Name = "Strip", BackgroundColor3 = C.cream, Size = UDim2.new(1, 0, 0, stripH), Visible = false })
	new("UICorner", strip, { CornerRadius = UDim.new(0, 6) })
	new("Frame", strip, { Name = "Square", BackgroundColor3 = C.cream, AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, 6) })   -- only the strip's upper corners are round
	UI.Hover(b, nil, face)
	return b, face, strip
end

-- a button on a card
local function act(parent: Instance, name: string, primary: boolean, pos: UDim2, size: UDim2): TextButton
	local b = UI.DarkButton(parent, "", primary)
	b.Name, b.AnchorPoint, b.Position, b.Size, b.ZIndex, b.TextSize = name, Vector2.new(1, 1), pos, size, 4, 17
	return b
end
local function setAct(b: TextButton, text: string, can: boolean)
	b.Text = text
	b:SetAttribute("Off", not can)
	b.Active = can
end

-- ---------------------------------------------------------------- rod cards
-- the eight numbers a rod is compared by (2026-12-04 c, the user: "remove the bars ... only keep numbers"). Every one is
-- better higher, so each value turns green / red against the same number on the rod in your hand.
local ROD_ROWS: { { string } } = { { "Lure speed", "Lure" }, { "Luck", "Luck" }, { "Control", "Control" }, { "Resilience", "Resilience" },
	{ "Max weight", "MaxKg" }, { "Depth", "MaxDepth" }, { "Line", "LineStrength" }, { "Reel", "ReelSpeed" } }

local OUTLINE = PHONE and 1 or 0.4   -- desktop text crosses the rod: a soft edge in the card's own tone
-- one number row: label left, value right
local function statLine(parent: Instance, label: string, y: number, h: number): (number, string, number?) -> ()
	UI.Label(parent, label, PHONE and 15 or 16, C.soft, UI.Font.Body, { Position = UDim2.fromOffset(0, y), Size = UDim2.new(0.66, 0, 0, h),
		TextStrokeColor3 = C.raised, TextStrokeTransparency = OUTLINE })
	local value = UI.Label(parent, "", PHONE and 16 or 18, C.cream, UI.Font.Label, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, y),
		Size = UDim2.new(0.6, 0, 0, h), TextXAlignment = Enum.TextXAlignment.Right, TextStrokeColor3 = C.raised, TextStrokeTransparency = OUTLINE })
	return function(v: number, text: string, hand: number?)
		value.Text = text
		value.TextColor3 = not hand and C.cream or (v > hand and C.leaf or (v < hand and RED or C.cream))
	end
end

type RodCard = { button: TextButton, face: Frame, strip: Frame, name: TextLabel, theme: UIGradient, outline: UIStroke, vp: ViewportFrame,
	cam: Camera, center: Vector3, reach: number, spin: number, rows: { (number, string, number?) -> () }, equip: TextButton, inHand: TextLabel,
	about: TextLabel }
local cards: { [string]: RodCard } = {}

-- each rod's name in its own colours (2026-12-04, the user: "a visual theme ... for the name"): a gradient across the
-- name from the rod's own palette, sampled off its model (head / signature colour on the left), and an outline in its
-- darkest tone. Every stop stays light enough to read on the dark card.
local NAME_THEME: { [string]: { any } } = {
	Driftwood = { { 240, 230, 204 }, { 204, 174, 128 }, stroke = { 48, 34, 20 } },        -- bleached stick, twine
	Copperline = { { 246, 204, 140 }, { 214, 120, 60 }, stroke = { 52, 26, 12 } },        -- honey ash, copper bands
	Reefrunner = { { 214, 224, 226 }, { 64, 206, 190 }, stroke = { 10, 16, 18 } },        -- carbon, the teal band
	Ironwood = { { 206, 208, 214 }, { 186, 124, 78 }, stroke = { 34, 24, 16 } },          -- iron hoops, hardwood
	Brassbound = { { 246, 208, 118 }, { 196, 92, 56 }, stroke = { 44, 18, 10 } },         -- brass, mahogany
	Lanternfish = { { 255, 196, 120 }, { 232, 82, 64 }, stroke = { 24, 12, 12 } },        -- the lure light, red wraps
	Emberwick = { { 255, 236, 110 }, { 255, 150, 40 }, stroke = { 30, 18, 10 } },         -- the caged ember
	Coralbloom = { { 250, 242, 234 }, { 246, 128, 96 }, { 96, 190, 150 }, stroke = { 40, 24, 24 } },   -- pearl, coral fan, green grip
	Sporecap = { { 120, 214, 200 }, { 184, 132, 232 }, stroke = { 22, 18, 34 } },         -- teal hoop, purple caps
	Glasswing = { { 244, 252, 255 }, { 156, 220, 232 }, stroke = { 16, 36, 46 } },        -- pale glass, crystal wings
	Squall = { { 240, 204, 118 }, { 112, 206, 168 }, stroke = { 18, 28, 36 } },           -- brass vane, green fletching
	Tidecaller = { { 140, 244, 255 }, { 80, 150, 240 }, stroke = { 8, 18, 40 } },         -- glowing tide veins
	Mosswood = { { 226, 214, 120 }, { 150, 210, 96 }, { 186, 138, 90 }, stroke = { 22, 28, 14 } },     -- firefly, leaves, bark
	Relic = { { 214, 208, 194 }, { 120, 226, 236 }, stroke = { 28, 28, 28 } },            -- stone, glowing glyphs
	Gravewake = { { 200, 232, 210 }, { 150, 138, 124 }, stroke = { 14, 16, 14 } },        -- ghost light, old iron
	Frostfang = { { 255, 255, 255 }, { 140, 206, 255 }, stroke = { 12, 30, 56 } },        -- ice
	SirenLyre = { { 252, 218, 120 }, { 76, 200, 180 }, stroke = { 18, 34, 32 } },         -- gold harp, teal fin
	Starcharter = { { 252, 224, 150 }, { 140, 156, 240 }, stroke = { 12, 16, 40 } },      -- brass, night blue
	Sandglass = { { 252, 232, 160 }, { 222, 168, 80 }, stroke = { 40, 26, 10 } },         -- sand, brass gears
	Hexlight = { { 244, 240, 252 }, { 244, 150, 232 }, { 166, 104, 240 }, stroke = { 32, 14, 44 } },   -- silver talons, the orb
	HadalMaw = { { 240, 230, 206 }, { 100, 226, 226 }, stroke = { 10, 18, 22 } },         -- bone, the lure's eye
	Cinderforge = { { 255, 214, 96 }, { 246, 96, 36 }, stroke = { 20, 10, 8 } },          -- lava in obsidian
	Nullspire = { { 246, 160, 255 }, { 150, 84, 232 }, stroke = { 8, 4, 16 } },           -- the hole's violet rim
	Bloomheart = { { 255, 196, 220 }, { 244, 120, 170 }, { 124, 206, 116 }, stroke = { 38, 18, 26 } }, -- lotus, stem
	Dawnbringer = { { 255, 252, 240 }, { 252, 206, 96 }, stroke = { 56, 38, 10 } },       -- white wings, sun gold
	DreamKoi = { { 252, 250, 244 }, { 246, 104, 90 }, stroke = { 28, 14, 14 } },          -- moon white, koi red
	Stormwall = { { 255, 255, 214 }, { 168, 190, 230 }, stroke = { 14, 16, 26 } },        -- lightning, storm cloud
	GildedTide = { { 255, 218, 110 }, { 96, 156, 255 }, stroke = { 8, 14, 44 } },         -- gold, royal blue
	Heartstar = { { 255, 255, 255 }, { 150, 226, 255 }, { 110, 128, 240 }, stroke = { 10, 14, 40 } },  -- star, crystal, navy
	GalleyCleaver = { { 226, 232, 238 }, { 100, 180, 255 }, stroke = { 12, 16, 26 } },    -- steel, blue fire
	Leviathan = { { 255, 236, 96 }, { 236, 176, 44 }, stroke = { 8, 8, 8 } },             -- gold, yellow lightning
}
local function rgb(t: { number }): Color3 return Color3.fromRGB(t[1], t[2], t[3]) end
-- the label hugs its text (AutomaticSize), so the gradient runs across the name itself, not the empty row after it
local function themeName(label: TextLabel, id: string, maxW: number): (UIGradient, UIStroke)
	local th = NAME_THEME[id] or { { 243, 230, 200 }, { 243, 230, 200 }, stroke = { 24, 42, 51 } }
	local keys = {}
	for i = 1, #th do keys[i] = ColorSequenceKeypoint.new((i - 1) / (#th - 1), rgb(th[i])) end
	local theme = new("UIGradient", label, { Name = "Theme", Color = ColorSequence.new(keys) })
	label.AutomaticSize, label.Size = Enum.AutomaticSize.X, UDim2.fromOffset(0, label.Size.Y.Offset)
	new("UISizeConstraint", label, { MaxSize = Vector2.new(maxW, math.huge) })
	return theme, new("UIStroke", label, { Name = "Outline", Color = rgb(th.stroke), Transparency = 0.35, Thickness = 1, LineJoinMode = Enum.LineJoinMode.Round })
end

-- the card, desktop (v5 d): the name on top, the eight numbers in the right column under it, lore and passive low on the
-- left, the button at the foot; the rod runs big behind all of it on the card's diagonal. A phone: the name on top, the
-- rod's preview frame (64 x 184) and the numbers under it; a tap flips frame and numbers to the lore and passive.
local PAD = PHONE and 12 or 16
local FRAME_W = PHONE and 64 or 84        -- (desktop: no frame any more, but the numbers keep their column)
local ROW_H = PHONE and 23 or 33
local STRIP_H = PHONE and 42 or 48
local FRAME_Y = PHONE and 50 or 62        -- the numbers' top (and a phone's frame)
local FRAME_H = ROW_H * #ROD_ROWS
local COL_X = PAD + FRAME_W + (PHONE and 10 or 12)
local BTN_ROD = 40
-- the rod's box: a phone's preview frame; desktop, the card from just under the name to just above the button
local VP_Y = PHONE and 0 or STRIP_H + 2
local VP_W = PHONE and FRAME_W or CARD_W
local VP_H = PHONE and FRAME_H or CARD_H - VP_Y - PAD - BTN_ROD - 6
local TILT = PHONE and 0 or math.atan(VP_W / VP_H)   -- the rod's lean from upright: desktop, corner to corner of its box

-- the whole rod, handle down, tip up (2026-12-04 c, the user's spec, Fisch's rod GUI: never cropped, proportions kept,
-- the same framing for every rod); desktop leans it by TILT (v5 d: tip top left). The preview rods lie along Z with the
-- grip at +Z. The camera circles the blank at `spin`, raised a little towards the tip for depth, rolled by TILT, and
-- stands back just far enough that every part's corners stay in the box at every turn (v5 d: exact, so the rods fill
-- their box; v5 c's bound took the widest turn on every side at once and left the rods at about 3/4 of it).
local TAN = math.tan(math.rad(20) / 2)   -- the cameras' FOV is 20 (vertical)
local PITCH = math.rad(8)
local UP = Vector3.new(0, 0, -1)          -- grip -> tip
local function aim(c: RodCard)
	local dir = Vector3.new(math.cos(c.spin), math.sin(c.spin), 0) * math.cos(PITCH) + UP * math.sin(PITCH)
	c.cam.CFrame = CFrame.lookAt(c.center + dir * c.reach, c.center, UP) * CFrame.Angles(0, 0, -TILT)   -- negative roll: the tip goes left
end
local CORNERS = {}
for i = 0, 7 do CORNERS[i + 1] = Vector3.new(i % 2 * 2 - 1, (i // 2) % 2 * 2 - 1, (i // 4) * 2 - 1) end
local function frameRod(c: RodCard, m: Model)
	local pts = {}
	for _, p in m:GetDescendants() do
		if p:IsA("BasePart") and p.Transparency < 1 then
			for _, s in CORNERS do table.insert(pts, p.CFrame:PointToWorldSpace(p.Size / 2 * s) - c.center) end
		end
	end
	local spin, reach = c.spin, 0
	c.reach = 1   -- (only the camera's axes are read below)
	for i = 0, 15 do   -- 16 turns; the 8 % air covers the angles between them
		c.spin = i * math.pi / 8
		aim(c)
		local cf = c.cam.CFrame
		for _, q in pts do   -- a point q nearer the camera by d needs reach d + its offset over the half-angle
			local need = math.max(math.abs(q:Dot(cf.RightVector)) / (TAN * VP_W / VP_H), math.abs(q:Dot(cf.UpVector)) / TAN)
			reach = math.max(reach, -q:Dot(cf.LookVector) + need * 1.08)
		end
	end
	c.spin, c.reach = spin, reach
end

for _, rod in F.Rods do
	local b, face, strip = card(rodsPage, rod.Id, rod.Order, CARD_W, CARD_H, STRIP_H)
	-- the rod's box: a phone's preview well; desktop, the card face itself
	local frame: GuiObject = face
	if PHONE then
		frame = new("Frame", face, { Name = "Preview", BackgroundColor3 = C.well, Position = UDim2.fromOffset(PAD, FRAME_Y), Size = UDim2.fromOffset(FRAME_W, FRAME_H) })
		new("UICorner", frame, { CornerRadius = UDim.new(0, 4) })
	end
	local vp = new("ViewportFrame", frame, { Name = "Rod", BackgroundTransparency = 1, Position = UDim2.fromOffset(0, VP_Y), Size = UDim2.fromOffset(VP_W, VP_H),
		ZIndex = 2, ImageColor3 = Color3.fromRGB(212, 212, 212),   -- the rods a touch darker (v5 d, the user)
		Ambient = Color3.fromRGB(176, 168, 156), LightColor = Color3.fromRGB(255, 240, 214), LightDirection = Vector3.new(-0.5, -0.8, -0.35) })
	local cam = Instance.new("Camera")
	cam.FieldOfView = 20
	cam.Parent = vp
	vp.CurrentCamera = cam
	local col = new("Frame", face, { Name = "Stats", BackgroundTransparency = 1, Position = UDim2.fromOffset(COL_X, FRAME_Y),
		Size = UDim2.new(1, -COL_X - PAD, 0, FRAME_H), ZIndex = 3 })
	local rows = {}
	for i, s in ROD_ROWS do rows[i] = statLine(col, s[1], (i - 1) * ROW_H, ROW_H) end
	local nameW = CARD_W - 2 * PAD - (PHONE and 28 or 0)
	local name = UI.Label(face, rod.Name, PHONE and 18 or 20, Color3.new(1, 1, 1), UI.Font.Title, { Position = UDim2.fromOffset(PAD, 0),
		Size = UDim2.fromOffset(0, STRIP_H), TextTruncate = Enum.TextTruncate.AtEnd, ZIndex = 3 })
	local theme, outline = themeName(name, rod.Id, nameW)
	-- the lore and the passive in one block: desktop low on the card, clear of the rod's handle; a phone, over the frame and
	-- numbers while flipped
	local ABOUT_Y = PHONE and FRAME_Y or FRAME_Y + FRAME_H + 6
	local about = UI.Label(face, "", 15, C.soft, UI.Font.Body, { RichText = true, Position = UDim2.fromOffset(PAD, ABOUT_Y),
		Size = UDim2.fromOffset(PHONE and CARD_W - 2 * PAD or 180, PHONE and FRAME_H or CARD_H - PAD - BTN_ROD - 10 - ABOUT_Y), TextWrapped = true,
		TextYAlignment = PHONE and Enum.TextYAlignment.Top or Enum.TextYAlignment.Bottom, TextTruncate = Enum.TextTruncate.AtEnd, Visible = not PHONE,
		ZIndex = 3, TextStrokeColor3 = C.raised, TextStrokeTransparency = OUTLINE })
	local footY = PHONE and -10 or -PAD
	local equip = act(face, "Equip", true, UDim2.new(1, -PAD, 1, footY), UDim2.new(1, -2 * PAD, 0, BTN_ROD))
	local inHand = UI.Label(face, "In your hand", 17, C.cream, UI.Font.Label, { Name = "InHand", AnchorPoint = Vector2.new(0, 1), Visible = false,
		Position = UDim2.new(0, PAD, 1, footY), Size = UDim2.new(1, -2 * PAD, 0, BTN_ROD), TextXAlignment = Enum.TextXAlignment.Center, ZIndex = 3 })
	equip.Activated:Connect(function()
		if owns(rod.Id) and state.Rod ~= rod.Id then remote:FireServer("Rod", rod.Id) end
	end)
	if PHONE then   -- a tap on the card flips it to its lore and passive and back; a small "i" in the corner says so
		local badge = new("Frame", face, { Name = "Info", BackgroundColor3 = C.well, AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -PAD + 4, 0, 9), Size = UDim2.fromOffset(24, 24), ZIndex = 3 })
		new("UICorner", badge, { CornerRadius = UDim.new(0.5, 0) })
		local glyph = UI.Label(badge, "i", 17, C.cream, UI.Font.Label, { Size = UDim2.fromScale(1, 1), TextXAlignment = Enum.TextXAlignment.Center, ZIndex = 3 })
		b.Activated:Connect(function()
			local flip = not about.Visible
			about.Visible, frame.Visible, col.Visible = flip, not flip, not flip
			glyph.Text = flip and "×" or "i"
		end)
	end
	-- (spin starts three-quarters round: the reel and the heads show in depth, not flat side-on)
	local c: RodCard = { button = b, face = face, strip = strip, name = name, theme = theme, outline = outline, vp = vp, cam = cam, center = Vector3.zero,
		reach = 1, spin = math.rad(60), rows = rows, equip = equip, inHand = inHand, about = about }
	cards[rod.Id] = c

	-- hovered, the rod turns slowly on its own axis; only that one rod moves
	local conn: RBXScriptConnection? = nil
	b.MouseEnter:Connect(function()
		if conn then return end
		conn = RunService.RenderStepped:Connect(function(dt: number)
			c.spin += dt * 1.4
			aim(c)
		end)
	end)
	b.MouseLeave:Connect(function()
		local cc = conn
		conn = nil
		if cc then cc:Disconnect() end
	end)
end

-- ---------------------------------------------------------------- gear cards: baits, rod lights, boat lanterns
local SLOT = { Baits = "Bait", Lights = "Light", Lanterns = "Lantern" }
local function ownsGear(slot: string, id: string): boolean
	return table.find(state.GearOwned[slot] or {}, id) ~= nil or (slot ~= "Bait" and id == Gear.Starter[slot])
		or (slot == "Bait" and Gear.ById.Bait[id] and Gear.ById.Bait[id].Free == true)
end

type GearCard = { item: any, slot: string, button: TextButton, strip: Frame, art: Frame?, name: TextLabel, info: TextLabel, count: TextLabel,
	equip: TextButton, buy: TextButton?, vp: ViewportFrame, cam: Camera, center: Vector3, reach: number, spin: number }
local gearCards: { GearCard } = {}
-- a three-quarter view from a little above, framed by the model's bounding sphere (FOV 20 like the rods: 1 / sin 10 deg
-- = 5.8 radii just fits the sphere; the items are longer than they are deep, so 5 fills the frame without clipping)
local GEAR_VIEW = { Baits = CFrame.Angles(0, math.rad(35), 0) * CFrame.Angles(math.rad(-24), 0, 0),
	Lights = CFrame.Angles(0, math.rad(35), 0) * CFrame.Angles(math.rad(10), 0, 0),   -- the hook lamp from a little below: the lens shows
	Lanterns = CFrame.Angles(0, math.rad(25), 0) * CFrame.Angles(math.rad(-12), 0, 0) }
local CAT_OF = { Bait = "Baits", Light = "Lights", Lantern = "Lanterns" }
local function aimGear(c: GearCard)
	c.cam.CFrame = CFrame.new(c.center) * CFrame.Angles(0, c.spin, 0) * (GEAR_VIEW[CAT_OF[c.slot]] :: CFrame) * CFrame.new(0, 0, c.reach * 5)
end
-- the card: name and count on top, the item left, its effects beside it as two plain lines (the good one green, the
-- drawback red under it), then a status line or the buttons along the foot
local ART = PHONE and 84 or 78
local BTN_H = PHONE and 40 or 34
local INFO_X = ART + 20
local GEAR_STRIP = 38
local BUY_W = 150
for cat, slot in SLOT do
	for _, item in Gear.Items[slot] do
		local b, face, strip = card(pageOf[cat], item.Id, item.Order, GEAR_W, GEAR_H, GEAR_STRIP)
		local name = UI.Label(face, item.Name, 18, C.cream, UI.Font.Label, { Position = UDim2.fromOffset(14, 0), Size = UDim2.new(1, slot == "Bait" and -88 or -28, 0, GEAR_STRIP),
			TextTruncate = Enum.TextTruncate.AtEnd, ZIndex = 2 })
		local count = UI.Label(face, "", 15, C.mute, UI.Font.Body, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -14, 0, 0),
			Size = UDim2.fromOffset(70, GEAR_STRIP), TextXAlignment = Enum.TextXAlignment.Right, ZIndex = 2 })
		local art = slot == "Bait" and baitIcon(face, ART - 20, item.Color, { AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(12 + ART / 2, GEAR_STRIP + 4 + ART / 2) }) or nil
		local vp = new("ViewportFrame", face, { Name = "Model", BackgroundTransparency = 1, Position = UDim2.fromOffset(8, GEAR_STRIP + 2), Size = UDim2.fromOffset(ART + 8, ART + 8),
			Visible = false, Ambient = Color3.fromRGB(176, 168, 156), LightColor = Color3.fromRGB(255, 240, 214), LightDirection = Vector3.new(-0.5, -0.8, -0.35) })
		local vcam = Instance.new("Camera")
		vcam.FieldOfView = 20
		vcam.Parent = vp
		vp.CurrentCamera = vcam
		-- perk / drawback (baits, lights) or glow / reach (lanterns)
		UI.Label(face, item.Perk and string.format('<font color="#%s">%s</font>\n<font color="#%s">%s</font>', C.leaf:ToHex(), item.Perk,
			(item.Free and C.mute or RED):ToHex(), item.Con) or string.format("Glow  %.2fx\nReach  %.2fx", item.Bright, item.Range), item.Perk and 15 or 16,
			C.soft, UI.Font.Body, { Name = "Effects", RichText = true, Position = UDim2.fromOffset(INFO_X, GEAR_STRIP + 8),
				Size = UDim2.new(1, -(INFO_X + 10), 0, GEAR_H - GEAR_STRIP - BTN_H - 22), TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top,
				TextTruncate = Enum.TextTruncate.AtEnd })
		local info = UI.Label(face, "", 15, C.soft, UI.Font.Body, { AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 14, 1, -10),
			Size = UDim2.new(1, item.Price and -(BUY_W + 36) or -28, 0, BTN_H), TextWrapped = true })
		-- Buy keeps its place when the first pack brings an Equip button, so a second click still buys
		local equip = act(face, "Equip", slot ~= "Bait", UDim2.new(1, item.Price and -(BUY_W + 22) or -14, 1, -10), UDim2.fromOffset(PHONE and 124 or 100, BTN_H))
		equip.Text = "Equip"
		equip.Activated:Connect(function()
			if ownsGear(slot, item.Id) and state.Gear[slot] ~= item.Id then remote:FireServer("Gear", slot, item.Id) end
		end)
		local buy: TextButton? = nil
		if item.Price then
			local bb = act(face, "Buy", true, UDim2.new(1, -14, 1, -10), UDim2.fromOffset(BUY_W, BTN_H))
			bb.Activated:Connect(function()
				local money = player:GetAttribute("Money")
				if typeof(money) == "number" and money >= item.Price then remote:FireServer("BuyBait", item.Id) end
			end)
			buy = bb
		end
		local gc: GearCard = { item = item, slot = slot, button = b, strip = strip, art = art, name = name, info = info, count = count, equip = equip,
			buy = buy, vp = vp, cam = vcam, center = Vector3.zero, reach = 1, spin = 0 }
		table.insert(gearCards, gc)
		-- hovered, the item turns slowly about the vertical; only that one moves (as the rods do)
		local conn: RBXScriptConnection? = nil
		b.MouseEnter:Connect(function()
			if conn then return end
			conn = RunService.RenderStepped:Connect(function(dt: number)
				gc.spin += dt * 1.4
				aimGear(gc)
			end)
		end)
		b.MouseLeave:Connect(function()
			local cc = conn
			conn = nil
			if cc then cc:Disconnect() end
		end)
	end
end

-- the item's 3D model, once ReplicatedStorage.GearPreviews has it (built by the server after this script starts)
local function loadGear(c: GearCard)
	if c.vp:FindFirstChildOfClass("Model") then return end
	local folder = RS:FindFirstChild("GearPreviews")
	local src = folder and folder:FindFirstChild(c.slot)
	src = src and src:FindFirstChild(c.item.Id)
	if not src then return end
	local m = src:Clone() :: Model
	m.Parent = c.vp
	local cf, size = m:GetBoundingBox()
	c.center, c.reach = cf.Position, math.max(size.Magnitude * 0.5, 0.1)
	c.vp.Visible = true
	if c.art then c.art.Visible = false end
	aimGear(c)
end

local function refreshGear()
	local money = player:GetAttribute("Money")
	money = typeof(money) == "number" and money or 0
	for _, c in gearCards do
		local slot, item = c.slot, c.item
		local own, on = ownsGear(slot, item.Id), state.Gear[slot] == item.Id
		loadGear(c)
		c.strip.Visible = on
		c.name.TextColor3 = on and C.ink or C.cream
		c.equip.Visible = own and not on
		c.info.Text = on and (slot == "Lantern" and "On your boat" or (item.Free and "On your hook. Never runs out." or "On your hook")) or ""
		if slot == "Bait" then
			local n = state.Baits[item.Id] or 0
			c.count.Text = item.Free and "" or (n > 0 and commas(n) .. " left" or "None left")
			c.count.TextColor3 = on and C.inkSoft or (n > 0 and C.soft or C.mute)
			local gate = Econ.Baits[item.Id] and Econ.Baits[item.Id].Req and Econ.Baits[item.Id].Req.Level
			local level = player:GetAttribute("Level")
			if c.buy and gate and (typeof(level) == "number" and level or 1) < gate then
				setAct(c.buy, "Needs level " .. gate, false)
			elseif c.buy then
				setAct(c.buy, string.format("Buy %d for %s", item.Pack, commas(item.Price)), money >= item.Price)
			end
		elseif not own then
			local have, need = Gear.Progress(item, state.Log, state.Total)
			c.info.Text = Gear.Hint(item) .. (need > 1 and string.format(" (%d of %d)", have, need) or "")
		end
	end
end

-- the rod's 3D model, once ReplicatedStorage.RodPreviews has it (the server builds that folder after this script starts)
local function loadRod(id: string, c: RodCard)
	if c.vp:FindFirstChildOfClass("Model") then return end
	local folder = RS:FindFirstChild("RodPreviews")
	local src = folder and folder:FindFirstChild(id)
	if not src then return end
	local m = src:Clone() :: Model
	m.Parent = c.vp
	c.center = m:GetBoundingBox().Position
	frameRod(c, m)
	aim(c)
end

-- the search box filters the rods and the gear by name, the toggles the rods; the admin rod shows only to the owners who
-- have it
local query = ""
local only: string? = nil     -- "Owned" / "For sale"
local sortBy: string? = nil   -- a stat, best first; nil = the usual order
local noRods = UI.Label(rodsPage, "No rods match", 17, C.mute, UI.Font.Body, { Name = "Empty", Size = UDim2.fromOffset(ROWS_W, CARD_H),
	TextXAlignment = Enum.TextXAlignment.Center, Visible = false })
local function applyFilter()
	local function shows(name: string): boolean return query == "" or string.find(string.lower(name), query, 1, true) ~= nil end
	local any = false
	for _, rod in F.Rods do
		local own, price = owns(rod.Id), Econ.Rods[rod.Id]
		local on = (own or not rod.Admin) and shows(rod.Name)
			and (only == nil or (only == "Owned" and own) or (only == "For sale" and not own and price ~= nil and price.Price > 0))
		cards[rod.Id].button.Visible = on
		any = any or on
	end
	noRods.Visible = not any
	for _, c in gearCards do c.button.Visible = shows(c.item.Name) end
end
search:GetPropertyChangedSignal("Text"):Connect(function()
	query = string.lower((search.Text:gsub("^%s+", ""):gsub("%s+$", "")))
	applyFilter()
end)

-- the rod in your hand leads, then your other rods, then the market's, each in price order; or the best at `sortBy` first
local function arrange()
	local function place(rod: any): number
		return state.Rod == rod.Id and 0 or ((owns(rod.Id) and 0 or 1000) + rod.Order)
	end
	local list = table.clone(F.Rods)
	table.sort(list, function(a, b)
		if sortBy and a.Stats[sortBy] ~= b.Stats[sortBy] then return a.Stats[sortBy] > b.Stats[sortBy] end
		return place(a) < place(b)
	end)
	for i, rod in list do cards[rod.Id].button.LayoutOrder = i end
end
local filters: { [string]: TextButton } = {}
do
	local x, sorts = 0, {}
	local function toggle(text: string, w: number, group: { [string]: TextButton }, click: () -> string?)
		local b = UI.DarkButton(toggles, text)
		b.Name, b.TextSize, b.Position, b.Size = text, PHONE and 15 or 16, UDim2.fromOffset(x, 0), UDim2.new(0, w, 1, 0)
		x += w + (PHONE and 5 or 6)
		group[text] = b
		b.Activated:Connect(function()   -- one of its group at a time; a second click lets go
			local on = click()
			for name, other in group do other:SetAttribute("Selected", name == on) end
			arrange()
			applyFilter()
			rodsPage.CanvasPosition = Vector2.zero
		end)
	end
	for _, f in { { "Owned", PHONE and 64 or 78 }, { "For sale", PHONE and 74 or 86 } } :: { any } do
		toggle(f[1], f[2], filters, function()
			only = if only == f[1] then nil else f[1]
			return only
		end)
	end
	x += PHONE and 8 or 14
	for _, s in { { "Luckiest", PHONE and 80 or 92, "Luck" }, { "Strongest", PHONE and 88 or 102, "MaxKg" }, { "Deepest", PHONE and 76 or 90, "MaxDepth" } } :: { any } do
		toggle(s[1], s[2], sorts, function()
			sortBy = if sortBy == s[3] then nil else s[3]
			return sortBy and s[1]
		end)
	end
end

-- where a rod you do not own comes from: "750 at the Lagoon", "Mosswood trial"
local function sourceOf(rod: any): string
	local e = Econ.Rods[rod.Id]
	if e and e.Price > 0 then
		local stall = Econ.RodStallById[e.At or ""]
		local where = stall and (stall.Name:gsub(" Tackle$", "")) or "market"
		return commas(e.Price) .. " at " .. ((where == "Lagoon" or where == "market") and "the " or "") .. where
	end
	return rod.Trial and rod.Trial:sub(1, 1) .. rod.Trial:sub(2):lower() .. " trial" or "Not for sale"
end

local function refresh()
	loadTabs()
	local hand = F.RodById[state.Rod]
	local have, all = 0, 0
	for _, rod in F.Rods do
		local c = cards[rod.Id]
		loadRod(rod.Id, c)
		local inHand, own = state.Rod == rod.Id, owns(rod.Id)
		if not rod.Admin then
			all += 1
			if own then have += 1 end
		end
		local st = rod.Stats
		for i, s in ROD_ROWS do
			local key = s[2]
			-- each number green / red against the same number on the rod in your hand
			c.rows[i](st[key], F.StatText(key, st[key]), (not inHand and hand) and hand.Stats[key] or nil)
		end
		-- the lore's first sentence only (v5 d, the user: "really long description"; no first sentence in FishingConfig has a
		-- decimal point in it), a half-line gap, the passive
		local lore = (rod.Desc or ""):match("^[^%.]*%.") or rod.Desc or ""
		c.about.Text = lore .. (rod.Passive and string.format('\n<font size="7"> </font>\n<font color="#%s"><b>%s</b></font>  %s', C.cream:ToHex(),
			rod.Passive.Name, rod.Passive.Desc) or "")
		-- in hand: ink on the cream strip; else the rod's own colours
		c.strip.Visible, c.inHand.Visible, c.equip.Visible = inHand, inHand, not inHand
		c.theme.Enabled, c.outline.Enabled = not inHand, not inHand
		c.name.TextColor3 = inHand and C.ink or Color3.new(1, 1, 1)
		setAct(c.equip, own and "Equip" or sourceOf(rod), own)
	end
	unlocked.Text = string.format("%d of %d owned", have, all)
	if not win.IsOpen() then arrange() end   -- (while closed: an Equip must not throw the card to the front of a scrolled carousel)
	applyFilter()
	refreshGear()
end
player:GetAttributeChangedSignal("Money"):Connect(refreshGear)   -- the Buy buttons light up / dim with the coins
player:GetAttributeChangedSignal("Level"):Connect(refreshGear)   -- and with the level gates

-- U5 (2026-12-06, vault "Game Feel Overhaul Plan"): a rod bought since the rack last saw the list is revealed the next
-- time the rack opens: the carousel runs to its card, the card slides in, the rod turns once, its name's colours sweep
-- across and the brass bell rings with the rod coming out. (The first list after joining is the baseline: no reveal.)
local fresh: { string } = {}
local ownedSeen = false
local function reveal(id: string)
	local c = cards[id]
	if not c or not c.button.Visible then return end
	task.wait()   -- the carousel lays the card out first
	local x = c.button.AbsolutePosition.X - rodsPage.AbsolutePosition.X + rodsPage.CanvasPosition.X
	TweenService:Create(rodsPage, TweenInfo.new(0.5, Enum.EasingStyle.Quart, Enum.EasingDirection.Out),
		{ CanvasPosition = Vector2.new(math.max(0, x - 24), 0) }):Play()
	local holder = c.button:FindFirstChild("Holder") :: Frame?
	if holder then
		holder.Position = UDim2.new(0.5, 70, 0.5, 0)
		TweenService:Create(holder, TweenInfo.new(0.4, Enum.EasingStyle.Quart, Enum.EasingDirection.Out),
			{ Position = UDim2.fromScale(0.5, 0.5) }):Play()
	end
	c.theme.Offset = Vector2.new(-1, 0)
	TweenService:Create(c.theme, TweenInfo.new(0.9, Enum.EasingStyle.Sine, Enum.EasingDirection.Out, 0, false, 0.45), { Offset = Vector2.zero }):Play()
	Sfx.Play("RodOut")
	task.delay(0.3, function() Sfx.Play("Milestone", nil, 0.7) end)
	local from, t0 = c.spin, os.clock()
	local conn: RBXScriptConnection
	conn = RunService.RenderStepped:Connect(function()
		local k = math.min(1, (os.clock() - t0 - 0.3) / 1.6)
		if k < 0 then return end
		c.spin = from + math.pi * 2 * (1 - (1 - k) ^ 3)
		aim(c)
		if k >= 1 then conn:Disconnect() end
	end)
end

local function apply(data: any)
	if typeof(data) ~= "table" then return end
	if typeof(data.Rod) == "string" then state.Rod = data.Rod end
	if typeof(data.Owned) == "table" then
		if ownedSeen then
			for _, id in data.Owned do
				if not table.find(state.Owned, id) and not table.find(fresh, id) then table.insert(fresh, id) end
			end
		end
		ownedSeen = true
		state.Owned = data.Owned
	end
	if typeof(data.Gear) == "table" then state.Gear = data.Gear end
	if typeof(data.GearOwned) == "table" then state.GearOwned = data.GearOwned end
	if typeof(data.Log) == "table" then state.Log = data.Log end
	if typeof(data.Total) == "number" then state.Total = data.Total end
	if typeof(data.Baits) == "table" then state.Baits = data.Baits end
	refresh()
end
logRemote.OnClientEvent:Connect(apply)
-- the server publishes the rod previews one by one after it starts (20 rods): a card fills in as its rod arrives
local function watchPreviews(folder: Instance)
	if folder.Name == "GearPreviews" then task.defer(function() loadTabs(); refreshGear() end) end
	if folder.Name ~= "RodPreviews" then return end
	folder.ChildAdded:Connect(function(m)
		local c = cards[m.Name]
		if c then task.defer(loadRod, m.Name, c) end
		if m.Name == F.StarterRod then task.defer(loadTabs) end
	end)
	for id, c in cards do loadRod(id, c) end
end
RS.ChildAdded:Connect(watchPreviews)
do
	local have = RS:FindFirstChild("RodPreviews")
	if have then watchPreviews(have) end
end
setTab(current)
task.spawn(function()
	local ok, data = pcall(function() return logFn:InvokeServer() end)
	if ok then apply(data) end
end)

-- ---------------------------------------------------------------- open / close
local function setOpen(v: boolean, page: string?)
	if v and page and pageOf[page] and (PHONE or page ~= "Rods") then setTab(page) end
	if v == win.IsOpen() then return end
	if v then   -- one big menu at a time: roll the others up
		UI.CloseOthers("RodRack")
		if not page and PHONE then setTab("Rods") end
		if #fresh > 0 then   -- a filter left on must not hide the rod just bought
			only, search.Text = nil, ""
			for _, b in filters do b:SetAttribute("Selected", false) end
		end
		refresh()
		rodsPage.CanvasPosition = Vector2.zero   -- the rod in your hand leads
	end
	win.SetOpen(v)
	if v and #fresh > 0 and (not PHONE or current == "Rods") then   -- U5: the newest rod bought shows itself (desktop: the carousel is always shown)
		local id = table.remove(fresh) :: string
		table.clear(fresh)
		task.spawn(reveal, id)
	end
end
new("BindableEvent", gui, { Name = "SetOpen" }).Event:Connect(function(v: any, page: any)
	if v == "Toggle" then   -- the fishing HUD tiles: open on that page, or close it if it is the page already showing
		setOpen(not (win.IsOpen() and current == page), page)
	else
		setOpen(v == true, typeof(page) == "string" and page or nil)
	end
end)
tab.Activated:Connect(function() setOpen(not win.IsOpen()) end)
UIS.InputBegan:Connect(function(input, processed)
	if processed or UIS:GetFocusedTextBox() then return end
	if input.KeyCode == Enum.KeyCode.T then setOpen(not win.IsOpen()) end
end)

gui.Parent = player:WaitForChild("PlayerGui")
