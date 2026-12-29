--!strict
-- FishLog: the Bestiary, the fish catalogue (vault "Fishing System" → "Fish Log (catalogue)"; rebuilt 2026-11-18).
-- A logbook icon in the top bar (order 4) and the J key. House style (UI.Window), three columns after the user's
-- reference: left the overall progress, the four depth zones or the locations (shared/Waters) with counters, plus show /
-- sort filters; middle a
-- searchable grid of species cards (the 3D model, or a flat dark silhouette and ??? in the rarity's colour until
-- caught); right the inspection page: the fish turning in a viewport (drag to turn, wheel to zoom) playing its own
-- Swim clip, records, depth, the rod that reaches it, habitat, bait and mode hints, and lore (FishLore).
-- A species is discovered only by a successful catch (the server's log; FishLog remote / GetFishLog).
-- One big menu at a time: opening this rolls the map, boat, admin and rod menus up; any of them opening closes this.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local F = require(RS:WaitForChild("FishingConfig")) :: any
local Waters = require(RS:WaitForChild("Waters")) :: any
local Econ = require(RS:WaitForChild("EconomyConfig")) :: any
local CFG = require(RS:WaitForChild("FishConfig")) :: any
local UI = require(RS:WaitForChild("UITheme")) :: any
local Rarity = require(RS:WaitForChild("Rarity")) :: any
local FishBuilder = require(RS:WaitForChild("FishBuilder")) :: any
local RigData = require(RS:WaitForChild("FishRigData")) :: any
local RigClips = require(RS:WaitForChild("FishRigClips")) :: any   -- the rig's clips: the plan's, or a hero fish's own
local Lore = require(RS:WaitForChild("FishLore")) :: any
local SpecialFX = require(RS:WaitForChild("SpecialFX")) :: any   -- a discovered Secret / Divine fish shows its floating parts
local Mutations = require(RS:WaitForChild("Mutations")) :: any   -- (2026-12-10) the index (species x mutation x size), records
local FishSizes = require(RS:WaitForChild("FishSizes")) :: any
local CatchOdds = require(RS:WaitForChild("CatchOdds")) :: any
local MutationLook = require(RS:WaitForChild("MutationLook")) :: any
local logRemote = RS:WaitForChild("FishLog") :: RemoteEvent
local logFn = RS:WaitForChild("GetFishLog") :: RemoteFunction

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local C, new = UI.Color, UI.New
local CENTER, RIGHT = Enum.TextXAlignment.Center, Enum.TextXAlignment.Right
-- the Body is 1068 x 472 (wide: height is what limits the fit). A phone (2026-12-01) lays the bestiary out for its own
-- screen (UI.MenuSize): three narrower columns, the filters and the fish page scrolling, three cards a row
local W, H, PHONE = UI.MenuSize(1100, 560)
local LEFT_W, MID_X, MID_W, DET_X = 190, 204, 480, 698
local DET_W = W - 32 - DET_X
local COLS, GAP = 4, 6
if PHONE then
	local bw = W - 24
	LEFT_W, DET_W = 150, 268
	MID_X = LEFT_W + 12
	MID_W = bw - MID_X - 12 - DET_W
	DET_X = MID_X + MID_W + 12
	COLS = 3
end
local CELL = math.floor((MID_W - 10 - GAP * (COLS - 1)) / COLS)   -- room for the 4 px inset and the scroll bar
local SILHOUETTE = C.well:Lerp(Color3.new(), 0.3)   -- undiscovered: a flat dark shape on the raised card
local LIT = { Ambient = Color3.fromRGB(170, 166, 160), LightColor = Color3.new(1, 1, 1), LightDirection = Vector3.new(-0.4, -1, -0.3) }
-- U8 (2026-12-06, vault "Game Feel Overhaul Plan"): a species caught since the log was last open flips from its
-- silhouette to colour with a New tag; a zone completed since then turns green, with the stamp's sound. The log as it
-- was when this session's first data came counts as seen. Sounds: the board's paper rustle (page) + its ink stamp.
local PAGE, STAMP = "rbxassetid://80163706284095", "rbxassetid://9113573976"   -- QuestConfig.Rustle, QuestBoard's stamp
local seenLog: { [string]: boolean }? = nil   -- species logged at the last close (nil until the first log arrives)
local seenDone: { [string]: boolean } = {}    -- zones already announced as complete
local flipped: { [string]: boolean } = {}     -- flipped during this open
local function playUi(id: string, vol: number, speed: number)
	local snd = Instance.new("Sound")
	snd.SoundId, snd.Volume, snd.PlaybackSpeed = id, vol, speed
	snd.Parent = game:GetService("SoundService")
	game:GetService("SoundService"):PlayLocalSound(snd)
	game:GetService("Debris"):AddItem(snd, 6)
end
-- a cream New tag slapped onto a card
local function newTag(parent: GuiObject)
	local tag = UI.Label(parent, "New", 14, C.ink, UI.Font.Label, { Name = "Stamp", BackgroundTransparency = 0, BackgroundColor3 = C.cream,
		AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(24, 15), Size = UDim2.fromOffset(36, 18), Rotation = -5, ZIndex = 6, TextXAlignment = CENTER })
	local sc = new("UIScale", tag, { Scale = 1.6 })
	TweenService:Create(sc, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Scale = 1 }):Play()
	task.delay(0.15, playUi, STAMP, 0.4, 1.2)
end

-- ================================================================ static data
local species: { string } = {}
for name in CFG.Species do table.insert(species, name) end
local zoneOf: { [string]: string } = {}
local zoneTotal: { [string]: number } = {}
for _, name in species do
	local z = F.ZoneOf(CFG.Species[name])
	zoneOf[name], zoneTotal[z] = z, (zoneTotal[z] or 0) + 1
end
-- self-check: every zone holds species, every species has lore
for _, z in F.DepthZones do
	if not zoneTotal[z.Id] then warn("FishLog: depth zone " .. z.Id .. " has no species") end
end
for _, name in species do
	if not Lore[name] then warn("FishLog: no lore for " .. name) end
end

local function rank(name: string): number return Rarity.Get(CFG.Species[name].Rarity).Rank end
local function baseLength(name: string): number return (RigData[name] and RigData[name].Length) or 2.5 end

-- the first rod that can land it: deep enough (the fish rises up to RiseTolerance above its band) and, for the giants,
-- a rod that holds them
local function rodFor(name: string): any?
	local spec = CFG.Species[name]
	local need = spec.Cave and 0 or math.max(0, -spec.Depth[2] - F.RiseTolerance)
	for _, rod in F.Rods do
		if F.CanLand(rod, name) and rod.Stats.MaxDepth >= need then return rod end
	end
	return nil
end

-- the places in the list's order: every biome followed by the named waters inside it
type Place = { Id: string, Label: string, Water: boolean? }
local PLACES: { Place } = {}
for _, id in { "UltraShallow", "Shallow", "MidShallow", "Deep", "MidDeep", "UltraDeep", "SuperUltraDeep", "Gloamfen", "Void" } do
	table.insert(PLACES, { Id = id, Label = F.Biomes[id].Label })
	for _, w in Waters.List do
		if w.Biome == id then table.insert(PLACES, { Id = w.Id, Label = w.Label, Water = true }) end
	end
end
-- where a species lives: its biomes and waters, plus the waters where it is more common than around them
local livesIn: { [string]: { [string]: boolean } } = {}
local placeTotal: { [string]: number } = {}
for _, name in species do
	local set = {}
	for _, b in CFG.Species[name].Biomes or { "UltraShallow" } do set[b] = true end
	for _, w in Waters.List do if w.More[name] then set[w.Id] = true end end
	livesIn[name] = set
	local some = false
	for _, p in PLACES do
		if set[p.Id] then placeTotal[p.Id], some = (placeTotal[p.Id] or 0) + 1, true end
	end
	if not some then warn("FishLog: no place for " .. name) end
