//! `SpineSkeleton` — the ECS component that binds an entity to a Spine skeleton.
//!
//! The user brings their Spine-licensed assets; this component just names them
//! (BYO file paths) and holds the transient runtime handles the plugin creates
//! on first sight. See `../systems.zig` for the render-phase driver.

const core = @import("labelle-core");

/// Attach to an entity to render a Spine skeleton for it.
///
/// The three `*_path` fields + `animation`/`loop`/`scale` are the **saveable**
/// authored state. The runtime handles (`drawable`, `atlas_texture_id`,
/// `loaded`) are **transient** — they point at heap-allocated spine objects and
/// GPU textures that don't survive a save/load, so they're `skip`-ped and lazily
/// re-created by `Systems.renderMeshes` the first time it sees the (re-loaded)
/// entity with `loaded == false`.
pub const SpineSkeleton = struct {
    pub const save = core.Saveable(.saveable, @This(), .{
        .skip = &.{ "drawable", "atlas_texture_id", "loaded" },
    });

    // ── Authored (saveable) ──────────────────────────────────────────────
    /// Skeleton data file — `.skel` (binary) or `.json`. Resolved by the
    /// plugin against the process cwd (BYO asset).
    skeleton_path: []const u8 = "",
    /// Spine `.atlas` text file describing the atlas page layout.
    atlas_path: []const u8 = "",
    /// The atlas page image (PNG) uploaded to the GPU via `game.loadTexture`.
    /// Single-page atlases only for now (matches the #290 spike).
    texture_path: []const u8 = "",
    /// Animation name to play on track 0 (e.g. "walk", "run", "idle").
    animation: []const u8 = "",
    /// Loop the animation.
    loop: bool = true,
    /// Uniform skeleton scale applied at load (design units → world units).
    scale: f32 = 1.0,

    // ── Runtime (transient — not saved) ──────────────────────────────────
    /// `spine_skeleton_drawable*` reinterpreted as a `usize` (0 = not created
    /// yet). Kept as an integer so the component stays a plain value type with
    /// no pointer that a serializer would try to follow.
    drawable: usize = 0,
    /// Texture id returned by `game.loadTextureFromMemory` for the atlas page
    /// (`.invalid` until loaded). labelle-core's typed `TextureId`, the
    /// engine's public texture handle since labelle-engine 8.0
    /// (labelle-gfx#328).
    atlas_texture_id: core.TextureId = .invalid,
    /// Set once the drawable + texture have been created. Also latched to `true`
    /// after a load failure so a broken asset isn't retried every frame.
    loaded: bool = false,
};

/// Aggregator scanned by the labelle assembler to register this plugin's
/// components into the game's ComponentRegistry (mirrors labelle-pathfinding's
/// `Components`).
pub const Components = struct {
    pub const SpineSkeleton = @import("spine_skeleton.zig").SpineSkeleton;
};
