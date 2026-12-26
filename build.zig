pub const Chip = core.Chip;
pub const Core = core.Core;
pub const Section = core.Section;
pub const Memory_Region = core.Memory_Region;
pub const Frequency = core.Frequency;
pub const Stack_Trace_Mode = core.Stack_Trace_Mode;
pub const CDIF_Options = core.CDIF_Options;

pub const Flash_Options = struct {
    size_kibytes: u32,

    /// clock_div must be even and >= 2.
    /// The max clk_sys will be clock_div * max_frequency.hz()
    clock_div: u8,

    /// You may want to adjust this based on the speed noted in your QSPI memory's datasheet.
    /// Most 25Qxx style chips will support 50 MHz or more.
    max_frequency: Frequency,

    // These are used by the default boot2 implementation to set up XIP mode:
    xip_mode_bits: u8,
    xip_wait_cycles: u8,
    has_volatile_status_reg: bool,
    has_write_status_reg_1: bool,
    quad_enable_bit: u8,
    expected_boot2_checksum: ?u32 = null,
};

pub const zd25q80c = Flash_Options{
    .size_kibytes = 1024,
    .clock_div = 4,
    .max_frequency = .init_mhz(50),
    .xip_mode_bits = 0xA0,
    .xip_wait_cycles = 4,
    .has_volatile_status_reg = true,
    .has_write_status_reg_1 = true,
    .quad_enable_bit = 9,
};

/// Max clk_sys of 100MHz, but lower latency for XIP loads than zd25q80c (clock_div == 4)
pub const zd25q80c_div2 = f: {
    var options = zd25q80c;
    options.clock_div = 2;
    break :f options;
};

pub const zd25q16c = f: {
    var options = zd25q80c;
    options.size_kibytes = 2048;
    options.clock_div = 2;
    options.max_frequency = .init_mhz(86);
    options.expected_boot2_checksum = 0x9252DB9A; // valid for zig 0.16 and 0.17
    break :f options;
};

pub const zd25q32c = f: {
    var options = zd25q16c;
    options.size_kibytes = 4096;
    break :f options;
};

pub const zd25q64c = f: {
    var options = zd25q16c;
    options.size_kibytes = 8192;
    break :f options;
};

pub const rp2354_flash = Flash_Options{
    .size_kibytes = 2048,

    // TODO the rest of this is unknown, but RP2350 bootloader should set up the QSPI correctly for us
    .clock_div = 4,
    .max_frequency = .init_mhz(100),
    .xip_mode_bits = 0xA0,
    .xip_wait_cycles = 4,
    .has_volatile_status_reg = true,
    .has_write_status_reg_1 = true,
    .quad_enable_bit = 9,
};

pub fn rp2040(comptime options: Flash_Options) Chip {
    return .{
        .name = "RP2040",
        .core = Core.cortex_m0plus,
        .single_threaded = true, // not necessarily accurate, but ARMv6-M doesn't support LDREX/STREX, so "normal" multithreading isn't really possible.
        .memory_regions = comptime &.{
            Memory_Region.executable_rom("boot2_flash", 0x10000000, 0x100),
            Memory_Region.main_flash(0x10000100, options.size_kibytes * 1024 - 0x100),
            Memory_Region.main_ram(0x20000000, 256 * 1024),
            Memory_Region.executable_ram("xip_cache", 0x15000000, 16 * 1024),
            Memory_Region.executable_ram("sram4", 0x20040000, 4 * 1024),
            Memory_Region.executable_ram("sram5", 0x20041000, 4 * 1024),
            Memory_Region.executable_ram("usb_dpram", 0x50100000, 4 * 1024),
        },
        .entry_point = "_boot2",
        .extra_config = comptime &.{
            .{ .name = "flash_clock_div", .value = std.fmt.comptimePrint("{}", .{options.clock_div}) },
            .{ .name = "max_flash_frequency_hz", .value = std.fmt.comptimePrint("{}", .{options.max_frequency.hz()}) },
            .{ .name = "xip_mode_bits", .value = std.fmt.comptimePrint("0x{X}", .{options.xip_mode_bits}) },
            .{ .name = "xip_wait_cycles", .value = std.fmt.comptimePrint("{}", .{options.xip_wait_cycles}) },
            .{ .name = "flash_has_volatile_status_reg", .value = std.fmt.comptimePrint("{}", .{options.has_volatile_status_reg}) },
            .{ .name = "flash_has_write_status_reg_1", .value = std.fmt.comptimePrint("{}", .{options.has_write_status_reg_1}) },
            .{ .name = "flash_quad_enable_bit", .value = std.fmt.comptimePrint("{}", .{options.quad_enable_bit}) },
            .{ .name = "expected_boot2_checksum", .value = std.fmt.comptimePrint("{}", .{options.expected_boot2_checksum orelse 0}) },
        },
    };
}

