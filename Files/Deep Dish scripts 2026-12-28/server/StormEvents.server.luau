-- StormEvents: vzácné události na moři. Zatím HURIKÁN s vodní smrští (tornádem) uprostřed.
--  * vzniká jen nad hlubokou vodou daleko od ostrovů (WeatherConfig.Events.Hurricane)
--  * pomalu putuje po větru, ostrovům se vyhýbá
--  * uvnitř: krouživý vítr až 70 studs/s, větší vlny + obří vlny (swell), hustý déšť, blesky
--  * stav je v atributech ReplicatedStorage.Weather (HurricaneActive, HurricanePos, ...) -> OceanCore, klienti
-- Testování: ReplicatedStorage.Weather.ForceHurricane = true (na serveru) -> hurikán hned vznikne.
local RS = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local weather = RS:WaitForChild("Weather")
local Ocean = require(RS:WaitForChild("OceanCore"))
local EVENTS = require(RS:WaitForChild("WeatherConfig")).Events
local CFG = EVENTS.Hurricane
local FADE_OUT = 40   -- = OceanCore HURRICANE_FADE_OUT (s)
-- Admin panel: ForceTornado = true -> a lone waterspout (Events.Tornado overrides); ClearStorm = true -> the storm fades out.
local events = RS:WaitForChild("WeatherEvents")
local lightningRemote = events:WaitForChild("Lightning")
local lightningServer = events:WaitForChild("LightningServer")
local rng = Random.new()
local STORMY = {Gale = true, Rain = true, Thunder = true, UltraStorm = true}

local function rand(r) return rng:NextNumber(r[1], r[2]) end
local function smooth(f) f = math.clamp(f, 0, 1) return f * f * (3 - 2 * f) end

-- středy ostrovů (z World): IslandCenters + průměr dílů každého ostrova
local islands = {}
local world = workspace:WaitForChild("World")
local ic = world:FindFirstChild("IslandCenters")
if ic then
	for _, p in ipairs(ic:GetDescendants()) do
		if p:IsA("BasePart") then table.insert(islands, Vector3.new(p.Position.X, 0, p.Position.Z))
		elseif p:IsA("Attachment") then table.insert(islands, Vector3.new(p.WorldPosition.X, 0, p.WorldPosition.Z)) end
	end
end
local lands = world:GetChildren()   -- the far islands (World.Islands.<Id>) count one by one, not as their folder
local far = world:FindFirstChild("Islands")
for _, isl in ipairs(far and far:GetChildren() or {}) do table.insert(lands, isl) end
for _, isl in ipairs(lands) do
	if (isl.Name:match("Island") or isl.Parent == far) and isl.Name ~= "IslandCenters" and isl.Name ~= "IslandRocks" and isl ~= far then
		local sum, n = Vector3.zero, 0
		for _, d in ipairs(isl:GetDescendants()) do
			if d:IsA("BasePart") then sum += d.Position; n += 1 end
		end
		if n > 0 then table.insert(islands, Vector3.new(sum.X / n, 0, sum.Z / n)) end
	end
end

local rp = RaycastParams.new()
rp.FilterType = Enum.RaycastFilterType.Include
rp.FilterDescendantsInstances = {world, workspace:FindFirstChild("Baseplate")}
rp.IgnoreWater = true
local function depthAt(x, z)
	local hit = workspace:Raycast(Vector3.new(x, 200, z), Vector3.new(0, -400, 0), rp)
	return hit and (0 - hit.Position.Y) or 999
end
local function nearestIsland(x, z)
	local best, bp = math.huge, nil
	for _, p in ipairs(islands) do
		local d = (Vector3.new(x, 0, z) - p).Magnitude
		if d < best then best, bp = d, p end
	end
	return best, bp
end
local function validSpot(x, z)
	return nearestIsland(x, z) >= CFG.MinIslandDist and depthAt(x, z) >= CFG.MinDepth
end
local function findSpot()
	for _ = 1, 80 do
		local a = rng:NextNumber(0, math.pi * 2)
		local d = rand(CFG.SpawnRing)
		local x, z = math.cos(a) * d, math.sin(a) * d
		if validSpot(x, z) then return Vector3.new(x, 0, z) end
	end
	return nil
end

local H = nil
local function setAttrs()
	weather:SetAttribute("HurricaneActive", H ~= nil)
	if H then
		weather:SetAttribute("HurricanePos", H.pos)
		-- klíčový snímek pro OceanCore: poloha + rychlost + čas -> všichni spočítají stejnou polohu v čase t
		weather:SetAttribute("HurricaneKP", H.pos)
		weather:SetAttribute("HurricaneKV", H.dir * H.speed)
		weather:SetAttribute("HurricaneKT", Ocean.Now())
		weather:SetAttribute("HurricaneStartT", H.startT)
		weather:SetAttribute("HurricaneDur", H.dur)
		weather:SetAttribute("HurricaneRadius", H.radius)
		weather:SetAttribute("HurricaneStrength", H.strength)
		weather:SetAttribute("HurricaneKind", H.kind)
		weather:SetAttribute("HurricaneWind", H.cfg.Wind)
		weather:SetAttribute("HurricaneWaveMult", H.cfg.WaveMult)
		weather:SetAttribute("HurricaneSwell", H.cfg.Swell)
		weather:SetAttribute("HurricaneWaterspout", CFG.Waterspout)
	else
		weather:SetAttribute("HurricaneStrength", 0)
	end
