# Event-Triggered Circular Trace Buffer

A synthesizable 8-bit × 16-entry circular trace recorder written in Verilog-2005 (`trace_recorder_top.v`), verified with a self-checking testbench (`tb.v`), and synthesized to a gate-level netlist using Yosys.

## Why This Exists

When debugging digital hardware or internal buses, seeing what happens *after* a fault occurs is rarely enough—you also need the clock cycles leading *up to* the event. A circular trace buffer solves this by continuously recording incoming bus cycles into a fixed-size memory, overwriting the oldest entries until a specific trigger condition hits. Once triggered, it captures a programmable window of post-trigger cycles, freezes the memory so new traffic cannot corrupt the trace, and lets an external reader extract all 16 samples in strict chronological order.

---

## Architecture & Datapath

```text
                   trig_mask [7:0]   trig_pattern [7:0]
                          |                  |
                          v                  v
                  +----------------------------------+
   events [7:0] ->|  Masked Trigger Comparator       |-> trig_hit
        |         +----------------------------------+
        |                                    |
        |         +----------------------------------+
        |   arm ->|  4-State Control FSM             |-> capture_done
        |   rst ->|  (IDLE->ARMED->POST_CAP->READOUT)|-> wr_en
        |         +----------------------------------+
        |                          |
        v                          v
+----------------------------------------------------+
|  16x8 Circular Memory & Write Pointer              |
|  mem[0:15], wr_ptr[3:0], wrapped                   |
+----------------------------------------------------+
                                   |
                                   v
+----------------------------------------------------+
|  Chronological Readout Logic                       |
|  rd_ptr[3:0] = wrapped ? next_wr_ptr : 4'd0        |
+----------------------------------------------------+
                                   |
                                   v
                             rd_data [7:0]
```

### How the Four Blocks Work Together

1. **Masked Trigger Comparator:**
   Evaluates `(trig_mask != 8'h00) && ((events & trig_mask) == (trig_pattern & trig_mask))` combinationally on every cycle. Masking allows triggering on specific bit fields (such as an opcode or error flag) while ignoring unrelated bus lines. Setting `trig_mask` to `8'h00` explicitly disables triggering so an unconfigured mask cannot cause a false trigger.

2. **4-State Control FSM:**
   Manages the capture lifecycle across `IDLE`, `ARMED`, `POST_CAPTURE`, and `READOUT`. If `post_samples` is set to `0`, the FSM skips `POST_CAPTURE` and transitions directly from `ARMED` into `READOUT` on the trigger cycle so no extra samples are written.

3. **16 × 8-Bit Circular Memory:**
   While `wr_en` is high (`ARMED` or `POST_CAPTURE`), `events` is written into `mem[wr_ptr]` on every rising clock edge. The 4-bit write pointer rolls over naturally modulo-16 (`15 -> 0`), and a sticky `wrapped` flag records whether the buffer has completed at least one full pass.

4. **Chronological Readout Unwrapping:**
   Because a circular buffer overwrites old data once full, the oldest valid sample is not always at address `0`:
   - If `wrapped == 0`, the buffer never filled up, so readout starts at index `4'd0`.
   - If `wrapped == 1`, the oldest surviving entry sits at the exact slot that would have been overwritten next (`next_wr_ptr`).
   
   Before entering `READOUT`, `rd_ptr` continuously tracks this starting index. Once in `READOUT`, asserting `rd_en` increments `rd_ptr` one slot per clock cycle. Internally, the 16 memory bytes are packed into a 128-bit bus (`mem_flat`) and sliced via indexed part-select (`mem_flat[{rd_ptr, 3'b000} +: 8]`), synthesizing cleanly into a 16-to-1 multiplexer without simulator array-sensitivity quirks.

---

## Port Interface

| Port | Direction | Width | Description |
| :--- | :---: | :---: | :--- |
| `clk` | Input | 1 | System clock; all registers update on `posedge clk` |
| `rst` | Input | 1 | Active-high synchronous reset |
| `arm` | Input | 1 | Moves FSM from `IDLE` to `ARMED` to begin recording |
| `events` | Input | 8 | Incoming 8-bit event or bus data |
| `trig_mask` | Input | 8 | Bitmask selecting active trigger bits (`0x00` disables trigger) |
| `trig_pattern` | Input | 8 | Target pattern matched against `events & trig_mask` |
| `post_samples` | Input | 4 | Number of post-trigger cycles (`0` to `15`) captured before freeze |
| `rd_en` | Input | 1 | Advances `rd_ptr` by one slot per clock cycle during `READOUT` |
| `rd_data` | Output | 8 | Byte stored at the current `rd_ptr` location |
| `capture_done` | Output | 1 | High when post-trigger capture finishes and memory is locked |

---

## FSM State Encoding

| State | Encoding | Behavior |
| :--- | :---: | :--- |
| `IDLE` | `2'd0` | Buffer inactive; waits for `arm == 1` |
| `ARMED` | `2'd1` | Continuously writes `events` into `mem[wr_ptr]` until `trig_hit` |
| `POST_CAPTURE` | `2'd2` | Captures `post_samples` additional cycles while decrementing `post_cnt` |
| `READOUT` | `2'd3` | Deasserts `wr_en`, sets `capture_done = 1`, and outputs stored bytes on `rd_en` |

