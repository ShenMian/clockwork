class_name GameCatalog
extends RefCounted
## Discovers level files from a configurable directory and exposes them as
## browsable packs. Makes no assumptions about file names, pack counts,
## level counts, level IDs, or board sizes.

const DEFAULT_LEVELS_DIR: String = "res://levels"
const LEVELS_PER_PAGE: int = 15

static var DIFFICULTIES: Array[Dictionary] = []
static var _level_lookup: Dictionary = {}
static var _requested_dir: String = ""
static var _active_dir: String = ""
static var _loaded: bool = false


static func ensure_loaded() -> void:
	if not _loaded:
		reload()


static func get_levels_dir() -> String:
	ensure_loaded()
	return _active_dir


static func set_levels_dir(dir_path: String) -> void:
	if dir_path.strip_edges().is_empty():
		_requested_dir = ""
	else:
		_requested_dir = dir_path
	reload()


static func reset_levels_dir() -> void:
	_requested_dir = ""
	reload()


static func reload() -> void:
	_loaded = true
	_active_dir = _normalize_dir(_resolve_configured_dir())
	DIFFICULTIES.clear()
	_level_lookup.clear()
	CwlLoader.clear_preview_cache()

	var files: Array[Dictionary] = []
	_collect_cwl_files(_active_dir, "", files)
	if files.is_empty():
		push_warning("No .cwl levels found in %s" % _active_dir)
		return
	files.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a["rel"]).naturalnocasecmp_to(str(b["rel"])) < 0
	)

	var base_counts: Dictionary = {}
	for info in files:
		var base: String = str(info["base"])
		base_counts[base] = int(base_counts.get(base, 0)) + 1

	var used_keys: Dictionary = {}
	var used_ids: Dictionary = {}
	for info in files:
		var raw_previews: Array[Dictionary] = CwlLoader.load_pack_previews(str(info["path"]))
		if raw_previews.is_empty():
			continue
		var previews: Array[Dictionary] = []
		for src in raw_previews:
			previews.append(src.duplicate())

		var base: String = str(info["base"])
		var key: String = base
		if int(base_counts.get(base, 0)) > 1:
			key = str(info["rel"]).get_basename()
		var unique_key: String = key
		var suffix: int = 2
		while used_keys.has(unique_key):
			unique_key = "%s_%d" % [key, suffix]
			suffix += 1
		key = unique_key
		used_keys[key] = true

		var id_prefix: String = key.replace("/", "_")
		for i in previews.size():
			var lid: String = str(previews[i].get("id", "")).strip_edges()
			if lid.is_empty() or used_ids.has(lid):
				lid = "%s-%03d" % [id_prefix, i + 1]
				var id_suffix: int = 2
				while used_ids.has(lid):
					lid = "%s-%03d_%d" % [id_prefix, i + 1, id_suffix]
					id_suffix += 1
			used_ids[lid] = true
			previews[i]["id"] = lid
			previews[i]["index"] = i + 1

		var label: String = ""
		for p in previews:
			var diff_label: String = str(p.get("difficulty", "")).strip_edges()
			if not diff_label.is_empty():
				label = diff_label
				break
		if label.is_empty():
			for p in previews:
				var pack_label: String = str(p.get("pack", "")).strip_edges()
				if not pack_label.is_empty():
					label = pack_label
					break
		if label.is_empty():
			label = base

		var entry: Dictionary = {
			"num": DIFFICULTIES.size() + 1,
			"slug": base.to_lower(),
			"pack": key,
			"path": str(info["path"]),
			"label": label,
			"label_key": "",
			"level_count": previews.size(),
			"previews": previews,
		}
		DIFFICULTIES.append(entry)
		for i in previews.size():
			_level_lookup[str(previews[i]["id"])] = {"diff": entry, "index": i + 1}


static func get_difficulties() -> Array[Dictionary]:
	ensure_loaded()
	return DIFFICULTIES


static func get_difficulty_label(diff: Dictionary) -> String:
	var key: String = str(diff.get("label_key", ""))
	if not key.is_empty():
		return TranslationServer.translate(key)
	return str(diff.get("label", ""))


