# Tests

## Coverage and reporting

### Coverage

As of 2026-12-15, the tests run 91.4% of the 1,352 lines in `R/*.R`:

| File | Lines covered |
|---|---|
| `R/checks.R` | 100.0% |
| `R/guard.R` | 100.0% |
| `R/lock.R` | 88.9% |
| `R/logger.R` | 95.7% |
| `R/main.R` | 96.2% |
| `R/model.R` | 93.2% |
| `R/outputs.R` | 94.4% |
| `R/read_mailbox.R` | 90.0% |
| `R/records.R` | 82.1% |
| `R/session.R` | 98.5% |

Most uncovered lines are rare branches:

- `read_mailbox.R`: rarer failure paths, such as a charset the system cannot convert at all
- `records.R`: unusual address formats
- `model.R`: a few fallback paths

### Reporting

"Reporting" means saving each test run's results in files you can read later, instead of only printing them on screen. Each run of `tests/run_tests.R` writes five files to a new folder, `..\out4\<dt>_run-tests\`, all stamped with the run's date and time:

| File | For | Contents |
|---|---|---|
| `session_info_<dt>.json` | Reproducing a run | Written first, in the same format as a pipeline run's: git commit, versions of R, its libraries and packages (including `testthat` and `covr`), locale, time zone, the command line, the runner's arguments, and the fingerprints of the edge-case mailboxes in `samples/` |
| `c_logs_tests_<dt>.txt` | People | The test log, in the same format as the pipeline's run log: every line starts with the date, time and a tag (`STEP`, `INFO`, `WARNING`, `ERROR`). It records the git commit and versions, every test with its result and time, full failure messages, the test counts, coverage per file with the lines no test ran, and PASS or FAIL |
| `tests_<dt>.xml` | CI tools | Results in the standard JUnit format, which tools like GitHub Actions or Jenkins can display |
| `coverage_<dt>.csv` | Analysis | How many times each line of `R/*.R` was run (`file, line, hits`) |
| `check_for_data_safety_<dt>.json` | Checking what the run left behind | The report files written, and every made-up mailbox the tests wrote, each with `"deleted": true` or `false`, plus `simulated_all_deleted` |

#### Keeping or deleting the made-up mail

The tests write made-up mailboxes. The option `--delete-simulated` decides what happens to them:

