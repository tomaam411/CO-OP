--!strict
-- PromptUI: our own look for every "E" prompt (ProximityPrompt) in the world. 2026-12-04, the user: "make custom e gui"
-- (vault "NPCs & Dialogue"). Each prompt is switched to Style Custom on this client, so no server script (and no cooking
-- file) changes, and drawn here as a small key cap (the key, "Tap" on a touch screen, the button on a gamepad) and one
-- line beside it: the action, then quietly what it is about when that says something ("Take order  Table 3"). No panel.
-- The key goes down when the prompt fires. A click or a tap on it presses the prompt (InputHoldBegin / End), like
-- Roblox's own.
-- shortcut: no hold ring (only Rename restaurant has a HoldDuration, 0.3 s); draw one on PromptButtonHoldBegan if more get one.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local PPS = game:GetService("ProximityPromptService")
local UIS = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local UI = require(RS:WaitForChild("UITheme")) :: any
local C = UI.Color
local new = UI.New
local pgui = Players.LocalPlayer:WaitForChild("PlayerGui")

-- object names that only repeat what you stand at: not shown
local PLAIN = { Kitchen = true, Diner = true, Sign = true, ["FISH & DINE"] = true }
local K = UI.IsPhone() and 1.15 or 1   -- a phone: a bigger tap target
local function s(n: number): number return math.floor(n * K + 0.5) end
local CAP, DEPTH = s(32), s(3)          -- key cap size, how far it travels when pressed
local QUART = Enum.EasingStyle.Quart

-- every prompt draws through here
local function adopt(d: Instance)
	if d:IsA("ProximityPrompt") then d.Style = Enum.ProximityPromptStyle.Custom end
end
for _, d in workspace:GetDescendants() do adopt(d) end
workspace.DescendantAdded:Connect(adopt)

-- 2026-12-14 phone: where each finger first touched (Roblox keeps one InputObject per touch for its whole life), so a lift
-- on a prompt counts as a tap only if that finger started within TAP_SLOP px of where it lifts
local TAP_SLOP = 16
local touchFrom: { [InputObject]: Vector3 } = {}
UIS.TouchStarted:Connect(function(io: InputObject) touchFrom[io] = io.Position end)
UIS.TouchEnded:Connect(function(io: InputObject)   -- dropped a beat later, after the button's InputEnded has read it
	task.delay(0.5, function() if touchFrom[io] and io.UserInputState == Enum.UserInputState.End then touchFrom[io] = nil end end)
end)
local function isTap(io: InputObject): boolean
	local from = touchFrom[io]
	return from ~= nil and (io.Position - from).Magnitude <= TAP_SLOP
end

local function tween(o: Instance, t: number, props: { [string]: any }, style: Enum.EasingStyle?): Tween
	local tw = TweenService:Create(o, TweenInfo.new(t, style or Enum.EasingStyle.Quad, Enum.EasingDirection.Out), props)
	tw:Play()
	return tw
end

local function keyText(p: ProximityPrompt, input: Enum.ProximityPromptInputType): string
	if input == Enum.ProximityPromptInputType.Touch then return "Tap" end
	if input == Enum.ProximityPromptInputType.Gamepad then return (p.GamepadKeyCode.Name:gsub("^Button", "")) end
	local str = UIS:GetStringForKeyCode(p.KeyboardKeyCode)
	return str ~= "" and string.upper(str) or p.KeyboardKeyCode.Name   -- (a letter key, as printed on it)
end

-- fixed sizes: AutomaticSize measured 34 px for every label inside this billboard
local function text(parent: Instance, size: number): TextLabel
	return new("TextLabel", parent, { BackgroundTransparency = 1, Font = UI.Font.Label, TextSize = size, TextColor3 = C.cream, Size = UDim2.fromScale(1, 1),
		TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd })
end

