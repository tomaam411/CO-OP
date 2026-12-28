--!strict
-- QuestBoard: the quest boards on the player's side (vault "Quest Boards"). Replaced the old contract board 2026-11-24.
--  * Every paper on a board (tag "QuestPaper") is clickable on its own: hovering lifts it and outlines it, a click opens
--    the notice; the arrows flip through the board. (The "Read notices" E prompt was removed on the user's request.)
--  * The notice window is the paper itself, held up to read, in the kind of paper it hangs as on the board (STYLE): a
--    bounty poster, a sealed letter, an order form on a clip, a notebook page. Title, the fish it asks for (its real
--    model), the job, the pay. Take the job / Hand in / Drop it / Close. Taking it slams a stamp on the sheet.
--  * Each player sees their own board: this script stamps the papers locally (Taken, Done, Filled, the level needed).
--  * A small list at the left edge carries the notices you hold, with live progress; click one to read it again.
-- The server decides everything (Quests via EconomyRequest "QAccept" / "QAbandon" / "QClaim"); this only shows it.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")
local CollectionService = game:GetService("CollectionService")
local ContextActionService = game:GetService("ContextActionService")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Debris = game:GetService("Debris")

local UI = require(RS:WaitForChild("UITheme")) :: any
local Q = require(RS:WaitForChild("QuestConfig")) :: any
local Econ = require(RS:WaitForChild("EconomyConfig")) :: any
local Sfx = require(RS:WaitForChild("Sfx")) :: any
local FishBuilder = require(RS:WaitForChild("FishBuilder")) :: any
local request = RS:WaitForChild(Econ.Remote) :: RemoteFunction
local push = RS:WaitForChild(Econ.Push) :: RemoteEvent

local player = Players.LocalPlayer
local C, new = UI.Color, UI.New
local rgb = Color3.fromRGB
local WAX, GOOD, GREY = rgb(150, 40, 34), C.good, C.inkSoft
local SOUND = { Rustle = Q.Rustle, Stamp = "rbxassetid://9113573976" }   -- the map's paper rustle; Pro Sound Effects thud

local states: { [string]: any } = {}   -- questId -> { S, Have, W, Lines } (Quests.State)
local stateAt = os.clock()

local function play(id: string, vol: number, speed: number?)
	local s = Instance.new("Sound")
	s.SoundId, s.Volume, s.PlaybackSpeed = id, vol, speed or 1
	s.Parent = SoundService
	SoundService:PlayLocalSound(s)
	Debris:AddItem(s, 4)
end

local function fmt(n: number): string   -- 42727 -> "42,727"
	return (tostring(n):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

local function waitText(sec: number): string
	sec = math.max(0, math.floor(sec - (os.clock() - stateAt)))
	if sec >= 60 then return string.format("%d min", math.ceil(sec / 60)) end
	return string.format("%d s", sec)
end

local function boardModel(id: string): Model?
	local world = workspace:FindFirstChild("World")
	local f = world and world:FindFirstChild("QuestBoards")
	local npcs = world and world:FindFirstChild("Npcs")   -- a townsperson's job is taken and handed in by them (NpcConfig)
	local m = f and f:FindFirstChild(id) or npcs and npcs:FindFirstChild(id)
	return m and m:IsA("Model") and m or nil
end

local function nearBoard(id: string): boolean
	local m = boardModel(id)
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not m or not root or not root:IsA("BasePart") then return false end
	return (root.Position - m:GetPivot().Position).Magnitude <= Q.Range + 6
end

-- ================================================================ the window
local gui = new("ScreenGui", nil, { Name = "QuestNotice", ResetOnSpawn = false, DisplayOrder = 9, ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	IgnoreGuiInset = true })
local setOpenEv = new("BindableEvent", gui, { Name = "SetOpen" })
local shade = new("TextButton", gui, { Name = "Shade", BackgroundColor3 = rgb(8, 7, 6), BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1),
	Text = "", AutoButtonColor = false, Visible = false, Selectable = false })
local W, H = 470, 560   -- H follows the notice's text (sizeSheet)
-- a phone (2026-12-01): a portrait page on a landscape screen fell to half size (8 pt text). There it keeps the phone scale,
-- stands under the top bar as tall as the screen allows, and its text scrolls
local PHONE = UI.IsPhone()
local function topInset(): number
	local t = game:GetService("GuiService").TopbarInset.Height
	return t > 0 and t or 58
end
local function restPos(dy: number): UDim2
	return UDim2.new(0.5, 0, 0.5, (PHONE and topInset() / 2 or 0) + dy)
end
local holder = new("Frame", gui, { Name = "Holder", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(W, H), Visible = false })
local fit = new("UIScale", holder)
local sheet = new("CanvasGroup", holder, { Name = "Sheet", BackgroundColor3 = C.cream, AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(1, 1) })
-- the paper's own mark (frame, holes) behind the text, and its fastening (pin, seal, clip) on top
local deco = new("Frame", sheet, { Name = "Deco", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = 0 })
local tacks = new("Frame", holder, { Name = "Tacks", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = 5 })

local body = PHONE and new("ScrollingFrame", sheet, { Name = "Body", BackgroundTransparency = 1, Position = UDim2.fromOffset(34, 34), Size = UDim2.new(1, -68, 1, -128),
	ZIndex = 2, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollingDirection = Enum.ScrollingDirection.Y, ScrollBarThickness = 3,
	ScrollBarImageColor3 = C.inkSoft, BorderSizePixel = 0 })
	or new("Frame", sheet, { Name = "Body", BackgroundTransparency = 1, Position = UDim2.fromOffset(34, 34), Size = UDim2.new(1, -68, 1, -128), ZIndex = 2 })
local bodyLayout = new("UIListLayout", body, { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder })
local bodyPad = new("UIPadding", body)

-- the stamp that lands on the sheet
local stamp = new("Frame", sheet, { Name = "Stamp", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.62, 0.5),
	Size = UDim2.fromOffset(260, 74), Rotation = -14, Visible = false, ZIndex = 8 })
