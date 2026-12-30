//! Solver for Clockwork cube puzzles.

mod context;
mod node;
mod observer;
mod search;

use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

use thiserror::Error;

use crate::board::{BoardState, Level};
use crate::notation::Solution;

pub use node::Node;
pub use observer::{Observer, SearchStats};

pub(crate) use node::StateKey;

use context::Context;

/// Re-exported hash collections.
pub use rustc_hash::{FxHashMap, FxHashSet};

/// The search algorithm to use.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Algorithm {
    /// Breadth-first search; always optimal for the number of moves.
    #[default]
    Bfs,
    /// A* search; optimal with [`Strategy::Optimal`], greedy with
    /// [`Strategy::Quick`].
    AStar,
    /// Iterative deepening A* search; always optimal. Memory grows with the
    /// number of visited states in the current iteration.
    IdaStar,
}

/// The search strategy.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Strategy {
    /// Find a minimum-move solution.
    #[default]
    Optimal,
    /// Find any solution quickly. Only affects [`Algorithm::AStar`]; other
    /// algorithms remain optimal.
    Quick,
}

/// Options controlling a search.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SearchOptions {
    /// Algorithm to use.
    pub algorithm: Algorithm,
    /// Search strategy.
    pub strategy: Strategy,
    /// Maximum number of expanded nodes.
    pub max_nodes: Option<u64>,
    /// Maximum solution depth in moves.
    pub max_depth: Option<u32>,
}

impl Default for SearchOptions {
    fn default() -> Self {
        Self {
            algorithm: Algorithm::Bfs,
            strategy: Strategy::Optimal,
            max_nodes: None,
            max_depth: None,
        }
    }
}

/// Result of a successful search.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SearchResult {
    /// Solution moves.
    pub solution: Solution,
    /// Whether the search proved the solution optimal.
    pub optimal: bool,
    /// Number of expanded nodes.
    pub expanded: u64,
    /// Number of generated successors.
    pub generated: u64,
    /// Wall-clock search duration.
    pub elapsed: Duration,
}

/// Errors from a search.
#[derive(Clone, Debug, Error, PartialEq, Eq)]
pub enum SearchError {
    /// The search space was exhausted without finding a solution.
    #[error("no solution")]
    NoSolution,
    /// The search was stopped via [`Solver::request_stop`].
    #[error("search interrupted")]
    Interrupted,
    /// A configured node or depth limit was reached.
    #[error("search limit exceeded")]
    LimitExceeded,
}

/// Errors constructing a [`Solver`].
#[derive(Clone, Debug, Error, PartialEq, Eq)]
pub enum SolverError {
    /// The level data is inconsistent.
    #[error("invalid level: {0}")]
    InvalidLevel(String),
    /// The supplied state does not match the level.
    #[error("state does not match level")]
    StateMismatch,
}

/// A synchronized, cancellable solver for a level or board state.
#[derive(Clone, Debug)]
pub struct Solver {
    ctx: Context,
    start_cells: Vec<u8>,
    stop_flag: Arc<AtomicBool>,
}

impl Solver {
    /// Creates a solver starting from the initial level state.
    ///
    /// # Errors
    ///
    /// Returns [`SolverError::InvalidLevel`] if the level buffers are invalid.
    pub fn new(level: &Level) -> Result<Self, SolverError> {
        Self::from_cells(level, &level.cells)
    }

    /// Creates a solver starting from the current state of a [`BoardState`].
    ///
    /// # Errors
    ///
    /// Returns [`SolverError`] if the level is invalid or the state does not
    /// belong to it.
    pub fn from_state(level: &Level, state: &BoardState) -> Result<Self, SolverError> {
        if state.size() != level.size
            || state.dest() != level.dest.as_slice()
            || state.cells().len() != level.cells.len()
        {
            return Err(SolverError::StateMismatch);
        }
        Self::from_cells(level, state.cells())
    }

    /// Creates a solver starting from an explicit cell buffer.
    ///
    /// # Errors
    ///
    /// Returns [`SolverError`] if the level is invalid or the cell buffer does
    /// not match the level size.
    pub fn from_cells(level: &Level, cells: &[u8]) -> Result<Self, SolverError> {
        let ctx = Context::new(level)?;
        if cells.len() != ctx.cell_count() {
            return Err(SolverError::StateMismatch);
        }
        Ok(Self {
            ctx,
            start_cells: cells.to_vec(),
            stop_flag: Arc::new(AtomicBool::new(false)),
        })
    }

    /// Requests that the running search stop.
    pub fn request_stop(&self) {
        self.stop_flag.store(true, Ordering::Relaxed);
    }

    /// Returns a handle to the shared stop flag for external cancellation.
    #[must_use]
    pub fn stop_handle(&self) -> Arc<AtomicBool> {
        Arc::clone(&self.stop_flag)
    }

    /// Runs a search with the given options.
    ///
    /// # Errors
    ///
    /// Returns [`SearchError`] when no solution exists, the search is
    /// interrupted, or a configured limit is exceeded.
    pub fn search(&self, opts: &SearchOptions) -> Result<SearchResult, SearchError> {
        self.search_with_observer(opts, &mut ())
    }

    /// Runs a search while reporting progress to `observer`.
    ///
    /// # Errors
    ///
    /// Returns [`SearchError`] when no solution exists, the search is
    /// interrupted, or a configured limit is exceeded.
    pub fn search_with_observer<O: Observer>(
        &self,
        opts: &SearchOptions,
        observer: &mut O,
    ) -> Result<SearchResult, SearchError> {
        self.stop_flag.store(false, Ordering::Relaxed);
        let started = Instant::now();
        let start_h = self.ctx.heuristic(&self.start_cells);
        if start_h == context::UNSOLVABLE
            || (start_h > 0 && self.ctx.is_deadlocked_with_pushers(&self.start_cells))
        {
            return Err(SearchError::NoSolution);
        }
        let found = match opts.algorithm {
            Algorithm::Bfs => search::bfs(
                &self.ctx,
                &self.start_cells,
                opts,
                &self.stop_flag,
                observer,
            )?,
            Algorithm::AStar => search::a_star(
                &self.ctx,
                &self.start_cells,
                opts,
                &self.stop_flag,
                observer,
            )?,
            Algorithm::IdaStar => search::ida_star(
                &self.ctx,
                &self.start_cells,
                opts,
                &self.stop_flag,
                observer,
            )?,
        };
        Ok(SearchResult {
            solution: found.solution,
            optimal: found.optimal,
            expanded: found.expanded,
            generated: found.generated,
            elapsed: started.elapsed(),
        })
    }
}
