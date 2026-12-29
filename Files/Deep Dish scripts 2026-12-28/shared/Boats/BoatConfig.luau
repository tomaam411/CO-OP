-- BoatConfig: stats for every boat type. A boat model carries the attribute BoatType = key in this table.
-- Units: studs and seconds. Accelerations are for the boat's design mass (empty boat),
-- so a heavier boat (higher Mass) or a boat with crew accelerates, brakes and turns more slowly.
local C = {}

C.StarterRowboat = {
	DisplayName = "Rowboat",
	Class = "Starter",
	Description = "A small, tar-stained rowboat. Slow, but it gets you to the reef and back.",
	Storage = 6,            -- fish its chest / freezer holds (the bag: FishingConfig.MaxBag, 40)
	Order = 1,
	-- 0..1 values shown in the Your Boats menu
	-- Hull = display only until boats can take damage; Divers = seats (rower + passenger)
	UiStats = {Speed = 0.3, Handling = 0.55, Stability = 0.45, Hull = 0.35, Divers = 2},

	Mass = 400,             -- how heavy she is (1000 = a tonne, a person is 12.5): what a person aboard, waves, storms and bumps can do to her
	Draft = 0.45,           -- how deep the float plane sits below the water at rest (studs)
	MaxSubmerge = 1.6,      -- floats stop adding lift beyond this depth (hull side)
	HeaveDamping = 0.55,    -- bobbing damping (0.3 = very bouncy, 1 = barely moves)

	-- rowing
	ThrustAccel = 13,       -- acceleration from the oars (studs/s²) for the empty boat
	StrokeRate = 0.55,      -- strokes per second at full effort (a calm, heavy stroke)
	DriveFraction = 0.38,   -- part of the stroke cycle with the blade in the water (rest = slow recovery)
	OarLever = 3.2,         -- lever arm of an oar for turning (studs)
	TurnAssist = 0.55,      -- extra turning (rad/s²) on top of the oars (gameplay)
	ThrottleResponse = 1.6, -- how quickly the rower builds up / drops effort (1/s)
	SteerResponse = 4,

	-- water drag (acceleration = -(Lin*v + Quad*v*|v|))
	DragLin = 0.18, DragQuad = 0.04,    -- along the hull (low -> momentum, long glide)
	LatLin = 1.6, LatQuad = 0.6,         -- sideways (keel, the boat does not slide)
	YawLin = 1.4, YawQuad = 0.9,         -- turning damping
	RollPitchDamp = 1.2,

	-- behaviour
	Lean = 6,               -- lean into turns
	Windage = 0.0032,       -- how much the wind pushes the boat
	TailwindBonus = 0.07,   -- up to +7 % rowing power with the wind behind you (-7 % into it); no sail = small
	WindRef = 22,           -- wind speed (studs/s) at which the full bonus applies
	FovBoost = 2.5,         -- extra camera FOV (degrees) when running fast with the wind
	WindArm = 1.4,          -- wind pushes the high bow more -> the boat slowly turns downwind
	SlopePush = 0.35,       -- waves push the boat downhill
	Righting = 3,           -- helps against capsizing

	-- wave jumping
	AirGravity = 90,        -- gravity (studs/s²) once the hull is clear of the water (water: P.G_EFF)
	LaunchMinSpeed = 9,     -- forward speed (studs/s) below which the boat just rides the swell; the launch builds up to 2x this
	LaunchProbe = 4,        -- how far ahead (studs) the wave slope is sampled
	LaunchGain = 5,         -- how hard the hull is carried up a swell (1/s)
	AirSpinDamp = 1.8,      -- angular damping while airborne so the boat lands flat instead of tumbling
	AirClear = 1.8,         -- Root height above the water (studs) from which the boat counts as airborne (VFX)
	MaxAirHeight = 24,      -- server: a boat higher than this above the water is pushed back down (anti-exploit)

	-- lantern: hangs from a bracket on the stem head at the very bow (Root space) and swings like a pendulum (client visual)
	LanternTop = Vector3.new(0, 2.95, -5.58),     -- where the lantern ring is in the template (bow post)
	LanternMount = Vector3.new(0, 3.3, -6.95),    -- the hang point (pivot); the bracket post stands on the stem head 0.85 aft of it
	LanternBracketYaw = 90,                       -- degrees: turns the bracket arm to point forward over the stem
	LanternPostStretch = 1.65,                    -- bracket height scale: the post reaches the stem head (Y 1.52) from the higher hang point
	LanternGravity = 28,    -- apparent gravity of the pendulum (lower = swings further)
	LanternOmega = 5.5,     -- spring frequency (rad/s)
	LanternDamp = 1.6,      -- spring damping (1/s)
	LanternMaxSwing = 0.75, -- radians
	LanternMaxAft = 0.38,   -- radians: swinging aft further would put the lantern through the bracket post
	LanternAccelSmooth = 10,

	-- anchor
	AnchorRadius = 7,      -- how far (horizontally) the bow can move from the anchor
	AnchorMaxDepth = 70,    -- longest rope; deeper water = the anchor hangs
	AnchorK = 6,
	AnchorDamp = 1.6,
	AnchorDropSpeed = 4,    -- initial fall speed of the anchor (studs/s); it speeds up like a falling weight
	AnchorSinkMax = 38,     -- terminal speed of the sinking anchor
	AnchorReelBase = 14,    -- reeling speed (studs/s) when the boat stands still ...
	AnchorReelCatchUp = 1.5,-- ... plus this multiple of the boat speed, so the anchor always catches up with a rowing boat

	-- crew, weight and safety
	PassengerSeats = {CFrame.new(0, 0.43, -2.1) * CFrame.Angles(0, math.pi, 0)},   -- Root space; the passenger faces the rower (sits, does not row)
	PushAccel = 2.6,        -- acceleration (studs/s²) a swimmer pushing at full speed gives the boat
	PushReach = 2.2,        -- how far outside the hull a swimmer still pushes (studs)
	BoardReach = 2.2,      -- jumping out of the water this close to the hull (or under it) lifts you onto the boat
	DeckJumpClear = 1.6,    -- Root-space height the feet clear on that jump (gunwale top is ~1.45 at the bow)
	DeckLandX = 0.9, DeckLandZ = 4,   -- that jump lands inside this Root-space box (open floor between the gunwales)
	MaxLean = 0.5,          -- radians (~29°): the righting torque grows quickly beyond this, the boat leans but never turns over
	MaxSpeed = 30,          -- horizontal speed cap (studs/s): collisions can no longer fling the boat
	MaxVertSpeed = 22,
	MaxSpin = 3.5,          -- angular speed cap (rad/s)

	-- floats (local to Root: -Z = bow, +X = starboard, +Y = up)
	Floats = {
		Vector3.new(-1.45, -0.8, 4.8), Vector3.new(1.45, -0.8, 4.8),
		Vector3.new(-1.75, -0.8, 2.4), Vector3.new(1.75, -0.8, 2.4),
		Vector3.new(-1.8, -0.8, 0), Vector3.new(1.8, -0.8, 0),
		Vector3.new(-1.55, -0.8, -2.4), Vector3.new(1.55, -0.8, -2.4),
		Vector3.new(-0.7, -0.8, -4.6), Vector3.new(0.7, -0.8, -4.6),
	},
	Length = 13.1, Beam = 5.1,
	FloorY = -0.37,         -- top of the floorboards (local Y), water is kept below it
	BowPoint = Vector3.new(-1.05, 1.25, -4.6),   -- where the anchor rope leaves the boat (port bow)
	RestHeight = 0.45,      -- Root height above calm water when floating
	-- hull outlines (half widths in studs, stern -> bow at even steps over Length): deck level for the water mask, and at
	-- the foam's height (rays against the Hull mesh in Studio at y = -0.2, a little above the water plane at -Draft) for
	-- the wake. The stem meets that height at WaterBow of the length from the stern.
	HullWidths = {1.72, 2.04, 2.36, 2.48, 2.38, 2.06, 1.55, 0.95, 0.3},
	HullWaterline = {1.3, 1.48, 1.77, 1.95, 1.95, 1.63, 1.06, 0.29, 0},
	WaterBow = 0.91,
}

-- Sail Skiff (bought at the boatyard, EconomyConfig.Boats): a long clinker skiff with a tanbark gaff sail. It rows like the
-- rowboat (same rower rig) a little faster; with the wind abeam or behind, the sail adds SailBonus while W is held.
-- Model: assets/blender/SailSkiff.blend, template built from ServerStorage.Generated.SailSkiffAssets.
C.SailSkiff = {
	DisplayName = "Sail Skiff",
	Class = "Sail",
	Description = "A long, light clinker skiff with a tanbark sail. Row it like any boat, and turn the sail with Q and E until the wind lifts it: abeam or behind, it pulls hard.",
	Storage = 12,
	Order = 15,   -- Order rises with price (the bell defaults to the highest owned): 4,000, Tier 1 after the rowboat
	UiStats = {Speed = 0.45, Handling = 0.5, Stability = 0.65, Hull = 0.6, Divers = 3},   -- Speed ~ top / 50 (22 here)

	Mass = 600,
	Draft = 0.45,
	MaxSubmerge = 1.6,
	HeaveDamping = 0.6,

	ThrustAccel = 15,
	StrokeRate = 0.58,
	DriveFraction = 0.38,
	OarLever = 3.2,
	TurnAssist = 0.5,
	ThrottleResponse = 1.6,
	SteerResponse = 4,
	SailBonus = 0.8,        -- sail thrust as a share of ThrustAccel at full wind (WindRef), wind abeam or behind, W held

	DragLin = 0.18, DragQuad = 0.035,
	LatLin = 1.8, LatQuad = 0.7,
	YawLin = 1.5, YawQuad = 1.0,
	RollPitchDamp = 1.4,

	Lean = 5,
	Windage = 0.004,
	TailwindBonus = 0.07,
	WindRef = 22,
	FovBoost = 4,
	WindArm = 1.6,
	SlopePush = 0.35,
	Righting = 3.6,

	AirGravity = 90,
	LaunchMinSpeed = 11,
	LaunchProbe = 5,
	LaunchGain = 5,
	AirSpinDamp = 1.8,
	AirClear = 1.8,
	MaxAirHeight = 24,

	-- lantern on the stem head (2.35 high, 9.1 forward), hung the way the rowboat's is
	LanternTop = Vector3.new(0, 3.8, -8.6),
	LanternMount = Vector3.new(0, 4.13, -9.95),
	LanternBracketYaw = 90,
	LanternPostStretch = 1.65,
	LanternGravity = 28,
	LanternOmega = 5.5,
	LanternDamp = 1.6,
	LanternMaxSwing = 0.75,
	LanternMaxAft = 0.38,
	LanternAccelSmooth = 10,

	AnchorRadius = 8,
	AnchorMaxDepth = 70,
	AnchorK = 6,
	AnchorDamp = 1.6,
	AnchorDropSpeed = 4,
	AnchorSinkMax = 38,
	AnchorReelBase = 14,
	AnchorReelCatchUp = 1.5,

	-- fore passenger faces the rower, stern passenger sits on the stern sheets facing forward
	PassengerSeats = {CFrame.new(0, 0.13, -3.2) * CFrame.Angles(0, math.pi, 0), CFrame.new(0, 0.21, 6.52)},
	PushAccel = 2.2,
	PushReach = 2.2,
	BoardReach = 2.2,
	DeckJumpClear = 1.8,
	DeckLandX = 1.0, DeckLandZ = 5.5,
	MaxLean = 0.42,
	MaxSpeed = 32,
	MaxVertSpeed = 22,
	MaxSpin = 3.2,

	Floats = {
		Vector3.new(-1.05, -0.8, 7.4), Vector3.new(1.05, -0.8, 7.4),
		Vector3.new(-1.73, -0.8, 4.6), Vector3.new(1.73, -0.8, 4.6),
		Vector3.new(-1.99, -0.8, 1.6), Vector3.new(1.99, -0.8, 1.6),
		Vector3.new(-1.82, -0.8, -1.4), Vector3.new(1.82, -0.8, -1.4),
		Vector3.new(-1.2, -0.8, -4.2), Vector3.new(1.2, -0.8, -4.2),
		Vector3.new(-0.12, -0.8, -6.6), Vector3.new(0.12, -0.8, -6.6),
	},
	Length = 17.6, Beam = 5.4,
	FloorY = -0.37,
	BowPoint = Vector3.new(-0.8, 1.76, -7.0),
	RestHeight = 0.45,
	HullWidths = {1.82, 2.12, 2.44, 2.6, 2.592, 2.288, 1.72, 1.008, 0.08},
	HullWaterline = {0.9, 1.402, 1.884, 2.099, 2.129, 1.782, 1.126, 0.15, 0},
	WaterBow = 0.878,
}

