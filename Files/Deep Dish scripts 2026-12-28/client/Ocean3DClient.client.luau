--!native
--!optimize 2
-- (2026-11-21 perf: this script was 5.8 of 13.6 ms of every frame; native code + no updates behind the camera)
-- Ocean3DClient v8: animované low-poly moře ve stylu DREDGE
-- Mesh = 3 soustředné prstence (buňky 5 / 20 / 80 studs). Celý mesh se posouvá jen po krocích 80 studs,
-- takže každý vrchol leží vždy na pevné mřížce ve světě -> barvy, mělčiny a pěna se při pohybu kamery NEMĚNÍ (žádné blikání).
-- Na hranách prstenců se jemné vrcholy "přimknou" k hrubým (žádné škvíry).
-- Vlny počítá ReplicatedStorage.OceanCore (stejné jako server). Výšku a směr vln řídí počasí.
-- Obří vlny (swell) při ultra bouřce a hurikánu neslábnou s dálkou; hurikán lokálně zesiluje vlny.
-- Pěna = řídká pestrá textura na vlnách, plyne s větrem, u ostrovů se rozdělí, na moři se pomalu trhá.
-- Obří vlny (swell) se kreslí všude (i ve vzdáleném prstenci) bez útlumu: loď daleko od kamery pak sedí na hladině, kterou vidí všichni.
-- Hřebenová pěna (whitecaps): vrcholy vlny se podle strmosti (komprese Gerstnerových vln) vybělí -> víc pěny při bouři.
-- Hloubka: mělčiny světle tyrkysové, hlubina skoro černá. Pobřeží: světlý lem + pruhy, které se valí ke břehu.
local AS = game:GetService("AssetService")
local RunService = game:GetService("RunService")
local RS = game:GetService("ReplicatedStorage")
local cam = workspace.CurrentCamera
local assets = RS:WaitForChild("OceanAssets")
local Ocean = require(RS:WaitForChild("OceanCore"))
local OceanMaps = require(RS:WaitForChild("OceanMaps"))
local DryZones = require(RS:WaitForChild("DryZones"))
local Disasters = require(RS:WaitForChild("Disasters"))
local Palette = require(RS:WaitForChild("SkyPalette"))
local SkyState = require(RS:WaitForChild("SkyState"))
local Lighting = game:GetService("Lighting")
local Dawn = require(script.Parent.Menu.Dawn)
local weatherAttrs = RS:WaitForChild("Weather")
-- Sky reflection (2026-11-21, user brief: "the water surface must reflect the rich colour gradients of the sky", sky and
-- water merging at the horizon): from REFL_NEAR out to REFL_FAR the sea's colour turns toward the sky's horizon colour
-- (SkyPalette refl share), on the side facing the sun (or moon) toward its glow, and a glitter path runs out to the
-- light on the crests. The near water keeps its depth colours (shallows, shore foam).
local REFL_NEAR, REFL_FAR = 40, 520
local GLOW_W = 0.45          -- cosine: the glow tints the half of the sea facing the light, strongest straight at it
local GLIT_W = 0.985         -- cosine: the glitter path is about 10 degrees wide

-- prstence: cell = velikost buňky, half = počet buněk od středu ke kraji, hole = díra uprostřed (v buňkách)
local LEVELS = {
	{cell = 5,  half = 24, hole = 0},   -- ±120 studs, jemné
	{cell = 20, half = 24, hole = 6},   -- ±480 studs
	{cell = 80, half = 12, hole = 6},   -- ±960 studs, nehýbe se (vlny tam už nejsou vidět)
}
local SNAP = 80             -- krok posouvání celého moře (= největší buňka)
local BASE_Y = Ocean.WATER_LEVEL + 0.1
local HOLE_SINK = -150     -- studs below BASE_Y where the water inside a DryZones hole is put
-- Render order. Roblox draws transparent objects back to front, sorted by how far the CENTRE of the object's drawn
-- geometry lies in front of the camera (along the view direction; measured in Studio, the part position plays no role).
-- The sea is one transparent mesh re-centred under the camera in SNAP steps, so its centre was ahead of the camera for
-- part of each step and beside/behind it for the rest: FX lying on the water (boat wake, ripples) were drawn over the
-- sea, then under it (85 % covered), over and over as the boat moved. A pin-sized triangle kept SORT_FAR studs straight
-- ahead of the camera stretches the mesh bounds, so the centre is always far ahead and the sea is always drawn first.
local SORT_FAR = 8000
local SORT_PIN = {Vector3.zero, Vector3.new(0.01, 0, 0), Vector3.new(0, 0, 0.01)}
local FADE_DIST = 260       -- vlny do dálky slábnou
local WAVE_END = {270, 420} -- mezi těmito vzdálenostmi vlny úplně zmizí (dál je moře ploché)
local FOAM_TILE = 360
local FOAM_DRIFT = 0.08
local TRANSPARENCY = 0.15
local WARP_AMP = 170
local WARP_SCALE = 1100

local SHORE_SPEED = 1.25
local SHORE_FREQ = 12
local SHORE_BASE = 0.06
local SHORE_PULSE = 0.32
local SHORE_FOAM = Color3.fromRGB(170, 200, 210)
local SHORE_NEAR = {70, 170}
local SHORE_PUSH = 55
local SPLIT_AMP = 16
local SPLIT_SCALE = 140
local SPLIT_SPEED = 0.025
local SPLIT_BATCH = 900

local SHALLOW = Color3.fromRGB(30, 88, 102)
local MID     = Color3.fromRGB(12, 38, 58)
local DEEP    = Color3.fromRGB(7, 19, 34)   -- ne úplně černá (jinak tmavý pruh na obzoru za jasna)
local DEPTH_MID = 18
local DEPTH_DEEP = 80
local CREST_ADD = Color3.fromRGB(10, 20, 24)
local WHITECAP_START = 0.2      -- od jaké komprese hřebene se objeví pěna (klidné moře ~0.1-0.3, bouřka víc)
local WHITECAP_RANGE = 0.25
local WHITECAP_MIX = 0          -- nejvyšší podíl pěny v barvě
local WHITECAP_COLOR = Color3.fromRGB(226, 238, 238)

local DEPTH_CELL = 6
local DEPTH_MIN, DEPTH_MAX = -460, 480
local DEPTH_OUT = 120

