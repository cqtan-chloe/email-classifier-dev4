# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: Started from emailclf/__main__.py. Usage: Rscript R/main.R INPUT [--out-dir DIR] [--seed N]
#       Steps: read the mail, leave out emails without a user label (from the headers, before
#       their body text is extracted; listed in excluded_<dt>.csv), extract the body text,
#       shorten the bodies, check them, then split per primary (deepest) label: TRAIN_SHARE go to training, the others are the test
#       set, whose predictions go to predictions_<dt>.csv. Seed and counts: split_<dt>.json.
# NOTE: Parsing check (.check_bodies): an automated email always has text, so an empty body, or
#       HTML left in a body, means the parser went wrong. It runs on the shortened labelled
#       bodies (owner's choice), so HTML past the kept text is not seen. Such emails are listed in
#       body_check_<dt>.csv and logged as ERROR, but the run goes on and writes its outputs.
# NOTE: Each output file is written as soon as its object exists, not at the end of the run.
# NOTE: Before the checks and the split, bodies are cut by sender (.shorten_bodies): Grab first sentence, DBS
#       whole, others OTHER_BODY_CHARS; the model trains on and the outputs hold the cut bodies.
# NOTE: isNotExactly_<labelled|todo>_<dt>.csv list the emails whose predicted label is not exact
#       (IS_NOT_EXACTLY_COLS). They hold senders and subjects: owner only, like PRIVATE_* files.
# NOTE: Every CSV is checked after writing (.check_csv_columns); a row with the wrong number of
#       columns is logged as ERROR.
# NOTE: Every line on screen and in the run log starts "YYYY-MM-DD HH:MM:SS LEVEL  " (.emit), LEVEL
#       one of STEP, INFO, WARNING, ERROR. Lines held before the log opens keep their own time.
# NOTE: "STEP <name>" lines mark the start of each major step, from "Session starts" (first line
#       of main) to "Session is completed" (last line, also after an error). Lines from before the
#       log file is open are held in .log$pending and written when it opens.
# NOTE: c_logs_run_<dt>.txt is written by the run itself: every message (also shown on screen),
#       the result line, and a start and a finished line (exit code, seconds), even on an error.
#       It is opened before the guard starts, so it is not in io_manifest. Bad arguments stop the
#       run before the output folder is known, so they leave no log.
# NOTE: session_info_<dt>.json is the first file a run writes, before the guard starts (so it is
#       not in the manifest): git commit, R/library/package versions, locale, command line,
#       arguments and the input SHA-256s, which are reused as the guard's "before" hashes.
#       git missing or not a repo gives NA in "code", not an error.
# NOTE: Sender rules are learned and saved in PRIVATE_model_<dt>.rds (m$rules) on every run, but
#       applied to predictions only with --use-rules.
# NOTE: Without --seed the split uses DEFAULT_SEED, so runs are comparable; it is the seed of the
#       first real-mail split (out4/20261213_133649_realmail).
# WARNING: Unlike Python, which trains on all labelled mail and predicts the unlabelled, this
#          evaluates on a held-out split, so predictions_<dt>.csv no longer matches Python's.
# NOTE: The first email of each label (input order) is always in training, so every label is
#       learnable; a label with 1 or 2 emails is then all training and has no test emails.
# GOTCHA: The split must not depend on locale: labels are grouped in first-seen order, never by
#         sort, so one seed gives the same split on every machine with the same R RNG settings.
# WARNING: predictions_<dt>.csv and excluded_<dt>.csv hold account and Message-ID only. The
#          PRIVATE_* files hold the full emails (senders, subjects, bodies) and the model
#          (its vocabulary and rules hold addresses): owner only, never commit or share them.
# NOTE: PRIVATE_model_<dt>.rds is classifier_fit()'s list (`m`), PRIVATE_p_<dt>.rds is
#       classifier_predict()'s data.frame for the test emails (`p`). PRIVATE_todo_* (test set) and
#       PRIVATE_labelled_* (training set), .rds and .csv, are the emails with their predictions
#       appended; the training set is predicted by the model trained on it, to see if it recreates
#       the labels. The file names are the owner's choice: keep them.
# GOTCHA: In the .csv copies the labels list columns are one field each in X-Gmail-Labels form
#         (labels joined with ",", each quoted when needed); parse_gmail_labels() reads it back.
# GOTCHA: PRIVATE_*.csv are made for Excel: UTF-8 with a BOM (else non-ASCII text is garbled),
#         line breaks in a field become spaces, and text longer than an Excel cell (32,767 UTF-16
#         units) is cut with EXCEL_CUT_MARK; Excel would spill the rest into other cells. The
#         .rds copies keep every value whole. In R read them with read.csv(fileEncoding = "UTF-8-BOM").
# NOTE: isExactly: predicted_label is the email's primary user label (what the model was trained
#       to give). isIn: it is one of the user labels. completelyWrong: its top-level label is the
#       top level of none of them.
# NOTE: A lock beside the output folder (<out-dir>.lock, a directory holding the owner's PID)
#       stops two runs writing there at once. dir.create() is atomic, so only one run wins;
#       a lock whose PID is no longer running is left over from a crash and is removed.
# WARNING: Runs stay offline: the guard blocks network calls and hashes the mbox files before
#          and after; exit 4 (with io_manifest_<dt>.json) means mail changed or network was tried.
# NOTE: Exit codes match Python: 0 ok, 2 bad input or nothing to train on, 3 another run holds
#       the lock, 4 safety check failed.
# GOTCHA: The CSV is written like Python's csv module: CRLF line ends, fields quoted only when
#         they hold a comma, quote or line break; confidence with 3 decimals, new_sub True/False.
# ===========================================

