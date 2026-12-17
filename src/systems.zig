//! `Systems.renderMeshes` — the render-phase driver that plays every
//! `SpineSkeleton` entity and submits its geometry through the engine's
//! `game.drawMesh` seam (labelle-engine#660 / labelle-gfx#290 Stage 5).
//!
//! Duck-typed against the game (`game: anytype`) so this package never imports
//! labelle-engine. The game must expose:
//!   - `ecs_backend.view(includes, excludes)` + `ecs_backend.getComponent(e, T)`
//!   - `drawMesh(tex_id: core.TextureId, positions: []const f32, uvs: []const f32,
//!               colors: []const u32, indices: []const u16, blend: BlendMode)`
//!   - `loadTextureFromMemory(file_type: [:0]const u8, data: []const u8) !core.TextureId`
//!     (uploads a texture from memory, returns its id — labelle-engine#660;
//!     typed since labelle-engine 8.0, labelle-gfx#328)
//!   - optionally `frameDuration()` or a `dt` field for the per-frame delta;
//!     falls back to 1/60 s.

const std = @import("std");
const builtin = @import("builtin");
const core = @import("labelle-core");
const spine_c = @import("spine_c.zig");
const SpineSkeleton = @import("components/spine_skeleton.zig").SpineSkeleton;

/// spine's own allocator is C `malloc`; we mirror that for the transient host-
/// side buffers (atlas text dup, file reads) so the two live in the same heap.
const alloc = std.heap.c_allocator;

// ── Io shim (std.fs.cwd() was removed in 0.16) ───────────────────────────────
// Runtime file reads need an `std.Io`. Mirror the engine's io_helper: under a
// test binary reuse the runner's pool; otherwise lazily spin one `Io.Threaded`.
var _threaded: std.Io.Threaded = undefined;
var _io: std.Io = undefined;
var _io_ready = false;
var _io_lock: std.atomic.Mutex = .unlocked;

fn io() std.Io {
    if (builtin.is_test) return std.testing.io_instance.io();
    if (@atomicLoad(bool, &_io_ready, .acquire)) return _io;
    while (!_io_lock.tryLock()) {}
    defer _io_lock.unlock();
    if (!_io_ready) {
        _threaded = std.Io.Threaded.init(std.heap.page_allocator, .{});
        _io = _threaded.io();
        @atomicStore(bool, &_io_ready, true, .release);
    }
    return _io;
}

fn readFile(path: []const u8, limit: usize) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(io(), path, alloc, .limited(limit));
}

/// Texture id staged for the *next* atlas-page load. spine invokes the texture
/// callback synchronously inside `spine_atlas_load_callback`, so we upload the
/// page PNG through the game first, stash the id here, and the C callback just
/// hands spine back the id's backing value `+ 1` (offset so `.invalid`, which
/// is 0, isn't a null `rendererObject`, which spine treats as "unloaded").
/// spine never reads the pointer back — the game draws with
/// `SpineSkeleton.atlas_texture_id` — so this packing only has to be non-null.
threadlocal var pending_texture_id: core.TextureId = .invalid;

/// `spine_bone_set_y_down` is a process-global; set it once.
var y_down_configured = false;

fn loadTextureCb(name: [*:0]const u8) callconv(.c) ?*anyopaque {
    _ = name; // single-page atlas → always the staged page
    return @ptrFromInt(@as(usize, @backingInt(pending_texture_id)) + 1);
}

fn unloadTextureCb(texture: ?*anyopaque) callconv(.c) void {
    _ = texture; // the game owns the GPU texture lifetime, not spine
}

pub const Systems = struct {
    /// Called by the engine each frame in the render phase. Advances every
    /// SpineSkeleton and submits its meshes via `game.drawMesh`.
    pub fn renderMeshes(game: anytype) void {
        var view = game.ecs_backend.view(.{SpineSkeleton}, .{});
        defer view.deinit();

        const dt = frameDt(game);
        while (view.next()) |entity| {
            const sk = game.ecs_backend.getComponent(entity, SpineSkeleton) orelse continue;

            if (!sk.loaded) {
                ensureLoaded(game, sk) catch |e| {
                    std.log.err("labelle-spine: load failed ({s}) for '{s}'", .{ @errorName(e), sk.skeleton_path });
                    // Latch loaded so a broken asset isn't re-attempted every frame.
                    sk.loaded = true;
                    continue;
                };
            }
            if (sk.drawable == 0) continue;

            const drawable: spine_c.SpPtr = @ptrFromInt(sk.drawable);
            spine_c.spine_skeleton_drawable_update(drawable, dt);
            submit(game, sk, drawable);
        }
    }
};

