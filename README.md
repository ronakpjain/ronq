# ronq

Run several commands in parallel with prefixed output, or run a foreground
command alongside background commands defined in `ronq.toml`.

## Usage

Raw commands (always treated as shell commands):

```sh
./ronq "echo hello" "sleep 1; echo done"
```

Each command's stdout and stderr are prefixed with `[command]` and run
concurrently. By default raw mode waits for every command but exits 0 even if
a command exits nonzero or fails to spawn (legacy behavior); pass `--strict`
to exit 1 if any raw command fails. Pass `--jobs N` (`--jobs=N`) to run at most
`N` raw commands at a time; queued commands launch in their original order as
slots free up and keep the prefix color assigned by their argument position.

Set a non-empty `NO_COLOR` environment variable to disable ronq's ANSI color
and reset sequences on all output prefixes and error lines. An unset or empty
`NO_COLOR` keeps the default colored prefixes, and child command output bytes
are passed through unchanged either way.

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

### Options

Options are recognized only before the first command operand; everything from
the first normal argument onward is preserved as a command. `--` stops option
parsing and treats all remaining arguments as literal raw commands, even if one
matches a config name or looks like an option.

```sh
./ronq --help          # print usage to stdout and exit 0
./ronq --list          # print sorted config names from ./ronq.toml, one per line
./ronq --dry-run demo  # preview resolved commands without spawning anything
./ronq --strict <cmd>  # raw commands: wait for all, exit 1 if any fails
./ronq --jobs 2 <cmd> ...  # raw commands: run at most 2 concurrently
./ronq -- <cmd> ...    # literal raw commands (skip config-name matching)
```

`--list` reads `./ronq.toml` and exits 1 with an error if the file is missing
or invalid; it does not take command arguments and cannot be combined with
`--dry-run` or `--strict`. `--help` takes precedence over other flags and
operands.

`--dry-run` resolves raw commands or a config and prints one line per command,
labeling each with `raw:`, `fg:`, or `bg:` (foreground first, then background
commands in config order) without spawning any process:

```text
$ ./ronq --dry-run "echo hi"
raw: echo hi
$ ./ronq --dry-run dev
fg: npm run dev
bg: python3 -m http.server
```

`--dry-run` rejects missing operands (including `--dry-run --`) and still
reports parse errors for a single operand. It combines with `--`
to preview literal raw operands (`--dry-run -- demo` prints `raw: demo` even
when a config named `demo` exists). `--` with no operands is rejected as
missing arguments.

`--strict` applies only to raw commands (one or many), including raw commands
selected with `--`: it waits for every spawned command to finish, then exits 1
if any command exited nonzero, was terminated by a signal, or failed to spawn
(or wait). It never short-circuits or kills remaining commands; all output is
still prefixed as usual. `--strict` rejects config mode (`--strict dev` exits 1 with an error and
runs nothing). `--dry-run --strict` only prints
the preview and exits 0, since no commands are spawned. `--strict` with missing
operands is rejected.

`--jobs N` applies only to raw commands (one or many), including literal raw
commands selected with `--`. `N` must be a positive decimal integer; `0`,
negative numbers, non-numeric values, and a missing value exit 1. The default is
unlimited parallelism. `--jobs` combines with `--strict` (wait for all limited
commands and exit 1 if any fails) and with `--dry-run` (preview only, spawn
nothing, exit 0). Config mode rejects `--jobs` unless `--dry-run` is previewing,
and `--list` rejects `--jobs`. Repeating `--jobs` before the first operand is an
error.

### Flag combinations

| Combination | Behavior |
| --- | --- |
| `--help` with anything | Print usage to stdout, exit 0 |
| `--list` with operands | Error, exit 1 |
| `--list` with `--dry-run`, `--strict`, or `--jobs` | Error, exit 1 |
| `--dry-run` with raw or config | Print `raw:`/`fg:`/`bg:` preview, spawn nothing, exit 0 |
| `--dry-run` with `--strict` or `--jobs` | Preview only, spawn nothing, exit 0 |
| `--strict` with raw or `--` literal raw | Run all, exit 1 on any failure, else 0 |
| `--strict` with config name | Error, exit 1, run nothing |
| `--jobs N` with raw or `--` literal raw | Run at most `N` concurrently, exit per `--strict` |
| `--jobs N` with config name | Error, exit 1, run nothing |
| Repeated boolean flags before first operand | Accepted; flag remains set |
| Repeated `--jobs` before first operand | Error, exit 1 |
| Options after first operand | Preserved as literal command arguments |
| `--` with no operands | Error (missing arguments), exit 1 |

### Background labels

`bg_names` is optional and customizes the `<name>` in each background prefix:

```toml
[configs.dev]
bg = ["python3 -m http.server", "npm run watch:css"]
bg_names = ["api", "web"]
fg = "npm run dev"
```

