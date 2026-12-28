--!strict
-- Loading (ReplicatedFirst, 2026-11-29, vault "Main Menu & Loading Screen"; the user: "a completely unique loading
-- screen ... real loading progress ... must wait until the game has actually loaded"). Self-contained: it runs before
-- ReplicatedStorage has arrived, so it requires nothing.
-- The look: "the descent". A line with a lantern lure sinks from the surface light into the dark of the Dish as the
-- game loads, bubbles rise, marine snow drifts, and at the bottom the Heartstar (the fallen star, vault "Lore - The Deep
-- Dish") glows a little brighter with every asset. When everything is in, the lure drops into the star and the screen
-- opens onto the main menu. 2026-12-06 cleanup (the user): no quotes, no depth readout, fewer plain bubbles.
-- Real progress, in stages that run side by side (each a share of the bar):
--   game.Loaded · the server's menu state (player InMenu) · your character dressed (R6Avatar "Dressed") and parked on
--   the pier (MainMenu.server "MenuParked") · your profile (FishingData "FishSaving") · ContentProvider:PreloadAsync of
--   the menu pier and its room, your character, sounds, animations and GUI images (counted per asset, failures counted
--   and skipped) · the menu scene built (MainMenu.client sets ReplicatedFirst "MenuReady").
-- There is no skip. Every wait has a timeout: a slow stage shows a slow-connection note, a server that never answers
-- shows a Rejoin button, the asset preload gives up after ASSET_CAP s (the rest stream in). Handoff to the menu:
-- ReplicatedFirst attributes LoadingReady -> (menu) MenuReady -> LoadingReveal (fade starts) -> LoadingDone.
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local ContentProvider = game:GetService("ContentProvider")
local StarterGui = game:GetService("StarterGui")
local TeleportService = game:GetService("TeleportService")

local player = Players.LocalPlayer
local RF = ReplicatedFirst

local ASSET_CAP = 75        -- s: the preload stops waiting after this (what's left streams in during play)
local ASSET_STALL = 6       -- s without a single asset arriving: the batches still open are given up on (some requests never answer)
local SLOW_AFTER = 12       -- s a stage may wait before the slow-connection note shows
local SERVER_PROBLEM = 30   -- s without the server's menu state: offer a rejoin
local MENU_CAP = 15         -- s to wait for the menu scene once everything else is in
local MIN_SHOW = 2.6        -- s the screen stays at least (a fast join still gets to see the descent)

-- palette (UITheme's colours, copied: ReplicatedStorage isn't here yet)
local rgb = Color3.fromRGB
local DECK, CREAM, SOFT = rgb(61, 42, 30), rgb(243, 230, 200), rgb(217, 201, 174)
local LAMP, INK = rgb(242, 190, 74), rgb(35, 32, 26)
local SEA_TOP, SEA_MID, SEA_DEEP = rgb(20, 58, 68), rgb(8, 24, 32), rgb(2, 5, 8)

RF:RemoveDefaultLoadingScreen()

-- ------------------------------------------------------------------ the sound of the depths
-- 2026-12-08, the user: "when loading in to the game make the ambient sound like if you were in depths", then "i want deep
-- sea sounds with bubbles" (the first take's synth calls and pitch slide sounded "like stretching a sling shot"). Recorded
-- library sounds only (Pro Sound Effects, free in the Creator Store): the in-game underwater ambience, a deep hollow rumble
-- under it, and bubbles rising now and then. Fixed pitch, nothing glides. They fade out from LoadingReveal while the menu
-- music comes up; AmbientAudio keeps the surface sea quiet until then. Started at once, nothing waits on them.
local SoundService = game:GetService("SoundService")
local DEPTH_IN, DEPTH_OUT = 0.6, 2.8   -- s: fade in at the start, fade out from LoadingReveal
local depthFolder = Instance.new("Folder")
depthFolder.Name = "LoadingDepths"
depthFolder.Parent = SoundService
type DeepSound = { s: Sound, vol: number, k: number }
local depthSounds: { DeepSound } = {}
local function deepSound(id: number, vol: number, loop: boolean): DeepSound
	local s = Instance.new("Sound")
	s.SoundId = "rbxassetid://" .. id
	s.Volume = 0
	s.Looped = loop
	s.Parent = depthFolder
	local e = { s = s, vol = vol, k = 1 }
	table.insert(depthSounds, e)
	return e
end
deepSound(9112889917, 0.5, true).s:Play()   -- Underwater Ambience 1 (AmbientAudio's Underwater layer)
deepSound(9112795463, 0.17, true).s:Play()
local arrival = deepSound(94621999816432, 0.29, false).s -- Deep Dish crystal chime
arrival.PlaybackSpeed = 0.85
local BUBBLES, SWELLS = {}, {}
for _, id in { 9120309620, 9120309792, 9120309685, 9120309548, 9120310564, 9120310657, 9120311209 } do
	table.insert(BUBBLES, deepSound(id, 0.29, false))
end
for _, id in { 9113604777, 9113604980, 9113604994 } do
	table.insert(SWELLS, deepSound(id, 0.3, false))     -- Bubble Swells passing by, about 4 s
end
local depthStart, depthOutAt = os.clock(), math.huge

-- ------------------------------------------------------------------ core GUI off (the menu or the teardown restores it)
-- The states are kept as ReplicatedFirst attributes CG_<type> for MainMenu.client. Backpack is never restored: FishBag
-- turns it off for good (the hotbar replaces it).
for _, t in Enum.CoreGuiType:GetEnumItems() do
	if t ~= Enum.CoreGuiType.All and t ~= Enum.CoreGuiType.Backpack then
		local ok, on = pcall(StarterGui.GetCoreGuiEnabled, StarterGui, t)
		if ok then RF:SetAttribute("CG_" .. t.Name, on) end
	end
end
pcall(StarterGui.SetCoreGuiEnabled, StarterGui, Enum.CoreGuiType.All, false)
local function restoreCore()
	for _, t in Enum.CoreGuiType:GetEnumItems() do
		local on = RF:GetAttribute("CG_" .. t.Name)
		if type(on) == "boolean" then pcall(StarterGui.SetCoreGuiEnabled, StarterGui, t, on) end
	end
end

-- ------------------------------------------------------------------ building blocks
local function new(class: string, parent: Instance?, props: { [string]: any }?): any
	local o = Instance.new(class)
	if o:IsA("GuiObject") then o.BorderSizePixel = 0 end
	for k, v in props or {} do (o :: any)[k] = v end
	o.Parent = parent
	return o
end
local function label(parent: Instance, text: string, size: number, color: Color3, font: Font, props: { [string]: any }?): TextLabel
	local l = new("TextLabel", parent, { BackgroundTransparency = 1, Text = text, TextSize = size, TextColor3 = color, FontFace = font,
		TextXAlignment = Enum.TextXAlignment.Center, Size = UDim2.fromOffset(600, size + 6) })
	for k, v in props or {} do (l :: any)[k] = v end
	return l
end
local function round(f: GuiObject) new("UICorner", f, { CornerRadius = UDim.new(1, 0) }) end
local function smooth(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

local LOGO = Font.fromEnum(Enum.Font.Antique)   -- only the DEEP DISH lettering
local LABEL = Font.fromEnum(Enum.Font.SourceSansSemibold)

local gui = new("ScreenGui", nil, { Name = "Loading", IgnoreGuiInset = true, ResetOnSpawn = false, DisplayOrder = 2000,
	ScreenInsets = Enum.ScreenInsets.None, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
-- Cover the world while the CanvasGroup texture catches up to a viewport resize.
local backing = new("Frame", gui, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = SEA_DEEP, ZIndex = 0 })
local root = new("CanvasGroup", gui, { Name = "Root", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 })
local rootScale = new("UIScale", root)
local sea = new("Frame", root, { Name = "Sea", Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(1, 1, 1) })
-- (the one gradient here: water getting darker with depth)
new("UIGradient", sea, { Rotation = 90, Color = ColorSequence.new({ ColorSequenceKeypoint.new(0, SEA_TOP),
	ColorSequenceKeypoint.new(0.42, SEA_MID), ColorSequenceKeypoint.new(1, SEA_DEEP) }) })

-- marine snow (drifts down) and bubbles (rise and wobble), recycled
type Mote = { f: Frame, x: number, y: number, v: number, w: number, ph: number }
local snow: { Mote } = {}
local bubbles: { Mote } = {}
local rnd = Random.new()
for _ = 1, 46 do
	local sz = rnd:NextNumber(1.5, 3)
	local f = new("Frame", root, { BackgroundColor3 = rgb(220, 240, 235), BackgroundTransparency = rnd:NextNumber(0.55, 0.85),
		Size = UDim2.fromOffset(sz, sz), AnchorPoint = Vector2.new(0.5, 0.5) })
	round(f)
	table.insert(snow, { f = f, x = rnd:NextNumber(), y = rnd:NextNumber(), v = rnd:NextNumber(0.006, 0.02), w = rnd:NextNumber(0.002, 0.008), ph = rnd:NextNumber(0, 6.28) })
end
for _ = 1, 8 do
	local sz = rnd:NextNumber(4, 10)
	local f = new("Frame", root, { BackgroundTransparency = 1, Size = UDim2.fromOffset(sz, sz), AnchorPoint = Vector2.new(0.5, 0.5) })
	round(f)
	new("UIStroke", f, { Color = rgb(170, 225, 220), Transparency = rnd:NextNumber(0.6, 0.8), Thickness = 1 })
	table.insert(bubbles, { f = f, x = rnd:NextNumber(), y = rnd:NextNumber(0.2, 1.3), v = rnd:NextNumber(0.05, 0.12), w = rnd:NextNumber(0.004, 0.012), ph = rnd:NextNumber(0, 6.28) })
end

-- the stage: a 1600 x 900 design frame, scaled to fit the screen (backgrounds above fill the whole screen)
local stage = new("Frame", root, { Name = "Stage", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(1600, 900) })
local stageScale = new("UIScale", stage)
-- Phones: the stage scales down to ~0.43, so small text gets a floor in points: { label, design size, min points, single line }
local boosts: { { any } } = {}
local compactHook: ((boolean) -> ())? = nil
-- the screen: the window, or in Studio the workspace attribute DevScreen (Vector2, logical points of a device) drawn
-- scaled up in the middle of the window (read every frame: workspace attributes arrive after this script starts)
local function screenSize(): Vector2
	local vp = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1600, 900)
	local d = RunService:IsStudio() and workspace:GetAttribute("DevScreen")
	if typeof(d) == "Vector2" and d.X > 100 and d.Y > 100 then
		root.Size, rootScale.Scale = UDim2.fromOffset(d.X, d.Y), math.min(vp.X / d.X, vp.Y / d.Y)
		return d
	end
	root.Size, rootScale.Scale = UDim2.fromScale(1, 1), 1
	return vp
end
local function fit()
	local sz = screenSize()
	local k = math.min(sz.X / 1600, sz.Y / 900)
	stageScale.Scale = k
	for _, b in boosts do
		local l = b[1] :: TextLabel
		l.TextSize = math.max(b[2], math.ceil(b[3] / k))   -- TextSize is whole: round the floor up
		if b[4] then l.Size = UDim2.fromOffset(l.Size.X.Offset, l.TextSize + 6) end
	end
	if compactHook then compactHook(sz.Y < 560) end
end
fit()

-- title
local title = label(stage, "DEEP DISH", 100, CREAM, LOGO, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.fromOffset(800, 116),
	Size = UDim2.fromOffset(900, 108), TextTransparency = 1 })
-- the mark (2026-12-08, the user: "a cool animated jelly fisch with this hat next to deep dish only make the outlines"):
-- a jellyfish in a chef's hat in gold outlines, swimming left of the title and tracing itself in as the title writes in
-- (ReplicatedFirst.JellyChef). Its own frame loop, so a fault in it can't stop the loading screen.
local JELLY_S = 0.28   -- reference px -> stage px
local jellyMod = script.Parent:WaitForChild("JellyChef", 5)
local okJelly, jelly = pcall(function()
	return jellyMod and (require(jellyMod :: ModuleScript) :: any).new(title, JELLY_S, SEA_TOP:Lerp(SEA_MID, 0.45))
end)
if not okJelly then warn("[Loading] the jelly mark failed: " .. tostring(jelly)) jelly = nil end
local jellyConn: RBXScriptConnection? = nil
if jelly then
	jelly.Frame.AnchorPoint = Vector2.new(1, 0)
	jelly.Reveal = 0
	local jt = 0
	jellyConn = RunService.RenderStepped:Connect(function(dt: number)
		jt += dt
		local k = title.AbsoluteSize.X / 900   -- the title's own pixel scale (Path2D ignores UIScale)
		local textW = if title.TextBounds.X > 10 then title.TextBounds.X / math.max(k, 1e-3) else 351
		jelly.PixelScale = k
		jelly.Frame.Position = UDim2.fromOffset(450 - textW / 2 - 26, 115 - 425 * JELLY_S)
		jelly.Reveal = math.clamp((jt - 0.2) / 1.8, 0, 1)
		jelly:Step(dt)
	end)
end

-- Two shoals turn away from the falling light. All parts move with their parent.
local shoal = {}
for _, side in { -1, 1 } do
	local spots = if side < 0 then { { 130, 450, 52 }, { 226, 411, 38 }, { 280, 493, 72 }, { 382, 455, 44 }, { 426, 530, 55 } }
		else { { 165, 503, 45 }, { 290, 430, 42 }, { 240, 475, 62 }, { 374, 382, 34 }, { 408, 435, 48 } }
	for i, spot in spots do
		local w = spot[3]
		local tint = if i % 2 == 0 then rgb(18, 54, 65) else rgb(25, 72, 81)
		local fish = new("Frame", stage, { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(w, w * 0.47) })
		for _, sign in { -1, 1 } do
			local fin = new("Frame", fish, { BackgroundColor3 = tint, AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5 - side * 0.5, 0.5 + sign * 0.19),
				Size = UDim2.fromScale(0.34, 0.33), Rotation = -side * sign * 32 })
			round(fin)
		end
		new("Frame", fish, { BackgroundColor3 = tint, AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5 - side * 0.08, 0.12), Rotation = -side * 26, Size = UDim2.fromScale(0.29, 0.56) })
		local body = new("Frame", fish, { BackgroundColor3 = tint, Size = UDim2.fromScale(1, 1) })
		round(body)
		local flipper = new("Frame", body, { BackgroundColor3 = tint, AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.78), Size = UDim2.fromScale(0.32, 0.32), Rotation = -side * 34 })
		round(flipper)
		local eye = new("Frame", body, { BackgroundColor3 = CREAM, BackgroundTransparency = 0.42,
			Size = UDim2.fromOffset(3, 3), Position = UDim2.fromScale(0.47 + side * 0.32, 0.32) })
		round(eye)
		table.insert(shoal, { frame = fish, side = side, x = spot[1], y = spot[2], phase = i * 1.8 + side })
	end
end

-- the line and the lure
local LINE_TOP, LURE_TOP, LURE_BOTTOM = 240, 300, 640
local line = new("Frame", stage, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.fromOffset(800, LINE_TOP), Size = UDim2.fromOffset(1, 0),
	BackgroundColor3 = SOFT, BackgroundTransparency = 0.65 })
