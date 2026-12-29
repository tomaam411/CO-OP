--!strict
-- StormSpray (2026-12-06, vault "Game Feel Overhaul Plan" V6): in Thunder and Ultra Storm, white spray streaks are torn
-- off the wave crests around you and blown downwind. Sampled points near the camera; a point emits only where the sea
-- really peaks (higher than a step up- and downwind) and nothing stands on it. Above the water only; fewer on Low.
-- The lightning's light on the sea is in WeatherFX.
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Ocean = require(RS:WaitForChild("OceanCore")) :: any
local FxQ = require(RS:WaitForChild("FxQuality")) :: any
local Tex = require(RS:WaitForChild("RodFX"):WaitForChild("Textures")) :: any

local STORMY = { Gale = true, Thunder = true, UltraStorm = true }
local RING = { 20, 110 }   -- studs from the camera
local TRIES = 5            -- sampled points per tick at full quality
local TICK = 0.08
local POOL = 6

local weather = RS:WaitForChild("Weather")
local world = workspace:WaitForChild("World")
local landRay = RaycastParams.new()
landRay.FilterType = Enum.RaycastFilterType.Include
landRay.FilterDescendantsInstances = { world }
local rng = Random.new()

local pool: { { a: Attachment, pe: ParticleEmitter } } = {}
for i = 1, POOL do
	local a = Instance.new("Attachment")
	a.Name = "StormSpray"
	a.Parent = workspace.Terrain
	local pe = Instance.new("ParticleEmitter")
	pe.Texture = "rbxassetid://" .. Tex.KitStreak
	pe.Color = ColorSequence.new(Color3.fromRGB(245, 250, 255), Color3.fromRGB(196, 212, 222))
	pe.LightEmission, pe.LightInfluence = 0.25, 0.7
	pe.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(0.3, 0.45), NumberSequenceKeypoint.new(1, 0.12) })
	pe.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.15), NumberSequenceKeypoint.new(1, 1) })
	pe.Lifetime = NumberRange.new(0.45, 0.85)
	pe.Acceleration = Vector3.new(0, -22, 0)
	pe.Orientation = Enum.ParticleOrientation.VelocityParallel
	pe.Squash = NumberSequence.new(-1.4)
	pe.EmissionDirection = Enum.NormalId.Top
	pe.SpreadAngle = Vector2.new(10, 10)
	pe.Rate = 0
	pe.Parent = a
	pool[i] = { a = a, pe = pe }
end
local nextSlot = 1

-- a crest: the sea here is above sea level and above a step up- and downwind
local function crest(p: Vector3, along: Vector3): (boolean, number)
	local h = Ocean.SurfaceAt(p)
	if h <= Ocean.WATER_LEVEL then return false, h end
	return h > Ocean.SurfaceAt(p + along * 3) and h > Ocean.SurfaceAt(p - along * 3), h
end

local acc = 0
RunService.Heartbeat:Connect(function(dt: number)
	acc += dt
	if acc < TICK then return end
	acc = 0
	local cam = workspace.CurrentCamera
	if not cam then return end
	local cp = cam.CFrame.Position
	if not STORMY[weather:GetAttribute("State") or ""] and Ocean.GetStorm(cp.X, cp.Z) < 0.3 then return end
	if cp.Y < Ocean.SurfaceAt(cp) then return end
	local wind = Ocean.GetWindAt(cp)
	local w = Vector3.new(wind.X, 0, wind.Z)
	if w.Magnitude < 1 then return end
	local along = w.Unit
	local speed = math.clamp(w.Magnitude * 0.7, 12, 42)
	for _ = 1, math.max(1, math.floor(TRIES * FxQ.Scale() + 0.5)) do
		local a, d = rng:NextNumber(0, math.pi * 2), rng:NextNumber(RING[1], RING[2])
		local p = Vector3.new(cp.X + math.cos(a) * d, 0, cp.Z + math.sin(a) * d)
		local ok, h = crest(p, along)
		if ok and not workspace:Raycast(Vector3.new(p.X, h + 40, p.Z), Vector3.new(0, -40.5, 0), landRay) then
			local slot = pool[nextSlot]
			nextSlot = nextSlot % POOL + 1
			local up = (along + Vector3.new(0, 0.35, 0)).Unit   -- the emitter's +Y: downwind, lifting a little
			local right = up:Cross(Vector3.yAxis).Unit
			slot.a.WorldCFrame = CFrame.fromMatrix(Vector3.new(p.X, h + 0.25, p.Z), right, up)
			slot.pe.Speed = NumberRange.new(speed * 0.7, speed)
			slot.pe:Emit(rng:NextInteger(2, 4))
		end
	end
end)

-- self-check: the emitter frame points its +Y downwind and up
do
	local along = Vector3.new(1, 0, 0)
	local up = (along + Vector3.new(0, 0.35, 0)).Unit
	local cf = CFrame.fromMatrix(Vector3.zero, up:Cross(Vector3.yAxis).Unit, up)
	assert(cf.UpVector:Dot(along) > 0.9 and cf.UpVector.Y > 0, "[StormSpray] frame")
end
