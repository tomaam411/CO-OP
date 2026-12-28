--!strict
-- OrderTickets (2026-12-09, vault "Restaurant Customers"): the orders taken in the restaurant you're in, on the right
-- edge, as text on the world (QuestBoard's tracker, mirrored). One row per dish ticket, oldest first: the diner's
-- portrait, the dish, the table and how long it's been waiting (amber, then red), then the diner's wish (doneness).
-- Reads only workspace.Interiors.<room>.Tickets (CustomerServer: Configuration per dish with Recipe, Name, Table, Note,
-- At) and the player's Interior attribute; draws nothing outside a restaurant or with no orders.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local UI = require(RS:WaitForChild("UITheme")) :: any
local Diner = require(script.Parent:WaitForChild("DinerIcon")) :: any   -- (who ordered: a portrait on each row and slip)
local C, new = UI.Color, UI.New
local rgb = Color3.fromRGB

local player = Players.LocalPlayer
local AMBER = rgb(232, 150, 60)
local W = 260
local MAX_ROWS = 6
local WARM, HOT = 60, 120   -- s waiting: the time turns amber, then red

local gui = new("ScreenGui", player:WaitForChild("PlayerGui"), { Name = "OrderTickets", ResetOnSpawn = false, DisplayOrder = 5,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling, Enabled = false })
local track = new("Frame", gui, { Name = "Track", BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -18, 0.5, -40), Size = UDim2.fromOffset(W, 0), AutomaticSize = Enum.AutomaticSize.Y })
new("UIListLayout", track, { Padding = UDim.new(0, 14), SortOrder = Enum.SortOrder.LayoutOrder, HorizontalAlignment = Enum.HorizontalAlignment.Right })
if UI.IsPhone() then   -- top right under the level and coins, smaller, clear of the jump button
	track.AnchorPoint, track.Position = Vector2.new(1, 0), UDim2.new(1, -12, 0, 64)
	new("UIScale", track, { Scale = 0.8 })
end
local PHONE = UI.IsPhone()   -- (a phone hides HUD under an open menu, as UI.PhoneHud does; the loop below owns Enabled)

local function text(parent: Instance, str: string, size: number, color: Color3, font: Enum.Font, props: { [string]: any }?): TextLabel
	local l = UI.Label(parent, str, size, color, font, { TextStrokeColor3 = C.lip, TextStrokeTransparency = 0.45,
		TextXAlignment = Enum.TextXAlignment.Right, Size = UDim2.new(1, 0, 0, size + 4) })
	for k, v in props or {} do (l :: any)[k] = v end
	return l
end

local more = text(track, "", 16, C.soft, UI.Font.Body, { Name = "More", LayoutOrder = 999, Visible = false })

type Row = { frame: Frame, wait: TextLabel, at: number }
local rows: { [Instance]: Row } = {}

local function rowFor(t: Instance): Row
	local row = new("Frame", track, { Name = t.Name, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y })
	local face = Diner.Make(row, 42, { Position = UDim2.fromOffset(0, 2) })   -- the diner, left of the words
	face.Visible = Diner.Fill(face, t)   -- (no diner model to show: no empty circle)
	local f = new("Frame", row, { Name = "Words", BackgroundTransparency = 1, Position = UDim2.fromOffset(50, 0), Size = UDim2.new(1, -50, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y })
	new("UIListLayout", f, { Padding = UDim.new(0, 1), SortOrder = Enum.SortOrder.LayoutOrder })
	text(f, tostring(t:GetAttribute("Name") or "?"), 18, C.cream, UI.Font.Title, { LayoutOrder = 1, TextWrapped = true, AutomaticSize = Enum.AutomaticSize.Y })
	local line = new("Frame", f, { Name = "Line", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 20), LayoutOrder = 2 })
	new("UIListLayout", line, { FillDirection = Enum.FillDirection.Horizontal, HorizontalAlignment = Enum.HorizontalAlignment.Right,
		Padding = UDim.new(0, 10), SortOrder = Enum.SortOrder.LayoutOrder })
	local fits = { Size = UDim2.fromScale(0, 1), AutomaticSize = Enum.AutomaticSize.X, LayoutOrder = 1 }
	text(line, "Table " .. tostring(t:GetAttribute("Table") or "?"), 16, C.soft, UI.Font.Body, fits)
	fits.LayoutOrder = 2
	local wait = text(line, "", 16, C.cream, UI.Font.Label, fits)
	local note = tostring(t:GetAttribute("Note") or "")
	if note ~= "" then
		text(f, note:sub(1, 1):upper() .. note:sub(2), 16, C.soft, UI.Font.Body, { LayoutOrder = 3, TextWrapped = true, AutomaticSize = Enum.AutomaticSize.Y })
	end
	local r: Row = { frame = row, wait = wait, at = tonumber(t:GetAttribute("At")) or workspace:GetServerTimeNow() }
	-- a new ticket slides in from the edge
	row.Position = UDim2.fromOffset(40, 0)
	TweenService:Create(row, TweenInfo.new(0.3, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), { Position = UDim2.new() }):Play()
	return r
