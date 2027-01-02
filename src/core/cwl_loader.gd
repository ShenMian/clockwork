class_name CwlLoader
extends RefCounted
## Lightweight TOML-subset parser and validator for Clockwork Level Format (cwl/1).
##
## Supports:
## - Single-level documents and multi-level `[[levels]]` pack streams
## - `[faces]` / `[levels.faces]` sparse face declarations with `default_face`
## - `net` Standard Cross Net declarations with optional `[U]/[L]/[F]/[R]/[B]/[D]` anchors and `|` dividers
## - `extended = ["U12:2", "R10,4:1"]` declarative initial pusher extensions
## - Targeted single-level loading from large pack files without parsing every entry.

const CELL_EMPTY: int = 0
const CELL_CRATE: int = 1
const CELL_WALL: int = 3
const CELL_PUSHER_BASE: int = 10 # 10=U, 11=R, 12=D, 13=L
const CELL_PIPE_BASE: int = 20   # 20=U, 21=R, 22=D, 23=L

static var _preview_cache: Dictionary = {}
static var _pack_offsets: Dictionary = {} # path -> {"mtime": int, "size": int, "offsets": PackedInt64Array, "is_pack": bool}
static var _bridge: AlgorithmBridge = null
static var _bridge_checked: bool = false


static func _get_bridge() -> AlgorithmBridge:
	if not _bridge_checked:
		_bridge_checked = true
		var b := AlgorithmBridge.new()
		if b.available:
			_bridge = b
	return _bridge


## Fast single-pass preview loader for a `.cwl` file (single level or pack).
## Uses the native Rust bridge when available (also populating `_pack_offsets`)
## and falls back to GDScript for single-level, `net` format, or extension-less builds.
static func load_pack_previews(path: String) -> Array[Dictionary]:
	if _preview_cache.has(path):
		return _preview_cache[path]

	var results: Array[Dictionary] = []
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return results
	var file_size: int = int(f.get_length())
	var mtime: int = int(FileAccess.get_modified_time(path))
	var text: String = f.get_as_text()
	f.close()

	var bridge: AlgorithmBridge = _get_bridge()
	if bridge != null and text.contains("[[levels]]") and not text.contains("net ="):
		var raw_rust: Array[Dictionary] = bridge.pack_previews(text)
		if not raw_rust.is_empty():
			var offsets := PackedInt64Array()
			offsets.resize(raw_rust.size())
			results.resize(raw_rust.size())
			var valid_offsets: bool = true
			for i in raw_rust.size():
				var entry: Dictionary = raw_rust[i]
				if entry.has("byte_offset"):
					offsets[i] = int(entry["byte_offset"])
					entry.erase("byte_offset")
				else:
					valid_offsets = false
				results[i] = entry
			if valid_offsets:
				_pack_offsets[path] = {
					"mtime": mtime,
					"size": file_size,
					"offsets": offsets,
					"is_pack": true,
				}
			_preview_cache[path] = results
			return results

	results = _parse_preview_blocks(text)
	_preview_cache[path] = results
	return results


static func clear_preview_cache() -> void:
	_preview_cache.clear()
	_pack_offsets.clear()


static func clear_offset_cache() -> void:
	_pack_offsets.clear()


static func _get_or_build_pack_index(path: String) -> Dictionary:
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var file_size: int = int(f.get_length())
	var mtime: int = int(FileAccess.get_modified_time(path))
	if _pack_offsets.has(path):
		var cached: Dictionary = _pack_offsets[path]
		if int(cached["mtime"]) == mtime and int(cached["size"]) == file_size:
			f.close()
			return cached

	var offsets := PackedInt64Array()
	var is_pack: bool = false
	var in_multiline: bool = false
	while not f.eof_reached():
		var pos: int = int(f.get_position())
		var line: String = f.get_line()
		if not in_multiline and line.strip_edges() == "[[levels]]":
			is_pack = true
			offsets.append(pos)
		var triple_count: int = line.count("\"\"\"")
		if triple_count % 2 == 1:
			in_multiline = not in_multiline
	f.close()

	var entry := {
		"mtime": mtime,
		"size": file_size,
		"offsets": offsets,
		"is_pack": is_pack,
	}
	_pack_offsets[path] = entry
	return entry


