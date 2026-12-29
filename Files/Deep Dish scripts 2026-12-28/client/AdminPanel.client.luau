-- AdminPanel:
--  * for everyone: the announcement banner (a paper note at the top of the screen). A second argument from the server is
--    its heading (a private note from an admin, a fishing event).
--  * for the owners only (the server sets the player attribute IsAdmin; it re-checks the UserId on every call): the
--    Harbourmaster window in the dark house style (2026-11-21, the user's brief): a header with search, minimise and close;
--    a rail of tabs on the left: Players (list, card, activity log, notify / mute / kick / ban / configure), Fish (give,
--    spawn, remove from a bag, luck events), Weather (weather, storms, time, holding the cycles), Money (one player or the
--    whole server: add / remove / set), Levels (add XP / set level / reset) and Server (speed / fly / noclip, broadcast,
--    diagnostics, hide all GUI for recording). Open with F2 or the Admin tab on the left edge; H hides / shows every GUI.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Lighting = game:GetService("Lighting")

local UI = require(RS:WaitForChild("UITheme"))
local C, F, new = UI.Color, UI.Font, UI.New
local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local remotes = RS:WaitForChild("Admin")
local Request = remotes:WaitForChild("Request")

-- ================================================================ announcement banner (all players)
do
	local gui = new("ScreenGui", nil, { Name = "Announcement", ResetOnSpawn = false, DisplayOrder = 20, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
	-- a paper note, as tall as its text
	local HOME = UDim2.new(0.5, 0, 0, 64)
	local banner = new("Frame", gui, { Name = "Banner", Visible = false, BackgroundColor3 = C.cream, AnchorPoint = Vector2.new(0.5, 0),
		Position = HOME, Size = UDim2.fromOffset(540, 0), AutomaticSize = Enum.AutomaticSize.Y })
	new("UICorner", banner, { CornerRadius = UDim.new(0, 3) })
	new("UIPadding", banner, { PaddingLeft = UDim.new(0, 24), PaddingRight = UDim.new(0, 24), PaddingTop = UDim.new(0, 11), PaddingBottom = UDim.new(0, 13) })
	new("UIListLayout", banner, { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2) })
	local heading = UI.Label(banner, "", 15, C.inkSoft, F.Label, { TextXAlignment = Enum.TextXAlignment.Center, LayoutOrder = 1 })
	local text = UI.Label(banner, "", 18, C.ink, F.Body, { TextXAlignment = Enum.TextXAlignment.Center, TextWrapped = true,
		Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 2 })
	gui.Parent = playerGui
	local luck = UI.Label(gui, "", 16, C.cream, F.Label, {
		Name = "GlobalLuck", Visible = false, TextStrokeColor3 = C.well, TextStrokeTransparency = 0.4,
		AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 6),
		Size = UDim2.fromOffset(168, 24), TextXAlignment = Enum.TextXAlignment.Center,
	})
	task.spawn(function()
		while gui.Parent do
			local left = (RS:GetAttribute("GlobalLuckEnds") or 0) - workspace:GetServerTimeNow()
			luck.Visible = left > 0 and not player:GetAttribute("InMenu")
			if luck.Visible then
				luck.Text = string.format("%dx luck  %02d:%02d", RS:GetAttribute("GlobalLuck") or 1, left // 60, left % 60)
			end
			task.wait(1)
		end
	end)
	local stamp = 0
	remotes:WaitForChild("Announcement").OnClientEvent:Connect(function(str, title)
		if typeof(str) ~= "string" then return end
		stamp += 1
		local mine = stamp
		-- (the server sends its headings in capitals)
		heading.Text = typeof(title) == "string" and title:sub(1, 1) .. title:sub(2):lower() or ""
		heading.Visible = heading.Text ~= ""
		text.Text = str
		banner.Visible = true
		if not (game:GetService("GuiService").ReducedMotionEnabled or player:GetAttribute("Set_ReduceMotion")) then
			banner.Position = HOME - UDim2.fromOffset(0, 12)
			TweenService:Create(banner, TweenInfo.new(0.18, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), { Position = HOME }):Play()
		end
		task.delay(8, function() if stamp == mine then banner.Visible = false end end)
	end)
end

-- ================================================================ owners only from here
if not player:GetAttribute("IsAdmin") then
	player:GetAttributeChangedSignal("IsAdmin"):Wait()
	if not player:GetAttribute("IsAdmin") then return end
end

local Rarity = require(RS:WaitForChild("Rarity"))
local FishCFG = require(RS:WaitForChild("FishConfig"))
local FishBuilder = require(RS:WaitForChild("FishBuilder"))
local Econ = require(RS:WaitForChild("EconomyConfig"))
local Weather = RS:WaitForChild("Weather")

local W, H = 900, 548
local BAD = C.buoy:Lerp(C.cream, 0.35)   -- the buoy red, light enough to read as text on the dark window
local gui = new("ScreenGui", nil, { Name = "AdminPanel", ResetOnSpawn = false, DisplayOrder = 7,   -- above the HUD (6), like the other menus
	 ZIndexBehavior = Enum.ZIndexBehavior.Sibling })

-- the Admin tab on the left edge
local tab = new("TextButton", gui, { Name = "Tab", AutoButtonColor = false, Text = "", Position = UDim2.new(0, 0, 0.5, 56),
	Size = UDim2.fromOffset(34, 66), BackgroundColor3 = C.deck, BackgroundTransparency = UI.GLASS })
new("UICorner", tab, { CornerRadius = UDim.new(0, 5) })
UI.Edge(tab)
local tabLabel = UI.Label(tab, "Admin", 16, C.cream, F.Label, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(60, 16), Rotation = -90, TextXAlignment = Enum.TextXAlignment.Center })
if UI.IsPhone() then   -- a phone (2026-12-01): the left edge is the thumbstick's, so a small flat tab top left under the top bar
	tab.Position, tab.Size = UDim2.fromOffset(12, 4), UDim2.fromOffset(72, 34)
	tabLabel.Rotation = 0
	-- and off the screen while another menu is open (it sat on their titles)
	local function place() local m = player:GetAttribute("OpenMenu"); tab.Visible = m == nil or m == "AdminPanel" end
	player:GetAttributeChangedSignal("OpenMenu"):Connect(place)
	place()
end

-- "Harbourmaster" is the name the treasure map and the bestiary watch to roll themselves up
-- a phone (2026-12-01): the desk keeps its width (shrunk just enough to fit) and gets as tall as the screen allows;
-- the pages keep their layout and scroll inside it
local PHONE = UI.IsPhone()
local DESK_H = H - 88   -- the body's height on a computer: the pages are laid out for it
if PHONE then
	local a = UI.PhoneArea()
	H = math.floor(a.Y / math.min(1, a.X / W))
end
local win = UI.Window(gui, W, H, "Harbourmaster", "", "Harbourmaster")
-- the line under the sign only answers what was just done; a phone has no room under it, so it stands beside the sign
win.Sub.Size, win.Sub.Visible, win.Sub.TextTruncate = UDim2.new(1, -370, 0, 18), true, Enum.TextTruncate.AtEnd
if PHONE then win.Sub.Position, win.Sub.Size = UDim2.fromOffset(214, 13), UDim2.new(1, -574, 0, 18) end
local body: GuiObject = win.Body
if PHONE then
	body = new("ScrollingFrame", win.Body, { Name = "Desk", BackgroundTransparency = 1, BorderSizePixel = 0, Size = UDim2.fromScale(1, 1),
		CanvasSize = UDim2.new(1, -6, 0, DESK_H), ScrollingDirection = Enum.ScrollingDirection.Y, ScrollBarThickness = 4, ScrollBarImageColor3 = C.mute })
end

-- ---------------------------------------------------------------- header: status line, search, minimise
local sayStamp = 0
local function say(str: string, bad: boolean?)
	sayStamp += 1
	local mine = sayStamp
	win.Sub.Text, win.Sub.TextColor3 = str, bad and BAD or C.cream
	task.delay(5, function() if sayStamp == mine then win.Sub.Text = "" end end)
end

local search = UI.DarkInput(win.Root, "Search players and fish")
search.AnchorPoint, search.Position, search.Size, search.TextSize = Vector2.new(1, 0), PHONE and UDim2.new(1, -106, 0, 8) or UDim2.new(1, -92, 0, 14), UDim2.fromOffset(240, 32), 16
local searchPad = search:FindFirstChildOfClass("UIPadding")
if searchPad then searchPad.PaddingLeft = UDim.new(0, 30) end
do   -- magnifier (children of the box are shifted by its padding)
	local lens = new("Frame", search, { BackgroundTransparency = 1, Position = UDim2.fromOffset(-21, 8), Size = UDim2.fromOffset(11, 11) })
	new("UICorner", lens, { CornerRadius = UDim.new(0.5, 0) })
	UI.Stroke(lens, C.soft, 0, 2)
	UI.Line(search, -11.5, 18, -7, 22.5, C.soft, 0, 2)
end

local ms = PHONE and 44 or 36
local mini = new("TextButton", win.Root, { Name = "Minimise", Text = "", AutoButtonColor = false, AnchorPoint = Vector2.new(1, 0),
	Position = PHONE and UDim2.new(1, -56, 0, 4) or UDim2.new(1, -50, 0, 12), Size = UDim2.fromOffset(ms, ms), BackgroundTransparency = 1 })
UI.Line(mini, ms / 2 - 8, ms / 2, ms / 2 + 8, ms / 2, C.soft, 0, 3)
UI.Hover(mini)
local minimised = false
mini.Activated:Connect(function()
	minimised = not minimised
	win.Body.Visible = not minimised
	TweenService:Create(win.Root, TweenInfo.new(0.25, Enum.EasingStyle.Quart, Enum.EasingDirection.Out),
		{ Size = UDim2.fromOffset(W, minimised and 72 or H) }):Play()
end)

local function call(action: string, ...): (any, any)
	local args = table.pack(...)
	local ok, res, msg = pcall(function() return Request:InvokeServer(action, table.unpack(args, 1, args.n)) end)
	if not ok then say("No answer from the server.", true) return false, nil end
	if typeof(msg) == "string" then say(msg, not res) end
	return res, msg
end
-- the panel's own polling (log, bag, diagnostics): no status line, failures stay quiet
local function read(action: string, id: number?): any
	local ok, res, data = pcall(function() return Request:InvokeServer(action, id) end)
	return ok and res and typeof(data) == "table" and data or nil
end

-- ---------------------------------------------------------------- small builders (design pixels inside a page)
local function at(o: GuiObject, x: number, y: number, w: number, h: number): any
	o.Position, o.Size = UDim2.fromOffset(x, y), UDim2.fromOffset(w, h)
	return o
end
local function heading(parent: Instance, text: string, x: number, y: number, w: number?): TextLabel
	return UI.Label(parent, text, 16, C.soft, F.Label, { Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w or 240, 18) })
