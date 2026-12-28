--!strict
-- LeaveConfirm (2026-12-10, the user: "sometimes when I try to take an order I hit the door and leave the restaurant;
-- make a gui where you have to confirm"): E at a FISH & DINE room's door (RestaurantDoors) only asks; this small dark
-- window answers. Leave (a click or a tap) starts the trip out; Stay, the cross, Escape or walking away from the door
-- closes it. No key confirms it: the E that opened it by mistake must not also say yes.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")

local UI = require(RS:WaitForChild("UITheme")) :: any
local new = UI.New
local player = Players.LocalPlayer
local ask = RS:WaitForChild("RestaurantLeave") :: RemoteEvent

local gui = new("ScreenGui", player:WaitForChild("PlayerGui"), { Name = "LeaveConfirm", ResetOnSpawn = false,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling, DisplayOrder = 8 })
local W, H = 380, 134
local win = UI.Window(gui, W, H, "Leave the restaurant?", "", "LeaveConfirm")
local row = new("Frame", win.Body, { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 42) })
new("UIListLayout", row, { FillDirection = Enum.FillDirection.Horizontal, HorizontalAlignment = Enum.HorizontalAlignment.Center,
	Padding = UDim.new(0, 14), SortOrder = Enum.SortOrder.LayoutOrder })
local stay = UI.DarkButton(row, "Stay")
local leave = UI.DarkButton(row, "Leave", true)
for i, b in { stay, leave } do
	b.Size, b.LayoutOrder, b.TextSize, b.Name = UDim2.fromOffset(150, 42), i, 18, i == 1 and "Stay" or "Leave"
end

local island: string? = nil
local from: Vector3? = nil   -- where the player stood when asked
local function close()
	island, from = nil, nil
	win.SetOpen(false)
end
stay.Activated:Connect(close)
win.Close.Activated:Connect(close)
leave.Activated:Connect(function()
	if island then ask:FireServer(island) end
	close()
end)
UIS.InputBegan:Connect(function(io: InputObject)
	if island and (io.KeyCode == Enum.KeyCode.Escape or io.KeyCode == Enum.KeyCode.ButtonB) then close() end
end)

local function rootPos(): Vector3?
	local ch = player.Character
	local root = ch and ch:FindFirstChild("HumanoidRootPart")
	return root and (root :: BasePart).Position or nil
end
ask.OnClientEvent:Connect(function(name: string)
	island, from = name, rootPos()
	UI.CloseOthers("LeaveConfirm")
	win.SetOpen(true)
end)
-- walked off (or left by another way): the question no longer stands
RunService.Heartbeat:Connect(function()
	if not island then return end
	local p = rootPos()
	if not p or not from or (p - from).Magnitude > 8 or player:GetAttribute("Interior") ~= island then close() end
end)
