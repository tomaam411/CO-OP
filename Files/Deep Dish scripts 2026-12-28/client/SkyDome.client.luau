--!strict
-- SkyDome: a see-through low-poly dome round the camera that paints the sky's mood over the skybox (SkyPalette): azure
-- by day, lavender and peach at golden hour, cobalt and violet at dusk, navy to cerulean at night, with a glow round the
-- sun (wide and warm when it is low) and a silver halo round the moon (2026-11-21, user brief + "the same for the moon").
-- Why a dome: neither Atmosphere nor the Sky can recolour the upper sky (tested 2026-11-21: Offset 1 only covers the
-- horizon band, a blank or missing skybox falls back to Roblox's default blue). Self-lit Neon, so the sun, moon, stars
-- and sun rays still show through it; vertex alpha fades it out at the horizon (a hard edge without it); 1000 studs out,
-- so islands and cloud meshes nearer than that are drawn in front of it. Off under water and in the dry cave.
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local Dawn = require(script.Parent.Menu.Dawn)
local RS = game:GetService("ReplicatedStorage")
local AssetService = game:GetService("AssetService")
local Ocean = require(RS:WaitForChild("OceanCore"))
local DryZones = require(RS:WaitForChild("DryZones"))
local Palette = require(RS:WaitForChild("SkyPalette"))
local weather = RS:WaitForChild("Weather")
local camera = workspace.CurrentCamera

local R = 1000                  -- studs (a MeshPart stays under 2048 across)
local SQUASH = 0.9              -- zenith at 900
local DROP = 20                 -- the base ring sits this far under the camera: no gap at the horizon
local ELEV = {0, 4, 9, 16, 25, 36, 50, 68, 90}
local SEG = 32
local TRANSPARENCY = 0.3        -- with vertex alpha <= ~0.7, the tint never covers more than about half the sky
local smooth = Palette.Smooth

local em = AssetService:CreateEditableMesh()
type Vert = {c: number, dir: Vector3, e: number}
local verts: {Vert} = {}
local rows: {{{v: number, c: number, n: number}}} = {}
for ri, e in ELEV do
	rows[ri] = {}
	local n = e == 90 and 1 or SEG
	for s = 1, n do
		local a = (s - 1) / SEG * math.pi * 2 + (ri % 2) * math.pi / SEG   -- staggered rows: faceted, not striped
		local ce, se = math.cos(math.rad(e)), math.sin(math.rad(e))
		local p = Vector3.new(math.cos(a) * ce * R, se * R * SQUASH, math.sin(a) * ce * R)
		local c = em:AddColor(Color3.new(), 0)
		rows[ri][s] = {v = em:AddVertex(p), c = c, n = em:AddNormal(-p.Unit)}
		table.insert(verts, {c = c, dir = (p - Vector3.new(0, DROP, 0)).Unit, e = e})   -- as seen from the camera
	end
end
local function tri(a, b, c)
	local f = em:AddTriangle(a.v, b.v, c.v)
	em:SetFaceColors(f, {a.c, b.c, c.c})
	em:SetFaceNormals(f, {a.n, b.n, c.n})
end
for ri = 1, #ELEV - 1 do
	local A, B = rows[ri], rows[ri + 1]
	for s = 1, SEG do
		local s2 = s % SEG + 1
		if #B == 1 then
			tri(A[s], A[s2], B[1])
		else
			tri(A[s], A[s2], B[s])
			tri(A[s2], B[s2], B[s])
		end
	end
end

-- Draw order (as Ocean3DClient SORT_FAR): see-through objects are drawn by how far the centre of what is drawn lies ahead.
-- The dome is the furthest thing there is, so a pin-sized clear triangle far ahead makes it always the first. Without it
-- the dome was drawn now before, now after the fog at the map's edge while the camera turned: flicker (2026-12-28).
local SORT_FAR = 9000
local SORT_PIN = {Vector3.zero, Vector3.new(0.01, 0, 0), Vector3.new(0, 0, 0.01)}
local pin = {}
do
	local clear, n = em:AddColor(Color3.new(), 0), em:AddNormal(Vector3.yAxis)
	for k = 1, 3 do pin[k] = em:AddVertex(SORT_PIN[k]) end
	local f = em:AddTriangle(pin[1], pin[2], pin[3])
	em:SetFaceColors(f, {clear, clear, clear})
	em:SetFaceNormals(f, {n, n, n})
end

local ok, made = pcall(function()
	return AssetService:CreateMeshPartAsync(Content.fromObject(em), {CollisionFidelity = Enum.CollisionFidelity.Box, RenderFidelity = Enum.RenderFidelity.Precise})
end)
if not ok then
	warn("SkyDome: could not build the dome mesh: " .. tostring(made))
	return
end
local dome = made :: MeshPart
dome.Name = "SkyDome"
dome.Anchored, dome.CanCollide, dome.CanQuery, dome.CanTouch, dome.CastShadow = true, false, false, false, false
dome.Material = Enum.Material.Neon
dome.DoubleSided = true
dome.Transparency = TRANSPARENCY
dome.Parent = workspace

-- The moon's halo: at night the haze fogs the dome 1000 studs out, so the halo is a BillboardGui (no fog) 400 studs
-- toward the moon, stepped rings of the halo colour: faceted, like the rest of the sky. Islands in front hide it.
local HALO_DIST, HALO_SIZE = 400, 260
local haloAnchor = Instance.new("Part")
haloAnchor.Name = "MoonHalo"
haloAnchor.Anchored, haloAnchor.CanCollide, haloAnchor.CanQuery, haloAnchor.CanTouch, haloAnchor.CastShadow = true, false, false, false, false
haloAnchor.Transparency = 1
haloAnchor.Size = Vector3.one
haloAnchor.Parent = workspace
local halo = Instance.new("BillboardGui")
halo.Size = UDim2.fromScale(HALO_SIZE, HALO_SIZE)
halo.LightInfluence = 0
halo.MaxDistance = math.huge
halo.Parent = haloAnchor
local RINGS = {1, 0.72, 0.5, 0.34, 0.22}
local rings: {Frame} = {}
for i, sc in RINGS do
	local f = Instance.new("Frame")
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromScale(0.5, 0.5)
	f.Size = UDim2.fromScale(sc, sc)
	f.BorderSizePixel = 0
	f.BackgroundColor3 = Palette.MoonGlow
	f.ZIndex = i
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0.5, 0)
	c.Parent = f
	f.Parent = halo
	rings[i] = f
