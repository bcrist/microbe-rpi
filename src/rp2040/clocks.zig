pub const Config = struct {
    rosc: ?union(enum) {
        // This will not be very accurate, depends heavily on process/voltage/temperature
        frequency: microbe.Frequency,
        manual: rosc.Params,
    } = null,

    xosc: ?struct {
        /// Depends on crystal; typically 12 MHz for compatibility with USB boot ROM
        frequency: microbe.Frequency = .init_mhz(12),
        startup_delay_cycles: comptime_int = 50_000,
    } = null,

    sys_pll: ?PLL_Config = null,
    usb_pll: ?PLL_Config = null,

    gpin: [2]?struct {
        pad: Pad_ID,
        invert: bool,
        hysteresis: bool,
        maintenance: reg_types.io.Pin_Maintenance,
        frequency: microbe.Frequency,
    } = .{ null, null },

    ref: struct {
        source: ?enum {
            rosc,
            xosc,
            usb_pll,
            gpin0,
            gpin1,
        },
        frequency: ?microbe.Frequency,
    } = .{ .source = null, .frequency = null },

    sys: struct {
        source: ?enum {
            ref,
            sys_pll,
            usb_pll,
            rosc,
            xosc,
            gpin0,
            gpin1,
        },
        frequency: ?microbe.Frequency,
    } = .{ .source = null, .frequency = null },

    microtick: struct {
        source: enum {
            ref,
        } = .ref,
        frequency: microbe.Frequency,
    } = .{ .frequency = .init_mhz(1) },

    tick: ?struct {
        source: enum {
            sys,
            microtick,
        } = .microtick,
        frequency: microbe.Frequency,
    } = .{ .frequency = .init_hz(100) },

    gpout: [4]?struct {
        pad: Pad_ID,
        source: enum {
            sys_pll,
            usb_pll,
            rosc,
            xosc,
            gpin0,
            gpin1,
            ref,
            sys,
            usb,
            adc,
            rtc,
        },
        frequency: ?microbe.Frequency = null,
        invert: bool = false,
        slew: reg_types.io.Slew_Rate,
        strength: reg_types.io.Drive_Strength,
    } = .{ null, null, null, null },

    /// a.k.a. clk_peri
    uart_spi: ?struct {
        source: enum {
            sys,
            sys_pll,
            usb_pll,
            rosc,
            xosc,
            gpin0,
            gpin1,
        } = .sys,
    } = null,

    usb: ?struct {
        source: ?USB_ADC_RTC_Source = null,
        frequency: microbe.Frequency = .init_mhz(48),
    } = null,

    adc: ?struct {
        source: ?USB_ADC_RTC_Source = null,
        frequency: microbe.Frequency = .init_mhz(48),
    } = null,

    rtc: ?struct {
        source: USB_ADC_RTC_Source,
        frequency: microbe.Frequency,
    } = null,

    // TODO sys clock resuscitation config
    // TODO watchdog timeout config
};

pub const USB_ADC_RTC_Source = enum {
    sys_pll,
    usb_pll,
    rosc,
    xosc,
    gpin0,
    gpin1,
};

pub const Generic_Source = enum {
    sys_pll,
    usb_pll,
    rosc,
    xosc,
    gpin0,
    gpin1,
    ref,
    sys,
    usb,
    adc,
    rtc,
    microtick,

    pub fn get_frequency_from_config(comptime self: Generic_Source, comptime parsed: Parsed_Config) microbe.Frequency {
        return switch (self) {
            .sys_pll => parsed.sys_pll.frequency,
            .usb_pll => parsed.usb_pll.frequency,
            .rosc => parsed.rosc.frequency,
            .xosc => parsed.xosc.frequency,
            .gpin0 => parsed.gpin[0].frequency,
            .gpin1 => parsed.gpin[1].frequency,
            .ref => parsed.ref.frequency,
            .sys => parsed.sys.frequency,
            .usb => parsed.usb.frequency,
            .adc => parsed.adc.frequency,
            .rtc => parsed.rtc.frequency,
            .microtick => parsed.microtick.frequency,
        };
    }
};

pub const Generic_Clock_Generator_Config = struct {
    source: Generic_Source,
    divisor_256ths: comptime_int,
    frequency: microbe.Frequency,

    pub fn init(comptime source: Generic_Source, comptime target_frequency: microbe.Frequency, comptime fractional_divisor: bool, comptime parsed: Parsed_Config) Generic_Clock_Generator_Config {
        const source_frequency = source.get_frequency_from_config(parsed);
        if (source_frequency == .dc) {
            @compileError("Source clock is disabled");
        }

        var divisor_256ths = source_frequency.mul_div_freq(256, target_frequency);
        if (fractional_divisor) {
            if (divisor_256ths < 0x180) {
                divisor_256ths = 0x100;
            } else if (divisor_256ths < 0x200) {
                divisor_256ths = 0x200;
            } else if (divisor_256ths > 0xFFFF_FFFF) {
                divisor_256ths = 0xFFFF_FFFF;
            }
        } else if (divisor_256ths < 0x180) {
            divisor_256ths = 0x100;
        } else if (divisor_256ths < 0x280) {
            divisor_256ths = 0x200;
        } else {
            divisor_256ths = 0x300;
        }
        const frequency = source_frequency.mul_div(256, divisor_256ths);
        if (frequency != target_frequency) {
            @compileError(std.fmt.comptimePrint("Cannot achieve clock generator target frequency {}; closest possible is {}", .{
                target_frequency,
                frequency,
            }));
        }

        return .{
            .source = source,
            .divisor_256ths = divisor_256ths,
            .frequency = frequency,
        };
    }

    pub fn integer_divisor(comptime self: Generic_Clock_Generator_Config) reg_types.clk.Div123 {
        return switch (self.divisor_256ths) {
            0x100 => .none,
            0x200 => .div2,
            0x300 => .div3,
            else => unreachable,
        };
    }

    pub fn is_fractional_divisor(self: Generic_Clock_Generator_Config) bool {
        return (self.divisor_256ths & 0xFF) != 0;
    }

    pub fn should_use_duty_cycle_correction(self: Generic_Clock_Generator_Config) bool {
        return self.divisor_256ths >= 0x300 and !self.is_fractional_divisor();
    }

    pub const default: Generic_Clock_Generator_Config = .{
        .source = .rosc,
        .divisor_256ths = 256,
        .frequency = .dc,
    };
};

pub const Parsed_Config = struct {
    xosc: struct {
        /// Depends on crystal; typically 12 MHz for compatibility with USB boot ROM
        frequency: microbe.Frequency,
        startup_delay_cycles: comptime_int = 50_000,
    },
    rosc: struct {
        frequency: microbe.Frequency,
        params: rosc.Params,
    },
    sys_pll: Parsed_PLL_Config,
    usb_pll: Parsed_PLL_Config,
    gpin: [2]struct {
        pad: Pad_ID,
        invert: bool,
        hysteresis: bool,
        maintenance: reg_types.io.Pin_Maintenance,
        frequency: microbe.Frequency,
    },
    ref: Generic_Clock_Generator_Config,
    sys: Generic_Clock_Generator_Config,
    microtick: struct {
        source: Generic_Source,
        frequency: microbe.Frequency,
        watchdog_cycles: comptime_int,
    },
    tick: struct {
        source: Generic_Source,
        frequency: microbe.Frequency,
        reload_value: comptime_int,
    },
    uart_spi: Generic_Clock_Generator_Config,
    usb: Generic_Clock_Generator_Config,
    adc: Generic_Clock_Generator_Config,
    rtc: Generic_Clock_Generator_Config,
    gpout: [4]struct {
        pad: Pad_ID,
        invert: bool,
        slew: reg_types.io.Slew_Rate,
        strength: reg_types.io.Drive_Strength,
        generator: Generic_Clock_Generator_Config,
    },
};

pub fn get_config() Parsed_Config {
    return comptime if (@hasDecl(root, "clocks")) parse_config(root.clocks) else reset_config;
}

pub const reset_config = parse_config(.{
    .rosc = .{ .manual = .default },
});

