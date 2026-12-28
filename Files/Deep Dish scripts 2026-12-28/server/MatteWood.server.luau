--!strict
-- MatteWood (2026-12-12, the user: every board shone "as if polished", then "Ano, i tam": the house rooms and the outdoor
-- wood too). SmoothPlastic is Roblox's glossiest material and EnvironmentSpecularScale 0 does not touch the highlights of
-- the sun and the lamps. A MaterialVariant on SmoothPlastic with NO maps renders matte and keeps the meshes' baked vertex
-- colours and Color tints (checked in Studio on a plain Part and on a vertex-coloured room mesh); no upload, replicated.
-- Which meshes: the wood groups from the 12-12 map inventory (vault "Cooking Visuals - Tavern Overhaul"). Mixed meshes
-- (rock, cloth, iron baked in with the wood) go matte too: nothing in them needs to shine. Glass, Pane, Glow, Steel_,
-- ice and water are never matched, and only SmoothPlastic parts change (Neon/Glass/Ice keep their look).
local MaterialService = game:GetService("MaterialService")

local VARIANT = "MatteWood"
if not MaterialService:FindFirstChild(VARIANT) then   -- the place may predate it (the project file adds it too)
	local v = Instance.new("MaterialVariant")
	v.Name, v.BaseMaterial = VARIANT, Enum.Material.SmoothPlastic
	v.Parent = MaterialService
end

-- by name, inside the island / building / market / landmark / restaurant-room folders
local NAMED = { "^Deck_", "^Props", "^Room_H", "^S4[012]$", "^W%d+$", "^Leaf%d+$", "^Kit_", "^S9", "^Shipwreck_", "^WreckRib",
	"^Market_Deck$", "^Market_Raft$", "^Market_Frame$", "^Market_Roof$", "^Market_Counter$", "^Market_Props$" }

-- the wooden boats (2026-12-12, "Ano, přidej"): only these parts; GiltLaunch stays glossy (varnished mahogany on purpose),
-- the fibreglass / aluminium boats with teak trim keep their gel-coat shine, anchors and oarlocks are Metal anyway
local BOATS: { [string]: { [string]: boolean } } = {
	StarterRowboat = { Hull = true, Deck = true, Trim = true, Oar_Port = true, Oar_Starboard = true, Oar_Port_Leather = true, Oar_Starboard_Leather = true },
	SailSkiff = { Hull = true, Mast = true, Sail = true, Oar_Port = true, Oar_Starboard = true },
	CrabSmack = { Hull = true, Wheel = true },
}
-- the kiosks are unnamed Parts (KioskBuilder), so the whole model goes matte except its brass (the scale, the coins)
local KIOSKS = { AppraiserDesk = true, RockKiosk = true }
local BRASS = Color3.fromRGB(204, 164, 86)
local KIT = { CuttingBoard = true, PepperMill = true, Tray = true }   -- the cooking kit's wood (cloned into the rooms)

local function inKiosk(p: Instance): boolean
	local m = p:FindFirstAncestorWhichIsA("Model")
	while m do
		if KIOSKS[m.Name] then return true end
		m = m:FindFirstAncestorWhichIsA("Model")
	end
	return false
end

local function boatWood(p: BasePart): boolean
	local m = p:FindFirstAncestorWhichIsA("Model")
	while m do
		local set = BOATS[m.Name] or BOATS[(m:GetAttribute("BoatId") :: any) or ""]
		if set then return set[p.Name] == true end
		m = m:FindFirstAncestorWhichIsA("Model")
	end
	return false
end

-- mode: "named" (NAMED patterns + kiosks), "whole" (every opaque SmoothPlastic Part; the rod stalls' preview rods are
-- MeshParts and keep their look), "boat", "kit"
local function wants(p: BasePart, mode: string): boolean
	if p.Material ~= Enum.Material.SmoothPlastic or p.MaterialVariant == VARIANT then return false end
	if mode == "boat" then return boatWood(p) end
	if mode == "kit" then return KIT[p.Name] == true end
	if mode == "whole" or inKiosk(p) then
		if p:IsA("MeshPart") and p:FindFirstAncestor("Rod") then return false end
		return p.Transparency < 0.05 and p.Color ~= BRASS
	end
	for _, pat in NAMED do
		if p.Name:match(pat) then return true end
	end
	return false
end

local function watch(root: Instance, mode: string)
	local function try(d: Instance)
		if d:IsA("BasePart") and wants(d, mode) then d.MaterialVariant = VARIANT end
	end
	for _, d in root:GetDescendants() do try(d) end
	root.DescendantAdded:Connect(try)   -- rooms, stalls, boards, kiosks and boats built or spawned at runtime
end

local function hook(parent: Instance, name: string, mode: string)
	task.spawn(function()
		local f = parent:WaitForChild(name, 60)
		if f then watch(f, mode) end
	end)
end

local world = workspace:WaitForChild("World", 60)
if world then
	for _, n in { "Islands", "Buildings", "FishMarket" } do hook(world, n, "named") end
	task.spawn(function()
		local map = world:WaitForChild("MapV5", 60)
		if map then hook(map, "Landmarks", "named") end
	end)
	hook(world, "RodStalls", "whole")
	hook(world, "QuestBoards", "whole")
end
hook(workspace, "Interiors", "named")
hook(workspace, "HangoutProps", "whole")
-- boats: the templates (clones inherit), the shop previews and anything spawned; the cooking kit before it is cloned
hook(game:GetService("ServerStorage"), "BoatTemplates", "boat")
task.spawn(function()
	local boats = game:GetService("ReplicatedStorage"):WaitForChild("Boats", 60)
	if boats then hook(boats, "Previews", "boat") end
end)
hook(workspace, "Boats", "boat")
hook(game:GetService("ReplicatedStorage"), "CookingKit", "kit")