-- ================================================================ motor boats (boat expansion 2026-12-08)
-- vault "Game Design/Boat Progression". Drive = "Motor": BoatPhysics gives steady thrust (ThrustAccel at full throttle,
-- ReverseFrac of it astern) and steers with a rudder / swung outboard (TurnAccel rad/s² once the boat makes TurnSpeed,
-- TurnLow of that at rest). Top speed is where ThrustAccel = DragLin·v + DragQuad·(1 - PlaneDrag)·v² (planed);
-- motorTop() below says it, and MaxSpeed sits a little above it (the server takes the boat back at 1.25 x MaxSpeed).
-- Models: assets/blender/boat_gen.py (BoatsV2.blend), templates from ServerStorage.Generated.<Key>Assets.
-- Visual rig (BoatClient): EngineYaw = how far the outboard / rudder swings (rad), PropSpin = prop speed at full throttle.
local function motorTop(c): number
	local q = c.DragQuad * (1 - (c.PlaneDrag or 0))
	return (-c.DragLin + math.sqrt(c.DragLin * c.DragLin + 4 * q * c.ThrustAccel)) / (2 * q)
end

-- Gull RIB (Tier 2): a rigid inflatable with fat slate tubes and a tiller outboard, after the user's reference photo.
C.GullRib = {
	DisplayName = "Gull Launch",
	Class = "Launch",
	Description = "A fat double-planked angling launch with rope and cork all round the rim and a tiller outboard. Light, quick and almost impossible to tip.",
	Storage = 22,
	Order = 50,
	Drive = "Motor",
	RigName = "Tiller outboard", RigSub = "Steer with the tiller",
	UiStats = {Speed = 0.62, Handling = 0.8, Stability = 0.75, Hull = 0.5, Divers = 3},

	Mass = 650,
	Draft = 0.45,
	MaxSubmerge = 1.6,
	HeaveDamping = 0.6,

	ThrustAccel = 16,
	ReverseFrac = 0.4,
	ThrottleResponse = 2.0,   -- the engine spools up / down
	SteerResponse = 5,
	TurnAccel = 2.9, TurnSpeed = 10, TurnLow = 0.35,   -- 1.8 gave 0.65 rad/s once the planing trim stopped helping the turn (2026-12-08); 2.6 had spun it at 1.4 with that bug
	PlaneSpeed = 14, PlaneTrim = 4.5, PlaneLift = 0.06, PlaneDrag = 0.3,
	-- the tiller swings 0.3 rad away from the helm but only 0.1 toward it (str > 0 brings it across the driver's lap:
	-- at 0.3 the rigid R6 arm only reached it leaning 45 degrees, at 0.15 still 33)
	EngineYaw = 0.3, EngineYawPos = 0.1, PropSpin = 30,
	-- engines (2026-12-29, BoatFeel): the loop plays 0.75x EnginePitch at idle .. 1.25x flat out; EngineStart = the Sfx role of
	-- the start; Exhaust = where the smoke comes out (Root space). The small boats putt on an antique motor's sputtering idle.
	EngineSound = "rbxassetid://9112919458", EnginePitch = 1.25, EngineVolume = 0.95, EngineStart = "EngineCord",
	Exhaust = Vector3.new(-0.18, -0.1, 8.3),

	DragLin = 0.12, DragQuad = 0.017,
	LatLin = 1.8, LatQuad = 0.75,   -- the tubes and the deep-V bottom grip: it carves, a little skid at full lock
	YawLin = 1.4, YawQuad = 0.9,
	RollPitchDamp = 1.3,

	Lean = 6,
	Windage = 0.003,
	TailwindBonus = 0.02,
	WindRef = 22,
	FovBoost = 5,
	WindArm = 1.0,
	SlopePush = 0.3,
	Righting = 3.5,

	AirGravity = 90,
	LaunchMinSpeed = 20,
	LaunchProbe = 5,
	LaunchGain = 4,
	AirSpinDamp = 2,
	AirClear = 1.8,
	MaxAirHeight = 24,

	-- lantern: the BoatFX bracket stands on the steel pad on the bow locker
	LanternTop = Vector3.new(0, 2.2, -6.04),
	LanternMount = Vector3.new(0, 2.84, -6.04),
	LanternBracketYaw = 90,
	LanternPostStretch = 1.65,
	LanternGravity = 28,
	LanternOmega = 5.5,
	LanternDamp = 1.6,
	LanternMaxSwing = 0.75,
	LanternMaxAft = 0.38,
	LanternAccelSmooth = 10,

	AnchorRadius = 8,
	AnchorMaxDepth = 70,
	AnchorK = 6,
	AnchorDamp = 1.6,
	AnchorDropSpeed = 4,
	AnchorSinkMax = 38,
	AnchorReelBase = 14,
	AnchorReelCatchUp = 1.5,

	-- driver aft to port (the helm seat), a passenger beside them, one on the centre thwart; all face forward
	PassengerSeats = {CFrame.new(0.84, 0.79, 3.88), CFrame.new(0, 0.63, -0.68)},
	PushAccel = 2.4,
	PushReach = 2.2,
	BoardReach = 2.4,
	DeckJumpClear = 1.8,
	DeckLandX = 1.4, DeckLandZ = 5,
	MaxLean = 0.4,
	MaxSpeed = 38,
	MaxVertSpeed = 22,
	MaxSpin = 3.5,

	Floats = {
		Vector3.new(-2.48, -0.8, 6.88), Vector3.new(2.48, -0.8, 6.88),
		Vector3.new(-2.48, -0.8, 3.8), Vector3.new(2.48, -0.8, 3.8),
		Vector3.new(-2.48, -0.8, 0.6), Vector3.new(2.48, -0.8, 0.6),
		Vector3.new(-2.4, -0.8, -2.4), Vector3.new(2.4, -0.8, -2.4),
		Vector3.new(-1.68, -0.8, -4.8), Vector3.new(1.68, -0.8, -4.8),
		Vector3.new(-0.56, -0.8, -6.4), Vector3.new(0.56, -0.8, -6.4),
	},
	Length = 15.9, Beam = 6.64,
	FloorY = -0.12,
	BowPoint = Vector3.new(-0.48, 1.28, -6.48),
	RestHeight = 0.45,
	HullWidths = {2.9, 2.939, 2.96, 2.96, 2.96, 2.949, 2.863, 2.105, 0.14},
	HullWaterline = {2.77, 2.772, 2.809, 2.806, 2.802, 2.774, 2.429, 0.595, 0},
	WaterBow = 0.88,
}

-- Tin Dinghy (Tier 1): a small lapstrake aluminium tinnie with a little tiller outboard. Light and quick to turn,
-- twitchy (low yaw damping), bounces over chop; the first motor boat.
C.TinDinghy = {
	DisplayName = "Tin Dinghy",
	Class = "Dinghy",
	Description = "An old ship's tender of riveted zinc, dented by every quay in the harbour. Light, nimble and a bit twitchy: the cheapest way to stop rowing.",
	Storage = 8,
	Order = 10,
	Drive = "Motor",
	RigName = "Tiller outboard", RigSub = "Steer with the tiller",
	UiStats = {Speed = 0.44, Handling = 0.75, Stability = 0.4, Hull = 0.35, Divers = 2},

	Mass = 350,
	Draft = 0.45,
	MaxSubmerge = 1.4,
	HeaveDamping = 0.5,

	ThrustAccel = 15,         -- top ~21.9 planed
	ReverseFrac = 0.45,
	ThrottleResponse = 2.5,
	SteerResponse = 6,
	TurnAccel = 3.0, TurnSpeed = 6, TurnLow = 0.55,   -- the tightest turn of the motor boats (~1 rad/s), even slow
	PlaneSpeed = 12, PlaneTrim = 5, PlaneLift = 0.06, PlaneDrag = 0.2,
	EngineYaw = 0.35, EngineYawPos = 0.1, PropSpin = 34,   -- the tiller only swings 0.1 rad toward the driver (R6 reach)
	EngineSound = "rbxassetid://9112919458", EnginePitch = 1.45, EngineVolume = 0.8, EngineStart = "EngineCord",   -- a small motor: higher, thinner
	Exhaust = Vector3.new(-0.16, -0.22, 6.99),

	DragLin = 0.16, DragQuad = 0.03,
	LatLin = 1.5, LatQuad = 0.6,
	YawLin = 1.2, YawQuad = 0.8,   -- light damping: twitchy
	RollPitchDamp = 1.2,

	Lean = 2.5,               -- narrow floats + the driver sits to port: 4.5 still heeled it 22-27 degrees turning to port
	Windage = 0.004,
	TailwindBonus = 0.02,
	WindRef = 22,
	FovBoost = 4,
	WindArm = 1.3,
	SlopePush = 0.35,
	Righting = 4,

	AirGravity = 90,
	LaunchMinSpeed = 15,
	LaunchProbe = 4,
	LaunchGain = 4.5,
	AirSpinDamp = 1.8,
	AirClear = 1.8,
	MaxAirHeight = 24,

	-- lantern: the BoatFX bracket stands on the steel pad on the little foredeck
	LanternTop = Vector3.new(0, 2.4, -4.64),
	LanternMount = Vector3.new(0, 3.16, -4.64),
	LanternBracketYaw = 90,
	LanternPostStretch = 1.65,
	LanternGravity = 28,
	LanternOmega = 5.5,
	LanternDamp = 1.6,
	LanternMaxSwing = 0.75,
	LanternMaxAft = 0.38,
	LanternAccelSmooth = 10,

	AnchorRadius = 7,
	AnchorMaxDepth = 70,
	AnchorK = 6,
	AnchorDamp = 1.6,
	AnchorDropSpeed = 4,
	AnchorSinkMax = 38,
	AnchorReelBase = 14,
	AnchorReelCatchUp = 1.5,

	-- driver on the stern thwart (port), one passenger on the middle thwart facing forward
	PassengerSeats = {CFrame.new(0, 0.37, 0.4)},
	PushAccel = 2.8,
	PushReach = 2.2,
	BoardReach = 2.2,
	DeckJumpClear = 1.6,
	DeckLandX = 0.9, DeckLandZ = 4.2,
	MaxLean = 0.3,
	MaxSpeed = 27,
	MaxVertSpeed = 22,
	MaxSpin = 3.8,

	Floats = {
		Vector3.new(-1.68, -0.8, 5.6), Vector3.new(1.68, -0.8, 5.6),
		Vector3.new(-1.76, -0.8, 3.2), Vector3.new(1.76, -0.8, 3.2),
		Vector3.new(-1.76, -0.8, 0.4), Vector3.new(1.76, -0.8, 0.4),
		Vector3.new(-1.44, -0.8, -2), Vector3.new(1.44, -0.8, -2),
		Vector3.new(-0.88, -0.8, -4), Vector3.new(0.88, -0.8, -4),
		Vector3.new(-0.4, -0.8, -5.4), Vector3.new(0.4, -0.8, -5.4),
	},
	Length = 12, Beam = 5,
	FloorY = -0.52,
	BowPoint = Vector3.new(-0.24, 1.2, -5.8),
	RestHeight = 0.45,
	HullWidths = {2.12, 2.254, 2.333, 2.368, 2.345, 2.245, 1.787, 1.043, 0.08},
	HullWaterline = {1.531, 1.672, 1.777, 1.752, 1.771, 1.607, 1.042, 0, 0},
	WaterBow = 0.867,
}