-- ===== stavba meshe =====
local em = AS:CreateEditableMesh({FixedSize = true})
local V, NR, UV, CL = {}, {}, {}, {}
local OX, OZ, LV, CS = {}, {}, {}, {}
local UC = {}
local UF = {}                           -- frame a vertex was last updated (vertices behind the camera are skipped)
local MA, MB, MW = {}, {}, {}           -- přimknutí hranových vrcholů (partner A, B, váha)
local H = Ocean.BASE_SUM * Ocean.MAX_SCALE * 1.3 + Ocean.SWELL_SUM * Ocean.MAX_SWELL * 1.2 + 0.5
local count = 0
local lists = {{}, {}, {}}              -- vrcholy podle prstence (bez přimknutých)
local morphs = {}                       -- přimknuté vrcholy
local first, last
local function key(i, j) return (i + 200) * 1000 + (j + 200) end
local map1                              -- vrcholy jemného prstence podle (i, j) – pro OceanSurface.Get
-- The underside (the user, 2026-11-21: from under water the sea was invisible, "as if I was floating in the air"):
-- every face of the two inner rings again, turned to face down, on the same vertices (so it moves with the waves for
-- free and is culled from above), in one light blue-cyan; it shares the surface's wave normals, so its shading follows
-- the waves (a checker of two shades with one flat normal read as square tiles, 2026-11-21). The far ring has none:
-- the underwater fog hides it.
local UNDER_RINGS = 2
local UNDER_DAY = Color3.fromRGB(144, 224, 243)   -- bright: the underwater grading darkens it a lot
local UNDER = em:AddColor(UNDER_DAY, 1)
-- Dimmed with the daylight (2026-11-22, user: "make these white reflections more natural in the middle of the night").
-- Where a log or hull pokes out of the water, the strip between the waterline and AtmosphereClient's lid is seen
-- through this underside only (the lid lies higher), so at night it glowed day-cyan along every raft log.
local UNDER_NIGHT = 0.1   -- share of the day colour left at full night
local underK = -1
for li, L in ipairs(LEVELS) do
	local map = {}
	if li == 1 then map1 = map end
	for j = -L.half, L.half do
		for i = -L.half, L.half do
			if math.max(math.abs(i), math.abs(j)) >= L.hole then
				count += 1
				local ox, oz = i * L.cell, j * L.cell
				V[count] = em:AddVertex(Vector3.new(ox, 0, oz))
				NR[count] = em:AddNormal(Vector3.yAxis)
				UV[count] = em:AddUV(Vector2.zero)
				CL[count] = em:AddColor(DEEP, 1)
				OX[count], OZ[count], LV[count], CS[count] = ox, oz, li, L.cell
				map[key(i, j)] = count
				first = first or count
				last = count
			end
		end
		if j % 8 == 0 then task.wait() end
	end
	-- trojúhelníky (bez díry)
	for j = -L.half, L.half - 1 do
		for i = -L.half, L.half - 1 do
			local inside = L.hole > 0 and i >= -L.hole and i + 1 <= L.hole and j >= -L.hole and j + 1 <= L.hole
			if not inside then
				local a, b, c, d = map[key(i, j)], map[key(i + 1, j)], map[key(i, j + 1)], map[key(i + 1, j + 1)]
				local function face(x, y, z)
					local f = em:AddTriangle(V[x], V[y], V[z])
					em:SetFaceNormals(f, {NR[x], NR[y], NR[z]})
					em:SetFaceUVs(f, {UV[x], UV[y], UV[z]})
					em:SetFaceColors(f, {CL[x], CL[y], CL[z]})
					if li <= UNDER_RINGS then
						local g = em:AddTriangle(V[x], V[z], V[y])
						em:SetFaceNormals(g, {NR[x], NR[z], NR[y]})
						em:SetFaceUVs(g, {UV[x], UV[z], UV[y]})
						em:SetFaceColors(g, {UNDER, UNDER, UNDER})
					end
				end
				if (i + j) % 2 == 0 then face(a, c, b); face(b, c, d) else face(a, c, d); face(a, d, b) end
			end
		end
		if j % 8 == 0 then task.wait() end
	end
	-- vnější hrana: vrcholy mezi hrubou mřížkou dalšího prstence se přimknou
	local nextL = LEVELS[li + 1]
	if nextL then
		local ratio = nextL.cell / L.cell
		for j = -L.half, L.half do
			for i = -L.half, L.half do
				local n = map[key(i, j)]
				if n and (math.abs(i) == L.half or math.abs(j) == L.half) then
					if math.abs(j) == L.half and i % ratio ~= 0 then
						local i0 = math.floor(i / ratio) * ratio
						MA[n], MB[n], MW[n] = map[key(i0, j)], map[key(i0 + ratio, j)], (i - i0) / ratio
					elseif math.abs(i) == L.half and j % ratio ~= 0 then
						local j0 = math.floor(j / ratio) * ratio
						MA[n], MB[n], MW[n] = map[key(i, j0)], map[key(i, j0 + ratio)], (j - j0) / ratio
					end
				end
			end
		end
	end
end
for n = 1, count do
	if MA[n] then table.insert(morphs, n) else table.insert(lists[LV[n]], n) end
end
-- culling tiles (2026-11-22 perf): each ring cut into square tiles, so view culling tests ~80 tiles instead of every
-- vertex. P2 = the middle ring's update parity (its old position in lists[2]: half the ring is written each frame).
local TILE_CELLS = {8, 4, 2}
local tiles = {{}, {}, {}}
local P2 = {}
for k, n in ipairs(lists[2]) do P2[n] = (k - 1) % 2 end
for li = 1, #LEVELS do
	local size = LEVELS[li].cell * TILE_CELLS[li]
	local byKey = {}
	for _, n in ipairs(lists[li]) do
		local kk = math.floor(OX[n] / size) * 1000 + math.floor(OZ[n] / size)
		local tl = byKey[kk]
		if not tl then
			tl = {verts = {}, x0 = math.huge, x1 = -math.huge, z0 = math.huge, z1 = -math.huge}
			byKey[kk] = tl
			table.insert(tiles[li], tl)
		end
		table.insert(tl.verts, n)
		tl.x0, tl.x1 = math.min(tl.x0, OX[n]), math.max(tl.x1, OX[n])
		tl.z0, tl.z1 = math.min(tl.z0, OZ[n]), math.max(tl.z1, OZ[n])
	end
	for _, tl in tiles[li] do
		tl.ox, tl.oz = (tl.x0 + tl.x1) / 2, (tl.z0 + tl.z1) / 2
		tl.r = math.sqrt(((tl.x1 - tl.x0) / 2) ^ 2 + ((tl.z1 - tl.z0) / 2) ^ 2)
	end
