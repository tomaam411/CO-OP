--!strict
-- EconomyHUD: level, XP and coins in the bottom-right corner (bare text: "Level N", a thin XP line, the coins with a
-- little pile-of-coins icon; moved 2026-11-24 on the user's request), and the reward notices at the top
-- right (level-ups, discoveries, milestones, quest-board progress). The Ledger window (contracts / levels / milestones)
-- was removed on the user's request. Vault "Economy & Progression". The server owns every number; this only shows them.
-- Notices are quiet corner toasts; the two the user asked for in the middle (2026-12-06): a first discovery (name top
-- centre + its XP) and a level-up (XP bar + level number, the user's sketch).
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")

local UI = require(RS:WaitForChild("UITheme")) :: any
local Econ = require(RS:WaitForChild("EconomyConfig")) :: any
local Sfx = require(RS:WaitForChild("Sfx")) :: any
local Icons = require(RS:WaitForChild("WeatherIcons")) :: any
local Ocean = require(RS:WaitForChild("OceanCore")) :: any
local request = RS:WaitForChild(Econ.Remote) :: RemoteFunction
local push = RS:WaitForChild(Econ.Push) :: RemoteEvent

local player = Players.LocalPlayer
local C, new = UI.Color, UI.New
local SOUND = { Level = "rbxassetid://94621999816432", Reward = "rbxassetid://9125485591", Stamp = "rbxassetid://9113573976" }   -- Level = soft crystal chime (ElevenLabs, assets/audio/levelup, 2026-12-06; was a brass bell), Stamp = QuestBoard's thud, Reward = desk bell

local state: { [string]: any } = { XP = 0, Found = {}, Claimed = {}, Now = os.time() }

local function fmt(n: number): string   -- 42727 -> "42,727"
	local s = tostring(math.floor(n))
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (out:gsub("^,", ""))
end

local function play(id: string, vol: number)
	local s = Instance.new("Sound")
	s.SoundId, s.Volume = id, vol
	s.Parent = SoundService
	SoundService:PlayLocalSound(s)
	Debris:AddItem(s, 8)
end

-- ================================================================ HUD (bottom right, 2026-11-24)
-- The user: "put money and level in to the right down corner", then "rework it", "make it more simple", "make more coins
-- icon". So: two lines of text with a thin XP line between them, and a little pile of coins beside the balance.
--   Level 18
--   ────────          the XP line (yellow on a dark track)
--   21,045 [coins]
-- No box: a dark text outline keeps it readable. It slides up while the boat's buttons share the corner (BoatHUD.Panel).
local gui = new("ScreenGui", nil, { Name = "EconomyHUD", ResetOnSpawn = false, DisplayOrder = 6, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
local BASE_Y = -12
local hud = new("Frame", gui, { Name = "Hud", BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 1),
	Position = UDim2.new(1, -18, 1, BASE_Y), Size = UDim2.fromOffset(240, 80) })   -- a Frame: clicks pass through to the world
local function shadowed(l: TextLabel): TextLabel
	l.TextStrokeColor3, l.TextStrokeTransparency = C.well, 0.35
	return l
end
local RIGHT = Enum.TextXAlignment.Right

local levelL = shadowed(UI.Label(hud, "Level 1", 20, C.soft, UI.Font.Label, { Name = "Level", Position = UDim2.fromOffset(0, 6), Size = UDim2.new(1, 0, 0, 22),
	TextXAlignment = RIGHT }))
local track = new("Frame", hud, { Name = "XP", BackgroundColor3 = C.well, BackgroundTransparency = 0.25, AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, 0, 0, 32), Size = UDim2.fromOffset(120, 4) })
local fill = new("Frame", track, { BackgroundColor3 = C.lamp, Size = UDim2.fromScale(0, 1) })

local coinsL = shadowed(UI.Label(hud, "0", 32, C.cream, UI.Font.Label, { Name = "Coins", Position = UDim2.fromOffset(0, 40),
	Size = UDim2.new(1, -42, 0, 36), TextXAlignment = RIGHT }))
-- the coins icon: a short stack, and one coin standing in front of it
local icon = new("Frame", hud, { Name = "CoinsIcon", BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 43),
	Size = UDim2.fromOffset(34, 30) })
local EDGE = C.lampLip
-- each coin carries a white "Shine" layer, invisible except for a narrow diagonal band its gradient slides across (the hover
-- shine the user asked for: the gradient is a moving mask, nothing shows at rest)
local shines: { UIGradient } = {}
local function addShine(coinF: Frame)
	local sh = new("Frame", coinF, { Name = "Shine", BackgroundColor3 = Color3.new(1, 1, 1), BackgroundTransparency = 0, Size = UDim2.fromScale(1, 1),
		Visible = false, ZIndex = coinF.ZIndex + 1 })
	new("UICorner", sh, { CornerRadius = UDim.new(1, 0) })
	local g = new("UIGradient", sh, { Rotation = 25, Offset = Vector2.new(-1, 0), Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.4, 1), NumberSequenceKeypoint.new(0.5, 0.15),
		NumberSequenceKeypoint.new(0.6, 1), NumberSequenceKeypoint.new(1, 1) }) })
	table.insert(shines, g)
