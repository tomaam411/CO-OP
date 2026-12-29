--!strict
-- LeviathanCatchCine (client): the 30 s v1 Leviathan catch cinematic (Blender: leviathan_catch_gen_v1_30s.py.bak, baked
-- by leviathan_catch_v1_bake.py into shared/LeviathanCatchCine). 2026-11-24, user: "can we use the 30s long animation";
-- it plays after the landing, for the catcher only.
--   The server sends FishingAction "EventCinematic", species when an Event fish is landed (FishingServer announceEvent).
--   Everything here is local and anchored: a Sail Skiff preview clone, a clone of the catcher (motors removed, parts
--   placed per frame), their rod, the Leviathan rig scaled 1.7, the line as two beams. The real character, rod and boat
--   are hidden locally (LocalTransparencyModifier) and nothing real is moved (no root writes on boats).
--   The stage sits where the catcher's boat (or the catcher) is, turned to its heading, riding the sea's height there.
--   Studio test: workspace attribute LevCineSeek = seconds freezes the film there (stills, self-checks).
local RunService = game:GetService("RunService")
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local Lighting = game:GetService("Lighting")
local StarterGui = game:GetService("StarterGui")
local UIS = game:GetService("UserInputService")
local Ocean = require(RS:WaitForChild("OceanCore")) :: any
local F = require(RS:WaitForChild("FishingConfig")) :: any
local RigClips = require(RS:WaitForChild("FishRigClips")) :: any
local Cine = require(RS:WaitForChild("LeviathanCatchCine")) :: any
local BoatFX = require(RS:WaitForChild("Boats"):WaitForChild("BoatFX")) :: any
local player = Players.LocalPlayer
local cam = workspace.CurrentCamera
local remote = RS:WaitForChild(F.Remote) :: RemoteEvent

local SPECIES = "AbyssalLeviathan"
local FLOAT = 0.55        -- the game's skiff Root rests 0.45 above the water, v1's 0.1 below it: lift the stage
local MAST_IN_ROOT = CFrame.new(0, 5.84, -5.8, 0, 0, -1, 0, 1, 0, 1, 0, 0)   -- the template's Mast in its Root's frame
local R6 = { "Torso", "Head", "Right Arm", "Left Arm", "Right Leg", "Left Leg" }   -- the bake's order
-- black (user, 2026-11-25: "make the black transitions more smooth"): every edge is an eased fade, never a cut
local CATCH_FADE = 0.35                         -- s: the game fades to black at the catch
local FADE_IN, TAIL, FADE_OUT = 0.9, 0.5, 1.1   -- s: out of black at the start, black after the end, back to the game
local BLACK_IN, BLACK_OUT = 0.45, 0.6           -- s: into / out of the film's two blackouts (S2, S7)
local LINE_PX = 1.5                             -- the fishing line's width on screen, in pixels
local function smooth(u: number): number
	u = math.clamp(u, 0, 1)
	return u * u * (3 - 2 * u)
end

type Piece = { part: BasePart, bone: number, rest: CFrame }

-- ================================================================ sampling (frame x is 0-based: Blender frame x + 1)
local function cfOf(arr: { number }, b: number): CFrame
	local p = Vector3.new(arr[b + 1], arr[b + 2], arr[b + 3])
	local v = Vector3.new(arr[b + 4], arr[b + 5], arr[b + 6])
	local m = v.Magnitude
	return if m > 1e-6 then CFrame.fromAxisAngle(v / m, m) + p else CFrame.new(p)
end
local function cfAt(arr: { number }, stride: number, off: number, n: number, x: number): CFrame
	x = math.clamp(x, 0, n - 1)
	local i0 = math.floor(x)
	local i1 = math.min(i0 + 1, n - 1)
	local c0 = cfOf(arr, i0 * stride + off)
	local a = x - i0
	if i1 == i0 or a < 1e-4 then return c0 end
	return c0:Lerp(cfOf(arr, i1 * stride + off), a)   -- slerp: a rotation vector near pi never flips mid-step
end
local function numAt(arr: { number }, stride: number, off: number, n: number, x: number): number
	x = math.clamp(x, 0, n - 1)
	local i0 = math.floor(x)
	local i1 = math.min(i0 + 1, n - 1)
	local a0, a1 = arr[i0 * stride + off + 1], arr[i1 * stride + off + 1]
	return a0 + (a1 - a0) * (x - i0)
