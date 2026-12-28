--!strict
-- FlatClouds: standalone anime clouds as FLAT polygon geometry (user brief 2026-12-12: "delete the spiral, keep only the
-- clouds": individual procedural clouds, no images, no textures, no spheres; each cloud its own Model of irregular
-- flat surfaces in layers; at least 8 variations; spread over the sky, never a ring).
-- Pure geometry, no instances: Build() returns every cloud with its triangle meshes, its place in the sky and its
-- motion numbers. AnimeSky makes one Model per cloud and one MeshPart per mesh.
--
-- FRAME. A cloud is drawn in its own frame, in degrees: x right, y up, the origin at its base centre. A point (x, y)
-- on a shell of radius r is proj(x, y, r) in part space: -Z toward the frame's origin, +X right, +Y up. Every shell
-- is centred on the camera, so each sheet faces the viewer: flat sheets, no thickness.
--
-- SHAPES. A cloud is a few ROWS of mounds; a row is a centre-line with a half-width. Each row is drawn as STROKES:
-- flat polygons along the line with billowed edges and round ends:
--   body   (slot 0) the whole row, light on top and softly darker toward the cloud's base
--   puffs  (slot 2) smaller heaps over it: bright on top, and at the bottom exactly the body's own shade there, so a puff
--          grows out of the cloud and leaves no line under itself
-- (2026-12-28, the user: "weird lines below them, weirdly meshed together": the larger blue-grey silhouette behind each
-- cloud, the folds under the puffs and the randomly toned facets are gone.)
-- Seven KINDS of cloud put rows together in their own way (the recipes below); every cloud has its own seed.
--
-- DEPTH. Painter's order by shell radius: a nearer shell hides a farther one, so no sorting and no see-through.
-- A flat facet's middle sits nearer the camera than its corners (by r * (1 - cos half-diagonal)), so the order only
-- holds while facets stay small: Build() asserts the longest facet edge against MAX_EDGE. Clouds stand on four
-- BANDS of shells (far, high, middle, near), each with its own slots: clouds of different bands may cross, clouds
-- of one band drift at one speed and Build() asserts that they never touch.
--
-- Strokes of one slot that overlap stand on different STEPS inside it, each new one nearer (stroke()), so no two sheets
-- ever share a depth.
--
-- COLOUR. The shade runs smoothly over a cloud (0 = lit .. 1 = its shadow colour) and is cut into TONES even steps along
-- its own contours, never along the facets. A mesh holds one tone of a cloud, so the client colours a mesh with one
-- Color3 and the tones follow the hour exactly (multiplying vertex colours would not: Neon is far from linear,
-- SkyPalette.NeonIn).
local M = {}

M.R = 945            -- studs: the back shell (SkyDome is 1000 at the horizon, 900 at the zenith)
M.SLOT = 9           -- studs between depth slots
M.STEP = 0.9         -- studs between strokes inside a slot
M.MAX_EDGE = 7       -- degrees: longest facet edge; its sag is 945 * (1 - cos 3.5 deg) = 1.8 studs
M.SEA = 1            -- degrees: nothing may reach under this elevation (the sea is see-through near the camera)
M.TOP = 66           -- degrees: no cloud reaches higher (the dome is nearer than the shells up there)
M.SEED = 20261212

M.TONES = 7          -- steps of shade from lit to shadow

-- bands, back to front. slot0 = first depth slot; speed = drift round the sky in degrees per second (the whole band
-- turns as one, so its clouds keep their gaps); tilt / tiltAz = the band turns about an axis leaning this many degrees
-- toward that compass direction, so each band drifts in its own slightly different direction and its clouds slowly
-- rise and sink on the way; swayAz / swayEl = each cloud's own small wander (degrees); el0 .. el1 = where a cloud's
-- base may stand. The FAR clouds are enormous and so far off that they only sway.
M.FAR, M.HIGH, M.MIDDLE, M.NEAR = 1, 2, 3, 4
export type Band = {slot0: number, speed: number, tilt: number, tiltAz: number, swayAz: number, swayEl: number, el0: number, el1: number}
local BANDS: {Band} = {
	{slot0 = 0, speed = 0, tilt = 0, tiltAz = 0, swayAz = 0.9, swayEl = 0.22, el0 = 0, el1 = 0},
	{slot0 = 5, speed = 0.03, tilt = 2.5, tiltAz = 200, swayAz = 1.2, swayEl = 0.4, el0 = 38, el1 = 58},
	{slot0 = 7, speed = 0.07, tilt = 3, tiltAz = 60, swayAz = 1.3, swayEl = 0.5, el0 = 10, el1 = 34},
	{slot0 = 12, speed = 0.12, tilt = 4, tiltAz = 310, swayAz = 1.3, swayEl = 0.5, el0 = 27, el1 = 52},
}
M.BANDS = BANDS
-- A far cloud keeps this far (plus its own half-width) from every gate: the directions where the sun and the moon
-- rise and set, so a low sun is never walled in by a horizon bank.
M.GATE = 11
-- the cloud cover at which a cloud starts to show (0 = always) and how much more cover brings it in fully. The
-- steady weathers sit at 0.4 (Sunny), 0.58 (Windy) and 0.72 (Cloudy): none inside a window, so a cloud is only
-- half see-through while the weather changes.
local NEED = {0, 0, 0.44, 0, 0.62, 0, 0.44, 0, 0.62}
M.NEED_FADE = {[0.44] = 0.1, [0.62] = 0.07}

