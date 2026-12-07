Using the DE0-Nano FPGA to create a MOSFET-characterization device that functions as a voltage sweeper, currentmeter, and spectrum analyzer

## Phase 1
FPGA sweeps (running increasingly higher frequency voltages) the gate voltage of the circuit and measures the resulting current 

## Phase 2
We design a CS amplifier based on the parameters calculated from Phase 1 & the FPGA measures the spectrum analyzer (gain/phase vs frequency applied) (so it applies a voltage to the circuit and plots the resulting output voltage). We predict the gain and corner frequencies of the circuit and compare them to what the spectrum analyzer told us

- First, design a common-source amplifier around your transistor and submit your
predictions. 

- Then build an FPGA instrument that measures the amplifier's actual frequency response.
