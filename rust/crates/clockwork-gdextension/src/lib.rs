//! GDExtension bridge exposing the Clockwork algorithm library to Godot.

mod bridge;
mod convert;
mod solve_worker;

use godot::prelude::*;

struct ClockworkExtension;

#[gdextension]
unsafe impl ExtensionLibrary for ClockworkExtension {}
