--!strict
-- IslandBuilder: assembles the above-water islands (vault "Islands & Merchants").
-- Meshes: assets/blender/island_gen.py -> one Open Cloud model per island (Generated.IslandData[id].asset): terrain tiles
-- L<i>_<j> (land and shallows, small so the collision hugs them) and T<i>_<j> (the rock foot down past the seabed): the
-- only meshes that collide. Props, Plants, Glow, and
-- each merchant's W_<name>_Head / _Torso pieces. Trees, huts, the pier and props collide through invisible boxes.
-- Run in Studio Edit mode (command bar / MCP), then save the place:
--   require(game.ServerStorage.IslandBuilder:Clone()).Build("PalmCay")     one island
--   require(game.ServerStorage.IslandBuilder:Clone()).BuildAll()
-- World.Islands.<Id>: a Persistent model (seen from any distance), pivot = the island's centre at sea level.
--   Spot_<name> (attributes Merchant, Role) + PromptSpot: where EconomyServer stands that merchant and the Trade prompt.
-- Seabed decor the island buries moves to ServerStorage.Backup.IslandsDisplaced.<Id> (Build puts it back first).
local InsertService = game:GetService("InsertService")
local CollectionService = game:GetService("CollectionService")
local SS = game:GetService("ServerStorage")

local M = {}
-- what the baked FISH & DINE sign lacks (2026-12-28, the user): its lamp arms end short of the board, the seam round the
-- front board flickers into dashes, and far off the simplified mesh drops the board and leaves its frame standing.
-- Its fish was a tipped cube with loose slabs: an eight-sided crest now covers it whole, with the game's own Blue Tang on it.
function M.SignTrim(model: Instance, sign: BasePart)
	for _, c in model:GetChildren() do
		if c.Name:match("^Sign[ACTF]%l+$") then c:Destroy() end   -- safe to run again
	end
	local function box(name: string, color: Color3, x: number, y: number, z: number, size: Vector3, turn: CFrame?, class: string?)
		local p = Instance.new(class or "Part") :: BasePart
		p.Name, p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch = name, true, false, false, false
		p.Material, p.Color, p.Size = Enum.Material.SmoothPlastic, color, size
		p.CFrame = sign.CFrame * CFrame.new(x, y, z) * (turn or CFrame.identity)
		p.Parent = model
	end
	local iron, wood = Color3.fromRGB(41, 41, 43), Color3.fromRGB(66, 44, 29)
	for side = -1, 1, 2 do
		box("SignArm", iron, side * 3.12, 1.87, -0.27, Vector3.new(0.2, 0.2, 0.66))
		box("SignTrim", wood, side * 5.23, 0, 0.02, Vector3.new(0.22, 3.66, 0.2))
		box("SignTrim", wood, 0, side * 1.72, 0.02, Vector3.new(10.24, 0.22, 0.18))
	end
	-- the crest: a dark rim and a lighter face in front of it, each a cross of two blocks with four corner wedges
	local Y, CUT = 3.4, 1
	for _, layer in { { wood, 0, -0.19, 0.74 }, { Color3.fromRGB(110, 76, 48), 0.2, -0.5, 0.2 } } do
		local color, inset, z, deep = layer[1] :: Color3, layer[2] :: number, layer[3] :: number, layer[4] :: number
		local hx, hy = 2.95 - inset, 2.1 - inset
		local cut = CUT - inset * 0.59   -- keeps the rim one width round the corners
		box("SignCrest", color, 0, Y, z, Vector3.new(2 * (hx - cut), 2 * hy, deep))
		for side = -1, 1, 2 do
			box("SignCrest", color, side * (hx - cut / 2), Y, z, Vector3.new(cut, 2 * (hy - cut), deep))
			for up = -1, 1, 2 do
				-- a wedge's tall side is its +Z face: turned to the middle, and upside down for the lower corners
				box("SignCrest", color, side * (hx - cut / 2), Y + up * (hy - cut / 2), z, Vector3.new(deep, cut, cut),
					CFrame.Angles(0, 0, up < 0 and math.pi or 0) * CFrame.Angles(0, (up < 0 and 1 or -1) * side * math.pi / 2, 0), "WedgePart")
			end
		end
	end
	local rig = game:GetService("ReplicatedStorage").FishRigs.BlueTang:Clone()
	rig.Name = "SignFish"
	for _, d in rig:GetDescendants() do
		if d:IsA("BasePart") then d.Anchored, d.CanCollide, d.CanQuery, d.CanTouch = true, false, false, false end
	end
	rig:ScaleTo(rig:GetScale() * 4.4 / rig:GetExtentsSize().Z)
	rig:PivotTo(sign.CFrame * CFrame.new(0, Y, -0.75) * CFrame.Angles(0, -math.pi / 2, 0))
	rig.Parent = model
	for _, name in { "Props_H0", "Props" } do
		local mesh = model:FindFirstChild(name)
		if mesh and mesh:IsA("MeshPart") then mesh.RenderFidelity = Enum.RenderFidelity.Precise end
	end
