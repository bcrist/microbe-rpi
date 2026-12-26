pub const Instruction = packed struct(u16) {
    details: Details,
    delay_and_side_set: u5,
    opcode: Opcode,

    pub const Opcode = enum(u3) {
        jmp = 0,
        wait = 1,
        in = 2,
        out = 3,
        push_pull_put_get = 4,
        mov = 5,
        irq = 6,
        set = 7,
    };

    pub const Details = packed union(u8) {
        jmp: packed struct(u8) {
            addr: u5,
            condition: Condition,
        },
        wait: packed struct(u8) {
            index: u5,
            source: enum(u2) {
                gpio = 0,
                pin = 1,
                //irq = 2, use Details.wait_irq instead!
                jmp_pin = 3, // index must be in [0,3]
            },
            polarity: enum(u1) {
                wait_until_low = 0,
                wait_until_high = 1,
            },
        },
        wait_irq: packed struct(u8) {
            index: u3,
            index_mode: IRQ_Index_Mode,
            _reserved5: u2 = 2,
            clear_irq_when_done: bool,
        },
        in: packed struct(u8) {
            count: u5, // 0 => 32 bits
            source: enum(u3) {
                pins = 0,
                x = 1,
                y = 2,
                null = 3,
                isr = 6,
                osr = 7,
                _,
            },
        },
        out: packed struct(u8) {
            count: u5, // 0 => 32 bits
            dest: enum(u3) {
                pins = 0,
                x = 1,
                y = 2,
                discard = 3,
                pindirs = 4,
                pc = 5,
                isr = 6,
                exec = 7,
            },
        },
        push_pull_put_get: packed struct(u8) {
            _reserved0: u4 = 0,
            is_put_get: bool,
            _reserved5: u2 = 0,
            is_pull_get: bool,
        },
        push: packed struct(u8) {
            _reserved0: u5 = 0,
            wait_until_fifo_not_full: bool,
            unless_under_threshold: bool,
            _reserved7: u1 = 0,
        },
        pull: packed struct(u8) {
            _reserved0: u5 = 0,
            wait_until_fifo_not_empty: bool,
            unless_under_threshold: bool,
            _reserved7: u1 = 1,
        },
        put: packed struct(u8) { // aka mov to rxfifo
            index: u2,
            _reserved2: u1 = 0,
            index_mode: Put_Get_Index_Mode,
            _reserved4: u4 = 1,
        },
        get: packed struct(u8) { // aka mov from rxfifo
            index: u2,
            _reserved2: u1 = 0,
            index_mode: Put_Get_Index_Mode,
            _reserved4: u4 = 9,
        },
        mov: packed struct(u8) {
            source: enum(u3) {
                pins = 0,
                x = 1,
                y = 2,
                null = 3,
                status = 5,
                isr = 6,
                osr = 7,
                _,
            },
            op: enum(u2) {
                identity = 0,
                complement = 1,
                bitreverse = 2,
                _,
            },
            dest: enum(u3) {
                pins = 0,
                x = 1,
                y = 2,
                pindirs = 3,
                exec = 4,
                pc = 5,
                isr = 6,
                osr = 7,
            },
        },
        irq: packed struct(u8) {
            index: u3,
            index_mode: IRQ_Index_Mode,
            wait_until_cleared: bool,
            clear: bool,
            _reserved7: u1 = 0,
        },
        set: packed struct(u8) {
            immediate: u5,
            dest: enum(u3) {
                pins = 0,
                x = 1,
                y = 2,
                pindirs = 4,
                _,
            },
        },
    };

    pub const Condition = enum(u3) {
        always = 0,
        x_is_zero = 1,
        x_is_not_zero_postdec = 2,
        y_is_zero = 3,
        y_is_not_zero_postdec = 4,
        x_is_not_y = 5,
        pin = 6,
        osre_is_zero = 7,
    };

    pub const IRQ_Index_Mode = enum(u2) {
        absolute_same_pio = 0,
        absolute_prev_pio = 1,
        relative_same_pio = 2,
        absolute_next_pio = 3,
    };

    pub const Put_Get_Index_Mode = enum(u1) {
        y = 0,
        immediate = 1,
    };

    /// Assumes this instruction was assembled without an explicit `.origin` directive,
    /// so all raw JMP targets were generated assuming the program origin is 0.
    pub fn relocate(self: Instruction, program_origin: u5, program_len: u6) !Instruction {
        if (self.opcode == .jmp) {
            if (self.details.jmp.addr >= program_len) return error.InvalidJumpTarget;
            var copy = self;
            copy.details.jmp.addr += program_origin;
            return copy;
        }
        return self;
    }

    pub fn fmt(self: Instruction, side_set: pio.Side_Set_Config) Formatter {
        return .{
            .insn = self,
            .side_set = side_set,
        };
    }

    pub const Formatter = struct {
        insn: Instruction,
        side_set: pio.Side_Set_Config,

        pub fn format(self: Formatter, w: *std.Io.Writer) !void {
            switch (self.insn.opcode) {
                .jmp => {
                    try w.writeAll("jmp");
                    switch (self.insn.details.jmp.condition) {
                        .always => {},
                        .x_is_zero => try w.writeAll(" !x"),
                        .x_is_not_zero_postdec => try w.writeAll(" x--"),
                        .y_is_zero => try w.writeAll(" !y"),
                        .y_is_not_zero_postdec => try w.writeAll(" y--"),
                        .x_is_not_y => try w.writeAll(" x!=y"),
                        .pin => try w.writeAll(" pin"),
                        .osre_is_zero => try w.writeAll(" !osre"),
                    }
                    try w.print(" #{X:0>2}", .{self.insn.details.jmp.addr});
                },
                .wait => {
                    try w.writeAll("wait");
                    if (self.insn.details.wait_irq._reserved5 == 2) {
                        try w.print(" {}", .{@intFromBool(self.insn.details.wait_irq.clear_irq_when_done)});
                        switch (self.insn.details.wait_irq.index_mode) {
                            .absolute_same_pio => try w.print(" irq {}", .{self.insn.details.wait_irq.index}),
                            .absolute_prev_pio => try w.print(" irq prev {}", .{self.insn.details.wait_irq.index}),
                            .relative_same_pio => try w.print(" irq {} rel", .{self.insn.details.wait_irq.index}),
                            .absolute_next_pio => try w.print(" irq next {}", .{self.insn.details.wait_irq.index}),
                        }
                    } else {
                        try w.print(" {}", .{@backingInt(self.insn.details.wait.polarity)});
                        switch (self.insn.details.wait.source) {
                            .gpio => try w.print(" gpio {}", .{self.insn.details.wait.index}),
                            .pin => try w.print(" pin {}", .{self.insn.details.wait.index}),
                            .jmp_pin => {
                                if (self.insn.details.wait.index == 0) {
                                    try w.writeAll(" jmppin");
                                } else {
                                    try w.print(" jmppin {}", .{self.insn.details.wait.index});
                                }
                            },
                        }
                    }
                },
                .in => {
                    try w.writeAll("in ");
                    switch (self.insn.details.in.source) {
                        .pins, .x, .y, .null, .isr, .osr => {
                            try w.writeAll(@tagName(self.insn.details.in.source));
                        },
                        _ => {
                            try w.print("source{}", .{@backingInt(self.insn.details.in.source)});
                        },
                    }
                    try w.print(" {}", .{self.insn.details.in.count});
                },
                .out => {
                    try w.writeAll("out ");
                    try w.writeAll(@tagName(self.insn.details.out.dest));
                    try w.print(" {}", .{self.insn.details.out.count});
                },
                .push_pull_put_get => {
                    const is_push_or_put = self.insn.details.push._reserved7 == 0;
                    if (self.insn.details.push._reserved0 == 0) {
                        if (is_push_or_put) {
                            try w.writeAll("push");
                            if (self.insn.details.push.unless_under_threshold) {
                                try w.writeAll(" iffull");
                            }
                        } else {
                            try w.writeAll("pull");
                            if (self.insn.details.pull.unless_under_threshold) {
                                try w.writeAll(" ifempty");
                            }
                        }
                        if (self.insn.details.push.wait_until_fifo_not_full) {
                            try w.writeAll(" block");
                        } else {
                            try w.writeAll(" noblock");
                        }
                    } else if (self.insn.details.get._reserved4 == 1) {
                        var bad = self.insn.details.get._reserved2 != 0;
                        if (self.insn.details.get.index_mode == .y and self.insn.details.get.index != 0) {
                            bad = true;
                        }
                        if (is_push_or_put) {
                            try w.writeAll("mov rxfifo[");
                            switch (self.insn.details.put.index_mode) {
                                .y => try w.writeByte('y'),
                                .immediate => try w.print("{}", .{self.insn.details.put.index}),
                            }
                            try w.writeAll("], isr");
                            if (self.insn.details.put._reserved4 != 1) {
                                bad = true;
                            }
                        } else {
                            try w.writeAll("mov osr, rxfifo[");
                            switch (self.insn.details.get.index_mode) {
                                .y => try w.writeByte('y'),
                                .immediate => try w.print("{}", .{self.insn.details.get.index}),
                            }
                            try w.writeByte(']');
                            if (self.insn.details.get._reserved4 != 9) {
                                bad = true;
                            }
                        }
                        if (bad) {
                            try w.writeAll(" // invalid!");
                        }
                    }
                },
                .mov => {
                    try w.writeAll("mov ");
                    try w.writeAll(@tagName(self.insn.details.mov.dest));
                    try w.writeAll(", ");
                    switch (self.insn.details.mov.op) {
                        .identity => {},
                        .complement => try w.writeByte('~'),
                        .bitreverse => try w.writeAll("::"),
                        _ => {},
                    }
                    switch (self.insn.details.mov.source) {
                        .pins, .x, .y, .null, .status, .isr, .osr => {
                            try w.writeAll(@tagName(self.insn.details.mov.source));
                        },
                        _ => {
                            try w.print("source{}", .{@backingInt(self.insn.details.mov.source)});
                        },
                    }
                    switch (self.insn.details.mov.op) {
                        .identity, .complement, .bitreverse => {},
                        _ => try w.writeAll(" // invalid op!"),
                    }
                },
                .irq => {
                    try w.writeAll("irq");
                    switch (self.insn.details.irq.index_mode) {
                        .absolute_same_pio => {},
                        .absolute_prev_pio => try w.writeAll(" prev"),
                        .relative_same_pio => {},
                        .absolute_next_pio => try w.writeAll(" next"),
                    }

                    if (self.insn.details.irq.wait_until_cleared) {
                        if (self.insn.details.irq.clear) {
                            try w.writeAll(" clear set");
                        } else {
                            try w.writeAll(" wait");
                        }
                    } else if (self.insn.details.irq.clear) {
                        try w.writeAll(" clear");
                    } else {
                        try w.writeAll(" set");
                    }

                    try w.print(" {}", .{self.insn.details.irq.index});

                    switch (self.insn.details.irq.index_mode) {
                        .absolute_same_pio => {},
                        .absolute_prev_pio => {},
                        .relative_same_pio => try w.writeAll(" rel"),
                        .absolute_next_pio => {},
                    }

                    if (self.insn.details.irq._reserved7 != 0) {
                        try w.writeAll(" // invalid!");
                    }
                },
                .set => {
                    try w.writeAll("set ");
                    switch (self.insn.details.set.dest) {
                        .pins, .x, .y, .pindirs => {
                            try w.writeAll(@tagName(self.insn.details.set.dest));
                        },
                        _ => {
                            try w.print("dest{}", .{@backingInt(self.insn.details.set.dest)});
                        },
                    }
                    try w.print(" 0x{X}", .{self.insn.details.set.immediate});
                },
            }

            var delay_val = self.insn.delay_and_side_set;
            var ss_val: u5 = 0;
            var has_side_set = false;

            if (self.side_set.count > 0) {
                has_side_set = true;
                var delay_bits: u3 = 5 - self.side_set.count;

                if (self.side_set.optional) {
                    has_side_set = (self.insn.delay_and_side_set & 0x10) != 0;
                    delay_bits -= 1;
                }

                const delay_mask: u5 = @intCast((@as(u32, 1) << delay_bits) - 1);
                delay_val = self.insn.delay_and_side_set & delay_mask;

                const ss_mask: u5 = @intCast((@as(u32, 1) << self.side_set.count) - 1);
                ss_val = (self.insn.delay_and_side_set >> delay_bits) & ss_mask;
            }

            if (has_side_set) {
                try w.print(" side {}", .{ss_val});
            }

            if (delay_val > 0) {
                try w.print(" [{}]", .{delay_val});
            }
        }
    };
};

const pio = @import("rp_common").pio;
const std = @import("std");