---

## Verification & Waveforms

The self-checking testbench (`tb.v`) drives inputs on `negedge clk` to maintain clean setup/hold margins against `posedge clk` sampling and tests the full capture-and-readout sequence:

1. **Pre-Trigger Wrap-Around:** Streams 20 sequential bytes (`0x10` through `0x23`), forcing `wr_ptr` to wrap past `0xF` (`0x10`–`0x17` get overwritten; `0x18`–`0x23` remain as the 12 pre-trigger samples) and setting `wrapped = 1`.
2. **Trigger & Post-Trigger Window:** Injects `0xEE` (`trig_mask = 8'hFF`, `post_samples = 4'd3`), followed by `0xA1`, `0xA2`, and `0xA3`.
3. **Freeze & Noise Immunity:** Drives `0x99` onto `events` for 3 cycles after `capture_done` asserts to verify that `wr_en` stays low and memory contents do not change.
4. **Chronological Readout Check:** Pulses `rd_en` for 16 cycles and verifies that `rd_data` outputs `0x18`..`0x23`, `0xEE`, `0xA1`, `0xA2`, `0xA3` in exact order.

<img width="992" height="432" alt="waveform" src="https://github.com/user-attachments/assets/3e1902f0-3b9d-4746-bbca-ed8db257a537" />


In the waveform above:
- `wr_ptr` rolls over from `f` to `0` around `195 ns`, asserting `wrapped`.
- `trig_hit` pulses for one cycle when `events` reaches `ee`, moving `state` from `1` (`ARMED`) to `2` (`POST_CAPTURE`) and loading `post_cnt = 3`.
- After `a1`, `a2`, and `a3` are stored, `state` locks at `3` (`READOUT`), `capture_done` goes high, and `wr_ptr` freezes despite `events` changing to `99`.
- During readout, `rd_ptr` starts at `8` (the oldest valid slot) and steps through `8..f` and `0..7`.

---

## Gate-Level Synthesis (Yosys)

Synthesizing `trace_recorder_top.v` with `yosys` (`synth -top trace_recorder_top`) completes with **0 warnings** and **0 inferred latches**:

| Hardware Resource | Cell Count | Implementation Details |
| :--- | :---: | :--- |
| **Memory Flip-Flops** | 128 | `$_DFFE_PP_` (16 × 8-bit clock-enabled DFFs; Yosys infers per-byte enable gating so only the active `wr_ptr` slot updates) |
| **Control & Pointer FFs** | 17 | `9 $_SDFFE_PP0P_`, `4 $_SDFF_PP0_`, `4 $_DFF_P_` (`state`, `post_cnt`, `wr_ptr`, `rd_ptr`, `wrapped`) |
| **Multiplexers** | 69 | `$_MUX_` (16-to-1 8-bit readout mux tree and pointer selection logic) |
| **Combinational Gates** | 297 | `AND`, `NAND`, `OR`, `NOR`, `XOR`, `XNOR`, `NOT` (masked comparator and 4-bit adders) |
| **Total Standard Cells** | **511** | **145 total flip-flops**, **0 latches** |

---

## Running Locally

Built and tested using open-source tools on macOS:

```bash
# 1. Compile and run simulation
iverilog -g2005 -Wall -o sim.out trace_recorder_top.v tb.v
vvp sim.out

# 2. Inspect VCD waveforms
surfer dump.vcd

# 3. Run RTL-to-gate synthesis
yosys -p "read_verilog trace_recorder_top.v; synth -top trace_recorder_top; stat"
```

---

---

##RTL-to-GDSII Physical Design (SkyWater 130nm)

Took `trace_recorder_top` through the open-source **OpenLane 2** ASIC flow targeting the **SkyWater 130nm (`sky130A`)** PDK at a **100 MHz (`10.0 ns`)** clock target.

![SkyWater 130nm Physical Layout](layout.png)

### Physical Sign-Off & PPA Metrics

| Parameter | Result | Corner / Notes |
| :--- | :--- | :--- |
| **Process / Standard Cell Library** | SkyWater 130nm (`sky130_fd_sc_hd`) | OpenLane 2 Classic Flow (78 stages) |
| **Die Area** | `18,547.6 µm²` | ~`136 µm × 136 µm` |
| **Core Area** | `14,313.7 µm²` | `59.88%` standard-cell utilization |
| **Standard-Cell Count** | `939` cells (`8,570.72 µm²`) | Includes CTS buffers, well taps, and decaps |
| **Worst Setup Slack (WNS)** | `+2.38 ns` (`+5.29 ns` reg-to-reg) | `max_ss_100C_1v60` (~`131 MHz` $F_{\max}$) |
| **Worst Hold Slack (WNS)** | `+0.13 ns` | `min_ff_n40C_1v95` |
| **Total Power** | `1.63 mW` | `tt_025C_1v80` @ 100 MHz |
| **DRC / LVS / Antenna** | **Passed / Passed / Passed** | `Circuits match uniquely` in Netgen |

