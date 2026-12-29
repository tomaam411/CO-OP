--!strict
-- RestaurantRename (2026-12-13, the user: the owner can rename their restaurant on its sign; 2026-12-28: and hang any
-- catch from their bag on it). The Restaurant window: its button stands in the top bar while you are in or at your own
-- restaurant. Type a name and Save (or Enter), empty = "<you>'s FISH & DINE"; tap a fish and it hangs on the
-- sign for everyone. The server checks all of it and answers with the reason when it says no.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")

local UI = require(RS:WaitForChild("UITheme")) :: any
local F = require(RS:WaitForChild("FishingConfig")) :: any
local Rarity = require(RS:WaitForChild("Rarity")) :: any
local Mutations = require(RS:WaitForChild("Mutations")) :: any
local FishBuilder = require(RS:WaitForChild("FishBuilder")) :: any
local MutationLook = require(RS:WaitForChild("MutationLook")) :: any
local RestCfg = require(RS:WaitForChild("RestaurantConfig")) :: any
local C = UI.Color
local new = UI.New
local player = Players.LocalPlayer
local renameFn = RS:WaitForChild("RestaurantRename") :: RemoteFunction
local fishFn = RS:WaitForChild("RestaurantSignFish") :: RemoteFunction
local openEv = RS:WaitForChild("RestaurantRenameOpen") :: RemoteEvent
local WARN = C.buoy:Lerp(C.cream, 0.35)   -- the buoy red, light enough to read as text on the dark window
local OWN_FISH = "BlueTang"               -- the sign's own fish (IslandBuilder.SignTrim)
local NEAR = 45                           -- studs from your front door that still count as "at" the restaurant

-- in your own dining room, or outside near its front door
local function atHome(): boolean
	local pier = player:GetAttribute("Pier")
	if pier == nil or player:GetAttribute("InMenu") == true then return false end
	local inside = player:GetAttribute("Interior")
	if inside ~= nil then return inside == pier end
	local ch = player.Character
	local root = ch and ch:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then return false end
	for _, d in CollectionService:GetTagged("HouseDoor") do
		if d:IsA("BasePart") and d:GetAttribute("Island") == pier and d:GetAttribute("Door") == 0 then
			return (d.Position - root.Position).Magnitude < NEAR
		end
	end
	return false
end

-- ================================================================ the window
local gui = new("ScreenGui", player:WaitForChild("PlayerGui"), { Name = "RestaurantRename", ResetOnSpawn = false,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling, DisplayOrder = 8 })
local W, H, PHONE = UI.MenuSize(508, 470)
local win = UI.Window(gui, W, H, "Restaurant", "", "RestaurantRename")
local ROW = PHONE and 44 or 36
local input = UI.DarkInput(win.Body, "")
input.Position, input.Size, input.Name = UDim2.new(), UDim2.new(1, -108, 0, ROW), "Name"
local save = UI.DarkButton(win.Body, "Save", true)
save.Name, save.AnchorPoint, save.Position, save.Size, save.TextSize = "Save", Vector2.new(1, 0), UDim2.fromScale(1, 0), UDim2.fromOffset(98, ROW), 18
-- one line under it: the fish on the sign or the one under the pointer; a server's answer takes its place for a moment
local line = UI.Label(win.Body, "", 16, C.soft, UI.Font.Label, { Name = "Line", Position = UDim2.fromOffset(2, ROW + 8),
	Size = UDim2.new(1, -60, 0, 20), TextTruncate = Enum.TextTruncate.AtEnd })
local count = UI.Label(win.Body, "", 16, C.mute, UI.Font.Body, { Name = "Count", AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -2, 0, ROW + 8), Size = UDim2.fromOffset(48, 20), TextXAlignment = Enum.TextXAlignment.Right })
local TILE = 74
local grid = new("ScrollingFrame", win.Body, { Name = "Fish", Position = UDim2.fromOffset(0, ROW + 36), Size = UDim2.new(1, 0, 1, -ROW - 36),
	BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 4, ScrollBarImageColor3 = C.mute, CanvasSize = UDim2.new(),
	AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollingDirection = Enum.ScrollingDirection.Y })
new("UIGridLayout", grid, { CellSize = UDim2.fromOffset(TILE, TILE), CellPadding = UDim2.fromOffset(5, 5), SortOrder = Enum.SortOrder.LayoutOrder })
new("UIPadding", grid, { PaddingTop = UDim.new(0, 2), PaddingLeft = UDim.new(0, 2), PaddingBottom = UDim.new(0, 2) })   -- room for the selected line

