# Plan for a code checker: inspecting the code for silent errors

The idea: a separate set of code, in its own repo, whose input is dev4's code itself rather than mail.
It knows the ways the code can go wrong (listed in
[what-could-go-wrong-unnoticed.md](what-could-go-wrong-unnoticed.md)) and checks whether any of them
happen. The expected result is that none are found; anything found is reported.

This is called **static analysis**: checking code by reading it rather than running it on mail.
Keeping it in its own repo is right: it stays independent of the code it checks, never touches mail
or the pipeline's outputs, and one checker can be pointed at dev4 now and at later versions too.

## What it can check by reading the code alone

| Concern | What the checker looks for | How |
|---|---|---|
| 1. Forgotten placeholder values | Numbers, file names and paths typed straight into functions, rather than named settings at the top of a file | R's own parser (`getParseData`) lists every literal value and where it is |
| 2. Hidden inputs | Every call that reads a file (`readLines`, `read.csv`, `readRDS`, `file()`, `source()`...), and whether its path comes from the command line | Parser: find the read calls and trace where their path comes from |
| 3. Functions using outside variables | Variables used in a function but defined nowhere in it | `codetools::checkUsage`, the same engine behind lintr's "no visible binding" warnings, plus a list of what is allowed (the named settings, other functions) |
| 5. Silent fallbacks | Defaults such as `""`, `"Unknown"`, `0` returned in an error branch | Parser: look inside `tryCatch` handlers and `if` branches |
| 6. Swallowed errors | `tryCatch(..., error = function(e) NULL)` or handlers that neither log nor stop | Parser: read each error handler |
| 8. Hidden randomness | Random calls (`sample`, `runif`...) with no `set.seed` before them | Parser |
| 9. Order dependence | `sort()`, `order()` or `unique()` results that depend on the language setting, or file lists used unsorted | Parser |
| 13. Untested branches | Lines no test runs | Reads the existing `coverage_<dt>.csv`; no need to redo it |

**What it cannot fully check by reading:** silent data loss, stale cached results, leakage between
training and test sets, and tests that share the code's mistake. Those depend on what happens during
a run. The checker can still flag the suspicious places, for example the code that rows pass through
and could be dropped in, for a person to look at.

## Its results

- Each concern gets a **PASS** ("no such code found") or a **FINDING** with the file, the line and the
  reason.
- Findings that have been looked at and are fine go on an "allowed" list with a note, so they do not
  come up again. Without this, the same harmless items would appear every run and hide new ones.
- It writes a log and a report, in the same style as `run_tests.R`.
- It can **fail on purpose** too: a few small sample files containing each mistake, which the checker
  must catch. That is the same idea as `tests/fail_on_purpose.R`, and it shows the checker is not blind.

## What to watch out for

- **False alarms:** many fixed values are deliberate (`0.75`, `"\r\n"`). Without an allowed list,
  people learn to ignore the report.
- **It is a second opinion, not proof:** a PASS means "none of the patterns I know about", not "no
  mistakes".
- **Keep it small:** start with 3 or 4 concerns that can be checked well (placeholders, hidden inputs,
  outside variables, swallowed errors) and add more as needed.

## Proposed first version

A new local repo at `360AIO_dec26\code-checker-dev4`, starting with four checks: placeholder values,
hidden inputs, outside variables and swallowed errors. It would also have an allowed list, samples
that fail on purpose, and a log in dev4's format. It would report what it finds in dev4 without
changing anything there.