local stampRing = UI.Stroke(stamp, WAX, 0, 4)
local stampWord = UI.Label(stamp, "", 44, WAX, UI.Font.Title, { Size = UDim2.fromScale(1, 1), TextXAlignment = Enum.TextXAlignment.Center, ZIndex = 8 })
local stampScale = new("UIScale", stamp)

-- buttons along the bottom (taller on a phone: 44 points at the phone scale)
local BTN_H = PHONE and 52 or 38
local bar = new("Frame", sheet, { Name = "Buttons", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, PHONE and -20 or -30),
	Size = UDim2.new(1, -68, 0, BTN_H), ZIndex = 3 })
new("UIListLayout", bar, { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder,
	HorizontalAlignment = Enum.HorizontalAlignment.Center, VerticalAlignment = Enum.VerticalAlignment.Center })
local function button(text: string, primary: boolean, w: number, order: number, name: string): TextButton
	local b = primary and UI.DarkButton(bar, text, true) or UI.Button(bar, text)
	b.Name, b.Size, b.LayoutOrder = name, UDim2.fromOffset(w, BTN_H), order
	return b
end
-- (all five fit the sheet's 402 px at once: a finished job on a board with more notices)
local ARROW_W = PHONE and 52 or 42
local prevB = button("<", false, ARROW_W, 1, "Prev")
local closeB = button("Close", false, PHONE and 70 or 78, 2, "Close")
local dropB = button("Drop it", false, PHONE and 78 or 84, 3, "Drop")
local actB = button("Take the job", true, PHONE and 116 or 124, 4, "Act")
local nextB = button(">", false, ARROW_W, 5, "Next")
local count = UI.Label(sheet, "", 14, C.inkSoft, UI.Font.Body, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -34, 0, 15),
	Size = UDim2.fromOffset(120, 18), TextXAlignment = Enum.TextXAlignment.Right, ZIndex = 3 })
local status: TextLabel = UI.Label(body, "", 17, C.bad, UI.Font.Body)   -- rebuilt with every notice (render)

-- ================================================================ showing one notice
local cur: any = nil       -- the quest shown
local list: { any } = {}   -- the board's quests (for the arrows)
local open = false
local busy = false
local atBoard: string? = nil   -- the board this notice was read at (walking away puts it down)

local function refit()
	local cam = workspace.CurrentCamera
	local v = cam and cam.ViewportSize or Vector2.new(1280, 720)
	if PHONE then
		fit.Scale = math.min(UI.PhoneScale, (v.X - 30) / W)
		return
	end
	fit.Scale = math.clamp(math.min((v.X - 30) / W, (v.Y - 90) / H), 0.45, 1)
end

-- the sheet is as tall as its notice: the text, plus the margins and the button row
local function sizeSheet()
	H = math.clamp(math.ceil(bodyLayout.AbsoluteContentSize.Y / math.max(fit.Scale, 0.01)) + 34 + 104, 420, 820)
	if PHONE then   -- as tall as the text needs, at most the screen under the top bar (the body scrolls)
		local cam = workspace.CurrentCamera
		local vy = cam and cam.ViewportSize.Y or 382
		H = math.min(H, math.floor((vy - topInset() - 16) / math.max(fit.Scale, 0.01)))
	end
	holder.Size = UDim2.fromOffset(W, H)
	refit()
end

-- ================================================================ the four kinds of paper (QuestConfig Look, like the papers on the board)
--   Bounty  a yellowed poster in one heavy ink frame, everything centred
--   Letter  cream paper, sealed with red wax
--   Order   brown paper on a clip
--   List    a page torn from a notebook, its holes punched
-- One order for all of them: title, the fish, the text, the goals, the pay, who asks.
local STYLE = {
	Bounty = { Paper = rgb(228, 206, 150), Centre = true },
	Letter = { Paper = rgb(240, 232, 212) },
	Order = { Paper = rgb(214, 193, 152) },
	List = { Paper = rgb(233, 231, 224) },
}
local PRINT = Font.new("rbxasset://fonts/families/Merriweather.json", Enum.FontWeight.Regular)   -- the asker's own words

local function frame(parent: Instance, props: { [string]: any }): Frame
	return new("Frame", parent, props)
end
local function round(f: GuiObject) new("UICorner", f, { CornerRadius = UDim.new(1, 0) }) end