static func _parse_preview_blocks(text: String) -> Array[Dictionary]:
	var results: Array[Dictionary] = []
	var lines: PackedStringArray = text.split("\n")
	var n: int = lines.size()
	var i: int = 0
	var current: Dictionary = {}
	var has_current: bool = false
	var current_from_marker: bool = false
	var section: String = ""
	var saw_marker: bool = false

	while i < n:
		var raw_line: String = lines[i].rstrip("\r")
		var trimmed: String = raw_line.strip_edges()
		i += 1
		if trimmed.is_empty() or trimmed.begins_with("#"):
			continue
		if trimmed == "[[levels]]":
			if has_current and current_from_marker:
				results.append(_build_preview_from_raw(current))
			current = {}
			has_current = true
			current_from_marker = true
			saw_marker = true
			section = ""
			continue
		if not has_current:
			has_current = true
			current = {}
			current_from_marker = false
		if trimmed.begins_with("[") and trimmed.ends_with("]"):
			section = trimmed
			continue
		var eq_pos: int = trimmed.find("=")
		if eq_pos < 0:
			continue
		var key: String = trimmed.substr(0, eq_pos).strip_edges()
		var val_str: String = trimmed.substr(eq_pos + 1).strip_edges()
		var parsed_val: Variant = null
		if val_str.begins_with("\"\"\""):
			var after_open: String = val_str.substr(3)
			var close_pos: int = after_open.find("\"\"\"")
			var content_lines: PackedStringArray = PackedStringArray()
			if close_pos >= 0:
				content_lines.append(after_open.substr(0, close_pos))
			else:
				if not after_open.is_empty():
					content_lines.append(after_open)
				while i < n:
					var next_line: String = lines[i].rstrip("\r")
					i += 1
					var end_pos: int = next_line.find("\"\"\"")
					if end_pos >= 0:
						var before_close: String = next_line.substr(0, end_pos)
						if not before_close.is_empty():
							content_lines.append(before_close)
						break
					content_lines.append(next_line)
			parsed_val = "\n".join(content_lines)
		else:
			parsed_val = _parse_scalar(_strip_inline_comment(val_str))

		if section == "[faces]" or section == "[levels.faces]":
			if key in ["U", "F", "R", "L", "B", "D"]:
				current["face_" + key] = str(parsed_val)
		elif section == "":
			if key in ["id", "title", "pack", "difficulty", "size", "par", "default_face", "net"]:
				current[key] = parsed_val

	if has_current and current_from_marker:
		results.append(_build_preview_from_raw(current))
	elif has_current and not saw_marker:
		results.append(_build_preview_from_raw(current))
	return results


static func _build_preview_from_raw(raw: Dictionary) -> Dictionary:
	var size: int = maxi(1, int(raw.get("size", 4)))
	var default_face: String = str(raw.get("default_face", "wall")).to_lower()
	var default_ch: String = "_" if default_face == "empty" else "#"
	var face_rows: Dictionary = {"U": PackedStringArray(), "F": PackedStringArray(), "R": PackedStringArray()}

	if raw.has("net"):
		var net_data: Array[String] = []
		for raw_line in str(raw["net"]).split("\n"):
			var trimmed: String = raw_line.strip_edges()
			if trimmed.is_empty() or trimmed.begins_with("["):
				continue
			var row: String = _extract_grid_tokens(trimmed)
			if not row.is_empty():
				net_data.append(row)
		if net_data.size() >= size * 3:
			var u_rows: PackedStringArray = PackedStringArray()
			var f_rows: PackedStringArray = PackedStringArray()
			var r_rows: PackedStringArray = PackedStringArray()
			for r in size:
				u_rows.append(net_data[r])
				var mid: String = net_data[size + r]
				f_rows.append(mid.substr(size, size) if mid.length() >= size * 2 else "")
				r_rows.append(mid.substr(size * 2, size) if mid.length() >= size * 3 else "")
			face_rows["U"] = u_rows
			face_rows["F"] = f_rows
			face_rows["R"] = r_rows

	for face in ["U", "F", "R"]:
		var raw_face: String = str(raw.get("face_" + face, ""))
		if raw_face.is_empty():
			continue
		var rows: PackedStringArray = PackedStringArray()
		for raw_line in raw_face.split("\n"):
			var tokens: String = _extract_grid_tokens(raw_line.strip_edges())
			if not tokens.is_empty():
				rows.append(tokens)
		if not rows.is_empty():
			face_rows[face] = rows

	var out: String = ""
	for face in ["U", "F", "R"]:
		var rows: PackedStringArray = face_rows[face]
		for r in 4:
			for c in 4:
				if r < rows.size() and c < rows[r].length():
					out += rows[r][c]
				else:
					out += default_ch

	return {
		"id": str(raw.get("id", "")),
		"title": str(raw.get("title", "")),
		"pack": str(raw.get("pack", "")),
		"difficulty": str(raw.get("difficulty", "")),
		"size": size,
		"par": int(raw.get("par", 0)),
		"grid": out,
	}