end
local FLAT = {}      -- snap id a vertex was last written flat at (no waves: same position and normal every frame)
local snapId = 0
local forced = {}    -- partners of on-screen morph vertices, this frame
-- sort pin (see SORT_FAR); it needs normal/UV/colour ids like every other face, or the whole mesh stops drawing
local pin = {}
do
	local n, u, c = em:AddNormal(Vector3.yAxis), em:AddUV(Vector2.zero), em:AddColor(DEEP, 1)
	for k = 1, 3 do pin[k] = em:AddVertex(SORT_PIN[k]) end
	local f = em:AddTriangle(pin[1], pin[2], pin[3])
	em:SetFaceNormals(f, {n, n, n})
	em:SetFaceUVs(f, {u, u, u})
	em:SetFaceColors(f, {c, c, c})
end
-- symetrické hranice (kvůli velikosti MeshPartu)
em:SetPosition(V[first], Vector3.new(OX[first], H, OZ[first]))
em:SetPosition(V[last], Vector3.new(OX[last], -H, OZ[last]))

-- Precise: the mesh centre is far from the camera (sort pin), automatic detail must not follow it
local part = AS:CreateMeshPartAsync(Content.fromObject(em), {CollisionFidelity = Enum.CollisionFidelity.Box, RenderFidelity = Enum.RenderFidelity.Precise})
part.Name = "Ocean3D"
part.Anchored, part.CanCollide, part.CanQuery, part.CanTouch, part.CastShadow = true, false, false, false, false
part.Material = Enum.Material.SmoothPlastic
part.Color = Color3.new(1, 1, 1)
part.Transparency = TRANSPARENCY
local sa = assets:FindFirstChild("WaveSurface")
if sa then sa:Clone().Parent = part end
part.CFrame = CFrame.new(0, BASE_Y, 0)
part.Parent = workspace