local function tack(color: Color3)
	round(frame(tacks, { Name = "Pin", BackgroundColor3 = color, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0, 16), Size = UDim2.fromOffset(16, 16) }))
end

-- a drawn tick, 14 x 12
local function tick(parent: Instance, color: Color3, props: { [string]: any }): Frame
	local t = new("Frame", parent, { Name = "Tick", BackgroundTransparency = 1, Size = UDim2.fromOffset(14, 12) })
	for k, v in props do (t :: any)[k] = v end
	UI.Line(t, 1, 6, 5, 10, color, 0, 3)
	UI.Line(t, 5, 10, 13, 1, color, 0, 3)
	return t
end

local function decorate(look: string, sty: any)
	for _, c in deco:GetChildren() do c:Destroy() end
	for _, c in tacks:GetChildren() do c:Destroy() end
	sheet.BackgroundColor3 = sty.Paper
	bodyPad.PaddingLeft = UDim.new(0, look == "List" and 30 or 0)
	if look == "Bounty" then
		UI.Stroke(frame(deco, { BackgroundTransparency = 1, Position = UDim2.fromOffset(12, 12), Size = UDim2.new(1, -24, 1, -24) }), C.ink, 0, 3)
		tack(WAX)
	elseif look == "Letter" then
		local seal = frame(tacks, { BackgroundColor3 = WAX, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0, 6), Size = UDim2.fromOffset(44, 44), Rotation = 12 })
		round(seal)
		UI.Label(seal, "W", 20, rgb(104, 24, 20), UI.Font.Title, { Size = UDim2.fromScale(1, 1), TextXAlignment = Enum.TextXAlignment.Center })
	elseif look == "Order" then
		local clip = frame(tacks, { BackgroundColor3 = rgb(112, 118, 122), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0, 5), Size = UDim2.fromOffset(70, 18) })
		new("UICorner", clip, { CornerRadius = UDim.new(0, 3) })
	else   -- List
		for _, y in { 0.2, 0.5, 0.8 } do
			round(frame(deco, { BackgroundColor3 = rgb(44, 40, 34), BackgroundTransparency = 0.25, AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.new(0, 28, y, 0), Size = UDim2.fromOffset(16, 16) }))
		end
	end
end

