# Lightweight section timer for the simulation and the presentation.
# Off by default: MatchSim.prof is null, so a normal match pays nothing. Turn it on
# with `sim.prof = Profiler.new()`; the headless benchmark (tools/profile_match.gd)
# and the in-game overlay (F3) both use it. Times are wall-clock microseconds from
# Time.get_ticks_usec, so they describe the machine that runs them.
extends RefCounted

const KEEP := 600            # samples kept per section (a rolling window)

var _open := {}              # name -> start time
var _samples := {}           # name -> Array ring of milliseconds
var _head := {}              # name -> next write index
var _count := {}             # name -> total samples ever taken
var _total_ms := {}          # name -> sum of every sample (for the long-run mean)
var _max_ms := {}            # name -> largest sample ever

func begin(section: String) -> void:
	_open[section] = Time.get_ticks_usec()

func end(section: String) -> void:
	if not _open.has(section):
		return
	add(section, float(Time.get_ticks_usec() - int(_open[section])) / 1000.0)
	_open.erase(section)

# Record a duration measured elsewhere, in milliseconds.
func add(section: String, ms: float) -> void:
	if not _samples.has(section):
		var ring: Array = []
		ring.resize(KEEP)
		ring.fill(0.0)
		_samples[section] = ring
		_head[section] = 0
		_count[section] = 0
		_total_ms[section] = 0.0
		_max_ms[section] = 0.0
	var i: int = _head[section]
	_samples[section][i] = ms
	_head[section] = (i + 1) % KEEP
	_count[section] += 1
	_total_ms[section] += ms
	_max_ms[section] = maxf(_max_ms[section], ms)

func sections() -> Array:
	var names: Array = _samples.keys()
	names.sort()
	return names

# {n, mean, p95, p99, max} in ms. mean and max cover the whole run; the
# percentiles cover the last KEEP samples.
func stats(section: String) -> Dictionary:
	if not _samples.has(section):
		return {"n": 0, "mean": 0.0, "p95": 0.0, "p99": 0.0, "max": 0.0}
	var n: int = mini(int(_count[section]), KEEP)
	var window: Array = []
	for i in n:
		window.append(_samples[section][i])
	window.sort()
	return {
		"n": int(_count[section]),
		"mean": float(_total_ms[section]) / float(_count[section]),
		"p95": float(window[mini(n - 1, int(n * 0.95))]),
		"p99": float(window[mini(n - 1, int(n * 0.99))]),
		"max": float(_max_ms[section]),
	}

func report() -> String:
	var lines: Array[String] = ["%-14s %8s %8s %8s %8s %9s" % ["section", "mean ms", "p95", "p99", "max", "samples"]]
	for name in sections():
		var s := stats(name)
		lines.append("%-14s %8.3f %8.3f %8.3f %8.3f %9d" % [name, s.mean, s.p95, s.p99, s.max, s.n])
	return "\n".join(lines)

func reset() -> void:
	_open.clear()
	_samples.clear()
	_head.clear()
	_count.clear()
	_total_ms.clear()
	_max_ms.clear()