## Parses a single-level CWL document string into a normalized level Dictionary.
static func parse_single(text: String) -> Dictionary:
	var raw_blocks: Array[Dictionary] = _parse_toml_blocks(text, false)
	if raw_blocks.is_empty():
		return _make_error("Empty CWL document")
	return _build_level_from_raw(raw_blocks[0])


## Parses a multi-level `[[levels]]` CWL pack string into an Array of level Dictionaries.
static func parse_pack(text: String) -> Array[Dictionary]:
	var raw_blocks: Array[Dictionary] = _parse_toml_blocks(text, true)
	var levels: Array[Dictionary] = []
	levels.resize(raw_blocks.size())
	for i in raw_blocks.size():
		levels[i] = _build_level_from_raw(raw_blocks[i])
	return levels


## Loads and parses all levels in a `.cwl` pack file.
static func load_pack_file(path: String) -> Array[Dictionary]:
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return [_make_error("Failed to open pack file: %s" % path)]
	var text: String = f.get_as_text()
	f.close()
	return parse_pack(text)


## Streams a pack or single-level file and parses only the 1-based `level_index` entry.
## Uses a cached byte-offset index per file so repeated lookups are O(1).
static func load_level_from_pack(path: String, level_index: int) -> Dictionary:
	if level_index < 1:
		return _make_error("level_index must be >= 1, got %d" % level_index)
	var idx_entry: Dictionary = _get_or_build_pack_index(path)
	if idx_entry.is_empty():
		return _make_error("Failed to open pack file: %s" % path)

	var is_pack: bool = bool(idx_entry["is_pack"])
	var file_size: int = int(idx_entry["size"])
	var offsets: PackedInt64Array = idx_entry["offsets"]

	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return _make_error("Failed to open pack file: %s" % path)

	if not is_pack:
		if level_index != 1:
			f.close()
			return _make_error("Level #%d not found in %s" % [level_index, path])
		var single_text: String = f.get_as_text()
		f.close()
		if single_text.is_empty():
			return _make_error("Failed to parse level #%d in %s" % [level_index, path])
		return parse_single(single_text)

	if level_index > offsets.size():
		f.close()
		return _make_error("Level #%d not found in %s" % [level_index, path])

	var start_pos: int = int(offsets[level_index - 1])
	var end_pos: int = int(offsets[level_index]) if level_index < offsets.size() else file_size
	var byte_len: int = end_pos - start_pos
	if byte_len <= 0:
		f.close()
		return _make_error("Failed to parse level #%d in %s" % [level_index, path])

	f.seek(start_pos)
	var block_text: String = f.get_buffer(byte_len).get_string_from_utf8()
	f.close()

	var raw_blocks: Array[Dictionary] = _parse_toml_blocks(block_text, true)
	if raw_blocks.is_empty():
		return _make_error("Failed to parse level #%d in %s" % [level_index, path])
	return _build_level_from_raw(raw_blocks[0])


static func _make_error(msg: String) -> Dictionary:
	return {"ok": false, "error": msg}


