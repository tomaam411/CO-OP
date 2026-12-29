--!strict
-- FishCard: a fish drawn on a tile, shared by the hotbar / bag (FishBag) and the boat's fish storage (BoatStorage): the real
-- model, its mutation's moving name above, weight, rarity dot and padlock; and the bag's three sorts. Client only.
-- `t` is the fish's Tool, or any Instance with the same name and attributes (FishingData.buildTool).
local RunService = game:GetService("RunService")
local GuiService = game:GetService("GuiService")
local RS = game:GetService("ReplicatedStorage")

local UI = require(RS:WaitForChild("UITheme")) :: any
local Rarity = require(RS:WaitForChild("Rarity")) :: any
local FishBuilder = require(RS:WaitForChild("FishBuilder")) :: any
local Mutations = require(RS:WaitForChild("Mutations")) :: any
local MutationLook = require(RS:WaitForChild("MutationLook")) :: any
local Auras = require(RS:WaitForChild("MutationAura")) :: any
local C = UI.Color
local new = UI.New

local M = {}

M.Sort = {
	Heaviest = function(t) return (tonumber(t:GetAttribute("Weight")) or -1) end,
	Rarest = function(t) return t:GetAttribute("FishId") and Rarity.Get(t:GetAttribute("Rarity")).Rank * 1e15 + math.min(tonumber(t:GetAttribute("Odds")) or 0, 1e14) or -1 end,
	Newest = function(t) return (tonumber(t:GetAttribute("CaughtAt")) or -1) end,
} :: { [string]: (Instance) -> number }

-- ---------------------------------------------------------------- a mutation's name in its own colours (MutationAura), moving
local SWEEP, FLOW, FLASH = 1, 2, 3   -- a glint passes over it (metal, ice, gems) / its two colours wander / two quick flashes
local MOVE = { Toxic = FLOW, Shadow = FLOW, Magma = FLOW, Celestial = FLOW, Rainbow = FLOW, Prismatic = FLOW, Glowing = FLOW, Corrupted = FLOW,
	Coralborn = FLOW, Blossom = FLOW, Starfallen = FLOW, Electric = FLASH, Stormbound = FLASH }
local RAINBOW = ColorSequence.new({ ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 122, 122)), ColorSequenceKeypoint.new(0.25, Color3.fromRGB(255, 205, 100)),
	ColorSequenceKeypoint.new(0.5, Color3.fromRGB(135, 232, 130)), ColorSequenceKeypoint.new(0.75, Color3.fromRGB(120, 200, 255)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(205, 150, 255)) })
local moving: { [UIGradient]: number } = {}

-- "Toxic", "Shiny Toxic" (an appraisal's Shiny stays on top of a mutation), or nil; and the id its colours come from
function M.Mutation(tool: Instance): (string?, string?)
	local mu = Mutations.Get(tool:GetAttribute("Variant"))
	if tool:GetAttribute("Shiny") == true and not (mu and mu.Id == "Shiny") then
		return mu and "Shiny " .. mu.Name or "Shiny", mu and mu.Id or "Shiny"
	end
	return mu and mu.Name, mu and mu.Id
end
local function readable(c: Color3): Color3   -- Shadow's violet is nearly black: lift it off the dark tiles
	local lum = 0.299 * c.R + 0.587 * c.G + 0.114 * c.B
	return lum < 0.5 and c:Lerp(Color3.new(1, 1, 1), (0.5 - lum) / (1 - lum)) or c
end
local function mutationTag(b: GuiObject, words: string, id: string, TILE: number, SMALL: number)
	local l = UI.Label(b, words, SMALL, Color3.new(1, 1, 1), UI.Font.Label, { Name = "Mutation", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 0, -1),
		Size = UDim2.fromOffset(TILE + 4, SMALL), TextXAlignment = Enum.TextXAlignment.Center, TextScaled = true, ZIndex = 2 })
	new("UITextSizeConstraint", l, { MaxTextSize = SMALL })
	new("UIStroke", l, { Color = C.well, Thickness = 1.5, Transparency = 0.25 })
	local a, move = Auras[id], MOVE[id] or SWEEP
	local seq = RAINBOW
	if id ~= "Rainbow" then
		local base, high = readable(a and a.Color or C.cream), readable(a and a.Finish or C.cream)
		if move ~= FLOW then high = high:Lerp(Color3.new(1, 1, 1), 0.7) end
		if id == "Shiny" then base = Color3.new(base.R ^ 3, base.G ^ 3, base.B ^ 3) end   -- nearly white: deepened, or the glint would not show
		local w = move == FLOW and 0.45 or 0.16
		seq = ColorSequence.new({ ColorSequenceKeypoint.new(0, base), ColorSequenceKeypoint.new(0.5 - w, base), ColorSequenceKeypoint.new(0.5, high),
			ColorSequenceKeypoint.new(0.5 + w, base), ColorSequenceKeypoint.new(1, base) })
	end
	local g = new("UIGradient", l, { Color = seq, Rotation = move == FLOW and 0 or 20 })
	moving[g] = move
	g.Destroying:Connect(function() moving[g] = nil end)