end
local function vecAt(arr: { number }, stride: number, off: number, n: number, x: number): Vector3
	return Vector3.new(numAt(arr, stride, off, n, x), numAt(arr, stride, off + 1, n, x), numAt(arr, stride, off + 2, n, x))
end

-- ================================================================ the stage's actors (built per play, all local)
local function quiet(model: Instance)
	for _, d in model:GetDescendants() do
		if d:IsA("Script") or d:IsA("LocalScript") or d:IsA("Sound") then
			d:Destroy()
		elseif d:IsA("BasePart") then
			d.CanCollide, d.CanQuery, d.CanTouch = false, false, false
		end
	end
end

local function rodSource(char: Model): Tool?
	for _, where in { char, player:FindFirstChildOfClass("Backpack") } do
		if where then
			for _, t in where:GetChildren() do
				if t:IsA("Tool") and t:GetAttribute("RodId") == "Leviathan" then return t end
			end
		end
	end
	for _, where in { char, player:FindFirstChildOfClass("Backpack") } do   -- any rod will do
		if where then
			for _, t in where:GetChildren() do
				if t:IsA("Tool") and t:GetAttribute("RodId") then return t end
			end
		end
	end
	return nil
end

-- the rod's pieces at rest in the Handle's frame (walked down its Motor6Ds), then anchored: each follows its bone
local function buildRod(src: Tool, parent: Instance): { Piece }
	local rod = src:Clone()
	quiet(rod)
	local handle = rod:FindFirstChild("Handle")
	if not (handle and handle:IsA("BasePart")) then rod:Destroy() return {} end
	local rest: { [BasePart]: CFrame } = { [handle] = CFrame.identity }
	local joints = {}
	for _, d in rod:GetDescendants() do
		if d:IsA("Motor6D") then table.insert(joints, d) end
	end
	for _ = 1, #joints do   -- parents before children, whatever the order
		for _, j in joints do
			local p0, p1 = j.Part0, j.Part1
			if p0 and p1 and rest[p0] and not rest[p1] then rest[p1] = rest[p0] * j.C0 * j.C1:Inverse() end
		end
	end
	local out: { Piece } = {}
	for part, cf in rest do
		local bone = if part.Name == "Tip" then 2 elseif part.Name == "Mid" then 1 else 0
		part.Anchored = true
		table.insert(out, { part = part, bone = bone, rest = cf })
	end
	for _, j in joints do j:Destroy() end
	local m = Instance.new("Model")
	m.Name = "Rod"
	for _, c in rod:GetChildren() do c.Parent = m end
	rod:Destroy()
	m.Parent = parent
	return out
end

-- ================================================================ state
local playing = false
local data: any = nil
local folder: Folder? = nil
local hidden: { BasePart } = {}
local savedFov = 70
local conns: { RBXScriptConnection } = {}

local gui = Instance.new("ScreenGui")
gui.Name = "LeviathanCatchCine"
gui.IgnoreGuiInset = true
gui.ResetOnSpawn = false
gui.DisplayOrder = 1000
gui.Enabled = false
local black = Instance.new("Frame")
black.Size = UDim2.fromScale(1, 1)
black.BackgroundColor3 = Color3.new(0, 0, 0)
black.BorderSizePixel = 0
black.Parent = gui
gui.Parent = player:WaitForChild("PlayerGui")

