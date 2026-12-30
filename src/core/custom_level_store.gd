class_name CustomLevelStore
extends RefCounted
## File and serialization service for custom CWL levels under `user://custom_levels/`.
##
## Prefers the Rust GDExtension `write_level` / `write_pack` serializer and
## falls back to a lightweight GDScript writer when the extension is missing.

const DEFAULT_DIR: String = "user://custom_levels"
const AUTOSAVE_NAME: String = "_autosave.cwl"

var base_dir: String = DEFAULT_DIR
var _bridge: AlgorithmBridge = null


func _init(dir_path: String = DEFAULT_DIR) -> void:
	base_dir = dir_path
	_bridge = AlgorithmBridge.new()


func ensure_dir() -> bool:
	var abs_path: String = ProjectSettings.globalize_path(base_dir)
	if DirAccess.dir_exists_absolute(abs_path):
		return true
	var err: Error = DirAccess.make_dir_recursive_absolute(abs_path)
	return err == OK or DirAccess.dir_exists_absolute(abs_path)


func autosave_path() -> String:
	return base_dir.path_join(AUTOSAVE_NAME)


func write_autosave(level: Dictionary) -> Dictionary:
	ensure_dir()
	var res: Dictionary = serialize_level(level)
	if not bool(res.get("ok", false)):
		return res
	var path: String = autosave_path()
	var err: Error = _write_text(path, str(res["text"]))
	if err != OK:
		return {"ok": false, "error": "Failed to write autosave (error %d)" % err}
	return {"ok": true, "path": path, "text": res["text"]}


func read_autosave() -> Dictionary:
	var path: String = autosave_path()
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": "No autosave"}
	return load_file(path)


func clear_autosave() -> void:
	if FileAccess.file_exists(autosave_path()):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(autosave_path()))


func list_level_files() -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(base_dir)):
		return out
	var da: DirAccess = DirAccess.open(base_dir)
	if da == null:
		return out
	da.list_dir_begin()
	var fname: String = da.get_next()
	while not fname.is_empty():
		if not da.current_is_dir() and fname.to_lower().ends_with(".cwl") and not fname.begins_with("_"):
			out.append(base_dir.path_join(fname))
		fname = da.get_next()
	da.list_dir_end()
	out.sort()
	return out


func list_custom_levels() -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	for path in list_level_files():
		var loaded: Dictionary = load_file(path)
		if not bool(loaded.get("ok", false)):
			continue
		var levels: Array = loaded.get("levels", [])
		var is_pack: bool = bool(loaded.get("is_pack", false))
		for i in levels.size():
			var lv: Dictionary = levels[i]
			if not bool(lv.get("ok", false)):
				continue
			entries.append({
				"path": path,
				"index": i + 1 if is_pack else 0,
				"is_pack": is_pack,
				"id": str(lv.get("id", "")),
				"title": str(lv.get("title", "")),
				"pack": str(lv.get("pack", "")),
				"difficulty": str(lv.get("difficulty", "")),
				"par": int(lv.get("par", 0)),
				"size": int(lv.get("size", 4)),
				"grid": preview_grid(lv),
				"level": lv,
			})
	return entries


static func preview_grid(level: Dictionary) -> String:
	var size: int = int(level.get("size", 4))
	var cells: PackedByteArray = level.get("cells", PackedByteArray())
	var dest: PackedByteArray = level.get("dest", PackedByteArray())
	var default_ch: String = "#" if str(level.get("default_face", "wall")) == "wall" else "_"
	var out: String = ""
	for face in [CubeTopology.FACE_U, CubeTopology.FACE_F, CubeTopology.FACE_R]:
		for r in 4:
			for c in 4:
				if size == 4:
					var i: int = CubeTopology.cell_index(face, r, c, size)
					out += cell_symbol(
						int(cells[i]) if i < cells.size() else 0,
						i < dest.size() and dest[i] != 0,
						int(cells[i]) if i < cells.size() else 0
					)
				elif r < size and c < size:
					var i2: int = CubeTopology.cell_index(face, r, c, size)
					if i2 < cells.size():
						out += cell_symbol(int(cells[i2]), i2 < dest.size() and dest[i2] != 0, int(cells[i2]))
					else:
						out += default_ch
				else:
					out += default_ch
	return out


static func cell_symbol(cell_value: int, is_dest: bool, raw_value: int = -1) -> String:
	var v: int = cell_value
	if v >= EditorDocument.CELL_PIPE_BASE and v <= EditorDocument.CELL_PIPE_BASE + 3:
		v = EditorDocument.CELL_EMPTY
	if v == EditorDocument.CELL_WALL:
		return "#"
	if v == EditorDocument.CELL_EMPTY:
		return "." if is_dest else "_"
	if v == EditorDocument.CELL_CRATE:
		return "*" if is_dest else "$"
	if EditorDocument.is_pusher_value(v):
		var d: int = v - EditorDocument.CELL_PUSHER_BASE
		var ch: String = CubeTopology.DIR_NAMES[d]
		return ch.to_upper() if is_dest else ch
	if raw_value >= 0 and raw_value >= EditorDocument.CELL_PIPE_BASE and raw_value <= EditorDocument.CELL_PIPE_BASE + 3:
		return "_"
	return "_"


