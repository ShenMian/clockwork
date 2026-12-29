//! Deterministic Clockwork board rules and state.

use std::sync::Arc;

use thiserror::Error;

use crate::notation::{Move, Solution};
use crate::topology::{self, Dir, Face, Step, Topology, transition_delta_cw};

/// Empty cell.
pub const CELL_EMPTY: u8 = 0;
/// Crate.
pub const CELL_CRATE: u8 = 1;
/// Wall.
pub const CELL_WALL: u8 = 3;
/// Base value of a pusher cell; add the direction index.
pub const CELL_PUSHER_BASE: u8 = 10;
/// Base value of a pipe cell; add the direction index.
pub const CELL_PIPE_BASE: u8 = 20;

/// Default face mode for a CWL level.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum DefaultFace {
    /// Undeclared cells are walls.
    #[default]
    Wall,
    /// Undeclared cells are empty.
    Empty,
}

impl DefaultFace {
    /// Returns the CWL keyword.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            DefaultFace::Wall => "wall",
            DefaultFace::Empty => "empty",
        }
    }
}

/// A parsed Clockwork level.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Level {
    /// Level identifier.
    pub id: String,
    /// Optional title.
    pub title: String,
    /// Optional pack name.
    pub pack: String,
    /// Optional difficulty label.
    pub difficulty: String,
    /// Board size `N`.
    pub size: usize,
    /// Par move count.
    pub par: u32,
    /// Default face mode.
    pub default_face: DefaultFace,
    /// Original declarative initial extensions.
    pub extended: Vec<String>,
    /// Optional stored solution.
    pub solution: Solution,
    /// Cell values indexed by `(face, row, col)`.
    pub cells: Vec<u8>,
    /// Destination flags indexed like [`Level::cells`].
    pub dest: Vec<u8>,
}

impl Level {
    /// Returns the total number of cells across all six faces.
    #[must_use]
    pub fn cell_count(&self) -> usize {
        topology::FACE_COUNT * self.size * self.size
    }
}

/// Returns whether `value` encodes a pusher base.
#[must_use]
pub const fn is_pusher_value(value: u8) -> bool {
    value >= CELL_PUSHER_BASE && value <= CELL_PUSHER_BASE + 3
}

/// Returns whether `value` encodes a pipe segment.
#[must_use]
pub const fn is_pipe_value(value: u8) -> bool {
    value >= CELL_PIPE_BASE && value <= CELL_PIPE_BASE + 3
}

/// Returns whether `value` encodes a crate.
#[must_use]
pub const fn is_crate_value(value: u8) -> bool {
    value == CELL_CRATE
}

/// Returns the direction encoded by a pusher value.
#[must_use]
pub const fn pusher_dir(value: u8) -> Dir {
    match value - CELL_PUSHER_BASE {
        0 => Dir::U,
        1 => Dir::R,
        2 => Dir::D,
        _ => Dir::L,
    }
}

/// Returns the direction encoded by a pipe value.
#[must_use]
pub const fn pipe_dir(value: u8) -> Dir {
    match value - CELL_PIPE_BASE {
        0 => Dir::U,
        1 => Dir::R,
        2 => Dir::D,
        _ => Dir::L,
    }
}

/// Returns the cell value for a pusher facing `dir`.
#[must_use]
pub const fn pusher_value(dir: Dir) -> u8 {
    CELL_PUSHER_BASE + dir as u8
}

/// Returns the cell value for a pipe facing `dir`.
#[must_use]
pub const fn pipe_value(dir: Dir) -> u8 {
    CELL_PIPE_BASE + dir as u8
}

/// Kind of a move action.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MoveKind {
    /// Extend a retracted pusher.
    Expand,
    /// Retract an expanded pusher.
    Contract,
}

impl MoveKind {
    /// Returns `"expand"` or `"contract"`.
    #[must_use]
    pub const fn as_str(self) -> &'static str {
        match self {
            MoveKind::Expand => "expand",
            MoveKind::Contract => "contract",
        }
    }
}

