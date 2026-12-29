--!strict
-- WeatherIcons (2026-12-29): the thin white glyphs of the sky row over the level (EconomyHUD) and the sail buttons
-- (BoatClient), all in one picture: 128 px cells, 4 across.
local M = {}
M.Image = "rbxassetid://98733926610062"
local ORDER = { "sun", "moon", "halfsun", "cloud", "clouds", "rain", "drizzle", "bolt", "cyclone", "wind", "gale", "mist", "calm", "arrow",
	"smudge", "q", "e" }
local CELL = 128

-- the glyph of each weather; Sunny has none, the sun or the moon beside it says it
M.State = { Cloudy = "cloud", Overcast = "clouds", Rain = "rain", Drizzle = "drizzle", Thunder = "bolt", UltraStorm = "cyclone",
	Windy = "wind", Gale = "gale", Mist = "mist", Calm = "calm" } :: { [string]: string }

function M.Set(image: ImageLabel, name: string)
	local i = (table.find(ORDER, name) :: number) - 1
	image.ImageRectOffset = Vector2.new(i % 4, i // 4) * CELL
end

function M.New(parent: Instance, name: string, props: { [string]: any }): ImageLabel
	local image = Instance.new("ImageLabel")
	image.Name, image.BackgroundTransparency = name, 1
	image.Image, image.ImageRectSize = M.Image, Vector2.new(CELL, CELL)
	for k, v in props do (image :: any)[k] = v end
	M.Set(image, name)
	image.Parent = parent
	return image
end

for state in (require(script.Parent:WaitForChild("WeatherConfig")) :: any).States do
	if state ~= "Sunny" and not M.State[state] then warn("WeatherIcons: no icon for " .. state) end
end
for _, name in M.State do assert(table.find(ORDER, name), "WeatherIcons: " .. name) end

return M
