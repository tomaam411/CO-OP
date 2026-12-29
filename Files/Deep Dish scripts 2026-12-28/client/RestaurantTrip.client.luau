--!strict
-- RestaurantTrip (2026-11-28, vault "Restaurant Interiors"; the user: "make a custom animation when entering the
-- restaurant, same goes when exiting"). RestaurantDoors.server starts a trip with attributes on the character
-- (TripKind "in"/"out", TripT = server time, TripWalk, TripTo) and moves the character COVER s later.
-- Hand-animated like the boat bell: KEYS are an animator's poses at uneven times (Catmull-Rom), with springs on top
-- so the torso, the head and each arm arrive one after another.
--  * Every client poses every tripping character: an anticipation dip with a look up at the door, a reach, palms on
--    the leaves, a two-handed shove that throws them open (DoorSwing), the hands following them apart into the glowing
--    doorway; out the other side the body straightens
--    past upright, the arms swing back past rest, a glance round and a settle.
--  * The local player also walks into the doorway (MoveTo); the doorway's orange glow and a blur fill the screen while
--    the camera pushes in. On arrival the camera turns to look the way the character faces, the glow clears, the FOV
--    springs back with a little overshoot and the character walks on a few steps.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local RS = game:GetService("ReplicatedStorage")
local R6Pose = require(RS:WaitForChild("R6Pose")) :: any

-- the move happens TripCover s in (RestaurantDoors.server: 0.8 in, 1.15 out), under the full glow. KEYS are timed for a
-- move at KEY_MOVE: before it they are stretched to the trip's cover, after it they run as keyed.
local KEY_MOVE = 0.8
local function coverOf(ch: Model): number
	local c = ch:GetAttribute("TripCover")
	return if type(c) == "number" then c else KEY_MOVE
end
local function keyTime(t: number, cover: number): number
	return if t < cover then t * KEY_MOVE / cover else t - cover + KEY_MOVE
end

-- ------------------------------------------------------------------ the animation
-- t (s) | right hand target (torso space: +X right, +Y up, -Z forward; the left mirrors it) | lean (deg, + forward) |
-- bounce (studs) | head pitch (deg, + down) | head turn (deg)
type Key = { t: number, hand: Vector3, lean: number, bounce: number, hp: number, hy: number }
local function K(t, x, y, z, lean, bounce, hp, hy): Key
	return { t = t, hand = Vector3.new(x, y, z), lean = lean, bounce = bounce, hp = hp, hy = hy }
end
-- 2026-11-30 (the user: "rework the door opening animation"): a real two-handed shove, timed with DoorSwing's leaves.
-- Key 0.31 = 0.45 s real (TripCover 1.15 stretches the keys before KEY_MOVE by 1.44): the palms land on the leaves
-- just after DoorSwing's latch gives (PUSH_MIN 0.40; measured in Play: hands at the leaf 0.42-0.49 s, never sunk into a
-- shut one); the shove lands as it flings them (SHOVE_T); the hands follow the leaves apart.
local KEYS: { Key } = {
	K(0.00, 1.50, -1.50,  0.00,   0,  0.00,   0,  0),   -- rest
	K(0.10, 1.60, -1.35,  0.45,  -4, -0.08,  -8,  0),   -- anticipation: rock back, dip, look up at the door, arms back
	K(0.24, 1.30, -0.15, -1.55,   5,  0.03,  -2,  0),   -- the reach: hands come up to the leaves
	K(0.31, 1.22,  0.10, -1.75,   8, -0.02,   4,  0),   -- contact: palms on the leaves, the latch gives
	K(0.38, 1.20,  0.30, -2.15,  17, -0.08,  11,  0),   -- the shove: arms drive out straight, shoulders in, head down
	K(0.52, 1.55,  0.05, -2.05,  19, -0.05,  -3,  0),   -- follow-through: the leaves fly, the hands part after them, look up into the glow
	K(0.80, 1.65, -0.40, -1.55,  13, -0.03,   2,  0),   -- into the doorway (covered; the move happens here)
	K(0.96, 1.30, -0.50, -1.40,   7,  0.02,   4,  0),   -- through: the arms come down
	K(1.16, 1.65, -1.20,  0.70,  -6,  0.07,  -9,  9),   -- straighten past upright, arms swing back past rest, look round
	K(1.42, 1.50, -1.55, -0.15,   2, -0.02,   3, -7),   -- settle, glance the other way
	K(1.70, 1.50, -1.50,  0.00,   0,  0.00,   0,  0),   -- rest
}
local TRIP_END = KEYS[#KEYS].t
local BODY_TAIL = 0.5   -- s after the keys while the springs settle
local LEAD = 0.05       -- key s the left hand trails the right (the second leaf goes a beat later too)

-- springs (stiffness 1/s², damping 1/s): later parts are softer, so they arrive later and overshoot more
local ARM_K, ARM_D = 320, 18
local ARM2_K, ARM2_D = 240, 14   -- the left arm trails the right
local TORSO_K, TORSO_D = 230, 15
local HEAD_K, HEAD_D = 150, 10

-- ------------------------------------------------------------------ helpers
local rad = math.rad
local function smooth(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

-- non-uniform Catmull-Rom over KEYS for one channel
local function sample(t: number, get: (Key) -> any): any
	local n = #KEYS
	if t <= KEYS[1].t then return get(KEYS[1]) end
	if t >= KEYS[n].t then return get(KEYS[n]) end
	local i = 1
	while KEYS[i + 1].t < t do i += 1 end
	local k0, k1 = KEYS[math.max(i - 1, 1)], KEYS[i]
	local k2, k3 = KEYS[i + 1], KEYS[math.min(i + 2, n)]
	local p1, p2 = get(k1), get(k2)
	local m1 = (get(k2) - get(k0)) / math.max(k2.t - k0.t, 1e-3)
	local m2 = (get(k3) - get(k1)) / math.max(k3.t - k1.t, 1e-3)
	local h = k2.t - k1.t
	local s = (t - k1.t) / h
	local s2, s3 = s * s, s * s * s
	return p1 * (2 * s3 - 3 * s2 + 1) + m1 * h * (s3 - 2 * s2 + s) + p2 * (-2 * s3 + 3 * s2) + m2 * h * (s3 - s2)
end

type Spring = { x: Vector3, v: Vector3 }
local function spring(s: Spring, target: Vector3, k: number, d: number, dt: number)
	s.v += ((target - s.x) * k - s.v * d) * dt
	s.x += s.v * dt
end

-- a rotation given in torso space, as the Transform of a joint hung from the torso (Transform sits in C0's frame)
local function jointRot(m: Motor6D, r: CFrame): CFrame
	local c = m.C0.Rotation
	return c:Inverse() * r * c
end

-- self-check: the keys start and end at rest, in time order
do
	for i = 2, #KEYS do assert(KEYS[i].t > KEYS[i - 1].t, "[RestaurantTrip] KEYS out of order") end
	assert(sample(TRIP_END, function(k) return k.lean end) == 0 and sample(0, function(k) return k.hand end) == KEYS[1].hand,
		"[RestaurantTrip] the trip does not start and end at rest")
end

-- ------------------------------------------------------------------ every tripping character's pose
type State = { tripT: number, torso: Spring, head: Spring, rh: Spring, lh: Spring }
local states: { [Model]: State } = {}

local function pose(ch: Model, s: State, t: number, dt: number)   -- t = key time
	local hrp, torso = ch:FindFirstChild("HumanoidRootPart"), ch:FindFirstChild("Torso")
	local rj = hrp and hrp:FindFirstChild("RootJoint")
	local rs = torso and torso:FindFirstChild("Right Shoulder")
	local ls = torso and torso:FindFirstChild("Left Shoulder")
	local neck = torso and torso:FindFirstChild("Neck")
	if not (hrp and hrp:IsA("BasePart") and torso and rj and rj:IsA("Motor6D") and rs and rs:IsA("Motor6D")
		and ls and ls:IsA("Motor6D")) then return end
	local keyed = t < TRIP_END
	local tk = math.min(t, TRIP_END)
	local hand = sample(tk, function(k) return k.hand end) :: Vector3
	local body = keyed and Vector3.new(sample(tk, function(k) return k.lean end), sample(tk, function(k) return k.bounce end), 0)
		or Vector3.zero
	local look = keyed and Vector3.new(sample(tk, function(k) return k.hp end), sample(tk, function(k) return k.hy end), 0)
		or Vector3.zero
	spring(s.torso, body, TORSO_K, TORSO_D, dt)
	spring(s.head, look + Vector3.new(-s.torso.v.X * 0.04, 0, 0), HEAD_K, HEAD_D, dt)   -- the head lags the lean
	local hand2 = sample(math.max(tk - LEAD, 0), function(k) return k.hand end) :: Vector3
	spring(s.rh, hand, ARM_K, ARM_D, dt)
	spring(s.lh, Vector3.new(-hand2.X, hand2.Y, hand2.Z), ARM2_K, ARM2_D, dt)

	-- torso: lean about the hips plus the bounce; the legs turned back so the walk keeps its feet
	local rootCF = hrp.CFrame
	local torsoCF = rootCF * rj.C0 * rj.Transform * rj.C1:Inverse()
	local tr = s.torso.x
	local hips = rootCF.Position - rootCF.UpVector
	local rot = rootCF.Rotation * CFrame.Angles(-rad(tr.X), 0, 0) * rootCF.Rotation:Inverse()
	local before = torsoCF
	torsoCF = CFrame.new(hips + rootCF.UpVector * tr.Y) * rot * CFrame.new(-hips) * torsoCF
	rj.Transform = (rootCF * rj.C0):Inverse() * torsoCF * rj.C1
	local back = before.Rotation:Inverse() * rot:Inverse() * before.Rotation
	for _, name in { "Right Hip", "Left Hip" } do
		local hip = torso:FindFirstChild(name)
		if hip and hip:IsA("Motor6D") then hip.Transform = jointRot(hip, back) * hip.Transform end
	end
	if neck and neck:IsA("Motor6D") then
		neck.Transform = jointRot(neck, CFrame.Angles(-rad(s.head.x.X), rad(s.head.x.Y), 0)) * neck.Transform
	end

	-- both arms, blended over the walk / idle animation's arms at the start and the end
	-- blend in over 0.2 key s: 0.1 snapped walking arms into the anticipation at ~18 deg/frame (measured 2026-11-30)
	local w = smooth(t / 0.2) * (1 - smooth((t - 1.45) / 0.25))
	if w > 0.001 then
		R6Pose.aimArm(torsoCF, rs, torsoCF:PointToWorldSpace(s.rh.x), w, nil, true)
		R6Pose.aimArm(torsoCF, ls, torsoCF:PointToWorldSpace(s.lh.x), w, nil, true)
	end
end

RunService.PreSimulation:Connect(function(dt: number)
	dt = math.clamp(dt, 1 / 240, 0.05)
	local now = workspace:GetServerTimeNow()
	for _, plr in Players:GetPlayers() do
		local ch = plr.Character
		local tt = ch and ch:GetAttribute("TripT")
		if not ch or typeof(tt) ~= "number" then continue end
		local t = keyTime(now - tt, coverOf(ch))
		if t < 0 or t > TRIP_END + BODY_TAIL then
			states[ch] = nil
			continue
		end
		local s = states[ch]
		if not s or s.tripT ~= tt then
			local z = function(x: Vector3): Spring return { x = x, v = Vector3.zero } end
			s = { tripT = tt, torso = z(Vector3.zero), head = z(Vector3.zero), rh = z(KEYS[1].hand),
				lh = z(Vector3.new(-KEYS[1].hand.X, KEYS[1].hand.Y, KEYS[1].hand.Z)) }
			states[ch] = s
		end
		local ok, err = pcall(pose, ch, s :: State, t, dt)
		if not ok then warn("[RestaurantTrip] " .. tostring(err)) end
	end
	for ch in states do
		if not ch.Parent then states[ch] = nil end
	end
end)

-- ------------------------------------------------------------------ the local player's walk, glow and camera
local player = Players.LocalPlayer
local cam = workspace.CurrentCamera

local Controls = require(game:GetService("ReplicatedStorage"):WaitForChild("Controls")) :: any

local gui = Instance.new("ScreenGui")
gui.Name, gui.IgnoreGuiInset, gui.ResetOnSpawn, gui.DisplayOrder, gui.Enabled = "RestaurantTrip", true, false, 60, false
local cover = Instance.new("Frame")
cover.Size, cover.BorderSizePixel, cover.BackgroundTransparency = UDim2.fromScale(1, 1), 0, 1
cover.BackgroundColor3 = Color3.new(1, 1, 1)
local grad = Instance.new("UIGradient")   -- the doorway's glow: bright amber in the middle, ember at the edges
grad.Rotation = 90
grad.Color = ColorSequence.new({ ColorSequenceKeypoint.new(0, Color3.fromRGB(130, 52, 14)),
	ColorSequenceKeypoint.new(0.5, Color3.fromRGB(255, 172, 64)), ColorSequenceKeypoint.new(1, Color3.fromRGB(130, 52, 14)) })
grad.Parent = cover
cover.Parent = gui
gui.Parent = player:WaitForChild("PlayerGui")
local blur = Instance.new("BlurEffect")
blur.Name, blur.Size, blur.Enabled = "RestaurantTripBlur", 0, false
blur.Parent = Lighting

type Trip = { tripT: number, cover: number, start: Vector3, fov0: number, stopped: boolean, arrived: number?, fov: Spring }
local cur: Trip? = nil
local FOV_PUSH = 10

local function finish()
	local c = cur :: Trip
	cur = nil
	gui.Enabled, blur.Enabled, blur.Size = false, false, 0
	cover.BackgroundTransparency = 1
	cam.FieldOfView = c.fov0
	Controls.Hold("Trip", false)
end

RunService.RenderStepped:Connect(function(dt: number)
	dt = math.min(dt, 1 / 20)
	local ch = player.Character
	local hum = ch and ch:FindFirstChildOfClass("Humanoid")
	local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
	local tt = ch and ch:GetAttribute("TripT")
	if not (ch and hum and hrp and hrp:IsA("BasePart")) then
		if cur then finish() end
		return
	end
	if typeof(tt) == "number" and (not cur or cur.tripT ~= tt) and workspace:GetServerTimeNow() - tt < coverOf(ch) then
		if cur then finish() end
		cur = { tripT = tt, cover = coverOf(ch), start = hrp.Position, fov0 = cam.FieldOfView, stopped = false,
			arrived = nil, fov = { x = Vector3.zero, v = Vector3.zero } }
		Controls.Hold("Trip", true)
		local walk = ch:GetAttribute("TripWalk")
		if typeof(walk) == "Vector3" then hum:MoveTo(walk) end
		gui.Enabled, blur.Enabled = true, true
	end
	local c = cur
	if not c then return end
	local t = workspace:GetServerTimeNow() - c.tripT
	local alpha: number
	if not c.arrived then
		if t >= c.cover - 0.05 and not c.stopped then   -- stop the walk-in: after the move it would walk back
			c.stopped = true
			hum:MoveTo(hrp.Position)
		end
		alpha = smooth((t - (c.cover - 0.38)) / 0.36)   -- full just before the move; out, the door swings first
		local push = if player:GetAttribute("Set_ReduceMotion") == true then 0 else FOV_PUSH   -- GameSettings
		cam.FieldOfView = c.fov0 - push * smooth(t / c.cover)
		if (hrp.Position - c.start).Magnitude > 40 then   -- moved (the rooms are 400 studs down)
			c.arrived = os.clock()
			c.fov.x = Vector3.new(if player:GetAttribute("Set_ReduceMotion") == true then 0 else -FOV_PUSH, 0, 0)
			local on = ch:GetAttribute("TripTo")
			if typeof(on) == "Vector3" then hum:MoveTo(on) end
			local look = hrp.CFrame.LookVector
			local head = hrp.Position + Vector3.new(0, 1.5, 0)
			cam.CFrame = CFrame.lookAt(head - look * 10 + Vector3.new(0, 3, 0), head + look * 4)   -- the default camera keeps the direction
		elseif t > c.cover + 2.5 then                     -- the server refused the move (died, seated): just clear
			c.arrived = os.clock() - 0.12
		end
	else
		local since = os.clock() - c.arrived
		alpha = 1 - smooth((since - 0.12) / 0.5)
		spring(c.fov, Vector3.zero, 60, 9, dt)              -- back out with a little overshoot
		cam.FieldOfView = c.fov0 + c.fov.x.X
		if since > 1.3 then
			finish()
			return
		end
	end
	cover.BackgroundTransparency = 1 - alpha
	blur.Size = 16 * alpha
end)
