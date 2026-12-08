.PHONY: sim wave clean

IVFLAGS = -g2012 -Wall -I ../rtl
BUILD   = build
RTL     = $(wildcard ../rtl/*.v)

# Remembers the last testbench run by `sim` so `make wave` can reuse it.
# Make reads this file itself, so it works in cmd and in bash.
-include .last_tb.mk
# Command-line TB wins, then the last remembered TB, then the default.
TB ?= $(if $(strip $(LAST_TB)),$(strip $(LAST_TB)),tb_uart_tx)

ifeq ($(OS),Windows_NT)
  MKDIR = if not exist $(BUILD) mkdir $(BUILD)
  RMDIR = if exist $(BUILD) rmdir /s /q $(BUILD)
  OPEN  = start "" gtkwave
else
  MKDIR = mkdir -p $(BUILD)
  RMDIR = rm -rf $(BUILD)
  OPEN  = gtkwave
endif

sim: # make sim TB=tb_uart_tx
	@echo Running testbench $(TB)
	$(MKDIR)
	iverilog $(IVFLAGS) -o $(BUILD)/$(TB).vvp ../tb/$(TB).v $(RTL)
	cd $(BUILD) && vvp $(TB).vvp
	>.last_tb.mk echo LAST_TB=$(TB)

wave: sim
	$(OPEN) $(BUILD)/$(TB).vcd

clean:
	$(RMDIR)