-- Crab Smack (Tier 1): a stout wooden crabber with an inboard diesel and a wheelhouse. Slow to get going, slow to turn,
-- but it hardly leans, holds its line in a crosswind and shrugs off chop: the steadiest small boat.
C.CrabSmack = {
	DisplayName = "Crab Smack",
	Class = "Workboat",
	Description = "A stout little wooden crabber with a wheelhouse, a pot hauler and a chugging diesel. Slow to turn, but steady as a rock.",
	Storage = 18,
	Order = 20,
	Drive = "Motor",
	RigName = "Inboard diesel", RigSub = "Steer with the wheel",
	UiStats = {Speed = 0.42, Handling = 0.4, Stability = 0.85, Hull = 0.75, Divers = 3},

	Mass = 1500,
	Draft = 0.45,
	MaxSubmerge = 1.8,
	HeaveDamping = 0.7,       -- a heavy displacement hull: no slapping

	ThrustAccel = 12.5,       -- top ~22 by the formula, ~17.7 measured (no planing: it pushes its bow wave); 11.3 gave 16.7, too far under the Tin
	ReverseFrac = 0.5,
	ThrottleResponse = 1.2,   -- the diesel spools up slowly
	SteerResponse = 3.5,
	TurnAccel = 1.1, TurnSpeed = 10, TurnLow = 0.35,  -- the rudder sits in the prop wash: it turns a little even slow
	EngineYaw = 0.5, EngineYawPos = 0.5, PropSpin = 18,   -- the rudder swings ~30 degrees; a big slow prop
	WheelTurn = 1.0,
	EngineSound = "rbxassetid://9112750448", EnginePitch = 0.95, EngineVolume = 0.6, EngineStart = "EngineDiesel",   -- diesel fishing boat loop
	Exhaust = Vector3.new(-1.08, 8.2, 0.6),

	DragLin = 0.12, DragQuad = 0.02,
	LatLin = 2.2, LatQuad = 0.9,     -- a deep keel: it never slides
	YawLin = 1.6, YawQuad = 1.1,
	RollPitchDamp = 1.6,

	Lean = 3,
	Windage = 0.005,          -- the wheelhouse catches the wind...
	TailwindBonus = 0.02,
	WindRef = 22,
	FovBoost = 3,
	WindArm = 0.6,            -- ...but the keel holds the bow
	SlopePush = 0.2,
	Righting = 4.5,

	AirGravity = 90,
	LaunchMinSpeed = 30,      -- above its top speed: it never jumps a swell
	LaunchProbe = 4,
	LaunchGain = 3,
	AirSpinDamp = 2.4,
	AirClear = 1.8,
	MaxAirHeight = 16,

	-- lantern: the BoatFX bracket stands on the steel pad on the foredeck, ahead of the samson post
	LanternTop = Vector3.new(0, 2.98, -7.6),
	LanternMount = Vector3.new(0, 3.684, -7.6),
	LanternBracketYaw = 90,
	LanternPostStretch = 1.65,
	LanternGravity = 28,
	LanternOmega = 5.5,
	LanternDamp = 1.6,
	LanternMaxSwing = 0.75,
	LanternMaxAft = 0.38,
	LanternAccelSmooth = 10,

	AnchorRadius = 8,
	AnchorMaxDepth = 70,
	AnchorK = 6,
	AnchorDamp = 1.6,
	AnchorDropSpeed = 4,
	AnchorSinkMax = 38,
	AnchorReelBase = 14,
	AnchorReelCatchUp = 1.5,

	-- helmsman on the stool in the wheelhouse; one on the fish box aft facing inboard (facing forward the legs went into
	-- the port pot stack), one on the foredeck hatch
	PassengerSeats = {CFrame.new(-1.44, 1.93, 7.85) * CFrame.Angles(0, -math.pi / 2, 0), CFrame.new(0, 1.718, -4.48)},   -- z 7.85: the torso clears the pots (end z 6.92)
	PushAccel = 1.8,
	PushReach = 2.2,
	BoardReach = 2.6,
	DeckJumpClear = 2.0,
	DeckLandX = 0.6, DeckLandZ = 6.4,   -- the aisle between the pot stacks, the wheelhouse floor, the foredeck
	MaxLean = 0.3,
	MaxSpeed = 26,
	MaxVertSpeed = 20,
	MaxSpin = 2.8,

	Floats = {
		Vector3.new(-2.48, -0.8, 7.8), Vector3.new(2.48, -0.8, 7.8),
		Vector3.new(-2.64, -0.8, 4.8), Vector3.new(2.64, -0.8, 4.8),
		Vector3.new(-2.72, -0.8, 1.6), Vector3.new(2.72, -0.8, 1.6),
		Vector3.new(-2.64, -0.8, -1.6), Vector3.new(2.64, -0.8, -1.6),
		Vector3.new(-2.08, -0.8, -4.4), Vector3.new(2.08, -0.8, -4.4),
		Vector3.new(-1.16, -0.8, -6.8), Vector3.new(1.16, -0.8, -6.8),
	},
	Length = 18, Beam = 6.5,
	FloorY = 1.2,
	BowPoint = Vector3.new(-0.4, 2.6, -7.8),
	RestHeight = 0.45,
	HullWidths = {2.808, 3.053, 3.206, 3.26, 3.26, 3.024, 2.424, 1.503, 0.12},
	HullWaterline = {2.177, 2.55, 2.703, 2.758, 2.757, 2.366, 1.462, 0.098, 0},
	WaterBow = 0.875,
}

-- Jon Skiff (Tier 2): a flat riveted aluminium jon boat with a square bow, a side console and a wheel. Flat bottom: it
-- turns quickly but slides through the turn (low LatLin), leans little, slaps over chop.
C.JonSkiff = {
	DisplayName = "Mud Skiff",
	Class = "Skiff",
	Description = "A flat tarred punt with a square bow and a wheel on a boarded stand. Quick off the mark and quick to turn, though it slides through every corner.",
	Storage = 20,
	Order = 40,
	Drive = "Motor",
	RigName = "Steering stand", RigSub = "Steer with the wheel",
	UiStats = {Speed = 0.56, Handling = 0.7, Stability = 0.6, Hull = 0.55, Divers = 3},

	Mass = 500,
	Draft = 0.45,
	MaxSubmerge = 1.6,
	HeaveDamping = 0.55,      -- the flat bottom slaps over chop

	ThrustAccel = 15,         -- top ~28.4 planed
	ReverseFrac = 0.4,
	ThrottleResponse = 2.2,
	SteerResponse = 5.5,
	TurnAccel = 2.6, TurnSpeed = 9, TurnLow = 0.4,    -- 2.0 gave 0.73 rad/s after the trim-axis fix; aim ~0.9
	PlaneSpeed = 13, PlaneTrim = 3, PlaneLift = 0.05, PlaneDrag = 0.3,   -- a flat hull planes flat
	EngineYaw = 0.35, EngineYawPos = 0.35, PropSpin = 30,              -- remote steering: no tiller in the way
	WheelTurn = 1.0,          -- rad of wheel at full lock: the hands ride the rim, so keep it small for the rigid R6 arms
	EngineSound = "rbxassetid://9112919555", EnginePitch = 1.15, EngineVolume = 0.9, EngineStart = "EngineCord",
	Exhaust = Vector3.new(-0.21, -0.02, 9.23),

	DragLin = 0.13, DragQuad = 0.02,
	LatLin = 1.1, LatQuad = 0.45,   -- no keel to speak of: it skids
	YawLin = 1.3, YawQuad = 0.85,
	RollPitchDamp = 1.3,

	Lean = 4,
	Windage = 0.0035,
	TailwindBonus = 0.02,
	WindRef = 22,
	FovBoost = 5,
	WindArm = 1.0,
	SlopePush = 0.3,
	Righting = 4,

	AirGravity = 90,
	LaunchMinSpeed = 18,
	LaunchProbe = 5,
	LaunchGain = 4,
	AirSpinDamp = 2,
	AirClear = 1.8,
	MaxAirHeight = 24,

	-- lantern: the BoatFX bracket stands on the steel pad at the front of the bow casting deck
	LanternTop = Vector3.new(0, 1.88, -7.44),
	LanternMount = Vector3.new(0, 2.6, -7.44),
	LanternBracketYaw = 90,
	LanternPostStretch = 1.65,
	LanternGravity = 28,
	LanternOmega = 5.5,
	LanternDamp = 1.6,
	LanternMaxSwing = 0.75,
	LanternMaxAft = 0.38,
	LanternAccelSmooth = 10,

	AnchorRadius = 8,
	AnchorMaxDepth = 70,
	AnchorK = 6,
	AnchorDamp = 1.6,
	AnchorDropSpeed = 4,
	AnchorSinkMax = 38,
	AnchorReelBase = 14,
	AnchorReelCatchUp = 1.5,

	-- helm behind the starboard console; a passenger on the stern bench (port) and one on the bow pedestal seat
	PassengerSeats = {CFrame.new(-1.44, 0.83, 6.2), CFrame.new(0, 1.53, -5.0)},
	PushAccel = 2.4,
	PushReach = 2.2,
	BoardReach = 2.4,
	DeckJumpClear = 1.8,
	DeckLandX = 0.8, DeckLandZ = 5.4,   -- x < 0.88 keeps the landing clear of the console
	MaxLean = 0.35,
	MaxSpeed = 34,
	MaxVertSpeed = 22,
	MaxSpin = 3.5,

	Floats = {
		Vector3.new(-2.48, -0.8, 7.6), Vector3.new(2.48, -0.8, 7.6),
		Vector3.new(-2.48, -0.8, 4.8), Vector3.new(2.48, -0.8, 4.8),
		Vector3.new(-2.48, -0.8, 1.6), Vector3.new(2.48, -0.8, 1.6),
		Vector3.new(-2.48, -0.8, -1.6), Vector3.new(2.48, -0.8, -1.6),
		Vector3.new(-2.24, -0.8, -4.4), Vector3.new(2.24, -0.8, -4.4),
		Vector3.new(-1.84, -0.8, -6.8), Vector3.new(1.84, -0.8, -6.8),
	},
	Length = 16, Beam = 6.4,
	FloorY = -0.4,
	BowPoint = Vector3.new(-1.2, 1.12, -7.8),
	RestHeight = 0.45,
	HullWidths = {3, 3.032, 3.062, 3.072, 3.068, 3.06, 2.937, 2.702, 2.4},
	HullWaterline = {2.771, 2.806, 2.839, 2.852, 2.849, 2.839, 2.709, 2.453, 0},
	WaterBow = 0.92,
}

