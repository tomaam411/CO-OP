--!strict
-- Menu/Panels (2026-11-29, vault "Main Menu & Loading Screen"): the Settings and Credits panels of the main menu.
-- Settings: tabs (GameSettings.Tabs), each row a GameSettings definition with a slider or a switch. Changes act at once
-- (SettingsApply.client) and are saved to the profile (GameSettings.Set). Reset puts every setting back to its default.
-- Credits: MenuCredits, a scrolling list whose lines settle in one after another.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")

local GameSettings = require(RS:WaitForChild("GameSettings")) :: any
local Credits = require(RS:WaitForChild("MenuCredits")) :: any
local UI = require(RS:WaitForChild("UITheme")) :: any
local W = require(script.Parent:WaitForChild("Widgets")) :: any

local Panels = {}
local player = Players.LocalPlayer
local C = W.C
local new = W.New

-- GameSettings spells its tab and choice names in capitals (the tab names are also keys)
local function sentence(s: string): string
	return string.sub(s, 1, 1) .. string.lower(string.sub(s, 2))
end

-- ------------------------------------------------------------------ SETTINGS
function Panels.Settings(parent: Instance): any
	local panel = W.Panel(parent, "Settings", "Settings", 620, 600)
	local body = panel.Body

	-- tabs
	local tabBar = new("Frame", body, { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 56) })
	local pages: { [string]: ScrollingFrame } = {}
	local tabs: { [string]: TextButton } = {}
	local current = ""
	local TAB_W = 150

	local function select(name: string)
		if current == name then return end
		current = name
		for n, b in tabs do b:SetAttribute("Selected", n == name) end
		for n, pg in pages do
			if n == name then
				pg.Visible = true
				pg.Position = UDim2.fromOffset(14, 66)
				W.Tween(pg, 0.35, { Position = UDim2.fromOffset(0, 66) }, Enum.EasingStyle.Quart)
			else
				pg.Visible = false
			end
		end
	end

	for i, tabName in GameSettings.Tabs do
		local b = UI.DarkButton(tabBar, sentence(tabName))
		b.TextSize = 18
		b.Position, b.Size = UDim2.fromOffset((i - 1) * TAB_W, 0), UDim2.new(0, TAB_W - 6, 1, -2)
		b.Activated:Connect(function() select(tabName) end)
		tabs[tabName] = b
		local page = new("ScrollingFrame", body, { Name = tabName, BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 66),
			Size = UDim2.new(1, 0, 1, -66), CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollBarThickness = 5,
			ScrollBarImageColor3 = C.mute, ScrollingDirection = Enum.ScrollingDirection.Y, Visible = false })
		new("UIListLayout", page, { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 4) })
		pages[tabName] = page
	end

	for i, d in GameSettings.Defs do
		local row = new("Frame", pages[d.Tab], { Name = d.Key, BackgroundColor3 = C.raised, BackgroundTransparency = 1,
			Size = UDim2.new(1, -8, 0, 54), LayoutOrder = i })
		new("UICorner", row, { CornerRadius = UDim.new(0, 5) })
		W.Label(row, d.Label, 19, C.cream, W.Body, { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 12, 0.5, 0),
			Size = UDim2.new(0.5, 0, 0, 24) })
		local control, show
		if d.Kind == "Slider" then
			local names = d.Labels and table.clone(d.Labels)
			if names then
				for n, name in names do names[n] = sentence(name) end
			end
			control, show = W.Slider(row, d.Min, d.Max, d.Step, d.Unit, function() return GameSettings.Get(player, d.Key) end,
				function(v: number) GameSettings.Set(d.Key, v) end, names)
		else
			local flip
			-- the whole row is the tap target (behind the switch, which stays clickable on its own)
			local rowHit = new("TextButton", row, { Name = "Hit", Text = "", AutoButtonColor = false, BackgroundTransparency = 1,
				Size = UDim2.fromScale(1, 1) })
			control, show, flip = W.Toggle(row, function() return GameSettings.Get(player, d.Key) end,
				function(v: boolean) GameSettings.Set(d.Key, v) end)
			rowHit.Activated:Connect(flip)
		end
		control.AnchorPoint = Vector2.new(1, 0.5)
		control.Position = UDim2.new(1, -8, 0.5, 0)
		GameSettings.Watch(player, d.Key, show)
		row.MouseEnter:Connect(function() W.Tween(row, 0.15, { BackgroundTransparency = 0.5 }) end)
		row.MouseLeave:Connect(function() W.Tween(row, 0.2, { BackgroundTransparency = 1 }) end)
	end
	select(GameSettings.Tabs[1])

	local reset = W.SmallButton(panel.Footer, "Reset")
	reset.Position = UDim2.fromScale(0, 0)
	reset.Activated:Connect(function()
		for _, d in GameSettings.Defs do GameSettings.Set(d.Key, d.Default) end
	end)
	local done = W.SmallButton(panel.Footer, "Done", true)
	done.AnchorPoint = Vector2.new(1, 0)
	done.Position = UDim2.fromScale(1, 0)
	done.Activated:Connect(function()
		panel.Close()
	end)
	panel.Default = done
	return panel