/// Reason a move could not be applied.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FailReason {
    /// The clicked cell does not belong to a pusher.
    NoPusher,
    /// The pusher was not expanded.
    NothingToContract,
    /// The extension is blocked by a wall.
    Wall,
    /// The extension would enter its own base.
    OwnBase,
    /// The extension or pushed object is blocked by another object.
    Occupied,
    /// The extension encountered a second object after already pushing one.
    SecondObject,
}

/// Information about the object pushed by an expansion.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PushedInfo {
    /// Original cell of the pushed object.
    pub from: Move,
    /// Final cell of the pushed object.
    pub to: Move,
    /// Cell value before the push.
    pub old_value: u8,
    /// Cell value after the push.
    pub new_value: u8,
    /// Pipe path traversed by the pushed object, ending at [`PushedInfo::to`].
    pub path: Vec<Step>,
}

/// Result of a move attempt.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MoveEvent {
    /// Whether the move changed the board.
    pub ok: bool,
    /// Move kind, when known.
    pub kind: Option<MoveKind>,
    /// Pusher head coordinate.
    pub head: Move,
    /// Pusher facing direction before the move, when known.
    pub head_dir: Option<Dir>,
    /// Number of pipes laid or cleared.
    pub length: usize,
    /// Pipe path laid (expand) or cleared (contract).
    pub pipes: Vec<Step>,
    /// Pushed object information, if any.
    pub pushed: Option<PushedInfo>,
    /// Whether the board is solved after the move.
    pub solved: bool,
    /// Reason the move failed.
    pub fail_reason: Option<FailReason>,
}

impl MoveEvent {
    fn empty(head: Move) -> Self {
        Self {
            ok: false,
            kind: None,
            head,
            head_dir: None,
            length: 0,
            pipes: Vec::new(),
            pushed: None,
            solved: false,
            fail_reason: None,
        }
    }
}

struct RawFailure {
    kind: Option<MoveKind>,
    head_dir: Option<Dir>,
    reason: FailReason,
}

/// Errors constructing a [`BoardState`].
#[derive(Clone, Debug, Error, PartialEq, Eq)]
pub enum StateError {
    /// Board size must be greater than zero.
    #[error("invalid board size: {0}")]
    InvalidSize(usize),
    /// Grid size overflowed.
    #[error("board size is too large: {0}")]
    SizeOverflow(usize),
    /// Buffer length does not match `6 * size * size`.
    #[error("cell buffer length mismatch: expected {expected}, got {actual}")]
    LengthMismatch {
        /// Expected length.
        expected: usize,
        /// Actual length.
        actual: usize,
    },
}

/// Errors applying a solution sequence.
#[derive(Clone, Debug, Error, PartialEq, Eq)]
pub enum ReplayError {
    /// A move in the sequence failed.
    #[error("invalid move at index {index} ({reason:?})")]
    InvalidMove {
        /// Zero-based move index.
        index: usize,
        /// The offending move.
        mv: Move,
        /// Why it failed.
        reason: FailReason,
    },
    /// The sequence ended without solving the level.
    #[error("solution ended after {moves} moves without solving the level")]
    NotSolved {
        /// Number of moves applied.
        moves: usize,
    },
}

/// Summary of a successful replay.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ReplayReport {
    /// Number of moves applied.
    pub moves_applied: usize,
}

/// Mutable board state with deterministic Clockwork rules.
#[derive(Clone, Debug)]
pub struct BoardState {
    topology: Arc<Topology>,
    cells: Vec<u8>,
    dest: Vec<u8>,
}

impl BoardState {
    /// Creates a board state from a level.
    ///
    /// # Panics
    ///
    /// Panics if the level buffers are inconsistent with its size.
    #[must_use]
    pub fn from_level(level: &Level) -> Self {
        Self::try_from_level(level).expect("invalid level buffers")
    }

