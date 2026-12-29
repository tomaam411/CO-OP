-- UITheme: the one shared GUI look (2026-12-28). A dark walnut harbour board: flat brown panels, one cream sign for the
-- title, lantern yellow only on what you can press or spend, sentence case. Oak trim: 2 px round a
-- window, a thin line round cards and buttons (2026-12-29, the user: "way too plain"). No gradients, no metallic
-- strokes, no all-caps labels.
--   Color / Font / Bold             tokens (Font.Title draws in Merriweather Bold)
--   Window                          a menu: cream title sign, Body, Close
--   DarkButton / Button             a painted block with a darker lower lip that goes down when pressed (dark menus / paper)
--   DarkInput, DarkList, DarkRow, SelectRow, StatBar, Hover   menu pieces; "selected" turns cream with ink text
--   Edge / Card                     the oak trim; a see-through card with its line
--   Picture                         a real game model drawn in a menu
--   Line / SetLine                  strokes for the drawn icons in the top bar and menus
local TweenService = game:GetService("TweenService")
local Sfx = require(script.Parent:WaitForChild("Sfx")) :: any   -- (S2: every house button and window sounds)

local M = {}

local rgb = Color3.fromRGB
local C = {
	-- dark menus
	deck = rgb(61, 42, 30),           -- #3D2A1E window
	raised = rgb(82, 57, 40),         -- #523928 cards
	plank = rgb(108, 77, 53),         -- #6C4D35 plain buttons (lighter than the card they sit on)
	well = rgb(40, 27, 19),           -- #281B13 inputs, tracks, picture wells
	cream = rgb(243, 230, 200),       -- #F3E6C8 main text; the face of the title sign and of anything selected
	soft = rgb(217, 201, 174),        -- #D9C9AE secondary text
	mute = rgb(187, 168, 139),        -- #BBA88B hints, disabled
	lamp = rgb(242, 190, 74),         -- #F2BE4A the main action, coins, XP. Nothing else
	lampLip = rgb(185, 132, 37),
	lip = rgb(33, 21, 14),            -- the lower edge of a plain button
	buoy = rgb(214, 90, 65),          -- #D65A41 refusals, losses, destructive actions
	leaf = rgb(156, 203, 134),        -- #9CCB86 gains, done
	-- ink on cream and paper
	ink = rgb(35, 32, 26),            -- #23201A
	inkSoft = rgb(95, 88, 70),        -- #5F5846
	good = rgb(62, 107, 46),
	bad = rgb(154, 58, 38),
	parchment = rgb(243, 230, 200),
	parchment2 = rgb(214, 202, 172),
	bronze = rgb(122, 94, 54),
	sepia = rgb(92, 70, 46),          -- chart markings
	char = rgb(40, 27, 19),
	trim = rgb(171, 129, 86),         -- #AB8156 oak: the border of windows, cards, buttons
	rim = rgb(122, 90, 63),           -- a quiet line, where a line is really needed
}
-- names the older scripts use
C.obsidian, C.brass, C.edge, C.dim, C.gold, C.text, C.line, C.ink2 = C.deck, C.lamp, C.mute, C.inkSoft, C.bronze, C.ink, C.ink, C.ink
M.Color = C
M.GLASS = 0.32   -- how see-through a window or panel is (2026-12-29, the user: a little border, more transparent)
M.CARD = 0.25    -- a card lying on it
M.EDGE = 0.1     -- the border line (M.Edge)

M.Font = {
	Title = Enum.Font.Merriweather,
	Body = Enum.Font.SourceSans,
	Label = Enum.Font.SourceSansSemibold,   -- labels, buttons, every number
}
M.Bold = Font.new("rbxasset://fonts/families/Merriweather.json", Enum.FontWeight.Bold)

local QUAD = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local function new(class: string, parent: Instance?, props: { [string]: any }?): any
	local o = Instance.new(class)
	if o:IsA("GuiObject") then o.BorderSizePixel = 0 end
	for k, v in props or {} do
		if k == "Font" and v == M.Font.Title then o.FontFace = M.Bold else (o :: any)[k] = v end
	end
	o.Parent = parent
	return o
end
M.New = new

function M.Stroke(parent: Instance, color: Color3?, transparency: number?, thickness: number?): UIStroke
	return new("UIStroke", parent, { Color = color or C.ink, Transparency = transparency or 0, Thickness = thickness or 1,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border })