type Fish = { Id: string, Sp: string, Va: any, Sh: any, Kg: number?, Rarity: any }   -- Id "" = the sign's own fish
local tiles: { [string]: { b: TextButton, edge: UIStroke, name: string } } = {}
local chosen = ""
local over: string? = nil
local said = 0
local function showLine()
	local t = tiles[over or chosen]
	line.Text, line.TextColor3 = t and t.name or "", over and C.cream or C.soft
end
local function say(text: string, good: boolean?)
	said += 1
	local mine = said
	line.Text, line.TextColor3 = text, good and C.cream or WARN
	task.delay(good and 1.5 or 4, function() if mine == said then showLine() end end)
end
local function mark()
	for id, t in tiles do
		local on = id == chosen
		t.edge.Color, t.edge.Transparency, t.edge.Thickness = on and C.cream or C.trim, on and 0 or UI.EDGE, on and 2 or 1
	end
end

local busy = false
local function ask(fn: RemoteFunction, arg: string): boolean
	if busy or not win.IsOpen() then return false end
	busy = true
	local ok, good, msg = pcall(function() return fn:InvokeServer(arg) end)
	busy = false
	if ok and good == true then return true end
	say(ok and type(msg) == "string" and msg or "Couldn't reach the server. Try again.")
	return false
end

local function tile(f: Fish, order: number)
	local b = new("TextButton", grid, { Name = f.Sp, Text = "", AutoButtonColor = false, LayoutOrder = order, BackgroundColor3 = C.well, BackgroundTransparency = 0.3 })
	new("UICorner", b, { CornerRadius = UDim.new(0, 3) })
	local mu = Mutations.Get(f.Va)
	local words = (f.Sh == true and f.Va ~= "Shiny" and "Shiny " or "") .. (mu and mu.Name .. " " or "")
	tiles[f.Id] = { b = b, edge = UI.Edge(b), name = words .. F.DisplayName(f.Sp) }
	local model = FishBuilder.Get(f.Sp)
	if model then
		local _, size = model:GetBoundingBox()
		MutationLook.Apply(model, f.Va, math.max(size.X, size.Y, size.Z), true, false, f.Sh == true)
		UI.Picture(b, model, "fish", { Name = "Icon", AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 5), Size = UDim2.fromOffset(TILE - 8, TILE - 26) })
	end
	if f.Rarity then
		new("UICorner", new("Frame", b, { Name = "Rarity", BackgroundColor3 = Rarity.Get(f.Rarity).Color, AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -6, 0, 6), Size = UDim2.fromOffset(8, 8), ZIndex = 2 }), { CornerRadius = UDim.new(1, 0) })
	end
	if f.Kg then
		UI.Label(b, string.format(f.Kg >= 100 and "%.0f kg" or "%.2f kg", f.Kg), 14, C.cream, UI.Font.Label, { AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 0, 1, -4), Size = UDim2.new(1, 0, 0, 14), TextXAlignment = Enum.TextXAlignment.Center, ZIndex = 2 })
	end
	b.MouseEnter:Connect(function() b.BackgroundTransparency = 0.1; over = f.Id; showLine() end)
	b.MouseLeave:Connect(function()
		b.BackgroundTransparency = 0.3
		if over == f.Id then over = nil; showLine() end
	end)
	b.Activated:Connect(function()
		if not ask(fishFn, f.Id) then return end   -- (the one already up too: an appraisal may have changed its look)
		chosen = f.Id
		mark()
		showLine()
	end)
end

-- the sign's own fish first, then what is in the bag: the rarest first, the heaviest of them first
local filling = 0
local function clear()
	filling += 1
	for _, t in tiles do t.b:Destroy() end
	table.clear(tiles)
	over = nil
