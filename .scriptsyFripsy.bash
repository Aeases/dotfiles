#!/bin/bash
ccg () { gcc ./$1 -o $1.bin && ./$1.bin; rm "$1.bin"; }

egpuRun () { __NV_PRIME_RENDER_OFFLOAD=1 __GLX_VENDOR_LIBRARY_NAME=nvidia __VK_LAYER_NV_optimus=NVIDIA_only "$@"; }

removeNvCache () { rm -r ~/.nv/; rm -r ~/.cache/nvidia/; }