end

local function roomTickets(): Folder?
	local name = player:GetAttribute("Interior")
	local interiors = workspace:FindFirstChild("Interiors")
	local room = name and interiors and interiors:FindFirstChild(name)
	local f = room and room:FindFirstChild("Tickets")
	return if f and f:IsA("Folder") then f else nil
end

local acc = 0
RunService.Heartbeat:Connect(function(dt: number)
	acc += dt
	if acc < 0.25 then return end   -- (a list of a few rows: four refreshes a second is plenty)
	acc = 0
	local folder = roomTickets()
	local list = {}
	for _, t in folder and folder:GetChildren() or {} do
		if t:IsA("Configuration") then table.insert(list, t) end
	end
	table.sort(list, function(a, b) return (a:GetAttribute("At") or 0) < (b:GetAttribute("At") or 0) end)
	local keep: { [Instance]: boolean } = {}
	local now = workspace:GetServerTimeNow()
	for i, t in list do
		if i > MAX_ROWS then break end
		keep[t] = true
		local r = rows[t] or rowFor(t)
		rows[t] = r
		r.frame.LayoutOrder = i
		local secs = math.floor(math.max(0, now - r.at))
		r.wait.Text = string.format("%d:%02d", secs // 60, secs % 60)
		r.wait.TextColor3 = if secs >= HOT then C.buoy elseif secs >= WARM then AMBER else C.cream
	end
	for t, r in rows do
		if not keep[t] then
			r.frame:Destroy()
			rows[t] = nil
		end
	end
	more.Visible = #list > MAX_ROWS
	more.Text = string.format("+%d more", #list - MAX_ROWS)
	gui.Enabled = #list > 0 and not (PHONE and player:GetAttribute("OpenMenu") ~= nil)
end)

-- ================================================================ the slips on the ticket rail (2026-12-09)
-- The user: an order you take "sticks right away where chefs stick their orders", the steel ticket rail over the pass
-- (kitchen_kit.py zone C: a 16.65-long bar at a 2.075, b 2.18, 5.27 over the floor, nine baked paper slips hanging from
-- it). Each ticket in the room gets a paper slip clipped on in front of a baked one (oldest on the left, seen from the kitchen),
-- the dish, the table and the wish written on its kitchen face. Every room is the same kitchen moved along X, so the rail
-- is found from the room's ServeAt spot (kit a = -(x - ServeAt.x), b = z, floor + 5.27 = ServeAt.y + 1.37). Local parts:
-- each client draws its own; nothing is sent. A new slip is slapped on (dropped onto the clip) and swings to rest; a served
-- one is tugged off.
do
	-- the places along the rail (kit a; x = ServeAt.x - a), in reading order from the kitchen: oldest on the left, starting
	-- just left of the pass, over the baked slips (and the gap between them); later ones wrap to the far left
	local SLOT_A = { 3.2, 1.7, 0.2, -1.3, -2.8, -4.3, -5.8, 4.7, 6.2, 7.7, 9.2 }
	local W, H = 0.5, 0.74                     -- a little bigger than a baked slip (0.42 x 0.6): it covers it
	local RAIL_DY, RAIL_DZ = 1.37, -0.42 + 0.05   -- from ServeAt: the rail's centre height; in front of the baked slips
	local PAPER, INKC, CLIP = rgb(246, 238, 220), rgb(46, 40, 44), rgb(120, 124, 130)
	local holder = new("Folder", workspace, { Name = "OrderSlips" })
	type Slip = { model: Model, top: CFrame, born: number, gone: number?, sway: number }
	local slips: { [Instance]: Slip } = {}
	local slotOf: { [Instance]: number } = {}

	local function serveAt(room: Instance): BasePart?
		for _, d in room:GetChildren() do
			if d:IsA("BasePart") and d:GetAttribute("Kind") == "ServeAt" then return d end
		end
		return nil
	end

	local function makeSlip(t: Instance, top: CFrame): Slip
		local m = new("Model", holder, { Name = t.Name })
		local paper = new("Part", m, { Name = "Paper", Size = Vector3.new(W, H, 0.02), Color = PAPER, Material = Enum.Material.SmoothPlastic,
			Anchored = true, CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false })
		new("Part", m, { Name = "Clip", Size = Vector3.new(0.16, 0.1, 0.06), Color = CLIP, Material = Enum.Material.SmoothPlastic,
			Anchored = true, CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false })
		m.PrimaryPart = paper
		local sg = new("SurfaceGui", paper, { Face = Enum.NormalId.Back, SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud,
			PixelsPerStud = 220, LightInfluence = 1, ClipsDescendants = true })
		new("UIPadding", sg, { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8), PaddingTop = UDim.new(0, 18) })
		new("UIListLayout", sg, { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder })
		local function line(str: string, size: number, order: number, font: Enum.Font)
			new("TextLabel", sg, { BackgroundTransparency = 1, Text = str, TextSize = size, Font = font, TextColor3 = INKC, TextWrapped = true,
				Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = order })
		end
		line(tostring(t:GetAttribute("Name") or "?"), 26, 1, Enum.Font.PermanentMarker)
		-- the diner + the table: a 30 px row (a long name + the longest note fill the 163 px slip; 36 px clipped the note)
		local who = new("Frame", sg, { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 30), LayoutOrder = 2 })
		local face = Diner.Make(who, 28, { Position = UDim2.fromOffset(0, 1) })
		face.Visible = Diner.Fill(face, t)
		new("TextLabel", who, { BackgroundTransparency = 1, Text = "Table " .. tostring(t:GetAttribute("Table") or "?"), TextSize = 22,
			Font = Enum.Font.PatrickHand, TextColor3 = INKC, TextXAlignment = Enum.TextXAlignment.Left,
			Position = UDim2.fromOffset(face.Visible and 33 or 0, 0), Size = UDim2.new(1, face.Visible and -33 or 0, 1, 0) })
		local note = tostring(t:GetAttribute("Note") or "")
		if note ~= "" then line(note, 20, 3, Enum.Font.PatrickHand) end
		return { model = m, top = top, born = os.clock(), sway = (math.random() - 0.5) * 0.08 }
	end

	-- the slip hangs from its clip at `top` (the rail point): dropped on, then a damped swing about the rail
	local function pose(s: Slip, t: number)
		local drop, tilt = 0, 0
		local age = t - s.born
		-- (negative tilt = the foot out toward the cook: the baked slips hang right behind it, so it swings out and taps back)
		if age < 0.16 then   -- slapped on: falls the last 0.3 onto the clip, tipped toward the cook
			local u = age / 0.16
			drop, tilt = 0.3 * (1 - u * u), -0.35 * (1 - u)
		else
			local k = age - 0.16
			tilt = -0.45 * math.exp(-4.2 * k) * math.abs(math.sin(12 * k))   -- bounces off the slips behind, settles in about a second
		end
		local fade = 0
		if s.gone then   -- tugged off: up and away, gone in a quarter second
			local u = math.min(1, (t - s.gone) / 0.25)
			drop, tilt, fade = -0.4 * u * u, tilt - 0.5 * u, u
		end
		local hang = s.top * CFrame.new(0, drop, 0) * CFrame.Angles(tilt, 0, s.sway)
		local paper, clip = s.model:FindFirstChild("Paper") :: BasePart?, s.model:FindFirstChild("Clip") :: BasePart?
		if paper then paper.CFrame, paper.Transparency = hang * CFrame.new(0, -0.04 - H / 2, 0), fade end
		if clip then clip.CFrame, clip.Transparency = hang * CFrame.new(0, -0.03, 0.01), fade end
		return s.gone ~= nil and fade >= 1
	end

	local acc2 = 0
	RunService.Heartbeat:Connect(function(dt: number)
		local t = os.clock()
		acc2 += dt
		if acc2 >= 0.25 then   -- which tickets hang where (the poses run every frame)
			acc2 = 0
			local name = player:GetAttribute("Interior")
			local interiors = workspace:FindFirstChild("Interiors")
			local room = name and interiors and interiors:FindFirstChild(name)
			local folder = room and room:FindFirstChild("Tickets")
			local sa = room and serveAt(room)
			local live: { [Instance]: boolean } = {}
			if folder and sa then
				local list = {}
				for _, tk in folder:GetChildren() do
					if tk:IsA("Configuration") then table.insert(list, tk) end
				end
				table.sort(list, function(a, b) return (a:GetAttribute("At") or 0) < (b:GetAttribute("At") or 0) end)
				local used = {}
				for _, tk in list do if slotOf[tk] then used[slotOf[tk]] = true end end
				for _, tk in list do
					if not slotOf[tk] then   -- a new order: the first free place along the rail (a slip keeps its place)
						for i = 1, #SLOT_A do
							if not used[i] then slotOf[tk], used[i] = i, true break end
						end
					end
					local i = slotOf[tk]
					if i then
						live[tk] = true
						if not slips[tk] then
							local top = CFrame.new(sa.Position + Vector3.new(-SLOT_A[i], RAIL_DY, RAIL_DZ))
							slips[tk] = makeSlip(tk, top)
						end
					end
				end
			end
			for tk, s in slips do
				if not live[tk] and not s.gone then s.gone, slotOf[tk] = t, nil end
			end
		end
		for tk, s in slips do
			if pose(s, t) then
				s.model:Destroy()
				slips[tk] = nil
			end
		end
	end)
end