-- ================================================================ sound (ElevenLabs, 2026-11-25; files in
-- assets/audio/leviathan_cine, uploaded to the group). 0 = not made yet: that cue stays silent.
-- The sounds live under the cutscene's own ScreenGui, so they play flat (2D) and the hush leaves them alone.
local AUDIO = {
	Music = 122339799061268, Ocean = 73404460244492, Reel = 77463190091673, Splash = 124067651181301,
	Rumble = 85300053924176, Groan = 96747298785875, Eruption = 104587279526688,
	Roar = 107267564133206, Snap = 130723734951982, Thunder = 86918568262727, Boom = 72242830370705,
}
-- { film frame (v1 Blender, 30 fps), sound, volume, playback speed } on the v1 beats: the four yanks (52 151 229 277),
-- their lightning, into the first blackout, the groans under the suspense, the burst (649), the thrash, the strike,
-- the slowed roar of the slow motion and the last blackout
local CUES = {
	{ 52, "Reel", 0.6 }, { 55, "Splash", 0.5 }, { 54, "Thunder", 0.3 },
	{ 151, "Reel", 0.75 }, { 154, "Splash", 0.6 }, { 153, "Thunder", 0.35 },
	{ 229, "Reel", 0.7 }, { 232, "Splash", 0.55 }, { 231, "Thunder", 0.35 },
	{ 277, "Reel", 0.9 }, { 280, "Splash", 0.8 }, { 279, "Thunder", 0.4 },
	{ 296, "Rumble", 0.9 },
	{ 400, "Groan", 0.7 }, { 471, "Thunder", 0.6 }, { 545, "Groan", 0.85, 0.9 },
	{ 646, "Eruption", 1 }, { 648, "Thunder", 0.8 }, { 661, "Roar", 0.9 },
	{ 697, "Snap", 1 }, { 740, "Roar", 0.85, 0.55 },
	{ 856, "Boom", 1 },
}
local MUSIC_VOL, OCEAN_VOL = 0.6, 0.35
local sounds: { [string]: Sound } = {}
for name, id in AUDIO do
	if id ~= 0 then
		local s = Instance.new("Sound")
		s.Name = "Cine_" .. name
		s.SoundId = "rbxassetid://" .. id
		s.Looped = name == "Ocean"
		s.Parent = gui
		sounds[name] = s
	end
end
local function cue(name: string, vol: number, speed: number?)
	local src = sounds[name]
	if not src then return end
	local s = src:Clone()   -- a clone per cue: the same sound can overlap itself (two yanks, two roars)
	s.Volume, s.PlaybackSpeed = vol, speed or 1
	s.Parent = gui
	s:Play()
	s.Ended:Once(function() s:Destroy() end)
end
local function stopSounds()
	for _, s in gui:GetChildren() do
		if s:IsA("Sound") then
			if sounds[s.Name:sub(6)] == s then s:Stop() else s:Destroy() end
		end
	end
end

-- ================================================================ hush: from the catch to the end, no GUI and no game
-- sound (user, 2026-11-24): every ScreenGui / BillboardGui off and every Sound / SoundGroup at 0, including the ones
-- that appear meanwhile (the catch card, the banner, the jingle). A script turning one on (or changing its volume)
-- while held only changes what it gets back afterwards. Clicks and keys are sunk so nothing casts or rings.
-- shortcut: a script switching a GUI off while held goes unseen, so it comes back on; fine for 30 s, upgrade if one sticks
local held: { [Instance]: any } = {}   -- GUI -> wanted Enabled, Sound / SoundGroup -> wanted Volume
local holdConns: { RBXScriptConnection } = {}
local coreWas: { [Enum.CoreGuiType]: boolean } = {}   -- FishBag keeps Roblox's Backpack off: never a blanket "All on"
local mouseWas = true
local hushed = false
local SINK = "LeviathanCatchCineSink"

local function holdOne(d: Instance)
	if held[d] ~= nil or d == gui then return end   -- the cutscene's own black screen stays
	if d:IsA("ScreenGui") or d:IsA("BillboardGui") then
		local lc = d :: LayerCollector
		held[lc] = lc.Enabled
		lc.Enabled = false
		table.insert(holdConns, lc:GetPropertyChangedSignal("Enabled"):Connect(function()
			if lc.Enabled then held[lc] = true; lc.Enabled = false end
		end))
	elseif (d:IsA("Sound") or d:IsA("SoundGroup")) and not d:IsDescendantOf(gui) then   -- its own score / SFX play
		local s = d :: any
		held[d] = s.Volume
		s.Volume = 0
		table.insert(holdConns, d:GetPropertyChangedSignal("Volume"):Connect(function()
			if s.Volume ~= 0 then held[d] = s.Volume; s.Volume = 0 end
		end))
	end
end

