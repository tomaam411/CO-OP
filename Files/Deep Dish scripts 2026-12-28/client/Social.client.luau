--!strict
-- Social (client): the interaction wheel, invites, the reaction chips, and your own character's part in an act
-- (2026-11-22, the user's brief "Brotherhood & friend interaction system"; vault "Friend Interactions").
--  * G (or the round button on touch screens) opens the wheel. It targets the player under the mouse, else the nearest
--    one in front of you within reach. Four pages: Friends, Play (duo), Emote, More (solo). 1-8 picks a slot, Q / E
--    turn the page, G / Esc close it. A slot that can't be done right now is dimmed, and hovering it says why. A slot
--    that fits the moment (they just landed a rare fish, they're in the water and you're on a boat, ...) is cream
--    and its page opens first. The middle shows what you two have done together (the server's shared memories).
--    Two switches under it: requests on / off, pranks without asking on / off.
--  * An invite arrives as a small card at the top: Y yes, N no, or let it run out. You hear back if they say no, are
--    too far, busy, or don't answer.
--  * Chips (Y): after a high five, a fist bump; after a splash, splash back; when someone waves at you, wave back; when
--    a friend lands a rare fish, celebrate; when a friend drops into the sea, laugh. One at a time, a few seconds,
--    never automatic (the user: "restrained and optional").
--  * Your part: you walk to your spot, turn to face, then the act plays (SocialPose / SocialDriver). Moving or jumping
--    calls it off (in a staring contest that means you lose).
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local CAS = game:GetService("ContextActionService")
local TweenService = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")

local UI = require(RS:WaitForChild("UITheme")) :: any
local Acts = require(RS:WaitForChild("SocialActs")) :: any
local Ocean = require(RS:WaitForChild("OceanCore")) :: any
local Rarity = require(RS:WaitForChild("Rarity")) :: any
local net = RS:WaitForChild("Social")
local req = net:WaitForChild("Req") :: RemoteEvent
local note = net:WaitForChild("Note") :: RemoteEvent
local memo = net:WaitForChild("Memory") :: RemoteFunction
local player = Players.LocalPlayer
local camera = workspace.CurrentCamera
local C = UI.Color
local V2 = Vector2.new

-- the default PlayerModule, when the place has one (its move vector is pure input; MoveDirection also moves for MoveTo)
local controls: any = nil
task.spawn(function()
	local ps = player:WaitForChild("PlayerScripts")
	local pmod = ps:WaitForChild("PlayerModule", 5)
	if not pmod then return end
	local ok, pm = pcall(require, pmod :: any)
	if ok and pm then controls = pm:GetControls() end
end)

-- ================================================================ who and where
local function rootOf(m: Model?): BasePart?
	local r = m and m:FindFirstChild("HumanoidRootPart")
	return r and r:IsA("BasePart") and r or nil
end
local function headOf(m: Model?): Vector3?
	local h = m and m:FindFirstChild("Head")
	return h and h:IsA("BasePart") and h.Position or nil
end
local function nameOf(m: Model): string
	local p = Players:GetPlayerFromCharacter(m)
	return p and p.DisplayName or m.Name
end
local function others(): { Model }
	local out = {}
	for _, p in Players:GetPlayers() do
		if p ~= player and p.Character then table.insert(out, p.Character) end
	end
	for _, d in CollectionService:GetTagged("SocialDummy") do
		if d:IsA("Model") then table.insert(out, d) end
	end
	return out
end
local rayP = RaycastParams.new()
rayP.FilterType = Enum.RaycastFilterType.Exclude
local function probe(m: Model): any
	local hum, root = m:FindFirstChildOfClass("Humanoid"), rootOf(m)
	local seat = hum and hum.SeatPart
	local boats = workspace:FindFirstChild("Boats")
	local pr = { seated = seat ~= nil, rowing = seat ~= nil and seat:IsA("VehicleSeat"), water = false,
		boat = seat ~= nil and boats ~= nil and seat:IsDescendantOf(boats), fire = false, alive = hum ~= nil and root ~= nil and hum.Health > 0 }
	if seat and CollectionService:HasTag(seat, "HangoutSeat") then
		local fires = workspace:FindFirstChild("Hangout")
		for _, f in fires and fires:GetChildren() or {} do
			local b = f:GetAttribute("Base")
			if typeof(b) == "Vector3" and (b - seat.Position).Magnitude < 10 then pr.fire = true end
		end
	end
	if root and not seat then
		rayP.FilterDescendantsInstances = { m }
		local hit = workspace:Raycast(root.Position, Vector3.new(0, -4.5, 0), rayP)
		if hit and boats and hit.Instance:IsDescendantOf(boats) then pr.boat = true end
		local ok, surf = pcall(Ocean.GetHeight, root.Position.X, root.Position.Z)
		pr.water = ok and typeof(surf) == "number" and root.Position.Y < surf + 1.6 and not (hit and hit.Distance < 3.3)
	end
	return pr
end

-- the one you mean: under the mouse, else the nearest in front of you within reach
local function pickTarget(screen: Vector2?): Model?
	local me = player.Character
	local myRoot = rootOf(me)
	if not me or not myRoot then return nil end
	if screen then
		local ray = camera:ViewportPointToRay(screen.X, screen.Y)
		rayP.FilterDescendantsInstances = { me }
		local hit = workspace:Raycast(ray.Origin, ray.Direction * 200, rayP)
		if hit then
			for _, o in others() do
				local r = rootOf(o)
				if hit.Instance:IsDescendantOf(o) and r and (r.Position - myRoot.Position).Magnitude <= Acts.RANGE then return o end
			end
		end
	end
	local best, bestScore = nil, math.huge
	local look = camera.CFrame.LookVector
	for _, o in others() do
		local r = rootOf(o)
		if r then
			local d = r.Position - myRoot.Position
			if d.Magnitude <= Acts.RANGE then
				local score = d.Magnitude * (1.6 - d.Unit:Dot(Vector3.new(look.X, 0, look.Z).Unit))
				if score < bestScore then best, bestScore = o, score end
			end
		end
	end
	return best
end

-- ================================================================ GUI
local gui = UI.New("ScreenGui", nil, { Name = "SocialWheel", ResetOnSpawn = false, ZIndexBehavior = Enum.ZIndexBehavior.Sibling, DisplayOrder = 8, IgnoreGuiInset = true })
local setOpenEv = UI.New("BindableEvent", gui, { Name = "SetOpen" })
-- 2026-11-24 (the user: "make the emote gui more simple its too chaotic"): one quiet, tight ring. Tabs on top, eight act
-- buttons on an even circle, a round hub that only shows when it has something to say (who you're with, why an act is
-- dimmed), and one footer: what you've done together and the two switches. The key letters show for the first openings.
local wheel = UI.New("Frame", gui, { Name = "Wheel", AnchorPoint = V2(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromOffset(440, 440), BackgroundTransparency = 1, Visible = false })
local wheelScale = UI.New("UIScale", wheel)
local R, CX, CY = 132, 220, 220   -- ring radius and centre (sized for 17 px act names: "make the texts bigger")
-- the wheel's size (2026-12-01): 1 where it fits; a phone fits the tabs-to-footer column (~410 px) under the top bar and
-- centres it there, so the tabs no longer sit on the top-bar icons nor the footer on the hotbar
local PHONE = UI.IsPhone()
-- (a phone, 2026-12-01: the round ring fitted the short screen at 0.74, 25 pt pills and 11 pt text. There the ring is a
-- wide, low ellipse of bigger pills, tabs and footer tight to it, and the whole column fits at ~0.9)
local RX, RY, PILL_W, PILL_H, COL_H = R, R, 136, 34, 420
if PHONE then
	RX, RY, PILL_W, PILL_H, COL_H = 206, 92, 140, 40, 345
	CX, CY = 285, 158
	wheel.Size = UDim2.fromOffset(570, COL_H)
end
local function wheelK(): number
	if not PHONE then return 1 end
	local v = workspace.CurrentCamera.ViewportSize
	local top = game:GetService("GuiService").TopbarInset.Height
	if top < 1 then top = 58 end   -- (not laid out yet: Roblox's top bar is 58 pt)
	wheel.Position = UDim2.new(0.5, 0, 0.5, top / 2 + 6)
	return math.min(1, (v.Y - top - 12) / COL_H, (v.X - 12) / wheel.Size.X.Offset)
end

-- a small key letter on a button's face, for players with a keyboard
local KEY_HINTS = not UI.TouchOnly() and not PHONE
local function keyOn(b: any, key: string, color: Color3): TextLabel
	local l = UI.Label(b.Face, key, 14, color, UI.Font.Body, { Position = UDim2.fromOffset(5, 0), Size = UDim2.new(0, 10, 1, 0), Visible = KEY_HINTS })
	b:GetAttributeChangedSignal("Selected"):Connect(function() l.TextColor3 = b:GetAttribute("Selected") and C.inkSoft or color end)
	return l
end

-- the hub: who, and the reason a hovered act is dimmed
local hub = UI.New("Frame", wheel, { Name = "Hub", AnchorPoint = V2(0.5, 0.5), Position = UDim2.fromOffset(CX, CY), Size = UDim2.fromOffset(124, 124),
	BackgroundColor3 = C.deck, BackgroundTransparency = UI.GLASS, Visible = false })
UI.Edge(hub)
UI.New("UICorner", hub, { CornerRadius = UDim.new(0.5, 0) })
UI.New("UIListLayout", hub, { HorizontalAlignment = Enum.HorizontalAlignment.Center, VerticalAlignment = Enum.VerticalAlignment.Center,
	Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder })
local who = UI.Label(hub, "", 18, C.cream, UI.Font.Title, { Size = UDim2.fromOffset(110, 24), LayoutOrder = 1,
	TextXAlignment = Enum.TextXAlignment.Center, TextTruncate = Enum.TextTruncate.AtEnd })
local why = UI.Label(hub, "", 15, C.soft, UI.Font.Body, { Size = UDim2.fromOffset(106, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 2,
	TextXAlignment = Enum.TextXAlignment.Center, TextWrapped = true })
local function hubShow()
	who.Visible, why.Visible = who.Text ~= "", why.Text ~= ""
	hub.Visible = who.Visible or why.Visible
end
who:GetPropertyChangedSignal("Text"):Connect(hubShow)
why:GetPropertyChangedSignal("Text"):Connect(hubShow)

type Slot = { b: TextButton, num: TextLabel, id: string? }
local slots: { Slot } = {}
for i = 1, 8 do
	local a = math.rad(-90 + (i - 1) * 45)
	local b = UI.DarkButton(wheel, "")
	b.AnchorPoint = V2(0.5, 0.5)
	b.Size = UDim2.fromOffset(PILL_W, PILL_H)
	b.Position = UDim2.fromOffset(CX + math.cos(a) * RX, CY + math.sin(a) * RY)
	local num = keyOn(b, tostring(i), C.mute)
	slots[i] = { b = b, num = num }
end

-- pages: one strip of tabs above the ring, the current one cream
local tabsRow = UI.New("Frame", wheel, { BackgroundColor3 = C.deck, BackgroundTransparency = UI.GLASS, AnchorPoint = V2(0.5, 1),
	Position = UDim2.fromOffset(CX, CY - (PHONE and RY + 28 or R + 34)), Size = UDim2.fromOffset(410, PHONE and 38 or 34) })
UI.New("UICorner", tabsRow, { CornerRadius = UDim.new(0, 5) })
UI.Edge(tabsRow)
local pageKeys: { TextLabel } = {}
for i, key in { "Q", "E" } do
	pageKeys[i] = UI.Label(tabsRow, key, 14, C.cream, UI.Font.Body, { AnchorPoint = V2(i == 1 and 1 or 0, 0), Position = UDim2.new(i - 1, i == 1 and -6 or 6, 0, 0),
		Size = UDim2.new(0, 10, 1, 0), TextXAlignment = Enum.TextXAlignment.Center, TextStrokeColor3 = C.ink, TextStrokeTransparency = 0.5, Visible = KEY_HINTS })
end
local tabButtons: { [string]: TextButton } = {}
for i, t in Acts.TABS do
	local b = UI.New("TextButton", tabsRow, { Text = t, AutoButtonColor = false, BackgroundColor3 = C.cream, TextSize = 17,
		Font = UI.Font.Label, Position = UDim2.fromScale((i - 1) / #Acts.TABS, 0), Size = UDim2.fromScale(1 / #Acts.TABS, 1) })
	UI.New("UICorner", b, { CornerRadius = UDim.new(0, 5) })
	local function style()
		local on = b:GetAttribute("Selected") == true
		b.TextColor3 = on and C.ink or C.soft
		b.BackgroundTransparency = on and 0 or 1
	end
	b:GetAttributeChangedSignal("Selected"):Connect(style)
	b.MouseEnter:Connect(function() if not b:GetAttribute("Selected") then b.TextColor3 = C.cream end end)
	b.MouseLeave:Connect(style)
	style()
	tabButtons[t] = b
end

-- the footer line: what you've done together, then the two switches as quiet text toggles
-- (alone it is just the two toggles)
local foot = UI.New("Frame", wheel, { BackgroundColor3 = C.deck, BackgroundTransparency = UI.GLASS, AnchorPoint = V2(0.5, 0),
	Position = UDim2.fromOffset(CX, CY + (PHONE and RY + 28 or R + 34)), Size = UDim2.fromOffset(410, 0), AutomaticSize = Enum.AutomaticSize.Y })
UI.New("UICorner", foot, { CornerRadius = UDim.new(0, 6) })
UI.Edge(foot)
UI.New("UIPadding", foot, { PaddingTop = UDim.new(0, 5), PaddingBottom = UDim.new(0, 5) })
UI.New("UIListLayout", foot, { FillDirection = Enum.FillDirection.Vertical, HorizontalAlignment = Enum.HorizontalAlignment.Center,
	Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder })
local memLine = UI.Label(foot, "", 16, C.cream, UI.Font.Body, { Size = UDim2.new(1, -20, 0, 19), TextXAlignment = Enum.TextXAlignment.Center,
	TextTruncate = Enum.TextTruncate.AtEnd, LayoutOrder = 1, Visible = false })
memLine:GetPropertyChangedSignal("Text"):Connect(function() memLine.Visible = memLine.Text ~= "" end)
local prefRow = UI.New("Frame", foot, { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, PHONE and 32 or 20), LayoutOrder = 2 })
UI.New("UIListLayout", prefRow, { FillDirection = Enum.FillDirection.Horizontal, HorizontalAlignment = Enum.HorizontalAlignment.Center,
	Padding = UDim.new(0, 28), SortOrder = Enum.SortOrder.LayoutOrder })
local function toggle(order: number): TextButton
	local b = UI.New("TextButton", prefRow, { Text = "", AutoButtonColor = false, BackgroundTransparency = 1, TextSize = 16, Font = UI.Font.Label,
		TextColor3 = C.soft, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, PHONE and 32 or 20), LayoutOrder = order })
	b.MouseEnter:Connect(function() b.TextColor3 = C.cream end)
	b.MouseLeave:Connect(function() b.TextColor3 = C.soft end)
	return b
end
local dndB = toggle(1)
local prankB = toggle(2)
local function prefText()
	dndB.Text = player:GetAttribute("SocialDND") and "Requests off" or "Requests on"
	prankB.Text = player:GetAttribute("SocialNoPranks") and "Ask before pranks" or "Crew pranks on"
end
prefText()
player:GetAttributeChangedSignal("SocialDND"):Connect(prefText)
player:GetAttributeChangedSignal("SocialNoPranks"):Connect(prefText)
dndB.Activated:Connect(function() req:FireServer("Pref", "SocialDND", not player:GetAttribute("SocialDND")) end)
prankB.Activated:Connect(function() req:FireServer("Pref", "SocialNoPranks", not player:GetAttribute("SocialNoPranks")) end)

-- status line (above the hotbar), invite card (top), chip (above the status)
local status = UI.Label(gui, "", 17, C.cream, UI.Font.Label, { AnchorPoint = V2(0.5, 1), Position = UDim2.new(0.5, 0, 1, -252),
	Size = UDim2.fromOffset(520, 20), TextXAlignment = Enum.TextXAlignment.Center, TextTransparency = 1,
	TextStrokeColor3 = C.ink, TextStrokeTransparency = 1 })
-- (a phone: these are timed taps, so 40 pt tall)
local TAP_H = PHONE and 40 or 34
local card = UI.New("Frame", gui, { AnchorPoint = V2(0.5, 0), Position = UDim2.new(0.5, 0, 0, 74), Size = UDim2.fromOffset(360, TAP_H + 54),
	BackgroundColor3 = C.deck, BackgroundTransparency = UI.GLASS, Visible = false })
UI.New("UICorner", card, { CornerRadius = UDim.new(0, 8) })
UI.Edge(card)
local cardTitle = UI.Label(card, "", 18, C.cream, UI.Font.Label, { Position = UDim2.fromOffset(12, 10), Size = UDim2.new(1, -24, 0, 22),
	TextXAlignment = Enum.TextXAlignment.Center, TextTruncate = Enum.TextTruncate.AtEnd })
local yesB = UI.DarkButton(card, "Yes", true)
yesB.AnchorPoint, yesB.Position, yesB.Size = V2(1, 0), UDim2.new(0.5, -5, 0, 40), UDim2.fromOffset(140, TAP_H)
keyOn(yesB, "Y", C.inkSoft)
local noB = UI.DarkButton(card, "No")
noB.Position, noB.Size = UDim2.new(0.5, 5, 0, 40), UDim2.fromOffset(140, TAP_H)
keyOn(noB, "N", C.mute)
local TIMER_FULL = UDim2.new(1, -24, 0, 2)
local timer = UI.New("Frame", card, { BackgroundColor3 = C.soft, Position = UDim2.new(0, 12, 1, -7), Size = TIMER_FULL })
local chip = UI.DarkButton(gui, "")
chip.AnchorPoint, chip.Position, chip.Size, chip.Visible = V2(0.5, 1), UDim2.new(0.5, 0, 1, -280), UDim2.fromOffset(260, TAP_H), false
keyOn(chip, "Y", C.mute)
-- rock paper scissors: three tiles while the fists count
local RPS_W = PHONE and 110 or 92
local rps = UI.New("Frame", gui, { AnchorPoint = V2(0.5, 1), Position = UDim2.new(0.5, 0, 1, -280), Size = UDim2.fromOffset(3 * RPS_W + 16, TAP_H),
	BackgroundTransparency = 1, Visible = false })
UI.New("UIListLayout", rps, { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder })
local rpsB: { TextButton } = {}
for i, n in { "Rock", "Paper", "Scissors" } do
	local b = UI.DarkButton(rps, n)
	b.Size, b.LayoutOrder = UDim2.fromOffset(RPS_W, TAP_H), i
	keyOn(b, tostring(i), C.mute)
	rpsB[i] = b
end
if PHONE then
	-- (-58: between the phone hotbar's top and the hangout tile bar at -104, which these must not cover)
	chip.Position, rps.Position = UDim2.new(0.5, 0, 1, -58), UDim2.new(0.5, 0, 1, -58)
end
-- touch screens: a round button to open the wheel
local touchB: TextButton? = nil
if UIS.TouchEnabled then
	-- Left edge below the admin shortcut, clear of the helm, swim and jump controls.
	local dock = UDim2.fromOffset(58, 152)
	local tb = UI.New("TextButton", gui, { Name = "Touch", Text = "", AutoButtonColor = false, AnchorPoint = V2(1, 1),
		Position = dock, Size = UDim2.fromOffset(46, 46), BackgroundColor3 = C.deck, BackgroundTransparency = UI.GLASS })
	UI.New("UICorner", tb, { CornerRadius = UDim.new(0.5, 0) })
	UI.Edge(tb)
	for _, x in { 16, 30 } do   -- two heads, two shoulders
		local hd = UI.New("Frame", tb, { AnchorPoint = V2(0.5, 0.5), Position = UDim2.fromOffset(x, 17), Size = UDim2.fromOffset(9, 9), BackgroundColor3 = C.cream })
		UI.New("UICorner", hd, { CornerRadius = UDim.new(0.5, 0) })
		UI.New("Frame", tb, { AnchorPoint = V2(0.5, 0), Position = UDim2.fromOffset(x, 24), Size = UDim2.fromOffset(13, 8), BackgroundColor3 = C.cream })
	end
	touchB = tb
	-- (2026-12-01) out of the way while fishing (the REEL / GIVE LINE / CUT buttons share that corner) or a menu is open
	local function placeTouch()
		local st = player:GetAttribute("FishState")
		local menu = player:GetAttribute("OpenMenu")
		tb.Visible = st == nil and (menu == nil or menu == "SocialWheel")
		-- (a phone: the open wheel is wide and its right pill sat under this button; it steps into the free corner,
		-- where the jump button was, and closes the wheel from there)
		tb.Position = (PHONE and menu == "SocialWheel") and UDim2.new(1, -24, 1, -24) or dock
	end
	player:GetAttributeChangedSignal("FishState"):Connect(placeTouch)
	player:GetAttributeChangedSignal("OpenMenu"):Connect(placeTouch)
	placeTouch()
end
gui.Parent = player:WaitForChild("PlayerGui")

local statusTok = 0
local function say(text: string, kind: string?)
	statusTok += 1
	local mine = statusTok
	status.Text = text
	status.TextColor3 = kind == "good" and C.leaf or (kind == "no" and C.soft or C.cream)
	TweenService:Create(status, TweenInfo.new(0.2), { TextTransparency = 0, TextStrokeTransparency = 0.4 }):Play()
	task.delay(kind == "wait" and 6 or 2.8, function()
		if statusTok == mine then TweenService:Create(status, TweenInfo.new(0.6), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play() end
	end)
end

-- ================================================================ the wheel
local open = false
local target: Model? = nil
local page = "Friends"
local suggested: { [string]: boolean } = {}
local memory: any = nil

local function myChar(): Model? return player.Character end
local function aimFor(id: string): Vector3?
	if id == "Point" then   -- where the camera looks
		rayP.FilterDescendantsInstances = { myChar() :: Instance }
		local hit = workspace:Raycast(camera.CFrame.Position, camera.CFrame.LookVector * 600, rayP)
		return hit and hit.Position or camera.CFrame.Position + camera.CFrame.LookVector * 300
	end
	return headOf(target)
end

local function reasonFor(id: string): string
	local act = Acts.Acts[id]
	local me = myChar()
	if not me then return "Not now" end
	if act.Duo and not target then return "Nobody in reach" end
	local r = Acts.Check(act, probe(me), act.Duo and target and probe(target :: Model) or nil)
	if r ~= "" then return r end
	if id == "Secret" and memory and not memory.Secret then
		return string.format("High fives together %d / %d", math.min(memory.Have or 0, memory.Need or 5), memory.Need or 5)
	end
	return ""
end

local function refresh()
	for t, b in tabButtons do b:SetAttribute("Selected", t == page) end
	local list = Acts.Order[page] or {}
	for i, s in slots do
		local id = list[i]
		s.id = id
		s.b.Visible = id ~= nil
		if id then
			local act = Acts.Acts[id]
			local r = reasonFor(id)
			s.b.Text = act.Name
			s.b:SetAttribute("Selected", suggested[id] == true and r == "")
			s.b:SetAttribute("Why", r)
			s.b:SetAttribute("Off", r ~= "")
		end
	end
	who.Text = target and nameOf(target :: Model) or ""
	local m = memory and memory.Rec
	if target and m then
		local bits = {}
		local function add(k: string, word: string) if (m[k] or 0) > 0 then table.insert(bits, m[k] .. " " .. word) end end
		add("F", "high fives"); add("B", "fist bumps"); add("H", "handshakes"); add("X", "secret shakes"); add("D", "dances")
		if (m.W or 0) + (m.L or 0) > 0 then table.insert(bits, string.format("games %d-%d", m.W or 0, m.L or 0)) end
		add("P", "pranks on them"); add("Q", "pranks on you"); add("A", "rescues")
		-- the footer is one line: the first three things you've done together
		memLine.Text = table.concat(bits, ", ", 1, math.min(#bits, 3))
	else
		memLine.Text = ""   -- alone: the dimmed duo acts say why when hovered
	end
	why.Text = ""
end

-- what fits the moment (cream, its page first)
local function suggest(): string?
	table.clear(suggested)
	local me = myChar()
	if not me then return nil end
	local pm = probe(me)
	local first: string? = nil
	local function add(id: string) suggested[id] = true; first = first or id end
	if target then
		local pt = probe(target :: Model)
		local p = Players:GetPlayerFromCharacter(target)
		local ct, ra = p and p:GetAttribute("CatchT"), p and p:GetAttribute("CatchRa")
		if typeof(ct) == "number" and workspace:GetServerTimeNow() - ct < 12 and typeof(ra) == "string" then
			local ok, r = pcall(Rarity.Get, ra)
			if ok and r and (r.Rank or 0) >= 3 then add("Celebrate"); add("HighFive") end
		end
		if pt.water and pm.boat then add("Help") end
		if (pt.water or pm.boat) and not pm.seated then add("Splash") end
		if pm.fire then add("Offer") end
		if memory and memory.Secret then add("Secret") end
	end
	if pm.boat and not pm.seated then add("Captain"); add("Lean") end
	if pm.fire then add("Story") end
	return first
end

local choose: (Slot) -> ()   -- a slot picked by click or number key (below)
local pickRps: (number) -> ()
local function setPage(t: string)
	page = t
	refresh()
end
local opens = 0   -- the wheel's key letters show for its first three openings
local function setOpen(on: boolean, screen: Vector2?)
	if on == open then return end
	open = on
	if on then
		UI.CloseOthers("SocialWheel")
		target = pickTarget(screen)
		memory = nil
		local first = suggest()
		page = first and Acts.Acts[first].Tab or (target and "Friends" or "Emote")
		refresh()
		opens += 1
		if opens == 4 then
			for _, s in slots do s.num.Visible = false end
			for _, l in pageKeys do l.Visible = false end
		end
		wheel.Visible = true
		local k = wheelK()
		wheelScale.Scale = 0.97 * k
		TweenService:Create(wheelScale, TweenInfo.new(0.18, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), { Scale = k }):Play()
		UI.MenuShown("SocialWheel", true)
		local t = target
		if t then
			task.spawn(function()
				local ok, res = pcall(function() return memo:InvokeServer(t) end)
				if ok and open and target == t then
					memory = res
					suggest()
					refresh()
				end
			end)
		end
		CAS:BindActionAtPriority("SocialWheelKeys", function(_, state, input)
			if state ~= Enum.UserInputState.Begin then return Enum.ContextActionResult.Sink end
			local k = input.KeyCode
			local n = ({ [Enum.KeyCode.One] = 1, [Enum.KeyCode.Two] = 2, [Enum.KeyCode.Three] = 3, [Enum.KeyCode.Four] = 4, [Enum.KeyCode.Five] = 5,
				[Enum.KeyCode.Six] = 6, [Enum.KeyCode.Seven] = 7, [Enum.KeyCode.Eight] = 8 })[k]
			if n then
				local s = slots[n]
				if s.b.Visible then choose(s) end
			elseif k == Enum.KeyCode.Q or k == Enum.KeyCode.E then
				local i = table.find(Acts.TABS, page) :: number
				setPage(Acts.TABS[(i - 1 + (k == Enum.KeyCode.E and 1 or -1)) % #Acts.TABS + 1])
			elseif k == Enum.KeyCode.Escape then
				setOpen(false)
			end
			return Enum.ContextActionResult.Sink
		end, false, 3000, Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three, Enum.KeyCode.Four, Enum.KeyCode.Five, Enum.KeyCode.Six,
			Enum.KeyCode.Seven, Enum.KeyCode.Eight, Enum.KeyCode.Q, Enum.KeyCode.E, Enum.KeyCode.Escape)
	else
		CAS:UnbindAction("SocialWheelKeys")
		wheel.Visible = false
		UI.MenuShown("SocialWheel", false)
	end
end
setOpenEv.Event:Connect(function(on: boolean) setOpen(on) end)

for t, b in tabButtons do b.Activated:Connect(function() setPage(t) end) end
for _, s in slots do
	s.b.MouseEnter:Connect(function()
		local r = s.b:GetAttribute("Why")
		why.Text = typeof(r) == "string" and r or ""
	end)
	s.b.MouseLeave:Connect(function() why.Text = "" end)
	s.b.Activated:Connect(function() choose(s) end)
end
choose = function(s: Slot)
	do
		local id = s.id
		if not id then return end
		local r = reasonFor(id)
		if r ~= "" then
			why.Text = r
			return
		end
		local act = Acts.Acts[id]
		local hum = myChar() and (myChar() :: Model):FindFirstChildOfClass("Humanoid")
		if hum and not hum.SeatPart then hum:UnequipTools() end   -- the rod goes away, as for sitting down
		if act.Duo then req:FireServer("Ask", id, target) else req:FireServer("Solo", id, aimFor(id)) end
		setOpen(false)
	end
end

CAS:BindAction("SocialWheel", function(_, state, input)
	if state == Enum.UserInputState.Begin then
		setOpen(not open, input.UserInputType == Enum.UserInputType.Keyboard and UIS:GetMouseLocation() or nil)
	end
	return Enum.ContextActionResult.Sink
end, false, Enum.KeyCode.G)
if touchB then (touchB :: TextButton).Activated:Connect(function() setOpen(not open) end) end

-- ================================================================ invites and chips
local inviteFrom: string? = nil   -- the asker's name while an invite is open
local inviteTok = 0
local function closeCard()
	inviteFrom = nil
	card.Visible = false
end
local function answer(yes: boolean)
	if not inviteFrom then return end
	req:FireServer("Answer", yes)
	closeCard()
end
yesB.Activated:Connect(function() answer(true) end)
noB.Activated:Connect(function() answer(false) end)

type Chip = { text: string, run: () -> (), tok: number }
local chipNow: Chip? = nil
local chipTok, lastChip = 0, 0
local function offer(text: string, run: () -> ())
	if os.clock() - lastChip < 3 and chipNow == nil then return end   -- a breath between chips
	chipTok += 1
	local mine = chipTok
	chipNow = { text = text, run = run, tok = mine }
	chip.Text = text
	chip.Visible = true
	lastChip = os.clock()
	task.delay(4.5, function()
		if chipTok == mine then chipNow = nil; chip.Visible = false end
	end)
end
local function takeChip()
	local c = chipNow
	if not c then return end
	chipNow = nil
	chip.Visible = false
	c.run()
end
chip.Activated:Connect(takeChip)

-- Y / N: the invite first, else the chip
CAS:BindAction("SocialAnswer", function(_, state, input)
	if state ~= Enum.UserInputState.Begin then return Enum.ContextActionResult.Pass end
	if input.KeyCode == Enum.KeyCode.Y then
		if inviteFrom then answer(true) return Enum.ContextActionResult.Sink end
		if chipNow then takeChip() return Enum.ContextActionResult.Sink end
	elseif input.KeyCode == Enum.KeyCode.N and inviteFrom then
		answer(false)
		return Enum.ContextActionResult.Sink
	end
	return Enum.ContextActionResult.Pass
end, false, Enum.KeyCode.Y, Enum.KeyCode.N)

note.OnClientEvent:Connect(function(kind: string, a: any, b: any)
	if kind == "Say" and typeof(a) == "string" then
		say(a, typeof(b) == "string" and b or nil)
	elseif kind == "Invite" and typeof(a) == "string" and typeof(b) == "string" and Acts.Acts[b] then
		inviteFrom = a
		inviteTok += 1
		local mine = inviteTok
		cardTitle.Text = Acts.Acts[b].Name .. " with " .. a .. "?"
		card.Visible = true
		timer.Size = TIMER_FULL
		TweenService:Create(timer, TweenInfo.new(Acts.INVITE_TIME, Enum.EasingStyle.Linear), { Size = UDim2.new(0, 0, 0, 2) }):Play()
		task.delay(Acts.INVITE_TIME + 0.2, function() if inviteTok == mine then closeCard() end end)
	elseif kind == "InviteGone" then
		closeCard()
	elseif (kind == "Shove" or kind == "Trip") and typeof(a) == "Vector3" then
		local char = myChar()
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		local root = rootOf(char)
		if hum and root then
			-- a hop, and the push held through it: Humanoid air control brakes a one-off velocity to ~2.5 studs
			-- (measured), the way NeutralBuoyancy holds its jump onto a deck
			hum:ChangeState(Enum.HumanoidStateType.Jumping)
			local push = a.Unit * (kind == "Shove" and 24 or 10)
			local hold = kind == "Shove" and 0.42 or 0.25
			local t0 = os.clock()
			local conn: RBXScriptConnection
			conn = RunService.Heartbeat:Connect(function()
				if os.clock() - t0 > hold or not root.Parent then conn:Disconnect() return end
				root.AssemblyLinearVelocity = Vector3.new(push.X, root.AssemblyLinearVelocity.Y, push.Z)
			end)
		end
	elseif kind == "Lift" then
		local char = myChar()
		if char then
			char:SetAttribute("LiftOut", true)   -- NeutralBuoyancy jumps you out onto the deck
			task.delay(1, function() if char.Parent then char:SetAttribute("LiftOut", nil) end end)
		end
	end
end)

-- ================================================================ your part in an act
local actState: { t0: number, id: string, role: number, rotated: boolean, cancelled: boolean, stopped: boolean?, look: Vector3?, mate: Model? }? = nil
local function onBoatDeck(root: BasePart): boolean
	local boats = workspace:FindFirstChild("Boats")
	if not boats then return false end
	rayP.FilterDescendantsInstances = { myChar() :: Instance }
	local hit = workspace:Raycast(root.Position, Vector3.new(0, -4.5, 0), rayP)
	return hit ~= nil and hit.Instance:IsDescendantOf(boats)
end
local function moveInput(hum: Humanoid): boolean
	if UIS:IsKeyDown(Enum.KeyCode.Space) then return true end
	if controls then
		local ok, mv = pcall(function() return controls:GetMoveVector() end)
		return ok and typeof(mv) == "Vector3" and mv.Magnitude > 0.3
	end
	return hum.MoveDirection.Magnitude > 0.3   -- the walk-in is stopped at the start, so this is the player's own input
end
local MOVED_BY_IT = { Shove = 2, Trip = 2, Help = 2 }   -- roles that get moved by the act itself (their keys don't cancel)

RunService.RenderStepped:Connect(function()
	local char = myChar()
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = rootOf(char)
	if not char or not hum or not root then return end
	local id = char:GetAttribute("Social")
	local t0 = char:GetAttribute("SocialT0")
	local now = workspace:GetServerTimeNow()
	if typeof(id) == "string" and typeof(t0) == "number" then
		local st = actState
		if not st or st.t0 ~= t0 then
			-- a new act (maybe straight after another: a staring contest turns into a laugh): give the turning back first
			if st and st.rotated then hum.AutoRotate = true end
			-- hands free, walk to the spot
			local mv = char:FindFirstChild("SocialMate")
			st = { t0 = t0, id = id, role = tonumber(char:GetAttribute("SocialRole")) or 1, rotated = false, cancelled = false,
				mate = mv and mv:IsA("ObjectValue") and mv.Value :: Model or nil }
			actState = st
			if not hum.SeatPart then hum:UnequipTools() end
			local spot = char:GetAttribute("SocialSpot")
			if typeof(spot) == "Vector3" and not hum.SeatPart and (Vector3.new(spot.X, 0, spot.Z) - Vector3.new(root.Position.X, 0, root.Position.Z)).Magnitude > 0.5 then
				hum:MoveTo(Vector3.new(spot.X, root.Position.Y, spot.Z))
			end
		end
		local s = st :: any
		-- face the partner / the photo's direction (on land; a boat deck turns under you, so the torso turns instead)
		local face = char:GetAttribute("SocialFace")
		-- only around the start: after it, a shove or a trip must be free to throw you (no pulling back to the spot)
		local movedByIt = MOVED_BY_IT[id] == s.role
		if typeof(face) == "Vector3" and not hum.SeatPart and now > t0 - 0.35 and now < t0 + (movedByIt and 0.2 or 0.4) and not onBoatDeck(root) then
			if not s.rotated then s.rotated = true; hum.AutoRotate = false end
			-- Humanoid:MoveTo stops 0.6-0.8 studs short of its point: the last bit is glided here, with the turn
			local pos = root.Position
			local spot = char:GetAttribute("SocialSpot")
			if typeof(spot) == "Vector3" then
				local err = Vector3.new(spot.X - pos.X, 0, spot.Z - pos.Z)
				if err.Magnitude < 1.5 then pos += err * 0.25 end
			end
			local flatDir = Vector3.new(face.X - pos.X, 0, face.Z - pos.Z)
			if flatDir.Magnitude > 0.2 then
				local want = CFrame.lookAt(pos, pos + flatDir)
				root.CFrame = root.CFrame.Rotation:Lerp(want.Rotation, 0.22) + pos
			end
		end
		-- the walk-in ends at the start, arrived or not (from then on a move is the player's own)
		if not s.stopped and now >= t0 then
			s.stopped = true
			if not hum.SeatPart then hum:MoveTo(root.Position) end
		end
		-- calling it off: your own move or jump after it began (a staring contest: that's losing)
		if not s.cancelled and now > t0 + 0.25 and MOVED_BY_IT[id] ~= s.role then
			local look = camera.CFrame.LookVector
			if id == "Stare" then
				if now < t0 + 0.6 then s.look = look
				elseif s.look and (look:Dot(s.look) < math.cos(math.rad(20)) or moveInput(hum)) then
					s.cancelled = true
					req:FireServer("Flinch")
				end
			elseif moveInput(hum) then
				s.cancelled = true
				req:FireServer("Cancel")
			end
		end
		-- rock paper scissors: pick while the fists count
		local picking = id == "RPS" and now < t0 + 1.75 and now > t0 - 0.5
		if rps.Visible ~= picking then
			rps.Visible = picking
			if picking then
				for _, b in rpsB do b:SetAttribute("Selected", false) end
				CAS:BindActionAtPriority("SocialRPS", function(_, state, input)
					if state == Enum.UserInputState.Begin then
						local n = ({ [Enum.KeyCode.One] = 1, [Enum.KeyCode.Two] = 2, [Enum.KeyCode.Three] = 3 })[input.KeyCode]
						if n then pickRps(n) end
					end
					return Enum.ContextActionResult.Sink
				end, false, 3000, Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three)
			else
				CAS:UnbindAction("SocialRPS")
			end
		end
	elseif actState then
		-- over: give the turning back, and maybe offer the next step of the chain
		local s = actState :: any
		actState = nil
		if s.rotated then hum.AutoRotate = true end
		if rps.Visible then rps.Visible = false; CAS:UnbindAction("SocialRPS") end
		local act = Acts.Acts[s.id]
		local mate = s.mate
		if act and act.Next and not s.cancelled and mate and mate.Parent then
			local nxt = Acts.Acts[act.Next]
			if nxt.Duo then
				offer(nxt.Name, function() req:FireServer("Ask", act.Next, mate) end)
			elseif s.role == 2 then
				offer(nxt.Name, function() req:FireServer("Solo", act.Next, headOf(mate)) end)
			end
		end
	end
end)
pickRps = function(i: number)
	for k, o in rpsB do o:SetAttribute("Selected", k == i) end
	req:FireServer("Pick", i)
end
for i, b in rpsB do b.Activated:Connect(function() pickRps(i) end) end

-- ================================================================ reaction chips (things happening near you)
local seenCatch: { [Player]: number } = {}
local seenWave: { [Model]: number } = {}
local seenFall: { [Model]: number } = {}
local apart: { [Model]: number } = {}   -- when a friend went out of sight (for "welcome back")
task.spawn(function()
	while true do
		task.wait(0.25)
		local me = myChar()
		local myRoot = rootOf(me)
		if me and myRoot and not actState then
			local now = workspace:GetServerTimeNow()
			for _, o in others() do
				local r = rootOf(o)
				local d = r and (r.Position - myRoot.Position).Magnitude or math.huge
				local p = Players:GetPlayerFromCharacter(o)
				-- a rare catch nearby
				local ct, ra = p and p:GetAttribute("CatchT"), p and p:GetAttribute("CatchRa")
				if p and typeof(ct) == "number" and now - ct < 5 and seenCatch[p] ~= ct and d < 30 and typeof(ra) == "string" then
					seenCatch[p] = ct
					local ok, rr = pcall(Rarity.Get, ra)
					if ok and rr and (rr.Rank or 0) >= 3 then
						offer("Celebrate with " .. nameOf(o), function() req:FireServer("Ask", "Celebrate", o) end)
					end
				end
				-- a wave at you
				local id, t0, aim = o:GetAttribute("Social"), o:GetAttribute("SocialT0"), o:GetAttribute("SocialAim")
				local myHead = headOf(me)
				if id == "Wave" and typeof(t0) == "number" and seenWave[o] ~= t0 and typeof(aim) == "Vector3" and myHead and (aim - myHead).Magnitude < 4 then
					seenWave[o] = t0
					offer("Wave back", function() req:FireServer("Solo", "Wave", headOf(o)) end)
				end
				-- dropped into the sea
				local ft = o:GetAttribute("FellT")
				if typeof(ft) == "number" and seenFall[o] ~= ft and os.clock() - ft < 2 and d < 30 then
					seenFall[o] = ft
					offer("Laugh at " .. nameOf(o), function() req:FireServer("Solo", "Laugh", headOf(o)) end)
				end
				-- back after a while apart
				if d > 150 then
					apart[o] = apart[o] or os.clock()
				elseif d < 30 and apart[o] then
					if os.clock() - (apart[o] :: number) > 90 then
						offer("Wave to " .. nameOf(o), function() req:FireServer("Solo", "Wave", headOf(o)) end)
					end
					apart[o] = nil
				end
			end
		end
	end
end)

-- the menus close each other (UI.Menus)
UIS.InputBegan:Connect(function(input, processed)
	if processed or not open then return end
	if input.UserInputType == Enum.UserInputType.MouseButton2 then setOpen(false) end
end)
