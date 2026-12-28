--!strict
-- HangoutActs: things to do together (2026-11-21, the user's brief: "roasting ... marshmallows on a stick, warming up, or
-- toggling ambient acoustic music", "playable instruments", "skipping stones at the shoreline").
--  * By a fire, seated: two icon tiles over the hotbar (no text): a marshmallow on a stick, a guitar. Each asks the server
--    (HangoutAct); the character attribute HangoutAct is what every client draws from:
--      Roast   a stick in the right hand held over the flames; the marshmallow goes golden, then brown, then burnt
--      Guitar  a guitar on the lap that you PLAY on the keyboard (the user: "a working digital guitar ... press keyboard
--              buttons to play tones"): the virtual-piano layout, white keys 1 2 3 .. 0 q w .. m = C2 .. C7, Shift = the
--              sharp; Space or Esc puts it down. One guitar per fire (the server). Each note goes to every client
--              (HangoutNote); your own plays at once. The notes: one synthesized audio, 61 plucked notes 1.6 s apart
--              (assets: RobloxBoat/guitar_notes_gen.py), played by PlaybackRegion, so every note is in tune.
--      Music   the fire's ambient acoustic track on / off, for everyone at that fire (in step with the server clock)
--    Hangout.client poses the arms (one writer per joint); this script only welds the props on and plays the sound.
--  * Guitar overhaul (2026-11-22): a rhythm mode next to the keys. A panel over the tiles while the guitar is out:
--    rhythms (Free = the keys as before, Strum, Folk, Waltz, Pick, Slow) and chords (Auto = a campfire progression, G C D
--    Em Am F). Keys: Tab Free <-> rhythm; in a rhythm 1-7 chords, Q W E R T rhythms. The server keeps GtrPat / GtrChord /
--    GtrT0 on the character and every client plays the strums itself on the server clock (GuitarConfig), a little
--    loose in time and weight; your own change sounds at once. A rhythm or a recent note ducks the fire's music.
--    Picking the guitar up: a moment of tuning (two quiet plucks).
--  * Roast: the tile again eats a golden or brown marshmallow (Eat), or starts a fresh one once it's burnt; left
--    alone, a burnt one drops off the stick into the fire.
--  * Fire music (2026-11-22): quieter (Music sound group), fades in and out, rests between plays (silence and crackle),
--    and fades out under a guitar at the same fire.
--  * Skipping stones: click a stone pile at a beach (Hangout.client asks the server); every client draws the same throw
--    (the seed fixes the skips): a side-arm swing, then the stone skips over the waves with a splash at each touch.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local UI = require(RS:WaitForChild("UITheme"))
local R6Pose = require(RS:WaitForChild("R6Pose"))
local Ocean = require(RS:WaitForChild("OceanCore")) :: any
local actRemote = RS:WaitForChild("HangoutAct") :: RemoteEvent
local stoneRemote = RS:WaitForChild("HangoutStone") :: RemoteEvent
local fires = workspace:WaitForChild("Hangout")
local player = Players.LocalPlayer
local camera = workspace.CurrentCamera
local C = Color3.fromRGB

local TAG = "HangoutSeat"
local FIRE_NEAR = 10
local noteRemote = RS:WaitForChild("HangoutNote") :: RemoteEvent
local Guitar = require(RS:WaitForChild("GuitarConfig")) :: any
local UIS = game:GetService("UserInputService")
local SOUND = {
	Music = "rbxassetid://9045573146",    -- APM "No Clouds Outside" (underscore): relaxed acoustic, 132 s
	Notes = "rbxassetid://132378309142139",   -- 61 plucked notes C2..C7, NOTE_SLOT s apart (group audio, use granted)
	Splash = "rbxassetid://9117947974",   -- Pro Sound Effects: small water splash, 0.4 s
}

local function nearFire(pos: Vector3): boolean
	for _, f in fires:GetChildren() do
		local b = f:GetAttribute("Base")
		if typeof(b) == "Vector3" and (b - pos).Magnitude < FIRE_NEAR then return true end
	end
	return false
end
local function group(name: string): SoundGroup?
	local g = SoundService:FindFirstChild(name)
	return g and g:IsA("SoundGroup") and g or nil
end
local function part(size: Vector3, col: Color3): Part
	local p = Instance.new("Part")
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.Massless = false, false, false, false, true
	p.Material = Enum.Material.SmoothPlastic
	p.Size, p.Color = size, col
	return p
end
local function weld(p: BasePart, to: BasePart, c0: CFrame)
	local w = Instance.new("Weld")
	w.Part0, w.Part1, w.C0 = to, p, c0
	w.Parent = p
	p.Parent = to
end

-- ================================================================ the two tiles by the fire (own player)
local gui = UI.New("ScreenGui", nil, { Name = "HangoutActs", ResetOnSpawn = false, ZIndexBehavior = Enum.ZIndexBehavior.Sibling, DisplayOrder = 4 })
local bar = UI.New("Frame", gui, { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, 60),
	Size = UDim2.fromOffset(46 * 3 + 16, 46), Visible = false })
UI.New("UIListLayout", bar, { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder })
local tiles: { [string]: TextButton } = {}
local function tile(order: number, act: string, draw: (Frame) -> ())
	local b = UI.New("TextButton", bar, { Name = act, Text = "", AutoButtonColor = false, BackgroundTransparency = 1,
		Size = UDim2.fromOffset(46, 46), LayoutOrder = order })
	local face = UI.New("Frame", b, { Name = "Face", Size = UDim2.fromScale(1, 1), BackgroundColor3 = UI.Color.deck, BackgroundTransparency = UI.GLASS })
	draw(face)
	local ink = face:GetDescendants()
	UI.New("UICorner", face, { CornerRadius = UDim.new(0, 6) })
	UI.Edge(face)
	UI.Hover(b, nil, face)
	b:GetAttributeChangedSignal("Selected"):Connect(function()
		local on = b:GetAttribute("Selected") == true
		face.BackgroundColor3 = on and UI.Color.cream or UI.Color.deck
		for _, d in ink do
			if d:IsA("Frame") then d.BackgroundColor3 = on and UI.Color.ink or UI.Color.cream
			elseif d:IsA("UIStroke") then d.Color = on and UI.Color.ink or UI.Color.cream end
		end
	end)
	b.Activated:Connect(function() actRemote:FireServer(act) end)
	tiles[act] = b
end
local P = UI.Color.cream
tile(1, "Roast", function(f)   -- a stick, a marshmallow on its tip, a little flame under it
	UI.Line(f, 9, 37, 30, 16, P, 0, 2)
	local mallow = UI.New("Frame", f, { BackgroundColor3 = P, AnchorPoint = Vector2.new(0.5, 0.5), Rotation = -45, Position = UDim2.fromOffset(33, 13), Size = UDim2.fromOffset(11, 8) })
	UI.New("UICorner", mallow, { CornerRadius = UDim.new(0, 3) })
	UI.Line(f, 27, 38, 31, 30, P, 0.3, 1.5); UI.Line(f, 31, 30, 34, 38, P, 0.3, 1.5); UI.Line(f, 25, 38, 36, 38, P, 0.3, 1.5)
end)
tile(2, "Guitar", function(f)   -- two bouts, a sound hole, the neck
	for _, r in { { 17, 30, 15 }, { 24, 23, 11 }, { 20, 27, 4 } } do
		local ring = UI.New("Frame", f, { BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(r[1], r[2]),
			Size = UDim2.fromOffset(r[3], r[3]) })
		UI.New("UICorner", ring, { CornerRadius = UDim.new(0.5, 0) })
		UI.Stroke(ring, P, 0, 2)
	end
	UI.Line(f, 27, 20, 38, 9, P, 0, 2)
	UI.Line(f, 36, 7, 40, 11, P, 0, 3)
end)
tile(3, "Music", function(f)   -- two beamed notes
	for _, x in { 15, 31 } do
		local head = UI.New("Frame", f, { BackgroundColor3 = P, AnchorPoint = Vector2.new(0.5, 0.5), Rotation = -20, Position = UDim2.fromOffset(x - 3, 33),
			Size = UDim2.fromOffset(9, 6) })
		UI.New("UICorner", head, { CornerRadius = UDim.new(0.5, 0) })
		UI.Line(f, x + 1, 32, x + 1, 13, P, 0, 2)
	end
	UI.Line(f, 16, 13, 32, 10, P, 0, 3)
end)
-- a short line the first times the guitar is out (the keys are not guessable; it fades after a few seconds)
local hint = UI.Label(gui, "", 16, UI.Color.cream, UI.Font.Body,
	{ AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -234), Size = UDim2.fromOffset(520, 20),
		TextXAlignment = Enum.TextXAlignment.Center, TextTransparency = 1, TextStrokeColor3 = UI.Color.ink, TextStrokeTransparency = 1 })
