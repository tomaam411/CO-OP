--!strict
-- OceanCore v3: sdílené API oceánu pro server i klienty (vlny, vítr, bouře).
-- DETERMINISMUS: všechno, co mění vlny (síla vln, swell, prolínání směrů, hurikán), je funkce SYNCHRONIZOVANÉHO ČASU
-- (workspace:GetServerTimeNow). Server nepublikuje "aktuální hodnotu" každých 0.1 s, ale jen klíčový snímek
-- (od, do, začátek, délka) -> každý klient i server vypočítá v čase t přesně stejnou hodnotu, bez ohledu na ping.
-- GetHeight/GetNormal navíc ruší vodorovný posun vln (Gerstner), takže výška odpovídá tomu, co vidíš na meshi Ocean3D.
--
--   local Ocean = require(game.ReplicatedStorage.OceanCore)
--   Ocean.WATER_LEVEL                 -- výška klidné hladiny
--   Ocean.GetHeight(x, z [, t])       -- výška hladiny v místě (svět, studs) – vč. swellu a hurikánu
--   Ocean.Sample(x, z [, t])          -- výška, normála, vodorovný posun (dx, dz) pro bod mřížky (x, z)
--   Ocean.GetNormal(x, z [, t])
--   Ocean.GetSlope(x, z)              -- sklon hladiny (Vector2)
--   Ocean.IsUnderwater(pos)
--   Ocean.GetWind() / GetWindAt(pos)  -- globální vítr (+ krouživý vítr hurikánu)
--   Ocean.GetStorm(x, z)              -- 0..1 jak silně tu působí hurikán
--   Ocean.GetHurricane()              -- nil nebo {Pos, Radius, Strength, Wind}
--   Ocean.GetWeather()                -- tabulka se stavem počasí
--   Ocean.Now()                       -- synchronizovaný čas
--   Ocean.GetWaves([t])               -- aktivní vlny (pro vlastní výpočty, viz Ocean3DClient)
--   Ocean.LocalFactors(x, z)          -- násobek běžných vln, síla swellu v místě
--   Ocean.Ramp(name, t, default)      -- hodnota klíčového snímku v čase t;  Ocean.StartRamp(...) jen server
--   Ocean.HurricaneStrength(age, dur) -- průběh síly hurikánu (server i klient)
local RS = game:GetService("ReplicatedStorage")
local DryZones = require(script.Parent:WaitForChild("DryZones"))

export type Wave = {k: number, w: number, q: number, dx: number, dz: number, ph: number, A: number, swell: boolean}
export type Hurricane = {active: boolean, x: number, z: number, r: number, s: number, wind: number, wave: number, swell: number}
export type WaveList = {[number]: Wave, sum: number, swellScale: number, swellSum: number, hurricane: boolean, H: Hurricane}

local Ocean = {}
Ocean.WATER_LEVEL = 0
Ocean.Q = 0.45            -- ostrost hřebenů běžných vln
Ocean.SWELL_Q = 0.5       -- ostrost hřebenů obřích vln
Ocean.MAX_SCALE = 2.0     -- největší zesílení běžných vln
Ocean.MAX_SWELL = 2.6     -- největší síla swellu (ultra bouřka + hurikán)
local INVERT_ITERATIONS = 2          -- kolikrát se zpětně hledá bod mřížky, který se posunul na (x, z)
local HURRICANE_FADE_IN = 30         -- s, náběh síly hurikánu
local HURRICANE_FADE_OUT = 40        -- s, doznívání na konci
local HURRICANE_KEY_BACK, HURRICANE_KEY_AHEAD = -1, 3   -- s, jak daleko od klíčového snímku se poloha extrapoluje

-- běžné vlny; úhel relativní ke směru vln z počasí
local BASE_WAVES = {
	{L = 64, A = 0.32, ang = 0},
	{L = 39, A = 0.20, ang = 28},
	{L = 24, A = 0.11, ang = -37},
	{L = 14, A = 0.05, ang = 63},
}
-- obří vlny (swell): dlouhé, daleko od sebe; A je výška při síle 1
local SWELL_WAVES = {
	{L = 230, A = 3.4, ang = 0},
	{L = 175, A = 1.9, ang = 17},
	{L = 290, A = 1.4, ang = -12},
}
Ocean.BASE_WAVES = BASE_WAVES
Ocean.SWELL_WAVES = SWELL_WAVES

local weather = RS:WaitForChild("Weather")
Ocean.WeatherFolder = weather
Ocean.WeatherChanged = weather:GetAttributeChangedSignal("State")

