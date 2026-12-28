--!strict
-- R6Avatar: the game runs on R6 characters (the user, 2026-11-17: Motor6D joints make the animations simple to
-- write). The place's avatar type cannot be set from a script or the file sync, so StarterPlayer.StarterCharacter is a plain
-- R6 rig (made in Studio with Players:CreateHumanoidModelFromDescription; vault "Fishing System", pass 3) and this dresses it in each player's own avatar.
local Players = game:GetService("Players")

-- Dressed = true on the character once this is over, worked or not (the loading screen waits for it: no avatar pop-in)
local function dress(p: Player, char: Model)
	local hum = char:WaitForChild("Humanoid", 10)
	if not hum or not hum:IsA("Humanoid") then char:SetAttribute("Dressed", true) return end
	local ok, desc = pcall(function() return Players:GetHumanoidDescriptionFromUserId(math.max(p.UserId, 1)) end)
	if ok and desc then
		-- a player's animation pack is R15 only: keep the rig's own R6 Animate clips
		for _, f in {"IdleAnimation", "WalkAnimation", "RunAnimation", "JumpAnimation", "FallAnimation", "ClimbAnimation", "SwimAnimation", "MoodAnimation"} do
			desc[f] = 0
		end
		local applied, err = pcall(function() hum:ApplyDescription(desc) end)
		if not applied then warn("[R6Avatar] " .. p.Name .. ": " .. tostring(err)) end
	end
	char:SetAttribute("Dressed", true)
end

local function watch(p: Player)
	p.CharacterAdded:Connect(function(char) dress(p, char) end)
	if p.Character then dress(p, p.Character) end
end
Players.PlayerAdded:Connect(watch)
for _, p in Players:GetPlayers() do task.spawn(watch, p) end
