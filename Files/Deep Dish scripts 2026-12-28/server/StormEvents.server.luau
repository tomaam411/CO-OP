-- StormEvents: the rare events at sea (tornado, hurricane, maelstrom, rogue wave, lightning squall), one at a time.
-- The server rolls when, what and where (WeatherConfig.Events) and writes it ONCE to attributes of ReplicatedStorage.Weather;
-- from those and the server time everybody works out the same event for its whole life (see Disasters). Drawn by DisasterFX.
-- Only a squall's strikes are published as they come: StrikePos + StrikeT, Disasters.WARN seconds before they land.
-- Test: Weather.ForceEvent = "Tornado" / "Hurricane" / "Maelstrom" / "RogueWave" / "Squall", Weather.ClearEvent = true (dies down).
local RS = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local weather = RS:WaitForChild("Weather")
local Ocean = require(RS:WaitForChild("OceanCore"))
local Disasters = require(RS:WaitForChild("Disasters"))
local EVENTS = require(RS:WaitForChild("WeatherConfig")).Events
local Rect = require(RS:WaitForChild("VoidZone")).Rect
local Economy = require(game:GetService("ServerScriptService"):WaitForChild("Economy"))
local events = RS:WaitForChild("WeatherEvents")
local lightningRemote = events:WaitForChild("Lightning")
local lightningServer = events:WaitForChild("LightningServer")
local rng = Random.new()

-- one line in the corner as it begins, in the words of the old hands
local WORDS = {
	Tornado = "The cloud is reaching down to the sea.",
	Hurricane = "The glass is falling. A great storm is making up.",
	Maelstrom = "Out there the sea has begun to turn.",
	RogueWave = "The sea is drawing breath. Put your bow to it.",
	Squall = "The masts are humming. Lightning on its way.",
}

local function rand(r) return rng:NextNumber(r[1], r[2]) end

local world = workspace:WaitForChild("World")
for _, isl in world:WaitForChild("Islands"):GetChildren() do   -- a new island must get its circle in Disasters.SAFE
	local p, covered = isl:GetPivot().Position, false
	if isl:IsA("Model") then p = (isl:GetBoundingBox()).Position end
	for _, c in Disasters.SAFE do
		if (Vector2.new(p.X - c.x, p.Z - c.z)).Magnitude < c.r then covered = true end
	end
	if not covered then warn("[StormEvents] no safe circle over " .. isl.Name) end
end

local rp = RaycastParams.new()
rp.FilterType = Enum.RaycastFilterType.Include
rp.FilterDescendantsInstances = {world, workspace:FindFirstChild("Baseplate")}
rp.IgnoreWater = true
local function deepAt(x, z, depth)
	return workspace:Raycast(Vector3.new(x, 200, z), Vector3.new(0, -200 - depth, 0), rp) == nil
end
local function clearAt(x, z, cfg)
	if x < Rect.MinX + 150 or x > Rect.MaxX - 150 or z < Rect.MinZ + 150 or z > Rect.MaxZ - 150 then return false end
	for _, c in Disasters.SAFE do
		if (Vector2.new(x - c.x, z - c.z)).Magnitude < c.r + cfg.Clear then return false end
	end
	return deepAt(x, z, cfg.Depth)
end

local function rootsNow()
	local list = {}
	for _, p in Players:GetPlayers() do
		local r = p.Character and p.Character:FindFirstChild("HumanoidRootPart")
		if r then table.insert(list, r.Position) end
	end
	return list
end

-- a start, a course and a life that keep off every island and begin well away from everyone; nil when there is none
local function plan(kind, cfg)
	local roots = rootsNow()
	local wander = Disasters.LIFE[kind].wander
	for try = 1, 600 do
		if try % 40 == 0 then task.wait() end
		local target = #roots > 0 and roots[rng:NextInteger(1, #roots)] or Vector3.zero
		local a, d = rng:NextNumber(0, math.pi * 2), rand(cfg.Ring) * math.max(1, try / 300)   -- no room nearby: look further out
		local start = Vector3.new(target.X + math.cos(a) * d, 0, target.Z + math.sin(a) * d)
		local ok = clearAt(start.X, start.Z, cfg)
		for _, r in roots do
			if (Vector2.new(r.X - start.X, r.Z - start.Z)).Magnitude < cfg.Ring[1] * 0.8 then ok = false end
		end
		if ok then
			-- it comes by the player it was rolled on (by any other course when land is in the way), the wave straight at them
			local wide = math.min(0.7 + try / 80, math.pi)
			local off = kind == "RogueWave" and 0 or rng:NextNumber(-wide, wide)
			local vel = Vector3.new(-math.cos(a + off), 0, -math.sin(a + off)) * math.max(rand(cfg.Speed), 0.001)
			local seed, dur = rng:NextInteger(1, 200), rand(cfg.Duration)
			if kind ~= "RogueWave" and wander + cfg.Speed[2] > 0 then   -- (the wave dies by itself where it meets a shore)
				for age = 0, dur, 12 do
					local x, z = Disasters.PathAt(kind, start, vel, seed, age)
					if not clearAt(x, z, cfg) then ok = false break end
				end
			end
			if ok then return start, vel, seed, dur end
		end
	end
	return nil
end

