//! Pure mathematical topology of a 6-face `N x N` cube net.
//!
//! The net layout matches the GDScript implementation:
//!
//! ```text
//!          [U]
//!   [L]    [F]    [R]    [B]
//!          [D]
//! ```
//!
//! Per face, `row` in `0..size` goes downward and `col` in `0..size` goes
//! rightward.

/// Number of faces on a cube.
pub const FACE_COUNT: usize = 6;
/// Number of cardinal directions.
pub const DIR_COUNT: usize = 4;

/// A face of the cube.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
#[repr(u8)]
pub enum Face {
    /// Up face.
    U = 0,
    /// Front face.
    F = 1,
    /// Right face.
    R = 2,
    /// Left face.
    L = 3,
    /// Back face.
    B = 4,
    /// Down face.
    D = 5,
}

impl Face {
    /// All faces in canonical index order.
    pub const ALL: [Face; FACE_COUNT] = [Face::U, Face::F, Face::R, Face::L, Face::B, Face::D];

    /// Returns the face index in `0..6`.
    #[must_use]
    pub const fn index(self) -> usize {
        self as usize
    }

    /// Returns the face for `index`, or `None` if out of range.
    #[must_use]
    pub const fn from_index(index: usize) -> Option<Self> {
        match index {
            0 => Some(Face::U),
            1 => Some(Face::F),
            2 => Some(Face::R),
            3 => Some(Face::L),
            4 => Some(Face::B),
            5 => Some(Face::D),
            _ => None,
        }
    }

    /// Returns the single-letter name of the face.
    #[must_use]
    pub const fn name(self) -> &'static str {
        match self {
            Face::U => "U",
            Face::F => "F",
            Face::R => "R",
            Face::L => "L",
            Face::B => "B",
            Face::D => "D",
        }
    }

    /// Parses a face name such as `"U"` or `"l"`.
    #[must_use]
    pub fn from_name(name: &str) -> Option<Self> {
        match name.trim().to_ascii_uppercase().as_str() {
            "U" => Some(Face::U),
            "F" => Some(Face::F),
            "R" => Some(Face::R),
            "L" => Some(Face::L),
            "B" => Some(Face::B),
            "D" => Some(Face::D),
            _ => None,
        }
    }
}

/// A local cardinal direction on a face.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
#[repr(u8)]
pub enum Dir {
    /// Upward.
    U = 0,
    /// Rightward.
    R = 1,
    /// Downward.
    D = 2,
    /// Leftward.
    L = 3,
}

impl Dir {
    /// All directions in canonical index order.
    pub const ALL: [Dir; DIR_COUNT] = [Dir::U, Dir::R, Dir::D, Dir::L];

    /// Returns the direction index in `0..4`.
    #[must_use]
    pub const fn index(self) -> usize {
        self as usize
    }

    /// Returns the direction for `index`, or `None` if out of range.
    #[must_use]
    pub const fn from_index(index: usize) -> Option<Self> {
        match index {
            0 => Some(Dir::U),
            1 => Some(Dir::R),
            2 => Some(Dir::D),
            3 => Some(Dir::L),
            _ => None,
        }
    }

    /// Returns the opposite direction.
    #[must_use]
    pub const fn opp(self) -> Self {
        match self {
            Dir::U => Dir::D,
            Dir::R => Dir::L,
            Dir::D => Dir::U,
            Dir::L => Dir::R,
        }
    }

    /// Rotates the direction clockwise by `delta` quarter turns.
    #[must_use]
    pub const fn rotate_cw(self, delta: u8) -> Self {
        match (self as u8 + delta % 4) % 4 {
            0 => Dir::U,
            1 => Dir::R,
            2 => Dir::D,
            _ => Dir::L,
        }
    }

    /// Returns the single-letter code used in CWL symbols.
    #[must_use]
    pub const fn code(self) -> char {
        match self {
            Dir::U => 'u',
            Dir::R => 'r',
            Dir::D => 'd',
            Dir::L => 'l',
        }
    }

