class_name GameCatalog
extends RefCounted
## Metadata catalog for the 12 built-in Pushing Machine 3D v1.2 difficulty packs.

const LEVELS_PER_DIFF: int = 900
const PACKS_PER_DIFF: int = 12
const LEVELS_PER_PACK: int = 75
const LEVELS_PER_PAGE: int = 15 # 3×5 grid matching original UX

const DIFFICULTIES: Array[Dictionary] = [
	{"num": 1, "slug": "practice", "pack": "01_practice", "label": "Practice"},
	{"num": 2, "slug": "beginner", "pack": "02_beginner", "label": "Beginner"},
	{"num": 3, "slug": "amateur", "pack": "03_amateur", "label": "Amateur"},
	{"num": 4, "slug": "average", "pack": "04_average", "label": "Average"},
	{"num": 5, "slug": "experienced", "pack": "05_experienced", "label": "Experienced"},
	{"num": 6, "slug": "skilled", "pack": "06_skilled", "label": "Skilled"},
	{"num": 7, "slug": "professional", "pack": "07_professional", "label": "Professional"},
	{"num": 8, "slug": "expert", "pack": "08_expert", "label": "Expert"},
	{"num": 9, "slug": "extreme", "pack": "09_extreme", "label": "Extreme"},
	{"num": 10, "slug": "ultimate", "pack": "10_ultimate", "label": "Ultimate"},
	{"num": 11, "slug": "genius", "pack": "11_genius", "label": "Genius"},
	{"num": 12, "slug": "impossible", "pack": "12_impossible", "label": "Impossible"},
]


static func pack_file_path(pack_name: String) -> String:
	return "res://levels/pm3d_packs/%s.cwl" % pack_name


static func level_id(diff_num: int, level_index: int) -> String:
	return "pm3d-%02d-%03d" % [diff_num, level_index]


static func get_difficulty_by_pack(pack_name: String) -> Dictionary:
	for d in DIFFICULTIES:
		if str(d["pack"]) == pack_name:
			return d
	return DIFFICULTIES[0]


static func parse_level_id(id: String) -> Dictionary:
	# Format: "pm3d-01-012"
	var parts: PackedStringArray = id.split("-")
	if parts.size() != 3:
		return {}
	var diff_num: int = parts[1].to_int()
	var idx: int = parts[2].to_int()
	if diff_num < 1 or diff_num > DIFFICULTIES.size() or idx < 1 or idx > LEVELS_PER_DIFF:
		return {}
	return {"diff": DIFFICULTIES[diff_num - 1], "index": idx}


static func get_difficulty_progress(save: SaveManager, diff: Dictionary, mode: String) -> Dictionary:
	var pack_name: String = str(diff["pack"])
	var diff_num: int = int(diff["num"])
	if mode == SaveManager.MODE_RELAX:
		var passed_count: int = save.get_relax_passed(pack_name).size()
		return {"done": passed_count, "total": LEVELS_PER_DIFF, "pct": int(round(100.0 * passed_count / LEVELS_PER_DIFF))}
	# Challenge mode: sum stars using cached pars when available, else count clears
	var cleared: int = 0
	for i in range(1, LEVELS_PER_DIFF + 1):
		if save.get_best_moves(level_id(diff_num, i)) > 0:
			cleared += 1
	return {"done": cleared, "total": LEVELS_PER_DIFF, "pct": int(round(100.0 * cleared / LEVELS_PER_DIFF))}


static func get_pack_slice_progress(save: SaveManager, diff: Dictionary, pack_slice: int, mode: String) -> Dictionary:
	var start_idx: int = pack_slice * LEVELS_PER_PACK + 1
	var end_idx: int = start_idx + LEVELS_PER_PACK - 1
	var pack_name: String = str(diff["pack"])
	var diff_num: int = int(diff["num"])
	var done: int = 0
	if mode == SaveManager.MODE_RELAX:
		var passed: PackedStringArray = save.get_relax_passed(pack_name)
		for i in range(start_idx, end_idx + 1):
			if level_id(diff_num, i) in passed:
				done += 1
	else:
		for i in range(start_idx, end_idx + 1):
			if save.get_best_moves(level_id(diff_num, i)) > 0:
				done += 1
	return {
		"start": start_idx,
		"end": end_idx,
		"done": done,
		"total": LEVELS_PER_PACK,
		"pct": int(round(100.0 * done / LEVELS_PER_PACK)),
	}