func save_level(level: Dictionary, path: String = "", append_cwl: bool = true) -> Dictionary:
	ensure_dir()
	var target: String = path
	if target.is_empty():
		var base_name: String = _sanitize_filename(str(level.get("id", "custom-level")))
		if base_name.is_empty():
			base_name = "custom-level"
		target = base_dir.path_join(base_name + ".cwl")
	elif append_cwl and not target.to_lower().ends_with(".cwl"):
		target += ".cwl"
	var res: Dictionary = serialize_level(level)
	if not bool(res.get("ok", false)):
		return res
	var err: Error = _write_text(target, str(res["text"]))
	if err != OK:
		return {"ok": false, "error": "Failed to write %s (error %d)" % [target, err]}
	return {"ok": true, "path": target, "text": res["text"]}


func save_pack(levels: Array, path: String = "", append_cwl: bool = true) -> Dictionary:
	ensure_dir()
	var target: String = path
	if target.is_empty():
		var pack_name: String = ""
		if not levels.is_empty():
			pack_name = str((levels[0] as Dictionary).get("pack", ""))
		if pack_name.is_empty():
			pack_name = "custom-pack"
		target = base_dir.path_join(_sanitize_filename(pack_name) + ".cwl")
	elif append_cwl and not target.to_lower().ends_with(".cwl"):
		target += ".cwl"
	var res: Dictionary = serialize_pack(levels)
	if not bool(res.get("ok", false)):
		return res
	var err: Error = _write_text(target, str(res["text"]))
	if err != OK:
		return {"ok": false, "error": "Failed to write %s (error %d)" % [target, err]}
	return {"ok": true, "path": target, "text": res["text"]}


func load_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": "File not found: %s" % path}
	var text: String = FileAccess.get_file_as_string(path)
	return parse_text(text)


func parse_text(text: String) -> Dictionary:
	var is_pack: bool = text.contains("[[levels]]")
	if is_pack:
		if _bridge != null and _bridge.available:
			var parsed: Array[Dictionary] = _bridge.parse_pack(text)
			if not parsed.is_empty():
				var first_error: String = ""
				for item in parsed:
					if not bool(item.get("ok", false)):
						first_error = str(item.get("error", "Failed to parse pack"))
						break
				if first_error.is_empty():
					return {"ok": true, "is_pack": true, "levels": parsed, "error": ""}
				return {"ok": false, "is_pack": true, "levels": [], "error": first_error}
		var fallback: Array[Dictionary] = CwlLoader.parse_pack(text)
		if not fallback.is_empty():
			var fallback_error: String = ""
			for item in fallback:
				if not bool(item.get("ok", false)):
					fallback_error = str(item.get("error", "Failed to parse pack"))
					break
			if fallback_error.is_empty():
				return {"ok": true, "is_pack": true, "levels": fallback, "error": ""}
			return {"ok": false, "is_pack": true, "levels": [], "error": fallback_error}
		return {"ok": false, "is_pack": true, "levels": [], "error": "Failed to parse pack"}
	if _bridge != null and _bridge.available:
		var single: Dictionary = _bridge.parse_level(text)
		if bool(single.get("ok", false)):
			return {"ok": true, "is_pack": false, "levels": [single], "error": ""}
		var fallback_single: Dictionary = CwlLoader.parse_single(text)
		if bool(fallback_single.get("ok", false)):
			return {"ok": true, "is_pack": false, "levels": [fallback_single], "error": ""}
		return {"ok": false, "is_pack": false, "levels": [], "error": str(single.get("error", "Parse failed"))}
	var parsed_single: Dictionary = CwlLoader.parse_single(text)
	if bool(parsed_single.get("ok", false)):
		return {"ok": true, "is_pack": false, "levels": [parsed_single], "error": ""}
	return {"ok": false, "is_pack": false, "levels": [], "error": str(parsed_single.get("error", "Parse failed"))}


func serialize_level(level: Dictionary) -> Dictionary:
	if _bridge != null and _bridge.available:
		var res: Dictionary = _bridge.write_level(level)
		if bool(res.get("ok", false)):
			return {"ok": true, "text": str(res.get("text", "")), "error": ""}
		var error: String = str(res.get("error", "write_failed"))
		if error != "extension_unavailable":
			return {"ok": false, "text": "", "error": error}
	return _fallback_write(level, false)


func serialize_pack(levels: Array) -> Dictionary:
	if _bridge != null and _bridge.available:
		var res: Dictionary = _bridge.write_pack(levels)
		if bool(res.get("ok", false)):
			return {"ok": true, "text": str(res.get("text", "")), "error": ""}
		var error: String = str(res.get("error", "write_failed"))
		if error != "extension_unavailable":
			return {"ok": false, "text": "", "error": error}
	return _fallback_write_pack(levels)