| | Without `--delete-simulated` (the default) | With `--delete-simulated` |
|---|---|---|
| Where the mail goes | `simulated\` inside the run's report folder, one subfolder per mailbox set | The same |
| Afterwards | Kept, so you can open it | The whole `simulated\` folder is deleted after the tests |
| The runner checks | That every file is still there | That the folder and every file are gone |

Either way, every file is logged with its full path: once when it is written ("fake data is being simulated") and once in the check after the tests. check_for_data_safety_<dt>.json records the choice (`delete_simulated`), the folder (`simulated_dir`, and `simulated_dir_deleted`), and each file with `"deleted": true` or `false`.

By default the log shows:

```
2026-12-15 06:47:10 STEP    Check that the simulated mail is kept
2026-12-15 06:47:10 WARNING Simulated mail files kept: 15 of 15, in C:\Users\dev\Documents\360AIO_dec26\out4\<dt>_run-tests\simulated
2026-12-15 06:47:10 WARNING the files kept are:
2026-12-15 06:47:10 WARNING C:\Users\dev\Documents\360AIO_dec26\out4\<dt>_run-tests\simulated\edge_...\sample_account_a.mbox
```

With `--delete-simulated`:

```
2026-12-15 06:35:54 STEP    Check that the simulated mail is deleted
2026-12-15 06:35:54 WARNING Simulated mail folder C:\Users\dev\Documents\360AIO_dec26\out4\<dt>_run-tests\simulated is deleted
2026-12-15 06:35:54 WARNING Simulated mail files deleted: 15 of 15
2026-12-15 06:35:54 WARNING the files deleted are:
2026-12-15 06:35:54 WARNING C:\Users\dev\Documents\360AIO_dec26\out4\<dt>_run-tests\simulated\edge_...\sample_account_a.mbox
```

These lines are always tagged `WARNING`, as a reminder that the tests used made-up mail. A file that should be gone but isn't is listed under "the files still on disk are:"; one that should be kept but isn't, under "the files missing are:".

Running testthat directly (without `run_tests.R`) always uses temporary folders, which are deleted.

A test log looks like this (shortened). Each test is logged the moment it ends, so the times show how
the run progressed, and a run that crashes or hangs shows the last test that finished. After the run,
"Report the test results" gives only the totals:

```
2026-12-14 18:04:58 STEP    Session starts
2026-12-14 18:04:58 INFO    Run started: "C:/Program Files/R/R-4.3.3/bin/Rscript.exe" tests/run_tests.R
2026-12-14 18:04:59 INFO    Session info saved in session_info_20261214_180458.json
2026-12-14 18:04:59 STEP    Run the tests
2026-12-14 18:05:01 INFO    PASS test-edge-cases.R: edge case 01: (3 expectations, 0.01 s) plain message with one sub-label
2026-12-14 18:05:06 ERROR   FAIL test-main.R: (1 expectations, 0.01 s) ...
2026-12-14 18:05:06 ERROR     <what was expected and what the code gave>
2026-12-14 18:05:08 WARNING SKIP test-main.R: (1 expectations, 0.02 s) ...
2026-12-14 18:05:09 STEP    Report the test results
2026-12-14 18:05:09 INFO    Tests: 59 (passed 59, failed 0, skipped 0), expectations: 212
2026-12-14 18:05:09 STEP    Report the coverage
2026-12-14 18:05:09 INFO    Coverage: 88.6% of 1345 lines
2026-12-14 18:05:09 INFO    Coverage of R/model.R: 93.2%; not run: lines 154-155, 228, 236, 255, 267-273
2026-12-14 18:05:09 INFO    Result: PASS; reports in ...\out4\20261214_180458_run-tests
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

