.PHONY: sim wave clean

IVFLAGS = -g2012 -Wall -I ../rtl
BUILD   = build
# All RTL sources, Verilog and SystemVerilog
RTL     = $(wildcard ../rtl/*.v) $(wildcard ../rtl/*.sv)
# -s $(TB) below makes the testbench the only top module (the TB module name must match
# its file name), so TracerBodeAnalyzer is not simulated alongside every testbench.
# Simulation-only models that live in tb/ (e.g. adc128s022_model.sv), named *_model.sv
MODELS  = $(wildcard ../tb/*_model.sv)
# Optional extra iverilog options, e.g. a parameter override:
#   make sim TB=tb_curve_chain_adc IVEXTRA=-Ptb_curve_chain_adc.I_MAX_UA=30000
IVEXTRA ?=

# Remembers the last testbench run by `sim` so `make wave` can reuse it.
# Make reads this file itself, so it works in cmd and in bash.
-include .last_tb.mk
# Command-line TB wins, then the last remembered TB, then the default.
TB ?= $(if $(strip $(LAST_TB)),$(strip $(LAST_TB)),tb_uart_tx)

# Testbench source: tb/<TB>.sv if it exists, otherwise tb/<TB>.v
TB_SRC  = $(firstword $(wildcard ../tb/$(TB).sv) $(wildcard ../tb/$(TB).v))

# Pick commands by the shell make actually uses, not by the OS:
# on Windows, make may run cmd.exe or a Unix shell (Git Bash, MSYS2).
# cmd's echo keeps the quotes; a Unix shell's echo removes them.
ifeq ($(shell echo "q"),"q")
  RMDIR = if exist $(BUILD) rmdir /s /q $(BUILD)
  OPEN  = start "" gtkwave
else
  RMDIR = rm -rf $(BUILD)
  OPEN  = gtkwave
  BG    = &
endif
# make checks for the folder itself, so plain mkdir works in either shell
MKDIR = $(if $(wildcard $(BUILD)),,mkdir $(BUILD))

sim: # make sim TB=tb_uart_tx
	$(if $(TB_SRC),,$(error No testbench found: ../tb/$(TB).sv or ../tb/$(TB).v))
	@echo Running testbench $(TB_SRC)
	$(MKDIR)
	iverilog $(IVFLAGS) $(IVEXTRA) -s $(TB) -o $(BUILD)/$(TB).vvp $(TB_SRC) $(RTL) $(MODELS)
	cd $(BUILD) && vvp $(TB).vvp
	>.last_tb.mk echo LAST_TB=$(TB)

wave: sim
	$(OPEN) $(BUILD)/$(TB).vcd $(BG)

clean:
	$(RMDIR)