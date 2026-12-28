--!strict
-- AnimeSky: the anime sky's art layers on top of the existing sky. v3 (2026-12-12, user brief "delete the spiral, keep
-- only the clouds: individual procedural clouds"): standalone clouds spread over the whole sky, every one FLAT POLYGON
-- GEOMETRY made at run time: no cloud images, no textures, no sphere clouds, no imported meshes.
-- The existing sky stays as it was and feeds this script: DayNightCycle (the clock), SkyPalette (colours per hour; the
-- four presets MORNING / NOON / SUNSET / NIGHT), SkyDome (the sky's colour and the sun / moon glow), SkyClouds +
-- CloudField (the STORM clouds only: its fair-weather sphere heaps are off, the brief bans sphere clouds),
-- AtmosphereClient (light, fog, post effects). This script adds:
--   the CLOUDS     FlatClouds' formations (seven kinds, every cloud from its own seed), each its own Model in
--                  workspace.DynamicClouds with one MeshPart per layer and tone: Base_*, Main_*, Secondary_*, Highlight_*
--   light          streaks out of the sun (Beams), sun glow discs, floating glints (particles)
-- HOW THE CLOUDS ARE MADE. FlatClouds.Build() returns triangle meshes; each is built as an EditableMesh (as SkyDome
-- does), frozen to plain content and made a MeshPart (sheetPart below; a published game needs the experience setting
-- "Allow Mesh / Image APIs", which the sea and SkyDome need already). Neon: self-lit, a lit material only shows the
-- dark back of a sheet that stands between you and the sun. The sheets have no thickness (the brief asks for 0.01 to
-- 0.05 studs: at 800+ studs that cannot be seen, and a second side would double the triangles).
-- WHERE THEY ARE. Every cloud is centred on the camera (sky at "infinity": the same from any spot, never reached,
-- never walked through), on shells 797..945 studs out, inside SkyDome. "Far" and "near" are the order of the
-- shells, the size and the speed: enormous slow banks on the horizon at the back, smaller faster clouds in front.
-- A far flat mesh is culled unless its bounding box reaches the camera (Studio test 12-11: quads at 900 studs were
-- not drawn, the same quads with one speck behind the camera were), so each mesh carries one tiny triangle on the
-- far side. Nothing camera-relative ever sits below the horizon: within 960 studs the sea is see-through and anything
-- under it would show through (memory sea-transparency-shine); FlatClouds asserts that for every cloud, and rays and
-- glow fade out before they reach the horizon.
-- MOTION. A band of clouds turns slowly round the sky as one (its clouds never meet), each band at its own speed and
-- about its own slightly leaning axis, so the bands drift in slightly different directions and a cloud rises and
-- sinks a little on its way; every cloud also wanders a degree or so on its own slow rhythm. All of it is a smooth
-- function of server time: nothing ever jumps, and every client sees the same sky. A whole cloud moves as one: all
-- its sheets get the same CFrame in one BulkMoveTo per frame.
-- The far banks only sway: they keep the places where the sun and the moon rise and set clear (the GATES).
-- WEATHER. Sunny shows a bit over half of the clouds, Windy more, Cloudy all (each cloud has the cloud cover it
-- needs). Grey weather (gloom 0.5 .. 0.82) fades them all out and the storm clouds take over (SkyClouds).
-- COLOUR. Five tones per cloud from the palette of the hour: warm white in the morning, bright white with blue
-- shadows at noon, orange / pink / gold at sunset (clouds near the low sun take its glow), dark blue shapes at night
-- with a little moonlight on the ones near the moon. Each cloud has its own slight tint; the far banks take some of
-- the horizon's colour.
-- A cloud in front of the sun or moon dims the rays and the glow and reports itself (Lighting attribute FlatCover,
-- which SkyClouds folds into SunCover: the light on the world dims as it always did under a passing cloud).
-- Hidden under water and in dry caves with the rest of the sky (Lighting attribute SkyHidden).
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local RS = game:GetService("ReplicatedStorage")
local AssetService = game:GetService("AssetService")
local Palette = require(RS:WaitForChild("SkyPalette"))
local Clouds = require(RS:WaitForChild("FlatClouds"))
local weather = RS:WaitForChild("Weather")
local cam = workspace.CurrentCamera :: Camera

local HAZE = {0.12, 0.3, 0.05, 0}    -- per band (far, high, middle, near): how far its colours go toward the sky behind it
local RAYS = 16                     -- 13 short starburst rays and 3 long thin streaks
local RAY_DIST = 440                -- rays and glow discs sit nearer than the shells: small parts and Beams past ~600 studs
local DISC_DIST = 460               -- were culled in Studio (test 12-11: drawn at 400/500, gone at 650/800/870/950)
local SQUARE = "rbxassetid://101017797370234"   -- the uploaded white square (Campfires): tiny glints, no icon sprites
local COLOR_HZ = 10                 -- colours and see-through update rate
local WHITE_MAX = 243 / 255         -- brightest cloud colour as seen (see the tones below)
local NIGHT_DIM = 0.55              -- how far the night's cloud colours sink toward the night sky
local GOLD = Color3.fromRGB(255, 226, 150)   -- the highlights' colour under a low sun (the palette's glow is orange)
local COVER_EASE = 3                -- per second: how fast the rays and glow follow a cloud crossing the light

