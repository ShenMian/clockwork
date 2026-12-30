use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};

use clockwork::analysis;
use clockwork::prelude::*;
use godot::classes::IRefCounted;
use godot::prelude::*;

#[derive(GodotClass)]
#[class(base=RefCounted)]
struct ClockworkSession {
    base: Base<RefCounted>,
    session: Option<Session>,
}

#[godot_api]
impl IRefCounted for ClockworkSession {
    fn init(base: Base<RefCounted>) -> Self {
        Self {
            base,
            session: None,
        }
    }
}

#[godot_api]
impl ClockworkSession {
    #[func]
    fn load_level(&mut self, size: i32, cells: PackedByteArray, dest: PackedByteArray) -> bool {
        let level = match make_level(size, &cells, &dest) {
            Ok(level) => level,
            Err(_) => {
                self.session = None;
                return false;
            }
        };
        self.session = Session::new(level).ok();
        self.session.is_some()
    }

    #[func]
    fn reset(&mut self) {
        if let Some(session) = self.session.as_mut() {
            session.reset();
        }
    }

    #[func]
    fn apply_move(&mut self, face: i32, row: i32, col: i32, record_history: bool) -> VarDictionary {
        let Some(session) = self.session.as_mut() else {
            return error_result("no_level");
        };
        let Some((face, row, col)) = checked_cell(session.size(), face, row, col) else {
            return error_result("invalid_cell");
        };
        let event = session.apply_move_with_record(face, row, col, record_history);
        move_event_to_dict(&event)
    }

    #[func]
    fn undo(&mut self) -> bool {
        self.session.as_mut().is_some_and(Session::undo)
    }

    #[func]
    fn redo(&mut self) -> bool {
        self.session.as_mut().is_some_and(Session::redo)
    }

    #[func]
    fn can_undo(&self) -> bool {
        self.session.as_ref().is_some_and(Session::can_undo)
    }

    #[func]
    fn can_redo(&self) -> bool {
        self.session.as_ref().is_some_and(Session::can_redo)
    }

    #[func]
    fn moves_count(&self) -> i32 {
        self.session
            .as_ref()
            .map_or(0, |session| session.moves_count() as i32)
    }

    #[func]
    fn size(&self) -> i32 {
        self.session
            .as_ref()
            .map_or(0, |session| session.size() as i32)
    }

    #[func]
    fn cells(&self) -> PackedByteArray {
        match self.session.as_ref() {
            Some(session) => session.cells().to_vec().into(),
            None => PackedByteArray::new(),
        }
    }

    #[func]
    fn dest(&self) -> PackedByteArray {
        match self.session.as_ref() {
            Some(session) => session.dest().to_vec().into(),
            None => PackedByteArray::new(),
        }
    }

    #[func]
    fn get_cell(&self, face: i32, row: i32, col: i32) -> i32 {
        let Some(session) = self.session.as_ref() else {
            return 0;
        };
        let Some((face, row, col)) = checked_cell(session.size(), face, row, col) else {
            return 0;
        };
        i32::from(session.state().get_cell(face, row, col))
    }

    #[func]
    fn is_dest(&self, face: i32, row: i32, col: i32) -> bool {
        let Some(session) = self.session.as_ref() else {
            return false;
        };
        let Some((face, row, col)) = checked_cell(session.size(), face, row, col) else {
            return false;
        };
        session.state().is_dest(face, row, col)
    }

    #[func]
    fn is_expanded(&self, face: i32, row: i32, col: i32) -> bool {
        let Some(session) = self.session.as_ref() else {
            return false;
        };
        let Some((face, row, col)) = checked_cell(session.size(), face, row, col) else {
            return false;
        };
        session.state().is_expanded(face, row, col)
    }

    #[func]
    fn is_pushable(&self, face: i32, row: i32, col: i32) -> bool {
        let Some(session) = self.session.as_ref() else {
            return false;
        };
        let Some((face, row, col)) = checked_cell(session.size(), face, row, col) else {
            return false;
        };
        session.state().is_pushable(face, row, col)
    }