-- Dart Runabout (Tier 2): a low red deep-V sport boat with a sterndrive. Hardest acceleration so far, fast, light at
-- the stern: it banks hard and the tail steps out in tight turns.
C.DartRunabout = {
	DisplayName = "Dart Runabout",
	Class = "Runabout",
	Description = "A low mahogany speedboat with a long planked foredeck and worn leather seats. It jumps out of the hole and flies, but the tail is light in the turns.",
	Storage = 24,
	Order = 60,
	Drive = "Motor",
	RigName = "Sterndrive", RigSub = "Steer with the wheel",
	UiStats = {Speed = 0.76, Handling = 0.6, Stability = 0.5, Hull = 0.6, Divers = 3},

	Mass = 800,
	Draft = 0.45,
	MaxSubmerge = 1.8,
	HeaveDamping = 0.6,

	ThrustAccel = 18.5,       -- top ~38.1 planed
	ReverseFrac = 0.35,
	ThrottleResponse = 2.6,
	SteerResponse = 5,
	TurnAccel = 1.6, TurnSpeed = 14, TurnLow = 0.25,  -- needs speed to bite, then turns wide
	PlaneSpeed = 16, PlaneTrim = 5, PlaneLift = 0.07, PlaneDrag = 0.4,
	EngineYaw = 0.3, EngineYawPos = 0.3, PropSpin = 36,
	WheelTurn = 1.0,
	EngineSound = "rbxassetid://123587345104059", EnginePitch = 0.72, EngineVolume = 0.5, EngineStart = "EngineCrank",   -- the fast boats keep the outboard loop, deep
	Exhaust = Vector3.new(1.72, 0.86, 9.64),

	DragLin = 0.12, DragQuad = 0.016,
	LatLin = 1.0, LatQuad = 0.4,     -- the tail slides
	YawLin = 1.1, YawQuad = 0.7,
	RollPitchDamp = 1.3,

	Lean = 9,
	Windage = 0.003,
	TailwindBonus = 0.02,
	WindRef = 22,
	FovBoost = 7,
	WindArm = 0.9,
	SlopePush = 0.25,
	Righting = 3.4,

	AirGravity = 90,
	LaunchMinSpeed = 24,
	LaunchProbe = 6,
	LaunchGain = 4,
	AirSpinDamp = 2,
	AirClear = 1.8,
	MaxAirHeight = 24,

	-- lantern: the BoatFX bracket stands on the steel pad on the foredeck
	LanternTop = Vector3.new(0, 3.11, -6.8),
	LanternMount = Vector3.new(0, 3.81, -6.8),
	LanternBracketYaw = 90,
	LanternPostStretch = 1.65,
	LanternGravity = 28,
	LanternOmega = 5.5,
	LanternDamp = 1.6,
	LanternMaxSwing = 0.75,
	LanternMaxAft = 0.38,
	LanternAccelSmooth = 10,

	AnchorRadius = 8,
	AnchorMaxDepth = 70,
	AnchorK = 6,
	AnchorDamp = 1.6,
	AnchorDropSpeed = 4,
	AnchorSinkMax = 38,
	AnchorReelBase = 14,
	AnchorReelCatchUp = 1.5,

	-- driver in the starboard bucket seat, a passenger in the port one, one on the rear bench
	PassengerSeats = {CFrame.new(-1.44, 0.45, 1.4), CFrame.new(0, 0.93, 5.8)},
	PushAccel = 2.2,
	PushReach = 2.2,
	BoardReach = 2.4,
	DeckJumpClear = 2.0,
	DeckLandX = 1.6, DeckLandZ = 4.5,
	MaxLean = 0.42,
	MaxSpeed = 44,
	MaxVertSpeed = 24,
	MaxSpin = 3.5,

	Floats = {
		Vector3.new(-2.64, -0.8, 8.4), Vector3.new(2.64, -0.8, 8.4),
		Vector3.new(-2.72, -0.8, 5.6), Vector3.new(2.72, -0.8, 5.6),
		Vector3.new(-2.72, -0.8, 2.4), Vector3.new(2.72, -0.8, 2.4),
		Vector3.new(-2.56, -0.8, -0.8), Vector3.new(2.56, -0.8, -0.8),
		Vector3.new(-1.84, -0.8, -4), Vector3.new(1.84, -0.8, -4),
		Vector3.new(-1.04, -0.8, -6.4), Vector3.new(1.04, -0.8, -6.4),
	},
	Length = 18, Beam = 6.6,
	FloorY = -0.08,
	BowPoint = Vector3.new(-0.6, 2, -8),
	RestHeight = 0.45,
	HullWidths = {3.08, 3.161, 3.208, 3.208, 3.095, 2.788, 2.231, 1.343, 0.1},
	HullWaterline = {2.841, 2.929, 2.974, 2.943, 2.76, 2.321, 1.591, 0.386, 0},
	WaterBow = 0.89,
}

-- Lagoon Bowrider (Tier 2): the roomy teal family bowrider. Five seats (open bow lounge), steady and comfortable: it
-- holds its line, leans little and turns at a sensible rate; not as quick off the mark as the Dart.
C.LagoonBowrider = {
	DisplayName = "Lagoon Launch",
	Class = "Launch",
	Description = "A roomy old picnic and ferry launch with benches in the open bow, a walk-through between the consoles and a bit of awning aft. Steady, comfortable, and it holds its line.",
	Storage = 28,
	Order = 70,
	Drive = "Motor",
	RigName = "Sterndrive", RigSub = "Steer with the wheel",
	UiStats = {Speed = 0.68, Handling = 0.62, Stability = 0.8, Hull = 0.72, Divers = 5},

	Mass = 1200,
	Draft = 0.45,
	MaxSubmerge = 1.9,
	HeaveDamping = 0.65,

	ThrustAccel = 18.5,       -- top ~35 planed; measured 17.5 -> 27.5 (level with the RIB), 19.5 -> 31.5 (level with the Dart)
	ReverseFrac = 0.4,
	ThrottleResponse = 2.0,
	SteerResponse = 4.5,
	TurnAccel = 1.7, TurnSpeed = 12, TurnLow = 0.3,
	PlaneSpeed = 15, PlaneTrim = 3.5, PlaneLift = 0.05, PlaneDrag = 0.35,
	EngineYaw = 0.3, EngineYawPos = 0.3, PropSpin = 32,
	WheelTurn = 1.0,
	EngineSound = "rbxassetid://9112919271", EnginePitch = 1.2, EngineVolume = 1, EngineStart = "EngineCrank",   -- an old six, smooth with a rattle
	Exhaust = Vector3.new(2.2, 0.96, 11.6),

	DragLin = 0.12, DragQuad = 0.018,
	LatLin = 1.6, LatQuad = 0.65,    -- holds its line
	YawLin = 1.4, YawQuad = 0.9,
	RollPitchDamp = 1.5,

	Lean = 5,
	Windage = 0.0035,
	TailwindBonus = 0.02,
	WindRef = 22,
	FovBoost = 6,
	WindArm = 1.0,
	SlopePush = 0.22,
	Righting = 4,

	AirGravity = 90,
	LaunchMinSpeed = 22,
	LaunchProbe = 6,
	LaunchGain = 3.5,
	AirSpinDamp = 2.2,
	AirClear = 1.8,
	MaxAirHeight = 22,

	-- lantern: the BoatFX bracket stands on the steel pad on the anchor deck at the bow
	LanternTop = Vector3.new(0, 4.19, -10),
	LanternMount = Vector3.new(0, 4.887, -10),
	LanternBracketYaw = 90,
	LanternPostStretch = 1.65,
	LanternGravity = 28,
	LanternOmega = 5.5,
	LanternDamp = 1.6,
	LanternMaxSwing = 0.75,
	LanternMaxAft = 0.38,
	LanternAccelSmooth = 10,

	AnchorRadius = 9,
	AnchorMaxDepth = 70,
	AnchorK = 6,
	AnchorDamp = 1.6,
	AnchorDropSpeed = 4,
	AnchorSinkMax = 38,
	AnchorReelBase = 14,
	AnchorReelCatchUp = 1.5,

	-- driver in the starboard bucket; port bucket; two on the bow lounge facing aft; one on the aft bench
	PassengerSeats = {
		CFrame.new(-2.08, 0.73, 1.2),
		CFrame.new(-1.556, 0.89, -5.0) * CFrame.Angles(0, math.pi, 0),
		CFrame.new(1.556, 0.89, -5.0) * CFrame.Angles(0, math.pi, 0),
		CFrame.new(-1.8, 0.89, 8.2),
	},
	PushAccel = 2.0,
	PushReach = 2.4,
	BoardReach = 2.6,
	DeckJumpClear = 2.0,
	DeckLandX = 0.8, DeckLandZ = 5,   -- the walk-through aisle from the aft bench to the bow lounge
	MaxLean = 0.38,
	MaxSpeed = 40,
	MaxVertSpeed = 24,
	MaxSpin = 3.2,

	Floats = {
		Vector3.new(-3.32, -0.8, 10), Vector3.new(3.32, -0.8, 10),
		Vector3.new(-3.36, -0.8, 6.4), Vector3.new(3.36, -0.8, 6.4),
		Vector3.new(-3.36, -0.8, 2.8), Vector3.new(3.36, -0.8, 2.8),
		Vector3.new(-3.28, -0.8, -0.8), Vector3.new(3.28, -0.8, -0.8),
		Vector3.new(-2.6, -0.8, -4.4), Vector3.new(2.6, -0.8, -4.4),
		Vector3.new(-1.56, -0.8, -7.6), Vector3.new(1.56, -0.8, -7.6),
	},
	Length = 22, Beam = 8,
	FloorY = 0.08,
	BowPoint = Vector3.new(-0.48, 2.6, -10),
	RestHeight = 0.45,
	HullWidths = {3.76, 3.894, 3.937, 3.94, 3.913, 3.666, 2.965, 1.798, 0.12},
	HullWaterline = {3.383, 3.569, 3.64, 3.636, 3.594, 3.212, 2.153, 0, 0},
	WaterBow = 0.87,
}