    /// Parses a lowercase pusher direction code.
    #[must_use]
    pub fn from_code(ch: char) -> Option<Self> {
        match ch.to_ascii_lowercase() {
            'u' => Some(Dir::U),
            'r' => Some(Dir::R),
            'd' => Some(Dir::D),
            'l' => Some(Dir::L),
            _ => None,
        }
    }
}

/// A cell coordinate plus the direction at that cell after crossing an edge.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Step {
    /// Face.
    pub face: Face,
    /// Row in `0..size`.
    pub row: usize,
    /// Column in `0..size`.
    pub col: usize,
    /// Local direction at the destination cell.
    pub dir: Dir,
}

/// Returns the cell index for a coordinate.
#[must_use]
pub const fn cell_index(face: Face, row: usize, col: usize, size: usize) -> usize {
    ((face as usize) * size + row) * size + col
}

/// Splits a cell index into `(face, row, col)`.
///
/// # Panics
///
/// Panics if `size == 0` or `index >= 6 * size * size`.
#[must_use]
pub fn index_to_coord(index: usize, size: usize) -> (Face, usize, usize) {
    let area = size * size;
    let face = Face::from_index(index / area).expect("face index out of range");
    let rem = index % area;
    (face, rem / size, rem % size)
}

/// Returns the clockwise rotation delta from `from` to `to`.
#[must_use]
pub const fn transition_delta_cw(from: Dir, to: Dir) -> u8 {
    (to as u8 + 4 - from as u8) % 4
}

/// Advances one cell from `(face, row, col)` in local direction `dir`.
///
/// The returned `Step::dir` is the local direction at the destination cell.
/// The clockwise rotation applied during the transition is
/// [`transition_delta_cw`] of the source and destination directions.
///
/// # Panics
///
/// Panics if `size == 0`, if `row >= size`, or if `col >= size`.
#[must_use]
pub fn step(face: Face, row: usize, col: usize, dir: Dir, size: usize) -> Step {
    assert!(size > 0, "size must be greater than zero");
    assert!(row < size && col < size, "coordinate out of bounds");
    let dr = [-1isize, 0, 1, 0];
    let dc = [0isize, 1, 0, -1];
    let d = dir.index();
    let nr = row as isize + dr[d];
    let nc = col as isize + dc[d];
    let size_i = size as isize;
    if nr >= 0 && nr < size_i && nc >= 0 && nc < size_i {
        return Step {
            face,
            row: nr as usize,
            col: nc as usize,
            dir,
        };
    }

    let last = size - 1;
    let inv_r = last - row;
    let inv_c = last - col;
    let (face, row, col, dir) = match face {
        Face::U => match dir {
            Dir::U => (Face::B, 0, inv_c, Dir::D),
            Dir::D => (Face::F, 0, col, Dir::D),
            Dir::R => (Face::R, 0, inv_r, Dir::D),
            Dir::L => (Face::L, 0, row, Dir::D),
        },
        Face::F => match dir {
            Dir::U => (Face::U, last, col, Dir::U),
            Dir::D => (Face::D, 0, col, Dir::D),
            Dir::R => (Face::R, row, 0, Dir::R),
            Dir::L => (Face::L, row, last, Dir::L),
        },
        Face::R => match dir {
            Dir::U => (Face::U, inv_c, last, Dir::L),
            Dir::D => (Face::D, col, last, Dir::L),
            Dir::R => (Face::B, row, 0, Dir::R),
            Dir::L => (Face::F, row, last, Dir::L),
        },
        Face::L => match dir {
            Dir::U => (Face::U, col, 0, Dir::R),
            Dir::D => (Face::D, inv_c, 0, Dir::R),
            Dir::R => (Face::F, row, 0, Dir::R),
            Dir::L => (Face::B, row, last, Dir::L),
        },
        Face::B => match dir {
            Dir::U => (Face::U, 0, inv_c, Dir::D),
            Dir::D => (Face::D, last, inv_c, Dir::U),
            Dir::R => (Face::L, row, 0, Dir::R),
            Dir::L => (Face::R, row, last, Dir::L),
        },
        Face::D => match dir {
            Dir::U => (Face::F, last, col, Dir::U),
            Dir::D => (Face::B, last, inv_c, Dir::U),
            Dir::R => (Face::R, last, row, Dir::U),
            Dir::L => (Face::L, last, inv_r, Dir::U),
        },
    };
    Step {
        face,
        row,
        col,
        dir,
    }
}

