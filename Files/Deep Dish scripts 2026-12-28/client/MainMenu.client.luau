--!strict
-- MainMenu (2026-11-29, vault "Main Menu & Loading Screen"; the user: "a cinematic, fully 3D main menu ... the player's
-- actual character ... a beautifully detailed restaurant as the main focal point"). Runs the start of every session:
--  1. ReplicatedFirst.Loading covers the join and preloads; the server (MainMenu.server) parks your character on the
--     menu pier's deck, facing its FISH & DINE door. This script hides the game's HUD (Menu/Hud), builds the scene
--     (Menu/Rig: camera + the character's idle life) and the UI, then tells the loading screen it's ready.
--  2. The loading screen opens onto an establishing shot that glides into the side-on composition; the title
--     and Play / Settings / Credits settle in; the menu music fades up.
--  3. PLAY (once): the UI slips away, letterbox bars close in, the character steps off and walks to the door while the
--     camera rides along; at the door the server starts the same E trip the door prompt uses (the leaves swing, the
--     doorway glows, the push through the curtain), the screen fades to black, the trip moves you into the room, the
--     gameplay camera and HUD come back under the black, and the screen fades up inside the restaurant.
-- Never stuck: every wait has a timeout; a refused PLAY puts the menu back, a lost trip still fades back in.
-- 2026-12-13: the scene is the player's own pier (player attribute Pier, MainMenu.server; MenuConfig.Pier for a guest),
-- and the walk to the door holds the controls + the hotbar (MenuWalking) so WASD / jump / 1-9 can't steer it.
local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local SoundService = game:GetService("SoundService")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local RF = game:GetService("ReplicatedFirst")
local RS = game:GetService("ReplicatedStorage")

local MenuConfig = require(RS:WaitForChild("MenuConfig")) :: any
local Menu = script.Parent:WaitForChild("Menu")
local W = require(Menu:WaitForChild("Widgets")) :: any
local Hud = require(Menu:WaitForChild("Hud")) :: any   -- also hides waiting players' characters, all session
local Rig = require(Menu:WaitForChild("Rig")) :: any
local Panels = require(Menu:WaitForChild("Panels")) :: any
local Gulls = require(Menu:WaitForChild("Gulls")) :: any

local player = Players.LocalPlayer
local cam = workspace.CurrentCamera
local C = W.C
local new = W.New

local function waitFor(cond: () -> boolean, cap: number): boolean
	local t0 = os.clock()
	while not cond() do
		if os.clock() - t0 > cap then return false end
		task.wait(0.05)
	end
	return true
end
local function flat(v: Vector3): number return Vector3.new(v.X, 0, v.Z).Magnitude end
local function smooth(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

-- ------------------------------------------------------------------ a spawn on the deck (all session, menu or not)
-- the server holds the character in place (SpawnHold) until the planks have reached this client
task.spawn(function()
	local floor = (RS:WaitForChild("MainMenu") :: Instance):WaitForChild("Play") :: RemoteEvent
	local params = RaycastParams.new()
	params.RespectCanCollide = true
	local function hold(ch: Model)
		if ch:GetAttribute("SpawnHold") ~= true then return end
		local root = ch:WaitForChild("HumanoidRootPart", 10)
		params.FilterDescendantsInstances = { ch }
		while root and root:IsA("BasePart") and ch.Parent and ch:GetAttribute("SpawnHold") do
			if workspace:Raycast(root.Position, Vector3.new(0, -5, 0), params) then floor:FireServer("Floor") return end
			task.wait(0.1)
		end
	end
	local function watch(ch: Model)
		ch:GetAttributeChangedSignal("SpawnHold"):Connect(function() hold(ch) end)
		hold(ch)
	end
	player.CharacterAdded:Connect(watch)
	if player.Character then watch(player.Character) end
end)

-- ------------------------------------------------------------------ is there a menu this session?
waitFor(function() return player:GetAttribute("InMenu") ~= nil end, 60)
if player:GetAttribute("InMenu") ~= true then return end   -- Studio SkipMenu, or the menu is long over
Hud.Suppress()
-- the player's pier (set by the server before InMenu; capped so a guest, who has none, isn't held up for long)
waitFor(function() return player:GetAttribute("Pier") ~= nil end, 10)
local myPier = player:GetAttribute("Pier")
local pier: string = if type(myPier) == "string" then myPier else MenuConfig.Pier

-- 2026-12-13 (roadmap bug): between PLAY and the door trip the walk is scripted, so the controls are off and FishBag
-- ignores the hotbar (MenuWalking, a local attribute). The menu holds them until handBack even through the door trip
-- (RestaurantTrip's own Disable/Enable are harmless repeats); every other way out, and a respawn mid-walk, gives them back.
local Controls = require(RS:WaitForChild("Controls")) :: any
local function holdWalk(on: boolean)
	Controls.Hold("Menu", on)
	player:SetAttribute("MenuWalking", if on then true else nil)
end
player.CharacterAdded:Connect(function()
	if player:GetAttribute("MenuWalking") == true then holdWalk(false) end
end)

local rig: any, gui: any, fadeGui: any, music: any, blur: any = nil, nil, nil, nil, nil
local playEv: any = nil
local stopGulls: (() -> ())? = nil
-- the way out if anything below throws: the game back, and PLAY sent so the server walks the character in
local function failsafe(err: any)
	warn("[MainMenu] " .. tostring(err))
	if rig then pcall(rig.Stop) end
	if stopGulls then pcall(stopGulls) end
	cam.CameraType = Enum.CameraType.Custom
	local ch = player.Character
	local hum = ch and ch:FindFirstChildOfClass("Humanoid")
	if hum then cam.CameraSubject = hum end
	cam.FieldOfView = MenuConfig.GameFov
	holdWalk(false)
	Hud.HideOthers(false)
	Hud.Restore()
	for _, o in { music, blur, gui, fadeGui } do pcall(function() o:Destroy() end) end
	RF:SetAttribute("MenuReady", true)
	local folder = RS:FindFirstChild("MainMenu")
	local ev = playEv or (folder and folder:FindFirstChild("Play"))
	if player:GetAttribute("InMenu") == true and ev then ev:FireServer() end
end

local function run()
	waitFor(function() return RF:GetAttribute("LoadingReady") == true end, 120)
	local door: BasePart? = nil
	waitFor(function() door = MenuConfig.Door(pier); return door ~= nil end, 20)
	playEv = (RS:WaitForChild("MainMenu", 20) :: Instance):WaitForChild("Play", 10)
	if not door then   -- no pier to stand at: straight into the game (the server's trip falls back on its own)
		warn("[MainMenu] menu pier " .. pier .. " not found; entering directly")
		Hud.Restore()
		RF:SetAttribute("MenuReady", true)
		playEv:FireServer()
		return
	end
	local theDoor = door :: BasePart
	local function rootOf(): BasePart?
		local ch = player.Character
		local r = ch and ch:FindFirstChild("HumanoidRootPart")
		return if r and r:IsA("BasePart") then r else nil
	end
	waitFor(function()
		local ch = player.Character
		return ch ~= nil and ch:GetAttribute("MenuParked") == true and rootOf() ~= nil
	end, 15)
	if player:GetAttribute("InMenu") ~= true then   -- too late: the loading screen already sent us in (it gave up on us)
		Hud.Restore()
		return
	end

	-- ------------------------------------------------------------------ the UI
	gui = new("ScreenGui", nil, { Name = "MainMenu", IgnoreGuiInset = true, ResetOnSpawn = false, DisplayOrder = 900,
		ScreenInsets = Enum.ScreenInsets.None, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
	fadeGui = new("ScreenGui", nil, { Name = "MenuFade", IgnoreGuiInset = true, ResetOnSpawn = false, DisplayOrder = 1500,
		ScreenInsets = Enum.ScreenInsets.None })
	local black = new("Frame", fadeGui, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 1 })
	local screen = W.Screen(gui)   -- everything below lays out on the screen (or Studio's DevScreen stand-in)

	-- a shade behind the menu column, so its text reads over a bright sky
	local shade = new("Frame", screen, { Size = UDim2.fromScale(0.55, 1), BackgroundColor3 = C.ink })
	new("UIGradient", shade, { Transparency = NumberSequence.new(0.4, 1) })
	-- letterbox bars, for the walk-in
	local barTop = new("Frame", screen, { Size = UDim2.fromScale(1, 0), BackgroundColor3 = Color3.new(0, 0, 0), ZIndex = 30 })
	local barBottom = new("Frame", screen, { AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1), Size = UDim2.fromScale(1, 0),
		BackgroundColor3 = Color3.new(0, 0, 0), ZIndex = 30 })

	local COL_POS = UDim2.new(0.065, 0, 0.53, 0)
	local column = new("CanvasGroup", screen, { Name = "Column", AnchorPoint = Vector2.new(0, 0.5), Position = COL_POS, Size = UDim2.fromOffset(480, 410),
		BackgroundTransparency = 1, GroupTransparency = 1 })
	local colScale = new("UIScale", column)

	local items: { { any } } = {}   -- entrance order: the object and its resting position
	local title = W.Label(column, "DEEP DISH", 94, C.cream, W.Logo, { Position = UDim2.fromOffset(0, 62), Size = UDim2.fromOffset(480, 100) })
	new("UIStroke", title, { Color = C.ink, Transparency = 0.6 })
	local playBtn = W.PlayButton(column, "Play")
	playBtn.Position = UDim2.fromOffset(4, 200)
	local settingsBtn = W.TextButton(column, "Settings", "Settings")
	settingsBtn.Position = UDim2.fromOffset(4, 290)
	local creditsBtn = W.TextButton(column, "Credits", "Credits")
	creditsBtn.Position = UDim2.fromOffset(4, 350)
	creditsBtn.Size = UDim2.fromOffset(150, 60)
	local replay = W.TextButton(column, "Replay arrival", "Replay")
	replay.Position, replay.Size = UDim2.fromOffset(162, 350), UDim2.fromOffset(230, 60)
	local function refreshPlay()
		local step = player:GetAttribute("StoryStep")
		replay.Visible = player:GetAttribute("MenuProfileReady") == true and step ~= "Intro"
		playBtn.Text = if step and step ~= "Intro" and step ~= "Done" and player:GetAttribute("Set_FirstShift") then "Resume" else "Play"
	end
	refreshPlay()
	for _, o in { title, playBtn, settingsBtn, creditsBtn, replay } do table.insert(items, { o, o.Position }) end

	local wConns = {}
	for _, key in {"MenuProfileReady", "StoryStep", "Set_FirstShift"} do
		table.insert(wConns, player:GetAttributeChangedSignal(key):Connect(refreshPlay))
	end
	gui.Destroying:Connect(function()
		for _, c in wConns do c:Disconnect() end
	end)
	-- desktop: scaled by the window height, at most 42 % of its width. Compact (phones): bigger than the height alone
	-- would give, so the small lines stay readable and the buttons stay a fingertip tall
	local function fit()
		local sz = W.ScreenSize()
		local compact = sz.Y < W.COMPACT_H
		colScale.Scale = if compact then math.clamp(sz.Y / 560, 0.55, 0.75)
			else math.clamp(math.min(sz.Y / 900, sz.X * 0.42 / 480), 0.55, 1.05)
		COL_POS = UDim2.new(if compact then 0.08 else 0.065, 0, 0.53, 0)   -- phones: clear of a notch in landscape
		if column.GroupTransparency > 0.99 or column.Position.X.Scale ~= COL_POS.X.Scale then column.Position = COL_POS end
	end
	W.OnScreen(fit)
	local buttons = { playBtn, settingsBtn, creditsBtn, replay }
	for _, b in buttons do b.Active = false end

	local settingsPanel = Panels.Settings(screen)
	local creditsPanel = Panels.Credits(screen)

	gui.Parent = player:WaitForChild("PlayerGui")
	fadeGui.Parent = player.PlayerGui

	-- ------------------------------------------------------------------ the scene
	Hud.HideOthers(true)
	rig = Rig.Camera(theDoor, function(): number?   -- the column's right edge, as a share of the window
		return (column.AbsolutePosition.X + column.AbsoluteSize.X) / cam.ViewportSize.X
	end)
	local body: any = nil
	local function bindBody()
		local ch = player.Character
		if ch then body = Rig.Body(ch, theDoor) end
	end
	bindBody()
	local charConn = player.CharacterAdded:Connect(function(ch)   -- a respawn under the menu (the Reset button is off)
		if body then body.Stop(0) end
		waitFor(function() return ch:GetAttribute("MenuParked") == true end, 10)
		bindBody()
	end)
	-- the gulls on the rail behind the character (decor: a failure here never stops the menu)
	local okG, sg = pcall(Gulls.Start, theDoor)
	if okG then stopGulls = sg else warn("[MainMenu] gulls: " .. tostring(sg)) end

	blur = new("BlurEffect", Lighting, { Name = "MainMenuBlur", Size = 0 })
	local playlist = MenuConfig.Playlist
	local track = 1
	music = new("Sound", SoundService, { Name = "MainMenuMusic", SoundId = playlist[track], Volume = 0 })
	music.Ended:Connect(function()
		if track == #playlist then
			MenuConfig.ShuffleMusic(playlist[track])
			track = 1
		else
			track += 1
		end
		music.SoundId = playlist[track]
		music:Play()
	end)
	local mg = SoundService:FindFirstChild("Music")
	if mg and mg:IsA("SoundGroup") then music.SoundGroup = mg end

	RF:SetAttribute("MenuReady", true)
	waitFor(function() return RF:GetAttribute("LoadingReveal") == true end, 30)

	-- ------------------------------------------------------------------ reveal
	rig.Reveal()
	music:Play()
	task.spawn(function()
		local pending = {}
		for i = 2, #playlist do
			local sound = Instance.new("Sound")
			sound.SoundId = playlist[i]
			table.insert(pending, sound)
		end
		pcall(function() game:GetService("ContentProvider"):PreloadAsync(pending) end)
		for _, sound in pending do sound:Destroy() end
	end)
	W.Tween(music, 3, { Volume = MenuConfig.MusicVolume }, Enum.EasingStyle.Sine)
	local ready = false
	task.delay(1.5, function()
		W.Tween(column, 1.1, { GroupTransparency = 0 }, Enum.EasingStyle.Sine)
		for i, it in items do
			local o, p = it[1], it[2]
			o.Position = p - UDim2.fromOffset(30, 0)
			task.delay((i - 1) * 0.08, function() W.Tween(o, 0.9, { Position = p }, Enum.EasingStyle.Quart) end)
		end
		task.wait(0.7)
		ready = true
		for _, b in buttons do b.Active = true end
		if UIS.GamepadEnabled then GuiService.SelectedObject = playBtn end
	end)

	-- ------------------------------------------------------------------ panels
	local openPanel: any = nil
	local function showPanel(p: any?)
		if openPanel and openPanel ~= p then openPanel.Close() end
		openPanel = p
		if p then p.Open() end
		local on = p ~= nil
		rig.SetPanel(on)
		W.Tween(blur, 0.45, { Size = on and 10 or 0 }, Enum.EasingStyle.Sine)
		W.Tween(column, 0.35, { GroupTransparency = on and 0.6 or 0 }, Enum.EasingStyle.Sine)
		for _, b in buttons do b.Active = not on end
		if UIS.GamepadEnabled then GuiService.SelectedObject = if p then p.Default else playBtn end
	end
	for _, p in { settingsPanel, creditsPanel } do
		p.Changed.Event:Connect(function(open: boolean)
			if not open and openPanel == p then showPanel(nil) end
		end)
	end
	settingsBtn.Activated:Connect(function()
		if not ready or openPanel then return end
		W.Click()
		showPanel(settingsPanel)
	end)
	creditsBtn.Activated:Connect(function()
		if not ready or openPanel then return end
		W.Click()
		showPanel(creditsPanel)
	end)
	UIS.InputBegan:Connect(function(input: InputObject)
		if openPanel and (input.KeyCode == Enum.KeyCode.ButtonB or input.KeyCode == Enum.KeyCode.Backspace) then
			openPanel.Close()
		end
	end)

	-- ------------------------------------------------------------------ PLAY
	local playing = false

	local function uiBack()   -- PLAY didn't go through: the menu as it was
		W.Tween(column, 0.6, { GroupTransparency = 0, Position = COL_POS }, Enum.EasingStyle.Quart)
		W.Tween(barTop, 0.6, { Size = UDim2.fromScale(1, 0) })
		W.Tween(barBottom, 0.6, { Size = UDim2.fromScale(1, 0) })
		W.Tween(shade, 0.6, { BackgroundTransparency = 0 })
		W.Tween(music, 1.5, { Volume = MenuConfig.MusicVolume })
		for _, b in buttons do b.Active = true end
		playing = false
		holdWalk(false)
	end

	-- the gameplay camera, HUD and sound, put back under the black
	local function handBack(hum: Humanoid?, root: BasePart?)
		rig.Stop()
		if stopGulls then stopGulls() end
		if body then body.Stop(0) end
		charConn:Disconnect()
		cam.CameraType = Enum.CameraType.Custom
		if hum then cam.CameraSubject = hum end
		if root then
			local look = root.CFrame.LookVector
			local head = root.Position + Vector3.new(0, 1.5, 0)
			cam.CFrame = CFrame.lookAt(head - look * 10 + Vector3.new(0, 3, 0), head + look * 4)
		end
		cam.FieldOfView = MenuConfig.GameFov
		Hud.HideOthers(false)
		Hud.Restore()
		music:Destroy()
		blur:Destroy()
		gui:Destroy()
	end

	local playN = 0
	local function play(rewatch: boolean)
		if playing or not ready or openPanel then return end
		playing = true
		for _, b in buttons do b.Active = false end
		if not waitFor(function() return player:GetAttribute("MenuProfileReady") == true end, 12) then
			uiBack()
			return
		end
		local step = player:GetAttribute("StoryStep")
		local film = rewatch or step == "Intro"
		local deck = step == "Intro"   -- only the very first arrival stays on the pier: Pip meets you there
		GuiService.SelectedObject = nil
		W.Tween(column, 0.7, { GroupTransparency = 1, Position = COL_POS - UDim2.fromOffset(40, 0) }, Enum.EasingStyle.Quart, Enum.EasingDirection.In)
		W.Tween(shade, 1.2, { BackgroundTransparency = 1 }, Enum.EasingStyle.Sine)
		W.Tween(barTop, 1.0, { Size = UDim2.fromScale(1, 0.085) }, Enum.EasingStyle.Quart)
		W.Tween(barBottom, 1.0, { Size = UDim2.fromScale(1, 0.085) }, Enum.EasingStyle.Quart)
		W.Tween(music, 3.2, { Volume = 0 }, Enum.EasingStyle.Sine)
		if body then body.Anticipate() end
		holdWalk(true)
		playN += 1
		local myN = playN
		if film then
			if stopGulls then stopGulls() stopGulls = nil end
			rig.Stop()
			if body then body.Stop(0) end
			local ok, err = xpcall(function()
				local arrival = require(Menu.Arrival)
				local pip = require(script.Parent.HarborGuide)
				task.delay(0.9, function()
					if playing and player:GetAttribute("InMenu") then playEv:FireServer("Stage") end
				end)
				arrival.Play(theDoor, gui, pip)
			end, debug.traceback)
			if not ok then warn("[Arrival]", err) end
			if not deck then   -- a replayed arrival: cut to black, then the walk to the door like any PLAY
				black.BackgroundTransparency = 0
				require(script.Parent.HarborGuide).Stop()
				rig = Rig.Camera(theDoor)
			end
		end
		task.delay(15, function()   -- hard failsafe: never left frozen, whatever went wrong below
			if playN == myN and player:GetAttribute("MenuWalking") == true then holdWalk(false) end
		end)
		local action = if deck then "Land" else nil
		playEv:FireServer(action)

		-- the server lets go of the character (once per session; a second ask is harmless)
		local function released(): boolean
			local r = rootOf()
			return player:GetAttribute("InMenu") == false and r ~= nil and not r.Anchored
		end
		if not waitFor(released, 4) then
			playEv:FireServer(action)
			if not waitFor(released, 6) then
				warn("[MainMenu] the server didn't release the character; menu back")
				uiBack()
				return
			end
		end
		local ch = player.Character
		local hum = ch and ch:FindFirstChildOfClass("Humanoid")
		local root = rootOf()
		if deck or not (ch and hum and root) then
			handBack(hum, root)
			holdWalk(false)
			if step == "Intro" then player:SetAttribute("ArrivalGreeting", true) end
			fadeGui:Destroy()
			return
		end
		Hud.HideOthers(false)   -- the real harbour from here: anyone in the way is seen
		if body then body.Stop(0.45) end
		if film then
			local c = MenuConfig.Camera
			cam.CFrame = CFrame.lookAt(MenuConfig.Point(theDoor, c.Out, c.Side, c.Up), MenuConfig.Point(theDoor, c.LookOut, c.LookSide, c.LookUp))
			W.Tween(black, 0.6, { BackgroundTransparency = 1 }, Enum.EasingStyle.Sine)
		end
		rig.Follow(root)
		local oldSpeed = hum.WalkSpeed
		local speed = MenuConfig.WalkStart
		hum.WalkSpeed = speed
		local walkLayer = Rig.Walk(ch, theDoor)   -- the walk's own life on top of Animate's walk (fades out as the trip starts)
		task.wait(0.3)   -- the anticipation lands before the first step

		-- the walk (MenuConfig.Path): round the porch post, lined up between the posts, into the doorway. It steers at a
		-- point 1.0 stud ahead on the curve (1.6 cut the corner 0.5 inside, into the post); the server starts the door trip as it passes the posts, and from then on the
		-- trip's own MoveTo (TripWalk, the same doorway point) takes the last steps while this keeps slowing it into the push
		local pts, acc = MenuConfig.Path3(theDoor)
		local fin, total = pts[#pts], acc[#acc]
		local A = MenuConfig.Approach
		local t0, walking = os.clock(), true
		task.spawn(function()
			local i = 1
			while walking and os.clock() - t0 < MenuConfig.EnterTimeout + 4 do
				local r = rootOf()
				if not r or player.Character ~= ch or flat(r.Position - fin) > 20 then break end   -- moved into the room, or gone
				local tripT = ch:GetAttribute("TripT")
				local p = r.Position * Vector3.new(1, 0, 1)
				while i < #pts and (pts[i + 1] - p).Magnitude <= (pts[i] - p).Magnitude do i += 1 end
				local left = if tripT ~= nil then flat(p - fin) else total - acc[i]
				speed = math.min(MenuConfig.WalkStart + (MenuConfig.WalkSpeed - MenuConfig.WalkStart) * smooth((os.clock() - t0) / 0.6),
					A.Base + left * A.PerStud)
				hum.WalkSpeed = speed
				if tripT == nil then
					local j = i
					while j < #pts and acc[j] - acc[i] < 1.0 do j += 1 end
					hum:MoveTo(Vector3.new(pts[j].X, r.Position.Y, pts[j].Z))
				end
				RunService.Heartbeat:Wait()
			end
		end)
		waitFor(function() return ch:GetAttribute("TripT") ~= nil end, MenuConfig.EnterTimeout + 2)

		-- the door trip (RestaurantTrip animates the push, DoorSwing throws the doors open): the black starts as the leaves
		-- fly (the latch gives at 0.40 s, the hands land ~0.45 s, the stops are hit ~0.70-0.77 s) and is full before the move
		local tt = ch:GetAttribute("TripT")
		local start = root.Position
		if typeof(tt) == "number" then
			rig.LockFov()
			local cover = ch:GetAttribute("TripCover")
			cover = if type(cover) == "number" then cover else 1.15
			local since = workspace:GetServerTimeNow() - tt
			-- 2026-12-13: keep holding even if RestaurantTrip adopts the trip (it may miss a TripT that lands near `cover`,
			-- and then nobody would Enable); handBack gives them back, Enable/Disable aren't counted. A stale TripT: now
			task.delay(math.max(0, 0.46 - since), function() W.Sound("Bell", 0.55) end)   -- as the latch gives
			local begin = math.max(0, 0.62 - since)
			local dur = math.max(0.2, cover - 0.06 - since - begin)
			task.delay(begin, function()
				W.Tween(black, dur, { BackgroundTransparency = 0 }, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
			end)
		else
			warn("[MainMenu] no door trip started; fading in where we are")
			W.Tween(black, 0.6, { BackgroundTransparency = 0 }, Enum.EasingStyle.Sine)
		end
		local arrived = waitFor(function()
			local r = rootOf()
			return player:GetAttribute("Interior") == pier or (r ~= nil and (r.Position - start).Magnitude > 40)
		end, if typeof(tt) == "number" then 6 else 0.7)
		if not arrived and typeof(tt) == "number" then warn("[MainMenu] the trip didn't arrive in time") end
		waitFor(function() return black.BackgroundTransparency < 0.01 end, 1.5)
		black.BackgroundTransparency = 0
		walking = false
		walkLayer.Stop(0)
		-- the game's walk speed back under the black (the room was open ~1 s before a later restore: a visible crawl).
		-- WalkSpeed is float32: an exact == with the Luau number never matched (stuck at ~3 after the menu)
		if math.abs(hum.WalkSpeed - speed) < 0.01 then hum.WalkSpeed = oldSpeed end

		handBack(hum, rootOf())
		-- the room under the feet before the screen opens (it streamed in with the trip)
		local params = RaycastParams.new()
		params.FilterDescendantsInstances = { ch }
		waitFor(function()
			local r = rootOf()
			return r ~= nil and workspace:Raycast(r.Position, Vector3.new(0, -8, 0), params) ~= nil
		end, 3)
		task.wait(0.35)
		W.Tween(black, 0.95, { BackgroundTransparency = 1 }, Enum.EasingStyle.Sine)
		task.delay(0.8, holdWalk, false)   -- yours once the room is on screen, not before
		task.delay(1.8, function()
			fadeGui:Destroy()
		end)
	end
	local function begin(rewatch: boolean)
		local ok, err = xpcall(play, debug.traceback, rewatch)
		if not ok then failsafe(err) end
	end
	playBtn.Activated:Connect(function() begin(false) end)
	replay.Activated:Connect(function()
		if ready and not openPanel then W.Click() end
		begin(true)
	end)
end   -- run

local ok, err = xpcall(run, debug.traceback)
if not ok then failsafe(err) end