local function hush(on: boolean)
	if on == hushed then return end
	hushed = on
	local roots = { player:FindFirstChild("PlayerGui"), workspace, game:GetService("SoundService") }
	if on then
		for _, t in Enum.CoreGuiType:GetEnumItems() do
			if t ~= Enum.CoreGuiType.All then coreWas[t] = StarterGui:GetCoreGuiEnabled(t) end
		end
		pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.All, false) end)
		pcall(function() StarterGui:SetCore("TopbarEnabled", false) end)   -- Roblox's menu / mic buttons (as AdminPanel's hide-all)
		mouseWas, UIS.MouseIconEnabled = UIS.MouseIconEnabled, false
		for _, r in roots do
			if r then
				for _, d in r:GetDescendants() do holdOne(d) end
				table.insert(holdConns, r.DescendantAdded:Connect(holdOne))
			end
		end
		game:GetService("ContextActionService"):BindActionAtPriority(SINK, function() return Enum.ContextActionResult.Sink end,
			false, Enum.ContextActionPriority.High.Value + 100, Enum.UserInputType.MouseButton1, Enum.UserInputType.MouseButton2,
			Enum.UserInputType.Touch, Enum.UserInputType.Keyboard, Enum.UserInputType.Gamepad1)
	else
		game:GetService("ContextActionService"):UnbindAction(SINK)
		for _, c in holdConns do c:Disconnect() end
		table.clear(holdConns)
		for d, v in held do
			if d.Parent then
				if d:IsA("LayerCollector") then d.Enabled = v else (d :: any).Volume = v end
			end
		end
		table.clear(held)
		for t, was in coreWas do pcall(function() StarterGui:SetCoreGuiEnabled(t, was) end) end
		table.clear(coreWas)
		UIS.MouseIconEnabled = mouseWas
		pcall(function() StarterGui:SetCore("TopbarEnabled", true) end)
	end
	(require(game:GetService("ReplicatedStorage"):WaitForChild("Controls")) :: any).Hold("Cine", on)
end

local switched: { Instance } = {}   -- beams / emitters / lights turned off (all were on)
local function hide(model: Instance?)
	if not model then return end
	local list = model:GetDescendants()
	table.insert(list, model)
	for _, d in list do
		if d:IsA("BasePart") then
			d.LocalTransparencyModifier = 1
			table.insert(hidden, d)
		elseif (d:IsA("Beam") or d:IsA("ParticleEmitter") or d:IsA("Trail") or d:IsA("Light")) and (d :: any).Enabled then
			(d :: any).Enabled = false
			table.insert(switched, d)
		end
	end
end

local function stop()
	if not playing then return end
	playing = false
	RunService:UnbindFromRenderStep("LeviathanCatchCine")
	for _, c in conns do c:Disconnect() end
	table.clear(conns)
	if folder then folder:Destroy(); folder = nil end
	stopSounds()
	local cc = Lighting:FindFirstChild("LeviathanCineFlash")
	if cc then cc:Destroy() end
	for _, p in hidden do if p.Parent then p.LocalTransparencyModifier = 0 end end
	table.clear(hidden)
	for _, d in switched do if d.Parent then (d :: any).Enabled = true end end
	table.clear(switched)
	cam.CameraType = Enum.CameraType.Custom
	cam.FieldOfView = savedFov
	local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	if hum then cam.CameraSubject = hum end
	hush(false)
	-- back to the game out of black
	black.BackgroundTransparency = 0
	local t0 = os.clock()
	local fade: RBXScriptConnection
	fade = RunService.RenderStepped:Connect(function()
		local u = (os.clock() - t0) / FADE_OUT
		black.BackgroundTransparency = smooth(u)
		if u >= 1 then gui.Enabled = false; fade:Disconnect() end
	end)
end

