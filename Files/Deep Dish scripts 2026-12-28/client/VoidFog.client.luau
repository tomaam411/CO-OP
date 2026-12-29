--!strict
-- VoidFog: the heavy fog round the map (see ReplicatedStorage.VoidZone; the air itself is AtmosphereClient's).
--   the MIST   a soft ring of haze on the far sea round the camera: it covers the seam where the sea mesh ends and
--              what streams in behind it, in every weather
--   the BANK   a thick bank of fog lying on the water along the map's edge, seen from inside the map. Fog only, no cloud
--              shapes and no lightning (the user, 2026-12-28: "the storm wall is just supposed to be a heavy fog")
--   the SKY    the dome and the clouds tint into the very grey of the fog (attributes FogTint, FogTintColor on Lighting,
--              read by SkyDome, AnimeSky and SkyClouds) before the shroud closes, so nothing shows through or pops
--   the SHROUD two patchy domes of fog round the camera (one mesh) that hide everything far off once you are in the fog
--   the BILLOWS big soft puffs, each going from a lighter to a darker grey, drifting slowly: the patchy, smoky look (the user's
--              reference picture, 2026-12-28), round the player inside the fog
--   the VEIL   the screen clouds over completely just before VoidServer takes you across, and clears on the far side
--   the LAMP   (2026-12-29) a lit lantern opens a pocket of clearer air in the fog (attribute FogSight), warms the smoke
--              round it, and shows as a soft halo to everybody near; at the end of its reach (FogReach) the pocket closes
-- All of it follows the player's depth outside the map, so both sides of the jump look the same.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local AssetService = game:GetService("AssetService")
local RS = game:GetService("ReplicatedStorage")
local VoidZone = require(RS:WaitForChild("VoidZone"))
local Palette = require(RS:WaitForChild("SkyPalette")) :: any
local SkyState = require(RS:WaitForChild("SkyState")) :: any
local Ocean = require(RS:WaitForChild("OceanCore")) :: any
local Dawn = require(script.Parent:WaitForChild("Menu"):WaitForChild("Dawn")) :: any
local weather = RS:WaitForChild("Weather")
local player = Players.LocalPlayer
local cam = workspace.CurrentCamera :: Camera
local smooth = Palette.Smooth

local folder = Instance.new("Folder")
folder.Name = "VoidFog"
folder.Parent = workspace

local function ghost(p: BasePart)
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
end

-- ================================================================ the fog meshes
-- Both are grids of soft vertex alpha: rows[r][c] = {position, opacity}. Finished meshes never change, so each is frozen
-- and its editable copy destroyed at once: left editable they used up the client's mesh memory and AnimeSky lost clouds
-- (same call as AnimeSky / MutationMesh.Freeze). The box centre becomes the part's centre; see-through parts are drawn in
-- the order of their centres, and that order flips when two centres trade places as the camera turns (2026-12-28: "its
-- flickering when youre in it and move your camera"). So the mist is a whole ring centred on the camera and never turns,
-- the bank stands still, and the shroud is one mesh with a sort pin (as Ocean3DClient SORT_FAR): always after the sea,
-- always before the bank, the mist, the wakes and the puffs. Only the shroud stays editable, for its pin.
-- rows[r][c] = {position, opacity, shade (default 1)}
type Grid = {{{any}}}
local SORT_PIN = {Vector3.zero, Vector3.new(0.01, 0, 0), Vector3.new(0, 0, 0.01)}
local function fogPart(name: string, grids: {Grid}, centre: Vector3, pinned: boolean?): (BasePart, EditableMesh, {number})
	local em = AssetService:CreateEditableMesh()
	if not em then error("the editable-mesh memory budget is full") end
	local n = em:AddNormal(Vector3.yAxis)
	local function tri(a: {number}, b: {number}, c: {number})
		local f = em:AddTriangle(a[1], b[1], c[1])
		em:SetFaceNormals(f, {n, n, n})
		em:SetFaceColors(f, {a[2], b[2], c[2]})
	end
	for _, g in grids do
		local ids: {{{number}}} = {}
		for r, row in g do
			ids[r] = {}
			for c, v in row do ids[r][c] = {em:AddVertex(v[1] - centre), em:AddColor(Color3.new(1, 1, 1):Lerp(Color3.new(), 1 - (v[3] or 1)), v[2])} end
		end
		for r = 1, #ids - 1 do
			for c = 1, #ids[r] - 1 do
				tri(ids[r][c], ids[r][c + 1], ids[r + 1][c + 1])
				tri(ids[r][c], ids[r + 1][c + 1], ids[r + 1][c])
			end
		end
	end
	local pin: {number} = {}
	if pinned then
		local clear = em:AddColor(Color3.new(1, 1, 1), 0)
		for k = 1, 3 do pin[k] = em:AddVertex(SORT_PIN[k]) end
		tri({pin[1], clear}, {pin[2], clear}, {pin[3], clear})
	end
	local content = Content.fromObject(em)
	local ok, res, frozen = false, nil :: any, nil :: any
	if not pinned then ok, res, frozen = pcall(function() return AssetService:CreateDataModelContentAsync(content) end) end
	if ok and res == Enum.CreateContentResult.Success then
		content = frozen
		em:Destroy()
	end
	local part = AssetService:CreateMeshPartAsync(content, {CollisionFidelity = Enum.CollisionFidelity.Box, RenderFidelity = Enum.RenderFidelity.Precise})
	ghost(part)
	part.Name, part.Material, part.DoubleSided, part.Transparency = name, Enum.Material.Neon, true, 1
	part.Parent = folder
	return part, em, pin
end
local CLEAREST = 0.03   -- never exactly 0: a part at Transparency 0 is drawn solid and its vertex alpha is ignored

-- the mist: a ring round the camera.
-- {radius, height over the water, opacity}: a sheet that thickens over the sea, then rises and thins out
local PROFILE = {{520, 2, 0}, {700, 2, 0.3}, {860, 2, 0.8}, {900, 14, 0.85}, {915, 45, 0.55}, {925, 90, 0.2}, {930, 150, 0}}
local RING_STEPS = 48
local MIST_AT = Vector3.new(0, 76, 0)
local mist: BasePart? = nil

-- the shroud: two domes of fog standing on the water round the camera, a solid one and in front of it a thin patchy one,
-- so shapes fade out in steps of distance and the water dissolves into the fog. One mesh, the solid one first: two parts
-- with the same centre traded places (the water flickered). The patches are baked into the vertex colours (noise) and it
-- turns slowly, which makes the smoke drift (the user's reference picture).
local SHROUD_AT = Vector3.new(0, 120, 0)
type Shell = {radius: number, water: {{number}}, clear: number, patch: number, shade: number}
local SHELLS: {Shell} = {
	-- water = {radius, opacity} of the sheet lying on the sea; clear / patch = opacity of the wall and how much it varies;
	-- shade = how much its grey varies
	{radius = 235, water = {{12, 0}, {40, 0.25}, {85, 0.62}, {145, 0.92}, {200, 1}}, clear = 1, patch = 0, shade = 0.07},
	{radius = 115, water = {{40, 0}, {80, 0.16}, {114, 0.36}}, clear = 0.36, patch = 0.26, shade = 0.04},
}
local MEAN_SHADE = 0.93
local TURN, SHROUD_SORT = 0.45, 2600        -- degrees a second; studs ahead (the sea has 8000, all else is nearer)
local shroud: BasePart? = nil
local shroudSize, pocket = Vector3.one, 1   -- its built size, and the scale it is drawn at now
local shroudMesh: EditableMesh, shroudPin: {number}
local function shellGrid(s: Shell, seed: number): Grid
	local g: Grid = {}
	local function row(r: number, y: number, a: number, patchK: number)
		local line = {}
		for c = 0, RING_STEPS do
			local t = (c % RING_STEPS) / RING_STEPS * math.pi * 2
			local p = Vector3.new(math.sin(t) * r, y, math.cos(t) * r)
			local d = p / s.radius
			local n = math.clamp(math.noise(d.X * 2.2, d.Y * 3 + seed, d.Z * 2.2) * 1.3 + math.noise(d.X * 5, d.Y * 6 - seed, d.Z * 5) * 0.7, -1, 1)
			table.insert(line, {p, math.clamp(a + n * s.patch * patchK, 0, 1), math.min(MEAN_SHADE + n * s.shade, 1)})
		end
		table.insert(g, line)
	end
	for _, w in s.water do row(w[1], 1, w[2], 0) end
	for e = 0, 90, 7.5 do
		row(math.max(math.cos(math.rad(e)) * s.radius, 0.5), 2 + math.sin(math.rad(e)) * s.radius, s.clear, math.min(e / 15, 1))
	end
	return g
end

-- the bank: upright sheets one behind the other, thick at the water and thinning to nothing at the top, patchy (noise).
-- It stands still in the world, in short pieces, so that a piece's centre is never behind you while you see it (draw
-- order again), and is gone before you reach the first sheet, when the shroud is closed.
local SHEETS = {90, 120, 150, 180, 210}                                                  -- studs outside the map
local ROWS = {{0, 0}, {8, 0.2}, {24, 0.5}, {50, 0.46}, {80, 0.36}, {115, 0.22}, {155, 0.1}, {200, 0.03}, {240, 0}}   -- {height, opacity}
local PIECE, COLS, VARIANTS = 400, 10, 3
local BANK_AT = Vector3.new(0, 120, 150)
type Piece = {out: Vector3, edge: number, part: BasePart, pos: Vector3}
local pieces: {Piece} = {}

task.spawn(function()
	local ok, err = pcall(function()
		local ring: Grid = {}
		for r, q in PROFILE do
			ring[r] = {}
			for c = 0, RING_STEPS do
				local a = c / RING_STEPS * math.pi * 2
				ring[r][c + 1] = {Vector3.new(math.sin(a) * q[1], q[2], -math.cos(a) * q[1]), q[3]}
			end
		end
		mist = (fogPart("HorizonMist", {ring}, MIST_AT))
		local domes = {}
		for i, s in SHELLS do domes[i] = shellGrid(s, i * 7.3) end
		local sp, sm, pin = fogPart("FogShroud", domes, SHROUD_AT, true)
		shroudSize = sp.Size
		shroud, shroudMesh, shroudPin = sp, sm, pin
		local variants: {BasePart} = {}
		for v = 1, VARIANTS do
			local sheets: {Grid} = {}
			for i, z in SHEETS do
				local g: Grid = {}
				for r, q in ROWS do
					g[r] = {}
					for c = 0, COLS do
						local x = (c / COLS - 0.5) * PIECE
						-- the noise dies out toward the ends, so any two pieces meet
						local n = math.clamp(math.noise(x / 110 + v * 9.1, q[1] / 70, z / 60) * 1.8, -1, 1) * smooth(PIECE / 2, PIECE / 2 - 90, math.abs(x))
						g[r][c + 1] = {Vector3.new(x, q[1], z), q[2] * (1 + 0.7 * n), math.min(MEAN_SHADE + 0.07 * n, 1)}
					end
				end
				sheets[i] = g
			end
			variants[v] = (fogPart("FogBank", sheets, BANK_AT))
			variants[v].Parent = nil
		end
		local R = VoidZone.Rect
		local mid, half = Vector3.new((R.MinX + R.MaxX) / 2, 0, (R.MinZ + R.MaxZ) / 2), Vector3.new((R.MaxX - R.MinX) / 2, 0, (R.MaxZ - R.MinZ) / 2)
		for _, out in {Vector3.xAxis, -Vector3.xAxis, Vector3.zAxis, -Vector3.zAxis} do
			local right = Vector3.yAxis:Cross(out)
			local long = math.abs(right:Dot(half)) + 300      -- a little past the corners
			local n = math.ceil(long * 2 / PIECE)
			for k = 1, n do
				local p = variants[(k * 2) % VARIANTS + 1]:Clone()
				local foot = mid + out * math.abs(out:Dot(half)) + right * ((k - (n + 1) / 2) * PIECE) + Vector3.new(0, Ocean.WATER_LEVEL, 0)
				p.CFrame = CFrame.fromMatrix(foot, right, Vector3.yAxis, out) * CFrame.new(BANK_AT)
				p.Parent = folder
				table.insert(pieces, {out = out, edge = foot:Dot(out), part = p, pos = foot + out * SHEETS[1]})
			end
		end
	end)
	if not ok then warn("VoidFog: the fog meshes could not be made (" .. tostring(err) .. ")") end
end)

-- ================================================================ billows and veil
-- ONE emitter: each puff goes from a lighter to a darker grey as it ages. A light and a dark emitter on the same
-- part have the same draw depth and swapped places, so the whole view flashed (video-measured 2026-12-28).
local PUFF, PUFF_LIFE, PUFF_CLEAR = 45, 9, 0.6      -- studs, seconds, transparency
local nearPart = Instance.new("Part")
ghost(nearPart)
nearPart.Name, nearPart.Transparency, nearPart.Size = "FogBillows", 1, Vector3.new(190, 50, 190)
nearPart.Parent = folder
local near = Instance.new("ParticleEmitter")
near.Texture = "rbxasset://textures/particles/smoke_main.dds"
near.Shape, near.ShapeStyle = Enum.ParticleEmitterShape.Box, Enum.ParticleEmitterShapeStyle.Volume
near.Rate = 0
near.Lifetime = NumberRange.new(PUFF_LIFE * 0.6, PUFF_LIFE * 1.4)
near.Speed = NumberRange.new(1, 4)
near.SpreadAngle = Vector2.new(180, 15)
near.Rotation, near.RotSpeed = NumberRange.new(0, 360), NumberRange.new(-5, 5)
near.Size = NumberSequence.new({NumberSequenceKeypoint.new(0, PUFF * 0.7, PUFF * 0.2), NumberSequenceKeypoint.new(1, PUFF * 1.2, PUFF * 0.2)})
near.Transparency = NumberSequence.new({NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.2, PUFF_CLEAR), NumberSequenceKeypoint.new(0.75, PUFF_CLEAR), NumberSequenceKeypoint.new(1, 1)})
near.LightInfluence, near.LightEmission = 0, 0
near.Parent = nearPart
local NEAR_RATE = 18       -- puffs a second
local function shade(c: Color3)
	local light, dark = c:Lerp(Color3.new(1, 1, 1), 0.16), c:Lerp(Color3.new(), 0.2)
	near.Color = ColorSequence.new({ColorSequenceKeypoint.new(0, light), ColorSequenceKeypoint.new(0.3, light), ColorSequenceKeypoint.new(0.6, dark), ColorSequenceKeypoint.new(1, dark)})
end

local gui = Instance.new("ScreenGui")
gui.Name, gui.ResetOnSpawn, gui.DisplayOrder, gui.Enabled = "FogVeil", false, -50, false   -- under the HUD
gui.ScreenInsets = Enum.ScreenInsets.None
local veil = Instance.new("Frame")
veil.Size, veil.BorderSizePixel, veil.BackgroundTransparency, veil.Active = UDim2.fromScale(1, 1), 0, 1, false
veil.Parent = gui
gui.Parent = player:WaitForChild("PlayerGui")

local SEEN = 0.8
local MIST_SHUT = 0.65       -- how far the shroud closes in misty weather
local function tintSky(k: number, c: Color3)
	k = math.floor(k * 100 + 0.5) / 100
	if Lighting:GetAttribute("FogTint") ~= k then Lighting:SetAttribute("FogTint", k) end
	if k > 0 then Lighting:SetAttribute("FogTintColor", c) end
end

-- ================================================================ the lanterns in the fog
local HALO_FAR, HALO_EVERY = 420, 0.1   -- studs a lamp shows through the fog; seconds between updates
local halos: {[Instance]: BillboardGui} = {}
local lampCol, lampK = Color3.fromRGB(255, 170, 90), 0   -- the light you are in, and how much of it there is (eased)
local lampWant, nextHalo = 0, 0
-- fog = how foggy it is here (0..1)
local function lamps(at: Vector3, fog: number, daylight: number)
	local boats = workspace:FindFirstChild("Boats")
	local nearest = VoidZone.LightRadius
	lampWant = 0
	for _, b in boats and boats:GetChildren() or {} do
		local lp = b:FindFirstChild("LanternLight", true)
		local halo = halos[b]
		if not lp or not lp:IsA("BasePart") then continue end
		local d = (lp.Position - at).Magnitude
		local lit = b:GetAttribute("LanternOn") == true
		local col = b:GetAttribute("LanternColor") or lampCol
		local out = VoidZone.GutterK(VoidZone.Depth(lp.Position.X, lp.Position.Z), VoidZone.BoatReach(b))
		if lit and d < nearest then nearest, lampCol, lampWant = d, col, 1 - out end
		local a = lit and fog * (1 - 0.7 * out) * (0.12 + 0.26 * smooth(40, 200, d)) * (1 - 0.55 * daylight) * (1 - smooth(HALO_FAR * 0.7, HALO_FAR, d)) or 0
		if a > 0.01 and not halo then
			halo = Instance.new("BillboardGui")
			halo.Name, halo.LightInfluence, halo.Adornee = "LanternHalo", 0, lp
			local img = Instance.new("ImageLabel")
			img.Name, img.Image, img.BackgroundTransparency, img.Size = "Glow", "rbxassetid://6673021984", 1, UDim2.fromScale(1, 1)
			img.Parent = halo
			halo.Parent = folder
			halos[b] = halo
		end
		if halo then
			halo.Enabled = a > 0.01
			local s = 0.2 * (b:GetAttribute("LanternSight") or VoidZone.DarkSight)
			halo.Size = UDim2.fromScale(s, s)
			local img = halo:FindFirstChild("Glow") :: ImageLabel
			img.ImageColor3, img.ImageTransparency = col, 1 - a
		end
	end
	for b, halo in halos do
		if not b.Parent or not halo.Adornee or not halo.Adornee:IsDescendantOf(workspace) then
			halo:Destroy()
			halos[b] = nil
		end
	end
end

-- ================================================================ every frame
local HOLD = 1.6             -- s the fog stays shut after the crossing: a long reach lands far short of its own veil
local reach, sight, hold = VoidZone.WrapAt, VoidZone.DarkSight, 0
local lastBody: Vector3? = nil
RunService.RenderStepped:Connect(function(dt: number)
	local cp = cam.CFrame.Position
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	local bp = root and root.Position or cp
	local depth = VoidZone.Depth(bp.X, bp.Z)
	local wantReach = (player:GetAttribute("FogReach") :: number?) or VoidZone.WrapAt
	reach = wantReach > reach and wantReach or math.max(wantReach, reach - VoidZone.ReachFall * dt)
	sight += (((player:GetAttribute("FogSight") :: number?) or VoidZone.DarkSight) - sight) * (1 - math.exp(-dt * 1.6))
	hold = math.max(hold - dt / HOLD, 0)
	local fogK, gutter = VoidZone.FogK(depth), VoidZone.GutterK(depth, reach)
	local gloom = (weather:GetAttribute("Gloom") :: number?) or 0
	local daylight = SkyState.Compute(Lighting.ClockTime, gloom, (weather:GetAttribute("CloudCover") :: number?) or 0.5).daylight
	local fogCol = VoidZone.FogColor(daylight)
	local hidden = Lighting:GetAttribute("SkyHidden") == true or cp.Y < Ocean.SurfaceAt(cp)
	if lastBody and (bp - lastBody).Magnitude > 400 and fogK > 0.5 then   -- taken across: the same fog is already round you
		near:Clear()
		near:Emit(NEAR_RATE * 3)   -- a first few; the shroud and the veil cover while the rest gather
		hold = 1
	end
	lastBody = bp
	local veilK = math.max(VoidZone.VeilK(depth, reach), smooth(0, 0.7, hold))

	-- the mist takes the colour of the low sky, and of the fog near the edge
	-- misty weather is the same fog, thinner, so the sea round the boat stays readable
	local misty = VoidZone.MistK(weather:GetAttribute("Fog") :: number?) * (1 - Dawn.weight)
	local tint = math.max(VoidZone.TintK(depth), misty)
	local shut = math.max(VoidZone.ShroudK(depth), MIST_SHUT * misty)
	-- inside the fog the shroud is drawn as wide as the lantern's clear air, and draws in as the flame gutters
	local inK = smooth(20, 110, depth)
	local wide = 1 + (sight * (1 - 0.35 * gutter) / SHELLS[1].radius - 1) * inK
	nextHalo -= dt
	if nextHalo <= 0 then
		nextHalo = HALO_EVERY
		lamps(bp, hidden and 0 or math.max(fogK, 0.6 * misty), daylight)
	end
	lampK += (lampWant - lampK) * (1 - math.exp(-dt * 3))
	local warm = lampK * inK * (0.24 - 0.14 * daylight)
	local m = Palette.At(Lighting.ClockTime, gloom)
	local low = m.hor:Lerp(m.veil, 0.25 * daylight)
	if mist then
		-- gone once the shroud is closed: it would be drawn over it
		mist.Transparency = hidden and 1 or 1 - 0.88 * (1 - Dawn.weight) * (1 - smooth(0.5, 1, shut))
		mist.CFrame = CFrame.new(cp.X, Ocean.WATER_LEVEL, cp.Z) * CFrame.new(MIST_AT)
		mist.Color = Palette.NeonIn(low:Lerp(fogCol, math.max(tint, 0.6 * smooth(-600, -60, depth))))
	end

	-- the bank
	local open = (hidden and 0 or 1 - smooth(0.55, 1, shut)) * (1 - Dawn.weight)
	for _, s in pieces do
		local dist = Vector2.new(math.max(math.abs((s.pos - cp):Dot(Vector3.yAxis:Cross(s.out))) - PIECE / 2, 0), (s.pos - cp):Dot(s.out)).Magnitude
		local w = open * smooth(1150, 800, dist)
		local t = w > 0 and math.max(1 - w, CLEAREST) or 1
		if s.part.Transparency ~= t then s.part.Transparency = t end
		if w > 0 then
			-- far off it is only the haze of the low sky; it turns to smoke as you come closer
			local c = Palette.NeonIn(low:Lerp(fogCol, math.max(smooth(800, 120, s.edge - cp:Dot(s.out)), tint)))
			s.part.Color = Color3.new(c.R / MEAN_SHADE, c.G / MEAN_SHADE, c.B / MEAN_SHADE)
		end
	end

	if shroud then
		shroud.Transparency = hidden and 1 or math.max(1 - shut, CLEAREST)
		if math.abs(wide - pocket) > 0.004 then
			pocket = wide
			shroud.Size = shroudSize * pocket
		end
		local cf = CFrame.new(cp.X, Ocean.WATER_LEVEL, cp.Z) * CFrame.Angles(0, math.rad(os.clock() * TURN % 360), 0) * CFrame.new(SHROUD_AT * pocket)
		shroud.CFrame = cf
		local c = Palette.NeonIn(fogCol:Lerp(lampCol, warm * 0.35))
		shroud.Color = Color3.new(c.R / MEAN_SHADE, c.G / MEAN_SHADE, c.B / MEAN_SHADE)
		local far = cf:PointToObjectSpace(cp + cam.CFrame.LookVector * SHROUD_SORT) / pocket
		for k = 1, 3 do shroudMesh:SetPosition(shroudPin[k], far + SORT_PIN[k]) end
	end
	tintSky(tint, fogCol)
	nearPart.CFrame = CFrame.new(bp.X, math.max(bp.Y, Ocean.WATER_LEVEL) + 18, bp.Z)
	shade(fogCol:Lerp(lampCol, warm))
	-- fewer puffs in the clear air of a good lantern, all of them again as it gutters
	near.Rate = hidden and 0 or NEAR_RATE * smooth(0.2, 0.8, fogK) * (1 - 0.7 * smooth(VoidZone.DarkSight, 300, sight) * inK * (1 - gutter))

	if gui.Enabled ~= (veilK > 0) then gui.Enabled = veilK > 0 end
	if veilK > 0 then
		-- the smoke as it looks on screen (the thin air in front of it takes some of its light), so the veil closes unseen
		veil.BackgroundColor3, veil.BackgroundTransparency = Color3.new(fogCol.R * SEEN, fogCol.G * SEEN, fogCol.B * SEEN), 1 - veilK
	end
end)