LOCK_TIMEOUT <- 1
EXCEL_CELL_MAX <- 32767L
EXCEL_CUT_MARK <- " [cut to fit an Excel cell; the .rds file has the whole text]"
TRAIN_SHARE <- 0.75
# How split_train_test() divides the labelled emails (recorded in split_<dt>.json).
SPLIT_METHOD <- "stratified random sampling per primary label; first email of each label always in training"
# A sender domain counts as automated when at least this share of its emails carries an automated
# sign (list/bulk headers, noreply-style address): banks and platforms also send from plain addresses.
AUTOMATED_DOMAIN_SHARE <- 0.5
# An automated body shorter than this is listed (WARNING): it may be a partly parsed body.
SHORT_BODY_CHARS <- 20L
# Body kept for training and output, by sender domain (owner's choice): Grab receipts keep their
# first sentence, DBS receipts the whole body, all other mail its first OTHER_BODY_CHARS characters.
GRAB_DOMAIN_PATTERN <- "(^|\\.)grab\\.com$"
DBS_DOMAIN_PATTERN <- "(^|\\.)dbs\\.(com|com\\.sg)$"
OTHER_BODY_CHARS <- 100L
# A sentence ends at . ! or ? followed by a space or the end of the text.
FIRST_SENTENCE_PATTERN <- "^.*?[.!?](?=\\s|$)"
# Columns of isNotExactly_<labelled|todo>_<dt>.csv: the emails whose predicted label is not exact.
IS_NOT_EXACTLY_COLS <- c("account", "msg_id", "sender", "subject", "labels", "predicted_label", "confidence")
IS_NOT_EXACTLY_LABEL_SEP <- " | "
DEFAULT_SEED <- 1072633227L
# Packages the code calls; their versions go in session_info_<dt>.json.
USED_PACKAGES <- c("Matrix", "jsonlite", "digest", "xml2")
LOCK_POLL <- 0.05

# Folder of this file: from source() when sourced, else from Rscript's --file argument.
.script_dir <- function() {
	for (i in rev(seq_len(sys.nframe()))) {
		f <- sys.frame(i)$ofile
		if (!is.null(f)) {
			return(dirname(normalizePath(f)))
		}
	}
	f <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE))
	if (length(f)) dirname(normalizePath(f[1L])) else getwd()
}

# The run log: while a run is open, every message also goes to c_logs_run_<dt>.txt.
# Width of the level column: the longest level, WARNING.
LOG_LEVEL_WIDTH <- 7L
.log <- new.env()
.log$path <- NULL
# Lines written before the log file is open (its folder is known only after the arguments are read).
.log$pending <- NULL

# Writes a message to a stream (stdout for the result, stderr for messages) and to the run log,
# in sysadmin style: "YYYY-MM-DD HH:MM:SS LEVEL   message". Each line of a multi-line message
# gets its own stamp, so every line can be sorted and filtered on its own.
# A failed log write is dropped silently: logging the failure would loop back here.
.emit <- function(msg, con, level = "INFO") {
	lines <- strsplit(sub("\n+$", "", msg), "\n", fixed = TRUE)[[1L]]
	if (!length(lines)) lines <- ""
	text <- paste0(format(Sys.time(), "%Y-%m-%d %H:%M:%S"), " ", sprintf("%-*s", LOG_LEVEL_WIDTH, level), " ", lines, "\n", collapse = "")
	cat(text, file = con)
	if (!is.null(.log$path)) {
		tryCatch(cat(text, file = .log$path, append = TRUE), error = function(e) NULL)
	} else if (!is.null(.log$pending)) {
		.log$pending <- c(.log$pending, text)
	}
}

# Marks the start of a major step of the run, on screen and in the run log.
.step <- function(name) .emit(name, stderr(), "STEP")

log_info <- function(msg, level = "INFO") .emit(msg, stderr(), level)

# Called by the test mail generators, so a log always shows when its mail was made up.
log_simulated <- function(paths) {
	log_info(paste(c("fake data is being simulated", "the files generated is:", .show_path(paths)), collapse = "\n"), "WARNING")
}

