-- TreasureMapMenu: opens the unrolling treasure map (ReplicatedStorage.TreasureMap) with the M key or the Map button.
-- Other scripts: PlayerGui.TreasureMap.SetOpen:Fire(true / false). Only one big menu is open at a time.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")

local UI = require(RS:WaitForChild("UITheme"))
local TreasureMap = require(RS:WaitForChild("TreasureMap"))
local C, F, new = UI.Color, UI.Font, UI.New
local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

local gui = new("ScreenGui", nil, { Name = "TreasureMap", ResetOnSpawn = false, DisplayOrder = 7, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })

-- Round compass button in the top bar. The hand points at the way your character faces (N = world -Z, E = +X);
-- hovering gives it a swing, like a compass that was just picked up, and the caption names the heading.
local tab, tip = UI.TopButton("Map", 3, "Map (M)")
do
	-- Same 30 px dial in the same 44 px button (2026-11-18 finer face): a bezel ring inside the rim, 16 marks (cardinals
	-- long, intercardinals medium, the rest faint), a red dot at north, a tapered needle on a round hub.
	-- Hovering swings the needle (below) and lights the bezel.
	local P = C.cream
	local RED = Color3.fromRGB(196, 74, 50)
	local ring = new("Frame", tab, { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(30, 30) })
	new("UICorner", ring, { CornerRadius = UDim.new(0.5, 0) })
	UI.Stroke(ring, P, 0, 1.5)
	local bezel = new("Frame", tab, { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(21, 21) })
	new("UICorner", bezel, { CornerRadius = UDim.new(0.5, 0) })
	local bezelStroke = UI.Stroke(bezel, P, 0.65, 1)
	for i = 0, 15 do
		local a = math.rad(i * 22.5)
		local cardinal, inter = i % 4 == 0, i % 4 == 2
		local r0 = cardinal and 9.5 or (inter and 11.5 or 13)
		UI.Line(tab, 22 + math.sin(a) * r0, 22 - math.cos(a) * r0, 22 + math.sin(a) * 15, 22 - math.cos(a) * 15, P,
			cardinal and 0 or (inter and 0.3 or 0.65), cardinal and 1.5 or 1)
	end
	local north = new("Frame", tab, { BackgroundColor3 = RED, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(22, 7), Size = UDim2.fromOffset(4, 4) })
	new("UICorner", north, { CornerRadius = UDim.new(0.5, 0) })
	local hand = new("Frame", tab, { Name = "Hand", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) })
	-- tapered needle: a broad base and a narrow point on each half
	new("Frame", hand, { BackgroundColor3 = RED, AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.fromOffset(22, 22), Size = UDim2.fromOffset(3, 6) })
	new("Frame", hand, { BackgroundColor3 = RED, AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.fromOffset(22, 16), Size = UDim2.fromOffset(1.6, 5) })
	new("Frame", hand, { BackgroundColor3 = C.soft, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.fromOffset(22, 22), Size = UDim2.fromOffset(3, 5) })
	new("Frame", hand, { BackgroundColor3 = C.soft, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.fromOffset(22, 27), Size = UDim2.fromOffset(1.6, 3) })
	local hub = new("Frame", hand, { BackgroundColor3 = P, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(22, 22), Size = UDim2.fromOffset(5, 5) })
	new("UICorner", hub, { CornerRadius = UDim.new(0.5, 0) })
	new("Frame", hub, { BackgroundColor3 = C.well, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(2, 2) })
	local glint = TweenInfo.new(0.2, Enum.EasingStyle.Quad)
	tab.MouseEnter:Connect(function() game:GetService("TweenService"):Create(bezelStroke, glint, { Transparency = 0.1 }):Play() end)
	tab.MouseLeave:Connect(function() game:GetService("TweenService"):Create(bezelStroke, glint, { Transparency = 0.65 }):Play() end)

	local NAMES = { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }
	local shown, swingT = 0, -math.huge   -- +huge made the swing term NaN, so the hand was invisible until the first hover
	tab.MouseEnter:Connect(function() swingT = os.clock() end)
	game:GetService("RunService").RenderStepped:Connect(function(dt)
		local char = Players.LocalPlayer.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		local look = (root and root.CFrame or workspace.CurrentCamera.CFrame).LookVector
		local heading = math.deg(math.atan2(look.X, -look.Z))                 -- 0 = north, 90 = east
		shown += ((heading - shown + 180) % 360 - 180) * math.min(dt * 6, 1)   -- turn the short way round
		local s = os.clock() - swingT
		hand.Rotation = shown + (s < 1.5 and 55 * math.exp(-3.5 * s) * math.cos(11 * s) or 0)
		if tip.Visible then tip.Text = "Map (M), facing " .. NAMES[math.floor((heading % 360) / 45 + 0.5) % 8 + 1] end
	end)
end

local map = TreasureMap.new(gui, { Sheet = TreasureMap.Images.MenuSheet, ImgH = 592 })
local prepareChart = require(script.Parent:WaitForChild("ChartView"))(map)

local function setOpen(v)
	if v then
		UI.CloseOthers("TreasureMap")
		prepareChart()
	end
	map.SetOpen(v)
	UI.MenuShown("TreasureMap", v == true)   -- a phone: the HUD steps aside (UITheme)
end
local setOpenEvent = new("BindableEvent", gui, { Name = "SetOpen" })
setOpenEvent.Event:Connect(setOpen)

tab.Activated:Connect(function() setOpen(not map.IsOpen()) end)
UIS.InputBegan:Connect(function(input, processed)
	if processed or UIS:GetFocusedTextBox() then return end
	if input.KeyCode == Enum.KeyCode.M then setOpen(not map.IsOpen()) end
end)

-- a boat, admin or rod-rack menu opening rolls the map up
task.spawn(function()
	for _, path in { { "BoatMenu", "Shipwright" }, { "AdminPanel", "Harbourmaster" }, { "RodRack", "Rack" } } do
		task.spawn(function()
			local other = playerGui:WaitForChild(path[1], 30)
			local scroll = other and other:WaitForChild(path[2], 30)
			if not scroll then return end
			scroll:GetPropertyChangedSignal("Visible"):Connect(function()
				if scroll.Visible and map.IsOpen() then
					map.SetOpen(false)
					UI.MenuShown("TreasureMap", false)
				end
			end)
		end)
	end
end)

gui.Parent = playerGui
