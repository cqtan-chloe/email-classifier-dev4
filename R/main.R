# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: R port of emailclf/__main__.py. Usage: Rscript R/main.R INPUT [--out-dir DIR]
#       Model output only: trains on the labelled emails of the input and writes the
#       predictions for the unlabelled ones to predictions_<dt>.csv. No evaluation.
# WARNING: predictions_<dt>.csv holds account, Message-ID and prediction only. The PRIVATE_*
#          files beside it hold the full emails (senders, subjects, snippets) and the model
#          (its vocabulary and rules hold addresses): owner only, never commit or share them.
# NOTE: PRIVATE_model_<dt>.rds is classifier_fit()'s list (`m`), PRIVATE_p_<dt>.rds is
#       classifier_predict()'s data.frame for the unlabelled emails (`p`). PRIVATE_todo_* and
#       PRIVATE_labelled_* (.rds and .csv) are the emails with their predictions appended; the
#       labelled set is predicted by the model trained on it, to see if it recreates the labels.
# GOTCHA: In the .csv copies the labels list columns are one field each in X-Gmail-Labels form
#         (labels joined with ",", each quoted when needed); parse_gmail_labels() reads it back.
# NOTE: isExactly: predicted_label is the email's primary user label (what the model was trained
#       to give). isIn: it is one of the user labels. completelyWrong: its top-level label is the
#       top level of none of them. Unlabelled emails have no user labels, so there all three
#       just say "no answer to compare with" (False, False, True).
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

log_info <- function(msg, level = "INFO") cat(level, " ", msg, "\n", sep = "", file = stderr())

.show_path <- function(p) if (.Platform$OS.type == "windows") gsub("/", "\\", p, fixed = TRUE) else p

load_emails <- function(mboxes) {
	parts <- lapply(mboxes, function(path) {
		mine <- read_mbox(path, .file_stem(path))
		log_info(sprintf("%s: %d emails, %d skipped", basename(path), nrow(mine), length(attr(mine, "skipped"))))
		mine
	})
	do.call(rbind, parts)
}

.csv_field <- function(x) {
	q <- grepl("[,\"\r\n]", x)
	x[q] <- paste0("\"", gsub("\"", "\"\"", x[q], fixed = TRUE), "\"")
	x
}

.write_csv <- function(path, header, cols) {
	rows <- do.call(paste, c(lapply(cols, .csv_field), sep = ","))
	text <- paste0(paste(c(paste(header, collapse = ","), rows), collapse = "\r\n"), "\r\n")
	con <- file(path, open = "wb")
	on.exit(close(con))
	writeBin(charToRaw(enc2utf8(text)), con)
}

# File beside `path` (predictions_<dt>.csv) with the same <dt>: PRIVATE_<name>_<dt>.<ext>.
.private_path <- function(path, name, ext) {
	file.path(dirname(path), sub("^predictions_(.*)\\.csv$", sprintf("PRIVATE_%s_\\1.%s", name, ext), basename(path)))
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
	.write_csv(csv, names(out), cols)
}

# Write predictions for the unlabelled emails to `path`. Returns c(trained on, predicted).
predict_to_csv <- function(emails, path) {
	lab <- vapply(emails$labels, primary_label, "")
	labelled <- emails[nzchar(lab), , drop = FALSE]
	todo <- emails[!nzchar(lab), , drop = FALSE]
	if (!nrow(labelled)) stop(emailclf_error("no labelled emails to train on", "emailclf_value_error"))
	m <- classifier_fit(labelled)
	.save_rds(m, .private_path(path, "model", "rds"))
	p <- classifier_predict(m, todo)
	.save_rds(p, .private_path(path, "p", "rds"))
	guard_note_write(path)
	.write_csv(
		path, c("account", "msg_id", "predicted_label", "confidence", "source", "new_sub_label"),
		list(todo$account, todo$msg_id, p$label, sprintf("%.3f", p$confidence), p$source, ifelse(p$new_sub, "True", "False"))
	)
	.save_with_predictions(todo, p, path, "todo")
	p_l <- classifier_predict(m, labelled)
	.save_with_predictions(labelled, p_l, path, "labelled")
	same <- sum(p_l$label == lab[nzchar(lab)])
	log_info(sprintf("Model recreates %d of %d training labels (%.1f%%)", same, nrow(labelled), 100 * same / nrow(labelled)))
	c(nrow(labelled), nrow(todo))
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

.run <- function(mboxes, out, path) {
	dir.create(out, recursive = TRUE, showWarnings = FALSE)
	lock <- .lock_path(out)
	if (!lock_acquire(lock)) {
		cat("Another emailclf run is in progress.\n", file = stderr())
		return(3L)
	}
	on.exit(lock_release(lock))
	tryCatch(
		{
			n <- predict_to_csv(load_emails(mboxes), path)
			cat(sprintf("Trained on %d, predicted %d unlabelled emails -> %s\n", n[1L], n[2L], .show_path(path)))
			0L
		},
		emailclf_value_error = function(e) {
			cat("Cannot train: ", conditionMessage(e), "\n", sep = "", file = stderr())
			2L
		}
	)
}

USAGE <- "usage: emailclf [-h] [--out-dir OUT_DIR] input"

.parse_args <- function(argv) {
	out <- list(input = NA_character_, out_dir = "output")
	i <- 1L
	while (i <= length(argv)) {
		a <- argv[i]
		if (a %in% c("-h", "--help")) {
			cat(USAGE, "\n\nTrain the email classifier on labelled mail and predict labels for the rest.\n", sep = "")
			return(list(exit = 0L))
		} else if (a == "--out-dir") {
			if (i == length(argv)) {
				return(list(error = "argument --out-dir: expected one argument"))
			}
			out$out_dir <- argv[i + 1L]
			i <- i + 1L
		} else if (startsWith(a, "--out-dir=")) {
			out$out_dir <- sub("^--out-dir=", "", a)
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
	cat(USAGE, "\nemailclf: error: ", msg, "\n", sep = "", file = stderr())
	2L
}

main <- function(argv = commandArgs(TRUE)) {
	args <- .parse_args(argv)
	if (!is.null(args$exit)) {
		return(args$exit)
	}
	if (!is.null(args$error)) {
		return(.usage_error(args$error))
	}
	out <- args$out_dir
	stamp <- format(Sys.time(), "%Y%m%d_%H%M%S")
	guard_enter()
	g <- tryCatch(
		{
			mboxes <- input_files(args$input)
			guard_add_inputs(mboxes)
			code <- .run(mboxes, out, file.path(out, sprintf("predictions_%s.csv", stamp)))
			guard_exit()
		},
		emailclf_input_error = function(e) {
			guard_exit()
			structure(list(), usage = conditionMessage(e))
		},
		error = function(e) {
			guard_exit()
			stop(e)
		}
	)
	if (!is.null(attr(g, "usage"))) {
		return(.usage_error(attr(g, "usage")))
	}
	manifest <- file.path(out, sprintf("io_manifest_%s.json", stamp))
	guard_write_manifest(g, manifest)
	if (!guard_mail_unchanged(g) || length(g$network_attempts)) {
		cat("WARNING: safety check failed, see ", .show_path(manifest), "\n", sep = "", file = stderr())
		return(4L)
	}
	code
}

for (f in c("records.R", "sources.R", "model.R", "guard.R")) source(file.path(.script_dir(), f))

if (sys.nframe() == 0L) quit(status = main())
