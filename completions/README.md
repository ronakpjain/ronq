# Shell completions

Bash and zsh completions for `ronq`. Both source directly and complete config
names dynamically from `ronq --list` (one config name per line), along with
`--help`, `--list`, `--dry-run`, `--strict`, `--check`, `--jobs`, and `--`.
Config names and flags are passed as data, never evaluated, so spaces and
shell metacharacters in config names are handled safely.

## Bash

Add this line to `~/.bashrc` (use the actual path to your ronq checkout or
installation):

```sh
source /path/to/ronq/completions/ronq.bash
```

Then open a new shell or reload: `source ~/.bashrc`.

## Zsh

Run `compinit` and source the completion from `~/.zshrc`. The script also
initializes `compinit` itself if needed:

```zsh
autoload -Uz compinit && compinit
source /path/to/ronq/completions/ronq.zsh
```

Then open a new shell or reload: `source ~/.zshrc`.

## How it works

- `ronq --list` is called each time config names are completed, so completions
  reflect the `./ronq.toml` in the current directory.
- Config names are completed as the first positional argument, before `--`, or
  after option flags such as `--strict` or `--jobs 4`. After the first
  positional command/config, only dash-prefixed options are completed.
- Options are completed after `-` or `--`; `--` ends option completion.
- `--jobs` consumes the next word as its value.
- Both implementations read `ronq --list` line by line without `eval` or
  word-splitting, and let the shell escape candidates with spaces safely.

## Tests

Runnable, isolated shell tests use a temporary `PATH` with a stub `ronq` that
implements `--list`:

```sh
./completions/tests/run.sh
```

You can also run the individual suites directly:

```sh
bash completions/tests/test.bash
zsh completions/tests/test.zsh
```