-- a small round light with one soft halo; returns its middle and the halo
local function light(y: number, core: number, halo: number, haloT: number): (Frame, Frame)
	local at = new("Frame", stage, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(800, y), Size = UDim2.fromOffset(1, 1),
		BackgroundTransparency = 1 })
	local g = new("Frame", at, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(halo, halo),
		BackgroundColor3 = LAMP, BackgroundTransparency = haloT })
	round(g)
	round(new("Frame", at, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(core, core),
		BackgroundColor3 = LAMP, ZIndex = 2 }))
	return at, g
end
local lure = light(LURE_TOP, 9, 30, 0.85)

-- the Heartstar
local STAR_Y = 735
local _, starGlow = light(STAR_Y, 12, 64, 1)

-- status: stage name, percent, bar, detail
local status = label(stage, "", 18, SOFT, LABEL, { AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromOffset(470, 828),
	Size = UDim2.fromOffset(520, 22), TextXAlignment = Enum.TextXAlignment.Left })
local pct = label(stage, "0%", 22, CREAM, LABEL, { AnchorPoint = Vector2.new(1, 1), Position = UDim2.fromOffset(1130, 830),
	Size = UDim2.fromOffset(160, 28), TextXAlignment = Enum.TextXAlignment.Right })
local track = new("Frame", stage, { Position = UDim2.fromOffset(470, 838), Size = UDim2.fromOffset(660, 3), BackgroundColor3 = DECK })
local fill = new("Frame", track, { Size = UDim2.fromScale(0, 1), BackgroundColor3 = CREAM })
local detail = label(stage, "", 16, SOFT, LABEL, { Position = UDim2.fromOffset(470, 848), Size = UDim2.fromOffset(660, 22),
	TextXAlignment = Enum.TextXAlignment.Left })

