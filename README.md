Using the DE0-Nano FPGA to create a MOSFET-characterization device that functions as a voltage sweeper, currentmeter, and spectrum analyzer

## Phase 1
FPGA sweeps (running increasingly higher frequency voltages) the gate voltage of the circuit and measures the resulting current 

## Phase 2
We design a CS amplifier based on the parameters calculated from Phase 1 & the FPGA measures the spectrum analyzer (gain/phase vs frequency applied) (so it applies a voltage to the circuit and plots the resulting output voltage). We predict the gain and corner frequencies of the circuit and compare them to what the spectrum analyzer told us

- First, design a common-source amplifier around your transistor and submit your
predictions. 

- Then build an FPGA instrument that measures the amplifier's actual frequency response.


# File format
```
├── .gitignore
├── README.md          # Quartus version, how to build/sim/run, team param set
├── rtl/               # synthesizable Verilog only
├── tb/                # testbenches + ADC SPI behavioral model
├── sim/               # Makefile and whatnot for simulations
├── quartus/           # .qpf, .qsf, .sdc, IP, .mif
├── python/            # reference models (sqrt/fit, DFT+CORDIC), LUT generator
├── scripts/           # TA's plotting script, UART capture
└── hardware/          # schematics, LTspice files, component values
```

# Working with the repo

**Tool versions:** Quartus Prime Lite `<version>` · Icarus Verilog `<iverilog -V>` · GTKWave `<version>`

## Quartus project
- Open `quartus/curve_tracer.qpf` with **File → Open Project**. Don't open the `.qsf` or the Verilog files by themselves.
- The `.qsf` refers to sources by relative path (`../rtl/*.v`), so the project builds from any clone location. Add new RTL files through **Project → Add/Remove Files in Project**, browsing to `../rtl/`, and then check that the new lines in the `.qsf` are relative and don't start with `C:/...`.
- Do not add files from `tb/` to the Quartus project. Quartus can't synthesize testbenches.
- Build output (`db/`, `incremental_db/`, `output_files/`) is git-ignored and regenerated on every compile.
- **Close Quartus before `git pull`**, because Quartus rewrites the `.qsf` when it exits. Before you commit the `.qsf`, run `git diff` on it and keep only the changes you meant to make.
- Device: Cyclone IV E `EP4CE22F17C6` (DE0-Nano). Program the board with `output_files/curve_tracer.sof` through **Tools → Programmer**.

## How the folders connect
| Folder | Used by | Notes |
|---|---|---|
| `rtl/` | Quartus and the simulations | Synthesizable Verilog-2001 only, shared by both |
| `tb/` | `sim/Makefile` | Testbenches (`tb_<module>.v`) and the ADC SPI model. They should end with `PASS` or `$fatal` |
| `python/` | `tb/`, `quartus/` | Writes test vectors and expected results (`.hex`) for the testbenches, and the sine LUT (`.hex`/`.mif`) |
| `quartus/` | Quartus | `.qpf`, `.qsf`, `.sdc`, and the memory init files |
| `scripts/` | PC | TA plotting script and UART capture. Run them while the board is connected |
| `hardware/` | n/a | Schematics, LTspice simulations, measured component values |

If you change a Python generator, rerun it and commit both the script and the regenerated `.hex`/`.mif` files.

## Simulation (Icarus + GTKWave)
Run from `sim/`:
```sh
make sim  TB=tb_sqrt     # compile rtl/*.v + tb/tb_sqrt.v and run it
make wave TB=tb_sqrt     # run it, then open the waveform in GTKWave
make clean               # delete sim/build/
```
- Output (`.vvp`, `.vcd`) goes to `sim/build/`, which is git-ignored.
- A testbench named `tb_<name>.v` should dump to `tb_<name>.vcd`. A matching `sim/tb_<name>.gtkw` stores the saved signal view, so commit it.
- `$readmemh` paths are relative to `sim/build/`, so the Makefile has to copy the `.hex` files there, or the path has to be passed in with `+define`.
- To add a new testbench, put `tb/tb_<name>.v` in place and run `make sim TB=tb_<name>`.