pub fn parse_config(comptime config: Config) Parsed_Config {
    return comptime done: {
        var parsed = Parsed_Config{
            .rosc = .{
                .frequency = .dc,
                .params = .default,
            },
            .xosc = .{
                .frequency = .dc,
            },
            .sys_pll = Parsed_PLL_Config.disabled,
            .usb_pll = Parsed_PLL_Config.disabled,
            .gpin = .{
                .{
                    .pad = .GPIO20,
                    .frequency = .dc,
                    .invert = false,
                    .hysteresis = true,
                    .maintenance = .float,
                },
                .{
                    .pad = .GPIO22,
                    .frequency = .dc,
                    .invert = false,
                    .hysteresis = true,
                    .maintenance = .float,
                },
            },
            .ref = Generic_Clock_Generator_Config.default,
            .sys = Generic_Clock_Generator_Config.default,
            .uart_spi = Generic_Clock_Generator_Config.default,
            .usb = Generic_Clock_Generator_Config.default,
            .adc = Generic_Clock_Generator_Config.default,
            .rtc = Generic_Clock_Generator_Config.default,
            .microtick = .{
                .source = .ref,
                .frequency = .dc,
                .watchdog_cycles = 0,
            },
            .tick = .{
                .source = .ref,
                .frequency = .dc,
                .reload_value = 0,
            },
            .gpout = .{
                .{
                    .pad = .GPIO21,
                    .invert = false,
                    .slew = .slow,
                    .strength = .@"2mA",
                    .generator = .{
                        .source = .ref,
                        .divisor_256ths = 256,
                        .frequency = .dc,
                    },
                },
                .{
                    .pad = .GPIO23,
                    .invert = false,
                    .slew = .slow,
                    .strength = .@"2mA",
                    .generator = .{
                        .source = .ref,
                        .divisor_256ths = 256,
                        .frequency = .dc,
                    },
                },
                .{
                    .pad = .GPIO24,
                    .invert = false,
                    .slew = .slow,
                    .strength = .@"2mA",
                    .generator = .{
                        .source = .ref,
                        .divisor_256ths = 256,
                        .frequency = .dc,
                    },
                },
                .{
                    .pad = .GPIO25,
                    .invert = false,
                    .slew = .slow,
                    .strength = .@"2mA",
                    .generator = .{
                        .source = .ref,
                        .divisor_256ths = 256,
                        .frequency = .dc,
                    },
                },
            },
        };

        if (config.rosc) |rcfg| {
            switch (rcfg) {
                .manual => |params| {
                    parsed.rosc.frequency = .init_mhz(6); // TODO
                    parsed.rosc.params = params;
                },
                .frequency => |freq| {
                    parsed.rosc.frequency = freq;
                    // TODO params
                },
            }
        }

        if (config.xosc) |xosc| {
            parsed.xosc.frequency = xosc.frequency;
            parsed.xosc.startup_delay_cycles = (xosc.startup_delay_cycles / 256) * 256;
            parsed.xosc.frequency.check("XOSC", .init_mhz(1), .init_mhz(50)); // max=15MHz if using a crystal
        }

        if (config.sys_pll) |pll| {
            parsed.sys_pll = parse_pll_config(pll, parsed.xosc.frequency);
        }

        if (config.usb_pll) |pll| {
            parsed.usb_pll = parse_pll_config(pll, parsed.xosc.frequency);
        }

        for (0..2) |n| {
            if (config.gpin[n]) |gpin| {
                const io: Pad_ID = switch (n) {
                    0 => .GPIO20,
                    1 => .GPIO22,
                };
                if (gpin.pad != io) {
                    @compileError(std.fmt.comptimePrint("Expected pad {s} for GP clock input {}", .{ @tagName(io), n }));
                }

                parsed.gpin[n] = .{
                    .pad = gpin.pad,
                    .invert = gpin.invert,
                    .hysteresis = gpin.hysteresis,
                    .maintenance = gpin.maintenance,
                    .frequency = gpin.frequency,
                };
                parsed.gpin[n].frequency.check("GPIN", .init_hz(1), .init_mhz(50));
            }
        }

        const ref_source: Generic_Source = src: {
            if (config.ref.source) |source| {
                break :src @field(Generic_Source, @tagName(source));
            }
            break :src if (parsed.xosc.frequency != .dc) .xosc else .rosc;
        };
        const ref_source_freq = ref_source.get_frequency_from_config(parsed);
        if (ref_source_freq == .dc) @compileError(std.fmt.comptimePrint("Ref clock source (.{s}) is not configured!", .{@tagName(ref_source)}));
        parsed.ref = Generic_Clock_Generator_Config.init(ref_source, config.ref.frequency orelse ref_source_freq, false, parsed);
        parsed.ref.frequency.check("ref", .init_hz(1), .init_mhz(133));

        const sys_source: Generic_Source = src: {
            if (config.sys.source) |source| {
                break :src @field(Generic_Source, @tagName(source));
            }
            if (parsed.sys_pll.frequency != .dc) break :src .sys_pll;
            break :src if (parsed.xosc.frequency != .dc) .xosc else .rosc;
        };
        const sys_source_freq = sys_source.get_frequency_from_config(parsed);
        if (sys_source_freq == .dc) @compileError(std.fmt.comptimePrint("Sys clock source (.{s}) is not configured!", .{@tagName(sys_source)}));
        parsed.sys = Generic_Clock_Generator_Config.init(sys_source, config.sys.frequency orelse sys_source.get_frequency_from_config(parsed), true, parsed);
        parsed.sys.frequency.check("sys", .init_hz(1), .init_mhz(133));

        {
            parsed.microtick.source = @field(Generic_Source, @tagName(config.microtick.source));
            const source_frequency = parsed.microtick.source.get_frequency_from_config(parsed);

            const divisor = source_frequency.divisor_ratio(config.microtick.frequency);
            if (divisor == 0) {
                @compileError(std.fmt.comptimePrint("Ref clock ({}) too slow for microtick frequency of {}", .{
                    source_frequency,
                    parsed.microtick.frequency,
                }));
            } else if (divisor >= 512) {
                @compileError(std.fmt.comptimePrint("Ref clock ({}) too fast for microtick frequency of {}; div={}!", .{
                    source_frequency,
                    parsed.microtick.frequency,
                    divisor,
                }));
            }

            parsed.microtick.watchdog_cycles = divisor;
            parsed.microtick.frequency = source_frequency.divide(divisor);

            if (parsed.microtick.frequency != config.microtick.frequency) {
                @compileError(std.fmt.comptimePrint("Invalid microtick frequency; closest match is {} ({} cycles, {} source clock)", .{
                    parsed.microtick.frequency,
                    divisor,
                    source_frequency,
                }));
            }
            parsed.microtick.frequency.check("microtick", .init_hz(1), .init_mhz(133));
        }

        if (config.tick) |tick| {
            parsed.tick.source = @field(Generic_Source, @tagName(tick.source));
            const source_frequency = parsed.tick.source.get_frequency_from_config(parsed);

            var cycles_per_interrupt = source_frequency.divisor_ratio(tick.frequency);

            // systick interrupt only fires if RELOAD is > 0, and RELOAD is cycles_per_interrupt - 1,
            cycles_per_interrupt = @max(2, cycles_per_interrupt);

            parsed.tick.frequency = source_frequency.divide(cycles_per_interrupt);
            parsed.tick.reload_value = cycles_per_interrupt - 1;
            if (parsed.tick.frequency != tick.frequency) {
                @compileError(std.fmt.comptimePrint("Invalid tick frequency; closest match is {} ({} cycles per interrupt, {} source clock)", .{
                    parsed.tick.frequency,
                    cycles_per_interrupt,
                    source_frequency,
                }));
            }
            parsed.tick.frequency.check("tick", .init_hz(1), .init_mhz(1));
        }

        if (config.uart_spi) |uart_spi| {
            const source = @field(Generic_Source, @tagName(uart_spi.source));
            parsed.uart_spi = Generic_Clock_Generator_Config.init(source, source.get_frequency_from_config(parsed), false, parsed);
            parsed.uart_spi.frequency.check("UART/SPI", .init_hz(1), .init_mhz(133));
        }

        if (config.usb) |usb| {
            const source: Generic_Source = src: {
                if (usb.source) |source| {
                    break :src @field(Generic_Source, @tagName(source));
                }
                break :src if (parsed.usb_pll.frequency != .dc) .usb_pll else .sys_pll;
            };
            parsed.usb = Generic_Clock_Generator_Config.init(source, usb.frequency, false, parsed);
            parsed.usb.frequency.check("USB", .init_khz(47_999), .init_khz(48_001));
        }

        if (config.adc) |adc| {
            const source: Generic_Source = src: {
                if (adc.source) |source| {
                    break :src @field(Generic_Source, @tagName(source));
                }
                break :src if (parsed.usb_pll.frequency != .dc) .usb_pll else .sys_pll;
            };
            parsed.usb = Generic_Clock_Generator_Config.init(source, adc.frequency, false, parsed);
            parsed.adc.frequency.check("ADC", .init_khz(47_990), .init_khz(48_010));
        }

        if (config.rtc) |rtc| {
            const source = @field(Generic_Source, @tagName(rtc.source));
            parsed.usb = Generic_Clock_Generator_Config.init(source, rtc.frequency, true, parsed);
            parsed.rtc.frequency.check("RTC", .init_hz(1), .init_hz(65_536));
        }

        for (0.., config.gpout, &parsed.gpout) |n, maybe_gpout, *parsed_gpout| {
            if (maybe_gpout) |gpout| {
                const io: Pad_ID = switch (n) {
                    0 => .GPIO21,
                    1 => .GPIO23,
                    2 => .GPIO24,
                    3 => .GPIO25,
                    else => unreachable,
                };
                if (gpout.pad != io) {
                    @compileError(std.fmt.comptimePrint("Expected pad {s} for GP clock output {}", .{ @tagName(io), n }));
                }

                const source = @field(Generic_Source, @tagName(gpout.source));
                parsed_gpout.pad = gpout.pad;
                parsed_gpout.invert = gpout.invert;
                parsed_gpout.slew = gpout.slew;
                parsed_gpout.strength = gpout.strength;
                parsed_gpout.generator = Generic_Clock_Generator_Config.init(source, source.get_frequency_from_config(parsed), true, parsed);

                parsed_gpout.generator.frequency.check("GPOUT", .init_hz(1), .init_mhz(50));
            }
        }

        break :done parsed;
    };
}

pub const PLL_Config = struct {
    vco: union(enum) {
        auto: void,
        /// VCO frequency must be between 750-1600 MHz,
        /// and an integer multiple (6x - 49x) of the output frequency
        frequency: microbe.Frequency,
        manual: struct {
            /// xosc / divisor must be >= 5 MHz
            divisor: comptime_int, // 1 - 63
            multiplier: comptime_int, // 16 - 320
        },
    } = .{ .auto = {} },
    frequency: microbe.Frequency = .dc,
};

