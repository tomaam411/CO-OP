--!strict
-- Cooking/Board (2026-11-27, vault "Cooking System"): the look of the cooking GUI: a cozy wooden recipe board in a fishing
-- village (the user's brief "completely redesign the visual appearance of the existing Cooking GUI", reference: a
-- wooden station with parchment recipe cards pinned on, rope, a RECIPES sign with a chef's hat). A user-asked exception
-- to the dark house style, like the torn recipe sheet. Looks only: CookingClient builds the same buttons and wires the
-- same callbacks through these.
-- v2 (2026-12-02, the user's "premium" brief, visual only): walnut frame with brass corner brackets and inlay, cream card
-- stock with an inked double border, ribbon signs, a soft spotlight behind pictures, soft shadows; every
-- button rests a shade dim, brightens on hover, darkens when pressed, greys out when off; a picked tab slides out with a
-- brass inlay. Two faces: FredokaOne for names and buttons, Builder Sans Bold
-- for the small lines (it stays sharp at 12-14 px).
-- Textures: assets/ui/cooking_board_gen.py -> one atlas (every 9-sliced piece and icon) + one oak plank tile. RECTS =
-- the generator's printout (x, y, w, h, then the 9-slice middle's left, top, right, bottom; 0s = not sliced).
local TweenService = game:GetService("TweenService")
local TextService = game:GetService("TextService")

local M = {}

M.Atlas = "rbxassetid://89761406758507"    -- cooking_board_atlas.png v2 (decal 76456431387408; v1 image 94844700920154)
M.Planks = "rbxassetid://79265906632867"   -- cooking_planks.png (decal 96406542663919)
M.Font = Enum.Font.FredokaOne -- the chunky face: names, signs, buttons
M.Text = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.Bold)   -- the small lines
M.Ink = Color3.fromRGB(64, 40, 24)          -- writing on parchment
M.InkSoft = Color3.fromRGB(122, 92, 62)
M.Cream = Color3.fromRGB(250, 236, 206)     -- writing on wood
M.Gold = Color3.fromRGB(255, 204, 96)
M.GoldLight = Color3.fromRGB(255, 228, 156) -- writing on the picked (honey) tab
M.Green = Color3.fromRGB(70, 138, 52)
M.Red = Color3.fromRGB(176, 70, 52)
M.Have = Color3.fromRGB(56, 128, 46)        -- an ingredient in stock (ink on parchment)
M.Missing = Color3.fromRGB(184, 62, 44)     -- an ingredient the pantry is out of
-- the resting / hovered / pressed / off tints of a button or card image (hover = the image's own colours)
M.Rest = Color3.fromRGB(238, 230, 220)
M.Lit = Color3.new(1, 1, 1)
M.Down = Color3.fromRGB(206, 192, 176)
M.Off = Color3.fromRGB(150, 142, 134)
M.Dim = Color3.fromRGB(196, 182, 160)      -- a locked / empty card

local RECTS: { [string]: { number } } = {
	Frame = { 0, 0, 384, 256, 56, 56, 328, 200 },
	Tab = { 384, 0, 320, 112, 40, 36, 280, 76 },
	TabOn = { 704, 0, 320, 112, 40, 36, 280, 76 },
	Card = { 0, 256, 256, 320, 40, 44, 216, 280 },
	Slot = { 256, 256, 128, 128, 30, 30, 98, 98 },
	Glow = { 384, 256, 192, 192, 72, 72, 120, 120 },
	Pin = { 576, 256, 64, 64, 0, 0, 0, 0 },
	Check = { 640, 256, 96, 96, 0, 0, 0, 0 },
	Lock = { 736, 256, 96, 96, 0, 0, 0, 0 },
	Badge = { 832, 256, 96, 56, 28, 28, 68, 28 },
	Plaque = { 256, 448, 512, 128, 64, 40, 448, 88 },
	Rope = { 768, 448, 128, 128, 0, 0, 0, 0 },
	Button = { 0, 864, 320, 112, 44, 40, 276, 72 },
	Sheet = { 320, 864, 384, 160, 48, 48, 336, 112 },
	Spot = { 640, 352, 96, 96, 0, 0, 0, 0 },
	Shadow = { 736, 352, 96, 96, 40, 40, 56, 56 },
}
local ICONS = { "Fish", "Book", "Knife", "Pan", "Plate", "Whisk", "Shaker", "Carrot", "Lemon", "Leaf",
	"Hat", "Star", "Clock", "Crate", "Coins", "Door", "Pot", "Spoon", "Bowl", "Bell" }
for i, name in ICONS do
	RECTS["I_" .. name] = { (i - 1) % 10 * 96, 672 + (i - 1) // 10 * 96, 96, 96, 0, 0, 0, 0 }
end
M.Rects = RECTS

local function new(class: string, parent: Instance?, props: { [string]: any }?): any
	local o = Instance.new(class)
	for k, v in props or {} do (o :: any)[k] = v end
	o.Parent = parent
	return o
end
M.New = new

-- one atlas piece on an image object: its rect, and 9-sliced at `scale` (the corners' size in GUI pixels per atlas pixel)
local function apply(img: ImageLabel | ImageButton, name: string, scale: number?)
	local r = RECTS[name]
	img.Image = M.Atlas
	img.ImageRectOffset = Vector2.new(r[1], r[2])
	img.ImageRectSize = Vector2.new(r[3], r[4])
	img.BackgroundTransparency = 1
	if r[5] + r[6] + r[7] + r[8] > 0 then
		img.ScaleType = Enum.ScaleType.Slice
		img.SliceCenter = Rect.new(r[5], r[6], r[7], r[8])
		img.SliceScale = scale or 0.5
	else
		img.ScaleType = Enum.ScaleType.Fit
	end
end
M.Apply = apply

function M.Image(parent: Instance, name: string, props: { [string]: any }?, scale: number?): ImageLabel
	local img = new("ImageLabel", parent, { BorderSizePixel = 0 })
	apply(img, name, scale)
	for k, v in props or {} do (img :: any)[k] = v end
	return img
end

function M.Icon(parent: Instance, name: string, size: number, props: { [string]: any }?): ImageLabel
	local p = { Size = UDim2.fromOffset(size, size), Name = "Icon" }
	for k, v in props or {} do p[k] = v end
	return M.Image(parent, "I_" .. name, p)
end

-- text in the board's face; on wood it gets a soft dark outline so it reads on the grain
function M.Label(parent: Instance, text: string, size: number, color: Color3?, props: { [string]: any }?): TextLabel
	local l = new("TextLabel", parent, { BackgroundTransparency = 1, Font = M.Font, Text = text, TextSize = size,
		TextColor3 = color or M.Ink, TextXAlignment = Enum.TextXAlignment.Left, Size = UDim2.new(1, 0, 0, size + 4) })
	for k, v in props or {} do (l :: any)[k] = v end
	return l
end

function M.OnWood(l: TextLabel): TextLabel
	l.TextStrokeColor3, l.TextStrokeTransparency = Color3.fromRGB(34, 20, 10), 0.35
	return l
end

-- ---------------------------------------------------------------- motion
local QUICK = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local SNAP = TweenInfo.new(0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

-- hover lifts it a little and brings its image up from the resting shade; a press sinks it and darkens it; a button that
-- is off (M.SetEnabled) keeps the grey and doesn't move. The button keeps its own Activated / InputBegan wiring
function M.Hover(b: GuiButton, lift: number?)
	local s = b:FindFirstChildOfClass("UIScale") or new("UIScale", b)
	local up = 1 + (lift or 0.04)
	local img = b:IsA("ImageButton") and b :: ImageButton or nil
	local rest = img and img.ImageColor3 or M.Rest   -- (its shade when hover was attached: a picked card rests brighter)
	local over = false
	local function tint(c: Color3, info: TweenInfo)
		if img and not b:GetAttribute("Off") then TweenService:Create(img, info, { ImageColor3 = c }):Play() end
	end
	b.MouseEnter:Connect(function()
		over = true
		if b:GetAttribute("Off") then return end
		TweenService:Create(s, QUICK, { Scale = up }):Play()
		tint(M.Lit, QUICK)
	end)
	b.MouseLeave:Connect(function()
		over = false
		TweenService:Create(s, QUICK, { Scale = 1 }):Play()
		tint(rest, QUICK)
	end)
	b.MouseButton1Down:Connect(function()
		if b:GetAttribute("Off") then return end
		TweenService:Create(s, SNAP, { Scale = up - 0.06 }):Play()
		tint(M.Down, SNAP)
	end)
	b.MouseButton1Up:Connect(function()
		if b:GetAttribute("Off") then return end
		TweenService:Create(s, QUICK, { Scale = over and up or 1 }):Play()
		tint(over and M.Lit or rest, QUICK)
	end)
end

-- a button that can't do its thing right now (not enough coins, waiting on the server): greyed, its words faded, no
-- hover. It still fires: the server's answer says why
function M.SetEnabled(b: ImageButton, on: boolean)
	if (b:GetAttribute("Off") == true) == not on then return end
	b:SetAttribute("Off", not on or nil)
	b.ImageColor3 = on and M.Rest or M.Off
	for _, d in b:GetDescendants() do
		if d:IsA("TextLabel") then d.TextTransparency = on and 0 or 0.35
		elseif d:IsA("ImageLabel") and d.Name == "Icon" then d.ImageTransparency = on and 0 or 0.45 end
	end
end

-- a "just picked" pop: from a touch smaller up to full size with a little overshoot
function M.Pop(obj: GuiObject)
	local s = obj:FindFirstChildOfClass("UIScale") or new("UIScale", obj)
	s.Scale = 0.92
	TweenService:Create(s, TweenInfo.new(0.32, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
end

-- ---------------------------------------------------------------- pieces
-- a soft shadow under something floating over the 3D view (`grow` px past its edge, `drop` px down)
function M.Shadow(parent: Instance, grow: number, drop: number, props: { [string]: any }?): ImageLabel
	local sh = M.Image(parent, "Shadow", { Name = "Shadow", Position = UDim2.fromOffset(-grow, -grow + drop), Size = UDim2.new(1, grow * 2, 1, grow * 2),
		ImageTransparency = 0.35, ZIndex = 0 }, 1)
	for k, v in props or {} do (sh :: any)[k] = v end
	return sh
end

-- the board: oak planks tiled behind a walnut frame with brass corners. Returns the board and its inside (content) frame
function M.Board(parent: Instance, name: string, pos: UDim2, size: UDim2): (Frame, Frame)
	local f = new("Frame", parent, { Name = name, BackgroundTransparency = 1, Position = pos, Size = size })
	M.Shadow(f, 22, 6, { ImageTransparency = 0.3 })
	new("ImageLabel", f, { Name = "Planks", BackgroundTransparency = 1, Image = M.Planks, ScaleType = Enum.ScaleType.Tile,
		TileSize = UDim2.fromOffset(200, 200), Position = UDim2.fromOffset(8, 8), Size = UDim2.new(1, -16, 1, -16), ImageColor3 = Color3.fromRGB(214, 198, 182) })
	-- warm light falling from the top, darker toward the bottom
	local shadeF = new("Frame", f, { Name = "Light", BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0, BorderSizePixel = 0,
		Position = UDim2.fromOffset(8, 8), Size = UDim2.new(1, -16, 1, -16) })
	new("UIGradient", shadeF, { Rotation = 90, Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.9), NumberSequenceKeypoint.new(0.55, 0.86),
		NumberSequenceKeypoint.new(1, 0.58) }), Color = ColorSequence.new(Color3.fromRGB(255, 196, 120), Color3.fromRGB(16, 8, 3)) })
	M.Image(f, "Frame", { Name = "Edge", Size = UDim2.fromScale(1, 1), ZIndex = 2 }, 0.42)
	local inside = new("Frame", f, { Name = "Inside", BackgroundTransparency = 1, Position = UDim2.fromOffset(28, 26), Size = UDim2.new(1, -56, 1, -50), ZIndex = 3 })
	return f, inside
end

-- the title sign on top of a board: a cream ribbon banner, an icon on its left (the chef's hat), bold ink lettering
function M.Plaque(parent: Instance, text: string, icon: string?, props: { [string]: any }?): (ImageLabel, TextLabel)
	local p = M.Image(parent, "Plaque", { Name = "Plaque", Size = UDim2.fromOffset(240, 50), ZIndex = 6 }, 0.42)
	for k, v in props or {} do (p :: any)[k] = v end
	local l = M.Label(p, text, 26, M.Ink, { Position = UDim2.fromOffset(icon and 56 or 22, 0), Size = UDim2.new(1, icon and -72 or -44, 1, -5),
		TextXAlignment = Enum.TextXAlignment.Center, ZIndex = 7, TextScaled = true })
	new("UITextSizeConstraint", l, { MaxTextSize = 26 })
	if icon then M.Icon(p, icon, 58, { Position = UDim2.fromOffset(-6, -12), ZIndex = 8 }) end
	return p, l
end

-- a brass pin pressed into the top of a card / sheet
function M.Pin(parent: Instance, x: UDim, y: number?, z: number?): ImageLabel
	return M.Image(parent, "Pin", { Name = "Pin", AnchorPoint = Vector2.new(0.5, 0.5), Size = UDim2.fromOffset(20, 20),
		Position = UDim2.new(x.Scale, x.Offset, 0, y or 6), ZIndex = z or 5 })
end

-- a soft round light behind a card's picture (tinted: warm for food and tools, the rarity's colour for a fish)
function M.Spot(parent: Instance, color: Color3, transparency: number, props: { [string]: any }?): ImageLabel
	local s = M.Image(parent, "Spot", { Name = "Spot", AnchorPoint = Vector2.new(0.5, 0.5), ImageColor3 = color, ImageTransparency = transparency,
		ScaleType = Enum.ScaleType.Stretch, ZIndex = 1 })
	for k, v in props or {} do (s :: any)[k] = v end
	return s
end

-- a fish's rarity: the tier's name in its colour, inked a shade darker so a yellow or a pale tier still reads on cream
function M.Rarity(parent: Instance, color: Color3, name: string, size: number, props: { [string]: any }?, left: boolean?): Frame
	local row = new("Frame", parent, { Name = "Rarity", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, size + 2), ZIndex = 3 })
	for k, v in props or {} do (row :: any)[k] = v end
	new("UIListLayout", row, { FillDirection = Enum.FillDirection.Horizontal, VerticalAlignment = Enum.VerticalAlignment.Center,
		HorizontalAlignment = left and Enum.HorizontalAlignment.Left or Enum.HorizontalAlignment.Center, Padding = UDim.new(0, 3),
		SortOrder = Enum.SortOrder.LayoutOrder })
	local h, s, v = color:ToHSV()
	M.Label(row, name, size, Color3.fromHSV(h, math.min(1, s * 1.1), v * 0.62), { Name = "Tier", FontFace = M.Text, LayoutOrder = 2,
		Size = UDim2.new(0, 0, 1, 0), AutomaticSize = Enum.AutomaticSize.X, ZIndex = 3 })
	return row
end

-- a little marker dot in a tab's corner: an ingredient the picked recipe needs is in that tab (gold), or one it needs is
-- out (red)
function M.Pip(parent: GuiObject, bad: boolean)
	local d = new("Frame", parent, { Name = "Pip", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(1, -9, 0, 10), Size = UDim2.fromOffset(13, 13),
		BackgroundColor3 = bad and Color3.fromRGB(226, 84, 60) or Color3.fromRGB(255, 206, 84), BorderSizePixel = 0, ZIndex = 6 })
	new("UICorner", d, { CornerRadius = UDim.new(1, 0) })
	new("UIStroke", d, { Color = Color3.fromRGB(40, 22, 10), Thickness = 2 })
end

-- a wooden tab: icon + label on a plank; `on` = the picked one (honey plank, brass rim, a brass inlay down its left edge,
-- a breathing glow, nudged out, lettering in light gold)
function M.Tab(parent: Instance, text: string, icon: string?, on: boolean): ImageButton
	local b = new("ImageButton", parent, { Name = "Tab", AutoButtonColor = false, BackgroundTransparency = 1 })
	apply(b, on and "TabOn" or "Tab", 0.36)
	b.ImageColor3 = M.Rest
	if on then   -- (the glow's bright ring sits 36 px in from its edge at this scale: pushed out that far, it hugs the plank)
		local glow = M.Image(b, "Glow", { Name = "Glow", Position = UDim2.fromOffset(-32, -32), Size = UDim2.new(1, 64, 1, 60), ZIndex = 0,
			ImageTransparency = 0.25 }, 0.5)
		TweenService:Create(glow, TweenInfo.new(1.4, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), { ImageTransparency = 0.6 }):Play()
		local inlay = new("Frame", b, { Name = "Inlay", AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 7, 0.5, -2), Size = UDim2.new(0, 4, 0.56, 0),
			BackgroundColor3 = M.Gold, BorderSizePixel = 0, ZIndex = 3 })
		new("UICorner", inlay, { CornerRadius = UDim.new(1, 0) })
	end
	local pad = icon and 42 or 10
	if icon then M.Icon(b, icon, 30, { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 14, 0.5, -2), ZIndex = 3 }) end
	local l = M.OnWood(M.Label(b, text, 17, on and M.GoldLight or M.Cream, { Position = UDim2.fromOffset(pad + 4, 0), Size = UDim2.new(1, -pad - 16, 1, -4),
		TextXAlignment = icon and Enum.TextXAlignment.Left or Enum.TextXAlignment.Center, TextScaled = true, ZIndex = 3, Name = "Text" }))
	new("UITextSizeConstraint", l, { MaxTextSize = 18, MinTextSize = 6 })   -- (a phone draws the board at ~55 %: a long word shrinks instead of breaking)
	M.Hover(b, 0.03)
	return b
end

-- a tab that has just been picked: its glow fades up, the brass inlay draws down its edge, it pops (once: the caller
-- calls this only when the pick changed, not on every redraw)
function M.TabEnter(b: ImageButton)
	-- lihfolk-ignore: findfirstchild-chain (`::` casts of optionals, both nil-checked below)
	local glow, inlay = b:FindFirstChild("Glow") :: ImageLabel?, b:FindFirstChild("Inlay") :: Frame?
	if glow then
		local to = glow.ImageTransparency
		glow.ImageTransparency = 1
		TweenService:Create(glow, TweenInfo.new(0.3, Enum.EasingStyle.Quad), { ImageTransparency = to }):Play()
	end
	if inlay then
		local to = inlay.Size
		inlay.Size = UDim2.new(to.X, UDim.new(0, 0))
		TweenService:Create(inlay, TweenInfo.new(0.32, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Size = to }):Play()
	end
	M.Pop(b)
end

-- the brass-framed honey plank (the main action, BUY ...)
function M.Button(parent: Instance, text: string, icon: string?, textSize: number?): ImageButton
	local b = new("ImageButton", parent, { Name = "Button", AutoButtonColor = false, BackgroundTransparency = 1 })
	apply(b, "Button", 0.4)
	b.ImageColor3 = M.Rest
	local pad = icon and 36 or 8
	if icon then M.Icon(b, icon, 28, { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 14, 0.5, -2), ZIndex = 3 }) end
	local l = M.OnWood(M.Label(b, text, textSize or 18, M.Cream, { Name = "Text", Position = UDim2.fromOffset(pad + 6, 0), Size = UDim2.new(1, -pad - 14, 1, -4),
		TextXAlignment = Enum.TextXAlignment.Center, TextScaled = true, ZIndex = 3 }))
	new("UITextSizeConstraint", l, { MaxTextSize = textSize or 18, MinTextSize = 9 })
	M.Hover(b, 0.04)
	return b
