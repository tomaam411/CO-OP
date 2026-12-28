--!strict
-- SkyClouds: the dynamic cloud layer (2026-11-18, Phase 1; vault "Weather System" → "Dynamic clouds and lightning").
--  * 2026-11-21: the Roblox (Terrain) clouds are gone, at the user's request: a clear blue sky with only these.
--  * The sky's clouds are low-poly cloud meshes (ReplicatedStorage.CloudKit, assets/blender/cloud_kit_gen.py) laid out by
--    the shared CloudField: they drift with the wind, thicken and sink as the weather turns, and storm towers rise
--    from their cells when thunder rolls in. Every client computes the same sky.
--  * Lightning (WeatherEvents.Lightning, also drawn by WeatherFX from CloudField.Origin) lights the clouds round the
--    bolt from inside: they flash toward white-blue with a flicker that fades with distance.
-- Hidden under water with the sky (AtmosphereClient sets the local Lighting attribute SkyHidden).
-- 2026-11-21 (user: sun, sky and clouds that work together, the same for the moon): colours come from SkyPalette.
-- Each cloud is a shaded body plus a slightly smaller copy in the lit colour, nudged toward the sun (or the moon): it
-- shows only on the side facing the light, a bright rim on that side and the body's colour underneath. A cloud in front
-- of the light dims it: Lighting attribute SunCover (0..1), read by AtmosphereClient and GodRays.
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local RS = game:GetService("ReplicatedStorage")
local Field = require(RS:WaitForChild("CloudField")) :: any
local Palette = require(RS:WaitForChild("SkyPalette"))
local weather = RS:WaitForChild("Weather")
local lightningRemote = RS:WaitForChild("WeatherEvents"):WaitForChild("Lightning") :: RemoteEvent
local cam = workspace.CurrentCamera :: Camera
local C = Color3.fromRGB

local STORM = C(92, 98, 112)       -- lead grey of a full storm deck
local FLASH = C(205, 222, 255)     -- the colour of the light inside a cloud when lightning fires
local PULSE = { 0.9, 0.25, 1.0, 0.55, 0.35, 0.15, 0.06, 0 }   -- flicker, one step every 0.05 s
local FLASH_REACH = 950            -- studs round the bolt top that light up
local FADE_EDGE = 450              -- the outer ring of cells fades out over this many studs
local RIM_SCALE = 0.96             -- the lit copy, this much smaller than the body ...
local RIM_SHIFT = 0.06             -- ... and moved this share of the cloud's width toward the light
local COVER_EASE = 1.2             -- 1/s: how fast the light dims and returns as a cloud crosses it

-- ================================================================ meshes
local kit = RS:WaitForChild("CloudKit", 20)
if not kit then warn("SkyClouds: ReplicatedStorage.CloudKit missing (import it, see the header); no storm clouds are drawn") end
local folder = Instance.new("Folder")
folder.Name = "SkyClouds"
folder.Parent = workspace

type Slot = { part: BasePart, rim: BasePart, size: Vector3, rsize: Vector3, off: Vector3, roff: Vector3, cel: boolean, sc: number }
local pools: { [string]: { Slot } } = {}
-- 2026-12-11 anime sky: ReplicatedStorage.SkyAssets (assets/blender/anime_sky_gen.py) holds cel-shaded pieces: <Name> is
-- the shadow faces, <Name>_Lit the lit faces, sharing one origin. With a _Lit half the "rim" is that half, unshifted and
-- full size (two flat tones, the anime look); the old CloudKit pieces keep the shifted lit copy.
-- 2026-12-11 v2 (user brief: flat polygon clouds only, no sphere clouds): the fair-weather heaps are NOT drawn any
-- more. A fair sky's clouds are AnimeSky's flat sheets (the vortex, the banks, the extra cumulus of cloudier
-- weather); this script keeps the storm shelves and towers (CloudKit), the lightning glow and SunCover. So in
-- Sunny / Windy / Cloudy nothing is drawn here and no passing cloud dims the sun. FAIR_3D = true brings the heaps
-- back (they need ReplicatedStorage.SkyAssets, asset 80749544873491).
local FAIR_3D = false
local sky: Instance? = nil
if FAIR_3D then
	sky = RS:WaitForChild("SkyAssets", 20)
	if not sky then
		-- CloudField.FAIR names only SkyAssets pieces: without the folder the fair-weather clouds are simply missing
		warn("SkyClouds: ReplicatedStorage.SkyAssets missing (re-import asset 80749544873491, see AnimeSky); no fair-weather clouds")
	end
end
local function tmpl(name: string): BasePart?
	-- lihfolk-ignore: findfirstchild-chain (a `::` cast; nil is checked by the callers)
	return (sky and sky:FindFirstChild(name) :: BasePart?) or (kit and kit:FindFirstChild(name) :: BasePart?)