pub const Parsed_PLL_Config = struct {
    vco: struct {
        divisor: comptime_int, // 1 - 63
        multiplier: comptime_int, // 16 - 320
        frequency: microbe.Frequency,
    },
    output_divisor0: comptime_int, // 1 - 7
    output_divisor1: comptime_int, // 1 - 7
    frequency: microbe.Frequency,

    pub const disabled = Parsed_PLL_Config{
        .vco = .{
            .divisor = 1,
            .multiplier = 16,
            .frequency = .dc,
        },
        .output_divisor0 = 7,
        .output_divisor1 = 7,
        .frequency = .dc,
    };
};

pub fn parse_pll_config(comptime config: PLL_Config, comptime xosc_frequency: microbe.Frequency) Parsed_PLL_Config {
    if (config.frequency == .dc) @compileError("PLL output frequency must be > 0; use .sys_pll = null or .usb_pll = null to disable");

    return switch (config.vco) {
        .auto => pll_params_auto(.{
            .xosc_frequency = xosc_frequency,
            .out_frequency = config.frequency,
        }),
        .frequency => |vco_freq| pll_params_explicit_vco(.{
            .xosc_frequency = xosc_frequency,
            .vco_frequency = vco_freq,
            .out_frequency = config.frequency,
        }),
        .manual => |params| pll_params_manual(.{
            .xosc_frequency = xosc_frequency,
            .divisor = params.divisor,
            .multiplier = params.multiplier,
            .out_frequency = config.frequency,
        }),
    };
}

pub const PLL_Params_Manual_Options = struct {
    xosc_frequency: microbe.Frequency,
    divisor: comptime_int,
    multiplier: comptime_int,
    out_frequency: microbe.Frequency,
};
pub fn pll_params_manual(comptime options: PLL_Params_Manual_Options) Parsed_PLL_Config {
    @setEvalBranchQuota(1_000_000);
    return comptime done: {
        if (options.xosc_frequency.hz() < 5_000_000) @compileError("XOSC frequency must be >= 5 MHz when using PLLs");
        if (options.divisor < 1) @compileError("PLL input divisor must be >= 1");
        if (options.divisor > 63) @compileError("PLL input divisor must be <= 63");

        if (options.multiplier < 16) @compileError("PLL multiplier must be >= 16");
        if (options.multiplier > 320) @compileError("PLL multiplier must be <= 320");

        var config = Parsed_PLL_Config{
            .vco = .{
                .divisor = options.divisor,
                .multiplier = options.multiplier,
                .frequency = options.xosc_frequency.mul_div(options.multiplier, options.divisor),
            },
            .output_divisor0 = 1,
            .output_divisor1 = 1,
            .frequency = .dc,
        };

        config.vco.frequency.check("VCO", .init_mhz(750), .init_mhz(1_600));
        find_pll_output_divisors(&config, options.out_frequency);

        break :done config;
    };
}

fn find_pll_output_divisors(comptime config: *Parsed_PLL_Config, comptime out_frequency: microbe.Frequency) void {
    comptime done: {
        var closest_match_freq: microbe.Frequency = .dc;
        var closest_low_match_freq: microbe.Frequency = .dc;
        for (1..8) |divisor0| {
            const f0 = config.vco.frequency.divide(divisor0);
            if (f0.hz() < closest_low_match_freq.hz()) break;

            for (1..divisor0 + 1) |divisor1| {
                const f1 = f0.divide(divisor1);

                if (f1 == out_frequency) {
                    config.output_divisor0 = divisor0;
                    config.output_divisor1 = divisor1;
                    config.frequency = f1;
                    break :done;
                } else if (f1.hz() < closest_low_match_freq.hz()) {
                    break;
                } else if (f1.hz() < out_frequency.hz()) {
                    closest_low_match_freq = f1;
                }

                const delta = @abs(f1.hz_comptime() - out_frequency.hz_comptime());
                const closest_delta = @abs(closest_match_freq.hz_comptime() - out_frequency.hz_comptime());

                if (delta < closest_delta) {
                    closest_match_freq = f1;
                }
            }
        }

        const error_ppm = @abs(closest_match_freq.hz_comptime() - out_frequency.hz_comptime()) * 1000_000 / out_frequency.hz_comptime();

        @compileError(std.fmt.comptimePrint("Can't generate PLL output frequency: {}.  Closest match is {} ({} ppm error)", .{
            out_frequency,
            closest_match_freq,
            error_ppm,
        }));
    }
}

pub const PLL_Params_Explicit_VCO_Options = struct {
    xosc_frequency: microbe.Frequency,
    vco_frequency: microbe.Frequency,
    out_frequency: microbe.Frequency,
};
pub fn pll_params_explicit_vco(comptime options: PLL_Params_Explicit_VCO_Options) Parsed_PLL_Config {
    @setEvalBranchQuota(1_000_000);
    return comptime done: {
        var closest_match_freq: microbe.Frequency = .dc;
        for (1..64) |divisor| {
            const input = options.xosc_frequency.divide(options.divisor);
            if (input.hz() < 5_000_000) break;

            for (16..321) |multiplier| {
                const vco = input.hz_comptime() * multiplier;

                if (vco > 1_600_000_000) break;
                if (vco < 750_000_000) continue;

                if (vco == options.vco_frequency.hz()) {
                    break :done pll_params_manual(options.xosc_frequency, divisor, multiplier, options.out_frequency);
                }

                const delta = @abs(vco - options.vco_frequency.hz_comptime());
                const closest_delta = @abs(closest_match_freq.hz_comptime() - options.vco_frequency.hz_comptime());

                if (delta < closest_delta) {
                    closest_match_freq = .init_hz(vco);
                }
            }
        }

        const error_ppm = @abs(closest_match_freq.hz_comptime() - options.vco_frequency.hz_comptime()) * 1000_000 / options.vco_frequency.hz_comptime();

        @compileError(std.fmt.comptimePrint("Can't generate PLL VCO frequency: {}.  Closest match is {} ({} ppm error)", .{
            options.vco_frequency,
            closest_match_freq,
            error_ppm,
        }));
    };
}

pub const PLL_Params_Auto_Options = struct {
    xosc_frequency: microbe.Frequency,
    min_vco_frequency: microbe.Frequency = .init_mhz(750),
    max_vco_frequency: microbe.Frequency = .init_mhz(1_600),
    out_frequency: microbe.Frequency,
};
pub fn pll_params_auto(comptime options: PLL_Params_Auto_Options) Parsed_PLL_Config {
    @setEvalBranchQuota(1_000_000);
    return comptime done: {
        if (options.xosc_frequency.hz() < 5_000_000) @compileError("XOSC frequency must be >= 5 MHz when using PLLs");
        if (options.min_vco_frequency.hz() < 750_000_000) @compileError("Minimum VCO frequency is 750 MHz");
        if (options.max_vco_frequency.hz() > 1_600_000_000) @compileError("Maximum VCO frequency is 1600 MHz");

        var closest_match: ?Parsed_PLL_Config = null;
        var closest_low_match_freq: microbe.Frequency = .dc;
        for (1..64) |divisor| {
            const input = options.xosc_frequency.divide(divisor);
            if (input.hz() < 5_000_000) break;

            for (16..321) |multiplier| {
                const vco = input.hz_comptime() * multiplier;

                if (vco > options.max_vco_frequency.hz()) break;
                if (vco < options.min_vco_frequency.hz()) continue;

                for (1..8) |divisor0| {
                    const f0 = microbe.Frequency.init_hz(vco).divide(divisor0);
                    if (f0.hz() < closest_low_match_freq.hz()) break;

                    for (1..divisor0 + 1) |divisor1| {
                        const f1 = f0.divide(divisor1);

                        if (f1 == options.out_frequency) {
                            break :done .{
                                .vco = .{
                                    .divisor = divisor,
                                    .multiplier = multiplier,
                                    .frequency = .init_hz(vco),
                                },
                                .output_divisor0 = divisor0,
                                .output_divisor1 = divisor1,
                                .frequency = f1,
                            };
                        } else if (f1.hz() < closest_low_match_freq.hz()) {
                            break;
                        } else if (f1.hz() < options.out_frequency.hz()) {
                            closest_low_match_freq = f1;
                        }

                        if (closest_match) |closest| {
                            const delta = @abs(f1.hz_comptime() - options.out_frequency.hz_comptime());
                            const closest_delta = @abs(closest.frequency.hz_comptime() - options.out_frequency.hz_comptime());
                            if (delta > closest_delta) {
                                continue;
                            }
                        }

                        closest_match = .{
                            .vco = .{
                                .divisor = divisor,
                                .multiplier = multiplier,
                                .frequency = .init_hz(vco),
                            },
                            .output_divisor0 = divisor0,
                            .output_divisor1 = divisor1,
                            .frequency = f1,
                        };
                    }
                }
            }
        }

        if (closest_match) |closest| {
            const error_ppm = @abs(closest.frequency.hz_comptime() - options.out_frequency.hz_comptime()) * 1000_000 / options.out_frequency.hz_comptime();

            @compileError(std.fmt.comptimePrint(
                \\Can't generate PLL frequency: {}.  Closest match is:
                \\     XOSC frequency: {}
                \\    Input frequency: {} (/{})
                \\      VCO frequency: {} (*{})
                \\    Output divisors: /{} /{}
                \\   Output frequency: {} ({} ppm error)
            , .{
                options.out_frequency,
                options.xosc_frequency,
                options.xosc_frequency.divide(closest.vco.divisor),
                closest.vco.divisor,
                closest.vco.frequency,
                closest.vco.multiplier,
                closest.output_divisor0,
                closest.output_divisor1,
                closest.frequency,
                error_ppm,
            }));
        } else {
            @compileError(std.fmt.comptimePrint("Can't generate PLL frequency: {}", .{options.out_frequency}));
        }
    };
}