end
local function button(parent: Instance, text: string, x: number, y: number, w: number, h: number?, primary: boolean?): TextButton
	return at(UI.DarkButton(parent, text, primary), x, y, w, h or 30)
end
local function input(parent: Instance, ph: string, x: number, y: number, w: number): TextBox
	return at(UI.DarkInput(parent, ph), x, y, w, 30)
end
local function text(parent: Instance, str: string, size: number, color: Color3, x: number, y: number, w: number, font: Enum.Font?): TextLabel
	return UI.Label(parent, str, size, color, font or F.Body, { Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, size + 4),
		TextTruncate = Enum.TextTruncate.AtEnd })
end
local function list(parent: Instance, x: number, y: number, w: number, h: number): ScrollingFrame
	local holder = at(new("Frame", parent, { BackgroundTransparency = 1 }), x, y, w, h)
	return UI.DarkList(holder)
end
-- a button that wants a second click within 3 s (permanent or wide actions); danger = the second click is on a red button
-- laid over the first
local function twoClick(b: TextButton, armedText: string, fn: () -> (), danger: boolean?)
	local plain, armed = b.Text, -math.huge
	local confirm = danger and UI.Button(b.Parent :: Instance, armedText, true)
	if confirm then confirm.Position, confirm.Size, confirm.Visible = b.Position, b.Size, false end
	local function show(on: boolean)
		if confirm then b.Visible, confirm.Visible = not on, on else b.Text = on and armedText or plain end
	end
	local function press()
		if os.clock() - armed > 3 then
			local at = os.clock()
			armed = at
			show(true)
			task.delay(3, function() if armed == at then show(false) end end)
			return
		end
		armed = -math.huge
		show(false)
		fn()
	end
	b.Activated:Connect(press)
	if confirm then confirm.Activated:Connect(press) end
end
local function prettyName(id: string): string
	return (id:gsub("(%l)(%u)", "%1 %2"))
