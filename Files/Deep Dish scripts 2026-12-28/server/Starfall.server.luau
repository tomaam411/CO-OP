--!strict
-- Starfall (2026-12-06, vault "Game Feel Overhaul Plan" R4, canon lore: the Deep Dish is a fallen star's crater): on
-- some clear nights shooting stars cross the sky for 2 minutes, and one of them falls into the sea. Where it hits, a
-- glowing slick stays for 4 minutes: FishingConfig's "Starfall Slick" zone (Live = StarfallPos) draws the star fish
-- (Celestial Koi, Starwing Ray) to hooks in it, a real bite bonus; the first one landed ends it (one catcher per star).
-- Clients draw it all (StarfallFX.client).
-- ReplicatedStorage attributes: StarfallT (server time the shower starts), StarfallLand (when the star hits),
-- StarfallPos (Vector3 on the water while the slick lasts), StarfallEnd.
-- Studio: ServerStorage.StarfallDebug:Invoke(player?) starts one now, the star landing ~40 studs from that player.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")

local Biomes = require(RS:WaitForChild("Biomes")) :: any
local Ocean = require(RS:WaitForChild("OceanCore")) :: any

local CHANCE = 0.4                  -- of a clear night having one
local SHOWER = 120                  -- seconds of shooting stars
local FALL_AT = { 55, 85 }          -- seconds into the shower the star lands
local SLICK = 240                   -- seconds the slick lasts
local CLEAR = { Sunny = true, Calm = true, Cloudy = true, Windy = true }
local OK = { UltraShallow = true, Shallow = true, MidShallow = true }
local REACH = { 120, 420 }

local weather = RS:WaitForChild("Weather")
local world = workspace:WaitForChild("World")
local params = RaycastParams.new()
params.FilterType = Enum.RaycastFilterType.Include
params.FilterDescendantsInstances = { world }
local rng = Random.new()

local function night(): boolean
	local c = Lighting.ClockTime
	return c >= 20 or c < 3.5
end

-- open shallow water: nothing over the sea at the point and 20 studs round it
local function open(x: number, z: number): boolean
	for _, o in { Vector2.zero, Vector2.new(20, 0), Vector2.new(-20, 0), Vector2.new(0, 20), Vector2.new(0, -20) } do
		if workspace:Raycast(Vector3.new(x + o.X, Ocean.WATER_LEVEL + 150, z + o.Y), Vector3.new(0, -162, 0), params) then return false end
	end
	return OK[Biomes.At(x, z)] == true
end

local function pick(near: Player?, reach: { number }): Vector3?
	for _ = 1, 80 do
		local plrs = Players:GetPlayers()
		local p = near or plrs[rng:NextInteger(1, math.max(1, #plrs))]
		local root = p and p.Character and p.Character:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			local a, d = rng:NextNumber(0, math.pi * 2), rng:NextNumber(reach[1], reach[2])
			local x, z = root.Position.X + math.cos(a) * d, root.Position.Z + math.sin(a) * d
			if open(x, z) then return Vector3.new(x, Ocean.WATER_LEVEL, z) end
		end
	end
	return nil
end

local running = false
local function run(near: Player?, reach: { number }?)
	if running then return false end
	local at = pick(near, reach or REACH)
	if not at then return false end
	running = true
	local t0 = workspace:GetServerTimeNow()
	local land = t0 + (if near then 8 else rng:NextNumber(FALL_AT[1], FALL_AT[2]))
	RS:SetAttribute("StarfallAt", at)   -- where it will land (the clients aim the falling star at it): set first
	RS:SetAttribute("StarfallLand", land)
	RS:SetAttribute("StarfallT", t0)
	task.wait(land - workspace:GetServerTimeNow())
	RS:SetAttribute("StarfallPos", at)  -- the slick is live: the zone draws the star fish
	RS:SetAttribute("StarfallEnd", land + SLICK)
	task.wait(SLICK)
	RS:SetAttribute("StarfallPos", nil)
	running = false
	return true
end

-- self-check: the open-water test runs on this map, the timings fit inside the shower
assert(type(open(0, 0)) == "boolean" and FALL_AT[2] < SHOWER, "[Starfall] setup")

if RunService:IsStudio() then
	local dbg = Instance.new("BindableFunction")
	dbg.Name = "StarfallDebug"
	dbg.OnInvoke = function(p: Player?)
		task.spawn(run, p, { 30, 60 })
		return true
	end
	dbg.Parent = game:GetService("ServerStorage")
end

-- one roll per night, at a random hour inside it
local rolled = false
while true do
	task.wait(10)
	if not night() then
		rolled = false
	elseif not rolled and #Players:GetPlayers() > 0 then
		rolled = true
		if rng:NextNumber() < CHANCE then
			task.wait(rng:NextNumber(0, 200))
			if night() and CLEAR[weather:GetAttribute("State") or ""] then run(nil, nil) end
		end
	end
end