pub fn print_config(comptime config: Parsed_Config, writer: anytype) !void {
    try writer.writeAll("\nXOSC\n");
    try writer.writeAll(std.fmt.comptimePrint("   Startup:    {} cycles\n", .{config.xosc.startup_delay_cycles}));
    try writer.writeAll(std.fmt.comptimePrint("   Frequency: {}\n", .{config.xosc.frequency}));
    try writer.writeAll(std.fmt.comptimePrint("   Period:    {} ns\n", .{config.xosc.frequency.period_ns()}));

    try writer.writeAll("\nROSC\n");
    switch (config.rosc.params.range) {
        .low => |str| inline for (0.., str) |i, s| {
            try writer.writeAll(std.fmt.comptimePrint("   Drive {}:  {s}\n", .{ i, @tagName(s) }));
        },
        .medium => |str| inline for (0.., str) |i, s| {
            try writer.writeAll(std.fmt.comptimePrint("   Drive {}:  {s}\n", .{ i, @tagName(s) }));
        },
        .high => |str| inline for (0.., str) |i, s| {
            try writer.writeAll(std.fmt.comptimePrint("   Drive {}:  {s}\n", .{ i, @tagName(s) }));
        },
    }
    try writer.writeAll(std.fmt.comptimePrint("   Divisor:   {}\n", .{config.rosc.params.divisor}));
    try writer.writeAll(std.fmt.comptimePrint("   Frequency: {}\n", .{config.rosc.frequency}));
    try writer.writeAll(std.fmt.comptimePrint("   Period:    {} ns\n", .{config.rosc.frequency.period_ns()}));

    try writer.writeAll("\nSys PLL\n");
    try print_pll_config(config.sys_pll, writer);

    try writer.writeAll("\nUSB PLL\n");
    try print_pll_config(config.usb_pll, writer);

    inline for (0.., config.gpin) |i, gpin| {
        try writer.writeAll(std.fmt.comptimePrint("\nGPIN{}\n", .{i}));
        try writer.writeAll(std.fmt.comptimePrint("   Pad:       {s}\n", .{@tagName(gpin.pad)}));
        try writer.writeAll(std.fmt.comptimePrint("   Invert:    {}\n", .{gpin.invert}));
        try writer.writeAll(std.fmt.comptimePrint("   Hyst:      {}\n", .{gpin.hysteresis}));
        try writer.writeAll(std.fmt.comptimePrint("   Term:      {s}\n", .{@tagName(gpin.maintenance)}));
        try writer.writeAll(std.fmt.comptimePrint("   Frequency: {}\n", .{gpin.frequency}));
        try writer.writeAll(std.fmt.comptimePrint("   Period:    {} ns\n", .{gpin.frequency.period_ns()}));
    }

    try writer.writeAll("\nRef\n");
    try print_generic_clock_generator_config(config.ref, writer);

    try writer.writeAll("\nSys\n");
    try print_generic_clock_generator_config(config.sys, writer);

    try writer.writeAll("\nMicrotick\n");
    try writer.writeAll(std.fmt.comptimePrint("   Source:    {s}\n", .{@tagName(config.microtick.source)}));
    try writer.writeAll(std.fmt.comptimePrint("   WD Cycles: {}\n", .{config.microtick.watchdog_cycles}));
    try writer.writeAll(std.fmt.comptimePrint("   Frequency: {}\n", .{config.microtick.frequency}));
    try writer.writeAll(std.fmt.comptimePrint("   Period:    {} ns\n", .{config.microtick.frequency.period_ns()}));

    try writer.writeAll("\nTick\n");
    try writer.writeAll(std.fmt.comptimePrint("   Source:    {s}\n", .{@tagName(config.tick.source)}));
    try writer.writeAll(std.fmt.comptimePrint("   Reload:    {}\n", .{config.tick.reload_value}));
    try writer.writeAll(std.fmt.comptimePrint("   Frequency: {}\n", .{config.tick.frequency}));
    try writer.writeAll(std.fmt.comptimePrint("   Period:    {} ns\n", .{config.tick.frequency.period_ns()}));

    try writer.writeAll("\nUART/SPI\n");
    try print_generic_clock_generator_config(config.uart_spi, writer);

    try writer.writeAll("\nUSB\n");
    try print_generic_clock_generator_config(config.usb, writer);

    try writer.writeAll("\nADC\n");
    try print_generic_clock_generator_config(config.adc, writer);

    try writer.writeAll("\nRTC\n");
    try print_generic_clock_generator_config(config.rtc, writer);

    inline for (0.., config.gpout) |i, gpout| {
        try writer.writeAll(std.fmt.comptimePrint("\nGPOUT{}\n", .{i}));
        try writer.writeAll(std.fmt.comptimePrint("   Pad:       {s}\n", .{@tagName(gpout.pad)}));
        try writer.writeAll(std.fmt.comptimePrint("   Invert:    {}\n", .{gpout.invert}));
        try writer.writeAll(std.fmt.comptimePrint("   Slew:      {s}\n", .{@tagName(gpout.slew)}));
        try writer.writeAll(std.fmt.comptimePrint("   Strength:  {s}\n", .{@tagName(gpout.strength)}));
        try print_generic_clock_generator_config(gpout.generator, writer);
    }
}

fn print_generic_clock_generator_config(comptime config: Generic_Clock_Generator_Config, writer: anytype) !void {
    try writer.writeAll(std.fmt.comptimePrint("   Source:    {s}\n", .{@tagName(config.source)}));
    try writer.writeAll(std.fmt.comptimePrint("   Divisor:   {} + {}/256\n", .{ config.divisor_256ths >> 8, config.divisor_256ths & 0xFF }));
    try writer.writeAll(std.fmt.comptimePrint("   Frequency: {}\n", .{config.frequency}));
    try writer.writeAll(std.fmt.comptimePrint("   Period:    {} ns\n", .{config.frequency.period_ns()}));
}

fn print_pll_config(comptime config: Parsed_PLL_Config, writer: anytype) !void {
    try writer.writeAll(std.fmt.comptimePrint("   Input Divisor:    {}\n", .{config.vco.divisor}));
    try writer.writeAll(std.fmt.comptimePrint("   VCO Multiplier:   {}\n", .{config.vco.multiplier}));
    try writer.writeAll(std.fmt.comptimePrint("   VCO Frequency:    {}\n", .{config.vco.frequency}));
    try writer.writeAll(std.fmt.comptimePrint("   VCO Period:       {} ns\n", .{config.vco.frequency.period_ns()}));
    try writer.writeAll(std.fmt.comptimePrint("   Output Divisor 1: {}\n", .{config.output_divisor0}));
    try writer.writeAll(std.fmt.comptimePrint("   Output Divisor 2: {}\n", .{config.output_divisor1}));
    try writer.writeAll(std.fmt.comptimePrint("   Output Frequency: {}\n", .{config.frequency}));
    try writer.writeAll(std.fmt.comptimePrint("   Output Period:    {} ns\n", .{config.frequency.period_ns()}));
}

const PLL_Config_Change = struct {
    pll: *volatile reg_types.clk.PLL,

    disable_output_divisor: bool = false,
    change_input_divisor: ?u6 = null,
    change_multiplier: ?u12 = null,
    should_wait_for_stable: bool = false,
    change_output_divisor: ?@TypeOf(peripherals.PLL_SYS.output).Type = null,
    enable_output_divisor: bool = false,
    shutdown: bool = false,

    pub fn init(self: *PLL_Config_Change, parsed: Parsed_PLL_Config, old: ?Parsed_PLL_Config) void {
        var cc: *Config_Change = undefined;
        if (self.pll == peripherals.PLL_SYS) {
            cc = @fieldParentPtr("sys_pll", self);
        } else if (self.pll == peripherals.PLL_USB) {
            cc = @fieldParentPtr("usb_pll", self);
        } else unreachable;

        if (parsed.frequency == .dc) {
            if (old == null or old.?.frequency != .dc) {
                self.shutdown = true;
            }
        } else if (old == null or !std.meta.eql(parsed, old.?)) {
            if (old == null or old.?.frequency == .dc) {
                if (cc.resets_to_clear == null) cc.resets_to_clear = .{};
                if (self.pll == peripherals.PLL_SYS) {
                    cc.resets_to_clear.?.pll_sys = true;
                } else if (self.pll == peripherals.PLL_USB) {
                    cc.resets_to_clear.?.pll_usb = true;
                } else unreachable;
                self.disable_output_divisor = true;
                self.change_input_divisor = parsed.vco.divisor;
                self.change_multiplier = parsed.vco.multiplier;
                self.should_wait_for_stable = true;
                self.change_output_divisor = .{
                    .divisor1 = parsed.output_divisor0,
                    .divisor2 = parsed.output_divisor1,
                };
                self.enable_output_divisor = true;
            } else {
                if (parsed.vco.divisor != old.?.vco.divisor) {
                    self.change_input_divisor = parsed.vco.divisor;
                    self.should_wait_for_stable = true;
                }
                if (parsed.vco.multiplier != old.?.vco.multiplier) {
                    self.change_multiplier = parsed.vco.multiplier;
                    self.should_wait_for_stable = true;
                }
                if (parsed.output_divisor0 != old.?.output_divisor0 or parsed.output_divisor1 != old.?.output_divisor1) {
                    self.change_output_divisor = .{
                        .divisor1 = parsed.output_divisor0,
                        .divisor2 = parsed.output_divisor1,
                    };
                }
            }
        }
    }

    pub fn begin(comptime self: PLL_Config_Change) void {
        if (self.disable_output_divisor) {
            self.pll.power.write(.vco_startup);
        }
        if (self.change_input_divisor) |div| {
            self.pll.control_status.write(.{
                .input_divisor = div,
            });
        }
        if (self.change_multiplier) |mult| {
            self.pll.multiplier.write(.{
                .factor = mult,
            });
        }
    }

    pub fn wait_for_stable(comptime self: PLL_Config_Change) void {
        if (self.should_wait_for_stable) {
            while (!self.pll.control_status.read().locked) {}
        }
        if (self.change_output_divisor) |div| {
            self.pll.output.write(div);
        }
        if (self.enable_output_divisor) {
            self.pll.power.write(.run);
        }
    }

    pub fn finish(comptime self: PLL_Config_Change) void {
        if (self.shutdown) {
            self.pll.power.write(.shutdown);
        }
    }
};