.show_path <- function(p) if (.Platform$OS.type == "windows") gsub("/", "\\", p, fixed = TRUE) else p

# Labelled emails of all mailboxes; the unlabelled ones (left out while reading) are in attr "excluded".
load_emails <- function(mboxes) {
	excluded <- list()
	parts <- lapply(mboxes, function(path) {
		mine <- read_mbox(path, .file_stem(path))
		n_skip <- length(attr(mine, "skipped"))
		ex <- attr(mine, "excluded")
		excluded[[length(excluded) + 1L]] <<- data.frame(account = rep(.file_stem(path), length(ex)), msg_id = ex)
		log_info(sprintf(
			"%s: %d emails, %d skipped, %d without a user label left out", basename(path), nrow(mine) + length(ex), n_skip, length(ex)
		))
		if (n_skip) {
			log_info(sprintf(
				"Parsing check: %d emails in %s could not be parsed and are left out; the parser went wrong for them",
				n_skip, basename(path)
			), "ERROR")
		}
		mine
	})
	emails <- do.call(rbind, parts)
	attr(emails, "excluded") <- do.call(rbind, excluded)
	emails
}

# Lists the unlabelled emails left out while reading (written as soon as reading ends).
.write_excluded <- function(emails, path) {
	ex <- attr(emails, "excluded")
	ex_path <- .out_path(path, "excluded", "csv")
	guard_note_write(ex_path)
	.write_csv(ex_path, c("account", "msg_id"), list(ex$account, ex$msg_id))
	n_in <- nrow(emails) + nrow(ex)
	log_info(sprintf("Left out %d of %d emails without a user label (listed in %s)", nrow(ex), n_in, basename(ex_path)))
}

.csv_field <- function(x) {
	q <- grepl("[,\"\r\n]", x)
	x[q] <- paste0("\"", gsub("\"", "\"\"", x[q], fixed = TRUE), "\"")
	x
}

# GOTCHA: "\\" becomes "|" in every field (owner's choice): Excel and other readers can treat a
#         backslash before a quote as an escape and shift the columns. The .rds files keep it.
.write_csv <- function(path, header, cols, bom = FALSE) {
	cols <- lapply(cols, function(x) gsub("\\", "|", x, fixed = TRUE))
	rows <- do.call(paste, c(lapply(cols, .csv_field), sep = ","))
	text <- paste0(paste(c(paste(header, collapse = ","), rows), collapse = "\r\n"), "\r\n")
	con <- file(path, open = "wb")
	on.exit(close(con))
	if (bom) writeBin(as.raw(c(0xef, 0xbb, 0xbf)), con)
	writeBin(charToRaw(enc2utf8(text)), con)
	close(con)
	on.exit()
	invisible(.check_csv_columns(path, length(header)))
}

# Logs an ERROR when a row of a written CSV does not have `n` fields; the run continues.
# GOTCHA: Rows are found from the bytes, not with count.fields(): that gives NA for every line of a
#         quoted field that holds a line break (a valid CSV row) and cannot tell it from a quote left
#         open. Here a newline or comma ends a row or field only outside quotes, i.e. after an even
#         number of quote characters ("" inside a field counts twice, so it stays even).
.check_csv_columns <- function(path, n) {
	r <- readBin(path, "raw", file.size(path))
	if (!length(r)) {
		return(0L)
	}
	quotes <- which(r == as.raw(0x22))
	outside <- function(pos) findInterval(pos, quotes) %% 2L == 0L
	ends <- which(r == as.raw(0x0a))
	ends <- ends[outside(ends)]
	if (!length(ends) || ends[length(ends)] < length(r)) ends <- c(ends, length(r) + 1L)
	commas <- which(r == as.raw(0x2c))
	counts <- tabulate(findInterval(commas[outside(commas)], ends) + 1L, length(ends)) + 1L
	bad <- which(counts != n)
	# A quote left open swallows the rest of the file into the last row.
	if (length(quotes) %% 2L) bad <- union(bad, length(counts))
	if (length(bad)) {
		log_info(sprintf(
			"CSV check: %d of %d rows of %s do not have %d columns (first: row %d)",
			length(bad), length(counts), basename(path), n, bad[1L]
		), "ERROR")
	}
	length(bad)
}

# Text that fits one Excel cell: line breaks become spaces; over EXCEL_CELL_MAX UTF-16 units
# (characters beyond U+FFFF, e.g. emoji, count twice) it is cut and marked.
.excel_text <- function(x) {
	x <- gsub("[\r\n]+", " ", x)
	long <- which(nchar(x) > (EXCEL_CELL_MAX - nchar(EXCEL_CUT_MARK)) %/% 2L)
	for (k in long) {
		u <- utf8ToInt(x[k])
		units <- cumsum(1L + (u > 0xFFFFL))
		if (units[length(units)] > EXCEL_CELL_MAX) {
			x[k] <- paste0(intToUtf8(u[units <= EXCEL_CELL_MAX - nchar(EXCEL_CUT_MARK)]), EXCEL_CUT_MARK)
		}
	}
	x
}

