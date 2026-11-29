# claude0

[Русская версия](README_RU.md)

A single-file Windows batch launcher that runs several Claude desktop windows at once, each with its own login and data.
Put `claude0.cmd` on `PATH` and run it once per window.

```bat
claude0
claude0
```

The first run opens Claude with profile slot 0. The second run, while the first window is still open, opens slot 1. No extra Windows users, no services, no admin rights.

Useful for keeping a personal and a work account open side by side, or for checking something in a clean profile.

## Naming

The behaviour is picked from the **file name**. Copy or rename `claude0.cmd`:

```
claude[<n>].cmd
```

| File name | Runs |
|---|---|
| `claude0.cmd` | the first free slot, starting from 0 |
| `claude3.cmd` | the first free slot, starting from 3 |
| `claude.cmd` | Claude with its default profile, no slot search |

A slot is free when no running `Claude.exe` uses its profile directory. Run `claude0` three times and you get slots 0, 1 and 2. Close slot 1, and the next run takes slot 1 again.

Slot `<n>` is stored in `%LocalAppData%\Claude-Data\direct_<hash>`, where `<hash>` is the first 13 hex digits of SHA-256 of `<n>`. The directory is created on first use, so a slot keeps its login between runs.

All arguments go to Claude unchanged:

```bat
claude0 --disable-gpu
```

## Settings: `.env` files

Settings are read from `KEY=VALUE` files. Lines starting with `#` are comments.

- `claude.env` is shared by all copies.
- `<name>.env` is read only by the copy with that name, for example `claude0.env` by `claude0.cmd`. It overrides `claude.env`.

Both are looked up next to the `.cmd` file and in the current directory. Later files win:

1. `claude.env` next to the `.cmd`
2. `<name>.env` next to the `.cmd`
3. `claude.env` in the current directory
4. `<name>.env` in the current directory

| Key | Default | Purpose |
|---|---|---|
| `CLAUDE_DATA_ROOT` | `%LocalAppData%\Claude-Data` | Where slot directories are created |
| `CLAUDE_PROFILE_<n>` | — | A directory of your choice for slot `<n>` |
| `CLAUDE_WINGET_ID` | `Anthropic.Claude` | winget package used when Claude is not installed |
| any other key | — | A profile alias, see below |

```ini
# keep profiles on a drive that is backed up
CLAUDE_DATA_ROOT=D:\Claude-Data

# slot 0 gets a readable name
CLAUDE_PROFILE_0=D:\profiles\claude-personal

# aliases
work=D:\profiles\claude-work
test=D:\projs\scratch\claude-test
```

Every key becomes an environment variable of the launcher, and Claude inherits it.

## Profile aliases

If `--user-data-dir=<name>` names a key from a loaded `.env` file, the key's value is used as the path:

```bat
claude --user-data-dir=work
```

starts Claude with `D:\profiles\claude-work`. Only keys from `.env` files count, so a real path, or a name like `temp` that happens to be a system variable, is passed as is. With `--user-data-dir` on the command line there is no slot search.

## How it works

1. Finds the Claude package with `Get-AppxPackage` and takes `Claude.exe` from its install directory.
2. If Claude is not installed, runs `winget install --id Anthropic.Claude`.
3. Picks a slot: reads the command lines of running `Claude.exe` processes (`Win32_Process`) and skips slots whose directory is there.
4. Starts `Claude.exe --user-data-dir=<slot dir>` through `cmd /c start`. Claude is detached from the console, so its log does not end up in your terminal.

Claude desktop is an Electron app packaged as MSIX with full trust. Electron keeps the whole session in the `--user-data-dir` directory, so one directory is one login.

The PowerShell part lives at the end of `claude0.cmd` and is written to `%TEMP%\claude-launch.ps1` on every run. Windows PowerShell 5.1 is enough, it is built into Windows 10 and 11. winget is needed only for the automatic install.

Why not separate Windows users: see [MSIX_RND.md](MSIX_RND.md).

## Notes

- **`claude.cmd` and Claude Code.** If Claude Code is installed, a `claude.cmd` that comes earlier in `PATH` takes over the `claude` command. Keep the default-profile copy out of `PATH`, or call it something else.
- **Own directories for slots.** The busy check looks for the directory as a substring of the command line. With `CLAUDE_PROFILE_<n>`, do not let one path be the beginning of another, such as `D:\p\claude` and `D:\p\claude-work`.
- **Paths with spaces.** `--user-data-dir="D:\my profiles\a"` is split at the quote. Put such a path into `.env` and use an alias.
- **`.env` syntax.** Files are read by `cmd`: no spaces around `=`, no quotes in values.
- Only `--user-data-dir=<path>` with `=` is recognised. The `--user-data-dir <path>` form goes to Claude as is and the launcher still adds its own slot.

## Fair use

The launcher is meant for your own accounts. Anthropic's terms do not allow sharing account access or getting around usage limits, and running several windows does not change that.

Claude is a trademark of Anthropic. This project is not affiliated with Anthropic.

## License

[MIT](LICENSE) © 2026 Yury Slinkin