local folder = Instance.new("Folder")
folder.Name = "DynamicClouds"
folder.Parent = workspace

local function smooth(a: number, b: number, x: number): number
	local t = math.clamp((x - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
end

-- ================================================================ the clouds
type Sheet = {part: MeshPart, tone: number, key: number}
type Live = {def: Clouds.Cloud, sheets: {Sheet}, t: number}
local live: {Live} = {}
local function sheetPart(m: Clouds.Mesh): MeshPart
	local em = AssetService:CreateEditableMesh()
	if not em then error("the editable-mesh memory budget is full") end   -- nil then, not an error (Roblox docs)
	local ids = table.create(#m.verts)
	local sum = Vector3.zero
	for i, v in m.verts do
		ids[i] = em:AddVertex(v)
		sum += v
	end
	for i = 1, #m.tris, 3 do
		em:AddTriangle(ids[m.tris[i]], ids[m.tris[i + 1]], ids[m.tris[i + 2]])
	end
	-- the speck on the far side that keeps the bounding box round the camera (see the header)
	local far = -sum.Unit * Clouds.R
	em:AddTriangle(em:AddVertex(far), em:AddVertex(far + Vector3.new(0.02, 0, 0)), em:AddVertex(far + Vector3.new(0, 0.02, 0)))
	-- A finished sheet never changes shape: hand it over as plain content and destroy the editable copy at once, so
	-- only one sheet at a time counts against the clients' strict editable-mesh memory budget, which the sea, the
	-- dome and the fish mutations share (same call as MutationMesh.Freeze). If freezing fails the sheet stays editable.
	local content = Content.fromObject(em)
	local ok, res, frozen = pcall(function() return AssetService:CreateDataModelContentAsync(content) end)
	if ok and res == Enum.CreateContentResult.Success then
		content = frozen
		em:Destroy()
	end
	-- Precise: Automatic drew a spiky decimated LOD on far sky meshes (v1)
	local part = AssetService:CreateMeshPartAsync(content,
		{CollisionFidelity = Enum.CollisionFidelity.Box, RenderFidelity = Enum.RenderFidelity.Precise})
	part.Name = Clouds.LAYER_NAMES[m.layer] .. "_" .. Clouds.TONE_NAMES[m.tone]
	part.Anchored, part.CanCollide, part.CanQuery, part.CanTouch, part.CastShadow = true, false, false, false, false
	part.Material = Enum.Material.Neon
	part.DoubleSided = true
	part.Transparency = 1
	return part
end
task.spawn(function()
	local ok, err = pcall(function()
		-- the gates: where the sun and the moon rise and set. The sun's path is a tilted circle, so its direction's Z
		-- never changes and gives the azimuth at which it crosses the horizon; the moon stands opposite the sun.
		local z = Lighting:GetSunDirection().Z
		local rise = math.deg(math.atan2(math.sqrt(math.max(1 - z * z, 0)), z))
		local built = Clouds.Build({rise, -rise, 180 - rise, rise - 180})
		local n = 0
		for _, d in built.clouds do
			local model = Instance.new("Model")
			model.Name = string.format("Cloud%02d_%s", d.id, d.kind)
			local sheets: {Sheet} = {}
			for _, m in d.meshes do
				local part = sheetPart(m)
				part.Parent = model
				table.insert(sheets, {part = part, tone = m.tone, key = -1})
				n += 1
				if n % 10 == 0 then task.wait() end   -- a few meshes a frame: no hitch at start
			end
			model.Parent = folder
			table.insert(live, {def = d, sheets = sheets, t = 1})   -- a cloud joins the sky whole
		end
	end)
	-- no fallback shapes: SkyDome needs EditableMesh too, so a client without it has no sky art either way
	if not ok then warn("AnimeSky: the flat cloud meshes could not be made (" .. tostring(err) .. "); some clouds are missing") end
end)

-- each band's leaning axis (FlatClouds.BANDS): the tilt that carries world up toward the band's compass direction
local TILT: {CFrame} = {}
for i, band in Clouds.BANDS do
	local a = math.rad(band.tiltAz)
	TILT[i] = CFrame.fromAxisAngle(Vector3.new(math.cos(a), 0, -math.sin(a)), math.rad(band.tilt))
end

local rnd = Random.new(20261211)   -- the rays' fixed layout: the same on every client

-- golden rays out of the light: Beams between two far attachments (Roblox has no volumetric light; SunRaysEffect only
-- streaks the screen round the sun's own disc, so the long streaks are drawn)
local anchor = Instance.new("Part")
anchor.Name = "SkyAnchor"
anchor.Anchored, anchor.CanCollide, anchor.CanQuery, anchor.CanTouch, anchor.CastShadow = true, false, false, false, false
anchor.Transparency = 1
anchor.Size = Vector3.one
anchor.Parent = folder   -- follows the camera, so the attachments' Positions are camera-relative
type Ray = {beam: Beam, a0: Attachment, a1: Attachment, phi: number, len: number, ph: number, a: number}
local rays: {Ray} = {}
for i = 1, RAYS do
	local a0, a1 = Instance.new("Attachment"), Instance.new("Attachment")
	a0.Parent, a1.Parent = anchor, anchor
	local b = Instance.new("Beam")
	b.Attachment0, b.Attachment1 = a0, a1
	b.FaceCamera = true
	b.Segments = 1
	b.LightEmission, b.LightInfluence = 0.45, 0   -- half additive: fully additive turned the gold white over the blue
	-- measured on the reference: a starburst of short soft rays (tips 12 to 17 degrees out) and a few long thin
	-- streaks (30 to 45 degrees), unevenly spaced
	local long = i % 5 == 2
	b.Width0 = RAY_DIST * math.tan(math.rad(long and 0.5 or rnd:NextNumber(0.9, 1.9)))
	b.Width1 = RAY_DIST * math.tan(math.rad(0.1))
	b.Transparency = NumberSequence.new(1)
	b.Parent = anchor
	rays[i] = {beam = b, a0 = a0, a1 = a1, phi = (i - 1) / RAYS * math.pi * 2 + rnd:NextNumber(-0.2, 0.2),
		len = math.rad(long and rnd:NextNumber(32, 46) or rnd:NextNumber(11, 19)), ph = rnd:NextNumber(0, math.pi * 2), a = -1}
end

-- the sun's soft glow: three flat Neon discs (stepped, like the moon's halo); the sun texture is the core
type Disc = {part: Part, r: number, t0: number, k: number}
local discs: {Disc} = {}
for _, d in {{r = 3.6, t0 = 0.6, k = 0.3}, {r = 6.4, t0 = 0.82, k = 0.7}, {r = 9.5, t0 = 0.91, k = 1}} do
	local p = Instance.new("Part")
	p.Name = "SunGlow"
	p.Shape = Enum.PartType.Cylinder
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
	p.Material = Enum.Material.Neon
	p.Transparency = 1
	local r = DISC_DIST * math.tan(math.rad(d.r))
	p.Size = Vector3.new(1, r * 2, r * 2)
	p.Parent = folder
	table.insert(discs, {part = p, r = r, t0 = d.t0, k = d.k})
end

-- floating glints round the camera (world space, so they stay put as you move)
local sparkBox = Instance.new("Part")
sparkBox.Name = "Glints"
sparkBox.Anchored, sparkBox.CanCollide, sparkBox.CanQuery, sparkBox.CanTouch, sparkBox.CastShadow = true, false, false, false, false
sparkBox.Transparency = 1
sparkBox.Size = Vector3.new(300, 100, 300)   -- 50..150 studs over the camera: glints nearer read as big squares (Play 12-11)
sparkBox.Parent = folder
local glints = Instance.new("ParticleEmitter")
glints.Texture = SQUARE
glints.Shape = Enum.ParticleEmitterShape.Box
glints.ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume
glints.Rate = 0
glints.Lifetime = NumberRange.new(4, 8)
glints.Speed = NumberRange.new(0.4, 1.2)
glints.SpreadAngle = Vector2.new(180, 180)
glints.Acceleration = Vector3.new(0, 0.25, 0)
glints.Rotation = NumberRange.new(0, 90)
glints.RotSpeed = NumberRange.new(-40, 40)
glints.LightEmission, glints.LightInfluence, glints.Brightness = 1, 0, 2.5
glints.Size = NumberSequence.new({NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(0.2, 0.34, 0.1),
	NumberSequenceKeypoint.new(0.8, 0.22, 0.06), NumberSequenceKeypoint.new(1, 0)})
glints.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.15, 0.1),
	NumberSequenceKeypoint.new(0.85, 0.25), NumberSequenceKeypoint.new(1, 1)})