end
local function offOf(t: BasePart): Vector3
	return (t:GetAttribute("Offset") :: Vector3?) or Vector3.new(0, t.Size.Y / 2, 0)
end
local function take(name: string): Slot?
	local list = pools[name]
	if list and #list > 0 then return table.remove(list) end
	local t = tmpl(name)
	if not t then return nil end
	local lt = tmpl(name .. "_Lit")
	local p = t:Clone()
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
	-- self-lit: as SmoothPlastic the camera only ever saw the unlit undersides (blue-grey blobs in Play); the vertex
	-- colour ramp (white top, grey base) and the hour's tint carry the shading instead
	p.Material = Enum.Material.Neon
	p.Parent = folder
	local rim = (lt or t):Clone()
	rim.Anchored, rim.CanCollide, rim.CanQuery, rim.CanTouch, rim.CastShadow = true, false, false, false, false
	rim.Material = Enum.Material.Neon
	rim.Name = name .. "_Rim"
	rim.Parent = folder
	-- Offset = the mesh's bbox centre above its base point (MapBuilderV5.ImportLedge convention)
	return { part = p, rim = rim, size = t.Size, rsize = (lt or t).Size, off = offOf(t), roff = offOf(lt or t), cel = lt ~= nil, sc = 0 }
end
local function give(name: string, s: Slot)
	s.part.Transparency, s.rim.Transparency = 1, 1
	pools[name] = pools[name] or {}
	table.insert(pools[name], s)
end

type Live = { fair: Slot?, heavy: Slot?, fairName: string, heavyName: string, seen: number }
local live: { [string]: Live } = {}
local strikes: { { origin: Vector3, t0: number } } = {}

lightningRemote.OnClientEvent:Connect(function(pos: Vector3, _seed: number)
	table.insert(strikes, { origin = Field.Origin(weather, pos, workspace:GetServerTimeNow()), t0 = os.clock() })
end)

local function pulse(age: number): number
	local i = math.floor(age / 0.05) + 1
	return PULSE[i] or 0
end

local parts: { BasePart } = {}
local cfs: { CFrame } = {}
local frame = 0
local sunCover = 0
local function setCover(v: number)
	if math.abs(v - ((Lighting:GetAttribute("SunCover") :: number?) or 0)) > 0.004 then Lighting:SetAttribute("SunCover", v) end