# File beside `path` (predictions_<dt>.csv) with the same <dt>: <name>_<dt>.<ext>.
.out_path <- function(path, name, ext) {
	file.path(dirname(path), sub("^predictions_(.*)\\.csv$", sprintf("%s_\\1.%s", name, ext), basename(path)))
}

.private_path <- function(path, name, ext) .out_path(path, paste0("PRIVATE_", name), ext)

# TRUE for training rows: per label, the first email plus a random share of the others, so that
# round(share * n) of its n emails (at least 1) train. Call after set.seed() to repeat a split.
split_train_test <- function(lab, share = TRAIN_SHARE) {
	train <- logical(length(lab))
	for (idx in split(seq_along(lab), factor(lab, levels = unique(lab)))) {
		k <- floor(share * length(idx) + 0.5)
		rest <- idx[-1L]
		train[c(idx[1L], rest[sample.int(length(rest), k - 1L)])] <- TRUE
	}
	train
}

.save_rds <- function(x, path) {
	guard_note_write(path)
	saveRDS(x, path)
}

# Not ifelse(): with no rows it returns logical(0), and the column would not be character.
.true_false <- function(x) c("False", "True")[x + 1L]

# Emails with their predictions appended, saved whole (.rds) and as CSV.
.save_with_predictions <- function(emails, p, path, name) {
	out <- emails
	out$predicted_label <- p$label
	out$confidence <- sprintf("%.3f", p$confidence)
	out$source <- p$source
	out$new_sub_label <- .true_false(p$new_sub)
	clean <- lapply(emails$labels, clean_labels)
	i <- seq_along(clean)
	out$isExactly <- .true_false(p$label == vapply(emails$labels, primary_label, "") & lengths(clean) > 0L)
	out$isIn <- .true_false(vapply(i, function(k) p$label[k] %in% clean[[k]], TRUE))
	out$completelyWrong <- .true_false(vapply(i, function(k) !(split_label(p$label[k])$top %in% split_label(clean[[k]])$top), TRUE))
	.save_rds(out, .private_path(path, name, "rds"))
	csv <- .private_path(path, name, "csv")
	guard_note_write(csv)
	cols <- lapply(out, function(col) if (is.list(col)) vapply(col, function(l) paste(.csv_field(l), collapse = ","), "") else col)
	.write_csv(csv, names(out), lapply(cols, .excel_text), bom = TRUE)
	isNotExactly <- out[out$isExactly == "False", IS_NOT_EXACTLY_COLS, drop = FALSE]
	isNotExactly[] <- lapply(isNotExactly, function(col) {
		if (is.list(col)) vapply(col, paste, "", collapse = IS_NOT_EXACTLY_LABEL_SEP) else col
	})
	isNotExactly_path <- .out_path(path, paste0("isNotExactly_", name), "csv")
	guard_note_write(isNotExactly_path)
	.write_csv(isNotExactly_path, names(isNotExactly), lapply(isNotExactly, .excel_text), bom = TRUE)
}

.pct <- function(n, total) sprintf("%.2f%%", 100 * n / total)

# Logs (as ERROR) automated emails whose body is empty or still holds HTML, and (as WARNING) very
# short ones, and lists them in body_check_<dt>.csv; the run continues. Returns the number of errors.
.check_bodies <- function(emails, path) {
	dom <- email_fields(emails)$domain
	auto <- emails$automated
	if (length(auto)) auto <- auto | (nzchar(dom) & ave(as.numeric(auto), dom, FUN = mean) >= AUTOMATED_DOMAIN_SHARE)
	empty <- auto & !nzchar(emails$body)
	html <- auto & (grepl(HTML_ANY_TAG_PATTERN, emails$body, ignore.case = TRUE, perl = TRUE) |
		grepl(HTML_ENTITY_PATTERN, emails$body, ignore.case = TRUE, perl = TRUE))
	short <- auto & !empty & !html & nchar(emails$body) < SHORT_BODY_CHARS
	bad <- empty | html | short
	check_path <- .out_path(path, "body_check", "csv")
	guard_note_write(check_path)
	problem <- ifelse(empty[bad], "empty body", ifelse(html[bad], "html left", "short body"))
	.write_csv(check_path, c("account", "msg_id", "problem"), list(emails$account[bad], emails$msg_id[bad], problem))
	for (k in list(list(empty, "have an empty body"), list(html, "still contain HTML"))) {
		n <- sum(k[[1L]])
		if (n) {
			log_info(sprintf(
				"Parsing check: %d of %d automated emails %s; the parser went wrong for them (listed in %s)",
				n, sum(auto), k[[2L]], basename(check_path)
			), "ERROR")
		}
	}
	if (any(short)) {
		log_info(sprintf(
			"Parsing check: %d of %d automated emails have a body under %d characters; check them (listed in %s)",
			sum(short), sum(auto), SHORT_BODY_CHARS, basename(check_path)
		), "WARNING")
	}
	if (!any(bad)) log_info(sprintf("Parsing check: all %d automated emails have a body without HTML", sum(auto)))
	sum(empty | html)
}

