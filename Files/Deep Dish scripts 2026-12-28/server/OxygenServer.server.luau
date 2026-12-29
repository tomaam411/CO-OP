--!strict
-- OxygenServer: breath for free diving (vault "Swimming & Underwater System"; V2 brief "a reasonable breath limit").
-- Server-authoritative: with the head under the drawn sea (OceanCore waves) the Player attribute Oxygen (0..1) drains
-- over BREATH seconds; with the head out (or seated on a boat) it refills in REFILL seconds. Empty = drowning: the
-- Humanoid takes DROWN_DPS damage per second until you surface. OxygenGauge (client) draws it.
local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local Ocean = require(RS:WaitForChild("OceanCore")) :: any
local CaveWater = require(RS:WaitForChild("CaveWater")) :: any

local BREATH = 55        -- s of breath from full
local REFILL = 3.5       -- s from empty to full at the surface
local DROWN_DPS = 12     -- damage per second with no air left
local RATE = 0.2         -- s between checks
local HEAD_UNDER, HEAD_OUT = 0.9, 0.35   -- the head goes under this far below the surface, and is out again above this (chop in a storm is not a dive)
RS:SetAttribute("BreathSeconds", BREATH)   -- OxygenGauge shows the seconds of air left

-- The exact value lives here; the attribute is the rounded copy for the client. (Reading the rounded attribute back
-- each tick, as this did, lost every step: a tick takes 0.0036 and that rounds straight back up to 1.00, so the
-- breath never went down at all.)
local air: { [Player]: number } = setmetatable({}, { __mode = "k" }) :: any
local wasUnder: { [Player]: boolean } = setmetatable({}, { __mode = "k" }) :: any

while true do
	task.wait(RATE)
	for _, p in Players:GetPlayers() do
		local char = p.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		local head = char and char:FindFirstChild("Head")
		local oxygen = air[p] or 1
		if hum and head and head:IsA("BasePart") and hum.Health > 0 then
			local pos = head.Position
			local under = not hum.SeatPart and pos.Y < CaveWater.SwimSurface(pos) - (wasUnder[p] and HEAD_OUT or HEAD_UNDER)
			wasUnder[p] = under
			if under then
				oxygen = math.max(0, oxygen - RATE / BREATH)
				if oxygen <= 0 then hum:TakeDamage(DROWN_DPS * RATE) end
			else
				oxygen = math.min(1, oxygen + RATE / REFILL)
			end
		else
			oxygen = 1   -- dead / respawning: full breath on the next life
		end
		air[p] = oxygen
		local q = math.floor(oxygen * 100 + 0.5) / 100
		if p:GetAttribute("Oxygen") ~= q then p:SetAttribute("Oxygen", q) end
	end
end
