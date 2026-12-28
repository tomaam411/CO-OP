--!strict
-- Menu/Widgets (2026-11-29, vault "Main Menu & Loading Screen"): the main menu's pieces, in the shared look (UITheme:
-- flat walnut panels, a cream title sign, lantern yellow on the main button only): the PLAY and footer buttons, quiet text
-- buttons, sliders and switches, a panel that rises in and dips out, and soft UI sounds (Effects volume).
-- Phones (2026-11-29): everything lays out on W.ScreenSize() (logical points). Below COMPACT_H points of height the
-- menu and panels switch to a compact layout with bigger text and tap targets. Studio test switch: workspace attribute
-- DevScreen = Vector2 (e.g. 844, 390 for a phone in landscape) lays the menu out on that screen, drawn scaled up in
-- the middle of the window, and can be changed live.
local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local RS = game:GetService("ReplicatedStorage")

local MenuConfig = require(RS:WaitForChild("MenuConfig")) :: any
local UI = require(RS:WaitForChild("UITheme")) :: any

local W = {}
W.COMPACT_H = 560   -- points: phones in landscape are 320..430 tall, tablets and desktops 600+

-- ------------------------------------------------------------------ the screen the menu lays out on
local function devScreen(): Vector2?
	local d = RunService:IsStudio() and workspace:GetAttribute("DevScreen")
	return if typeof(d) == "Vector2" and d.X > 100 and d.Y > 100 then d else nil
end
function W.ScreenSize(): Vector2
	return devScreen() or workspace.CurrentCamera.ViewportSize
end
function W.Compact(): boolean
	return W.ScreenSize().Y < W.COMPACT_H
end
-- calls fn now and whenever the screen changes (window resize, rotation, DevScreen)
function W.OnScreen(fn: () -> ()): { RBXScriptConnection }
	fn()
	return { workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(fn),
		workspace:GetAttributeChangedSignal("DevScreen"):Connect(fn) }
end
-- a frame filling the screen; with DevScreen set, a device-sized stand-in scaled up in the middle of the window
function W.Screen(gui: ScreenGui): Frame
	local f = W.New("Frame", gui, { Name = "Screen", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(1, 1) })
	local sc = W.New("UIScale", f)
	W.OnScreen(function()
		local d = devScreen()
		local vp = workspace.CurrentCamera.ViewportSize
		f.Size = if d then UDim2.fromOffset(d.X, d.Y) else UDim2.fromScale(1, 1)
		f.ClipsDescendants = d ~= nil
		sc.Scale = if d then math.min(vp.X / d.X, vp.Y / d.Y) else 1
	end)
	return f
end
-- the last input was a finger: no hover looks (a tap can leave MouseEnter without its MouseLeave)
function W.Touching(): boolean
	return UIS:GetLastInputType() == Enum.UserInputType.Touch
end

W.C = UI.Color
local C = W.C
W.Logo = Font.fromEnum(Enum.Font.Antique)   -- only the DEEP DISH lettering
W.Bold = UI.Bold
W.Body = Font.fromEnum(UI.Font.Body)
W.Strong = Font.fromEnum(UI.Font.Label)

local function ti(t: number, style: Enum.EasingStyle?, dir: Enum.EasingDirection?): TweenInfo
	return TweenInfo.new(t, style or Enum.EasingStyle.Quad, dir or Enum.EasingDirection.Out)
end
W.Ti = ti
function W.Tween(o: Instance, t: number, props: { [string]: any }, style: Enum.EasingStyle?, dir: Enum.EasingDirection?): Tween
	local tw = TweenService:Create(o, ti(t, style, dir), props)
	tw:Play()
	return tw
end

function W.New(class: string, parent: Instance?, props: { [string]: any }?): any
	local o = Instance.new(class)
	if o:IsA("GuiObject") then o.BorderSizePixel = 0 end
	for k, v in props or {} do (o :: any)[k] = v end
	o.Parent = parent
	return o
end
local new = W.New

function W.Label(parent: Instance, text: string, size: number, color: Color3, font: Font, props: { [string]: any }?): TextLabel
	local l = new("TextLabel", nil, { BackgroundTransparency = 1, Text = text, TextSize = size, TextColor3 = color, FontFace = font,
		TextXAlignment = Enum.TextXAlignment.Left, Size = UDim2.new(1, 0, 0, size + 6) })
	for k, v in props or {} do (l :: any)[k] = v end
	l.Parent = parent
	return l