    #[func]
    fn find_owner_pusher(&self, face: i32, row: i32, col: i32) -> Vector3i {
        let Some(session) = self.session.as_ref() else {
            return Vector3i::new(-1, -1, -1);
        };
        let Some((face, row, col)) = checked_cell(session.size(), face, row, col) else {
            return Vector3i::new(-1, -1, -1);
        };
        match session.state().find_owner_pusher(face, row, col) {
            Some(mv) => move_to_vector3(mv),
            None => Vector3i::new(-1, -1, -1),
        }
    }

    #[func]
    fn is_solved(&self) -> bool {
        self.session.as_ref().is_some_and(Session::is_solved)
    }

    #[func]
    fn moves_notation(&self) -> GString {
        match self.session.as_ref() {
            Some(session) => GString::from(session.moves_notation().as_str()),
            None => GString::new(),
        }
    }

    #[func]
    fn replay_moves(&mut self, moves: GString) -> bool {
        let Some(session) = self.session.as_mut() else {
            return false;
        };
        session.replay_moves(&moves.to_string())
    }
}

#[derive(GodotClass)]
#[class(base=RefCounted)]
struct ClockworkBridge {
    base: Base<RefCounted>,
    worker: Option<SolveWorker>,
}

struct SolveWorker {
    stop: Arc<AtomicBool>,
    stats: SharedStats,
    done: Arc<AtomicBool>,
    result: Arc<Mutex<Option<Result<SearchResult, SearchError>>>>,
    handle: Option<JoinHandle<()>>,
    size: usize,
}

impl SolveWorker {
    fn cancel(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        // Dropping the handle detaches the worker; the cooperative stop flag
        // ends its current expansion without blocking the Godot main thread.
        self.handle.take();
    }
}

#[derive(Clone, Default)]
struct SharedStats {
    expanded: Arc<AtomicU64>,
    generated: Arc<AtomicU64>,
}

impl Observer for SharedStats {
    fn on_node_expanded(&mut self, _node: &clockwork::solver::Node<'_>) {
        self.expanded.fetch_add(1, Ordering::Relaxed);
    }

    fn on_successor(
        &mut self,
        _parent: &clockwork::solver::Node<'_>,
        _child: &clockwork::solver::Node<'_>,
    ) {
        self.generated.fetch_add(1, Ordering::Relaxed);
    }
}

impl SharedStats {
    fn expanded(&self) -> u64 {
        self.expanded.load(Ordering::Relaxed)
    }

    fn generated(&self) -> u64 {
        self.generated.load(Ordering::Relaxed)
    }
}

#[godot_api]
impl IRefCounted for ClockworkBridge {
    fn init(base: Base<RefCounted>) -> Self {
        Self { base, worker: None }
    }
}

impl Drop for ClockworkBridge {
    fn drop(&mut self) {
        if let Some(mut worker) = self.worker.take() {
            worker.cancel();
        }
    }
}

#[godot_api]
impl ClockworkBridge {
    #[func]
    fn dead_cells(
        &self,
        size: i32,
        cells: PackedByteArray,
        dest: PackedByteArray,
    ) -> VarDictionary {
        let (level, _) = match make_level_and_state(size, &cells, &dest) {
            Ok(pair) => pair,
            Err(error) => return error_result(&error),
        };
        let dead_cells: PackedByteArray = analysis::static_dead_cells(&level)
            .into_iter()
            .map(u8::from)
            .collect::<Vec<u8>>()
            .into();
        let mut result = VarDictionary::new();
        set_value(&mut result, "ok", true);
        set_value(&mut result, "dead_cells", dead_cells);
        result
    }

    #[func]
    fn dead_crates(
        &self,
        size: i32,
        cells: PackedByteArray,
        dest: PackedByteArray,
        dead_cells: PackedByteArray,
    ) -> VarDictionary {
        let (_, state) = match make_level_and_state(size, &cells, &dest) {
            Ok(pair) => pair,
            Err(error) => return error_result(&error),
        };
        let dead_flags: Vec<bool> = dead_cells
            .to_vec()
            .into_iter()
            .map(|flag| flag != 0)
            .collect();
        if dead_flags.len() != state.cells().len() {
            return error_result("invalid_dead_cells");
        }
        let dead_crates = analysis::crates_on_cells(&state, &dead_flags);
        let mut result = VarDictionary::new();
        set_value(&mut result, "ok", true);
        set_value(&mut result, "dead_crates", moves_array(&dead_crates));
        result
    }