    /// Creates a board state from a level, validating buffer lengths.
    ///
    /// # Errors
    ///
    /// Returns [`StateError`] if the size or buffers are invalid.
    pub fn try_from_level(level: &Level) -> Result<Self, StateError> {
        Self::from_parts(level.size, level.cells.clone(), level.dest.clone())
    }

    /// Creates a board state from raw buffers.
    ///
    /// # Errors
    ///
    /// Returns [`StateError`] if the size or buffers are invalid.
    pub fn from_parts(size: usize, cells: Vec<u8>, dest: Vec<u8>) -> Result<Self, StateError> {
        if size == 0 {
            return Err(StateError::InvalidSize(size));
        }
        let expected = size
            .checked_mul(size)
            .and_then(|n| n.checked_mul(topology::FACE_COUNT))
            .ok_or(StateError::SizeOverflow(size))?;
        if cells.len() != expected {
            return Err(StateError::LengthMismatch {
                expected,
                actual: cells.len(),
            });
        }
        if dest.len() != expected {
            return Err(StateError::LengthMismatch {
                expected,
                actual: dest.len(),
            });
        }
        Ok(Self {
            topology: Arc::new(Topology::new(size)),
            cells,
            dest,
        })
    }

    /// Returns the board size.
    #[must_use]
    pub fn size(&self) -> usize {
        self.topology.size()
    }

    /// Returns the current cell buffer.
    #[must_use]
    pub fn cells(&self) -> &[u8] {
        &self.cells
    }

    /// Returns the destination buffer.
    #[must_use]
    pub fn dest(&self) -> &[u8] {
        &self.dest
    }

    pub(crate) fn restore_cells(&mut self, cells: Vec<u8>) -> bool {
        if cells.len() != self.cells.len() {
            return false;
        }
        self.cells = cells;
        true
    }

    /// Returns the shared topology lookup tables.
    #[must_use]
    pub fn topology(&self) -> &Topology {
        &self.topology
    }

    /// Returns the cell value at `(face, row, col)`.
    ///
    /// # Panics
    ///
    /// Panics if the coordinate is out of bounds.
    #[must_use]
    pub fn get_cell(&self, face: Face, row: usize, col: usize) -> u8 {
        self.cells[self.topology.cell_index(face, row, col)]
    }

    /// Returns whether `(face, row, col)` is a destination cell.
    ///
    /// # Panics
    ///
    /// Panics if the coordinate is out of bounds.
    #[must_use]
    pub fn is_dest(&self, face: Face, row: usize, col: usize) -> bool {
        self.dest[self.topology.cell_index(face, row, col)] != 0
    }

    /// Returns whether the pusher at `(face, row, col)` is expanded.
    ///
    /// # Panics
    ///
    /// Panics if the coordinate is out of bounds.
    #[must_use]
    pub fn is_expanded(&self, face: Face, row: usize, col: usize) -> bool {
        let cell = self.topology.cell_index(face, row, col);
        is_expanded_cells(&self.cells, &self.topology, cell)
    }

    /// Returns whether the object at `(face, row, col)` can be pushed.
    ///
    /// # Panics
    ///
    /// Panics if the coordinate is out of bounds.
    #[must_use]
    pub fn is_pushable(&self, face: Face, row: usize, col: usize) -> bool {
        let cell = self.topology.cell_index(face, row, col);
        is_pushable_cells(&self.cells, &self.topology, cell)
    }

    /// Resolves a clicked cell to the pusher head that owns it.
    ///
    /// # Panics
    ///
    /// Panics if the coordinate is out of bounds.
    #[must_use]
    pub fn find_owner_pusher(&self, face: Face, row: usize, col: usize) -> Option<Move> {
        let cell = self.topology.cell_index(face, row, col);
        self.find_owner_pusher_index(cell)
            .map(|owner| move_from_cell(&self.topology, owner))
    }