local function escape(str: string): string   -- RichText: names can hold & and <
	return (str:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

type Shown = { gui: BillboardGui, group: CanvasGroup, keyScale: UIScale, face: Frame, words: Frame,
	conns: { RBXScriptConnection } }
local shown: { [ProximityPrompt]: Shown } = {}

local function hide(p: ProximityPrompt)
	local st = shown[p]
	if not st then return end
	shown[p] = nil
	for _, c in st.conns do c:Disconnect() end
	tween(st.group, 0.12, { GroupTransparency = 1 })
	tween(st.keyScale, 0.12, { Scale = 0.85 })
	task.delay(0.14, function() st.gui:Destroy() end)
end

local function press(st: Shown)
	tween(st.face, 0.05, { Position = UDim2.fromOffset(0, DEPTH) })
	task.delay(0.08, function() tween(st.face, 0.16, { Position = UDim2.new() }) end)
end

local function show(p: ProximityPrompt, input: Enum.ProximityPromptInputType)
	hide(p)
	local at = p.Parent
	if at and at:IsA("Model") then at = at.PrimaryPart end
	if not at then return end
	-- the key cap sits on the prompt's point, the words run to its right
	local W, H = s(400), s(60)
	local gui = new("BillboardGui", nil, { Name = "Prompt_" .. p.ActionText, Adornee = at, AlwaysOnTop = true, LightInfluence = 0,
		ResetOnSpawn = false, Active = true, Size = UDim2.fromOffset(W, H), SizeOffset = Vector2.new(0.5 - CAP / (2 * W), 0) })
	local group = new("CanvasGroup", gui, { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), GroupTransparency = 1 })

	-- the key cap: a dark side under a face that travels down onto it; scaled from its centre
	local slot = new("Frame", group, { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, (H - CAP - DEPTH) // 2),
		Size = UDim2.fromOffset(CAP, CAP + DEPTH) })
	local keyF = new("Frame", slot, { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(1, 1) })
	local keyScale = new("UIScale", keyF, { Scale = 0.85 })
	local side = new("Frame", keyF, { BackgroundColor3 = C.lip, Position = UDim2.fromOffset(0, DEPTH), Size = UDim2.fromOffset(CAP, CAP) })
	new("UICorner", side, { CornerRadius = UDim.new(0, 5) })
	local face = new("Frame", keyF, { BackgroundColor3 = C.raised, Size = UDim2.fromOffset(CAP, CAP), ZIndex = 2 })
	new("UICorner", face, { CornerRadius = UDim.new(0, 5) })
	local k = keyText(p, input)
	local key = text(face, #k > 1 and s(14) or s(19))
	key.Text, key.TextXAlignment, key.ZIndex = k, Enum.TextXAlignment.Center, 3

	local wx = CAP + s(10)
	local words = new("Frame", group, { BackgroundTransparency = 1, Position = UDim2.fromOffset(wx + s(6), 0), Size = UDim2.new(1, -wx, 1, 0) })
	local line = text(words, s(19))
	line.RichText, line.TextStrokeColor3, line.TextStrokeTransparency = true, C.well, 0.35
	local function fill()
		local action, about = p.ActionText ~= "" and p.ActionText or "Interact", p.ObjectText
		line.Text = escape(action)
		if about ~= "" and not PLAIN[about] and action ~= "Rename restaurant" then
			line.Text ..= string.format('  <font color="#%s" size="%d">%s</font>', C.soft:ToHex(), s(17), escape(about))
		end
	end
	fill()

	-- a click (if the prompt allows it) or a tap presses the prompt
	local hit = new("TextButton", gui, { BackgroundTransparency = 1, Text = "", Size = UDim2.new(0, s(260), 1, 0), ZIndex = 10 })
	local down = false
	local st: Shown = { gui = gui, group = group, keyScale = keyScale, face = face, words = words, conns = {} }
	table.insert(st.conns, hit.InputBegan:Connect(function(io: InputObject)
		if io.UserInputType == Enum.UserInputType.MouseButton1 and p.ClickablePrompt then
			down = true
			p:InputHoldBegin()
		end
	end))
	table.insert(st.conns, hit.InputEnded:Connect(function(io: InputObject)
		local t = io.UserInputType
		if down and t == Enum.UserInputType.MouseButton1 then
			down = false
			p:InputHoldEnd()
		elseif t == Enum.UserInputType.Touch and isTap(io) then
			-- 2026-12-14 phone: a touch presses only on lift, and only if it began right here and barely moved; it used to
			-- press on InputBegan, so a camera-turning thumb that slid over the prompt (or the prompt over it) took the order
			p:InputHoldBegin()
			-- 2026-12-14: a hold prompt (Rename restaurant, 0.3 s) is held for it after the tap, or it never completes
			if p.HoldDuration > 0 then
				task.delay(p.HoldDuration + 0.05, function() p:InputHoldEnd() end)
			else
				p:InputHoldEnd()
			end
		end
	end))
	table.insert(st.conns, p:GetPropertyChangedSignal("ActionText"):Connect(fill))
	table.insert(st.conns, p:GetPropertyChangedSignal("ObjectText"):Connect(fill))
	shown[p] = st
	gui.Parent = pgui

	tween(group, 0.16, { GroupTransparency = 0 })
	tween(keyScale, 0.2, { Scale = 1 }, QUART)
	tween(words, 0.25, { Position = UDim2.fromOffset(wx, 0) }, QUART)
end

PPS.PromptShown:Connect(function(p: ProximityPrompt, input: Enum.ProximityPromptInputType)
	if p.Style == Enum.ProximityPromptStyle.Custom then show(p, input) end
end)
PPS.PromptHidden:Connect(hide)
PPS.PromptTriggered:Connect(function(p: ProximityPrompt)
	local st = shown[p]
	if st then press(st) end
end)
