# R/: the classifier code, one file per job

Each file below holds the code for one job of a run. `main.R` is the entry point
(`Rscript R/main.R INPUT [--out-dir DIR] [--seed N] [--use-rules]`). It loads all the other files
and holds only the run itself, so the steps of a run can be read from top to bottom in it.

## The run (main.R)

| File | Job | Main functions |
|---|---|---|
| `main.R` | **The run itself**: read the arguments, take the lock, read the mail, split, train, predict, compare | `main`, `.parse_args`, `.run`, `predict_to_csv`, `split_train_test`, `load_emails` |
| `logger.R` | **Logging**: every message on screen and in the run log, in one format | `.emit`, `.step`, `log_info`, `log_simulated`, `.show_path`, `.log_open`, `new_error` |
| `outputs.R` | **Writing outputs**: the CSV and RDS files, each CSV checked after writing | `.write_csv`, `.check_csv_columns`, `.excel_text`, `.save_rds`, `.save_with_predictions`, `.write_excluded`, `.out_path` |
| `checks.R` | **Checking the parsing**: shorten the bodies, flag bodies the parser got wrong | `.check_bodies`, `.shorten_bodies` |
| `session.R` | **Run records**: `session_info_<dt>.json` (code version, R and package versions, command line, input hashes) | `.session_info`, `.write_record`, `.git_state`, `.command_line`, `.pkg_versions`, `.input_hashes` |
| `lock.R` | **Lock against two runs** writing to the same output folder at once | `.pid_alive`, `.lock_path`, `lock_acquire`, `lock_release` |

## What a run does, step by step

The steps of a run, in order, with the file that holds each step's code in brackets. The names of steps 1, 3-5 and 7-11 are the `STEP` lines in the run log; steps 2 and 6 have no `STEP` line of their own.

1. **Session starts**
   - Read the arguments [`main.R`]
   - Write `session_info_<dt>.json` [`session.R`]
   - Open the run log [`logger.R`]
2. **Start the safety guard**
   - Block network calls and hash the mail files [`guard.R`]
   - Take the lock [`lock.R`]
3. **Read the mail, Remove unlabelled mail, Extract the body text**
   - One pass per message [`read_mailbox.R`, `records.R`]
   - List the unlabelled emails in `excluded_<dt>.csv` [`outputs.R`]
4. **Shorten the bodies**
   - Cut each body by sender [`checks.R`]
5. **Check the bodies**
   - List the problems in `body_check_<dt>.csv` [`checks.R`]
6. **Split**
   - Divide the labelled emails into training and test sets [`main.R`]
   - Write `split_<dt>.json` [`main.R`]
7. **Train the model**
   - Fit the classifier on the training set [`model.R`]
   - Save it [`outputs.R`]
8. **Predict - test set**
   - Write `predictions_<dt>.csv` and the `PRIVATE_todo_*` files [`model.R`, `outputs.R`]
9. **Predict - training set**
   - Write the `PRIVATE_labelled_*` files [`model.R`, `outputs.R`]
10. **Compare**
   - Compare the predicted labels with the real ones [`main.R`]
11. **Session is completed**
   - Write `check_for_data_safety_<dt>.json` [`guard.R`]
   - Release the lock [`lock.R`]

## The other files

| File | Job |
|---|---|
| `read_mailbox.R` | Find the input mailboxes and read them: MIME parts, decoding, HTML to text, Gmail labels |
| `records.R` | The email table and the label helpers (primary label, top level, sub-label) |
| `model.R` | The classifier: `classifier_fit` and `classifier_predict` |
| `guard.R` | The safety guard: no network, mail unchanged, every file written or read recorded |

`main.R` loads the files in this order: `logger.R` first, because every other file logs or raises its errors with `new_error`; then `records.R`, `read_mailbox.R`, `model.R`, `guard.R`, `outputs.R`, `checks.R`, `session.R`, `lock.R`.
Files whose names start with `c_bak_` are backups taken before each change. They are not loaded.

## Planned: splitting read_mailbox.R

Not done yet. `read_mailbox.R` (839 lines, formerly `sources.R`) holds several jobs, so it is to be split
the same way as `main.R`. Each row is a file it would become and the code from today's `read_mailbox.R` that would move there.

| File | Job | Code involved |
|---|---|---|
| `inputs.R` | **Finding the input mailboxes**: from a `.mbox` file, or from a `.txt` list of mbox paths | `input_files`, `.listed_files`, `.file_suffix`, `.file_stem`, `.is_absolute`, `.resolve`; constants `MBOX_SUFFIX`, `LIST_SUFFIX` |
| `decode.R` | **Turning bytes into text**: charsets, quoted-printable and base64 bodies, encoded headers such as `=?utf-8?B?...?=` | `.charset_name`, `.decode_bytes`, `.replace_bytes`, `.unhex`, `.ascii`, `.is_space`, `.nonctext`, `.decode_rfc2047`, `.decode` |
| `html.R` | **HTML to plain text**: drop tags, flatten tables, collapse spaces, shorten URLs | `.html_text`, `.visible_text`, `.flatten_tables`, `.space_tags`, `.body_text`, `.drop_broken_tags`, `.collapse`; constants `HTML_TAG_NAMES`, `HTML_TAG_PATTERN`, `HTML_ANY_TAG_PATTERN`, `HTML_ENTITY_PATTERN`, `BLOCK_TAG_PATTERN`, `TABLE_CELL_SEP`, `TABLE_ROW_SEP`, `URL_QUERY_PATTERN` |
| `mime.R` | **Taking a message apart**: headers, parameters, multipart parts, and choosing the body part | `.parse_part`, `.header`, `.params`, `.unquote`, `.param`, `.content_type`, `.has_filename`, `.split_multipart`, `.find_part`, `.payload_bytes`, `.plain_text`, `.part_text` |
| `labels.R` | **Reading the Gmail labels** from `X-Gmail-Labels` and leaving out Gmail's own labels (Inbox, Category ...) | `parse_gmail_labels`, `.csv_row`, `.is_system_label`; constants `MBOX_SYSTEM_LABELS`, `MBOX_CATEGORY_PREFIX` |
| `read_mailbox.R` (kept) | **Reading a mailbox into the email table**: one row per message, marking automated senders, skipping unreadable messages | `read_mbox`, `.message_to_email`, `.is_automated`; constants `READ_CHUNK`, `EMAIL_HEADERS`, `AUTOMATED_HEADERS`, `AUTOMATED_SENDER_PATTERN` |

Points to watch:
- `HTML_ANY_TAG_PATTERN` and `HTML_ENTITY_PATTERN` are also used by `checks.R`; that is fine, since `main.R` loads every file before a run starts.
- `parse_gmail_labels` is also used to read labels back from the CSV outputs, so the label code gets its own file.
