--!strict
-- BoatStorage: the fish chest or freezer on boats (server: BoatStorage). For everybody: the lid swings up and down with
-- the boat's StorageOpen attribute, with its sound and a freezer's cold breath. For the owner: the prompt, and the window
-- with the bag on the left and the boat on the right. Tap a fish and it goes to the other side.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local TweenService = game:GetService("TweenService")
local GuiService = game:GetService("GuiService")
local UIS = game:GetService("UserInputService")

local UI = require(RS:WaitForChild("UITheme")) :: any
local Sfx = require(RS:WaitForChild("Sfx")) :: any
local FxQuality = require(RS:WaitForChild("FxQuality")) :: any
local FishCard = require(RS:WaitForChild("FishCard")) :: any
local F = require(RS:WaitForChild("FishingConfig")) :: any
local CFG = require(RS:WaitForChild("FishConfig")) :: any
local BoatsRS = RS:WaitForChild("Boats")
local Configs = require(BoatsRS:WaitForChild("BoatConfig")) :: any
local event = BoatsRS:WaitForChild("BoatStorage") :: RemoteEvent

local player = Players.LocalPlayer
local C = UI.Color
local new = UI.New

-- ================================================================ the lid, for everybody
local LID = math.rad(75)
local HEAR = 60   -- studs from the camera: further off the lid still moves, without sound or mist

local function near(at: Attachment): boolean
	local cam = workspace.CurrentCamera
	return cam ~= nil and (cam.CFrame.Position - at.WorldPosition).Magnitude < HEAR
end

local function sound(at: Attachment, freezer: boolean, up: boolean)
	if not near(at) then return end
	if not freezer then
		if up then Sfx.Play("OarCreak", at, 1, 0.8) else task.delay(0.32, function() if at.Parent then Sfx.Play("StepWood", at, 1.2, 0.75) end end) end
	elseif up then
		local s = Sfx.Play("FreezerOpen", at)
		if s then   -- the take goes on to put the lid back on: only its first half
			task.delay(0.6, function() if s.Parent then TweenService:Create(s, TweenInfo.new(0.2), { Volume = 0 }):Play() end end)
		end
	else
		task.delay(0.25, function() if at.Parent then Sfx.Play("FreezerClose", at) end end)
	end
end

local function breath(at: Attachment): ParticleEmitter?   -- cold air over the rim: it rises a little and sinks
	if not near(at) or FxQuality.Detail(at.WorldPosition) == 0 then return nil end
	return new("ParticleEmitter", at, { Name = "Cold", Texture = "rbxasset://textures/particles/smoke_main.dds", Rate = 7 * FxQuality.Scale(),
		Color = ColorSequence.new(Color3.fromRGB(196, 206, 210)), LightInfluence = 1, Lifetime = NumberRange.new(1.4, 2.2), Speed = NumberRange.new(0.4, 0.8),
		SpreadAngle = Vector2.new(50, 50), Acceleration = Vector3.new(0, -0.6, 0), Drag = 0.6, Rotation = NumberRange.new(0, 360), RotSpeed = NumberRange.new(-12, 12),
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.4), NumberSequenceKeypoint.new(1, 1.7) }),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.25, 0.84), NumberSequenceKeypoint.new(1, 1) }) })
end