# Bodies cut by sender (see GRAB_DOMAIN_PATTERN); run after .check_bodies, which needs the whole text.
.shorten_bodies <- function(emails) {
	dom <- email_fields(emails)$domain
	body <- emails$body
	grab <- grepl(GRAB_DOMAIN_PATTERN, dom)
	dbs <- grepl(DBS_DOMAIN_PATTERN, dom)
	other <- !grab & !dbs
	body[other] <- substr(body[other], 1L, OTHER_BODY_CHARS)
	hit <- regexpr(FIRST_SENTENCE_PATTERN, body[grab], perl = TRUE)
	body[grab][hit > 0L] <- regmatches(body[grab], hit)
	body
}

# Leave out emails without a user label, split the rest, train, and write the test predictions
# to `path`. Returns c(trained on, tested).
# Steps after reading: shorten the bodies, check them, split, train, predict, compare. Each output
# file is written as soon as its object exists.
# NOTE: The checks run on the shortened bodies, so HTML left past the kept text is not seen.
predict_to_csv <- function(emails, path, seed = DEFAULT_SEED, use_rules = FALSE) {
	n_excluded <- nrow(attr(emails, "excluded"))
	.step("Shorten the bodies")
	emails$body <- .shorten_bodies(emails)
	.step("Check the bodies")
	.check_bodies(emails, path)
	lab <- vapply(emails$labels, primary_label, "")
	if (!nrow(emails)) stop(emailclf_error("no labelled emails to train on", "emailclf_value_error"))
	set.seed(seed)
	is_train <- split_train_test(lab)
	train <- emails[is_train, , drop = FALSE]
	test <- emails[!is_train, , drop = FALSE]
	n_test_labels <- length(unique(lab[!is_train]))
	split_path <- .out_path(path, "split", "json")
	guard_note_write(split_path)
	rk <- RNGkind() # generator, normal, sample: the split uses the generator and sample.int
	writeLines(jsonlite::toJSON(list(
		split = list(
			method = SPLIT_METHOD, train_share = TRAIN_SHARE, seed = seed,
			rng_kind = list(generator = rk[1L], normal = rk[2L], sample = rk[3L]),
			rng_used_by_split = "generator + sample (sample.int)", r_version = R.version.string
		),
		counts = list(
			emails_in = nrow(emails) + n_excluded, excluded = n_excluded, used = nrow(emails), train = nrow(train),
			test = nrow(test), labels = length(unique(lab)), labels_in_test = n_test_labels
		)
	), auto_unbox = TRUE, pretty = 2), split_path)
	log_info(sprintf(
		"%s used for training. %s used for testing (%d and %d of %d emails; seed %d)",
		.pct(nrow(train), nrow(emails)), .pct(nrow(test), nrow(emails)), nrow(train), nrow(test), nrow(emails), seed
	))
	log_info(sprintf("%d of %d labels have test emails", n_test_labels, length(unique(lab))))
	.step("Train the model")
	m <- classifier_fit(train)
	.save_rds(m, .private_path(path, "model", "rds"))
	log_info(sprintf("Sender rules: %d learned, %s", length(m$rules), if (use_rules) "applied (--use-rules)" else "not applied"))
	.step("Predict - test set")
	p <- classifier_predict(m, test, use_rules = use_rules)
	.save_rds(p, .private_path(path, "p", "rds"))
	guard_note_write(path)
	.write_csv(
		path, c("account", "msg_id", "predicted_label", "confidence", "source", "new_sub_label"),
		list(test$account, test$msg_id, p$label, sprintf("%.3f", p$confidence), p$source, ifelse(p$new_sub, "True", "False"))
	)
	.save_with_predictions(test, p, path, "todo")
	# Every training email has a label, so m$vec$x holds their rows in this order: no second split.
	.step("Predict - training set")
	p_t <- classifier_predict(m, train, x = m$vec$x, use_rules = use_rules)
	.save_with_predictions(train, p_t, path, "labelled")
	.step("Compare")
	for (s in list(list("training", p_t, lab[is_train]), list("test", p, lab[!is_train]))) {
		same <- sum(s[[2L]]$label == s[[3L]])
		n <- length(s[[3L]])
		log_info(sprintf("Exact label on %s emails: %d of %d (%s)", s[[1L]], same, n, .pct(same, max(1L, n))))
	}
	c(nrow(train), nrow(test))
}

