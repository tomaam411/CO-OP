--!strict
-- AtmosphereClient: JEDINÝ skript, který píše do Lighting. Každý snímek:
--   1) z hodin (Lighting.ClockTime ze serveru) a počasí spočítá nebe/noc/mlhu (SkyState),
--   2) pod hladinou to plynule prolne s podvodním vzhledem podle hloubky (UnderwaterConfig):
--      světlo slunce a okolí tmavne, Atmosphere houstne a barví se, takže se opravdu ztmaví prostředí (ne jen filtr kamery).
-- Server (DayNightCycle) řídí jen čas a lucerny -> všichni hráči vidí stejný den, noc i hloubku a server nic nepřepisuje.
-- Pod hladinou se odlišuje "kamera pod vlnou" (plynulý přechod, žádné přepínání) a "tam je opravdu voda" (OceanMaps),
-- takže pod ostrovem nebo v loužích u břehu žádná podvodní mlha nevzniká.
local RunService = game:GetService("RunService")
local Players = game:GetService("Players")
local Lighting = game:GetService("Lighting")
local Dawn = require(script.Parent.Menu.Dawn)
local RS = game:GetService("ReplicatedStorage")
local Ocean = require(RS:WaitForChild("OceanCore"))
local OceanMaps = require(RS:WaitForChild("OceanMaps"))
local SkyState = require(RS:WaitForChild("SkyState"))
local Palette = require(RS:WaitForChild("SkyPalette"))
local Cfg = require(RS:WaitForChild("UnderwaterConfig"))
local Biomes = require(RS:WaitForChild("Biomes")) :: any
local Waters = require(RS:WaitForChild("Waters")) :: any
local DryZones = require(RS:WaitForChild("DryZones"))
local IslandMoods = require(RS:WaitForChild("IslandMoods"))
local Interiors = require(RS:WaitForChild("Interiors")) :: any
local VoidZone = require(RS:WaitForChild("VoidZone"))   -- the everyday horizon haze + the heavy fog round the map
local weather = RS:WaitForChild("Weather")
local camera = workspace.CurrentCamera

local STOPS = Cfg.Stops
local FADE_RATE = 10       -- 1/s, vyhlazení přechodu hladina <-> pod vodou
local PARTICLE_ON = 0.5

