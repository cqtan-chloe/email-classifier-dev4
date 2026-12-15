# How we know the code and the classifier are accurate

"Accurate" can mean two things, and each is shown differently:

- **The code is correct:** it does what it is meant to do.
- **The classifier is accurate:** it predicts the right labels.

## 1. Showing the code is correct

| Evidence | What it shows | Where |
|---|---|---|
| **97 automated tests, all passing** | Each part of the code gives the expected answer on inputs where the right answer is known: reading mail, decoding, labels, CSV writing, the split, the model, the safety guard, whole runs | `Rscript tests/run_tests.R`; the test log |
| **53 edge cases** | The code handles unusual but valid mail (odd encodings, broken headers, missing labels, empty files) the way it should | `tests/generate_edge_cases.R`, `test-edge-cases.R` |
| **The tests can fail** | A PASS means something: given wrong expected answers, the tests report FAIL | `tests/fail_on_purpose.R`, run with `--fail-on-purpose` |
| **Coverage of 91.4%** | Which code lines the tests run, and which they do not | The coverage lines in the test log; `coverage_<dt>.csv` |
| **Checks built into every run** | The run checks its own work: bodies the parser got wrong are logged as ERROR (`body_check_<dt>.csv`), every CSV's columns are checked after writing, and the mail must be unchanged with no network use (`check_for_data_safety_<dt>.json`) | The run log |

## 2. Showing the classifier is accurate

| Evidence | What it shows | Where |
|---|---|---|
| **Accuracy on the test set** | The labelled mail is split: 75% trains the model, and the other 25% is held back. The model predicts labels for those test emails, which it has never seen, and the predictions are compared with your real Gmail labels. This is the main measure of accuracy. | The log line "Exact label on test emails: X of Y"; `PRIVATE_todo_*`, `isNotExactly_todo_*` |
| **Three levels of correctness per email** | `isExactly` (the exact label), `isIn` (one of the email's labels), `completelyWrong` (not even the right top-level label), so you can see how wrong the mistakes are | Columns in `PRIVATE_todo_*.csv` |
| **The emails it got wrong** | Every test email whose predicted label is not exact, listed for you to read | `isNotExactly_todo_<dt>.csv` |
| **Repeatable split** | The split uses a fixed, recorded seed, so a rerun gives the same numbers and runs can be compared | `split_<dt>.json` |

**A caution about the training set.** The model also predicts the emails it was trained on
(`PRIVATE_labelled_*`). Matching those labels well does **not** show accuracy, because the model has
already seen their answers. It is like scoring a student on the exam questions they studied from. Only
the test-set figures show how the model does on new mail. A big gap between the two (high on training,
low on test) means the model has memorised its training emails rather than learnt general patterns.

## 3. Being able to check it yourself

- **Everything is saved for inspection:** the intermediate and final results are written as CSV (to
  open in Excel) and RDS (to load in R).
- **Every run can be traced:** `session_info_<dt>.json` records the code version, package versions,
  settings and input hashes.
- **The code is R, which you can read and change.** You can run parts of it yourself and inspect the
  results directly.

## What this does not prove

The tests only check what someone thought to test, and the made-up mail is tidier than real mail.
[what-could-go-wrong-unnoticed.md](what-could-go-wrong-unnoticed.md) lists the gaps that remain. The
most important are silent data loss, silent fallbacks, swallowed errors and leakage between training
and test sets.
