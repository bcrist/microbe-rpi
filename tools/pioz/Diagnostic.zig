kind: Kind,
source_offset: u32,
source_len: u32,
param1: i32,
param2: i16,

pub const Kind = enum(u16) {
    non_relocatable_programs_overlap,
    insufficient_space_for_program,
    expected_program_name,
    expected_end_of_line,
    expected_expression,
    expected_value,
    expected_symbol_name,
    expected_end_of_expr,
    expected_open_bracket,
    expected_close_bracket,
    expected_less_than,
    expected_isr,
    expected_osr,
    expected_mov_source,
    expected_mov_dest,
    expected_x_y_or_osre,
    expected_x,
    expected_y,
    expected_zero,
    expected_decrement_eql_or_neql,
    expected_fifo_mode,
    expected_mov_status_kind,
    expected_clock_divisor,
    invalid_number,
    unresolvable_symbol,
    directive_invalid_outside_program,
    expression_result_overflows_i32,
    division_by_zero,
    negative_shift_amount,
    origin_after_instruction,
    origin_out_of_range,
    origin_already_set,
    origin_after_wrap_target,
    invalid_pio_version,
    pio_version_exceeds_max_allowed,
    pio_version_after_instruction,
    pio_version_already_set,
    pio_version_already_set_implicitly,
    put_get_not_supported_rp2040,
    invalid_raw_instruction_word,
    invalid_directive,
    instruction_outside_program,
    jump_outside_relocatable_program,
    expected_end_of_delay,
    jump_target_out_of_range,
    invalid_polarity,
    expected_in_source,
    expected_out_dest,
    fifo_mode_already_set,
    fifo_mode_already_set_implicitly,
    fifo_mode_after_instruction,
    fifo_threshold_out_of_range,
    no_rx_fifo_available,
    no_tx_fifo_available,
    rx_fifo_get_not_allowed,
    rx_fifo_put_not_allowed,
    rx_fifo_index_out_of_range,
    irq_index_out_of_range,
    multiple_irq_index_modes,
    exec_not_allowed,
    exec_requires_origin,
    bit_count_out_of_range,
    set_already_set,
    set_after_instruction,
    set_count_out_of_range,
    set_value_out_of_range,
    expected_side_set,
    side_set_already_set,
    side_set_after_instruction,
    side_set_not_allowed,
    side_set_out_of_range,
    side_set_count_out_of_range,
    optional_side_set_count_out_of_range,
    delay_out_of_range,
    gpio_index_out_of_range,
    pin_index_out_of_range,
    jmp_pin_offset_out_of_range,
    invalid_wait_instruction,
    unrecognized_instruction,
    wrap_target_already_set,
    wrap_source_already_set,
    wrap_source_without_previous_instruction,
    status_mode_already_set,
    status_mode_after_instruction,
    irq_status_mode_with_both_prev_and_next,
    irq_status_mode_not_supported_rp2040,
    irq_index_mode_not_supported_rp2040,
    clock_div_already_set,
    clock_div_after_instruction,
    clock_divisor_integer_out_of_range,
    clock_divisor_fraction_out_of_range,
    clock_divisor_fraction_must_be_zero,
    invalid_clock_divisor_fraction,
    in_count_out_of_range,
    in_count_out_of_range_rp2040,
    in_threshold_out_of_range,
    in_config_already_set,
    in_config_after_instruction,
    out_count_out_of_range,
    out_threshold_out_of_range,
    out_config_already_set,
    out_config_after_instruction,
    last_instruction_not_unconditional,
    last_instruction_not_jmp_or_wrap,
    wait_jmp_pin_not_supported_rp2040,
    mov_pindirs_not_supported_rp2040,

    pub fn message(self: Kind) []const u8 {
        return switch (self) {
            .non_relocatable_programs_overlap => "Non-relocatable programs overlap at address 0x{X}",
            .insufficient_space_for_program => "Insufficient free program memory; {} instructions required, but largest unused block is {} instructions",
            .expected_program_name => "Expected program name",
            .expected_end_of_line => "Expected end of line",
            .expected_expression => "Expected expression",
            .expected_value => "Expected constant value",
            .expected_symbol_name => "Expected symbol name",
            .expected_end_of_expr => "Expected `)` to terminate expression ",
            .expected_open_bracket => "Expected `[`",
            .expected_close_bracket => "Expected `]`",
            .expected_less_than => "Expected `<`",
            .expected_isr => "Move source must be ISR when destination is RXFIFO",
            .expected_osr => "Move destination must be OSR when source is RXFIFO",
            .expected_mov_source => "Invalid source for MOV (valid options are PINS, X, Y, NULL, STATUS, ISR, OSR)",
            .expected_mov_dest => "Invalid destination for MOV (valid options are PINS, X, Y, PINDIRS, EXEC, PC, ISR, OSR)",
            .expected_x_y_or_osre => "Expected X, Y, or OSRE",
            .expected_x => "Expected X",
            .expected_y => "Expected Y",
            .expected_zero => "Expected 0",
            .expected_decrement_eql_or_neql => "Expected `--`, `==`, or `!=`",
            .expected_fifo_mode => "Invalid FIFO mode (valid options are TX4_RX4/TXRX, TX8/TX, RX8/RX, TX4_PUT4/TXPUT, TX4_GET4/TXGET, TX4_GETPUT4/PUTGET/GETPUT)",
            .expected_mov_status_kind => "Invalid status mode (valid options are RXFIFO, TXFIFO, IRQ)",
            .expected_clock_divisor => "Invalid clock divisor value",
            .invalid_number => "Invalid number",
            .invalid_directive => "Invalid directive",
            .unrecognized_instruction => "Expected instruction or directive",
            .unresolvable_symbol => "Unresolvable symbol",
            .directive_invalid_outside_program => "Directive invalid outside program",
            .expression_result_overflows_i32 => "Constant expression overflows valid range [-0x10000000, 0x7FFFFFFF]",
            .division_by_zero => "Divisor may not be zero",
            .negative_shift_amount => "Bit shift amount may not be negative",
            .origin_already_set => "Origin has already been defined for this program",
            .pio_version_already_set => "PIO version has already been defined for this program",
            .pio_version_already_set_implicitly => "PIO version has already been implicitly set by another directive",
            .fifo_mode_already_set => "FIFO mode has already been defined for this program",
            .fifo_mode_already_set_implicitly => "FIFO mode has already been implicitly set by another directive",
            .set_already_set => "SET bit count has already been defined for this program",
            .side_set_already_set => "Side-set bit count has already been defined for this program",
            .status_mode_already_set => "MOV status mode has already been defined for this program",
            .clock_div_already_set => "Clock divisor has already been defined for this program",
            .in_config_already_set => "Input config has already been defined for this program",
            .out_config_already_set => "Output config has already been defined for this program",
            .wrap_target_already_set => "Wrap target has already been set for program",
            .wrap_source_already_set => "Wrap source has already been set for program",
            .origin_after_instruction => "`.origin` directive may not appear after instruction or `.word` directive",
            .pio_version_after_instruction => "`.pio_version` directive may not appear after instruction or `.word` directive",
            .fifo_mode_after_instruction => "`.fifo` directive may not appear after instruction or `.word` directive",
            .set_after_instruction => "`.set` directive may not appear after instruction or `.word` directive",
            .side_set_after_instruction => "`.side_set` directive may not appear after instruction or `.word` directive",
            .status_mode_after_instruction => "`.mov_status` directive may not appear after instruction or `.word` directive",
            .clock_div_after_instruction => "`.clock_div` directive may not appear after instruction or `.word` directive",
            .in_config_after_instruction => "`.in` directive may not appear after instruction or `.word` directive",
            .out_config_after_instruction => "`.out` directive may not appear after instruction or `.word` directive",
            .origin_after_wrap_target => "`.origin` directive may not appear after `.wrap_target` directive",
            .invalid_pio_version => "PIO version {} is invalid (valid options are 0/RP2040, 1/RP2350)",
            .invalid_raw_instruction_word => "Raw instruction word 0x{X} is outside the valid range [0, 0xFFFF]",
            .origin_out_of_range => "Origin address {} is outside the valid range [0, 31]",
            .jump_target_out_of_range => "Jump target address {} is outside the valid range [0, 31]",
            .fifo_threshold_out_of_range => "FIFO threshold of {} is outside the valid range [0, {}]",
            .rx_fifo_index_out_of_range => "RXFIFO index of {} is outside the valid range [0, 3]",
            .irq_index_out_of_range => "IRQ index of {} is outside the valid range of [0, 7]",
            .bit_count_out_of_range => "I/O bit count of {} is outside the valid range [1, 32]",
            .set_count_out_of_range => "SET bit count of {} is outside the valid range [0, 5]",
            .set_value_out_of_range => "SET value of 0x{X} is outside the valid range [0, 0x{X}]",
            .side_set_out_of_range => "Side-set value 0x{X} is outside the valid range [0, 0x{X}]",
            .side_set_count_out_of_range => "Side-set bit count of {} is outside the valid range [0, 5]",
            .optional_side_set_count_out_of_range => "Side-set bit count of {} is outside the valid range [0, 4]",
            .delay_out_of_range => "Delay of {} cycles is outside the valid range [0, {}]",
            .gpio_index_out_of_range => "Raw GPIO pin index of {} is outside the valid range [0, 31]",
            .pin_index_out_of_range => "Remapped GPIO pin index of {} is outside the valid range [0, 31]",
            .jmp_pin_offset_out_of_range => "JMPPIN offset of {} is outside the valid range [0, 3]",
            .clock_divisor_integer_out_of_range => "Clock divisor integer part is outside the valid range [1, 65536]",
            .clock_divisor_fraction_out_of_range => "Clock divisor fractional part is outside the valid range [0, 255]",
            .in_count_out_of_range => "Input pin count of {} is outside the valid range [1, 32]",
            .in_threshold_out_of_range => "Conditional push threshold of {} bits is outside the valid range [1, 32]",
            .out_count_out_of_range => "Output pin count of {} is outside the valid range [0, 32]",
            .out_threshold_out_of_range => "Conditional pull threshold of {} bits is outside the valid range [1, 32]",
            .pio_version_exceeds_max_allowed => "PIO version {} is disallowed by build options",
            .exec_not_allowed => "Dynamic execution (`OUT EXEC`, `MOV EXEC`, and `MOV PC`) are disallowd by build options",
            .exec_requires_origin => "Dynamic execution requires an explicit `.origin` directive",
            .instruction_outside_program => "Expected `.program` directive before instruction",
            .jump_outside_relocatable_program => "Jump target is outside of program, but program origin is not specified",
            .expected_end_of_delay => "Expected `]` to end instruction delay value",
            .invalid_polarity => "WAIT polarity of {} is outside the valid range [0, 1]",
            .expected_in_source => "Expected IN source (valid options are PINS, X, Y, NULL, ISR, OSR)",
            .expected_out_dest => "Expected OUT destination (valid options are PINS, X, Y, NULL/DISCARD, PINDIRS, PC, ISR, EXEC)",
            .no_rx_fifo_available => "PUSH instruction disallowed by FIFO mode; TX4_RX4/TXRX or RX8/RX required",
            .no_tx_fifo_available => "PULL instruction disallowd by FIFO mode RX8/RX",
            .rx_fifo_get_not_allowed => "RXFIFO GET operation is not permitted; check `.fifo` directive",
            .rx_fifo_put_not_allowed => "RXFIFO PUT operation is not permitted; check `.fifo` directive",
            .multiple_irq_index_modes => "Multiple IRQ index mode modifiers specified",
            .irq_status_mode_with_both_prev_and_next => "Multiple IRQ index mode modifiers specified",
            .expected_side_set => "Instruction is missing side-set or else `.side_set` must use `opt` suffix",
            .side_set_not_allowed => "This program has no side-set bits configured",
            .invalid_wait_instruction => "Invalid WAIT mode; expected GPIO, PIN, JMPPIN/JMP_PIN, or IRQ",
            .wrap_source_without_previous_instruction => "`.wrap` directive must appear after at least one instruction",
            .clock_divisor_fraction_must_be_zero => "Clock divisor fractional part must be zero when integer divisor is 65536",
            .invalid_clock_divisor_fraction => "Clock divisor fractional part must be a multiple of 1/256",
            .last_instruction_not_unconditional => "Expected final JMP instruction to be unconditional (otherwise use `.wrap`)",
            .last_instruction_not_jmp_or_wrap => "Expected program to end with an unconditional JMP instruction or `.wrap` directive",
            .put_get_not_supported_rp2040 => "RXFIFO PUT/GET operations not supported by PIO version 0",
            .in_count_out_of_range_rp2040 => "Input pin count of {} is invalid for PIO version 0; must be 32",
            .irq_status_mode_not_supported_rp2040 => "`.mov_status irq` is not supported by PIO version 0",
            .irq_index_mode_not_supported_rp2040 => "IRQ index modes `next` and `prev` are not supported by PIO version 0",
            .wait_jmp_pin_not_supported_rp2040 => "WAIT JMPPIN is not supported by PIO version 0",
            .mov_pindirs_not_supported_rp2040 => "MOV PINDIRS is not supported by PIO version 0",
        };
    }

    pub fn num_params(self: Kind) usize {
        return switch (self) {
            inline else => |k| {
                @setEvalBranchQuota(10_000);
                return comptime std.mem.countScalar(u8, k.message(), '{');
            },
        };
    }

    pub fn ensure_num_params(comptime self: Kind, comptime expected: usize) void {
        comptime {
            if (self.num_params() != expected) {
                @compileError(std.fmt.comptimePrint("Diagnostic string for {t} has {} params, but usage provides {} params", .{
                    self,
                    self.num_params(),
                    expected,
                }));
            }
        }
    }

    pub fn is_param1_unsigned(self: Kind) bool {
        return switch (self) {
            .non_relocatable_programs_overlap,
            .insufficient_space_for_program,
            => true,

            else => false,
        };
    }

    pub fn is_param2_unsigned(self: Kind) bool {
        return switch (self) {
            .insufficient_space_for_program,
            => true,

            else => false,
        };
    }
};

