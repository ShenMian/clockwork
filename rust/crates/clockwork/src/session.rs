//! Stateful board session with move history, undo, redo, and replay.

use crate::board::{BoardState, Level, MoveEvent, StateError};
use crate::notation::{Move, Solution};
use crate::topology::Face;

/// A mutable game session wrapping a [`BoardState`] with history.
#[derive(Clone, Debug)]
pub struct Session {
    level: Level,
    state: BoardState,
    snapshots: Vec<Vec<u8>>,
    history: Vec<Move>,
    cursor: usize,
}

impl Session {
    /// Creates a session from a level.
    ///
    /// # Errors
    ///
    /// Returns [`StateError`] if the level buffers are inconsistent with its size.
    pub fn new(level: Level) -> Result<Self, StateError> {
        let state = BoardState::try_from_level(&level)?;
        let snapshots = vec![state.cells().to_vec()];
        Ok(Self {
            level,
            state,
            snapshots,
            history: Vec::new(),
            cursor: 0,
        })
    }

    /// Returns the immutable level definition this session was created from.
    #[must_use]
    pub const fn level(&self) -> &Level {
        &self.level
    }

    /// Returns the current board state.
    #[must_use]
    pub const fn state(&self) -> &BoardState {
        &self.state
    }

    /// Returns the board size.
    #[must_use]
    pub fn size(&self) -> usize {
        self.state.size()
    }

    /// Returns the current cell buffer.
    #[must_use]
    pub fn cells(&self) -> &[u8] {
        self.state.cells()
    }

    /// Returns the target buffer.
    #[must_use]
    pub fn dest(&self) -> &[u8] {
        self.state.dest()
    }

    /// Returns the number of recorded moves up to the current cursor.
    #[must_use]
    pub const fn moves_count(&self) -> usize {
        self.cursor
    }

    /// Returns whether the board is solved.
    #[must_use]
    pub fn is_solved(&self) -> bool {
        self.state.is_solved()
    }

    /// Resets the board to the initial level state and clears history.
    pub fn reset(&mut self) {
        if !self.state.restore_cells(self.level.cells.clone()) {
            return;
        }
        self.history.clear();
        self.snapshots.clear();
        self.snapshots.push(self.state.cells().to_vec());
        self.cursor = 0;
    }

    /// Applies a move and records it in history.
    ///
    /// # Panics
    ///
    /// Panics if the coordinate is out of bounds.
    pub fn apply_move(&mut self, face: Face, row: usize, col: usize) -> MoveEvent {
        self.apply_move_with_record(face, row, col, true)
    }

    /// Applies a move, optionally recording it in history.
    ///
    /// # Panics
    ///
    /// Panics if the coordinate is out of bounds.
    pub fn apply_move_with_record(
        &mut self,
        face: Face,
        row: usize,
        col: usize,
        record_history: bool,
    ) -> MoveEvent {
        let event = self.state.apply_move(face, row, col);
        if !event.ok {
            return event;
        }
        if record_history {
            if self.cursor < self.history.len() {
                self.history.truncate(self.cursor);
                self.snapshots.truncate(self.cursor + 1);
            }
            self.history.push(Move::new(face, row, col));
            self.snapshots.push(self.state.cells().to_vec());
            self.cursor += 1;
        }
        event
    }

    /// Returns whether an undo can currently be performed.
    #[must_use]
    pub const fn can_undo(&self) -> bool {
        self.cursor > 0
    }

    /// Undoes the last recorded move, if possible.
    pub fn undo(&mut self) -> bool {
        if !self.can_undo() {
            return false;
        }
        let next_cursor = self.cursor - 1;
        let Some(snapshot) = self.snapshots.get(next_cursor).cloned() else {
            return false;
        };
        if !self.state.restore_cells(snapshot) {
            return false;
        }
        self.cursor = next_cursor;
        true
    }

    /// Undoes all recorded moves, rewinding to the initial state while preserving redo history.
    pub fn undo_all(&mut self) -> bool {
        if !self.can_undo() {
            return false;
        }
        let Some(snapshot) = self.snapshots.first().cloned() else {
            return false;
        };
        if !self.state.restore_cells(snapshot) {
            return false;
        }
        self.cursor = 0;
        true
    }

    /// Returns whether a redo can currently be performed.
    #[must_use]
    pub const fn can_redo(&self) -> bool {
        self.cursor < self.history.len()
    }

    /// Redoes the next recorded move, if available.
    pub fn redo(&mut self) -> bool {
        if !self.can_redo() {
            return false;
        }
        let next_cursor = self.cursor + 1;
        let Some(snapshot) = self.snapshots.get(next_cursor).cloned() else {
            return false;
        };
        if !self.state.restore_cells(snapshot) {
            return false;
        }
        self.cursor = next_cursor;
        true
    }

    /// Redoes all undone moves, advancing to the latest recorded state.
    pub fn redo_all(&mut self) -> bool {
        if !self.can_redo() {
            return false;
        }
        let next_cursor = self.history.len();
        let Some(snapshot) = self.snapshots.get(next_cursor).cloned() else {
            return false;
        };
        if !self.state.restore_cells(snapshot) {
            return false;
        }
        self.cursor = next_cursor;
        true
    }

    /// Returns the recorded move history up to the cursor in algebraic notation.
    #[must_use]
    pub fn moves_notation(&self) -> String {
        Solution::from_moves(self.history[..self.cursor].to_vec()).to_notation(self.size())
    }

    /// Resets the session and replays algebraic moves from the initial state.
    ///
    /// Invalid tokens are skipped like the CWL solution parser; a valid token
    /// whose move fails stops the replay and returns `false`.
    pub fn replay_moves(&mut self, notation: &str) -> bool {
        self.reset();
        let solution = Solution::parse_lossy(notation, self.size());
        for mv in solution.moves {
            let event = self.apply_move_with_record(mv.face, mv.row, mv.col, true);
            if !event.ok {
                return false;
            }
        }
        true
    }
}