-- Tidewalker (Tier 3): a white walkaround hardtop fisher after the user's reference photo. Twin outboards (EngineP /
-- EngineS steer, PropP / PropS spin), a cuddy with side decks to walk round to the bow, rods and outriggers on the top.
-- Character: the fisher's boat - heavy, hardly heels, shrugs off chop; quick enough, not a racer.
C.Tidewalker = {
	DisplayName = "Tidewalker",
	Class = "Walkaround",
	Description = "A broad old offshore boat with a high bow, a wheelhouse open at the back and room to fight a fish. Two brass outboards push her, and rough water hardly moves her.",
	Storage = 36,
	Order = 80,
	Drive = "Motor",
	RigName = "Twin Outboards", RigSub = "Steer with the wheel",
	UiStats = {Speed = 0.72, Handling = 0.58, Stability = 0.92, Hull = 0.85, Divers = 5},

	Mass = 4000,
	Draft = 0.5,
	MaxSubmerge = 2.2,
	HeaveDamping = 0.8,       -- a deep, heavy hull: chop barely moves it

	ThrustAccel = 19,         -- formula top ~35.5; 21 measured 34.6 (faster than the Dart), 19 aims at ~32
	ReverseFrac = 0.4,
	ThrottleResponse = 1.4,   -- picks up a little slower than the sport boats
	SteerResponse = 4.0,
	TurnAccel = 1.6, TurnSpeed = 12, TurnLow = 0.3,
	PlaneSpeed = 16, PlaneTrim = 3.0, PlaneLift = 0.05, PlaneDrag = 0.35,
	EngineYaw = 0.3, EngineYawPos = 0.3, PropSpin = 32,
	WheelTurn = 1.0,
	EngineSound = "rbxassetid://9112750448", EnginePitch = 1.05, EngineVolume = 0.6, EngineStart = "EngineDiesel",   -- a working boat: the diesel, a little quicker than the Smack's
	Exhaust = Vector3.new(-1.9, -0.3, 16.3),

	DragLin = 0.12, DragQuad = 0.018,
	LatLin = 1.8, LatQuad = 0.7,     -- deep V + long keel: tracks straight
	YawLin = 1.5, YawQuad = 0.9,
	RollPitchDamp = 2.0,

	Lean = 3,
	Windage = 0.003,
	TailwindBonus = 0.02,
	WindRef = 22,
	FovBoost = 5,
	WindArm = 1.0,
	SlopePush = 0.18,
	Righting = 5,

	AirGravity = 90,
	LaunchMinSpeed = 24,
	LaunchProbe = 7,
	LaunchGain = 3.0,
	AirSpinDamp = 2.4,
	AirClear = 2.0,
	MaxAirHeight = 20,

	-- lantern: the BoatFX bracket stands on the steel pad on the foredeck, ahead of the cuddy's nose
	LanternTop = Vector3.new(0, 5.412, -10.48),
	LanternMount = Vector3.new(0, 6.112, -10.48),
	LanternBracketYaw = 90,
	LanternPostStretch = 1.65,
	LanternGravity = 28,
	LanternOmega = 5.5,
	LanternDamp = 1.6,
	LanternMaxSwing = 0.75,
	LanternMaxAft = 0.38,
	LanternAccelSmooth = 10,

	AnchorRadius = 10,
	AnchorMaxDepth = 70,
	AnchorK = 6,
	AnchorDamp = 1.6,
	AnchorDropSpeed = 4,
	AnchorSinkMax = 38,
	AnchorReelBase = 14,
	AnchorReelCatchUp = 1.5,

	-- driver on the leaning post to starboard; port helm seat; two fold-down transom seats; the cooler (facing aft)
	PassengerSeats = {
		CFrame.new(-1.44, 1.93, -0.2),
		CFrame.new(-2.72, 1.97, 13.16),
		CFrame.new(2.72, 1.97, 13.16),
		CFrame.new(0, 1.77, 3.68) * CFrame.Angles(0, math.pi, 0),
	},
	PushAccel = 2.0,
	PushReach = 2.6,
	BoardReach = 2.8,
	DeckJumpClear = 3.6,      -- the gunwale stands ~3.2 studs above the Root
	DeckLandX = 2.6, DeckLandZ = 6.5,   -- lands in the cockpit beside the cooler (or on a side deck from the bow)
	MaxLean = 0.3,
	MaxSpeed = 46,
	MaxVertSpeed = 24,
	MaxSpin = 3.0,

	Floats = {
		Vector3.new(-3.84, -0.8, 12.8), Vector3.new(3.84, -0.8, 12.8),
		Vector3.new(-3.96, -0.8, 8.8), Vector3.new(3.96, -0.8, 8.8),
		Vector3.new(-4, -0.8, 4.8), Vector3.new(4, -0.8, 4.8),
		Vector3.new(-4, -0.8, 0.8), Vector3.new(4, -0.8, 0.8),
		Vector3.new(-3.92, -0.8, -3.2), Vector3.new(3.92, -0.8, -3.2),
		Vector3.new(-3.16, -0.8, -7.2), Vector3.new(3.16, -0.8, -7.2),
		Vector3.new(-1.96, -0.8, -10.4), Vector3.new(1.96, -0.8, -10.4),
	},
	Length = 28, Beam = 9.5,
	FloorY = 0.4,   HoldY = -1.2,   -- the cabin sole: the sea is kept below it

	BowPoint = Vector3.new(0, 4.61, -14.48),
	RestHeight = 0.5,
	HullWidths = {4.32, 4.601, 4.699, 4.728, 4.728, 4.659, 4.156, 2.831, 0.195},
	HullWaterline = {3.793, 4.117, 4.257, 4.277, 4.134, 3.669, 1.908, 0, 0},
	WaterBow = 0.827,
}

-- Stormdart (Tier 3): a long, low stepped-hull sport boat, graphite with a yellow lightning stripe, twin black
-- outboards (EngineP / EngineS). Character: the fastest boat below the yachts - hardest pick-up, wide turns, the tail
-- slides. Thrust sets the pick-up; DragQuad is solved for the top speed (low drag = a slippery stepped hull).
C.Stormdart = {
	DisplayName = "Stormdart",
	Class = "Sport",
	Description = "A long black boat that used to carry rum at night. Two big outboards, two standing bolsters and a bench. Give her room to turn.",
	Storage = 40,
	Order = 90,
	Drive = "Motor",
	RigName = "Twin Outboards", RigSub = "Steer with the wheel",
	UiStats = {Speed = 0.92, Handling = 0.5, Stability = 0.55, Hull = 0.7, Divers = 3},

	Mass = 3000,
	Draft = 0.45,
	MaxSubmerge = 1.8,
	HeaveDamping = 0.6,

	ThrustAccel = 24,         -- the hardest pick-up on the ladder; formula top ~54
	ReverseFrac = 0.35,
	ThrottleResponse = 3.0,
	SteerResponse = 5,
	TurnAccel = 1.0, TurnSpeed = 18, TurnLow = 0.22,  -- needs a lot of speed to bite: wide arcs (1.3 turned as tight as the Gilt, 0.70 rad/s)
	PlaneSpeed = 18, PlaneTrim = 5.5, PlaneLift = 0.08, PlaneDrag = 0.4,
	EngineYaw = 0.28, EngineYawPos = 0.28, PropSpin = 40,
	WheelTurn = 1.0,
	EngineSound = "rbxassetid://123587345104059", EnginePitch = 0.62, EngineVolume = 0.6, EngineStart = "EngineCrank",   -- the deepest of the fast ones
	Exhaust = Vector3.new(2.94, 3.35, 18.2),

	DragLin = 0.10, DragQuad = 0.0106,
	LatLin = 0.9, LatQuad = 0.35,    -- the tail slides
	YawLin = 1.0, YawQuad = 0.7,
	RollPitchDamp = 1.3,

	Lean = 8,
	Windage = 0.0028,
	TailwindBonus = 0.02,
	WindRef = 22,
	FovBoost = 9,
	WindArm = 0.9,
	SlopePush = 0.25,
	Righting = 3.6,

	AirGravity = 90,
	LaunchMinSpeed = 28,
	LaunchProbe = 7,
	LaunchGain = 3.5,
	AirSpinDamp = 2.2,
	AirClear = 1.8,
	MaxAirHeight = 24,

	-- lantern: the BoatFX bracket stands on the steel pad on the long foredeck
	LanternTop = Vector3.new(0, 3.587, -10.2),
	LanternMount = Vector3.new(0, 4.287, -10.2),
	LanternBracketYaw = 90,
	LanternPostStretch = 1.65,
	LanternGravity = 28,
	LanternOmega = 5.5,
	LanternDamp = 1.6,
	LanternMaxSwing = 0.75,
	LanternMaxAft = 0.38,
	LanternAccelSmooth = 10,

	AnchorRadius = 10,
	AnchorMaxDepth = 70,
	AnchorK = 6,
	AnchorDamp = 1.6,
	AnchorDropSpeed = 4,
	AnchorSinkMax = 38,
	AnchorReelBase = 14,
	AnchorReelCatchUp = 1.5,

	-- driver in the starboard bolster; the port bolster; the rear bench
	PassengerSeats = {
		CFrame.new(-1.52, 1.53, 2.4),
		CFrame.new(0, 1.53, 12.32),
	},
	PushAccel = 2.0,
	PushReach = 2.6,
	BoardReach = 2.8,
	DeckJumpClear = 2.4,
	DeckLandX = 2.2, DeckLandZ = 6,     -- the open floor between the bolsters and the rear bench
	MaxLean = 0.42,
	MaxSpeed = 64,
	MaxVertSpeed = 26,
	MaxSpin = 3.2,

	Floats = {
		Vector3.new(-3.4, -0.8, 13.6), Vector3.new(3.4, -0.8, 13.6),
		Vector3.new(-3.52, -0.8, 9.6), Vector3.new(3.52, -0.8, 9.6),
		Vector3.new(-3.56, -0.8, 5.6), Vector3.new(3.56, -0.8, 5.6),
		Vector3.new(-3.52, -0.8, 1.6), Vector3.new(3.52, -0.8, 1.6),
		Vector3.new(-3.12, -0.8, -2.4), Vector3.new(3.12, -0.8, -2.4),
		Vector3.new(-2.36, -0.8, -6.4), Vector3.new(2.36, -0.8, -6.4),
		Vector3.new(-1.48, -0.8, -10), Vector3.new(1.48, -0.8, -10),
	},
	Length = 30, Beam = 8.5,
	FloorY = 0,
	BowPoint = Vector3.new(-0.4, 2.562, -13.2),
	RestHeight = 0.45,
	HullWidths = {3.92, 4.117, 4.172, 4.179, 3.96, 3.368, 2.486, 1.535, 0.12},
	HullWaterline = {3.24, 3.438, 3.51, 3.497, 3.162, 2.187, 0.552, 0, 0},
	WaterBow = 0.765,
}