-- the problem card (never a skip: a rejoin when the server doesn't answer)
local problem = new("Frame", stage, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(800, 470), Size = UDim2.fromOffset(460, 150),
	BackgroundColor3 = DECK, Visible = false, ZIndex = 10 })
new("UICorner", problem, { CornerRadius = UDim.new(0, 8) })
local problemText = label(problem, "", 18, CREAM, LABEL, { Position = UDim2.fromOffset(20, 18), Size = UDim2.new(1, -40, 0, 60), TextWrapped = true,
	ZIndex = 11 })
local rejoin = new("TextButton", problem, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -18), Size = UDim2.fromOffset(170, 38),
	BackgroundColor3 = LAMP, Text = "Rejoin", TextColor3 = INK, FontFace = LABEL, TextSize = 18, AutoButtonColor = true,
	ZIndex = 11 })
new("UICorner", rejoin, { CornerRadius = UDim.new(0, 5) })
for _, b in { { status, 18, 14, true }, { pct, 22, 16, true }, { detail, 16, 14, true },
	{ problemText, 18, 14, false }, { rejoin, 18, 15, false } } do
	table.insert(boosts, b)
end
compactHook = function(compact: boolean)   -- the problem card and its button a fingertip tall on phones
	problem.Size = if compact then UDim2.fromOffset(600, 270) else UDim2.fromOffset(460, 150)
	problemText.Size = if compact then UDim2.new(1, -40, 0, 120) else UDim2.new(1, -40, 0, 60)
	rejoin.Size = if compact then UDim2.fromOffset(320, 104) else UDim2.fromOffset(170, 38)
