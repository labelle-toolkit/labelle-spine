const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const core_mod = b.dependency("labelle_core", .{
        .target = target,
        .optimize = optimize,
    }).module("labelle-core");

    // ── Plugin module ────────────────────────────────────────────────────
    // The assembler requests the plugin's module by the convention name
    // `labelle_<pluginname>` = `labelle_spine`; register it under exactly that
    // spelling so type identity holds across the game build.
    const spine_mod = b.addModule("labelle_spine", .{
        .root_source_file = b.path("src/spine.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "labelle-core", .module = core_mod },
        },
    });

    // The validation test needs the BYO spine runtime + assets and enumerates
    // the runtime's source directories at configure time. Only wire it up when
    // labelle-spine is the root package: a game that merely depends on the
    // plugin must not have its configure fail on a checkout it never asked for.
    if (b.isRoot()) addValidationTest(b, target, optimize, spine_mod, core_mod);
}

// ── Self-contained validation test ───────────────────────────────────────────
// Proves the whole plugin path minus the real GPU: a fake game exposing
// `drawMesh`/`loadTextureFromMemory`/`ecs_backend`, driving a real spineboy
// skeleton through `Systems.renderMeshes`. Requires the BYO spine runtime +
// assets.
fn addValidationTest(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
    spine_mod: *std.Build.Module,
    core_mod: *std.Build.Module,
) void {
    const default_runtimes = "../spine-spike/spine-runtimes";
    const spine_runtimes = b.option(
        []const u8,
        "spine_runtimes",
        "Path to the spine-runtimes checkout (BYO). Default: " ++ default_runtimes,
    ) orelse default_runtimes;

    const default_assets = "../spine-spike/spine-runtimes/examples/spineboy/export";
    const assets_dir = b.option(
        []const u8,
        "spine_assets",
        "Directory holding spineboy-ess.skel / spineboy-pma.atlas / spineboy-pma.png (BYO). Default: " ++ default_assets,
    ) orelse default_assets;

    // BYO assets live outside the package, so they are cwd-relative LazyPaths
    // (like the runtime sources below). `addOptionPath` resolves them at make
    // time and re-runs the test when an asset changes; the test binary runs
    // from the same cwd, so a relative path resolves the same way there.
    const test_opts = b.addOptions();
    test_opts.addOptionPath("skel_path", b.graph.cwdRelativePath(b.pathJoin(&.{ assets_dir, "spineboy-ess.skel" })));
    test_opts.addOptionPath("atlas_path", b.graph.cwdRelativePath(b.pathJoin(&.{ assets_dir, "spineboy-pma.atlas" })));
    test_opts.addOptionPath("png_path", b.graph.cwdRelativePath(b.pathJoin(&.{ assets_dir, "spineboy-pma.png" })));

    const test_mod = b.createModule(.{
        .root_source_file = b.path("tests/spine_test.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "labelle_spine", .module = spine_mod },
            .{ .name = "labelle-core", .module = core_mod },
            .{ .name = "build_options", .module = test_opts.createModule() },
        },
    });
    // Compile the BYO spine runtime straight into the test artifact.
    addSpineSources(b, test_mod, spine_runtimes);

    const unit_tests = b.addTest(.{ .root_module = test_mod });
    const run_unit_tests = b.addRunArtifact(unit_tests);

    const test_step = b.step("test", "Run the labelle-spine validation test (fake game + real spineboy)");
    test_step.dependOn(&run_unit_tests.step);
}

// ── BYO Spine runtime compile helper ─────────────────────────────────────────
//
// The consumer calls this to compile spine-cpp + spine-c into their own build.
// `spine_runtimes_path` is a filesystem path (absolute or cwd-relative) to a
// checkout of https://github.com/EsotericSoftware/spine-runtimes.
//
// It compiles spine-cpp's `src/spine/*.cpp` plus the spine-c C-API layer
// (`spine-c/src/*.cpp` + `spine-c/src/generated/*.cpp`) with the flags from
// spine's flags.cmake, and adds the four include dirs. The module must link the
// C++ stdlib — this helper sets `link_libcpp = true` for you.

const spine_subdirs = [_][]const u8{
    "spine-cpp/src/spine",
    "spine-c/src",
    "spine-c/src/generated",
};

pub fn addSpineSources(
    b: *std.Build,
    mod: *std.Build.Module,
    spine_runtimes_path: []const u8,
) void {
    mod.link_libcpp = true;

    // Out-of-tree BYO sources → cwd-relative LazyPaths (b.path() would reject the
    // `..` package-root escape).
    const graph = b.graph;
    const inc = [_][]const u8{
        "spine-cpp/include",
        "spine-c/include",
        "spine-c/src",
        "spine-c/src/generated",
    };
    for (inc) |sub| {
        mod.addIncludePath(graph.cwdRelativePath(b.pathJoin(&.{ spine_runtimes_path, sub })));
    }

    mod.addCSourceFiles(.{
        .root = graph.cwdRelativePath(spine_runtimes_path),
        .files = collectSpineCpp(b, spine_runtimes_path),
        .flags = &.{ "-std=c++11", "-fno-exceptions", "-fno-rtti" },
    });
}

/// Enumerate every spine `.cpp` TU (paths relative to `spine_runtimes_path`).
///
/// This reads the filesystem at configure time, so each scanned directory is
/// declared as a configure dependency: adding or removing a `.cpp` (e.g. on a
/// spine-runtimes update) re-runs `build()` instead of reusing a stale list.
fn collectSpineCpp(b: *std.Build, spine_runtimes_path: []const u8) [][]const u8 {
    const io = b.graph.io;
    var files: std.ArrayList([]const u8) = .empty;
    for (spine_subdirs) |sub| {
        const dir_path = b.pathJoin(&.{ spine_runtimes_path, sub });
        var dir = std.Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch
            std.debug.panic("labelle-spine: cannot open {s} (is spine_runtimes_path correct?)", .{dir_path});
        defer dir.close(io);
        b.dependOnDirectoryContents(b.graph.cwdRelativePath(dir_path));
        var iter = dir.iterate();
        while (iter.next(io) catch null) |entry| {
            if (entry.kind != .file) continue;
            if (!std.mem.endsWith(u8, entry.name, ".cpp")) continue;
            files.append(b.allocator, b.pathJoin(&.{ sub, entry.name })) catch @panic("oom");
        }
    }
    return files.toOwnedSlice(b.allocator) catch @panic("oom");
}
