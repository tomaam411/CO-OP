-- WeatherSystem v3: náhodné počasí + náhodné stáčení větru (nastavení v ReplicatedStorage.WeatherConfig).
-- Řídí vítr (workspace.GlobalWind), vlny (výška + směr), mraky, pochmurnost, déšť, bouřku a modifikátory ryb.
-- Stav je v atributech ReplicatedStorage.Weather -> klienti (OceanCore, WeatherFX, WindFX) a FishSpawner ho čtou.
-- Testování: atribut ReplicatedStorage.Weather.ForceState = "Sunny"/"Cloudy"/"Windy"/"Overcast"/"Rain"/"Thunder"/"UltraStorm"/"Calm"/"Mist"/"Drizzle"/"Gale".
--            atribut ForceWindShift = úhel ve stupních (např. 45 nebo -60) -> vítr se hned začne stáčet.
local RS = game:GetService("ReplicatedStorage")
local weather = RS:WaitForChild("Weather")
local CFG = require(RS:WaitForChild("WeatherConfig"))
local Ocean = require(RS:WaitForChild("OceanCore"))   -- Ocean.StartRamp: vlny jsou funkcí synchronizovaného času (viz OceanCore)
local STATES = CFG.States
local SHIFT = CFG.WindShift
local Players = game:GetService("Players")

-- blesky jsou globální: místo úderu vybírá server, všichni hráči vidí stejný blesk
local events = RS:WaitForChild("WeatherEvents")
local lightningRemote = events:WaitForChild("Lightning")         -- klienti: blesk + záblesk + hrom
local lightningServer = events:WaitForChild("LightningServer")   -- server: připraveno (poškození, lodě, ryby...)
local STRIKE_EVERY = {6, 18}    -- blesk každých X sekund při Thunder = 1
local STRIKE_NEAR = {180, 650}  -- většinou do této vzdálenosti od některého hráče
local nextStrike = os.clock() + 6