pub fn format(self: Diagnostic, w: *std.Io.Writer) !void {
    switch (self.kind) {
        inline else => |k| switch (comptime k.num_params()) {
            0 => try w.writeAll(k.message()),
            1 => {
                if (k.is_param1_unsigned()) {
                    try w.print(k.message(), .{
                        @as(u32, @intCast(self.param1)),
                    });
                } else {
                    try w.print(k.message(), .{
                        self.param1,
                    });
                }
            },
            2 => {
                if (k.is_param1_unsigned()) {
                    if (k.is_param2_unsigned()) {
                        try w.print(k.message(), .{
                            @as(u32, @intCast(self.param1)),
                            @as(u32, @intCast(self.param2)),
                        });
                    } else {
                        try w.print(k.message(), .{
                            @as(u32, @intCast(self.param1)),
                            self.param2,
                        });
                    }
                } else if (k.is_param2_unsigned()) {
                    try w.print(k.message(), .{
                        self.param1,
                        @as(u32, @intCast(self.param2)),
                    });
                } else {
                    try w.print(k.message(), .{
                        self.param1,
                        self.param2,
                    });
                }
            },
            else => @compileError("Too many parameters in message for diagnostic type " ++ @tagName(k)),
        },
    }
}

pub fn format_all(temp: std.mem.Allocator, diagnostics: []const Diagnostic, source: [:0]const u8, t: std.Io.Terminal) !void {
    var notes: std.ArrayList(console.Source_Span) = .empty;
    defer notes.deinit(temp);
    try notes.ensureUnusedCapacity(temp, diagnostics.len);

    var arena: std.heap.ArenaAllocator = .init(temp);
    defer arena.deinit();

    for (diagnostics) |diag| {
        const note = try arena.allocator().print("{f}", .{diag});
        notes.appendAssumeCapacity(.{
            .offset = diag.source_offset,
            .len = diag.source_len,
            .note = note,
        });
    }

    try console.print_context(source, notes.items, t.writer, 160, .{
        .enable_styling = t.mode == .escape_codes,
    });
}

const Diagnostic = @This();

const console = @import("console");
const std = @import("std");