end
fit()
-- a teleport fails late (TeleportInitFailed) or not at all (Studio): the button never hangs on Rejoining
local rejoinNote: string? = nil
local function rejoinFailed(why: string)
	rejoin.Text = "Rejoin"
	rejoinNote = "Couldn't rejoin (" .. why .. "). Leave and join again from the game page."
end
rejoin.Activated:Connect(function()
	if rejoin.Text ~= "Rejoin" then return end
	rejoin.Text, rejoinNote = "Rejoining...", nil
	local ok, err = pcall(function() TeleportService:Teleport(game.PlaceId, player) end)
	if not ok then rejoinFailed(tostring(err)) return end
	task.delay(8, function()
		if rejoin.Text == "Rejoining..." then rejoinFailed("no answer") end
	end)
end)
TeleportService.TeleportInitFailed:Connect(function(who: Player, _: Enum.TeleportResult, msg: string)
	if who == player then rejoinFailed(msg) end
end)

gui.Parent = player:WaitForChild("PlayerGui")
-- landscape while loading and in the menu (MainMenu's Hud gives the place's own setting back on entering the game)
local playerGui = player:FindFirstChildOfClass("PlayerGui") :: PlayerGui
playerGui.ScreenOrientation = Enum.ScreenOrientation.LandscapeSensor