end

-- the oak border every window, panel and tile has
function M.Edge(parent: Instance, thickness: number?): UIStroke
	return M.Stroke(parent, C.trim, M.EDGE, thickness or 1)
end

-- a card on a window: see-through with a quiet line; solid while it is cream (picked), so its ink text stays readable
function M.Card(face: GuiObject)
	M.Stroke(face, C.trim, 0.45, 1)
	local function draw() face.BackgroundTransparency = face.BackgroundColor3 == C.cream and 0 or M.CARD end
	face:GetPropertyChangedSignal("BackgroundColor3"):Connect(draw)
	draw()
end

function M.Label(parent: Instance, str: string, size: number, color: Color3?, font: Enum.Font?, props: { [string]: any }?): TextLabel
	local l = new("TextLabel", nil, { BackgroundTransparency = 1, Text = str, TextSize = size, TextColor3 = color or C.ink,
		Font = font or M.Font.Body, TextXAlignment = Enum.TextXAlignment.Left, Size = UDim2.new(1, 0, 0, size + 4) })
	if font == M.Font.Title then l.FontFace = M.Bold end
	for k, v in props or {} do (l :: any)[k] = v end
	l.Parent = parent
	return l
end

-- ================================================================ drawn icons
-- move an existing Line to new end points (for animated icons)
function M.SetLine(line: Frame, x1: number, y1: number, x2: number, y2: number)
	local dx, dy = x2 - x1, y2 - y1
	line.Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2)
	line.Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy), line.Size.Y.Offset)
	line.Rotation = math.deg(math.atan2(dy, dx))
end

-- straight ink line between two pixel points of `parent`
function M.Line(parent: Instance, x1: number, y1: number, x2: number, y2: number, color: Color3?, transparency: number?, thickness: number?): Frame
	local line = new("Frame", parent, { BackgroundColor3 = color or C.sepia, BackgroundTransparency = transparency or 0,
		AnchorPoint = Vector2.new(0.5, 0.5), Size = UDim2.fromOffset(0, thickness or 1) })
	M.SetLine(line, x1, y1, x2, y2)
	return line
end

-- Bare icon button in Roblox's top bar, right after the core icons (chat / voice). All such buttons share one
-- ScreenGui ("TopBarButtons", TopbarSafeInsets = the free part of the top bar) and line up by `order`.
-- Draw the icon into the returned 44 x 44 button; `tip` is the small caption shown under it on hover.
function M.TopButton(name: string, order: number, caption: string): (TextButton, TextLabel)
	local playerGui = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
	local gui = playerGui:FindFirstChild("TopBarButtons")
	if not gui then
		gui = new("ScreenGui", nil, { Name = "TopBarButtons", ResetOnSpawn = false, DisplayOrder = 10,
			ScreenInsets = Enum.ScreenInsets.TopbarSafeInsets, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
		local row = new("Frame", gui, { Name = "Row", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) })
		new("UIListLayout", row, { FillDirection = Enum.FillDirection.Horizontal, VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder })
		new("UIPadding", row, { PaddingLeft = UDim.new(0, 8) })
		gui.Parent = playerGui
	end
	-- no disc or ring behind it (the user asked for the bare icon)
	local b = new("TextButton", gui.Row, { Name = name, Text = "", AutoButtonColor = false, BackgroundTransparency = 1,
		Size = UDim2.fromOffset(44, 44), LayoutOrder = order })
	local tip = M.Label(b, caption, 13, C.parchment, M.Font.Label, { Name = "Tip", Visible = false, AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 1, 5), Size = UDim2.fromOffset(140, 14), TextXAlignment = Enum.TextXAlignment.Center,
		TextStrokeColor3 = C.char, TextStrokeTransparency = 0.3 })
	b.MouseEnter:Connect(function() tip.Visible = true end)
	b.MouseLeave:Connect(function() tip.Visible = false end)
	return b, tip
end