/// This contains all the steps that might potentially be necessary to change
/// from one Parsed_Config to another, or to set up the initial Parsed_Config.
/// It's generated at comptime so that the run() function optimizes to just the necessary operations.
const Config_Change = struct {
    resets_to_clear: ?reg_types.sys.Reset_Bitmap = null,
    change_xosc_startup_delay_div256: ?u14 = null,
    start_xosc: bool = false,

    rosc: ?rosc.Params = null,

    wait_for_rosc_stable: bool = false,
    wait_for_xosc_stable: bool = false,

    disable_gpout: [4]bool = .{ false, false, false, false },
    disable_peri: bool = false,
    disable_usb: bool = false,
    disable_adc: bool = false,
    disable_rtc: bool = false,
    cycles_to_wait_after_disables: u32 = 0,

    setup_gpin_hysteresis: [2]?bool = .{ null, null },
    setup_gpin_maintenance: [2]?reg_types.io.Pin_Maintenance = .{ null, null },
    setup_gpin_io: [2]?enum { disabled, normal, inverted } = .{ null, null },

    change_ref_divisor_early: ?reg_types.clk.Div123 = null,
    change_sys_divisor_early: ?u32 = null,
    switch_ref_to_rosc: bool = false,
    switch_ref_to_xosc: bool = false,
    change_ref_divisor_mid: ?reg_types.clk.Div123 = null,

    switch_sys_to_ref: bool = false,
    change_sys_divisor_ref: ?u32 = null,

    sys_pll: PLL_Config_Change = .{ .pll = peripherals.PLL_SYS },
    usb_pll: PLL_Config_Change = .{ .pll = peripherals.PLL_USB },

    switch_sys_aux: ?@TypeOf(peripherals.CLOCKS.sys.control.read().aux_source) = null,
    switch_sys_to_aux: bool = false,
    change_sys_divisor_late: ?u32 = null,

    switch_ref_aux: ?@TypeOf(peripherals.CLOCKS.ref.control.read().aux_source) = null,
    switch_ref_to_aux: bool = false,
    change_ref_divisor_late: ?reg_types.clk.Div123 = null,

    enable_peri: ?@TypeOf(peripherals.CLOCKS.peri.control.read().source) = null,
    change_usb_divisor: ?reg_types.clk.Div123 = null,
    enable_usb: ?@TypeOf(peripherals.CLOCKS.usb.control.read().source) = null,
    change_adc_divisor: ?reg_types.clk.Div123 = null,
    enable_adc: ?@TypeOf(peripherals.CLOCKS.adc.control.read().source) = null,
    change_rtc_divisor: ?u32 = null,
    enable_rtc: ?@TypeOf(peripherals.CLOCKS.rtc.control.read().source) = null,

    setup_gpout_slew: [4]?reg_types.io.Slew_Rate = .{ null, null, null, null },
    setup_gpout_strength: [4]?reg_types.io.Drive_Strength = .{ null, null, null, null },
    setup_gpout_io: [4]?enum { disabled, normal, inverted } = .{ null, null, null, null },
    change_gpout_divisor: [4]?u32 = .{ null, null, null, null },
    change_gpout_control: [4]?@TypeOf(peripherals.CLOCKS.gpout[0].control.read()) = .{ null, null, null, null },
    enable_gpout: [4]?@TypeOf(peripherals.CLOCKS.gpout[0].control.read()) = .{ null, null, null, null },

    disable_microtick: bool = false,
    disable_systick: bool = false,
    change_microtick_divisor: ?u9 = null,
    change_systick_source: ?@TypeOf(peripherals.SYSTICK.control_status.read().clock_source) = null,
    change_systick_reload: ?u24 = null,
    enable_systick: bool = false,
    enable_microtick: bool = false,

    stop_xosc: bool = false,
    stop_rosc: bool = false,

    pub fn init(parsed: Parsed_Config, maybe_old: ?Parsed_Config) Config_Change {
        var cc: Config_Change = .{};

        if (maybe_old) |old| {
            if (parsed.xosc.frequency != old.xosc.frequency) {
                cc.stop_xosc = true;
                if (parsed.xosc.frequency != .dc) {
                    if (old.xosc.frequency == .dc or parsed.xosc.startup_delay_cycles != old.xosc.startup_delay_cycles) {
                        cc.change_xosc_startup_delay_div256 = parsed.xosc.startup_delay_cycles / 256;
                    }
                    cc.start_xosc = true;
                    cc.wait_for_xosc_stable = true;
                }
            }
        } else if (parsed.xosc.frequency == .dc) {
            cc.stop_xosc = true;
        } else {
            cc.change_xosc_startup_delay_div256 = parsed.xosc.startup_delay_cycles / 256;
            cc.start_xosc = true;
            cc.wait_for_xosc_stable = true;
        }

        if (parsed.rosc.frequency == .dc) {
            if (maybe_old == null or maybe_old.?.rosc.frequency != .dc) {
                cc.stop_rosc = true;
            }
        } else if (maybe_old == null or parsed.rosc.frequency != maybe_old.?.rosc.frequency or !std.meta.eql(parsed.rosc.params, maybe_old.?.rosc.params)) {
            cc.rosc = parsed.rosc.params;
            if (maybe_old == null or maybe_old.?.rosc.frequency == .dc) {
                cc.wait_for_rosc_stable = true;
            }
        }

        if (maybe_old) |old| {
            cc.sys_pll.init(parsed.sys_pll, old.sys_pll);
            cc.usb_pll.init(parsed.usb_pll, old.usb_pll);
        } else {
            cc.sys_pll.init(parsed.sys_pll, null);
            cc.usb_pll.init(parsed.usb_pll, null);
        }

        if (maybe_old) |old| {
            for (0.., parsed.gpin, old.gpin) |n, gpin, old_gpin| {
                if (gpin.frequency == .dc) {
                    if (old_gpin.frequency != .dc) {
                        cc.setup_gpin_io[n] = .disabled;
                    }
                } else if (old_gpin.frequency == .dc) {
                    cc.setup_gpin_io[n] = if (gpin.invert) .inverted else .normal;
                    cc.setup_gpin_hysteresis[n] = gpin.hysteresis;
                    cc.setup_gpin_maintenance[n] = gpin.maintenance;
                } else {
                    if (gpin.invert != old_gpin.invert) {
                        cc.setup_gpin_io[n] = if (gpin.invert) .inverted else .normal;
                    }
                    if (gpin.hysteresis != old_gpin.hysteresis) {
                        cc.setup_gpin_hysteresis[n] = gpin.hysteresis;
                    }
                    if (gpin.maintenance != old_gpin.maintenance) {
                        cc.setup_gpin_maintenance[n] = gpin.maintenance;
                    }
                }
            }
        } else {
            for (0.., parsed.gpin) |n, gpin| {
                if (gpin.frequency == .dc) {
                    cc.setup_gpin_io[n] = .disabled;
                } else {
                    cc.setup_gpin_io[n] = if (gpin.invert) .inverted else .normal;
                    cc.setup_gpin_hysteresis[n] = gpin.hysteresis;
                    cc.setup_gpin_maintenance[n] = gpin.maintenance;
                }
            }
        }

        if (maybe_old == null or parsed.ref.integer_divisor() != maybe_old.?.ref.integer_divisor()) {
            cc.change_ref_divisor_late = parsed.ref.integer_divisor();
        }
        const old_ref_source = if (maybe_old) |old| old.ref.source else switch (parsed.ref.source) {
            .rosc => .xosc,
            else => .rosc,
        };
        if (parsed.ref.source != old_ref_source) switch (parsed.ref.source) {
            .rosc => {
                cc.switch_ref_to_rosc = true;
                cc.change_ref_divisor_mid = cc.change_ref_divisor_late;
                cc.change_ref_divisor_late = null;
            },
            .xosc => {
                cc.switch_ref_to_xosc = true;
                cc.change_ref_divisor_mid = cc.change_ref_divisor_late;
                cc.change_ref_divisor_late = null;
            },
            .usb_pll => {
                if (parsed.xosc.frequency == .dc) {
                    cc.switch_ref_to_rosc = true;
                    if (cc.rosc == null and parsed.rosc.frequency == .dc) cc.rosc = .default;
                } else {
                    cc.switch_ref_to_xosc = true;
                }
                cc.switch_ref_aux = .pll_usb;
                cc.switch_ref_to_aux = true;
            },
            .gpin0 => {
                if (parsed.xosc.frequency == .dc) {
                    cc.switch_ref_to_rosc = true;
                    if (cc.rosc == null and parsed.rosc.frequency == .dc) cc.rosc = .default;
                } else {
                    cc.switch_ref_to_xosc = true;
                }
                cc.switch_ref_aux = .gpin0;
                cc.switch_ref_to_aux = true;
            },
            .gpin1 => {
                if (parsed.xosc.frequency == .dc) {
                    cc.switch_ref_to_rosc = true;
                    if (cc.rosc == null and parsed.rosc.frequency == .dc) cc.rosc = .default;
                } else {
                    cc.switch_ref_to_xosc = true;
                }
                cc.switch_ref_aux = .gpin1;
                cc.switch_ref_to_aux = true;
            },
            else => unreachable,
        };

        if (parsed.sys.source == .ref) {
            if (maybe_old == null or maybe_old.?.sys.source != .ref) {
                cc.switch_sys_to_ref = true;
            }
            if (maybe_old == null or maybe_old.?.sys.divisor_256ths != parsed.sys.divisor_256ths) {
                cc.change_sys_divisor_ref = parsed.sys.divisor_256ths;
            }
        } else {
            if (maybe_old == null or parsed.sys.source != maybe_old.?.sys.source) {
                cc.switch_sys_to_ref = true;
                cc.switch_sys_aux = switch (parsed.sys.source) {
                    .sys_pll => .pll_sys,
                    .usb_pll => .pll_usb,
                    .rosc => .rosc,
                    .xosc => .xosc,
                    .gpin0 => .gpin0,
                    .gpin1 => .gpin1,
                    else => unreachable,
                };
                cc.switch_sys_to_aux = true;
            }
            if (maybe_old == null or maybe_old.?.sys.divisor_256ths != parsed.sys.divisor_256ths) {
                cc.change_sys_divisor_late = parsed.sys.divisor_256ths;
            }
        }

        if (parsed.microtick.frequency == .dc) {
            if (maybe_old == null or maybe_old.?.microtick.frequency != .dc) {
                cc.disable_microtick = true;
            }
        } else {
            std.debug.assert(parsed.microtick.source == .ref);
            if (maybe_old) |old| {
                if (old.microtick.frequency == .dc or old.microtick.watchdog_cycles != parsed.microtick.watchdog_cycles) {
                    cc.change_microtick_divisor = parsed.microtick.watchdog_cycles;
                }
                if (old.microtick.frequency == .dc) {
                    cc.enable_microtick = true;
                }
            } else {
                cc.change_microtick_divisor = parsed.microtick.watchdog_cycles;
                cc.enable_microtick = true;
            }
        }

        if (parsed.tick.frequency == .dc) {
            if (maybe_old == null or maybe_old.?.tick.frequency != .dc) {
                cc.disable_systick = true;
            }
        } else if (maybe_old) |old| {
            if (old.tick.frequency == .dc or old.tick.source != parsed.tick.source) {
                cc.change_systick_source = switch (parsed.tick.source) {
                    .sys => .clk_sys,
                    .microtick => .watchdog_tick,
                    else => unreachable,
                };
            }
            if (old.tick.frequency == .dc or old.tick.reload_value != parsed.tick.reload_value) {
                cc.change_systick_reload = parsed.tick.reload_value;
            }
            if (old.tick.frequency == .dc) {
                cc.enable_systick = true;
            }
        } else {
            cc.change_systick_source = switch (parsed.tick.source) {
                .sys => .clk_sys,
                .microtick => .watchdog_tick,
                else => unreachable,
            };
            cc.change_systick_reload = parsed.tick.reload_value;
            cc.enable_systick = true;
        }

        if (parsed.uart_spi.frequency == .dc) {
            if (maybe_old == null or maybe_old.?.uart_spi.frequency != .dc) {
                cc.disable_peri = true;
            }
        } else if (maybe_old == null or maybe_old.?.uart_spi.frequency == .dc or maybe_old.?.uart_spi.source != parsed.uart_spi.source) {
            cc.enable_peri = switch (parsed.uart_spi.source) {
                .sys => .clk_sys,
                .sys_pll => .pll_sys,
                .usb_pll => .pll_usb,
                .rosc => .rosc,
                .xosc => .xosc,
                .gpin0 => .gpin0,
                .gpin1 => .gpin1,
                else => unreachable,
            };
        }

        if (parsed.usb.frequency == .dc) {
            if (maybe_old == null or maybe_old.?.usb.frequency != .dc) {
                cc.disable_usb = true;
            }
        } else if (maybe_old) |old| {
            if (old.usb.frequency == .dc or old.usb.integer_divisor() != parsed.usb.integer_divisor()) {
                cc.change_usb_divisor = parsed.usb.integer_divisor();
            }
            if (old.usb.frequency == .dc or old.usb.source != parsed.usb.source) {
                cc.enable_usb = switch (parsed.usb.source) {
                    .sys_pll => .pll_sys,
                    .usb_pll => .pll_usb,
                    .rosc => .rosc,
                    .xosc => .xosc,
                    .gpin0 => .gpin0,
                    .gpin1 => .gpin1,
                    else => unreachable,
                };
            }
        } else {
            cc.change_usb_divisor = parsed.usb.integer_divisor();
            cc.enable_usb = switch (parsed.usb.source) {
                .sys_pll => .pll_sys,
                .usb_pll => .pll_usb,
                .rosc => .rosc,
                .xosc => .xosc,
                .gpin0 => .gpin0,
                .gpin1 => .gpin1,
                else => unreachable,
            };
        }

        if (parsed.adc.frequency == .dc) {
            if (maybe_old == null or maybe_old.?.adc.frequency != .dc) {
                cc.disable_adc = true;
            }
        } else if (maybe_old) |old| {
            if (old.adc.frequency == .dc or old.adc.integer_divisor() != parsed.adc.integer_divisor()) {
                cc.change_adc_divisor = parsed.adc.integer_divisor();
            }
            if (old.adc.frequency == .dc or old.adc.source != parsed.adc.source) {
                cc.enable_adc = switch (parsed.adc.source) {
                    .sys_pll => .pll_sys,
                    .usb_pll => .pll_usb,
                    .rosc => .rosc,
                    .xosc => .xosc,
                    .gpin0 => .gpin0,
                    .gpin1 => .gpin1,
                    else => unreachable,
                };
            }
        } else {
            cc.change_adc_divisor = parsed.adc.integer_divisor();
            cc.enable_adc = switch (parsed.adc.source) {
                .sys_pll => .pll_sys,
                .usb_pll => .pll_usb,
                .rosc => .rosc,
                .xosc => .xosc,
                .gpin0 => .gpin0,
                .gpin1 => .gpin1,
                else => unreachable,
            };
        }

        if (parsed.rtc.frequency == .dc) {
            if (maybe_old == null or maybe_old.?.rtc.frequency != .dc) {
                cc.disable_rtc = true;
            }
        } else if (maybe_old) |old| {
            if (old.rtc.frequency == .dc or old.rtc.divisor_256ths != parsed.rtc.divisor_256ths) {
                cc.change_rtc_divisor = parsed.rtc.divisor_256ths;
            }
            if (old.rtc.frequency == .dc or old.rtc.source != parsed.rtc.source) {
                cc.enable_rtc = switch (parsed.rtc.source) {
                    .sys_pll => .pll_sys,
                    .usb_pll => .pll_usb,
                    .rosc => .rosc,
                    .xosc => .xosc,
                    .gpin0 => .gpin0,
                    .gpin1 => .gpin1,
                    else => unreachable,
                };
            }
        } else {
            cc.change_rtc_divisor = parsed.rtc.divisor_256ths;
            cc.enable_rtc = switch (parsed.rtc.source) {
                .sys_pll => .pll_sys,
                .usb_pll => .pll_usb,
                .rosc => .rosc,
                .xosc => .xosc,
                .gpin0 => .gpin0,
                .gpin1 => .gpin1,
                else => unreachable,
            };
        }

        if (maybe_old) |old| {
            for (0.., parsed.gpout, old.gpout) |n, gpout, old_gpout| {
                if (gpout.generator.frequency == .dc) {
                    if (old_gpout.generator.frequency != .dc) {
                        cc.disable_gpout[n] = true;
                        cc.setup_gpout_io[n] = .disabled;
                    }
                } else {
                    if (old_gpout.generator.frequency == .dc or gpout.generator.source != old_gpout.generator.source) {
                        var ctrl: @TypeOf(peripherals.CLOCKS.gpout[0].control.read()) = .{
                            .source = switch (gpout.generator.source) {
                                .sys_pll => .pll_sys,
                                .gpin0 => .gpin0,
                                .gpin1 => .gpin1,
                                .usb_pll => .pll_usb,
                                .rosc => .rosc,
                                .xosc => .xosc,
                                .sys => .clk_sys,
                                .usb => .clk_usb,
                                .adc => .clk_adc,
                                .rtc => .clk_rtc,
                                .ref => .clk_ref,
                                else => unreachable,
                            },
                        };
                        cc.change_gpout_control[n] = ctrl;
                        ctrl.enabled = true;
                        cc.enable_gpout[n] = ctrl;
                    }
                    if (old_gpout.generator.frequency == .dc or gpout.generator.divisor_256ths != old_gpout.generator.divisor_256ths) {
                        cc.change_gpout_divisor = gpout.generator.divisor_256ths;
                    }
                    if (old_gpout.generator.frequency == .dc or gpout.invert != old_gpout.invert) {
                        cc.setup_gpout_io[n] = if (gpout.invert) .inverted else .normal;
                    }
                    if (old_gpout.generator.frequency == .dc or gpout.slew != old_gpout.slew) {
                        cc.setup_gpout_slew[n] = gpout.slew;
                    }
                    if (old_gpout.generator.frequency == .dc or gpout.strength != old_gpout.strength) {
                        cc.setup_gpout_strength[n] = gpout.strength;
                    }
                }
            }
        } else {
            for (0.., parsed.gpout) |n, gpout| {
                if (gpout.generator.frequency == .dc) {
                    cc.disable_gpout[n] = true;
                    cc.setup_gpout_io[n] = .disabled;
                } else {
                    var ctrl: @TypeOf(peripherals.CLOCKS.gpout[0].control.read()) = .{
                        .source = switch (gpout.generator.source) {
                            .sys_pll => .pll_sys,
                            .gpin0 => .gpin0,
                            .gpin1 => .gpin1,
                            .usb_pll => .pll_usb,
                            .rosc => .rosc,
                            .xosc => .xosc,
                            .sys => .clk_sys,
                            .usb => .clk_usb,
                            .adc => .clk_adc,
                            .rtc => .clk_rtc,
                            .ref => .clk_ref,
                            else => unreachable,
                        },
                    };
                    cc.change_gpout_divisor = gpout.generator.divisor_256ths;
                    cc.change_gpout_control[n] = ctrl;
                    ctrl.enabled = true;
                    cc.enable_gpout[n] = ctrl;
                    cc.setup_gpout_io[n] = if (gpout.invert) .inverted else .normal;
                    cc.setup_gpout_slew[n] = gpout.slew;
                    cc.setup_gpout_strength[n] = gpout.strength;
                }
            }
        }

        return cc;
    }

    pub inline fn run(comptime self: Config_Change) void {
        if (self.resets_to_clear) |resets_to_clear| {
            resets.ensure_not_in_reset(resets_to_clear);
        }

        if (self.change_xosc_startup_delay_div256) |delay| {
            peripherals.XOSC.startup_delay.write(.{ .cycles_div256 = delay });
        }
        if (self.start_xosc) {
            peripherals.XOSC.control.modify(.{ .enabled = .enabled });
        }
        if (self.rosc) |params| {
            rosc.enable(params);
        }
        inline for (0.., self.disable_gpout) |n, disable| {
            if (disable) {
                peripherals.CLOCKS.gpout[n].control.modify(.{ .enabled = false });
            }
        }
        if (self.disable_peri) {
            peripherals.CLOCKS.peri.control.modify(.{ .enabled = false });
        }
        if (self.disable_usb) {
            peripherals.CLOCKS.usb.control.modify(.{ .enabled = false });
        }
        if (self.disable_adc) {
            peripherals.CLOCKS.adc.control.modify(.{ .enabled = false });
        }
        if (self.disable_rtc) {
            peripherals.CLOCKS.rtc.control.modify(.{ .enabled = false });
        }
        if (self.cycles_to_wait_after_disables > 0) {
            timing.blockAtLeastCycles(self.cycles_to_wait_after_disables);
        }
        inline for (0.., self.setup_gpin_hysteresis, self.setup_gpin_maintenance, self.setup_gpin_io) |n, maybe_hyst, maybe_pull, maybe_io_mode| {
            const io = switch (n) {
                0 => 20,
                1 => 22,
                else => unreachable,
            };
            if (maybe_hyst != null or maybe_pull != null) {
                var io_cfg = peripherals.PADS.gpio[io].read();
                if (maybe_hyst) |hyst| io_cfg.hysteresis = hyst;
                if (maybe_pull) |pull| io_cfg.maintenance = pull;
                io_cfg.input_enabled = true;
                peripherals.PADS.gpio[io].write(io_cfg);
            }
            if (maybe_io_mode) |mode| {
                switch (mode) {
                    .disabled => peripherals.IO[io].control.modify(.{
                        .func = .disable,
                        .oe_override = .normal,
                        .input_override = .normal,
                    }),
                    .normal => peripherals.IO[io].control.modify(.{
                        .func = .clock,
                        .oe_override = .force_low,
                        .input_override = .normal,
                    }),
                    .inverted => peripherals.IO[io].control.modify(.{
                        .func = .clock,
                        .oe_override = .force_low,
                        .input_override = .invert,
                    }),
                }
            }
        }
        if (self.wait_for_rosc_stable) {
            rosc.wait_for_stable();
        }
        if (self.wait_for_xosc_stable) {
            while (true) {
                const status = peripherals.XOSC.status.read();
                if (status.stable or !status.enabled) break;
            }
        }
        if (self.change_ref_divisor_early) |div| {
            peripherals.CLOCKS.ref.divisor.write(.{ .divisor = div });
        }
        if (self.change_sys_divisor_early) |div| {
            peripherals.CLOCKS.sys.divisor.write(.{ .divisor = div });
        }
        if (self.switch_ref_to_rosc) {
            set_glitchless_ref_source(.rosc);
        }
        if (self.switch_ref_to_xosc) {
            set_glitchless_ref_source(.xosc);
        }
        if (self.change_ref_divisor_mid) |div| {
            peripherals.CLOCKS.ref.divisor.write(.{ .divisor = div });
        }
        if (self.switch_sys_to_ref) {
            set_glitchless_sys_source(.clk_ref);
        }
        if (self.change_sys_divisor_ref) |div| {
            peripherals.CLOCKS.sys.divisor.write(.{ .divisor = div });
        }
        self.sys_pll.begin();
        self.usb_pll.begin();
        self.sys_pll.wait_for_stable();
        self.usb_pll.wait_for_stable();
        if (self.switch_sys_aux) |aux_src| {
            peripherals.CLOCKS.sys.control.modify(.{ .aux_source = aux_src });
        }
        if (self.switch_sys_to_aux) {
            set_glitchless_sys_source(.aux);
        }
        if (self.change_sys_divisor_late) |div| {
            peripherals.CLOCKS.sys.divisor.write(div);
        }
        if (self.switch_ref_aux) |aux_src| {
            peripherals.CLOCKS.ref.control.modify(.{ .aux_source = aux_src });
        }
        if (self.switch_ref_to_aux) {
            set_glitchless_ref_source(.aux);
        }
        if (self.change_ref_divisor_late) |div| {
            peripherals.CLOCKS.ref.divisor.write(.{ .divisor = div });
        }
        if (self.enable_peri) |src| {
            peripherals.CLOCKS.peri.control.write(.{
                .source = src,
            });
            peripherals.CLOCKS.peri.control.write(.{
                .source = src,
                .enabled = true,
            });
        }
        if (self.change_usb_divisor) |div| {
            peripherals.CLOCKS.usb.divisor.write(.{ .divisor = div });
        }
        if (self.enable_usb) |src| {
            peripherals.CLOCKS.usb.control.write(.{
                .source = src,
            });
            peripherals.CLOCKS.usb.control.write(.{
                .source = src,
                .enabled = true,
            });
        }
        if (self.change_adc_divisor) |div| {
            peripherals.CLOCKS.adc.divisor.write(.{ .divisor = div });
        }
        if (self.enable_adc) |src| {
            peripherals.CLOCKS.adc.control.write(.{
                .source = src,
            });
            peripherals.CLOCKS.adc.control.write(.{
                .source = src,
                .enabled = true,
            });
        }
        if (self.change_rtc_divisor) |div| {
            peripherals.CLOCKS.rtc.divisor.write(div);
        }
        if (self.enable_rtc) |src| {
            peripherals.CLOCKS.rtc.control.write(.{
                .source = src,
            });
            peripherals.CLOCKS.rtc.control.write(.{
                .source = src,
                .enabled = true,
            });
        }
        inline for (0.., self.setup_gpout_slew, self.setup_gpout_strength, self.setup_gpout_io, self.change_gpout_divisor, self.change_gpout_control, self.enable_gpout) |n, maybe_slew, maybe_strength, maybe_io_mode, maybe_div, maybe_ctrl, maybe_enable| {
            if (maybe_div) |div| {
                peripherals.CLOCKS.gpout[n].divisor.write(div);
            }
            if (maybe_ctrl) |ctrl| {
                peripherals.CLOCKS.gpout[n].control.write(ctrl);
            }
            if (maybe_enable) |ctrl| {
                peripherals.CLOCKS.gpout[n].control.write(ctrl);
            }
            const io = switch (n) {
                0 => 21,
                1 => 23,
                2 => 24,
                3 => 25,
                else => unreachable,
            };

            if (maybe_slew != null or maybe_strength != null) {
                var io_cfg = peripherals.PADS.gpio[io].read();
                if (maybe_slew) |slew| io_cfg.speed = slew;
                if (maybe_strength) |strength| io_cfg.strength = strength;
                io_cfg.output_disabled = false;
                peripherals.PADS.gpio[io].write(io_cfg);
            }
            if (maybe_io_mode) |mode| {
                switch (mode) {
                    .disabled => peripherals.IO[io].control.modify(.{
                        .func = .disable,
                        .output_override = .normal,
                        .oe_override = .normal,
                    }),
                    .normal => peripherals.IO[io].control.modify(.{
                        .func = .clock,
                        .output_override = .normal,
                        .oe_override = .force_high,
                    }),
                    .inverted => peripherals.IO[io].control.modify(.{
                        .func = .clock,
                        .output_override = .invert,
                        .oe_override = .force_high,
                    }),
                }
            }
        }
        if (self.disable_microtick) {
            peripherals.WATCHDOG.tick.modify(.{ .enabled = false });
            while (peripherals.WATCHDOG.tick.read().running) {}
        }
        if (self.disable_systick) {
            peripherals.SYSTICK.control_status.modify(.{ .count_enable = false });
        }
        if (self.change_microtick_divisor) |div| {
            peripherals.WATCHDOG.tick.modify(.{ .divisor = div });
        }
        if (self.change_systick_source) |src| {
            peripherals.SYSTICK.control_status.modify(.{ .clock_source = src });
        }
        if (self.change_systick_reload) |reload| {
            peripherals.SYSTICK.reload_value.write(.{ .value = reload });
            peripherals.SYSTICK.current_value.write(.{ .value = 0 });
        }
        if (self.enable_systick) {
            peripherals.SYSTICK.control_status.modify(.{
                .count_enable = true,
                .overflow_interrupt_enable = true,
            });
        }
        if (self.enable_microtick) {
            peripherals.WATCHDOG.tick.modify(.{ .enabled = true });
        }
        self.sys_pll.finish();
        self.usb_pll.finish();
        if (self.stop_xosc) {
            peripherals.XOSC.control.modify(.{ .enabled = .disabled });
        }
        if (self.stop_rosc) {
            peripherals.ROSC.control.modify(.{ .enabled = .disabled });
        }
    }

    fn set_glitchless_ref_source(comptime source: anytype) void {
        const ControlSource = @TypeOf(peripherals.CLOCKS.ref.control.read().source);
        const StatusSource = @TypeOf(peripherals.CLOCKS.ref.status.read().source);
        peripherals.CLOCKS.ref.control.modify(.{
            .source = @field(ControlSource, @tagName(source)),
        });
        const expected_source = @field(StatusSource, @tagName(source));
        while (peripherals.CLOCKS.ref.status.read().source != expected_source) {}
    }

    fn set_glitchless_sys_source(comptime source: anytype) void {
        const ControlSource = @TypeOf(peripherals.CLOCKS.sys.control.read().source);
        const StatusSource = @TypeOf(peripherals.CLOCKS.sys.status.read().source);
        peripherals.CLOCKS.sys.control.modify(.{
            .source = @field(ControlSource, @tagName(source)),
        });
        const expected_source = @field(StatusSource, @tagName(source));
        while (peripherals.CLOCKS.sys.status.read().source != expected_source) {}
    }
};