## Parses the CWL subset of TOML into raw dictionaries.
static func _parse_toml_blocks(text: String, is_pack: bool) -> Array[Dictionary]:
	var lines: PackedStringArray = text.split("\n")
	var blocks: Array[Dictionary] = []
	var current: Dictionary = {}
	var section: String = "" # "", "faces"
	var has_started: bool = not is_pack

	if not is_pack:
		current = {"faces": {}}

	var i: int = 0
	var n: int = lines.size()
	while i < n:
		var raw_line: String = lines[i].rstrip("\r")
		var trimmed: String = raw_line.strip_edges()
		i += 1

		if trimmed.is_empty() or trimmed.begins_with("#"):
			continue

		if trimmed == "[[levels]]":
			if has_started and not current.is_empty():
				blocks.append(current)
			current = {"faces": {}}
			section = ""
			has_started = true
			continue

		if not has_started:
			continue

		if trimmed == "[faces]" or trimmed == "[levels.faces]":
			section = "faces"
			continue
		if trimmed.begins_with("[") and trimmed.ends_with("]"):
			# Ignore unknown extension sections (e.g. [terrain], [[mechanics]]) cleanly
			section = trimmed.substr(1, trimmed.length() - 2)
			continue

		var eq_pos: int = trimmed.find("=")
		if eq_pos < 0:
			continue
		var key: String = trimmed.substr(0, eq_pos).strip_edges()
		var val_str: String = trimmed.substr(eq_pos + 1).strip_edges()

		var parsed_val: Variant = null
		if val_str.begins_with("\"\"\""):
			var after_open: String = val_str.substr(3)
			var close_pos: int = after_open.find("\"\"\"")
			if close_pos >= 0:
				parsed_val = after_open.substr(0, close_pos)
			else:
				var ml_lines: PackedStringArray = PackedStringArray()
				if not after_open.is_empty():
					ml_lines.append(after_open)
				while i < n:
					var next_line: String = lines[i].rstrip("\r")
					i += 1
					var end_pos: int = next_line.find("\"\"\"")
					if end_pos >= 0:
						var before_close: String = next_line.substr(0, end_pos)
						if not before_close.is_empty():
							ml_lines.append(before_close)
						break
					ml_lines.append(next_line)
				parsed_val = "\n".join(ml_lines)
		else:
			parsed_val = _parse_scalar(_strip_inline_comment(val_str))

		if section == "faces":
			var faces_dict: Dictionary = current["faces"]
			faces_dict[key] = str(parsed_val)
		elif section == "":
			current[key] = parsed_val

	if has_started and not current.is_empty():
		blocks.append(current)
	return blocks


static func _strip_inline_comment(s: String) -> String:
	var in_quotes: bool = false
	for idx in s.length():
		var ch: String = s[idx]
		if ch == "\"" and (idx == 0 or s[idx - 1] != "\\"):
			in_quotes = not in_quotes
		elif ch == "#" and not in_quotes:
			return s.substr(0, idx).strip_edges()
	return s.strip_edges()


static func _parse_scalar(val: String) -> Variant:
	if val.begins_with("\"") and val.ends_with("\"") and val.length() >= 2:
		return val.substr(1, val.length() - 2)
	if val.begins_with("[") and val.ends_with("]"):
		var inner: String = val.substr(1, val.length() - 2).strip_edges()
		var arr: Array[String] = []
		if inner.is_empty():
			return arr
		var parts: Array[String] = []
		var current: String = ""
		var in_quotes: bool = false
		var escaped: bool = false
		for ch in inner:
			if escaped:
				current += ch
				escaped = false
				continue
			if ch == "\\" and in_quotes:
				current += ch
				escaped = true
			elif ch == "\"":
				in_quotes = not in_quotes
				current += ch
			elif ch == "," and not in_quotes:
				parts.append(current)
				current = ""
			else:
				current += ch
		parts.append(current)
		for part in parts:
			var p: String = part.strip_edges()
			if p.begins_with("\"") and p.ends_with("\"") and p.length() >= 2:
				p = p.substr(1, p.length() - 2)
			if not p.is_empty():
				arr.append(p)
		return arr
	if val == "true":
		return true
	if val == "false":
		return false
	if val.is_valid_int():
		return val.to_int()
	if val.is_valid_float():
		return val.to_float()
	return val