end
RunService.RenderStepped:Connect(function(dt: number)
	frame += 1
	local now = os.clock()
	local T = workspace:GetServerTimeNow()
	local cover = (weather:GetAttribute("CloudCover") :: number?) or 0.5
	local gloom = (weather:GetAttribute("Gloom") :: number?) or 0
	local thunder = (weather:GetAttribute("Thunder") :: number?) or 0
	local hidden = Lighting:GetAttribute("SkyHidden") == true

	-- strikes still flickering
	for k = #strikes, 1, -1 do
		if now - strikes[k].t0 > #PULSE * 0.05 then table.remove(strikes, k) end
	end

	-- the colour of the sky's clouds: hour (SkyPalette), then gloom toward storm grey (darker still in thunder)
	local mood = Palette.At(Lighting.ClockTime, 0)
	local storm = STORM:Lerp(C(64, 68, 80), thunder)
	local bodies = Palette.Bodies(Lighting)
	local lightDir, lightK = bodies.dir, bodies.k
	-- palette colours are what you see; NeonIn gives the Neon Color3 that shows them (2026-12-11, anime sky)
	local bodyCol = Palette.NeonIn(mood.body):Lerp(storm, 0.85 * gloom)
	local litCol = bodyCol:Lerp(Palette.NeonIn(mood.lit):Lerp(storm, 0.7 * gloom), lightK)
	local fogT, fogC = ((Lighting:GetAttribute("FogTint") :: number?) or 0), Palette.NeonIn(((Lighting:GetAttribute("FogTintColor") :: Color3?) or Color3.new()))   -- the fog at the map's edge (VoidFog)
	bodyCol, litCol = bodyCol:Lerp(fogC, fogT), litCol:Lerp(fogC, fogT)
	local cp = cam.CFrame.Position

	if not (kit or sky) then return end
	if hidden then
		if folder.Parent then folder.Parent = nil end
		sunCover = 0
		setCover(0)
		return
	elseif not folder.Parent then
		folder.Parent = workspace
	end

	table.clear(parts)
	table.clear(cfs)
	local off = Field.Offset(weather, T)
	local q = cp - off
	local ci, cj = math.floor(q.X / Field.CELL), math.floor(q.Z / Field.CELL)
	local R = Field.RANGE
	local maxD = (R + 0.5) * Field.CELL
	local occl = 0   -- how much of the light the nearest cloud in front of it blocks (fair weather only, below)
	for i = ci - R, ci + R do
		for j = cj - R, cj + R do
			local key = i .. "_" .. j
			local c = Field.Cell(i, j)
			local vis = Field.Visible(c, cover)
			local heavy = Field.Heavy(c, gloom, thunder)
			local pos = Field.Pos(c, i, j, off, gloom, heavy)
			local dist = Vector2.new(pos.X - cp.X, pos.Z - cp.Z).Magnitude
			vis *= Field.Smooth(maxD, maxD - FADE_EDGE, dist)
			local L = live[key]
			if vis > 0.01 then
				if not L then
					L = { fair = nil, heavy = nil, fairName = c.fair, heavyName = c.tower and "StormTower" or "StormShelf", seen = frame }
					live[key] = L
				end
				local l = L :: Live
				l.seen = frame
				-- inner light from lightning: strongest right at the bolt top, flickering
				local glow = 0
				for _, s in strikes do
					local d = (s.origin - pos).Magnitude
					if d < FLASH_REACH then glow = math.max(glow, pulse(now - s.t0) * (1 - d / FLASH_REACH) ^ 1.5) end
				end
				local rot = CFrame.Angles(0, c.yaw, 0)
				for _, which in { "fair", "heavy" } do
					-- without the fair heap behind it a half-faded storm cloud would be see-through for good (Overcast and Rain
					-- hold towers at 0.57): the storm cloud then fades in alone, solid from half its share on
					local w = if FAIR_3D then (which == "fair" and vis * (1 - heavy) or vis * heavy)
						else (which == "fair" and 0 or vis * math.min(heavy * 2, 1))
					local name = which == "fair" and l.fairName or l.heavyName
					local slot = (l :: any)[which] :: Slot?
					if w > 0.01 then
						if not slot then
							slot = take(name);
							(l :: any)[which] = slot
						end
						if slot then
							local sc = c.scale * (which == "heavy" and c.tower and (0.8 + 0.5 * thunder) or 1)
							if math.abs(slot.sc - sc) > 0.002 then   -- resizing a mesh is not free: only when it changed
								slot.sc = sc
								slot.part.Size = slot.size * sc
								slot.rim.Size = slot.rsize * sc * (slot.cel and 1 or RIM_SCALE)
							end
							slot.part.Transparency, slot.rim.Transparency = 1 - w, 1 - w
							local fl = math.min(glow, 1) * (1 - fogT)
							local cf = CFrame.new(pos) * rot * CFrame.new(slot.off * sc)
							-- backlit: right in front of the sun or moon the rim faces away from you, so the whole cloud
							-- glows instead (silver at night, gold at sunset), as the light shines through its edges
							local toward = (cf.Position - cp).Unit:Dot(lightDir)
							local back = Field.Smooth(0.8, 0.985, toward) * lightK * (1 - 0.7 * gloom)
							local body = back > 0.01 and bodyCol:Lerp(litCol, 0.65 * back) or bodyCol
							slot.part.Color = fl > 0.01 and body:Lerp(FLASH, fl) or body
							slot.rim.Color = fl > 0.01 and litCol:Lerp(FLASH, fl) or litCol
							local width = (slot.size.X + slot.size.Z) * 0.5 * sc
							table.insert(parts, slot.part)
							table.insert(cfs, cf)
							table.insert(parts, slot.rim)
							table.insert(cfs, if slot.cel then CFrame.new(pos) * rot * CFrame.new(slot.roff * sc) else cf + lightDir * (RIM_SHIFT * width))
							-- in front of the light? (a sphere of about the cloud's core round its centre)
							if lightDir.Y > 0.02 then
								local rel = cf.Position - cp
								local along = rel:Dot(lightDir)
								if along > 0 then
									local miss = (rel - lightDir * along).Magnitude
									local core = width * 0.4
									occl = math.max(occl, w * (1 - Field.Smooth(core * 0.5, core, miss)))
								end
							end
						end
					elseif slot then
						give(name, slot);
						(l :: any)[which] = nil
					end
				end
			end
		end
	end
	-- cells that left the range or cleared: their meshes go back to the pools
	for key, l in live do
		if l.seen ~= frame then
			if l.fair then give(l.fairName, l.fair) end
			if l.heavy then give(l.heavyName, l.heavy) end
			live[key] = nil
		end
	end
	if #parts > 0 then workspace:BulkMoveTo(parts, cfs, Enum.BulkMoveMode.FireCFrameChanged) end
	-- the flat anime clouds report their own cover of the light body (AnimeSky, 2026-12-12)
	occl = math.max(occl, (Lighting:GetAttribute("FlatCover") :: number?) or 0)
	-- grey weather already took the light away (SkyState gloom): a passing cloud only dims fair-weather light
	sunCover += (occl * lightK * (1 - gloom) - sunCover) * math.min(dt * COVER_EASE, 1)
	setCover(math.floor(sunCover * 100 + 0.5) / 100)
end)