end
local been: { [string]: boolean } = {}   -- the places you have been to (the server's Found); the rest stay ???
local function placesText(name: string): string
	local names, unknown = {}, false
	for _, p in PLACES do
		if livesIn[name][p.Id] then
			if been[p.Id] then table.insert(names, p.Label) else unknown = true end
		end
	end
	if unknown then table.insert(names, "???") end
	return table.concat(names, ", ")
end
-- when it bites, if not always
local function conditions(spec: any): string
	local when = {}
	if spec.Night then table.insert(when, "at night") end
	if spec.Weather and spec.Weather.Only then
		local w = {}
		for k, v in spec.Weather do if k ~= "Only" and v then table.insert(w, k) end end
		table.sort(w)
		table.insert(when, "in " .. table.concat(w, " or "))
	end
	return #when > 0 and "Only " .. table.concat(when, ", ") .. ". " or ""
end

local function lengthText(studs: number?): string
	if not studs then return "" end
	local cm = F.LengthCm(studs)
	return cm >= 100 and string.format("%.1f m", cm / 100) or (cm .. " cm")
end

-- ================================================================ state
local log: { [string]: any } = {}
local dex: { [string]: { [string]: { T: number, K: number } } } = {}   -- (2026-12-10) GetFishDex: index cells
local records: any = nil                                               -- and personal records
local saving = true
local filter = { zone = "All", place = "All", status = "All", sort = "Rarity", search = "" }
local selected: string? = nil

-- ================================================================ window
local gui = new("ScreenGui", nil, { Name = "FishLog", ResetOnSpawn = false, DisplayOrder = 7, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })

-- top bar icon: an open logbook with a small fish on the right page
local tab = UI.TopButton("FishLog", 4, "Bestiary (J)")
do
	local P = C.cream
	UI.Line(tab, 9, 13, 21, 15, P, 0, 1.5)
	UI.Line(tab, 21, 15, 33, 13, P, 0, 1.5)
	UI.Line(tab, 9, 13, 9, 31, P, 0, 1.5)
	UI.Line(tab, 33, 13, 33, 31, P, 0, 1.5)
	UI.Line(tab, 9, 31, 21, 33, P, 0, 1.5)
	UI.Line(tab, 21, 33, 33, 31, P, 0, 1.5)
	UI.Line(tab, 21, 15, 21, 33, P, 0.3, 1)
	UI.Line(tab, 12, 19, 18, 20, P, 0.5, 1)   -- text lines on the left page
	UI.Line(tab, 12, 23, 18, 24, P, 0.5, 1)
	UI.Line(tab, 12, 27, 17, 28, P, 0.5, 1)
	local body = new("Frame", tab, { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(27, 23),
		Size = UDim2.fromOffset(7, 4) })
	new("UICorner", body, { CornerRadius = UDim.new(0.5, 0) })
	UI.Stroke(body, P, 0, 1)
	local tailA = UI.Line(tab, 30, 23, 32, 21, P, 0, 1)
	local tailB = UI.Line(tab, 30, 23, 32, 25, P, 0, 1)

	-- Hovering (2026-11-18) leafs one page over, right to left, lifting as it turns, while the little fish on the page
	-- swims: body bobbing, tail beating. The lines move only while hovered.
	local page = { UI.Line(tab, 0, 0, 1, 1, P, 0, 1.5), UI.Line(tab, 0, 0, 1, 1, P, 0, 1.5), UI.Line(tab, 0, 0, 1, 1, P, 0, 1.5) }
	for _, l in page do l.Visible = false end
	local hover, enterT = false, -math.huge
	local function draw()
		local now = os.clock()
		local k = math.clamp((now - enterT) / 0.55, 0, 1)
		local th = math.pi * k * k * (3 - 2 * k)
		local turning = hover and k < 1
		for _, l in page do l.Visible = turning end
		if turning then   -- the turning page: hinged on the spine, its outer edge sweeps across and rises a little
			local ex, lift = 21 + 12 * math.cos(th), 3 * math.sin(th)
			UI.SetLine(page[1], 21, 15, ex, 13 - lift)
			UI.SetLine(page[2], ex, 13 - lift, ex, 31 - lift)
			UI.SetLine(page[3], ex, 31 - lift, 21, 33)
		end
		local bob = hover and 0.8 * math.sin(now * 4) or 0
		local beat = hover and 1.5 * math.sin(now * 12) or 0
		body.Position = UDim2.fromOffset(27, 23 + bob)
		UI.SetLine(tailA, 30, 23 + bob, 32, 21 + bob + beat)
		UI.SetLine(tailB, 30, 23 + bob, 32, 25 + bob + beat)
	end
	local conn: RBXScriptConnection? = nil
	tab.MouseEnter:Connect(function()
		hover, enterT = true, os.clock()
		if not conn then conn = RunService.RenderStepped:Connect(draw) end
	end)
	tab.MouseLeave:Connect(function()
		hover = false
		local c = conn
		conn = nil
		if c then c:Disconnect() end
		draw()   -- back at rest
	end)
end

local win = UI.Window(gui, W, H, "Bestiary", "", "Page")
local body = win.Body
-- the line under the title only appears to warn that catches are not being saved
win.Sub.Visible, win.Sub.TextColor3 = false, C.buoy:Lerp(C.cream, 0.35)
if PHONE then win.Sub.Position, win.Sub.Size = UDim2.fromOffset(150, 14), UDim2.new(1, -210, 0, 18) end

-- a transparent button with a centred raised face, so the press shrinks towards the middle; `picked` = the face while Selected
local function faceButton(parent: Instance, props: { [string]: any }, picked: Color3): (TextButton, Frame)
	local b = new("TextButton", parent, { Text = "", AutoButtonColor = false, BackgroundTransparency = 1 })
	for k, v in props do (b :: any)[k] = v end
	local face = new("Frame", b, { Name = "Face", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1), BackgroundColor3 = C.raised })
	new("UICorner", face, { CornerRadius = UDim.new(0, 6) })
	UI.Card(face)
	local over = false
	local function draw()
		face.BackgroundColor3 = b:GetAttribute("Selected") and picked or (over and C.raised:Lerp(C.cream, 0.08) or C.raised)
	end
	b.MouseEnter:Connect(function() over = true; draw() end)
	b.MouseLeave:Connect(function() over = false; draw() end)
	b:GetAttributeChangedSignal("Selected"):Connect(draw)
	UI.Hover(b, nil, face)
	return b, face
end
-- ---------------------------------------------------------------- left: progress, zones, filters
local left = PHONE and new("ScrollingFrame", body, { Name = "Zones", BackgroundTransparency = 1, Size = UDim2.new(0, LEFT_W + 8, 1, 0), CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollingDirection = Enum.ScrollingDirection.Y, ScrollBarThickness = 3, ScrollBarImageColor3 = C.mute,
	BorderSizePixel = 0 }) or new("Frame", body, { Name = "Zones", BackgroundTransparency = 1, Size = UDim2.new(0, LEFT_W, 1, 0) })
local _, setTotal = UI.StatBar(left, "Discovered", PHONE and { Size = UDim2.fromOffset(LEFT_W, 32) } or nil)   -- (clear of the scroll bar)