**Only some test files**, with the same reports (`--filter` matches the name after `test-`; the folder becomes `..\out4\<dt>_run-tests_<name>\`):

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" tests/run_tests.R --filter edge-cases
```

**Reports in a different folder:**

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" tests/run_tests.R --out-dir C:\some\folder
```

**Delete the made-up mail after the tests** (by default it is kept in the report folder's `simulated\`):

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" tests/run_tests.R --delete-simulated
```

**The tests that fail on purpose** (see "Failing on purpose" below; ends with `Result: FAIL`):

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" tests/run_tests.R --fail-on-purpose
```

**All tests with plain testthat** (no reports):

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" -e "testthat::test_dir('tests/testthat')"
```

## Test files

There are 97 tests with 332 checks, all passing. They run on made-up mail only, never on real mail. The test files are in `tests/testthat/`:

| File | Tests |
|---|---|
| <code>test&#8209;records.R</code> | Address parsing, label cleaning, the primary label, label splitting |
| <code>test&#8209;read_mailbox.R</code> | Quick checks of single functions on small inputs: the input-list rules and every input error, Gmail label parsing, encoded headers, HTML and tables to text |
| <code>test&#8209;model.R</code> | TF-IDF, logistic regression probabilities, the classifier's predictions |
| <code>test&#8209;guard.R</code> | Network blocked and recorded, proxies restored, changed mail detected, reused hashes, the data safety check |
| <code>test&#8209;edge&#8209;cases.R</code> | Whether the code can parse the 53 edge cases (see below), and that the generator reproduces the committed mailboxes |
| <code>test&#8209;main.R</code> | A full run (outputs, `session_info` written first, time-stamped log, STEP order, excluded mail, split counts); exit codes 2, 3 and 4; errors during a run; argument parsing; the training/test split |
| <code>test&#8209;logger.R</code> | Log lines stamped with the time and level; the WARNING lines naming made-up mail; an open log restored after a run |
| <code>test&#8209;outputs.R</code> | CSV quoting, line breaks inside a field, the column check after each CSV is written |
| <code>test&#8209;checks.R</code> | Body shortening by sender; the parsing check (empty, HTML or short bodies) |
| <code>test&#8209;session.R</code> | The command line recorded in `session_info`, quoted so it can be pasted back |
| <code>test&#8209;lock.R</code> | A lock left by a crashed run is taken over |

`testthat/helper-shared.R` loads the code and the ordinary-mail generator for the tests. [what_each_test_file_does.md](what_each_test_file_does.md) lists what each test script holds.

## Failing on purpose: can the tests fail at all?

**The doubt:** every test run ends with `Result: PASS`. Does that mean the code is right, or could the
tests be unable to fail? A test is only useful if it can catch a mistake. If it can never fail, its
PASS is meaningless.

**Why `fail_on_purpose.R` exists:** to show that the tests can fail. A PASS is then a real result, not
simply what the tests always report. Nothing in it is faked, and the log shows exactly what a real
failure looks like.

**How every test works.** A test does two things:

1. Runs a real function on an input.
2. Compares what the function returned with the answer the test was told to expect.

If the two match, the test passes; if not, it fails. So a test can fail in two ways: the code gives a
wrong answer, or the test expects the wrong answer.

**What `fail_on_purpose.R` does: the code is right, the expected answer is wrong.** Take demo 1:

- **The input** is edge case 11, a real test email whose body, "Caf&eacute; tomorrow?", is stored in the
  ISO-8859-1 character set.
- **The real code** is `read_mbox()` in `R/read_mailbox.R`. It sees the email says `charset=iso-8859-1`,
  and `.decode_bytes()` converts the bytes to text. It correctly returns "Caf&eacute; tomorrow?".
- **The expected answer** in demo 1 is taken from a different email, edge case 12: "Cr&egrave;me
  br&ucirc;l&eacute;e for two."
- **The comparison:** "Caf&eacute; tomorrow?" is not "Cr&egrave;me br&ucirc;l&eacute;e for two.", so the test fails.

The code did nothing wrong. It's like marking a student's correct answer to question 11 against the
answer key for question 12. The point is to show that the test really compares the code's answer with
the expected one, and reports FAIL when they differ. Demos 2 and 3 work the same way:

| Test | Input | Checked against | Why it fails |
|---|---|---|---|
| demo 1 | Edge case 11's email (body in ISO-8859-1) | Case 12's expected body | The code decodes email 11's own body, not email 12's |
| demo 2 | Edge case 05's email (no subject, empty body) | Case 01's expected sender | Email 05 comes from another sender |
| demo 3 | A whole run (`main()`) on the edge-case mailboxes in `samples/` | The counts of the normal 200-email run (204 emails in, 4 left out) | The sample mailboxes hold 47 emails, 2 of them unlabelled |

The file is kept outside `tests/testthat/`, so normal runs never run it and stay at `Result: PASS`.
Run it on its own (no coverage; reports in `..\out4\<dt>_run-tests_fail_on_purpose\`; exit code 1):

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" tests/run_tests.R --fail-on-purpose
```

Each failure is an ERROR line, then the failed check, what was expected and what the code gave:

```
2026-12-15 11:19:50 ERROR   FAIL fail_on_purpose.R: demo 2: (1 expectations, 0.03 s) edge case 05's email (no subject, empty body) checked against case 01's expected sender
2026-12-15 11:19:50 ERROR     Expected `got$address` to equal "deals@storea.example".
2026-12-15 11:19:50 ERROR     Differences:
2026-12-15 11:19:50 ERROR     1/1 mismatches
2026-12-15 11:19:50 ERROR     x[1]: "notices@example.org"
2026-12-15 11:19:50 ERROR     y[1]: "deals@storea.example"
...
2026-12-15 11:19:50 ERROR   Tests: 3 (passed 0, failed 3, skipped 0), expectations: 5
2026-12-15 11:19:50 ERROR   Result: FAIL; reports in ...\out4\<dt>_run-tests_fail_on_purpose
```

`x` is what the code gave and `y` is what the test expected. If any of these tests ever passes, the
checks have stopped comparing what they claim to compare: look at that test first.

## Testing edge cases: emails in unusual formats

Edge cases are emails in unusual formats: valid mail that is written in a less common way, or that is missing something most mail has. They test the **parsing**: whether the code reads each email correctly (its labels, subject, sender and body) before any training or prediction.

All edge cases live in one place, and each part has one job:

| File | Job |
|---|---|
| `tests/generate_edge_cases.R` | Generates the mbox inputs with unusual formats: 49 hand-written emails in `samples/sample_account_a.mbox` and `samples/sample_account_b.mbox`, and 4 whole mailbox files in unusual shapes (`samples/sample_file_*.mbox`) |
| `tests/testthat/test-edge-cases.R` | Checks whether the code can parse these unusual inputs: it reads both mailboxes as a run reads real mail and compares each email with its expected result |
| `tests/testthat/test-read_mailbox.R` | Keeps only quick checks of individual functions (for example, that `.body_text()` turns one piece of HTML into text). It has no whole emails: a new unusual format becomes an edge case instead |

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
| **Multipart mail** | | |
| 19 | `multipart/alternative` with a text part and an HTML part | Body from the HTML part: "HTML version of the news." |
| 20 | Nested multipart (`mixed` holding `alternative`) with a PDF attachment | Body "Your invoice is attached." |
| 21 | An image attachment next to the text | Body "Here is the photo." |
| 22 | A text part sent as a file (`filename=`) | Not the body; body "My notes are attached." |
| 23 | Boundary in quotes with unusual characters; closing boundary missing | Body "Meeting at eight." |
| 24 | Multipart with an image only, no text part | Empty body |
| **Encodings and character sets** | | |
| 25 | Quoted-printable body with a soft line break and `=3D` | Body "This is a long line that is softwrapped, and 1+1=2." |
| 26 | Body in Windows-1252 (euro sign, curly quotes) | Body "Price: &euro;5, &ldquo;quoted&rdquo;" |
| 27, 28, 29 | Bodies in GBK, Big5 and Shift_JIS | The Chinese and Japanese greetings, as UTF-8 |
| 30 | Misspelled charset name `utf8` | Read as UTF-8 |
| 31 | Unknown charset name `x-unknown` | Read as plain text |
| 32 | Base64 body with a stray character, a space and no padding | Body "Hello world!" |
| 33 | Subject of two encoded words folded over two lines | Subject "Hello World" (joined with no extra space) |
| 34 | Encoded word whose base64 cannot be decoded | Skipped and logged as HeaderParseError (Python crashes here) |
| 49 | Encoded word whose base64 lacks its padding | Tolerated, as Python does: subject "Hello" |
| **Headers** | | |
| 35 | Header names in lower case | Read as usual |
| 36 | Two `Subject` headers | The first one counts |
| 37 | Sender with an encoded display name | Name "Zo&euml; Tan", address `zoe@example.net` |
| 38 | `From` with two addresses | No single address is taken: empty address, the whole field as the name |
| 39 | No `Message-ID` | Named by its file and position: `sample_account_b.mbox:19` |
| 40 | Label line folded many times, with system labels | Three user labels; the system labels are dropped |
| **Labels** | | |
| 41 | Label with non-ASCII letters, encoded | Label "Re&ccedil;us/Caf&eacute;" |
| 42 | Deep label path (`80 receipts/Grab/Food`) | Kept whole |
| 43 | Duplicate labels and blanks between commas | Blanks dropped; duplicates kept (three times `Shopping/Shop`) |
| 44 | User label that starts like a system label (`Important stuff`) | Kept |
| **The mbox file** | | |
| 45 | Body line starting with `>From ` | Stays one email; the line is kept as written |
| F1 | A mailbox file with LF line ends | Read as usual |
| F2 | An empty mailbox file | No emails, no error |
| F3 | A mailbox file with only a `From ` line | One empty message, left out as unlabelled |
| F4 | A mailbox file starting with a UTF-8 byte order mark | Read as usual |
| **Bodies** | | |
| 46 | Very long body (100,000 characters) | Read whole |
| 47 | HTML with a script, a style and a comment | Body "Visible text." only |
| 48 | HTML with only an image | Empty body |

Cases 01-11 come from the Python version and are written byte for byte as it writes them; 12 and later were added in R. The cases marked F are whole mailbox files, each read as its own account.

Some results describe how the code behaves now, not necessarily how it should; they are worth a decision:

- **19:** for text plus HTML, the HTML part is used, not the plain text.
- **38:** with two senders, no address is taken, so the email has no sender sub-label.
- **43:** duplicate labels are kept, so the same label appears three times.

### How to run the edge-case tests

Run these from the `email-classifier-dev4` folder.

**Check that the code can parse the edge cases** (edge-case tests only). Like a full test run, it writes the log and the other reports, to `..\out4\<dt>_run-tests_edge-cases\`; coverage counts only these tests:

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" tests/run_tests.R --filter edge-cases
```

The same check on screen only, with no files written:

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" -e "testthat::test_file('tests/testthat/test-edge-cases.R')"
```

**Generate the mbox inputs to look at them.** By default they go to a new folder, `..\out4\<dt>_edge_cases\`, outside the repo; `samples/` is not touched. That folder also gets the run's log, `c_logs_edge_cases_<dt>.txt`, in the pipeline's log format; the log goes there even when you send the mailboxes to another folder:

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" tests/generate_edge_cases.R
```

**Update the committed mbox inputs in `samples/`** after adding or changing a case in `generate_edge_cases.R`. Until you do, the test that compares them with the generator fails:

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" tests/generate_edge_cases.R samples
```

**Write the mbox inputs to a folder of your choice:**

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" tests/generate_edge_cases.R C:\some\folder
```

**Delete the mbox inputs again once written** (`--delete-simulated`; by default they are kept). The log lists each file deleted, with its full path. It refuses to delete the committed mailboxes in `samples/`:

```powershell
& "C:\Program Files\R\R-4.3.3\bin\Rscript.exe" tests/generate_edge_cases.R --delete-simulated
```

To add a case: write the email in `generate_edge_cases.R`, add its expected result to `EXPECTED` in `test-edge-cases.R` (or to `EXCLUDED` or `SKIPPED`), regenerate the mbox inputs, and run the edge-case tests.

### The two mail generators

| | <code>generate_ordinary_cases.R</code> | <code>generate_edge_cases.R</code> |
|---|---|---|
| **Simulates** | A bunch of ordinary emails: typical labels, senders and bodies | A few unusual emails: one unusual format each |
| **Used for** | Testing the pipeline: reading, splitting, training, predicting, writing outputs | Checking the parsing: each email is read correctly |
| **How many** | Any number (`generate(n, seed)`); the tests use up to 200 | Exactly 53: 49 emails and 4 mailbox files |
| **How emails are built** | From fields (sender, subject, body, labels); the writer makes the headers | Headers and bytes written exactly as given, so the unusual formats survive |
| **Output** | `.mbox` files in the run's `simulated\` folder (temporary folders when testthat is run directly) | `samples/sample_account_a.mbox`, `sample_account_b.mbox` and `sample_file_*.mbox`, committed (written there only when you name `samples`); by hand, by default `..\out4\<dt>_edge_cases\`; the tests write copies to a temporary folder |
| **How it runs** | Loaded automatically before the tests | Its mailboxes are rebuilt by `test-edge-cases.R`; run it by hand to rewrite the committed files |
| **Logs** | A WARNING each time it writes a file: "fake data is being simulated", "the files generated is:", then the path. Adding to a file that already exists is logged as "adding N records to:", then the path | The same WARNING, with the paths of all the files it wrote |