.pid_alive <- function(pid) {
	if (is.na(pid)) {
		return(FALSE)
	}
	if (.Platform$OS.type == "windows") {
		out <- suppressWarnings(system2("tasklist", c("/FI", shQuote(paste("PID eq", pid)), "/NH", "/FO", "CSV"), stdout = TRUE, stderr = FALSE))
		return(any(grepl(sprintf("\"%d\"", pid), out, fixed = TRUE)))
	}
	isTRUE(tools::pskill(pid, 0L))
}

# Python Path.with_suffix(".lock"): the last suffix of the folder name is replaced.
.lock_path <- function(out) {
	out <- sub("[/\\\\]+$", "", out)
	b <- basename(out)
	i <- regexpr("\\.[^.]*$", b)
	if (i > 1L) b <- substr(b, 1L, i - 1L)
	file.path(dirname(out), paste0(b, ".lock"))
}

lock_acquire <- function(lock, timeout = LOCK_TIMEOUT) {
	deadline <- Sys.time() + timeout
	repeat {
		if (dir.create(lock, showWarnings = FALSE)) {
			writeLines(as.character(Sys.getpid()), file.path(lock, "pid"))
			guard_note_write(lock)
			return(TRUE)
		}
		pid_file <- file.path(lock, "pid")
		pid <- if (file.exists(pid_file)) suppressWarnings(as.integer(readLines(pid_file, n = 1L, warn = FALSE))) else NA_integer_
		# A lock with no PID yet may be one being created right now: only a dead owner is stale.
		if (length(pid) && !is.na(pid) && !.pid_alive(pid)) {
			unlink(lock, recursive = TRUE)
			next
		}
		if (Sys.time() >= deadline) {
			return(FALSE)
		}
		Sys.sleep(LOCK_POLL)
	}
}

lock_release <- function(lock) {
	unlink(lock, recursive = TRUE)
	guard_note_delete(lock)
}

.run <- function(mboxes, out, path, seed = DEFAULT_SEED, use_rules = FALSE) {
	dir.create(out, recursive = TRUE, showWarnings = FALSE)
	lock <- .lock_path(out)
	if (!lock_acquire(lock)) {
		log_info("Another emailclf run is in progress.", "ERROR")
		return(3L)
	}
	on.exit(lock_release(lock))
	tryCatch(
		{
			# The three steps run per message in one pass (labels are read from the headers first and an
			# unlabelled message is dropped before its body is extracted), so they are marked together.
			.step("Read the mail")
			.step("Remove unlabelled mail")
			.step("Extract the body text")
			emails <- load_emails(mboxes)
			.write_excluded(emails, path)
			n <- predict_to_csv(emails, path, seed, use_rules)
			.emit(sprintf("Trained on %d, predicted %d test emails -> %s", n[1L], n[2L], .show_path(path)), stdout())
			0L
		},
		emailclf_value_error = function(e) {
			log_info(paste("Cannot train:", conditionMessage(e)), "ERROR")
			2L
		}
	)
}

USAGE <- "usage: emailclf [-h] [--out-dir OUT_DIR] [--seed SEED] [--use-rules] input"

.parse_args <- function(argv) {
	out <- list(input = NA_character_, out_dir = "output", seed = DEFAULT_SEED, use_rules = FALSE)
	i <- 1L
	while (i <= length(argv)) {
		a <- argv[i]
		if (a %in% c("-h", "--help")) {
			cat(USAGE, "\n\nLeave out mail without a user label, split the rest per label (75% training),\n",
				"train, and predict the test emails.\n", sep = "")
			return(list(exit = 0L))
		} else if (a == "--out-dir") {
			if (i == length(argv)) {
				return(list(error = "argument --out-dir: expected one argument"))
			}
			out$out_dir <- argv[i + 1L]
			i <- i + 1L
		} else if (startsWith(a, "--out-dir=")) {
			out$out_dir <- sub("^--out-dir=", "", a)
		} else if (a == "--use-rules") {
			out$use_rules <- TRUE
		} else if (a == "--seed" || startsWith(a, "--seed=")) {
			v <- if (a == "--seed") argv[i + 1L] else sub("^--seed=", "", a)
			if (a == "--seed") i <- i + 1L
			seed <- suppressWarnings(as.integer(v))
			if (is.na(v) || !grepl("^[0-9]+$", v) || is.na(seed)) {
				return(list(error = "argument --seed: expected a whole number from 0 to 2147483647"))
			}
			out$seed <- seed
		} else if (startsWith(a, "-") && nchar(a) > 1L) {
			return(list(error = paste("unrecognized arguments:", a)))
		} else if (is.na(out$input)) {
			out$input <- a
		} else {
			return(list(error = paste("unrecognized arguments:", a)))
		}
		i <- i + 1L
	}
	if (is.na(out$input)) {
		return(list(error = "the following arguments are required: input"))
	}
	out
}