func _fallback_write_pack(levels: Array) -> Dictionary:
	var parts: PackedStringArray = PackedStringArray()
	for i in levels.size():
		var one: Dictionary = _fallback_write(levels[i], true)
		if not bool(one.get("ok", false)):
			return one
		parts.append(str(one["text"]))
	return {"ok": true, "text": "\n".join(parts), "error": ""}


func _fallback_write(level: Dictionary, as_pack_block: bool) -> Dictionary:
	var size_i: int = int(level.get("size", 4))
	if size_i <= 0 or size_i > EditorDocument.MAX_SIZE:
		return {"ok": false, "text": "", "error": "Invalid board size: %d" % size_i}
	var size: int = size_i
	var total: int = CubeTopology.FACE_COUNT * size * size
	var cells_in: PackedByteArray = level.get("cells", PackedByteArray())
	var dest_in: PackedByteArray = level.get("dest", PackedByteArray())
	if cells_in.size() != total or dest_in.size() != total:
		return {"ok": false, "text": "", "error": "level buffers do not match board size"}
	var cells: PackedByteArray = cells_in.duplicate()
	var consumed: PackedByteArray = PackedByteArray()
	consumed.resize(total)
	consumed.fill(0)
	var extended: Array[String] = []
	for i in total:
		var v: int = int(cells[i])
		if not EditorDocument.is_pusher_value(v):
			continue
		var coord: Vector3i = CubeTopology.index_to_coord(i, size)
		var cf: int = coord.x
		var cr: int = coord.y
		var cc: int = coord.z
		var cd: int = v - EditorDocument.CELL_PUSHER_BASE
		var count: int = 0
		for _k in size * 4 - 1:
			var nxt: Vector4i = CubeTopology.step(cf, cr, cc, cd, size)
			var nidx: int = CubeTopology.cell_index(nxt.x, nxt.y, nxt.z, size)
			if nidx == i:
				break
			if int(cells[nidx]) == EditorDocument.CELL_PIPE_BASE + nxt.w and int(consumed[nidx]) == 0:
				consumed[nidx] = 1
				count += 1
				cf = nxt.x
				cr = nxt.y
				cc = nxt.z
				cd = nxt.w
			else:
				break
		if count > 0:
			extended.append("%s:%d" % [CubeTopology.format_move(coord.x, coord.y, coord.z, size), count])
	for i in total:
		if EditorDocument.is_pipe_value(int(cells[i])):
			if int(consumed[i]) == 0:
				return {"ok": false, "text": "", "error": "cannot serialize stray pipe cells"}
			cells[i] = EditorDocument.CELL_EMPTY

	var out: PackedStringArray = PackedStringArray()
	if as_pack_block:
		out.append("[[levels]]")
	out.append("format = \"cwl/1\"")
	var id: String = str(level.get("id", ""))
	var title: String = str(level.get("title", ""))
	var pack: String = str(level.get("pack", ""))
	var difficulty: String = str(level.get("difficulty", ""))
	if not id.is_empty():
		out.append("id = %s" % _quote(id))
	if not title.is_empty():
		out.append("title = %s" % _quote(title))
	if not pack.is_empty():
		out.append("pack = %s" % _quote(pack))
	if not difficulty.is_empty():
		out.append("difficulty = %s" % _quote(difficulty))
	out.append("size = %d" % size)
	out.append("par = %d" % maxi(0, int(level.get("par", 0))))
	var default_face: String = "empty" if str(level.get("default_face", "wall")).to_lower() == "empty" else "wall"
	out.append("default_face = %s" % _quote(default_face))
	if not extended.is_empty():
		var quoted: PackedStringArray = PackedStringArray()
		for e in extended:
			quoted.append(_quote(e))
		out.append("extended = [%s]" % ", ".join(quoted))
	var solution: String = str(level.get("solution", "")).strip_edges()
	if not solution.is_empty():
		out.append("solution = %s" % _quote(solution))
	out.append("")
	out.append("[levels.faces]" if as_pack_block else "[faces]")
	for f in CubeTopology.FACE_COUNT:
		var face_name: String = CubeTopology.FACE_NAMES[f]
		out.append("%s = \"\"\"" % face_name)
		for r in size:
			var row_syms: PackedStringArray = PackedStringArray()
			for c in size:
				var idx: int = CubeTopology.cell_index(f, r, c, size)
				row_syms.append(cell_symbol(int(cells[idx]), int(dest_in[idx]) != 0))
			out.append(" ".join(row_syms))
		out.append("\"\"\"")
		out.append("")
	return {"ok": true, "text": "\n".join(out), "error": ""}


static func _quote(value: String) -> String:
	return "\"%s\"" % value.replace("\\", "\\\\").replace("\"", "\\\"")


func _write_text(path: String, text: String) -> Error:
	var f: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(text)
	f.close()
	return OK


static func _sanitize_filename(name: String) -> String:
	var out: String = ""
	for ch in name.strip_edges():
		if ch in "\\/:*?\"<>|":
			out += "_"
		elif ch == " ":
			out += "_"
		else:
			out += ch
	return out