local function render()
	local q = cur
	if not q then return end
	local st = states[q.Id] or { S = "Open" }
	local board = Q.BoardById[q.Board]
	local look = STYLE[q.Look] and q.Look or "Letter"
	local sty = STYLE[look]
	decorate(look, sty)
	for _, c in body:GetChildren() do if c:IsA("GuiObject") then c:Destroy() end end
	local order = 0
	local align = sty.Centre and Enum.TextXAlignment.Center or Enum.TextXAlignment.Left
	local function L(text: string, size: number, color: Color3, font: Enum.Font, side: Enum.TextXAlignment?): TextLabel
		order += 1
		return UI.Label(body, text, size, color, font, { LayoutOrder = order, Size = UDim2.new(1, 0, 0, size + 4), TextWrapped = true,
			AutomaticSize = Enum.AutomaticSize.Y, TextXAlignment = side or align })
	end

	L(q.Title, 27, C.ink, UI.Font.Title)
	for _, g in q.Goals do   -- the fish it asks for: the first one is enough
		local fish = g.Sp and FishBuilder.Get(g.Sp)
		if fish then
			order += 1
			local row = frame(body, { Name = "Fish", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 100), LayoutOrder = order })
			UI.Picture(row, fish, "fish", { Size = UDim2.fromOffset(210, 100), AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.fromScale(0.5, 0) })
			break
		end
	end
	local words = L(q.Text, 16, C.ink, UI.Font.Body)
	words.FontFace, words.LineHeight = PRINT, 1.15
	for i, g in q.Goals do
		local have = st.Have and st.Have[i] or nil
		local need = g.Kind == "Visit" and 1 or g.N
		local done = have ~= nil and have >= need
		order += 1
		local row = frame(body, { Name = "Goal" .. i, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 22), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = order })
		local count = done or (have and need > 1)
		UI.Label(row, Q.GoalText(g, q), 17, done and C.inkSoft or C.ink, UI.Font.Label, { Size = UDim2.new(1, count and -70 or 0, 0, 22), TextWrapped = true,
			AutomaticSize = Enum.AutomaticSize.Y, TextXAlignment = count and Enum.TextXAlignment.Left or align })
		if done then
			tick(row, GOOD, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 0, 5) })
		elseif have and need > 1 then
			UI.Label(row, string.format("%d / %d", have, need), 17, C.ink, UI.Font.Label, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0),
				Size = UDim2.fromOffset(64, 22), TextXAlignment = Enum.TextXAlignment.Right })
		end
	end
	local r = q.Reward
	L(r.Rod and Q.RewardLines(r)[1] or string.format("%s coins and %s XP", fmt(r.Coins or 0), fmt(r.XP or 0)), 20, C.ink, UI.Font.Title)
	local previews = RS:FindFirstChild("GearPreviews")
	local baitModels = previews and previews:FindFirstChild("Bait")
	for id, n in r.Baits or {} do
		order += 1
		local row = frame(body, { Name = id, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 34), LayoutOrder = order })
		new("UIListLayout", row, { FillDirection = Enum.FillDirection.Horizontal, VerticalAlignment = Enum.VerticalAlignment.Center, Padding = UDim.new(0, 8),
			HorizontalAlignment = sty.Centre and Enum.HorizontalAlignment.Center or Enum.HorizontalAlignment.Left, SortOrder = Enum.SortOrder.LayoutOrder })
		local model = baitModels and baitModels:FindFirstChild(id)
		if model and model:IsA("Model") then UI.Picture(row, model:Clone(), nil, { Size = UDim2.fromOffset(44, 34) }) end
		UI.Label(row, Q.RewardLines({ Baits = { [id] = n } })[3], 17, C.ink, UI.Font.Label, { Size = UDim2.fromOffset(0, 22), AutomaticSize = Enum.AutomaticSize.X, LayoutOrder = 1 })
	end
	L(board.Npc and q.From or q.From .. ", " .. board.Name, 16, C.inkSoft, UI.Font.Body, not sty.Centre and Enum.TextXAlignment.Right or nil)
	status = L("", 16, C.bad, UI.Font.Label)

	local idx = table.find(list, q) or 1
	count.Text = string.format("%d of %d", idx, #list)
	prevB.Visible, nextB.Visible = #list > 1, #list > 1
	local here = nearBoard(q.Board)
	local held = 0
	for _, s in states do if s.S == "Active" or s.S == "Ready" then held += 1 end end
	dropB.Visible = st.S == "Active" or st.S == "Ready"
	actB.Visible = here and (st.S == "Open" or st.S == "Ready")
	if st.S == "Open" then
		actB.Text = "Take the job"
		if held >= Q.MaxActive then status.Text = string.format("You already carry %d notices.", Q.MaxActive) end
		if not here then status.Text = (board.Npc and "Ask " or "Take it at ") .. Q.Where(q.Board) .. "." end
	elseif st.S == "Ready" then
		actB.Text = "Hand in"
		status.TextColor3 = GOOD
		if not here then status.Text = (board.Npc and "Hand it in to " or "Hand it in at ") .. Q.Where(q.Board) .. "." end
	elseif st.S == "Locked" then
		status.Text = table.concat(st.Lines or { "Not yet." }, "\n")
	elseif st.S == "Wait" then
		status.TextColor3 = C.inkSoft
		status.Text = "Posted again in " .. waitText(st.W or 0) .. "."
	elseif st.S == "Done" then
		status.TextColor3 = C.inkSoft
		status.Text = "You did this job."
	end
	stamp.Visible = false
	task.defer(sizeSheet)
end

local SHOW = TweenInfo.new(0.3, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
local HIDE = TweenInfo.new(0.24, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local REST_ROT = PHONE and 0 or -1.2   -- (a phone rests it straight: Roblox does not clip inside a rotated frame, and its text scrolls)

local function setOpen(on: boolean)
	if on == open then return end
	open = on
	if on then
		UI.CloseOthers("QuestNotice")
		UI.MenuShown("QuestNotice", true)
		sizeSheet()   -- (fits a phone's screen even before the notice's text is in)
		shade.Visible, holder.Visible = true, true
		holder.Position = restPos(70)
		holder.Rotation = -7
		sheet.GroupTransparency = 1
		TweenService:Create(shade, TweenInfo.new(0.3), { BackgroundTransparency = 0.55 }):Play()
		TweenService:Create(holder, SHOW, { Position = restPos(0), Rotation = REST_ROT }):Play()
		TweenService:Create(sheet, TweenInfo.new(0.25), { GroupTransparency = 0 }):Play()
		play(SOUND.Rustle, 0.5, 1.15)
	else
		TweenService:Create(shade, TweenInfo.new(0.24), { BackgroundTransparency = 1 }):Play()
		UI.MenuShown("QuestNotice", false)
		TweenService:Create(holder, HIDE, { Position = restPos(60), Rotation = 4 }):Play()
		local t = TweenService:Create(sheet, HIDE, { GroupTransparency = 1 })
		t:Play()
		play(SOUND.Rustle, 0.32, 1.45)
		task.delay(0.25, function()
			if not open then shade.Visible, holder.Visible = false, false end
		end)
	end
end
setOpenEv.Event:Connect(function(on: boolean) setOpen(on == true) end)

local function show(q: any, fromBoard: boolean?)
	atBoard = fromBoard and q.Board or nil
	cur = q
	list = Q.ByBoard[q.Board]
	render()
	setOpen(true)
end

local function flip(dir: number)
	if not cur or #list < 2 or busy then return end
	busy = true
	local i = ((table.find(list, cur) or 1) - 1 + dir) % #list + 1
	local out = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	TweenService:Create(holder, out, { Position = restPos(6) + UDim2.fromOffset(-dir * 50, 0), Rotation = REST_ROT - dir * 5 }):Play()
	TweenService:Create(sheet, out, { GroupTransparency = 1 }):Play()
	play(SOUND.Rustle, 0.3, 1.7)
	task.wait(0.14)
	cur = list[i]
	render()
	holder.Position = restPos(6) + UDim2.fromOffset(dir * 50, 0)
	holder.Rotation = REST_ROT + dir * 5
	local back = TweenInfo.new(0.24, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
	TweenService:Create(holder, back, { Position = restPos(0), Rotation = REST_ROT }):Play()
	TweenService:Create(sheet, TweenInfo.new(0.16), { GroupTransparency = 0 }):Play()
	busy = false
end

local function slam(word: string, color: Color3)
	stampWord.Text, stampWord.TextColor3, stampRing.Color = word, color, color
	stamp.Visible = true
	stamp.Rotation = -24
	stampScale.Scale = 2.2
	stamp.BackgroundTransparency = 1
	TweenService:Create(stampScale, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Scale = 1 }):Play()
	TweenService:Create(stamp, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Rotation = -12 }):Play()
	task.delay(0.15, function()
		play(SOUND.Stamp, 0.55, 1.15)
		-- the sheet jolts under the stamp
		holder.Rotation = REST_ROT + 1.6
		TweenService:Create(holder, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Rotation = REST_ROT }):Play()
	end)
end

local function act(action: string)
	local q = cur
	if not q or busy then return end
	busy = true
	local ok, res, msg = pcall(function() return request:InvokeServer(action, q.Id) end)
	busy = false
	if not ok then res, msg = false, "The board can't be reached right now" end
	if res then
		if action == "QAccept" then   -- U4: the sheet is pinned into the wood (pin + a paper rustle), then stamped
			Sfx.Play("Pin")
			play(SOUND.Rustle, 0.3, 1.25)
			slam("Accepted", WAX)
			task.delay(1.1, function() if cur == q then setOpen(false) end end)
		elseif action == "QClaim" then
			slam("Paid", GOOD)
			task.delay(1.1, function() if cur == q then setOpen(false) end end)
		else
			play(SOUND.Rustle, 0.4, 0.8)
			task.delay(0.05, render)
		end
	else
		status.TextColor3 = C.bad
		status.Text = tostring(msg or "")
		task.defer(sizeSheet)   -- (a long reason wraps)
		local x = holder.Position
		TweenService:Create(holder, TweenInfo.new(0.05), { Position = x + UDim2.fromOffset(6, 0) }):Play()
		task.delay(0.05, function()
			TweenService:Create(holder, TweenInfo.new(0.15, Enum.EasingStyle.Quad), { Position = restPos(0) }):Play()
		end)
	end
end

actB.Activated:Connect(function()
	local st = cur and states[cur.Id]
	if not cur or not nearBoard(cur.Board) then return end
	act(st and st.S == "Ready" and "QClaim" or "QAccept")
end)
dropB.Activated:Connect(function() act("QAbandon") end)
closeB.Activated:Connect(function() setOpen(false) end)
shade.Activated:Connect(function() setOpen(false) end)
prevB.Activated:Connect(function() flip(-1) end)
nextB.Activated:Connect(function() flip(1) end)

-- keys and gamepad while a notice is open: arrows / D-pad flip, B closes
ContextActionService:BindAction("QuestNoticeKeys", function(_, s: Enum.UserInputState, input: InputObject)
	if not open or s ~= Enum.UserInputState.Begin then return Enum.ContextActionResult.Pass end
	local k = input.KeyCode
	if k == Enum.KeyCode.Left or k == Enum.KeyCode.DPadLeft then flip(-1)
	elseif k == Enum.KeyCode.Right or k == Enum.KeyCode.DPadRight then flip(1)
	elseif k == Enum.KeyCode.ButtonB then setOpen(false)
	else return Enum.ContextActionResult.Pass end
	return Enum.ContextActionResult.Sink
end, false, Enum.KeyCode.Left, Enum.KeyCode.Right, Enum.KeyCode.DPadLeft, Enum.KeyCode.DPadRight, Enum.KeyCode.ButtonB)

-- walking away from the board puts the notice down
task.spawn(function()
	while true do
		task.wait(0.5)
		if open and atBoard and not nearBoard(atBoard) then setOpen(false) end
	end
end)

-- ================================================================ the papers in the world
local hl = Instance.new("Highlight")
hl.FillColor, hl.FillTransparency = rgb(255, 236, 196), 0.82
hl.OutlineColor, hl.OutlineTransparency = C.cream, 0
hl.DepthMode = Enum.HighlightDepthMode.Occluded
local lifted: { [BasePart]: CFrame } = {}

local function stampPaper(paper: BasePart)
	local id = paper:GetAttribute("Quest")
	local st = typeof(id) == "string" and states[id] or nil
	local g = paper:FindFirstChild("Notice")
	local sf = g and g:FindFirstChild("Stamp")
	local dim = g and g:FindFirstChild("Dim")
	if not (sf and dim and sf:IsA("Frame") and dim:IsA("Frame")) then return end
	local word = sf:FindFirstChild("Word")
	local ring = sf:FindFirstChildOfClass("UIStroke")
	local s = st and st.S or "Open"
	local text, color, d = "", WAX, 1
	if s == "Active" then text, color = "Taken", WAX
	elseif s == "Ready" then text, color = "Done", GOOD
	elseif s == "Wait" or s == "Done" then text, color, d = "Filled", GREY, 0.55
	elseif s == "Locked" then
		local q = Q.ById[id]
		text, color, d = q and q.Req and q.Req.Level and ("Level " .. q.Req.Level) or "Locked", GREY, 0.6
	end
	sf.Visible = text ~= ""
	if word and word:IsA("TextLabel") then word.Text, word.TextColor3 = text, color end
	if ring then ring.Color = color end
	dim.BackgroundTransparency = d
end

local function restampAll()
	for _, p in CollectionService:GetTagged("QuestPaper") do
		if p:IsA("BasePart") then stampPaper(p) end
	end
end

-- Hover and click by a ray from the pointer, not by the ClickDetector's own events: with a Tool in hand (the rod) Roblox
-- doesn't fire ClickDetectors, and the click would cast instead. While the pointer is on a notice the local player's
-- attribute HoverNotice is set; FishingClient doesn't cast then. (The ClickDetector stays for the hand cursor.)
local hovered: BasePart? = nil
local function paperAt(pos: Vector2): BasePart?
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local world = workspace:FindFirstChild("World")
	local boards = world and world:FindFirstChild("QuestBoards")
	local cam = workspace.CurrentCamera
	if not (root and root:IsA("BasePart") and boards and cam) then return nil end
	local ray = cam:ViewportPointToRay(pos.X, pos.Y)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { char }
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 60, params)
	local p = hit and hit.Instance
	if p and p:IsA("BasePart") and CollectionService:HasTag(p, "QuestPaper") and (p.Position - root.Position).Magnitude <= Q.Range + 4 then
		return p
	end
	return nil