end

-- ------------------------------------------------------------------ sounds (Effects volume: the SFX group)
local pool: { [string]: Sound } = {}
local lastPlay: { [string]: number } = {}
function W.Sound(name: string, volume: number, speed: number?, gap: number?)
	local id = MenuConfig.Sounds[name]
	if not id then return end
	local key = name .. "_" .. tostring(speed or 1)
	local now = os.clock()
	if gap and now - (lastPlay[key] or 0) < gap then return end
	lastPlay[key] = now
	local s = pool[key]
	if not s or not s.Parent then
		s = new("Sound", SoundService, { Name = "Menu" .. name, SoundId = id, PlaybackSpeed = speed or 1 })
		pool[key] = s :: Sound
	end
	local snd = s :: Sound
	local g = SoundService:FindFirstChild("SFX")
	snd.SoundGroup = if g and g:IsA("SoundGroup") then g else nil
	snd.Volume = volume
	snd.TimePosition = 0
	snd:Play()
end
function W.Hover() W.Sound("Hover", 0.13, 1.28, 0.12) end
function W.Click()
	W.Sound("Click", 0.18)
	W.Sound("Knock", 0.22, 1.35, 0.08)
end

-- ------------------------------------------------------------------ buttons
function W.PlayButton(parent: Instance, text: string): TextButton
	local b = UI.DarkButton(parent, text, true)
	b.Name, b.TextSize, b.Size = "Play", 30, UDim2.fromOffset(330, 74)
	return b
end

-- Settings / Credits: text over the open world, brighter under the pointer
function W.TextButton(parent: Instance, text: string, name: string): TextButton
	local b = new("TextButton", parent, { Name = name, Text = "", AutoButtonColor = false, BackgroundTransparency = 1,
		Size = UDim2.fromOffset(330, 60) })
	local caption = W.Label(b, text, 24, C.soft, W.Strong, { Name = "Caption", Size = UDim2.fromScale(1, 1) })
	new("UIStroke", caption, { Color = C.ink, Transparency = 0.55 })
	local hovered = false
	local function hover(on: boolean)
		if hovered == on or (on and (not b.Active or W.Touching())) then return end   -- an inactive button still lets go of its hover
		hovered = on
		if on then W.Hover() end
		W.Tween(caption, 0.15, { TextColor3 = on and C.cream or C.soft })
	end
	b.MouseEnter:Connect(function() hover(true) end)
	b.MouseLeave:Connect(function() hover(false) end)
	b.SelectionGained:Connect(function() hover(true) end)
	b.SelectionLost:Connect(function() hover(false) end)
	return b
end

-- a panel's footer button (Done / Back / Reset)
function W.SmallButton(parent: Instance, text: string, primary: boolean?): TextButton
	local b = UI.DarkButton(parent, text, primary)
	b.TextSize, b.Size = 18, UDim2.fromOffset(150, 56)
	return b
end