export type Mesh = {tone: number, verts: {Vector3}, tris: {number}}
export type Cloud = {
	id: number, kind: string, band: number,
	az: number, el: number,            -- degrees: where its base centre stands in its band (azimuth before the band's drift, elevation)
	swayAz: number, swayEl: number, rate: number, phase: number,   -- its own slow wander (degrees, radians per second)
	need: number, fade: number,        -- cloud cover at which it starts to show, and the width of that fade
	span: number, top: number, low: number,   -- half-width, top and bottom of its outline in its own frame (degrees)
	cool: number, warm: number,        -- its own colour: 0..1 toward the shadow blue / toward the sun's glow
	shade: number,                     -- how much of the light it takes when it stands in front of the sun (a wisp little)
	meshes: {Mesh},
	mask: {[number]: boolean},         -- where its white body is, in MASK-degree cells of its frame (M.Covers)
}

local DS = 0.25   -- degrees between centre-line samples
local LOBE = {{0.1, 0.55}, {0.3, 0.9}, {0.52, 1}, {0.74, 0.86}, {0.92, 0.45}}   -- a billow's outline: {along, height}
type Line = {x: {number}, y: {number}, nx: {number}, ny: {number}, w: {number}, len: number, n: number}

-- Catmull-Rom through the points {x, y, half-width}, resampled every DS of arc. The normal is on the LEFT of the way
-- the line runs: list a row left to right and its normal points up.
local function sample(P: {{number}}): Line
	local n = #P
	local dense: {{number}} = {}
	for i = 1, n - 1 do
		local p0, p1, p2, p3 = P[math.max(i - 1, 1)], P[i], P[i + 1], P[math.min(i + 2, n)]
		for k = 0, 23 do
			local t = k / 24
			local t2, t3 = t * t, t * t * t
			local q = {}
			for c = 1, 3 do
				q[c] = 0.5 * (2 * p1[c] + (p2[c] - p0[c]) * t + (2 * p0[c] - 5 * p1[c] + 4 * p2[c] - p3[c]) * t2
					+ (3 * p1[c] - p0[c] - 3 * p2[c] + p3[c]) * t3)
			end
			table.insert(dense, q)
		end
	end
	table.insert(dense, {P[n][1], P[n][2], P[n][3]})
	local L: Line = {x = {}, y = {}, nx = {}, ny = {}, w = {}, len = 0, n = 0}
	local need = 0   -- arc still to walk before the next sample
	for i = 1, #dense - 1 do
		local a, b = dense[i], dense[i + 1]
		local seg = math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2)
		while need <= seg do
			local t = seg > 0 and need / seg or 0
			table.insert(L.x, a[1] + (b[1] - a[1]) * t)
			table.insert(L.y, a[2] + (b[2] - a[2]) * t)
			table.insert(L.w, math.max(a[3] + (b[3] - a[3]) * t, 0.05))
			need += DS
		end
		need -= seg
	end
	L.n = #L.x
	assert(L.n >= 8, "FlatClouds: a row is too short")
	L.len = (L.n - 1) * DS
	for i = 1, L.n do
		local a, b = math.max(i - 1, 1), math.min(i + 1, L.n)
		local tx, ty = L.x[b] - L.x[a], L.y[b] - L.y[a]
		local m = math.sqrt(tx * tx + ty * ty)
		L.nx[i], L.ny[i] = -ty / m, tx / m
	end
	return L
end

-- the centre-line at arc s: x, y, normal, half-width
local function at(L: Line, s: number): (number, number, number, number, number)
	local f = math.clamp(s / DS, 0, L.n - 1.0001) + 1
	local i = math.floor(f)
	local t = f - i
	local j = i + 1
	return L.x[i] + (L.x[j] - L.x[i]) * t, L.y[i] + (L.y[j] - L.y[i]) * t, L.nx[i] + (L.nx[j] - L.nx[i]) * t,
		L.ny[i] + (L.ny[j] - L.ny[i]) * t, L.w[i] + (L.w[j] - L.w[i]) * t
end

local function proj(x: number, y: number, r: number): Vector3
	local d = math.sqrt(x * x + y * y)
	if d < 1e-6 then return Vector3.new(0, 0, -r) end
	local a = math.rad(d)
	local s = math.sin(a) / d
	return Vector3.new(x * s * r, y * s * r, -math.cos(a) * r)
end
M.Proj = proj
-- the other way: a direction in a cloud's part space -> (x, y) of its frame
local function unproj(v: Vector3): (number, number)
	local s = math.sqrt(v.X * v.X + v.Y * v.Y)
	if s < 1e-6 then return 0, 0 end
	local d = math.deg(math.acos(math.clamp(-v.Z, -1, 1))) / s
	return v.X * d, v.Y * d
end
M.Unproj = unproj
-- the direction `el` degrees up at compass azimuth `az`
local function dirOf(az: number, el: number): Vector3
	local a, e = math.rad(az), math.rad(el)
	local ce = math.cos(e)
	return Vector3.new(ce * math.sin(a), math.sin(e), ce * math.cos(a))
