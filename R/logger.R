# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: Split from R/main.R; loaded by it. This file: logging: every message on screen and in the run log, in one format;
#       and new_error(), the errors with a kind that the other files raise.
# NOTE: Every line on screen and in the run log starts "YYYY-MM-DD HH:MM:SS LEVEL  " (.emit), LEVEL
#       one of STEP, INFO, WARNING, ERROR. Lines held before the log opens keep their own time.
# NOTE: "STEP <name>" lines mark the start of each major step, from "Session starts" (first line
#       of main) to "Session is completed" (last line, also after an error). Lines from before the
#       log file is open are held in .log$pending and written when it opens.
# ===========================================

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
# The paths are also kept in .simulated$files: tests/run_tests.R checks afterwards that each was deleted.
.simulated <- new.env()
.simulated$files <- character()
# Paths are logged in full (a relative OUT_DIR such as "samples" is resolved), so they can be found later.
# added: the number of records appended to a file that already existed; it is then logged as an
# addition ("adding N records to: <path>"), not as a new file, so one file is not listed as made twice.
log_simulated <- function(paths, added = NULL) {
	full <- normalizePath(paths, winslash = "\\", mustWork = FALSE)
	.simulated$files <- union(.simulated$files, full)
	msg <- if (is.null(added)) {
		c("fake data is being simulated", "the files generated is:", full)
	} else {
		sprintf("adding %d records to: %s", added, full)
	}
	log_info(paste(msg, collapse = "\n"), "WARNING")
}

.show_path <- function(p) if (.Platform$OS.type == "windows") gsub("/", "\\", p, fixed = TRUE) else p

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

# Builds an error with a kind attached (class, e.g. "emailclf_input_error"), so the code that catches it
# can tell one kind of failure from another and react differently. It is the R version of Python's
# exception classes, such as ValueError. Without kinds, every error would look the same: an unreadable
# email would stop the whole run instead of being skipped. Raise it with stop(new_error(msg, class)).
new_error <- function(msg, class) structure(class = c(class, "error", "condition"), list(message = msg, call = NULL))
