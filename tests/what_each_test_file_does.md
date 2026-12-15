# tests/: what each script does

The test files follow the code: each file in `R/` has its own test file in `tests/testthat/`, named
`test-<file>.R`. A failing test therefore points at the R file to look in. How to run the tests and
read their reports is in [README.md](README.md).

## The runner and the mail generators (tests/)

| File | Job | Code involved |
|---|---|---|
| `run_tests.R` | **Runs the tests and writes the reports**: test log, JUnit XML, coverage per line, `session_info` and `check_for_data_safety`. Options `--out-dir`, `--no-coverage`, `--filter NAME`, `--delete-simulated`, `--fail-on-purpose` | Steps in order: `parse_args`, `check_packages`, `start_session`, `run_tests`, `report_results`, `check_simulated`, `report_coverage`, `write_safety_check`, `finish`; `LogReporter` (logs each test as it ends, with `log_test`); helper `ranges` |
| `fail_on_purpose.R` | **Tests that must FAIL**, to show the tests can fail and what a failure looks like. Real inputs checked against another input's expected values. Run only with `run_tests.R --fail-on-purpose`, never by a normal run | demo 1: edge case 11 vs case 12's body; demo 2: edge case 05 vs case 01's sender; demo 3: a whole run on `samples/` vs the normal run's counts |
| `generate_ordinary_cases.R` | **Makes up ordinary mail** for the tests: emails that follow the owner's label scheme, written as an mbox file | `generate`, `write_mbox`, `.pick`, `.asctime`, `.body_lines` |
| `generate_edge_cases.R` | **Makes up unusual mail**: 53 edge cases (odd encodings, broken headers, missing labels, empty or strange mbox files). Run on its own, it writes them to `samples/` or another folder | `CASES` (01-49), `FILE_CASES` (F1-F4), `.case`, `.lf_to_crlf`, `build`; arguments `[OUT_DIR] [--delete-simulated]` |

## The tests (tests/testthat/)

| File | Job | Code involved (tests) |
|---|---|---|
| `helper-shared.R` | **Shared setup**, loaded by testthat before the test files: loads the classifier and the ordinary-mail generator, and gives the tests their helpers | `run_main`, `local_global`, `local_no_log`, `local_sim_dir`, `local_mail`, `stem_names` |
| `test-main.R` | **Whole runs of `R/main.R`** on one shared run of 200 made-up emails, plus the run's own functions | Normal run and its outputs; `session_info` written first with hashes matching `check_for_data_safety`; log lines stamped and STEP lines in order; unlabelled mail left out; the split's counts; bad arguments (exit 2); empty input (exit 2); lock held (exit 3); changed mail (exit 4); unexpected error; `--help`; `.parse_args`; `split_train_test` |
| `test-logger.R` | **`R/logger.R`**: the log line format | `.emit` stamps every line; both generators log a WARNING with every file they write; `main()` restores a log that was already open |
| `test-outputs.R` | **`R/outputs.R`**: writing CSV files and checking them | `.write_csv` quoting; a quoted field with a line break; `.check_csv_columns` counts rows by quotes |
| `test-checks.R` | **`R/checks.R`**: the parsing check | `.shorten_bodies` by sender domain; `.check_bodies` flags empty, HTML and short bodies |
| `test-session.R` | **`R/session.R`**: the run record | `.command_line` quoting. `session_info` as a whole is checked in `test-main.R`, on the shared run |
| `test-lock.R` | **`R/lock.R`**: the lock against two runs | A stale lock left by a dead process is taken over. A run refused by a held lock is in `test-main.R` |
| `test-read_mailbox.R` | **`R/read_mailbox.R`**: quick checks of single functions on small inputs | `input_files` (lists, single mbox, bad input); `parse_gmail_labels`; `.decode_rfc2047`; `.body_text` |
| `test-edge-cases.R` | **`R/read_mailbox.R` on whole unusual emails**, made by `generate_edge_cases.R` | The generator rebuilds `samples/` byte for byte; edge cases left out, skipped or named by position; an empty mailbox; every edge case checked; a sub-label from the other account |
| `test-records.R` | **`R/records.R`**: the email table and the label helpers | `new_emails`, `parse_addr`, `email_fields`, `clean_labels`, `primary_label`, `split_label` |
| `test-model.R` | **`R/model.R`**: the classifier | TF-IDF terms and row length; `lr_fit` on a separable problem; predictions for every email; refusal to train without labels |
| `test-guard.R` | **`R/guard.R`**: the safety guard | Network blocked and recorded, proxies restored; changed and unchanged inputs; given and missing hashes; no inputs; the data safety check |

Files whose names start with `c_bak_` are backups taken before a change. testthat does not run them,
because it only runs files whose names start with `test-`.
