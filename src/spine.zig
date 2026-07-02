//! labelle-spine — BYO-Spine skeletal-animation binding for the labelle toolkit.
//!
//! A labelle-engine plugin (named `spine`) that renders Spine skeletons through
//! the engine's render-mesh seam (`game.drawMesh`, labelle-engine#660 /
//! labelle-gfx#290 Stage 5). This package is *only the glue*: the user brings
//!   1. the spine-c + spine-cpp runtime **sources** (EsotericSoftware/spine-
//!      runtimes) — compiled into their build via `addSpineSources`, and
//!   2. their **Spine-licensed** skeleton/atlas/texture assets.
//! Neither is vendored here (Spine has a Bring-Your-Own license).
//!
//! Integration is fully duck-typed (`game: anytype`) — this package depends on
//! `labelle-core` (for `BlendMode` + `Saveable`) and NOT on labelle-engine.
//!
//! Usage (game side):
//! ```zig
//! // build.zig — compile the BYO spine runtime into your game exe:
//! const spine = b.dependency("labelle_spine", .{});
//! exe.root_module.addImport("labelle_spine", spine.module("labelle_spine"));
//! @import("labelle_spine/build.zig").addSpineSources(b, exe, "path/to/spine-runtimes");
//!
//! // scene / code — attach the component:
//! game.ecs_backend.addComponent(e, spine.SpineSkeleton{
//!     .skeleton_path = "assets/spineboy-ess.skel",
//!     .atlas_path    = "assets/spineboy.atlas",
//!     .texture_path  = "assets/spineboy.png",
//!     .animation     = "walk",
//!     .scale         = 0.5,
//! });
//! ```

const components = @import("components/spine_skeleton.zig");

// ── Component ────────────────────────────────────────────────────────────────
pub const SpineSkeleton = components.SpineSkeleton;

/// Aggregator the assembler scans to register the plugin's components.
pub const Components = components.Components;

// ── Render system (the render-mesh seam driver) ──────────────────────────────
pub const Systems = @import("systems.zig").Systems;

// ── Raw FFI (exposed for advanced / diagnostic use) ──────────────────────────
pub const spine_c = @import("spine_c.zig");

test {
    @import("std").testing.refAllDecls(@This());
}
