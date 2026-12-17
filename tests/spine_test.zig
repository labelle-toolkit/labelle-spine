//! Self-contained validation of the whole labelle-spine plugin path minus the
//! real GPU: a fake game (records `drawMesh` calls, stubs `loadTexture`, backs
//! an ECS with `core.MockEcsBackend`) drives a REAL spineboy skeleton loaded
//! from the BYO spine-spike assets through `Systems.renderMeshes`.
//!
//! Asset + runtime paths are injected by build.zig via `build_options`.

const std = @import("std");
const core = @import("labelle-core");
const spine = @import("labelle_spine");
const opts = @import("build_options");

const SpineSkeleton = spine.SpineSkeleton;

/// One recorded `drawMesh` submission (just the shapes we assert on).
const DrawCall = struct {
    tex_id: core.TextureId,
    num_vertices: usize, // positions.len / 2
    num_indices: usize,
    num_tris: usize, // indices.len / 3
    blend: core.BlendMode,
};

/// Minimal duck-typed game the plugin renders against.
const FakeGame = struct {
    ecs_backend: core.MockEcsBackend(u64),
    dt: f32 = 1.0 / 60.0,
    draw_calls: std.ArrayList(DrawCall) = .empty,
    next_tex: u32 = 100,
    texture_uploads: u32 = 0,
    alloc: std.mem.Allocator,

    fn init(alloc: std.mem.Allocator) FakeGame {
        return .{ .ecs_backend = core.MockEcsBackend(u64).init(alloc), .alloc = alloc };
    }
    fn deinit(self: *FakeGame) void {
        self.draw_calls.deinit(self.alloc);
        self.ecs_backend.deinit();
    }

    /// The texture-upload seam the plugin requires (labelle-engine#660):
    /// `game.loadTextureFromMemory(file_type, data) !core.TextureId`. Returns a
    /// fresh id.
    pub fn loadTextureFromMemory(self: *FakeGame, file_type: [:0]const u8, data: []const u8) !core.TextureId {
        std.debug.assert(std.mem.eql(u8, file_type, ".png"));
        std.debug.assert(data.len > 0); // real PNG bytes were read + passed through
        self.texture_uploads += 1;
        const id = self.next_tex;
        self.next_tex += 1;
        return @fromBackingInt(id);
    }

    /// The render-mesh seam (labelle-engine#660). Records the call shape.
    pub fn drawMesh(
        self: *FakeGame,
        tex_id: core.TextureId,
        positions: []const f32,
        uvs: []const f32,
        colors: []const u32,
        indices: []const u16,
        blend: core.BlendMode,
    ) void {
        // Contract invariants the plugin must uphold.
        std.debug.assert(positions.len == uvs.len); // both are xy pairs
        std.debug.assert(positions.len % 2 == 0);
        std.debug.assert(colors.len == positions.len / 2); // one u32 per vertex
        std.debug.assert(indices.len % 3 == 0); // triangle list
        self.draw_calls.append(self.alloc, .{
            .tex_id = tex_id,
            .num_vertices = positions.len / 2,
            .num_indices = indices.len,
            .num_tris = indices.len / 3,
            .blend = blend,
        }) catch @panic("oom");
    }
};

test "renderMeshes loads spineboy and emits plausible drawMesh calls" {
    const alloc = std.testing.allocator;
    var game = FakeGame.init(alloc);
    defer game.deinit();

    const e = game.ecs_backend.createEntity();
    game.ecs_backend.addComponent(e, SpineSkeleton{
        .skeleton_path = opts.skel_path,
        .atlas_path = opts.atlas_path,
        .texture_path = opts.png_path,
        .animation = "walk",
        .loop = true,
        .scale = 0.5,
    });

    // Frame 1: lazily loads (drawable created, atlas uploaded) + submits.
    spine.Systems.renderMeshes(&game);

    const sk = game.ecs_backend.getComponent(e, SpineSkeleton).?;
    try std.testing.expect(sk.loaded);
    try std.testing.expect(sk.drawable != 0);
    try std.testing.expectEqual(@as(u32, 1), game.texture_uploads); // uploaded exactly once
    try std.testing.expect(@backingInt(sk.atlas_texture_id) >= 100);

    // Advance a few frames — the skeleton must keep submitting geometry, and the
    // texture must NOT be re-uploaded (loaded latch holds).
    var frame: u32 = 0;
    while (frame < 30) : (frame += 1) spine.Systems.renderMeshes(&game);
    try std.testing.expectEqual(@as(u32, 1), game.texture_uploads);

    // Tally the LAST frame's submissions (draw_calls accumulates across frames;
    // grab just the trailing frame by re-rendering into a clean tally).
    game.draw_calls.clearRetainingCapacity();
    spine.Systems.renderMeshes(&game);

    var total_tris: usize = 0;
    var total_verts: usize = 0;
    var total_indices: usize = 0;
    for (game.draw_calls.items) |dc| {
        try std.testing.expect(dc.tex_id == sk.atlas_texture_id);
        try std.testing.expect(dc.num_vertices > 0);
        try std.testing.expect(dc.num_indices > 0);
        total_tris += dc.num_tris;
        total_verts += dc.num_vertices;
        total_indices += dc.num_indices;
    }

    std.debug.print(
        "\n[labelle-spine] spineboy walk frame: {d} drawMesh call(s), {d} vertices, {d} indices, {d} triangles\n",
        .{ game.draw_calls.items.len, total_verts, total_indices, total_tris },
    );

    // spineboy-ess is region-attachment based: each visible slot is a quad
    // (4 verts / 6 indices / 2 tris). ~18 slots → ~36 tris. Assert a generous
    // band so a spine-runtime revision doesn't make this brittle.
    try std.testing.expect(game.draw_calls.items.len >= 1);
    try std.testing.expect(total_tris >= 20 and total_tris <= 120);
    try std.testing.expectEqual(total_tris * 3, total_indices);
}