local function prep(list: {any}, Q: number, seedOffset: number): number
	local sum = 0
	for i, b in ipairs(list) do
		b.k = 2 * math.pi / b.L
		b.w = math.sqrt(9.8 * b.k) * 0.8
		b.q = Q / (b.k * b.A * #list)
		b.seed = i * 1.618 + seedOffset
		sum += b.A
	end
	return sum
end
Ocean.BASE_SUM = prep(BASE_WAVES, Ocean.Q, 0)
Ocean.SWELL_SUM = prep(SWELL_WAVES, Ocean.SWELL_Q, 5.3)

function Ocean.Now(): number
	return workspace:GetServerTimeNow()
end

local function attr(name: string, default: any): any
	local v = weather:GetAttribute(name)
	if v == nil then return default end
	return v
end

local function smooth(f: number): number
	f = math.clamp(f, 0, 1)
	return f * f * (3 - 2 * f)
end

-- ===== klíčové snímky (ramp): hodnota = od -> do přes smoothstep v čase =====
-- Atributy: <name>A (od), <name>B (do), <name>T0 (začátek, server time), <name>Len (délka; 0 = hned hotovo)
function Ocean.Ramp(name: string, t: number, default: number): number
	local b: number = attr(name .. "B", default)
	local len: number = attr(name .. "Len", 0)
	if len <= 0 then return b end
	local a: number = attr(name .. "A", b)
	local t0: number = attr(name .. "T0", 0)
	return a + (b - a) * smooth((t - t0) / len)
end

-- jen server: spustí přechod hodnoty (len = 0 -> okamžitě nastaví "to")
function Ocean.StartRamp(name: string, from: number, to: number, len: number)
	weather:SetAttribute(name .. "A", from)
	weather:SetAttribute(name .. "B", to)
	weather:SetAttribute(name .. "T0", Ocean.Now())
	weather:SetAttribute(name .. "Len", len)
end

function Ocean.HurricaneStrength(age: number, dur: number): number
	return smooth(age / HURRICANE_FADE_IN) * (1 - smooth((age - (dur - HURRICANE_FADE_OUT)) / HURRICANE_FADE_OUT))
end

-- hurikán v čase t: síla z věku, poloha extrapolací klíčového snímku (poloha + rychlost + čas snímku)
local NO_HURRICANE: Hurricane = {active = false, x = 0, z = 0, r = 1, s = 0, wind = 0, wave = 0, swell = 0}
local function hurricaneAt(t: number): Hurricane
	if not attr("HurricaneActive", false) then return NO_HURRICANE end
	local s = Ocean.HurricaneStrength(t - attr("HurricaneStartT", t), attr("HurricaneDur", 0))
	if s <= 0.001 then return NO_HURRICANE end
	local p: Vector3 = attr("HurricaneKP", Vector3.zero)
	local v: Vector3 = attr("HurricaneKV", Vector3.zero)
	local dt = math.clamp(t - attr("HurricaneKT", t), HURRICANE_KEY_BACK, HURRICANE_KEY_AHEAD)
	return {
		active = true, x = p.X + v.X * dt, z = p.Z + v.Z * dt,
		r = math.max(attr("HurricaneRadius", 250), 1), s = s,
		wind = attr("HurricaneWind", 0), wave = attr("HurricaneWaveMult", 0), swell = attr("HurricaneSwell", 0),
	}
end

local function buildWaves(t: number): WaveList
	local H = hurricaneAt(t)
	local still = (workspace:GetAttribute("StillWaterEnds") or 0) > t
	if still then H.active = false end
	local scale = math.clamp(Ocean.Ramp("WaveScale", t, 1), 0, Ocean.MAX_SCALE)
	if still then scale = 0 end
	local mix = math.clamp(Ocean.Ramp("WaveMix", t, 0), 0, 1)
	local sets = {{attr("WaveAngleA", 0), 1 - mix}, {attr("WaveAngleB", 0), mix}}
	local list = {} :: any
	local sum = 0
	for _, s in ipairs(sets) do
		local baseAng, weight = s[1], s[2]
		if weight > 0.001 then
			for _, b in ipairs(BASE_WAVES :: {any}) do
				local a = math.rad(baseAng + b.ang)
				local amp = b.A * scale * weight
				table.insert(list, {
					k = b.k, w = b.w, q = b.q, dx = math.cos(a), dz = math.sin(a),
					ph = (b.seed * 7.31 + baseAng * 0.0713) % (2 * math.pi), A = amp, swell = false,
				})
				sum += amp
			end
		end
	end
	-- obří vlny: A je pro sílu 1, skutečná síla = swellScale (+ hurikán v místě) -> LocalFactors
	local swellScale = math.clamp(Ocean.Ramp("SwellScale", t, 0), 0, Ocean.MAX_SWELL)
	if still then swellScale = 0 end
	if swellScale > 0.001 or H.active then
		local sAng = attr("SwellAngle", 0)
		for _, b in ipairs(SWELL_WAVES :: {any}) do
			local a = math.rad(sAng + b.ang)
			table.insert(list, {
				k = b.k, w = b.w, q = b.q, dx = math.cos(a), dz = math.sin(a),
				ph = (b.seed * 3.17) % (2 * math.pi), A = b.A, swell = true,
			})
		end
	end
	list.sum = sum
	list.swellScale = swellScale
	list.swellSum = Ocean.SWELL_SUM
	list.hurricane = H.active
	list.H = H
	return list :: WaveList
end

-- bez argumentu (nejčastější případ) se seznam na ~1 snímek cachuje; s explicitním t se počítá vždy znovu
local cache: WaveList? = nil
local cacheT = -1
function Ocean.GetWaves(t: number?): WaveList
	if t then return buildWaves(t) end
	local now = os.clock()
	if cache and now - cacheT < 0.02 then return cache end
	local list = buildWaves(Ocean.Now())
	cache, cacheT = list, now
	return list
end

local function stormAt(list: WaveList, x: number, z: number): number
	local H = list.H
	if not H.active then return 0 end
	local dx, dz = x - H.x, z - H.z
	return H.s * math.exp(-(dx * dx + dz * dz) / (H.r * H.r) * 1.2)
end

-- 0..1 jak silně tu působí hurikán
function Ocean.GetStorm(x: number, z: number): number
	return stormAt(Ocean.GetWaves(), x, z)
end

local function factors(list: WaveList, x: number, z: number): (number, number)
	local H = list.H
	if not H.active then return 1, list.swellScale end
	local inf = stormAt(list, x, z)
	return 1 + inf * H.wave, math.min(list.swellScale + inf * H.swell, Ocean.MAX_SWELL)
end

-- násobek běžných vln a síla swellu v místě
function Ocean.LocalFactors(x: number, z: number): (number, number)
	return factors(Ocean.GetWaves(), x, z)
end

local function sampleList(list: WaveList, tt: number, x: number, z: number): (number, Vector3, number, number)
	local bm, sw = factors(list, x, z)
	local scaleNow = list.sum / Ocean.BASE_SUM
	local hb = math.min(1, 0.9 / (Ocean.Q * scaleNow * bm + 1e-6))
	local hs = math.min(1, 0.9 / (Ocean.SWELL_Q * sw + 1e-6))
	local sx, sy, sz, nx, ny, nz = 0, 0, 0, 0, 0, 0
	for _, w in ipairs(list) do
		local m = w.swell and sw or bm
		if m > 0.0005 then
			local th = w.k * (w.dx * x + w.dz * z) - w.w * tt + w.ph
			local s, c = math.sin(th), math.cos(th)
			local a = w.A * m
			local hq = w.swell and hs or hb
			local qa = w.q * a * hq
			sx += qa * w.dx * c
			sz += qa * w.dz * c
			sy += a * s
			local wa = w.k * a
			nx -= w.dx * wa * c
			nz -= w.dz * wa * c
			ny -= w.q * wa * s * hq
		end
	end
	return Ocean.WATER_LEVEL + sy, Vector3.new(nx, 1 + ny, nz).Unit, sx, sz
end

function Ocean.Sample(x: number, z: number, t: number?): (number, Vector3, number, number)
	return sampleList(Ocean.GetWaves(t), t or Ocean.Now(), x, z)
end

-- mesh Ocean3D posouvá vrcholy vodorovně (Gerstner): bod mřížky (ox, oz) je vykreslen na (ox+sx, oz+sz).
-- Tady najdeme (ox, oz), které skončí přesně na (x, z), a vezmeme jeho výšku -> fyzika = to, co vidíš.
local function gridPoint(list: WaveList, x: number, z: number, t: number): (number, number)
	local ox, oz = x, z
	for _ = 1, INVERT_ITERATIONS do
		local _, _, sx, sz = sampleList(list, t, ox, oz)
		ox, oz = x - sx, z - sz
	end
	return ox, oz
end

function Ocean.GetHeight(x: number, z: number, t: number?): number
	local list, tt = Ocean.GetWaves(t), t or Ocean.Now()
	local ox, oz = gridPoint(list, x, z, tt)
	local h = sampleList(list, tt, ox, oz)
	return h
end

function Ocean.GetNormal(x: number, z: number, t: number?): Vector3
	local list, tt = Ocean.GetWaves(t), t or Ocean.Now()
	local ox, oz = gridPoint(list, x, z, tt)
	local _, n = sampleList(list, tt, ox, oz)
	return n
end

function Ocean.GetSlope(x: number, z: number): Vector2
	local n = Ocean.GetNormal(x, z)
	return Vector2.new(n.X, n.Z)
end

-- The sea surface as seen from pos: in a dry zone (DryZones, e.g. the Frostholm cavern) the sea is far above-and-gone,
-- so every "y < surface" test says dry. Use this, not GetHeight, wherever the question is "is this point in the water".
local DRY_SURFACE = -1e5
function Ocean.SurfaceAt(pos: Vector3): number
	if DryZones.Contains(pos) then return DRY_SURFACE end
	return Ocean.GetHeight(pos.X, pos.Z)
end

function Ocean.IsUnderwater(pos: Vector3): boolean
	return pos.Y < Ocean.SurfaceAt(pos)
end

-- The wind is a function of server time like the waves (2026-12-29), so every player and the server feel the same wind and
-- nothing steps when a value replicates. WeatherSystem keys the ramps WindDir (degrees), WindMean and WindVar (studs/s);
-- the wobble, the slow swell of the speed and the gusts (patches a few hundred studs wide that cross the map) are noise.
local function windNoise(x: number, y: number?, z: number?): number
	return math.noise(x % 256, y or 0, z or 0)   -- noise repeats every 256; raw server time would lose its fraction
end
local function windAt(x: number, z: number): Vector3
	if attr("WindMeanB", nil) == nil then return (workspace :: any).GlobalWind end
	local t = Ocean.Now()
	local var = Ocean.Ramp("WindVar", t, 0)
	local speed = Ocean.Ramp("WindMean", t, 0) + var * math.clamp(windNoise(t / 30, 7.7) * 1.6, -1, 1)
		+ var * 1.2 * math.max(0, windNoise(x / 260 + t / 7, z / 260, 4.2))
	local r = math.rad(Ocean.Ramp("WindDir", t, 0) + 14 * windNoise(t / 40, 1.3))
	return Vector3.new(math.cos(r) * speed, 0, math.sin(r) * speed)
end

function Ocean.GetWind(): Vector3
	return windAt(0, 0)
end

-- vítr v místě: globální + krouživý vítr hurikánu (max. na okraji oka, v oku klid)
function Ocean.GetWindAt(pos: Vector3): Vector3
	local w = windAt(pos.X, pos.Z)
	local H = Ocean.GetWaves().H
	if not H.active then return w end
	local dx, dz = pos.X - H.x, pos.Z - H.z
	local d = math.sqrt(dx * dx + dz * dz)
	if d < 0.1 then return w end
	local rm = H.r * 0.35
	local v = H.wind * H.s * (d / rm) * math.exp(1 - d / rm)
	local tx, tz = -dz / d, dx / d          -- proti směru hodinových ručiček
	local ix, iz = -dx / d * 0.25, -dz / d * 0.25   -- trochu dovnitř
	return w + Vector3.new((tx + ix) * v, 0, (tz + iz) * v)
end

function Ocean.GetHurricane(): {Pos: Vector3, Radius: number, Strength: number, Wind: number}?
	local H = Ocean.GetWaves().H
	if not H.active then return nil end
	return {Pos = Vector3.new(H.x, Ocean.WATER_LEVEL, H.z), Radius = H.r, Strength = H.s, Wind = H.wind}
end

function Ocean.GetWeather(): {[string]: any}
	local t = Ocean.Now()
	return {
		State = attr("State", "Cloudy"), NextState = attr("NextState", ""), Transition = attr("Transition", 0),
		WindAngle = attr("WindAngle", 0), WindSpeed = attr("WindSpeed", 0),
		WaveScale = Ocean.Ramp("WaveScale", t, 1), Gloom = attr("Gloom", 0),
		CloudCover = attr("CloudCover", 0.5),
		Rain = attr("Rain", 0), Thunder = attr("Thunder", 0), Swell = Ocean.Ramp("SwellScale", t, 0),
		FishSpawnMult = attr("FishSpawnMult", 1), FishRareMult = attr("FishRareMult", 1),
		FishLegendaryMult = attr("FishLegendaryMult", 1), StateEndsIn = attr("StateEndsIn", 0),
		Hurricane = attr("HurricaneActive", false),
	}
end

return Ocean