static func get_pack_previews(diff: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var cached: Variant = diff.get("previews", null)
	if cached is Array:
		for item in cached:
			if item is Dictionary:
				out.append(item)
		return out
	var path: String = str(diff.get("path", ""))
	if path.is_empty():
		var pack_name: String = str(diff.get("pack", ""))
		if not pack_name.is_empty():
			path = pack_file_path(pack_name)
	if path.is_empty():
		return out
	return CwlLoader.load_pack_previews(path)


static func get_pack_level_count(diff: Dictionary) -> int:
	var previews: Array[Dictionary] = get_pack_previews(diff)
	return previews.size()


static func pack_file_path(pack_name: String) -> String:
	ensure_loaded()
	for d in DIFFICULTIES:
		if (
			str(d.get("pack", "")) == pack_name
			or str(d.get("slug", "")) == pack_name
			or str(d.get("path", "")) == pack_name
		):
			return str(d.get("path", ""))
	return ""


static func level_id(diff_num: int, level_index: int) -> String:
	ensure_loaded()
	for d in DIFFICULTIES:
		if int(d.get("num", 0)) != diff_num:
			continue
		var previews: Array[Dictionary] = get_pack_previews(d)
		if level_index >= 1 and level_index <= previews.size():
			return str(previews[level_index - 1].get("id", ""))
		return ""
	return ""


static func get_difficulty_by_pack(pack_name: String) -> Dictionary:
	ensure_loaded()
	for d in DIFFICULTIES:
		if (
			str(d.get("pack", "")) == pack_name
			or str(d.get("slug", "")) == pack_name
			or str(d.get("path", "")) == pack_name
		):
			return d
	if not DIFFICULTIES.is_empty():
		return DIFFICULTIES[0]
	return {}


static func parse_level_id(id: String) -> Dictionary:
	ensure_loaded()
	if _level_lookup.has(id):
		return _level_lookup[id]
	return {}


static func get_difficulty_progress(save: SaveManager, diff: Dictionary, mode: String) -> Dictionary:
	var previews: Array[Dictionary] = get_pack_previews(diff)
	var total: int = previews.size()
	if total <= 0:
		return {"done": 0, "total": 0, "pct": 0}
	var done: int = 0
	var pack_name: String = str(diff.get("pack", ""))
	if mode == SaveManager.MODE_RELAX:
		var passed: PackedStringArray = save.get_relax_passed(pack_name)
		for p in previews:
			if str(p.get("id", "")) in passed:
				done += 1
	else:
		for p in previews:
			if save.get_best_moves(str(p.get("id", ""))) > 0:
				done += 1
	return {"done": done, "total": total, "pct": int(round(100.0 * done / total))}


static func get_pack_slice_progress(
	save: SaveManager, diff: Dictionary, pack_slice: int, mode: String, slice_size: int = 0
) -> Dictionary:
	var previews: Array[Dictionary] = get_pack_previews(diff)
	var total: int = previews.size()
	var step: int = slice_size if slice_size > 0 else total
	if step <= 0:
		return {"start": 1, "end": 0, "done": 0, "total": 0, "pct": 0}
	var start_idx: int = pack_slice * step + 1
	var end_idx: int = mini(start_idx + step - 1, total)
	var done: int = 0
	var pack_name: String = str(diff.get("pack", ""))
	var passed: PackedStringArray = save.get_relax_passed(pack_name) if mode == SaveManager.MODE_RELAX else PackedStringArray()
	for idx in range(start_idx, end_idx + 1):
		var lid: String = str(previews[idx - 1].get("id", ""))
		if mode == SaveManager.MODE_RELAX:
			if lid in passed:
				done += 1
		elif save.get_best_moves(lid) > 0:
			done += 1
	var slice_total: int = maxi(0, end_idx - start_idx + 1)
	return {
		"start": start_idx,
		"end": end_idx,
		"done": done,
		"total": slice_total,
		"pct": int(round(100.0 * done / slice_total)) if slice_total > 0 else 0,
	}


static func _resolve_configured_dir() -> String:
	if not _requested_dir.strip_edges().is_empty():
		return _requested_dir
	return DEFAULT_LEVELS_DIR


static func _normalize_dir(dir_path: String) -> String:
	var p: String = dir_path.strip_edges().replace("\\", "/")
	if p.is_empty():
		return DEFAULT_LEVELS_DIR
	while p.length() > 1 and p.ends_with("/") and not p.ends_with("://"):
		p = p.substr(0, p.length() - 1)
	if p.begins_with("res://") or p.begins_with("user://"):
		return p
	if _is_absolute_path(p):
		return p
	if DirAccess.dir_exists_absolute(p):
		return p
	var res_candidate: String = "res://" + p.trim_prefix("./")
	if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(res_candidate)):
		return res_candidate
	return p


static func _is_absolute_path(path: String) -> bool:
	if path.begins_with("/"):
		return true
	return path.length() >= 3 and path[1] == ":" and path[2] == "/"


static func _collect_cwl_files(dir_path: String, rel_prefix: String, out: Array[Dictionary]) -> void:
	var da: DirAccess = DirAccess.open(dir_path)
	if da == null:
		return
	da.list_dir_begin()
	var name: String = da.get_next()
	while not name.is_empty():
		if name != "." and name != ".." and not name.begins_with("."):
			var full_path: String = dir_path.path_join(name)
			var rel_path: String = name if rel_prefix.is_empty() else rel_prefix.path_join(name)
			if da.current_is_dir():
				_collect_cwl_files(full_path, rel_path, out)
			elif name.to_lower().ends_with(".cwl"):
				out.append({"path": full_path, "rel": rel_path, "base": name.get_basename()})
		name = da.get_next()
	da.list_dir_end()
