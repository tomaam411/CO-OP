--!strict
-- GrabMinigame: a big hostile fish has you in its jaws and is dragging you down (server: FishSpawner sets the Player
-- attribute Grabbed = server time the grip ends by itself). Break free: click the circles as they appear, one at a
-- time. Each has a ring closing in on it; click any time before the circle moves on. Five hits and the server lets you
-- go (remote FishGrab "Free"). Kept simple on purpose (the user, 2026-11-17): no penalty for a miss, it only costs time.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UI = require(RS:WaitForChild("UITheme")) :: any
local remote = RS:WaitForChild("FishGrab") :: RemoteEvent

local player = Players.LocalPlayer
local C, new = UI.Color, UI.New
local NEED = 5          -- circles to hit
local SIZE = 86         -- px, circle diameter
local CLOSE = 1.1       -- s for the ring to close on the circle
local LINGER = 0.7      -- s the circle stays after that before it moves on

local gui = new("ScreenGui", player:WaitForChild("PlayerGui"), { Name = "GrabMinigame", ResetOnSpawn = false, DisplayOrder = 8,
	IgnoreGuiInset = true, Enabled = false })
local title = UI.Label(gui, "Break free", 24, C.cream, UI.Font.Title, { AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 96), Size = UDim2.fromOffset(300, 30), TextXAlignment = Enum.TextXAlignment.Center })
title.TextStrokeColor3, title.TextStrokeTransparency = C.well, 0.3
local pipRow = new("Frame", gui, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 128),
	Size = UDim2.fromOffset(NEED * 18 - 6, 12), BackgroundTransparency = 1 })
local pips: { Frame } = {}
for i = 1, NEED do
	local p = new("Frame", pipRow, { Position = UDim2.fromOffset((i - 1) * 18, 0), Size = UDim2.fromOffset(12, 12), BackgroundColor3 = C.cream,
		BackgroundTransparency = 1 })
	new("UICorner", p, { CornerRadius = UDim.new(0.5, 0) })
	UI.Stroke(p, C.cream, 0, 1.5)
	pips[i] = p
end

-- the circle: a round button with its number, and the ring that closes in on it
local circle = new("TextButton", gui, { Name = "Circle", Text = "", AutoButtonColor = false, AnchorPoint = Vector2.new(0.5, 0.5),
	Size = UDim2.fromOffset(SIZE, SIZE), BackgroundColor3 = C.well, BackgroundTransparency = 0.3, Modal = true, Visible = false })
new("UICorner", circle, { CornerRadius = UDim.new(0.5, 0) })
UI.Stroke(circle, C.cream, 0, 2)
local circleScale = new("UIScale", circle, {})
local number = UI.Label(circle, "1", 32, C.cream, UI.Font.Label, { Size = UDim2.fromScale(1, 1), TextXAlignment = Enum.TextXAlignment.Center })
local ring = new("Frame", gui, { Name = "Ring", AnchorPoint = Vector2.new(0.5, 0.5), BackgroundTransparency = 1, Active = false, Visible = false })
new("UICorner", ring, { CornerRadius = UDim.new(0.5, 0) })
local ringStroke = UI.Stroke(ring, C.cream, 0.1, 2)

local hits, bornAt, active, freed = 0, 0, false, false
local at = Vector2.new(0.5, 0.5)
local rng = Random.new()

local function place()
	local nextAt = at
	for _ = 1, 12 do   -- somewhere in the middle of the screen, not on top of the last one
		nextAt = Vector2.new(rng:NextNumber(0.24, 0.76), rng:NextNumber(0.3, 0.7))
		if (nextAt - at).Magnitude > 0.2 then break end
	end
	at = nextAt
	bornAt = os.clock()
	circle.Position = UDim2.fromScale(at.X, at.Y)
	ring.Position = circle.Position
	number.Text = tostring(hits + 1)
	circle.Visible, ring.Visible = true, true
	circleScale.Scale = 0.85
	TweenService:Create(circleScale, TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 1 }):Play()
end

local function stop()
	active = false
	gui.Enabled = false
	circle.Visible, ring.Visible = false, false
end

local function start()
	hits, freed, active = 0, false, true
	for _, p in pips do p.BackgroundTransparency = 1 end
	title.Visible = true
	gui.Enabled = true
	place()
end

circle.Activated:Connect(function()
	if not active or freed or not circle.Visible then return end
	hits += 1
	title.Visible = false   -- understood: only the pips stay
	pips[hits].BackgroundTransparency = 0
	circle.Visible, ring.Visible = false, false
	if hits >= NEED then
		freed = true
		remote:FireServer("Free")
		task.delay(0.6, function()   -- the server clears Grabbed; this only covers a lost message
			if freed and active then stop() end
		end)
	else
		task.delay(0.12, function()
			if active and not freed then place() end
		end)
	end
end)

RunService.RenderStepped:Connect(function()
	local grabbed = player:GetAttribute("Grabbed")
	local on = typeof(grabbed) == "number" and grabbed > workspace:GetServerTimeNow()
	if on and not active and not freed then
		start()
	elseif not on then
		if active then stop() end
		freed = false
	end
	if not active or not ring.Visible then return end
	local age = os.clock() - bornAt
	if age > CLOSE + LINGER then   -- missed: it simply moves on
		place()
		return
	end
	local k = math.clamp(age / CLOSE, 0, 1)
	local d = SIZE * (2.6 - 1.6 * k)
	ring.Size = UDim2.fromOffset(d, d)
	ringStroke.Transparency = 0.1 + 0.5 * (1 - k)
end)