end

-- ------------------------------------------------------------------ CREDITS
function Panels.Credits(parent: Instance): any
	local panel = W.Panel(parent, "Credits", "Credits", 560, 600)
	local list = new("ScrollingFrame", panel.Body, { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollBarThickness = 5, ScrollBarImageColor3 = C.mute,
		ScrollingDirection = Enum.ScrollingDirection.Y })
	new("UIListLayout", list, { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2) })
	new("UIPadding", list, { PaddingTop = UDim.new(0, 6), PaddingBottom = UDim.new(0, 18), PaddingLeft = UDim.new(0, 4) })
	local items: { TextLabel } = {}
	local order = 0
	local function add(text: string, size: number, color: Color3, font: Font, gapBefore: number?)
		order += 1
		if gapBefore then
			new("Frame", list, { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, gapBefore), LayoutOrder = order })
			order += 1
		end
		local l = W.Label(list, text, size, color, font, { LayoutOrder = order, TextWrapped = true, RichText = true, AutomaticSize = Enum.AutomaticSize.Y,
			Size = UDim2.new(1, -16, 0, size + 4) })
		table.insert(items, l)
	end
	local soft = C.soft:ToHex()
	for si, section in Credits do
		add(section.Heading, 19, C.cream, W.Bold, si > 1 and 12 or nil)
		for _, line in section.Lines do
			add(if line.Note then string.format('%s   <font face="SourceSans" color="#%s">%s</font>', line.Name, soft, line.Note) else line.Name,
				18, C.cream, W.Strong)
		end
	end
	local back = W.SmallButton(panel.Footer, "Back")
	back.AnchorPoint = Vector2.new(1, 0)
	back.Position = UDim2.fromScale(1, 0)
	back.Activated:Connect(function()
		panel.Close()
	end)
	panel.Default = back
	local market = game:GetService("MarketplaceService")
	local pass = require(RS:WaitForChild("EconomyConfig")).SupporterPass
	local support = W.SmallButton(panel.Footer, "Gold bobber trim")
	support.Size = UDim2.fromOffset(310, 56)
	support.Visible = false
	local function owned()
		if player:GetAttribute("Supporter") then
			support.Text = "Gold bobber trim owned"
			support:SetAttribute("Off", true)
			support.Visible = true
			support.Active = false
		end
	end
	player:GetAttributeChangedSignal("Supporter"):Connect(owned)
	owned()
	task.spawn(function()
		if player:GetAttribute("Supporter") then return end
		local ok, info = pcall(function() return market:GetProductInfoAsync(pass, Enum.InfoType.GamePass) end)
		if ok and info.IsForSale and info.PriceInRobux and not player:GetAttribute("Supporter") then
			support.Text = string.format("Donate R$%d for gold bobber trim", info.PriceInRobux)
			support.Visible = true
		end
	end)
	support.Activated:Connect(function()
		if player:GetAttribute("Supporter") then return end
		local ok, err = pcall(market.PromptGamePassPurchase, market, player, pass)
		if not ok then warn("[Supporter]", err) end
	end)
	panel.Changed.Event:Connect(function(open: boolean)
		if not open then return end
		list.CanvasPosition = Vector2.zero
		for i, l in items do   -- the lines settle in one after another
			l.TextTransparency = 1
			local pad = l:FindFirstChildOfClass("UIPadding") or new("UIPadding", l)
			pad.PaddingLeft = UDim.new(0, 16)
			task.delay(0.12 + i * 0.035, function()
				W.Tween(l, 0.45, { TextTransparency = 0 }, Enum.EasingStyle.Sine)
				W.Tween(pad, 0.5, { PaddingLeft = UDim.new(0, 0) }, Enum.EasingStyle.Quart)
			end)
		end
	end)
	return panel
end

return Panels