local function smooth(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end
local function lerp(a: number, b: number, f: number): number
	return a + (b - a) * f
end
local function scaleColor(c: Color3, m: number): Color3
	return Color3.new(c.R * m, c.G * m, c.B * m)
end

-- Phase 3 biome tint: the depth stops decide HOW dark the water is, the biome under the camera decides its HUE
-- (kelp teal, arch blue, trench grey-cyan, glow-forest indigo). Eased over ~3 s so crossing a border never pops.
local BIOME_TINT_DEPTH = 40     -- studs: tint fades in with depth (the surface keeps the shared reef look)
local BIOME_TINT_MAX = 0.6
local biomeCol = Biomes.Info.UltraShallow.Fog :: Color3
local function retint(fog: Color3, d: number, dt: number): Color3
	local p = camera.CFrame.Position
	local want = Waters.Fog(p.X, p.Z) :: Color3   -- a named water has its own hue
	biomeCol = biomeCol:Lerp(want, math.clamp(dt * 0.35, 0, 1))
	local bf, bb = math.max(fog.R, fog.G, fog.B), math.max(biomeCol.R, biomeCol.G, biomeCol.B, 1e-3)
	return fog:Lerp(scaleColor(biomeCol, bf / bb), smooth(d / BIOME_TINT_DEPTH) * BIOME_TINT_MAX)
end

-- ===== objekty =====
local atm = Lighting:WaitForChild("Atmosphere") :: Atmosphere
local sunRays = Lighting:FindFirstChildOfClass("SunRaysEffect")
local skyObj = Lighting:FindFirstChildOfClass("Sky")
local starCount = skyObj and skyObj.StarCount or 0
local skyHidden = false
-- vzdálený lem a dno moře (staví Ocean3DClient) mají pevnou tmavou barvu -> pod vodou je přebarvit na mlhu, ať v dálce nejsou pruhy
local farParts: {BasePart} = {}
local farBase: {[BasePart]: Color3} = {}
local farMat: {[BasePart]: Enum.Material} = {}
local farTinted = false
local function gatherFarParts()
	local ocean = workspace:FindFirstChild("Ocean3D")
	if not ocean then return end
	for _, p in ipairs(ocean:GetChildren()) do
		if p:IsA("BasePart") and (p.Name == "OceanSkirt" or p.Name == "OceanFloorFar") then
			table.insert(farParts, p)
			farBase[p] = p.Color
			farMat[p] = p.Material
		end
	end
end

local grade = Instance.new("ColorCorrectionEffect")
grade.Name = "SkyGrade"
grade.Parent = Lighting
local cc = Instance.new("ColorCorrectionEffect")
cc.Name = "UnderwaterColor"
cc.Parent = Lighting

-- hladina zespodu (plochá deska těsně pod vlnami)
local lid = Instance.new("Part")
lid.Name = "UnderwaterSurface"
lid.Anchored, lid.CanCollide, lid.CanQuery, lid.CanTouch, lid.CastShadow = true, false, false, false, false
lid.Material = Enum.Material.Neon   -- self-lit: from below the surface should glow like the sky behind it
lid.Color = Cfg.LidColor
lid.Transparency = 1
-- paper-thin: at 0.2 the side faces of neighbouring see-through parts showed as a hard line across the surface
local LID_T = 0.001   -- engine minimum; 0.02 still left a faint seam line at low viewing angles
local RINGS = 4   -- transparency steps between the window and the opaque frame (2 steps showed as a visible edge)
lid.Size = Vector3.new(2048, LID_T, 2048)
-- moving light net on the underside of the surface (reef reference look); reuses the caustics texture
local RIP = Cfg.LidRipple
local ripple = Instance.new("Texture")
ripple.Name = "SurfaceRipple"
ripple.Texture = RS:WaitForChild("OceanAssets"):WaitForChild("TextureIds"):GetAttribute("Caustics")
ripple.Face = Enum.NormalId.Bottom
ripple.StudsPerTileU, ripple.StudsPerTileV = RIP.Tile, RIP.Tile
ripple.Transparency = 1
-- Snell's window: the lid is 5 parts. Straight up (inside ~48.6° of vertical) a see-through "window" shows the sky and
-- sun; at grazing angles 4 opaque frame parts keep the glowing ceiling the far walls are matched to. All edges sit on
-- the ripple tile grid, so one texture offset stays seamless across the 5 parts.
-- [1] window, then RINGS rings of 4 parts stepping down in transparency (hide the square edge), last 4 = opaque frame
local surfParts: {Part} = {}
for k = 1, 5 + 4 * RINGS do
	local s = lid:Clone()
	s.Name = k == 1 and "UnderwaterSurface" or "UnderwaterSurfaceFrame"
	s.Parent = workspace
	surfParts[k] = s
end
local ripples: {Texture} = {}
for k, s in ipairs(surfParts) do
	local r = ripple:Clone()
	r.Parent = s
	ripples[k] = r
end
-- Far walls: with the lid above and Ocean3D's seabed plate below they close the underwater view into a box. Without
-- them a strip of empty sky shows at the horizon, between the plate's edge and the surface: a dark line across the view.
-- They hang from the lid, so no gap can open under it; WALL_HALF keeps them inside the plate (2048 wide, centred up to
-- 44 studs off the camera).
local WALL_HALF = 976
local walls: {Part} = {}
for k = 1, 4 do
	local w = lid:Clone()
	w:ClearAllChildren()
	w.Name = "UnderwaterWall"
	w.Size = Vector3.new(2048, 2048, 1)
	w.Parent = workspace
	walls[k] = w
end

-- depth fog: faint sheets under the camera hide the deep gradually (Cfg.DepthFog)
local DF = Cfg.DepthFog
local fogLayers: {Part} = {}
for i = 1, DF.Layers do
	local f = Instance.new("Part")
	f.Name = "DepthFog"
	f.Anchored, f.CanCollide, f.CanQuery, f.CanTouch, f.CastShadow = true, false, false, false, false
	f.Material = Enum.Material.SmoothPlastic
	f.Size = Vector3.new(2048, 0.05, 2048)
	f.Transparency = 1
	f.Parent = workspace
	fogLayers[i] = f
end

-- částečky ve vodě kolem hráče
local holder = Instance.new("Part")
holder.Name = "UnderwaterParticles"
holder.Anchored, holder.CanCollide, holder.CanQuery, holder.CanTouch = true, false, false, false
holder.Transparency = 1
holder.Size = Vector3.new(40, 24, 40)
holder.Parent = workspace
local pe = Instance.new("ParticleEmitter")
pe.Shape = Enum.ParticleEmitterShape.Box
pe.ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume
pe.Rate = 120
pe.Lifetime = NumberRange.new(4, 7)
pe.Speed = NumberRange.new(0.2, 0.8)
pe.SpreadAngle = Vector2.new(180, 180)
pe.Acceleration = Vector3.new(0, -0.15, 0)
pe.Size = NumberSequence.new({NumberSequenceKeypoint.new(0, 0.06), NumberSequenceKeypoint.new(1, 0.1)})
pe.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.3, 0.75),
	NumberSequenceKeypoint.new(0.5, 0.5), NumberSequenceKeypoint.new(0.7, 0.75),
	NumberSequenceKeypoint.new(1, 1)})
pe.LightEmission = 0.3
pe.Enabled = false
pe.Parent = holder

