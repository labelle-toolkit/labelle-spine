# labelle-spine

**Bring-Your-Own-Spine skeletal-animation binding for the [labelle toolkit](../CLAUDE.md).**

A labelle-engine plugin (named `spine`) that renders [Esoteric Software
Spine](https://esotericsoftware.com/) skeletons through the engine's render-mesh
seam (`game.drawMesh`, labelle-engine#660 / labelle-gfx#290 Stage 5). This
package is **only the glue** — it hand-rolls the spine-c FFI, drives the
per-frame update/render loop, and forwards every Spine `RenderCommand` to the
engine's textured-mesh primitive.

Integration is fully duck-typed (`game: anytype`), so this package depends on
**`labelle-core`** (for `BlendMode`, `Saveable` and `TextureId`) and **not** on labelle-engine.

## Bring Your Own (license + assets + runtime)

Spine is commercial software with a
[Spine Runtimes License](https://esotericsoftware.com/spine-runtimes-license) —
you may only use the runtime if you (or your organisation) hold a valid Spine
license. Because of that, this package **vendors nothing**:

1. **Spine runtime sources** — clone
   [`EsotericSoftware/spine-runtimes`](https://github.com/EsotericSoftware/spine-runtimes)
   yourself and point the build at it. `labelle-spine` compiles the `spine-cpp`
   + `spine-c` C++ sources into *your* game binary via `addSpineSources`.
2. **Your skeleton/atlas/texture assets** — exported from the Spine editor under
   your license. They are referenced by path from the `SpineSkeleton` component.

Neither the runtime nor any assets are committed to this repo.

## Wiring it up

### `build.zig`

```zig
const spine_dep = b.dependency("labelle_spine", .{ .target = target, .optimize = optimize });

// Give your game exe the plugin module…
exe.root_module.addImport("labelle_spine", spine_dep.module("labelle_spine"));

// …and compile the BYO spine runtime straight into it. The path is a checkout
// of EsotericSoftware/spine-runtimes (absolute, or relative to your build cwd).
const spine_build = @import("labelle_spine"); // the package's build.zig
spine_build.addSpineSources(b, exe.root_module, "third_party/spine-runtimes");
```

`addSpineSources` signature:

```zig
pub fn addSpineSources(
    b: *std.Build,
    mod: *std.Build.Module,        // your exe/lib's root_module
    spine_runtimes_path: []const u8, // checkout of EsotericSoftware/spine-runtimes
) void
```

It adds the four spine include dirs, compiles every `.cpp` under
`spine-cpp/src/spine`, `spine-c/src`, and `spine-c/src/generated` with
`-std=c++11 -fno-exceptions -fno-rtti`, and sets `mod.link_libcpp = true`.

### Scene / code

Attach a `SpineSkeleton` component to any entity:

```zig
game.ecs_backend.addComponent(entity, spine.SpineSkeleton{
    .skeleton_path = "assets/spineboy-ess.skel", // .skel (binary) or .json
    .atlas_path    = "assets/spineboy-pma.atlas",
    .texture_path  = "assets/spineboy-pma.png",   // the atlas page image
    .animation     = "walk",
    .loop          = true,
    .scale         = 0.5,
});
```

The engine calls `spine.Systems.renderMeshes(game)` each frame in the render
phase (via the plugin's `Systems` decl). On first sight of an entity it lazily
loads the skeleton, uploads the atlas page, and starts the animation; every
frame after it advances the animation by the frame delta and submits the meshes.

## The `game` API it expects (duck-typed)

`renderMeshes(game)` requires the game to expose:

| Member | Purpose |
|--------|---------|
| `ecs_backend.view(includes, excludes)` + `ecs_backend.getComponent(e, T)` | iterate `SpineSkeleton` entities |
| `drawMesh(tex_id: core.TextureId, positions: []const f32, uvs: []const f32, colors: []const u32, indices: []const u16, blend: core.BlendMode)` | the render-mesh seam (labelle-engine#660) |
| `loadTextureFromMemory(file_type: [:0]const u8, data: []const u8) !core.TextureId` | upload the atlas PNG from memory, return its texture id |
| `frameDuration() f32` **or** a `dt: f32` field *(optional)* | per-frame delta; falls back to `1/60` s |

The texture id is labelle-core's typed `TextureId`, the engine's public
texture handle since labelle-engine 8.0 (labelle-gfx#328), so this plugin needs
labelle-core >= 4.0.0 and labelle-engine >= 8.0.0.

Colors are forwarded **verbatim** from Spine (RGBA8, one `u32` per vertex); a
backend that needs a different byte order converts internally. Only **single-page**
atlases are supported today (the whole skeleton draws with one texture id).

## Testing

```bash
zig build test   # fake game + real spineboy, no GPU
```

The validation test (`tests/spine_test.zig`) builds a fake game that records
`drawMesh` calls and stubs `loadTexture`, loads a real spineboy skeleton, and
asserts `renderMeshes` produces plausible geometry (spineboy `walk` ≈ 36
triangles). Point it at your own runtime/assets with:

```bash
zig build test -Dspine_runtimes=/path/to/spine-runtimes \
               -Dspine_assets=/path/to/spineboy/export
```

## License

The `labelle-spine` glue code is part of the labelle-toolkit. The **Spine
Runtimes** you compile in and the **assets** you ship are governed by your Spine
license — see <https://esotericsoftware.com/spine-runtimes-license>.
