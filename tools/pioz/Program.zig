name: []const u8,
pio_version: pio.PIO_Version,
pio_instance: u2 = 0,
state_machine: u2 = 0,
constants: []const Constant = &.{},
origin: u5 = 0,
len: u6 = 0,
wrap: pio.Wrap_Config = .default,

/// If the program had an explicit .origin directive, this will be cleared.
is_relocatable: bool = true,

/// Corresponds to SMx_CLKDIV
clock_div: pio.Clock_Divisor = .default,

/// Corresponds to SMx_EXECCTRL.STATUS_SEL and SMx_EXECCTRL.STATUS_N
status_mode: pio.Status_Mode = .default,

/// Corresponds to SMx_SHIFTCTRL.FJOIN_RX, SMx_SHIFTCTRL.FJOIN_TX, SMx_SHIFTCTRL.FJOIN_RX_PUT, SMx_SHIFTCTRL.FJOIN_RX_GET
fifo_mode: pio.FIFO_Mode = .default,

in: pio.Input_Config = .default,
out: pio.Output_Config = .default,
set: pio.Set_Config = .default,
side_set: pio.Side_Set_Config = .default,

/// Corresponds to SMx_EXECCTRL.JMP_PIN
jmp_pin: u5 = 0,

const Constant = @import("Constant.zig");
const pio = @import("rp_common").pio;
