# ronq

Run several commands in parallel with prefixed output, or run a foreground
command alongside background commands defined in `ronq.toml`.

## Usage

Raw commands (always treated as shell commands):

```sh
./ronq "echo hello" "sleep 1; echo done"
```

Each command's stdout and stderr are prefixed with `[command]` and run
concurrently.

Config mode uses `./ronq.toml` in the current directory:

```toml
[configs.dev]
bg = ["python3 -m http.server"]
fg = "npm run dev"
```

```sh
./ronq dev
```

`fg` is required and runs in the foreground. `bg` is optional and accepts a
single string or an array of strings. Background output is prefixed with
`[bg:<name>]`, and background process groups are terminated when the foreground
command exits. ronq exits with the foreground command's exit status in config
mode. A single argument matching a config name runs that config; otherwise it
is treated as a raw command.

## Install from a release

Tagged releases (`v*`) publish prebuilt archives and a `SHA256SUMS` file:

| Archive | Platform |
| --- | --- |
| `ronq-v0.1.0-linux-x86_64.tar.gz` | Linux x86_64, built on Ubuntu 24.04 |
| `ronq-v0.1.0-macos-arm64.tar.gz` | macOS arm64 (Apple Silicon), built on macOS 26 |

Download your platform's archive and `SHA256SUMS`. Extract only after the
checksum command prints `OK` for that archive:

```sh
# Linux
grep '  ronq-v0.1.0-linux-x86_64.tar.gz$' SHA256SUMS | sha256sum -c -
tar -xzf ronq-v0.1.0-linux-x86_64.tar.gz

# macOS
grep '  ronq-v0.1.0-macos-arm64.tar.gz$' SHA256SUMS | shasum -a 256 -c -
tar -xzf ronq-v0.1.0-macos-arm64.tar.gz
```

Each archive contains the `ronq` binary and this README in a directory named
after the archive. The Linux binary targets Ubuntu 24.04's glibc/libstdc++; on
older or different distributions, build from source.

### macOS unsigned binary

macOS release binaries are not notarized or signed with a Developer ID.
If Gatekeeper blocks the binary, you can build from source instead.

## Build from source

Requires GNU Make, a POSIX shell, a Blood compiler (`blood`), and Clang 16+ for
Blood's native backend. On macOS, `make` uses `/usr/bin/clang` by default; set
`BLOOD_CC` to override it.

```sh
make
make test
```

`make test` builds the debug binary, runs the Blood test suite, and runs the
integration tests. Release archives are built and tested with
`make test BLOOD_FLAGS="--release"`.