type ZoneTab = { button: ImageButton, name: TextLabel, count: TextLabel, fill: Frame, fog: Frame }
local zoneTabs: { [string]: ZoneTab } = {}
local refresh: (boolean?) -> ()
local zoneList = { { Id = "All", Label = "All waters" } }
for _, z in F.DepthZones do table.insert(zoneList, z) end
-- two lists in one spot, Depth or Locations; choosing one drops the other's filter
local LIST_Y = PHONE and 88 or 76
local function sideList(name: string): ScrollingFrame   -- (2 px of room, or the rows' borders are cut off)
	return new("ScrollingFrame", left, { Name = name, BackgroundTransparency = 1, Position = UDim2.fromOffset(-2, LIST_Y - 2), Size = UDim2.fromOffset(LEFT_W + 10, 268),
		CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 3, ScrollBarImageColor3 = C.mute })
end
local depthList, placeList = sideList("Depths"), sideList("Locations")
placeList.Visible = false
local modeChips: { [string]: TextButton } = {}
for i, n in { "Depth", "Locations" } do
	local b = UI.DarkButton(left, n)
	b.Name, b.TextSize = "List" .. n, 15
	b.Position, b.Size = UDim2.fromOffset((i - 1) * (LEFT_W / 2 + 2), 40), UDim2.fromOffset(LEFT_W / 2 - 2, PHONE and 40 or 30)
	b.Activated:Connect(function()
		filter.zone, filter.place = "All", "All"
		depthList.Visible, placeList.Visible = n == "Depth", n == "Locations"
		refresh(true)
	end)
	modeChips[n] = b
end
local placeTabs: { [string]: ZoneTab } = {}
local placeRows: { Place } = { { Id = "All", Label = "All waters" } }
table.move(PLACES, 1, #PLACES, 2, placeRows)
-- (2026-12-29) every row is a picture of its place, all in one image: 3 across, 340 x 124 each, in this order
local PICTURES, PIC_W, PIC_H = "rbxassetid://113458390373812", 340, 124
local PICTURE_ORDER = { "All", "UltraShallow", "CoralReef", "Shallow", "KelpForest", "DrownedForest", "MidShallow", "BrinewifeBank", "WhaleRoad",
	"Deep", "Icewater", "BlueHole", "FanGardens", "MidDeep", "LightWells", "UltraDeep", "SporeBanks", "SpongeFields", "SuperUltraDeep", "AbyssalPlain", "Gloamfen" }
local ROW_H = 52
local ROW_FONT = Font.new("rbxasset://fonts/families/SourceSansPro.json", Enum.FontWeight.Bold, Enum.FontStyle.Italic)
local function pictureRow(list: ScrollingFrame, i: number, id: string, label: string, pick: () -> ()): ZoneTab
	local n = (table.find(PICTURE_ORDER, id == "Void" and "AbyssalPlain" or id) or 1) - 1   -- the void has no picture of its own yet: the darkest water's
	local crop = math.min(PIC_H, PIC_W * ROW_H / LEFT_W)
	local b = new("ImageButton", list, { Name = id, AutoButtonColor = false, BackgroundColor3 = C.well, Position = UDim2.fromOffset(2, 2 + (i - 1) * (ROW_H + 1)),
		Size = UDim2.fromOffset(LEFT_W, ROW_H), Image = PICTURES, ScaleType = Enum.ScaleType.Crop,
		ImageRectOffset = Vector2.new(n % 3 * PIC_W, math.floor(n / 3) * PIC_H + (PIC_H - crop) / 2), ImageRectSize = Vector2.new(PIC_W, crop) })
	local fog = new("Frame", b, { Name = "Fog", BackgroundColor3 = Color3.fromRGB(46, 46, 46), BackgroundTransparency = 0.16, Size = UDim2.fromScale(1, 1), Visible = false })   -- over a place not found yet
	new("Frame", b, { Name = "Rule", BackgroundColor3 = C.cream, BackgroundTransparency = 0.55, Position = UDim2.fromScale(0, 1), Size = UDim2.new(1, 0, 0, 1) })
	local name = UI.Label(b, label, PHONE and 18 or 20, Color3.new(1, 1, 1), UI.Font.Label, { FontFace = ROW_FONT, Position = UDim2.fromOffset(4, 6), Size = UDim2.new(1, -8, 0, 24),
		TextXAlignment = CENTER, TextTruncate = Enum.TextTruncate.AtEnd })
	new("UIStroke", name, { Color = Color3.new(), Transparency = 0.25, Thickness = 1.5 })
	local count = UI.Label(b, "", 14, C.cream, UI.Font.Body, { Position = UDim2.fromOffset(4, 28), Size = UDim2.new(1, -8, 0, 16), TextXAlignment = CENTER })
	new("UIStroke", count, { Color = Color3.new(), Transparency = 0.4, Thickness = 1 })
	local fill = new("Frame", b, { Name = "Fill", AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1), Size = UDim2.new(0, 0, 0, 2) })
	local over = false
	local function draw()   -- the picked one stands in daylight, the rest in shade
		local k = b:GetAttribute("Selected") and 1 or over and 0.78 or 0.55
		TweenService:Create(b, TweenInfo.new(0.15), { ImageColor3 = Color3.new(k, k, k) }):Play()
	end
	b.MouseEnter:Connect(function() over = true; draw() end)
	b.MouseLeave:Connect(function() over = false; draw() end)
	b:GetAttributeChangedSignal("Selected"):Connect(draw)
	draw()
	UI.Hover(b)
	b.Activated:Connect(pick)
	return { button = b, name = name, count = count, fill = fill, fog = fog }
end
for i, p in placeRows do
	assert(p.Id == "Void" or table.find(PICTURE_ORDER, p.Id), "no picture for " .. p.Id)
	placeTabs[p.Id] = pictureRow(placeList, i, p.Id, p.Label, function()
		filter.place = p.Id
		refresh(true)
	end)
end
for i, z in zoneList do
	zoneTabs[z.Id] = pictureRow(depthList, i, z.Id, z.Label:sub(1, 1) .. z.Label:sub(2):lower(), function()
		filter.zone = z.Id
		refresh(true)
	end)
end

local function chips(y: number, names: { string }, perRow: number, key: string): { [string]: TextButton }
	local out = {}
	if PHONE then perRow = math.min(perRow, 2) end   -- two across on a phone, taller
	local cw = (LEFT_W - (perRow - 1) * 4) / perRow
	local ch = PHONE and 40 or 30
	for i, n in names do
		local col, row = (i - 1) % perRow, math.floor((i - 1) / perRow)
		local b = UI.DarkButton(left, n)
		b.Name, b.TextSize = key .. n, 15
		b.Position, b.Size = UDim2.fromOffset(col * (cw + 4), y + row * (ch + 4)), UDim2.fromOffset(cw, ch)
		b.Activated:Connect(function()
			(filter :: any)[key] = n
			refresh(true)
		end)
		out[n] = b
	end
	return out
end
local statusChips = chips(PHONE and 366 or 352, { "All", "Caught", "Missing" }, 3, "status")
local sortChips = chips(PHONE and 366 + 2 * 44 + 8 or 392, { "Rarity", "Name", "Size", "Record" }, 2, "sort")

-- ---------------------------------------------------------------- middle: search + grid
local mid = new("Frame", body, { Name = "Grid", BackgroundTransparency = 1, Position = UDim2.fromOffset(MID_X, 0), Size = UDim2.new(0, MID_W, 1, 0) })
local SEARCH_H = PHONE and 40 or 32
local search = UI.DarkInput(mid, "")   -- no placeholder text (the user, 2026-11-18)
search.Name, search.Size = "Search", UDim2.new(1, -112, 0, SEARCH_H)
search:FindFirstChildOfClass("UIPadding").PaddingLeft = UDim.new(0, 32)
do   -- magnifier
	local y = SEARCH_H / 2 - 7
	local ring = new("Frame", search, { BackgroundTransparency = 1, Position = UDim2.fromOffset(-22, y), Size = UDim2.fromOffset(11, 11) })
	new("UICorner", ring, { CornerRadius = UDim.new(0.5, 0) })
	UI.Stroke(ring, C.mute, 0, 1.5)
	UI.Line(search, -12, y + 10, -8, y + 14, C.mute, 0, 2)
end
local grid = new("ScrollingFrame", mid, { Name = "Cards", Position = UDim2.fromOffset(0, PHONE and 46 or 40), Size = UDim2.new(1, 0, 1, PHONE and -46 or -40),
	BackgroundTransparency = 1, ScrollBarThickness = 4, ScrollBarImageColor3 = C.mute, CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollingDirection = Enum.ScrollingDirection.Y })
new("UIPadding", grid, { PaddingTop = UDim.new(0, 4), PaddingLeft = UDim.new(0, 4) })
new("UIGridLayout", grid, { CellSize = UDim2.fromOffset(CELL, 128), CellPadding = UDim2.fromOffset(GAP, GAP), SortOrder = Enum.SortOrder.LayoutOrder })
local empty = UI.Label(mid, "No fish found", 17, C.mute, UI.Font.Body, { Position = UDim2.fromOffset(0, 90),
	Size = UDim2.new(1, 0, 0, 22), TextXAlignment = CENTER, Visible = false })

-- a fish in a viewport, seen from the side with the nose to the right (same view as the bag tiles)
local function stripFx(m: Model)
	for _, d in m:GetDescendants() do
		if d:IsA("Light") or d:IsA("ParticleEmitter") or d:IsA("Highlight") then d:Destroy() end
	end
end
local function light(vp: ViewportFrame, known: boolean)
	if known then
		vp.Ambient, vp.LightColor, vp.LightDirection = LIT.Ambient, LIT.LightColor, LIT.LightDirection
		vp.ImageColor3 = Color3.new(1, 1, 1)
	else   -- an over-bright ambient burns every vertex colour to white; ImageColor3 then tints it flat (as FishBag)
		vp.Ambient, vp.LightColor = Color3.new(1000, 1000, 1000), Color3.new(0, 0, 0)
		vp.ImageColor3 = SILHOUETTE
	end
end

-- The cards' fish share TWO viewports laid over the grid (caught = lit, unknown = silhouette) instead of one each:
-- the engine refreshes a viewport less often the more viewports are on screen (2026-11-25: 16 card viewports cut
-- the turning fish from 20.8 to 15.5 Hz at 32 fps, one shared viewport with the same 16 fish cost nothing).
-- Each fish keeps its pose relative to its card's old camera and slides to where its slot is, as far away as keeps the
-- old size. A narrow FOV keeps the shared camera's rays near-parallel: at most ~7 deg off the old angle in the grid's
-- corners, and no turn of the fish towards the camera, which changed the shading 3-5% (same-frame test).
-- Not Active: clicks reach the cards.
local GRID_FOV = 10
local GRID_TAN = math.tan(math.rad(GRID_FOV / 2))
local function overlay(name: string): ViewportFrame
	local vp = new("ViewportFrame", mid, { Name = name, Position = grid.Position, Size = grid.Size, BackgroundTransparency = 1, ZIndex = 2 })
	local cam = Instance.new("Camera")
	cam.FieldOfView, cam.CFrame = GRID_FOV, CFrame.identity
	cam.Parent = vp
	vp.CurrentCamera = cam
	return vp
end
local litFish, darkFish = overlay("CardFish"), overlay("CardSilhouettes")
light(litFish, true)
light(darkFish, false)
-- the light as each card's own camera saw it: every card looked from the same side (+X, a little from above)
litFish.LightDirection = CFrame.lookAt(Vector3.new(1, 0.22, 0).Unit, Vector3.zero):VectorToObjectSpace(LIT.LightDirection)

type Card = { button: TextButton, face: Frame, slot: Frame, strip: Frame, name: TextLabel, count: TextLabel, model: Model?, view: CFrame,
	dist: number, known: boolean, at: Vector2?, size: Vector2?, box: Vector2?, hold: boolean? }
local cards: { [string]: Card } = {}
local selectFish: (string) -> ()

-- every frame while open: each shown card's fish into its viewport and onto its slot (moved only when the slot moved)
local function placeCardFish()
	local origin, box = litFish.AbsolutePosition, litFish.AbsoluteSize
	if box.Y < 1 then return end
	for _, c in cards do
		local m = c.model
		if not m then continue end
		local home = c.button.Visible and not c.hold and (c.known and litFish or darkFish) or nil
		if m.Parent ~= home then
			m.Parent = home
			c.at = nil
		end
		if not home then continue end
		local at, size = c.slot.AbsolutePosition - origin, c.slot.AbsoluteSize
		if at == c.at and size == c.size and box == c.box or size.Y < 1 then continue end
		c.at, c.size, c.box = at, size, box
		local off = (at + size / 2 - box / 2) / (box.Y / 2) * GRID_TAN   -- the slot centre on the plane 1 stud ahead
		-- as far away as keeps the card's pixels per stud: tan 15 deg (the card camera's half FOV) over the shared one
		local d = c.dist * math.tan(math.rad(15)) / GRID_TAN * box.Y / size.Y
		m:PivotTo(CFrame.new(off.X * d, -off.Y * d, c.dist - d) * c.view)
	end