end
local SIGN = { Fish = "FISH BOUGHT", Rod = "RODS  ·  BAIT", Ship = "SHIPWRIGHT" }
local DECOR = { "MapV5", "Plates", "Cascades", "MapDread" }
local KEEP = { "Shipwreck", "GlowTree_B" }   -- landmarks an island must never bury: Build refuses instead

local function conv(v: { number }): Vector3   -- Blender (x, y, z up) -> Roblox
	return Vector3.new(-v[1], v[3], v[2])
end

local function hidden(parent: Instance, name: string, size: Vector3, cf: CFrame): Part
	local p = Instance.new("Part")
	p.Name, p.Anchored, p.Transparency, p.CastShadow = name, true, 1, false
	p.Material = Enum.Material.SmoothPlastic
	p.Size, p.CFrame = size, cf
	p.Parent = parent
	return p
end

local function restore(id: string)
	local backup = SS:FindFirstChild("Backup")
	local gone = backup and backup:FindFirstChild("IslandsDisplaced")
	local mine = gone and gone:FindFirstChild(id)
	if not mine then return end
	local world = workspace:FindFirstChild("World")
	for _, c in mine:GetChildren() do
		local home = world and world:FindFirstChild(c:GetAttribute("From") or "")
		if home then c.Parent = home end
	end
	mine:Destroy()
end

-- the hidden collision of an island: boxes (yaw only), camera blockers, and pitched slabs (roof planes, 2026-12-12:
-- {ramp, lo, hi, w, t}, its top face on the lo-hi line, the same form MarketBuilder reads)
local function fillColliders(cols: Instance, list: { any }, O: Vector3)
	for i, c in list do
		if c.ramp then
			local lo, hi = O + conv(c.lo), O + conv(c.hi)
			hidden(cols, "Ramp" .. i, Vector3.new(c.w, c.t, (hi - lo).Magnitude), CFrame.lookAt((lo + hi) / 2, hi) * CFrame.new(0, -c.t / 2, 0))
			continue
		end
		local b = hidden(cols, "Box" .. i, Vector3.new(c.s[1], c.s[3], c.s[2]), CFrame.new(O + conv(c.c)) * CFrame.Angles(0, math.rad(c.rz), 0))
		if c.o then   -- a camera blocker (house rooms, 2026-11-29): opaque but hidden in a wall or over a ceiling, so the
			-- default camera's occlusion (it skips see-through parts) keeps the camera inside the room
			b.Name, b.Transparency, b.Color = "Blocker" .. i, 0, Color3.fromRGB(36, 24, 17)
			if c.o == 2 then CollectionService:AddTag(b, "RoomCeiling") end   -- WeatherFX: no rain under it
		elseif c.w then   -- a window's blocker: ForceField in black draws nothing, yet counts as opaque for the camera
			b.Name, b.Transparency, b.Material, b.Color = "WinBlock" .. i, 0, Enum.Material.ForceField, Color3.new(0, 0, 0)
		end
	end
end