-- ------------------------------------------------------------------ setting controls
-- slider: a track, a knob, the value; drag, click, or arrow keys while selected
function W.Slider(parent: Instance, min: number, max: number, step: number, unit: string, get: () -> number, set: (number) -> (),
	labels: { string }?): (Frame, (number) -> ())
	local f = new("Frame", parent, { Name = "Slider", BackgroundTransparency = 1, Size = UDim2.fromOffset(290, 36) })
	local track = new("Frame", f, { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 0, 0.5, 0), Size = UDim2.fromOffset(210, 6),
		BackgroundColor3 = C.well })
	new("UICorner", track, { CornerRadius = UDim.new(0, 2) })
	local fill = new("Frame", track, { Size = UDim2.fromScale(0, 1), BackgroundColor3 = C.soft })
	new("UICorner", fill, { CornerRadius = UDim.new(0, 2) })
	local knob = new("Frame", track, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0, 0.5), Size = UDim2.fromOffset(16, 16),
		BackgroundColor3 = C.cream, ZIndex = 3 })
	new("UICorner", knob, { CornerRadius = UDim.new(1, 0) })
	local knobScale = new("UIScale", knob)
	local value = W.Label(f, "", 18, C.cream, W.Strong, { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(64, 22), TextXAlignment = Enum.TextXAlignment.Right })
	-- the hit area is taller than the track (a fingertip), and the knob sits on top of it
	local hit = new("TextButton", f, { Text = "", BackgroundTransparency = 1, AutoButtonColor = false, AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, -8, 0.5, 0), Size = UDim2.fromOffset(226, 56) })
	local function show(v: number)
		local a = (v - min) / (max - min)
		fill.Size = UDim2.fromScale(a, 1)
		knob.Position = UDim2.fromScale(a, 0.5)
		value.Text = if labels then (labels[math.floor(v - min + 0.5) + 1] or "")
			elseif unit == "%" then string.format("%d%%", math.floor(v * 100 + 0.5)) else string.format("%.2f\u{00D7}", v)
	end
	local function at(x: number)
		local a = math.clamp((x - track.AbsolutePosition.X) / math.max(1, track.AbsoluteSize.X), 0, 1)
		local v = math.clamp(math.floor((min + a * (max - min)) / step + 0.5) * step, min, max)
		if math.abs(v - get()) > 1e-6 then
			W.Sound("Click", 0.08, 2.1, 0.045)
			set(v)
		end
	end
	local dragging = false
	local page: ScrollingFrame? = nil   -- the scrolling list it sits in: a finger drag must move the knob, not the list
	hit.InputBegan:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			page = f:FindFirstAncestorWhichIsA("ScrollingFrame")
			if page then page.ScrollingEnabled = false end
			W.Tween(knobScale, 0.2, { Scale = 1.3 })
			at(input.Position.X)
		end
	end)
	UIS.InputChanged:Connect(function(input: InputObject)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			at(input.Position.X)
		end
	end)
	UIS.InputEnded:Connect(function(input: InputObject)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
			dragging = false
			if page then page.ScrollingEnabled = true end
			W.Tween(knobScale, 0.25, { Scale = 1 })
		end
	end)
	hit.MouseEnter:Connect(function() if not dragging then W.Tween(knobScale, 0.2, { Scale = 1.15 }) end end)
	hit.MouseLeave:Connect(function() if not dragging then W.Tween(knobScale, 0.2, { Scale = 1 }) end end)
	UIS.InputBegan:Connect(function(input: InputObject)   -- keyboard / gamepad nudges while the slider is selected
		if game:GetService("GuiService").SelectedObject ~= hit then return end
		local dir = (input.KeyCode == Enum.KeyCode.Right or input.KeyCode == Enum.KeyCode.DPadRight) and 1
			or (input.KeyCode == Enum.KeyCode.Left or input.KeyCode == Enum.KeyCode.DPadLeft) and -1 or 0
		if dir ~= 0 then
			W.Sound("Click", 0.1, 2.1)
			set(math.clamp(get() + dir * step, min, max))
		end
	end)
	show(get())
	return f, show
end

-- switch: a pill whose knob slides; cream when on. Returns the frame, show(value) and flip() (for a whole-row tap target)
function W.Toggle(parent: Instance, get: () -> boolean, set: (boolean) -> ()): (Frame, (boolean) -> (), () -> ())
	local f = new("Frame", parent, { Name = "Toggle", BackgroundTransparency = 1, Size = UDim2.fromOffset(110, 36) })
	local pill = new("TextButton", f, { Text = "", AutoButtonColor = false, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(52, 26), BackgroundColor3 = C.well })
	new("UICorner", pill, { CornerRadius = UDim.new(1, 0) })
	local knob = new("Frame", pill, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0, 13, 0.5, 0), Size = UDim2.fromOffset(18, 18),
		BackgroundColor3 = C.mute })
	new("UICorner", knob, { CornerRadius = UDim.new(1, 0) })
	local function show(on: boolean)
		W.Tween(knob, 0.18, { Position = UDim2.new(0, on and 39 or 13, 0.5, 0), BackgroundColor3 = on and C.ink or C.mute })
		W.Tween(pill, 0.18, { BackgroundColor3 = on and C.cream or C.well })
	end
	local function flip()
		W.Sound("Click", 0.35, if get() then 0.9 else 1.15)
		set(not get())
	end
	pill.Activated:Connect(flip)
	pill.MouseEnter:Connect(function() if not W.Touching() then W.Hover() end end)
	show(get())
	return f, show, flip
end

-- ------------------------------------------------------------------ a panel that rises in and dips out
export type Panel = { Root: CanvasGroup, Body: Frame, Footer: Frame, Open: () -> (), Close: () -> (), IsOpen: () -> boolean,
	Changed: BindableEvent }
