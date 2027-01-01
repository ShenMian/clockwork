//! Search node view and packed state keys.

use std::hash::{Hash, Hasher};
use std::rc::Rc;

use crate::board::{CELL_CRATE, CELL_EMPTY, CELL_PIPE_BASE, CELL_PUSHER_BASE, CELL_WALL};

/// Number of 64-bit words used by the packed fast-path key (size <= 4).
pub(crate) const PACKED_WORDS: usize = 6;
pub(crate) const PACKED_MAX_CELLS: usize = PACKED_WORDS * 16;

/// A read-only view of a search node passed to observers.
#[derive(Debug)]
pub struct Node<'a> {
    cells: &'a [u8],
    moves: u32,
    heuristic: u32,
}

impl<'a> Node<'a> {
    pub(crate) const fn new(cells: &'a [u8], moves: u32, heuristic: u32) -> Self {
        Self {
            cells,
            moves,
            heuristic,
        }
    }

    /// Returns the board cell buffer of this node.
    #[must_use]
    pub fn cells(&self) -> &[u8] {
        self.cells
    }

    /// Returns the number of moves from the start state.
    #[must_use]
    pub const fn moves(&self) -> u32 {
        self.moves
    }

    /// Returns the estimated remaining cost.
    #[must_use]
    pub const fn heuristic(&self) -> u32 {
        self.heuristic
    }

    /// Returns `true` if the node is solved.
    #[must_use]
    pub const fn is_solved(&self) -> bool {
        self.heuristic == 0
    }
}

const CELL_PUSHER_END: u8 = CELL_PUSHER_BASE + 3;
const CELL_PIPE_END: u8 = CELL_PIPE_BASE + 3;
const CODE_PUSHER_BASE: u8 = 3;
const CODE_PUSHER_END: u8 = CODE_PUSHER_BASE + 3;
const CODE_PIPE_BASE: u8 = 7;
const CODE_PIPE_END: u8 = CODE_PIPE_BASE + 3;
const CODE_INVALID: u8 = 11;

const fn encode_cell(value: u8) -> u8 {
    match value {
        CELL_EMPTY => 0,
        CELL_CRATE => 1,
        CELL_WALL => 2,
        CELL_PUSHER_BASE..=CELL_PUSHER_END => CODE_PUSHER_BASE + (value - CELL_PUSHER_BASE),
        CELL_PIPE_BASE..=CELL_PIPE_END => CODE_PIPE_BASE + (value - CELL_PIPE_BASE),
        _ => CODE_INVALID,
    }
}

const fn decode_cell(code: u8) -> u8 {
    match code {
        0 => CELL_EMPTY,
        1 => CELL_CRATE,
        2 => CELL_WALL,
        CODE_PUSHER_BASE..=CODE_PUSHER_END => CELL_PUSHER_BASE + (code - CODE_PUSHER_BASE),
        CODE_PIPE_BASE..=CODE_PIPE_END => CELL_PIPE_BASE + (code - CODE_PIPE_BASE),
        _ => CELL_EMPTY,
    }
}

/// Compact hashable state key.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) enum StateKey {
    Packed([u64; PACKED_WORDS]),
    Bytes(Rc<[u8]>),
}

impl Hash for StateKey {
    fn hash<H: Hasher>(&self, state: &mut H) {
        match self {
            StateKey::Packed(words) => {
                for &word in words {
                    state.write_u64(word);
                }
            }
            StateKey::Bytes(bytes) => state.write(bytes.as_ref()),
        }
    }
}

impl StateKey {
    pub(crate) fn from_cells(cells: &[u8]) -> Self {
        if cells.len() <= PACKED_MAX_CELLS {
            let mut words = [0u64; PACKED_WORDS];
            for (index, &value) in cells.iter().enumerate() {
                let code = encode_cell(value) as u64;
                let word = index / 16;
                let shift = (index % 16) * 4;
                words[word] |= code << shift;
            }
            Self::Packed(words)
        } else {
            Self::Bytes(Rc::from(cells))
        }
    }

    pub(crate) fn write_cells(&self, out: &mut Vec<u8>, cell_count: usize) {
        out.clear();
        match self {
            Self::Packed(words) => {
                out.reserve(cell_count);
                for index in 0..cell_count {
                    let code = ((words[index / 16] >> ((index % 16) * 4)) & 0xF) as u8;
                    out.push(decode_cell(code));
                }
            }
            Self::Bytes(bytes) => {
                out.extend_from_slice(bytes.as_ref());
            }
        }
    }
}