    #[func]
    fn frozen_crates(
        &self,
        size: i32,
        cells: PackedByteArray,
        dest: PackedByteArray,
    ) -> VarDictionary {
        let (level, state) = match make_level_and_state(size, &cells, &dest) {
            Ok(pair) => pair,
            Err(error) => return error_result(&error),
        };
        let mut result = VarDictionary::new();
        set_value(&mut result, "ok", true);
        set_value(
            &mut result,
            "frozen_crates",
            moves_array(&analysis::immobile_crates(&level, &state)),
        );
        result
    }

    #[func]
    fn deadlock_report(
        &self,
        size: i32,
        cells: PackedByteArray,
        dest: PackedByteArray,
    ) -> VarDictionary {
        let (level, state) = match make_level_and_state(size, &cells, &dest) {
            Ok(pair) => pair,
            Err(error) => return error_result(&error),
        };
        let report = analysis::analyze_deadlock(&level, &state);
        let mut result = VarDictionary::new();
        set_value(&mut result, "ok", true);
        set_value(&mut result, "deadlocked", report.deadlocked);
        set_value(
            &mut result,
            "frozen_crates",
            moves_array(&report.immobile_crates),
        );
        set_value(
            &mut result,
            "stranded_crates",
            moves_array(&report.stranded_crates),
        );
        result
    }

    #[func]
    fn active_pushers(
        &self,
        size: i32,
        cells: PackedByteArray,
        dest: PackedByteArray,
    ) -> VarDictionary {
        let (_, state) = match make_level_and_state(size, &cells, &dest) {
            Ok(pair) => pair,
            Err(error) => return error_result(&error),
        };
        let mut result = VarDictionary::new();
        set_value(&mut result, "ok", true);
        set_value(
            &mut result,
            "active_pushers",
            moves_array(&analysis::active_pushers(&state)),
        );
        result
    }

    #[func]
    fn write_level(&self, level: VarDictionary) -> VarDictionary {
        match level_from_dict(&level).and_then(|level| {
            clockwork::cwl::write_level(&level).map_err(|error| error.to_string())
        }) {
            Ok(text) => text_result(&text),
            Err(error) => error_result(&error),
        }
    }

    #[func]
    fn write_pack(&self, levels: Array<Variant>) -> VarDictionary {
        let mut parsed = Vec::with_capacity(levels.len());
        for item in levels.iter_shared() {
            let dict = match item.try_to::<VarDictionary>() {
                Ok(dict) => dict,
                Err(_) => return error_result("invalid_level_entry"),
            };
            match level_from_dict(&dict) {
                Ok(level) => parsed.push(level),
                Err(error) => return error_result(&error),
            }
        }
        match clockwork::cwl::write_pack(&parsed) {
            Ok(text) => text_result(&text),
            Err(error) => error_result(&error.to_string()),
        }
    }

    #[func]
    fn validate_level(&self, level: VarDictionary) -> VarDictionary {
        let level = match level_from_dict(&level) {
            Ok(level) => level,
            Err(error) => return error_result(&error),
        };
        if let Err(error) = clockwork::cwl::write_level(&level) {
            return error_result(&error.to_string());
        }
        let dest_count = level.dest.iter().filter(|&&d| d != 0).count();
        let crate_count = level
            .cells
            .iter()
            .filter(|&&c| c == clockwork::board::CELL_CRATE)
            .count();
        if dest_count != crate_count {
            return error_result(&format!(
                "Destination count ({dest_count}) != crate count ({crate_count})"
            ));
        }
        let mut result = VarDictionary::new();
        set_value(&mut result, "ok", true);
        set_value(&mut result, "error", GString::new());
        result
    }

    #[func]
    fn parse_level(&self, text: GString) -> VarDictionary {
        match parse_level(&text.to_string()) {
            Ok(level) => level_to_dict(&level),
            Err(error) => error_result(&error.to_string()),
        }
    }

