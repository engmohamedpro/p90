# Pure classifier for one finger stroke on the right half of the screen.
# Input: the sampled points (screen px) and the duration in seconds; `u` is the screen unit
# (touch_controls._unit()). Output: {kind, chord, dir, len, speed, bend_sign}
#   kind: "tap" | "hold" | "line" | "tri_up" | "tri_down"
# A triangle is an incomplete one (a "^" or a "v"): a stroke whose path bends clearly away
# from the straight chord. The bulge above the chord (screen y smaller) is "up".
class_name GestureClassifier
extends RefCounted

const TAP_MAX_TIME := 0.30
const TAP_MAX_MOVE := 26.0
const HOLD_TIME := 0.28
const SWIPE_MIN := 64.0
const LINE_RATIO := 0.80
const BEND_MIN := 0.22

static func classify(points: PackedVector2Array, duration: float, u: float = 1.0) -> Dictionary:
	var out := {"kind": "tap", "chord": Vector2.ZERO, "dir": Vector2.ZERO, "len": 0.0, "speed": 0.0}
	if points.size() < 2:
		out["kind"] = "hold" if duration >= HOLD_TIME else "tap"
		return out
	var a: Vector2 = points[0]
	var b: Vector2 = points[points.size() - 1]
	var chord := b - a
	var path := 0.0
	var far := 0.0
	for i in range(1, points.size()):
		path += points[i].distance_to(points[i - 1])
		far = maxf(far, points[i].distance_to(a))
	out["chord"] = chord
	out["len"] = path
	out["speed"] = path / maxf(duration, 0.03)
	if far < TAP_MAX_MOVE * u:
		out["kind"] = "hold" if duration >= HOLD_TIME else "tap"
		return out
	if path < SWIPE_MIN * u:
		out["kind"] = "tap" if duration < TAP_MAX_TIME else "hold"
		return out
	var cl := chord.length()
	# The furthest point of the stroke from the chord line: the vertex of a "^" or "v".
	var bend := 0.0
	var bend_sign := 0.0
	if cl > 1.0:
		var n := Vector2(-chord.y, chord.x) / cl
		for p in points:
			var off := (p - a).dot(n)
			if absf(off) > absf(bend):
				bend = off
				bend_sign = signf(off)
	var vertex_far: float = 0.0
	for p in points:
		vertex_far = maxf(vertex_far, p.distance_to(a))
	# Closed-in strokes (out and back) are not swipes.
	if cl < path * 0.35:
		out["kind"] = "hold" if duration >= HOLD_TIME else "tap"
		return out
	var wide: bool = absf(chord.x) > 0.45 * cl
	if cl / path > LINE_RATIO or absf(bend) < BEND_MIN * cl or not wide:
		out["kind"] = "line"
		out["dir"] = chord / maxf(cl, 0.001)
		return out
	# bulge side: with the chord going left->right, n points down on screen (y down) when
	# the chord is +x. Convert so that "above the chord on screen" is up.
	var n2 := Vector2(-chord.y, chord.x) / cl
	var vertex := a
	var best := 0.0
	for p in points:
		var o := absf((p - a).dot(n2))
		if o > best:
			best = o
			vertex = p
	var mid := (a + b) * 0.5
	out["kind"] = "tri_up" if vertex.y < mid.y else "tri_down"
	out["dir"] = chord / cl
	return out