-- vzdálený lem + tmavé dno pod celým mořem
local EXTENT = LEVELS[#LEVELS].cell * LEVELS[#LEVELS].half
local SKIRT_OFF = EXTENT - 20 + 1024
-- The far seabed plate (not solid). From above it lies at FLOOR_Y and hides the deep under the surface. Under water it
-- drops FLOOR_DEEP below the camera, under every seabed on the map (-880), so it never cuts through deep rock and
-- wrecks: the fog fades the deep in with distance and the plate only darkens the view straight down. (At 110 under the
-- camera it sliced everything deeper with a flat dark line that sank as you dived, user report 2026-11-17.)
local FLOOR_Y = -125
local FLOOR_DEEP = 1000
local FLOOR_SWITCH = 2        -- studs of depth over which it slides down (smooth: no jump as the camera dips)
local skirt = {}
local function skirtPart(name, i, j, y)
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
	p.Material = Enum.Material.SmoothPlastic
	p.Color = DEEP
	p.Size = Vector3.new(2048, 1, 2048)
	p.Parent = part
	table.insert(skirt, {p = p, i = i, j = j, y = y})
	return p
end
for i = -1, 1 do
	for j = -1, 1 do
		if i ~= 0 or j ~= 0 then skirtPart("OceanSkirt", i, j, BASE_Y - 3.5) end
	end
end
-- one plate is enough: underwater the view ends at AtmosphereClient's far walls, from above the skirt hides what lies past it
local floorPart = skirtPart("OceanFloorFar", 0, 0, FLOOR_Y)
-- ... and its four sides, up to the skirt (2026-12-28, the user: "fix that you can see this edge of the map"): from above,
-- a look through the near water passed over the plate's edge 1024 studs out and met the bright sky behind it, a straight
-- line with a corner under the sea. They go down with the plate when you dive.
local SIDE_AT, SIDE_TOP = 1010, BASE_Y - 4
local sides = {}
for k = 0, 3 do
	local p = Instance.new("Part")
	p.Name = "OceanFloorSide"
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
	p.Material = Enum.Material.SmoothPlastic
	p.Color = DEEP
	p.Size = Vector3.new(SIDE_AT * 2 + 2, SIDE_TOP - FLOOR_Y, 1)
	p.Parent = part
	sides[k + 1] = {p = p, off = CFrame.Angles(0, k * math.pi / 2, 0) * CFrame.new(0, (SIDE_TOP - FLOOR_Y) / 2, SIDE_AT)}
end

-- ===== mapa hloubky a souše (jednou při startu) =====
local DN = math.floor((DEPTH_MAX - DEPTH_MIN) / DEPTH_CELL) + 1
local depthGrid = table.create(DN * DN, DEPTH_OUT)
local landGrid = table.create(DN * DN, 0)
local depthReady = false
local function blurGrid(grid, passes, outVal)
	for _ = 1, passes do
		local src = grid
		local dst = table.create(DN * DN, outVal)
		for gz = 0, DN - 1 do
			for gx = 0, DN - 1 do
				local sum, cnt = 0, 0
				for oz = -2, 2 do
					local zz = gz + oz
					if zz >= 0 and zz < DN then
						for ox = -2, 2 do
							local xx = gx + ox
							if xx >= 0 and xx < DN then
								sum += src[zz * DN + xx + 1]; cnt += 1
							end
						end
					end
				end
				dst[gz * DN + gx + 1] = sum / cnt
			end
			if gz % 40 == 0 then task.wait() end
		end
		grid = dst
	end
	return grid
end
task.spawn(function()
	-- mapu počítá server (OceanMapsServer) – klient by se StreamingEnabled neviděl celý svět
	local maps = OceanMaps.Fetch()
	if maps and maps.dn == DN then
		depthGrid = maps.depth
		landGrid = maps.land
	else
		warn("[Ocean3D] mapa hloubky nemá očekávanou velikost")
	end
	depthReady = true
end)

local function sampleGrid(grid, x, z, outVal)
	local fx = (x - DEPTH_MIN) / DEPTH_CELL
	local fz = (z - DEPTH_MIN) / DEPTH_CELL
	if fx < 0 or fz < 0 or fx >= DN - 1 or fz >= DN - 1 then return outVal end
	local ix, iz = math.floor(fx), math.floor(fz)
	local tx, tz = fx - ix, fz - iz
	local b = iz * DN + ix + 1
	local d00, d10, d01, d11 = grid[b], grid[b + 1], grid[b + DN], grid[b + DN + 1]
	return (d00 * (1 - tx) + d10 * tx) * (1 - tz) + (d01 * (1 - tx) + d11 * tx) * tz
end
local function sampleDepth(x, z) return sampleGrid(depthGrid, x, z, DEPTH_OUT) end
local function sampleLand(x, z) return sampleGrid(landGrid, x, z, 0) end

local function depthColor(d)
	if d <= DEPTH_MID then
		local t = d / DEPTH_MID
		t = t * t * (3 - 2 * t)
		return SHALLOW:Lerp(MID, t)
	else
		local t = math.clamp((d - DEPTH_MID) / (DEPTH_DEEP - DEPTH_MID), 0, 1)
		t = 1 - (1 - t) * (1 - t)
		return MID:Lerp(DEEP, t)
	end
end

-- ===== statická data vrcholů (přepočet jen po posunu o SNAP) =====
local BR, BG, BB = table.create(count, 0), table.create(count, 0), table.create(count, 0)
local SHORE, SHL, SH = table.create(count, 0), table.create(count, 0), table.create(count, 0)
local WU, WV = table.create(count, 0), table.create(count, 0)
local TU, TV = table.create(count, 0), table.create(count, 0)
local PX, PY, PZ = table.create(count, 0), table.create(count, 0), table.create(count, 0)
local QX, QY, QZ = table.create(count, 0), table.create(count, 1), table.create(count, 0)
local CR, CG, CB = table.create(count, 0), table.create(count, 0), table.create(count, 0)
local noise = math.noise
local SSX = {0, 1, -1, 0, 0}
local SSZ = {0, 0, 0, 1, -1}

local function refreshVertex(n, cx, cz)
	local wx, wz = cx + OX[n], cz + OZ[n]
	local cs = CS[n]
	local L
	if cs > 7 then
		local o = cs * 0.4
		local r, g, b, ls = 0, 0, 0, 0
		for k = 1, 5 do
			local sx, sz = wx + SSX[k] * o, wz + SSZ[k] * o
			local c = depthColor(sampleDepth(sx, sz))
			r += c.R; g += c.G; b += c.B
			ls += sampleLand(sx, sz)
		end
		BR[n], BG[n], BB[n] = r / 5, g / 5, b / 5
		L = ls / 5
	else
		local c = depthColor(sampleDepth(wx, wz))
		BR[n], BG[n], BB[n] = c.R, c.G, c.B
		L = sampleLand(wx, wz)
	end
	local sa = math.clamp((L - 0.02) / 0.2, 0, 1)
	local sb = 1 - math.clamp((L - 0.55) / 0.3, 0, 1)
	SHORE[n] = depthReady and (sa * sa * (3 - 2 * sa)) * sb or 0
	SHL[n] = L
	SH[n] = noise(wx / 40, wz / 40, 2.2) * 3
	local qx, qz = wx / WARP_SCALE, wz / WARP_SCALE
	local u = wx + noise(qx, qz, 3.7) * WARP_AMP
	local v = wz + noise(qx, qz, 9.1) * WARP_AMP
	if depthReady and L > 0.01 then
		local gx = (sampleLand(wx + 5, wz) - sampleLand(wx - 5, wz)) / 10
		local gz = (sampleLand(wx, wz + 5) - sampleLand(wx, wz - 5)) / 10
		local gm = math.sqrt(gx * gx + gz * gz)
		if gm > 1e-4 then
			local nx, nz = -gx / gm, -gz / gm
			local side = math.clamp(noise(wx / 70, wz / 70, 5.5) * 4, -1, 1)
			local push = SHORE_PUSH * math.min(L * 2, 1)
			u += (nx * 0.5 - nz * side) * push
			v += (nz * 0.5 + nx * side) * push
		end
	end
	WU[n], WV[n] = u / FOAM_TILE, v / FOAM_TILE
end

local lastCX, lastCZ, lastReady
local lastFloorY = FLOOR_Y
local function refreshAll(cx, cz)
	for n = 1, count do refreshVertex(n, cx, cz) end
	-- vzdálený prstenec je plochý a statický
	for _, n in ipairs(lists[3]) do
		em:SetPosition(V[n], Vector3.new(cx + OX[n], 0, cz + OZ[n]))
		em:SetNormal(NR[n], Vector3.yAxis)
		em:SetColor(CL[n], Color3.new(BR[n], BG[n], BB[n]))
		PX[n], PY[n], PZ[n] = OX[n], 0, OZ[n]
		QX[n], QY[n], QZ[n] = 0, 1, 0
		CR[n], CG[n], CB[n] = BR[n], BG[n], BB[n]
	end
end

-- lodě: hladina pod trupem se drží pod podlážkou (voda neprotéká do lodi) – viz ReplicatedStorage.Boats.WaterMask
local WaterMask
do
	local bf = RS:FindFirstChild("Boats")
	local wm = bf and bf:FindFirstChild("WaterMask")
	if wm then WaterMask = require(wm) end
end
local masks = WaterMask and WaterMask.list or {}
local MASK_MARGIN = WaterMask and WaterMask.MARGIN or 3
local MASK_DEPTH = WaterMask and WaterMask.DEPTH or 0.4
local function applyMask(wx, y, wz)
	local wy = BASE_Y + y
	for i = 1, #masks do
		local m = masks[i]
		local dx, dz = wx - m.x, wz - m.z
		if dx * dx + dz * dz < m.r2 then
			local lp = m.inv * Vector3.new(wx, wy, wz)
			local lx, lz = lp.X, lp.Z
			local hl = m.hl
			local hw = 0
			if lz > -hl and lz < hl then
				local w = m.w
				local f = (hl - lz) / (2 * hl) * (#w - 1) + 1     -- -Z = příď -> index od zádi
				local i0 = math.floor(f)
				local t = f - i0
				hw = (w[i0] or 0) * (1 - t) + (w[i0 + 1] or 0) * t
			end
			local d = math.max(math.abs(lx) - hw, math.abs(lz) - hl)
			if d < MASK_MARGIN then
				local floorW = (m.cf * Vector3.new(lx, m.floorY, lz)).Y
				local maxY = floorW - MASK_DEPTH + math.max(d, 0) * (MASK_DEPTH / MASK_MARGIN)
				if wy > maxY then wy = maxY end
			end
		end
	end
	return wy - BASE_Y
end

local drift = Vector2.zero
local statT, statN, statSum = os.clock(), 0, 0
local frame = 0
local splitIdx = 0
local sin, cos, clamp, sqrt = math.sin, math.cos, math.clamp, math.sqrt
local v3, v2, c3 = Vector3.new, Vector2.new, Color3.new
local AR, AG, AB = CREST_ADD.R, CREST_ADD.G, CREST_ADD.B
local SF_R, SF_G, SF_B = SHORE_FOAM.R, SHORE_FOAM.G, SHORE_FOAM.B
local WC_R, WC_G, WC_B = WHITECAP_COLOR.R, WHITECAP_COLOR.G, WHITECAP_COLOR.B
local W0, W1 = WAVE_END[1], WAVE_END[2]
local CULL_KEEP = 48
-- most a vertex can move sideways (Gerstner): the steepness clamp keeps each wave's sideways amplitude <= 0.9 / (k * n)
local function sideMax(list)
	local s = 0
	for _, b in list do s += 0.9 / (b.k * #list) end
	return s
end
local WAVE_SIDE_BASE = sideMax(Ocean.BASE_WAVES) + 4   -- + hull mask / rounding safety
local WAVE_SIDE_SWELL = sideMax(Ocean.SWELL_WAVES)

-- ===== výška hladiny přesně tak, jak je nakreslená (efekty lodí na ní sedí, nezapadnou do vlny) =====
-- Jen jemný prstenec (bez krajních buněk, tam jsou přimknuté vrcholy). Vrátí nil mimo něj.
do
	local OceanSurface = require(RS:WaitForChild("OceanSurface"))
	local C1, HALF1 = LEVELS[1].cell, LEVELS[1].half - 1
	local floor = math.floor
	local function cell(px, pz)
		local fi, fj = (px - lastCX) / C1, (pz - lastCZ) / C1
		local i0, j0 = floor(fi), floor(fj)
		if i0 < -HALF1 or j0 < -HALF1 or i0 >= HALF1 or j0 >= HALF1 then return nil end
		return i0, j0, fi - i0, fj - j0
	end
	OceanSurface.Get = function(x: number, z: number): number?
		if not lastCX then return nil end
		-- najdi bod mřížky, který se vodorovným posunem (Gerstner) vykreslil na (x, z)
		local sx, sz = x, z
		for _ = 1, 3 do
			local i0, j0, tx, tz = cell(sx, sz)
			if not i0 then return nil end
			local a, b, c, d = map1[key(i0, j0)], map1[key(i0 + 1, j0)], map1[key(i0, j0 + 1)], map1[key(i0 + 1, j0 + 1)]
			local dx = ((PX[a] - OX[a]) * (1 - tx) + (PX[b] - OX[b]) * tx) * (1 - tz) + ((PX[c] - OX[c]) * (1 - tx) + (PX[d] - OX[d]) * tx) * tz
			local dz = ((PZ[a] - OZ[a]) * (1 - tx) + (PZ[b] - OZ[b]) * tx) * (1 - tz) + ((PZ[c] - OZ[c]) * (1 - tx) + (PZ[d] - OZ[d]) * tx) * tz
			sx, sz = x - dx, z - dz
		end
		local i0, j0, tx, tz = cell(sx, sz)
		if not i0 then return nil end
		local na, nb, nc, nd = map1[key(i0, j0)], map1[key(i0 + 1, j0)], map1[key(i0, j0 + 1)], map1[key(i0 + 1, j0 + 1)]
		-- behind the camera the mesh is not updated: say "unknown" there, callers fall back to the wave formula
		local fresh = frame - 2
		if (UF[na] or 0) < fresh or (UF[nb] or 0) < fresh or (UF[nc] or 0) < fresh or (UF[nd] or 0) < fresh then return nil end
		local ya, yb = PY[na], PY[nb]
		local yc, yd = PY[nc], PY[nd]
		local h
		-- stejné dělení buňky na trojúhelníky jako při stavbě meshe
		if (i0 + j0) % 2 == 0 then
			if tx + tz <= 1 then h = ya + (yb - ya) * tx + (yc - ya) * tz
			else h = yd + (yc - yd) * (1 - tx) + (yb - yd) * (1 - tz) end
		else
			if tz >= tx then h = ya + (yd - yc) * tx + (yc - ya) * tz
			else h = ya + (yb - ya) * tx + (yd - yb) * tz end
		end
		return BASE_Y + h
	end
end

-- The part never moves: it stays at (0, BASE_Y, 0) and every vertex is written at its world X/Z (OX + cx). Moving
-- the MeshPart 80 studs on a snap broke the sea's sort for that one frame (it was drawn between the lid parts instead
-- of first): from below a big light triangle, cut by a lid edge, flashed at every snap (user, 2026-11-22: "looking
-- up, the surface is still flickering"; video-measured: the flash fell on the CFrame frame, never on the data frame).
-- PX/PY/PZ stay relative to (cx, cz) for the height sampler.
RunService.RenderStepped:Connect(function(dt)
	local t0 = os.clock()
	frame += 1	local cp = cam.CFrame.Position
	local cx = math.floor(cp.X / SNAP + 0.5) * SNAP
	local cz = math.floor(cp.Z / SNAP + 0.5) * SNAP
	local snapped = false
	if cx ~= lastCX or cz ~= lastCZ or depthReady ~= lastReady then
		lastCX, lastCZ, lastReady = cx, cz, depthReady
		snapped = true
		snapId += 1
		refreshAll(cx, cz)
		for _, k in ipairs(skirt) do
			k.p.CFrame = CFrame.new(cx + k.i * SKIRT_OFF, k.y, cz + k.j * SKIRT_OFF)
		end
	end
	local under = math.clamp((Ocean.SurfaceAt(cp) - cp.Y) / FLOOR_SWITCH, 0, 1)
	if cp.Y < FLOOR_Y then under = 1 end   -- below the plate in a dry cave (Frostholm cavern): never over the camera
	under = under * under * (3 - 2 * under)
	local floorY = FLOOR_Y + (math.min(FLOOR_Y, cp.Y - FLOOR_DEEP) - FLOOR_Y) * under
	if snapped or floorY ~= lastFloorY then
		lastFloorY = floorY
		floorPart.CFrame = CFrame.new(cx, floorY, cz)
		for _, s in ipairs(sides) do s.p.CFrame = CFrame.new(cx, floorY, cz) * s.off end
	end

	local far = cp + cam.CFrame.LookVector * SORT_FAR - Vector3.new(0, BASE_Y, 0)
	for k = 1, 3 do em:SetPosition(pin[k], far + SORT_PIN[k]) end

	local gw = Ocean.GetWind()
	drift += v2(gw.X, gw.Z) * FOAM_DRIFT * dt
	local driftU, driftV = drift.X / FOAM_TILE, drift.Y / FOAM_TILE
	local waves = Ocean.GetWaves()
	local nW = #waves
	local norm = math.max(waves.sum, 0.05) * 0.9
	local swellNow = waves.swellScale or 0
	local swellSum = waves.swellSum or 0
	local HH = waves.H
	local hurr, lifts = HH.sea, HH.lift   -- an event at sea (Disasters): bigger waves / the surface itself lifted or sunk
	local eventSea, eventHeight = Disasters.Sea, Disasters.Height
	local MAX_SWELL = Ocean.MAX_SWELL
	local scaleNow = waves.sum / Ocean.BASE_SUM
	local QB, QS = Ocean.Q, Ocean.SWELL_Q
	local t = Ocean.Now()
	local px, pz = cp.X, cp.Z

	-- the sky to mirror (see REFL_NEAR)
	local gloom = (weatherAttrs:GetAttribute("Gloom") :: number?) or 0
	local dawn = Dawn.weight
	local mood = Dawn.palette(Palette.At(Lighting.ClockTime, gloom))
	local opacity = TRANSPARENCY*(1-0.88*dawn)
	if math.abs(part.Transparency-opacity)>0.00001 then part.Transparency=opacity end
	local deep = DEEP:Lerp(Dawn.water,dawn)
	local dayK = SkyState.Compute(Lighting.ClockTime, gloom, (weatherAttrs:GetAttribute("CloudCover") :: number?) or 0.5).daylight
	local uk = UNDER_NIGHT + (1 - UNDER_NIGHT) * dayK
	if math.abs(uk - underK) > 0.005 then
		underK = uk
		em:SetColor(UNDER, c3(UNDER_DAY.R * uk, UNDER_DAY.G * uk, UNDER_DAY.B * uk))
	end
	local bodies = Palette.Bodies(Lighting)
	local ld = bodies.dir
	local lh = math.sqrt(ld.X * ld.X + ld.Z * ld.Z)
	local LX, LZ = lh > 1e-3 and ld.X / lh or 0, lh > 1e-3 and ld.Z / lh or 0
	local useSun = bodies.sunK >= bodies.moonK
	local refl = mood.refl
	local hz = mood.hor:Lerp(mood.zen, 0.25)
	local HR, HG, HB = hz.R, hz.G, hz.B
	local gc = useSun and mood.glow or Palette.MoonGlow
	local GR, GG, GB = gc.R, gc.G, gc.B
	local glowK = useSun and mood.ga * bodies.sunK * (0.4 + 0.6 * bodies.low) or Palette.MoonGlowAlpha * bodies.moonK * 0.8
	local glit = gc:Lerp(Color3.new(1, 1, 1), 0.5)
	local TR, TG, TB = glit.R, glit.G, glit.B
	local glitK = useSun and bodies.sunK * (0.25 + 0.75 * bodies.low) * mood.refl / 0.72 or bodies.moonK * 0.8   -- brightest at sunset
	local nearWater = REFL_NEAR - 28*dawn
	local reflInv = 1 / (REFL_FAR - 220*dawn - nearWater)
	-- the far skirt past the mesh (960+) mirrors the same sky, or it stays a dark band at the horizon (user, sunset
	-- 2026-11-21). Above water only: under water AtmosphereClient tints these parts to the fog.
	if under <= 0 then
		for _, k in ipairs(skirt) do
			if k.i ~= 0 or k.j ~= 0 then
				local dl = math.sqrt(k.i * k.i + k.j * k.j)
				local face = (k.i * LX + k.j * LZ) / dl
				local gk = face > GLOW_W and glowK * (face - GLOW_W) / (1 - GLOW_W) or 0
				local rr, rg, rb = HR + (GR - HR) * gk, HG + (GG - HG) * gk, HB + (GB - HB) * gk
				k.p.Color = c3(deep.R + (rr - deep.R) * refl, deep.G + (rg - deep.G) * refl, deep.B + (rb - deep.B) * refl)
			end
		end
	end

	-- pomalé trhání pěny (část vrcholů za snímek)
	local tw = t0 * SPLIT_SPEED
	if snapped then
		-- po skoku: trhání pěny pro všechny vrcholy hned (jinak by měly hodnoty ze starého místa)
		for k = 1, count do
			local wx, wz = cx + OX[k], cz + OZ[k]
			TU[k] = noise(wx / SPLIT_SCALE, wz / SPLIT_SCALE, tw) * SPLIT_AMP / FOAM_TILE
			TV[k] = noise(wx / SPLIT_SCALE, wz / SPLIT_SCALE, tw + 17.3) * SPLIT_AMP / FOAM_TILE
		end
	end
	for _ = 1, SPLIT_BATCH do
		splitIdx = splitIdx % count + 1
		local wx, wz = cx + OX[splitIdx], cz + OZ[splitIdx]
		TU[splitIdx] = noise(wx / SPLIT_SCALE, wz / SPLIT_SCALE, tw) * SPLIT_AMP / FOAM_TILE
		TV[splitIdx] = noise(wx / SPLIT_SCALE, wz / SPLIT_SCALE, tw + 17.3) * SPLIT_AMP / FOAM_TILE
	end

	-- holes the fine ring can reach at this snap (its vertices stay within ~170 studs of the snap centre + wave shift)
	local holesNear = {}
	for _, h in DryZones.Holes do
		local hx, hz = cx - h.C.X, cz - h.C.Y
		local reach = h.R + 170 + 60
		if hx * hx + hz * hz < reach * reach then table.insert(holesNear, h) end
	end
	local function update(n)
		local ox, oz = OX[n], OZ[n]
		local wx, wz = cx + ox, cz + oz
		local ddx, ddz = wx - px, wz - pz
		local d2 = ddx * ddx + ddz * ddz
		local dist = sqrt(d2)
		local taper = 1
		if dist > W0 then taper = clamp((W1 - dist) / (W1 - W0), 0, 1) end
		local fb = taper / (1 + d2 / (FADE_DIST * FADE_DIST))   -- běžné vlny (slábnou do dálky)
		local fs = swellNow                                      -- obří vlny (neslábnou ani na kraji, aby seděly lodím)
		if hurr then
			local mul, add, calm = eventSea(HH, wx, wz)
			fb *= mul
			fs = math.min(swellNow * calm + add, MAX_SWELL)
		end
		-- strmost nesmí přesáhnout ~0.9, jinak se vlna přehne sama přes sebe (tmavé záhyby)
		local hb = math.min(1, 0.9 / (QB * scaleNow * fb + 1e-6))
		local hs = math.min(1, 0.9 / (QS * fs + 1e-6))
		local sx, sy, sz, nx, ny, nz = 0, 0, 0, 0, 0, 0
		if fb > 0.001 or fs > 0.001 then
			for wi = 1, nW do
				local w = waves[wi]
				local m = w.swell and fs or fb
				if m > 0.0005 then
					local th = w.k * (w.dx * wx + w.dz * wz) - w.w * t + w.ph
					local s, c = sin(th), cos(th)
					local am = w.A * m
					local hq = w.swell and hs or hb
					local qa = w.q * am * hq
					sx += qa * w.dx * c
					sz += qa * w.dz * c
					sy += am * s
					local wa = w.k * am
					nx -= w.dx * wa * c
					nz -= w.dz * wa * c
					ny -= w.q * wa * s * hq
				end
			end
		end
		local lift = 0
		if lifts then
			local gx, gz
			lift, gx, gz = eventHeight(HH, wx, wz)
			nx -= gx
			nz -= gz
		end
		local X, Y, Z = ox + sx, sy + lift, oz + sz
		if #masks > 0 and LV[n] == 1 then Y = applyMask(cx + X, Y, cz + Z) end
		if LV[n] == 1 then   -- dry shafts (DryZones.Holes): the water sinks into the rock lining instead of crossing the shaft
			for _, h in holesNear do
				local hx, hz = cx + X - h.C.X, cz + Z - h.C.Y
				if hx * hx + hz * hz < h.R * h.R then Y = HOLE_SINK end
			end
		end
		PX[n], PY[n], PZ[n] = X, Y, Z
		-- the foam's UV drifts ~0.015 studs a frame: written every 4th update of a vertex (and at once after a snap or
		-- when the vertex comes back from behind the camera), a quarter of the mesh calls for no visible difference
		local uc = (UC[n] or 0) + 1
		UC[n] = uc
		local setUV = snapped or uc % 4 == 0 or (UF[n] or 0) < frame - 2
		UF[n] = frame
		local nv = v3(nx, 1 + ny, nz).Unit
		QX[n], QY[n], QZ[n] = nv.X, nv.Y, nv.Z
		-- no waves here (calm sea far out): position and normal are exactly what was written last time at this snap
		local flat = LV[n] ~= 1 and lift == 0 and not (fb > 0.001 or fs > 0.001)
		if not (flat and FLAT[n] == snapId) then
			em:SetPosition(V[n], v3(cx + X, Y, cz + Z))
			em:SetNormal(NR[n], nv)
		end
		FLAT[n] = flat and snapId or nil
		if setUV then em:SetUV(UV[n], v2(WU[n] + TU[n] - driftU, WV[n] + TV[n] - driftV)) end
		local h = clamp(sy / (norm * fb + swellSum * fs * 0.9 + 0.05) * 0.5 + 0.5, 0, 1)
		h = h * h * math.min(1, fb + fs)
		local r, g, b = BR[n] + AR * h, BG[n] + AG * h, BB[n] + AB * h
		if dawn>0 then
			-- Preserve the actual shelf depth and directional wave normals.
			local shelf = clamp((BG[n]-DEEP.G)*3.7,0,1)
			local slope = nv.X*LX+nv.Z*LZ
			local crest = h*(0.65+0.35*clamp(0.5+5*slope,0,1))
			local shine = clamp(5*slope-0.18,0,1)^3*crest
			local water = Dawn.water:Lerp(Dawn.shelf,shelf)
			r += (water.R+0.09*crest+0.35*shine-r)*dawn
			g += (water.G+0.165*crest+0.27*shine-g)*dawn
			b += (water.B+0.13*crest+0.15*shine-b)*dawn
		end
		if dist > nearWater then
			local face = (ddx * LX + ddz * LZ) / dist   -- 1 = straight toward the sun / moon
			local fr = (dist - nearWater) * reflInv
			fr = refl * (fr >= 1 and 1 or fr * fr * (3 - 2 * fr))
			local gk = face > GLOW_W and glowK * (face - GLOW_W) / (1 - GLOW_W) or 0
			local rr, rg, rb = HR + (GR - HR) * gk, HG + (GG - HG) * gk, HB + (GB - HB) * gk
			r, g, b = r + (rr - r) * fr, g + (rg - g) * fr, b + (rb - b) * fr
			if face > GLIT_W and glitK > 0 then
				local q = (face - GLIT_W) / (1 - GLIT_W)
				local gl = glitK * q * q * (0.3 + 0.7 * h)
				r, g, b = r + (TR - r) * gl, g + (TG - g) * gl, b + (TB - b) * gl
			end
		end
		local wc = clamp((-ny - WHITECAP_START) / WHITECAP_RANGE, 0, 1) * WHITECAP_MIX * math.min(1, fb + fs)
		if wc > 0.01 then r, g, b = r + (WC_R - r) * wc, g + (WC_G - g) * wc, b + (WC_B - b) * wc end
		if lift > 5 then   -- the rogue wave breaks white along its crest
			local k = math.min((lift - 5) / 9, 1) ^ 2 * 0.6
			r, g, b = r + (WC_R - r) * k, g + (WC_G - g) * k, b + (WC_B - b) * k
		elseif lift < 0 then   -- the maelstrom's throat is dark
			local k = 1 + lift * 0.035
			r, g, b = r * k, g * k, b * k
		end
		local sh = SHORE[n]
		if sh > 0.01 then
			local near = clamp((SHORE_NEAR[2] - dist) / (SHORE_NEAR[2] - SHORE_NEAR[1]), 0, 1)
			local p = sin(t * SHORE_SPEED - SHL[n] * SHORE_FREQ + SH[n])
			local f = sh * (SHORE_BASE + SHORE_PULSE * near * (p > 0 and p * p or 0))
			r, g, b = r + (SF_R - r) * f, g + (SF_G - g) * f, b + (SF_B - b) * f
		end
		CR[n], CG[n], CB[n] = r, g, b
		em:SetColor(CL[n], c3(r, g, b))
	end

	-- blízký prstenec každý snímek, střední napůl (střídavě), vzdálený jen UV občas
	-- Vertices well behind the camera are not updated (2026-11-21, perf): nothing there is on screen. Kept: everything
	-- within CULL_KEEP studs (your boat, your feet), everything inside a 101-degree cone either side of the view (the
	-- screen's edge is at about 60), everything when the camera looks steeply up or down, and every vertex on a snap.
	-- A vertex that turns into view is updated in that same frame, before it is drawn.
	local look = cam.CFrame.LookVector
	local lfl = sqrt(look.X * look.X + look.Z * look.Z)
	local cull = not snapped and math.abs(look.Y) < 0.6 and lfl > 0.1
	local clx, clz = look.X / math.max(lfl, 0.1), look.Z / math.max(lfl, 0.1)
	local function behind(n)
		local ddx, ddz = cx + OX[n] - px, cz + OZ[n] - pz
		local dot = ddx * clx + ddz * clz
		if dot >= 0 then return false end
		local d2 = ddx * ddx + ddz * ddz
		return d2 > CULL_KEEP * CULL_KEEP and dot * dot > 0.04 * d2
	end
	-- 2026-11-22 perf: off-screen vertices are not updated, tested against the real view frustum (the camera is final
	-- here: every camera writer is a BindToRenderStep, and those all run before RenderStepped). A vertex is kept while
	-- it is within `margin` of the frustum: 1.5 cells (every vertex of any on-screen triangle) + the most the current
	-- waves can move it (vertical + Gerstner sideways). Near a DryZones hole (sunk water) the old cone is used.
	local cf = cam.CFrame
	local tight = not snapped
	for _, h in DryZones.Holes do
		local hx, hz = px - h.C.X, pz - h.C.Y
		if hx * hx + hz * hz < (h.R + 200) * (h.R + 200) then tight = false end
	end
	local LX_, LY_, LZ_ = look.X, look.Y, look.Z
	local rv, uv = cf.RightVector, cf.UpVector
	local RX_, RY_, RZ_, UX_, UY_, UZ_ = rv.X, rv.Y, rv.Z, uv.X, uv.Y, uv.Z
	local tanV = math.tan(math.rad(cam.FieldOfView) * 0.5)
	local vp = cam.ViewportSize
	local tanH = tanV * vp.X / math.max(vp.Y, 1)
	local secH, secV = sqrt(1 + tanH * tanH), sqrt(1 + tanV * tanV)
	local hasSwell = swellNow > 0.001 or hurr
	local moveMax = waves.sum * (hurr and 2.4 or 1) + WAVE_SIDE_BASE + (lifts and Disasters.HEIGHT_MAX or 0)
		+ (hasSwell and (swellSum * MAX_SWELL + WAVE_SIDE_SWELL) or 0)
	local dyc = BASE_Y - cp.Y
	local keep2 = CULL_KEEP * CULL_KEEP
	local function hidden(n, margin)
		local ddx, ddz = cx + OX[n] - px, cz + OZ[n] - pz
		if ddx * ddx + ddz * ddz < keep2 then return false end
		local fz = ddx * LX_ + dyc * LY_ + ddz * LZ_
		local fx = ddx * RX_ + dyc * RY_ + ddz * RZ_
		if (fx < 0 and -fx or fx) - fz * tanH > margin * secH then return true end
		local fy = ddx * UX_ + dyc * UY_ + ddz * UZ_
		return (fy < 0 and -fy or fy) - fz * tanV > margin * secV
	end
	local m1 = 1.5 * LEVELS[1].cell + moveMax
	local m2 = 1.5 * LEVELS[2].cell + moveMax
	local m3 = 1.5 * LEVELS[3].cell + moveMax
	local function morphStep(n)
		local a, b, w = MA[n], MB[n], MW[n]
		local X = PX[a] + (PX[b] - PX[a]) * w
		local Y = PY[a] + (PY[b] - PY[a]) * w
		local Z = PZ[a] + (PZ[b] - PZ[a]) * w
		em:SetPosition(V[n], v3(cx + X, Y, cz + Z))
		em:SetNormal(NR[n], v3(QX[a] + (QX[b] - QX[a]) * w, QY[a] + (QY[b] - QY[a]) * w, QZ[a] + (QZ[b] - QZ[a]) * w).Unit)
		em:SetUV(UV[n], v2(WU[n] + TU[n] - driftU, WV[n] + TV[n] - driftV))
		em:SetColor(CL[n], c3(CR[a] + (CR[b] - CR[a]) * w, CG[a] + (CG[b] - CG[a]) * w, CB[a] + (CB[b] - CB[a]) * w))
	end
	local morphsDone = false
	-- a tile is skipped only when its centre is farther than margin + its radius outside the frustum, so no vertex in
	-- it could pass the per-vertex test: never fewer updates than that test
	local function tileHidden(tl, margin)
		local ddx, ddz = cx + tl.ox - px, cz + tl.oz - pz
		local R = tl.r
		local kr = CULL_KEEP + R
		if ddx * ddx + ddz * ddz < kr * kr then return false end
		local mm = margin + R
		local fz = ddx * LX_ + dyc * LY_ + ddz * LZ_
		local fx = ddx * RX_ + dyc * RY_ + ddz * RZ_
		if (fx < 0 and -fx or fx) - fz * tanH > mm * secH then return true end
		local fy = ddx * UX_ + dyc * UY_ + ddz * UZ_
		return (fy < 0 and -fy or fy) - fz * tanV > mm * secV
	end
	if tight then
		-- morph (seam) vertices on screen first: the two partners each one is drawn between must be fresh too, even
		-- when they lie off screen (a partner can be a whole coarse cell away)
		table.clear(forced)
		local mOn = {}
		for _, n in ipairs(morphs) do
			if not hidden(n, 1.5 * CS[n] + moveMax) then
				table.insert(mOn, n)
				table.insert(forced, MA[n])
				table.insert(forced, MB[n])
			end
		end
		local par = frame % 2
		local odd = par == 1
		-- tiles only screen out whole off-screen blocks; inside a kept tile every vertex still gets the exact test
		for _, tl in tiles[1] do
			if not tileHidden(tl, m1) then
				for _, n in tl.verts do
					if not hidden(n, m1) then update(n) end
				end
			end
		end
		for _, tl in tiles[2] do
			if not tileHidden(tl, m2) then
				for _, n in tl.verts do
					if (P2[n] == par or (UF[n] or 0) < frame - 1) and not hidden(n, m2) then update(n) end
				end
			end
		end
		for _, tl in tiles[3] do
			if not tileHidden(tl, m3) then
				for _, n in tl.verts do
					if (odd or (UF[n] or 0) < frame - 1) and not hidden(n, m3) then update(n) end
				end
			end
		end
		for _, n in forced do
			if UF[n] ~= frame then
				local lv = LV[n]
				if lv == 1 or (lv == 2 and (P2[n] == par or (UF[n] or 0) < frame - 1)) or (lv == 3 and (odd or (UF[n] or 0) < frame - 1)) then
					update(n)
				end
			end
		end
		for _, n in mOn do morphStep(n) end
		morphsDone = true
	else
	for _, n in ipairs(lists[1]) do
		if not (cull and behind(n)) then update(n) end
	end
	local l2 = lists[2]
	if snapped then
		for _, n in ipairs(l2) do update(n) end            -- po skoku všechno najednou (žádné probliknutí)
	else
		for k = 1 + frame % 2, #l2, 2 do
			local n = l2[k]
			if not (cull and behind(n)) then update(n) end
		end
	end
	-- vzdálený prstenec: jen obří vlny (základní jsou tam už plochá), polovina snímků
	if snapped or frame % 2 == 1 then
		for _, n in ipairs(lists[3]) do
			if not (cull and behind(n)) then update(n) end
		end
	end
	end
	-- přimknuté hranové vrcholy = přesně na úsečce mezi sousedy hrubé mřížky
	if not morphsDone then
		for _, n in ipairs(morphs) do morphStep(n) end
	end

	statN += 1
	statSum += os.clock() - t0
	if t0 - statT > 10 then
		local wth = Ocean.GetWeather()
		print(string.format("[Ocean3D] %d vrcholů | update %.2f ms | počasí %s%s | vlny x%.2f | vítr %.0f studs/s %.0f°",
			count, statSum / statN * 1000, wth.State, wth.NextState ~= "" and (" -> " .. wth.NextState) or "",
			wth.WaveScale, wth.WindSpeed, wth.WindAngle))
		statT, statN, statSum = t0, 0, 0
	end
end)