    #[func]
    fn parse_pack(&self, text: GString) -> VarArray {
        let mut result = VarArray::new();
        for entry in parse_pack_entries(&text.to_string()) {
            let dict = match entry {
                Ok(level) => level_to_dict(&level),
                Err(error) => error_result(&error.to_string()),
            };
            result.push(&dict.to_variant());
        }
        result
    }

    #[func]
    fn parse_level_from_pack(&self, text: GString, level_index: i32) -> VarDictionary {
        if level_index < 1 {
            return error_result(&format!("level_index must be >= 1, got {level_index}"));
        }
        match parse_level_from_pack_text(&text.to_string(), level_index as usize) {
            Ok(level) => level_to_dict(&level),
            Err(error) => error_result(&error.to_string()),
        }
    }

    #[func]
    fn pack_previews(&self, text: GString) -> VarArray {
        let mut result = VarArray::new();
        let Ok(previews) = parse_pack_previews_text(&text.to_string()) else {
            return result;
        };
        for preview in previews {
            let mut dict = VarDictionary::new();
            set_value(&mut dict, "par", i64::from(preview.par));
            set_value(&mut dict, "grid", GString::from(preview.grid.as_str()));
            result.push(&dict.to_variant());
        }
        result
    }

    #[func]
    fn step_topology(&self, face: i32, row: i32, col: i32, dir: i32, size: i32) -> Vector4i {
        if size <= 0 || row < 0 || col < 0 || row >= size || col >= size {
            return Vector4i::new(-1, -1, -1, dir);
        }
        let Some(face) = usized_index(face, 6).and_then(Face::from_index) else {
            return Vector4i::new(-1, -1, -1, dir);
        };
        let Some(dir) = usized_index(dir, 4).and_then(Dir::from_index) else {
            return Vector4i::new(-1, -1, -1, dir);
        };
        let next = clockwork::topology::step(face, row as usize, col as usize, dir, size as usize);
        step_to_vector4(Step {
            face: next.face,
            row: next.row,
            col: next.col,
            dir: next.dir,
        })
    }

    #[func]
    fn transition_delta_cw(&self, from_dir: i32, to_dir: i32) -> i32 {
        let (Some(from), Some(to)) = (
            usized_index(from_dir, 4).and_then(Dir::from_index),
            usized_index(to_dir, 4).and_then(Dir::from_index),
        ) else {
            return 0;
        };
        i32::from(clockwork::topology::transition_delta_cw(from, to))
    }

    #[func]
    fn parse_move(&self, token: GString, size: i32) -> Vector3i {
        if size <= 0 {
            return Vector3i::new(-1, -1, -1);
        }
        match Move::parse(&token.to_string(), size as usize) {
            Ok(mv) => move_to_vector3(mv),
            Err(_) => Vector3i::new(-1, -1, -1),
        }
    }

    #[func]
    fn parse_moves(&self, text: GString, size: i32) -> VarArray {
        if size <= 0 {
            return VarArray::new();
        }
        let solution = Solution::parse_lossy(&text.to_string(), size as usize);
        moves_array(&solution.moves)
    }

    #[func]
    fn format_move(&self, face: i32, row: i32, col: i32, size: i32) -> GString {
        if row < 0 || col < 0 {
            return GString::new();
        }
        let Some(face) = usized_index(face, 6).and_then(Face::from_index) else {
            return GString::new();
        };
        let mv = Move::new(face, row as usize, col as usize);
        GString::from(mv.format(size.max(0) as usize).as_str())
    }

    #[func]
    fn format_moves(&self, moves: Array<Vector3i>, size: i32) -> GString {
        let mut parts = Vec::new();
        for cell in moves.iter_shared() {
            if let Some(face) = usized_index(cell.x, 6).and_then(Face::from_index)
                && cell.y >= 0
                && cell.z >= 0
            {
                let mv = Move::new(face, cell.y as usize, cell.z as usize);
                parts.push(mv.format(size.max(0) as usize));
            }
        }
        GString::from(parts.join(" ").as_str())
    }

