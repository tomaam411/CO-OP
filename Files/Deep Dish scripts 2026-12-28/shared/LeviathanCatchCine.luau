--!strict
-- LeviathanCatchCine: the 30 s v1 Leviathan catch cinematic as baked data (assets/blender/leviathan_catch_v1_bake.py,
-- from leviathan_catch_gen_v1_30s.py.bak). Played by client/LeviathanCatchCine for the catcher after a landing.
-- Load() merges Data1..N (each { { channel, first index, values } }) into flat number arrays:
--   Ch.Camera / Boat / Lev  30 fps, 6 per frame (position + rotation vector, stage space; Boat = the Sail Skiff's Root)
--   Ch.Fov / Flash          30 fps, 1 per frame (horizontal field of view in degrees; lightning 0..1)
--   Ch.Line                 30 fps, 9 per frame (rod tip, sag, water entry; stage space)
--   Ch.Angler / Rod         30 fps for Meta.AnglerFrames, 36 / 18 per frame (6 R6 parts / 3 rod pieces, boat space)
--   Bones[name]             15 fps from Meta.LevFrom, 3 per frame (FishRigClips rotation vectors)
-- Stage = the Blender world: the skiff's centre at sea level, bow -Z, starboard +X.
local M = {}
local cache: any = nil

function M.Load(): any
	if cache then return cache end
	local ch: { [string]: { number } } = {}
	local i = 1
	while true do
		local mod = script:FindFirstChild("Data" .. i)
		if not mod then break end
		for _, e in require(mod) :: any do
			local arr = ch[e[1]] or {}
			ch[e[1]] = arr
			table.move(e[3], 1, #e[3], e[2], arr)
		end
		i += 1
	end
	local bones: { [string]: { number } } = {}
	for k, v in ch do
		if k:sub(1, 5) == "Bone:" then bones[k:sub(6)] = v end
	end
	local meta = require(script:WaitForChild("Meta")) :: any
	assert(#ch.Camera == meta.Frames * 6 and #ch.Angler == meta.AnglerFrames * 36, "LeviathanCatchCine: data incomplete")
	cache = { Meta = meta, Ch = ch, Bones = bones }
	return cache
end

return M