pub fn rp2350a(comptime options: Flash_Options) Chip {
    return rp2350("RP2350A", options);
}

pub fn rp2350b(comptime options: Flash_Options) Chip {
    return rp2350("RP2350B", options);
}

pub const rp2354a = rp2350a(rp2354_flash);
pub const rp2354b = rp2350b(rp2354_flash);

fn rp2350(comptime name: []const u8, comptime options: Flash_Options) Chip {
    return .{
        .name = name,
        .core = Core.cortex_m33fpu,
        .single_threaded = false,
        .memory_regions = comptime &.{
            Memory_Region.main_flash(0x10000000, options.size_kibytes * 1024),
            Memory_Region.main_ram(0x20000000, 512 * 1024),
            Memory_Region.executable_ram("xip_cache", 0x10000000 + options.size_kibytes * 1024, 0x4000000 - options.size_kibytes * 1024),
            Memory_Region.executable_ram("sram8", 0x20080000, 4 * 1024),
            Memory_Region.executable_ram("sram9", 0x20081000, 4 * 1024),
            Memory_Region.ram("boot_ram", 0x400e0000, 1024),
            Memory_Region.ram("usb_dpram", 0x50100000, 4 * 1024),
        },
        .extra_config = comptime &.{
            .{ .name = "flash_clock_div", .value = std.fmt.comptimePrint("{}", .{options.clock_div}) },
            .{ .name = "max_flash_frequency_hz", .value = std.fmt.comptimePrint("{}", .{options.max_frequency.hz()}) },
            .{ .name = "xip_mode_bits", .value = std.fmt.comptimePrint("0x{X}", .{options.xip_mode_bits}) },
            .{ .name = "xip_wait_cycles", .value = std.fmt.comptimePrint("{}", .{options.xip_wait_cycles}) },
            .{ .name = "flash_has_volatile_status_reg", .value = std.fmt.comptimePrint("{}", .{options.has_volatile_status_reg}) },
            .{ .name = "flash_has_write_status_reg_1", .value = std.fmt.comptimePrint("{}", .{options.has_write_status_reg_1}) },
            .{ .name = "flash_quad_enable_bit", .value = std.fmt.comptimePrint("{}", .{options.quad_enable_bit}) },
        },
    };
}

const default_arm_ehabi_unwind_sections = [_]Section{
    Section.default_arm_extab_section(),
    Section.default_arm_exidx_section(),
};

