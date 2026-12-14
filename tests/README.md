# Tests

## Coverage and reporting

### Coverage

As of 2026-12-14, the tests run 88.6% of the 1,345 lines in `R/*.R`:

| File | Lines covered |
|---|---|
| `R/guard.R` | 100.0% |
| `R/main.R` | 96.0% |
| `R/model.R` | 93.2% |
| `R/records.R` | 81.2% |
| `R/sources.R` | 82.6% |

Most uncovered lines are rare branches:

- `sources.R`: other character sets, broken encodings, nested multipart mail and attachments
- `records.R`: unusual address formats
- `model.R`: a few fallback paths

### Reporting

"Reporting" means saving each test run's results in files you can read later, instead of only printing them on screen. Each run of `tests/run_tests.R` writes four files to `..\out4\tests\`, all stamped with the run's date and time:

| File | For | Contents |
|---|---|---|
| `session_info_<dt>.json` | Reproducing a run | Written first, in the same format as a pipeline run's: git commit, versions of R, its libraries and packages (including `testthat` and `covr`), locale, time zone, the command line, the runner's arguments, and the fingerprints of the edge-case mailboxes in `samples/` |
| `c_logs_tests_<dt>.txt` | People | The test log, in the same format as the pipeline's run log: every line starts with the date, time and a tag (`STEP`, `INFO`, `WARNING`, `ERROR`). It records the git commit and versions, every test with its result and time, full failure messages, the test counts, coverage per file with the lines no test ran, and PASS or FAIL |
| `tests_<dt>.xml` | CI tools | Results in the standard JUnit format, which tools like GitHub Actions or Jenkins can display |
| `coverage_<dt>.csv` | Analysis | How many times each line of `R/*.R` was run (`file, line, hits`) |

A test log looks like this (shortened):

```
2026-12-14 18:04:58 STEP    Session starts
2026-12-14 18:04:58 INFO    Run started: "C:/Program Files/R/R-4.3.3/bin/Rscript.exe" tests/run_tests.R
2026-12-14 18:04:59 INFO    Session info saved in session_info_20261214_180458.json
2026-12-14 18:04:59 STEP    Run the tests
2026-12-14 18:05:09 STEP    Report the test results
2026-12-14 18:05:09 INFO    PASS test-edge-cases.R: edge case 01: plain message with one sub-label (3 expectations, 0.01 s)
2026-12-14 18:05:09 ERROR   FAIL test-main.R: ... (1 expectations, 0.01 s)
2026-12-14 18:05:09 WARNING SKIP test-main.R: ... (1 expectations, 0.02 s)
2026-12-14 18:05:09 INFO    Tests: 59 (passed 59, failed 0, skipped 0), expectations: 212
2026-12-14 18:05:09 STEP    Report the coverage
2026-12-14 18:05:09 INFO    Coverage: 88.6% of 1345 lines
2026-12-14 18:05:09 INFO    Coverage of R/model.R: 93.2%; not run: lines 154-155, 228, 236, 255, 267-273
2026-12-14 18:05:09 INFO    Result: PASS; reports in ...\out4\tests
2026-12-14 18:05:09 INFO    Run finished: exit code 0 after 11 s
2026-12-14 18:05:09 STEP    Session is completed
```

A failed test is tagged `ERROR`, a skipped test or one that raised a warning `WARNING`, and everything else `INFO`.

The runner also reports through its **exit code**: 0 when every test passes, 1 when any test fails, and 2 for a bad argument or a missing package. A script or CI system can use that to stop when tests fail.

Older reports are kept, so you can compare runs over time. The reports aren't committed to the repository.

### How to run

The tests need R 4.3.3 and the free CRAN packages `testthat` (runs the tests) and `covr` (measures coverage):

```r
install.packages(c("testthat", "covr"))
```

Run these commands from the `email-classifier-dev4` folder.

**All tests with coverage and reports** (about 10 s):

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" tests/run_tests.R
```

**All tests, without measuring coverage** (faster):

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" tests/run_tests.R --no-coverage
```

**Reports in a different folder:**

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" tests/run_tests.R --out-dir C:\some\folder
```

**All tests with plain testthat** (no reports):

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" -e "testthat::test_dir('tests/testthat')"
```

## Test files

There are 62 tests with 221 checks, all passing. They run on made-up mail only, never on real mail. The test files are in `tests/testthat/`:

| File | Tests |
|---|---|
| <code>test&#8209;records.R</code> | Address parsing, label cleaning, the primary label, label splitting |
| <code>test&#8209;sources.R</code> | Quick checks of single functions on small inputs: the input-list rules and every input error, Gmail label parsing, encoded headers, HTML and tables to text |
| <code>test&#8209;model.R</code> | TF-IDF, logistic regression probabilities, the classifier's predictions |
| <code>test&#8209;guard.R</code> | Network blocked and recorded, proxies restored, changed mail detected, reused hashes, the manifest |
| <code>test&#8209;edge&#8209;cases.R</code> | Whether the code can parse the 18 edge-case emails (see below), and that the generator reproduces the committed mailboxes |
| <code>test&#8209;main.R</code> | A full run (outputs, `session_info` written first, time-stamped log, STEP order, excluded mail, split counts); exit codes 2, 3 and 4; errors during a run; argument parsing; body shortening and checks; CSV checks |

