--!strict
-- BoatCabin: below deck in a boat's closed cabin the camera goes first person (from behind it would only see the roof).
-- Stepping out gives back the distance you came in with. The rooms are the "Cabin" parts of the boats (BoatTemplateBuilder).
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local StarterPlayer = game:GetService("StarterPlayer")
local player = Players.LocalPlayer

local inside, back = false, 12

local function inCabin(): boolean
	local char, boats = player.Character, workspace:FindFirstChild("Boats")
	local head = char and char:FindFirstChild("Head")
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not boats or not head or not head:IsA("BasePart") or not hum or hum.SeatPart or hum.Health <= 0 then return false end
	for _, boat in boats:GetChildren() do
		for _, c in boat:GetChildren() do
			if c.Name == "Cabin" and c:IsA("BasePart") then
				local p, h = c.CFrame:PointToObjectSpace(head.Position), c.Size / 2 + Vector3.one * (inside and 0.5 or 0)   -- (a little further to get out)
				if math.abs(p.X) < h.X and math.abs(p.Y) < h.Y and math.abs(p.Z) < h.Z then return true end
			end
		end
	end
	return false
end

RunService.Heartbeat:Connect(function()
	local now = inCabin()
	if now == inside then return end
	inside = now
	local cam = workspace.CurrentCamera
	if now then
		back = math.max((cam.CFrame.Position - cam.Focus.Position).Magnitude, 6)
		player.CameraMaxZoomDistance = StarterPlayer.CameraMinZoomDistance
	else
		player.CameraMaxZoomDistance = StarterPlayer.CameraMaxZoomDistance
		player.CameraMinZoomDistance = math.min(back, StarterPlayer.CameraMaxZoomDistance)
		task.wait()
		task.wait()
		player.CameraMinZoomDistance = StarterPlayer.CameraMinZoomDistance
	end
end)