gui.Parent = player:WaitForChild("PlayerGui")

local barShown = false
local function showBar(on: boolean)
	if on == barShown then return end
	barShown = on
	bar.Visible = true
	local tw = TweenService:Create(bar, TweenInfo.new(on and 0.35 or 0.2, Enum.EasingStyle.Quart, on and Enum.EasingDirection.Out or Enum.EasingDirection.In),
		{ Position = UDim2.new(0.5, 0, 1, on and -104 or 60) })
	tw:Play()
	if not on then tw.Completed:Connect(function() if not barShown then bar.Visible = false end end) end
end

-- ================================================================ props on every character that is roasting or playing
type Act = { name: string, parts: { Instance }, mallow: BasePart?, voices: { Sound }?, next: number, t0: number, fell: boolean? }
local acts: { [Model]: Act } = {}

local function build(char: Model, name: string, t0: number): Act?
	local arm = char:FindFirstChild("Right Arm") :: BasePart?   -- lihfolk-ignore: findfirstchild-chain (a type cast, checked below)
	local torso = char:FindFirstChild("Torso") :: BasePart?   -- lihfolk-ignore: findfirstchild-chain (a type cast, checked below)
	if not arm or not torso then return nil end
	local a: Act = { name = name, parts = {}, t0 = t0, next = 1 }
	if name == "Eat" then   -- the roasted marshmallow in the hand, going in bites
		local m = part(Vector3.new(0.34, 0.42, 0.34), C(214, 150, 84))
		weld(m, arm, CFrame.new(0, -1.15, -0.1))
		a.parts, a.mallow = { m }, m
		return a
	end
	if name == "Roast" then
		-- the stick carries on the line of the arm (the arm is aimed over the flames), the marshmallow on its tip
		local stick = part(Vector3.new(0.09, 3.0, 0.09), C(120, 82, 50))
		weld(stick, arm, CFrame.new(0, -2.4, 0))
		local m = part(Vector3.new(0.34, 0.42, 0.34), C(246, 242, 232))
		weld(m, arm, CFrame.new(0, -3.85, 0))
		a.parts, a.mallow = { stick, m }, m
	else
		-- the guitar across the lap: its neck runs up to the left hand (Hangout.client poses the hands to match)
		local g = CFrame.new(0.3, -0.6, -0.75) * CFrame.Angles(0, 0, math.rad(152))
		local pieces = {
			{ Vector3.new(1.1, 1.05, 0.3), CFrame.new(0, 0, 0), C(196, 128, 66) },
			{ Vector3.new(0.85, 0.8, 0.3), CFrame.new(0.78, 0, 0), C(196, 128, 66) },
			{ Vector3.new(0.3, 0.3, 0.05), CFrame.new(0.42, 0, -0.16), C(48, 34, 24) },
			{ Vector3.new(1.8, 0.16, 0.1), CFrame.new(1.95, 0, -0.06), C(92, 60, 38) },
			{ Vector3.new(0.38, 0.24, 0.1), CFrame.new(2.95, 0, -0.06), C(70, 46, 30) },
			{ Vector3.new(0.12, 0.5, 0.06), CFrame.new(-0.25, 0, -0.17), C(70, 46, 30) },   -- the bridge
		}
		for i, pc in pieces do
			local p = part(pc[1], pc[3])
			weld(p, torso, g * pc[2])
			table.insert(a.parts, p)
			if i == 1 then   -- eight voices: a strummed chord rings on while the next one starts
				a.voices = {}
				for _ = 1, 8 do
					local s = Instance.new("Sound")
					s.SoundId, s.Volume, s.PlaybackRegionsEnabled = SOUND.Notes, 0.9, true
					s.RollOffMode, s.RollOffMinDistance, s.RollOffMaxDistance = Enum.RollOffMode.InverseTapered, 8, 80
					s.SoundGroup = group("Instruments") or group("SFX")
					s.Parent = p
					table.insert(a.voices :: { Sound }, s)
				end
			end
		end
	end
	return a