-- ------------------------------------------------------------------ the stages (real work, real progress)
type Stage = { key: string, label: string, weight: number, frac: number, done: boolean, t0: number }
local stages: { Stage } = {}
local byKey: { [string]: Stage } = {}
local function addStage(key: string, text: string, weight: number)
	local s: Stage = { key = key, label = text, weight = weight, frac = 0, done = false, t0 = os.clock() }
	table.insert(stages, s)
	byKey[key] = s
end
addStage("game", "Crossing the storm wall", 0.1)
addStage("server", "Waking the harbour", 0.05)
addStage("sailor", "Dressing your sailor", 0.12)
addStage("log", "Opening your galley log", 0.08)
addStage("assets", "Stocking the galley", 0.55)
addStage("scene", "Lighting the lanterns", 0.1)

local function set(key: string, frac: number)
	local s = byKey[key]
	s.frac = math.max(s.frac, math.clamp(frac, 0, 1))
	if s.frac >= 1 then s.done = true end
end
local assetCount, assetTotal, assetFailed = 0, 0, 0
local problemOn: string? = nil

-- waits for cond() (rechecked every 0.1 s), up to `cap` s; true if it came true
local function waitFor(cond: () -> boolean, cap: number): boolean
	local t0 = os.clock()
	while not cond() do
		if os.clock() - t0 > cap then return false end
		task.wait(0.1)
	end
	return true
end

task.spawn(function()   -- the initial replication
	if not game:IsLoaded() then game.Loaded:Wait() end
	set("game", 1)
end)

task.spawn(function()   -- the server's menu state for this player
	local ok = waitFor(function() return player:GetAttribute("InMenu") ~= nil end, SERVER_PROBLEM)
	if not ok then   -- show it, keep trying a while, then go on as a session without a menu (the character spawns anyway)
		problemOn = "The harbour isn't answering yet. Still trying..."
		if not waitFor(function() return player:GetAttribute("InMenu") ~= nil end, 60) then
			warn("[Loading] no menu state from the server after 90 s; going on without the menu")
		end
		problemOn = nil
	end
	set("server", 1)
end)

task.spawn(function()   -- your character, dressed in your avatar and standing on the menu pier
	waitFor(function() return player:GetAttribute("InMenu") ~= nil end, 60)
	local function stepOf(): number
		local ch = player.Character
		if not ch or not ch:FindFirstChild("HumanoidRootPart") then return 0 end
		if ch:GetAttribute("Dressed") ~= true then return 0.4 end
		if player:GetAttribute("InMenu") == true and ch:GetAttribute("MenuParked") ~= true then return 0.75 end
		return 1
	end
	local t0 = os.clock()
	while os.clock() - t0 < 25 do
		local s = stepOf()
		set("sailor", s)
		if s >= 1 then return end
		task.wait(0.1)
	end
	warn("[Loading] the character wasn't ready after 25 s (" .. stepOf() .. "); going on")
	set("sailor", 1)
end)

