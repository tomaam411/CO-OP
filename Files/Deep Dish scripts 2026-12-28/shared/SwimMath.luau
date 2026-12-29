--!strict
-- SwimMath: the pure maths of NeutralBuoyancy (client swim controller): easing that is the same at any frame rate, the
-- speed cap, when you are in or out of the water, and how the float follows a wave.
local SwimMath = {}

SwimMath.MAX_SPEED = 60       -- nothing moves a swimmer faster (a bite's shove is 40 at most)
SwimMath.ENTRY_SPEED = 50     -- a fall is cut to this at the surface (it then dips about 6 studs)
SwimMath.VERTICAL_SPEED = 14
SwimMath.SURFACE_RATE = 8     -- 1/s, how fast the float takes up its speed
SwimMath.WAVE_MAX = 30        -- studs/s of rising or sinking sea the float follows
SwimMath.ENTER_DEPTH = 0.8    -- root this far under the surface = in the water...
SwimMath.LEAVE_ABOVE = 2.5    -- ...and out again only this far above it, so a falling wave never drops you
SwimMath.LOOK_FROM = 0.4      -- looking up / down steeper than this (sin of the pitch, ~24 deg) steers a dive

-- works for numbers and Vector3s
function SwimMath.Ease(cur: any, target: any, rate: number, dt: number): any
	return cur + (target - cur) * (1 - math.exp(-rate * dt))
end

function SwimMath.Cap(v: Vector3, max: number): Vector3
	if v ~= v then return Vector3.zero end
	return v.Magnitude > max and v.Unit * max or v
end

-- above = root height over the surface; grounded = standing or about to stand
function SwimMath.InWater(was: boolean, above: number, grounded: boolean): boolean
	if grounded then return false end
	if was then return above <= SwimMath.LEAVE_ABOVE end
	return above < -SwimMath.ENTER_DEPTH
end

-- vertical speed that brings the root to floatY while the sea itself moves at waveVy
function SwimMath.FloatVy(y: number, floatY: number, waveVy: number): number
	return waveVy + math.clamp((floatY - y) * 4, -SwimMath.VERTICAL_SPEED, SwimMath.VERTICAL_SPEED)
end

-- -1..1: how much swimming forward (0..1) also dives or rises for the camera's look.Y
function SwimMath.LookRise(lookY: number, forward: number): number
	local k = math.clamp((math.abs(lookY) - SwimMath.LOOK_FROM) / 0.5, 0, 1)
	return math.sign(lookY) * k * math.max(forward, 0)
end

-- self-check
do
	local M = SwimMath
	local ends: { number } = {}
	for _, fps in { 15, 60, 240 } do
		local dt = 1 / fps
		-- the same glide at every frame rate
		local v = 12
		for _ = 1, fps do v = M.Ease(v, 0, 3, dt) end
		assert(math.abs(v - 12 * math.exp(-3)) < 1e-6, "SwimMath: easing depends on the frame rate")
		-- a fall into a storm swell: dips, comes up, stays on the wave, and is in the water the whole time
		local function sea(t: number): number return 6 * math.sin(t * 1.2) end
		local y, vy, wave, prev, was, flips, low, off = -0.9, -M.ENTRY_SPEED, 0, sea(0), false, 0, 0, 0
		for i = 1, fps * 12 do
			local t = i * dt
			local s = sea(t)
			wave = M.Ease(wave, math.clamp((s - prev) / dt, -M.WAVE_MAX, M.WAVE_MAX), 12, dt)
			prev = s
			local now = M.InWater(was, y - s, false)
			if now ~= was then flips += 1 end
			was = now
			vy = M.Ease(vy, M.FloatVy(y, s - 1.7, wave), M.SURFACE_RATE, dt)
			y += vy * dt
			low = math.min(low, y - s)
			if t > 4 then off = math.max(off, math.abs(y - (s - 1.7))) end
		end
		assert(flips == 1, "SwimMath: in and out of the water flickers")
		assert(low > -8, "SwimMath: a fall goes too deep")
		assert(off < 1.2, "SwimMath: the float loses the wave")
		table.insert(ends, y)
	end
	assert(math.abs(ends[1] - ends[3]) < 1 and math.abs(ends[2] - ends[3]) < 0.3, "SwimMath: the float depends on the frame rate")
	assert(M.Cap(Vector3.new(0, 900, 0), 60).Magnitude < 60.01 and M.Cap(Vector3.new(0, 0 / 0, 0), 60) == Vector3.zero, "SwimMath: the speed cap leaks")
	assert(not M.InWater(true, -3, true) and M.InWater(true, 2, false) and not M.InWater(false, 2, false), "SwimMath: water hysteresis")
	assert(M.LookRise(-0.3, 1) == 0 and M.LookRise(-0.95, 1) == -1 and M.LookRise(0.95, -1) == 0, "SwimMath: look steering")
end

return SwimMath