It must be an array with the same length as `bg`. Each label must be nonempty,
unique within the config, and contain only ASCII letters, digits, `_`, or `-`.
Without `bg_names`, a single background command uses `[bg:<config>]` and
multiple commands use `[bg:<config>#1]`, `[bg:<config>#2]`, and so on. With
`bg_names`, output uses `[bg:<label>]` instead, such as `[bg:api]` and
`[bg:web]` above.

### Config files

Validate `./ronq.toml` without running any configured commands:

```sh
./ronq --check
```

The command exits non-zero when `ronq.toml` is missing or invalid, and reports
the number of valid configs on success.

Create a minimal starter `./ronq.toml`:

```sh
./ronq --init
```

The file is created atomically with exclusive creation. Existing files and
symlinks are never overwritten; `--init` reports an error instead.

## Split mode

`--split` runs exactly two shell commands side by side in real, independent
PTYs (`/bin/sh -c <command>`), emulating each screen with `pkg/vt` and drawing
both through `pkg/terminal`. It requires a TTY on stdin and stdout; otherwise it
exits 1 with an error.

```sh
./ronq --split "npm run dev" "tail -f server.log"
```

The layout has a header row of tabs (when the terminal is at least 3 rows tall)
and one divider column (when it is at least 3 columns wide). The focused pane's
tab is marked with a trailing `*` inside its index, e.g. `[1*] ...` versus
`[2] ...`, and is drawn with an accent background.

Controls:

- `Ctrl-]` switches focus between the two panes. It is reserved for split mode
  and is not sent to the focused command.
- Left-clicking inside a pane switches focus to that pane. Clicks are not sent
  to a command unless that focused pane's program enabled mouse tracking;
  mouse, wheel, drag, paste, and focus events are then translated into the
  mode that pane requested.
- Keyboard input, `Ctrl-C`, and bracketed paste go only to the focused pane.
  Each pane keeps its own terminal modes, including alternate screen, bracketed
  paste, mouse tracking, and Kitty keyboard flags.
- Terminal resizes reflow both pane emulators and resize both child PTYs.

When a pane's command exits, its tab appends `[exit N]` (or `[signal N]`) and
the pane remains visible while the other pane keeps running. If the focused
pane exits first, focus moves to the surviving pane. Closing the surviving pane
(or pressing `Ctrl-D` at its prompt) ends split mode. The exit status is `0`
only when both commands exit 0; otherwise it is the first non-zero exit code
(128 + signal for a signaled command, 1 if unknown). `SIGINT`/`SIGTERM` sent to
ronq itself terminate the panes, clean up children, restore the terminal, and
exit 128 + signal.

Limitations: split mode always has exactly two panes, uses `/bin/sh`, and does
not provide scrollback browsing inside panes (scrollback is retained by each
VT emulator, but the split view stays on the live viewport). Pixel-resolution
mouse coordinates from outer terminals with SGR-pixel reporting are not mapped
into child pixel coordinates. On terminals narrower than 3 columns the divider
is omitted; at width 1 only the left pane is visible. Outer terminals must
support raw mode and basic ANSI/VT sequences.

## Install from a release

Tagged releases (`v*`) publish prebuilt archives and a `SHA256SUMS` file:

| Archive | Platform |
| --- | --- |
| `ronq-v1.1.0-linux-x86_64.tar.gz` | Linux x86_64, built on Ubuntu 24.04 |
| `ronq-v1.1.0-macos-arm64.tar.gz` | macOS arm64 (Apple Silicon), built on macOS 26 |

Download your platform's archive and `SHA256SUMS`. Extract only after the
checksum command prints `OK` for that archive:

```sh
# Linux
grep '  ronq-v1.1.0-linux-x86_64.tar.gz$' SHA256SUMS | sha256sum -c -
tar -xzf ronq-v1.1.0-linux-x86_64.tar.gz

# macOS
grep '  ronq-v1.1.0-macos-arm64.tar.gz$' SHA256SUMS | shasum -a 256 -c -
tar -xzf ronq-v1.1.0-macos-arm64.tar.gz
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

`make test` builds the debug binary and runs the Blood test suite.
Release archives are built and tested with
`make test BLOOD_FLAGS="--release"`.

## Per-config working directory

Add optional `cwd` to a config to run both its foreground and background
commands in that directory. Paths are relative to the directory where `ronq`
is started, or may be absolute. The path is passed to the child process
natively rather than interpolated into the shell, so spaces and shell
metacharacters are preserved literally.

```toml
[configs.dev]
cwd = "web app"
bg = ["python3 -m http.server"]
fg = "npm run dev"
```

If the directory is invalid, `ronq` reports a startup error and exits with
status 1 without running the config's commands. Foreground exit statuses and
signal forwarding are unchanged.