/// Lazily create the spine drawable + upload the atlas texture for `sk`.
fn ensureLoaded(game: anytype, sk: *SpineSkeleton) !void {
    if (!y_down_configured) {
        // World y-up; a negative skeleton scaleY (below) flips into the y-down
        // screen space `drawMesh` positions live in.
        spine_c.spine_bone_set_y_down(false);
        y_down_configured = true;
    }

    // 1. Atlas text (must be a null-terminated C string).
    const atlas_text = try readFile(sk.atlas_path, 8 << 20);
    defer alloc.free(atlas_text);
    const atlas_z = try alloc.dupeSentinel(u8, atlas_text, 0);
    defer alloc.free(atlas_z);

    // 2. Upload the atlas page through the game, stage its id for the (about-to-
    //    fire) synchronous texture callback.
    const png = try readFile(sk.texture_path, 128 << 20);
    defer alloc.free(png);
    // Upload through the engine's render-mesh texture seam
    // (`game.loadTextureFromMemory(file_type, data) !core.TextureId`,
    // labelle-engine#660): forwards to the gfx `GfxRenderer` → `RetainedEngine`
    // → backend decode+upload path and returns a `TextureId` that round-trips
    // back through `game.drawMesh`.
    sk.atlas_texture_id = try game.loadTextureFromMemory(".png", png);
    pending_texture_id = sk.atlas_texture_id;

    const ar = spine_c.spine_atlas_load_callback(atlas_z.ptr, ".", loadTextureCb, unloadTextureCb);
    if (spine_c.spine_atlas_result_get_error(ar)) |e| {
        std.log.err("labelle-spine: atlas error: {s}", .{e});
        return error.AtlasLoad;
    }
    const atlas = spine_c.spine_atlas_result_get_atlas(ar);

    // 3. Skeleton data (binary `.skel` or `.json`).
    const path_z = try alloc.dupeSentinel(u8, sk.skeleton_path, 0);
    defer alloc.free(path_z);
    const skel = try readFile(sk.skeleton_path, 32 << 20);
    defer alloc.free(skel);
    const sr = if (std.mem.endsWith(u8, sk.skeleton_path, ".json")) blk: {
        const skel_z = try alloc.dupeSentinel(u8, skel, 0);
        defer alloc.free(skel_z);
        break :blk spine_c.spine_skeleton_data_load_json(atlas, skel_z.ptr, path_z.ptr);
    } else spine_c.spine_skeleton_data_load_binary(atlas, skel.ptr, @intCast(skel.len), path_z.ptr);
    if (spine_c.spine_skeleton_data_result_get_error(sr)) |e| {
        std.log.err("labelle-spine: skeleton error: {s}", .{e});
        return error.SkeletonLoad;
    }
    const sd = spine_c.spine_skeleton_data_result_get_data(sr);
    if (sd == null) return error.SkeletonLoad;

    // 4. Drawable + orientation + animation.
    const drawable = spine_c.spine_skeleton_drawable_create(sd);
    if (drawable == null) return error.DrawableCreate;
    const skeleton = spine_c.spine_skeleton_drawable_get_skeleton(drawable);
    spine_c.spine_skeleton_set_scale(skeleton, sk.scale, -sk.scale);
    spine_c.spine_skeleton_set_position(skeleton, 0, 0);

    if (sk.animation.len != 0) {
        const anim_z = try alloc.dupeSentinel(u8, sk.animation, 0);
        defer alloc.free(anim_z);
        const state = spine_c.spine_skeleton_drawable_get_animation_state(drawable);
        const te = spine_c.spine_animation_state_set_animation_1(state, 0, anim_z.ptr, sk.loop);
        if (te == null) std.log.err("labelle-spine: animation '{s}' not found", .{sk.animation});
    }

    sk.drawable = @intFromPtr(drawable);
    sk.loaded = true;
}

/// Walk the frame's `RenderCommand` list and forward each mesh to `game.drawMesh`.
fn submit(game: anytype, sk: *const SpineSkeleton, drawable: spine_c.SpPtr) void {
    var cmd = spine_c.spine_skeleton_drawable_render(drawable);
    while (cmd != null) : (cmd = spine_c.spine_render_command_get_next(cmd)) {
        const nv: usize = @intCast(spine_c.spine_render_command_get_num_vertices(cmd));
        const ni: usize = @intCast(spine_c.spine_render_command_get_num_indices(cmd));
        if (nv == 0 or ni == 0) continue;

        const pos = spine_c.spine_render_command_get_positions(cmd) orelse continue;
        const uv = spine_c.spine_render_command_get_uvs(cmd) orelse continue;
        const col = spine_c.spine_render_command_get_colors(cmd) orelse continue;
        const idx = spine_c.spine_render_command_get_indices(cmd) orelse continue;
        const blend = blendFromSpine(spine_c.spine_render_command_get_blend_mode(cmd));

        // positions/uvs are xy pairs (2*nv); colors are one RGBA8 u32 per vertex
        // (nv); indices are a triangle list (ni). This mirrors the contract in
        // labelle-core's `drawMesh` exactly — a straight pass-through, no repack.
        game.drawMesh(
            sk.atlas_texture_id,
            pos[0 .. nv * 2],
            uv[0 .. nv * 2],
            col[0..nv],
            idx[0..ni],
            blend,
        );
    }
}

fn blendFromSpine(bm: i32) core.BlendMode {
    return switch (bm) {
        0 => .normal,
        1 => .additive,
        2 => .multiply,
        3 => .screen,
        else => .normal,
    };
}

/// Per-frame delta. Prefers `game.frameDuration()`, then a `dt` field, else 1/60.
fn frameDt(game: anytype) f32 {
    const G = Deref(@TypeOf(game));
    if (comptime @hasDecl(G, "frameDuration")) return game.frameDuration();
    if (comptime @hasField(G, "dt")) return game.dt;
    return 1.0 / 60.0;
}

fn Deref(comptime T: type) type {
    const info = @typeInfo(T);
    return if (info == .pointer) info.pointer.child else T;
}
