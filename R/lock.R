# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: Split from R/main.R; loaded by it. This file: the lock that stops two runs writing to the same output folder at once.
# NOTE: A lock beside the output folder (<out-dir>.lock, a directory holding the owner's PID)
#       stops two runs writing there at once. dir.create() is atomic, so only one run wins;
#       a lock whose PID is no longer running is left over from a crash and is removed.
# ===========================================

LOCK_TIMEOUT <- 1

LOCK_POLL <- 0.05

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
