# SPI–SRAM Interface (SystemVerilog)

An SPI front end for SRAM with two independent data paths, selected by `bidir_en`.

**Status:** passes behavioural simulation in Vivado 2019.1 (SPI mode 0, behavioural SRAM model). Synthesis, timing and FPGA testing are pending.

## Architecture

```
bidir_en = 0  (unidirectional)
spi_master_tx -> spi_slave_rx -> 4-byte assembler -> piso (32-bit) -> sram_serial_out

bidir_en = 1  (bidirectional)
spi_master_trx <-> spi_slave_trx <-> sram_controller <-> SRAM bus (32 words x 32 bits)
```

Both masters and slaves are inside `spi_top`. The host side passes bytes in with `tx_data` / `tx_valid` / `tx_ready` and, in bidirectional mode, receives them on `rx_data` / `rx_valid`.

## Files

| File | Module | Purpose |
|---|---|---|
| `RTL/spi_top.sv` | `spi_top` | Connects both paths and holds the 4-byte assembler |
| `RTL/spi_master.sv` | `spi_master_tx` | Unidirectional SPI master (transmit only) |
| `RTL/spi_slave.sv` | `spi_slave_rx` | Unidirectional SPI slave (receive only) |
| `RTL/spi2_master.sv` | `spi_master_trx` | Bidirectional SPI master |
| `RTL/spi2_slave.sv` | `spi_slave_trx` | Bidirectional SPI slave |
| `RTL/piso.sv` | `piso` | Parallel-in, serial-out shift register |
| `RTL/sram_controller.sv` | `sram_controller` | Decodes commands and drives the SRAM bus |
| `SIM/spi_top_tb.sv` | `spi_top_tb` | Self-checking testbench |

### Parameters of `spi_top`

| Parameter | Default | Meaning |
|---|---|---|
| `CLK_DIV` | 4 | System clock cycles per half period of `sclk` |
| `CPOL` | 0 | Idle level of `sclk` |
| `CPHA` | 0 | Sampling phase |

Reset (`rst_n`) is asynchronous and active low.

## Host interface

- Put the byte on `tx_data` and set `tx_valid` high.
- `tx_ready` is high while the selected master is idle. The byte is accepted on a rising `clk` edge where `tx_valid` and `tx_ready` are both high. Then set `tx_valid` low.
- `busy` is high while the selected master is transferring a byte, in either mode.
- In bidirectional mode, `rx_valid` pulses for one clock cycle when `rx_data` holds a new byte.
- Change `bidir_en` only when `busy` and `piso_busy` are both low.

## Unidirectional path

1. The host sends four bytes. The first byte becomes the lowest byte of the word, so `FF, EE, CD, AB` gives `ABCDEEFF`.
2. The word is loaded into the PISO.
3. It is shifted out on `sram_serial_out`, most significant bit first, one bit per system clock while `piso_busy` is high.

The PISO can also be driven by hand with `piso_load`, `piso_in` and `piso_shift`.

## Bidirectional path: command format

Each transaction is a command byte, an address byte, then data.

| Command bits | Meaning |
|---|---|
| `[0]` | 0 = write, 1 = read |
| `[5:1]` | Number of 32-bit words (0 to 31) |
| `[7:6]` | Ignored |

The address is taken from bits `[4:0]` of the second byte. It increases after each word and wraps from 31 to 0.

| Operation | Bytes sent |
|---|---|
| Write 1 word | `02`, address, 4 data bytes |
| Write 2 words | `04`, address, 8 data bytes |
| Read 1 word | `03`, address, 4 dummy bytes |
| Read 2 words | `05`, address, 8 dummy bytes |

Data bytes are sent least significant byte first. Each byte is sent most significant bit first. A word count of 0 returns the controller to idle after the address byte.

### SRAM bus timing

`ce_n`, `we_n` and `oe_n` are active low. A write strobe lasts one clock cycle. On a read, `rdata` is captured one clock cycle after `oe_n` goes low, so the memory must respond within that time.

## How to run the simulation

1. In Vivado, add the files in `RTL/` as design sources.
2. Add `SIM/spi_top_tb.sv` as a simulation source and set `spi_top_tb` as top.
3. Run Behavioral Simulation, then enter `run all` in the Tcl console.

The testbench uses a 100 MHz clock, `CLK_DIV = 4`, SPI mode 0 and a behavioural 32 x 32-bit SRAM model.

It should print `TOP TB PASSED (0 errors)`.

## Test results

| Test | Checks | Result |
|---|---|---|
| T1 | Unidirectional SPI to PISO | Pass |
| T2 | Single-word SRAM read | Pass |
| T3 | Zero-length burst | Pass |
| T4 | Manual PISO shift | Pass |
| T5 | Burst write with address wrap, then readback | Pass |
| T6 | Burst read with address wrap | Pass |
| T7 | Reset after a command byte | Pass |
| T8 | Reset during SRAM read | Pass |
| T9 | Reset during SRAM write | Pass |
| T10 | Reset in the middle of a bidirectional SPI byte | Pass |

## Waveforms

### Unidirectional SPI to PISO (T1)
![T1 PISO](SIM/T1_piso.png)

Bytes `FF`, `EE`, `CD`, `AB` are received and assembled. The testbench captures all 32 serial output bits as `ABCDEEFF`.

### Single-word SRAM read (T2)
![T2 SRAM read](SIM/T2_sram_read.png)

The master sends read command `03` and address `04`, then four dummy bytes. The word `ABCDEEFF` returns on `rx_data` as `FF`, `EE`, `CD`, `AB`.

### SRAM burst write (T5)
![T5 burst write](SIM/T5_burst_write.png)

A two-word burst writes `55AA33CC` to address 31, then `99667711` to address 0, showing that the address wraps around.

### Reset during an SRAM write (T9)
![T9 reset during write](SIM/T9_reset_write.png)

At the cursor, a write of `5A5A5A5A` to address 7 has just started (`ce_n` and `we_n` low). Reset arrives before the model's next clock edge, so `mem[7]` (eighth entry in the list) keeps `DEADBEEF`. This verifies the simulated controller and model only, not what a real SRAM would do if a write were interrupted.

## Bugs found and fixed during integration

1. **Read data shifted by one more bit on each byte.** The bidirectional slave released its transmit register one `sclk` edge early in mode 0. It now waits for the eighth falling edge.
2. **Controller out of step after a read.** It returned to idle before the last dummy byte arrived and treated that byte as a command. The `S_RD_DRAIN` state now waits for it.

## Not yet verified

- Synthesis and timing
- FPGA hardware
- SPI modes 1, 2 and 3
- Behaviour with a real SRAM cell