end

local function buildCard(name: string)
	local r = Rarity.Get(CFG.Species[name].Rarity)
	local b, face = faceButton(grid, { Name = name }, C.raised)
	local slot = new("Frame", face, { Name = "Slot", Position = UDim2.fromOffset(4, 12), Size = UDim2.new(1, -8, 1, -44), BackgroundTransparency = 1 })
	-- the name strip: the lower part of a taller rounded block, so only its bottom corners are round
	local clip = new("Frame", face, { Name = "NameStrip", BackgroundTransparency = 1, ClipsDescendants = true, AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1), Size = UDim2.new(1, 0, 0, 28) })
	local strip = new("Frame", clip, { BackgroundColor3 = C.well, Position = UDim2.fromOffset(0, -12), Size = UDim2.new(1, 0, 1, 12) })
	new("UICorner", strip, { CornerRadius = UDim.new(0, 6) })
	local nameL = UI.Label(clip, "", 16, r.Color, UI.Font.Label, { Position = UDim2.fromOffset(4, 0), ZIndex = 2,
		Size = UDim2.new(1, -8, 1, 0), TextXAlignment = CENTER, TextTruncate = Enum.TextTruncate.AtEnd })
	local count = UI.Label(face, "", 15, C.soft, UI.Font.Body, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -7, 0, 5),
		Size = UDim2.fromOffset(50, 16), TextXAlignment = RIGHT })
	-- the card's view: side on, nose to the right, a little from above, FOV 30 (as the bag tiles); kept as the fish's
	-- place relative to that camera, which placeCardFish turns onto the slot's ray
	local m = FishBuilder.Get(name)
	local view, dist = CFrame.identity, 1
	if m then
		stripFx(m)
		m:PivotTo(CFrame.identity)
		local cf, size = m:GetBoundingBox()
		dist = math.max(size.Z, size.Y * 1.3, 0.5) * 2.1
		view = CFrame.lookAt(cf.Position + Vector3.new(1, 0.22, 0).Unit * dist, cf.Position):Inverse()
	end
	b.Activated:Connect(function() selectFish(name) end)
	cards[name] = { button = b, face = face, slot = slot, strip = strip, name = nameL, count = count, model = m, view = view, dist = dist, known = false }
end

