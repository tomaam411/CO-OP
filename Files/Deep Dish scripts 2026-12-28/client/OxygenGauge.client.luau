--!strict
-- OxygenGauge: your breath while diving (server: OxygenServer, Player attribute Oxygen 0..1). A slim vertical bar that
-- floats beside your character, on its left (the fishing power bar uses the right), after the user's reference
-- (2026-11-17). Shown only while you are under water; it empties from the top. Under a quarter it turns red and
-- pulses and the screen edges darken.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UI = require(RS:WaitForChild("UITheme")) :: any

local player = Players.LocalPlayer
local C, new = UI.Color, UI.New
local W, H = 6, 96

local gui = new("ScreenGui", player:WaitForChild("PlayerGui"), { Name = "OxygenGauge", ResetOnSpawn = false, DisplayOrder = 3,
	IgnoreGuiInset = true })
local bar = new("Frame", gui, { AnchorPoint = Vector2.new(0.5, 0.5), Size = UDim2.fromOffset(W, H),
	BackgroundColor3 = C.well, BackgroundTransparency = 1, Visible = false })
new("UICorner", bar, { CornerRadius = UDim.new(0, 2) })
local fill = new("Frame", bar, { AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1), Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = C.cream, BackgroundTransparency = 1 })
new("UICorner", fill, { CornerRadius = UDim.new(0, 2) })

-- low air: the screen edges close in, dark blue (gradients that do a job: they leave the middle clear)
local vignette = new("Frame", gui, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(4, 10, 22), BackgroundTransparency = 1,
	Active = false })
new("UIGradient", vignette, { Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(0.25, 1),
	NumberSequenceKeypoint.new(0.75, 1), NumberSequenceKeypoint.new(1, 0) }) })
local vignette2 = vignette:Clone()
vignette2.UIGradient.Rotation = 90
vignette2.Parent = gui

local shown, last, rising = 0, 1, false
RunService.RenderStepped:Connect(function(dt: number)
	local o = player:GetAttribute("Oxygen")
	local oxygen = typeof(o) == "number" and o or 1
	-- under water = the breath is being used: below full and not on its way back up
	if oxygen > last then rising = true elseif oxygen < last then rising = false end
	local under = oxygen < 0.995 and not rising
	last = oxygen
	shown += ((under and 1 or 0) - shown) * (1 - math.exp(-(under and 8 or 5) * dt))
	local cam = workspace.CurrentCamera
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local at, onScreen = Vector3.zero, false
	if cam and root and root:IsA("BasePart") then
		at, onScreen = cam:WorldToViewportPoint(root.Position - cam.CFrame.RightVector * 2.6 + Vector3.new(0, 0.9, 0))
	end
	bar.Visible = shown > 0.02 and onScreen
	if bar.Visible then
		bar.Position = UDim2.fromOffset(at.X, at.Y)
		local low = oxygen < 0.25
		local pulse = low and (0.55 + 0.45 * math.sin(os.clock() * 9)) or 1
		bar.BackgroundTransparency = 1 - 0.7 * shown
		fill.Size = UDim2.fromScale(1, math.clamp(oxygen, 0, 1))
		fill.BackgroundColor3 = low and C.buoy or C.cream
		fill.BackgroundTransparency = 1 - shown * pulse
	end
	local dark = oxygen < 0.25 and (0.25 - oxygen) / 0.25 or 0
	vignette.BackgroundTransparency = 1 - dark * 0.6
	vignette2.BackgroundTransparency = 1 - dark * 0.6
end)
