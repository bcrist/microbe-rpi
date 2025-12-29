pub fn build(b: *std.Build) void {
    _ = microbe.add_firmware(b, .{
        .name = "example",
        .chip = microbe.rp2040(microbe.zd25q80c_div2),
        .sections = microbe.default_rp2040_sections(.{}),
        .root_source_file = b.path("main.zig"),
        .version = std.SemanticVersion.parse(zon.version) catch @panic("Invalid version in build.zig.zon"),
        .stack_trace_mode = .cdif,
        .cdif = .{
            .install_cdif = true,
            .install_stats = true,
        },
        .install_elf = true,
        .install_bin = true,
        .install_uf2 = true,
        .install_linkerscript = true,
        .install_config_module = true,
    });
}

const zon = @import("build.zig.zon");
const microbe = @import("microbe_rpi");
const std = @import("std");