/// Precomputed topology lookup tables for a fixed board size.
#[derive(Clone, Debug)]
pub struct Topology {
    size: usize,
    cell_count: usize,
    next_cell: Vec<[u32; DIR_COUNT]>,
    next_dir: Vec<[Dir; DIR_COUNT]>,
    coords: Vec<(Face, usize, usize)>,
}

impl Topology {
    /// Builds lookup tables for a board of `size x size x 6`.
    ///
    /// # Panics
    ///
    /// Panics if `size == 0`.
    #[must_use]
    pub fn new(size: usize) -> Self {
        assert!(size > 0, "size must be greater than zero");
        let cell_count = FACE_COUNT * size * size;
        let mut coords = Vec::with_capacity(cell_count);
        for face in Face::ALL {
            for row in 0..size {
                for col in 0..size {
                    coords.push((face, row, col));
                }
            }
        }
        let mut next_cell = vec![[0u32; DIR_COUNT]; cell_count];
        let mut next_dir = vec![[Dir::U; DIR_COUNT]; cell_count];
        for (index, &(face, row, col)) in coords.iter().enumerate() {
            for dir in Dir::ALL {
                let next = step(face, row, col, dir, size);
                let next_index = cell_index(next.face, next.row, next.col, size);
                next_cell[index][dir.index()] = next_index as u32;
                next_dir[index][dir.index()] = next.dir;
            }
        }
        Self {
            size,
            cell_count,
            next_cell,
            next_dir,
            coords,
        }
    }

    /// Returns the board size.
    #[must_use]
    pub const fn size(&self) -> usize {
        self.size
    }

    /// Returns the total number of cells on all faces.
    #[must_use]
    pub const fn cell_count(&self) -> usize {
        self.cell_count
    }

    /// Converts a coordinate into a cell index.
    ///
    /// # Panics
    ///
    /// Panics if the coordinate is out of bounds.
    #[must_use]
    pub fn cell_index(&self, face: Face, row: usize, col: usize) -> usize {
        assert!(
            row < self.size && col < self.size,
            "coordinate out of bounds"
        );
        cell_index(face, row, col, self.size)
    }

    /// Converts a cell index into a coordinate.
    ///
    /// # Panics
    ///
    /// Panics if `index >= cell_count`.
    #[must_use]
    pub fn coord(&self, index: usize) -> (Face, usize, usize) {
        assert!(index < self.cell_count, "cell index out of bounds");
        self.coords[index]
    }

    /// Advances one cell using the precomputed tables.
    ///
    /// # Panics
    ///
    /// Panics if `cell >= cell_count`.
    #[must_use]
    pub fn step_index(&self, cell: usize, dir: Dir) -> (usize, Dir) {
        assert!(cell < self.cell_count, "cell index out of bounds");
        let d = dir.index();
        (self.next_cell[cell][d] as usize, self.next_dir[cell][d])
    }

    /// Advances one cell using the precomputed tables.
    ///
    /// # Panics
    ///
    /// Panics if the coordinate is out of bounds.
    #[must_use]
    pub fn step(&self, face: Face, row: usize, col: usize, dir: Dir) -> Step {
        let cell = self.cell_index(face, row, col);
        let d = dir.index();
        let next = self.next_cell[cell][d] as usize;
        let (face, row, col) = self.coords[next];
        Step {
            face,
            row,
            col,
            dir: self.next_dir[cell][d],
        }
    }
}