local current = nil     -- the kind's settings while an event runs
local nextBolt = 0
local strike = nil      -- {pos, t} of a warned strike

local function start(kind)
	local cfg = EVENTS.Kinds[kind]
	local pos, vel, seed, dur = plan(kind, cfg)
	if not pos then warn("[StormEvents] no free water for a " .. kind) return end
	weather:SetAttribute("EventA", pos)
	weather:SetAttribute("EventV", vel)
	weather:SetAttribute("EventR", rand(cfg.Radius))
	weather:SetAttribute("EventSeed", seed)
	weather:SetAttribute("EventDur", dur)
	weather:SetAttribute("EventT0", Ocean.Now())
	weather:SetAttribute("EventKind", kind)
	current, nextBolt = cfg, 0
	print(string.format("[StormEvents] %s at (%.0f, %.0f) for %.0f s", kind, pos.X, pos.Z, dur))
	for _, p in Players:GetPlayers() do
		Economy.Notify(p, {Kind = "Bell", Good = true, Title = WORDS[kind], Lines = {}})
	end
end

local function finish()
	weather:SetAttribute("EventKind", "")
	weather:SetAttribute("StrikeT", nil)
	weather:SetAttribute("StrikePos", nil)
	current, strike = nil, nil
end

-- a point inside the squall: often the mast of a boat out there, else open water, never land
local function aim(S)
	if rng:NextNumber() < EVENTS.Kinds.Squall.Mast then
		local hit = {}
		for _, b in workspace:WaitForChild("Boats"):GetChildren() do
			local root = b:IsA("Model") and b.PrimaryPart
			if root and (Vector2.new(root.Position.X - S.x, root.Position.Z - S.z)).Magnitude < S.r then table.insert(hit, root.Position) end
		end
		if #hit > 0 then
			local p = hit[rng:NextInteger(1, #hit)]
			if deepAt(p.X, p.Z, 6) then return Vector3.new(p.X, 0, p.Z) end
		end
	end
	for _ = 1, 8 do
		local a, d = rng:NextNumber(0, math.pi * 2), S.r * math.sqrt(rng:NextNumber())
		local x, z = S.x + math.cos(a) * d, S.z + math.sin(a) * d
		if deepAt(x, z, 6) then return Vector3.new(x, 0, z) end
	end
	return nil
end

local function bolt(p)
	local seed = rng:NextInteger(1, 1000000000)
	lightningRemote:FireAllClients(p, seed)
	return seed
end

-- the dice, by the weather's row of a {Any = ..} table
local function byWeather(t)
	return t[weather:GetAttribute("State") or ""] or t.Any
end
local function roll()
	if rng:NextNumber() >= byWeather(EVENTS.Chance) then return nil end
	local total = 0
	for _, c in EVENTS.Kinds do total += byWeather(c.Weight) end
	local r = rng:NextNumber(0, total)
	for name, c in EVENTS.Kinds do
		local w = byWeather(c.Weight)
		r -= w
		if w > 0 and r <= 0 then return name end
	end
	return nil
end

weather:SetAttribute("ForceEvent", "")
weather:SetAttribute("ClearEvent", false)
finish()
local nextRoll = os.clock() + EVENTS.RollEvery

while true do
	local now, T = os.clock(), Ocean.Now()
	local force = weather:GetAttribute("ForceEvent") or ""
	if force ~= "" then
		weather:SetAttribute("ForceEvent", "")
		if not current and EVENTS.Kinds[force] then start(force) end
	elseif not current and now >= nextRoll then
		nextRoll = now + EVENTS.RollEvery
		-- never into the still water of the Leviathan's coming
		if #Players:GetPlayers() > 0 and (workspace:GetAttribute("StillWaterEnds") or 0) < T then
			local kind = roll()
			if kind then start(kind) end
		end
	end
	if current then
		local kind = weather:GetAttribute("EventKind")
		local age = T - weather:GetAttribute("EventT0")
		if weather:GetAttribute("ClearEvent") then
			weather:SetAttribute("EventDur", math.min(weather:GetAttribute("EventDur"), age + Disasters.LIFE[kind].fade))
		end
		local S = Disasters.Get()
		if age >= weather:GetAttribute("EventDur") then
			nextRoll = now + EVENTS.Gap
			finish()
		elseif kind == "Hurricane" and S.s > 0.3 and now >= nextBolt then
			nextBolt = now + rand(current.BoltEvery)
			local a, d = rng:NextNumber(0, math.pi * 2), S.r * rng:NextNumber(0.2, 0.7)
			bolt(Vector3.new(S.x + math.cos(a) * d, 0, S.z + math.sin(a) * d))
		elseif kind == "Squall" then
			if strike and T >= strike.t then
				lightningServer:Fire(strike.pos, bolt(strike.pos))
				strike = nil
			elseif not strike and S.s > 0.3 and now >= nextBolt then
				nextBolt = now + rand(current.BoltEvery)
				local p = aim(S)
				if p then
					strike = {pos = p, t = T + Disasters.WARN}
					weather:SetAttribute("StrikePos", p)
					weather:SetAttribute("StrikeT", strike.t)
				end
			end
		end
	end
	weather:SetAttribute("ClearEvent", false)
	task.wait(0.1)
end
