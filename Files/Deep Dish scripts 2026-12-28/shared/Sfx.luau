--!strict
-- Sfx (2026-12-06, vault "Game Feel Overhaul Plan" S1): the one way to play a game-feel sound. A role ("Hookset",
-- "Coin", "UiClick"...) picks one of its variants in the feel sheet (SfxSheet, made by assets/audio/feel_sfx_gen.py,
-- uploaded as group audio SHEET) or a library id, never the same variant twice in a row, with a little pitch / volume
-- jitter so repeats don't sound copied. Voice caps per role and overall keep a burst of events from stacking into mush.
-- Client only (on the server every call is a no-op). Also Sfx.Buzz: phone / gamepad haptics, off with the Vibration setting.
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local Players = game:GetService("Players")

local SHEET_REGIONS = require(script.Parent:WaitForChild("SfxSheet")) :: { [string]: { any } }

local M = {}
M.SHEET = "rbxassetid://90487051554270"   -- "Deep Dish Feel SFX", group 57726701, universe Use granted
M.HULL_WASH = "rbxassetid://136853802025476"   -- water along a moving hull, a seamless 5.85 s loop (BoatClient)

export type Role = { vars: { string }, vol: number, pj: number?, cap: number?, roll: { number }?, group: string? }

-- vol = base volume; pj = pitch jitter scale (1 = ±4 %); cap = voices of this role at once; roll = 3D {min, max} studs
M.Roles = {
	-- UI (house-style buttons and windows, UITheme.Hover / UITheme.Window)
	UiHover = { vars = { "UiHover" }, vol = 0.22, cap = 2 },
	UiClick = { vars = { "UiClick" }, vol = 0.42, cap = 2 },
	-- foley_v1 (2026-12-07): recorded-style takes (assets/audio/foley_v1, ids.txt) replace the synth pieces the user
	-- called weird (window open/close, rod in/out) and unrealistic (boat); peaks matched to the old pieces
	UiOpen = { vars = { "rbxassetid://95566373675200" }, vol = 0.45, cap = 1 },
	UiClose = { vars = { "rbxassetid://72730127903911" }, vol = 0.38, cap = 1 },
	UiTab = { vars = { "UiTab" }, vol = 0.35, cap = 1 },
	UiConfirm = { vars = { "UiConfirm" }, vol = 0.5, cap = 1 },
	-- fishing
	Nibble = { vars = { "Nibble1", "Nibble2" }, vol = 0.32, cap = 2 },
	Plip = { vars = { "Plip" }, vol = 0.28, pj = 2, cap = 3 },
	Take = { vars = { "Take" }, vol = 0.6, cap = 1 },
	Hookset = { vars = { "Hookset1", "Hookset2" }, vol = 0.62, cap = 2 },
	HooksetHeavy = { vars = { "HooksetHeavy" }, vol = 0.75, cap = 1 },
	Snap = { vars = { "Snap" }, vol = 0.7, cap = 1 },
	Thrown = { vars = { "Thrown" }, vol = 0.55, cap = 1 },
	Snag = { vars = { "Snag" }, vol = 0.55, cap = 1 },
	Cut = { vars = { "Cut" }, vol = 0.5, cap = 1 },
	Slap = { vars = { "Slap1", "Slap2" }, vol = 0.55, cap = 3, roll = { 10, 140 } },
	Crown = { vars = { "Crown" }, vol = 0.6, cap = 2, roll = { 12, 160 } },
	Slam = { vars = { "Slam" }, vol = 0.78, cap = 2, roll = { 16, 220 } },
	Drip = { vars = { "Drip" }, vol = 0.22, pj = 3, cap = 3 },
	FishPlip = { vars = { "FishPlip" }, vol = 0.38, cap = 3 },
	-- gear
	RodOut = { vars = { "rbxassetid://85199095557609", "rbxassetid://95714693756655" }, vol = 0.4, cap = 1 },
	RodAway = { vars = { "rbxassetid://92088819372929" }, vol = 0.34, cap = 1 },
	Bait = { vars = { "Bait" }, vol = 0.4, cap = 1 },
	LightClick = { vars = { "LightClick" }, vol = 0.4, cap = 1 },
	Clack = { vars = { "Clack" }, vol = 0.45, cap = 2 },
	Flutter = { vars = { "Flutter" }, vol = 0.34, cap = 1 },
	Flop = { vars = { "Flop" }, vol = 0.45, cap = 2 },
	-- coins and bells (the catch jingles' family)
	Coin = { vars = { "Coin1", "Coin2", "Coin3" }, vol = 0.26, pj = 1.5, cap = 4 },
	Discover = { vars = { "Discover" }, vol = 0.55, cap = 1 },
	Milestone = { vars = { "Milestone" }, vol = 0.6, cap = 1 },
	Record = { vars = { "Record" }, vol = 0.45, cap = 1 },
	Rise = { vars = { "Rise" }, vol = 0.42, cap = 1 },
	-- world
	OarCreak = { vars = { "rbxassetid://113114099285941" }, vol = 0.3, pj = 2, cap = 2, roll = { 8, 70 } },
	OarDip = { vars = { "rbxassetid://132492460273827", "rbxassetid://104135257534550" }, vol = 0.32, pj = 2, cap = 2, roll = { 8, 70 } },
	HullSlap = { vars = { "rbxassetid://109370240416733", "rbxassetid://116461231289485" }, vol = 0.3, pj = 2, cap = 2, roll = { 8, 80 } },
	SailFlap = { vars = { "rbxassetid://139471809772205" }, vol = 0.4, cap = 1, roll = { 10, 90 } },
	RopeCreak = { vars = { "rbxassetid://106263177790934", "rbxassetid://137870173851613" }, vol = 0.3, pj = 2, cap = 2, roll = { 8, 60 } },
	Lamp = { vars = { "Lamp" }, vol = 0.35, cap = 1 },
	-- boats (BoatFeel, 2026-12-29): Pro Sound Effects library takes, picked by description, their loudness measured
	-- (AudioAnalyzer) to set the volumes; not auditioned by ear. EngineStart in BoatConfig names the start role.
	EngineCord = { vars = { "rbxassetid://9125435109" }, vol = 1.3, cap = 2, roll = { 10, 110 } },   -- a pull cord
	EngineCrank = { vars = { "rbxassetid://9112922581" }, vol = 0.55, cap = 2, roll = { 12, 130 } },   -- 1940 Ford, start
	EngineDiesel = { vars = { "rbxassetid://9125347305" }, vol = 0.45, cap = 2, roll = { 14, 160 } },   -- a rough cold start
	EngineSteam = { vars = { "rbxassetid://9119612569" }, vol = 0.6, cap = 2, roll = { 16, 200 } },   -- a big release, then chugs
	EngineStop = { vars = { "rbxassetid://9112923386" }, vol = 0.4, cap = 2, roll = { 12, 120 } },   -- it dies with a shudder
	HullCreak = { vars = { "rbxassetid://9126282061", "rbxassetid://9126282474" }, vol = 0.32, pj = 2, cap = 2, roll = { 10, 80 } },
	HullGroan = { vars = { "rbxassetid://9126282484" }, vol = 0.3, pj = 2, cap = 1, roll = { 14, 110 } },
	RigGroan = { vars = { "rbxassetid://9118718984", "rbxassetid://9118719310" }, vol = 4, pj = 2, cap = 1, roll = { 8, 60 } },   -- very quiet takes
	BowSlap = { vars = { "rbxassetid://9120611634" }, vol = 0.5, pj = 2, cap = 2, roll = { 12, 120 } },
	HullBump = { vars = { "rbxassetid://9120885223", "rbxassetid://9120885468", "rbxassetid://9120885640" }, vol = 0.8, pj = 2, cap = 2, roll = { 12, 110 } },
	HelmCreak = { vars = { "rbxassetid://9119078840", "rbxassetid://9119078787" }, vol = 0.12, pj = 2, cap = 1, roll = { 8, 50 } },
	LanternSqueak = { vars = { "rbxassetid://9116208296" }, vol = 1.6, pj = 2, cap = 1, roll = { 6, 40 } },   -- a very quiet take
	SailFill = { vars = { "rbxassetid://9120201230", "rbxassetid://9120201477", "rbxassetid://9120201119" }, vol = 0.45, pj = 2, cap = 1, roll = { 10, 90 } },
	SailLuff = { vars = { "rbxassetid://9114461836", "rbxassetid://9114461841", "rbxassetid://9114461960" }, vol = 0.5, pj = 2, cap = 1, roll = { 10, 80 } },
	FreezerOpen = { vars = { "rbxassetid://9117521489" }, vol = 0.5, cap = 1, roll = { 6, 45 } },   -- Plastic Ice Chest, pulling off the lid (BoatStorage cuts it before it goes back on)
	FreezerClose = { vars = { "rbxassetid://9117531572" }, vol = 0.45, cap = 1, roll = { 6, 45 } },   -- setting the lid down
	AnchorChain = { vars = { "rbxassetid://9113763820" }, vol = 0.25, cap = 1, roll = { 10, 90 } },
	AnchorReel = { vars = { "rbxassetid://9113762719" }, vol = 0.45, cap = 1, roll = { 10, 80 } },
	AnchorSplash = { vars = { "rbxassetid://9119479214", "rbxassetid://9119479417" }, vol = 0.7, cap = 2, roll = { 10, 110 } },
	Chalk = { vars = { "Chalk" }, vol = 0.45, cap = 1 },
	Pin = { vars = { "Pin" }, vol = 0.45, cap = 1 },
	StarWhistle = { vars = { "StarWhistle" }, vol = 0.5, cap = 1, roll = { 60, 1400 } },
	StarBoom = { vars = { "StarBoom" }, vol = 0.85, cap = 1, roll = { 80, 2000 } },
	WetStep = { vars = { "WetStep1", "WetStep2" }, vol = 0.22, pj = 2, cap = 4, roll = { 6, 45 } },
	-- S6 (2026-12-06): steps on the wooden piers, market deck and boats. Library ids ("footstep wood 1/3/4"), picked by
	-- name, NOT auditioned yet: swap if one sounds wrong.
	StepWood = { vars = { "rbxassetid://116028889166618", "rbxassetid://92705710431057", "rbxassetid://76286399907074" },
		vol = 0.3, pj = 2, cap = 4, roll = { 6, 45 } },
	DeepGroan = { vars = { "DeepGroan" }, vol = 0.5, cap = 1 },
	WhaleCall = { vars = { "WhaleCall" }, vol = 0.45, cap = 1, roll = { 60, 700 } },
	DeepMoan = { vars = { "DeepMoan" }, vol = 0.5, cap = 1 },
} :: { [string]: Role }

local MAX_VOICES = 24
local IS_CLIENT = RunService:IsClient()
local active: { [string]: number } = {}
local total = 0
local last: { [string]: number } = {}
local rng = Random.new()

local function group(name: string?): SoundGroup?
	-- lihfolk-ignore: findfirstchild-chain (a type cast, nil is fine: the Sound then plays ungrouped)
	return SoundService:FindFirstChild(name or "SFX") :: SoundGroup?
end

-- a Sound set up for one named piece of the sheet (or a whole library id); not parented, not playing
function M.Make(var: string): Sound
	local s = Instance.new("Sound")
	local r = SHEET_REGIONS[var]
	if r then
		s.SoundId = M.SHEET
		s.PlaybackRegionsEnabled = true
		if r[3] then
			s.LoopRegion = NumberRange.new(r[1], r[1] + r[2])
			s.PlaybackRegion = NumberRange.new(r[1], r[1] + r[2])
			s.Looped = true
		else
			s.PlaybackRegion = NumberRange.new(r[1], r[1] + r[2])
		end
	else
		s.SoundId = var   -- a library sound
	end
	return s
end

-- play a role. at = a world point, a part or an attachment (3D) or nil (2D, the local player's own sound).
-- vol / pitch scale the role's own. Returns the Sound (nil when capped or on the server).
function M.Play(role: string, at: (Vector3 | Instance)?, vol: number?, pitch: number?): Sound?
	if not IS_CLIENT then return nil end
	local d = M.Roles[role]
	if not d then
		warn("[Sfx] unknown role " .. role)
		return nil
	end
	if (active[role] or 0) >= (d.cap or 3) or total >= MAX_VOICES then return nil end
	local n = #d.vars
	local i = rng:NextInteger(1, n)
	if n > 1 and i == last[role] then i = i % n + 1 end
	last[role] = i
	local var = d.vars[i]
	local s = M.Make(var)
	local pj = 0.04 * (d.pj or 1)
	s.Volume = d.vol * (vol or 1) * rng:NextNumber(0.9, 1.1)
	s.PlaybackSpeed = (pitch or 1) * rng:NextNumber(1 - pj, 1 + pj)
	s.SoundGroup = group(d.group)
	local holder: Instance? = nil
	if typeof(at) == "Vector3" then
		local a = Instance.new("Attachment")
		a.WorldPosition = at
		a.Parent = workspace.Terrain
		holder = a
		s.Parent = a
	elseif typeof(at) == "Instance" then
		s.Parent = at
	else
		s.Parent = SoundService
	end
	if at then
		local roll = d.roll or { 10, 110 }
		s.RollOffMode, s.RollOffMinDistance, s.RollOffMaxDistance = Enum.RollOffMode.InverseTapered, roll[1], roll[2]
	end
	active[role] = (active[role] or 0) + 1
	total += 1
	local r = SHEET_REGIONS[var]
	local len = (r and r[2] or 6) / math.max(s.PlaybackSpeed, 0.05)
	local done = false
	local function finish()
		if done then return end
		done = true
		active[role] -= 1
		total -= 1
		task.defer(function() (holder or s):Destroy() end)
	end
	s.Ended:Once(finish)
	task.delay(len + 0.5, finish)   -- a sound that never loads or is cut by its parent still frees its voice
	s:Play()
	return s
end

-- a looping piece of the sheet (SingLine, Drone, Heartbeat, Reef, DeepHum, CrystalHum, Whisper, Fizz). The caller owns
-- it: parent, Volume, Play / Stop, Destroy. Not counted in the voice caps (loops are few and long-lived).
function M.Loop(name: string, parent: Instance?, groupName: string?): Sound
	local s = M.Make(name)
	s.Volume = 0
	s.SoundGroup = group(groupName)
	s.Parent = parent or SoundService
	return s
end

-- ================================================================ haptics (F6)
local HAPTIC = {
	Tick = Enum.HapticEffectType.UIHover,
	Light = Enum.HapticEffectType.UIClick,
	Medium = Enum.HapticEffectType.GameplayCollision,
	Heavy = Enum.HapticEffectType.GameplayExplosion,
	Notify = Enum.HapticEffectType.UINotification,
}
local lastBuzz = 0

-- a short rumble on phones and gamepads that support it: Tick, Light, Medium, Heavy or Notify. Off with the
-- Vibration setting; at most one every 0.06 s.
function M.Buzz(kind: string)
	if not IS_CLIENT then return end
	local plr = Players.LocalPlayer
	if plr and plr:GetAttribute("Set_Vibration") == false then return end
	local now = os.clock()
	if now - lastBuzz < 0.06 then return end
	lastBuzz = now
	pcall(function()
		local h = Instance.new("HapticEffect")
		h.Type = HAPTIC[kind] or HAPTIC.Light
		h.Position = Vector3.new(0.5, 0.5, 0)
		h.Radius = 1
		h.Parent = workspace
		h:Play()
		task.delay(1.5, function() h:Destroy() end)   -- not inside Ended (destroying there crashed for others)
	end)
end

-- warm the sheet and the library sounds so the first sound of a session isn't late
if IS_CLIENT then
	task.spawn(function()
		local list = { M.Make("UiClick"), M.Make(M.HULL_WASH) }
		for _, d in M.Roles do
			for _, v in d.vars do
				if string.find(v, "^rbxassetid://") then table.insert(list, M.Make(v)) end
			end
		end
		pcall(function() game:GetService("ContentProvider"):PreloadAsync(list) end)
		for _, s in list do s:Destroy() end
	end)
end

-- self-check: every role's variants exist in the sheet (or are library ids)
for name, d in M.Roles do
	for _, v in d.vars do
		assert(SHEET_REGIONS[v] or string.find(v, "^rbxassetid://"), "[Sfx] " .. name .. " -> missing " .. v)
	end
end

return M
