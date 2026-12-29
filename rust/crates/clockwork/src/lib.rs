#![doc = include_str!("../README.md")]
#![deny(missing_docs, clippy::missing_panics_doc, clippy::must_use_candidate)]

pub mod analysis;
pub mod board;
pub mod cwl;
pub mod notation;
pub mod session;
pub mod solver;
pub mod topology;

pub use rustc_hash::{FxHashMap, FxHashSet};

/// Convenience re-export of common types and functions.
pub mod prelude {
    pub use crate::analysis::*;
    pub use crate::board::*;
    pub use crate::cwl::*;
    pub use crate::notation::*;
    pub use crate::session::*;
    pub use crate::solver::*;
    pub use crate::topology::*;
    pub use crate::{FxHashMap, FxHashSet};
}
