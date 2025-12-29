#pragma once

static const uint16_t movrx_program_instructions[] = {
    0x8010, // put y
    0x8018, // put 0
    0x8019, // put 1
    0x801a, // put 2
    0x801b, // put 3

    0x8090, // get y
    0x8098, // get 0
    0x8099, // get 1
    0x809a, // get 2
    0x809b, // get 3

    0x8010, // mov rxfifo[y], isr
    0x8018, // mov rxfifo[0], isr
    0x8019, // mov rxfifo[1], isr
    0x801a, // mov rxfifo[2], isr
    0x801b, // mov rxfifo[3], isr
    
    0x8090, // mov osr, rxfifo[y]
    0x8098, // mov osr, rxfifo[0]
    0x8099, // mov osr, rxfifo[1]
    0x809a, // mov osr, rxfifo[2]
    0x809b, // mov osr, rxfifo[3]
};
