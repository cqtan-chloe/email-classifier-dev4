# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: testthat loads this before the test files. It loads the classifier into the global
#       environment (as Rscript R/main.R does) and the synthetic-mail generator into the tests.
# GOTCHA: The code is loaded only if it is not loaded yet: tests/run_tests.R loads it first and
#         instruments it for coverage, and loading it again here would replace the instrumented
#         functions with plain ones (coverage 0%).
# WARNING: Tests use synthetic mail only (tests/generate_ordinary_cases.R), never the mail in data\.
# ===========================================

# tests/run_tests.R sets emailclf.root; tests/fail_on_purpose.R needs it, as test_path() there is tests/.
ROOT <- getOption("emailclf.root", normalizePath(file.path(testthat::test_path(), "..", ".."), winslash = "/"))
if (!exists("main", envir = globalenv(), inherits = FALSE)) {
	withr::with_options(list(keep.source = TRUE), source(file.path(ROOT, "R", "main.R")))
}
source(file.path(ROOT, "tests", "generate_ordinary_cases.R"), local = environment())

# Runs main() and returns its exit code and the lines it wrote to stderr and stdout.
run_main <- function(...) {
	code <- NULL
	stdout <- NULL
	lines <- utils::capture.output(stdout <- utils::capture.output(code <- main(c(...))), type = "message")
	list(code = code, lines = lines, stdout = stdout)
}

# Temporarily replaces a global object (a constant or a function) for the calling test.
local_global <- function(name, value, frame = parent.frame()) {
	old <- get(name, envir = globalenv())
	assign(name, value, envir = globalenv())
	withr::defer(assign(name, old, envir = globalenv()), envir = frame)
}

# For a test that triggers errors on purpose: its log lines stay off the open log (the test log),
# where they would read as real failures. The test still captures them from the screen.
local_no_log <- function(frame = parent.frame()) {
	old <- .log$path
	.log$path <- NULL
	withr::defer(.log$path <- old, envir = frame)
}

# Folder for made-up mail. tests/run_tests.R sets the option emailclf.simulated_dir to its output
# folder's simulated/: the mail goes to a new subfolder there, and the runner deletes the whole
# simulated/ folder afterwards if run with --delete-simulated. Without the option (testthat run
# directly) it is a temporary folder, deleted when the test (or frame) ends.
local_sim_dir <- function(prefix, frame = parent.frame()) {
	root <- getOption("emailclf.simulated_dir")
	if (is.null(root)) {
		return(withr::local_tempdir(prefix, .local_envir = frame))
	}
	dir.create(root, recursive = TRUE, showWarnings = FALSE)
	d <- tempfile(sub("^c_tmp_", "", prefix), root)
	dir.create(d)
	normalizePath(d, winslash = "\\")
}

# Writes synthetic mail, one mbox per account (a.mbox, b.mbox), and the .txt list naming them.
# unlabelled: emails per account written without a user label (they must be left out).
local_mail <- function(n = 200L, seed = 1L, unlabelled = 0L, frame = parent.frame()) {
	dir <- local_sim_dir("c_tmp_mail_", frame)
	em <- generate(n, seed)
	accounts <- unique(em$account)
	files <- character()
	for (k in seq_along(accounts)) {
		f <- file.path(dir, paste0(letters[k], ".mbox"))
		write_mbox(f, em[em$account == accounts[k], ])
		if (unlabelled) {
			extra <- new_emails(
				account = rep(accounts[k], unlabelled), sender = "Nobody <nobody@example.com>",
				subject = "No label", body = "This email has no user label."
			)
			write_mbox(f, extra)
		}
		files <- c(files, f)
	}
	list_file <- file.path(dir, "infiles.txt")
	writeLines(files, list_file)
	list(dir = dir, list = list_file, files = files, n = nrow(em))
}

# Files of a run folder without their _<dt> stamp, e.g. "session_info.json".
stem_names <- function(dir) sub("_[0-9]{8}_[0-9]{6}", "", list.files(dir))

LOG_LINE_PATTERN <- "^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} (STEP   |INFO   |WARNING|ERROR  ) "
