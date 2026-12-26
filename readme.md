# Microbe Raspberry Pi Chips

> [!IMPORTANT]
> This project has moved to [codeberg.org/bcrist/microbe](https://codeberg.org/bcrist/microbe) and will no longer be updated here.

This repository contains Microbe support for Raspberry Pi microcontrollers (specifically the RP2040).

## Usage
Add microbe to your `build.zig.zon` dependencies:
```bash
zig fetch --save https://codeberg.org/bcrist/microbe-rpi
```

Set up your `build.zig`:
```zig
const microbe = @import("microbe");
const std = @import("std");

pub fn build(b: *std.Build) void {
    microbe.addExecutable(.{
        .root_module = b.path("..."),
        .chip = ...
    });
}
```

## TODO

* bin to uf2 converter
* UART implementation
* Bus implementation
* Dual core support
* PIO support
* Use optimized FP routines from ROM
* Use optimized integer division from ROM