end
for i = 0, 3 do   -- the stack, bottom to top, each coin seen edge-on
	local c = new("Frame", icon, { BackgroundColor3 = C.lamp, Position = UDim2.fromOffset(12, 22 - i * 5),
		Size = UDim2.fromOffset(22, 7) })
	new("UICorner", c, { CornerRadius = UDim.new(1, 0) })
	UI.Stroke(c, EDGE, 0, 1)
	addShine(c)
end
local front = new("Frame", icon, { BackgroundColor3 = C.lamp, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(9, 19),
	Size = UDim2.fromOffset(18, 18), ZIndex = 2 })
new("UICorner", front, { CornerRadius = UDim.new(1, 0) })
UI.Stroke(front, EDGE, 0, 1)
local ring = new("Frame", front, { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(10, 10) })
new("UICorner", ring, { CornerRadius = UDim.new(1, 0) })
UI.Stroke(ring, EDGE, 0, 1)
addShine(front)
local iconScale = new("UIScale", icon)

-- hover the icon: only a shine. A glint sweeps across the coins, the front one first, then up the stack, again every
-- 1.3 s while hovered; leaving hides it (nothing moves). The user: "make the coins only shine when you hover over them".
local shineOn = false
local shineRun = 0
local SWEEP = TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
local function sweep()
	local order = { shines[#shines], shines[1], shines[2], shines[3], shines[4] }   -- the front coin, then the stack bottom to top
	for i, g in order do
		task.delay((i - 1) * 0.07, function()
			if not shineOn then return end
			local sh = g.Parent :: Frame
			sh.Visible = true
			g.Offset = Vector2.new(-1, 0)
			TweenService:Create(g, SWEEP, { Offset = Vector2.new(1, 0) }):Play()
		end)
	end
end
icon.MouseEnter:Connect(function()
	shineOn = true
	shineRun += 1
	local mine = shineRun
	task.spawn(function()
		while shineOn and mine == shineRun do
			sweep()
			task.wait(1.3)
		end
	end)
end)
icon.MouseLeave:Connect(function()
	shineOn = false
	for _, g in shines do (g.Parent :: Frame).Visible = false end
end)

-- the +coins / +XP drift up out of the corner
local popups = new("Frame", hud, { Name = "Popups", BackgroundTransparency = 1, Position = UDim2.fromOffset(0, -76), Size = UDim2.new(1, 0, 0, 20) })
-- a phone (2026-12-01): the jump button owns the bottom-right corner, so the level and coins sit top right under the top
-- bar, smaller, with their +coins popups rising out from under them
local PHONE = UI.IsPhone()
if PHONE then
	hud.AnchorPoint, hud.Position = Vector2.new(1, 0), UDim2.new(1, -10, 0, 2)
	new("UIScale", hud, { Scale = 0.72 })
	popups.Position = UDim2.fromOffset(0, 92)
end

-- the sky at a glance, over the level (2026-12-29, the user's picture): the weather, the time of day, and where the wind
-- blows on your screen. A clear sky shows only the sun or the moon.
do
	local SIZE, STEP = 30, 38
	local sky = new("Frame", hud, { Name = "Sky", BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0),
		Position = if PHONE then UDim2.new(1, -134, 0, 2) else UDim2.new(1, 4, 0, -32), Size = UDim2.fromOffset(STEP * 3, SIZE) })
	local function glyph(slot: number): (ImageLabel, ImageLabel)   -- slot 0 = rightmost
		local at = UDim2.new(1, -slot * STEP - SIZE / 2, 0.5, 0)
		local shade = Icons.New(sky, "smudge", { AnchorPoint = Vector2.new(0.5, 0.5), Position = at, Size = UDim2.fromOffset(SIZE * 2.1, SIZE * 2.1),
			ImageColor3 = C.well, ImageTransparency = 0.45 })
		return Icons.New(sky, "sun", { AnchorPoint = Vector2.new(0.5, 0.5), Position = at, Size = UDim2.fromOffset(SIZE, SIZE), ZIndex = 2 }), shade
	end
	local windI, timeI = (glyph(0)), (glyph(1))
	local stateI, smudge = glyph(2)
	windI.Name, timeI.Name, stateI.Name = "Wind", "Time", "Weather"
	Icons.Set(windI, "arrow")
	local weather = RS:WaitForChild("Weather")
	local function draw()
		-- State changes only once a change of weather is over; the icon turns halfway
		local coming = (weather:GetAttribute("Transition") or 0) > 0.5
		local name = Icons.State[weather:GetAttribute(coming and "NextState" or "State") or ""]
		stateI.Visible, smudge.Visible = name ~= nil, name ~= nil
		if name then Icons.Set(stateI, name) end
		local h = Lighting.ClockTime
		Icons.Set(timeI, if h < 5.5 or h >= 18.8 then "moon" elseif h < 7.5 or h >= 17 then "halfsun" else "sun")
	end
	draw()
	weather:GetAttributeChangedSignal("State"):Connect(draw)
	task.spawn(function() while true do task.wait(2) draw() end end)
	RunService.RenderStepped:Connect(function()
		local cam = workspace.CurrentCamera
		if not cam or not gui.Enabled then return end
		local w = Ocean.GetWindAt(cam.CFrame.Position)
		local look = cam.CFrame.LookVector
		windI.Rotation = math.deg(math.atan2(w.Z, w.X) - math.atan2(look.Z, look.X))   -- up = blowing away from you
		windI.ImageTransparency = 0.6 - 0.6 * math.clamp(w.Magnitude / 16, 0, 1)   -- faint in a calm
	end)
end
local function popup(text: string, color: Color3, y: number)
	local l = shadowed(UI.Label(popups, text, 20, color, UI.Font.Label, { Position = UDim2.fromOffset(0, y), Size = UDim2.new(1, 0, 0, 20),
		TextXAlignment = RIGHT }))
	TweenService:Create(l, TweenInfo.new(1.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Position = UDim2.fromOffset(0, y - 18), TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
	Debris:AddItem(l, 1.7)
end

local function showXP()
	local xp = player:GetAttribute("XP")
	xp = typeof(xp) == "number" and xp or state.XP or 0
	local level, into, need = Econ.LevelOf(xp)
	levelL.Text = "Level " .. level
	TweenService:Create(fill, TweenInfo.new(0.45, Enum.EasingStyle.Quart, Enum.EasingDirection.Out),
		{ Size = UDim2.fromScale(math.clamp(into / need, 0, 1), 1) }):Play()
end

-- coins earned fly to the counter (2026-12-06, vault "Game Feel Overhaul Plan" U2): a few round coins rise out of your
-- character and arc into the icon, each one a tick; the balance starts rolling as the first lands. More money, more coins
-- (2 to 8). Spent money just rolls down.
local GuiService = game:GetService("GuiService")
local function coinStart(): Vector2
	local cam = workspace.CurrentCamera
	-- money just picked up off a table (TableCoins / CustomerServer CollectCoins): the coins fly from the pile instead
	local from, at = player:GetAttribute("CoinFrom"), player:GetAttribute("CoinFromAt")
	if cam and typeof(from) == "Vector3" and typeof(at) == "number" and math.abs(workspace:GetServerTimeNow() - at) <= 1.5 then
		local v = cam:WorldToViewportPoint(from)
		if v.Z > 0 then   -- behind the camera the projection is mirrored: use the head below
			local vp = cam.ViewportSize
			return Vector2.new(math.clamp(v.X, 16, vp.X - 16), math.clamp(v.Y, 16, vp.Y - 16)) - GuiService:GetGuiInset()
		end
	end
	local head = player.Character and player.Character:FindFirstChild("Head")
	if cam and head and head:IsA("BasePart") then
		local v, on = cam:WorldToViewportPoint(head.Position)
		if on then return Vector2.new(v.X, v.Y) - GuiService:GetGuiInset() end
	end
	local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
	return Vector2.new(vp.X * 0.5, vp.Y * 0.55)
end
local function flyCoins(delta: number, landed: () -> ())
	local count = math.clamp(math.floor(math.log10(delta + 1) * 2), 2, 8)
	local from = coinStart()
	local to = icon.AbsolutePosition + icon.AbsoluteSize * 0.5
	local first = true
	for i = 1, count do
		task.delay((i - 1) * 0.06, function()
			local c = new("Frame", gui, { Name = "FlyCoin", AnchorPoint = Vector2.new(0.5, 0.5), BackgroundColor3 = C.lamp,
				Size = UDim2.fromOffset(16, 16), Position = UDim2.fromOffset(from.X, from.Y), ZIndex = 20 })
			new("UICorner", c, { CornerRadius = UDim.new(1, 0) })
			UI.Stroke(c, EDGE, 0, 1)
			local sc = new("UIScale", c, { Scale = 0.3 })
			-- a quadratic arc: out to a side and up first (anticipation), then accelerating into the icon
			local side = (i % 2 == 0 and 1 or -1) * (30 + math.random() * 50)
			local mid = from:Lerp(to, 0.3) + Vector2.new(side, -(70 + math.random() * 60))
			local k = new("NumberValue", nil, { Value = 0 })
			k.Changed:Connect(function(t: number)
				local p = from:Lerp(mid, t):Lerp(mid:Lerp(to, t), t)
				c.Position = UDim2.fromOffset(p.X, p.Y)
				sc.Scale = if t < 0.2 then 0.3 + t * 4 else 1.1 - t * 0.45
			end)
			local dur = 0.5 + math.random() * 0.12
			TweenService:Create(k, TweenInfo.new(dur, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Value = 1 }):Play()
			task.delay(dur, function()
				c:Destroy()
				k:Destroy()
				Sfx.Play("Coin", nil, 1, 1 + (i - 1) * 0.035)
				iconScale.Scale = 1.1
				TweenService:Create(iconScale, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 1 }):Play()
				if first then
					first = false
					landed()
				end
			end)
		end)
	end
end

-- coins roll to the new balance; the icon pops on a change
local shownMoney = 0
local roll = Instance.new("NumberValue")
roll.Changed:Connect(function(v: number) coinsL.Text = fmt(v) end)
local lastMoney: number? = nil
local function showCoins()
	local n = player:GetAttribute("Money")
	n = typeof(n) == "number" and n or 0
	if lastMoney and n ~= lastMoney then
		local from, delta = shownMoney, n - lastMoney
		local function rollTo()
			popup((delta > 0 and "+" or "−") .. fmt(math.abs(delta)), delta > 0 and C.leaf or C.buoy, 0)
			roll.Value = from
			TweenService:Create(roll, TweenInfo.new(math.clamp(math.abs(delta) / 400, 0.3, 0.9), Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ Value = n }):Play()
			iconScale.Scale = 1.1
			TweenService:Create(iconScale, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 1 }):Play()
		end
		if delta > 0 then flyCoins(delta, rollTo) else rollTo() end
	else
		coinsL.Text = fmt(n)
	end
	shownMoney, lastMoney = n, n
end
player:GetAttributeChangedSignal("XP"):Connect(showXP)
player:GetAttributeChangedSignal("Money"):Connect(showCoins)
showXP()
showCoins()

-- out of the way of the boat's buttons (BoatHUD.Panel slides into this corner while you sit in a boat)
task.spawn(function()
	if PHONE then return end   -- up in the top-right corner on a phone: nothing to dodge
	local boatGui = player:WaitForChild("PlayerGui"):WaitForChild("BoatHUD", 60)
	local panel = boatGui and boatGui:WaitForChild("Panel", 10)
	if not panel or not panel:IsA("GuiObject") then return end
	local function place()
		local up = panel.Visible and -(panel.AbsoluteSize.Y + 22) or 0
		TweenService:Create(hud, TweenInfo.new(0.45, Enum.EasingStyle.Quart, Enum.EasingDirection.Out),
			{ Position = UDim2.new(1, -18, 1, BASE_Y + up) }):Play()
	end
	panel:GetPropertyChangedSignal("Visible"):Connect(place)
	place()
end)

-- ================================================================ notices (top right)
local stack = new("Frame", gui, { Name = "Notices", BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -18, 0, 64),
	Size = UDim2.fromOffset(300, 400) })
new("UIListLayout", stack, { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder, HorizontalAlignment = Enum.HorizontalAlignment.Right })
if PHONE then   -- under the level and coins
	stack.Position = UDim2.new(1, -10, 0, 60)
	new("UIScale", stack, { Scale = 0.9 })
end
local order = 0
local function notice(title: string, lines: { string }, life: number, big: boolean?, bad: boolean?)
	order += 1
	local slot = new("Frame", stack, { Name = "Notice", BackgroundTransparency = 1, Size = UDim2.fromOffset(300, 0), AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = order })
	local card = new("CanvasGroup", slot, { BackgroundColor3 = C.deck, BackgroundTransparency = UI.GLASS, Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y, Position = UDim2.fromOffset(40, 0), GroupTransparency = 1 })
	new("UICorner", card, { CornerRadius = UDim.new(0, 6) })
	local body = new("Frame", card, { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y })
	new("UICorner", body, { CornerRadius = UDim.new(0, 6) })
	UI.Edge(body).BorderStrokePosition = Enum.BorderStrokePosition.Inner   -- inside the group, so it fades with it
	new("UIPadding", body, { PaddingLeft = UDim.new(0, 14), PaddingRight = UDim.new(0, 14), PaddingTop = UDim.new(0, 10), PaddingBottom = UDim.new(0, 10) })
	new("UIListLayout", body, { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder })
	UI.Label(body, title, big and 21 or 18, bad and C.buoy or C.cream, UI.Font.Title, { Size = UDim2.new(1, 0, 0, big and 26 or 23), LayoutOrder = 1,
		TextWrapped = true, AutomaticSize = Enum.AutomaticSize.Y })
	for i, l in lines do
		UI.Label(body, l, 16, C.soft, UI.Font.Body, { Size = UDim2.new(1, 0, 0, 20), LayoutOrder = 1 + i, TextWrapped = true,
			AutomaticSize = Enum.AutomaticSize.Y })
	end
	local q = TweenInfo.new(0.35, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
	TweenService:Create(card, q, { Position = UDim2.fromOffset(0, 0), GroupTransparency = 0 }):Play()
	task.delay(life, function()
		TweenService:Create(card, TweenInfo.new(0.4, Enum.EasingStyle.Quad), { Position = UDim2.fromOffset(40, 0), GroupTransparency = 1 }):Play()
		task.wait(0.4)
		slot:Destroy()
	end)
	-- never more than four at once: the oldest goes
	local slots = {}
	for _, c in stack:GetChildren() do if c:IsA("Frame") then table.insert(slots, c) end end
	if #slots > 4 then
		table.sort(slots, function(a, b) return a.LayoutOrder < b.LayoutOrder end)
		slots[1]:Destroy()
	end
end

-- ================================================================ one notice queue (2026-12-06, vault "Game Feel Overhaul Plan" U9)
-- Every corner notice goes through here: highest priority first; the same kind within 0.6 s merges into one notice; none
-- shows mid-fight, during a landing, in a cinematic or over a big menu (urgent ones do: the boat bell answers a click); a
-- notice that waited 20 s drops its detail lines; with more than 3 waiting, the lowest fold into one "+N more" line.
-- One sound per notice shown, never per merged item.
type Note = { kind: string, prio: number, title: string, lines: { string }, life: number,
	sound: (() -> ())?, big: boolean?, bad: boolean?, urgent: boolean?, at: number, more: number }
local queue: { Note } = {}
local nextFree = 0
local function busy(): boolean
	local fs = player:GetAttribute("FishState")
	local cam = workspace.CurrentCamera
	return fs == "Fight" or fs == "Land" or player:GetAttribute("OpenMenu") ~= nil
		or (cam ~= nil and cam.CameraType == Enum.CameraType.Scriptable)
end
local function enqueue(n: { [string]: any })
	local now = os.clock()
	for _, q in queue do
		if q.kind == n.kind and now - q.at < 0.6 then   -- merge: one notice, one sound
			for _, l in n.lines or {} do
				if #q.lines < 4 then table.insert(q.lines, l) else q.more += 1 end
			end
			return
		end
	end
	n.lines, n.at, n.more = n.lines or {}, now, 0
	table.insert(queue, n :: any)
end
-- the next notice to show now, or nil (pure: the self-check below drives it)
local function nextNote(q: { Note }, now: number, isBusy: boolean): Note?
	if #q == 0 then return nil end
	table.sort(q, function(a, b) if a.prio ~= b.prio then return a.prio > b.prio end return a.at < b.at end)
	local n = q[1]
	if isBusy and not n.urgent then return nil end
	table.remove(q, 1)
	if now - n.at > 20 then n.lines, n.more, n.life = {}, 0, math.min(n.life, 3.5) end   -- stale: the short form
	if #q > 3 then
		for i = #q, 4, -1 do
			table.remove(q, i)
			n.more += 1
		end
	end
	return n
end
task.spawn(function()
	while true do
		task.wait(0.2)
		if #queue > 0 and os.clock() >= nextFree then
			local n = nextNote(queue, os.clock(), busy())
			if n then
				local lines = n.lines
				if n.more > 0 then lines = table.clone(lines); table.insert(lines, string.format("+%d more", n.more)) end
				notice(n.title, lines, n.life, n.big, n.bad)
				if n.sound then n.sound() end
				nextFree = os.clock() + 0.8
			end
		end
	end
end)
do   -- self-check: priority order, the busy hold, the stale short form and the fold
	local mk = function(kind: string, prio: number, at: number): Note
		return { kind = kind, prio = prio, title = kind, lines = { "x" }, life = 5, at = at, more = 0 }
	end
	local q = { mk("Reward", 2, 0), mk("Milestone", 4, 0) }
	assert(nextNote(q, 1, true) == nil and #q == 2, "[EconomyHUD] busy holds")
	local a = nextNote(q, 1, false)
	assert(a and a.kind == "Milestone", "[EconomyHUD] priority")
	local b = nextNote(q, 30, false)
	assert(b and #b.lines == 0 and b.life == 3.5, "[EconomyHUD] stale")
	q = { mk("A", 1, 0), mk("B", 1, 1), mk("C", 1, 2), mk("D", 1, 3), mk("E", 1, 4), mk("F", 9, 5) }
	local c = nextNote(q, 6, false)
	assert(c and c.kind == "F" and c.more == 2 and #q == 3, "[EconomyHUD] fold")
end

-- ================================================================ discovering a place (2026-12-06, the user's U7 rework)
-- The first time in a place: its name top centre and the XP it gave, nothing else (no coins, no corner notice). Text
-- only, it drops in and fades out over 3 s; two finds at once play one after the other. Later visits keep the quiet
-- island toast.
local discoveredAt: { [string]: number } = {}
local bannerFree = 0
local function discover(place: string, name: string, xp: number)
	discoveredAt[place] = os.clock()
	local delay = math.max(0, bannerFree - os.clock())
	bannerFree = os.clock() + delay + 3.4
	task.delay(delay, function()
		local y = PHONE and 56 or 74
		local f = new("CanvasGroup", gui, { Name = "Discovery", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, y - 10), Size = UDim2.fromOffset(PHONE and 420 or 640, PHONE and 54 or 70), GroupTransparency = 1 })
		new("UIListLayout", f, { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder, HorizontalAlignment = Enum.HorizontalAlignment.Center })
		shadowed(UI.Label(f, name, PHONE and 24 or 32, C.cream, UI.Font.Title, { Size = UDim2.new(1, 0, 0, PHONE and 30 or 40),
			TextXAlignment = Enum.TextXAlignment.Center, LayoutOrder = 1 }))
		if xp > 0 then
			shadowed(UI.Label(f, string.format("+%d XP", xp), PHONE and 17 or 20, C.lamp, UI.Font.Label, { Size = UDim2.new(1, 0, 0, PHONE and 20 or 24),
				TextXAlignment = Enum.TextXAlignment.Center, LayoutOrder = 2 }))
		end
		Sfx.Play("Discover")
		TweenService:Create(f, TweenInfo.new(0.4, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), { Position = UDim2.new(0.5, 0, 0, y) }):Play()
		TweenService:Create(f, TweenInfo.new(0.45, Enum.EasingStyle.Quad), { GroupTransparency = 0 }):Play()
		task.wait(2.6)
		TweenService:Create(f, TweenInfo.new(0.7, Enum.EasingStyle.Quad), { GroupTransparency = 1 }):Play()
		task.wait(0.7)
		f:Destroy()
	end)
end

-- ================================================================ level up (2026-12-06, after the user's sketch)
-- Upper middle of the screen, small and boxless (the user: like the sketch, "a little bit different", not so big): one
-- row, the new level inside a quiet fish outline on the left; on the right "Level up" and the XP that did it over a
-- thin bar, the rank title under it. The bar runs full, the number pops to the new level with the level bell, the bar
-- refills from empty to where you are now; after ~3 s it fades. Waits out a fight, a landing, a menu and a discovery.
local FISH_W, FISH_H = 92, 58
-- a fish outline (lens body, forked tail, nose right) as line points in a w x h box, tilted by rot radians
local function fishPoints(w: number, h: number, rot: number): { Vector2 }
	local cx, cy, L, H = w * 0.58, h * 0.5, w * 0.34, h * 0.3
	local pts = {}
	for i = 0, 16 do
		local a = i / 16 * math.pi * 2
		table.insert(pts, Vector2.new(cx + L * math.cos(a), cy + H * math.sin(a) * (0.78 + 0.22 * math.cos(a))))
	end
	local root = Vector2.new(cx - L * 0.96, cy)   -- the tail, drawn as its own loop off the body's back
	for _, q in { root, Vector2.new(cx - L - w * 0.2, cy - h * 0.3), Vector2.new(cx - L - w * 0.1, cy), Vector2.new(cx - L - w * 0.2, cy + h * 0.3), root } do
		table.insert(pts, q)
	end
	local c, sn, mid = math.cos(rot), math.sin(rot), Vector2.new(w / 2, h / 2)
	for i, q in pts do
		local d = q - mid
		pts[i] = mid + Vector2.new(d.X * c - d.Y * sn, d.X * sn + d.Y * c)
	end
	return pts
end
local lvlRun = 0
local function levelUp(from: number, to: number, title: string?, gain: number?)
	lvlRun += 1
	local mine = lvlRun
	task.spawn(function()
		local waited = 0   -- not over a fight, a landing, a menu or a discovery's name
		while (busy() or os.clock() < bannerFree) and waited < 12 do task.wait(0.2); waited += 0.2 end
		local t = 0   -- the server sends this before the XP attribute: wait for it to reach the new level
		local function xpNow(): number local v = player:GetAttribute("XP"); return if typeof(v) == "number" then v else 0 end
		while (Econ.LevelOf(xpNow())) < to and t < 1.5 do task.wait(0.05); t += 0.05 end
		if mine ~= lvlRun then return end
		local _, into, need = Econ.LevelOf(xpNow())
		local frac1 = math.clamp(into / math.max(need, 1), 0, 1)
		local frac0 = 0
		if gain and gain > 0 then
			local l0, i0, n0 = Econ.LevelOf(math.max(0, xpNow() - gain))
			if l0 == to - 1 or l0 == from then frac0 = math.clamp(i0 / math.max(n0, 1), 0, 1) end
		end
		for _, o in gui:GetChildren() do if o.Name == "LevelUp" then o:Destroy() end end
		local base = if PHONE then 0.88 else 1
		local root = new("CanvasGroup", gui, { Name = "LevelUp", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.27), Size = UDim2.fromOffset(330, 74), GroupTransparency = 1 })
		local sc = new("UIScale", root, { Scale = base * 0.9 })
		local fish = new("Frame", root, { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 8), Size = UDim2.fromOffset(FISH_W, FISH_H) })
		local pts = fishPoints(FISH_W, FISH_H, math.rad(-14))
		for i = 1, #pts - 1 do
			if i ~= 17 then UI.Line(fish, pts[i].X, pts[i].Y, pts[i + 1].X, pts[i + 1].Y, C.mute, 0, 2) end   -- 17 -> 18 = body to tail root: no stroke
		end
		local num = UI.Label(root, tostring(from), 42, C.cream, UI.Font.Label, { Position = UDim2.fromOffset(12, 10), Size = UDim2.fromOffset(FISH_W - 4, FISH_H - 2),
			TextXAlignment = Enum.TextXAlignment.Center, TextStrokeColor3 = C.well, TextStrokeTransparency = 0.35, ZIndex = 3 })
		local numScale = new("UIScale", num, { Scale = 1 })
		local X = FISH_W + 12
		shadowed(UI.Label(root, "Level up", 18, C.cream, UI.Font.Title, { Position = UDim2.fromOffset(X, 12), Size = UDim2.fromOffset(120, 20) }))
		shadowed(UI.Label(root, if gain and gain > 0 then string.format("+%s XP", fmt(gain)) else "", 17, C.lamp, UI.Font.Label,
			{ Position = UDim2.fromOffset(X, 12), Size = UDim2.new(1, -X, 0, 20), TextXAlignment = Enum.TextXAlignment.Right }))
		local track = new("Frame", root, { BackgroundColor3 = C.well, BackgroundTransparency = 0.25,
			Position = UDim2.fromOffset(X, 36), Size = UDim2.new(1, -X, 0, 4) })
		local bar = new("Frame", track, { BackgroundColor3 = C.lamp, Size = UDim2.fromScale(frac0, 1) })
		local titleL = shadowed(UI.Label(root, title or "", 17, C.soft, UI.Font.Body, { Position = UDim2.fromOffset(X, 44), Size = UDim2.fromOffset(200, 20),
			TextTransparency = 1 }))
		local function tw(o: Instance, time: number, props: { [string]: any }, style: Enum.EasingStyle?, dir: Enum.EasingDirection?)
			TweenService:Create(o, TweenInfo.new(time, style or Enum.EasingStyle.Quad, dir or Enum.EasingDirection.Out), props):Play()
		end
		tw(root, 0.25, { GroupTransparency = 0 })
		tw(sc, 0.3, { Scale = base }, Enum.EasingStyle.Quart)
		task.wait(0.25)
		tw(bar, 0.4, { Size = UDim2.fromScale(1, 1) }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)   -- runs full
		task.wait(0.4)
		num.Text = tostring(to)
		play(SOUND.Level, 0.35)
		numScale.Scale = 1.15
		tw(numScale, 0.25, { Scale = 1 })
		tw(titleL, 0.35, { TextTransparency = 0 })
		bar.Size = UDim2.fromScale(0, 1)
		tw(bar, 0.55, { Size = UDim2.fromScale(frac1, 1) }, Enum.EasingStyle.Quart)
		task.wait(2.3)
		if mine ~= lvlRun then root:Destroy(); return end
		tw(root, 0.45, { GroupTransparency = 1 })
		tw(sc, 0.45, { Scale = base * 0.96 })
		task.wait(0.45)
		root:Destroy()
	end)
end
do   -- self-check: the fish outline closes and stays near its box
	local pts = fishPoints(FISH_W, FISH_H, math.rad(-14))
	assert((pts[1] - pts[17]).Magnitude < 0.01 and (pts[18] - pts[#pts]).Magnitude < 0.01, "[EconomyHUD] fish loops")
	for _, q in pts do assert(q.X > -6 and q.X < FISH_W + 6 and q.Y > -6 and q.Y < FISH_H + 6, "[EconomyHUD] fish box") end
end

-- ================================================================ data
local function applyState(s: any)
	if typeof(s) ~= "table" then return end
	state = s
	showXP()
end
push.OnClientEvent:Connect(function(kind: string, data: any)
	if kind == "State" then
		applyState(data)
	elseif kind == "Notice" and typeof(data) == "table" then
		local lines = typeof(data.Lines) == "table" and data.Lines or {}
		if data.Kind == "XP" and typeof(data.N) == "number" then
			popup(string.format("+%d XP", data.N), C.lamp, 20)
		elseif data.Kind == "Level" then   -- the centre level-up (the user's sketch, 2026-12-06): no corner notice
			local to = tonumber(data.To) or 1
			levelUp(tonumber(data.From) or to - 1, to, if data.Title then tostring(data.Title) else nil, tonumber(data.Gain))
		elseif data.Kind == "Reward" then
			enqueue({ kind = "Reward", prio = 2, title = tostring(data.Title or "Reward"), lines = lines, life = 5.5,
				sound = function() play(SOUND.Reward, 0.35) end })
		elseif data.Kind == "Milestone" then   -- R6: one-time milestones, a bigger notice and the bell chord
			enqueue({ kind = "Milestone", prio = 4, title = tostring(data.Title or "Milestone"), lines = lines, life = 7,
				big = true, sound = function() Sfx.Play("Milestone") end })
		elseif data.Kind == "Discover" then   -- the name top centre with its XP; no coins, no corner notice
			discover(tostring(data.Place or ""), tostring(data.Name or data.Place or ""), tonumber(data.XP) or 0)
		elseif data.Kind == "Customer" then   -- restaurant diners (CustomerServer, 2026-12-08): orders, tips, reviews
			enqueue({ kind = "Customer", prio = 2, title = tostring(data.Title or "Diner"), lines = lines,
				bad = not data.Good, life = 5, sound = if data.Good then function() play(SOUND.Reward, 0.2) end else nil })
		elseif data.Kind == "Bell" then   -- the boat bell (BoatServer): no sound, the bell itself rang
			enqueue({ kind = "Bell", prio = 9, urgent = true, title = tostring(data.Title or "Boat"), lines = lines,
				bad = not data.Good, life = 4 })
		elseif data.Kind == "Quest" then   -- quest-board progress (Quests): a goal reached, a job finished
			local done = data.Done == true   -- U4: a job finished away from the board: the stamp's thud
			enqueue({ kind = if done then "QuestDone" else "Quest", prio = 2, title = tostring(data.Title or "Notice"),
				lines = lines, life = 6, sound = if done then function() play(SOUND.Stamp, 0.5) end else function() play(SOUND.Reward, 0.25) end })
		end
	end
end)
player:GetAttributeChangedSignal("Island"):Connect(function()   -- stepping into an island's waters names it
	local id = player:GetAttribute("Island") or ""
	local name = Econ.PlaceName[id]
	if not name then return end
	task.delay(0.5, function()   -- a first visit is named by the discovery text instead
		if os.clock() - (discoveredAt[id] or -99) < 10 then return end
		enqueue({ kind = "Island", prio = 1, title = name, life = 4 })
	end)
end)
-- R2 (2026-12-06): someone else landed a Mythical or better (FishingServer RareCatch broadcast); the pillar is RarePillar
task.spawn(function()
	local rare = RS:WaitForChild("RareCatch", 60)
	if not (rare and rare:IsA("UnreliableRemoteEvent")) then return end
	rare.OnClientEvent:Connect(function(userId: number, fishName: string, rarity: string, _at: Vector3?, crew: boolean?)
		if userId == player.UserId then return end   -- your own catch has its catch line
		local who = Players:GetPlayerByUserId(userId)
		if not who then return end
		enqueue({ kind = "Rare", prio = crew and 2 or 1, title = string.format("%s landed a %s", who.DisplayName, tostring(rarity)),
			lines = if crew then { tostring(fishName), "In your crew" } else { tostring(fishName) }, life = 6 })   -- R7: crew
	end)
end)
task.spawn(function()
	local ok, res, _, s = pcall(function() return request:InvokeServer("State") end)
	if ok and res then applyState(s) end
end)

UI.PhoneHud(gui)
gui.Parent = player:WaitForChild("PlayerGui")