    /// Resolves a clicked cell index to the owning pusher cell index.
    ///
    /// # Panics
    ///
    /// Panics if `cell >= cell_count`.
    #[must_use]
    pub fn find_owner_pusher_index(&self, cell: usize) -> Option<usize> {
        assert!(
            cell < self.topology.cell_count(),
            "cell index out of bounds"
        );
        let value = self.cells[cell];
        if is_pusher_value(value) {
            return Some(cell);
        }
        if !is_pipe_value(value) {
            return None;
        }
        let max_steps = self.topology.size() * 4;
        let mut current = cell;
        let mut current_dir = pipe_dir(value);
        for _ in 0..max_steps {
            let (prev, arrived_back_dir) = self.topology.step_index(current, current_dir.opp());
            let forward_dir_at_prev = arrived_back_dir.opp();
            let prev_value = self.cells[prev];
            if prev_value == pusher_value(forward_dir_at_prev) {
                return Some(prev);
            }
            if prev_value == pipe_value(forward_dir_at_prev) {
                current = prev;
                current_dir = forward_dir_at_prev;
            } else {
                break;
            }
        }
        None
    }

    /// Simulates clicking `(face, row, col)` without mutating the state.
    ///
    /// # Panics
    ///
    /// Panics if the coordinate is out of bounds.
    #[must_use]
    pub fn preview_move(&self, face: Face, row: usize, col: usize) -> MoveEvent {
        let cell = self.topology.cell_index(face, row, col);
        self.preview_move_index(cell)
    }

    /// Simulates clicking a cell index without mutating the state.
    ///
    /// # Panics
    ///
    /// Panics if `cell >= cell_count`.
    #[must_use]
    pub fn preview_move_index(&self, cell: usize) -> MoveEvent {
        assert!(
            cell < self.topology.cell_count(),
            "cell index out of bounds"
        );
        let head = move_from_cell(&self.topology, cell);
        let mut event = MoveEvent::empty(head);
        let mut cells = self.cells.clone();
        match apply_move_cells(&mut cells, &self.topology, cell, Some(&mut event)) {
            Ok(_) => {
                event.ok = true;
                event.solved = is_solved_cells(&cells, &self.dest);
            }
            Err(failure) => {
                event.kind = failure.kind;
                event.head_dir = failure.head_dir;
                event.fail_reason = Some(failure.reason);
            }
        }
        event
    }

    /// Applies a click on a pusher head at `(face, row, col)`.
    ///
    /// # Panics
    ///
    /// Panics if the coordinate is out of bounds.
    pub fn apply_move(&mut self, face: Face, row: usize, col: usize) -> MoveEvent {
        let cell = self.topology.cell_index(face, row, col);
        self.apply_move_index(cell)
    }

    /// Applies a click on a pusher head by cell index.
    ///
    /// # Panics
    ///
    /// Panics if `cell >= cell_count`.
    pub fn apply_move_index(&mut self, cell: usize) -> MoveEvent {
        assert!(
            cell < self.topology.cell_count(),
            "cell index out of bounds"
        );
        let head = move_from_cell(&self.topology, cell);
        let mut event = MoveEvent::empty(head);
        match apply_move_cells(&mut self.cells, &self.topology, cell, Some(&mut event)) {
            Ok(_) => {
                event.ok = true;
                event.solved = is_solved_cells(&self.cells, &self.dest);
            }
            Err(failure) => {
                event.kind = failure.kind;
                event.head_dir = failure.head_dir;
                event.fail_reason = Some(failure.reason);
            }
        }
        event
    }

    /// Resolves a clicked cell to its owning pusher and applies the move.
    ///
    /// # Panics
    ///
    /// Panics if the coordinate is out of bounds.
    pub fn click(&mut self, face: Face, row: usize, col: usize) -> MoveEvent {
        let cell = self.topology.cell_index(face, row, col);
        if let Some(owner) = self.find_owner_pusher_index(cell) {
            return self.apply_move_index(owner);
        }
        let mut event = MoveEvent::empty(Move::new(face, row, col));
        event.fail_reason = Some(FailReason::NoPusher);
        event
    }