end
local NOTE_SLOT = 1.6
local lastNoteAt: { [Model]: number } = {}   -- the fire's music ducks under a guitar played in the last few seconds
local function playNote(char: Model, note: number, vol: number?, quiet: boolean?)
	local a = acts[char]
	local voices = a and a.voices
	if not a or not voices then return end
	local s = voices[a.next]
	a.next = a.next % #voices + 1
	s:Stop()
	s.Volume = 0.9 * (vol or 1)
	s.PlaybackRegion = NumberRange.new(note * NOTE_SLOT, note * NOTE_SLOT + NOTE_SLOT - 0.06)
	s:Play()
	lastNoteAt[char] = os.clock()
	if quiet then return end   -- a strum's later strings don't move the hand again
	char:SetAttribute("StrumT", os.clock())   -- local only: Hangout.client flicks the strumming hand and moves the other
	char:SetAttribute("StrumNote", note)
	char:SetAttribute("StrumDir", 1)
	char:SetAttribute("StrumAmp", 1)
end
local function drop(char: Model)
	local a = acts[char]
	if not a then return end
	for _, p in a.parts do p:Destroy() end
	acts[char] = nil
end

-- the marshmallow: white, golden by 6 s, brown by 14 s, burnt by 20 s
local MALLOW = { { 0, C(246, 242, 232) }, { 6, C(232, 184, 110) }, { 14, C(156, 96, 52) }, { 20, C(52, 40, 34) } }
local function mallowColour(e: number): Color3
	for i = 1, #MALLOW - 1 do
		local a, b = MALLOW[i], MALLOW[i + 1]
		if e < b[1] then return a[2]:Lerp(b[2], (e - a[1]) / (b[1] - a[1])) end
	end
	return MALLOW[#MALLOW][2]
end

RunService.Heartbeat:Connect(function()
	local now = workspace:GetServerTimeNow()
	local cp = camera.CFrame.Position
	for _, p in Players:GetPlayers() do
		local char = p.Character
		if char then
			local name = char:GetAttribute("HangoutAct")
			local t0 = (char:GetAttribute("HangoutActT") :: number?) or now
			local root = char:FindFirstChild("HumanoidRootPart") :: BasePart?   -- lihfolk-ignore: findfirstchild-chain (a type cast, checked below)
			local near = root ~= nil and (root.Position - cp).Magnitude < 200
			local a = acts[char]
			if a and (a.name ~= name or a.t0 ~= t0 or not near) then
				drop(char)
				a = nil
			end
			if not a and typeof(name) == "string" and near then
				acts[char] = build(char, name, t0)
				a = acts[char]
			end
			if a and a.mallow and a.name == "Roast" then
				local e = now - a.t0
				a.mallow.Color = mallowColour(e)
				if e > 24 and not a.fell then   -- burnt and forgotten: it drops off into the fire
					a.fell = true
					local m = a.mallow :: BasePart
					for _, w in m:GetChildren() do if w:IsA("Weld") then w:Destroy() end end
					m.Anchored = true
					m.Parent = workspace
					TweenService:Create(m, TweenInfo.new(0.7, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
						{ CFrame = m.CFrame - Vector3.new(0, 1.6, 0), Transparency = 1 }):Play()
					task.delay(0.8, function() m:Destroy() end)
					a.mallow = nil
				end
			elseif a and a.mallow and a.name == "Eat" then   -- in bites
				local k = math.clamp((now - a.t0 - 0.5) / 1.4, 0, 1)
				a.mallow.Size = Vector3.new(0.34, 0.42, 0.34) * (1 - 0.8 * math.floor(k * 3) / 3)
			end
		end
	end
	for char in acts do
		if not char.Parent then drop(char) end
	end
	-- own tiles: shown while seated by a fire, the running one cream
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local seat = hum and hum.SeatPart
	local here = seat ~= nil and CollectionService:HasTag(seat, TAG) and nearFire(seat.Position)
	showBar(here)
	local mine = char and char:GetAttribute("HangoutAct")
	for name, b in tiles do
		if (b:GetAttribute("Selected") == true) ~= (mine == name) then b:SetAttribute("Selected", mine == name) end
	end
end)

-- ================================================================ the fire's music
local function splashFolder(): Instance
	return workspace:FindFirstChild("HangoutStones") or workspace
end
-- quiet by default, a rest of MUSIC_GAP s (just the fire) after each play, everyone at the same point of the cycle
-- (server clock), fading rather than starting and stopping, and out of the way of a guitar at the same fire
local MUSIC_VOL, MUSIC_GAP, MUSIC_FADE = 0.3, 28, 1.8
type Track = { snd: Sound, vol: number }
local music: { [Instance]: Track } = {}
local function guitarAt(b: Vector3): boolean
	for _, p in Players:GetPlayers() do
		local c = p.Character
		local h = c and c:FindFirstChildOfClass("Humanoid")
		if c and h and h.SeatPart and (h.SeatPart.Position - b).Magnitude < FIRE_NEAR and c:GetAttribute("HangoutAct") == "Guitar"
			and ((tonumber(c:GetAttribute("GtrPat")) or 0) > 0 or os.clock() - (lastNoteAt[c] or 0) < 6) then
			return true
		end
	end
	return false
end
RunService.Heartbeat:Connect(function(dt)
	local cp = camera.CFrame.Position
	local now = workspace:GetServerTimeNow()
	for _, f in fires:GetChildren() do
		local b = f:GetAttribute("Base")
		local on = f:GetAttribute("Music") == true and typeof(b) == "Vector3" and (b - cp).Magnitude < 160
		local tr = music[f]
		if on and not tr then
			local holder = Instance.new("Part")
			holder.Anchored, holder.CanCollide, holder.CanQuery, holder.CanTouch, holder.Transparency = true, false, false, false, 1
			holder.Size, holder.CFrame = Vector3.one, CFrame.new((b :: Vector3) + Vector3.new(0, 2, 0))
			holder.Parent = splashFolder()
			local snd = Instance.new("Sound")
			snd.SoundId, snd.Looped, snd.Volume = SOUND.Music, false, 0
			snd.RollOffMode, snd.RollOffMinDistance, snd.RollOffMaxDistance = Enum.RollOffMode.InverseTapered, 10, 70
			snd.SoundGroup = group("Music") or group("Ambience")
			snd.Parent = holder
			tr = { snd = snd, vol = 0 }
			music[f] = tr
		end
		if tr then
			local snd = tr.snd
			local len = snd.TimeLength
			local pos = len > 0 and (now - ((f:GetAttribute("MusicT") :: number?) or now)) % (len + MUSIC_GAP) or 0
			local want = (on and len > 0 and pos < len - 1 and not guitarAt(b :: Vector3)) and MUSIC_VOL or 0
			tr.vol += math.clamp(want - tr.vol, -dt / MUSIC_FADE * MUSIC_VOL, dt / MUSIC_FADE * MUSIC_VOL)
			snd.Volume = tr.vol
			if want > 0 and not snd.IsPlaying then
				snd.TimePosition = pos
				snd:Play()
			elseif snd.IsPlaying and pos < len and math.abs(snd.TimePosition - pos) > 1.5 then
				snd.TimePosition = pos   -- drifted (a hitch): back in step
			end
			if tr.vol <= 0.001 and want == 0 then
				if snd.IsPlaying then snd:Pause() end
				if not on then
					(snd.Parent :: Instance):Destroy()
					music[f] = nil
				end
			end
		end
	end
end)

-- ================================================================ playing the guitar (own keyboard)
-- white keys in order from C2; Shift = the sharp above (none above E and B)
local WHITE = "1234567890qwertyuiopasdfghjklzxcvbnm"
local OFFSET = { 0, 2, 4, 5, 7, 9, 11 }
local HAS_SHARP = { true, true, false, true, true, true, false }
local KEYS: { [Enum.KeyCode]: number } = {}
local NAMES = { ["1"] = "One", ["2"] = "Two", ["3"] = "Three", ["4"] = "Four", ["5"] = "Five", ["6"] = "Six", ["7"] = "Seven",
	["8"] = "Eight", ["9"] = "Nine", ["0"] = "Zero" }
for i = 1, #WHITE do
	local ch = WHITE:sub(i, i)
	KEYS[(Enum.KeyCode :: any)[NAMES[ch] or ch:upper()]] = i - 1
end
local function noteOf(white: number, sharp: boolean): number
	local oct, k = white // 7, white % 7 + 1
	return oct * 12 + OFFSET[k] + ((sharp and HAS_SHARP[k] and oct * 12 + OFFSET[k] < 60) and 1 or 0)
end
assert(noteOf(0, false) == 0 and noteOf(35, false) == 60 and noteOf(14, false) == 24 and noteOf(15, true) == 27,
	"[HangoutActs] key layout broken")   -- 1 = C2, m = C7, t = C4, Shift+y = D#4

-- ================================================================ rhythm mode (GuitarConfig)
-- your choice is played at once (a prediction) and the server's attributes take over a moment later; everyone else
-- plays from the attributes. The beat grid is the server clock, so a chord change lands on the same beat everywhere.
local myPat, myChord, lastPat = 0, 0, 2
local predUntil, predT0 = 0, nil :: number?
local RH = { "Free", "Strum", "Folk", "Waltz", "Pick", "Slow" }   -- pattern 0 .. 5
local CH = { "Auto" }                                          -- chord 0 .. 6
for _, c in Guitar.Chords do table.insert(CH, c.Name) end
-- touch only: these buttons are the only way to play, so they get a finger-sized height
local BH = UI.TouchOnly() and 40 or 30
local panel = UI.New("Frame", gui, { Name = "GuitarPanel", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -158), Size = UDim2.fromOffset(7 * 46 + 6 * 5, 2 * BH + 8), Visible = false })
UI.New("UIListLayout", panel, { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder, HorizontalAlignment = Enum.HorizontalAlignment.Center })
local function row(order: number): Frame
	local r = UI.New("Frame", panel, { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, BH), LayoutOrder = order })
	UI.New("UIListLayout", r, { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 5), SortOrder = Enum.SortOrder.LayoutOrder,
		HorizontalAlignment = Enum.HorizontalAlignment.Center })
	return r
