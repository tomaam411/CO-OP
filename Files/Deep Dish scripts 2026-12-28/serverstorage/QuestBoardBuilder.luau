--!strict
-- QuestBoardBuilder: one physical quest board (vault "Quest Boards"), low poly and flat colour like the rest of the
-- map (SmoothPlastic, no Neon). QuestServer builds every board at server start from QuestConfig, so island and market
-- rebuilds can never wipe or duplicate one.
--   Build(board, cf, quests) -> Model     cf = ground point under the board's middle, notices facing cf.LookVector
-- The board: two posts on stone or stake feet, four backing planks, a top beam with the name plaque, a pitched shingle
-- roof (snow on Frostholm, a cap on Sporehold), rope lashings, a hanging lantern, a shelf with odds and ends.
-- Each notice: a paper Part tagged "QuestPaper" (attributes Quest, Board) with a ClickDetector, one or two pins, a curled
-- bottom edge on the bigger ones, and a SurfaceGui drawn in its own layout (Bounty / Letter / Order / List). Its "Stamp"
-- frame is empty: each client stamps its own copy (taken, done, filled, level) from that player's quest state.
local CollectionService = game:GetService("CollectionService")
local RS = game:GetService("ReplicatedStorage")
local Q = require(RS:WaitForChild("QuestConfig")) :: any
local F = require(RS:WaitForChild("FishingConfig")) :: any

local M = {}

local rgb = Color3.fromRGB
local THEMES = {
	Harbour = { Post = rgb(86, 62, 42), Plank = rgb(128, 96, 64), Roof = rgb(70, 52, 38), Trim = rgb(150, 116, 74), Foot = "Stake" },
	Stone = { Post = rgb(78, 66, 54), Plank = rgb(118, 100, 80), Roof = rgb(84, 88, 92), Trim = rgb(140, 120, 92), Foot = "Stone" },
	Forest = { Post = rgb(70, 54, 38), Plank = rgb(104, 84, 58), Roof = rgb(72, 92, 54), Trim = rgb(124, 104, 70), Foot = "Stake" },
	Palm = { Post = rgb(150, 124, 90), Plank = rgb(176, 150, 112), Roof = rgb(196, 170, 104), Trim = rgb(160, 132, 92), Foot = "Stake" },
	Frost = { Post = rgb(74, 62, 54), Plank = rgb(112, 98, 84), Roof = rgb(66, 70, 78), Trim = rgb(132, 118, 100), Foot = "Stone", Snow = true },
	Spore = { Post = rgb(62, 54, 50), Plank = rgb(92, 80, 72), Roof = rgb(122, 74, 96), Trim = rgb(110, 96, 84), Foot = "Stone", Cap = true },
}
M.Themes = THEMES   -- the rod stalls (RodStallBuilder) wear the same island woods
local INK = rgb(30, 25, 20)
local PAPER = { Bounty = rgb(228, 206, 150), Letter = rgb(240, 232, 212), Order = rgb(214, 193, 152), List = rgb(233, 231, 224) }   -- (as QuestBoard.STYLE)
local WAX = rgb(150, 40, 34)
local SERIF = "rbxasset://fonts/families/Merriweather.json"
local TITLE, PRINT, LABEL = Font.new(SERIF, Enum.FontWeight.Bold), Font.new(SERIF), Font.fromEnum(Enum.Font.SourceSansSemibold)
local PINS = { rgb(168, 56, 46), rgb(176, 138, 78), rgb(43, 35, 28), rgb(62, 92, 120) }
local ROPE = rgb(176, 150, 104)

-- notice slots on the backing: x, y (from the ground), width, height, tilt (degrees)
local SLOTS = {
	{ -3.3, 7.45, 2.2, 2.8, -4 }, { -0.15, 7.6, 2.0, 2.5, 3 }, { 3.05, 7.25, 2.3, 2.9, -2 },
	{ -2.35, 4.95, 2.1, 2.4, 5 }, { 0.85, 4.9, 1.9, 2.3, -6 }, { 3.55, 4.85, 1.8, 2.2, 2 },
}

local function part(parent: Instance, cf: CFrame, size: Vector3, color: Color3, props: { [string]: any }?): BasePart
	local shape = props and props.Shape
	local p = Instance.new("Part")
	if shape then p.Shape = shape end
	p.Anchored, p.CanCollide, p.CastShadow, p.CanTouch = true, false, true, false
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
	p.Size, p.CFrame, p.Color = size, cf, color
	for k, v in props or {} do
		if k ~= "Shape" then (p :: any)[k] = v end
	end
	p.Parent = parent
	return p
end

local function shade(c: Color3, k: number): Color3
	return Color3.new(math.clamp(c.R * k, 0, 1), math.clamp(c.G * k, 0, 1), math.clamp(c.B * k, 0, 1))