-- Harbour Cruiser (Tier 3): a sand-and-white express cruiser with a deckhouse (cabin below), a radar arch, a U lounge
-- round a teak table, a wet bar and a teak swim platform. Twin inboards (RudderP / RudderS steer, PropP / PropS spin).
-- Character: the big comfortable boat - heavy, slow to spool up, smooth in chop, wide sensible turns, six aboard.
C.HarbourCruiser = {
	DisplayName = "Harbour Cruiser",
	Class = "Cruiser",
	Description = "The old harbour pilot's boat, with a dry wheelhouse, a stove and a table for the crew. Twin engines and room for six; she stays steady when it blows.",
	Storage = 48,
	Order = 100,
	Drive = "Motor",
	RigName = "Twin Inboards", RigSub = "Steer with the wheel",
	UiStats = {Speed = 0.78, Handling = 0.5, Stability = 0.95, Hull = 0.92, Divers = 6},

	Mass = 7000,
	Draft = 0.55,
	MaxSubmerge = 2.4,
	HeaveDamping = 0.85,      -- the heaviest hull on the ladder so far: it rides over chop

	ThrustAccel = 25,         -- formula top ~40 (heavy hulls measure ~92% of it)
	ReverseFrac = 0.45,
	ThrottleResponse = 1.2,   -- big diesels spool up slowly
	SteerResponse = 3.5,
	TurnAccel = 1.3, TurnSpeed = 12, TurnLow = 0.35,  -- rudders in the prop wash: a little bite even slow
	PlaneSpeed = 17, PlaneTrim = 2.5, PlaneLift = 0.04, PlaneDrag = 0.3,
	EngineYaw = 0.45, EngineYawPos = 0.45, PropSpin = 24,
	WheelTurn = 1.0,
	EngineSound = "rbxassetid://9112750448", EnginePitch = 0.85, EngineVolume = 0.6, EngineStart = "EngineDiesel",   -- the diesel loop, deeper than the Smack
	Exhaust = Vector3.new(0, 8.6, -1.3),

	DragLin = 0.12, DragQuad = 0.018,
	LatLin = 2.0, LatQuad = 0.8,
	YawLin = 1.6, YawQuad = 1.0,
	RollPitchDamp = 2.2,

	Lean = 2.5,
	Windage = 0.0035,         -- tall deckhouse and arch
	TailwindBonus = 0.02,
	WindRef = 22,
	FovBoost = 5,
	WindArm = 1.2,
	SlopePush = 0.15,
	Righting = 5.5,

	AirGravity = 90,
	LaunchMinSpeed = 26,
	LaunchProbe = 8,
	LaunchGain = 2.6,
	AirSpinDamp = 2.6,
	AirClear = 2.2,
	MaxAirHeight = 16,

	-- lantern: the BoatFX bracket stands on the steel pad on the foredeck, by the windlass
	LanternTop = Vector3.new(0, 5.726, -14.8),
	LanternMount = Vector3.new(0, 6.426, -14.8),
	LanternBracketYaw = 90,
	LanternPostStretch = 1.65,
	LanternGravity = 28,
	LanternOmega = 5.5,
	LanternDamp = 1.6,
	LanternMaxSwing = 0.75,
	LanternMaxAft = 0.38,
	LanternAccelSmooth = 10,

	AnchorRadius = 11,
	AnchorMaxDepth = 70,
	AnchorK = 6,
	AnchorDamp = 1.6,
	AnchorDropSpeed = 4,
	AnchorSinkMax = 38,
	AnchorReelBase = 14,
	AnchorReelCatchUp = 1.5,

	-- driver to starboard on the double helm seat; its port half; two on the aft bench; two on the port side bench
	-- (facing inboard, across the teak table)
	PassengerSeats = {
		CFrame.new(0.48, 2.53, 5.2),
		CFrame.new(1.8, 2.65, 15.4),
		CFrame.new(-1.0, 2.65, 15.4),
		CFrame.new(-3.928, 2.65, 12.8) * CFrame.Angles(0, -math.pi / 2, 0),
		CFrame.new(-3.928, 2.65, 10.0) * CFrame.Angles(0, -math.pi / 2, 0),
	},
	PushAccel = 1.8,
	PushReach = 2.8,
	BoardReach = 4.0,         -- the swim platform sticks out 2.4 studs past the transom
	DeckJumpClear = 5.0,      -- over the cockpit sides (~3.6) and the aft bench back (4.2) from the platform; tested from the
	                          -- side and the stern
	BoardZMin = 9,            -- only beside the cockpit / off the stern: beside the deckhouse the lift bounced off the rails
	DeckLandX = 2.6, DeckLandZ = 2.5, DeckLandZ0 = 11,   -- always lands in the open cockpit, never on the deckhouse
	MaxLean = 0.28,
	MaxSpeed = 48,
	MaxVertSpeed = 22,
	MaxSpin = 2.8,

	Floats = {
		Vector3.new(-4.44, -0.8, 15.6), Vector3.new(4.44, -0.8, 15.6),
		Vector3.new(-4.56, -0.8, 11.2), Vector3.new(4.56, -0.8, 11.2),
		Vector3.new(-4.64, -0.8, 6.8), Vector3.new(4.64, -0.8, 6.8),
		Vector3.new(-4.64, -0.8, 2.4), Vector3.new(4.64, -0.8, 2.4),
		Vector3.new(-4.56, -0.8, -2), Vector3.new(4.56, -0.8, -2),
		Vector3.new(-3.88, -0.8, -6.4), Vector3.new(3.88, -0.8, -6.4),
		Vector3.new(-2.8, -0.8, -10.4), Vector3.new(2.8, -0.8, -10.4),
		Vector3.new(-1.76, -0.8, -13.2), Vector3.new(1.76, -0.8, -13.2),
	},
	Length = 34, Beam = 11,
	FloorY = 1.0,   HoldY = -0.8,   -- the cabin sole: the sea is kept below it

	BowPoint = Vector3.new(0, 4.742, -17.68),
	RestHeight = 0.55,
	HullWidths = {5.224, 5.392, 5.492, 5.498, 5.5, 5.104, 4.026, 2.316, 0.261},
	HullWaterline = {4.106, 4.738, 5.04, 5.092, 5.015, 4.221, 2.399, 0, 0},
	WaterBow = 0.827,
}

-- Gilt Launch (Tier 3): an original varnished-mahogany launch with gold trim - ivory boot stripe, gold sheer line and
-- stem band, caulked decks, two bottle-green leather cockpits, brass cowl vents, a single inboard (Rudder / Prop).
-- Character: the premium handler - quick pick-up, the sharpest, most exact turns on the ladder, no tail slide.
C.GiltLaunch = {
	DisplayName = "Gilt Launch",
	Class = "Launch",
	Description = "A dark walnut launch with two leather cockpits and old brass, the richest small boat in the harbour. She is quick, and goes exactly where you point her.",
	Storage = 52,
	Order = 110,
	Drive = "Motor",
	RigName = "Inboard", RigSub = "Steer with the wheel",
	UiStats = {Speed = 0.86, Handling = 0.92, Stability = 0.75, Hull = 0.82, Divers = 5},

	Mass = 3500,
	Draft = 0.45,
	MaxSubmerge = 1.9,
	HeaveDamping = 0.7,

	ThrustAccel = 23,         -- formula top ~52; 21 (DragQuad 0.012) measured 39.5–41.8, barely over the Cruiser
	ReverseFrac = 0.45,
	ThrottleResponse = 2.4,   -- quick
	SteerResponse = 5.5,      -- precise: the rudder answers at once
	TurnAccel = 2.7, TurnSpeed = 12, TurnLow = 0.3,   -- the sharpest turns on the ladder (1.9 measured 0.65 rad/s, no better than the rest)
	PlaneSpeed = 17, PlaneTrim = 3.5, PlaneLift = 0.06, PlaneDrag = 0.35,
	EngineYaw = 0.5, EngineYawPos = 0.5, PropSpin = 34,
	WheelTurn = 1.0,
	EngineSound = "rbxassetid://9112919271", EnginePitch = 1.05, EngineVolume = 1.05, EngineStart = "EngineCrank",   -- the old six again, lower
	Exhaust = Vector3.new(1.36, 0.14, 15.5),

	DragLin = 0.10, DragQuad = 0.010,     -- 0.012 topped out ~41 (air drag, Windage·v², is not in the formula)
	LatLin = 2.2, LatQuad = 0.9,     -- long straight keel: it grips, never slides
	YawLin = 1.8, YawQuad = 1.0,     -- and stops turning the moment the wheel centres
	RollPitchDamp = 1.8,

	Lean = 4,
	Windage = 0.0026,
	TailwindBonus = 0.02,
	WindRef = 22,
	FovBoost = 7,
	WindArm = 0.9,
	SlopePush = 0.2,
	Righting = 4.5,

	AirGravity = 90,
	LaunchMinSpeed = 26,
	LaunchProbe = 7,
	LaunchGain = 3.0,
	AirSpinDamp = 2.6,
	AirClear = 1.8,
	MaxAirHeight = 20,

	-- lantern: the BoatFX bracket stands on the steel pad on the foredeck, ahead of the cowl vents
	LanternTop = Vector3.new(0, 3.616, -9.6),
	LanternMount = Vector3.new(0, 4.316, -9.6),
	LanternBracketYaw = 90,
	LanternPostStretch = 1.65,
	LanternGravity = 28,
	LanternOmega = 5.5,
	LanternDamp = 1.6,
	LanternMaxSwing = 0.75,
	LanternMaxAft = 0.38,
	LanternAccelSmooth = 10,

	AnchorRadius = 10,
	AnchorMaxDepth = 70,
	AnchorK = 6,
	AnchorDamp = 1.6,
	AnchorDropSpeed = 4,
	AnchorSinkMax = 38,
	AnchorReelBase = 14,
	AnchorReelCatchUp = 1.5,

	-- driver to starboard on the helm bench; its port half; three across the aft bench
	PassengerSeats = {
		CFrame.new(-1.6, 0.81, 0),
		CFrame.new(2.2, 0.81, 9.6),
		CFrame.new(0, 0.81, 9.6),
		CFrame.new(-2.2, 0.81, 9.6),
	},
	PushAccel = 2.0,
	PushReach = 2.6,
	BoardReach = 2.8,
	DeckJumpClear = 2.4,      -- the coamings stand ~2.2 studs above the Root
	DeckLandX = 2.6, DeckLandZ = 5, DeckLandZ0 = 5,   -- the two cockpits and the engine deck between them
	MaxLean = 0.32,
	MaxSpeed = 56,
	MaxVertSpeed = 24,
	MaxSpin = 3.0,

	Floats = {
		Vector3.new(-3.4, -0.8, 14), Vector3.new(3.4, -0.8, 14),
		Vector3.new(-3.6, -0.8, 10.4), Vector3.new(3.6, -0.8, 10.4),
		Vector3.new(-3.68, -0.8, 6.8), Vector3.new(3.68, -0.8, 6.8),
		Vector3.new(-3.68, -0.8, 3.2), Vector3.new(3.68, -0.8, 3.2),
		Vector3.new(-3.56, -0.8, -0.4), Vector3.new(3.56, -0.8, -0.4),
		Vector3.new(-3, -0.8, -4), Vector3.new(3, -0.8, -4),
		Vector3.new(-2.2, -0.8, -7.6), Vector3.new(2.2, -0.8, -7.6),
		Vector3.new(-1.32, -0.8, -10.8), Vector3.new(1.32, -0.8, -10.8),
	},
	Length = 30, Beam = 9,
	FloorY = 0,
	BowPoint = Vector3.new(0, 2.751, -14.88),
	RestHeight = 0.45,
	HullWidths = {3.84, 4.232, 4.371, 4.39, 4.268, 3.653, 2.677, 1.544, 0.12},
	HullWaterline = {2.598, 3.58, 3.806, 3.825, 3.614, 2.845, 1.705, 0.116, 0},
	WaterBow = 0.875,
}