local function rig(boat: Instance)
	if not boat:IsA("Model") or not boat:GetAttribute("StorageKind") then return end
	local root = boat:WaitForChild("Root", 10)
	local at = root and root:WaitForChild("Storage", 10)
	if not at or not at:IsA("Attachment") then return end
	local freezer = boat:GetAttribute("StorageKind") == "Freezer"
	local motor = boat:FindFirstChild("Motor_Lid", true)
	local angle = new("NumberValue", nil, { Value = 0 })
	local function pose() if motor and motor:IsA("Motor6D") then motor.Transform = CFrame.Angles(0, 0, angle.Value) end end
	angle.Changed:Connect(pose)
	local cold: ParticleEmitter? = nil
	local function lid(quiet: boolean?)
		local up = boat:GetAttribute("StorageOpen") == true
		if quiet then angle.Value = up and LID or 0
		else
			TweenService:Create(angle, if up then TweenInfo.new(0.7, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
				else TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Value = up and LID or 0 }):Play()
			sound(at, freezer, up)
		end
		if cold then
			local old = cold
			cold = nil
			old.Enabled = false
			task.delay(2.5, function() old:Destroy() end)
		end
		if up and freezer then cold = breath(at) end
	end
	boat:GetAttributeChangedSignal("StorageOpen"):Connect(function() lid() end)
	lid(true)   -- a late joiner finds it as it is

	-- the prompt: the owner's only. At the helm E can be the sail and X the anchor (BoatClient), so it moves to V and L1
	local prompt = at:WaitForChild("StoragePrompt", 10)
	if not prompt or not prompt:IsA("ProximityPrompt") then return end
	local cfg = Configs[boat:GetAttribute("BoatType")]
	local function offer()
		local helm = boat:GetAttribute("Driver") == player.UserId
		local key = if helm and cfg and cfg.SailBonus then Enum.KeyCode.V else Enum.KeyCode.E
		local pad = if helm then Enum.KeyCode.ButtonL1 else Enum.KeyCode.ButtonX
		if prompt.KeyboardKeyCode ~= key or prompt.GamepadKeyCode ~= pad then
			prompt.Enabled = false   -- a prompt on screen draws its key only when it appears
			prompt.KeyboardKeyCode, prompt.GamepadKeyCode = key, pad
			task.wait()
		end
		prompt.Enabled = boat:GetAttribute("Owner") == player.UserId and not boat:GetAttribute("Spawning") and not boat:GetAttribute("Recalling")
			and not boat:GetAttribute("StorageOpen")
	end
	for _, name in { "Driver", "Owner", "Spawning", "Recalling", "StorageOpen" } do boat:GetAttributeChangedSignal(name):Connect(offer) end
	offer()
end
CollectionService:GetInstanceAddedSignal("Boat"):Connect(rig)
for _, boat in CollectionService:GetTagged("Boat") do task.spawn(rig, boat) end

-- ================================================================ the window
local gui = new("ScreenGui", player:WaitForChild("PlayerGui"), { Name = "BoatStorage", ResetOnSpawn = false,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling, DisplayOrder = 8 })
local W, H, PHONE = UI.MenuSize(640, 440)
local win = UI.Window(gui, W, H, "Chest", "", "BoatStorage")
local TILE, SMALL, HEAD, ROW = 67, 14, 24, PHONE and 44 or 34
local TAG = SMALL + 2   -- room over a tile for its mutation's name

type Side = { title: TextLabel, count: TextLabel, grid: ScrollingFrame, name: string, cap: number, fish: { Instance }, tiles: { [string]: TextButton }, over: string? }
local cur: any = nil   -- the open hold, nil = shut
local sortBy: string? = nil

local function side(x: number): Side
	local f = new("Frame", win.Body, { BackgroundTransparency = 1, Position = UDim2.new(x, x > 0 and 8 or 0, 0, 0), Size = UDim2.new(0.5, -8, 1, -ROW - 10) })
	local grid = new("ScrollingFrame", f, { Name = "Fish", Position = UDim2.fromOffset(0, HEAD), Size = UDim2.new(1, 0, 1, -HEAD), BackgroundTransparency = 1,
		ScrollBarThickness = 4, ScrollBarImageColor3 = C.mute, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y })
	new("UIGridLayout", grid, { CellSize = UDim2.fromOffset(TILE, TILE), CellPadding = UDim2.fromOffset(5, 5 + TAG), SortOrder = Enum.SortOrder.LayoutOrder })
	new("UIPadding", grid, { PaddingTop = UDim.new(0, TAG), PaddingLeft = UDim.new(0, 2), PaddingBottom = UDim.new(0, 2) })
	return { title = UI.Label(f, "", 17, C.cream, UI.Font.Label, { Position = UDim2.fromOffset(2, 0), Size = UDim2.new(1, -76, 0, 20), TextTruncate = Enum.TextTruncate.AtEnd }),
		count = UI.Label(f, "", 17, C.soft, UI.Font.Label, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -6, 0, 0), Size = UDim2.fromOffset(70, 20),
			TextXAlignment = Enum.TextXAlignment.Right }),
		grid = grid, name = "Bag", cap = F.MaxBag, fish = {}, tiles = {}, over = nil }