local function play()
	if playing then return end
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	-- lihfolk-ignore: findfirstchild-chain (optional, checked on the next line)
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not (char and hum and root and hum.Health > 0) then return end
	data = data or Cine.Load()
	local meta, ch = data.Meta, data.Ch
	local N, AF = meta.Frames, meta.AnglerFrames

	-- where: the catcher's boat (its Root's heading), else the catcher
	local boat: Model? = nil
	local seat = hum.SeatPart
	local boats = workspace:FindFirstChild("Boats")
	if seat and boats and seat:IsDescendantOf(boats) then
		local m = seat:FindFirstAncestorOfClass("Model")
		while m and m.Parent ~= boats do m = m:FindFirstAncestorOfClass("Model") end
		boat = m
	end
	local ref = (boat and boat.PrimaryPart) or root
	local look = ref.CFrame.LookVector * Vector3.new(1, 0, 1)
	if look.Magnitude < 0.1 then look = Vector3.new(0, 0, -1) end
	local sx, sz = ref.Position.X, ref.Position.Z
	local yaw = CFrame.lookAt(Vector3.zero, look.Unit)

	local f = Instance.new("Folder")
	f.Name = "LeviathanCatchCine"
	folder = f
	-- the skiff
	local skiff = (RS:WaitForChild("Boats"):WaitForChild("Previews"):WaitForChild("SailSkiff") :: Model):Clone()
	quiet(skiff)
	local sail = skiff:FindFirstChild("Sail")   -- the game's sail is up only while rowing; v1 has it down (it filled the struggle shots)
	if sail then sail:Destroy() end
	for _, d in skiff:GetDescendants() do if d:IsA("BasePart") then d.Anchored = true end end
	local mast = skiff:FindFirstChild("Mast")
	assert(mast and mast:IsA("BasePart"), "LeviathanCatchCine: the Sail Skiff preview has no Mast")
	local pivotInMast = mast.CFrame:ToObjectSpace(skiff:GetPivot())
	skiff.Parent = f
	-- the angler: the catcher's own avatar, motors off, every part placed per frame
	local was = char.Archivable
	char.Archivable = true
	local angler = char:Clone()
	char.Archivable = was
	for _, d in angler:GetDescendants() do
		if d:IsA("Motor6D") or d:IsA("Tool") or d:IsA("Animator") then d:Destroy() end
	end
	quiet(angler)
	local ahum = angler:FindFirstChildOfClass("Humanoid")
	if ahum then
		ahum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		ahum.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	end
	local parts: { BasePart } = {}
	for i, n in R6 do
		-- lihfolk-ignore: findfirstchild-chain (optional, asserted on the next line)
		local p = angler:FindFirstChild(n) :: BasePart?
		assert(p, "LeviathanCatchCine: the avatar has no " .. n .. " (R6 only)")
		p.Anchored = true
		parts[i] = p
	end
	-- lihfolk-ignore: findfirstchild-chain (optional, checked before every use)
	local aroot = angler:FindFirstChild("HumanoidRootPart") :: BasePart?
	if aroot then aroot.Anchored = true end
	angler.Parent = f
	local src = rodSource(char)
	local rod: { Piece } = src and buildRod(src, f) or {}
	-- the Leviathan
	local lev = (RS:WaitForChild("FishRigs"):WaitForChild(SPECIES) :: Model):Clone()
	quiet(lev)
	local body = (lev.PrimaryPart or lev:FindFirstChild("Body")) :: BasePart
	lev:PivotTo(CFrame.new(0, -2000, 0))
	lev:ScaleTo(meta.LevScale)
	body.Anchored = true
	local bones = {}
	do
		local inv = body.CFrame:Inverse()
		for _, b in body:GetDescendants() do
			if b:IsA("Bone") then
				local C = (inv * b.WorldCFrame).Rotation
				table.insert(bones, { bone = b, name = b.Name, C = C, Ci = C:Inverse() })
			end
		end
	end
	local clip = { Duration = meta.BoneFrames / 15, Loop = false, Fps = 15, Frames = meta.BoneFrames, Bones = data.Bones }
	lev.Parent = f
	-- the line: rod tip -> sag -> where it enters the water
	local anchor = Instance.new("Part")
	anchor.Anchored, anchor.CanCollide, anchor.CanQuery, anchor.CanTouch, anchor.Transparency = true, false, false, false, 1
	anchor.Size = Vector3.one * 0.1
	anchor.Parent = f
	local att = {}
	for i = 1, 3 do
		local a = Instance.new("Attachment")
		a.Parent = anchor
		att[i] = a
	end
	local beams: { Beam } = {}
	for i = 1, 2 do
		local b = Instance.new("Beam")
		b.Attachment0, b.Attachment1 = att[i], att[i + 1]
		-- a hairline, half see-through and lit like the scene (user, 2026-11-25: it read as a thick white bar near the
		-- lens). The widths are set per frame from each end's distance to the camera (LINE_PX on screen).
		b.FaceCamera = true
		b.Segments = 1
		b.Color = ColorSequence.new(Color3.fromRGB(196, 200, 204))
		b.Transparency = NumberSequence.new(0.45)
		b.LightInfluence = 1
		b.LightEmission = 0
		b.Parent = anchor
		beams[i] = b
	end
	-- the water bursting as it breaks the surface (drops only: the sea itself is the game's)
	local burst = Instance.new("ParticleEmitter")
	burst.Enabled = false
	burst.Texture = BoatFX.Textures.Spray ~= "" and BoatFX.Textures.Spray or "rbxasset://textures/particles/smoke_main.dds"   -- the boats' droplet cluster
	burst.LightInfluence, burst.LightEmission, burst.ZOffset = 0.35, 0.12, 3
	burst.Rotation = NumberRange.new(0, 360)
	burst.Color = ColorSequence.new(Color3.fromRGB(214, 232, 240))
	burst.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.6), NumberSequenceKeypoint.new(1, 0.4) })
	burst.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
	burst.Lifetime = NumberRange.new(1.4, 2.4)
	burst.Speed = NumberRange.new(30, 62)
	burst.SpreadAngle = Vector2.new(28, 28)
	burst.Acceleration = Vector3.new(0, -55, 0)
	burst.Drag = 0.4
	burst.EmissionDirection = Enum.NormalId.Top
	local burstAt = Instance.new("Attachment")
	burstAt.Parent = anchor
	burst.Parent = burstAt
	local flash = Instance.new("ColorCorrectionEffect")
	flash.Name = "LeviathanCineFlash"
	flash.Parent = Lighting
	f.Parent = workspace

	-- the real ones step aside (locally)
	hide(char)
	hide(boat)
	-- the game's own line, hook and bobber (this player's), the real boat's foam and the wind bands (they cut the
	-- close shots at the bow)
	-- close shots at the bow); the fish visuals too: the landed one still hangs on the line for LandTime
	for _, n in { "FishingFX_Local", "RodFX_Local", "BoatFX_Local", "WindStripes", "FishVisuals" } do hide(workspace:FindFirstChild(n)) end
	local hooks = workspace:FindFirstChild("FishingHooks")
	hide(hooks and hooks:FindFirstChild(tostring(player.UserId)))
	savedFov = cam.FieldOfView
	hush(true)
	gui.Enabled = true
	black.BackgroundTransparency = 0
	playing = true
	-- how black the screen is at film frame x (0-based) and t seconds in: 1 = black. Eased into and out of each blackout,
	-- out of black at the start, black after the last frame (stop() eases back to the game)
	-- no line in the second section, the bow shot after the first blackout (user, 2026-11-25: "delete the line")
	local noLine = { math.huge, -math.huge }
	for _, s in meta.Scenes do
		if s[1] == "S3_Suspense" then noLine = { s[2], s[3] } end
	end
	local function darkness(x: number, t: number): number
		local d = 1 - smooth(t / FADE_IN)
		for _, s in meta.Scenes do
			if s[1] == "S2_Blackout" or s[1] == "S7_Blackout" then
				local a, b = s[2] - 1, s[3] - 1
				local v = if x < a then smooth(1 - (a - x) / (BLACK_IN * 30))
					elseif x <= b then 1
					else smooth(1 - (x - b) / (BLACK_OUT * 30))
				d = math.max(d, v)
			end
		end
		return if x > N - 1 then 1 else d
	end

	local t0 = os.clock()
	local heave = Ocean.GetHeight(sx, sz)
	local burstDone = false
	local lastFrame = 0   -- cues fire as the film passes their frame (never while seeking in Studio)
	if sounds.Music then sounds.Music.Volume = MUSIC_VOL; sounds.Music.TimePosition = 0; sounds.Music:Play() end
	if sounds.Ocean then sounds.Ocean.Volume = OCEAN_VOL; sounds.Ocean.PlaybackSpeed = 1; sounds.Ocean:Play() end
	table.insert(conns, hum.Died:Connect(stop))
	table.insert(conns, player.CharacterRemoving:Connect(stop))
	RunService:BindToRenderStep("LeviathanCatchCine", Enum.RenderPriority.Camera.Value + 20, function(dt: number)
		local t = os.clock() - t0
		local seek = RunService:IsStudio() and workspace:GetAttribute("LevCineSeek")
		if typeof(seek) == "number" then t = seek end
		local x = t * 30
		if x > N - 1 + TAIL * 30 then stop() return end
		heave += ((Ocean.GetHeight(sx, sz)) - heave) * (1 - math.exp(-dt * 3))
		local stage = CFrame.new(sx, heave + FLOAT, sz) * yaw
		local boatCF = stage * cfAt(ch.Boat, 6, 0, N, x)
		skiff:PivotTo(boatCF * MAST_IN_ROOT * pivotInMast)
		local xa = math.min(x, AF - 1)
		for i, p in parts do p.CFrame = boatCF * cfAt(ch.Angler, 36, (i - 1) * 6, AF, xa) end
		if aroot then aroot.CFrame = parts[1].CFrame end
		local rodF = { boatCF * cfAt(ch.Rod, 18, 0, AF, xa), boatCF * cfAt(ch.Rod, 18, 6, AF, xa), boatCF * cfAt(ch.Rod, 18, 12, AF, xa) }
		for _, pc in rod do pc.part.CFrame = rodF[pc.bone + 1] * pc.rest end
		body.CFrame = stage * cfAt(ch.Lev, 6, 0, N, x)
		RigClips.Play(bones, clip, math.max(0, (x + 1 - meta.LevFrom) / 30), 1)
		for i = 1, 3 do att[i].WorldPosition = stage * vecAt(ch.Line, 9, (i - 1) * 3, N, x) end
		flash.Brightness = numAt(ch.Flash, 1, 0, N, x) * 0.35
		local frame = math.floor(x) + 1
		black.BackgroundTransparency = 1 - darkness(x, t)
		if typeof(seek) ~= "number" and frame > lastFrame then
			for _, c in CUES do
				if c[1] > lastFrame and c[1] <= frame then cue(c[2], c[3], c[4]) end
			end
			lastFrame = frame
		end
		-- the bed: the sea slows with the slow motion, both fade out over the last blackout
		local fade = 1 - smooth((x - 846) / 54)
		if sounds.Music then sounds.Music.Volume = MUSIC_VOL * fade end
		if sounds.Ocean then
			sounds.Ocean.Volume = OCEAN_VOL * fade * (if frame >= 301 and frame <= 330 then 0.35 else 1)
			sounds.Ocean.PlaybackSpeed = if frame >= 736 and frame <= 855 then 0.6 else 1
		end
		if not burstDone and frame >= meta.BurstFrame then
			burstDone = true
			burstAt.WorldPosition = stage * Vector3.new(meta.BurstAt[1], 0, meta.BurstAt[3])
			burst:Emit(140)
		end
		cam.CameraType = Enum.CameraType.Scriptable
		cam.CFrame = stage * cfAt(ch.Camera, 6, 0, N, x)
		local vp = cam.ViewportSize
		local h = math.rad(numAt(ch.Fov, 1, 0, N, x))
		cam.FieldOfView = math.deg(2 * math.atan(math.tan(h / 2) / math.max(0.5, vp.X / math.max(1, vp.Y))))
		-- the line keeps about LINE_PX pixels wide whatever its distance (studs per pixel grow with depth)
		local perPx = 2 * math.tan(math.rad(cam.FieldOfView) / 2) / math.max(1, vp.Y) * LINE_PX
		local eye = cam.CFrame.Position
		local showLine = not (frame >= noLine[1] and frame <= noLine[2])
		for i, b in beams do
			b.Enabled = showLine
			b.Width0 = math.max(0.002, (att[i].WorldPosition - eye).Magnitude * perPx)
			b.Width1 = math.max(0.002, (att[i + 1].WorldPosition - eye).Magnitude * perPx)
		end
	end)