-- Moonrise Flybridge (Tier 4): an original midnight-blue flybridge yacht - moon-silver boot, sheer and rub stripes, crescent
-- badges, a solid saloon (not walk-in: my call, the decks and the flybridge are the play space), a cockpit lounge with a
-- swim platform, stairs up the starboard side to a flybridge helm and lounge under a hardtop. Twin inboards
-- (RudderP/S, PropP/S). Character: the first yacht - steady, roomy (8 aboard), quick for its size, slow to turn.
C.MoonriseFly = {
	DisplayName = "Moonrise Steam Yacht",
	Class = "Yacht",
	Description = "An old two-deck steam yacht in faded midnight blue, with a panelled saloon, a stern lounge and stairs up to the wheel under a canvas awning. Steady in a swell, quick for its size, room for eight.",
	Storage = 80,
	Order = 130,
	Drive = "Motor",
	RigName = "Twin Screws", RigSub = "Steer from the upper deck",
	UiStats = {Speed = 0.84, Handling = 0.45, Stability = 0.97, Hull = 0.95, Divers = 8},

	Mass = 18000,
	Draft = 0.6,
	MaxSubmerge = 2.8,
	HeaveDamping = 0.9,       -- a big hull: it rides over chop

	ThrustAccel = 28,         -- formula top ~53; Windage (tall flybridge) takes it to ~41 into the wind, ~48 with it
	ReverseFrac = 0.45,
	ThrottleResponse = 1.1,
	SteerResponse = 3.2,
	TurnAccel = 1.4, TurnSpeed = 11, TurnLow = 0.35,  -- 1.2 measured 0.44 rad/s at full speed: too sluggish
	PlaneSpeed = 18, PlaneTrim = 2.0, PlaneLift = 0.03, PlaneDrag = 0.3,
	EngineYaw = 0.45, EngineYawPos = 0.45, PropSpin = 24,
	WheelTurn = 1.0,
	EngineSound = "rbxassetid://9112750448", EnginePitch = 0.78, EngineVolume = 0.65, EngineStart = "EngineDiesel",   -- the diesel loop, a touch deeper
	Exhaust = Vector3.new(0, 21.4, 6.8),

	DragLin = 0.12, DragQuad = 0.011,     -- 0.013 measured 39.2 into a 13-stud wind, no faster than the Cruiser
	LatLin = 2.0, LatQuad = 0.8,
	YawLin = 1.6, YawQuad = 1.0,
	RollPitchDamp = 2.4,

	Lean = 2.0,
	Windage = 0.0035,
	TailwindBonus = 0.02,
	WindRef = 22,
	FovBoost = 5,
	WindArm = 1.4,            -- tall: the flybridge catches the wind
	SlopePush = 0.12,
	Righting = 6.0,

	AirGravity = 90,
	LaunchMinSpeed = 60,      -- above its top speed: a yacht never leaves the water
	LaunchProbe = 9,
	LaunchGain = 2.4,
	AirSpinDamp = 2.6,
	AirClear = 2.4,
	MaxAirHeight = 14,

	-- lantern: the BoatFX bracket stands on the steel pad on the foredeck, ahead of the sun pad
	LanternTop = Vector3.new(0, 6.585, -21.4),
	LanternMount = Vector3.new(0, 7.285, -21.4),
	LanternBracketYaw = 90,
	LanternPostStretch = 1.65,
	LanternGravity = 28,
	LanternOmega = 5.5,
	LanternDamp = 1.6,
	LanternMaxSwing = 0.75,
	LanternMaxAft = 0.38,
	LanternAccelSmooth = 10,

	AnchorRadius = 12,
	AnchorMaxDepth = 70,
	AnchorK = 6,
	AnchorDamp = 1.6,
	AnchorDropSpeed = 4,
	AnchorSinkMax = 38,
	AnchorReelBase = 14,
	AnchorReelCatchUp = 1.5,

	-- driver to starboard on the flybridge helm bench; its port half; two on the flybridge lounge and three on the cockpit
	-- sofa (both port side, facing inboard); one on the foredeck sun pad
	PassengerSeats = {
		CFrame.new(-1.68, 11.6, -2.8),
		CFrame.new(-5.892, 11.6, 15.0) * CFrame.Angles(0, -math.pi / 2, 0),
		CFrame.new(-5.892, 11.6, 12.6) * CFrame.Angles(0, -math.pi / 2, 0),
		CFrame.new(-5.888, 3.08, 20.4) * CFrame.Angles(0, -math.pi / 2, 0),
		CFrame.new(-5.888, 3.08, 18.0) * CFrame.Angles(0, -math.pi / 2, 0),
		CFrame.new(-5.888, 3.08, 15.6) * CFrame.Angles(0, -math.pi / 2, 0),
		CFrame.new(0, 5.488, -16),
	},
	PushAccel = 1.6,
	PushReach = 3.0,
	BoardReach = 4.0,         -- the swim platform sticks out 2.4 studs past the transom
	DeckJumpClear = 6.4,      -- real feet (DeckJumpLift measures them exactly) over the transom (4.2) and the bulwarks (4.8)
	DeckJumpLift = true,      -- up first, then inboard: pushed inboard from the start, a side jump wedged on the flared bulwark
	BoardZMin = 22,           -- off the stern only (over the swim platform): from the sides the stairs (starboard) and
	                          -- the tall flared bulwarks caught the jump
	DeckLandX = 1.0, DeckLandZ = 3, DeckLandZ0 = 16,     -- the open cockpit floor between the table and the stairs; aimed
	                          -- well forward: the jump peaks low, and aimed at the transom (18.4 +-4) it dropped on the platform
	MaxLean = 0.25,
	MaxSpeed = 56,
	MaxVertSpeed = 20,
	MaxSpin = 2.4,

	Floats = {
		Vector3.new(-6, -0.8, 21.2), Vector3.new(6, -0.8, 21.2),
		Vector3.new(-6.16, -0.8, 16.4), Vector3.new(6.16, -0.8, 16.4),
		Vector3.new(-6.28, -0.8, 11.2), Vector3.new(6.28, -0.8, 11.2),
		Vector3.new(-6.28, -0.8, 5.6), Vector3.new(6.28, -0.8, 5.6),
		Vector3.new(-6.28, -0.8, 0), Vector3.new(6.28, -0.8, 0),
		Vector3.new(-6.12, -0.8, -5.6), Vector3.new(6.12, -0.8, -5.6),
		Vector3.new(-5.28, -0.8, -10.8), Vector3.new(5.28, -0.8, -10.8),
		Vector3.new(-4.12, -0.8, -15.2), Vector3.new(4.12, -0.8, -15.2),
		Vector3.new(-2.68, -0.8, -19.2), Vector3.new(2.68, -0.8, -19.2),
	},
	Length = 48, Beam = 15,
	FloorY = 1.4,   HoldY = -1.28,   -- the cabin sole: the sea is kept below it

	BowPoint = Vector3.new(0, 5.95, -25.68),
	RestHeight = 0.6,
	HullWidths = {7.04, 7.32, 7.48, 7.5, 7.48, 7.08, 5.68, 3.4, 0.776},
	HullWaterline = {6.1, 6.345, 6.872, 6.931, 6.878, 6.012, 4.05, 1.785, 0},
	WaterBow = 0.955,
}

-- Saltwind Sloop (Tier 4): an original cruising sloop - salt-white hull, storm-teal stripes, red antifouling; a low
-- coachroof (solid, not walk-in: my call) with a teal sprayhood, a teak cockpit with benches and a pedestal wheel, lifelines
-- with boarding gates, a furled jib and a full-batten main that BoatClient swings on the SailMotor. Drive "Motor" (a
-- saildrive auxiliary, ~30 flat out) plus SailBonus: with the wind abeam or behind and W held, the main adds up to
-- 1.9 x ThrustAccel at full wind (~40 on a reach in the usual 12-stud wind). Character: slow under power, the fastest
-- tier-4 hull on a reach, nothing into the wind.
C.SaltwindSloop = {
	DisplayName = "Saltwind Sloop",
	Class = "Yacht",
	Description = "An old pilot cutter with a gaff mainsail and a small engine under the bridge deck. Turn the sail with Q and E until the wind fills it, and she leaves bigger boats behind.",
	Storage = 60,
	Order = 120,
	Drive = "Motor",
	RigName = "Sloop + Auxiliary", RigSub = "+190% pull in fair wind",
	UiStats = {Speed = 0.62, Handling = 0.6, Stability = 0.9, Hull = 0.82, Divers = 6},
	SailBonus = 1.9,          -- 1.65 measured 36.8 on a reach in an 11-stud wind (25.7 into it); 1.9: 40.3. In a gale the formula
	                          -- gives ~56, but BoatPhysics clamps the speed to MaxSpeed (43) every step, under the seize line (53.75)

	Mass = 9000,
	Draft = 0.55,
	MaxSubmerge = 2.4,
	HeaveDamping = 0.8,

	ThrustAccel = 14,         -- formula top ~30.6 under power alone
	ReverseFrac = 0.45,
	ThrottleResponse = 1.2,
	SteerResponse = 3.4,
	TurnAccel = 1.6, TurnSpeed = 9, TurnLow = 0.4,   -- a deep spade rudder: it bites early
	EngineYaw = 0.5, EngineYawPos = 0.5, PropSpin = 20,
	WheelTurn = 1.1,
	EngineSound = "rbxassetid://9112919458", EnginePitch = 1.05, EngineVolume = 0.55, EngineStart = "EngineCrank",   -- a small quiet auxiliary
	Exhaust = Vector3.new(3.04, 0.6, 18.6),

	DragLin = 0.12, DragQuad = 0.011,     -- displacement hull: no planing
	LatLin = 2.4, LatQuad = 0.9,          -- the fin keel holds her against leeway
	YawLin = 1.6, YawQuad = 1.0,
	RollPitchDamp = 2.2,

	Lean = 3.0,
	Windage = 0.0025,         -- the mast and furled jib: ~25 motoring into a 12-stud wind
	TailwindBonus = 0.04,
	WindRef = 22,
	FovBoost = 5,
	WindArm = 1.2,
	SlopePush = 0.12,
	Righting = 5.5,

	AirGravity = 90,
	LaunchMinSpeed = 60,      -- above its top speed: a keelboat never leaves the water
	LaunchProbe = 9,
	LaunchGain = 2.4,
	AirSpinDamp = 2.6,
	AirClear = 2.4,
	MaxAirHeight = 14,

	-- lantern: the BoatFX bracket stands on the steel pad on the foredeck, ahead of the hatch and clear of the forestay
	LanternTop = Vector3.new(0, 3.995, -13.4),
	LanternMount = Vector3.new(0, 4.895, -13.4),
	LanternBracketYaw = 90,
	LanternPostStretch = 1.65,
	LanternGravity = 28,
	LanternOmega = 5.5,
	LanternDamp = 1.6,
	LanternMaxSwing = 0.75,
	LanternMaxAft = 0.38,
	LanternAccelSmooth = 10,

	AnchorRadius = 10,
	AnchorMaxDepth = 70,
	AnchorK = 6,
	AnchorDamp = 1.6,
	AnchorDropSpeed = 4,
	AnchorSinkMax = 38,
	AnchorReelBase = 14,
	AnchorReelCatchUp = 1.5,

	-- driver on the transom bench behind the pedestal; two on each cockpit bench (facing inboard), one on the foredeck
	-- bean bag
	PassengerSeats = {
		CFrame.new(-2.84, 2.28, 14.2) * CFrame.Angles(0, -math.pi / 2, 0),
		CFrame.new(-2.84, 2.28, 11.2) * CFrame.Angles(0, -math.pi / 2, 0),
		CFrame.new(2.84, 2.28, 14.2) * CFrame.Angles(0, math.pi / 2, 0),
		CFrame.new(2.84, 2.28, 11.2) * CFrame.Angles(0, math.pi / 2, 0),
		CFrame.new(0, 3.42, -7.8),
	},
	PushAccel = 1.6,
	PushReach = 3.0,
	BoardReach = 1.5,         -- 2.5: a jump from 7.9 out had not crossed the side deck when the R6 feet (no leg collision) dropped
	                          -- to 1 stud above it, so the humanoid landed there
	DeckJumpClear = 7.5,      -- real feet over the coaming backrests (3.4) in the boarding gates and the pushpit rails (5.2);
	                          -- 6.0 / 7.0 from the edge of BoardReach came down on the side deck against the coaming
	DeckJumpLift = true,      -- up first, then inboard: pushed inboard from the start (clear 5.2) a gate jump hit the coaming
	                          -- and stuck on the narrow side deck outside it
	BoardZMin = 6,            -- beside the cockpit (the lifeline gates) or off the stern; forward the lifelines stop it
	DeckLandX = 1.4, DeckLandZ = 1.6, DeckLandZ0 = 11.1,   -- the cockpit floor between the benches, ahead of the pedestal
	MaxLean = 0.3,
	MaxSpeed = 43,            -- 1.25 x = 53.75: a full-wind reach (~48) stays under the seizure line
	MaxVertSpeed = 18,
	MaxSpin = 2.6,

	Floats = {
		Vector3.new(-4.08, -0.8, 16.4), Vector3.new(4.08, -0.8, 16.4),
		Vector3.new(-4.32, -0.8, 12.4), Vector3.new(4.32, -0.8, 12.4),
		Vector3.new(-4.52, -0.8, 8.4), Vector3.new(4.52, -0.8, 8.4),
		Vector3.new(-4.6, -0.8, 4.4), Vector3.new(4.6, -0.8, 4.4),
		Vector3.new(-4.64, -0.8, 0.4), Vector3.new(4.64, -0.8, 0.4),
		Vector3.new(-4.52, -0.8, -3.6), Vector3.new(4.52, -0.8, -3.6),
		Vector3.new(-4, -0.8, -7.6), Vector3.new(4, -0.8, -7.6),
		Vector3.new(-3.04, -0.8, -11.6), Vector3.new(3.04, -0.8, -11.6),
		Vector3.new(-1.88, -0.8, -15.2), Vector3.new(1.88, -0.8, -15.2),
	},
	Length = 38, Beam = 11,
	FloorY = 0.88,   HoldY = -1.6,   -- the cabin sole: the sea is kept below it

	BowPoint = Vector3.new(0, 3.4, -19.72),
	RestHeight = 0.5,
	HullWidths = {4.52, 5.091, 5.37, 5.48, 5.5, 5.145, 4.036, 2.3, 0.199},
	HullWaterline = {0, 3.49, 4.449, 4.756, 4.779, 4.164, 2.532, 0, 0},
	WaterBow = 0.863,
}