pub const Section_Options = struct {
    include_arm_ehabi_unwind_sections: bool = false,
};
pub fn default_rp2040_sections(comptime options: Section_Options) []const Section {
    const flash_sections = comptime [_]Section{
        boot2_section(),
        Section.keep_rom_section("core0_vt", "flash"),
        cdif_header_section(),
        Section.keep_rom_section("core1_vt", "flash"),
        boot3_section(),
        Section.default_text_section(),
        Section.default_rodata_section(),
        Section.default_data_section(),
    };

    const ram_sections = comptime [_]Section{
        Section.stack_section("core0_stack", "sram4", 0),
        Section.stack_section("core1_stack", "sram5", 0), // Note the first 256 bytes of SRAM5 are also used for the stage2 bootloader
        Section.default_bss_section(),
        Section.default_udata_section(),
        Section.default_heap_section(),
    };

    const combined = comptime if (options.include_arm_ehabi_unwind_sections)
        flash_sections ++ default_arm_ehabi_unwind_sections ++ ram_sections
    else
        flash_sections ++ ram_sections;

    return &combined;
}

pub fn default_rp2350_sections(comptime options: Section_Options) []const Section {
    const flash_sections = comptime [_]Section{
        Section.keep_rom_section("core0_vt", "flash"),
        cdif_header_section(),
        Section.keep_rom_section("core1_vt", "flash"),
        boot3_section(),
        Section.default_text_section(),
        Section.default_rodata_section(),
        Section.default_data_section(),
    };

    const ram_sections = comptime [_]Section{
        Section.stack_section("core0_stack", "sram8", 0),
        Section.stack_section("core1_stack", "sram9", 0),
        Section.default_bss_section(),
        Section.default_udata_section(),
        Section.default_heap_section(),
    };

    const combined = comptime if (options.include_arm_ehabi_unwind_sections)
        flash_sections ++ default_arm_ehabi_unwind_sections ++ ram_sections
    else
        flash_sections ++ ram_sections;

    return &combined;
}

pub fn cdif_header_section() Section {
    return .{
        .name = "cdif_header",
        .contents = &.{
            \\cdif_header = .;
            \\    . = cdif_header + 16;
        },
        .rom_region = "flash",
        .rom_address = 0x100001F0,
    };
}

pub fn boot2_section() Section {
    return .{
        .name = "boot2",
        .contents = &.{
            \\KEEP(*(.boot2_entry))
            \\    KEEP(*(.boot2))
            \\    FILL(0xFFFFFFFF);
            \\    . = _boot2_start + 0xFC;
            \\    KEEP(*(.boot2_checksum))
            \\    . = _boot2_start + 0x100;
        },
        .rom_region = "boot2_flash",
        .ram_region = "sram5",
        .ram_address = 0x20041F00,
        .skip_init = true,
    };
}

pub fn boot3_section() Section {
    return .{
        .name = "boot3",
        .contents = &.{
            \\PROVIDE(_boot3 = .);
            \\    KEEP(*(.boot3_entry))
            \\    KEEP(*(.boot3))
        },
        .rom_region = "flash",
    };
}