function W.Panel(parent: Instance, name: string, title: string, w: number, h: number): Panel
	local root = new("CanvasGroup", parent, { Name = name, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.66, 0.5),
		Size = UDim2.fromOffset(w, h), BackgroundTransparency = 1, GroupTransparency = 1, Visible = false, ZIndex = 20 })
	local scale = new("UIScale", root)
	-- inset, so the sign can hang over the corner (a CanvasGroup clips at its edge)
	local plate = new("Frame", root, { Name = "Plate", Position = UDim2.fromOffset(10, 14), Size = UDim2.new(1, -10, 1, -14),
		BackgroundColor3 = C.deck, BackgroundTransparency = UI.GLASS, Active = true })
	new("UICorner", plate, { CornerRadius = UDim.new(0, 8) })
	UI.Edge(plate).BorderStrokePosition = Enum.BorderStrokePosition.Inner   -- (the CanvasGroup clips at the plate's edge)
	local sign = W.Label(root, title, 25, C.ink, W.Bold, { Name = "Title", BackgroundColor3 = C.cream, BackgroundTransparency = 0, ZIndex = 2,
		Size = UDim2.fromOffset(0, 50), AutomaticSize = Enum.AutomaticSize.X })
	new("UICorner", sign, { CornerRadius = UDim.new(0, 3) })
	new("UIPadding", sign, { PaddingLeft = UDim.new(0, 24), PaddingRight = UDim.new(0, 24) })
	for side = 0, 1 do   -- the two nails, as on UITheme's windows
		local nail = new("Frame", sign, { Name = "Nail", BackgroundColor3 = C.bronze, BackgroundTransparency = 0.35, AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(side, side == 0 and -12 or 12, 0.5, 0), Size = UDim2.fromOffset(5, 5) })
		new("UICorner", nail, { CornerRadius = UDim.new(1, 0) })
	end
	local body = new("Frame", plate, { Name = "Body", BackgroundTransparency = 1, Position = UDim2.fromOffset(34, 58), Size = UDim2.new(1, -68, 1, -148) })
	local footer = new("Frame", plate, { Name = "Footer", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 34, 1, -22), Size = UDim2.new(1, -68, 0, 56) })
	local open = false
	local token = 0
	local changed = new("BindableEvent", root, { Name = "Changed" })
	-- desktop: the whole panel scaled to fit, right of the menu. Compact (phones): bigger and as tall as the screen
	-- allows, centred; the body scrolls (its pages are ScrollingFrames)
	local function fit()
		local s = W.ScreenSize()
		if s.Y < W.COMPACT_H then
			local k = math.clamp(s.Y / 500, 0.6, 0.85)   -- 11 pt text and 42 pt targets from 375 points up
			scale.Scale = math.min(k, (s.X - 24) / w)
			root.Size = UDim2.fromOffset(w, math.min(h, (s.Y - 16) / scale.Scale))
			root.Position = UDim2.fromScale(0.5, 0.5)
		else
			scale.Scale = math.clamp(math.min((s.Y - 90) / h, (s.X * 0.62) / w), 0.5, 1.1)
			root.Size = UDim2.fromOffset(w, h)
			root.Position = if s.X > 1100 then UDim2.fromScale(0.66, 0.5) else UDim2.fromScale(0.5, 0.5)
		end
	end
	W.OnScreen(fit)
	local panel: Panel
	panel = {
		Root = root, Body = body, Footer = footer, Changed = changed,
		IsOpen = function() return open end,
		Open = function()
			if open then return end
			open, token = true, token + 1
			fit()
			W.Sound("Swish", 0.22, 1.25)
			root.Visible = true
			local p = root.Position
			root.Position = p + UDim2.fromOffset(0, 18)
			local s0 = scale.Scale
			scale.Scale = s0 * 0.95
			W.Tween(root, 0.45, { GroupTransparency = 0 }, Enum.EasingStyle.Sine)
			W.Tween(root, 0.55, { Position = p }, Enum.EasingStyle.Quart)
			W.Tween(scale, 0.55, { Scale = s0 }, Enum.EasingStyle.Quart)
			changed:Fire(true)
		end,
		Close = function()
			if not open then return end
			open, token = false, token + 1
			local mine = token
			W.Sound("Swish", 0.16, 0.95)
			W.Tween(root, 0.2, { GroupTransparency = 1 }, Enum.EasingStyle.Sine)
			W.Tween(scale, 0.2, { Scale = scale.Scale * 0.97 })
			task.delay(0.21, function()
				if mine == token then root.Visible = false end
			end)
			changed:Fire(false)
		end,
	}
	return panel
end

return W