-- Stormwall Explorer (Tier 4): an original steel expedition yacht - storm-green hull, black boot stripe over oxblood
-- antifouling, round portholes, a raked and flared bow with high bulwarks. A solid deckhouse (not walk-in: my call) with
-- walk-round side decks, an open teak working deck aft, a wide stair to a boat deck (orange tender, folded crane) and an
-- open-backed pilothouse with reverse-raked windows and a ship's wheel; a mast-stack with radars. Twin inboards.
-- Character: the steadiest hull in the game (rides any sea), slow to turn, a touch slower than the Moonrise.
C.StormwallExplorer = {
	DisplayName = "Stormwall Explorer",
	Class = "Yacht",
	Description = "A heavy old expedition steamer, iron-plated and riveted to push into the storm wall, with a working aft deck, a derrick, a tender and a pilothouse up top. Slow to turn, steady in any sea, room for ten.",
	Storage = 100,
	Order = 140,
	Drive = "Motor",
	RigName = "Twin Screws", RigSub = "Steer from the pilothouse",
	UiStats = {Speed = 0.8, Handling = 0.36, Stability = 1.0, Hull = 1.0, Divers = 10},

	Mass = 45000,
	Draft = 0.65,
	MaxSubmerge = 3.0,
	HeaveDamping = 1.0,       -- the heaviest hull yet: it shoulders through chop

	ThrustAccel = 23.5,       -- formula top ~48; windage should take the measured pair to ~38 into the wind, ~44 with it
	                          -- (the Moonrise: formula 53, measured 41.5 / 48.3)
	ReverseFrac = 0.45,
	ThrottleResponse = 0.9,
	SteerResponse = 2.8,
	TurnAccel = 1.25, TurnSpeed = 10, TurnLow = 0.32,
	PlaneSpeed = 20, PlaneTrim = 1.0, PlaneLift = 0.015, PlaneDrag = 0.3,   -- a displacement hull: the bow barely lifts
	EngineYaw = 0.45, EngineYawPos = 0.45, PropSpin = 20,
	WheelTurn = 0.9,
	EngineSound = "rbxassetid://9112889042", EnginePitch = 0.62, EngineVolume = 0.6, EngineStart = "EngineSteam",   -- a steam engine's chuff, slowed to a thump
	Exhaust = Vector3.new(0, 21.84, 2.4),

	DragLin = 0.12, DragQuad = 0.011,
	LatLin = 2.2, LatQuad = 0.9,
	YawLin = 1.8, YawQuad = 1.1,
	RollPitchDamp = 2.8,

	Lean = 1.6,
	Windage = 0.0035,
	TailwindBonus = 0.02,
	WindRef = 22,
	FovBoost = 4,
	WindArm = 1.5,            -- the pilothouse and mast-stack stand tall
	SlopePush = 0.1,
	Righting = 7.0,

	AirGravity = 90,
	LaunchMinSpeed = 60,      -- above its top speed: it never leaves the water
	LaunchProbe = 9,
	LaunchGain = 2.4,
	AirSpinDamp = 2.6,
	AirClear = 2.4,
	MaxAirHeight = 14,

	-- lantern: the BoatFX bracket stands on the steel pad on the foredeck, between the hatch and the windlass
	LanternTop = Vector3.new(0, 5.6, -25.2),
	LanternMount = Vector3.new(0, 6.5, -25.2),
	LanternBracketYaw = 90,
	LanternPostStretch = 1.65,
	LanternGravity = 28,
	LanternOmega = 5.5,
	LanternDamp = 1.6,
	LanternMaxSwing = 0.75,
	LanternMaxAft = 0.38,
	LanternAccelSmooth = 10,

	AnchorRadius = 12,
	AnchorMaxDepth = 70,
	AnchorK = 6,
	AnchorDamp = 1.6,
	AnchorDropSpeed = 4,
	AnchorSinkMax = 38,
	AnchorReelBase = 14,
	AnchorReelCatchUp = 1.5,

	-- driver in the helm chair (centre of the pilothouse); the companion chair to port and two on the settee behind it
	-- (facing inboard); two on the boat-deck bench looking aft; two on the aft-deck bench (port, facing inboard); two on
	-- the foredeck bench at the deckhouse front
	PassengerSeats = {
		CFrame.new(-2.6, 12.4, -11.0),
		CFrame.new(-3.612, 12.36, -6.8) * CFrame.Angles(0, -math.pi / 2, 0),
		CFrame.new(-3.612, 12.36, -8.6) * CFrame.Angles(0, -math.pi / 2, 0),
		CFrame.new(-2.48, 12.28, 13.36) * CFrame.Angles(0, math.pi, 0),
		CFrame.new(-5.52, 12.28, 13.36) * CFrame.Angles(0, math.pi, 0),
		CFrame.new(-6.76, 3.88, 23.8) * CFrame.Angles(0, -math.pi / 2, 0),
		CFrame.new(-6.76, 3.88, 20.6) * CFrame.Angles(0, -math.pi / 2, 0),
		CFrame.new(-1.52, 6.28, -18.0),
		CFrame.new(1.52, 6.28, -18.0),
	},
	PushAccel = 1.6,
	PushReach = 3.0,
	BoardReach = 4.0,         -- the swim platform sticks out 2.4 studs past the transom
	DeckJumpClear = 7.0,      -- real feet over the transom walls and the bulwarks (5.4 above the Root)
	DeckJumpLift = true,
	BoardZMin = 28,           -- off the stern only (over the platform and through the gate): the bulwarks are tall all round
	DeckLandX = 1.0, DeckLandZ = 2, DeckLandZ0 = 21.6,   -- the bare middle of the aft deck, between the bench and the stair
	CameraBlockers = {"PilotWall", "PilotFront", "PilotRoof"},   -- the camera stays inside the wheelhouse
	MaxLean = 0.22,
	MaxSpeed = 52,
	MaxVertSpeed = 20,
	MaxSpin = 2.2,

	Floats = {
		Vector3.new(-6.84, -0.8, 27.2), Vector3.new(6.84, -0.8, 27.2),
		Vector3.new(-7, -0.8, 21.6), Vector3.new(7, -0.8, 21.6),
		Vector3.new(-7.12, -0.8, 15.2), Vector3.new(7.12, -0.8, 15.2),
		Vector3.new(-7.12, -0.8, 8), Vector3.new(7.12, -0.8, 8),
		Vector3.new(-7.12, -0.8, 0.8), Vector3.new(7.12, -0.8, 0.8),
		Vector3.new(-7.12, -0.8, -6.4), Vector3.new(7.12, -0.8, -6.4),
		Vector3.new(-6.76, -0.8, -13.2), Vector3.new(6.76, -0.8, -13.2),
		Vector3.new(-5.48, -0.8, -19.2), Vector3.new(5.48, -0.8, -19.2),
		Vector3.new(-3.84, -0.8, -24.4), Vector3.new(3.84, -0.8, -24.4),
	},
	Length = 62, Beam = 17,
	FloorY = 2.2,
	BowPoint = Vector3.new(0, 8.6, -33.8),
	RestHeight = 0.6,
	HullWidths = {8.2, 8.359, 8.48, 8.495, 8.5, 8.5, 7.713, 5.18, 1.374},
	HullWaterline = {7.2, 7.713, 8.159, 8.172, 8.121, 7.777, 6.259, 2.622, 0},
	WaterBow = 0.919,
}

-- self-check: every motor boat tops out below its MaxSpeed (the server seizes a boat faster than 1.25 x MaxSpeed)
for key, c in C do
	if c.Drive == "Motor" then
		local top = motorTop(c)
		assert(top < c.MaxSpeed and top > c.MaxSpeed * 0.7, string.format("[BoatConfig] %s tops out at %.1f, MaxSpeed %d", key, top, c.MaxSpeed))
	end
end

return C