`testthat/helper-emailclf.R` loads the code and the ordinary-mail generator for the tests.

## Testing edge cases: emails in unusual formats

Edge cases are emails in unusual formats: valid mail that is written in a less common way, or that is missing something most mail has. They test the **parsing**: whether the code reads each email correctly (its labels, subject, sender and body) before any training or prediction.

All edge cases live in one place, and each part has one job:

| File | Job |
|---|---|
| `tests/generate_edge_cases.R` | Generates the mbox inputs with unusual formats: 18 hand-written emails in `samples/sample_account_a.mbox` and `samples/sample_account_b.mbox` |
| `tests/testthat/test-edge-cases.R` | Checks whether the code can parse these unusual inputs: it reads both mailboxes as a run reads real mail and compares each email with its expected result |
| `tests/testthat/test-sources.R` | Keeps only quick checks of individual functions (for example, that `.body_text()` turns one piece of HTML into text). It has no whole emails: a new unusual format becomes an edge case instead |

| Case | Unusual format | Must be read as |
|---|---|---|
| 01 | A plain message with one sub-label (the baseline) | Label `Shopping/StoreA` |
| 02 | Label line folded over two lines | One label, `Shopping/StoreA Weekly Deals` |
| 03 | Label containing a comma, in quotes | One label, `Bills/Power, Water` |
| 04 | Gmail system labels only | No user label, so left out as unlabelled |
| 05 | No subject and an empty body | Label `Notices`, empty subject and body |
| 06 | Sender with a name but no address | Label `People/Unknown`, empty address |
| 07 | Sender that exists only in account b | Label `Bank/BankX`; for account a only a flagged suggestion |
| 08 | Subject encoded in base64 | Subject `Flight booked` |
| 09, 10 | One sender with two sub-labels | `Rides/RideZ Food` and `Rides/RideZ Car` |
| 11 | Body in ISO-8859-1, not UTF-8 | Body "Caf&eacute; tomorrow?" |
| 12 | Body in base64, with non-ASCII text | Body "Cr&egrave;me br&ucirc;l&eacute;e for two." |
| 13 | No `X-Gmail-Labels` header at all | Left out as unlabelled |
| 14 | Raw non-ASCII bytes in a header, not encoded | Skipped as unreadable and logged, as the Python version does |
| 15 | HTML-only body with a table and entities | Body "Hello World A B &#124; C D" |
| 16 | HTML body with a broken tag | Body "broken tag" |
| 17 | Link with a tracking query string | Body "See https://x.example/a/b now" |
| 18 | Subject in quoted-printable ISO-8859-1 | Subject "caf&eacute; au lait" |

Cases 01-11 come from the Python version and are written byte for byte as it writes them; 12-18 were added in R.

### How to run the edge-case tests

Run these from the `email-classifier-dev4` folder.

**Check that the code can parse the edge cases** (edge-case tests only):

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" -e "testthat::test_dir('tests/testthat', filter = 'edge-cases')"
```

**Regenerate the mbox inputs** after adding or changing a case in `generate_edge_cases.R`. Until you do, the test that compares them with the generator fails:

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" tests/generate_edge_cases.R
```

**Write the mbox inputs somewhere else**, to look at them without touching `samples/`:

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" tests/generate_edge_cases.R C:\some\folder
```

To add a case: write the email in `generate_edge_cases.R`, add its expected result to `EXPECTED` in `test-edge-cases.R` (or to `EXCLUDED` or `SKIPPED`), regenerate the mbox inputs, and run the edge-case tests.

### The two mail generators

| | <code>generate_ordinary_cases.R</code> | <code>generate_edge_cases.R</code> |
|---|---|---|
| **Simulates** | A bunch of ordinary emails: typical labels, senders and bodies | A few unusual emails: one unusual format each |
| **Used for** | Testing the pipeline: reading, splitting, training, predicting, writing outputs | Checking the parsing: each email is read correctly |
| **How many** | Any number (`generate(n, seed)`); the tests use up to 200 | Exactly 18 |
| **How emails are built** | From fields (sender, subject, body, labels); the writer makes the headers | Headers and bytes written exactly as given, so the unusual formats survive |
| **Output** | `.mbox` files in temporary folders, deleted after each test | `samples/sample_account_a.mbox` and `sample_account_b.mbox`, committed |
| **How it runs** | Loaded automatically before the tests | Its mailboxes are rebuilt by `test-edge-cases.R`; run it by hand to rewrite the committed files |
