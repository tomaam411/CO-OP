--!strict
-- SoundMenu: four volume sliders (2026-11-22, the brief: "audio settings for ambience, instruments, and environmental
-- sounds, with sensible defaults"). A speaker in the top bar opens a small dark window (house style). Each slider sets
-- the Volume of SoundGroups in SoundService (AmbientAudio makes them):
--   Ambience = Ambience + Weather (sea, wind, rain, the fire's crackle) · Music = the campfire music
--   Instruments = the guitar · Effects = SFX (splashes, slaps, the rod, the catch)
-- Voice chat isn't routed through these groups, so no slider ever turns players down.
-- 2026-11-29: the values are GameSettings (saved in the profile, shared with the main menu's Settings panel);
-- SettingsApply.client sets the SoundGroups, this window only shows and changes the values.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")

local UI = require(RS:WaitForChild("UITheme")) :: any
local GameSettings = require(RS:WaitForChild("GameSettings")) :: any
local C = UI.Color
local player = Players.LocalPlayer

local ROWS = {   -- label, GameSettings key
	{ "Ambience", "Ambience" },
	{ "Music", "Music" },
	{ "Instruments", "Instruments" },
	{ "Effects", "Effects" },
}

local gui = UI.New("ScreenGui", nil, { Name = "SoundMenu", ResetOnSpawn = false, DisplayOrder = 7, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
local setOpenEv = UI.New("BindableEvent", gui, { Name = "SetOpen" })
local win = UI.Window(gui, 320, 72 + #ROWS * 46 + 8, "Sound", "", "Sound")
local list = UI.New("UIListLayout", win.Body, { Padding = UDim.new(0, 14), SortOrder = Enum.SortOrder.LayoutOrder })
local _ = list

for i, r in ROWS do
	local label, key = r[1] :: string, r[2] :: string
	local f, set = UI.StatBar(win.Body, label, { LayoutOrder = i })
	local value = GameSettings.Get(player, key) :: number
	GameSettings.Watch(player, key, function(v: number)
		value = v
		set(v, math.floor(v * 100 + 0.5) .. "%", v)   -- the cream tick is the handle
	end)
	local track = f:FindFirstChild("Track") :: Frame?   -- lihfolk-ignore: findfirstchild-chain (a type cast, checked below)
	if track then
		-- the grab zone round the thin track (taller on a phone: a thumb, not a cursor)
		local hit = UI.New("TextButton", f, { Text = "", BackgroundTransparency = 1, Position = UDim2.fromOffset(0, win.Phone and 6 or 14),
			Size = UDim2.new(1, 0, 0, win.Phone and 40 or 22) })
		local dragging = false
		local function at(x: number)
			value = math.clamp((x - track.AbsolutePosition.X) / math.max(1, track.AbsoluteSize.X), 0, 1)
			GameSettings.Set(key, math.floor(value * 20 + 0.5) / 20)   -- the Watch above redraws it
		end
		hit.MouseButton1Down:Connect(function(x: number) dragging = true; at(x) end)
		UIS.InputChanged:Connect(function(input)
			if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then at(input.Position.X) end
		end)
		UIS.InputEnded:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then dragging = false end
		end)
	end
end

-- the top-bar button: a small speaker with two arcs
local tab = UI.TopButton("Sound", 5, "Sound")
do
	local P = C.cream
	UI.New("Frame", tab, { BackgroundColor3 = P, Position = UDim2.fromOffset(11, 18), Size = UDim2.fromOffset(6, 8) })
	UI.Line(tab, 17, 18, 23, 12, P, 0, 2)
	UI.Line(tab, 17, 26, 23, 32, P, 0, 2)
	UI.Line(tab, 23, 12, 23, 32, P, 0, 2)
	UI.Line(tab, 27, 18, 29, 22, P, 0.2, 1.5); UI.Line(tab, 29, 22, 27, 26, P, 0.2, 1.5)
	UI.Line(tab, 31, 14, 34, 22, P, 0.45, 1.5); UI.Line(tab, 34, 22, 31, 30, P, 0.45, 1.5)
end
local function setOpen(on: boolean)
	if on then UI.CloseOthers("SoundMenu") end
	win.SetOpen(on)
end
tab.Activated:Connect(function() setOpen(not win.IsOpen()) end)
setOpenEv.Event:Connect(setOpen)
gui.Parent = player:WaitForChild("PlayerGui")
