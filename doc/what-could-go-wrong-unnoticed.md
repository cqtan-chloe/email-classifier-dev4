# Silent errors: when code runs without errors but the results are not what you think

This file lists ways the code could quietly give wrong or untraceable results: it runs, nothing
fails, and the log looks normal. It starts with three doubts raised during development, then lists
other concerns of the same kind, and notes which are already covered in dev4.

The question behind all of them: **can the code be using values or data that I did not give it, or
losing data, without the run showing it?**

## Three doubts

**1. Forgotten placeholder values.** During development, a value is sometimes typed straight into the
code as a stand-in, for example a fixed file name, a fixed number of emails or a fixed label. If it is
never replaced, the code keeps using it. It then runs without errors but ignores the real input, and
nothing in the output shows that a stand-in was used.

**2. Hidden inputs.** The code may read a file that is not named on the command line, such as a lookup
table or a settings file. The results then depend on that file, but nothing in the command or the
run's records shows it was used. Someone repeating the run would not know it is needed, and the run
cannot be traced back to everything it used.

**3. Functions that quietly use outside variables.** Code tried out in the R console is sometimes pasted
into a function without renaming its variables. If a variable's name inside the function does not
match the function's own inputs, R looks for a variable with that name outside the function, for
example one left over in the session, and uses that without warning. The function then works only by
accident, and may give different results in a fresh session.

How each can be checked on the code:

- **1:** list every fixed value in `R/*.R` and check each is a deliberate, named setting, like
  `TRAIN_SHARE` or `OTHER_BODY_CHARS`, not a forgotten stand-in.
- **2:** compare the files the code actually reads, which `check_for_data_safety_<dt>.json` records,
  against the inputs named on the command line.
- **3:** lintr's `object_usage_linter` warns about variables used inside functions but defined nowhere
  in them (the "no visible binding" warnings), so each one can be checked.

## Other concerns of the same kind

### Inputs and data

1. **Silent data loss.** Rows are dropped or skipped (unreadable emails, failed decoding, duplicates)
   without the counts adding up in the log. *Check:* every step's "in", "dropped" and "out" counts
   reconcile, e.g. 204 in = 200 used + 4 left out.
2. **Wrong file picked up.** A leftover output from an earlier run, a file with the same name in another
   folder, or a relative path that resolves differently depending on where the run starts. *Check:*
   every file read is logged with its full path.
3. **Stale cached results.** A saved model or intermediate file from an earlier run is reused instead
   of being rebuilt from the current input.
4. **Encoding or locale differences.** The same input gives different text, sorting or dates on another
   machine, for example with a different language setting or time zone.

### Logic

5. **Silent fallbacks.** When something fails, the code quietly switches to a default (an empty string,
   "Unknown", 0) instead of stopping or warning, so a failure looks like a normal result.
6. **Swallowed errors.** A `tryCatch` that catches every error and carries on, hiding a real bug.
7. **Leakage between training and test sets.** Test emails, or information about them (their words,
   their senders), influence the model's training, which makes the accuracy look better than it
   really is.
8. **Hidden randomness.** A result depends on a random step whose seed is not fixed or recorded, so a
   rerun gives different numbers.
9. **Order dependence.** The output changes with the order of the input files or emails, or with the
   order the tests run in.

### Tests

10. **Tests that check too little.** A test that only checks "it ran" or "the file exists" passes even
    when the contents are wrong.
11. **Tests that share the code's mistake.** The expected values were produced by the same code being
    tested, so a bug is copied into the "right" answer.
12. **Made-up data that is too clean.** The made-up mail is tidier than the real mail, so the tests pass
    but real mail breaks the code.
13. **Untested branches.** Coverage shows lines that never run in any test, often the error paths. Those
    are exactly the paths most likely to be wrong.

### Records and reproducibility

14. **Results that cannot be traced.** You cannot tell which code version, settings and inputs produced
    a given output.
15. **Outputs overwritten.** A rerun replaces an earlier run's results, so earlier results cannot be
    compared.
16. **Package version drift.** An updated R package changes a function's behaviour, and the results
    change without any change to your code.

## What dev4 already covers

| Concern | How it is covered |
|---|---|
| 2. Wrong file picked up | `check_for_data_safety_<dt>.json` records every file read, with its full path |
| 8. Hidden randomness | The split seed is fixed and recorded in `split_<dt>.json` |
| 10. Tests that check too little | `tests/fail_on_purpose.R` shows the tests can fail |
| 13. Untested branches | The coverage report lists the lines no test runs |
| 14. Results that cannot be traced | `session_info_<dt>.json` records the code version, settings and inputs |
| 15. Outputs overwritten | Every output file is stamped with the run's date and time |
| 16. Package version drift | `session_info_<dt>.json` records the package versions |

The ones most worth checking next are 1 (silent data loss), 5 (silent fallbacks), 6 (swallowed errors)
and 7 (leakage between training and test sets). They could change the classifier's results without
any sign in the log.