.usage_error <- function(msg) {
	.emit(paste0(USAGE, "\nemailclf: error: ", msg), stderr(), "ERROR")
	2L
}

# The argument values the run used, after defaults are filled in.
.args_record <- function(args, started) {
	list(
		input = args$input,
		input_full_path = normalizePath(args$input, winslash = "/", mustWork = FALSE),
		out_dir = args$out_dir,
		seed = args$seed,
		use_rules = args$use_rules,
		started = format(started, "%Y-%m-%d %H:%M:%S %Z"),
		working_dir = normalizePath(getwd(), winslash = "/")
	)
}

# Writes a JSON record; a write error is logged as a WARNING and the run goes on.
.write_record <- function(x, path, what) {
	tryCatch(
		{
			dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
			writeLines(jsonlite::toJSON(x, auto_unbox = TRUE, pretty = 2, null = "null", na = "null"), path, useBytes = TRUE)
			log_info(sprintf("%s saved in %s", what, basename(path)))
		},
		error = function(e) log_info(sprintf("Could not save the %s in %s: %s", tolower(what), basename(path), conditionMessage(e)), "WARNING")
	)
	invisible(path)
}

# The command line as one string: Rscript, the script as given with --file=, then the arguments.
# Parts holding a space or a quote are quoted, so the string can be pasted back into a shell.
.command_line <- function(argv) {
	q <- function(x) ifelse(grepl("[[:space:]\"]", x) | !nzchar(x), paste0("\"", gsub("\"", "\\\"", x, fixed = TRUE), "\""), x)
	rscript <- normalizePath(file.path(R.home(), "bin", "Rscript.exe"), winslash = "/", mustWork = FALSE)
	if (.Platform$OS.type != "windows") rscript <- file.path(R.home("bin"), "Rscript")
	script <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE))
	paste(q(c(rscript, gsub("\\", "/", script[seq_len(min(1L, length(script)))], fixed = TRUE), argv)), collapse = " ")
}

# Git commit of the code and how many files differ from it; NA when git or the repo is missing.
.git_state <- function(dir) {
	git <- function(...) {
		r <- tryCatch(suppressWarnings(system2("git", c("-C", shQuote(dir), ...), stdout = TRUE, stderr = FALSE)), error = function(e) NULL)
		if (is.null(r) || !is.null(attr(r, "status"))) NULL else r
	}
	commit <- git("rev-parse", "HEAD")
	dirty <- if (is.null(commit)) NULL else git("status", "--porcelain")
	n <- if (is.null(commit)) NA_integer_ else length(dirty)
	list(
		git_commit = if (is.null(commit)) NA_character_ else commit[1L],
		git_uncommitted_changes = if (is.na(n)) NA else n > 0L,
		git_uncommitted_files = n
	)
}

# "LC_COLLATE=x;LC_CTYPE=y;..." as named fields; a single-value locale such as "C" is kept as "all".
.locale_fields <- function(loc) {
	parts <- strsplit(loc, ";", fixed = TRUE)[[1L]]
	if (!length(parts) || !all(grepl("=", parts, fixed = TRUE))) {
		return(list(all = loc))
	}
	stats::setNames(as.list(sub("^[^=]*=", "", parts)), sub("=.*$", "", parts))
}

.pkg_versions <- function(pkgs) {
	# The version as the package states it (packageVersion() would turn "1.6-5" into "1.6.5").
	ver <- function(p) if (requireNamespace(p, quietly = TRUE)) utils::packageDescription(p, fields = "Version") else NA_character_
	stats::setNames(lapply(pkgs, ver), pkgs)
}

# SHA-256 of each mbox the input names, by path; none when the input is not usable (the run then
# stops with its usual input error after session_info is written).
.input_hashes <- function(input) {
	files <- tryCatch(input_files(input), error = function(e) character())
	stats::setNames(vapply(files, sha256_file, ""), files)
}