glints.Parent = sparkBox
local GLINT_RATE = 24

-- ================================================================ every frame
local colorAt = 0
local shown = true
local flatCover = 0   -- how much of the light body a cloud covers now, eased
local coverNow = 0    -- ... as last measured
local function setCover(v: number)
	if math.abs(v - ((Lighting:GetAttribute("FlatCover") :: number?) or 0)) > 0.015 then Lighting:SetAttribute("FlatCover", v) end
end
local Dawn = require(script.Parent.Menu.Dawn)
local bandCF: {CFrame} = table.create(#Clouds.BANDS, CFrame.identity)
local seen: {Color3} = table.create(5, Color3.new())
local parts: {BasePart} = {}
local cfs: {CFrame} = {}
RunService:BindToRenderStep("DeepDishSkyClock", Enum.RenderPriority.First.Value, function()
	local at = Lighting:GetAttribute("SkyAt")
	local hour = Lighting:GetAttribute("SkyHour")
	local rate = Lighting:GetAttribute("SkyRate")
	if at and hour and rate then
		local live = (hour + math.max(0, workspace:GetServerTimeNow() - at) * rate) % 24
		Lighting.ClockTime = (live + ((Dawn.hour-live+12)%24-12)*Dawn.weight)%24
	end
end)
RunService.RenderStepped:Connect(function(dt: number)
	if Lighting:GetAttribute("SkyHidden") == true then
		if shown then
			shown = false
			folder.Parent = nil
			glints.Enabled = false
			flatCover = 0
			setCover(0)
		end
		return
	elseif not shown then
		shown = true
		folder.Parent = workspace
		glints.Enabled = true
	end
	local now = os.clock()
	-- SkyTimeShift (seconds, dev only): moves the clouds' clock, to test the drift or to pick a sky for a capture
	local T = workspace:GetServerTimeNow() + ((Lighting:GetAttribute("SkyTimeShift") :: number?) or 0)
	local cp = cam.CFrame.Position
	local gloom = ((weather:GetAttribute("Gloom") :: number?) or 0)*(1-Dawn.weight)
	local cover = (weather:GetAttribute("CloudCover") :: number?) or 0.4
	-- Sunny / Windy / Cloudy (gloom <= 0.45) 1, Overcast and worse 0: no steady state sits inside the fade, because
	-- overlapping sheets show their overlaps while half see-through; partial only while the weather changes
	local clear = 1 - smooth(0.5, 0.82, gloom)
	local b = Palette.Bodies(Lighting)
	local doColor = now - colorAt >= 1 / COLOR_HZ
	local m = doColor and Dawn.palette(Palette.At(Lighting.ClockTime, gloom)) or nil
	if doColor then colorAt = now end
	local ld = b.dir
	-- zero through the sun -> moon hand-over (k dips to ~0.38 where the light direction jumps, 18.32), so the rays never jump
	local hand = smooth(0.45, 0.65, b.k)

	for i, band in Clouds.BANDS do
		bandCF[i] = TILT[i] * CFrame.Angles(0, math.rad((band.speed * T) % 360), 0)
	end
	local lit, sky, night = Color3.new(), Color3.new(), 0
	local fogT, fogC = ((Lighting:GetAttribute("FogTint") :: number?) or 0), ((Lighting:GetAttribute("FogTintColor") :: Color3?) or Color3.new())   -- the fog at the map's edge (VoidFog): the whole sky turns into its grey
	if m then
		lit = m.lit:Lerp(m.glow, 0.12 * b.sunK)
		-- pure white Neon blooms: in Play white sheets glowed and lost their shapes (Bloom threshold 2.6). Capped just
		-- under it the clouds stay bright white and crisp (Play 2026-12-11: 243 crisp, 255 blown out).
		local top = math.max(lit.R, lit.G, lit.B)
		if top > WHITE_MAX then lit = Color3.new(lit.R * WHITE_MAX / top, lit.G * WHITE_MAX / top, lit.B * WHITE_MAX / top) end
		sky = m.hor:Lerp(m.zen, 0.5)
		night = NIGHT_DIM * (1 - b.sunK)   -- at night the clouds are quiet dark shapes, not bright ones
	end
	coverNow = 0
	table.clear(parts)
	table.clear(cfs)
	for _, c in live do
		local d = c.def
		if m then
			local t = 1 - clear * (d.need > 0 and smooth(d.need, d.need + d.fade, cover) or 1)
			if t > 0.995 then t = 1 end
			if math.abs(t - c.t) > 0.004 or (t == 1) ~= (c.t == 1) then
				c.t = t
				for _, s in c.sheets do s.part.Transparency = t end
			end
		end
		if c.t < 1 then
			local az = d.az + d.swayAz * math.sin(T * d.rate + d.phase)
			local el = d.el + d.swayEl * math.sin(T * d.rate * 0.73 + d.phase * 1.9)
			local dir = bandCF[d.band]:VectorToWorldSpace(Clouds.Dir(az, el))
			local cf = CFrame.lookAt(cp, cp + dir)
			for _, s in c.sheets do
				table.insert(parts, s.part)
				table.insert(cfs, cf)
			end
			-- does it stand in front of the light body?
			local lv = cf:VectorToObjectSpace(ld)
			if lv.Z < -0.4 then
				local x, y = Clouds.Unproj(lv)
				coverNow = math.max(coverNow, Clouds.Covers(d, x, y) * d.shade * (1 - c.t))
			end
			if m then
				-- its five tones as SEEN (highlight, white, pale blue, blue-grey, fold), then as the Neon Color3 that shows them
				local dot = dir:Dot(ld)
				local toBody = math.max(dot, 0)
				local glowK = toBody * toBody * b.k         -- it stands near the light body
				local lowSun = b.low * b.sunK               -- morning and evening: 1 with the sun on the horizon
				local warm = glowK * lowSun                 -- near a low sun: it takes the sun's glow
				local away = (0.5 - 0.5 * dot) * lowSun     -- across the sky from a low sun: its whites cool toward the shadow colour
				seen[1] = lit:Lerp(GOLD, (0.32 + 0.2 * d.warm) * lowSun):Lerp(m.glow, 0.3 * warm)
				seen[2] = lit:Lerp(m.body, 0.09 + 0.05 * d.cool + 0.2 * away):Lerp(m.glow, 0.22 * warm)
				seen[3] = lit:Lerp(m.body, 0.3 + 0.08 * d.cool + 0.14 * away)
				seen[4] = lit:Lerp(m.body, 0.6 + 0.1 * d.cool)
				seen[5] = lit:Lerp(m.body, 0.86 + 0.08 * d.cool)
				local haze, behind = HAZE[d.band], d.band == Clouds.HIGH and sky or m.hor
				for i = 1, 5 do
					-- while fading with the weather the colours go most of the way to the sky first; at night they sink
					-- toward it, the bright tones of a cloud near the moon a little less (moonlight)
					local dim = math.max(c.t * 0.6, night * (i <= 2 and 1 - 0.45 * glowK or 1))
					seen[i] = Palette.NeonIn(seen[i]:Lerp(behind, haze):Lerp(sky, dim):Lerp(fogC, fogT))
				end
				for _, s in c.sheets do
					local col = seen[s.tone]
					local key = math.floor(col.R * 255 + 0.5) * 65536 + math.floor(col.G * 255 + 0.5) * 256 + math.floor(col.B * 255 + 0.5)
					if s.key ~= key then
						s.key = key
						s.part.Color = col
					end
				end
			end
		end
	end
	if #parts > 0 then workspace:BulkMoveTo(parts, cfs, Enum.BulkMoveMode.FireCFrameChanged) end
	flatCover += (coverNow - flatCover) * math.min(dt * COVER_EASE, 1)
	setCover(math.floor(flatCover * 50 + 0.5) / 50)
	local open = 1 - flatCover   -- how much of the light body shows between the clouds

	-- rays: out of the light body itself, slowly turning, each breathing on its own
	local up = smooth(0.0, 0.08, ld.Y)
	local perp = ld:Cross(Vector3.yAxis).Unit
	local perp2 = ld:Cross(perp)
	local spin = T * 0.002
	anchor.CFrame = CFrame.new(cp)
	for _, r in rays do
		local phi = r.phi + spin
		local u = perp * math.cos(phi) + perp2 * math.sin(phi)
		local e = ld * math.cos(r.len) + u * math.sin(r.len)
		r.a0.Position = ld * RAY_DIST
		r.a1.Position = e * RAY_DIST
		if m then
			local a = (1 - fogT) * m.ra * hand * clear * open * up * smooth(0.0, 0.12, e.Y) * (0.55 + 0.45 * math.sin(T * 0.5 + r.ph))
			if math.abs(a - r.a) > 0.01 then
				r.a = a
				r.beam.Enabled = a > 0.01
				r.beam.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 1 - 0.75 * a),
					NumberSequenceKeypoint.new(0.15, 1 - 0.55 * a), NumberSequenceKeypoint.new(1, 1)})
			end
			r.beam.Color = ColorSequence.new(m.ray)
		end
	end

	-- the sun's glow discs (sun only; the moon has SkyDome's halo)
	local sun = b.sun
	-- the outer disc (9.5°) must clear the horizon before it shows (sea rule in the header): sun from ~10.5° up
	local sunW = (1 - fogT) * b.sunK * clear * open * smooth(0.18, 0.3, sun.Y)
	for _, d in discs do
		local t = sunW > 0.01 and 1 - (1 - d.t0) * sunW or 1
		if d.part.Transparency ~= t then d.part.Transparency = t end
		if t < 1 then
			local pos = cp + sun * DISC_DIST
			d.part.CFrame = CFrame.lookAt(pos, cp) * CFrame.Angles(0, math.pi / 2, 0)   -- a cylinder's axis is its X
			if m then d.part.Color = Palette.NeonIn(Color3.new(1, 1, 1):Lerp(m.glow, d.k)) end
		end
	end

	-- glints
	sparkBox.CFrame = CFrame.new(cp + Vector3.new(0, 100, 0))
	if m then
		glints.Rate = GLINT_RATE * m.sa * clear * (1 - fogT)
		glints.Color = ColorSequence.new(m.spark)
	end
end)

-- self-check: every band has its axis, and the gates' maths (a sun path through the horizon at +-133.5 degrees)
do
	assert(#TILT == #Clouds.BANDS and #HAZE == #Clouds.BANDS, "AnimeSky: a band lacks its tilt or haze")
	local z = -0.688
	assert(math.abs(math.deg(math.atan2(math.sqrt(1 - z * z), z)) - 133.5) < 0.1, "AnimeSky: the gate azimuth is broken")
end
