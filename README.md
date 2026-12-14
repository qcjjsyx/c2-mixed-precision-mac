# C2 Mixed-Precision MAC

C2 is a Verilog-2001 mixed-precision multiply-accumulate core and a parameterizable compute array. It includes an input converter and supports floating-point, block-scaled and integer modes. This is a compute block, not a standalone NPU: it does not include memory, a host interface, or an inference runtime.

## Compile

Install Icarus Verilog and run from the repository root:

```sh
iverilog -g2001 -Wall -s mac_core -t null -f hardware/filelists/new_arch_mac_c2.f
iverilog -g2001 -Wall -s mac_array -t null -f hardware/filelists/mac_array_c2.f
```

The first command checks the core; the second checks the array and input converter. These are elaboration checks, not functional simulations.

## Simulate

With Python 3.10+, pytest, Icarus Verilog and vvp, run:

```sh
PYTHONPATH=hardware/verification python3 -B -m pytest -q -p no:cacheprovider hardware/verification/tests/test_mac_array.py
```

The tests compare directed, synthetic stimulus at the RTL array interface against a Python reference, including interleaving, readback, and multiple array shapes. No model weights or process libraries are needed.

## License

[MIT](LICENSE).