end

-- the selected card: a soft gold halo round it that breathes, and the green seal on its top right corner
function M.Selected(card: GuiObject)
	local glow = M.Image(card, "Glow", { Name = "Glow", Position = UDim2.fromOffset(-38, -38), Size = UDim2.new(1, 76, 1, 76), ZIndex = 0,
		ImageColor3 = M.Gold }, 0.6)   -- (its ring sits ~43 px in: pushed out 38 it traces the paper's edge)
	TweenService:Create(glow, TweenInfo.new(1.4, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), { ImageTransparency = 0.45 }):Play()
	M.Image(card, "Check", { Name = "Check", AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 4, 0, -4), Size = UDim2.fromOffset(32, 32), ZIndex = 7 })
end

-- a dark pill with light figures (quantities, levels, times), as wide as its words; `icon` = a small one before them,
-- `size` = its figures' size (15; the small ingredient slots 13)
function M.Badge(parent: Instance, text: string, props: { [string]: any }?, icon: string?, color: Color3?, size: number?): ImageLabel
	size = size or 15
	local tw = TextService:GetTextSize(text, size :: number, M.Font, Vector2.new(400, 40)).X
	local iw = icon and 18 or 0
	local b = M.Image(parent, "Badge", { Name = "Badge", Size = UDim2.fromOffset(math.max(36, tw + iw + 18), (size :: number) + 9), ZIndex = 6 }, 0.4)
	for k, v in props or {} do (b :: any)[k] = v end
	if icon then M.Icon(b, icon, 16, { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 8, 0.5, -1), ZIndex = 7 }) end
	local l = M.Label(b, text, size, color or M.Cream, { Size = UDim2.new(1, -8 - iw, 1, -3), Position = UDim2.fromOffset(4 + iw, 0),
		TextXAlignment = Enum.TextXAlignment.Center, ZIndex = 7, Name = "Text", TextScaled = true })
	new("UITextSizeConstraint", l, { MaxTextSize = size })
	return b
end

return M