end

-- the data (~590 KB of Luau) is parsed while the fish is on the line, so the catch itself never waits for it
RS:GetAttributeChangedSignal("EventFish_" .. SPECIES):Connect(function()
	if RS:GetAttribute("EventFish_" .. SPECIES) == player.UserId and not data then
		task.defer(function()
			data = data or Cine.Load()
			local list = {}
			for _, s in sounds do table.insert(list, s) end
			pcall(function() game:GetService("ContentProvider"):PreloadAsync(list) end)   -- the score is ready at the catch
		end)
	end
end)

-- straight from the catch (user: "make the cutscene appear earlier so you wont see the boat"): black, quiet, play
local starting = false
remote.OnClientEvent:Connect(function(kind: any, species: any)
	if kind ~= "EventCinematic" or species ~= SPECIES or playing or starting then return end
	starting = true
	hush(true)
	gui.Enabled = true
	local t0 = os.clock()
	while os.clock() - t0 < CATCH_FADE do   -- the game eases into black (GUIs and sounds are already gone)
		black.BackgroundTransparency = 1 - smooth((os.clock() - t0) / CATCH_FADE)
		RunService.RenderStepped:Wait()
	end
	black.BackgroundTransparency = 0
	data = data or Cine.Load()
	play()
	starting = false
	if not playing then   -- no character to stage (dead / respawning): give the game back
		hush(false)
		gui.Enabled = false
	end
end)