task.spawn(function()   -- the profile (FishingData sets FishSaving once its load attempt is over, saving or not)
	if not waitFor(function() return player:GetAttribute("FishSaving") ~= nil end, 40) then
		warn("[Loading] no profile answer after 40 s; going on")
	end
	set("log", 1)
end)

-- everything the first minute shows: one instance per asset (PreloadAsync takes a bare id string only for images;
-- meshes, sounds and animations must come as instances, or they fail with "asset type does not match")
local function gather(): { Instance }
	local list, seen = {}, {}
	local function add(inst: Instance, ...: any)   -- kept when it carries an asset no earlier instance did
		local fresh = false
		for _, v in { ... } do
			if typeof(v) == "string" and v ~= "" and not seen[v] then
				seen[v] = true
				fresh = true
			end
		end
		if fresh then table.insert(list, inst) end
	end
	local function scan(r: Instance?)
		if not r then return end
		for _, d in r:GetDescendants() do
			if d:IsA("MeshPart") then add(d, d.MeshId, d.TextureID)
			elseif d:IsA("SpecialMesh") then add(d, d.MeshId, d.TextureId)
			elseif d:IsA("Decal") then add(d, d.Texture)   -- Texture too (it's a Decal)
			elseif d:IsA("Sound") then add(d, d.SoundId)
			elseif d:IsA("Animation") then add(d, d.AnimationId)
			elseif d:IsA("ParticleEmitter") or d:IsA("Beam") or d:IsA("Trail") then add(d, (d :: any).Texture)
			elseif d:IsA("ImageLabel") or d:IsA("ImageButton") then add(d, (d :: any).Image)
			elseif d:IsA("SurfaceAppearance") then add(d, d:GetFullName())
			end
		end
	end
	-- 2026-12-13: the player's own pier (attribute Pier from MainMenu.server; capped, Start1 = MenuConfig.Pier for a guest)
	waitFor(function() return player:GetAttribute("InMenu") ~= nil end, 30)   -- the server's join ran (it sets Pier first)
	waitFor(function() return player:GetAttribute("Pier") ~= nil end, 10)
	local pier = player:GetAttribute("Pier")
	if type(pier) ~= "string" then pier = "Start1" end
	local k = tonumber(string.match(pier, "^Start(%d+)$")) or 1
	local menu = player:GetAttribute("InMenu") == true
	local world = workspace:WaitForChild("World", 20)
	local islands = world and world:WaitForChild("Islands", 20)
	scan(islands and islands:WaitForChild(pier, 20))   -- the menu pier (persistent: it streams in first)
	local interiors = workspace:FindFirstChild("Interiors")
	if menu then   -- its room: Interiors.Origin(k), written out (kept in step by hand)
		pcall(function() player:RequestStreamAroundAsync(Vector3.new(-210 + 60 * (k - 1), -400, 0), 5) end)
	end
	scan(interiors and interiors:FindFirstChild(pier))
	waitFor(function() return player.Character ~= nil and player.Character:GetAttribute("Dressed") == true end, 20)
	scan(player.Character)
	scan(game:GetService("StarterPlayer"):FindFirstChild("StarterCharacter"))
	scan(game:GetService("SoundService"))
	scan(game:GetService("ReplicatedStorage"):FindFirstChild("OceanAssets"))
	scan(game:GetService("ReplicatedStorage"):FindFirstChild("MainMenu"))   -- the menu's gull meshes (MainMenu.server)
	for _, g in playerGui:GetChildren() do   -- (CookPreload is the kitchen's own: CookingClient loads it after this screen)
		if g.Name ~= "CookPreload" then scan(g) end
	end
	local sky = game:GetService("Lighting"):FindFirstChildOfClass("Sky")
	if sky then add(sky, sky.SkyboxBk, sky.SkyboxDn, sky.SkyboxFt, sky.SkyboxLf, sky.SkyboxRt, sky.SkyboxUp, sky.SunTextureId, sky.MoonTextureId) end
	-- Replication is complete here. Keep the preload list in sync with the menu.
	local config = game:GetService("ReplicatedStorage"):FindFirstChild("MenuConfig")
	if not config or not config:IsA("ModuleScript") then return list end
	local ok, menu = pcall(require, config)
	if not ok then return list end
	local sounds = table.clone(menu.Sounds)
	sounds.Music = menu.Playlist[1]
	for _, s in sounds do
		local snd = Instance.new("Sound")
		snd.SoundId = s
		add(snd, s)
	end
	for _, a in menu.Animations do
		local anim = Instance.new("Animation")
		anim.AnimationId = a
		add(anim, a)
	end
	return list
end

task.spawn(function()
	if not game:IsLoaded() then game.Loaded:Wait() end
	local list = gather()
	assetTotal = #list
	if assetTotal == 0 then set("assets", 1) return end
	local t0 = os.clock()
	local last = t0      -- the last sign of life from any batch
	local next_, settled = 1, 0
	local function worker()   -- three at a time; each batch reports per asset
		while next_ <= #list and os.clock() - t0 < ASSET_CAP do
			local batch = {}
			for _ = 1, 6 do
				if next_ > #list then break end
				table.insert(batch, list[next_])
				next_ += 1
			end
			local answered = false
			task.spawn(function()   -- on its own thread: PreloadAsync has no timeout, and one lost request held the bar at 88%
				local ok = pcall(function()
					ContentProvider:PreloadAsync(batch, function(_: string, st: Enum.AssetFetchStatus)
						last = os.clock()
						if st ~= Enum.AssetFetchStatus.Success and st ~= Enum.AssetFetchStatus.None then assetFailed += 1 end
					end)
				end)
				if not ok then assetFailed += #batch end
				last = os.clock()
				answered = true
			end)
			while not answered and os.clock() - last < ASSET_STALL and os.clock() - t0 < ASSET_CAP do task.wait() end
			if answered then assetCount += #batch else warn("[Loading] no answer for a batch, going on: " .. batch[1]:GetFullName()) end
			settled += #batch
			set("assets", settled / assetTotal)
		end
	end
	local running = 3
	for _ = 1, 3 do task.spawn(function() worker(); running -= 1 end) end
	waitFor(function() return running == 0 end, ASSET_CAP + 1)
	if assetCount < assetTotal then warn(("[Loading] preload stopped at %d / %d assets; the rest stream in"):format(assetCount, assetTotal)) end
	if assetFailed > 0 then warn(("[Loading] %d assets failed to preload"):format(assetFailed)) end
	set("assets", 1)
end)

-- ------------------------------------------------------------------ the menu handoff
local function allButScene(): boolean
	for _, s in stages do
		if s.key ~= "scene" and not s.done then return false end
	end
	return true
end
task.spawn(function()
	waitFor(allButScene, math.huge)
	RF:SetAttribute("LoadingReady", true)
	if player:GetAttribute("InMenu") == true then
		if not waitFor(function() return RF:GetAttribute("MenuReady") == true end, MENU_CAP) then
			-- no menu to take over: ask the server to let go of the parked character (it walks it in through the door)
			warn("[Loading] the main menu didn't report ready; entering the game directly")
			local folder = game:GetService("ReplicatedStorage"):FindFirstChild("MainMenu")
			local play = folder and folder:FindFirstChild("Play")
			if play and play:IsA("RemoteEvent") then play:FireServer() end
		end
	end
	set("scene", 1)
end)

-- ------------------------------------------------------------------ animation
local shown = 0          -- the bar's shown fraction (glides up, never back)
local t = 0
local started = os.clock()
local outro = false

-- the depths' sound: a bubble burst every 1-3 s and a swell passing every 6-10 s, each at its own fixed pitch and level.
-- Its own loop, so it outlives the screen's fade.
local nextBubble, nextSwell = depthStart + 0.4, depthStart + 2.5
local function bubble(list: { DeepSound })
	local e = list[math.random(#list)]
	e.k = 0.6 + math.random() * 0.4
	e.s.PlaybackSpeed = 0.9 + math.random() * 0.2
	e.s.TimePosition = 0
	e.s:Play()
end
local depthConn: RBXScriptConnection
depthConn = RunService.Heartbeat:Connect(function()
	local now = os.clock()
	local amb = player:GetAttribute("Set_Ambience")   -- the "Sea & weather" volume, once the profile is in
	local mix = math.min(1, (now - depthStart) / DEPTH_IN) * (1 - math.clamp((now - depthOutAt) / DEPTH_OUT, 0, 1))
		* (if type(amb) == "number" then amb else 1)
	for _, e in depthSounds do e.s.Volume = e.vol * e.k * mix end
	if depthOutAt == math.huge then
		if now >= nextBubble then nextBubble = now + 1 + math.random() * 2; bubble(BUBBLES) end
		if now >= nextSwell then nextSwell = now + 6 + math.random() * 4; bubble(SWELLS) end
	end
	if now - depthOutAt >= DEPTH_OUT then
		depthConn:Disconnect()
		depthFolder:Destroy()
	end
end)

-- intro: the title writes in
TweenService:Create(title, TweenInfo.new(1.6, Enum.EasingStyle.Sine), { TextTransparency = 0 }):Play()

local conn: RBXScriptConnection
conn = RunService.RenderStepped:Connect(function(dt: number)
	dt = math.min(dt, 1 / 20)
	t += dt
	fit()
	-- the character's spawn copies StarterGui's orientation (Sensor) into PlayerGui: stay landscape while loading
	if playerGui.ScreenOrientation ~= Enum.ScreenOrientation.LandscapeSensor then
		playerGui.ScreenOrientation = Enum.ScreenOrientation.LandscapeSensor
	end
	local target = 0
	for _, s in stages do target += s.weight * s.frac end
	shown = math.min(target, shown + math.max((target - shown) * dt * 3.5, dt * 0.04))
	if outro then shown = 1 end

	-- the water
	for _, m in snow do
		m.y += m.v * dt
		if m.y > 1.05 then m.y, m.x = -0.05, rnd:NextNumber() end
		m.f.Position = UDim2.fromScale(m.x + math.sin(t * 0.4 + m.ph) * m.w, m.y)
	end
	for _, b in bubbles do
		b.y -= b.v * dt
		if b.y < -0.05 then b.y, b.x = rnd:NextNumber(1.05, 1.2), rnd:NextNumber() end
		b.f.Position = UDim2.fromScale(b.x + math.sin(t * 2.2 + b.ph) * b.w, b.y)
	end

	-- the descent: the lure sinks with the progress and bobs a little
	local bob = math.sin(t * 1.6) * 3
	local y = LURE_TOP + (LURE_BOTTOM - LURE_TOP) * smooth(shown) + bob
	if outro then y = lure.Position.Y.Offset end
	for _, fish in shoal do
		local wave = t * 1.35 + fish.phase
		local scatter = smooth((y - fish.y + 140) / 210)
		local x = fish.x + scatter * 155 + 18 * math.sin(wave * 0.5)
		fish.frame.Position = UDim2.fromOffset(800 + fish.side * x, fish.y + 13 * math.sin(wave) - scatter * 38)
		fish.frame.Rotation = fish.side * (5 * math.cos(wave) - 48 * scatter * (1 - scatter))
	end
	lure.Position = UDim2.fromOffset(800 + math.sin(t * 0.9) * 2, y)
	line.Size = UDim2.fromOffset(1, math.max(0, y - LINE_TOP - 6))

	-- the Heartstar brightens with the progress
	starGlow.BackgroundTransparency = 0.95 - 0.2 * shown

	-- status
	fill.Size = UDim2.fromScale(shown, 1)
	pct.Text = string.format("%d%%", math.floor(shown * 100))
	local cur: Stage? = nil
	for _, s in stages do
		if not s.done then cur = s break end
	end
	if cur then
		status.Text = cur.label
		local slow = os.clock() - cur.t0 > SLOW_AFTER
		detail.Text = if not slow then ""
			elseif cur.key == "assets" and assetTotal > 0 then string.format("Slow connection, %d of %d loaded", assetCount, assetTotal)
			else "Slow connection, still loading"
	elseif not outro then
		status.Text = "Ready"
		detail.Text = ""
	end
	problem.Visible = problemOn ~= nil
	if problemOn then problemText.Text = rejoinNote or problemOn end
end)

-- ------------------------------------------------------------------ teardown (once, and only when everything is done)
local function teardown()
	outro = true
	status.Text, detail.Text = "", ""
	-- the lure drops into the star, then the screen opens up
	TweenService:Create(lure, TweenInfo.new(0.55, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
		{ Position = UDim2.fromOffset(800, STAR_Y) }):Play()
	task.wait(0.5)
	local effects = SoundService:FindFirstChild("SFX")
	if effects and effects:IsA("SoundGroup") then arrival.SoundGroup = effects end
	if arrival.IsLoaded then arrival:Play() end
	task.wait(0.55)
	RF:SetAttribute("LoadingReveal", true)   -- the menu starts its establishing shot under the fading screen
	depthOutAt = os.clock()                  -- the depths fade out as the menu music and the surface sea come up
	backing.Visible = false
	local fade = TweenService:Create(root, TweenInfo.new(1.1, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), { GroupTransparency = 1 })
	fade:Play()
	fade.Completed:Wait()
	conn:Disconnect()
	if jellyConn then jellyConn:Disconnect() end
	gui:Destroy()
	if player:GetAttribute("InMenu") ~= true or RF:GetAttribute("MenuReady") ~= true then   -- no menu to do it
		restoreCore()
		playerGui.ScreenOrientation = StarterGui.ScreenOrientation
	end
	RF:SetAttribute("LoadingDone", true)
end

waitFor(function()
	for _, s in stages do
		if not s.done then return false end
	end
	return os.clock() - started >= MIN_SHOW
end, math.huge)
teardown()
