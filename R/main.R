# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: Started from emailclf/__main__.py. Usage: Rscript R/main.R INPUT [--out-dir DIR] [--seed N]
#       Steps: read the mail, leave out emails without a user label (from the headers, before
#       their body text is extracted; listed in excluded_<dt>.csv), extract the body text,
#       shorten the bodies, check them, then split per primary (deepest) label: TRAIN_SHARE go to training, the others are the test
#       set, whose predictions go to predictions_<dt>.csv. Seed and counts: split_<dt>.json.
# NOTE: Each output file is written as soon as its object exists, not at the end of the run.
# NOTE: c_logs_run_<dt>.txt is written by the run itself: every message (also shown on screen),
#       the result line, and a start and a finished line (exit code, seconds), even on an error.
#       It is opened before the guard starts, so it is not in check_for_data_safety. Bad arguments stop the
#       run before the output folder is known, so they leave no log.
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
# WARNING: Runs stay offline: the guard blocks network calls and hashes the mbox files before
#          and after; exit 4 (with check_for_data_safety_<dt>.json) means mail changed or network was tried.
# NOTE: Exit codes match Python: 0 ok, 2 bad input or nothing to train on, 3 another run holds
#       the lock, 4 safety check failed.
# ===========================================

TRAIN_SHARE <- 0.75
# How split_train_test() divides the labelled emails (recorded in split_<dt>.json).
SPLIT_METHOD <- "stratified random sampling per primary label; first email of each label always in training"
DEFAULT_SEED <- 1072633227L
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

.pct <- function(n, total) sprintf("%.2f%%", 100 * n / total)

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
	if (!nrow(emails)) stop(new_error("no labelled emails to train on", "emailclf_value_error"))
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
			if (!is.null(g) && dir.exists(out)) guard_write_safety_check(g, file.path(out, sprintf("check_for_data_safety_%s.json", stamp)))
			stop(e)
		}
	)
	if (!is.null(attr(g, "usage"))) {
		return(.usage_error(attr(g, "usage")))
	}
	safety_check <- file.path(out, sprintf("check_for_data_safety_%s.json", stamp))
	guard_write_safety_check(g, safety_check)
	if (!guard_mail_unchanged(g) || length(g$network_attempts)) {
		log_info(paste("Safety check failed, see", .show_path(safety_check)), "WARNING")
		return(4L)
	}
	code
}

# logger.R first: the other files log and raise their errors with new_error().
CODE_FILES <- c("logger.R", "records.R", "read_mailbox.R", "model.R", "guard.R", "outputs.R", "checks.R", "session.R", "lock.R")
for (f in CODE_FILES) source(file.path(.script_dir(), f))

if (sys.nframe() == 0L) quit(status = main())