static func _build_level_from_raw(raw: Dictionary) -> Dictionary:
	var fmt: String = str(raw.get("format", "cwl/1"))
	if fmt != "cwl/1":
		return _make_error("Unsupported CWL format: %s" % fmt)

	var size: int = int(raw.get("size", 4))
	if size < 1:
		return _make_error("Invalid board size: %d" % size)

	var default_face_str: String = str(raw.get("default_face", "wall")).to_lower()
	var default_cell: int = CELL_EMPTY if default_face_str == "empty" else CELL_WALL

	var total_cells: int = CubeTopology.FACE_COUNT * size * size
	var cells: PackedByteArray = PackedByteArray()
	cells.resize(total_cells)
	cells.fill(default_cell)

	var dest: PackedByteArray = PackedByteArray()
	dest.resize(total_cells)
	dest.fill(0)

	var parse_err: String = ""
	if raw.has("net"):
		parse_err = _parse_net_grid(str(raw["net"]), size, cells, dest)
	else:
		var faces_dict: Dictionary = raw.get("faces", {})
		for face_key in faces_dict.keys():
			var face_id: int = CubeTopology.face_from_name(str(face_key))
			if face_id < 0:
				parse_err = "Unknown face name: %s" % str(face_key)
				break
			parse_err = _parse_single_face(face_id, str(faces_dict[face_key]), size, cells, dest)
			if not parse_err.is_empty():
				break

	if not parse_err.is_empty():
		return _make_error(parse_err)

	# Apply declarative initial extensions (e.g. extended = ["U12:2"])
	var extended_raw: Variant = raw.get("extended", [])
	var extended_list: Array[String] = []
	if extended_raw is Array:
		for item in extended_raw:
			extended_list.append(str(item))
	var ext_err: String = _apply_initial_extensions(extended_list, size, cells)
	if not ext_err.is_empty():
		return _make_error(ext_err)

	var dest_count: int = 0
	var crate_count: int = 0
	for k in total_cells:
		if dest[k] == 1:
			dest_count += 1
		if cells[k] == CELL_CRATE:
			crate_count += 1
	if dest_count != crate_count:
		return _make_error("Target count (%d) != crate count (%d)" % [dest_count, crate_count])

	return {
		"ok": true,
		"error": "",
		"format": fmt,
		"id": str(raw.get("id", "")),
		"title": str(raw.get("title", "")),
		"pack": str(raw.get("pack", "")),
		"difficulty": str(raw.get("difficulty", "")),
		"size": size,
		"par": int(raw.get("par", 0)),
		"default_face": default_face_str,
		"extended": extended_list,
		"solution": str(raw.get("solution", "")),
		"cells": cells,
		"dest": dest,
	}


static func _decode_symbol(ch: String) -> Vector2i:
	# Returns Vector2i(dest_flag, cell_value), or Vector2i(-1, -1) if invalid.
	match ch:
		"_": return Vector2i(0, CELL_EMPTY)
		".": return Vector2i(1, CELL_EMPTY)
		"#": return Vector2i(0, CELL_WALL)
		"$": return Vector2i(0, CELL_CRATE)
		"*": return Vector2i(1, CELL_CRATE)
		"u": return Vector2i(0, CELL_PUSHER_BASE + CubeTopology.DIR_U)
		"r": return Vector2i(0, CELL_PUSHER_BASE + CubeTopology.DIR_R)
		"d": return Vector2i(0, CELL_PUSHER_BASE + CubeTopology.DIR_D)
		"l": return Vector2i(0, CELL_PUSHER_BASE + CubeTopology.DIR_L)
		"U": return Vector2i(1, CELL_PUSHER_BASE + CubeTopology.DIR_U)
		"R": return Vector2i(1, CELL_PUSHER_BASE + CubeTopology.DIR_R)
		"D": return Vector2i(1, CELL_PUSHER_BASE + CubeTopology.DIR_D)
		"L": return Vector2i(1, CELL_PUSHER_BASE + CubeTopology.DIR_L)
	return Vector2i(-1, -1)


static func _extract_grid_tokens(line: String) -> String:
	var out: String = ""
	for i in line.length():
		var ch: String = line[i]
		if ch == " " or ch == "\t" or ch == "|":
			continue
		out += ch
	return out


static func _parse_single_face(
	face_id: int,
	grid_text: String,
	size: int,
	cells: PackedByteArray,
	dest: PackedByteArray
) -> String:
	var rows: Array[String] = []
	for line in grid_text.split("\n"):
		var t: String = _extract_grid_tokens(line.strip_edges())
		if t.is_empty():
			continue
		rows.append(t)

	if rows.size() != size:
		return "Face %s expected %d rows, got %d" % [CubeTopology.face_to_name(face_id), size, rows.size()]

	for r in size:
		var row_str: String = rows[r]
		if row_str.length() != size:
			return "Face %s row %d expected %d cols, got %d" % [
				CubeTopology.face_to_name(face_id), r + 1, size, row_str.length()
			]
		for c in size:
			var decoded: Vector2i = _decode_symbol(row_str[c])
			if decoded.x < 0:
				return "Invalid symbol '%s' at %s(%d,%d)" % [
					row_str[c], CubeTopology.face_to_name(face_id), r + 1, c + 1
				]
			var idx: int = CubeTopology.cell_index(face_id, r, c, size)
			dest[idx] = decoded.x
			cells[idx] = decoded.y
	return ""


