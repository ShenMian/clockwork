use clockwork::analysis;
use clockwork::prelude::*;
use godot::classes::IRefCounted;
use godot::prelude::*;

use crate::convert::{
    checked_cell, error_result, level_from_dict, level_to_dict, make_level, make_level_and_state,
    move_event_to_dict, move_from_vector3, move_to_vector3, moves_array, parse_search_options,
    parse_waypoint_options, search_error_result, search_result_to_dict, set_value,
    solver_error_key, step_to_vector4, text_result, usized_index, waypoint_error_key,
    waypoints_to_array,
};
use crate::solve_worker::{SolvePoll, SolveWorker};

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
    fn undo_all(&mut self) -> bool {
        self.session.as_mut().is_some_and(Session::undo_all)
    }

    #[func]
    fn redo(&mut self) -> bool {
        self.session.as_mut().is_some_and(Session::redo)
    }

    #[func]
    fn redo_all(&mut self) -> bool {
        self.session.as_mut().is_some_and(Session::redo_all)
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
            moves_array(&analysis::frozen_crates(&level, &state)),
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
            moves_array(&report.frozen_crates),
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
                "Target count ({dest_count}) != crate count ({crate_count})"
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
            set_value(&mut dict, "id", GString::from(preview.id.as_str()));
            set_value(&mut dict, "title", GString::from(preview.title.as_str()));
            set_value(&mut dict, "pack", GString::from(preview.pack.as_str()));
            set_value(
                &mut dict,
                "difficulty",
                GString::from(preview.difficulty.as_str()),
            );
            set_value(&mut dict, "size", i64::from(preview.size));
            set_value(&mut dict, "par", i64::from(preview.par));
            set_value(&mut dict, "grid", GString::from(preview.grid.as_str()));
            set_value(&mut dict, "byte_offset", preview.byte_offset as i64);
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
        match SolveWorker::spawn(solver, search_options, level.size) {
            Ok(worker) => {
                self.worker = Some(worker);
                let mut result = VarDictionary::new();
                set_value(&mut result, "ok", true);
                result
            }
            Err(error) => error_result(&error),
        }
    }

    #[func]
    fn poll_solve(&mut self) -> VarDictionary {
        let Some(worker) = self.worker.as_mut() else {
            return idle_poll_result();
        };
        match worker.poll() {
            SolvePoll::Running {
                expanded,
                generated,
            } => {
                let mut result = VarDictionary::new();
                set_value(&mut result, "state", GString::from("running"));
                set_value(&mut result, "expanded", expanded as i64);
                set_value(&mut result, "generated", generated as i64);
                result
            }
            SolvePoll::Done { result } => {
                let worker = self.worker.take().expect("worker checked above");
                let mut dict = match result {
                    Some(Ok(search_result)) => search_result_to_dict(&search_result, worker.size()),
                    Some(Err(error)) => search_error_result(error),
                    None => error_result("no_result"),
                };
                set_value(&mut dict, "state", GString::from("done"));
                dict
            }
        }
    }

    #[func]
    fn stop_solve(&mut self) {
        if let Some(mut worker) = self.worker.take() {
            worker.cancel();
        }
    }
}

fn idle_poll_result() -> VarDictionary {
    let mut result = VarDictionary::new();
    set_value(&mut result, "state", GString::from("idle"));
    result
}
