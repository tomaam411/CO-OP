--!strict
-- RestaurantRename (2026-12-13, the user: the owner can rename their restaurant on its sign). R at your own pier's front
-- door (RestaurantSign.server's RenameRestaurant prompt, hidden here for every pier but yours) opens this small dark
-- window: type a name, Save (or Enter) sends it, Reset goes back to "<you>'s FISH & DINE". The server checks and filters
-- it and answers with the reason when it says no. Closes on the cross, Escape / B, success, walking off or a respawn.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")

local UI = require(RS:WaitForChild("UITheme")) :: any
local RestCfg = require(RS:WaitForChild("RestaurantConfig")) :: any
local C = UI.Color
local new = UI.New
local player = Players.LocalPlayer
local renameFn = RS:WaitForChild("RestaurantRename") :: RemoteFunction
local openEv = RS:WaitForChild("RestaurantRenameOpen") :: RemoteEvent
local WARN = C.buoy:Lerp(C.cream, 0.35)   -- the buoy red, light enough to read as text on the dark window

-- ================================================================ only the owner sees the prompt
local function gate(pp: ProximityPrompt)
	local door = pp.Parent and pp.Parent.Parent
	pp.Enabled = door ~= nil and door:GetAttribute("Island") ~= nil and player:GetAttribute("Pier") == door:GetAttribute("Island")
end
local CollectionService = game:GetService("CollectionService")
local function gateAll()
	for _, d in CollectionService:GetTagged("RenameRestaurant") do
		if d:IsA("ProximityPrompt") then gate(d) end
	end
end
CollectionService:GetInstanceAddedSignal("RenameRestaurant"):Connect(function(d)
	if d:IsA("ProximityPrompt") then task.defer(gate, d) end   -- (its parents arrive first)
end)
player:GetAttributeChangedSignal("Pier"):Connect(gateAll)
gateAll()

-- ================================================================ the window
local gui = new("ScreenGui", player:WaitForChild("PlayerGui"), { Name = "RestaurantRename", ResetOnSpawn = false,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling, DisplayOrder = 8 })
local W, H = UI.MenuSize(400, 198)
local win = UI.Window(gui, W, H, "Name your restaurant", "", "RestaurantRename")
local input = UI.DarkInput(win.Body, "")
input.Position, input.Size, input.Name = UDim2.new(), UDim2.new(1, 0, 0, 34), "Name"
local reason = UI.Label(win.Body, "", 16, WARN, UI.Font.Body, { Name = "Reason", Position = UDim2.fromOffset(2, 40),
	Size = UDim2.new(1, -4, 0, 20), TextTruncate = Enum.TextTruncate.AtEnd })
local count = UI.Label(win.Body, "0/" .. RestCfg.MaxName, 16, C.mute, UI.Font.Body, { Name = "Count", AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -2, 0, 40), Size = UDim2.fromOffset(48, 20), TextXAlignment = Enum.TextXAlignment.Right })
-- a reason takes the whole line (the longest one, "isn't saving", needs it); typing clears it and the count is back
reason:GetPropertyChangedSignal("Text"):Connect(function() count.Visible = reason.Text == "" end)
local row = new("Frame", win.Body, { BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 68), Size = UDim2.new(1, 0, 0, 42) })
new("UIListLayout", row, { FillDirection = Enum.FillDirection.Horizontal, HorizontalAlignment = Enum.HorizontalAlignment.Center,
	Padding = UDim.new(0, 14), SortOrder = Enum.SortOrder.LayoutOrder })
local reset = UI.DarkButton(row, "Reset")
local save = UI.DarkButton(row, "Save", true)
local bw = math.min(150, math.floor((W - 32 - 14) / 2))
for i, b in { reset, save } do
	b.Size, b.LayoutOrder, b.TextSize, b.Name = UDim2.fromOffset(bw, 42), i, 18, i == 1 and "Reset" or "Save"
end

-- keep the box to MaxName characters as you type (the server checks again)
input:GetPropertyChangedSignal("Text"):Connect(function()
	local t = input.Text
	local n = utf8.len(t)
	if n and n > RestCfg.MaxName then
		local cut = utf8.offset(t, RestCfg.MaxName + 1)
		if cut then input.Text = t:sub(1, cut - 1) return end
	end
	count.Text = (n and tostring(n) or "?") .. "/" .. RestCfg.MaxName
	reason.Text = ""
end)

local island: string? = nil
local from: Vector3? = nil   -- where the player stood when it opened
local busy = false
local function close()
	if not island then return end
	island, from = nil, nil
	input:ReleaseFocus()
	win.SetOpen(false)
end
win.Close.Activated:Connect(close)
new("BindableEvent", gui, { Name = "SetOpen" }).Event:Connect(function(v: any)   -- (UI.CloseOthers: another menu opened)
	if not v then close() end
end)

local function send(name: string)
	if not island or busy then return end
	busy = true
	reason.Text = ""
	local ok, good, msg = pcall(function() return renameFn:InvokeServer(name) end)
	busy = false
	if ok and good == true then
		close()
	elseif island then
		reason.Text = ok and type(msg) == "string" and msg or "Couldn't reach the server. Try again."
	end
end
save.Activated:Connect(function() send(input.Text) end)
reset.Activated:Connect(function() send("") end)
input.FocusLost:Connect(function(enter: boolean) if enter then send(input.Text) end end)
UIS.InputBegan:Connect(function(io: InputObject)
	if island and (io.KeyCode == Enum.KeyCode.Escape or io.KeyCode == Enum.KeyCode.ButtonB) then close() end
end)

local function rootPos(): Vector3?
	local ch = player.Character
	local root = ch and ch:FindFirstChild("HumanoidRootPart")
	return root and (root :: BasePart).Position or nil
end
openEv.OnClientEvent:Connect(function(name: any, raw: any)
	if type(name) ~= "string" then return end
	island, from = name, rootPos()
	input.PlaceholderText = (RestCfg.DefaultFor(player.DisplayName):gsub("\n", " "))
	input.Text = type(raw) == "string" and raw or ""
	count.Text = tostring(utf8.len(input.Text) or 0) .. "/" .. RestCfg.MaxName   -- (no Text change event when it is the same)
	reason.Text = ""
	UI.CloseOthers("RestaurantRename")
	win.SetOpen(true)
end)
-- walked off: the window no longer belongs to the door
RunService.Heartbeat:Connect(function()
	if not island then return end
	local p = rootPos()
	if not p or not from or (p - from).Magnitude > 10 then close() end
end)
player.CharacterAdded:Connect(close)