pub const Firmware_Options = struct {
    name: []const u8,
    chip: Chip,
    sections: []const Section,
    root_source_file: std.Build.LazyPath,
    imports: []const std.Build.Module.Import = &.{},
    version: ?std.SemanticVersion = null,
    optimize: ?Optimize = .small,
    runtime_resource_validation: ?bool = null,
    breakpoint_on_panic: ?bool = null,
    max_rss: usize = 0,
    use_llvm: ?bool = null,
    use_lld: ?bool = null,
    error_tracing: ?bool = false,
    strip: ?bool = false, // copying to bin/uf2 will automatically strip; the only reason we want the ELF is for debug info & symbols, even when optimizing for size
    zig_lib_dir: ?std.Build.LazyPath = null,
    cdif: ?CDIF_Options = null,
    stack_trace_mode: Stack_Trace_Mode = .none,
    boot2_name: ?[]const u8 = null,
    boot2_source_file: ?std.Build.LazyPath = null,
    boot2_optimize: Optimize = .small, // typically anything else won't fit
    uf2_extra: []const Bin_To_UF2_Options = &.{},
    uf2_secure: bool = true,
    install_elf: bool = false,
    install_bin: bool = false,
    install_uf2: bool = true,
    install_linkerscript: bool = false,
    install_config_module: bool = false,
};
pub const Firmware_Result = struct {
    root_module: *std.Build.Module,
    boot2_module: ?*std.Build.Module,
    microbe_module: *std.Build.Module,
    chip_module: *std.Build.Module,
    config_module: *std.Build.Module,
    boot2: *std.Build.Step.Compile,
    compile: *std.Build.Step.Compile,
    output_elf: std.Build.LazyPath,
    output_bin: std.Build.LazyPath,
    output_uf2: std.Build.LazyPath,
};
pub fn add_firmware(b: *std.Build, options: Firmware_Options) Firmware_Result {
    const target = b.resolveTargetQuery(options.chip.core.target);
    const optimize = options.optimize orelse b.standardOptimizeOption(.{});
    const is_debug = optimize == .debug;
    const is_arm = target.result.cpu.arch.isThumb() or target.result.cpu.arch.isArm();
    const is_rp2040 = target.result.cpu.model == &std.Target.arm.cpu.cortex_m0plus;

    const elf_basename = if (options.version) |version| b.fmt("{s}-{f}.elf", .{ options.name, version }) else b.fmt("{s}.elf", .{options.name});
    const bin_basename = if (options.version) |version| b.fmt("{s}-{f}.bin", .{ options.name, version }) else b.fmt("{s}.bin", .{options.name});
    const uf2_basename = if (options.version) |version| b.fmt("{s}-{f}.uf2", .{ options.name, version }) else b.fmt("{s}.uf2", .{options.name});

    const microbe_dep = b.dependencyFromBuildZig(@This(), .{});
    const core_dep = microbe_dep.builder.dependency("microbe_core", .{});

    const generate_linkerscript_exe = core_dep.artifact("generate_linkerscript");
    const generate_linkerscript = b.addRunArtifact(generate_linkerscript_exe);
    generate_linkerscript.addArg("-o");
    const linkerscript = generate_linkerscript.addOutputFileArg("linkerscript.ld");
    core.add_chip_and_section_args(generate_linkerscript, options.chip, options.sections);
    if (options.install_linkerscript) {
        b.getInstallStep().dependOn(&b.addInstallFile(linkerscript, "linkerscript.ld").step);
    }

    const generate_config_exe = core_dep.artifact("generate_config");
    const generate_config = b.addRunArtifact(generate_config_exe);
    generate_config.addArg("-o");
    const config_module_path = generate_config.addOutputFileArg("config.zig");
    core.add_chip_and_section_args(generate_config, options.chip, options.sections);
    generate_config.addArg("--name");
    generate_config.addArg(options.name);
    if (options.runtime_resource_validation orelse is_debug) {
        generate_config.addArg("--runtime-resource-validation");
    }
    if (options.breakpoint_on_panic orelse is_debug) {
        generate_config.addArg("--breakpoint-on-panic");
    }
    if (options.version) |version| {
        generate_config.addArg("--version");
        generate_config.addArg(b.fmt("{f}", .{version}));
    }
    if (options.cdif) |_| {
        generate_config.addArg("--cdif");
    }
    generate_config.addArg("--stack-tracing");
    generate_config.addArg(@tagName(options.stack_trace_mode));

    if (options.stack_trace_mode == .cdif and options.cdif == null) {
        @panic("Stack trace mode is configured as CDIF, but CDIF options were not configured");
    }

    const config_module = b.createModule(.{
        .root_source_file = config_module_path,
    });
    if (options.install_config_module) {
        b.getInstallStep().dependOn(&b.addInstallFile(config_module_path, "config.zig").step);
    }

    const microbe_module = b.createModule(.{
        .root_source_file = core_dep.path("src/microbe.zig"),
    });

    const chip_module_path = b.fmt("src/{s}.zig", .{options.chip.name});
    _ = std.ascii.lowerString(chip_module_path, chip_module_path);
    const chip_module = b.createModule(.{
        .root_source_file = microbe_dep.path(chip_module_path),
    });

    config_module.addImport("chip", chip_module);
    config_module.addImport("microbe", microbe_module);

    microbe_module.addImport("chip", chip_module);
    microbe_module.addImport("config", config_module);

    chip_module.addImport("microbe", microbe_module);
    chip_module.addImport("config", config_module);
    chip_module.addImport("chip", chip_module);

    const boot2 = if (is_rp2040) b.addObject(.{
        .name = options.boot2_name orelse b.fmt("{s}_boot2", .{options.name}),
        .root_module = b.createModule(.{
            .root_source_file = options.boot2_source_file orelse microbe_dep.path("src/rp2040/boot2/default.zig"),
            .target = target,
            .optimize = options.boot2_optimize,
            .single_threaded = true,
            .omit_frame_pointer = true,
            .error_tracing = false,
            .strip = true,
            .imports = &.{
                .{ .name = "microbe", .module = microbe_module },
                .{ .name = "config", .module = config_module },
                .{ .name = "chip", .module = chip_module },
            },
        }),
    }) else null;

    var exe = b.addExecutable(.{
        .name = options.name,
        .root_module = b.createModule(.{
            .root_source_file = options.root_source_file,
            .target = target,
            .optimize = optimize,
            .single_threaded = options.chip.single_threaded,
            .omit_frame_pointer = options.stack_trace_mode != .fp,
            .error_tracing = options.error_tracing,
            .strip = options.strip,
            .imports = &.{
                .{ .name = "microbe", .module = microbe_module },
                .{ .name = "config", .module = config_module },
                .{ .name = "chip", .module = chip_module },
            },
        }),
        .version = options.version,
        .linkage = .static,
        .max_rss = options.max_rss,
        .use_llvm = options.use_llvm,
        .use_lld = options.use_lld,
        .zig_lib_dir = options.zig_lib_dir,
    });
    exe.bundle_compiler_rt = options.chip.core.bundle_compiler_rt;
    exe.link_function_sections = true;
    exe.link_data_sections = true;
    exe.link_gc_sections = true;
    exe.setLinkerScript(linkerscript);
    if (boot2) |b2| exe.root_module.addObject(b2);
    exe.root_module.import_table.ensureUnusedCapacity(b.graph.arena, options.imports.len) catch @panic("OOM");
    for (options.imports) |dep| {
        exe.root_module.import_table.putAssumeCapacity(dep.name, dep.module);
    }

    const raw_bin = exe.addObjCopy(.{
        .format = .binary,
    });

    var bin: std.Build.LazyPath = raw_bin.getOutput();

    if (is_rp2040) {
        const boot2_checksum = b.addRunArtifact(microbe_dep.artifact("boot2_checksum"));
        boot2_checksum.addFileArg(bin);
        bin = boot2_checksum.addOutputFileArg(bin_basename);
    }

    if (options.cdif) |cdif_options| {
        const generate_cdif = b.addRunArtifact(core_dep.artifact("generate_cdif"));
        const cdif = core.add_cdif_args(b, generate_cdif, exe, options.stack_trace_mode, &.{
            .{ .name = "$core", .path = core_dep.path(".") },
            .{ .name = "$rpi", .path = microbe_dep.path(".") },
        }, cdif_options);

        const append_cdif = b.addRunArtifact(microbe_dep.artifact("append_cdif"));
        append_cdif.addFileArg(bin);
        bin = append_cdif.addOutputFileArg(bin_basename);
        append_cdif.addFileArg(cdif);

        for (options.sections) |section| {
            if (std.mem.eql(u8, section.name, "cdif_header")) {
                const addr = section.rom_address orelse @panic("Expected .cdif_header section to be defined with an absolute ROM address");
                append_cdif.addArg(b.fmt("0x{X}", .{addr - 0x10000000}));
                break;
            }
        } else @panic("Expected .cdif_header section to be defined");
    }

    const uf2 = add_bin_to_uf2(b, uf2_basename, std.mem.concat(b.graph.arena, Bin_To_UF2_Options, &.{
        &.{
            .{
                .path = bin,
                .base_address = 0x10000000,
                .granularity = if (is_rp2040) 4096 else 1,
                .family = if (is_rp2040)
                    .rp2040
                else if (!is_arm)
                    .rp2350_risc_v
                else if (options.uf2_secure)
                    .rp2350_arm_secure
                else
                    .rp2350_arm_nonsecure,
            },
        },
        options.uf2_extra,
    }) catch @panic("OOM"));

    if (options.install_elf) {
        b.getInstallStep().dependOn(&b.addInstallBinFile(exe.getEmittedBin(), elf_basename).step);
    }

    if (options.install_bin) {
        b.getInstallStep().dependOn(&b.addInstallBinFile(bin, bin_basename).step);
    }

    if (options.install_uf2) {
        b.getInstallStep().dependOn(&b.addInstallBinFile(uf2, uf2_basename).step);
    }

    return .{
        .root_module = exe.root_module,
        .boot2_module = if (boot2) |b2| b2.root_module else null,
        .microbe_module = microbe_module,
        .chip_module = chip_module,
        .config_module = config_module,
        .boot2 = boot2,
        .compile = exe,
        .output_elf = exe.getEmittedBin(),
        .output_bin = bin,
        .output_uf2 = uf2,
    };
}