-- ---------------------------------------------------------------- right: inspection page
-- (a phone: the page scrolls; everything on it keeps its place)
-- (2026-12-10) the page scrolls on every screen now (was phones only): the index grid sits under the lore
local detScroll = new("ScrollingFrame", body, { Name = "Inspect", BackgroundTransparency = 1, Position = UDim2.fromOffset(DET_X, 0), Size = UDim2.new(1, -DET_X, 1, 0),
	CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollingDirection = Enum.ScrollingDirection.Y, ScrollBarThickness = 3,
	ScrollBarImageColor3 = C.mute, BorderSizePixel = 0 })
local DET_PAD = 8   -- (the right edge clear of the scroll bar)
-- (padding does not narrow an automatic canvas, so the page itself is narrower)
local det = new("Frame", detScroll, { Name = "Page", BackgroundTransparency = 1, Size = UDim2.new(1, -DET_PAD, 0, 0), AutomaticSize = Enum.AutomaticSize.Y })
local stage = new("Frame", det, { Name = "Stage", BackgroundColor3 = C.raised, Size = UDim2.new(1, 0, 0, 156) })
new("UICorner", stage, { CornerRadius = UDim.new(0, 6) })
UI.Card(stage)
local vp = new("ViewportFrame", stage, { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 })
local wm = new("WorldModel", vp)
local vpCam = Instance.new("Camera")
vpCam.FieldOfView = 30
vpCam.Parent = vp
vp.CurrentCamera = vpCam
local pad = new("TextButton", stage, { Name = "DragPad", Text = "", AutoButtonColor = false, BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1),
	ZIndex = 3 })

local dName = UI.Label(det, "", PHONE and 19 or 24, C.cream, UI.Font.Title, { Position = UDim2.fromOffset(0, 164), Size = UDim2.new(1, -84, 0, 28),
	TextTruncate = Enum.TextTruncate.AtEnd })
local dRarity = UI.Label(det, "", 16, C.soft, UI.Font.Label, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 164),
	Size = UDim2.fromOffset(80, 28), TextXAlignment = RIGHT })

-- one "label value" line per fact; a fact not known yet has no line (showDetail places them)
local LINES = { "Record weight", "Record length", "Caught", "First caught", "Depth", "Rod" }
local LINES_Y, LINE_H = 202, 24
local lines: { { label: TextLabel, value: TextLabel } } = {}
for i, label in LINES do
	lines[i] = {
		label = UI.Label(det, label, 16, C.soft, UI.Font.Body, { Size = UDim2.new(0.4, 0, 0, LINE_H) }),
		value = UI.Label(det, "", 17, C.cream, UI.Font.Label, { Size = UDim2.new(0.6, 0, 0, LINE_H), TextXAlignment = RIGHT,
			TextTruncate = Enum.TextTruncate.AtEnd }),
	}
end
local dPlaceHead = UI.Label(det, "Found in", 16, C.soft, UI.Font.Body, { Size = UDim2.new(0.25, 0, 0, LINE_H) })
local dPlaces = UI.Label(det, "", 17, C.cream, UI.Font.Label, { Size = UDim2.new(0.75, 0, 0, 100), TextWrapped = true, TextXAlignment = RIGHT,
	TextYAlignment = Enum.TextYAlignment.Top })
local dHab = UI.Label(det, "", 16, C.soft, UI.Font.Body, { Size = UDim2.new(1, 0, 0, 56), TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top })
local dLore = UI.Label(det, "", 18, C.cream, UI.Font.Body, { Size = UDim2.new(1, 0, 0, 100), TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top })

