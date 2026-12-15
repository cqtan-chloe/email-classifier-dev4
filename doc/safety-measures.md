# Safety measures: making sure the code does nothing nefarious

This file explains the measures taken to make sure that the code isn't doing nefarious things: for each harmful thing code could do with your mail, what in this code protects against it, and where that protection stops.

Line numbers are as of 2026-12-14; they may move as the code changes.

## What code could do, and what protects against it

| Nefarious thing | What could happen | What protects against it here | Gaps |
|---|---|---|---|
| **Send your mail out** (exfiltration) | Upload email text, senders or labels to a server | During a run, the guard ([guard.R lines 14-61](../R/guard.R#L14-L61)) makes R's own network functions (`url`, `download.file`, sockets, `curlGetHeaders`) fail, and records each attempt. It also points every proxy setting at a closed local port, so libcurl connections fail too. Any recorded attempt fails the run with **exit code 4** | R has no system-wide hooks. A package that opens sockets in its own C code would get past the guard, and the code says so in its warning note ([guard.R lines 5-9](../R/guard.R#L5-L9)) |
| **Change or delete your mail** | Corrupt or erase the only copy | Each mailbox is hashed (SHA-256) before and after the run ([guard.R lines 66-114](../R/guard.R#L66-L114)). If any hash changes or a file disappears, the run ends with **exit code 4**. The code only opens mail for reading | It detects damage afterwards; it can't prevent it. Keep a backup |
| **Write files where it shouldn't** | Drop files elsewhere on disk, overwrite your files | Outputs go only to the output folder you name. Each write is recorded (`guard_note_write`) in `check_for_data_safety_<dt>.json` | Only writes the code itself reports are recorded, not every file open |
| **Delete files** | Remove your files | The only deletion in `R/` is the run's own lock folder ([lock.R line 44](../R/lock.R#L44), [lock.R line 55](../R/lock.R#L55)), and it's recorded as deleted | Same as above: recorded, not enforced |
| **Run other programs** | Launch hidden commands | Only two, both read-only: `tasklist`, to see whether a crashed run's process still exists ([lock.R line 17](../R/lock.R#L17)), and `git`, to record the code version ([session.R line 52](../R/session.R#L52)) | No code stops new calls being added later; you have to review changes |
| **Run code it downloads or builds** | Fetch and run something unknown | No downloads; `source()` loads only the code files listed in `CODE_FILES`, next to `main.R` ([main.R lines 303-305](../R/main.R#L303-L305)); no `eval(parse())` | |
| **Leak private details into outputs** | Senders or subjects in files you share | Prediction and excluded lists hold only account and Message-ID ([main.R line 22](../R/main.R#L22)). Anything with senders or subjects goes to `PRIVATE_` files, for you only | |
| **Run twice at once** | Two runs overwriting each other's outputs | A lock folder beside the output folder ([lock.R lines 23-57](../R/lock.R#L23-L57), [main.R lines 151-155](../R/main.R#L151-L155)); a second run stops with exit code 3 | |
| **Hide what it did** | No trace of a run's behaviour | `session_info_<dt>.json` records the git commit, the versions and the mail hashes. `check_for_data_safety_<dt>.json` lists the files read, written and deleted, and any network attempts. The log records every step | All of these are written by the code itself |

## The limits

- **The guard was written by the same author as the code.** Its checks run inside the same program they watch, so they're a safety net, not proof. That's why independent checks matter:
  - running with the internet switched off;
  - running on a copy of your mail;
  - reading the diffs before relying on a change;
  - a review by someone other than the code's author.
- **Packages are trusted.** Matrix, jsonlite, digest and xml2 come from CRAN, and the guard can't watch their C code.
- **The guard covers runs only.** The test scripts and generators run without it. They only write to temporary folders and `out4/`, and they never touch real mail.

## Separate from the code: limits on the coding agent

Apart from the code, the project limits what the coding agent (Claude) can do while working on it:

- deny rules and hooks in `.claude\` block it from reading `data\` and the private output files;
- the permission system reviews its commands.

Those protect you from the agent, not from the code. In the session of 2026-12-14 they blocked the agent three times, including once when it tried to get around a hook.