end
RunService.Heartbeat:Connect(function()
	if GuiService.ReducedMotionEnabled then return end
	local t = os.clock()
	for g, move in moving do
		local x = if move == FLOW then 0.45 * math.sin(t * 1.3)
			elseif move == FLASH then (if t % 2.4 < 0.7 then -0.7 + 1.4 * (t % 0.35) / 0.35 else 0.7)
			else -0.7 + 1.4 * math.min(t % 2.8 / 0.9, 1)
		g.Offset = Vector2.new(x, 0)
	end
end)

-- draws fish `t` on the tile b (size px square, text drawn at `small` px); its mutation's name stands above the tile
function M.Draw(b: GuiObject, t: Instance, size: number, small: number)
	local model = FishBuilder.Get(t:GetAttribute("Species"))
	if model then
		local _, box = model:GetBoundingBox()
		MutationLook.Apply(model, t:GetAttribute("Variant"), math.max(box.X, box.Y, box.Z), true, false, t:GetAttribute("Shiny") == true)
		UI.Picture(b, model, "fish", { Name = "Icon", AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 5),
			Size = UDim2.fromOffset(size - 8, size - 12 - small), ZIndex = 1 })
	end
	local words, id = M.Mutation(t)
	if words and id then mutationTag(b, Mutations.Get(id).Name, id, size, small) end   -- ("Shiny Toxic" would shrink to nothing: its full name is in the name line)
	local dot = new("Frame", b, { Name = "Rarity", BackgroundColor3 = Rarity.Get(t:GetAttribute("Rarity")).Color, AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -6, 0, 6), Size = UDim2.fromOffset(8, 8), ZIndex = 2 })
	new("UICorner", dot, { CornerRadius = UDim.new(1, 0) })
	-- its padlock, in the left corner (under the slot number)
	local lock = new("Frame", b, { Name = "Lock", BackgroundTransparency = 1, Position = UDim2.fromOffset(4, 5), Size = UDim2.fromOffset(12, 12), ZIndex = 3 })
	local shackle = new("Frame", lock, { BackgroundTransparency = 1, Position = UDim2.fromOffset(4, 2), Size = UDim2.fromOffset(4, 6) })
	new("UICorner", shackle, { CornerRadius = UDim.new(0.5, 0) })
	UI.Stroke(shackle, C.cream, 0, 1.5)
	new("UICorner", new("Frame", lock, { BackgroundColor3 = C.cream, Position = UDim2.fromOffset(1, 5), Size = UDim2.fromOffset(10, 7) }), { CornerRadius = UDim.new(0, 1) })
	local function mark() lock.Visible = t:GetAttribute("Lock") == true end
	mark()
	local conn = t:GetAttributeChangedSignal("Lock"):Connect(mark)
	b.Destroying:Connect(function() conn:Disconnect() end)
	local kg = t:GetAttribute("Weight")
	if typeof(kg) == "number" then   -- (no decimals from 100 kg)
		UI.Label(b, string.format(kg >= 100 and "%.0f kg" or "%.2f kg", kg), small, C.cream, UI.Font.Label, {
			AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 0, 1, -3), Size = UDim2.new(1, 0, 0, small),
			TextXAlignment = Enum.TextXAlignment.Center, ZIndex = 2, TextStrokeColor3 = C.well, TextStrokeTransparency = 0.4 })
	end
end

return M