end

local function hash(s: string): number
	local h = 7
	for i = 1, #s do h = (h * 31 + string.byte(s, i)) % 2147483647 end
	return h
end

-- ================================================================ the paper's face
local function ui(class: string, parent: Instance, props: { [string]: any }): any
	local o = Instance.new(class)
	for k, v in props do (o :: any)[k] = v end
	o.Parent = parent
	return o
end
local function text(parent: Instance, s: string, y: number, h: number, size: number, font: Font, props: { [string]: any }?): TextLabel
	local l = ui("TextLabel", parent, { BackgroundTransparency = 1, Text = s, TextSize = size, FontFace = font, TextColor3 = INK,
		Position = UDim2.new(0, 16, 0, y), Size = UDim2.new(1, -32, 0, h), TextWrapped = true })
	for k, v in props or {} do (l :: any)[k] = v end
	return l
end

local function face(paper: BasePart, q: any, rnd: Random)
	local ppS = 100
	local w, h = math.floor(paper.Size.X * ppS), math.floor(paper.Size.Y * ppS)
	local g = ui("SurfaceGui", paper, { Name = "Notice", Face = Enum.NormalId.Front, SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud,
		PixelsPerStud = ppS, LightInfluence = 1, MaxDistance = 90, ClipsDescendants = true })
	local look = q.Look
	local pay = string.format("%d coins", q.Reward.Coins or 0)   -- (a rod trial pays none; those are Letters)
	local jobs = {}
	for i, goal in q.Goals do
		jobs[i] = look == "Order" and goal.Kind == "Deliver" and string.format("%d %s", goal.N, F.DisplayName(goal.Sp)) or Q.GoalText(goal, q)
	end
	-- titles start at 34: under the pins
	local top = { TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top }
	if look == "Bounty" then
		local box = ui("Frame", g, { BackgroundTransparency = 1, Position = UDim2.fromOffset(9, 9), Size = UDim2.new(1, -18, 1, -18) })
		ui("UIStroke", box, { Color = INK, Thickness = 3 })
		text(g, q.Title, 34, 52, 22, TITLE)
		local sp
		for _, goal in q.Goals do sp = sp or goal.Sp end
		if sp then   -- the client draws the fish's own model here (QuestBoard)
			ui("Frame", g, { Name = "Fish", BackgroundTransparency = 1, Position = UDim2.fromOffset(16, 88), Size = UDim2.fromOffset(w - 32, h - 148) }):SetAttribute("Species", sp)
		else
			text(g, jobs[1], 88, h - 148, 20, LABEL)
		end
		text(g, pay, h - 54, 30, 23, TITLE)
	elseif look == "Letter" then
		text(g, q.Title, 34, 48, 20, TITLE, top)
		text(g, q.Text, 88, h - 132, 15, PRINT, top).TextTruncate = Enum.TextTruncate.AtEnd
		text(g, q.From, h - 40, 28, 16, LABEL, { TextXAlignment = Enum.TextXAlignment.Right })
	elseif look == "Order" then
		text(g, q.Title, 34, 48, 20, TITLE)
		text(g, table.concat(jobs, "\n"), 86, h - 134, 18, LABEL)
		text(g, pay, h - 44, 28, 21, TITLE)
	else   -- List: a page torn from a notebook, its holes punched
		for _, y in { 0.2, 0.5, 0.8 } do
			ui("UICorner", ui("Frame", g, { BackgroundColor3 = rgb(44, 40, 34), BackgroundTransparency = 0.25, BorderSizePixel = 0,
				AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0, 14, y, 0), Size = UDim2.fromOffset(10, 10) }), { CornerRadius = UDim.new(0.5, 0) })
		end
		text(g, q.Title, 0, 0, 20, TITLE, { Size = UDim2.new(1, -42, 0, 48), Position = UDim2.fromOffset(28, 34),
			TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top })
		text(g, table.concat(jobs, "\n"), 0, 0, 18, LABEL, { Size = UDim2.new(1, -42, 1, -132), Position = UDim2.fromOffset(28, 88),
			TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top })
		text(g, pay, h - 42, 28, 20, TITLE, { TextXAlignment = Enum.TextXAlignment.Right })
	end
	-- the client's stamp for this player's state (empty here)
	local stamp = ui("Frame", g, { Name = "Stamp", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.56), Size = UDim2.fromOffset(math.floor(w * 0.8), 48), Rotation = rnd:NextNumber(-16, -8), Visible = false, ZIndex = 6 })
	ui("UIStroke", stamp, { Name = "Ring", Color = WAX, Thickness = 3, ApplyStrokeMode = Enum.ApplyStrokeMode.Border })
	ui("TextLabel", stamp, { Name = "Word", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Text = "", FontFace = TITLE,
		TextSize = 28, TextColor3 = WAX, ZIndex = 6 })
	ui("Frame", g, { Name = "Dim", BackgroundColor3 = rgb(20, 16, 12), BackgroundTransparency = 1, BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1), ZIndex = 5 })