end
local bag, hold = side(0), side(0.5)

local flashes = 0
local function full(s: Side): boolean   -- no room there: its count turns red for a moment
	if #s.fish < s.cap then return false end
	flashes += 1
	local mine = flashes
	s.count.TextColor3 = C.buoy
	task.delay(0.7, function() if mine == flashes then bag.count.TextColor3, hold.count.TextColor3 = C.soft, C.soft end end)
	return true
end
local function send(from: Side, id: string?)
	if cur and not full(if from == bag then hold else bag) then event:FireServer(if from == bag then "Store" else "Take", id) end
end

local function button(text: string, at: UDim2, w: number): TextButton
	local b = UI.DarkButton(win.Body, text)
	b.Name, b.TextSize, b.AnchorPoint, b.Position, b.Size = text, 16, Vector2.new(at.X.Scale, 1), at, UDim2.fromOffset(w, ROW)
	return b
end
local storeAll, takeAll = button("Store all", UDim2.fromScale(0, 1), 112), button("Take all", UDim2.fromScale(1, 1), 112)
storeAll.Activated:Connect(function() if not storeAll:GetAttribute("Off") then send(bag) end end)
takeAll.Activated:Connect(function() if not takeAll:GetAttribute("Off") then send(hold) end end)

local function head(s: Side)   -- the fish under the pointer takes the side's name for a moment
	local over: Instance? = nil
	for _, t in s.fish do if t:GetAttribute("FishId") == s.over then over = t end end
	local words = over and FishCard.Mutation(over)
	s.title.Text = over and (words and words .. " " or "") .. over.Name or s.name
	s.count.Text = string.format("%d / %d", #s.fish, s.cap)
end

local function tile(s: Side, t: Instance, id: string): TextButton
	local b = new("TextButton", s.grid, { Name = "Tile", Text = "", AutoButtonColor = false, BackgroundColor3 = C.well, BackgroundTransparency = 0.3 })
	new("UICorner", b, { CornerRadius = UDim.new(0, 3) })
	UI.Edge(b)
	FishCard.Draw(b, t, TILE, SMALL)
	local function over(on: boolean)
		b.BackgroundTransparency = on and 0.1 or 0.3
		if on then s.over = id elseif s.over == id then s.over = nil end
		head(s)
	end
	b.MouseEnter:Connect(function() over(true) end)
	b.MouseLeave:Connect(function() over(false) end)
	b.SelectionGained:Connect(function() over(true) end)
	b.SelectionLost:Connect(function() over(false) end)
	b.Activated:Connect(function() send(s, id) end)
	return b
end

local function draw(s: Side)
	local list = s.fish
	if sortBy then
		local key, place = FishCard.Sort[sortBy], {}
		for i, t in list do place[t] = i end
		list = table.clone(list)
		table.sort(list, function(a, b)
			local ka, kb = key(a), key(b)
			if ka ~= kb then return ka > kb end
			return place[a] < place[b]
		end)
	end
	local shown = {}
	for i, t in list do
		local id = t:GetAttribute("FishId") :: string
		shown[id] = true
		local b = s.tiles[id] or tile(s, t, id)
		s.tiles[id] = b
		b.LayoutOrder = i
	end
	for id, b in s.tiles do
		if not shown[id] then
			s.tiles[id] = nil
			if s.over == id then s.over = nil end
			b:Destroy()
		end
	end
	head(s)
end

local queued = false
local function refresh()
	if queued or not cur then return end
	queued = true
	task.defer(function()
		queued = false
		if not cur then return end
		local picked = GuiService.SelectedObject
		local lost = picked ~= nil and picked:IsDescendantOf(gui)
		local order = player.PlayerGui:FindFirstChild("FishBag") and player.PlayerGui.FishBag:FindFirstChild("Order")
		table.clear(bag.fish)
		local loose = false
		for _, t in order and order:IsA("BindableFunction") and order:Invoke() or {} do   -- the hotbar's and bag's own order
			if t:GetAttribute("FishId") then
				table.insert(bag.fish, t)
				loose = loose or t:GetAttribute("Lock") ~= true
			end
		end
		draw(bag)
		draw(hold)
		storeAll:SetAttribute("Off", not loose or nil)
		takeAll:SetAttribute("Off", #hold.fish == 0 or nil)
		-- a gamepad's pick went with its fish: on to the next one
		if lost and picked and not picked:IsDescendantOf(gui) then GuiService.SelectedObject = bag.grid:FindFirstChild("Tile") or hold.grid:FindFirstChild("Tile") or win.Close end
	end)
end

do   -- the bag's sorts, for both sides
	local sorts = {}
	for i, text in { "Heaviest", "Rarest", "Newest" } do
		local b = button(text, UDim2.new(0.5, (i - 2) * 92, 1, 0), 86)
		sorts[text] = b
		b.Activated:Connect(function()
			sortBy = if sortBy == text then nil else text
			for name, other in sorts do other:SetAttribute("Selected", name == sortBy) end
			refresh()
		end)
	end
end

-- a stored fish has no Tool: the same name and attributes on a plain instance, for FishCard
local function entry(r: any): Instance
	local t = Instance.new("Configuration")
	t.Name = F.DisplayName(r.Sp)
	local spec = CFG.Species[r.Sp]
	for k, v in { FishId = r.Id, Species = r.Sp, Weight = r.Kg, Rarity = spec and spec.Rarity or r.Ra, Variant = r.Va, CaughtAt = r.At, Odds = r.Od, Lock = r.Lock,
		Shiny = r.Sh } :: { [string]: any } do
		t:SetAttribute(k, v)
	end
	return t
end

local conns: { RBXScriptConnection } = {}
event.OnClientEvent:Connect(function(msg: any)
	if type(msg) ~= "table" then
		win.SetOpen(false)
	elseif msg.Fish then
		cur = msg
		win.Title.Text, hold.name, hold.cap = msg.Kind, msg.Kind, msg.Cap
		table.clear(hold.fish)
		for _, r in msg.Fish do table.insert(hold.fish, entry(r)) end
		UI.CloseOthers("BoatStorage")
		refresh()
		win.SetOpen(true)
	elseif cur then
		for _, r in msg.Add or {} do table.insert(hold.fish, entry(r)) end
		for _, id in msg.Remove or {} do
			for i, t in hold.fish do
				if t:GetAttribute("FishId") == id then table.remove(hold.fish, i) break end
			end
		end
		Sfx.Play("Flop", nil, 0.5)
		refresh()
	end
end)
win.Opened.Event:Connect(function(on: boolean)
	if on then
		for _, holder in { player:FindFirstChildOfClass("Backpack"), player.Character } :: { Instance } do
			table.insert(conns, holder.ChildAdded:Connect(refresh))
			table.insert(conns, holder.ChildRemoved:Connect(refresh))
		end
		if UIS.PreferredInput == Enum.PreferredInput.Gamepad then
			task.defer(function() GuiService.SelectedObject = bag.grid:FindFirstChild("Tile") or hold.grid:FindFirstChild("Tile") or win.Close end)
		end
		return
	end
	event:FireServer("Close")
	cur = nil
	for _, c in conns do c:Disconnect() end
	table.clear(conns)
	local picked = GuiService.SelectedObject
	if picked and picked:IsDescendantOf(gui) then GuiService.SelectedObject = nil end
	for _, s in { bag, hold } do   -- no models kept behind a shut lid
		table.clear(s.fish)
		draw(s)
	end
end)
new("BindableEvent", gui, { Name = "SetOpen" }).Event:Connect(function(v: any)   -- (UI.CloseOthers; only the lid opens it)
	if v ~= true then win.SetOpen(false) end
end)
UIS.InputBegan:Connect(function(input: InputObject)
	if input.KeyCode == Enum.KeyCode.ButtonB and win.IsOpen() then win.SetOpen(false) end
end)
