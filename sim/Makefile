# creates terminal commands that run several commands under the hood
IVFLAGS = -g2012 -Wall -I ../rtl
BUILD   = build

# usage: make sim TB=tb_sqrt
TB ?= tb_sqrt

# make sim TB=tb_uart_tx
sim:
	mkdir -p $(BUILD)
	iverilog $(IVFLAGS) -o $(BUILD)/$(TB).vvp ../tb/$(TB).v ../rtl/*.v
	cd $(BUILD) && vvp $(TB).vvp

# make wave (after make sim)
wave: sim
	gtkwave $(BUILD)/$(TB).vcd $(TB).gtkw &

# make clean
clean:
	rm -rf $(BUILD)