end
local function commas(n: number): string
	local s = tostring(math.floor(n))
	while true do
		local r, k = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
		s = r
		if k == 0 then return s end
	end
end

-- ---------------------------------------------------------------- line-drawn tab icons (44 x 44 design box, scaled)
local function icon(parent: Instance, kind: string, size: number, color: Color3, props: { [string]: any }?): Frame
	local box = new("Frame", parent, { Name = "Icon", BackgroundTransparency = 1, Size = UDim2.fromOffset(44, 44) })
	for k, v in props or {} do (box :: any)[k] = v end
	new("UIScale", box, { Scale = size / 44 })
	local P = color
	local function ring(x: number, y: number, d: number, t: number?)
		local r = new("Frame", box, { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(d, d) })
		new("UICorner", r, { CornerRadius = UDim.new(0.5, 0) })
		UI.Stroke(r, P, 0, t or 2)
	end
	local function ln(a: number, b: number, c: number, d: number, t: number?) UI.Line(box, a, b, c, d, P, 0, t or 2) end
	if kind == "Players" then        -- head and shoulders
		ring(22, 15, 12)
		ln(10, 36, 13, 28); ln(13, 28, 31, 28); ln(31, 28, 34, 36)
	elseif kind == "Fish" then       -- body, tail, eye
		ln(8, 22, 16, 15); ln(16, 15, 28, 15); ln(28, 15, 34, 22); ln(34, 22, 28, 29); ln(28, 29, 16, 29); ln(16, 29, 8, 22)
		ln(34, 22, 40, 15); ln(40, 15, 40, 29); ln(40, 29, 34, 22)
		ring(14, 21, 3, 1.5)
	elseif kind == "Weather" then    -- sun behind a cloud
		ring(16, 16, 11)
		for i = 0, 4 do
			local a = math.rad(150 + i * 45)
			ln(16 + math.cos(a) * 9, 16 + math.sin(a) * 9, 16 + math.cos(a) * 13, 16 + math.sin(a) * 13, 1.5)
		end
		ring(22, 27, 12); ring(31, 26, 10)
		ln(14, 33, 38, 33)
	elseif kind == "Money" then      -- a coin with its rim
		ring(22, 22, 26); ring(22, 22, 17, 1.5)
		ln(22, 15, 22, 29, 2)
	elseif kind == "Levels" then     -- three rising chevrons
		for i = 0, 2 do
			local y = 30 - i * 8
			ln(12, y + 4, 22, y - 4); ln(22, y - 4, 32, y + 4)
		end
	else                             -- "Server": a lighthouse
		ln(17, 36, 19, 14); ln(27, 36, 25, 14); ln(19, 14, 25, 14); ln(14, 36, 30, 36)
		ln(18, 22, 26, 22, 1.5); ln(17.5, 29, 26.5, 29, 1.5)
		ln(22, 14, 22, 9); ln(14, 8, 9, 6, 1.5); ln(30, 8, 35, 6, 1.5)
	end
	return box
end
local function tint(box: Frame, color: Color3)
	for _, d in box:GetDescendants() do
		if d:IsA("UIStroke") then d.Color = color elseif d:IsA("Frame") then d.BackgroundColor3 = color end
	end
end

-- ---------------------------------------------------------------- the rail and the pages
local RAIL_W = 168
local TABS = { "Players", "Fish", "Weather", "Money", "Levels", "Server" }
local rail = new("Frame", body, { Name = "Rail", BackgroundTransparency = 1, Size = UDim2.new(0, RAIL_W, 1, 0) })
local pagesRoot = new("Frame", body, { Name = "Pages", BackgroundTransparency = 1, ClipsDescendants = true,
	Position = UDim2.fromOffset(RAIL_W + 14, 0), Size = UDim2.new(1, -(RAIL_W + 14), 1, 0) })
local pages: { [string]: Frame } = {}
local update: { [string]: () -> () } = {}   -- per page: re-read the live values while it shows
for _, name in TABS do
	pages[name] = new("Frame", pagesRoot, { Name = name, BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Visible = false })
end
local tabs = {}
local current = ""
local refresh   -- forward
local function setTab(name: string)
	if name == current then return end
	local was = current
	current = name
	for n, t in tabs do
		local on = n == name
		t.button:SetAttribute("Selected", on)
		t.label.TextColor3 = on and C.ink or C.cream
		tint(t.icon, on and C.ink or C.cream)
	end
	for n, p in pages do p.Visible = n == name end
	if was ~= "" then   -- the new page slides in from the side its tab is on
		local dir = (table.find(TABS, name) or 0) > (table.find(TABS, was) or 0) and 1 or -1
		local p = pages[name]
		p.Position = UDim2.fromOffset(0, 24 * dir)
		TweenService:Create(p, TweenInfo.new(0.26, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), { Position = UDim2.new() }):Play()
	end
	if refresh then refresh(true) end
end
for i, name in TABS do
	local b = UI.DarkButton(rail, "")
	b.Name, b.Position, b.Size = name, UDim2.fromOffset(0, (i - 1) * 62), UDim2.fromOffset(RAIL_W, 54)
	local face = b:FindFirstChild("Face")
	local mark = icon(face, name, 30, C.cream, { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 12, 0.5, 0) })
	local label = UI.Label(face, name, 19, C.cream, F.Label, { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 52, 0.5, 0),
		Size = UDim2.new(1, -58, 0, 22) })
	b.Activated:Connect(function() setTab(name) end)
	tabs[name] = { button = b, label = label, icon = mark }
end

-- ---------------------------------------------------------------- the selected player (every tab acts on them)
local selectedId = player.UserId
local function selected(): Player? return Players:GetPlayerByUserId(selectedId) end
local targetLines: { TextLabel } = {}
local function targetLine(parent: Instance, x: number, y: number, w: number)
	table.insert(targetLines, UI.Label(parent, "", 17, C.cream, F.Body, { Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, 20),
		RichText = true, TextTruncate = Enum.TextTruncate.AtEnd }))
end
local function tagOf(p: Player, onCream: boolean?): (string, Color3)
	if p:GetAttribute("AdminMuted") then return "Muted", onCream and C.bad or BAD end
	return p:GetAttribute("IsAdmin") and "Owner" or "", onCream and C.inkSoft or C.soft
end
local function avatar(id: number): string
	return string.format("rbxthumb://type=AvatarHeadShot&id=%d&w=150&h=150", id)
end

