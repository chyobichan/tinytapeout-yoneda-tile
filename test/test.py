# SPDX-License-Identifier: Apache-2.0

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles


async def write_byte(dut, data, sel, en=0):
    dut.ui_in.value = data & 0xFF
    dut.uio_in.value = (en << 2) | (sel << 1)
    await ClockCycles(dut.clk, 1)
    dut.uio_in.value = (en << 2) | (sel << 1) | 1
    await ClockCycles(dut.clk, 1)
    dut.uio_in.value = (en << 2) | (sel << 1)
    await ClockCycles(dut.clk, 1)


async def run_op(dut, qs, ks, mask=0b1111):
    for lane in range(4):
        await write_byte(dut, qs[lane], sel=0)
        await write_byte(dut, ks[lane], sel=1, en=(mask >> lane) & 1)
    await ClockCycles(dut.clk, 3)


def golden(qs, ks, mask):
    score = 0
    best = -1
    dom = 3
    for lane in range(4):
        if (mask >> lane) & 1:
            prod = qs[lane] * ks[lane]
            score += prod
            if abs(prod) > best:
                best = abs(prod)
                dom = lane
    return score, dom


async def read_score(dut):
    dut.uio_in.value = 0
    await ClockCycles(dut.clk, 1)
    lo = int(dut.uo_out.value)
    dut.uio_in.value = 0b01000000
    await ClockCycles(dut.clk, 1)
    hi = int(dut.uo_out.value)
    dut.uio_in.value = 0
    v = (hi << 8) | lo
    return v - 65536 if v >= 32768 else v


@cocotb.test()
async def test_dot_product_and_monitor(dut):
    clock = Clock(dut.clk, 10, unit="us")
    cocotb.start_soon(clock.start())
    dut.ena.value = 1
    dut.ui_in.value = 0
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 2)

    cases = [
        ([3, 3, 3, 3], [4, 4, 4, 4], 0b1111),
        ([10, -5, 2, 7], [3, 4, -6, 1], 0b1111),
        ([127, 127, 127, 127], [127, 127, 127, 127], 0b0001),
        ([5, 5, 5, 5], [5, 5, 5, 5], 0b0000),
        ([-128, 1, 1, 1], [127, 1, 1, 1], 0b1111),
    ]
    for qs, ks, mask in cases:
        await run_op(dut, qs, ks, mask)
        exp_score, exp_dom = golden(qs, ks, mask)
        got = await read_score(dut)
        assert got == exp_score, f"score {got} != {exp_score} for {qs} {ks} {mask:b}"
        # monitor page 0, sel 7: {dominant_valid, dominant, last_mask, 0}
        dut.uio_in.value = 0b01111000
        await ClockCycles(dut.clk, 1)
        mon = int(dut.uo_out.value)
        dut.uio_in.value = 0
        assert (mon >> 1) & 0xF == mask, f"mask readback {mon:08b}"
        if mask:
            assert (mon >> 7) & 1 == 1, "dominant_valid should be 1"
            assert (mon >> 5) & 0x3 == exp_dom, f"dominant {(mon >> 5) & 3} != {exp_dom}"
        else:
            assert (mon >> 7) & 1 == 0, "dominant_valid should be 0 when all gated"