pub fn init() void {
    const change: Config_Change = comptime .init(get_config(), null);
    change.run();
}

pub fn apply_config(comptime config: anytype, comptime previous_config: anytype) void {
    const parsed = comptime if (@TypeOf(config) == Parsed_Config) config else parse_config(config);
    const previous_parsed = comptime if (@TypeOf(previous_config) == Parsed_Config) previous_config else parse_config(previous_config);
    apply_parsed_config(parsed, previous_parsed);
}

fn apply_parsed_config(comptime parsed: Parsed_Config, comptime old: Parsed_Config) void {
    const change: Config_Change = comptime .init(parsed, old);
    change.run();
}

// TODO read runtime Parsed_Config from registers
// TODO apply runtime Parsed_Config

pub const rosc = struct {
    pub const Params = struct {
        range: union(enum) {
            low: [8]Drive_Strength,
            medium: [6]Drive_Strength,
            high: [4]Drive_Strength,
        },
        divisor: u6, // 1 - 32

        pub const default: Params = .{
            .range = .{ .low = .{
                .@"1x", .@"1x", .@"1x", .@"1x",
                .@"1x", .@"1x", .@"1x", .@"1x",
            } },
            .divisor = 16,
        };
    };

    // warning: this will cause a lockup if currently being used for the sys clk
    pub fn disable() void {
        peripherals.ROSC.control.modify(.{
            .enabled = .disabled,
        });
    }

    pub fn enable(comptime params: Params) void {
        const ctrl = peripherals.ROSC.control.read();

        const final_divisor = encode_divisor(params.divisor);

        if (ctrl.enabled != .enabled) {
            configure_drive_strength(params, false);

            peripherals.ROSC.output_divisor.write(.{ .divisor = final_divisor });

            peripherals.ROSC.control.write(.{
                .range = switch (params.range) {
                    .low => .low,
                    .medium => .medium,
                    .high => .high,
                },
                .enabled = .enabled,
            });
        } else if (switch (ctrl.range) {
            .low => false,
            .medium => params.range == .low,
            .high => params.range == .low or params.range == .medium,
            else => true,
        }) {
            peripherals.ROSC.output_divisor.write(.{ .divisor = comptime encode_divisor(32) });
            peripherals.ROSC.control.write(.{
                .range = switch (params.range) {
                    .low => .low,
                    .medium => .medium,
                    .high => .high,
                },
                .enabled = .enabled,
            });

            configure_drive_strength(params, true);

            peripherals.ROSC.output_divisor.write(.{ .divisor = final_divisor });
        } else {
            peripherals.ROSC.output_divisor.write(.{ .divisor = comptime encode_divisor(16) });

            configure_drive_strength(params, true);

            switch (params.range) {
                .low => {},
                .medium => if (ctrl.range == .low) {
                    peripherals.ROSC.control.write(.{
                        .range = .medium,
                        .enabled = .enabled,
                    });
                },
                .high => {
                    if (ctrl.range == .low) {
                        peripherals.ROSC.control.write(.{
                            .range = .medium,
                            .enabled = .enabled,
                        });
                        peripherals.ROSC.control.write(.{
                            .range = .high,
                            .enabled = .enabled,
                        });
                    } else if (ctrl.range == .medium) {
                        peripherals.ROSC.control.write(.{
                            .range = .high,
                            .enabled = .enabled,
                        });
                    }
                },
            }

            peripherals.ROSC.output_divisor.write(.{ .divisor = final_divisor });
        }
    }

    fn configure_drive_strength(comptime params: Params, comptime gradual: bool) void {
        comptime var drive: [8]Drive_Strength = undefined;
        comptime switch (params.range) {
            .low => |stages| @memcpy(&drive, &stages),
            inline else => |stages| {
                var min_drive_strength: Drive_Strength = .@"1x";
                for (stages) |stage| {
                    if (@backingInt(stage) > @backingInt(min_drive_strength)) {
                        min_drive_strength = stage;
                    }
                }
                const num_default_stages = drive.len - stages.len;
                @memset(drive[0..num_default_stages], min_drive_strength);
                @memcpy(drive[num_default_stages..], &stages);
            },
        };

        if (gradual) {
            while (true) {
                var drive0 = peripherals.ROSC.drive0.read();
                if (drive0.stage0 != drive[0]) {
                    drive0.stage0 = next_drive_strength(drive0.stage0, drive[0]);
                } else if (drive0.stage1 != drive[1]) {
                    drive0.stage1 = next_drive_strength(drive0.stage1, drive[1]);
                } else if (drive0.stage2 != drive[2]) {
                    drive0.stage2 = next_drive_strength(drive0.stage2, drive[2]);
                } else if (drive0.stage3 != drive[3]) {
                    drive0.stage3 = next_drive_strength(drive0.stage3, drive[3]);
                } else break;
                peripherals.ROSC.drive0.write(drive0);
            }

            while (true) {
                var drive1 = peripherals.ROSC.drive1.read();
                if (drive1.stage4 != drive[4]) {
                    drive1.stage4 = next_drive_strength(drive1.stage4, drive[4]);
                } else if (drive1.stage5 != drive[5]) {
                    drive1.stage5 = next_drive_strength(drive1.stage5, drive[5]);
                } else if (drive1.stage6 != drive[6]) {
                    drive1.stage6 = next_drive_strength(drive1.stage6, drive[6]);
                } else if (drive1.stage7 != drive[7]) {
                    drive1.stage7 = next_drive_strength(drive1.stage7, drive[7]);
                } else break;
                peripherals.ROSC.drive1.write(drive1);
            }
        } else {
            peripherals.ROSC.drive0.write(.{
                .stage0 = drive[0],
                .stage1 = drive[1],
                .stage2 = drive[2],
                .stage3 = drive[3],
            });
            peripherals.ROSC.drive1.write(.{
                .stage4 = drive[4],
                .stage5 = drive[5],
                .stage6 = drive[6],
                .stage7 = drive[7],
            });
        }
    }

    fn next_drive_strength(current: Drive_Strength, target: Drive_Strength) Drive_Strength {
        if (@backingInt(current) < @backingInt(target)) {
            return switch (current) {
                .@"1x" => .@"2x",
                .@"2x" => .@"3x",
                .@"3x" => .@"4x",
                else => unreachable,
            };
        } else if (@backingInt(current) > @backingInt(target)) {
            return switch (current) {
                .@"2x" => .@"1x",
                .@"3x" => .@"2x",
                .@"4x" => .@"3x",
                else => unreachable,
            };
        }
        return target;
    }

    pub fn wait_for_stable() void {
        while (true) {
            const status = peripherals.ROSC.status.read();
            if (status.stable or !status.enabled) break;
        }
    }

    const Drive_Strength = reg_types.clk.ROSC_Stage_Drive_Strength;
    const Divisor = @TypeOf(peripherals.ROSC.output_divisor.read().divisor);

    fn encode_divisor(divisor: u6) Divisor {
        return switch (divisor) {
            1...31 => @fromBackingInt(@intCast(0xAA0 + @as(u12, divisor))),
            else => .div32,
        };
    }
};

const timing = @import("timing.zig");
const resets = @import("resets.zig");
const peripherals = @import("peripherals.zig");
const reg_types = @import("reg_types.zig");
const Pad_ID = @import("../rp2040.zig").Pad_ID;
const root = @import("root");
const microbe = @import("microbe");
const std = @import("std");