end

-- ================================================================ the board
function M.Build(board: any, cf: CFrame, quests: { any }): Model
	local t = THEMES[board.Theme] or THEMES.Harbour
	local rnd = Random.new(hash(board.Id))
	local m = Instance.new("Model")
	m.Name = board.Id
	m:SetAttribute("QuestBoard", board.Id)
	local function at(x: number, y: number, z: number): CFrame return cf * CFrame.new(x, y, z) end

	-- posts (sunk 1.5 into the ground for uneven footing) and their feet
	for _, sx in { -5.3, 5.3 } do
		part(m, at(sx, 4.75, 0.2) * CFrame.Angles(0, 0, math.rad(rnd:NextNumber(-0.8, 0.8))), Vector3.new(0.9, 12.5, 0.9), t.Post,
			{ Name = "Post", CanCollide = true })
		if t.Foot == "Stone" then
			part(m, at(sx, 0.2, 0.2) * CFrame.Angles(0, math.rad(rnd:NextNumber(-12, 12)), 0), Vector3.new(1.9, 1.1, 1.9), rgb(96, 94, 90), { Name = "Foot" })
		else
			part(m, at(sx, 0.35, 0.2) * CFrame.Angles(0, math.rad(45), 0), Vector3.new(1.25, 0.7, 1.25), shade(t.Post, 0.85), { Name = "Foot" })
		end
	end
	-- backing planks, each a little different
	for i = 0, 3 do
		local y = 3.95 + i * 1.33
		part(m, at(0, y, -0.15) * CFrame.Angles(0, 0, math.rad(rnd:NextNumber(-0.5, 0.5))), Vector3.new(10.4 + rnd:NextNumber(-0.2, 0.3), 1.28, 0.3),
			shade(t.Plank, rnd:NextNumber(0.88, 1.06)), { Name = "Plank", CanCollide = true })
	end
	part(m, at(0, 3.2, -0.25), Vector3.new(10.8, 0.25, 0.95), shade(t.Plank, 0.8), { Name = "Shelf", CanCollide = true })
	part(m, at(0, 6, 0.32) * CFrame.Angles(0, 0, math.rad(34)), Vector3.new(11.6, 0.5, 0.25), shade(t.Post, 0.95), { Name = "Brace" })   -- behind
	-- top beam, roof, plaque
	part(m, at(0, 9.35, 0.2), Vector3.new(12.6, 0.7, 1.1), t.Post, { Name = "Beam", CanCollide = true })
	for _, side in { -1, 1 } do
		local slab = part(m, at(0, 10.55, 0.2 + side * 0.95) * CFrame.Angles(math.rad(side * 27), 0, 0), Vector3.new(13.2, 0.28, 2.3), t.Roof, { Name = "Roof", CanCollide = true })   -- solid since 2026-12-12
		for k = -2, 2 do   -- shingle steps
			part(m, slab.CFrame * CFrame.new(k * 2.6 + rnd:NextNumber(-0.2, 0.2), 0.16, side * 0.45), Vector3.new(2.45, 0.08, 1.2), shade(t.Roof, rnd:NextNumber(0.86, 1.1)), { Name = "Shingle" })
		end
		if t.Snow then
			part(m, slab.CFrame * CFrame.new(0, 0.2, 0), Vector3.new(13.4, 0.16, 2.1), rgb(238, 242, 246), { Name = "Snow" })
		end
	end
	part(m, at(0, 11.08, 0.2), Vector3.new(13.4, 0.32, 0.4), shade(t.Roof, 0.8), { Name = "Ridge" })
	if t.Cap then   -- a spore cap growing off the roof's corner
		part(m, at(-6.2, 11.5, 0.6), Vector3.new(2.2, 0.9, 2.2), rgb(196, 112, 132), { Name = "Cap", Shape = Enum.PartType.Ball })
		part(m, at(-6.2, 10.7, 0.6), Vector3.new(0.45, 1.2, 0.45), rgb(222, 214, 196), { Name = "Stem" })
	end
	local plaque = part(m, at(0, 9.35, -0.47), Vector3.new(5.6, 0.95, 0.18), t.Trim, { Name = "Plaque" })
	local pg = ui("SurfaceGui", plaque, { Face = Enum.NormalId.Front, SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud, PixelsPerStud = 60,
		LightInfluence = 1, MaxDistance = 160 })
	local name = ui("TextLabel", pg, { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Text = board.Name, FontFace = TITLE,
		TextScaled = true, TextColor3 = INK })
	ui("UIPadding", name, { PaddingTop = UDim.new(0.14, 0), PaddingBottom = UDim.new(0.12, 0) })
	-- rope lashings where the beam meets the posts
	for _, sx in { -5.3, 5.3 } do
		for k = 0, 2 do
			part(m, at(sx, 8.75 + k * 0.22, 0.2) * CFrame.Angles(0, 0, math.rad(90)), Vector3.new(0.14, 1.05, 1.05), ROPE,
				{ Name = "Lash", Shape = Enum.PartType.Cylinder })
		end
	end
	-- a lantern on the beam's end
	local hook = at(6.15, 9.0, -0.15)
	part(m, hook * CFrame.new(0, 0.1, 0), Vector3.new(0.12, 0.7, 0.12), INK, { Name = "LanternHook" })
	local cage = part(m, hook * CFrame.new(0, -0.65, 0), Vector3.new(0.7, 0.9, 0.7), rgb(60, 50, 40), { Name = "Lantern", Transparency = 0.15 })
	part(m, hook * CFrame.new(0, -0.65, 0), Vector3.new(0.45, 0.6, 0.45), rgb(255, 214, 140), { Name = "LanternGlow" })
	part(m, hook * CFrame.new(0, -0.05, 0), Vector3.new(0.85, 0.16, 0.85), rgb(60, 50, 40), { Name = "LanternCap" })
	local light = Instance.new("PointLight")
	light.Color, light.Range, light.Brightness, light.Shadows = rgb(255, 200, 130), 14, 0.9, false
	light.Parent = cage
	-- odds and ends on the shelf: an ink pot, a pin tin, a rolled spare notice
	part(m, at(-3.9, 3.55, -0.3), Vector3.new(0.45, 0.45, 0.45), INK, { Name = "InkPot", Shape = Enum.PartType.Cylinder, CFrame = at(-3.9, 3.55, -0.3) * CFrame.Angles(0, 0, math.rad(90)) })
	part(m, at(-3.3, 3.42, -0.35), Vector3.new(0.5, 0.2, 0.4), rgb(140, 120, 90), { Name = "PinTin" })
	part(m, at(2.6, 3.5, -0.35) * CFrame.Angles(0, math.rad(8), math.rad(90)), Vector3.new(1.5, 0.32, 0.32), PAPER.Letter,
		{ Name = "Scroll", Shape = Enum.PartType.Cylinder })

	-- the notices
	for i, q in quests do
		local s = SLOTS[i]
		if not s then break end
		local w, h, tilt = s[3], s[4], s[5] + rnd:NextNumber(-1.5, 1.5)
		local z = -0.33 - 0.012 * i   -- each paper a hair in front of the last: overlaps never flicker
		local pcf = at(s[1] + rnd:NextNumber(-0.12, 0.12), s[2] + rnd:NextNumber(-0.08, 0.08), z) * CFrame.Angles(0, 0, math.rad(tilt))
		local paper = part(m, pcf, Vector3.new(w, h, 0.04), shade(PAPER[q.Look] or PAPER.Letter, rnd:NextNumber(0.95, 1.03)),
			{ Name = "Paper_" .. q.Id, CastShadow = false })
		paper:SetAttribute("Quest", q.Id)
		paper:SetAttribute("Board", board.Id)
		face(paper, q, rnd)
		if h >= 2.4 then   -- the bottom edge curls off the wood
			part(m, pcf * CFrame.new(0, -h / 2 - 0.12, -0.03) * CFrame.Angles(math.rad(-28), 0, 0), Vector3.new(w * 0.96, 0.26, 0.04),
				shade(paper.Color, 0.9), { Name = "Curl", CastShadow = false })
		end
		local pins = (i % 2 == 0) and { { -w * 0.38, h * 0.43 }, { w * 0.38, h * 0.43 } } or { { 0, h * 0.42 } }
		for _, pp in pins do
			local pin = part(m, pcf * CFrame.new(pp[1], pp[2], -0.09), Vector3.new(0.2, 0.2, 0.2), PINS[rnd:NextInteger(1, #PINS)],
				{ Name = "Pin", Shape = Enum.PartType.Ball })
			pin.CastShadow = false
		end
		local cd = Instance.new("ClickDetector")
		cd.MaxActivationDistance = Q.Range
		cd.Parent = paper
		CollectionService:AddTag(paper, "QuestPaper")
	end

	-- (no "Read notices" E prompt: the user had it removed, 2026-11-24; papers are clicked or tapped)

	-- built at full size, then scaled about the ground point (ScaleTo also scales the SurfaceGuis' PixelsPerStud, so the
	-- papers' faces keep their layout)
	local k = Q.BoardScale or 1
	if k ~= 1 then
		m.WorldPivot = cf
		m:ScaleTo(k)
	end
	m.PrimaryPart = plaque
	return m
end

return M