-- ---------------------------------------------------------------- (2026-12-10) the index: this species x mutation x size
-- One row per mutation (Normal first), one pip per size class: dark until caught, then the mutation tier's colour.
-- Click a pip: its odds (base: before the place, weather and gear), first catch and best kg, or the kg range still to
-- find; a caught one also shows the fish wearing that mutation on the stage above. Cells come from GetFishDex.
local inspect: (string, boolean, any, string?) -> ()   -- (below: the stage)
local IDX_ROWS = { "N" }
for _, mu in Mutations.List do table.insert(IDX_ROWS, mu.Id) end
local IDX_ROW_H, IDX_LABEL_W = PHONE and 26 or 19, 86   -- (a phone: a pip a finger can hit)
local IDX_COLS_Y = PHONE and 80 or 66   -- (above it: the heading and the picked cell's text, up to three lines on a phone)
local IDX_ROWS_Y = IDX_COLS_Y + 18
local idx = new("Frame", det, { Name = "Index", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, IDX_ROWS_Y + #IDX_ROWS * IDX_ROW_H) })
UI.Label(idx, "Index", 18, C.cream, UI.Font.Title, { Size = UDim2.new(0.5, 0, 0, 22) })
local idxCount = UI.Label(idx, "", 16, C.soft, UI.Font.Label, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0),
	Size = UDim2.new(0.5, 0, 0, 22), TextXAlignment = RIGHT })
local idxInfo = UI.Label(idx, "", 16, C.soft, UI.Font.Body, { Position = UDim2.fromOffset(0, 26), Size = UDim2.new(1, 0, 0, IDX_COLS_Y - 28),
	TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top })
local idxPipW = (DET_W - DET_PAD - IDX_LABEL_W) / #FishSizes.Order
for i, c in FishSizes.Order do   -- the size columns (a phone has room for the initial only)
	UI.Label(idx, PHONE and c:sub(1, 1) or c, 14, C.mute, UI.Font.Body, { Position = UDim2.fromOffset(IDX_LABEL_W + (i - 1) * idxPipW, IDX_COLS_Y),
		Size = UDim2.fromOffset(idxPipW - 3, 16), TextXAlignment = CENTER })
end
local idxPips: { [string]: TextButton } = {}
local idxStroke = new("UIStroke", nil, { Color = C.cream, Thickness = 2, ApplyStrokeMode = Enum.ApplyStrokeMode.Border })   -- on the picked cell
local idxSel = ""
local idxName = ""
local normalBase = select(2, Mutations.Odds(nil)) :: number
local function cellText(name: string, va: string, sz: string): string
	local mu = Mutations.Get(va)
	local w, sum = FishSizes.Weights(nil, 1)
	local n = CatchOdds.N(mu and 1 / mu.N or normalBase, w[sz] / sum)
	local cell = dex[name] and dex[name][va .. "|" .. sz]
	local title = string.format("<b>%s%s</b>, base odds %s", sz, mu and " " .. mu.Name or "", CatchOdds.Format(n):lower())
	if cell then
		return string.format("%s\nFirst %s, best %s", title, os.date("%d %b %Y", cell.T), FishSizes.FormatKg(cell.K))
	end
	local lo, hi = FishSizes.Range(name, CFG.Species[name], sz)
	return string.format("%s\nNot caught, %s to %s", title, FishSizes.FormatKg(lo), FishSizes.FormatKg(hi))
end
idxInfo.RichText = true
for r, va in IDX_ROWS do
	local y = IDX_ROWS_Y + (r - 1) * IDX_ROW_H
	local mu = Mutations.Get(va)
	UI.Label(idx, mu and mu.Name or "Normal", 15, mu and Mutations.Tiers[mu.Tier].Color or C.soft, UI.Font.Label,
		{ Position = UDim2.fromOffset(0, y), Size = UDim2.fromOffset(IDX_LABEL_W - 4, IDX_ROW_H), TextTruncate = Enum.TextTruncate.AtEnd })
	for i, sz in FishSizes.Order do
		local key = va .. "|" .. sz
		local b = new("TextButton", idx, { Name = key, Text = "", AutoButtonColor = false, BackgroundColor3 = C.well,
			Position = UDim2.fromOffset(IDX_LABEL_W + (i - 1) * idxPipW, y + 3), Size = UDim2.fromOffset(idxPipW - 3, IDX_ROW_H - 5) })
		new("UICorner", b, { CornerRadius = UDim.new(0, 3) })
		b.Activated:Connect(function()
			if idxName == "" then return end
			idxSel = key
			idxInfo.Text = cellText(idxName, va, sz)
			idxStroke.Parent = b
			local known = log[idxName] ~= nil and dex[idxName] ~= nil and dex[idxName][key] ~= nil
			if known then inspect(idxName, true, Rarity.Get(CFG.Species[idxName].Rarity), mu and va or nil) end
		end)
		idxPips[key] = b
	end
end
local IDX_TOTAL = #IDX_ROWS * #FishSizes.Order
local function fillIndex(name: string)
	if idxName ~= name then
		idxSel = ""
		idxStroke.Parent = nil
	end
	idxName = name
	local cells, n = dex[name] or {}, 0
	for key, pip in idxPips do
		local va = key:match("^(.-)|")
		local mu = Mutations.Get(va)
		local got = cells[key] ~= nil
		if got then n += 1 end
		pip.BackgroundColor3 = got and (mu and Mutations.Tiers[mu.Tier].Color or C.soft) or C.well
	end
	idxCount.Text = string.format("%d/%d", n, IDX_TOTAL)
	if idxSel == "" then idxInfo.Text = "Pick a cell for its odds" end
	idx.Position = UDim2.fromOffset(0, dLore.Position.Y.Offset + (dLore.Text ~= "" and math.max(dLore.TextBounds.Y, 20) + 16 or 6))
end

-- ---------------------------------------------------------------- the inspected fish: rig playback + orbit camera
-- The rig plays its Swim clip through shared/FishRigClips (a hero fish's own Swim, baked from its Blender Action).
type Shown = { model: Model, bones: { any }, clip: any?, t: number, center: Vector3, reach: number, fx: any?, len: number }
local shown: Shown? = nil
local yaw, pitch, zoom, lastDrag = math.rad(90), math.rad(-8), 1, -math.huge

local function rigOf(m: Model, name: string): ({ any }, any?)
	local root = m.PrimaryPart
	if not root then return {}, nil end
	local set = RigClips.For(name, (m:GetAttribute("Plan") or (RigData[name] and RigData[name].Plan)) :: string?)
	return RigClips.Bones(name, root), set.Swim or set.Idle
end

local shownKey = ""
function inspect(name: string, known: boolean, r: any, mutation: string?)
	local key = name .. (known and "+" or "-") .. (mutation or "")
	if key == shownKey and shown then return end   -- a refresh keeps the fish and the angle you turned it to
	shownKey = key
	if shown then
		SpecialFX.Detach(shown.fx)
		shown.model:Destroy()
	end
	shown = nil
	light(vp, known)
	local m = FishBuilder.Get(name)
	if not m then return end
	stripFx(m)
	m:PivotTo(CFrame.identity)
	m.Parent = wm
	local cf, size = m:GetBoundingBox()
	if known and mutation then MutationLook.Apply(m, mutation, math.max(size.X, size.Y, size.Z), true) end   -- (2026-12-10) index / showcase
	local bones, clip = rigOf(m, name)
	shown = { model = m, bones = bones, clip = clip, t = 0, center = cf.Position, reach = math.max(size.X, size.Y, size.Z),
		fx = known and SpecialFX.Attach(m, name, math.max(size.X, size.Y, size.Z), true) or nil,   -- undiscovered: no hint
		len = baseLength(name) }
	yaw, pitch, zoom = math.rad(90), math.rad(-8), 1
end

local dragging: InputObject? = nil
local lastPos = Vector2.zero
pad.InputBegan:Connect(function(input)
	local t = input.UserInputType
	if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
		dragging, lastPos, lastDrag = input, Vector2.new(input.Position.X, input.Position.Y), os.clock()
	end
end)
pad.InputChanged:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseWheel then
		zoom = math.clamp(zoom - input.Position.Z * 0.1, 0.6, 1.6)
	end
end)
UIS.InputChanged:Connect(function(input)
	if not dragging then return end
	if input.UserInputType == Enum.UserInputType.MouseMovement or input == dragging then
		local p = Vector2.new(input.Position.X, input.Position.Y)
		local d = p - lastPos
		lastPos, lastDrag = p, os.clock()
		yaw -= d.X * 0.012
		pitch = math.clamp(pitch - d.Y * 0.008, -1.2, 1.2)
	end
end)
UIS.InputEnded:Connect(function(input)
	if dragging and (input == dragging or input.UserInputType == Enum.UserInputType.MouseButton1) then dragging = nil end
end)

RunService.RenderStepped:Connect(function(dt: number)
	if not win.IsOpen() then return end
	placeCardFish()
	local s = shown
	if not s then return end
	s.t += dt * 0.7   -- a slow, easy swim
	if s.clip then RigClips.Play(s.bones, s.clip, s.t, s.len) end
	if s.fx and s.model.PrimaryPart then SpecialFX.Step(s.fx, s.model.PrimaryPart.CFrame, dt, 0, nil, false) end
	-- left alone, the fish sways a little on its own so the page never looks frozen
	local idle = math.clamp((os.clock() - lastDrag - 2) / 1.5, 0, 1)
	local sway = idle * 0.3 * math.sin(os.clock() * 0.5)
	vpCam.CFrame = CFrame.new(s.center) * CFrame.Angles(0, yaw + sway, 0) * CFrame.Angles(pitch, 0, 0) * CFrame.new(0, 0, s.reach * 1.6 * zoom)
end)

-- ================================================================ fill in
local function showDetail(name: string)
	local spec = CFG.Species[name]
	local e = log[name]
	local known = e ~= nil
	local r = Rarity.Get(spec.Rarity)
	dName.Text = known and F.DisplayName(name) or "???"
	dRarity.TextColor3, dRarity.Text = r.Color, r.Name
	local shallowMode = F.ModeOf(spec) == "Shallow"
	local rod = rodFor(name)
	local values = {
		known and string.format((e.Best or 0) >= 100 and "%.0f kg" or "%.2f kg", e.Best or 0) or "",
		known and lengthText(e.Len) or "",
		known and tostring(e.N or 0) or "",
		(known and e.First) and os.date("%d %b %Y", e.First) or "",
		spec.Cave and "Cave pool" or string.format("%d to %d m", F.Metres(-spec.Depth[2]), F.Metres(-spec.Depth[1])),
		rod and (string.gsub(rod.Name, " Rod$", "") .. (rod.Order < #F.Rods and " or better" or "")) or "None yet",
	}
	local y = LINES_Y
	for i, v in values do
		local line = lines[i]
		line.value.Text = v :: string
		line.label.Visible, line.value.Visible = v ~= "", v ~= ""
		if v ~= "" then
			line.label.Position, line.value.Position = UDim2.fromOffset(0, y), UDim2.new(0.4, 0, 0, y)
			y += LINE_H
		end
	end
	dPlaces.Text = placesText(name)
	dPlaceHead.Position, dPlaces.Position = UDim2.fromOffset(0, y), UDim2.new(0.25, 0, 0, y + 3)
	y += math.max(dPlaces.TextBounds.Y + 6, LINE_H)
	local likes = F.Profile(spec).Bait or {}   -- the bait kind it likes best (Worm or Fish; baits in GearConfig use these)
	local favourite = (likes.Fish or 0) > (likes.Worm or 0) and "Fish bait" or "Worm bait"
	dHab.Text = string.format("%s%s on a %s.", conditions(spec), favourite, shallowMode and "bobber" or "sinker")
	dHab.Position = UDim2.fromOffset(0, y + 8)
	dLore.Text = known and (Lore[name] or "") or ""
	dLore.Position = UDim2.fromOffset(0, y + 8 + math.max(dHab.TextBounds.Y, 18) + 10)   -- right under the habitat line
	inspect(name, known, r)
	fillIndex(name)
end

function selectFish(name: string)
	selected = name
	for n, c in cards do
		local on = n == name
		c.button:SetAttribute("Selected", on)
		c.strip.BackgroundColor3 = on and C.cream or C.well
		c.name.TextColor3 = on and C.ink or Rarity.Get(CFG.Species[n].Rarity).Color
	end
	showDetail(name)
end

local function sorted(): { string }
	local q = string.lower(filter.search)
	local out = {}
	for _, name in species do
		local known = log[name] ~= nil
		if (filter.zone == "All" or zoneOf[name] == filter.zone) and (filter.place == "All" or livesIn[name][filter.place])
			and (filter.status == "All" or (filter.status == "Caught") == known)
			-- searching only finds what you have logged: an unknown name must not leak through the search
			and (q == "" or (known and string.find(string.lower(F.DisplayName(name)), q, 1, true) ~= nil)) then
			table.insert(out, name)
		end
	end
	local function byRarity(a: string, b: string): boolean
		local ra, rb = rank(a), rank(b)
		if ra ~= rb then return ra < rb end
		return a < b
	end
	table.sort(out, function(a, b)
		local ka, kb = log[a] ~= nil, log[b] ~= nil
		if filter.sort == "Rarity" then return byRarity(a, b) end
		if filter.sort == "Size" then
			if baseLength(a) ~= baseLength(b) then return baseLength(a) > baseLength(b) end
			return byRarity(a, b)
		end
		if ka ~= kb then return ka end   -- Name / Record: the logged ones first, the unknown after them by rarity
		if not ka then return byRarity(a, b) end
		if filter.sort == "Record" and (log[a].Best or 0) ~= (log[b].Best or 0) then return (log[a].Best or 0) > (log[b].Best or 0) end
		return F.DisplayName(a) < F.DisplayName(b)
	end)
	return out
end

local newFlip = 0   -- U8: staggers the flips of one open
function refresh(toTop: boolean?)
	if toTop then grid.CanvasPosition = Vector2.zero end   -- a changed filter shows its first results
	if not next(cards) then
		for _, name in species do buildCard(name) end
	end
	-- counters
	local found, zoneFound, placeFound = 0, {}, {}
	for _, name in species do
		if log[name] then
			found += 1
			zoneFound[zoneOf[name]] = (zoneFound[zoneOf[name]] or 0) + 1
			for id in livesIn[name] do placeFound[id] = (placeFound[id] or 0) + 1 end
		end
	end
	setTotal(found / #species, string.format("%d%%", math.floor(found / #species * 100 + 0.5)))
	win.Sub.Text, win.Sub.Visible = "Not saving: this session's catches will not be kept", not saving
	local function showCount(t: ZoneTab, n: number, total: number, on: boolean): boolean
		local complete = total > 0 and n >= total
		t.count.Text = string.format("%d/%d", n, total)
		TweenService:Create(t.fill, TweenInfo.new(0.4, Enum.EasingStyle.Quart), { Size = UDim2.new(total > 0 and n / total or 0, 0, 0, 2) }):Play()
		t.button:SetAttribute("Selected", on)
		t.count.TextColor3 = complete and C.leaf or C.cream
		t.fill.BackgroundColor3 = t.count.TextColor3
		return complete
	end
	for id, t in zoneTabs do
		local complete = showCount(t, id == "All" and found or (zoneFound[id] or 0), id == "All" and #species or (zoneTotal[id] or 0), filter.zone == id)
		if id ~= "All" and complete and seenLog and not seenDone[id] then   -- U8: completed since last time
			seenDone[id] = true
			playUi(STAMP, 0.4, 1.2)
		end
	end
	for _, p in placeRows do
		local known = p.Id == "All" or been[p.Id] == true
		placeTabs[p.Id].name.Text, placeTabs[p.Id].fog.Visible = known and p.Label or "???", not known
	end
	for id, t in placeTabs do
		showCount(t, id == "All" and found or (placeFound[id] or 0), id == "All" and #species or (placeTotal[id] or 0), filter.place == id)
	end
	for n, b in modeChips do b:SetAttribute("Selected", (n == "Locations") == placeList.Visible) end
	for n, b in statusChips do b:SetAttribute("Selected", filter.status == n) end
	for n, b in sortChips do b:SetAttribute("Selected", filter.sort == n) end
	-- cards
	local list = sorted()
	for _, c in cards do c.button.Visible = false end
	for i, name in list do
		local c = cards[name]
		local e = log[name]
		c.button.Visible, c.button.LayoutOrder = true, i
		c.name.Text = e and F.DisplayName(name) or "???"
		c.count.Text = e and ("×" .. (e.N or 0)) or ""
		c.known = e ~= nil   -- placeCardFish moves the fish into the lit or the silhouette viewport
		if e and seenLog and not (seenLog :: { [string]: boolean })[name] and not flipped[name] then   -- U8: caught since last time
			flipped[name] = true
			c.known = false   -- shown as it was, then turned over
			c.name.Text = "???"
			newFlip += 1
			task.delay(0.3 + newFlip * 0.18, function()
				if not win.IsOpen() then return end
				c.hold = true
				local squeeze = TweenService:Create(c.face, TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Size = UDim2.fromScale(0, 1) })
				squeeze:Play()
				playUi(PAGE, 0.35, 1.6)
				squeeze.Completed:Wait()
				c.known, c.hold = true, false
				c.name.Text = F.DisplayName(name)
				TweenService:Create(c.face, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Size = UDim2.fromScale(1, 1) }):Play()
				newTag(c.face)
			end)
		elseif flipped[name] and e then
			c.known = not c.hold
		end
	end
	empty.Visible = #list == 0
	if selected == nil or not table.find(list, selected :: string) then
		if list[1] then selectFish(list[1]) elseif selected then showDetail(selected :: string) end
	else
		selectFish(selected :: string)
	end
end

search:GetPropertyChangedSignal("Text"):Connect(function()
	filter.search = search.Text
	if win.IsOpen() then refresh(true) end
end)

-- ---------------------------------------------------------------- (2026-12-10) personal records + the showcase
-- Records beside the search box swaps the grid for your records: heaviest, rarest catch, rarest mutation, totals, the
-- mutations and sizes found, and the showcase (your five rarest catches ever: tap one to see it on the stage).
local recBtn = UI.DarkButton(mid, "Records")
recBtn.Name, recBtn.AnchorPoint, recBtn.Position, recBtn.Size = "Records", Vector2.new(1, 0), UDim2.fromScale(1, 0), UDim2.fromOffset(104, SEARCH_H)
local recPage = new("ScrollingFrame", mid, { Name = "RecordsPage", Position = grid.Position, Size = grid.Size, BackgroundColor3 = C.deck,
	BackgroundTransparency = 0, ZIndex = 10, Visible = false, ScrollBarThickness = 4, ScrollBarImageColor3 = C.mute, CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollingDirection = Enum.ScrollingDirection.Y, BorderSizePixel = 0 })
new("UIPadding", recPage, { PaddingTop = UDim.new(0, 6), PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 12) })
new("UIListLayout", recPage, { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2) })
local recTotal = 0   -- fish caught ever (the log payload's Total)
local function recRow(order: number, label: string, value: string, col: Color3?, onClick: (() -> ())?)
	local row = new(onClick and "TextButton" or "Frame", recPage, { LayoutOrder = order, BackgroundColor3 = C.raised,
		BackgroundTransparency = onClick and 0 or 1, Size = UDim2.new(1, 0, 0, onClick and (PHONE and 40 or 30) or 26), ZIndex = 10 })
	if onClick then
		(row :: TextButton).Text = "";
		(row :: TextButton).Activated:Connect(onClick)
		new("UICorner", row, { CornerRadius = UDim.new(0, 5) })
	end
	UI.Label(row, label, 16, C.soft, UI.Font.Body, { Position = UDim2.fromOffset(9, 0), Size = UDim2.new(0.38, -9, 1, 0), ZIndex = 10 })
	UI.Label(row, value, 16, col or C.cream, UI.Font.Label, { Position = UDim2.new(0.38, 0, 0, 0), Size = UDim2.new(0.62, -9, 1, 0),
		TextXAlignment = RIGHT, TextTruncate = Enum.TextTruncate.AtEnd, ZIndex = 10 })
end
local function recHead(order: number, text: string)
	UI.Label(recPage, text, 18, C.cream, UI.Font.Title, { LayoutOrder = order, Size = UDim2.new(1, 0, 0, 34), ZIndex = 10,
		TextYAlignment = Enum.TextYAlignment.Center })
end
local function briefText(b: any): string
	return CatchOdds.Title(F.DisplayName(b.Sp), b.Sz, b.Va) .. ", " .. FishSizes.FormatKg(b.Kg)
end
local function showRecords()
	for _, ch in recPage:GetChildren() do
		if ch:IsA("GuiObject") then ch:Destroy() end
	end
	local R = records or { Muts = {}, Sizes = {}, Top = {}, Mutated = 0 }
	local o = 0
	local function nx() o += 1 return o end
	recRow(nx(), "Heaviest fish", R.Heavy and briefText(R.Heavy) or "None yet")
	recRow(nx(), "Rarest catch", R.Rare and (CatchOdds.Title(F.DisplayName(R.Rare.Sp), R.Rare.Sz, R.Rare.Va) .. ", " .. CatchOdds.Format(R.Rare.Od):lower()) or "None yet")
	local rm = R.RareMu and Mutations.Get(R.RareMu.Va)
	recRow(nx(), "Rarest mutation", rm and string.format("%s, %s", rm.Name, CatchOdds.Format(rm.N):lower()) or "None yet",
		rm and Mutations.Tiers[rm.Tier].Color or nil)
	local cells = 0
	for _, cs in dex do for key in cs do
		local id = key:match("^(.-)|")
		if id == "N" or (id and Mutations.ById[id]) then cells += 1 end
	end end
	recRow(nx(), "Fish caught", tostring(recTotal))
	recRow(nx(), "Mutated fish", tostring(R.Mutated or 0))
	recRow(nx(), "Index", string.format("%d/%d", cells, #species * IDX_TOTAL))
	local found = 0
	for id in R.Muts do if Mutations.ById[id] then found += 1 end end
	recHead(nx(), string.format("Mutations found  %d/%d", found, #Mutations.List))
	for _, mu in Mutations.List do
		local n = R.Muts[mu.Id]
		if n then recRow(nx(), mu.Name, "×" .. n, Mutations.Tiers[mu.Tier].Color) end
	end
	recHead(nx(), "Sizes")
	for _, c in FishSizes.Order do recRow(nx(), c, tostring(R.Sizes[c] or 0)) end
	if #R.Top > 0 then recHead(nx(), "Rarest catches") end
	for _, b in R.Top do
		recRow(nx(), CatchOdds.Format(b.Od):lower(), briefText(b), nil, function()
			selectFish(b.Sp)
			inspect(b.Sp, true, Rarity.Get(CFG.Species[b.Sp].Rarity), b.Va)
		end)
	end
end
local recOn = false
local function setRecords(on: boolean)
	recOn = on
	recPage.Visible = on
	recBtn:SetAttribute("Selected", on)
	if on then showRecords() end
end
recBtn.Activated:Connect(function() setRecords(not recOn) end)
local dexAt = 0
local function fetchDex()   -- on open, and after a catch while open (at most once a second)
	if os.clock() - dexAt < 1 then return end
	dexAt = os.clock()
	local fn = RS:FindFirstChild("GetFishDex")
	if not (fn and fn:IsA("RemoteFunction")) then return end
	local ok, data = pcall(function() return fn:InvokeServer() end)
	if not ok or typeof(data) ~= "table" then return end
	dex = typeof(data.Dex) == "table" and data.Dex or {}
	records = typeof(data.Records) == "table" and data.Records or nil
	if win.IsOpen() then
		if selected then fillIndex(selected :: string) end
		if recOn then showRecords() end
	end
end

-- ================================================================ open / close
local OTHERS = { { "TreasureMap", "TreasureMap" }, { "BoatMenu", "Shipwright" }, { "AdminPanel", "Harbourmaster" }, { "RodRack", "Rack" } }
local function setOpen(v: boolean)
	if v == win.IsOpen() then return end
	if v then   -- one big menu at a time: roll the others up
		UI.CloseOthers("FishLog")
		newFlip = 0
		refresh()
		task.spawn(fetchDex)
	else   -- U8: what was shown now counts as seen; the New tags come off
		local now = {}
		for name in log do now[name] = true end
		seenLog = now
		for name in flipped do
			local st = cards[name] and cards[name].face:FindFirstChild("Stamp")
			if st then st:Destroy() end
		end
		table.clear(flipped)
	end
	win.SetOpen(v)
end
new("BindableEvent", gui, { Name = "SetOpen" }).Event:Connect(setOpen)
tab.Activated:Connect(function() setOpen(not win.IsOpen()) end)
UIS.InputBegan:Connect(function(input, processed)
	if processed or UIS:GetFocusedTextBox() then return end
	if input.KeyCode == Enum.KeyCode.J then setOpen(not win.IsOpen()) end
end)
for _, o in OTHERS do   -- any of the other menus opening closes this one
	task.spawn(function()
		local other = playerGui:WaitForChild(o[1], 30)
		local f = other and other:WaitForChild(o[2], 30)
		if f and f:IsA("GuiObject") then
			f:GetPropertyChangedSignal("Visible"):Connect(function() if f.Visible then setOpen(false) end end)
		end
	end)
end

local function apply(data: any)
	if typeof(data) ~= "table" then return end
	log = typeof(data.Log) == "table" and data.Log or {}
	saving = data.Saving ~= false
	recTotal = typeof(data.Total) == "number" and data.Total or recTotal
	if win.IsOpen() then task.spawn(fetchDex) end
	if seenLog == nil then   -- U8: the log you joined with is already seen (zones complete then too)
		local now, got = {}, {}
		for name in log do
			now[name] = true
			if zoneOf[name] then got[zoneOf[name]] = (got[zoneOf[name]] or 0) + 1 end
		end
		seenLog = now
		for id, total in zoneTotal do seenDone[id] = (got[id] or 0) >= total end
	end
	if win.IsOpen() then refresh() end
end
logRemote.OnClientEvent:Connect(apply)
local function applyBeen(state: any)
	if typeof(state) ~= "table" or typeof(state.Found) ~= "table" then return end
	been = state.Found
	if win.IsOpen() then refresh() end
end
(RS:WaitForChild(Econ.Push) :: RemoteEvent).OnClientEvent:Connect(function(kind: string, data: any)
	if kind == "State" then applyBeen(data) end
end)
task.spawn(function()
	local ok, res, _, state = pcall(function() return (RS:WaitForChild(Econ.Remote) :: RemoteFunction):InvokeServer("State") end)
	if ok and res then applyBeen(state) end
end)
task.spawn(function()
	local ok, data = pcall(function() return logFn:InvokeServer() end)
	if ok then apply(data) end
end)

gui.Parent = playerGui
