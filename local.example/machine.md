# Machine Profile — <your Mac>

Copy `local.example/` to `local/` on a new machine and fill this in. `local/` is
gitignored: it describes **your** computer, not the agent.

| Fact | Value |
|---|---|
| Model | from `sysctl -n hw.model` |
| Chip / cores | |
| Memory | |
| Storage | `diskutil info disk0 \| grep -Ei "smart\|free\|size"` |
| OS | `sw_vers` → product version and build |
| Hostname | |
| Network | `ipconfig getifaddr en0`, gateway from `netstat -rn` |

## Software baseline

- Shell:
- Homebrew version and formula count:
- Toolchain worth pinning:

## Known state and open issues

Numbered, dated, each one a fact measured with a command — not an impression.

1.

**Never record the serial number or the hardware UUID here.**