-- clouds (2026-11-18): the client draws them (SkyClouds, CloudField) from CloudCover / CloudDensity / Gloom / Thunder,
-- so lightning can light them up locally. The server only keys the drift: offset = CloudKP + CloudKV * (T - CloudKT).
local CLOUD_KEY_EVERY = 4                 -- s between drift keys (the field's velocity follows the wind)
local CLOUD_DRIFT = {6, 0.55}            -- drift speed = 6 + 0.55 x wind speed (studs/s)
local cloudOff, cloudVel, cloudT = Vector3.zero, Vector3.zero, workspace:GetServerTimeNow()
local nextCloudKey = 0

local rng = Random.new()
local function lerp(a, b, f) return a + (b - a) * f end
local function smooth(f) return f * f * (3 - 2 * f) end
local function rand(r) return rng:NextNumber(r[1], r[2]) end

-- no Roblox (Terrain) clouds: the user wants a clear blue sky with only our own low-poly clouds (SkyClouds), 2026-11-21
for _, c in workspace.Terrain:GetChildren() do
	if c:IsA("Clouds") then c:Destroy() end
end

local function pickNext(current)
	local after = STATES[current] and STATES[current].After or {}
	local total, list = 0, {}
	for name, st in pairs(STATES) do
		if name ~= current then
			local w = st.Chance * (after[name] or 1)
			total += w
			table.insert(list, {name, w})
		end
	end
	local r = rng:NextNumber(0, total)
	for _, e in ipairs(list) do
		r -= e[2]
		if r <= 0 then return e[1] end
	end
	return CFG.Start
end

local function rollDuration(st)
	local u = rng:NextNumber() ^ 1.6
	return (st.Duration[1] + (st.Duration[2] - st.Duration[1]) * u) * 60
end

-- ===== stav =====
local cur = CFG.Start
local nextName = nil
local tStart, tEnd, tLen = 0, 0, 60
local stateEnds = os.clock() + rollDuration(STATES[cur])
-- the wind itself is computed in OceanCore from these ramps; this script only starts them
local function windDir() return Ocean.Ramp("WindDir", Ocean.Now(), 38) end
local function turnWind(delta, len)
	local from = windDir() % 360
	Ocean.StartRamp("WindDir", from, from + delta, len)
	return math.floor((from + delta) % 360 + 0.5)
end
local function setWind(st, len)
	local mean, var = (st.Wind[1] + st.Wind[2]) / 2, (st.Wind[2] - st.Wind[1]) / 2
	local t = Ocean.Now()
	Ocean.StartRamp("WindMean", Ocean.Ramp("WindMean", t, mean), mean, len)
	Ocean.StartRamp("WindVar", Ocean.Ramp("WindVar", t, var), var, len)
end
local windStart = weather:GetAttribute("WindAngle") or 38
Ocean.StartRamp("WindDir", windStart, windStart, 0)
setWind(STATES[cur], 0)
local shiftEnds = nil                     -- probíhající stáčení větru: kdy skončí
local nextShift = os.clock() + rand(SHIFT.Every)
local waveBlend = nil                     -- samostatné stáčení vln {t0, len}
local waveAngle = weather:GetAttribute("WaveAngleA") or windStart
weather:SetAttribute("State", cur)
weather:SetAttribute("NextState", "")
-- R3 (2026-12-06, vault "Game Feel Overhaul Plan"): the next weather is rolled when a state begins, not when it ends,
-- so anything can name it ahead (attribute Forecast; StateEndsIn says when). A forced state re-plans. (The harbour's
-- forecast board that read it was removed on the user's word, 2026-12-06; backups/forecast_board_2026-12-06.)
local planned = pickNext(cur)
weather:SetAttribute("Forecast", planned)
weather:SetAttribute("WaveAngleA", waveAngle)
weather:SetAttribute("WaveAngleB", waveAngle)
Ocean.StartRamp("WaveMix", 0, 0, 0)
Ocean.StartRamp("WaveScale", STATES[cur].Waves, STATES[cur].Waves, 0)
Ocean.StartRamp("SwellScale", STATES[cur].Swell or 0, STATES[cur].Swell or 0, 0)
weather:SetAttribute("ForceState", "")
weather:SetAttribute("ForceWindShift", 0)
weather:SetAttribute("WindShifting", false)

-- dokončí rozjeté prolínání vln (aby nové mohlo začít bez skoku)
local function settleWaves()
	local mix = Ocean.Ramp("WaveMix", Ocean.Now(), 0)
	if mix > 0.5 then weather:SetAttribute("WaveAngleA", weather:GetAttribute("WaveAngleB")) end
	weather:SetAttribute("WaveAngleB", weather:GetAttribute("WaveAngleA"))
	Ocean.StartRamp("WaveMix", 0, 0, 0)
	waveBlend = nil
end

local function beginTransition(name)
	settleWaves()
	shiftEnds = nil
	weather:SetAttribute("WindShifting", false)
	nextName = name
	tStart = os.clock()
	tLen = rand(CFG.TransitionSeconds)
	tEnd = tStart + tLen
	local windTo = turnWind(rng:NextNumber(-CFG.WindTurnMax, CFG.WindTurnMax), tLen)
	setWind(STATES[name], tLen)
	weather:SetAttribute("NextState", name)
	weather:SetAttribute("WaveAngleB", windTo)
	-- směr obřích vln se nastaví jen když zrovna žádné nejsou (jinak by moře "klouzalo")
	if Ocean.Ramp("SwellScale", Ocean.Now(), 0) < 0.05 then
		weather:SetAttribute("SwellAngle", windTo)
	end
	-- klíčové snímky: klienti i server z nich v čase t spočítají totéž (žádné posílání hodnot 10x za sekundu)
	local a, b = STATES[cur], STATES[name]
	Ocean.StartRamp("WaveMix", 0, 1, tLen)
	Ocean.StartRamp("WaveScale", a.Waves, b.Waves, tLen)
	Ocean.StartRamp("SwellScale", a.Swell or 0, b.Swell or 0, tLen)
end

local function beginShift(delta)
	local now = os.clock()
	local len = rand(SHIFT.Time)
	local to = turnWind(delta, len)
	shiftEnds = now + len
	weather:SetAttribute("WindShifting", true)
	-- velké stočení: vlny se pomalu stočí za větrem
	if math.abs(delta) >= SHIFT.WaveFollowAngle and not waveBlend then
		settleWaves()
		weather:SetAttribute("WaveAngleB", to)
		waveBlend = {t0 = now, len = SHIFT.WaveFollowTime}
		Ocean.StartRamp("WaveMix", 0, 1, SHIFT.WaveFollowTime)
	end
end

while true do
	local now = os.clock()

	-- ruční přepnutí (testování)
	local force = weather:GetAttribute("ForceState")
	if force ~= "" then
		if STATES[force] and force ~= cur and nextName == nil then beginTransition(force) end
		weather:SetAttribute("ForceState", "")
	end
	local forceShift = weather:GetAttribute("ForceWindShift") or 0
	if forceShift ~= 0 then
		if not nextName then beginShift(forceShift) end
		weather:SetAttribute("ForceWindShift", 0)
	end

	-- konec počasí -> další (počká, až se dotočí vlny)
	if not nextName and not waveBlend and now >= stateEnds and not weather:GetAttribute("HoldWeather") then   -- admin panel: hold
		beginTransition(if planned ~= cur then planned else pickNext(cur))
	end
	-- náhodné stáčení větru
	if not nextName and not shiftEnds and now >= nextShift then
		local d = rand(SHIFT.Angle) * (rng:NextNumber() < 0.5 and -1 or 1)
		beginShift(d)
	end

	local a, b, f = STATES[cur], STATES[cur], 0
	if nextName then
		b = STATES[nextName]
		f = smooth(math.clamp((now - tStart) / tLen, 0, 1))
		weather:SetAttribute("Transition", f)
	end
	if shiftEnds and now >= shiftEnds then
		shiftEnds = nil
		nextShift = now + rand(SHIFT.Every)
		weather:SetAttribute("WindShifting", false)
	end
	if waveBlend and not nextName then
		if now - waveBlend.t0 >= waveBlend.len then
			weather:SetAttribute("WaveAngleA", weather:GetAttribute("WaveAngleB"))
			Ocean.StartRamp("WaveMix", 0, 0, 0)
			waveBlend = nil
		end
	end

	local cover = lerp(a.Clouds[1], b.Clouds[1], f)
	local density = lerp(a.Clouds[2], b.Clouds[2], f)
	local gloom = lerp(a.Gloom, b.Gloom, f)
	local fog = lerp(a.Fog or 0, b.Fog or 0, f)
	local rain = lerp(a.Rain, b.Rain, f)
	local thunder = lerp(a.Thunder and 1 or 0, b.Thunder and 1 or 0, f)
	local lrate = lerp(a.Thunder and (a.LightningRate or 1) or 0, b.Thunder and (b.LightningRate or 1) or 0, f)
	weather:SetAttribute("LightningRate", lrate)
	local wind = Ocean.GetWind()
	local speed = wind.Magnitude
	local ang = math.deg(math.atan2(wind.Z, wind.X)) % 360
	workspace.GlobalWind = wind

	weather:SetAttribute("WindAngle", ang)
	weather:SetAttribute("WindSpeed", speed)
	weather:SetAttribute("CloudCover", cover)
	weather:SetAttribute("CloudDensity", density)
	weather:SetAttribute("Gloom", gloom)
	weather:SetAttribute("Fog", fog)
	weather:SetAttribute("Rain", rain)
	weather:SetAttribute("Thunder", thunder)
	weather:SetAttribute("FishSpawnMult", lerp(a.Fish.Spawn, b.Fish.Spawn, f))
	weather:SetAttribute("FishRareMult", lerp(a.Fish.Rare, b.Fish.Rare, f))
	weather:SetAttribute("FishLegendaryMult", lerp(a.Fish.Legendary, b.Fish.Legendary, f))
	weather:SetAttribute("FishExoticMult", lerp(a.Fish.Exotic or 1, b.Fish.Exotic or 1, f))
	weather:SetAttribute("StateEndsIn", nextName and 0 or math.max(0, stateEnds - now))

	-- blesky (globální)
	if thunder > 0.4 and now >= nextStrike then
		local plist = Players:GetPlayers()
		local center = Vector3.zero
		if #plist > 0 then
			local p = plist[rng:NextInteger(1, #plist)]
			local r = p.Character and p.Character:FindFirstChild("HumanoidRootPart")
			if r then center = r.Position end
		end
		local a = rng:NextNumber(0, math.pi * 2)
		local d = rng:NextNumber(STRIKE_NEAR[1], STRIKE_NEAR[2])
		local pos = Vector3.new(center.X + math.cos(a) * d, 0, center.Z + math.sin(a) * d)
		local seed = rng:NextInteger(1, 1000000000)
		lightningRemote:FireAllClients(pos, seed)
		lightningServer:Fire(pos, seed)
		nextStrike = now + rand(STRIKE_EVERY) / math.max(lrate, 0.4)
	elseif thunder <= 0.4 then
		nextStrike = math.max(nextStrike, now + 3)
	end

	if now >= nextCloudKey then   -- cloud drift key: continuous position, new velocity after the wind
		nextCloudKey = now + CLOUD_KEY_EVERY
		local T = workspace:GetServerTimeNow()
		cloudOff += cloudVel * (T - cloudT)
		cloudT = T
		cloudVel = wind / math.max(speed, 0.1) * (CLOUD_DRIFT[1] + CLOUD_DRIFT[2] * speed)
		weather:SetAttribute("CloudKP", cloudOff)
		weather:SetAttribute("CloudKV", cloudVel)
		weather:SetAttribute("CloudKT", cloudT)
	end

	if nextName and now >= tEnd then
		weather:SetAttribute("PreviousState", cur)
		cur = nextName
		nextName = nil
		weather:SetAttribute("WaveAngleA", weather:GetAttribute("WaveAngleB"))
		Ocean.StartRamp("WaveMix", 0, 0, 0)
		weather:SetAttribute("Transition", 0)
		weather:SetAttribute("NextState", "")
		weather:SetAttribute("State", cur)
		planned = pickNext(cur)
		weather:SetAttribute("Forecast", planned)
		stateEnds = now + rollDuration(STATES[cur])
		nextShift = now + rand(SHIFT.Every)
	end
	task.wait(0.1)
end
