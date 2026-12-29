//! GDExtension bridge exposing the Clockwork algorithm library to Godot.

mod bridge;

use godot::prelude::*;

struct ClockworkExtension;

#[gdextension]
unsafe impl ExtensionLibrary for ClockworkExtension {}
