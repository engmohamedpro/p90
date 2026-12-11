@tool
extends EditorScript
## P90 - repair mixed tab/space indentation in GDScript (.gd) files.
##
## Same logic as tools/fix_indent.py (the Python twin), runs inside the editor:
##   1. Open this file in the Godot script editor.
##   2. File > Run (Ctrl+Shift+X).
##
## What it does:
##   * Finds .gd files whose leading indentation mixes tabs and spaces, and
##     converts the MINORITY style to the MAJORITY style of that file.
##   * tabs -> spaces is deterministic (1 tab = 4 spaces).
##   * spaces -> tabs converts a contiguous block only when provably safe
##     (every line's space count is a multiple of 4, and the block does not
##     start more than one level deeper than the line before it). Anything
##     unsafe is left untouched and reported - a wrong-but-consistent indent
##     in GDScript parses fine and silently changes program flow, and loud
##     errors beat quiet bugs.
##   * Never touches blank lines, comment-only lines, lines inside
##     triple-quoted strings, lines inside unclosed brackets, or lines after
##     a '\' continuation.
##   * addons/ is reported but never modified (third-party code).
##
## Output goes to the Output panel. Re-running it changes nothing (idempotent).

const GODOT_INDENT := 4


func _run() -> void:
	var counts := {}
	var total := 0
	for path in _gd_files("res://"):
		total += 1
		var status: String = _process_file(path)
		counts[status] = counts.get(status, 0) + 1
	var summary := []
	for k in counts.keys():
		summary.append("%d %s" % [counts[k], k])
	print("-".repeat(60))
	print("scanned %d .gd file(s): %s" % [total, ", ".join(PackedStringArray(summary))])


func _gd_files(dir_path: String, files: Array = []) -> Array:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return files
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if not name.begins_with("."):
			var full := dir_path.path_join(name)
			if dir.current_is_dir():
				_gd_files(full, files)
			elif name.ends_with(".gd"):
				files.append(full)
		name = dir.get_next()
	dir.list_dir_end()
	return files


## Char-level mini-lexer: tracks triple-quoted strings, single-line strings,
## comments, bracket depth and line continuations. Returns [state, depth, cont].
func _scan_line(body: String, state: String, depth: int) -> Array:
	var i := 0
	var n := body.length()
	while i < n:
		var c := body[i]
		if state == "normal":
			if c == "#":
				break
			elif c == "\\":
				i += 2
				continue
			elif c == "'":
				state = "squote"
			elif c == '"':
				if body.substr(i, 3) == "\"\"\"":
					state = "triple"
					i += 3
					continue
				state = "dquote"
			elif c == "(" or c == "[" or c == "{":
				depth += 1
			elif c == ")" or c == "]" or c == "}":
				depth = max(0, depth - 1)
		elif state == "squote" or state == "dquote":
			if c == "\\":
				i += 2
				continue
			if (state == "squote" and c == "'") or (state == "dquote" and c == '"'):
				state = "normal"
		elif state == "triple":
			if c == "\\":
				i += 2
				continue
			if body.substr(i, 3) == "\"\"\"":
				state = "normal"
				i += 3
				continue
		i += 1
	if state == "squote" or state == "dquote":
		state = "normal"
	var cont := false
	if state == "normal":
		var t := 0
		while t < n and body.substr(n - 1 - t, 1) == "\\":
			t += 1
		cont = t % 2 == 1
	return [state, depth, cont]


## One pass over the file. Returns [info_array, had_trailing_newline].
func _classify(text: String) -> Array:
	if text == "":
		return [[], false]
	var raw_lines := text.split("\n")
	var had_trailing_nl := false
	if raw_lines[raw_lines.size() - 1] == "":
		raw_lines.remove_at(raw_lines.size() - 1)
		had_trailing_nl = true
	var out := []
	var state := "normal"
	var depth := 0
	var cont := false
	for raw in raw_lines:
		var had_cr: bool = raw.ends_with("\r")
		var body := raw.trim_suffix("\r")
		var j := 0
		while j < body.length() and (body[j] == " " or body[j] == "\t"):
			j += 1
		var lead := body.substr(0, j)
		var rest := body.substr(j)
		var kind := "none"
		if state == "triple" or cont or depth > 0:
			kind = "skip"
		elif j == body.length():
			kind = "blank"
		elif rest.begins_with("#"):
			kind = "comment"
		else:
			var has_t := lead.contains("\t")
			var has_s := lead.contains(" ")
			if has_t and has_s:
				kind = "mixed"
			elif has_t:
				kind = "tab"
			elif has_s:
				kind = "space"
		var res := _scan_line(body, state, depth)
		state = res[0]
		depth = res[1]
		cont = res[2]
		out.append({"kind": kind, "lead": lead, "rest": rest, "cr": had_cr})
	return [out, had_trailing_nl]