end

local function setHover(paper: BasePart?)
	if paper == hovered then return end
	local old = hovered
	hovered = paper
	player:SetAttribute("HoverNotice", paper ~= nil or nil)
	if old then
		local was = lifted[old]
		if was then
			lifted[old] = nil
			TweenService:Create(old, TweenInfo.new(0.18), { CFrame = was }):Play()
		end
	end
	if paper then
		hl.Adornee, hl.Parent = paper, paper
		if not lifted[paper] then
			lifted[paper] = paper.CFrame
			TweenService:Create(paper, TweenInfo.new(0.12), { CFrame = paper.CFrame * CFrame.new(0, 0.06, -0.12) }):Play()
		end
		play(SOUND.Rustle, 0.12, 2.2)
	else
		hl.Adornee, hl.Parent = nil, nil
	end
end

local function nearAnyBoard(): boolean
	for id in Q.ByBoard do
		if nearBoard(id) then return true end
	end
	return false
end

local nearCheck, near = 0, false
RunService.RenderStepped:Connect(function()
	local now = os.clock()
	if now - nearCheck > 0.5 then nearCheck, near = now, nearAnyBoard() end
	if not near or open or UIS.TouchEnabled and not UIS.MouseEnabled then
		if hovered then setHover(nil) end
		return
	end
	setHover(paperAt(UIS:GetMouseLocation()))
end)

