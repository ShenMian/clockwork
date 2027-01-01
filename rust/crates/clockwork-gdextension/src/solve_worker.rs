use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};

use clockwork::prelude::*;

pub(crate) enum SolvePoll {
    Running {
        expanded: u64,
        generated: u64,
    },
    Done {
        result: Option<Result<SearchResult, SearchError>>,
    },
}

pub(crate) struct SolveWorker {
    stop: Arc<AtomicBool>,
    stats: SharedStats,
    done: Arc<AtomicBool>,
    result: Arc<Mutex<Option<Result<SearchResult, SearchError>>>>,
    handle: Option<JoinHandle<()>>,
    size: usize,
}

impl SolveWorker {
    pub(crate) fn spawn(
        solver: Solver,
        options: SearchOptions,
        size: usize,
    ) -> Result<Self, String> {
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
                    solver.search_with_observer(&options, &mut thread_stats)
                };
                if let Ok(mut slot) = thread_result.lock() {
                    *slot = Some(outcome);
                }
                thread_done.store(true, Ordering::Release);
            })
            .map_err(|error| format!("thread_start_failed: {error}"))?;
        Ok(Self {
            stop,
            stats,
            done,
            result: result_slot,
            handle: Some(handle),
            size,
        })
    }

    pub(crate) fn poll(&mut self) -> SolvePoll {
        if !self.done.load(Ordering::Acquire) {
            return SolvePoll::Running {
                expanded: self.stats.expanded(),
                generated: self.stats.generated(),
            };
        }
        if let Some(handle) = self.handle.take() {
            let _ = handle.join();
        }
        let result = self.result.lock().ok().and_then(|mut slot| slot.take());
        SolvePoll::Done { result }
    }

    pub(crate) fn cancel(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        // Dropping the handle detaches the worker; the cooperative stop flag
        // ends its current expansion without blocking the Godot main thread.
        self.handle.take();
    }

    pub(crate) fn size(&self) -> usize {
        self.size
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
