--!strict
-- FishBag: the hotbar and bag (vault "Fishing System"). Replaces Roblox's default backpack bar.
-- Every tool is a tile: the item's real 3D model in full colour, a fish's weight under it and its rarity as a small dot.
-- The name shows over the tile while the pointer is on it and for a moment after you take it in hand; the held tile has
-- a cream line. Up to 9 tiles in the bar (keys 1-9), only the rest in the bag grid (Bag tile or the ` key). Click a tile / press its key to hold it or put it away.
-- (2026-12-28, the user) A mutated fish has its mutation written above it, in that mutation's own moving colours. Right-click
-- a fish (long press on touch) locks or unlocks it: a padlock, never sold, cooked or handed in. The server keeps the mark
-- on the bag record (Tool attribute Lock). The bag has a search, two filters and three sorts; they never change the saved order.
-- Drag and drop (2026-11-18, the user: "move the fish around in your inventory and your rod"): press a tile and drag it
-- onto another (bar or bag) to put it in that place; everything after shifts along. The order is one list for the bar
-- and the bag, saved in the fishing profile (FishingAction "Order", keys = FishId / "Rod"). A short press stays a click.
-- Other scripts read the order through the BindableFunction FishBag.Order.
local Players = game:GetService("Players")
local StarterGui = game:GetService("StarterGui")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local RS = game:GetService("ReplicatedStorage")

local F = require(RS:WaitForChild("FishingConfig")) :: any
local UI = require(RS:WaitForChild("UITheme")) :: any
local FishCard = require(RS:WaitForChild("FishCard")) :: any   -- how a fish looks on a tile, and the sorts (shared with BoatStorage)
local Econ = require(RS:WaitForChild("EconomyConfig")) :: any
local remote = RS:WaitForChild(F.Remote) :: RemoteEvent

local player = Players.LocalPlayer
local C = UI.Color
local new = UI.New
local mutationOf = FishCard.Mutation
local TILE = 66
-- the whole bar and bag (tiles, text, outlines) drawn at this size; a phone (2026-12-01) draws the same bar smaller, all
-- of it alike, so nine fish, the bag tile and the depth plaque fit between the thumbstick and the jump button
local SCALE = UI.IsPhone() and 0.68 or 0.85
local SMALL = math.ceil(14 / SCALE)   -- draws at 14 px
local FACE, FACE_OVER = 0.3, 0.1      -- a tile's see-through face, and under the pointer
local BAR_SLOTS = 9
local TAG = SMALL + 2                 -- room above every tile for its mutation's name
local PHONE = UI.IsPhone()

task.spawn(function()   -- fish meshes download once up front, so bag tiles never show an empty viewport
	local rigs = RS:FindFirstChild("FishRigs")
	if rigs then pcall(function() game:GetService("ContentProvider"):PreloadAsync(rigs:GetChildren()) end) end
end)

task.spawn(function()   -- SetCore can fail for a moment at startup
	for _ = 1, 20 do
		if pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false) end) then return end
		task.wait(0.5)
	end
end)

local gui = new("ScreenGui", player:WaitForChild("PlayerGui"), { Name = "FishBag", ResetOnSpawn = false, DisplayOrder = 3,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
UI.PhoneHud(gui)   -- a phone: out of the way while a menu is open
local bar = new("Frame", gui, { Name = "Bar", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -10),
	Size = UDim2.fromOffset(0, TILE + TAG), AutomaticSize = Enum.AutomaticSize.X, BackgroundTransparency = 1 })
new("UIListLayout", bar, { FillDirection = Enum.FillDirection.Horizontal, VerticalAlignment = Enum.VerticalAlignment.Bottom, Padding = UDim.new(0, 5), SortOrder = Enum.SortOrder.LayoutOrder })
new("UIScale", bar, { Scale = SCALE })
local CTRL = PHONE and 40 or 30                -- the search box and the toggles
local HEAD = 10 + CTRL + 6 + CTRL + 4         -- both their rows
local bagPanel = new("Frame", gui, { Name = "Bag", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -(TILE + TAG) * SCALE - 16),
	Size = UDim2.fromOffset(TILE * 8 + 5 * 7 + 20, HEAD + (TILE + 5 + TAG) * (PHONE and 2 or 3) + 6), Active = true, BackgroundColor3 = C.deck, BackgroundTransparency = UI.GLASS, Visible = false })
new("UIScale", bagPanel, { Scale = SCALE })
new("UICorner", bagPanel, { CornerRadius = UDim.new(0, 8) })
UI.Edge(bagPanel)
-- how many fish; the name of the one under the pointer takes its place
local bagTop = UI.Label(bagPanel, "", SMALL, C.soft, UI.Font.Label, { Position = UDim2.fromOffset(12, 10), Size = UDim2.new(1, -244, 0, CTRL),
	TextTruncate = Enum.TextTruncate.AtEnd })
local search = UI.DarkInput(bagPanel, "Search")
search.Name, search.AnchorPoint, search.Position, search.Size = "Search", Vector2.new(1, 0), UDim2.new(1, -10, 0, 10), UDim2.fromOffset(210, CTRL)
search.TextSize = SMALL
local bagEmpty = UI.Label(bagPanel, "", SMALL, C.mute, UI.Font.Body, { Name = "Empty", Position = UDim2.fromOffset(10, HEAD), Size = UDim2.new(1, -20, 1, -HEAD - 8),
	TextXAlignment = Enum.TextXAlignment.Center, Visible = false })
local grid = new("ScrollingFrame", bagPanel, { Position = UDim2.fromOffset(8, HEAD), Size = UDim2.new(1, -16, 1, -HEAD - 6), BackgroundTransparency = 1,
	ScrollBarThickness = 4, ScrollBarImageColor3 = C.mute, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y })
new("UIGridLayout", grid, { CellSize = UDim2.fromOffset(TILE, TILE), CellPadding = UDim2.fromOffset(5, 5 + TAG), SortOrder = Enum.SortOrder.LayoutOrder })
new("UIPadding", grid, { PaddingTop = UDim.new(0, TAG), PaddingLeft = UDim.new(0, 2), PaddingRight = UDim.new(0, 2) })   -- (room for the tiles' borders)

local function held(): Tool?
	local char = player.Character
	return char and char:FindFirstChildOfClass("Tool") or nil
end

-- hold a tool, or put it away if it is the one in hand. No rods inside a FISH & DINE room (2026-12-07, the user;
-- RestaurantDoors puts one back on the server too)
local function toggle(hum: Humanoid, t: Tool)
	if held() == t then hum:UnequipTools()
	elseif not (player:GetAttribute("Interior") ~= nil and F.IsRod(t)) then hum:EquipTool(t) end
end

-- the item's own 3D model, in full colour. A rod is drawn from its preview (always lying the same way), which the server
-- publishes a little after join; the pieces of the tool itself stand in for anything without one.
local function modelIcon(parent: Instance, tool: Tool)
	local rodId = tool:GetAttribute("RodId")
	task.spawn(function()
		local folder = if rodId then RS:WaitForChild("RodPreviews", 60) else nil
		local preview = folder and folder:WaitForChild(tostring(rodId), 60)
		local model: Model
		if preview and preview:IsA("Model") then
			model = preview:Clone()
		else
			model = Instance.new("Model")
			local handle = tool:FindFirstChild("Handle")
			local base = if handle and handle:IsA("BasePart") then handle.CFrame else CFrame.identity
			for _, d in (tool:FindFirstChild("Rod") or tool):GetChildren() do
				if d:IsA("BasePart") and d.Transparency < 1 then
					local c = d:Clone()
					c.CFrame = base:ToObjectSpace(d.CFrame)   -- upright, however the hand holds it now
					c.Parent = model
				end
			end
		end
		if not parent.Parent or not model:FindFirstChildWhichIsA("BasePart", true) then return end
		UI.Picture(parent, model, if rodId then "rod" else nil, { Name = "Icon", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(TILE - 6, TILE - 6), ZIndex = 1 })
	end)
end

-- ---------------------------------------------------------------- drag and drop state (wired below the tiles)
local DRAG_START = 6   -- px the pointer must travel with the button down before a press becomes a drag
local press: { tool: Tool, tile: TextButton, from: Vector2, input: InputObject }? = nil
local longTouch: InputObject? = nil   -- the finger that just locked a fish, until it lifts
local dragging: { tool: Tool, ghost: GuiObject }? = nil
local suppressClick: Tool? = nil   -- the tile that was just dragged: its MouseButton1Click must not equip it

-- the item's name: over its tile in the bar, or in the bag's top line while the bag is open. `hold` = seconds, then gone
local named: Tool? = nil
local fishText = ""
local nameRun = 0
local barTiles: { [Tool]: TextButton } = {}
local function nameLabel(t: Tool?): Instance?
	local b = t and barTiles[t]
	return b and b:FindFirstChild("ItemName") or nil
end
local function showName(t: Tool?, hold: number?)
	nameRun += 1
	local mine = nameRun
	local old = nameLabel(named)
	if old and old:IsA("TextLabel") then old.Visible = false end
	named = t
	local words = t and mutationOf(t)
	bagTop.Text = t and (words and words .. " " or "") .. t.Name or fishText
	bagTop.TextColor3 = t and C.cream or C.soft
	local l = nameLabel(t)
	-- (a phone: with a rod in hand the depth plaque sits right over the bar)
	if l and l:IsA("TextLabel") then l.Visible = not bagPanel.Visible and not (UI.IsPhone() and t and t:GetAttribute("RodId") ~= nil) end
	if hold then task.delay(hold, function() if mine == nameRun then showName(nil) end end) end
end

local function toggleLock(tool: Tool)
	local ok, res = pcall(function()
		return (RS:WaitForChild(Econ.Remote) :: RemoteFunction):InvokeServer("Lock", tool:GetAttribute("FishId"), tool:GetAttribute("Lock") ~= true)
	end)
	if ok and res then return end
	showName(tool, 2.5)
	bagTop.Text = "Can't lock right now"
	local l = nameLabel(tool)   -- the bag may be closed: said over the tile too
	if l and l:IsA("TextLabel") then
		l.Text = bagTop.Text
		task.delay(2.5, function() l.Text = tool.Name end)
	end
end
local refresh: () -> ()
local function tile(tool: Tool, parent: Instance): TextButton
	local b = new("TextButton", parent, { Name = "Tile", Text = "", AutoButtonColor = false, Size = UDim2.fromOffset(TILE, TILE) })
	b:SetAttribute("GuideTool", if tool:GetAttribute("BoatBell") then "Bell" elseif tool:GetAttribute("RodId") then "Rod" else nil)
	local species = tool:GetAttribute("Species")
	local isFish = typeof(species) == "string"
	b.BackgroundColor3, b.BackgroundTransparency = C.well, FACE
	new("UICorner", b, { CornerRadius = UDim.new(0, 3) })
	UI.Edge(b).Name = "Held"   -- cream on the tile in your hand (sync)
	if isFish then FishCard.Draw(b, tool, TILE, SMALL) else modelIcon(b, tool) end
	local words = mutationOf(tool)
	UI.Label(b, tool.Name, math.ceil(17 / SCALE), C.cream, UI.Font.Label, { Name = "ItemName", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 0, words and -TAG - 3 or -7),
		Size = UDim2.fromOffset(320, 26), TextXAlignment = Enum.TextXAlignment.Center, TextStrokeColor3 = C.well, TextStrokeTransparency = 0.35,
		ZIndex = 2, Visible = false })
	UI.Label(b, "", SMALL, C.soft, UI.Font.Label, { Name = "Slot", Position = UDim2.fromOffset(5, 2), Size = UDim2.fromOffset(14, SMALL), ZIndex = 2,
		TextStrokeColor3 = C.well, TextStrokeTransparency = 0.4 })
	if isFish then
		local conn = tool:GetAttributeChangedSignal("Lock"):Connect(refresh)   -- the Locked filter
		b.Destroying:Connect(function() conn:Disconnect() end)
		b.SecondaryActivated:Connect(function(input: InputObject)
			if dragging then return end
			if input.UserInputType == Enum.UserInputType.Touch then   -- the finger is still down: lifting it is no tap
				suppressClick, longTouch = tool, press and press.input or input
			end
			press = nil
			toggleLock(tool)
		end)
	end
	b.MouseEnter:Connect(function()
		b.BackgroundTransparency = FACE_OVER
		showName(tool, if UI.TouchOnly() then 2.5 else nil)   -- (a finger that lifts may never fire MouseLeave)
	end)
	b.MouseLeave:Connect(function()
		b.BackgroundTransparency = FACE
		if named == tool then showName(nil) end
	end)
	-- a resting tool (the boat bell: ReadyAt / RingT in server time, BoatServer) is covered by a dark sweep that drains
	-- downward to nothing, with the seconds left on it
	if tool:GetAttribute("ReadyAt") ~= nil then
		local shade = new("Frame", b, { Name = "Cool", BackgroundColor3 = C.lip, BackgroundTransparency = 0.15,
			AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1), Size = UDim2.fromScale(1, 0), ZIndex = 3, Visible = false })
		new("UICorner", shade, { CornerRadius = UDim.new(0, 3) })
		local secs = UI.Label(b, "", 26, C.cream, UI.Font.Label, { Size = UDim2.fromScale(1, 1), ZIndex = 4,
			TextXAlignment = Enum.TextXAlignment.Center })
		local conn = RunService.Heartbeat:Connect(function()
			local ready, from = tool:GetAttribute("ReadyAt"), tool:GetAttribute("RingT")
			local left = (typeof(ready) == "number" and ready or 0) - workspace:GetServerTimeNow()
			shade.Visible = left > 0
			if left <= 0 then secs.Text = "" return end
			local total = typeof(ready) == "number" and typeof(from) == "number" and ready - from or left
			shade.Size = UDim2.fromScale(1, math.clamp(left / math.max(total, 0.1), 0, 1))
			secs.Text = tostring(math.ceil(left))
		end)
		b.Destroying:Connect(function() conn:Disconnect() end)
	end
	b.InputBegan:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			press = { tool = tool, tile = b, from = Vector2.new(input.Position.X, input.Position.Y), input = input }
		end
	end)
	b.Activated:Connect(function()
		if suppressClick == tool or (dragging and dragging.tool == tool) then   -- the end of a drag, not a click
			suppressClick = nil
			return
		end
		local char = player.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if not hum then return end
		toggle(hum, tool)
	end)
	return b
end

-- a tool's key in the saved order: its FishId, or "Rod" for the rod (there is only ever one)
local function keyOf(t: Tool): string?
	local id = t:GetAttribute("FishId")
	if typeof(id) == "string" then return id end
	if t:GetAttribute("BoatBell") then return "Bell" end
	return t:GetAttribute("RodId") ~= nil and "Rod" or nil
end
local saved: { [string]: number } = {}   -- key -> place in the order the player dragged (FishingData Profile.Order)

local function items(): { Tool }
	local list = {}
	local bp = player:FindFirstChildOfClass("Backpack")
	for _, holder in { bp, player.Character } do
		if holder then
			for _, t in holder:GetChildren() do
				if t:IsA("Tool") then table.insert(list, t) end
			end
		end
	end
	table.sort(list, function(a, b)
		-- the player's own order first; anything not placed yet after it: the rod, the boat bell, then fish as caught
		local ka, kb = keyOf(a), keyOf(b)
		local sa, sb = ka and saved[ka], kb and saved[kb]
		if sa and sb then return sa < sb end
		if sa or sb then return sa ~= nil end
		local fa, fb = a:GetAttribute("FishId") ~= nil, b:GetAttribute("FishId") ~= nil
		if fa ~= fb then return not fa end
		local ra, rb = a:GetAttribute("RodId") ~= nil, b:GetAttribute("RodId") ~= nil   -- the rod before the bell
		if ra ~= rb then return ra end
		local ta, tb = (a:GetAttribute("CaughtAt") or 0) :: number, (b:GetAttribute("CaughtAt") or 0) :: number
		if ta ~= tb then return ta < tb end
		return a.Name < b.Name
	end)
	return list
end

local order: { Tool } = {}
local queued = false
-- Tiles are kept and updated in place. Equipping moves a tool between the Backpack and the character, and rebuilding
-- every tile on that (as this did) showed each ViewportFrame empty and unlit for a moment: the whole bar flashed.
local gridTiles: { [Tool]: TextButton } = {}
local function sync(cache: { [Tool]: TextButton }, parent: Instance, shown: { [Tool]: number }, numbered: boolean)
	for t, b in cache do
		if not shown[t] then
			b:Destroy()
			cache[t] = nil
		end
	end
	local inHand = held()
	for t, i in shown do
		local b = cache[t] or tile(t, parent)
		cache[t] = b
		b.LayoutOrder = i
		local slot = b:FindFirstChild("Slot")
		if slot and slot:IsA("TextLabel") then slot.Text = numbered and tostring(i) or "" end
		local lock = b:FindFirstChild("Lock")
		if lock and lock:IsA("Frame") then lock.Position = UDim2.fromOffset(4, numbered and 5 + SMALL or 5) end
		local line = b:FindFirstChild("Held")
		if line and line:IsA("UIStroke") then
			local mine = t == inHand
			line.Color, line.Transparency, line.Thickness = mine and C.cream or C.trim, mine and 0 or UI.EDGE, mine and 2 or 1
		end
	end
end

local bagTile = new("TextButton", bar, { Name = "BagTile", Text = "", AutoButtonColor = false, Size = UDim2.fromOffset(UI.IsPhone() and TILE or 44, TILE),
	BackgroundColor3 = C.well, BackgroundTransparency = FACE, LayoutOrder = 100 })   -- always last in the bar
new("UICorner", bagTile, { CornerRadius = UDim.new(0, 3) })
UI.Edge(bagTile)
local bagLabel = UI.Label(bagTile, "Bag", SMALL, C.cream, UI.Font.Label, { Size = UDim2.fromScale(1, 1), TextXAlignment = Enum.TextXAlignment.Center })

-- the bag's toggles: Locked and Mutated leave fish out, one of the other three sorts what is left (off = your own order)
local filters: { [string]: boolean } = {}
local sortBy: string? = nil
local function passes(t: Tool): boolean
	local words = mutationOf(t)
	if filters.Locked and t:GetAttribute("Lock") ~= true then return false end
	if filters.Mutated and not words then return false end
	local q = search.Text:lower():match("^%s*(.-)%s*$") :: string
	return q == "" or string.find(((words and words .. " " or "") .. t.Name):lower(), q, 1, true) ~= nil
end

local lastHeld: Tool? = nil
local function rebuild()
	queued = false
	order = items()
	local inBar, rest, fishCount = {}, {}, 0
	for i, t in order do
		if i <= BAR_SLOTS then inBar[t] = i elseif bagPanel.Visible then table.insert(rest, t) end   -- (what is in the bar is not shown twice)
		if t:GetAttribute("FishId") then fishCount += 1 end
	end
	if sortBy then
		local key = FishCard.Sort[sortBy]
		table.sort(rest, function(a, b)
			local ka, kb = key(a), key(b)
			if ka ~= kb then return ka > kb end
			return (table.find(order, a) :: number) < (table.find(order, b) :: number)
		end)
	end
	local inGrid = {}
	for i, t in rest do inGrid[t] = i end
	sync(barTiles, bar, inBar, not UI.TouchOnly())   -- (the numbers are keys)
	sync(gridTiles, grid, inGrid, false)
	local shown = 0
	for t, b in gridTiles do   -- filtered out = hidden, not destroyed: typing must not build the models again
		b.Visible = passes(t)
		if b.Visible then shown += 1 end
	end
	bagEmpty.Visible = shown == 0
	bagEmpty.Text = if #rest == 0 then "Everything you carry is in the hotbar" else "No match"
	fishText = string.format("%d / %d fish", fishCount, F.MaxBag)
	if not named then bagTop.Text = fishText end
	bagLabel.Text = fishCount > 0 and "Bag\n" .. fishCount or "Bag"
	local open = bagPanel.Visible   -- open = the cream face of anything selected
	bagTile.BackgroundColor3, bagTile.BackgroundTransparency = open and C.cream or C.well, open and 0 or FACE
	bagLabel.TextColor3 = open and C.ink or C.cream
	local inHand = held()
	if inHand ~= lastHeld then
		lastHeld = inHand
		if inHand then showName(inHand, 2.5) end
	end
	if named and not table.find(order, named) then showName(nil) end   -- dropped or sold under the pointer: no MouseLeave comes
end
function refresh()
	if queued then return end
	queued = true
	task.defer(rebuild)
end

local function openBag(on: boolean)
	bagPanel.Visible = on
	if not on then
		search:ReleaseFocus()
		search.Text = ""
	end
	showName(nil)
	rebuild()
end
bagTile.Activated:Connect(function() openBag(not bagPanel.Visible) end)
search:GetPropertyChangedSignal("Text"):Connect(refresh)
do
	local y, sorts = 10 + CTRL + 6, {}
	local function toggleButton(text: string, x: number, w: number): TextButton
		local b = UI.DarkButton(bagPanel, text)
		b.Name, b.TextSize, b.Position, b.Size = text, SMALL, UDim2.fromOffset(x, y), UDim2.fromOffset(w, CTRL)
		return b
	end
	local x = 10
	for _, f in { { "Locked", 88 }, { "Mutated", 96 } } :: { any } do
		local b = toggleButton(f[1], x, f[2])
		x += f[2] + 6
		b.Activated:Connect(function()
			filters[f[1]] = not filters[f[1]]
			b:SetAttribute("Selected", filters[f[1]])
			refresh()
		end)
	end
	x = TILE * 8 + 5 * 7 + 10 - (100 + 84 + 88 + 12)   -- the sorts end at the right edge
	for _, s in { { "Heaviest", 100 }, { "Rarest", 84 }, { "Newest", 88 } } :: { any } do
		local b = toggleButton(s[1], x, s[2])
		x += s[2] + 6
		sorts[s[1]] = b
		b.Activated:Connect(function()
			sortBy = if sortBy == s[1] then nil else s[1]
			for name, other in sorts do other:SetAttribute("Selected", name == sortBy) end
			refresh()
		end)
	end
end

-- ---------------------------------------------------------------- drag and drop
-- the saved order arrives with the fishing payload (FishLog push / GetFishLog)
local function takeOrder(data: any)
	if typeof(data) ~= "table" or typeof(data.Order) ~= "table" then return end
	table.clear(saved)
	for i, k in data.Order do
		if typeof(k) == "string" then saved[k] = i end
	end
	refresh()
end
local logEvent = RS:WaitForChild("FishLog") :: RemoteEvent
logEvent.OnClientEvent:Connect(takeOrder)
task.spawn(function()
	local ok, data = pcall(function() return (RS:WaitForChild("GetFishLog") :: RemoteFunction):InvokeServer() end)
	if ok then takeOrder(data) end
end)

local sendToken = 0
local function moveTool(tool: Tool, target: Tool)
	local list = {}
	for _, t in order do if t ~= tool then table.insert(list, t) end end
	local at = table.find(list, target) or #list
	if (table.find(order, tool) or 0) < (table.find(order, target) or 0) then at += 1 end   -- dragged right / down: after it
	table.insert(list, math.clamp(at, 1, #list + 1), tool)
	local keys = {}
	table.clear(saved)
	for i, t in list do
		local k = keyOf(t)
		if k then
			saved[k] = i
			table.insert(keys, k)
		end
	end
	rebuild()
	sendToken += 1
	local mine = sendToken
	task.delay(0.6, function()   -- one save for a burst of moves
		if mine == sendToken then remote:FireServer("Order", keys) end
	end)
end

-- the tile under a point (gui coordinates, as InputObject.Position): the bar first, then the open bag
local function tileAt(pos: Vector2): Tool?
	for _, cache in { barTiles, bagPanel.Visible and gridTiles or {} } do
		for t, b in cache do
			if not b.Visible then continue end
			local p, s = b.AbsolutePosition, b.AbsoluteSize
			if pos.X >= p.X and pos.X <= p.X + s.X and pos.Y >= p.Y and pos.Y <= p.Y + s.Y then return t end
		end
	end
	return nil
end

local function endDrag()
	if dragging then dragging.ghost:Destroy() end
	dragging = nil
	press = nil
end
UIS.InputChanged:Connect(function(input: InputObject)
	if not press or (input.UserInputType ~= Enum.UserInputType.MouseMovement and input.UserInputType ~= Enum.UserInputType.Touch) then return end
	local pos = Vector2.new(input.Position.X, input.Position.Y)
	if not dragging then
		if (pos - press.from).Magnitude < DRAG_START or not press.tile.Parent then return end
		-- the ghost: a copy of the tile, half see-through, following the pointer
		local ghost = press.tile:Clone()
		ghost.Name = "DragGhost"
		ghost.AnchorPoint = Vector2.new(0.5, 0.5)
		ghost.Active, ghost.ZIndex = false, 10
		ghost.BackgroundTransparency = 0.25
		for _, d in ghost:GetDescendants() do
			if d:IsA("GuiObject") then d.ZIndex = 11 end
			if d.Name == "ItemName" then (d :: TextLabel).Visible = false end   -- the tile itself still shows it
		end
		new("UIScale", ghost, { Scale = SCALE * 1.08 })
		ghost.Parent = gui
		dragging = { tool = press.tool, ghost = ghost }
	end
	dragging.ghost.Position = UDim2.fromOffset(pos.X, pos.Y)
end)
UIS.InputEnded:Connect(function(input: InputObject)
	if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then return end
	if input == longTouch then
		longTouch = nil
		task.delay(0.1, function() suppressClick = nil end)
	end
	if dragging then
		local tool = dragging.tool
		local target = tileAt(Vector2.new(input.Position.X, input.Position.Y))
		suppressClick = tool   -- released over its own tile, a drag must not also hold / put away the tool
		task.delay(0.1, function() if suppressClick == tool then suppressClick = nil end end)
		-- (sorted: a place in the bag means nothing then, only one in the bar)
		if target and target ~= tool and (barTiles[target] or not sortBy) then moveTool(tool, target) end
	end
	endDrag()
end)

-- other scripts: the tools in the player's order
local orderFn = new("BindableFunction", gui, { Name = "Order" })
orderFn.OnInvoke = function(): { Tool }
	return items()
end

local function watch(holder: Instance)
	holder.ChildAdded:Connect(refresh)
	holder.ChildRemoved:Connect(refresh)
	refresh()
end
player.ChildAdded:Connect(function(c) if c:IsA("Backpack") then watch(c) end end)
local bp = player:FindFirstChildOfClass("Backpack")
if bp then watch(bp) end
player.CharacterAdded:Connect(watch)
if player.Character then watch(player.Character) end

local KEYS = { Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three, Enum.KeyCode.Four, Enum.KeyCode.Five,
	Enum.KeyCode.Six, Enum.KeyCode.Seven, Enum.KeyCode.Eight, Enum.KeyCode.Nine }
UIS.InputBegan:Connect(function(input, processed)
	if processed or UIS:GetFocusedTextBox() then return end
	local i = table.find(KEYS, input.KeyCode)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if i and hum then
		-- 2026-12-13: no rods in the menu or on PLAY's scripted walk (MenuWalking: a local flag from MainMenu.client)
		if player:GetAttribute("InMenu") == true or player:GetAttribute("MenuWalking") == true then return end
		local t = order[i]
		if t then
			toggle(hum, t)
		end
	elseif input.KeyCode == Enum.KeyCode.Backquote then
		openBag(not bagPanel.Visible)
	end
end)