-- a click or tap on a notice opens it (the press is checked first, so a tap sets HoverNotice before the rod sees it)
UIS.InputBegan:Connect(function(input: InputObject, processed: boolean)
	local t = input.UserInputType
	if processed or open or not (t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch) then return end
	local paper = paperAt(t == Enum.UserInputType.Touch and Vector2.new(input.Position.X, input.Position.Y) + game:GetService("GuiService"):GetGuiInset()
		or UIS:GetMouseLocation())
	if not paper then return end
	player:SetAttribute("HoverNotice", true)
	local q = Q.ById[paper:GetAttribute("Quest") or ""]
	if t == Enum.UserInputType.Touch then
		-- 2026-12-14 phone: a touch opens the notice on lift, and only if it barely moved, so a camera drag that starts on
		-- a notice turns the camera instead of opening it (HoverNotice stays set meanwhile, so the rod doesn't cast)
		local from = input.Position
		local conn: RBXScriptConnection
		conn = UIS.TouchEnded:Connect(function(io: InputObject)
			if io ~= input then return end
			conn:Disconnect()
			if q and not open and (io.Position - from).Magnitude <= 16 then show(q, true) end
			task.delay(0.3, function() if hovered == nil then player:SetAttribute("HoverNotice", nil) end end)
		end)
	elseif q then
		show(q, true)
	end
end)

-- the fish on a Bounty poster, on a sheet of its own just under the notice's ink: Roblox only draws a ViewportFrame on a
-- part when its SurfaceGui sits in PlayerGui
local function fishPicture(paper: BasePart, notice: SurfaceGui, slot: Frame)
	local name = "Poster_" .. paper.Name
	local pg = player:WaitForChild("PlayerGui")
	local old = pg:FindFirstChild(name)   -- the paper streamed out and in again
	if old then old:Destroy() end
	local fish = FishBuilder.Get(slot:GetAttribute("Species") :: string)
	if not fish then return end
	local g = new("SurfaceGui", nil, { Name = name, Adornee = paper, Face = notice.Face, SizingMode = notice.SizingMode, PixelsPerStud = notice.PixelsPerStud,
		LightInfluence = 1, MaxDistance = notice.MaxDistance, ZOffset = -1, Active = false, ResetOnSpawn = false })
	UI.Picture(g, fish, "fish", { Position = slot.Position, Size = slot.Size })
	g.Parent = pg
end

-- a paper streamed in: its face may arrive a moment after the part, so wait for it before stamping
local function hookPaper(paper: Instance)
	if not paper:IsA("BasePart") then return end
	local g = paper:WaitForChild("Notice", 10)
	if g and g:WaitForChild("Stamp", 5) and g:WaitForChild("Dim", 5) and paper.Parent then
		stampPaper(paper)
		local slot = g:FindFirstChild("Fish")
		if slot and slot:IsA("Frame") and g:IsA("SurfaceGui") then fishPicture(paper, g, slot) end
	end
end
CollectionService:GetInstanceAddedSignal("QuestPaper"):Connect(hookPaper)
for _, p in CollectionService:GetTagged("QuestPaper") do task.spawn(hookPaper, p) end


-- ================================================================ the notices you carry (left edge)
-- Text on the world, no panels (2026-11-26, the user's reference): the title, then each goal with its count, a tick when
-- done. A finished notice says where to return. A lone arrow above hides them (click or P: they slide off the edge and
-- only the arrow stays, turned round). Click a notice to read it again. Rows stay in place between updates (keyed by quest
-- id and state); a new notice slides in.
local TRACK_W = 320
local HIDE_KEY = Enum.KeyCode.P
local trackGui = new("ScreenGui", nil, { Name = "QuestTracker", ResetOnSpawn = false, DisplayOrder = 5, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
local track = new("Frame", trackGui, { Name = "Track", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, 18, 0.5, -40), Size = UDim2.fromOffset(TRACK_W, 0), AutomaticSize = Enum.AutomaticSize.Y })
new("UIListLayout", track, { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder })
if PHONE then   -- a phone (2026-12-01): top left under the top bar, smaller, clear of the thumbstick
	track.AnchorPoint, track.Position = Vector2.new(0, 0), UDim2.fromOffset(12, 44)
	new("UIScale", track, { Scale = 0.8 })
end
UI.PhoneHud(trackGui)

-- a line readable over the open world
local function text(parent: Instance, str: string, size: number, color: Color3, font: Enum.Font, props: { [string]: any }?): TextLabel
	local l = UI.Label(parent, str, size, color, font, { TextStrokeColor3 = C.lip, TextStrokeTransparency = 0.45, Size = UDim2.new(1, 0, 0, size + 6) })
	for k, v in props or {} do (l :: any)[k] = v end
	return l
end

-- ---------------------------------------------------------------- the hide arrow
local head = new("Frame", track, { Name = "Head", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, PHONE and 40 or 26), LayoutOrder = 0 })
local toggle = new("TextButton", head, { Name = "Toggle", Text = "", AutoButtonColor = false, BackgroundTransparency = 1, AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, -4, 0.5, 0), Size = PHONE and UDim2.fromOffset(56, 56) or UDim2.fromOffset(34, 26) })
-- drawn pointing right; turned to point left while the notices show
local glyph = new("Frame", toggle, { Name = "Arrow", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0, 17, 0.5, 0),
	Size = UDim2.fromOffset(28, 22), Rotation = 180 })