static func _parse_net_grid(
	net_text: String,
	size: int,
	cells: PackedByteArray,
	dest: PackedByteArray
) -> String:
	var data_lines: Array[String] = []
	for raw in net_text.split("\n"):
		var trimmed: String = raw.strip_edges()
		if trimmed.is_empty():
			continue
		# Skip anchor tag lines like `[U]` or `[L] [F] [R] [B]`
		if trimmed.begins_with("["):
			continue
		data_lines.append(_extract_grid_tokens(trimmed))

	if data_lines.size() != size * 3:
		return "Net expected %d grid rows, got %d" % [size * 3, data_lines.size()]

	# Top band: U (size rows)
	for r in size:
		var s: String = data_lines[r]
		if s.length() != size:
			return "Net U row %d expected %d cols, got %d" % [r + 1, size, s.length()]
		for c in size:
			var err: String = _write_decoded(CubeTopology.FACE_U, r, c, s[c], size, cells, dest)
			if not err.is_empty():
				return err

	# Middle band: L, F, R, B (size rows, 4*size cols)
	var mid_faces: Array[int] = [
		CubeTopology.FACE_L, CubeTopology.FACE_F, CubeTopology.FACE_R, CubeTopology.FACE_B
	]
	for r in size:
		var s: String = data_lines[size + r]
		if s.length() != size * 4:
			return "Net middle row %d expected %d cols, got %d" % [r + 1, size * 4, s.length()]
		for fi in 4:
			var face_id: int = mid_faces[fi]
			for c in size:
				var ch: String = s[fi * size + c]
				var err: String = _write_decoded(face_id, r, c, ch, size, cells, dest)
				if not err.is_empty():
					return err

	# Bottom band: D (size rows)
	for r in size:
		var s: String = data_lines[size * 2 + r]
		if s.length() != size:
			return "Net D row %d expected %d cols, got %d" % [r + 1, size, s.length()]
		for c in size:
			var err: String = _write_decoded(CubeTopology.FACE_D, r, c, s[c], size, cells, dest)
			if not err.is_empty():
				return err

	return ""


static func _write_decoded(
	face_id: int,
	row: int,
	col: int,
	ch: String,
	size: int,
	cells: PackedByteArray,
	dest: PackedByteArray
) -> String:
	var decoded: Vector2i = _decode_symbol(ch)
	if decoded.x < 0:
		return "Invalid symbol '%s' at %s(%d,%d)" % [
			ch, CubeTopology.face_to_name(face_id), row + 1, col + 1
		]
	var idx: int = CubeTopology.cell_index(face_id, row, col, size)
	dest[idx] = decoded.x
	cells[idx] = decoded.y
	return ""


static func _apply_initial_extensions(
	extended_list: Array[String],
	size: int,
	cells: PackedByteArray
) -> String:
	for entry in extended_list:
		var colon: int = entry.find(":")
		if colon < 0:
			return "Invalid extended entry (missing ':'): %s" % entry
		var coord_str: String = entry.substr(0, colon).strip_edges()
		var len_str: String = entry.substr(colon + 1).strip_edges()
		if not len_str.is_valid_int():
			return "Invalid extended length: %s" % entry
		var ext_len: int = len_str.to_int()
		if ext_len <= 0:
			return "Extended length must be > 0: %s" % entry
		var coord: Vector3i = CubeTopology.parse_move(coord_str, size)
		if coord.x < 0:
			return "Invalid extended coordinate: %s" % entry
		var start_idx: int = CubeTopology.cell_index(coord.x, coord.y, coord.z, size)
		var start_val: int = cells[start_idx]
		if start_val < CELL_PUSHER_BASE or start_val > CELL_PUSHER_BASE + 3:
			return "Extended entry %s does not point to a pusher" % entry

		var cf: int = coord.x
		var cr: int = coord.y
		var cc: int = coord.z
		var cd: int = start_val - CELL_PUSHER_BASE
		for _step_i in ext_len:
			var nxt: Vector4i = CubeTopology.step(cf, cr, cc, cd, size)
			cf = nxt.x
			cr = nxt.y
			cc = nxt.z
			cd = nxt.w
			if cf == coord.x and cr == coord.y and cc == coord.z:
				return "Extended entry %s collides with its own base" % entry
			var p_idx: int = CubeTopology.cell_index(cf, cr, cc, size)
			if cells[p_idx] != CELL_EMPTY:
				return "Extended entry %s collides with occupied cell at %s" % [
					entry, CubeTopology.format_move(cf, cr, cc, size)
				]
			cells[p_idx] = CELL_PIPE_BASE + cd
	return ""