    /// Returns `true` if every destination cell contains a crate.
    #[must_use]
    pub fn is_solved(&self) -> bool {
        is_solved_cells(&self.cells, &self.dest)
    }

    /// Returns the number of destinations currently covered by crates.
    #[must_use]
    pub fn crate_on_target_count(&self) -> usize {
        self.dest
            .iter()
            .zip(self.cells.iter())
            .filter(|&(&dest, &cell)| dest != 0 && cell == CELL_CRATE)
            .count()
    }

    /// Returns the total number of destinations.
    #[must_use]
    pub fn target_count(&self) -> usize {
        self.dest.iter().filter(|&&dest| dest != 0).count()
    }

    /// Returns the number of destinations without a crate.
    #[must_use]
    pub fn remaining_targets(&self) -> usize {
        self.dest
            .iter()
            .zip(self.cells.iter())
            .filter(|&(&dest, &cell)| dest != 0 && cell != CELL_CRATE)
            .count()
    }

    /// Applies all moves in `solution` to this state.
    ///
    /// # Errors
    ///
    /// Returns [`ReplayError::InvalidMove`] if any move fails.
    pub fn apply_solution(&mut self, solution: &Solution) -> Result<usize, ReplayError> {
        for (index, mv) in solution.moves.iter().enumerate() {
            let event = self.apply_move(mv.face, mv.row, mv.col);
            if !event.ok {
                return Err(ReplayError::InvalidMove {
                    index,
                    mv: *mv,
                    reason: event.fail_reason.unwrap_or(FailReason::NoPusher),
                });
            }
        }
        Ok(solution.moves.len())
    }
}

/// Verifies that `solution` replays from the initial level state and solves it.
///
/// # Errors
///
/// Returns [`ReplayError`] if a move is invalid or the final state is unsolved.
///
/// # Panics
///
/// Panics if the level buffers are inconsistent with its size.
pub fn verify_solution(level: &Level, solution: &Solution) -> Result<ReplayReport, ReplayError> {
    let mut state = BoardState::from_level(level);
    let moves_applied = state.apply_solution(solution)?;
    if !state.is_solved() {
        return Err(ReplayError::NotSolved {
            moves: moves_applied,
        });
    }
    Ok(ReplayReport { moves_applied })
}

/// Computes stars using the original 32-bit float threshold formula.
///
/// `ratio = par / actual`; `>= 0.9` gives 3 stars, `>= 0.5` gives 2, otherwise
/// 1. Returns 0 for non-positive inputs.
#[must_use]
pub fn compute_stars(par_moves: u32, actual_moves: u32) -> u8 {
    if actual_moves == 0 || par_moves == 0 {
        return 0;
    }
    let ratio = par_moves as f32 / actual_moves as f32;
    if ratio >= 0.9 {
        3
    } else if ratio >= 0.5 {
        2
    } else {
        1
    }
}

/// Returns the translation key for a star count.
#[must_use]
pub const fn star_message_key(stars: u8) -> &'static str {
    match stars {
        3 => "UI_VICTORY_PERFECT",
        2 => "UI_VICTORY_WELL_DONE",
        1 => "UI_VICTORY_GOOD",
        _ => "UI_VICTORY_EXCELLENT",
    }
}

pub(crate) enum FastApply {
    Invalid,
    Applied,
    CratePushed { from: usize, to: usize },
}

pub(crate) fn apply_move_fast(cells: &mut [u8], topology: &Topology, origin: usize) -> FastApply {
    match apply_move_cells(cells, topology, origin, None) {
        Ok(applied) => match applied.pushed_crate {
            Some((from, to)) => FastApply::CratePushed { from, to },
            None => FastApply::Applied,
        },
        Err(_) => FastApply::Invalid,
    }
}

pub(crate) struct MoveApplied {
    pub(crate) pushed_crate: Option<(usize, usize)>,
}

fn move_from_cell(topology: &Topology, cell: usize) -> Move {
    let (face, row, col) = topology.coord(cell);
    Move::new(face, row, col)
}

