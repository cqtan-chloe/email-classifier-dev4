# Tests: coverage and reporting

## Coverage

As of commit `57f90f8` (2026-12-14), the tests run 87.2% of the 1,345 lines in `R/*.R`:

| File | Lines covered |
|---|---|
| `R/guard.R` | 100.0% |
| `R/main.R` | 96.0% |
| `R/model.R` | 84.7% |
| `R/records.R` | 81.2% |
| `R/sources.R` | 81.7% |

Most uncovered lines are rare branches:

- `sources.R`: other character sets, broken encodings, nested multipart mail and attachments
- `records.R`: unusual address formats
- `model.R`: a few fallback paths

## Tests

There are 45 tests with 172 checks, all passing. They run on synthetic mail only (`tests/synthetic_data.R`), never on real mail.

| File | Tests |
|---|---|
| `testthat/test-records.R` | Address parsing, label cleaning, the primary label, label splitting |
| `testthat/test-sources.R` | Input-list rules and every input error, Gmail labels, encoded headers, HTML and tables to text, removal of unlabelled mail, base64 bodies |
| `testthat/test-model.R` | TF-IDF, logistic regression probabilities, the classifier's predictions |
| `testthat/test-guard.R` | Network blocked and recorded, proxies restored, changed mail detected, reused hashes, the manifest |
| `testthat/test-main.R` | A full run (outputs, `session_info` written first, time-stamped log, STEP order, excluded mail, split counts); exit codes 2, 3 and 4; errors during a run; argument parsing; body shortening and checks; CSV checks |

`testthat/helper-emailclf.R` loads the code and the synthetic-mail generator for the tests.

## Reporting

"Reporting" means saving each test run's results in files you can read later, instead of only printing them on screen. Each run of `tests/run_tests.R` writes three files to `..\out4\tests\`, all stamped with the run's date and time:

| File | For | Contents |
|---|---|---|
| `c_logs_tests_<dt>.txt` | People | **Summary:** when it ran, the git commit, versions, test counts, coverage per file, PASS or FAIL. **Details:** every test with its result and time, full failure messages, and the line numbers no test ran |
| `tests_<dt>.xml` | CI tools | Results in the standard JUnit format, which tools like GitHub Actions or Jenkins can display |
| `coverage_<dt>.csv` | Analysis | How many times each line of `R/*.R` was run (`file, line, hits`) |

The runner also reports through its **exit code**: 0 when every test passes, 1 when any test fails, and 2 for a bad argument or a missing package. A script or CI system can use that to stop when tests fail.

Older reports are kept, so you can compare runs over time. The reports aren't committed to the repository.

## How to run

The tests need R 4.3.3 and the free CRAN packages `testthat` (runs the tests) and `covr` (measures coverage):

```r
install.packages(c("testthat", "covr"))
```

Run these commands from the `email-classifier-dev4` folder.

**Tests with coverage and reports** (about 10 s):

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" tests/run_tests.R
```

**Tests only, without measuring coverage** (faster):

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" tests/run_tests.R --no-coverage
```

**Reports in a different folder:**

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" tests/run_tests.R --out-dir C:\some\folder
```

**Just the tests, with plain testthat** (no reports):

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" -e "testthat::test_dir('tests/testthat')"
```