end

local function start(kind)
	local c = setmetatable(table.clone(EVENTS[kind]), {__index = CFG})   -- the kind's overrides on top of the hurricane
	local pos = findSpot()
	if not pos then warn("[StormEvents] žádné vhodné místo pro hurikán") return end
	local w = workspace.GlobalWind
	local dir = Vector3.new(w.X, 0, w.Z)
	dir = dir.Magnitude > 0.1 and dir.Unit or Vector3.new(1, 0, 0)
	H = {kind = kind, cfg = c, pos = pos, dir = dir, radius = rand(c.Radius), speed = rand(c.MoveSpeed),
		t0 = os.clock(), startT = Ocean.Now(), dur = rand(c.Duration), strength = 0, nextLightning = os.clock() + 3, nextCheck = 0}
	print(string.format("[StormEvents] Hurikán vznikl na (%.0f, %.0f), poloměr %.0f, %.0f s", pos.X, pos.Z, H.radius, H.dur))
	setAttrs()
end

local nextRoll = os.clock() + CFG.RollEvery
weather:SetAttribute("ForceHurricane", false)
weather:SetAttribute("ForceTornado", false)
weather:SetAttribute("ClearStorm", false)
weather:SetAttribute("HurricaneActive", false)
weather:SetAttribute("HurricaneStrength", 0)

while true do
	local now = os.clock()
	local dt = 0.1
	if weather:GetAttribute("ForceHurricane") then
		weather:SetAttribute("ForceHurricane", false)
		if not H then start("Hurricane") end
	end
	if weather:GetAttribute("ForceTornado") then
		weather:SetAttribute("ForceTornado", false)
		if not H then start("Tornado") end
	end
	if weather:GetAttribute("ClearStorm") then
		weather:SetAttribute("ClearStorm", false)
		if H then H.dur = math.min(H.dur, (now - H.t0) + FADE_OUT) end   -- fades out from now instead of popping
	end
	if not H and now >= nextRoll then
		nextRoll = now + CFG.RollEvery
		local chance = CFG.Chance * (STORMY[weather:GetAttribute("State")] and CFG.StormMult or 1)
		if rng:NextNumber() < chance then start("Hurricane") end
	end
	if H then
		local age = now - H.t0
		H.strength = Ocean.HurricaneStrength(age, H.dur)
		-- pohyb: po větru, ostrovům se vyhne
		local w = workspace.GlobalWind
		local want = Vector3.new(w.X, 0, w.Z)
		want = want.Magnitude > 0.1 and want.Unit or H.dir
		local dIsl, pIsl = nearestIsland(H.pos.X, H.pos.Z)
		if pIsl and dIsl < CFG.MinIslandDist + 120 then
			local away = (H.pos - pIsl)
			if away.Magnitude > 0.1 then
				local k = math.clamp((CFG.MinIslandDist + 120 - dIsl) / 120, 0, 1)
				want = (want * (1 - k) + away.Unit * k * 1.5)
				want = want.Magnitude > 0.01 and want.Unit or H.dir
			end
		end
		-- příliš daleko od středu mapy -> zatočit zpět
		local fromCenter = Vector3.new(H.pos.X, 0, H.pos.Z)
		if fromCenter.Magnitude > CFG.SpawnRing[2] + 150 then
			want = (want - fromCenter.Unit * 1.2)
			want = want.Magnitude > 0.01 and want.Unit or H.dir
		end
		H.dir = H.dir:Lerp(want, math.clamp(dt * 0.05, 0, 1)).Unit
		local nextPos = H.pos + H.dir * H.speed * dt
		if now >= H.nextCheck then
			H.nextCheck = now + 1
			if not validSpot(nextPos.X, nextPos.Z) then
				H.dir = Vector3.new(-H.dir.Z, 0, H.dir.X)   -- uhnout
				nextPos = H.pos
			end
		end
		H.pos = nextPos
		-- blesky kolem bouře
		if now >= H.nextLightning and H.strength > 0.3 then
			H.nextLightning = now + rand(CFG.LightningEvery)
			local a = rng:NextNumber(0, math.pi * 2)
			local d = rng:NextNumber(0.1, 0.8) * H.radius
			local p = H.pos + Vector3.new(math.cos(a) * d, 0, math.sin(a) * d)
			local seed = rng:NextInteger(1, 1000000000)
			lightningRemote:FireAllClients(p, seed)
			lightningServer:Fire(p, seed)
		end
		if age >= H.dur then
			print("[StormEvents] Hurikán zanikl")
			H = nil
		end
		setAttrs()
	end
	task.wait(dt)
end