-- an island's motes (IslandMoods): pale spores drifting in the air round the camera, left where they were emitted
local moteHolder = Instance.new("Part")
moteHolder.Name = "IslandMotes"
moteHolder.Anchored, moteHolder.CanCollide, moteHolder.CanQuery, moteHolder.CanTouch = true, false, false, false
moteHolder.Transparency = 1
moteHolder.Size = Vector3.new(80, 30, 80)
moteHolder.Parent = workspace
local motes = Instance.new("ParticleEmitter")
motes.Shape = Enum.ParticleEmitterShape.Box
motes.ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume
motes.Rate = 0
motes.Lifetime = NumberRange.new(6, 10)
motes.Speed = NumberRange.new(0.3, 1.0)
motes.SpreadAngle = Vector2.new(180, 180)
motes.Acceleration = Vector3.new(0, 0.06, 0)
motes.Size = NumberSequence.new({NumberSequenceKeypoint.new(0, 0.14), NumberSequenceKeypoint.new(1, 0.2)})
motes.Transparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.25, 0.25),
	NumberSequenceKeypoint.new(0.75, 0.25), NumberSequenceKeypoint.new(1, 1)})
motes.LightEmission = 1
motes.Parent = moteHolder
local isleE, isleNow = 0, nil :: IslandMoods.Mood?   -- eased weight of the island air; the last mood met (fades out with it)