# Everything needed to reproduce a run: code commit, R and library versions, locale, time zone,
# packages, the command line and argument values, and the SHA-256 of each input mbox.
# hashes: SHA-256 of each input mbox, named by path (.input_hashes).
.session_info <- function(stamp, argv, args, started, hashes) {
	# Loading the used packages first lists their dependencies too, as a finished run would.
	used <- .pkg_versions(USED_PACKAGES)
	s <- utils::sessionInfo()
	ext <- extSoftVersion()
	libxml2 <- tryCatch(as.character(utils::getFromNamespace("libxml2_version", "xml2")()), error = function(e) NA_character_)
	loaded <- names(s$loadedOnly)
	deps <- setdiff(loaded, USED_PACKAGES)
	infile <- function(f) list(file = normalizePath(f, winslash = "/", mustWork = FALSE), sha256 = unname(hashes[[f]]))
	infiles <- lapply(names(hashes), infile)
	list(
		run = list(stamp = stamp),
		code = .git_state(dirname(.script_dir())),
		r = list(
			version = R.version.string, platform = s$platform, running = s$running,
			home = normalizePath(R.home(), winslash = "/", mustWork = FALSE)
		),
		math_libraries = list(
			matprod = s$matprod,
			blas = if (nzchar(s$BLAS)) s$BLAS else "R's built-in reference BLAS",
			lapack = if (nzchar(s$LAPACK)) s$LAPACK else "R's built-in LAPACK",
			lapack_version = La_version()
		),
		external_libraries = list(
			libxml2 = libxml2, pcre = ext[["PCRE"]], icu = ext[["ICU"]], iconv = ext[["iconv"]],
			zlib = ext[["zlib"]], bzlib = ext[["bzlib"]], xz = ext[["xz"]], tre = ext[["TRE"]]
		),
		locale = .locale_fields(s$locale),
		time_zone = list(tzone = s$tzone, tzcode_type = s$tzcode_type),
		packages = list(
			attached_base = s$basePkgs,
			used_by_code = used,
			loaded_as_dependencies = stats::setNames(lapply(s$loadedOnly[deps], function(p) p$Version), deps)
		),
		command_line = .command_line(argv),
		input_args = .args_record(args, started),
		infiles = infiles
	)
}

main <- function(argv = commandArgs(TRUE)) {
	# A log already open (the test log, when the tests call main()) is set aside and restored at the end.
	outer_log <- .log$path
	.log$path <- NULL
	.log$pending <- character()
	# A run that stops before its log opens (bad arguments, --help) still ends with the last STEP line.
	on.exit({
		if (is.null(.log$path)) {
			.step("Session is completed")
			.log$path <- outer_log
		}
		.log$pending <- NULL
	})
	.step("Session starts")
	args <- .parse_args(argv)
	if (!is.null(args$exit)) {
		return(args$exit)
	}
	if (!is.null(args$error)) {
		return(.usage_error(args$error))
	}
	out <- args$out_dir
	started <- Sys.time()
	stamp <- format(started, "%Y%m%d_%H%M%S")
	log_info(paste("Run started:", .command_line(argv)))
	# session_info is the run's first file, so even a run that fails later says what it ran on.
	hashes <- .input_hashes(args$input)
	.write_record(
		.session_info(stamp, argv, args, started, hashes), file.path(out, sprintf("session_info_%s.json", stamp)), "Session info"
	)
	.log_open(file.path(out, sprintf("c_logs_run_%s.txt", stamp)))
	status <- "stopped by an error"
	on.exit(
		{
			log_info(sprintf("Run finished: %s after %.0f s", status, as.numeric(difftime(Sys.time(), started, units = "secs"))))
			.step("Session is completed")
			.log$path <- outer_log
		},
		add = TRUE
	)
	code <- .main_run(args, out, stamp, hashes)
	status <- sprintf("exit code %d", code)
	code
}

# Opens the run log for this run; it is written to as messages come, so a crash keeps what came before.
.log_open <- function(path) {
	ok <- tryCatch(
		{
			dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
			file.create(path)
		},
		error = function(e) FALSE
	)
	.log$path <- if (isTRUE(ok)) path else NULL
	if (isTRUE(ok)) tryCatch(cat(.log$pending, sep = "", file = path, append = TRUE), error = function(e) NULL)
	.log$pending <- NULL
	if (!isTRUE(ok)) log_info(sprintf("Could not open the run log %s; messages go to the screen only", path), "WARNING")
}

.main_run <- function(args, out, stamp, hashes) {
	guard_enter()
	g <- tryCatch(
		{
			mboxes <- input_files(args$input)
			guard_add_inputs(mboxes, hashes)
			code <- .run(mboxes, out, file.path(out, sprintf("predictions_%s.csv", stamp)), args$seed, args$use_rules)
			guard_exit()
		},
		emailclf_input_error = function(e) {
			guard_exit()
			structure(list(), usage = conditionMessage(e))
		},
		# An unexpected error (e.g. out of memory) still records the safety check before stopping.
		error = function(e) {
			log_info(paste("Run stopped:", conditionMessage(e)), "ERROR")
			g <- guard_exit()
			if (!is.null(g) && dir.exists(out)) guard_write_manifest(g, file.path(out, sprintf("io_manifest_%s.json", stamp)))
			stop(e)
		}
	)
	if (!is.null(attr(g, "usage"))) {
		return(.usage_error(attr(g, "usage")))
	}
	manifest <- file.path(out, sprintf("io_manifest_%s.json", stamp))
	guard_write_manifest(g, manifest)
	if (!guard_mail_unchanged(g) || length(g$network_attempts)) {
		log_info(paste("Safety check failed, see", .show_path(manifest)), "WARNING")
		return(4L)
	}
	code
}

for (f in c("records.R", "sources.R", "model.R", "guard.R")) source(file.path(.script_dir(), f))

if (sys.nframe() == 0L) quit(status = main())
