#!/usr/bin/env python3
"""Gain table of the sound board's attenuators (sheet 3), printed as a Verilog case body."""
R = [20e3, 10e3, 4.7e3, 2.2e3, 1e3, 470]            # each 0 bit: one to +5 V and one to ground


def gain(code):
    load = 2 / 39e3 + 1 / 5.8e3 + sum(2 / r for i, r in enumerate(R) if not code >> i & 1)
    return (1 / 4.7e3) / (1 / 4.7e3 + load)


for i in range(63):
    print(f"            6'h{i:02X}: gain = 8'd{round(255 * gain(i) / gain(63))};")
print("            default: gain = 8'd255;")