end
local rhythmRow, chordRow = row(1), row(2)
local rhythmB: { TextButton } = {}
local chordB: { TextButton } = {}
local setRhythm: (number, number) -> ()
for i, n in RH do
	local b = UI.DarkButton(rhythmRow, n)
	b.Size, b.LayoutOrder = UDim2.fromOffset(52, BH), i
	b.Activated:Connect(function() setRhythm(i - 1, myChord) end)
	rhythmB[i] = b
end
for i, n in CH do
	local b = UI.DarkButton(chordRow, n)
	b.Size, b.LayoutOrder = UDim2.fromOffset(46, BH), i
	b.Activated:Connect(function() setRhythm(myPat > 0 and myPat or lastPat, i - 1) end)   -- a chord starts the rhythm
	chordB[i] = b
end
local function refreshPanel()
	for i, b in rhythmB do b:SetAttribute("Selected", i - 1 == myPat) end
	for i, b in chordB do b:SetAttribute("Selected", myPat > 0 and i - 1 == myChord) end
end
setRhythm = function(pat: number, chord: number)
	local char = player.Character
	if not char then return end
	local cur = tonumber(char:GetAttribute("GtrPat")) or 0
	if pat ~= cur then predT0 = pat > 0 and workspace:GetServerTimeNow() + 0.25 or nil
	else predT0 = tonumber(char:GetAttribute("GtrT0")) end
	myPat, myChord = pat, chord
	if pat > 0 then lastPat = pat end
	predUntil = os.clock() + 1.2
	actRemote:FireServer("Rhythm", pat, chord)
	refreshPanel()