end

local airK = 0
RunService.RenderStepped:Connect(function(dt: number)
	local cp = camera.CFrame.Position
	local inAir = cp.Y > Ocean.SurfaceAt(cp) + 0.2 and not DryZones.Contains(cp)
	airK += ((inAir and 1 or 0) - airK) * math.min(dt * 8, 1)
	if airK < 0.01 then
		if dome.Transparency ~= 1 then dome.Transparency = 1 end
		halo.Enabled = false
		return
	end
	local far = camera.CFrame.LookVector * SORT_FAR + Vector3.new(0, DROP, 0)
	for k = 1, 3 do em:SetPosition(pin[k], far + SORT_PIN[k]) end
	dome.CFrame = CFrame.new(cp.X, cp.Y - DROP, cp.Z)   -- an EditableMesh part keeps the mesh's own origin (the base centre)

	local m = Dawn.palette(Palette.At(Lighting.ClockTime, (weather:GetAttribute("Gloom") :: number?) or 0))
	local b = Palette.Bodies(Lighting)
	-- the sun's glow: a small halo when high, a wide warm fan along the horizon when low
	local sunW = 0.93 - 0.35 * b.low
	local sunA = m.ga * b.sunK * (0.45 + 0.55 * b.low)
	local moonA = Palette.MoonGlowAlpha * b.moonK
	local fogT, fogC = ((Lighting:GetAttribute("FogTint") :: number?) or 0), ((Lighting:GetAttribute("FogTintColor") :: Color3?) or Color3.new())   -- the fog at the map's edge (VoidFog): the whole dome turns into its grey
	local neon, own = Palette.NeonIn(fogC), dome.Color   -- the vertex colours are multiplied by the part's own Color
	fogC = Color3.new(math.min(neon.R / own.R, 1), math.min(neon.G / own.G, 1), math.min(neon.B / own.B, 1))
	dome.Transparency = TRANSPARENCY + (0.03 - TRANSPARENCY) * fogT
	-- the halo: each ring adds a little, so the glow steps up toward the moon
	local hk = (1 - fogT) * b.moonK * airK * (1 - ((weather:GetAttribute("Gloom") :: number?) or 0))
	halo.Enabled = hk > 0.01
	if halo.Enabled then
		haloAnchor.CFrame = CFrame.new(cp + b.moon * HALO_DIST)
		for _, f in rings do f.BackgroundTransparency = 1 - 0.07 * hk end
	end
	for _, v in verts do
		local k = smooth(0, 60, v.e)
		local col = m.hor:Lerp(m.zen, k)
		local a = m.ha + (m.za - m.ha) * k
		if v.e == 0 then a *= 0.6 end
		local gs = smooth(sunW, 0.998, v.dir:Dot(b.sun))
		if gs > 0 and sunA > 0 then
			col = col:Lerp(m.glow, gs * b.sunK)
			a = math.max(a, sunA * gs)
		end
		local gm = smooth(0.9, 0.999, v.dir:Dot(b.moon))
		if gm > 0 and moonA > 0 then
			col = col:Lerp(Palette.MoonGlow, gm * b.moonK)
			a = math.max(a, moonA * gm)
		end
		if fogT > 0 then col, a = col:Lerp(fogC, fogT), a + (1 - a) * fogT end
		em:SetColor(v.c, col)
		em:SetColorAlpha(v.c, math.clamp(a * airK, 0, 1))
	end
end)