    #[func]
    fn compute_stars(&self, par_moves: i32, actual_moves: i32) -> i32 {
        if par_moves <= 0 || actual_moves <= 0 {
            return 0;
        }
        i32::from(compute_stars(par_moves as u32, actual_moves as u32))
    }

    #[func]
    fn star_message_key(&self, stars: i32) -> GString {
        let key = match stars {
            3 => star_message_key(3),
            2 => star_message_key(2),
            1 => star_message_key(1),
            _ => star_message_key(0),
        };
        GString::from(key)
    }

    #[func]
    fn solve_from_state(
        &self,
        size: i32,
        cells: PackedByteArray,
        dest: PackedByteArray,
        options: VarDictionary,
    ) -> VarDictionary {
        let search_options = match parse_search_options(&options) {
            Ok(options) => options,
            Err(error) => return error_result(&error),
        };
        let (level, state) = match make_level_and_state(size, &cells, &dest) {
            Ok(pair) => pair,
            Err(error) => return error_result(&error),
        };
        let solver = match Solver::from_state(&level, &state) {
            Ok(solver) => solver,
            Err(error) => return error_result(&solver_error_key(error)),
        };
        match solver.search(&search_options) {
            Ok(result) => {
                let mut dict = search_result_to_dict(&result, level.size);
                set_value(&mut dict, "state", GString::from("done"));
                dict
            }
            Err(error) => search_error_result(error),
        }
    }

    #[func]
    fn crate_waypoints(
        &self,
        size: i32,
        cells: PackedByteArray,
        dest: PackedByteArray,
        crate_cell: Vector3i,
        options: VarDictionary,
    ) -> VarDictionary {
        let waypoint_options = match parse_waypoint_options(&options) {
            Ok(options) => options,
            Err(error) => return error_result(&error),
        };
        let (level, state) = match make_level_and_state(size, &cells, &dest) {
            Ok(pair) => pair,
            Err(error) => return error_result(&error),
        };
        let Some(crate_cell) = move_from_vector3(crate_cell) else {
            return error_result("invalid_cell");
        };
        match analysis::crate_waypoints(&level, &state, crate_cell, &waypoint_options) {
            Ok(waypoints) => {
                let mut result = VarDictionary::new();
                set_value(&mut result, "ok", true);
                set_value(
                    &mut result,
                    "restorable",
                    waypoints_to_array(&waypoints.restorable, level.size),
                );
                set_value(
                    &mut result,
                    "mutating",
                    waypoints_to_array(&waypoints.mutating, level.size),
                );
                result
            }
            Err(error) => error_result(&waypoint_error_key(error)),
        }
    }

    #[func]
    fn start_solve(
        &mut self,
        size: i32,
        cells: PackedByteArray,
        dest: PackedByteArray,
        options: VarDictionary,
    ) -> VarDictionary {
        let search_options = match parse_search_options(&options) {
            Ok(options) => options,
            Err(error) => return error_result(&error),
        };
        let (level, state) = match make_level_and_state(size, &cells, &dest) {
            Ok(pair) => pair,
            Err(error) => return error_result(&error),
        };
        let solver = match Solver::from_state(&level, &state) {
            Ok(solver) => solver,
            Err(error) => return error_result(&solver_error_key(error)),
        };
        if let Some(mut worker) = self.worker.take() {
            worker.cancel();
        }
        let stop = solver.stop_handle();
        let stats = SharedStats::default();
        let mut thread_stats = stats.clone();
        let result_slot = Arc::new(Mutex::new(None));
        let thread_result = Arc::clone(&result_slot);
        let done = Arc::new(AtomicBool::new(false));
        let thread_done = Arc::clone(&done);
        let thread_stop = Arc::clone(&stop);
        let handle = thread::Builder::new()
            .name("clockwork-solve".to_owned())
            .spawn(move || {
                let outcome = if thread_stop.load(Ordering::Relaxed) {
                    Err(SearchError::Interrupted)
                } else {
                    solver.search_with_observer(&search_options, &mut thread_stats)
                };
                if let Ok(mut slot) = thread_result.lock() {
                    *slot = Some(outcome);
                }
                thread_done.store(true, Ordering::Release);
            });
        match handle {
            Ok(handle) => {
                self.worker = Some(SolveWorker {
                    stop,
                    stats,
                    done,
                    result: result_slot,
                    handle: Some(handle),
                    size: level.size,
                });
                let mut result = VarDictionary::new();
                set_value(&mut result, "ok", true);
                result
            }
            Err(error) => error_result(&format!("thread_start_failed: {error}")),
        }
    }