pub const UF2_Family = union(enum) {
    rp2040,
    rp2350_arm_nonsecure,
    rp2350_arm_secure,
    rp2350_risc_v,
    rp_absolute,
    rp_data,
    custom: u32,
};
pub const Bin_To_UF2_Options = struct {
    path: std.Build.LazyPath,
    base_address: u32,
    granularity: u32 = 1,
    block_size: u9 = 256,
    family: UF2_Family,
};
pub fn add_bin_to_uf2(b: *std.Build, basename: []const u8, input_files: []const Bin_To_UF2_Options) std.Build.LazyPath {
    const microbe_dep = b.dependencyFromBuildZig(@This(), .{});
    const exe = microbe_dep.builder.dependency("microbe_core", .{}).artifact("bin_to_uf2");
    const run = b.addRunArtifact(exe);
    run.addArg("-o");
    const output_path = run.addOutputFileArg(basename);
    var last_block_size: ?usize = null;
    var last_family: ?UF2_Family = null;
    for (input_files) |f| {
        if (!std.meta.eql(last_family, f.family)) {
            const family_int: u32 = switch (f.family) {
                .rp2040 => 0xE48BFF56,
                .rp2350_arm_nonsecure => 0xE48BFF5B,
                .rp2350_arm_secure => 0xE48BFF59,
                .rp2350_risc_v => 0xE48BFF5A,
                .rp_absolute => 0xE48BFF57,
                .rp_data => 0xE48BFF58,
                .custom => |family| family,
            };
            run.addArg("--family");
            run.addArg(b.fmt("0x{X}", .{family_int}));
            last_family = f.family;
        }
        if (f.granularity > 1) {
            run.addArg("--granularity");
            run.addArg(b.fmt("{}", .{f.granularity}));
        }
        if (last_block_size == null or f.block_size != last_block_size.?) {
            run.addArg("--block-size");
            run.addArg(b.fmt("{}", .{f.block_size}));
            last_block_size = f.block_size;
        }
        if (f.base_address != 0) {
            run.addArg("-a");
            run.addArg(b.fmt("0x{X}", .{f.base_address}));
        }
        run.addFileArg(f.path);
    }
    return output_path;
}