end
refreshPanel()
local function stateOf(char: Model): (number, number, number?)
	if char == player.Character and os.clock() < predUntil then return myPat, myChord, predT0 end
	return tonumber(char:GetAttribute("GtrPat")) or 0, tonumber(char:GetAttribute("GtrChord")) or 0, tonumber(char:GetAttribute("GtrT0"))
end

-- the scheduler: each guitar's due strums go into a queue, played as their moment comes (a strum spreads over ~0.1 s)
type Sch = { key: string, last: number, pat: number }
type Q = { at: number, char: Model, note: number, vol: number, first: boolean, dir: number, amp: number, root: number }
local sched: { [Model]: Sch } = {}
local queue: { Q } = {}
local tuned: { [Model]: number } = {}
local function seedOf(char: Model): number
	local p = Players:GetPlayerFromCharacter(char)
	return p and p.UserId % 9973 + 1 or 1
end
RunService.Heartbeat:Connect(function()
	local now = workspace:GetServerTimeNow()
	for char, a in acts do
		if a.voices then
			if tuned[char] ~= a.t0 then   -- picked up: a moment of tuning, two quiet plucks
				tuned[char] = a.t0
				if now - a.t0 < 0.9 then
					table.insert(queue, { at = a.t0 + 0.55, char = char, note = 28, vol = 0.3, first = true, dir = 1, amp = 0.35, root = 4 })
					table.insert(queue, { at = a.t0 + 1.05, char = char, note = 23, vol = 0.3, first = true, dir = 1, amp = 0.35, root = 4 })
				end
			end
			local pat, chord, t0 = stateOf(char)
			if pat > 0 and t0 then
				local len = Guitar.StepLen(pat)
				local i = math.floor((now - t0) / len)
				local key = pat .. ":" .. string.format("%.2f", t0)
				local s = sched[char]
				if not s or s.key ~= key then
					-- the same rhythm on a corrected grid (prediction -> the server's): this step has already played
					s = { key = key, last = (s and s.pat == pat) and i or i - 1, pat = pat }
					sched[char] = s
				end
				local sc = s :: Sch
				if i > sc.last then
					for k = math.max(sc.last + 1, i - 1, 0), i do   -- after a hitch, only the last step or two
						local strikes, sym, ch = Guitar.Step(pat, chord, k, seedOf(char))
						for n, st in strikes do
							table.insert(queue, { at = t0 + k * len + st.dt, char = char, note = st.note, vol = st.vol, first = n == 1,
								dir = sym == "U" and -1 or 1, amp = (sym == "D" or sym == "U") and 1 or 0.45, root = Guitar.Chords[ch].Notes[1] })
						end
					end
					sc.last = i
				end
			else
				sched[char] = nil
			end
		end
	end
	for qi = #queue, 1, -1 do
		local q = queue[qi]
		if now >= q.at then
			table.remove(queue, qi)
			if acts[q.char] and now - q.at < 0.25 then
				playNote(q.char, q.note, q.vol, not q.first)
				if q.first then
					q.char:SetAttribute("StrumDir", q.dir)
					q.char:SetAttribute("StrumAmp", q.amp)
					q.char:SetAttribute("StrumNote", q.root + 12)
				end
			end
		elseif not acts[q.char] then
			table.remove(queue, qi)
		end
	end
	for char in tuned do
		if not acts[char] then tuned[char] = nil end
	end
end)

-- a hidden text box holds the keyboard while the guitar is out: every other script ignores keys typed into a text box
-- (hotbar numbers, menu letters), and the seated character does not move anyway
local catcher = UI.New("TextBox", gui, { Name = "GuitarKeys", BackgroundTransparency = 1, TextTransparency = 1, Text = "",
	ClearTextOnFocus = true, Size = UDim2.fromOffset(1, 1), Position = UDim2.fromOffset(-10, -10), TextEditable = true })
local playing = false
local putDownAt = 0   -- the server takes a moment to clear the attribute: don't grab the keyboard again meanwhile
local function putDown()
	putDownAt = os.clock()
	if player.Character and player.Character:GetAttribute("HangoutAct") == "Guitar" then actRemote:FireServer("Guitar") end
end
catcher.FocusLost:Connect(function(_, input: InputObject?)
	if not playing then return end
	-- a click on the guitar panel takes the focus for a moment: give it back, the guitar stays out
	if input and (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
		local pg = player:FindFirstChildOfClass("PlayerGui")
		for _, o in pg and pg:GetGuiObjectsAtPosition(input.Position.X, input.Position.Y) or {} do
			if o:IsDescendantOf(panel) then
				task.defer(function() if playing then catcher:CaptureFocus() end end)
				return
			end
		end
	end
	putDown()
end)
local RHYTHM_KEYS = { [Enum.KeyCode.Q] = 1, [Enum.KeyCode.W] = 2, [Enum.KeyCode.E] = 3, [Enum.KeyCode.R] = 4, [Enum.KeyCode.T] = 5 }
local CHORD_KEYS = { [Enum.KeyCode.One] = 0, [Enum.KeyCode.Two] = 1, [Enum.KeyCode.Three] = 2, [Enum.KeyCode.Four] = 3, [Enum.KeyCode.Five] = 4,
	[Enum.KeyCode.Six] = 5, [Enum.KeyCode.Seven] = 6 }
local hintText: (boolean) -> ()
UIS.InputBegan:Connect(function(input: InputObject)
	if not playing or UIS:GetFocusedTextBox() ~= catcher then return end
	local k = input.KeyCode
	if k == Enum.KeyCode.Space or k == Enum.KeyCode.Escape then
		playing = false
		catcher:ReleaseFocus()
		putDown()
		return
	end
	if k == Enum.KeyCode.Tab then
		setRhythm(myPat > 0 and 0 or lastPat, myChord)
		hintText(true)
	elseif myPat > 0 then   -- a rhythm: number keys are chords, Q-T the rhythms
		if CHORD_KEYS[k] then setRhythm(myPat, CHORD_KEYS[k]) end
		if RHYTHM_KEYS[k] then setRhythm(RHYTHM_KEYS[k], myChord) end
	else
		local white = KEYS[k]
		if white then
			local shift = UIS:IsKeyDown(Enum.KeyCode.LeftShift) or UIS:IsKeyDown(Enum.KeyCode.RightShift)
			local note = noteOf(white, shift)
			local char = player.Character
			if char then playNote(char, note) end
			noteRemote:FireServer(note)
		end
	end
	catcher.Text = ""
end)
noteRemote.OnClientEvent:Connect(function(who: Player, note: number)
	if who == player or typeof(note) ~= "number" then return end   -- your own already played
	local char = who and who.Character
	if char then playNote(char, note) end
end)
-- start / stop with the attribute (the server owns it): the guitar out = the keyboard is the guitar
local function hintOn(on: boolean)
	TweenService:Create(hint, TweenInfo.new(on and 0.3 or 0.8), { TextTransparency = on and 0 or 1, TextStrokeTransparency = on and 0.4 or 1 }):Play()
end
local hintTok = 0
local hintsLeft: { [string]: number } = { Keys = 2, Rhythm = 2 }
hintText = function(show: boolean)
	local mode = myPat > 0 and "Rhythm" or "Keys"
	hint.Text = myPat > 0 and "1-7 for chords, Q-T for rhythms, Tab for keys" or "Keys 1-0 and Q-M, Shift for sharps, Tab for rhythm"
	if show then
		hintTok += 1
		local mine = hintTok
		local fresh = hintsLeft[mode] > 0
		hintsLeft[mode] -= 1
		hintOn(fresh)
		task.delay(6, function() if hintTok == mine then hintOn(false) end end)
	end
end
RunService.Heartbeat:Connect(function()
	local char = player.Character
	local out = char ~= nil and char:GetAttribute("HangoutAct") == "Guitar"
	if out and not playing and os.clock() - putDownAt > 1.5 then
		playing = true
		myPat, myChord = 0, 0
		if UIS.KeyboardEnabled then
			catcher:CaptureFocus()
			hintText(true)
		end
	elseif not out and playing then
		playing = false
		if UIS:GetFocusedTextBox() == catcher then catcher:ReleaseFocus() end
		hintOn(false)
	end
	if not playing and UIS:GetFocusedTextBox() == catcher then catcher:ReleaseFocus() end   -- never keep the keys once it's down
	if char and os.clock() >= predUntil and playing then   -- the panel follows the server once the prediction is over
		local p, c = tonumber(char:GetAttribute("GtrPat")) or 0, tonumber(char:GetAttribute("GtrChord")) or 0
		if p ~= myPat or c ~= myChord then myPat, myChord = p, c; refreshPanel() end
	end
	if panel.Visible ~= playing then
		panel.Visible = playing
		refreshPanel()
	end
end)

-- ================================================================ skipping stones
local splashes = Instance.new("Folder")
splashes.Name = "HangoutStones"
splashes.Parent = workspace
type Throw = { t0: number, char: Model? }
local throws: { Throw } = {}

local function splash(at: Vector3, big: boolean)
	local ring = Instance.new("Part")
	ring.Anchored, ring.CanCollide, ring.CanQuery, ring.CanTouch, ring.CastShadow = true, false, false, false, false
	ring.Material = Enum.Material.SmoothPlastic
	ring.Color, ring.Transparency = C(240, 248, 250), 0.25
	ring.Size = Vector3.new(0.8, 0.06, 0.8)
	ring.CFrame = CFrame.new(at + Vector3.new(0, 0.05, 0)) * CFrame.Angles(0, math.rad(45), 0)
	ring.Parent = splashes
	local grow = big and 3.2 or 2.2
	TweenService:Create(ring, TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Size = Vector3.new(grow, 0.06, grow), Transparency = 1 }):Play()
	local s = Instance.new("Sound")
	s.SoundId, s.Volume, s.PlaybackSpeed = SOUND.Splash, big and 0.5 or 0.35, big and 0.9 or 1.15 + math.random() * 0.2
	s.RollOffMinDistance, s.RollOffMaxDistance = 6, 60
	s.SoundGroup = group("SFX")
	s.Parent = ring
	s:Play()
	task.delay(0.7, function() ring:Destroy() end)
end

local landRP = RaycastParams.new()
landRP.FilterType = Enum.RaycastFilterType.Include
landRP.FilterDescendantsInstances = { workspace:WaitForChild("World") }
local function isWater(p: Vector3): boolean
	local h = workspace:Raycast(Vector3.new(p.X, 30, p.Z), Vector3.new(0, -60, 0), landRP)
	return not h or h.Position.Y < Ocean.GetHeight(p.X, p.Z) - 0.3
end

stoneRemote.OnClientEvent:Connect(function(thrower: Player, origin: Vector3, dir: Vector3, seed: number)
	if typeof(origin) ~= "Vector3" or typeof(dir) ~= "Vector3" or (origin - camera.CFrame.Position).Magnitude > 400 then return end
	table.insert(throws, { t0 = os.clock(), char = thrower and thrower.Character })
	local right = dir:Cross(Vector3.yAxis)
	-- the path: a flat throw to the first touch, then skips that shorten and lower; it sinks at the last one or on land
	local rnd = Random.new(seed)
	local skips = rnd:NextInteger(2, 7)
	local pts = { origin + Vector3.new(0, 0.6, 0) + right * 0.9 }
	local legs: { { d: number, h: number, t: number } } = { { d = 9, h = 0.8, t = 0.42 } }
	for k = 1, skips do table.insert(legs, { d = 6.5 * 0.8 ^ (k - 1), h = 0.9 * 0.72 ^ (k - 1), t = 0.32 * 0.9 ^ (k - 1) }) end
	local stone = Instance.new("Part")
	stone.Anchored, stone.CanCollide, stone.CanQuery, stone.CanTouch = true, false, false, false
	stone.Material, stone.Color = Enum.Material.SmoothPlastic, C(124, 126, 132)
	stone.Size = Vector3.new(0.36, 0.1, 0.28)
	stone.Parent = splashes
	task.spawn(function()
		task.wait(0.2)   -- the arm comes round first
		local from = pts[1]
		for i, leg in legs do
			local flat = Vector3.new(from.X, 0, from.Z) + dir * leg.d
			local to = Vector3.new(flat.X, Ocean.GetHeight(flat.X, flat.Z), flat.Z)
			local t = 0
			while t < leg.t do
				local dt = RunService.Heartbeat:Wait()
				t = math.min(t + dt, leg.t)
				local k = t / leg.t
				local p = from:Lerp(to, k) + Vector3.new(0, leg.h * 4 * k * (1 - k), 0)
				stone.CFrame = CFrame.lookAt(p, p + dir) * CFrame.Angles(0, os.clock() * 25, 0)
			end
			local water = isWater(to)
			splash(to, not water or i == #legs)
			if not water then break end
			from = to
		end
		stone:Destroy()
	end)
end)

-- the throwing arm: a quick side-arm swing from behind to the front (standing throwers only; the rod is put away)
RunService.PreSimulation:Connect(function()
	local now = os.clock()
	for i = #throws, 1, -1 do
		local th = throws[i]
		local k = (now - th.t0) / 0.6
		if k >= 1 then
			table.remove(throws, i)
		else
			local char = th.char
			local torso = char and char:FindFirstChild("Torso") :: BasePart?   -- lihfolk-ignore: findfirstchild-chain (a type cast, checked below)
			local sh = torso and torso:FindFirstChild("Right Shoulder") :: Motor6D?   -- lihfolk-ignore: findfirstchild-chain (a type cast, checked below)
			if torso and sh and not char:FindFirstChildOfClass("Tool") then
				local swing = math.clamp(k / 0.45, 0, 1)
				local target = torso.CFrame:PointToWorldSpace(Vector3.new(2.4, -0.3, 2.2 - 5 * swing * swing))
				R6Pose.aimArm(torso.CFrame, sh, R6Pose.clearTarget(torso.CFrame, sh, target, nil, nil, true), math.sin(math.pi * k), nil, true)
			end
		end
	end
end)