    #[func]
    fn poll_solve(&mut self) -> VarDictionary {
        let Some(worker) = self.worker.as_ref() else {
            let mut result = VarDictionary::new();
            set_value(&mut result, "state", GString::from("idle"));
            return result;
        };
        if !worker.done.load(Ordering::Acquire) {
            let mut result = VarDictionary::new();
            set_value(&mut result, "state", GString::from("running"));
            set_value(&mut result, "expanded", worker.stats.expanded() as i64);
            set_value(&mut result, "generated", worker.stats.generated() as i64);
            return result;
        }
        let mut worker = self.worker.take().expect("worker checked above");
        if let Some(handle) = worker.handle.take() {
            let _ = handle.join();
        }
        let outcome = worker.result.lock().ok().and_then(|mut slot| slot.take());
        let mut result = match outcome {
            Some(Ok(search_result)) => search_result_to_dict(&search_result, worker.size),
            Some(Err(error)) => search_error_result(error),
            None => error_result("no_result"),
        };
        set_value(&mut result, "state", GString::from("done"));
        result
    }

    #[func]
    fn stop_solve(&mut self) {
        if let Some(mut worker) = self.worker.take() {
            worker.cancel();
        }
    }
}

fn text_result(text: &str) -> VarDictionary {
    let mut result = VarDictionary::new();
    set_value(&mut result, "ok", true);
    set_value(&mut result, "text", GString::from(text));
    set_value(&mut result, "error", GString::new());
    result
}

fn dict_string(dict: &VarDictionary, key: &str, default: &str) -> Result<String, String> {
    match dict.get(key) {
        None => Ok(default.to_owned()),
        Some(value) => value
            .try_to::<GString>()
            .map(|text| text.to_string())
            .map_err(|_| format!("invalid_field: {key}")),
    }
}

fn dict_int(dict: &VarDictionary, key: &str, default: i64) -> Result<i64, String> {
    match dict.get(key) {
        None => Ok(default),
        Some(value) => value
            .try_to::<i64>()
            .map_err(|_| format!("invalid_field: {key}")),
    }
}

fn dict_bytes(dict: &VarDictionary, key: &str) -> Result<Vec<u8>, String> {
    let Some(value) = dict.get(key) else {
        return Err(format!("missing_field: {key}"));
    };
    value
        .try_to::<PackedByteArray>()
        .map(|bytes| bytes.to_vec())
        .map_err(|_| format!("invalid_field: {key}"))
}