end
win.Opened.Event:Connect(function(open: boolean)   -- closed: the fish models go, once the window has faded
	if open then return end
	local mine = filling
	task.delay(0.15, function() if mine == filling and not win.IsOpen() then clear() end end)
end)
local function fill(sign: any)
	clear()
	local mine = filling
	chosen = type(sign) == "table" and sign.Id or ""
	local list: { Fish } = {}
	local have = chosen == ""
	for _, holder in { player:FindFirstChildOfClass("Backpack") :: any, player.Character } do
		for _, t in holder:GetChildren() do
			local id = t:IsA("Tool") and t:GetAttribute("FishId")
			if type(id) == "string" then
				have = have or id == chosen
				table.insert(list, { Id = id, Sp = t:GetAttribute("Species"), Va = t:GetAttribute("Variant"), Sh = t:GetAttribute("Shiny"),
					Kg = tonumber(t:GetAttribute("Weight")), Rarity = t:GetAttribute("Rarity") })
			end
		end
	end
	table.sort(list, function(a, b)
		local ra, rb = Rarity.Get(a.Rarity).Rank, Rarity.Get(b.Rarity).Rank
		if ra ~= rb then return ra > rb end
		if a.Kg ~= b.Kg then return (a.Kg or 0) > (b.Kg or 0) end
		return a.Id < b.Id
	end)
	if not have then table.insert(list, 1, { Id = chosen, Sp = sign.Sp, Va = sign.Va, Sh = sign.Sh, Kg = nil, Rarity = nil }) end   -- sold or eaten since: still on the sign
	table.insert(list, 1, { Id = "", Sp = OWN_FISH, Va = nil, Sh = nil, Kg = nil, Rarity = nil })
	for i, f in list do
		if i % 8 == 0 then task.wait() end   -- a full bag is many models: a few a frame
		if mine ~= filling then return end
		tile(f, i)
	end
	mark()
	showLine()
end

-- keep the box to MaxName characters as you type (the server checks again)
local function counted()
	count.Text = tostring(utf8.len(input.Text) or "?") .. "/" .. RestCfg.MaxName
end
input:GetPropertyChangedSignal("Text"):Connect(function()
	local n = utf8.len(input.Text)
	local cut = n and n > RestCfg.MaxName and utf8.offset(input.Text, RestCfg.MaxName + 1)
	if cut then input.Text = input.Text:sub(1, cut - 1) return end
	counted()
end)
local function send()
	if ask(renameFn, input.Text) then say("Saved", true) end
end
save.Activated:Connect(send)
input.FocusLost:Connect(function(enter: boolean) if enter then send() end end)

local function close()
	input:ReleaseFocus()
	win.SetOpen(false)
end
new("BindableEvent", gui, { Name = "SetOpen" }).Event:Connect(function(v: any)   -- (UI.CloseOthers: another menu opened)
	if not v then close() end
end)
UIS.InputBegan:Connect(function(io: InputObject)
	if win.IsOpen() and (io.KeyCode == Enum.KeyCode.Escape or io.KeyCode == Enum.KeyCode.ButtonB) then close() end
end)
player.CharacterAdded:Connect(close)
openEv.OnClientEvent:Connect(function(pier: any, raw: any, sign: any)
	if type(pier) ~= "string" then return end
	input.PlaceholderText = (RestCfg.DefaultFor(player.DisplayName):gsub("\n", " "))
	input.Text = type(raw) == "string" and raw or ""
	counted()
	UI.CloseOthers("RestaurantRename")
	win.SetOpen(true)
	fill(sign)
end)

-- the top-bar button: a hanging sign with a fish on it, there only while you are at your restaurant
local tab = UI.TopButton("Restaurant", 6, "Restaurant")
do
	local P = C.cream
	UI.Line(tab, 8, 11, 36, 11, P, 0, 2)
	UI.Line(tab, 14, 11, 14, 17, P, 0, 2)
	UI.Line(tab, 30, 11, 30, 17, P, 0, 2)
	UI.Stroke(new("Frame", tab, { BackgroundTransparency = 1, Position = UDim2.fromOffset(10, 18), Size = UDim2.fromOffset(24, 15) }), P, 0, 2)
	new("UICorner", new("Frame", tab, { BackgroundColor3 = P, Position = UDim2.fromOffset(15, 23), Size = UDim2.fromOffset(10, 5) }), { CornerRadius = UDim.new(1, 0) })
	UI.Line(tab, 24, 25, 29, 22, P, 0, 2)
	UI.Line(tab, 24, 25, 29, 28, P, 0, 2)
end
tab.Visible = false
tab.Activated:Connect(function()
	if win.IsOpen() then close() else openEv:FireServer() end
end)
while true do
	local home = atHome()
	tab.Visible = home
	if not home and win.IsOpen() then close() end   -- walked off
	task.wait(0.5)
end
