//! Algebraic move notation for CWL solutions.
//!
//! A move is encoded as `<Face><row><col>` for boards up to size 9 and
//! `<Face><row>,<col>` for boards of size 10 or greater, with 1-based row and
//! column numbers.

use thiserror::Error;

use crate::topology::Face;

/// A single move: clicking the pusher head at `(face, row, col)`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Move {
    /// Face of the clicked cell.
    pub face: Face,
    /// Zero-based row.
    pub row: usize,
    /// Zero-based column.
    pub col: usize,
}

impl Move {
    /// Creates a new move from zero-based coordinates.
    #[must_use]
    pub const fn new(face: Face, row: usize, col: usize) -> Self {
        Self { face, row, col }
    }

    /// Formats this move using the algebraic notation for `size`.
    #[must_use]
    pub fn format(&self, size: usize) -> String {
        let face = self.face.name();
        if size <= 9 {
            format!("{face}{}{}", self.row + 1, self.col + 1)
        } else {
            format!("{face}{},{}", self.row + 1, self.col + 1)
        }
    }

    /// Parses one algebraic move token for a board of `size`.
    ///
    /// # Errors
    ///
    /// Returns [`NotationError::InvalidMove`] if the token is malformed or out
    /// of bounds.
    pub fn parse(token: &str, size: usize) -> Result<Self, NotationError> {
        let s = token.trim();
        if s.len() < 3 {
            return Err(NotationError::InvalidMove(token.to_owned()));
        }
        let mut chars = s.chars();
        let face_ch = chars
            .next()
            .ok_or_else(|| NotationError::InvalidMove(token.to_owned()))?;
        let face = Face::from_name(&face_ch.to_string())
            .ok_or_else(|| NotationError::InvalidMove(token.to_owned()))?;
        let rest = &s[face_ch.len_utf8()..];
        let (row1, col1) = if let Some((row_str, col_str)) = rest.split_once(',') {
            let row: usize = row_str
                .trim()
                .parse()
                .map_err(|_| NotationError::InvalidMove(token.to_owned()))?;
            let col: usize = col_str
                .trim()
                .parse()
                .map_err(|_| NotationError::InvalidMove(token.to_owned()))?;
            (row, col)
        } else if rest.len() == 2 && rest.bytes().all(|b| b.is_ascii_digit()) {
            let bytes = rest.as_bytes();
            (usize::from(bytes[0] - b'0'), usize::from(bytes[1] - b'0'))
        } else {
            return Err(NotationError::InvalidMove(token.to_owned()));
        };
        if row1 == 0 || col1 == 0 || row1 > size || col1 > size {
            return Err(NotationError::InvalidMove(token.to_owned()));
        }
        Ok(Self {
            face,
            row: row1 - 1,
            col: col1 - 1,
        })
    }
}

/// A sequence of moves in algebraic notation.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Solution {
    /// Moves in application order.
    pub moves: Vec<Move>,
}

impl Solution {
    /// Creates an empty solution.
    #[must_use]
    pub const fn new() -> Self {
        Self { moves: Vec::new() }
    }

    /// Creates a solution from a move list.
    #[must_use]
    pub const fn from_moves(moves: Vec<Move>) -> Self {
        Self { moves }
    }

    /// Returns `true` if the solution contains no moves.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.moves.is_empty()
    }

    /// Returns the number of moves.
    #[must_use]
    pub fn len(&self) -> usize {
        self.moves.len()
    }

    /// Parses a whitespace-separated sequence of moves strictly.
    ///
    /// # Errors
    ///
    /// Returns [`NotationError::InvalidMove`] if any token is malformed.
    pub fn parse(notation: &str, size: usize) -> Result<Self, NotationError> {
        let mut moves = Vec::new();
        for token in notation.split_whitespace() {
            moves.push(Move::parse(token, size)?);
        }
        Ok(Self { moves })
    }

    /// Parses a sequence of moves, skipping invalid tokens like the GDScript
    /// parser does for the CWL `solution` field.
    #[must_use]
    pub fn parse_lossy(notation: &str, size: usize) -> Self {
        let moves = notation
            .split_whitespace()
            .filter_map(|token| Move::parse(token, size).ok())
            .collect();
        Self { moves }
    }

    /// Formats the whole solution as space-separated algebraic moves.
    #[must_use]
    pub fn to_notation(&self, size: usize) -> String {
        self.moves
            .iter()
            .map(|mv| mv.format(size))
            .collect::<Vec<_>>()
            .join(" ")
    }
}

/// Errors from parsing algebraic move notation.
#[derive(Clone, Debug, Error, PartialEq, Eq)]
pub enum NotationError {
    /// The token is malformed or out of bounds.
    #[error("invalid move notation: {0}")]
    InvalidMove(String),
}
