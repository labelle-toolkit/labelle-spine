//! Hand-rolled `extern` declarations for the spine-c "extensions" C API that
//! `labelle-spine` actually calls. We do NOT translate the spine headers: Zig
//! 0.16's translate-c rejected them (same reason the bgfx#290 spike hand-rolls
//! these), `@cImport` is gone as of Zig 0.17, and the surface we need is tiny
//! and stable — not worth a translate-c package dependency.
//!
//! These map 1:1 onto `spine-runtimes/spine-c/src/extensions.h`. The symbols are
//! provided by the consumer's build via `labelle_spine.addSpineSources(...)`
//! (BYO spine sources — see build.zig / README).

/// Opaque spine handle (`spine_atlas`, `spine_skeleton`, `spine_render_command`,
/// … are all `void*` typedefs on the C side).
pub const SpPtr = ?*anyopaque;

/// Texture-loader callbacks spine invokes (synchronously) while parsing an atlas.
pub const LoadFn = *const fn (path: [*:0]const u8) callconv(.c) ?*anyopaque;
pub const UnloadFn = *const fn (texture: ?*anyopaque) callconv(.c) void;

// ── Global config ───────────────────────────────────────────────────────────
pub extern fn spine_bone_set_y_down(value: bool) void;

// ── Atlas ───────────────────────────────────────────────────────────────────
pub extern fn spine_atlas_load_callback(
    atlasData: [*:0]const u8,
    atlasDir: [*:0]const u8,
    load: LoadFn,
    unload: UnloadFn,
) SpPtr;
pub extern fn spine_atlas_result_get_atlas(result: SpPtr) SpPtr;
pub extern fn spine_atlas_result_get_error(result: SpPtr) ?[*:0]const u8;

// ── Skeleton data ─────────────────────────────────────────────────────────
pub extern fn spine_skeleton_data_load_binary(
    atlas: SpPtr,
    data: [*]const u8,
    length: i32,
    path: [*:0]const u8,
) SpPtr;
pub extern fn spine_skeleton_data_load_json(
    atlas: SpPtr,
    data: [*:0]const u8,
    path: [*:0]const u8,
) SpPtr;
pub extern fn spine_skeleton_data_result_get_data(result: SpPtr) SpPtr;
pub extern fn spine_skeleton_data_result_get_error(result: SpPtr) ?[*:0]const u8;

// ── Drawable + animation ─────────────────────────────────────────────────────
pub extern fn spine_skeleton_drawable_create(skeletonData: SpPtr) SpPtr;
pub extern fn spine_skeleton_drawable_get_skeleton(drawable: SpPtr) SpPtr;
pub extern fn spine_skeleton_drawable_get_animation_state(drawable: SpPtr) SpPtr;
pub extern fn spine_animation_state_set_animation_1(
    state: SpPtr,
    trackIndex: usize,
    name: [*:0]const u8,
    loop: bool,
) SpPtr;
pub extern fn spine_skeleton_set_position(skeleton: SpPtr, x: f32, y: f32) void;
pub extern fn spine_skeleton_set_scale(skeleton: SpPtr, scaleX: f32, scaleY: f32) void;
/// Advances the animation state by `delta`, applies it, and updates world
/// transforms — the whole per-frame tick in one call (spine-c extension helper).
pub extern fn spine_skeleton_drawable_update(drawable: SpPtr, delta: f32) void;
/// Produces the (possibly linked-list) `spine_render_command` for this frame.
pub extern fn spine_skeleton_drawable_render(drawable: SpPtr) SpPtr;

// ── Render command accessors ─────────────────────────────────────────────────
pub extern fn spine_render_command_get_num_vertices(cmd: SpPtr) i32;
pub extern fn spine_render_command_get_num_indices(cmd: SpPtr) i32;
pub extern fn spine_render_command_get_positions(cmd: SpPtr) ?[*]f32;
pub extern fn spine_render_command_get_uvs(cmd: SpPtr) ?[*]f32;
pub extern fn spine_render_command_get_colors(cmd: SpPtr) ?[*]u32;
pub extern fn spine_render_command_get_indices(cmd: SpPtr) ?[*]u16;
pub extern fn spine_render_command_get_texture(cmd: SpPtr) ?*anyopaque;
pub extern fn spine_render_command_get_blend_mode(cmd: SpPtr) i32;
pub extern fn spine_render_command_get_next(cmd: SpPtr) SpPtr;
