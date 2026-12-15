# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: R port of emailclf/guard.py: while a guard is active, network calls are blocked and
#       recorded, data-file reads and file writes are recorded, and input mail files are
#       hashed (SHA-256) before and after. check_for_data_safety_<dt>.json has the same keys as Python's io_manifest.json.
# WARNING: R has no audit hooks. Blocking covers R's own network entry points (traced to fail)
#          and libcurl via proxy variables pointed at a closed local port; files read and
#          written are those the code reports (guard_note_read/guard_note_write), not every
#          open. A package opening its own sockets in C would bypass this. Python's guard sees
#          every Python-level open and socket call.
# GOTCHA: trace() changes base functions for the whole session; guard_exit() must always run
#         (callers use on.exit) or later code keeps failing on network calls.
# ===========================================

GUARD_TRACED <- list(
	base = c("url", "socketConnection", "socketAccept", "serverSocket", "curlGetHeaders"),
	utils = c("download.file", "make.socket")
)
GUARD_PROXY_VARS <- c("http_proxy", "https_proxy", "HTTP_PROXY", "HTTPS_PROXY", "ftp_proxy", "all_proxy", "ALL_PROXY")
# Port 9 (discard) on the loopback address: nothing listens, so connections fail at once.
GUARD_DEAD_PROXY <- "http://127.0.0.1:9"

.guard <- new.env()
.guard$active <- NULL

sha256_file <- function(path) digest::digest(file = path, algo = "sha256")

.guard_block <- function(event, target) {
	g <- .guard$active
	if (!is.null(g)) {
		target <- substr(paste(deparse(target), collapse = ""), 1L, 200L)
		g$network_attempts[[length(g$network_attempts) + 1L]] <- list(event = event, target = target)
		msg <- paste("network access blocked by guard:", event)
		stop(structure(class = c("network_blocked_error", "error", "condition"), list(message = msg, call = NULL)))
	}
}

guard_enter <- function(inputs = character()) {
	if (!is.null(.guard$active)) stop("a guard is already active")
	g <- new.env()
	g$inputs <- character()
	g$hash_before <- character()
	g$hash_after <- character()
	g$files_read <- character()
	g$files_written <- character()
	g$files_deleted <- character()
	g$network_attempts <- list()
	g$proxy_before <- Sys.getenv(GUARD_PROXY_VARS, unset = NA)
	do.call(Sys.setenv, as.list(stats::setNames(rep(GUARD_DEAD_PROXY, length(GUARD_PROXY_VARS)), GUARD_PROXY_VARS)))
	g$traced <- character()
	for (pkg in names(GUARD_TRACED)) {
		for (fn in GUARD_TRACED[[pkg]]) {
			where <- asNamespace(pkg)
			tracer <- bquote(.(.guard_block)(.(paste0(pkg, "::", fn)), if (length(sys.call()) > 1L) sys.call()[[2L]] else ""))
			suppressMessages(trace(fn, tracer = tracer, where = where, print = FALSE))
			g$traced <- c(g$traced, paste(pkg, fn, sep = "::"))
		}
	}
	.guard$active <- g
	guard_add_inputs(inputs)
	g
}

# Hash further input files now; they are hashed again when the guard ends.
# hashes: SHA-256 already taken at the start of the run (same order as paths), so the mail is not
# read twice; a missing one is taken here.
guard_add_inputs <- function(paths, hashes = NULL) {
	g <- .guard$active
	for (i in seq_along(paths)) {
		full <- normalizePath(paths[[i]], winslash = "\\", mustWork = TRUE)
		if (!(full %in% g$inputs)) {
			g$inputs <- c(g$inputs, full)
			h <- if (i <= length(hashes)) unname(hashes[[i]]) else NA_character_
			g$hash_before[full] <- if (is.na(h) || !nzchar(h)) sha256_file(full) else h
		}
	}
	invisible(g)
}

guard_note_read <- function(path) {
	g <- .guard$active
	if (!is.null(g)) g$files_read <- union(g$files_read, normalizePath(path, winslash = "\\", mustWork = FALSE))
}

guard_note_write <- function(path) {
	g <- .guard$active
	if (!is.null(g)) g$files_written <- union(g$files_written, normalizePath(path, winslash = "\\", mustWork = FALSE))
}

guard_note_delete <- function(path) {
	g <- .guard$active
	if (!is.null(g)) g$files_deleted <- union(g$files_deleted, normalizePath(path, winslash = "\\", mustWork = FALSE))
}

guard_exit <- function() {
	g <- .guard$active
	if (is.null(g)) {
		return(invisible(NULL))
	}
	for (t in g$traced) {
		parts <- strsplit(t, "::", fixed = TRUE)[[1]]
		suppressMessages(untrace(parts[2L], where = asNamespace(parts[1L])))
	}
	for (v in GUARD_PROXY_VARS) {
		if (is.na(g$proxy_before[[v]])) Sys.unsetenv(v) else do.call(Sys.setenv, stats::setNames(list(g$proxy_before[[v]]), v))
	}
	.guard$active <- NULL
	g$hash_after <- vapply(g$inputs, function(p) if (file.exists(p)) sha256_file(p) else NA_character_, "")
	invisible(g)
}

# unname(): with no inputs one side is a named and the other an unnamed empty vector.
guard_mail_unchanged <- function(g) {
	identical(unname(g$hash_before[g$inputs]), unname(g$hash_after[g$inputs])) && !anyNA(g$hash_after)
}

guard_safety_check <- function(g) {
	srt <- function(x) sort(unique(x), method = "radix")
	inputs <- srt(g$inputs)
	list(
		inputs = lapply(inputs, function(f) list(file = f, sha256_before = unname(g$hash_before[f]), sha256_after = unname(g$hash_after[f]))),
		mail_unchanged = guard_mail_unchanged(g),
		files_read = I(srt(g$files_read)),
		files_written = I(srt(g$files_written)),
		files_opened_read_write = I(character()),
		files_deleted = I(srt(g$files_deleted)),
		files_renamed = list(),
		network_attempts = g$network_attempts
	)
}

guard_write_safety_check <- function(g, path) {
	dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
	writeLines(jsonlite::toJSON(guard_safety_check(g), auto_unbox = TRUE, pretty = 2, null = "null"), path, useBytes = TRUE)
}