-- Swap only an island's Colliders folder for the one in IslandData (a collider-only change: no LoadAsset, no seabed
-- shuffle, the meshes stay). Edit mode, then save:  require(game.ServerStorage.IslandBuilder:Clone()).RebuildColliders("Start1")
function M.RebuildColliders(id: string): string
	local data = require((SS :: any).Generated.IslandData:Clone())[id]
	if not data then return "no island " .. id end
	local world = workspace:FindFirstChild("World")
	local model = world and (world:FindFirstChild(data.into or "Islands") :: Instance?)
	model = model and model:FindFirstChild(id)
	if not model then return id .. " is not built" end
	local O = Vector3.new(data.at[1], 0, data.at[2])
	local old = model:FindFirstChild("Colliders")
	local n0 = old and #old:GetChildren() or 0
	local cols = Instance.new("Folder")
	cols.Name = "Colliders"
	fillColliders(cols, data.colliders, O)
	if old then old:Destroy() end
	cols.Parent = model
	return string.format("%s: colliders %d -> %d", id, n0, #cols:GetChildren())
end

-- Take an island out of the world and put the seabed decor it had displaced back where it was.
function M.Remove(id: string): string
	restore(id)
	local world = workspace:FindFirstChild("World")
	local islands = world and world:FindFirstChild("Islands")
	local old = islands and islands:FindFirstChild(id)
	if old then old:Destroy() end
	return id .. (old and " removed" or " was not there")
end

function M.Build(id: string): string
	local data = require((SS :: any).Generated.IslandData:Clone())[id]
	if not data then return "no island " .. id end
	local world = workspace:FindFirstChild("World")
	if not world then return "no World folder" end
	local O = Vector3.new(data.at[1], 0, data.at[2])
	local into = data.into or "Islands"   -- a lone building (FarHut) goes to World.Buildings: scripts treat World.Islands children as islands
	local islands = world:FindFirstChild(into) or Instance.new("Folder")
	islands.Name = into
	islands.Parent = world
	restore(id)
	local old = islands:FindFirstChild(id)
	if old then old:Destroy() end

	local model = Instance.new("Model")
	model.Name = id
	model:SetAttribute("AssetId", data.asset)
	model:SetAttribute("Style", data.style)
	local wear = Instance.new("Folder")
	wear.Name = "Wear"
	wear.Parent = model
	local notes, tiles, hulls = {}, {}, {}
	local src = InsertService:LoadAsset(data.asset)
	for _, d in src:GetDescendants() do
		if d:IsA("MeshPart") then
			local name = d.Name:gsub("%.%d+$", ""):gsub("^" .. id .. "_", "")
			local info = data.meshes[name]
			if info and not table.find(data.skip or {}, name) then   -- skip: meshes of the asset that are no longer wanted
				d.Name = name
				d.PivotOffset = CFrame.new()
				d.CFrame = CFrame.new(O + conv(info.centre))
				local want = Vector3.new(info.size[1], info.size[3], info.size[2])
				if (d.Size - want).Magnitude > 0.5 then table.insert(notes, name .. " size " .. tostring(d.Size) .. " want " .. tostring(want)) end
				d.Anchored, d.CanCollide, d.CanQuery, d.CanTouch = true, false, false, false
				d.Material, d.Color = Enum.Material.SmoothPlastic, Color3.new(1, 1, 1)
				if name:match("^[TLS]%d") then   -- S = solids of the floating island: tower, rock spans, giant mushrooms
					d.CanCollide, d.CanQuery = true, true
					table.insert(tiles, d)
				elseif name:match("^Ice") then   -- an iceberg's tip (Frostholm): solid, a little see-through. Only ever ABOVE the sea:
					d.CanCollide, d.CanQuery, d.Transparency = true, true, 0.3   -- see-through parts under it are drawn over the water
					table.insert(tiles, d)
				elseif name:match("^W%d") then   -- one block of a walking surface: convex, so Hull is exact
					d.CanCollide, d.CanQuery = true, true
					table.insert(hulls, d)
				elseif name:match("^V%d") then   -- an invisible ramp under wooden stairs: what players stand on (convex, Hull)
					d.CanCollide, d.CanQuery, d.CastShadow, d.Transparency = true, true, false, 1
					table.insert(hulls, d)
				elseif name:match("^View") then   -- a FISH & DINE window backdrop (ViewSky shell, View<k> scenes): shadowing nothing,
					d.CastShadow = false            -- or it blocks its own window lights in vertical stripes (v19, 2026-12-07)
				elseif name:match("^Glow") then
					d.Material, d.CastShadow = Enum.Material.Neon, false
					d.Color = name == "GlowG" and Color3.fromRGB(150, 255, 130)   -- Sporehold's green lanterns and glow caps (2026-11-21)
						or data.style == "volcano" and Color3.fromRGB(255, 130, 50) or data.style ~= "mushroom" and Color3.fromRGB(255, 206, 140)
						or name == "Glow2" and Color3.fromRGB(255, 120, 225) or Color3.fromRGB(110, 255, 230)
				elseif name:match("^Pane") then   -- warm lit window glass (the start islands' restaurant): see-through glow, above the sea only
					-- 2026-11-26: opaque warm-tinted glass (SmoothPlastic, a little shine), nothing inside to see; Neon read as solid red-orange
					d.Transparency, d.Reflectance = 0, 0.15
					d.Color = Color3.fromRGB(86, 64, 48)
				elseif name:match("^GlassH") then   -- the houses' windows since they have rooms (2026-11-29): half see-through, above the sea only
					d.Transparency, d.Reflectance, d.CastShadow = 0.55, 0.1, false
				elseif name:match("^Glass") then   -- dark tinted window glass of the wooden houses: opaque, a little shine (2026-11-26)
					d.Reflectance = 0.12
				elseif name:match("^Steel") then   -- kitchen metal (kitchen_kit.py: range, sink, pans, handles): a little shine (2026-11-26)
					d.Reflectance = 0.08
				elseif name:match("^Pool") then   -- still swamp water lying on a block: no collision, a little shine
					d.CastShadow, d.Reflectance = false, 0.18
				elseif name:match("^Plants") or name:match("^Hang") then   -- Hang: leaf curtains hanging from limbs and rock (Sporehold)
					d.DoubleSided, d.CastShadow = true, false
				elseif name:match("^Sway") then   -- a tree crown (Sway<n>) or a cell of plants (SwayP_<i>_<j>): WindSway.client tilts it
					local sw = data.sway and data.sway[name]
					if sw then
						d:SetAttribute("BaseCF", d.CFrame)
						d:SetAttribute("WindPivot", O + conv(sw.p))
						d:SetAttribute("WindKind", sw.k)
						CollectionService:AddTag(d, "WindSway")
					end
					if name:match("^SwayP") then d.DoubleSided, d.CastShadow = true, false end
				end
				d.Parent = name:sub(1, 2) == "W_" and wear or model
			end
		end
	end
	src:Destroy()

	local cols = Instance.new("Folder")
	cols.Name = "Colliders"
	cols.Parent = model
	fillColliders(cols, data.colliders, O)
	local lights = hidden(model, "Lights", Vector3.new(1, 1, 1), CFrame.new(O + Vector3.new(0, 8, 0)))
	lights.CanCollide, lights.CanQuery, lights.CanTouch = false, false, false
	for _, l in data.lights do
		local a = Instance.new("Attachment")
		a.Parent = lights
		a.WorldPosition = O + conv(l)
		if l[7] == "ViewSun" then
			-- a room window view's sun (2026-12-07, restaurant_interior_gen v19): a spot at the window facing straight out
			-- (x, y, z, r, g, b, "ViewSun", range, out direction in Blender axes); a half-space wide, it lights the deep
			-- backdrop and never the room. WindowWeather.client dims it with the weather
			a.Name = "ViewSun"
			a.WorldCFrame = CFrame.lookAt(a.WorldPosition, a.WorldPosition + Vector3.new(-l[9], l[11], l[10]))
			local sp = Instance.new("SpotLight")
			sp.Color, sp.Range, sp.Brightness, sp.Angle, sp.Shadows = Color3.new(l[4], l[5], l[6]), l[8], 1, 180, false
			sp.Face = Enum.NormalId.Front
			sp.Parent = a
			continue
		end
		if l[7] == "ViewLamp" and l[9] then
			-- its window's day (v19b): the same half-space spot turned into the room (range, in direction), so it lights the
			-- room and never the view (as a point light it washed the backdrop's near sea pale)
			a.Name = "ViewLamp"
			a.WorldCFrame = CFrame.lookAt(a.WorldPosition, a.WorldPosition + Vector3.new(-l[9], l[11], l[10]))
			local sp = Instance.new("SpotLight")
			sp.Color, sp.Range, sp.Brightness, sp.Angle, sp.Shadows = Color3.new(l[4], l[5], l[6]), l[8], 1.4, 180, false
			sp.Face = Enum.NormalId.Front
			sp.Parent = a
			continue
		end
		local pl = Instance.new("PointLight")
		pl.Color, pl.Range, pl.Brightness, pl.Shadows = Color3.fromRGB(255, 196, 128), 24, 1.2, true   -- Realistic lighting: stays inside walls (2026-11-21)
		if data.style == "mushroom" then pl.Color, pl.Range = Color3.fromRGB(120, 255, 230), 34 end
		if l[6] then pl.Color, pl.Range, pl.Brightness = Color3.new(l[4], l[5], l[6]), 22, 1.4 end   -- a light with its own colour (x, y, z, r, g, b)
		if type(l[7]) == "string" then a.Name = l[7] end   -- a named light (ViewLamp: the room windows' views, WindowWeather.client)
		-- (2026-11-30, cooking v5 lighting: a lamp lighting a painted window view casts no shadows; fewer, crisper shadows in the rooms)
		if l[7] == "ViewLamp" then pl.Shadows = false end
		pl.Parent = a
	end
	if data.marks.smoke then   -- the crater breathes
		local a = Instance.new("Attachment")
		a.Name = "Smoke"
		a.Parent = lights
		a.WorldPosition = O + conv(data.marks.smoke)
		local e = Instance.new("ParticleEmitter")
		e.Rate, e.Lifetime, e.Speed = 3, NumberRange.new(9, 13), NumberRange.new(5, 8)
		e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 8), NumberSequenceKeypoint.new(1, 30) })
		e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 1) })
		e.Color = ColorSequence.new(Color3.fromRGB(120, 96, 90), Color3.fromRGB(60, 58, 62))
		e.SpreadAngle, e.Acceleration, e.LightEmission = Vector2.new(12, 12), Vector3.new(2, 1, 0), 0
		e.Parent = a
	end

	for _, m in data.marks.merchants or {} do
		local at = O + conv(m.spot)
		local face = conv(m.face)
		local spot = hidden(model, "Spot_" .. m.name, Vector3.new(2, 0.2, 2), CFrame.lookAt(at, at + face))
		spot.CanCollide, spot.CanQuery, spot.CanTouch = false, false, false
		spot:SetAttribute("Merchant", m.name)
		spot:SetAttribute("Role", m.role)
		spot:SetAttribute("Skin", Color3.new(m.skin[1], m.skin[2], m.skin[3]))
		spot:SetAttribute("Shirt", Color3.new(m.shirt[1], m.shirt[2], m.shirt[3]))
		spot:SetAttribute("Pants", Color3.new(m.pants[1], m.pants[2], m.pants[3]))
		local pa = Instance.new("Attachment")
		pa.Name = "PromptSpot"
		pa.Parent = spot
		pa.WorldPosition = O + conv(m.prompt)
		-- the float of the merchant's line, out on the water (EconomyServer runs the line from the rod tip to it)
		local fl = Instance.new("Part")
		fl.Name, fl.Shape, fl.Anchored, fl.CanCollide, fl.CanQuery, fl.CastShadow = "Float_" .. m.name, Enum.PartType.Ball, true, false, false, false
		fl.Material, fl.Color, fl.Size = Enum.Material.SmoothPlastic, Color3.fromRGB(196, 62, 48), Vector3.new(0.7, 0.7, 0.7)
		fl.Position = O + conv(m.float)
		fl.Parent = model
		local fa = Instance.new("Attachment")
		fa.Name = "Line"
		fa.Position = Vector3.new(0, 0.3, 0)
		fa.Parent = fl
		-- the sign board's lettering
		local sc = O + conv(m.sign.c)
		local sign = Instance.new("Part")
		sign.Name, sign.Anchored, sign.CanCollide, sign.CanQuery, sign.Transparency = "Sign_" .. m.name, true, false, false, 1
		sign.Size = Vector3.new(m.sign.s[1], m.sign.s[3], 0.1)
		sign.CFrame = CFrame.lookAt(sc, sc + face)
		sign.Parent = model
		local gui = Instance.new("SurfaceGui")
		gui.Face, gui.SizingMode, gui.PixelsPerStud, gui.LightInfluence = Enum.NormalId.Front, Enum.SurfaceGuiSizingMode.PixelsPerStud, 40, 0.6
		gui.Parent = sign
		local l = Instance.new("TextLabel")
		l.BackgroundTransparency, l.Text, l.TextScaled, l.Font = 1, SIGN[m.role] or m.role, true, Enum.Font.Antique
		l.TextColor3 = Color3.fromRGB(226, 204, 160)
		l.Position, l.Size = UDim2.fromScale(0.05, 0.12), UDim2.fromScale(0.9, 0.76)
		l.Parent = gui
	end
	-- restaurants (start ring, 2026-11-24): an invisible part over each restaurant's floor, tagged for the coming restaurant system
	for i, p in data.marks.restaurants or {} do
		local at = O + conv(p.c)
		local face = conv(p.face)
		local plot = hidden(model, "RestaurantPlot" .. i, Vector3.new(p.size[2], 0.2, p.size[1]), CFrame.lookAt(at, at + face))
		plot.CanCollide, plot.CanQuery, plot.CanTouch = false, false, false
		plot:SetAttribute("Island", id)
		CollectionService:AddTag(plot, "RestaurantPlot")
	end
	-- house doors (2026-11-26): an invisible part in front of each door, tagged HouseDoor. Attributes: Island, House (the
	-- generator's name for it), Door (0 = front). RestaurantDoors gives the FISH & DINE ones (Start<k>) their E trip; the
	-- island houses are walk-in rooms since 2026-11-29 (open doorways, no prompt: house_rooms.py).
	for i, dm in data.marks.doors or {} do
		local at = O + conv(dm.c)
		local face = Vector3.new(-dm.face[1], 0, dm.face[2])
		local door = hidden(model, "HouseDoor" .. i, Vector3.new(dm.size[1], dm.size[2], 0.4), CFrame.lookAt(at, at + face))
		door.CanCollide, door.CanQuery, door.CanTouch = false, false, false
		door:SetAttribute("Island", id)
		door:SetAttribute("House", dm.house)
		door:SetAttribute("Door", dm.door)
		CollectionService:AddTag(door, "HouseDoor")
	end
	-- swinging door leaves (FISH & DINE front doors): DoorSwing.client turns each about its hinge (world Y axis through
	-- Hinge) by Sign x the open angle, starting from RestCF
	for _, lf in data.marks.leaves or {} do
		local part = model:FindFirstChild(lf.g)
		if part and part:IsA("BasePart") then
			part:SetAttribute("Hinge", O + conv(lf.hinge))
			part:SetAttribute("Sign", lf.sign)
			part:SetAttribute("Door", lf.door)
			part:SetAttribute("RestCF", part.CFrame)
			part:SetAttribute("Island", id)
			CollectionService:AddTag(part, "DoorLeaf")
		end
	end
	-- interior spots (restaurant rooms): invisible parts tagged InteriorSpot, Kind = Entry / Exit / Stove / Prep / ...
	for i, sp in data.marks.spots or {} do
		local at = O + conv(sp.c)
		local face = Vector3.new(-sp.face[1], 0, sp.face[2])
		local spot = hidden(model, "Spot_" .. sp.kind .. i, Vector3.new(2, 0.2, 2), CFrame.lookAt(at, at + face))
		spot.CanCollide, spot.CanQuery, spot.CanTouch = false, false, false
		spot:SetAttribute("Kind", sp.kind)
		if sp.size then spot:SetAttribute("Size", Vector3.new(sp.size[1], sp.size[3], sp.size[2])) end   -- a rectangle (cooking surfaces)
		CollectionService:AddTag(spot, "InteriorSpot")
	end
	-- lettered boards (FISH & DINE): the text glows a little (LightInfluence low), lit by the sign's own lamps
	for i, sg in data.marks.signs or {} do
		local sc, face = O + conv(sg.c), conv(sg.face)
		local sign = Instance.new("Part")
		sign.Name, sign.Anchored, sign.CanCollide, sign.CanQuery, sign.Transparency = "Lettering" .. i, true, false, false, 1
		sign.Size = Vector3.new(sg.s[1], sg.s[3], 0.1)
		sign.CFrame = CFrame.lookAt(sc, sc + face)
		sign.Parent = model
		local gui = Instance.new("SurfaceGui")
		gui.Face, gui.SizingMode, gui.PixelsPerStud, gui.LightInfluence = Enum.NormalId.Front, Enum.SurfaceGuiSizingMode.PixelsPerStud, 40, 0.15
		gui.Parent = sign
		local l = Instance.new("TextLabel")
		l.BackgroundTransparency, l.Text, l.TextScaled, l.Font = 1, sg.text, true, Enum.Font.Fantasy
		l.TextColor3 = Color3.fromRGB(255, 226, 170)
		l.TextStrokeTransparency, l.TextStrokeColor3 = 0.4, Color3.fromRGB(70, 36, 14)
		l.Position, l.Size = UDim2.fromScale(0.04, 0.08), UDim2.fromScale(0.92, 0.84)
		l.Parent = gui
		M.SignTrim(model, sign)
	end
	-- light chimney smoke (a kitchen, not a crater)
	for _, c in data.marks.chimneys or {} do
		local a = Instance.new("Attachment")
		a.Name = "Chimney"
		a.Parent = lights
		a.WorldPosition = O + conv(c)
		local e = Instance.new("ParticleEmitter")
		e.Rate, e.Lifetime, e.Speed = 2, NumberRange.new(5, 8), NumberRange.new(2, 3.5)
		e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.2), NumberSequenceKeypoint.new(1, 6) })
		e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.55), NumberSequenceKeypoint.new(1, 1) })
		e.Color = ColorSequence.new(Color3.fromRGB(200, 196, 192), Color3.fromRGB(150, 148, 150))
		e.SpreadAngle, e.Acceleration, e.LightEmission, e.RotSpeed = Vector2.new(8, 8), Vector3.new(1.5, 0.8, 0), 0, NumberRange.new(-20, 20)
		e.Parent = a
	end
	local d = data.marks.dock
	if d then
		local dock = hidden(model, "Dock", Vector3.new(2, 0.2, 2), CFrame.lookAt(O + conv(d.c), O + conv(d.c) + conv(d.dir)))
		dock.CanCollide, dock.CanQuery, dock.CanTouch = false, false, false
	end

	model.WorldPivot = CFrame.new(O)
	model.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
	model.Parent = islands
	for _, t in tiles do t.CollisionFidelity = Enum.CollisionFidelity.PreciseConvexDecomposition end   -- only sticks once parented
	for _, t in hulls do t.CollisionFidelity = Enum.CollisionFidelity.Hull end
	task.wait(2)
	if data.floating then   -- hangs in the air (Sporehold): nothing on the seabed is under it
		return string.format("%s: %d colliding meshes, %d walk blocks, %d colliders, %d lights (floating)", id, #tiles, #hulls, #cols:GetChildren(), #data.lights)
	end

	-- seabed decor under the island: whatever its surface covers moves to the backup folder
	local rp = RaycastParams.new()
	rp.FilterType = Enum.RaycastFilterType.Include
	rp.FilterDescendantsInstances = tiles
	local reach = data.R * 1.45 + 120
	local bury = {}
	for _, fname in DECOR do
		local f = world:FindFirstChild(fname)
		for _, c in (f and f:GetChildren() or {}) :: { Instance } do
			local pos: Vector3, base: number
			if c:IsA("BasePart") then
				pos, base = c.Position, c.Position.Y - c.Size.Y / 2
			elseif c:IsA("Model") then
				local cf, size = c:GetBoundingBox()
				pos, base = cf.Position, cf.Position.Y - size.Y / 2
			else
				continue
			end
			if Vector2.new(pos.X - O.X, pos.Z - O.Z).Magnitude < reach then
				local hit = workspace:Raycast(Vector3.new(pos.X, 300, pos.Z), Vector3.new(0, -800, 0), rp)
				if hit and hit.Position.Y > base + 1 then
					for _, k in KEEP do
						if c.Name:find(k) then
							model:Destroy()
							return string.format("%s NOT built: it would bury %s at (%.0f, %.0f, %.0f). Move the island.", id, c.Name, pos.X, pos.Y, pos.Z)
						end
					end
					c:SetAttribute("From", fname)
					table.insert(bury, c)
				end
			end
		end
		task.wait()
	end
	if #bury > 0 then
		local backup = SS:FindFirstChild("Backup") or Instance.new("Folder")
		backup.Name = "Backup"
		backup.Parent = SS
		local gone = backup:FindFirstChild("IslandsDisplaced") or Instance.new("Folder")
		gone.Name = "IslandsDisplaced"
		gone.Parent = backup
		local mine = Instance.new("Folder")
		mine.Name = id
		mine.Parent = gone
		for i, c in bury do
			c.Parent = mine
			if i % 200 == 0 then task.wait() end
		end
	end
	return string.format("%s: %d tiles, %d colliders, %d lights, %d merchants, %d seabed pieces moved to Backup%s", id, #tiles,
		#cols:GetChildren(), #data.lights, #data.marks.merchants, #bury, #notes > 0 and ("\n" .. table.concat(notes, "\n")) or "")
end

function M.BuildAll(): string
	local out = {}
	for id in require((SS :: any).Generated.IslandData:Clone()) do
		table.insert(out, M.Build(id))
	end
	return table.concat(out, "\n")
end

return M