-- zarážka hloubky -> interpolované hodnoty
type Mixed = {density: number, haze: number, color: Color3, sun: number, amb: number, exposure: number, sat: number, contrast: number, tint: Color3}
local function mixStops(d: number): Mixed
	local first, last = STOPS[1], STOPS[#STOPS]
	if d <= first.d then return first end
	if d >= last.d then return last end
	for i = 2, #STOPS do
		local b = STOPS[i]
		if d <= b.d then
			local a = STOPS[i - 1]
			local f = smooth((d - a.d) / (b.d - a.d))
			return {
				density = lerp(a.density, b.density, f), haze = lerp(a.haze, b.haze, f),
				color = a.color:Lerp(b.color, f), sun = lerp(a.sun, b.sun, f), amb = lerp(a.amb, b.amb, f),
				exposure = lerp(a.exposure, b.exposure, f), sat = lerp(a.sat, b.sat, f),
				contrast = lerp(a.contrast, b.contrast, f), tint = a.tint:Lerp(b.tint, f),
			}
		end
	end
	return last
end

-- Floor clarity (Cfg.FloorClear): eased 0..1 = the biome's Clear × how close the seabed straight below the camera is.
-- Only the camera's own water changes, never the stop colours, so the depth-fog sheets and the far plate that hide the
-- deep from the surface stay as they were.
local FC = Cfg.FloorClear
local floorRP = RaycastParams.new()
floorRP.FilterType = Enum.RaycastFilterType.Include
floorRP.FilterDescendantsInstances = {workspace:WaitForChild("World")}
local clear = 0
local function clearer(u: Mixed, p: Vector3, dt: number): Mixed
	local want = 0
	local amount = (Biomes.Info[Biomes.At(p.X, p.Z)] or Biomes.Info.UltraShallow).Clear or 0
	if amount > 0 then
		local hit = workspace:Raycast(p, Vector3.new(0, -FC.Reach, 0), floorRP)
		if hit then want = amount * (1 - smooth((p.Y - hit.Position.Y - FC.Near) / (FC.Reach - FC.Near))) end
	end
	clear += (want - clear) * (1 - math.exp(-dt / FC.Ease))
	if clear < 0.001 then return u end
	-- min/max: only ever clearer than the depth stop (in the shallows the stops are already clearer)
	return {
		density = lerp(u.density, math.min(u.density, FC.density), clear), haze = lerp(u.haze, math.min(u.haze, FC.haze), clear),
		amb = lerp(u.amb, math.max(u.amb, FC.amb), clear), exposure = lerp(u.exposure, math.max(u.exposure, FC.exposure), clear),
		contrast = lerp(u.contrast, math.min(u.contrast, FC.contrast), clear),
		color = u.color, sun = u.sun, sat = u.sat, tint = u.tint,
	}
end

-- underwater camera (Cfg.Camera, 2026-11-21): narrower view, a slow roll with the current, a wet lens on surfacing
local CAMC = Cfg.Camera
local BASE_FOV = camera.FieldOfView
local wetLens = Instance.new("BlurEffect")
wetLens.Name = "WetLens"
wetLens.Size = 0
wetLens.Parent = Lighting
local underFor, wet, camOwned = 0, 0, false
local player = Players.LocalPlayer
-- the body, not just the camera: the fishing camera dives from a pier or a boat, and that must not zoom, roll or blur
local function bodyUnder(): boolean
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	return root ~= nil and root.Position.Y < Ocean.SurfaceAt(root.Position)
end

local dLook = 0   -- the depth the underwater LOOK follows (eased; see below)
local sub = 0   -- 0 = nad vodou, 1 = úplně pod vodou (vyhlazeno)
local cave = 0  -- 0 = open air / sea, 1 = inside a dry cave below the sea (DryZones)
local CAVE: any = Cfg.Cave   -- the cave air in use: Cfg.FrostCave in the Frostholm cavern, Cfg.Cave in the other dry rooms
local farColor = Color3.new()
RunService.RenderStepped:Connect(function(dt: number)
	local dawn = Dawn.weight
	local gloom: number = (weather:GetAttribute("Gloom") or 0) * (1-dawn)
	local cover: number = weather:GetAttribute("CloudCover") or 0.5
	local sky = SkyState.Compute(Lighting.ClockTime, gloom, cover, weather:GetAttribute("Fog") or 0)
	-- 2026-11-21 sun / sky / clouds: the light's colour and the cool shade come from SkyPalette (above water only);
	-- SunCover (SkyClouds) = a cloud in front of the sun or moon right now
	local mood = Palette.At(Lighting.ClockTime, gloom)
	local sunCover = (Lighting:GetAttribute("SunCover") :: number?) or 0
	local sh = mood.shade
	local indoor = Color3.new(math.min(sky.indoor.R, sh.R), math.min(sky.indoor.G, sh.G), math.min(sky.indoor.B, sh.B))   -- never brighter than the shade

	-- kde je kamera vůči hladině a je tam vůbec voda?
	local pos = camera.CFrame.Position
	local surf = Ocean.SurfaceAt(pos)
	local d = surf - pos.Y
	-- The look (stops, sky window Offset, lid colour) follows the body's depth, not the camera's: an orbiting camera
	-- swings 5-8 studs up and down, and with Offset going 0.1 -> 1 over SkyVisibleDepth (25) the whole picture brightened
	-- and darkened with a small camera turn (user, 2026-11-21: Offset 0.42 <-> 0.81 measured). Geometry (the window's
	-- size, the lid and wall positions) still uses the camera. Camera-only dives (fishing from a pier) use the camera.
	local lookWant = d
	local body = player.Character
	local bodyRoot = body and body:FindFirstChild("HumanoidRootPart") :: BasePart?
	if bodyRoot and d > 0 then
		local rd = Ocean.SurfaceAt(bodyRoot.Position) - bodyRoot.Position.Y
		if rd > 0 then lookWant = rd end
	end
	-- the void outside the map has no bed and lets no light in: its water looks this much deeper than it is
	if lookWant > 0 then lookWant += 70 * smooth((VoidZone.Depth(pos.X, pos.Z) - 60) / 120) end
	dLook += (lookWant - dLook) * (1 - math.exp(-dt * 2.5))
	local dl = dLook
	local gate = smooth(OceanMaps.SeaDepth(pos.X, pos.Z) / Cfg.MinWaterColumn)
	local target = smooth((d + 0.2) / Cfg.SurfaceBlend) * gate
	sub += (target - sub) * (1 - math.exp(-dt * FADE_RATE))
	if math.abs(target - sub) < 0.002 then sub = target end
	-- wet lens: armed after WetArm s fully under (boat chop at the surface never fires it), fires as the camera comes up
	if sub > 0.95 and bodyUnder() then
		underFor += dt
	elseif sub < 0.5 then
		if underFor > CAMC.WetArm then wet = 1 end
		underFor = 0
	end
	if wet > 0 then
		wet = math.max(wet - dt / CAMC.WetTime, 0)
		wetLens.Size = CAMC.WetBlur * wet * wet
	end

	-- základ: nebe a osvětlení (nad vodou)
	local lum = Cfg.NightLuminance + (1 - Cfg.NightLuminance) * sky.daylight   -- jas vody: noc / pochmurno ztmaví vše
	if sub <= 0 then
		Lighting.Brightness = sky.bright
		Lighting.Ambient, Lighting.OutdoorAmbient = indoor, mood.shade
		Lighting.ExposureCompensation = sky.exp
		Lighting.EnvironmentDiffuseScale = 1
		atm.Density, atm.Offset, atm.Haze, atm.Glare = sky.dens, sky.off, sky.haze, sky.glare * (1 - sunCover)
		atm.Color, atm.Decay = sky.col, sky.dec
		cc.Saturation, cc.Contrast, cc.TintColor = 0, 0, Color3.new(1, 1, 1)
		clear = 0
		if farTinted then
			farTinted = false
			for _, p in ipairs(farParts) do p.Color, p.Material = farBase[p], farMat[p] end
		end
	else
		local u = clearer(mixStops(math.max(dl, 0)), pos, dt)
		local fog = retint(scaleColor(u.color, lum), dl, dt)
		local deep = smooth((dl - Cfg.AbyssFrom) / 100)
		local breath = 1 + Cfg.AbyssBreath * math.sin(os.clock() * 0.65) * deep
		Lighting.Brightness = lerp(sky.bright, sky.bright * u.sun, sub)
		local ambU = sky.amb:Lerp(fog, 0.2)
		Lighting.Ambient = indoor:Lerp(scaleColor(ambU, u.amb), sub)   -- ambU stays on sky.amb: the stops are unchanged
		Lighting.OutdoorAmbient = mood.shade:Lerp(scaleColor(sky.out:Lerp(fog, 0.35), u.amb), sub)   -- same: sky.out
		local nightLift = Cfg.NightExposureLift * (1 - sky.daylight) * (1 - smooth(dl / Cfg.NightLiftDepth))
		Lighting.ExposureCompensation = sky.exp + (u.exposure + nightLift) * sub
		Lighting.EnvironmentDiffuseScale = 1 - 0.6 * sub
		atm.Density = lerp(sky.dens, u.density, sub)
		-- Offset 1 = atmosféra překryje i oblohu (ve dne zmizí skybox na obzoru); v noci by ale atmosféra nesvítila vůbec (tma)
		-- near the surface a low Offset lets the sky (and sun) show through Snell's window; deeper it closes over again
		local offTarget = lerp(Cfg.SurfaceOffset, 1, smooth(dl / Cfg.SkyVisibleDepth))
		atm.Offset = lerp(sky.off, offTarget, sub * math.clamp(sky.daylight * 3, 0, 1))
		atm.Haze = lerp(sky.haze, u.haze * breath, sub)
		atm.Glare = sky.glare * (1 - sub) * (1 - sunCover)
		atm.Color = sky.col:Lerp(fog, sub)
		atm.Decay = sky.dec:Lerp(fog, sub)
		if #farParts == 0 then gatherFarParts() end
		farColor = scaleColor(fog, Cfg.FarSurfaceBrightness)
		for _, p in ipairs(farParts) do p.Color = farBase[p]:Lerp(farColor, sub) end
		farTinted = true
		cc.Saturation = u.sat * sub
		cc.Contrast = u.contrast * sub
		cc.TintColor = Color3.new(1, 1, 1):Lerp(scaleColor(u.tint, 1), sub)
		-- Let the fishing lamp illuminate the bait and the fighting fish at depth.
		-- Follow camera depth so the view eases back to normal on ascent.
		if player:GetAttribute("FishMode") == "Deep" and player:GetAttribute("FishState") then
			local lift = smooth((dl - 100) / 300) * sub
			Lighting.ExposureCompensation = lerp(Lighting.ExposureCompensation, math.max(Lighting.ExposureCompensation, -0.5), lift)
			cc.Contrast = lerp(cc.Contrast, math.min(cc.Contrast, 0.06), lift)
			cc.TintColor = cc.TintColor:Lerp(Color3.fromRGB(185, 210, 255), lift * 0.6)
		end
	end

	-- a cloud over the sun (or moon) dims the direct light; the sunlight's colour fades under water (stops unchanged)
	Lighting.Brightness *= 1 - 0.5 * sunCover * (1 - sub)
	Lighting.ColorShift_Top = mood.sun:Lerp(Color3.new(), math.max(sub, 0.7 * sunCover))

	-- dry cave below the sea (DryZones): the sky's light is shut out, the cave's own air takes over
	local caveT = (pos.Y < Ocean.WATER_LEVEL and DryZones.Contains(pos)) and 1 or 0
	if caveT == 1 then CAVE = DryZones.InCavern(pos) and Cfg.FrostCave or (Interiors.RoomAt(pos) and Cfg.Room) or Cfg.Cave end   -- kept while easing out
	cave += (caveT - cave) * (1 - math.exp(-dt * CAVE.Rate))
	if math.abs(caveT - cave) < 0.002 then cave = caveT end
	if cave > 0 then
		Lighting.Brightness = lerp(Lighting.Brightness, CAVE.Brightness, cave)
		Lighting.Ambient = Lighting.Ambient:Lerp(CAVE.Ambient, cave)
		Lighting.OutdoorAmbient = Lighting.OutdoorAmbient:Lerp(CAVE.Outdoor, cave)
		Lighting.ExposureCompensation = lerp(Lighting.ExposureCompensation, CAVE.Exposure, cave)
		atm.Density, atm.Haze = lerp(atm.Density, CAVE.Density, cave), lerp(atm.Haze, CAVE.Haze, cave)
		atm.Offset = lerp(atm.Offset, 1, cave)
		atm.Glare = lerp(atm.Glare, 0, cave)
		Lighting.ColorShift_Top = Lighting.ColorShift_Top:Lerp(Color3.new(), cave)
		atm.Color, atm.Decay = atm.Color:Lerp(CAVE.Fog, cave), atm.Decay:Lerp(CAVE.Fog, cave)
	end

	-- horizon haze (2026-12-28, the user: "add an ambient fog so you dont see like forever into the distance"): clear
	-- weather has Fog 0, so the sea's bands, the end of the seabed and the last streamed islands showed razor sharp.
	-- Never thinner than Horizon; the more fog the weather brings, the more its own look takes over.
	local hk = (1 - sub) * (1 - cave)
	if hk > 0 then
		local hz = VoidZone.Horizon
		atm.Density = lerp(atm.Density, math.max(atm.Density, hz.Density), hk)
		atm.Offset = lerp(atm.Offset, lerp(hz.Offset, atm.Offset, math.clamp((weather:GetAttribute("Fog") :: number?) or 0, 0, 1)), hk)
	end

	-- an island's own air (IslandMoods; 2026-11-21 Sporehold's dark wet swamp): eased in over a few seconds as you
	-- come near, above water and outside dry caves only, so the underwater look and the bridge below stay as they are
	local isleW, isleM = IslandMoods.At(pos)
	if isleM then isleNow = isleM end
	isleE += (isleW - isleE) * (1 - math.exp(-dt * 0.8))
	if math.abs(isleW - isleE) < 0.002 then isleE = isleW end
	local mw = isleE * (1 - sub) * (1 - cave)
	if mw > 0.001 and isleNow then
		local air = IslandMoods.Air(isleNow, sky.daylight)
		Lighting.Brightness = lerp(Lighting.Brightness, air.Brightness, mw)
		Lighting.Ambient = Lighting.Ambient:Lerp(air.Ambient, mw)
		Lighting.OutdoorAmbient = Lighting.OutdoorAmbient:Lerp(air.Outdoor, mw)
		Lighting.ExposureCompensation = lerp(Lighting.ExposureCompensation, air.Exposure, mw)
		atm.Density, atm.Haze, atm.Offset = lerp(atm.Density, air.Density, mw), lerp(atm.Haze, air.Haze, mw), lerp(atm.Offset, air.Offset, mw)
		atm.Glare = lerp(atm.Glare, 0, mw)
		atm.Color, atm.Decay = atm.Color:Lerp(air.Fog, mw), atm.Decay:Lerp(air.Decay, mw)
		Lighting.ColorShift_Top = Lighting.ColorShift_Top:Lerp(air.Sun, mw)
	end
	-- the heavy fog round the map (VoidZone): the air thickens to smoke grey as the player's body nears and crosses the
	-- edge (the body, not the camera: it is the body that is taken across)
	local at = bodyRoot and bodyRoot.Position or pos
	local storm = math.max(VoidZone.FogK(VoidZone.Depth(at.X, at.Z)), VoidZone.MistK(weather:GetAttribute("Fog") :: number?)) * hk
	if storm > 0 then
		local sw, fogCol = VoidZone.Thick, VoidZone.FogColor(sky.daylight)
		atm.Density, atm.Haze, atm.Offset = lerp(atm.Density, sw.Density, storm), lerp(atm.Haze, sw.Haze, storm), lerp(atm.Offset, sw.Offset, storm)
		atm.Glare = lerp(atm.Glare, 0, storm)
		atm.Color, atm.Decay = atm.Color:Lerp(fogCol, storm), atm.Decay:Lerp(fogCol, storm)
		Lighting.Brightness *= 1 - (1 - sw.Light) * storm
	end
	moteHolder.CFrame = CFrame.new(pos)
	motes.Rate = (isleNow and isleNow.Motes * mw or 0) + (CAVE.Motes or 0) * cave
	if CAVE.Motes and cave > mw then
		motes.Color = ColorSequence.new(CAVE.MoteColor)
	elseif isleNow then
		motes.Color = ColorSequence.new(isleNow.MoteColor)
	end

	-- the air's extra contrast only in daylight above water: grade stacks on UnderwaterColor and the cave otherwise
	grade.Saturation, grade.Brightness = sky.gradeSat, sky.gradeBright
	grade.Contrast = sky.gradeContrast + sky.airContrast * (1 - sub) * (1 - cave) * sky.daylight
	grade.TintColor = sky.gradeTint
	if mw > 0.001 and isleNow then
		grade.TintColor = grade.TintColor:Lerp(isleNow.Tint, mw)
		grade.Saturation = lerp(grade.Saturation, isleNow.Saturation, mw)
		grade.Contrast = lerp(grade.Contrast, isleNow.Contrast, mw)
	end
	Dawn.light(atm,grade)
	if sunRays then
		sunRays.Intensity = sky.sunRays * (1 - sub) * (1 - cave) * (1 - sunCover) * (1 - mw) * (1 - storm) * (1-dawn)
			* (if player:GetAttribute("Set_SunShafts") == false then 0 else 1)   -- GameSettings "Sun shafts"
		sunRays.Spread = sky.sunSpread
	end

	-- pod vodou se nesmí v dálce ukázat jasná obloha: schovat slunce/měsíc, hvězdy a mraky (jen lokálně u tohoto hráče)
	-- only once the window in the lid is fully opaque (WindowFadeDepth): until then the sun and clouds dim with the
	-- window. Hiding them at SkyVisibleDepth made them pop out while still clearly visible.
	-- 2026-11-21: as soon as the camera is under: the sea's underside now covers the sky, and clouds (see-through, drawn
	-- after the sea) showed through it as dark blobs
	local hide = sub > Cfg.HideSkyBelow or cave > 0.5
	if hide ~= skyHidden then
		skyHidden = hide
		if skyObj then
			skyObj.CelestialBodiesShown = not hide
			skyObj.StarCount = hide and 0 or starCount
		end
		Lighting:SetAttribute("SkyHidden", hide)   -- SkyClouds hides the low-poly clouds with the sky (no Roblox clouds any more)
	end

	-- hladina zespodu a částečky
	holder.CFrame = CFrame.new(pos)
	local under = sub > PARTICLE_ON
	if pe.Enabled ~= under then pe.Enabled = under end
	if sub > 0.01 then
		-- snap = ripple tile, so the texture never jumps when the lid moves (still within 44 studs, see WALL_HALF)
		local T = RIP.Tile
		-- above the wave crests (2026-11-21): the sea's own wavy underside (Ocean3DClient, out to 480 studs) is then
		-- in front of it and this flat lid only closes the view further out. At surf + 0.15 it hid the waves from below.
		local lidCF = CFrame.new(math.floor(pos.X / T) * T, Ocean.WATER_LEVEL + Ocean.BASE_SUM * Ocean.MAX_SCALE + 0.3, math.floor(pos.Z / T) * T)
		local H = math.ceil(1024 / T) * T
		local hw = math.clamp(math.ceil((math.max(d, 0) * Cfg.SnellTan + Cfg.WindowMargin) / T) * T, T, H - (RINGS + 1) * T)
		local hr = hw + RINGS * T
		surfParts[1].CFrame, surfParts[1].Size = lidCF, Vector3.new(2 * hw, LID_T, 2 * hw)
		-- square annulus between half-sizes a and b as 4 parts
		local function annulus(i: number, a: number, b: number)
			local mid, band = (a + b) / 2, b - a
			surfParts[i].CFrame, surfParts[i].Size = lidCF * CFrame.new(0, 0, mid), Vector3.new(2 * b, LID_T, band)
			surfParts[i + 1].CFrame, surfParts[i + 1].Size = lidCF * CFrame.new(0, 0, -mid), Vector3.new(2 * b, LID_T, band)
			surfParts[i + 2].CFrame, surfParts[i + 2].Size = lidCF * CFrame.new(mid, 0, 0), Vector3.new(band, LID_T, 2 * a)
			surfParts[i + 3].CFrame, surfParts[i + 3].Size = lidCF * CFrame.new(-mid, 0, 0), Vector3.new(band, LID_T, 2 * a)
		end
		for r = 1, RINGS do annulus(4 * r - 2, hw + (r - 1) * T, hw + r * T) end
		annulus(4 * RINGS + 2, hr, H)
		-- With depth the lid turns into the ceiling of the far box (same colour as its seabed and walls). Fading it out
		-- instead showed the sky above it: brighter than the far fog, so the walls ended in a hard line.
		local fade = math.clamp(dl / Cfg.LidFadeDepth, 0, 1)
		lid.Color = scaleColor(Cfg.LidColor, lum * Cfg.LidGlow * (0.6 + 0.4 * sky.daylight)):Lerp(farColor, fade)
		-- The glowing lid stayed bright to the horizon while the fogged walls and far seabed under it rendered darker blue:
		-- a hard strip near the surface. They now glow too, a little brighter than the lid (fog dims them more at that
		-- distance; WallGlow measured in Studio), and fade to the far-fog colour with depth like the lid.
		local g = Cfg.WallGlowNight + (Cfg.WallGlow - Cfg.WallGlowNight) * sky.daylight
		local lc = lid.Color
		local wallColor = Color3.new(math.min(lc.R * g, 1), math.min(lc.G * g, 1), math.min(lc.B * g, 1)):Lerp(farColor, fade)
		for k, w in ipairs(walls) do
			w.CFrame = lidCF * CFrame.Angles(0, k * math.pi / 2, 0) * CFrame.new(0, 0.1 - 1024, -WALL_HALF)
			w.Color = wallColor
			w.Transparency = 1 - sub
		end
		for _, p in ipairs(farParts) do
			if p.Name == "OceanFloorFar" then
				-- the plate under the camera is the water further down: darker than the fog here, never glowing.
				-- With the walls' glow it was a bright blue floor seen from the shallows over a drop-off, with
				-- everything above it in silhouette (user report, 2026-11-16)
				local below = mixStops(math.max(dl, 0) + Cfg.FloorDepthAhead).color
				p.Color = farBase[p]:Lerp(scaleColor(below, lum * Cfg.FloorBrightness), sub)
				p.Material = sub > 0.5 and Enum.Material.Neon or farMat[p]
			end
		end
		-- A little see-through near the top, closing with depth, but NEVER fully opaque (2026-11-21, user: the surface
		-- from below "glitches as the player dives deeper or rises", then: "a little see-through"). A see-through part is
		-- drawn after the sea (the sea's sort pin), over its wavy underside; the old fade reached 0 at WindowFadeDepth
		-- (45), the lid dropped into the depth-tested pass and the waves popped in front of it: a jump at one depth on
		-- every dive and climb. Ending at WindowMinTransparency keeps it in one pass at every depth, so the fade is smooth.
		-- Less see-through at night (Neon with transparency goes near-additive and showed the night sky).
		local surfT = Cfg.WindowTransparency * (0.35 + 0.65 * sky.daylight)
		local winT = lerp(surfT, Cfg.WindowMinTransparency, smooth(dl / Cfg.WindowFadeDepth))
		local t = os.clock()
		local rippleA = RIP.Alpha * sky.daylight * (1 - smooth(dl / RIP.FadeDepth)) * sub
		local offU = (t * RIP.Speed.X + math.sin(t * 0.5) * 2) % T
		local offV = (t * RIP.Speed.Y + math.cos(t * 0.4) * 2) % T
		local rc = scaleColor(Color3.fromRGB(220, 255, 255), lum * RIP.Glow)
		for k, s in ipairs(surfParts) do
			s.Color = lid.Color
			-- one transparency for every part: stepped rings drew a straight line at each ring edge (2026-11-19)
			-- one switch, halfway through the crossing (the lens is then right at the surface); fading it in instead would
			-- run through the see-through state that paints over the waves
			s.Transparency = sub > 0.5 and winT or 1
			local r = ripples[k]
			r.Transparency, r.Color3, r.OffsetStudsU, r.OffsetStudsV = 1 - rippleA, rc, offU, offV
		end
		pe.Color = ColorSequence.new(scaleColor(Color3.fromRGB(220, 240, 240), lum))
		-- fixed world depths (every Gap studs): sheets that rode with the camera dimmed a flat ledge by a whole sheet in
		-- one frame as you dived past it. Each fades in over its first First studs below the camera instead.
		local top = math.floor(pos.Y / DF.Gap) * DF.Gap
		for i, f in ipairs(fogLayers) do
			local y = top - (i - 1) * DF.Gap
			local k = math.clamp((pos.Y - y) / DF.First, 0, 1)
			f.CFrame = CFrame.new(lidCF.X, y, lidCF.Z)
			f.Color = scaleColor(mixStops(math.max(surf - y, 0)).color, lum)
			f.Transparency = 1 - DF.Alpha * k * k * (3 - 2 * k) * sub
		end
	elseif surfParts[1].Transparency ~= 1 then
		for _, s in ipairs(surfParts) do s.Transparency = 1 end
		for _, r in ipairs(ripples) do r.Transparency = 1 end
		for _, w in ipairs(walls) do w.Transparency = 1 end
		for _, f in ipairs(fogLayers) do f.Transparency = 1 end
	end
end)

