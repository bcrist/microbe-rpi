pub const PIO_Version = enum {
    v0, // RP2040
    v1, // RP2350
};

pub const Wrap_Config = struct {
    /// Corresponds to SMx_EXECCTRL.WRAP_TOP
    source: u5,

    /// Corresponds to SMx_EXECCTRL.WRAP_BOTTOM
    target: u5,

    pub const default: Wrap_Config = .{
        .source = 31,
        .target = 0,
    };
};

pub const Input_Config = struct {
    /// Corresponds to SMx_PINCTRL.IN_BASE
    /// valid range [0, 31]
    base_gpio: u5,

    /// Corresponds to SMx_SHIFTCTRL.IN_COUNT
    /// valid range [1, 32]
    count: u6,

    /// Corresponds to SMx_SHIFTCTRL.IN_SHIFTDIR
    shift: Shift_Direction,

    /// Corresponds to SMx_SHIFTCTRL.PUSH_THRESH, SMx_SHIFTCTRL.AUTOPUSH
    conditional_push: FIFO_Conditional_Access_Config,

    pub const default: Input_Config = .{
        .base_gpio = 0,
        .count = 32,
        .shift = .right,
        .conditional_push = .default,
    };
};

pub const Output_Config = struct {
    /// Corresponds to SMx_PINCTRL.OUT_BASE
    /// valid range [0, 31]
    base_gpio: u5,

    /// Corresponds to SMx_PINCTRL.OUT_COUNT
    /// valid range [0, 32]
    count: u6,

    /// Corresponds to SMx_SHIFTCTRL.OUT_SHIFTDIR
    shift: Shift_Direction,

    /// Corresponds to SMx_SHIFTCTRL.PULL_THRESH, SMx_SHIFTCTRL.AUTOPULL
    conditional_pull: FIFO_Conditional_Access_Config,

    /// Corresponds to SMx_EXECCTRL.OUT_STICKY, SMx_EXECCTRL.OUT_EN_SEL, SMx_EXECCTRL.INLINE_OUT_EN
    mode: Output_Mode,

    pub const default: Output_Config = .{
        .base_gpio = 0,
        .count = 0,
        .shift = .right,
        .conditional_pull = .default,
        .mode = .normal,
    };
};

pub const Output_Mode = union(enum) {
    /// If several state machines have overlapping output GPIO ranges, the pin state is determined by the most recent SM to perform an OUT instruction.
    /// If multiple SMs output to the same pin on the same cycle, priority is determined by SM number (highest number is preferred).
    /// Priority between SMs in different PIO instances is irrelevant because the GPIO FUNCSEL has to be configured to a specific PIO instance.
    normal,

    /// When an OUT instruction is not currently active, the state machine will act as if the last executed one was still the current instruction.
    /// This means a sticky-out SM's data will always override any outputs from lower-numbered SMs, and can only be overridden by a higher priority SM for
    /// a single cycle, unless that SM is also sticky.
    sticky,

    /// One bit of output data will be used to conditionally allow (1) or inhibit (0) the rest of the OUT instruction.  The payload is the bit index to
    /// use and must be < Output_Config.count.
    conditional: u5,

    /// Same as `.conditional`, but an allowed write also enables the `.sticky` mode behavior, and an inhibited write also disables the `.sticky` mode behavior.
    conditional_sticky: u5,
};

pub const Set_Config = struct {
    /// Corresponds to SMx_PINCTRL.SET_BASE
    /// valid range [0, 31]
    base_gpio: u5,

    /// Corresponds to SMx_PINCTRL.SET_COUNT
    /// valid range [0, 5]
    count: u3,

    pub const default: Set_Config = .{
        .base_gpio = 0,
        .count = 5,
    };
};

pub const Side_Set_Config = struct {
    /// Corresponds to SMx_PINCTRL.SIDESET_BASE
    /// valid range [0, 31]
    base_gpio: u5,

    /// Corresponds to SMx_PINCTRL.SIDESET_COUNT
    /// valid range [0, 5] ([0, 4] when optional == true)
    count: u3,

    /// Corresponds to SMx_EXECCTRL.SIDE_EN
    /// When true, reduces maximum valid `count` by 1
    optional: bool,

    /// Corresponds to SMx_EXECCTRL.SIDE_PINDIR
    mode: enum {
        pins,
        pin_dirs,
    },

    pub const default: Side_Set_Config = .{
        .base_gpio = 0,
        .count = 0,
        .optional = false,
        .mode = .pins,
    };
};

pub const FIFO_Mode = enum {
    tx4_rx4,
    tx8,
    rx8,
    tx4_put4,
    tx4_get4,
    tx4_getput4,

    pub const default: FIFO_Mode = .tx4_rx4;
};

pub const Clock_Divisor = struct {
    /// valid range [1,65536]
    int: u17,

    frac: u8,

    pub const default: Clock_Divisor = .{
        .int = 1,
        .frac = 0,
    };
};

pub const FIFO_Conditional_Access_Config = struct {
    /// valid range [1, 32]
    threshold: u6,

    auto: bool,

    pub const default: FIFO_Conditional_Access_Config = .{
        .threshold = 32,
        .auto = false,
    };
};

pub const Shift_Direction = enum {
    left, // IN instructions place bits in the LSBs of the ISR.  OUT instructions take bits from the MSBs of the OSR.
    right, // IN instructions place bits in the MSBs of the ISR.  OUT instructions take bits from the LSBs of the OSR.
};

pub const Status_Mode = union(enum) {
    /// valid range [0, 0], [0, 4] or [0, 8] depending on fifo mode
    txfifo_less_than: u4,

    /// valid range [0, 0], [0, 4] or [0, 8] depending on fifo mode
    rxfifo_less_than: u4,

    irq_set: u3,
    irq_set_next_pio: u3,
    irq_set_prev_pio: u3,

    pub const default: Status_Mode = .{ .txfifo_less_than = 0 };
};