end
M.Dir = dirOf

-- one cloud while it is being drawn
type Box = {slot: number, step: number, x0: number, x1: number, y0: number, y1: number}
type Ctx = {rng: Random, r0: number, boxes: {Box}, tris: number, maxEdge: number, meshes: {[number]: Mesh}, list: {Mesh},
	sy: number?, sh: number, seed: number,   -- the shade runs from the height sy up over sh degrees (nil: across the row)
	mask: {[number]: boolean}, x0: number, x1: number, y0: number, y1: number}

local function meshOf(c: Ctx, tone: number): Mesh
	local m = c.meshes[tone]
	if not m then
		m = {tone = tone, verts = {}, tris = {}}
		c.meshes[tone] = m
		table.insert(c.list, m)
	end
	return m
end

-- the body's shade at (x, y); lat = where that is across its row, -1 (lower edge) .. 1
local function shadeAt(c: Ctx, x: number, y: number, lat: number): number
	local h = if c.sy then (y - c.sy) / c.sh else (lat + 1) / 2
	h += 0.3 * math.noise(x * 0.23, y * 0.3, c.seed)   -- the shade's contours wander: a level line would read as a stripe
	return 0.1 + 0.7 * (1 - math.clamp(h, 0, 1)) ^ 1.4
end

local MASK = 2   -- degrees: cell of a cloud's cover mask
local function maskKey(x: number, y: number): number
	return (math.floor(x / MASK) + 512) * 1024 + math.floor(y / MASK) + 512