-- After Fishing (Camera+5, it blends its own view in and restores it before Input). Stateless: FOV = base x (1 - Zoom x
-- sub), never a delta, because BoatClient eases the FOV and SharkCinematic sets it. Roll only: the default camera
-- rebuilds its view from the look vector each frame, so roll never accumulates (pitch/yaw/position would).
RunService:BindToRenderStep("UnderwaterCam", Enum.RenderPriority.Camera.Value + 6, function()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local free = camera.CameraType == Enum.CameraType.Custom and not (hum and hum.SeatPart)
	if free and sub > 0.001 and bodyUnder() then
		camera.FieldOfView = BASE_FOV * (1 - CAMC.Zoom * sub)
		local t = os.clock() * CAMC.RollSpeed
		local roll = math.rad(CAMC.Roll) * sub * (0.7 * math.sin(t) + 0.3 * math.sin(t * 0.43 + 1.3))
		camera.CFrame *= CFrame.Angles(0, 0, roll)
		camOwned = true
	elseif camOwned and camera.CameraType == Enum.CameraType.Custom then
		-- latched until the camera is Custom again (a cutscene or grab may end it); seated too: BoatClient eases on from here
		camOwned = false
		camera.FieldOfView = BASE_FOV
	end
end)

-- The camera never rests inside the wave band (2026-11-21, user: the surface "glitches, flickers, clips" as you dive
-- or come up). With the lens a few tenths of a stud from the moving surface, the near plane cut through the waves:
-- half the screen above, half below, flipping as each wave passed. The lens is held BAND clear of the surface on the
-- side it is on. That side is latched and only changes once the camera's own position is FLIP past the surface, so a
-- passing wave or a bobbing swimmer never toggles it, and a camera that does cross skips the band in one eased move.
-- The shift is taken off again before the camera scripts run (Camera - 2), so it never accumulates (same pattern as
-- FishingClient's overlay).
local BAND, FLIP = 0.7, 1.1
local wlPush, wlApplied, wlSide = 0, Vector3.zero, 0   -- wlSide: 1 above the water, -1 under, 0 not decided
RunService:BindToRenderStep("WaterlineRestore", Enum.RenderPriority.Camera.Value - 2, function()
	if wlApplied ~= Vector3.zero then
		camera.CFrame -= wlApplied
		wlApplied = Vector3.zero
	end
end)
RunService:BindToRenderStep("WaterlineCam", Enum.RenderPriority.Camera.Value + 7, function(dt: number)
	local want = 0
	local s = -math.huge
	if camera.CameraType == Enum.CameraType.Custom and player.Character then
		s = Ocean.SurfaceAt(camera.CFrame.Position)
	end
	if s > -1e4 then
		local gap = camera.CFrame.Position.Y - s   -- + = above the water
		if wlSide == 0 or math.abs(gap) > FLIP then wlSide = gap >= 0 and 1 or -1 end
		if wlSide > 0 and gap < BAND then
			want = BAND - gap
		elseif wlSide < 0 and gap > -BAND then
			want = -BAND - gap
		end
	else
		wlSide = 0   -- no sea here (dry cave, cutscene camera): free
	end
	wlPush += (want - wlPush) * (1 - math.exp(-dt * 16))
	if math.abs(wlPush) > 1e-3 then
		wlApplied = Vector3.new(0, wlPush, 0)
		camera.CFrame += wlApplied
	end
end)