fn step_from_cell(topology: &Topology, cell: usize, dir: Dir) -> Step {
    let (face, row, col) = topology.coord(cell);
    Step {
        face,
        row,
        col,
        dir,
    }
}

fn is_expanded_cells(cells: &[u8], topology: &Topology, cell: usize) -> bool {
    let value = cells[cell];
    if !is_pusher_value(value) {
        return false;
    }
    let dir = pusher_dir(value);
    let (next_cell, next_dir) = topology.step_index(cell, dir);
    cells[next_cell] == pipe_value(next_dir)
}

fn is_pushable_cells(cells: &[u8], topology: &Topology, cell: usize) -> bool {
    let value = cells[cell];
    if value == CELL_CRATE {
        return true;
    }
    if is_pusher_value(value) {
        return !is_expanded_cells(cells, topology, cell);
    }
    false
}

fn is_solved_cells(cells: &[u8], dest: &[u8]) -> bool {
    dest.iter()
        .zip(cells.iter())
        .all(|(&d, &c)| d == 0 || c == CELL_CRATE)
}

fn apply_move_cells(
    cells: &mut [u8],
    topology: &Topology,
    origin: usize,
    event: Option<&mut MoveEvent>,
) -> Result<MoveApplied, RawFailure> {
    let value = cells[origin];
    if !is_pusher_value(value) {
        return Err(RawFailure {
            kind: None,
            head_dir: None,
            reason: FailReason::NoPusher,
        });
    }
    let head_dir = pusher_dir(value);
    let expanded = is_expanded_cells(cells, topology, origin);
    if expanded {
        apply_contract(cells, topology, origin, head_dir, event)
    } else {
        apply_expand(cells, topology, origin, head_dir, event)
    }
}

fn apply_contract(
    cells: &mut [u8],
    topology: &Topology,
    origin: usize,
    head_dir: Dir,
    event: Option<&mut MoveEvent>,
) -> Result<MoveApplied, RawFailure> {
    let max_steps = topology.size() * 4;
    let mut current = origin;
    let mut current_dir = head_dir;
    let mut cleared = 0usize;
    let mut pipes = Vec::new();
    for _ in 0..max_steps {
        let (next_cell, next_dir) = topology.step_index(current, current_dir);
        if next_cell == origin {
            break;
        }
        if cells[next_cell] != pipe_value(next_dir) {
            break;
        }
        cells[next_cell] = CELL_EMPTY;
        cleared += 1;
        if event.is_some() {
            pipes.push(step_from_cell(topology, next_cell, next_dir));
        }
        current = next_cell;
        current_dir = next_dir;
    }
    if cleared == 0 {
        return Err(RawFailure {
            kind: Some(MoveKind::Contract),
            head_dir: Some(head_dir),
            reason: FailReason::NothingToContract,
        });
    }
    if let Some(event) = event {
        event.kind = Some(MoveKind::Contract);
        event.head_dir = Some(head_dir);
        event.length = cleared;
        event.pipes = pipes;
    }
    Ok(MoveApplied { pushed_crate: None })
}

