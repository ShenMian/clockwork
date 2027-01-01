use clockwork::prelude::*;
use godot::prelude::*;

pub(crate) fn text_result(text: &str) -> VarDictionary {
    let mut result = VarDictionary::new();
    set_value(&mut result, "ok", true);
    set_value(&mut result, "text", GString::from(text));
    set_value(&mut result, "error", GString::new());
    result
}

pub(crate) fn dict_string(
    dict: &VarDictionary,
    key: &str,
    default: &str,
) -> Result<String, String> {
    match dict.get(key) {
        None => Ok(default.to_owned()),
        Some(value) => value
            .try_to::<GString>()
            .map(|text| text.to_string())
            .map_err(|_| format!("invalid_field: {key}")),
    }
}

pub(crate) fn dict_int(dict: &VarDictionary, key: &str, default: i64) -> Result<i64, String> {
    match dict.get(key) {
        None => Ok(default),
        Some(value) => value
            .try_to::<i64>()
            .map_err(|_| format!("invalid_field: {key}")),
    }
}

pub(crate) fn dict_bytes(dict: &VarDictionary, key: &str) -> Result<Vec<u8>, String> {
    let Some(value) = dict.get(key) else {
        return Err(format!("missing_field: {key}"));
    };
    value
        .try_to::<PackedByteArray>()
        .map(|bytes| bytes.to_vec())
        .map_err(|_| format!("invalid_field: {key}"))
}

pub(crate) fn dict_string_array(dict: &VarDictionary, key: &str) -> Result<Vec<String>, String> {
    let Some(value) = dict.get(key) else {
        return Ok(Vec::new());
    };
    if let Ok(array) = value.try_to::<Array<Variant>>() {
        let mut out = Vec::with_capacity(array.len());
        for item in array.iter_shared() {
            out.push(
                item.try_to::<GString>()
                    .map_err(|_| format!("invalid_field: {key}"))?
                    .to_string(),
            );
        }
        return Ok(out);
    }
    if let Ok(array) = value.try_to::<PackedStringArray>() {
        return Ok(array
            .to_vec()
            .into_iter()
            .map(|item| item.to_string())
            .collect());
    }
    Err(format!("invalid_field: {key}"))
}

pub(crate) fn level_from_dict(dict: &VarDictionary) -> Result<Level, String> {
    let size_i = dict_int(dict, "size", 4)?;
    if size_i <= 0 || size_i as usize > MAX_SIZE {
        return Err(format!("invalid_field: size ({size_i})"));
    }
    let par_i = dict_int(dict, "par", 0)?;
    if par_i < 0 || par_i > i64::from(u32::MAX) {
        return Err(format!("invalid_field: par ({par_i})"));
    }
    let size = size_i as usize;
    let default_face = match dict_string(dict, "default_face", "wall")?
        .to_lowercase()
        .as_str()
    {
        "empty" => DefaultFace::Empty,
        _ => DefaultFace::Wall,
    };
    let solution = Solution::parse_lossy(&dict_string(dict, "solution", "")?, size);
    Ok(Level {
        id: dict_string(dict, "id", "")?,
        title: dict_string(dict, "title", "")?,
        pack: dict_string(dict, "pack", "")?,
        difficulty: dict_string(dict, "difficulty", "")?,
        size,
        par: par_i as u32,
        default_face,
        extended: dict_string_array(dict, "extended")?,
        solution,
        cells: dict_bytes(dict, "cells")?,
        dest: dict_bytes(dict, "dest")?,
    })
}

pub(crate) fn make_level(
    size: i32,
    cells: &PackedByteArray,
    dest: &PackedByteArray,
) -> Result<Level, String> {
    if size <= 0 {
        return Err("invalid_size".to_owned());
    }
    Ok(Level {
        size: size as usize,
        cells: cells.to_vec(),
        dest: dest.to_vec(),
        ..Level::default()
    })
}

pub(crate) fn make_level_and_state(
    size: i32,
    cells: &PackedByteArray,
    dest: &PackedByteArray,
) -> Result<(Level, BoardState), String> {
    let level = make_level(size, cells, dest)?;
    let state = BoardState::try_from_level(&level).map_err(|error| error.to_string())?;
    Ok((level, state))
}

pub(crate) fn usized_index(value: i32, bound: usize) -> Option<usize> {
    let index = usize::try_from(value).ok()?;
    (index < bound).then_some(index)
}

