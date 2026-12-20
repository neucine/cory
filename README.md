# Cory

Cory is a small operating system kernel written in
[Cyna](https://cyna.dev). It boots in QEMU on AArch64 and RISC-V64 and starts a
simple command shell. The project is experimental.

## Get started

Install Cyna 0.10.0 and QEMU for the architecture you want to run. Put `cyna` on
your `PATH`, then clone the repository:

```sh
git clone https://github.com/neucine/cory.git
cd cory
tools/dev.sh normal
```

The check builds the user programs and kernel, boots QEMU, runs a short shell
script, and verifies its output. To open the shell yourself, run:

```sh
tools/dev.sh build-run-aarch64
```

Use `tools/dev.sh build-run-riscv64` for RISC-V64. Press `Ctrl-C` to leave QEMU.
Set `CYNA=/path/to/cyna` if the compiler is outside your `PATH`.

## What works

The shell can list files, print text, show processes, and start user programs.
Cory currently runs in QEMU; it has no general hardware support yet.

For the available build and test commands, run `tools/dev.sh` without arguments.