end
-- how much of a light body at (x, y) of a cloud's frame its white body covers, 0..1: the centre and four points 3
-- degrees out (the sun's disc is about that big), so a cloud over half the disc counts half
function M.Covers(cloud: Cloud, x: number, y: number): number
	if math.abs(x) > cloud.span + 4 or y < cloud.low - 4 or y > cloud.top + 4 then return 0 end
	local n = 0
	for _, d in {{0, 0}, {3, 0}, {-3, 0}, {0, 3}, {0, -3}} do
		if cloud.mask[maskKey(x + d[1], y + d[2])] then n += 1 end
	end
	return n / 5
end

type StrokeOpt = {
	slot: number,
	s0: number, s1: number,       -- where along the row, as fractions of its length
	off: number, hw: number,      -- sideways offset (+ = the normal's side, up) and half-width, in row half-widths
	dl: number?,                  -- extra sideways offset in degrees
	hmin: number?, hmax: number?, -- limits of the half-width in degrees
	head: number, tail: number,   -- how much of the stroke its two round ends take
	out: number, inn: number,     -- edge relief on the upper / lower side: 0 smooth .. 1 full billows
	fine: number?,                -- smallest billow scale (small clouds get small billows)
}
type Poly = {s: {number}, l: {number}, id: number}

-- one stroke: a flat polygon along the row with round ends, shaded in contours
local function stroke(c: Ctx, L: Line, o: StrokeOpt)
	local rng = c.rng
	local s0, s1 = math.clamp(o.s0, 0, 1) * L.len, math.clamp(o.s1, 0, 1) * L.len
	local span = s1 - s0
	if span < 1.2 then return end
	local dl = o.dl or 0
	local function lat0(s: number): number
		local _, _, _, _, w = at(L, s)
		return o.off * w + dl
	end
	local function half(s: number): number
		local u = (s - s0) / span
		local _, _, _, _, w = at(L, s)
		local h = math.clamp(o.hw * w, o.hmin or 0, o.hmax or 99)
		-- square-root ends: round, never a spike
		return h * math.min(math.clamp(u / o.head, 0, 1), math.clamp((1 - u) / o.tail, 0, 1)) ^ 0.5
	end
	local hmax = 0
	for k = 1, 15 do hmax = math.max(hmax, half(s0 + span * k / 16)) end
	if hmax < 0.05 then return end
	local scale = math.clamp(hmax / 3, o.fine or 0.55, 1.25)   -- billows follow the stroke's size

	local nextId = 0
	local function edge(side: number, relief: number): Poly
		nextId += 1
		local ps, pl = {s0}, {lat0(s0)}
		local s = s0
		local function add(sv: number, hgt: number)
			local hb = half(sv)
			table.insert(ps, sv)
			table.insert(pl, lat0(sv) + side * (hb + hgt * math.min(1, hb / (0.55 * hmax))))
		end
		while true do
			local bw = relief <= 0 and rng:NextNumber(1.5, 2.6) * math.max(scale, 0.5)
				or (rng:NextNumber() < 0.4 and rng:NextNumber(3.6, 6.2) or rng:NextNumber(1.6, 3.2)) * scale   -- big and small mixed
			local room = s1 - 0.06 * hmax - s   -- (close to the end: a longer rest drew a pointed tip)
			if room < math.min(0.6, 0.25 * hmax) then break end
			bw = math.min(bw, room)   -- the last billow shrinks to fit: no long straight edge into the end
			if relief <= 0 then
				add(s + bw, 0)
			else
				-- a billow: a faceted arc of five points, then a small notch
				local bh = bw * rng:NextNumber(0.34, 0.52) * relief
				for _, f in LOBE do add(s + bw * f[1], bh * f[2] * rng:NextNumber(0.9, 1.1)) end
				add(s + bw, -bh * rng:NextNumber(0, 0.18))
			end
			s += bw
		end
		table.insert(ps, s1)
		table.insert(pl, lat0(s1))
		return {s = ps, l = pl, id = nextId}
	end
	local polys: {Poly} = {edge(1, o.out)}
	local K = math.clamp(math.floor(2 * hmax / 3), 1, 4)   -- inner columns: they carry the shade and keep the facets small
	for k = 1, K do
		nextId += 1
		local frac = 1 - 2 * k / (K + 1)
		local ps, pl = {s0}, {lat0(s0)}
		local s = s0 + rng:NextNumber(0.8, 1.6)
		while s < s1 - 0.5 do
			table.insert(ps, s)
			table.insert(pl, lat0(s) + (frac + rng:NextNumber(-0.12, 0.12)) * half(s))
			s += rng:NextNumber(2.2, 3.6)
		end
		table.insert(ps, s1)
		table.insert(pl, lat0(s1))
		table.insert(polys, {s = ps, l = pl, id = nextId})
	end
	table.insert(polys, edge(-1, o.inn))

	local pos2: {[number]: Vector2} = {}
	local shade: {[number]: number} = {}
	local box: Box = {slot = o.slot, step = 0, x0 = math.huge, x1 = -math.huge, y0 = math.huge, y1 = -math.huge}
	local function p2(P: Poly, i: number): (number, Vector2)
		local id = P.id * 4096 + i
		local v = pos2[id]
		if not v then
			local x, y, nx, ny = at(L, P.s[i])
			v = Vector2.new(x + nx * P.l[i], y + ny * P.l[i])
			pos2[id] = v
			local _, _, _, _, w = at(L, P.s[i])
			local t = shadeAt(c, v.X, v.Y, P.l[i] / w)
			if o.slot > 0 then   -- a puff: 0 at its lower edge .. 1 at its top
				local h = half(P.s[i])
				local up = h > 0.01 and math.clamp((P.l[i] - lat0(P.s[i])) / h * 0.5 + 0.5, 0, 1) or 0.5
				t *= 1 - up ^ 1.5
			end
			shade[id] = t
			box.x0, box.x1 = math.min(box.x0, v.X), math.max(box.x1, v.X)
			box.y0, box.y1 = math.min(box.y0, v.Y), math.max(box.y1, v.Y)
		end
		return id, v
	end
	for _, P in polys do
		for i = 1, #P.s do p2(P, i) end
	end
	-- its step inside the slot: in front of every stroke of this slot that it overlaps
	for _, q in c.boxes do
		if q.slot == o.slot and q.x0 < box.x1 + 0.2 and box.x0 < q.x1 + 0.2 and q.y0 < box.y1 + 0.2 and box.y0 < q.y1 + 0.2 then
			box.step = math.max(box.step, q.step + 1)
		end
	end
	assert(box.step * M.STEP < (o.slot == 0 and 2 or 3) * M.SLOT - 2, "FlatClouds: too many strokes overlap in one depth slot")
	table.insert(c.boxes, box)
	c.x0, c.x1, c.y0, c.y1 = math.min(c.x0, box.x0), math.max(c.x1, box.x1), math.min(c.y0, box.y0), math.max(c.y1, box.y1)
	local r = c.r0 - o.slot * M.SLOT - box.step * M.STEP
	local strips = #polys - 1
	local vid: {[number]: number} = {}   -- tone and place -> vertex index in that tone's mesh
	-- one facet, cut along the contours of its shade
	local function emit(P: Poly, i: number, Q: Poly, j: number, S: Poly, k: number)
		local ia, a = p2(P, i)
		local ib, b = p2(Q, j)
		local ic, cc = p2(S, k)
		if math.abs((b - a):Cross(cc - a)) < 0.004 then return end   -- the shared ends make empty triangles
		c.maxEdge = math.max(c.maxEdge, (b - a).Magnitude, (cc - b).Magnitude, (a - cc).Magnitude)
		if o.slot == 0 then
			-- the body is what hides the sun: mark its cells
			for _, v in {a, b, cc, (a + b + cc) / 3} do c.mask[maskKey(v.X, v.Y)] = true end
		end
		local p, t = {a, b, cc}, {shade[ia] * M.TONES, shade[ib] * M.TONES, shade[ic] * M.TONES}
		local lo, hi = math.floor(math.min(t[1], t[2], t[3])), math.min(math.floor(math.max(t[1], t[2], t[3])), M.TONES - 1)
		for tone = lo, hi do
			-- the part of the facet between two contours: walk its edges, keep what is inside, add where a contour crosses
			local cutP: {Vector2} = {}
			for e = 1, 3 do
				local f = e % 3 + 1
				local t0, t1 = t[e], t[f]
				if t0 >= tone and t0 <= tone + 1 then table.insert(cutP, p[e]) end
				local first, second = tone, tone + 1
				if t0 > t1 then first, second = second, first end
				for _, level in {first, second} do
					if (level - t0) * (level - t1) < 0 then table.insert(cutP, p[e]:Lerp(p[f], (level - t0) / (t1 - t0))) end
				end
			end
			if #cutP >= 3 then
				local m = meshOf(c, tone + 1)
				local ids = {}
				for n, v in cutP do   -- facets share their corners
					local key = (tone * 65536 + math.floor(v.X * 256 + 32768.5)) * 65536 + math.floor(v.Y * 256 + 32768.5)
					local id = vid[key]
					if not id then
						table.insert(m.verts, proj(v.X, v.Y, r))
						id = #m.verts
						vid[key] = id
					end
					ids[n] = id
				end
				for e = 2, #cutP - 1 do
					local i1, i2, i3 = ids[1], ids[e], ids[e + 1]
					if i1 ~= i2 and i2 ~= i3 and i3 ~= i1 then
						for _, q in {i1, i2, i3} do table.insert(m.tris, q) end
						c.tris += 1
					end
				end
			end
		end
	end
	for k = 1, strips do
		local P, Q = polys[k], polys[k + 1]
		local i, j = 1, 1
		local n, m = #P.s, #Q.s
		while i < n or j < m do
			if j >= m or (i < n and P.s[i + 1] <= Q.s[j + 1]) then
				emit(P, i, P, i + 1, Q, j)
				i += 1
			else
				emit(P, i, Q, j + 1, Q, j)
				j += 1
			end
		end
	end
end

-- ================================================================ a row of mounds: its body and the puffs on it
-- flat = a cloud's bottom row: its underside is nearly level instead of billowed
local function row(c: Ctx, pts: {{number}}, puffs: number, flat: boolean)
	local L = sample(pts)
	local rng = c.rng
	local w = 0
	for i = 1, L.n do w += L.w[i] end
	w /= L.n
	local fine = math.clamp(w / 3, 0.3, 0.55)
	stroke(c, L, {slot = 0, s0 = 0, s1 = 1, off = 0, hw = 1.05, head = 0.2, tail = 0.2, out = 1, inn = flat and 0.2 or 0.45, fine = fine})
	local list: {StrokeOpt} = {}
	for i = 1, puffs do
		local len = math.min(rng:NextNumber(2.4, 4.4) * w / L.len, 0.8)
		local a = (i - 1 + rng:NextNumber(0.1, 0.9)) / puffs * (0.96 - len) + 0.02   -- spread along the row, not in step
		table.insert(list, {slot = 2, s0 = a, s1 = a + len, off = rng:NextNumber(-0.15, 0.75), hw = rng:NextNumber(0.42, 0.66), hmin = 0.4 * w,
			hmax = w, head = 0.35, tail = 0.35, out = 1, inn = 0.3, fine = fine})
	end
	table.sort(list, function(a, b) return a.off > b.off end)   -- the lower puffs stand in front
	for _, o in list do stroke(c, L, o) end
end

-- A cumulus pile at (ox, oy): rows of mounds stacked from a wide base to a small top, each tier narrower and pushed
-- to the `lean` side, so the tower stands off-centre.
local function pile(c: Ctx, ox: number, oy: number, W: number, w0: number, tiers: number, lean: number, flat: boolean)
	local rng = c.rng
	local xl, xr = ox - W / 2, ox + W / 2
	local y, w = oy + w0, w0
	if not c.sy then c.sy, c.sh = oy, w0 * 3.2 end   -- one shade for the whole cloud: its piles and tiers melt together
	local rows = {}
	for t = 1, tiers do
		local n = math.max(3, math.floor((xr - xl) / (w * 2.6)) + 2)
		local pts = {}
		for i = 0, n - 1 do
			local wi = w * ((i == 0 or i == n - 1) and 0.72 or 1) * rng:NextNumber(0.9, 1.12)   -- thinner toward both ends
			-- a flat bottom row keeps its underside level: the centre-line rides one half-width over the base
			local yi = (flat and t == 1) and oy + wi or y + rng:NextNumber(-0.25, 0.35) * w
			table.insert(pts, {xl + (xr - xl) * i / (n - 1), yi, wi})
		end
		table.insert(rows, {pts = pts, puffs = math.clamp(math.floor((xr - xl) / (w * 1.5) + 0.5), 2, 8), flat = flat and t == 1})
		local width = (xr - xl) * rng:NextNumber(0.5, 0.68)
		local cx = (xl + xr) / 2 + lean * (xr - xl) * rng:NextNumber(0.08, 0.2)
		xl, xr = cx - width / 2, cx + width / 2
		y += w * rng:NextNumber(1.5, 1.8)
		w *= rng:NextNumber(0.86, 1.02)
		if xr - xl < w * 2.4 then break end
	end
	for t = #rows, 1, -1 do row(c, rows[t].pts, rows[t].puffs, rows[t].flat) end   -- the top stands behind the heaps under it
end

-- ================================================================ the seven kinds
local function pm(rng: Random): number
	return rng:NextNumber() < 0.5 and -1 or 1
end
local KINDS: {[string]: (c: Ctx, size: number) -> ()} = {}

-- large wide fluffy: a broad flat-based heap with an off-centre tower
KINDS.Cumulus = function(c, size)
	local rng = c.rng
	pile(c, 0, 0, rng:NextNumber(44, 58) * size, rng:NextNumber(2.6, 3.3) * size ^ 0.75,
		size > 0.8 and rng:NextInteger(3, 4) or rng:NextInteger(2, 3), pm(rng), true)
end

-- small compact: one round heap with a small top
KINDS.Compact = function(c, size)
	local rng = c.rng
	pile(c, 0, 0, rng:NextNumber(9, 13) * size, rng:NextNumber(1.1, 1.4) * size, 2, pm(rng), true)
end

-- long horizontal: a low bar with one or two small heaps riding on it
KINDS.Long = function(c, size)
	local rng = c.rng
	local W, w0 = rng:NextNumber(44, 62) * size, rng:NextNumber(1.5, 2.0) * size ^ 0.6
	pile(c, 0, 0, W, w0, 1, 0, true)
	for _ = 1, rng:NextInteger(1, 2) do
		pile(c, rng:NextNumber(-0.3, 0.3) * W, w0 * rng:NextNumber(0.9, 1.2), W * rng:NextNumber(0.16, 0.28), w0 * rng:NextNumber(0.8, 1), 1,
			0, false)
	end
end

-- elongated curved: one swept band that climbs fast and levels out (a swoosh, not an arch), thick at one end
KINDS.Curved = function(c, size)
	local rng = c.rng
	local C = rng:NextNumber(26, 38) * size
	local sag, w = C * rng:NextNumber(0.16, 0.3) * pm(rng), rng:NextNumber(1.9, 2.6) * size ^ 0.7
	local tilt = math.rad(rng:NextNumber(-5, 5))   -- (a steep one read as a tipped plate)
	local head = pm(rng)   -- which end is the thick one
	local PROFILE = {0.8, 1, 0.95, 0.85, 0.72, 0.6}   -- never down to a point: a thin end read as a spike
	local pts = {}
	for i = 0, 5 do
		local f = i / 5
		local x, y = (f - 0.5) * C, sag * (1 - (1 - f) ^ 2)
		table.insert(pts, {x * math.cos(tilt) - y * math.sin(tilt), x * math.sin(tilt) + y * math.cos(tilt),
			w * PROFILE[head > 0 and 6 - i or i + 1]})
	end
	row(c, pts, rng:NextInteger(5, 7), false)
end

-- large irregular formation: a main heap, a second one riding higher beside it, and a low trailing bar
KINDS.Irregular = function(c, size)
	local rng = c.rng
	local W, w0 = rng:NextNumber(40, 54) * size, rng:NextNumber(2.3, 3.0) * size ^ 0.75
	local dir = pm(rng)
	pile(c, -dir * W * 0.14, 0, W * 0.6, w0, rng:NextInteger(2, 3), dir, true)
	pile(c, dir * W * 0.27, w0 * rng:NextNumber(0.5, 1.3), W * 0.42, w0 * 0.85, rng:NextInteger(1, 2), -dir, false)
	pile(c, -dir * W * 0.36, w0 * rng:NextNumber(0, 0.4), W * 0.3, w0 * 0.6, 1, 0, true)
end

-- thin wispy: a few long streaks side by side, each broken into small soft pieces that overlap or leave a gap. One long
-- thin stroke read as a needle.
KINDS.Wisp = function(c, _size)
	local rng = c.rng
	local n = rng:NextInteger(3, 5)
	local tilt = math.rad(rng:NextNumber(-14, 14))
	local ct, st = math.cos(tilt), math.sin(tilt)
	for i = 1, n do
		local len, hw = rng:NextNumber(14, 34), rng:NextNumber(0.5, 0.95)
		local cx, cy = rng:NextNumber(-7, 7), (i - (n + 1) / 2) * rng:NextNumber(1.6, 2.4)
		local bend = len * rng:NextNumber(-0.07, 0.07)
		local pts = {}
		for _, p in {{-len / 2, 0, 0.7}, {-len / 4, bend * 0.75, 1}, {0, bend, 0.9}, {len / 4, bend * 0.75, 1}, {len / 2, 0, 0.7}} do
			local x, y = cx + p[1], cy + p[2]
			table.insert(pts, {x * ct - y * st, x * st + y * ct, hw * p[3] * rng:NextNumber(0.75, 1.15)})
		end
		local L = sample(pts)
		local s = 0
		while s < 0.97 do
			local piece = math.min(rng:NextNumber(4.5, 9) / L.len, 1 - s)
			if piece * L.len < 2.5 then break end
			stroke(c, L, {slot = 0, s0 = s, s1 = s + piece, off = 0, hw = 1.2, head = 0.4, tail = 0.4, out = 0.6, inn = 0.3, fine = 0.45})
			s += piece * rng:NextNumber(0.7, 1.25)   -- the next piece overlaps this one, or leaves a gap of sky
		end
	end
end

-- small scattered fragments: a loose handful of tiny heaps, no two in line
KINDS.Fragments = function(c, _size)
	local rng = c.rng
	local A, B = rng:NextNumber(9, 13), rng:NextNumber(2.5, 4.5)
	local spots: {Vector2} = {}
	for _ = 1, rng:NextInteger(4, 7) do
		for _ = 1, 30 do
			local p = Vector2.new(rng:NextNumber(-A, A), rng:NextNumber(0, 2 * B))
			local free = true
			for _, q in spots do
				if math.abs(p.X - q.X) < 6 and math.abs(p.Y - q.Y) < 2.2 then free = false end
			end
			if free then
				table.insert(spots, p)
				local len, w = rng:NextNumber(3.4, 6.5), rng:NextNumber(0.5, 0.9)
				c.sy, c.sh = p.Y, 2.6 * w
				row(c, {{p.X - len / 2, p.Y + w, w * 0.8}, {p.X, p.Y + w * 1.15, w}, {p.X + len / 2, p.Y + w, w * 0.75}},
					len > 4.4 and 3 or 2, true)
				break
			end
		end
	end
end

-- which clouds exist, biggest first inside a band (the big ones need the room)
local PLAN: {{kind: string, band: number, size: number}} = {
	-- far: one enormous cloud for each stretch of horizon between the gates
	{kind = "Cumulus", band = M.FAR, size = 1.15}, {kind = "Irregular", band = M.FAR, size = 1.05}, {kind = "Long", band = M.FAR, size = 0.95},
	{kind = "Cumulus", band = M.FAR, size = 0.75},
	{kind = "Wisp", band = M.HIGH, size = 1}, {kind = "Wisp", band = M.HIGH, size = 1}, {kind = "Wisp", band = M.HIGH, size = 1},
	{kind = "Wisp", band = M.HIGH, size = 1},
	{kind = "Long", band = M.MIDDLE, size = 0.6}, {kind = "Curved", band = M.MIDDLE, size = 1}, {kind = "Cumulus", band = M.MIDDLE, size = 0.45},
	{kind = "Irregular", band = M.MIDDLE, size = 0.42}, {kind = "Curved", band = M.MIDDLE, size = 0.8}, {kind = "Long", band = M.MIDDLE, size = 0.42},
	{kind = "Cumulus", band = M.MIDDLE, size = 0.36}, {kind = "Compact", band = M.MIDDLE, size = 1.3}, {kind = "Compact", band = M.MIDDLE, size = 1.1},
	{kind = "Curved", band = M.NEAR, size = 0.42}, {kind = "Fragments", band = M.NEAR, size = 1}, {kind = "Compact", band = M.NEAR, size = 1},
	{kind = "Fragments", band = M.NEAR, size = 1}, {kind = "Curved", band = M.NEAR, size = 0.36}, {kind = "Compact", band = M.NEAR, size = 0.9},
	{kind = "Fragments", band = M.NEAR, size = 1}, {kind = "Compact", band = M.NEAR, size = 0.8},
}

-- the lowest elevation (degrees) any vertex reaches when the frame's origin stands `el` degrees up
local function minElevation(list: {Mesh}, el: number): number
	local e = math.rad(el)
	local up = Vector3.new(0, math.cos(e), -math.sin(e))   -- world up in part space
	local low = 90
	for _, m in list do
		for _, v in m.verts do
			low = math.min(low, math.deg(math.asin(math.clamp(v.Unit:Dot(up), -1, 1))))
		end
	end
	return low
end

local function azGap(a: number, b: number): number
	return math.abs((a - b + 180) % 360 - 180)
end

-- A cloud's REACH: the box round its outline in its own frame, widened by its sway and a gap of sky, with points
-- along the box's edge. Two clouds clash when an edge point of one lies inside the other's box (boxes on a sphere:
-- az / el differences alone lie high up, where a wide cloud spans far more azimuth than its width).
type Reach = {x0: number, x1: number, y0: number, y1: number, pts: {Vector3}, mid: Vector3, rad: number, frame: CFrame}
local function reachOf(c: Cloud): Reach
	local m = math.max(c.swayAz, c.swayEl) + 1.2
	local x0, x1, y0, y1 = -c.span - m, c.span + m, c.low - m, c.top + m
	local pts = {}
	local nx, ny = math.ceil((x1 - x0) / 2), math.ceil((y1 - y0) / 2)
	for i = 0, nx do
		local x = x0 + (x1 - x0) * i / nx
		table.insert(pts, proj(x, y0, 1))
		table.insert(pts, proj(x, y1, 1))
	end
	for j = 1, ny - 1 do
		local y = y0 + (y1 - y0) * j / ny
		table.insert(pts, proj(x0, y, 1))
		table.insert(pts, proj(x1, y, 1))
	end
	return {x0 = x0, x1 = x1, y0 = y0, y1 = y1, pts = pts, mid = proj(0, (y0 + y1) / 2, 1),
		rad = math.sqrt(((x1 - x0) / 2) ^ 2 + ((y1 - y0) / 2) ^ 2), frame = CFrame.identity}
end
local function edgeInside(a: Reach, b: Reach): boolean
	for _, p in a.pts do
		local x, y = unproj(b.frame:VectorToObjectSpace(a.frame:VectorToWorldSpace(p)))
		if x > b.x0 and x < b.x1 and y > b.y0 and y < b.y1 then return true end
	end
	return false
end
local function clash(a: Reach, b: Reach): boolean
	local gap = math.deg(math.acos(math.clamp(a.frame:VectorToWorldSpace(a.mid):Dot(b.frame:VectorToWorldSpace(b.mid)), -1, 1)))
	return gap <= a.rad + b.rad and (edgeInside(a, b) or edgeInside(b, a))
end

export type Built = {clouds: {Cloud}, tris: number, maxEdge: number, skipped: number}
-- gates: compass azimuths (degrees) the far clouds keep clear (where the sun and the moon rise and set)
function M.Build(gates: {number}?): Built
	local clouds: {Cloud} = {}
	local reach: {Reach} = {}   -- by index in `clouds`
	local place = Random.new(M.SEED)
	local inBand: {number} = {0, 0, 0, 0}
	local tris, maxEdge, skipped = 0, 0, 0
	for id, p in PLAN do
		local band = BANDS[p.band]
		local c: Ctx = {rng = Random.new(M.SEED + id * 7919), r0 = M.R - band.slot0 * M.SLOT, boxes = {}, tris = 0, maxEdge = 0, sy = nil, sh = 1, seed = id * 3.7,
			meshes = {}, list = {}, mask = {}, x0 = 0, x1 = 0, y0 = 0, y1 = 0}
		KINDS[p.kind](c, p.size)
		inBand[p.band] += 1
		local need = NEED[(inBand[p.band] - 1) % #NEED + 1]
		local cloud: Cloud = {
			id = id, kind = p.kind, band = p.band, az = 0, el = 0, swayAz = band.swayAz, swayEl = band.swayEl,
			rate = place:NextNumber(0.008, 0.02), phase = place:NextNumber(0, math.pi * 2), need = need, fade = M.NEED_FADE[need] or 0,
			span = math.max(-c.x0, c.x1), top = c.y1, low = c.y0, cool = place:NextNumber(0, 1), warm = place:NextNumber(0, 1),
			shade = p.kind == "Wisp" and 0.3 or 1, meshes = c.list, mask = c.mask,
		}
		-- its place: a far cloud stands on the horizon between the gates; the others anywhere in their band's belt,
		-- clear of every cloud of the same band (a band turns as one, so the gaps hold for good)
		local dip = band.swayEl + band.tilt   -- how far below its place a cloud's base ever gets
		local farEl = 0
		if p.band == M.FAR then
			farEl = M.SEA + dip - cloud.low + place:NextNumber(0.4, 1.8)
			farEl += math.max(M.SEA + 0.3 - minElevation(c.list, farEl - dip), 0)   -- its ends hang lower than its middle
		end
		local mine = reachOf(cloud)
		local ok = false
		for _ = 1, 400 do
			cloud.az = place:NextNumber(-180, 180)
			cloud.el = p.band == M.FAR and farEl or math.min(place:NextNumber(band.el0, band.el1), M.TOP - cloud.top - dip)
			ok = cloud.el + cloud.low - dip >= M.SEA + 0.5
			if ok and p.band == M.FAR and gates then
				for _, g in gates do
					if azGap(cloud.az, g) < M.GATE + cloud.span + band.swayAz then ok = false end
				end
			end
			if ok then
				mine.frame = CFrame.lookAt(Vector3.zero, dirOf(cloud.az, cloud.el))
				for i, q in clouds do
					if q.band == p.band and clash(mine, reach[i]) then ok = false; break end
				end
			end
			if ok then break end
		end
		if ok then
			table.insert(clouds, cloud)
			table.insert(reach, mine)
			tris += c.tris
			maxEdge = math.max(maxEdge, c.maxEdge)
		else
			skipped += 1   -- no room left for it (every client skips the same one)
		end
	end
	-- self-checks: the depth rule, the sea rule, clouds of one band never touch, the mesh limits
	assert(maxEdge <= M.MAX_EDGE, string.format("FlatClouds: a facet edge is %.1f degrees, over MAX_EDGE", maxEdge))
	assert(#clouds >= 8, "FlatClouds: fewer than 8 clouds found a place")
	for i, a in clouds do
		local band = BANDS[a.band]
		local low = minElevation(a.meshes, a.el - band.swayEl - band.tilt)
		assert(low >= M.SEA, string.format("FlatClouds: cloud %d (%s) reaches %.1f degrees elevation", a.id, a.kind, low))
		for j = i + 1, #clouds do
			assert(a.band ~= clouds[j].band or not clash(reach[i], reach[j]), "FlatClouds: two clouds of one band touch")
		end
		for _, m in a.meshes do
			assert(#m.tris % 3 == 0 and #m.verts >= 3, "FlatClouds: broken mesh")
			-- EditableMesh takes 60,000 vertices and 20,000 triangles a mesh (Roblox docs); more throws
			assert(#m.verts < 60000 and #m.tris / 3 < 20000, "FlatClouds: a mesh is over the EditableMesh limits")
		end
	end
	return {clouds = clouds, tris = tris, maxEdge = maxEdge, skipped = skipped}
end

-- self-check: the frame maths
do
	local x, y = unproj(proj(12, -7, 1))
	assert(math.abs(x - 12) < 1e-3 and math.abs(y + 7) < 1e-3, "FlatClouds: proj and unproj disagree")
	assert(math.abs(math.deg(math.asin(dirOf(40, 30).Y)) - 30) < 1e-3 and math.abs(dirOf(40, 30).Magnitude - 1) < 1e-6, "FlatClouds: dirOf broken")
	assert(#BANDS == 4, "FlatClouds: a band is missing")
end

return M