-- ================================================================ PLAYERS
local logRows, rebuildPlayers
do
	local page = pages.Players
	-- the card
	local card = at(new("Frame", page, { BackgroundColor3 = C.raised }), 0, 0, 196, 148)
	new("UICorner", card, { CornerRadius = UDim.new(0, 6) })
	local pic = at(new("ImageLabel", card, { BackgroundColor3 = C.well, ScaleType = Enum.ScaleType.Crop }), 12, 12, 64, 64)
	new("UICorner", pic, { CornerRadius = UDim.new(0, 3) })
	local disp = text(card, "", 19, C.cream, 86, 16, 102, F.Title)
	local rank = text(card, "", 16, C.soft, 86, 42, 102, F.Label)
	local uname = text(card, "", 17, C.soft, 12, 88, 172)
	local uid = text(card, "", 15, C.soft, 12, 112, 172)
	local reason = input(page, "Message or reason", 0, 158, 196)
	local notify = button(page, "Notify", 0, 198, 196)
	local mute = button(page, "Mute", 0, 234, 196)
	local kick = button(page, "Kick", 0, 270, 196)
	local ban = button(page, "Ban", 0, 306, 196)
	local configure = button(page, "More", 0, 342, 196)
	notify.Activated:Connect(function() if call("Notify", selectedId, reason.Text) then reason.Text = "" end end)
	mute.Activated:Connect(function() call("Mute", selectedId) end)
	kick.Activated:Connect(function() call("Kick", selectedId, reason.Text) end)
	twoClick(ban, "Confirm ban", function() call("Ban", selectedId, reason.Text) end, true)

	-- middle: the activity log, or the configure actions
	local midTitle = heading(page, "Activity", 208, 0)
	local logList = list(page, 208, 22, 236, 438)
	local conf = at(new("Frame", page, { BackgroundTransparency = 1, Visible = false }), 208, 22, 236, 438)
	local cfg = {
		{ "Teleport to", function() call("Teleport", selectedId) end },
		{ "Bring here", function() call("Bring", selectedId) end },
		{ "Respawn", function() call("Respawn", selectedId) end },
		{ "Money", function() setTab("Money") end },
		{ "Levels", function() setTab("Levels") end },
		{ "Fish", function() setTab("Fish") end },
	}
	for i, c in cfg do button(conf, c[1], 0, (i - 1) * 36, 236).Activated:Connect(c[2]) end
	configure.Activated:Connect(function()
		local on = not conf.Visible
		conf.Visible, logList.Parent.Visible = on, not on
		configure:SetAttribute("Selected", on)
		midTitle.Text = on and "" or "Activity"
	end)

	-- right: everyone in this server
	local listTitle = heading(page, "", 456, 0)
	local plist = list(page, 456, 22, 230, 438)

	function rebuildPlayers()
		for _, ch in plist:GetChildren() do if ch:IsA("TextButton") then ch:Destroy() end end
		if not selected() then selectedId = player.UserId end
		local q = string.lower(search.Text)
		local all = Players:GetPlayers()
		table.sort(all, function(a, b) return a.DisplayName:lower() < b.DisplayName:lower() end)
		local n = 0
		for _, p in all do
			if q == "" or p.Name:lower():find(q, 1, true) or p.DisplayName:lower():find(q, 1, true) or tostring(p.UserId):find(q, 1, true) then
				n += 1
				local row = UI.DarkRow(plist, "", n)
				row.Name = tostring(p.UserId)
				row.Size = UDim2.new(1, 0, 0, 46)
				local face = at(new("ImageLabel", row, { BackgroundColor3 = C.well, Image = avatar(p.UserId) }), 0, 6, 34, 34)
				new("UICorner", face, { CornerRadius = UDim.new(0, 3) })
				local on = p.UserId == selectedId   -- (picking a row rebuilds the list, so the colours are set once)
				text(row, p.DisplayName, 17, on and C.ink or C.cream, 42, 3, 120, F.Label)
				text(row, "@" .. p.Name, 15, on and C.inkSoft or C.soft, 42, 23, 120)
				local r, rc = tagOf(p, on)
				local tag = UI.Label(row, r, 15, rc, F.Label,
					{ AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.fromScale(1, 0.5), Size = UDim2.fromOffset(48, 18),
						TextXAlignment = Enum.TextXAlignment.Right })
				tag.Name = "Tag"
				UI.SelectRow(row, on)
				row.Activated:Connect(function()
					selectedId = p.UserId
					rebuildPlayers()
					refresh(true)
				end)
			end
		end
		listTitle.Text = n .. (q == "" and " online" or " found")
	end

	function logRows(entries: { any })
		for _, ch in logList:GetChildren() do if ch:IsA("TextLabel") then ch:Destroy() end end
		for i = #entries, 1, -1 do
			local e = entries[i]
			local l = UI.Label(logList, string.format('<font color="#%s">%s</font>   %s', C.mute:ToHex(), os.date("%H:%M", e.t), e.s), 17, C.cream, F.Body,
				{ RichText = true, TextWrapped = true, AutomaticSize = Enum.AutomaticSize.Y, Size = UDim2.new(1, -8, 0, 22), LayoutOrder = #entries - i })
			new("UIPadding", l, { PaddingLeft = UDim.new(0, 10), PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 4) })
		end
		if #entries == 0 then
			local l = UI.Label(logList, "Nothing yet", 17, C.mute, F.Body, { Size = UDim2.new(1, 0, 0, 32) })
			new("UIPadding", l, { PaddingLeft = UDim.new(0, 10) })
		end
	end

	function update.Players()
		local p = selected()
		if not p then return end
		pic.Image = avatar(p.UserId)
		disp.Text = p.DisplayName
		rank.Text, rank.TextColor3 = tagOf(p)
		uname.Text = "@" .. p.Name
		uid.Text = "User ID  " .. p.UserId
		mute.Text = p:GetAttribute("AdminMuted") and "Unmute" or "Mute"
		for _, row in plist:GetChildren() do   -- rows are rebuilt on join / leave; only the mute tag changes in between
			local tag = row:FindFirstChild("Tag")
			local rp = tonumber(row.Name) and Players:GetPlayerByUserId(tonumber(row.Name) :: number)
			if tag and rp then tag.Text, tag.TextColor3 = tagOf(rp, rp.UserId == selectedId) end
		end
	end
end

-- ================================================================ FISH
local bagRows, rebuildSpecies
local fishState = { species = nil :: string?, size = nil :: string?, mut = nil :: string? }
do
	local page = pages.Fish
	local spTitle = heading(page, "", 0, 0)
	local slist = list(page, 0, 22, 250, 438)
	local X = 262
	targetLine(page, X, 0, 424)
	local name = text(page, "Pick a fish", 24, C.cream, X, 26, 300, F.Title)
	local rar = text(page, "", 17, C.soft, X, 57, 300, F.Label)
	local sizeRow = at(new("Frame", page, { BackgroundTransparency = 1 }), X, 92, 424, 30)
	local give = button(page, "Give", X, 134, 136, 32, true)
	local mutBtn = button(page, "No mutation", X + 144, 134, 136, 32)   -- (2026-12-10) click: the next mutation (shared/Mutations)
	mutBtn.Name = "Mutation"
	local spawn = button(page, "Spawn ahead", X + 288, 134, 136, 32)
	local MutList = require(RS:WaitForChild("Mutations")).List
	mutBtn.Activated:Connect(function()
		local i = 0
		for k, m in MutList do if m.Id == fishState.mut then i = k end end
		local nxt = MutList[i + 1]
		fishState.mut = nxt and nxt.Id or nil
		mutBtn.Text = nxt and nxt.Name or "No mutation"
	end)
	heading(page, "Bag", X, 176)
	local bag = list(page, X, 198, 424, 76)
	local eventBtn = button(page, "Leviathan", X, 282, 136, 30)
	twoClick(button(page, "Still water", X + 144, 282, 136, 30), "Start 20 min", function() call("StillWater", true) end)
	twoClick(button(page, "End still water", X + 288, 282, 136, 30), "Confirm end", function() call("StillWater", false) end)
	eventBtn.Name = "SpawnEvent"
	eventBtn.Activated:Connect(function() call("SpawnEvent") end)
	heading(page, "Luck here", X, 322, 100)
	local boosts = { { "2x, 10 min", 2, 10 }, { "3x, 10 min", 3, 10 }, { "2x, 30 min", 2, 30 }, { "End", 1, 0 } }
	for i, b in boosts do
		button(page, b[1], X + (i - 1) * 108, 344, 100).Activated:Connect(function() call("Boost", b[2], b[3]) end)
	end
	local boostLine = text(page, "", 16, C.cream, X + 108, 321, 316)
	heading(page, "Luck on all servers", X, 390, 424)
	for i, preset in { { "2x, 1 hour", 2 }, { "3x, 10 min", 3 }, { "Stop", 1 } } do
		local b = button(page, preset[1], X + (i - 1) * 144, 412, 136)
		twoClick(b, "Confirm", function() call("GlobalBoost", preset[2]) end)
	end

	local function setSize(z: string)
		fishState.size = z
		for _, b in sizeRow:GetChildren() do
			if b:IsA("TextButton") then b:SetAttribute("Selected", b.Name == z) end
		end
	end
	local fishPic: ViewportFrame?
	local function pick(id: string)
		fishState.species = id
		local spec = FishCFG.Species[id]
		name.Text = prettyName(id)
		local r = Rarity.Get(spec.Rarity)
		rar.Text = string.format("%s, depth %d to %d", r.Name, spec.Depth[1], spec.Depth[2])
		rar.TextColor3 = r.Color
		if fishPic then fishPic:Destroy() end
		local model = FishBuilder.Get(id)
		fishPic = model and UI.Picture(page, model, "fish", { Position = UDim2.fromOffset(X + 304, 6), Size = UDim2.fromOffset(120, 76) }) or nil
		for _, ch in sizeRow:GetChildren() do if ch:IsA("TextButton") then ch:Destroy() end end
		for i, z in require(RS:WaitForChild("FishSizes")).Order do   -- (2026-12-10) the six size classes
			local b = button(sizeRow, z, (i - 1) * 71, 0, 67)
			b.Name = z
			b.Activated:Connect(function() setSize(z) end)
		end
		setSize("Normal")
		for _, row in slist:GetChildren() do
			if row:IsA("TextButton") then UI.SelectRow(row, row.Name == id) end
		end
	end
	give.Activated:Connect(function()
		if not fishState.species then say("Pick a fish first.", true) return end
		call("GiveFish", selectedId, fishState.species, fishState.size, fishState.mut)
	end)
	spawn.Activated:Connect(function()
		if not fishState.species then say("Pick a fish first.", true) return end
		call("SpawnFish", fishState.species)
	end)

	local order = {}
	for id, spec in FishCFG.Species do table.insert(order, { id = id, rank = Rarity.Get(spec.Rarity).Rank }) end
	table.sort(order, function(a, b) if a.rank ~= b.rank then return a.rank > b.rank end return a.id < b.id end)
	function rebuildSpecies()
		for _, ch in slist:GetChildren() do if ch:IsA("TextButton") then ch:Destroy() end end
		local q = string.lower(search.Text)
		local n = 0
		for _, o in order do
			local pretty = prettyName(o.id)
			if q == "" or pretty:lower():find(q, 1, true) or o.id:lower():find(q, 1, true) then
				n += 1
				local row = UI.DarkRow(slist, pretty, n)
				row.Name = o.id
				local r = Rarity.Get(FishCFG.Species[o.id].Rarity)
				local dot = new("Frame", row, { BackgroundColor3 = r.Color, AnchorPoint = Vector2.new(1, 0.5),
					Position = UDim2.new(1, -6, 0.5, 0), Size = UDim2.fromOffset(8, 8) })
				new("UICorner", dot, { CornerRadius = UDim.new(0.5, 0) })
				UI.SelectRow(row, o.id == fishState.species)
				row.Activated:Connect(function() pick(o.id) end)
			end
		end
		spTitle.Text = n .. " species"
	end

	function bagRows(entries: { any })
		for _, ch in bag:GetChildren() do if ch:IsA("TextButton") then ch:Destroy() end end
		for i, e in entries do
			local r = Rarity.Get(e.Ra)
			local row = UI.DarkRow(bag, string.format("%s, %s%.2f kg", prettyName(tostring(e.Sp)), e.Sz and tostring(e.Sz):lower() .. ", " or "", e.Kg or 0), i)
			row.TextColor3 = r.Color:Lerp(C.cream, 0.45)
			local pad = row:FindFirstChildOfClass("UIPadding")
			if pad then pad.PaddingRight = UDim.new(0, 86) end   -- the text stops short of Remove
			local rm = at(UI.DarkButton(row, "Remove"), 0, 3, 76, 26)
			rm.AnchorPoint, rm.Position, rm.TextSize = Vector2.new(1, 0), UDim2.new(1, 82, 0, 3), 15   -- out into the row's right padding
			rm.Activated:Connect(function()
				if call("RemoveFish", selectedId, e.Id) then row:Destroy() end
			end)
		end
	end

	function update.Boost()
		local ends = RS:GetAttribute("LuckBoostEnds") or 0
		local left = ends - os.time()
		boostLine.Text = left > 0 and string.format("%dx, %d:%02d left", RS:GetAttribute("LuckBoost") or 1, left // 60, left % 60)
			or ""
	end
end

-- ================================================================ WEATHER
do
	local page = pages.Weather
	local now = text(page, "", 17, C.soft, 0, 0, 686)
	local STATES = { "Sunny", "Calm", "Cloudy", "Mist", "Windy", "Gale", "Overcast", "Drizzle", "Rain", "Thunder", "UltraStorm" }
	local stateButtons = {}
	for i, s in STATES do
		local row, col = (i - 1) // 4, (i - 1) % 4
		local b = button(page, prettyName(s), col * 172, 32 + row * 38, 164)
		b.Activated:Connect(function() call("Weather", s) end)
		stateButtons[s] = b
	end
	for i, e in { { "Tornado", "Tornado" }, { "Hurricane", "Hurricane" }, { "Maelstrom", "Maelstrom" }, { "Rogue wave", "RogueWave" },
		{ "Lightning squall", "Squall" }, { "Remove event", "Remove" } } do   -- the events at sea (StormEvents)
		button(page, e[1], (i - 1) % 3 * 232, 162 + (i - 1) // 3 * 38, 222).Activated:Connect(function() call("Storm", e[2]) end)
	end
	for i, t in { { "Dawn", 6 }, { "Noon", 12 }, { "Sunset", 17.8 }, { "Midnight", 0 } } do
		button(page, t[1], (i - 1) * 172, 254, 164).Activated:Connect(function() call("Time", t[2]) end)
	end
	local clockBtn = button(page, "", 0, 308, 336)
	local wxBtn = button(page, "", 344, 308, 342)
	clockBtn.Activated:Connect(function() call("HoldClock", not Lighting:GetAttribute("HoldClock")) end)
	wxBtn.Activated:Connect(function() call("HoldWeather", not Weather:GetAttribute("HoldWeather")) end)

	function update.Weather()
		local st = Weather:GetAttribute("State")
		for s, b in stateButtons do b:SetAttribute("Selected", s == st) end
		local h = Lighting.ClockTime
		now.Text = string.format("%02d:%02d, %s%s", math.floor(h), math.floor(h % 1 * 60), prettyName(tostring(st)):lower(),
			(Weather:GetAttribute("EventKind") or "") ~= "" and ", " .. prettyName(tostring(Weather:GetAttribute("EventKind"))):lower() .. " out at sea" or "")
		local hc, hw = Lighting:GetAttribute("HoldClock") == true, Weather:GetAttribute("HoldWeather") == true
		clockBtn.Text = hc and "Day and night paused" or "Day and night running"
		wxBtn.Text = hw and "Weather cycle paused" or "Weather cycle running"
		clockBtn:SetAttribute("Selected", hc)
		wxBtn:SetAttribute("Selected", hw)
	end
end

-- ================================================================ MONEY
do
	local page = pages.Money
	targetLine(page, 0, 0, 686)
	local coins = text(page, "", 34, C.cream, 0, 26, 400, F.Title)
	local who = "one"
	local one = button(page, "This player", 0, 84, 220)
	local all = button(page, "Everyone here", 228, 84, 220)
	local function setWho(w: string)
		who = w
		one:SetAttribute("Selected", w == "one")
		all:SetAttribute("Selected", w == "all")
	end
	one.Activated:Connect(function() setWho("one") end)
	all.Activated:Connect(function() setWho("all") end)
	setWho("one")
	local amount = input(page, "Coins", 0, 132, 448)
	for i, q in { 100, 1000, 10000, 100000 } do
		button(page, commas(q), (i - 1) * 114, 170, 106, 30).Activated:Connect(function() amount.Text = tostring(q) end)
	end
	local function go(mode: string)
		local n = tonumber((amount.Text:gsub("[,%s]", "")))
		if not n or n < 0 then say("Enter an amount.", true) return end
		call("Money", who == "all" and "all" or selectedId, mode, n)
	end
	button(page, "Add", 0, 218, 146, 32, true).Activated:Connect(function() go("add") end)
	button(page, "Remove", 151, 218, 146, 32).Activated:Connect(function() go("remove") end)
	local set = button(page, "Set to", 302, 218, 146, 32)
	local armed = 0
	set.Activated:Connect(function()   -- setting the whole server's coins asks twice
		if who == "one" then go("set") return end
		if os.clock() - armed > 3 then
			armed = os.clock()
			set.Text = "Confirm for all"
			task.delay(3, function() if set.Text == "Confirm for all" then set.Text = "Set to" end end)
			return
		end
		armed = 0
		set.Text = "Set to"
		go("set")
	end)

	function update.Money()
		local p = selected()
		coins.Text = p and (commas(p:GetAttribute("Money") or 0) .. " coins") or ""
	end
end

-- ================================================================ LEVELS
do
	local page = pages.Levels
	local GIVE_ALL = "Give on all servers"
	targetLine(page, 0, 0, 686)
	local lvl = text(page, "", 28, C.cream, 0, 26, 600, F.Title)
	local _, setBar = UI.StatBar(page, "XP", { Position = UDim2.fromOffset(0, 70), Size = UDim2.fromOffset(448, 32) })
	local amount = input(page, "XP to add, or the level to set", 0, 118, 448)
	local function n(): number?
		local v = tonumber((amount.Text:gsub("[,%s]", "")))
		if not v or v <= 0 then say("Enter a number.", true) return nil end
		return v
	end
	button(page, "Add XP", 0, 158, 146, 32, true).Activated:Connect(function()
		local v = n()
		if v then call("Levels", selectedId, "addxp", v) end
	end)
	button(page, "Set level", 151, 158, 146, 32).Activated:Connect(function()
		local v = n()
		if v then call("Levels", selectedId, "set", v) end
	end)
	twoClick(button(page, "Reset to 1", 302, 158, 146, 32), "Confirm reset", function() call("Levels", selectedId, "reset", 1) end, true)

	heading(page, "Give a rod", 0, 222)
	local rods = list(page, 0, 244, 308, 216)
	local choice = text(page, "Pick a rod", 20, C.cream, 328, 244, 350, F.Title)
	local rodPic: ViewportFrame?
	local grant = button(page, "Give", 328, 388, 220, 32)
	local giveaway = button(page, GIVE_ALL, 328, 428, 220, 32)
	local pendingRod
	local fishing = require(RS:WaitForChild("FishingConfig"))
	local picked, armedId, armedUntil
	for i, rod in fishing.Rods do
		if rod.Admin or rod.Trial or rod.Id == fishing.StarterRod then continue end
		local row = UI.DarkRow(rods, rod.Name, i)
		row.Activated:Connect(function()
			picked = rod.Id
			pendingRod = nil
			giveaway.Text = GIVE_ALL
			choice.Text = rod.Name
			if rodPic then rodPic:Destroy() end
			local folder = RS:FindFirstChild("RodPreviews")
			local model = folder and folder:FindFirstChild(rod.Id)
			rodPic = model and UI.Picture(page, model:Clone(), "rod", { Position = UDim2.fromOffset(328, 272), Size = UDim2.fromOffset(120, 108) }) or nil
			for _, other in rods:GetChildren() do
				if other:IsA("TextButton") then UI.SelectRow(other, other == row) end
			end
			armedId = nil
			grant.Text = "Give"
		end)
	end
	giveaway.Activated:Connect(function()
		if not picked then say("Pick a rod first.", true) return end
		armedId = nil
		grant.Text = "Give"
		if pendingRod == picked then
			pendingRod = nil
			giveaway.Text = GIVE_ALL
			call("GlobalRod", picked)
			return
		end
		pendingRod = picked
		giveaway.Text = "Confirm for all servers"
		task.delay(4, function()
			pendingRod = nil
			giveaway.Text = GIVE_ALL
		end)
	end)
	grant.Activated:Connect(function()
		pendingRod = nil
		giveaway.Text = GIVE_ALL
		if not picked then say("Pick a rod first.", true) return end
		if armedId == selectedId and os.clock() <= armedUntil then
			armedId = nil
			grant.Text = "Give"
			call("GiveRod", selectedId, picked)
			return
		end
		armedId, armedUntil = selectedId, os.clock() + 3
		grant.Text = "Confirm gift"
		task.delay(3, function()
			if os.clock() >= armedUntil then grant.Text = "Give" end
		end)
	end)

	function update.Levels()
		local p = selected()
		local xp = p and p:GetAttribute("XP") or 0
		local level, into, need = Econ.LevelOf(xp)
		lvl.Text = p and string.format("Level %d, %s", level, Econ.Title(level)) or ""
		setBar(need > 0 and into / need or 1, string.format("%s of %s", commas(into), commas(need)))
	end
end

-- ================================================================ recording mode: every GUI off for clean TikTok clips, H brings it back
local StarterGui = game:GetService("StarterGui")
local HIDE_KEY = Enum.KeyCode.H
local hidden = false
local wanted: { [LayerCollector]: boolean } = {}   -- each held GUI's own Enabled (a script turning it on while hidden counts)
local holds: { RBXScriptConnection } = {}
local coreWas: { [Enum.CoreGuiType]: boolean } = {}
local tagsWas: { [Humanoid]: Enum.HumanoidDisplayDistanceType } = {}
local mouseWas = true
local hideBtn: TextButton   -- set on the Server page
local function hold(g: Instance)
	-- screen GUIs and world billboards (name tags, the bite mark); the moon halo is part of the sky, it stays
	if wanted[g] ~= nil or not (g:IsA("ScreenGui") or g:IsA("BillboardGui")) then return end
	local halo = workspace:FindFirstChild("MoonHalo")
	if halo and g:IsDescendantOf(halo) then return end
	local lc = g :: LayerCollector
	wanted[lc] = lc.Enabled
	lc.Enabled = false
	-- shortcut: a script switching a GUI off while hidden goes unseen (no change fires), so it comes back on; fine for clips
	table.insert(holds, lc:GetPropertyChangedSignal("Enabled"):Connect(function()
		if lc.Enabled then wanted[lc] = true; lc.Enabled = false end
	end))
end
local hiddenAt = 0   -- the Hide tap's own TouchTap must not undo it, whatever order the events come in
local function setHidden(on: boolean)
	if on == hidden then return end
	hidden = on
	if on then hiddenAt = os.clock() end
	if on then
		for _, t in Enum.CoreGuiType:GetEnumItems() do
			if t ~= Enum.CoreGuiType.All then coreWas[t] = StarterGui:GetCoreGuiEnabled(t) end
		end
		pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.All, false) end)
		pcall(function() StarterGui:SetCore("TopbarEnabled", false) end)
		mouseWas, UIS.MouseIconEnabled = UIS.MouseIconEnabled, false
		for _, p in Players:GetPlayers() do   -- Roblox's own overhead names
			local hum = p.Character and p.Character:FindFirstChildOfClass("Humanoid")
			if hum then tagsWas[hum], hum.DisplayDistanceType = hum.DisplayDistanceType, Enum.HumanoidDisplayDistanceType.None end
		end
		for _, g in playerGui:GetChildren() do hold(g) end
		for _, g in workspace:GetDescendants() do hold(g) end
		table.insert(holds, playerGui.ChildAdded:Connect(hold))   -- a catch popup or a new menu stays hidden too
		table.insert(holds, workspace.DescendantAdded:Connect(hold))
	else
		for _, c in holds do c:Disconnect() end
		table.clear(holds)
		for g, was in wanted do if g.Parent then g.Enabled = was end end
		table.clear(wanted)
		for t, was in coreWas do pcall(function() StarterGui:SetCoreGuiEnabled(t, was) end) end
		pcall(function() StarterGui:SetCore("TopbarEnabled", true) end)
		UIS.MouseIconEnabled = mouseWas
		for hum, was in tagsWas do if hum.Parent then hum.DisplayDistanceType = was end end
		table.clear(tagsWas)
	end
	hideBtn:SetAttribute("Selected", on)
end
UIS.InputBegan:Connect(function(input, processed)
	if processed or UIS:GetFocusedTextBox() then return end
	if input.KeyCode == HIDE_KEY then setHidden(not hidden) end
end)
-- no H key on a touch screen: a tap on the world brings the GUI back (processed skips the Hide tap itself)
UIS.TouchTap:Connect(function(_, processed)
	if hidden and not processed and UI.TouchOnly() and os.clock() - hiddenAt > 0.3 then setHidden(false) end
end)

-- ================================================================ SERVER
local diag
do
	local page = pages.Server
	local me = {}
	for i, k in { "Speed", "Fly", "Noclip" } do
		local b = button(page, k, (i - 1) * 232, 0, 222)
		b.Activated:Connect(function()
			call(k, not (player.Character ~= nil and player.Character:GetAttribute("Admin" .. k) == true))
		end)
		me[k] = b
	end
	local announce = input(page, "Message to every server", 0, 48, 520)
	button(page, "Broadcast", 528, 48, 158, 30, true).Activated:Connect(function()
		if call("Announce", announce.Text) then announce.Text = "" end
	end)
	diag = at(new("Frame", page, { BackgroundColor3 = C.well }), 0, 96, 686, 222)
	new("UICorner", diag, { CornerRadius = UDim.new(0, 4) })
	new("UIGridLayout", diag, { CellSize = UDim2.fromOffset(330, 30), CellPadding = UDim2.fromOffset(6, 4), SortOrder = Enum.SortOrder.LayoutOrder })
	new("UIPadding", diag, { PaddingLeft = UDim.new(0, 12), PaddingTop = UDim.new(0, 10) })
	-- (once hidden there is nothing left to read: the way back is on the button itself)
	hideBtn = button(page, UI.TouchOnly() and "Hide all GUI, tap to show" or "Hide all GUI, H to show", 0, 336, 336)
	hideBtn.Activated:Connect(function() setHidden(not hidden) end)

	function update.Server()
		for k, b in me do
			b:SetAttribute("Selected", player.Character ~= nil and player.Character:GetAttribute("Admin" .. k) == true)
		end
	end
end
local function diagRows(rows: { any })
	for _, ch in diag:GetChildren() do if ch:IsA("TextLabel") then ch:Destroy() end end
	for i, r in rows do
		UI.Label(diag, string.format('<font color="#%s">%s</font>   %s', C.soft:ToHex(), r[1], r[2]), 17, C.cream, F.Body,
			{ RichText = true, LayoutOrder = i })
	end
end

-- ================================================================ live data
function refresh(full: boolean?)
	local p = selected()
	for _, l in targetLines do
		l.Text = p and string.format('%s  <font color="#%s">@%s</font>', p.DisplayName, C.mute:ToHex(), p.Name) or ""
	end
	update.Boost()
	if update[current] then update[current]() end
	if full then   -- the server reads: a tab switch or a new selection asks at once
		task.spawn(function()
			if current == "Players" then
				local entries = read("Log", selectedId)
				if entries then logRows(entries) end
			elseif current == "Fish" then
				local entries = read("Bag", selectedId)
				bagRows(entries or {})
			elseif current == "Server" then
				local rows = read("Diagnostics")
				if rows then diagRows(rows) end
			end
		end)
	end
end

search:GetPropertyChangedSignal("Text"):Connect(function()
	rebuildPlayers()
	rebuildSpecies()
end)
Players.PlayerAdded:Connect(rebuildPlayers)
Players.PlayerRemoving:Connect(function() task.defer(rebuildPlayers) end)
rebuildPlayers()
rebuildSpecies()
setTab("Players")

task.spawn(function()
	local t = 0
	while true do
		task.wait(0.5)
		if win.IsOpen() then
			t += 0.5
			local full = t >= 3
			if full then t = 0 end
			refresh(full)
		end
	end
end)

-- ---------------------------------------------------------------- open / close
local function setOpen(v: boolean)
	if v then
		UI.CloseOthers("AdminPanel")   -- one main menu at a time
		rebuildPlayers()
		refresh(true)
	end
	win.SetOpen(v)
end
tab.Activated:Connect(function() setOpen(not win.IsOpen()) end)
new("BindableEvent", gui, { Name = "SetOpen" }).Event:Connect(setOpen)   -- like BoatMenu.SetOpen
task.spawn(function()   -- one menu at a time: the boat menu opening closes this one
	local shipwright = playerGui:WaitForChild("BoatMenu"):WaitForChild("Shipwright")
	shipwright:GetPropertyChangedSignal("Visible"):Connect(function()
		if shipwright.Visible then setOpen(false) end
	end)
end)
UIS.InputBegan:Connect(function(input, processed)
	if processed or UIS:GetFocusedTextBox() then return end
	if input.KeyCode == Enum.KeyCode.F2 then setOpen(not win.IsOpen()) end
end)
gui.Parent = playerGui

-- ================================================================ fly (own character; the server sets AdminFly)
local FLY_SPEED = 90
local flyLV, flyAtt
RunService.PreSimulation:Connect(function()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = hum and hum.RootPart
	if not root or not char:GetAttribute("AdminFly") then
		if flyLV then flyLV:Destroy(); flyAtt:Destroy(); flyLV, flyAtt = nil, nil end
		return
	end
	if not flyLV or flyLV.Parent ~= root then
		flyAtt = new("Attachment", root, { Name = "AdminFly" })
		-- stronger than the swim controller's LinearVelocity (1e6), so flying also works in the water
		flyLV = new("LinearVelocity", root, { Name = "AdminFly", Attachment0 = flyAtt, MaxForce = 1e8, RelativeTo = Enum.ActuatorRelativeTo.World })
	end
	-- the move stick / WASD flies along the camera, so looking up or down climbs or dives
	local cf = workspace.CurrentCamera.CFrame
	local move = hum.MoveDirection
	local flatLook = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z)
	flatLook = flatLook.Magnitude > 0.01 and flatLook.Unit or Vector3.zAxis
	local flatRight = Vector3.new(-flatLook.Z, 0, flatLook.X)
	flyLV.VectorVelocity = (cf.LookVector * move:Dot(flatLook) + flatRight * move:Dot(flatRight)) * FLY_SPEED
end)

-- ================================================================ noclip (own character; the server sets AdminNoclip)
-- every step, because the Humanoid turns the torso / head collision back on
local noclipSaved: { [BasePart]: boolean }? = nil
RunService.PreSimulation:Connect(function()
	local char = player.Character
	local on = char ~= nil and char:GetAttribute("AdminNoclip") == true
	if on then
		noclipSaved = noclipSaved or {}
		for _, p in char:GetDescendants() do
			if p:IsA("BasePart") then
				if noclipSaved[p] == nil then noclipSaved[p] = p.CanCollide end
				p.CanCollide = false
			end
		end
	elseif noclipSaved then
		for p, was in noclipSaved do
			if p.Parent then p.CanCollide = was end
		end
		noclipSaved = nil
	end
end)