fn apply_expand(
    cells: &mut [u8],
    topology: &Topology,
    origin: usize,
    head_dir: Dir,
    mut event: Option<&mut MoveEvent>,
) -> Result<MoveApplied, RawFailure> {
    let max_steps = topology.size() * 4;
    let mut current = origin;
    let mut current_dir = head_dir;
    let mut extend_len = 0usize;
    let mut seen_obj = false;
    let mut obj_cell = 0usize;
    let mut obj_val = 0u8;
    let mut obj_dir_at_src = head_dir;
    let mut obj_path_start = 0usize;
    let mut last_cell = origin;
    let mut last_dir = head_dir;
    let mut fail_reason = FailReason::OwnBase;

    for _ in 0..max_steps {
        let (next_cell, next_dir) = topology.step_index(current, current_dir);
        if next_cell == origin {
            fail_reason = FailReason::OwnBase;
            break;
        }
        let next_val = cells[next_cell];
        if !seen_obj {
            if next_val == CELL_EMPTY {
                cells[next_cell] = pipe_value(next_dir);
                if let Some(ev) = event.as_deref_mut() {
                    ev.pipes.push(step_from_cell(topology, next_cell, next_dir));
                }
                extend_len += 1;
                last_cell = next_cell;
                last_dir = next_dir;
            } else if is_pushable_cells(cells, topology, next_cell) {
                let (ahead_cell, _) = topology.step_index(next_cell, next_dir);
                if ahead_cell == origin {
                    fail_reason = FailReason::OwnBase;
                    break;
                }
                if cells[ahead_cell] != CELL_EMPTY {
                    fail_reason = if cells[ahead_cell] == CELL_WALL {
                        FailReason::Wall
                    } else {
                        FailReason::Occupied
                    };
                    break;
                }
                seen_obj = true;
                obj_cell = next_cell;
                obj_val = next_val;
                obj_dir_at_src = next_dir;
                obj_path_start = extend_len;
                cells[next_cell] = pipe_value(next_dir);
                if let Some(ev) = event.as_deref_mut() {
                    ev.pipes.push(step_from_cell(topology, next_cell, next_dir));
                }
                extend_len += 1;
                last_cell = next_cell;
                last_dir = next_dir;
            } else {
                fail_reason = if next_val == CELL_WALL {
                    FailReason::Wall
                } else {
                    FailReason::Occupied
                };
                break;
            }
        } else {
            if next_val != CELL_EMPTY {
                fail_reason = FailReason::SecondObject;
                break;
            }
            let (ahead_cell, _) = topology.step_index(next_cell, next_dir);
            if ahead_cell == origin {
                fail_reason = FailReason::OwnBase;
                break;
            }
            if cells[ahead_cell] != CELL_EMPTY {
                fail_reason = if cells[ahead_cell] == CELL_WALL {
                    FailReason::Wall
                } else {
                    FailReason::Occupied
                };
                break;
            }
            cells[next_cell] = pipe_value(next_dir);
            if let Some(ev) = event.as_deref_mut() {
                ev.pipes.push(step_from_cell(topology, next_cell, next_dir));
            }
            extend_len += 1;
            last_cell = next_cell;
            last_dir = next_dir;
        }
        current = next_cell;
        current_dir = next_dir;
    }

    if extend_len == 0 {
        return Err(RawFailure {
            kind: Some(MoveKind::Expand),
            head_dir: Some(head_dir),
            reason: fail_reason,
        });
    }

    let mut pushed_info = None;
    let mut pushed_crate = None;
    if seen_obj {
        let (tail_cell, tail_dir) = topology.step_index(last_cell, last_dir);
        let mut final_val = obj_val;
        if is_pusher_value(obj_val) {
            let delta = transition_delta_cw(obj_dir_at_src, tail_dir);
            let new_dir = pusher_dir(obj_val).rotate_cw(delta);
            final_val = pusher_value(new_dir);
        }
        if obj_val == CELL_CRATE {
            pushed_crate = Some((obj_cell, tail_cell));
        }
        cells[tail_cell] = final_val;
        if event.is_some() {
            let tail_step = step_from_cell(topology, tail_cell, tail_dir);
            pushed_info = Some((obj_cell, tail_cell, final_val, obj_path_start, tail_step));
        }
    }

    if let Some(ev) = event {
        ev.kind = Some(MoveKind::Expand);
        ev.head_dir = Some(head_dir);
        ev.length = extend_len;
        if let Some((from_cell, to_cell, final_val, path_start, tail_step)) = pushed_info {
            let mut path: Vec<Step> = ev.pipes[path_start..].to_vec();
            path.push(tail_step);
            ev.pushed = Some(PushedInfo {
                from: move_from_cell(topology, from_cell),
                to: move_from_cell(topology, to_cell),
                old_value: obj_val,
                new_value: final_val,
                path,
            });
        }
    }
    Ok(MoveApplied { pushed_crate })
}
