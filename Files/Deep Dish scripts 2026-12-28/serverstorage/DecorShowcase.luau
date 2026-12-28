--!strict
-- DecorShowcase: lays the low-poly decor kit (ServerStorage.DecorKit, from assets/blender/decor_kit_gen.py v2) out as
-- ready-to-use Models 30 studs above the sea, so the user can find them, copy them and build the map by hand.
-- Every kit piece is unique (own shape and baked size), so each appears once. Rebuilds from scratch:
--   require(game.ServerStorage.DecorShowcase:Clone()).Build()
-- Fungi, stones, decor, ruins and cliffs sit south of spawn (from Z = 450), mountains north (from Z = -450).
-- Each Model = one MeshPart (anchored, collidable). Labels live in DecorShowcase.Labels and only point at the parts,
-- so a model dragged into World carries no label. Front of wall pieces = LookVector (-Z), towards spawn.
-- Vault: "Decor & Terrain Kit (low poly)". (The sync keeps the Studio-made DecorKit: $ignoreUnknownInstances in default.project.json)
local SS = game:GetService("ServerStorage")

local M = {}

local BASE_Y = 30           -- studs above the sea surface (WATER_LEVEL = 0)
local GAP = 16
local C = Color3.fromRGB

-- category by name prefix, in layout order; wide = full map width (huge pieces)
local CATEGORIES = {
	{ name = "Fungi", prefixes = { "Fungus_" }, north = false },
	{ name = "Stones", prefixes = { "Stone_" }, north = false },
	{ name = "Decor", prefixes = { "Shipwreck_", "Dock_", "GlowFrill_" }, north = false },
	{ name = "Ruins", prefixes = { "Ruin_" }, north = false },
	{ name = "Cliffs", prefixes = { "Cliff_" }, north = false, wide = true },
	{ name = "Mountains", prefixes = { "Mountain_" }, north = true, wide = true },
}
-- tinted pieces (grey value ramps): give them a showcase colour; the user can recolour freely
local PROPS: { [string]: { [string]: any } } = {
	GlowFrill_1 = { Material = Enum.Material.Neon, Color = C(80, 150, 255) },
	GlowFrill_2 = { Material = Enum.Material.Neon, Color = C(110, 120, 255) },
	GlowFrill_3 = { Material = Enum.Material.Neon, Color = C(70, 200, 255) },
	Fungus_Stalks_Tint = { Material = Enum.Material.Neon, Color = C(90, 230, 210) },
	Fungus_Coral = { Color = C(250, 200, 170) },
}

local function label(parent: Instance, adornee: BasePart, text: string, size: number, color: Color3)
	local bb = Instance.new("BillboardGui")
	bb.Name = adornee.Name .. "_Label"
	bb.Adornee = adornee
	bb.Size = UDim2.fromScale(size, size * 0.2)   -- studs: scales with distance like a sign
	bb.StudsOffsetWorldSpace = Vector3.new(0, adornee.Size.Y / 2 + size * 0.15, 0)
	bb.MaxDistance = 2500
	bb.LightInfluence = 0
	local t = Instance.new("TextLabel")
	t.Size = UDim2.fromScale(1, 1)
	t.BackgroundTransparency = 1
	t.Text = text
	t.TextScaled = true
	t.Font = Enum.Font.GothamBold
	t.TextColor3 = color
	t.TextStrokeTransparency = 0.3
	t.Parent = bb
	bb.Parent = parent
end

local function categoryOf(name: string): number?
	for i, cat in CATEGORIES do
		for _, p in cat.prefixes do
			if name:sub(1, #p) == p then return i end
		end
	end
	return nil
end

function M.Build(): string
	local kit = SS:WaitForChild("DecorKit")
	local old = workspace:FindFirstChild("DecorShowcase")
	if old then old:Destroy() end
	local root = Instance.new("Folder")
	root.Name = "DecorShowcase"
	local labels = Instance.new("Folder")
	labels.Name = "Labels"
	local byCat: { { BasePart } } = {}
	for i in CATEGORIES do byCat[i] = {} end
	for _, p in kit:GetChildren() do
		local i = p:IsA("BasePart") and categoryOf(p.Name)
		if i then table.insert(byCat[i], p) end
	end
	local count = 0
	local southZ, northZ = 450, -450
	for i, cat in CATEGORIES do
		local list = byCat[i]
		table.sort(list, function(a, b) return a.Name < b.Name end)
		local folder = Instance.new("Folder")
		folder.Name = cat.name
		folder.Parent = root
		local x0, width = -1400, 3000
		if cat.wide then x0, width = -2300, 4600 end
		local dir = cat.north and -1 or 1
		local z = cat.north and northZ or southZ
		local x, rowDepth = x0, 0
		local sign = Instance.new("Part")
		sign.Name = cat.name .. "_Sign"
		sign.Anchored, sign.CanCollide, sign.CanQuery, sign.CanTouch = true, false, false, false
		sign.Transparency = 1
		sign.Size = Vector3.one
		sign.Position = Vector3.new(x0 - 60, BASE_Y + 10, z + dir * 40)
		sign.Parent = labels
		label(labels, sign, string.upper(cat.name) .. " (" .. #list .. ")", 120, C(255, 220, 120))
		for _, tpl in list do
			local p = tpl:Clone()
			local w, d = p.Size.X, p.Size.Z
			if x + w > x0 + width then   -- wrap to the next row (away from the islands)
				x = x0
				z += dir * (rowDepth + GAP * 2)
				rowDepth = 0
			end
			p.CFrame = CFrame.new(x + w / 2, BASE_Y + p.Size.Y / 2, z + dir * d / 2)
			p.Anchored = true
			p.CanCollide, p.CanQuery, p.CanTouch = true, true, false
			p.CastShadow = cat.name ~= "Fungi"
			for k, v in PROPS[p.Name] or {} do (p :: any)[k] = v end
			local model = Instance.new("Model")
			model.Name = p.Name
			p.Parent = model
			model.PrimaryPart = p
			model.Parent = folder
			label(labels, p, string.format("%s  (%.0f x %.0f x %.0f)", p.Name, p.Size.X, p.Size.Y, p.Size.Z),
				math.clamp(w * 0.9, 8, 160), Color3.new(1, 1, 1))
			x += w + GAP
			rowDepth = math.max(rowDepth, d)
			count += 1
		end
		if cat.north then northZ = z - rowDepth - GAP * 6 else southZ = z + rowDepth + GAP * 6 end
	end
	labels.Parent = root
	root.Parent = workspace
	return string.format("%d models; south rows to Z %.0f, north rows to Z %.0f", count, southZ, northZ)
end

return M