## Rewrites info[*]["lead"] in place where safe. Returns [changed, notes].
func _fix_lines(info: Array) -> Array:
	var notes: Array = []
	var changed := 0
	for idx in info.size():
		if info[idx]["kind"] == "mixed":
			notes.append(
				"line %d: leading whitespace mixes tabs AND spaces -> manual fix"
				% [idx + 1]
			)
	var n_tab := 0
	var n_space := 0
	for e in info:
		if e["kind"] == "tab":
			n_tab += 1
		elif e["kind"] == "space":
			n_space += 1
	if n_tab == 0 or n_space == 0:
		return [changed, notes]

	var majority := "tab" if n_tab >= n_space else "space"
	if majority == "space":
		for e in info:
			if e["kind"] == "tab":
				var tabs: int = e["lead"].count("\t")
				e["lead"] = " ".repeat(GODOT_INDENT * tabs)
				e["kind"] = "space"
				changed += 1
		return [changed, notes]

	var i := 0
	var n := info.size()
	while i < n:
		if info[i]["kind"] != "space":
			i += 1
			continue
		var j := i
		while j < n and (info[j]["kind"] == "space" or info[j]["kind"] == "blank"):
			j += 1
		var end_idx := j
		while end_idx > i and info[end_idx - 1]["kind"] == "blank":
			end_idx -= 1
		var block := []
		for k in range(i, end_idx):
			if info[k]["kind"] == "space":
				block.append(k)
		if block.is_empty():
			i = j
			continue
		var bad := -1
		for k in block:
			if info[k]["lead"].length() % GODOT_INDENT != 0:
				bad = k
				break
		if bad != -1:
			notes.append(
				(
					"lines %d-%d: space indents not multiples of %d "
					+ "(first offender: line %d has %d spaces) -> manual fix"
				)
				% [
					block[0] + 1,
					block[block.size() - 1] + 1,
					GODOT_INDENT,
					bad + 1,
					info[bad]["lead"].length()
				]
			)
		else:
			var p := i - 1
			while p >= 0 and (
				info[p]["kind"] == "blank"
				or info[p]["kind"] == "skip"
				or info[p]["kind"] == "comment"
			):
				p -= 1
			var prev_depth := 0
			if p >= 0 and info[p]["kind"] == "tab":
				prev_depth = info[p]["lead"].count("\t")
			var first_target: int = info[block[0]]["lead"].length() / GODOT_INDENT
			if first_target > prev_depth + 1:
				notes.append(
					"lines %d-%d: block starts at depth %d under a depth-%d parent -> manual fix"
					% [block[0] + 1, block[block.size() - 1] + 1, first_target, prev_depth]
				)
			else:
				for k in block:
					var e: Dictionary = info[k]
					e["lead"] = "\t".repeat(e["lead"].length() / GODOT_INDENT)
					e["kind"] = "tab"
					changed += 1
		i = j
	return [changed, notes]


func _process_file(path: String) -> String:
	var in_addons: bool = path.contains("/addons/")
	var text := FileAccess.get_file_as_string(path)
	if text == "" and not FileAccess.file_exists(path):
		print("UNREADABLE %s" % path)
		return "unreadable"
	var res := _classify(text)
	var info: Array = res[0]
	var had_trailing_nl: bool = res[1]
	var fix := _fix_lines(info)
	var changed: int = fix[0]
	var notes: Array = fix[1]
	if changed == 0 and notes.is_empty():
		return "clean"
	var tag := path
	if in_addons:
		tag += " [addons: report only]"
	for note in notes:
		print("MANUAL %s: %s" % [tag, note])
	if changed > 0:
		if in_addons:
			print("WOULD FIX %s: %d line(s)" % [tag, changed])
			return "manual"
		_write(path, info, had_trailing_nl)
		if notes.is_empty():
			print("FIXED %s: %d line(s)" % [tag, changed])
			return "fixed"
		print("FIXED %s: %d line(s) (plus leftovers above)" % [tag, changed])
		return "partial"
	return "manual"


func _write(path: String, info: Array, had_trailing_nl: bool) -> void:
	var parts := []
	for e in info:
		var line: String = e["lead"] + e["rest"]
		if e["cr"]:
			line += "\r"
		parts.append(line)
	var text := "\n".join(PackedStringArray(parts))
	if had_trailing_nl:
		text += "\n"
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.close()