pub fn build(b: *std.Build) void {
    const console_helper_dep = b.dependency("console_helper", .{});

    // Note: The modules created here shouldn't actually be used; they're only here for
    // building the tools defined here and to help ZLS out when working in this repository.
    // Platform specific microbe repositories will create their own versions of these modules
    // for each embedded firmware step.
    const core_dep = b.dependency("microbe_core", .{});
    const microbe_mod = b.createModule(.{ .root_source_file = core_dep.path("src/microbe.zig") });
    const placeholder_chip_mod = b.createModule(.{ .root_source_file = core_dep.path("template/chip.zig") });
    const placeholder_config_mod = b.createModule(.{ .root_source_file = core_dep.path("template/config.zig") });
    // const build_mod = b.createModule(.{ .root_source_file = core_dep.path("build/build.zig") });
    microbe_mod.addImport("chip", placeholder_chip_mod);
    microbe_mod.addImport("config", placeholder_config_mod);
    placeholder_chip_mod.addImport("microbe", microbe_mod);
    placeholder_chip_mod.addImport("config", placeholder_config_mod);
    placeholder_config_mod.addImport("chip", placeholder_chip_mod);

    const imports: []const std.Build.Module.Import = &.{
        // .{ .name = "build", .module = build_mod },
        .{ .name = "microbe", .module = microbe_mod },
    };

    const boot2_checksum_exe = b.addExecutable(.{
        .name = "boot2_checksum",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/boot2_checksum.zig"),
            .target = b.graph.host,
            .optimize = .safe,
            .imports = imports,
        }),
    });
    b.installArtifact(boot2_checksum_exe);

    const append_cdif_exe = b.addExecutable(.{
        .name = "append_cdif",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/append_cdif.zig"),
            .target = b.graph.host,
            .optimize = .safe,
            .imports = imports,
        }),
    });
    b.installArtifact(append_cdif_exe);

    const rp_common_mod = b.createModule(.{
        .root_source_file = b.path("src/rp_common.zig"),
    });

    const pioz_module = b.createModule(.{
        .root_source_file = b.path("tools/pioz.zig"),
        .target = b.graph.host,
        .optimize = .safe,
        .imports = &.{
            .{ .name = "rp_common", .module = rp_common_mod },
            .{ .name = "console", .module = console_helper_dep.module("console") },
        },
    });

    const pioz = b.addExecutable(.{
        .name = "pioz",
        .root_module = pioz_module,
    });
    b.installArtifact(pioz);

    const compile = b.addRunArtifact(pioz);
    compile.addArg("-i");
    compile.addFileArg(b.path("src/rp_common/jtag.pio"));
    compile.addArg("-o");
    const jtag_pio_module_path = compile.addOutputFileArg("pio_jtag.zig");
    _ = b.addModule("pio_jtag", .{
        .root_source_file = jtag_pio_module_path,
    });
    b.getInstallStep().dependOn(&b.addInstallFile(jtag_pio_module_path, "pio").step);

    const translate_c_dep = b.dependency("translate_c", .{
        .target = b.graph.host,
        .optimize = .safe,
    });

    const pioz_test_c_header: translate_c.Translator = .init(translate_c_dep, .{
        .name = "pioz_test_c_header",
        .c_source_file = b.path("test/pioz.h"),
        .target = b.graph.host,
        .optimize = .debug,
        .link_libc = false,
        .warnings = .@"error",
    });

    const pioz_test = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("test/pioz.zig"),
            .target = b.graph.host,
            .optimize = .Debug,
            .link_libc = true,
            .imports = &.{
                .{ .name = "pioz", .module = pioz_module },
                .{ .name = "c_header", .module = pioz_test_c_header.mod },
                .{ .name = "console", .module = console_helper_dep.module("console") },
            },
        }),
    });

    const run_tests = b.step("test", "run all tests");
    run_tests.dependOn(&b.addRunArtifact(pioz_test).step);
}

const Optimize = std.lang.Optimize;

const translate_c = @import("translate_c");
const core = @import("microbe_core");
const std = @import("std");