local arrowLines = {}
for _, s in { { 3, 11, 22, 11 }, { 14, 4, 23, 11 }, { 23, 11, 14, 18 } } do
	local seg = UI.Line(glyph, s[1], s[2], s[3], s[4], C.soft, 0, 4)
	UI.Stroke(seg, C.lip, 0.45, 1)
	table.insert(arrowLines, seg)
end

-- the notices hide by sliding off the edge (a fading CanvasGroup rendered the outlined text thin and jagged)
local notes = new("Frame", track, { Name = "Notes", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
	LayoutOrder = 1 })
new("UIListLayout", notes, { Padding = UDim.new(0, 14), SortOrder = Enum.SortOrder.LayoutOrder })
new("UIPadding", notes, { PaddingLeft = UDim.new(0, 2), PaddingTop = UDim.new(0, 2), PaddingBottom = UDim.new(0, 2) })

local folded = false
local foldToken = 0
local function setFolded(v: boolean)
	folded = v
	foldToken += 1
	local my = foldToken
	TweenService:Create(glyph, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Rotation = v and 0 or 180 }):Play()
	if v then
		local out = TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		TweenService:Create(notes, out, { Position = UDim2.fromOffset(-TRACK_W - 40, 0) }):Play()
		task.delay(0.18, function()
			if foldToken == my then notes.Visible = false end
		end)
	else
		local back = TweenInfo.new(0.32, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
		notes.Visible = true
		TweenService:Create(notes, back, { Position = UDim2.new() }):Play()
	end
end
toggle.Activated:Connect(function() setFolded(not folded) end)
toggle.MouseEnter:Connect(function() for _, l in arrowLines do l.BackgroundColor3 = C.cream end end)
toggle.MouseLeave:Connect(function() for _, l in arrowLines do l.BackgroundColor3 = C.soft end end)
UIS.InputBegan:Connect(function(input, processed)
	if processed or UIS:GetFocusedTextBox() then return end
	if input.KeyCode == HIDE_KEY and track.Visible then setFolded(not folded) end
end)

-- ---------------------------------------------------------------- one notice
type GoalRow = { tick: Frame, label: TextLabel, count: TextLabel?, have: number, need: number }
local function setDone(gr: GoalRow, done: boolean)
	gr.tick.Visible = done
	gr.label.TextColor3 = done and C.soft or C.cream
	if gr.count then gr.count.Visible = not done end
end

type Row = { frame: Frame, body: Frame, key: string, goals: { GoalRow } }
local rows: { [string]: Row } = {}

local function buildRow(q: any, st: any, order: number, animate: boolean): Row
	local ready = st.S == "Ready"
	local board = Q.BoardById[q.Board].Name
	local f = new("Frame", notes, { Name = q.Id, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = order })
	local body = new("Frame", f, { Name = "Body", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y })
	new("UIListLayout", body, { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder })
	text(body, q.Title, 19, C.cream, UI.Font.Title, { Name = "Title", LayoutOrder = 1, TextWrapped = true, AutomaticSize = Enum.AutomaticSize.Y })
	-- the board matters once there is something to bring back to it
	local deliver = false
	for _, g in q.Goals do deliver = deliver or g.Kind == "Deliver" end
	if ready or deliver then
		text(body, ready and ("Return to " .. board) or board, 16, ready and C.leaf or C.soft, UI.Font.Label, { Name = "Sub", LayoutOrder = 2 })
	end
	local goals: { GoalRow } = {}
	for i, g in q.Goals do
		local have = st.Have and st.Have[i] or 0
		local need = g.Kind == "Visit" and 1 or g.N
		-- text | count or tick, laid out in a row (measuring the text broke when the font loaded late or the notices were hidden)
		local line = new("Frame", body, { Name = "Goal" .. i, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 23), LayoutOrder = 3 + i })
		new("UIListLayout", line, { FillDirection = Enum.FillDirection.Horizontal, VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 9), SortOrder = Enum.SortOrder.LayoutOrder })
		local fits = { Size = UDim2.fromScale(0, 1), AutomaticSize = Enum.AutomaticSize.X, LayoutOrder = 1 }
		local label = text(line, Q.GoalText(g, q), 17, C.cream, UI.Font.Body, fits)
		local count: TextLabel? = nil
		if need > 1 then
			fits.LayoutOrder = 2
			count = text(line, string.format("%d / %d", math.min(have, need), need), 17, C.cream, UI.Font.Label, fits)
		end
		local gr: GoalRow = { tick = tick(line, C.leaf, { LayoutOrder = 3 }), label = label, count = count, have = have, need = need }
		setDone(gr, ready or have >= need)
		goals[i] = gr
	end
	local hit = new("TextButton", f, { Name = "Hit", Text = "", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = 6 })
	hit.Activated:Connect(function() show(q) end)
	if animate then
		body.Position = UDim2.fromOffset(-30, 0)
		TweenService:Create(body, TweenInfo.new(0.4, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), { Position = UDim2.new() }):Play()
	end
	return { frame = f, body = body, key = st.S, goals = goals }