pub(crate) fn checked_cell(
    size: usize,
    face: i32,
    row: i32,
    col: i32,
) -> Option<(Face, usize, usize)> {
    let face = usized_index(face, 6).and_then(Face::from_index)?;
    let row = usize::try_from(row).ok()?;
    let col = usize::try_from(col).ok()?;
    (row < size && col < size).then_some((face, row, col))
}

pub(crate) fn step_to_vector4(step: Step) -> Vector4i {
    Vector4i::new(
        step.face.index() as i32,
        step.row as i32,
        step.col as i32,
        step.dir.index() as i32,
    )
}

pub(crate) fn steps_array(steps: &[Step]) -> VarArray {
    let mut array = VarArray::new();
    for step in steps {
        array.push(&step_to_vector4(*step).to_variant());
    }
    array
}

pub(crate) fn move_event_to_dict(event: &MoveEvent) -> VarDictionary {
    let mut dict = VarDictionary::new();
    set_value(&mut dict, "ok", event.ok);
    if !event.ok {
        return dict;
    }
    set_value(&mut dict, "solved", event.solved);
    if let Some(kind) = event.kind {
        set_value(&mut dict, "type", GString::from(kind.as_str()));
    }
    set_value(&mut dict, "head", move_to_vector3(event.head));
    if let Some(dir) = event.head_dir {
        set_value(&mut dict, "head_dir", dir.index() as i64);
    }
    set_value(&mut dict, "length", event.length as i64);
    set_value(&mut dict, "pipes", steps_array(&event.pipes));
    if let Some(pushed) = &event.pushed {
        let mut pushed_dict = VarDictionary::new();
        set_value(&mut pushed_dict, "from", move_to_vector3(pushed.from));
        set_value(&mut pushed_dict, "to", move_to_vector3(pushed.to));
        set_value(&mut pushed_dict, "old_value", i64::from(pushed.old_value));
        set_value(&mut pushed_dict, "new_value", i64::from(pushed.new_value));
        set_value(&mut pushed_dict, "path", steps_array(&pushed.path));
        set_value(&mut dict, "pushed", pushed_dict);
    } else {
        set_value(&mut dict, "pushed", VarDictionary::new());
    }
    dict
}

pub(crate) fn level_to_dict(level: &Level) -> VarDictionary {
    let mut dict = VarDictionary::new();
    set_value(&mut dict, "ok", true);
    set_value(&mut dict, "error", GString::new());
    set_value(&mut dict, "format", GString::from("cwl/1"));
    set_value(&mut dict, "id", GString::from(level.id.as_str()));
    set_value(&mut dict, "title", GString::from(level.title.as_str()));
    set_value(&mut dict, "pack", GString::from(level.pack.as_str()));
    set_value(
        &mut dict,
        "difficulty",
        GString::from(level.difficulty.as_str()),
    );
    set_value(&mut dict, "size", level.size as i64);
    set_value(&mut dict, "par", i64::from(level.par));
    set_value(
        &mut dict,
        "default_face",
        GString::from(level.default_face.as_str()),
    );
    let mut extended = VarArray::new();
    for entry in &level.extended {
        extended.push(&GString::from(entry.as_str()).to_variant());
    }
    set_value(&mut dict, "extended", extended);
    set_value(
        &mut dict,
        "solution",
        GString::from(level.solution.to_notation(level.size).as_str()),
    );
    let cells: PackedByteArray = level.cells.clone().into();
    let dest: PackedByteArray = level.dest.clone().into();
    set_value(&mut dict, "cells", cells);
    set_value(&mut dict, "dest", dest);
    dict
}

pub(crate) fn move_from_vector3(cell: Vector3i) -> Option<Move> {
    if cell.x < 0 || cell.y < 0 || cell.z < 0 {
        return None;
    }
    let face = Face::from_index(cell.x as usize)?;
    Some(Move::new(face, cell.y as usize, cell.z as usize))
}

pub(crate) fn move_to_vector3(mv: Move) -> Vector3i {
    Vector3i::new(mv.face.index() as i32, mv.row as i32, mv.col as i32)
}

pub(crate) fn moves_array(moves: &[Move]) -> VarArray {
    let mut array = VarArray::new();
    for mv in moves {
        array.push(&move_to_vector3(*mv).to_variant());
    }
    array
}

pub(crate) fn waypoint_to_dict(waypoint: &CrateWaypoint, size: usize) -> VarDictionary {
    let mut result = VarDictionary::new();
    set_value(&mut result, "cell", move_to_vector3(waypoint.cell));
    set_value(&mut result, "moves", moves_array(&waypoint.path.moves));
    set_value(&mut result, "trajectory", moves_array(&waypoint.trajectory));
    set_value(
        &mut result,
        "notation",
        GString::from(waypoint.path.to_notation(size).as_str()),
    );
    result
}