fn dict_string_array(dict: &VarDictionary, key: &str) -> Result<Vec<String>, String> {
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

fn level_from_dict(dict: &VarDictionary) -> Result<Level, String> {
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

fn make_level(size: i32, cells: &PackedByteArray, dest: &PackedByteArray) -> Result<Level, String> {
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

fn make_level_and_state(
    size: i32,
    cells: &PackedByteArray,
    dest: &PackedByteArray,
) -> Result<(Level, BoardState), String> {
    let level = make_level(size, cells, dest)?;
    let state = BoardState::try_from_level(&level).map_err(|error| error.to_string())?;
    Ok((level, state))
}

fn usized_index(value: i32, bound: usize) -> Option<usize> {
    let index = usize::try_from(value).ok()?;
    (index < bound).then_some(index)
}

fn checked_cell(size: usize, face: i32, row: i32, col: i32) -> Option<(Face, usize, usize)> {
    let face = usized_index(face, 6).and_then(Face::from_index)?;
    let row = usize::try_from(row).ok()?;
    let col = usize::try_from(col).ok()?;
    (row < size && col < size).then_some((face, row, col))
}

fn step_to_vector4(step: Step) -> Vector4i {
    Vector4i::new(
        step.face.index() as i32,
        step.row as i32,
        step.col as i32,
        step.dir.index() as i32,
    )
}

fn steps_array(steps: &[Step]) -> VarArray {
    let mut array = VarArray::new();
    for step in steps {
        array.push(&step_to_vector4(*step).to_variant());
    }
    array
}

fn move_event_to_dict(event: &MoveEvent) -> VarDictionary {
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

fn level_to_dict(level: &Level) -> VarDictionary {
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

fn move_from_vector3(cell: Vector3i) -> Option<Move> {
    if cell.x < 0 || cell.y < 0 || cell.z < 0 {
        return None;
    }
    let face = Face::from_index(cell.x as usize)?;
    Some(Move::new(face, cell.y as usize, cell.z as usize))
}

fn move_to_vector3(mv: Move) -> Vector3i {
    Vector3i::new(mv.face.index() as i32, mv.row as i32, mv.col as i32)
}

fn moves_array(moves: &[Move]) -> VarArray {
    let mut array = VarArray::new();
    for mv in moves {
        array.push(&move_to_vector3(*mv).to_variant());
    }
    array
}

fn waypoint_to_dict(waypoint: &CrateWaypoint, size: usize) -> VarDictionary {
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

fn waypoints_to_array(waypoints: &[CrateWaypoint], size: usize) -> VarArray {
    let mut array = VarArray::new();
    for waypoint in waypoints {
        array.push(&waypoint_to_dict(waypoint, size).to_variant());
    }
    array
}

fn search_result_to_dict(result: &SearchResult, size: usize) -> VarDictionary {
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

fn set_value<T: ToGodot>(dict: &mut VarDictionary, key: &str, value: T) {
    dict.set(key, &value.to_variant());
}

fn error_result(error: &str) -> VarDictionary {
    let mut dict = VarDictionary::new();
    set_value(&mut dict, "ok", false);
    set_value(&mut dict, "error", GString::from(error));
    dict
}

fn search_error_result(error: SearchError) -> VarDictionary {
    error_result(search_error_key(error))
}

fn search_error_key(error: SearchError) -> &'static str {
    match error {
        SearchError::NoSolution => "no_solution",
        SearchError::Interrupted => "interrupted",
        SearchError::LimitExceeded => "limit_exceeded",
    }
}

fn solver_error_key(error: SolverError) -> String {
    match error {
        SolverError::InvalidLevel(message) => format!("invalid_level: {message}"),
        SolverError::StateMismatch => "state_mismatch".to_owned(),
    }
}

fn waypoint_error_key(error: WaypointError) -> String {
    match error {
        WaypointError::InvalidState => "invalid_state".to_owned(),
        WaypointError::NoCrate { .. } => "no_crate".to_owned(),
        WaypointError::LimitExceeded => "limit_exceeded".to_owned(),
    }
}

fn option_int(options: &VarDictionary, key: &str) -> Result<Option<i64>, String> {
    match options.get(key) {
        None => Ok(None),
        Some(value) => match value.try_to::<i64>() {
            Ok(number) => Ok(Some(number)),
            Err(_) => Err(format!("invalid_option: {key}")),
        },
    }
}

fn option_limit_u64(options: &VarDictionary, key: &str) -> Result<Option<u64>, String> {
    option_int(options, key)?
        .map(|value| u64::try_from(value).map_err(|_| format!("invalid_option: {key}")))
        .transpose()
}

fn option_limit_u32(options: &VarDictionary, key: &str) -> Result<Option<u32>, String> {
    option_int(options, key)?
        .map(|value| u32::try_from(value).map_err(|_| format!("invalid_option: {key}")))
        .transpose()
}

fn parse_search_options(options: &VarDictionary) -> Result<SearchOptions, String> {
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

fn parse_waypoint_options(options: &VarDictionary) -> Result<WaypointOptions, String> {
    Ok(WaypointOptions {
        max_states: option_limit_u64(options, "max_states")?,
        max_depth: option_limit_u32(options, "max_depth")?,
    })
}