end

-- progress on a notice that is already up
local function updateRow(row: Row, st: any)
	for i, gr in row.goals do
		local have = st.Have and st.Have[i] or 0
		if have ~= gr.have then
			gr.have = have
			if gr.count then gr.count.Text = string.format("%d / %d", math.min(have, gr.need), gr.need) end
			setDone(gr, have >= gr.need)
		end
	end
end

local trackerShown = false
local function renderTracker()
	local n, seen = 0, {}
	for _, q in Q.Quests do
		local st = states[q.Id]
		if st and (st.S == "Active" or st.S == "Ready") then
			n += 1
			seen[q.Id] = true
			local row = rows[q.Id]
			if row and row.key ~= st.S then   -- Active -> Ready: built again
				row.frame:Destroy()
				row = nil
			end
			if row then
				row.frame.LayoutOrder = n
				updateRow(row, st)
			else
				row = buildRow(q, st, n, trackerShown)
				rows[q.Id] = row
			end
		end
	end
	for id, row in rows do
		if not seen[id] then
			row.frame:Destroy()
			rows[id] = nil
		end
	end
	track.Visible = n > 0
	trackerShown = true   -- the first fill after joining appears at once; later notices slide in
end

-- ================================================================ data
local function apply(data: any)
	if typeof(data) ~= "table" or typeof(data.Quests) ~= "table" then return end
	states, stateAt = data.Quests, os.clock()
	restampAll()
	renderTracker()
	if open then render() end
end
push.OnClientEvent:Connect(function(kind: string, data: any)
	if kind == "Quests" then apply(data) end
end)
-- Wait timers count down in the open window
task.spawn(function()
	while true do
		task.wait(1)
		if open and cur and states[cur.Id] and states[cur.Id].S == "Wait" then
			status.Text = "Posted again in " .. waitText(states[cur.Id].W or 0) .. "."
		end
	end
end)

local cam = workspace.CurrentCamera
if cam then cam:GetPropertyChangedSignal("ViewportSize"):Connect(refit) end
refit()
gui.Parent = player:WaitForChild("PlayerGui")
trackGui.Parent = player:WaitForChild("PlayerGui")