pub(crate) fn waypoints_to_array(waypoints: &[CrateWaypoint], size: usize) -> VarArray {
    let mut array = VarArray::new();
    for waypoint in waypoints {
        array.push(&waypoint_to_dict(waypoint, size).to_variant());
    }
    array
}

pub(crate) fn search_result_to_dict(result: &SearchResult, size: usize) -> VarDictionary {
    let mut dict = VarDictionary::new();
    set_value(&mut dict, "ok", true);
    set_value(
        &mut dict,
        "solution",
        GString::from(result.solution.to_notation(size).as_str()),
    );
    set_value(&mut dict, "moves", moves_array(&result.solution.moves));
    set_value(&mut dict, "optimal", result.optimal);
    set_value(&mut dict, "expanded", result.expanded as i64);
    set_value(&mut dict, "generated", result.generated as i64);
    set_value(
        &mut dict,
        "elapsed_ms",
        result.elapsed.as_secs_f64() * 1000.0,
    );
    dict
}

pub(crate) fn set_value<T: ToGodot>(dict: &mut VarDictionary, key: &str, value: T) {
    dict.set(key, &value.to_variant());
}

pub(crate) fn error_result(error: &str) -> VarDictionary {
    let mut dict = VarDictionary::new();
    set_value(&mut dict, "ok", false);
    set_value(&mut dict, "error", GString::from(error));
    dict
}

pub(crate) fn search_error_result(error: SearchError) -> VarDictionary {
    error_result(search_error_key(error))
}

pub(crate) fn search_error_key(error: SearchError) -> &'static str {
    match error {
        SearchError::NoSolution => "no_solution",
        SearchError::Interrupted => "interrupted",
        SearchError::LimitExceeded => "limit_exceeded",
    }
}

pub(crate) fn solver_error_key(error: SolverError) -> String {
    match error {
        SolverError::InvalidLevel(message) => format!("invalid_level: {message}"),
        SolverError::StateMismatch => "state_mismatch".to_owned(),
    }
}

pub(crate) fn waypoint_error_key(error: WaypointError) -> String {
    match error {
        WaypointError::InvalidState => "invalid_state".to_owned(),
        WaypointError::NoCrate { .. } => "no_crate".to_owned(),
        WaypointError::LimitExceeded => "limit_exceeded".to_owned(),
    }
}

pub(crate) fn option_int(options: &VarDictionary, key: &str) -> Result<Option<i64>, String> {
    match options.get(key) {
        None => Ok(None),
        Some(value) => match value.try_to::<i64>() {
            Ok(number) => Ok(Some(number)),
            Err(_) => Err(format!("invalid_option: {key}")),
        },
    }
}

pub(crate) fn option_limit_u64(options: &VarDictionary, key: &str) -> Result<Option<u64>, String> {
    option_int(options, key)?
        .map(|value| u64::try_from(value).map_err(|_| format!("invalid_option: {key}")))
        .transpose()
}

pub(crate) fn option_limit_u32(options: &VarDictionary, key: &str) -> Result<Option<u32>, String> {
    option_int(options, key)?
        .map(|value| u32::try_from(value).map_err(|_| format!("invalid_option: {key}")))
        .transpose()
}

pub(crate) fn parse_search_options(options: &VarDictionary) -> Result<SearchOptions, String> {
    let algorithm = match option_int(options, "algorithm")? {
        None | Some(0) => Algorithm::Bfs,
        Some(1) => Algorithm::AStar,
        Some(2) => Algorithm::IdaStar,
        Some(_) => return Err("invalid_option: algorithm".to_owned()),
    };
    let strategy = match option_int(options, "strategy")? {
        None | Some(0) => Strategy::Optimal,
        Some(1) => Strategy::Quick,
        Some(_) => return Err("invalid_option: strategy".to_owned()),
    };
    Ok(SearchOptions {
        algorithm,
        strategy,
        max_nodes: option_limit_u64(options, "max_nodes")?,
        max_depth: option_limit_u32(options, "max_depth")?,
    })
}

pub(crate) fn parse_waypoint_options(options: &VarDictionary) -> Result<WaypointOptions, String> {
    Ok(WaypointOptions {
        max_states: option_limit_u64(options, "max_states")?,
        max_depth: option_limit_u32(options, "max_depth")?,
    })
}