-- ================================================================ buttons
-- A painted block: a face over a darker lower lip; pressing pushes the face down onto it. The TextButton itself is
-- invisible, and the caption follows its Text / TextSize / FontFace, so callers use it like any button.
--   attribute Selected  the cream face with ink text (tabs, toggles)
--   attribute Off       flat and quiet: cannot be used now
local LIP = 3
local function block(parent: Instance, str: string, face: Color3, lip: Color3, text: Color3): TextButton
	local b = new("TextButton", parent, { Text = str, AutoButtonColor = false, BackgroundTransparency = 1, TextTransparency = 1,
		TextSize = 16, Font = M.Font.Label, Size = UDim2.new(1, 0, 0, 34) })
	local under = new("Frame", b, { Name = "Lip", BackgroundColor3 = lip, Size = UDim2.fromScale(1, 1) })
	new("UICorner", under, { CornerRadius = UDim.new(0, 5) })
	local top = new("Frame", b, { Name = "Face", BackgroundColor3 = face, Size = UDim2.new(1, 0, 1, -LIP), ZIndex = 2 })
	new("UICorner", top, { CornerRadius = UDim.new(0, 5) })
	local line = M.Stroke(top, face, 0.35, 1)
	line.BorderStrokePosition = Enum.BorderStrokePosition.Inner   -- (lists clip at a button's edge)
	local label = M.Label(top, str, 16, text, M.Font.Label, { Name = "Caption", Size = UDim2.new(1, -12, 1, 0), Position = UDim2.fromOffset(6, 0),
		TextXAlignment = Enum.TextXAlignment.Center, TextTruncate = Enum.TextTruncate.AtEnd })
	for _, prop in { "Text", "TextSize", "FontFace" } do
		b:GetPropertyChangedSignal(prop):Connect(function() (label :: any)[prop] = (b :: any)[prop] end)
	end
	local over = false
	local function draw()
		local off, on = b:GetAttribute("Off") == true, b:GetAttribute("Selected") == true
		local f = off and C.well or on and C.cream or face
		top.BackgroundColor3 = over and not off and f:Lerp(Color3.new(1, 1, 1), 0.1) or f
		under.BackgroundColor3 = off and C.well or on and C.parchment2 or lip
		line.Color = off and C.plank or face:Lerp(C.cream, over and 0.8 or 0.45)
		label.TextColor3 = off and C.mute or on and C.ink or text
		top.Position = UDim2.new()
	end
	draw()
	b.MouseEnter:Connect(function()
		over = true
		draw()
		if not M.IsPhone() then Sfx.Play("UiHover") end   -- (a tap fires MouseEnter too: phones get only the click)
	end)
	b.MouseLeave:Connect(function() over = false; draw() end)
	b.MouseButton1Down:Connect(function() if not b:GetAttribute("Off") then top.Position = UDim2.fromOffset(0, LIP) end end)
	b.MouseButton1Up:Connect(function() top.Position = UDim2.new() end)
	b:GetAttributeChangedSignal("Selected"):Connect(draw)
	b:GetAttributeChangedSignal("Off"):Connect(draw)
	b.Activated:Connect(function()
		Sfx.Play("UiClick")
		Sfx.Buzz("Light")
	end)
	return b
end

-- on paper (the quest notice); primary = the inked one
function M.Button(parent: Instance, str: string, primary: boolean?): TextButton
	if primary then return block(parent, str, C.buoy, C.bad, C.cream) end
	return block(parent, str, C.parchment2, C.bronze, C.ink)
end

-- on dark menus; primary = the one main action, in lantern yellow
function M.DarkButton(parent: Instance, str: string, primary: boolean?): TextButton
	if primary then return block(parent, str, C.lamp, C.lampLip, C.ink) end
	return block(parent, str, C.plank, C.lip, C.cream)
end

-- ================================================================ one main menu at a time (2026-11-18)
-- The big menus (ScreenGui names in PlayerGui, each with a SetOpen BindableEvent): opening any of them closes the rest
-- (the user: "click rods, then click boats: the rods should close"). Call UI.CloseOthers(myName) when a menu opens.
M.Menus = { "Oddities", "RodRack", "BoatMenu", "TreasureMap", "FishLog", "AdminPanel", "Merchant", "SocialWheel", "SoundMenu", "QuestNotice", "Appraiser",
	"Dialogue", "RestaurantRename", "BoatStorage" }   -- (2026-12-10: a talk ends when any menu opens, and closes them when it starts;
	-- 2026-12-13: RestaurantRename, the restaurant's name window)
function M.CloseOthers(mine: string)
	local pg = game:GetService("Players").LocalPlayer:FindFirstChild("PlayerGui")
	if not pg then return end
	for _, name in M.Menus do
		local other = name ~= mine and pg:FindFirstChild(name)
		local ev = other and other:FindFirstChild("SetOpen")
		if ev and ev:IsA("BindableEvent") then ev:Fire(false) end
	end
end

-- ================================================================ menu pieces
-- For a clickable frame that is not a block button (a card, a tile): its line, if it has one, lightens on hover and is
-- cream while the frame's "Selected" attribute is set; `face` (default the button) gives a little on press. Pass a centred
-- inner frame as `face` when the button sits in a layout, so the press shrinks towards the middle, not a corner.
function M.Hover(b: GuiButton, stroke: UIStroke?, face: GuiObject?, rest: Color3?)
	local sc = new("UIScale", face or b)
	local function settle()
		if stroke then
			TweenService:Create(stroke, QUAD, { Color = b:GetAttribute("Selected") and C.cream or (rest or C.rim) }):Play()
		end
	end
	b.MouseEnter:Connect(function()
		if stroke and not b:GetAttribute("Selected") then TweenService:Create(stroke, QUAD, { Color = C.mute }):Play() end
		if not M.IsPhone() then Sfx.Play("UiHover") end   -- (a tap fires MouseEnter too: phones get only the click)
	end)
	b.MouseLeave:Connect(function()
		settle()
		sc.Scale = 1
	end)
	b.MouseButton1Down:Connect(function() sc.Scale = 0.98 end)
	b.Activated:Connect(function()
		Sfx.Play("UiClick")
		Sfx.Buzz("Light")
	end)
	b.MouseButton1Up:Connect(function() sc.Scale = 1 end)
	b:GetAttributeChangedSignal("Selected"):Connect(settle)
end

-- A menu window: a flat walnut board with a cream sign nailed over its top left corner (the title; it sizes itself to its
-- text, so only ever set Title.Text). Shrinks to fit small screens. Content goes in Body (inset 16 px, under the title).
-- Returns { Root, Body, Close, Title, Sub, SetOpen(bool), IsOpen(), Opened (BindableEvent, fires true / false), Phone }.
function M.Window(gui: Instance, w: number, h: number, title: string, subtitle: string?, name: string?)
	local root = new("Frame", gui, { Name = name or "Window", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(w, h), BackgroundColor3 = C.deck, BackgroundTransparency = M.GLASS, Visible = false, Active = true })
	new("UICorner", root, { CornerRadius = UDim.new(0, 8) })
	M.Edge(root, 2)
	local scale = new("UIScale", root)
	-- on a phone (2026-12-01) a slimmer head: the title alone in a 44 px band, a 44 px close button, the body from 50 px
	local phone = M.IsPhone()
	local t = M.Label(root, title, phone and 20 or 25, C.ink, M.Font.Title, { Name = "Title", BackgroundColor3 = C.cream, BackgroundTransparency = 0,
		Position = phone and UDim2.fromOffset(10, 5) or UDim2.fromOffset(-10, -14), Size = UDim2.fromOffset(0, phone and 34 or 50),
		AutomaticSize = Enum.AutomaticSize.X })
	new("UICorner", t, { CornerRadius = UDim.new(0, 3) })
	new("UIPadding", t, { PaddingLeft = UDim.new(0, phone and 12 or 24), PaddingRight = UDim.new(0, phone and 12 or 24) })
	if not phone then   -- the two nails
		for side = 0, 1 do
			local nail = new("Frame", t, { Name = "Nail", BackgroundColor3 = C.bronze, BackgroundTransparency = 0.35, AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(side, side == 0 and -12 or 12, 0.5, 0), Size = UDim2.fromOffset(5, 5) })
			new("UICorner", nail, { CornerRadius = UDim.new(1, 0) })
		end
	end
	if not phone then   -- and one in each corner the sign leaves free
		for _, at in { UDim2.new(1, -9, 0, 9), UDim2.new(0, 9, 1, -9), UDim2.new(1, -9, 1, -9) } do
			local nail = new("Frame", root, { Name = "Nail", BackgroundColor3 = C.trim, AnchorPoint = Vector2.new(0.5, 0.5), Position = at, Size = UDim2.fromOffset(5, 5) })
			new("UICorner", nail, { CornerRadius = UDim.new(1, 0) })
		end
	end
	local sub = M.Label(root, subtitle or "", 16, C.soft, M.Font.Body, { Name = "Sub", Position = UDim2.fromOffset(18, 43),
		Size = UDim2.new(1, -90, 0, 18), Visible = not phone })
	local cs = phone and 52 or 36   -- 44 points at phone scale, inside the 56-unit search margin
	local close = new("TextButton", root, { Name = "Close", Text = "", AutoButtonColor = false, AnchorPoint = Vector2.new(1, 0),
		Position = phone and UDim2.new(1, -2, 0, 0) or UDim2.new(1, -12, 0, 12), Size = UDim2.fromOffset(cs, cs), BackgroundTransparency = 1 })
	local c0, c1 = cs / 2 - 7, cs / 2 + 7
	local x1, x2 = M.Line(close, c0, c0, c1, c1, C.soft, 0, 3), M.Line(close, c0, c1, c1, c0, C.soft, 0, 3)
	local function cross(c: Color3) x1.BackgroundColor3 = c; x2.BackgroundColor3 = c end
	close.MouseEnter:Connect(function() cross(C.cream) end)
	close.MouseLeave:Connect(function() cross(C.soft) end)
	local body = new("Frame", root, { Name = "Body", BackgroundTransparency = 1, Position = phone and UDim2.fromOffset(12, 50) or UDim2.fromOffset(16, 72),
		Size = phone and UDim2.new(1, -24, 1, -58) or UDim2.new(1, -32, 1, -88) })

	local cam = workspace.CurrentCamera
	local fitK, anim = 1, new("NumberValue", nil, { Value = 1 })
	local function apply() scale.Scale = fitK * anim.Value end
	-- fit between the top bar (58 px inset, not part of this gui's area) and the hotbar (~76 px), 8 px clear of each:
	-- the free band's centre is 38 px above the gui area's centre
	-- (a phone: the HUD steps aside, so the window takes the screen under the top bar, at PhoneScale; see M.MenuSize)
	local HOME = phone and UDim2.fromScale(0.5, 0.5) or UDim2.new(0.5, 0, 0.5, -38)
	local function fit()
		local v = cam.ViewportSize
		if phone then   -- (PhoneArea: the top bar's height has a fallback while it is not laid out yet)
			local a = M.PhoneArea()
			fitK = math.min(M.PhoneScale, M.PhoneScale * a.X / w, M.PhoneScale * a.Y / h)
		else
			fitK = math.clamp(math.min((v.X - 24) / w, (v.Y - 150) / h), 0.4, 1)
		end
		apply()
	end
	fit()
	cam:GetPropertyChangedSignal("ViewportSize"):Connect(fit)
	if phone then game:GetService("GuiService"):GetPropertyChangedSignal("TopbarInset"):Connect(fit) end
	anim.Changed:Connect(apply)

	local opened = new("BindableEvent", root, { Name = "Opened" })
	local open, token = false, 0
	local function setOpen(v: boolean)
		if v == open then return end
		open = v
		token += 1
		local mine = token
		if v then
			root.Visible = true
			anim.Value = 0.98
			root.Position = HOME + UDim2.fromOffset(0, 12)
			local info = TweenInfo.new(0.18, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
			TweenService:Create(anim, info, { Value = 1 }):Play()
			TweenService:Create(root, info, { Position = HOME }):Play()
		else
			TweenService:Create(root, TweenInfo.new(0.1, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Position = HOME + UDim2.fromOffset(0, 12) }):Play()
			task.delay(0.1, function() if token == mine then root.Visible = false end end)
		end
		Sfx.Play(v and "UiOpen" or "UiClose")
		M.MenuShown(gui.Name, v)
		opened:Fire(v)
	end
	close.Activated:Connect(function() setOpen(false) end)
	return { Root = root, Body = body, Close = close, Title = t, Sub = sub, SetOpen = setOpen, IsOpen = function() return open end,
		Opened = opened, Phone = phone }
end

-- A still picture of a real game model (FishBuilder.Get(species), RodPreviews.<Id>, GearPreviews.<Slot>.<Id>), the whole
-- of it in frame. Takes the model over: pass a clone. kind "fish" = from the side, nose right; "rod" = corner to corner;
-- nil = from the front quarter. Give Size in pixels so the picture fits its shape.
function M.Picture(parent: Instance, model: Model, kind: string?, props: { [string]: any }?): ViewportFrame
	local vp = new("ViewportFrame", parent, { Name = "Picture", BackgroundTransparency = 1, Size = UDim2.fromOffset(48, 48),
		Ambient = rgb(176, 172, 164), LightColor = rgb(255, 244, 226), LightDirection = Vector3.new(-0.5, -0.8, -0.35) })
	for k, v in props or {} do (vp :: any)[k] = v end
	for _, d in model:GetDescendants() do
		if d:IsA("Light") or d:IsA("ParticleEmitter") or d:IsA("BillboardGui") or d:IsA("Sound") or d:IsA("LuaSourceContainer") then d:Destroy() end
	end
	model.Parent = vp
	local cf, size = model:GetBoundingBox()
	local s = vp.Size
	local aspect = if s.X.Offset > 0 and s.Y.Offset > 0 then s.X.Offset / s.Y.Offset else 1
	local cam = new("Camera", vp, { FieldOfView = 20 })
	local function dist(w: number, h: number, deep: number): number
		return math.max(h, w / aspect) * 0.54 / math.tan(math.rad(10)) + deep / 2
	end
	if kind == "fish" then
		cam.CFrame = CFrame.lookAt(cf.Position + Vector3.new(1, 0.22, 0).Unit * dist(size.Z, size.Y, size.X), cf.Position)
	elseif kind == "rod" then
		local long = math.max(size.X, size.Y, size.Z)
		cam.CFrame = CFrame.new(cf.Position) * CFrame.Angles(0, math.rad(90), 0) * CFrame.Angles(0, 0, math.rad(-42)) * CFrame.new(0, 0, dist(long * 0.78, long * 0.72, 0))
	else
		cam.CFrame = CFrame.lookAt(cf.Position + Vector3.new(1, 0.55, 0.9).Unit * dist(size.Magnitude, size.Magnitude, 0), cf.Position)
	end
	vp.CurrentCamera = cam
	return vp
end

-- labelled gauge: label left, value right, a flat fill that eases to its new length.
-- set(frac, text, mark?): mark = a second value shown as a cream tick (e.g. the rod in your hand, to compare).
function M.StatBar(parent: Instance, label: string, props: { [string]: any }?): (Frame, (number, string, number?) -> ())
	local f = new("Frame", parent, { Name = label, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 32) })
	for k, v in props or {} do (f :: any)[k] = v end
	M.Label(f, label, 16, C.soft, M.Font.Body, { Size = UDim2.new(0.6, 0, 0, 16) })
	local value = M.Label(f, "", 16, C.cream, M.Font.Label, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0.5, 0, 0, 16), TextXAlignment = Enum.TextXAlignment.Right })
	local track = new("Frame", f, { Name = "Track", BackgroundColor3 = C.well, Position = UDim2.fromOffset(0, 22), Size = UDim2.new(1, 0, 0, 6) })
	new("UICorner", track, { CornerRadius = UDim.new(0, 2) })
	local fill = new("Frame", track, { Name = "Fill", BackgroundColor3 = C.soft, Size = UDim2.fromScale(0, 1) })
	new("UICorner", fill, { CornerRadius = UDim.new(0, 2) })
	local mark = new("Frame", track, { Name = "Mark", BackgroundColor3 = C.parchment, AnchorPoint = Vector2.new(0.5, 0.5), ZIndex = 3,
		Position = UDim2.fromScale(0, 0.5), Size = UDim2.new(0, 2, 1, 6), Visible = false })
	local info = TweenInfo.new(0.45, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
	return f, function(frac: number, text: string, markFrac: number?)
		value.Text = text
		TweenService:Create(fill, info, { Size = UDim2.fromScale(math.clamp(frac, 0, 1), 1) }):Play()
		mark.Visible = markFrac ~= nil
		if markFrac then TweenService:Create(mark, info, { Position = UDim2.fromScale(math.clamp(markFrac, 0, 1), 0.5) }):Play() end
	end
end

-- the picked line of a list: cream with ink text. Labels a caller put on the row are the caller's to recolour
-- (listen to the row's "Selected" attribute).
function M.SelectRow(row: TextButton, on: boolean)
	row:SetAttribute("Selected", on)
	row.TextColor3 = on and C.ink or C.cream
	row.BackgroundColor3 = on and C.cream or C.raised
	-- a tween, not a set: it replaces a hover wash still running (on touch, enter and tap arrive together)
	TweenService:Create(row, QUAD, { BackgroundTransparency = on and 0 or 1 }):Play()
end

-- a text box: sunken; its line turns cream while typing
function M.DarkInput(parent: Instance, placeholder: string): TextBox
	local tb = new("TextBox", parent, { BackgroundColor3 = C.well, Text = "", PlaceholderText = placeholder,
		PlaceholderColor3 = C.mute, TextColor3 = C.cream, Font = M.Font.Body, TextSize = 17, ClearTextOnFocus = false,
		TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd, Size = UDim2.new(1, 0, 0, 34) })
	new("UICorner", tb, { CornerRadius = UDim.new(0, 4) })
	local stroke = M.Stroke(tb, C.trim, 0.45, 1)
	new("UIPadding", tb, { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) })
	tb.Focused:Connect(function() stroke.Color, stroke.Transparency = C.cream, 0 end)
	tb.FocusLost:Connect(function() stroke.Color, stroke.Transparency = C.trim, 0.45 end)
	return tb
end

-- a scrolling list on a sunken well (rows: UI.DarkRow, highlight with UI.SelectRow)
function M.DarkList(parent: Instance): ScrollingFrame
	local sf = new("ScrollingFrame", parent, { BackgroundColor3 = C.well, BackgroundTransparency = M.CARD, ScrollBarThickness = 5,
		ScrollBarImageColor3 = C.mute, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y, Size = UDim2.fromScale(1, 1) })
	new("UICorner", sf, { CornerRadius = UDim.new(0, 4) })
	M.Stroke(sf, C.trim, 0.45, 1)
	new("UIListLayout", sf, { SortOrder = Enum.SortOrder.LayoutOrder })
	return sf
end

-- one line of a DarkList; highlight with UI.SelectRow
function M.DarkRow(parent: Instance, str: string, order: number?): TextButton
	local b = new("TextButton", parent, { AutoButtonColor = false, BackgroundColor3 = C.raised, BackgroundTransparency = 1,
		Text = str, TextSize = 17, Font = M.Font.Body, TextColor3 = C.cream, TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd, Size = UDim2.new(1, 0, 0, 32), LayoutOrder = order or 0 })
	new("UIPadding", b, { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 6) })
	local function wash(t: number) TweenService:Create(b, QUAD, { BackgroundTransparency = t }):Play() end
	b.MouseEnter:Connect(function() if not b:GetAttribute("Selected") then wash(0.3) end end)
	b.MouseLeave:Connect(function() if not b:GetAttribute("Selected") then wash(1) end end)
	return b
end

-- MIGRATION: flat stand-ins, deleted once no script calls them
M.Gold = { Color = C.lamp, Dark = C.rim, Light = C.cream, Metal = ColorSequence.new(C.rim) }
function M.GoldStroke(obj: GuiObject, thickness: number?, transparency: number?): UIStroke
	return M.Stroke(obj, C.rim, transparency or 0, thickness or 1)
end
function M.GoldCorners(): { Frame } return {} end
function M.GoldPlate(parent: Instance?, name: string, pos: UDim2, size: UDim2): Frame
	local f = new("Frame", parent, { Name = name, Position = pos, Size = size, BackgroundColor3 = C.raised })
	new("UICorner", f, { CornerRadius = UDim.new(0, 6) })
	return f
end
function M.GoldHeading(parent: Instance, text: string, x: number, y: number, w: number?): TextLabel
	return M.Label(parent, text, 18, C.cream, M.Font.Title, { Name = "Heading", Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w or 300, 20) })
end
function M.Scroll(gui: Instance, w: number, h: number, opts: { [string]: any }?)
	local root = new("Frame", gui, { Name = opts and opts.Name or "Scroll", BackgroundColor3 = C.cream, Visible = false, AnchorPoint = Vector2.new(0.5, 0.5),
		Position = opts and opts.Position or UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(w, h) })
	local content = new("Frame", root, { Name = "Content", BackgroundTransparency = 1, Position = UDim2.fromOffset(24, 12), Size = UDim2.new(1, -48, 1, -24) })
	return { Root = root, Sheet = root, Content = content, SetOpen = function(v: boolean) root.Visible = v end, IsOpen = function() return root.Visible end }
end

-- ================================================================ phones (2026-12-01, the user: "test all guis on mobile and make it
-- more clean"). Menus were drawn for a 1920 x 1080 screen and only shrank: on a phone they fell to 40 % and their text
-- to 5-7 pt. Now a phone lays every big menu out for its own screen at PhoneScale (14 px text draws at 12 pt), the HUD
-- steps aside while a menu is open, and the touch controls hide with it. Desktop and tablets are unchanged.
--   IsPhone()           a touch screen with a short side under 520 pt (landscape phones are 340-440 tall, tablets 600+)
--   TouchOnly()         touch controls on screen: touch and no keyboard (phones, tablets)
--   MenuSize(w, h)      the design size a menu lays itself out for: (w, h), or on a phone the screen under the top bar
--                       at PhoneScale, never bigger than (w, h); third result = phone
--   MenuShown(name, on) the big menu `name` opened / closed (player attribute OpenMenu); UI.Window calls it itself
--   PhoneHud(gui)       a HUD ScreenGui that steps aside on phones while a menu is open
-- Studio test switches (workspace attributes, Studio only): ForcePhone = true / false overrides IsPhone, ForceTouch = true
-- / false overrides TouchOnly (the Device Simulator keeps the keyboard, so touch-only HUDs never show there).
local RunServiceP = game:GetService("RunService")
local UISP = game:GetService("UserInputService")
local GuiServiceP = game:GetService("GuiService")
M.PhoneScale = 0.86
local function viewport(): Vector2
	-- at a client's start the camera can still report 1 x 1: wait (at most 5 s) for the real screen, scripts size menus from it
	local t0 = os.clock()
	while os.clock() - t0 < 5 do
		local cam = workspace.CurrentCamera
		if cam and cam.ViewportSize.X > 50 and cam.ViewportSize.Y > 50 then return cam.ViewportSize end
		task.wait()
	end
	local cam = workspace.CurrentCamera
	return cam and cam.ViewportSize.X > 50 and cam.ViewportSize or Vector2.new(1280, 720)
end
local function studioFlag(name: string): boolean?
	if not RunServiceP:IsStudio() then return nil end
	local v = workspace:GetAttribute(name)
	if v == nil then return nil end
	return v == true
end
function M.IsPhone(): boolean
	local f = studioFlag("ForcePhone")
	if f ~= nil then return f end
	local v = viewport()
	return UISP.TouchEnabled and math.min(v.X, v.Y) < 520
end
function M.TouchOnly(): boolean
	local f = studioFlag("ForceTouch")
	if f ~= nil then return f end
	return UISP.TouchEnabled and not UISP.KeyboardEnabled
end
-- the free area under the top bar, in design px at PhoneScale (4 pt clear of each edge)
function M.PhoneArea(): Vector2
	local v = viewport()
	local top = GuiServiceP.TopbarInset.Height
	if top < 1 then top = 58 end   -- not laid out yet at the very start: Roblox's top bar is 58 pt
	return Vector2.new((v.X - 8) / M.PhoneScale, (v.Y - top - 8) / M.PhoneScale)
end
function M.MenuSize(w: number, h: number): (number, number, boolean)
	if not M.IsPhone() then return w, h, false end
	local a = M.PhoneArea()
	return math.floor(math.min(w, a.X)), math.floor(math.min(h, a.Y)), true
end
function M.MenuShown(name: string, open: boolean)
	local p = game:GetService("Players").LocalPlayer
	if not p then return end
	if open then
		p:SetAttribute("OpenMenu", name)
	elseif p:GetAttribute("OpenMenu") == name then
		p:SetAttribute("OpenMenu", nil)
	end
	if M.IsPhone() then   -- the thumbstick and jump button would sit on top of the menu's buttons
		local free = p:GetAttribute("OpenMenu") == nil
		pcall(function() GuiServiceP.TouchControlsEnabled = free end)
	end
end
function M.PhoneHud(gui: ScreenGui)
	if not M.IsPhone() then return end
	local p = game:GetService("Players").LocalPlayer
	local function update() gui.Enabled = p:GetAttribute("OpenMenu") == nil end
	update()
	p:GetAttributeChangedSignal("OpenMenu"):Connect(update)
end

return M
