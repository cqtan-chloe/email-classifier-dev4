# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: Runs the testthat tests in tests/testthat, measures which lines of R/*.R they run (covr)
#       and writes four files to --out-dir (default ../out4/tests, outside the repo):
#         session_info_<dt>.json written first, as in a pipeline run (R/main.R): code, R, libraries,
#                                packages, command line; input_args are the runner's own; infiles
#                                are the committed edge-case mailboxes (samples/*.mbox)
#         c_logs_tests_<dt>.txt  summary first (counts, coverage per file, PASS/FAIL), then details
#                                (every test, failure messages, uncovered line ranges)
#         tests_<dt>.xml         JUnit XML, the format CI tools read
#         coverage_<dt>.csv      hits per line of R/*.R
#       Usage: Rscript tests/run_tests.R [--out-dir DIR] [--no-coverage]
# NOTE: Exit code 0 when every test passes, 1 when a test fails or errors, 2 for bad arguments or
#       missing packages (testthat, covr).
# GOTCHA: The runner's own code stays inside local(): covr instruments every function in the global
#         environment, where R/main.R loads the classifier, so a global helper would be counted too.
# GOTCHA: The classifier is loaded with keep.source = TRUE before the tests: covr needs the source
#         references, and helper-emailclf.R does not load it again (that would undo the instrumenting).
# WARNING: Tests use synthetic mail only (tests/generate_ordinary_cases.R), never the mail in data\.
# ===========================================

local({
	usage <- "usage: Rscript tests/run_tests.R [--out-dir DIR] [--no-coverage]"
	script <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE))
	root <- dirname(dirname(normalizePath(if (length(script)) script[1L] else "tests/run_tests.R", winslash = "/")))
	out_dir <- file.path(dirname(root), "out4", "tests")
	coverage <- TRUE
	argv <- commandArgs(TRUE)
	i <- 1L
	while (i <= length(argv)) {
		if (argv[i] == "--out-dir" && i < length(argv)) {
			out_dir <- argv[i + 1L]
			i <- i + 1L
		} else if (argv[i] == "--no-coverage") {
			coverage <- FALSE
		} else {
			message(usage)
			quit(status = 2L)
		}
		i <- i + 1L
	}
	need <- c("testthat", if (coverage) "covr")
	missing <- need[!vapply(need, requireNamespace, TRUE, quietly = TRUE)]
	if (length(missing)) {
		message("Missing packages: ", paste(missing, collapse = ", "), ". Install them with install.packages().")
		quit(status = 2L)
	}

	started <- Sys.time()
	stamp <- format(started, "%Y%m%d_%H%M%S")
	dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)
	report <- function(name, ext) file.path(out_dir, sprintf("%s_%s.%s", name, stamp, ext))
	options(keep.source = TRUE)
	source(file.path(root, "R", "main.R"))
	if (coverage) suppressMessages(loadNamespace("covr"))

	# Written before the tests run, so it is not counted as covered. Reuses the pipeline's record;
	# its input_args (made for main.R's arguments) are replaced with the runner's own.
	samples <- list.files(file.path(root, "samples"), "\\.mbox$", full.names = TRUE)
	info <- .session_info(stamp, argv, list(input = ""), started, stats::setNames(vapply(samples, sha256_file, ""), samples))
	info$input_args <- list(
		out_dir = normalizePath(out_dir, winslash = "/"), coverage = coverage,
		started = format(started, "%Y-%m-%d %H:%M:%S %Z"), working_dir = normalizePath(getwd(), winslash = "/")
	)
	.write_record(info, report("session_info", "json"), "Session info")

	# covr runs test files, not code: this one runs the whole testthat folder and hands back its results.
	results_env <- new.env()
	assign(".c_test_run", results_env, envir = globalenv())
	driver <- tempfile("c_tmp_driver_", fileext = ".R")
	writeLines(sprintf(
		paste0(
			".c_test_run$results <- testthat::test_dir(%s, reporter = testthat::MultiReporter$new(list(",
			"testthat::ProgressReporter$new(show_praise = FALSE), testthat::JunitReporter$new(file = %s))), ",
			"env = globalenv(), stop_on_failure = FALSE, stop_on_warning = FALSE, load_package = \"none\")"
		),
		deparse(file.path(root, "tests", "testthat")), deparse(report("tests", "xml"))
	), driver)
	cov <- if (coverage) covr::environment_coverage(globalenv(), test_files = driver) else sys.source(driver, envir = new.env())
	took <- as.numeric(difftime(Sys.time(), started, units = "secs"))
	# Cleaned up here, not with on.exit(): quit() below does not run on.exit handlers.
	unlink(driver)
	rm(".c_test_run", envir = globalenv())

	res <- results_env$results
	df <- as.data.frame(res)
	bad <- df$failed > 0L | df$error
	problems <- unlist(lapply(res, function(t) {
		msgs <- vapply(t$results, function(e) if (inherits(e, "expectation_success")) "" else conditionMessage(e), "")
		msgs <- msgs[nzchar(msgs)]
		if (length(msgs)) paste0("    ", basename(t$file), ": ", t$test, "\n      ", gsub("\n", "\n      ", msgs))
	}))

	summary <- c(
		sprintf("Test run %s (%.0f s)", stamp, took),
		with(.git_state(root), sprintf(
			"Code: %s, git %s%s", root, git_commit, if (isTRUE(git_uncommitted_changes)) " + uncommitted changes" else ""
		)),
		sprintf("R %s, testthat %s%s", getRversion(), utils::packageVersion("testthat"),
			if (coverage) paste(", covr", utils::packageVersion("covr")) else ""),
		"",
		"SUMMARY",
		sprintf("  Tests: %d (passed %d, failed %d, skipped %d), expectations: %d",
			nrow(df), sum(!bad & !df$skipped), sum(bad), sum(df$skipped), sum(df$nb))
	)
	details <- c("", "DETAILS", "  Tests")
	details <- c(details, sprintf("    %-4s %s: %s (%d expectations, %.2f s)",
		ifelse(bad, "FAIL", ifelse(df$skipped, "SKIP", "PASS")), df$file, df$test, df$nb, df$real))
	if (length(problems)) details <- c(details, "  Failures", problems)

	if (coverage) {
		tally <- covr::tally_coverage(cov, by = "line")
		tally$filename <- sub(paste0("^", root, "/"), "", normalizePath(tally$filename, winslash = "/"))
		tally <- tally[order(tally$filename, tally$line), ]
		per_file <- tapply(tally$value > 0, tally$filename, mean)
		summary <- c(summary,
			sprintf("  Coverage: %.1f%% of %d lines", 100 * mean(tally$value > 0), nrow(tally)),
			sprintf("    %-12s %5.1f%%", names(per_file), 100 * per_file)
		)
		ranges <- function(x) {
			starts <- x[c(TRUE, diff(x) > 1L)]
			ends <- x[c(diff(x) > 1L, TRUE)]
			paste(ifelse(starts == ends, starts, paste0(starts, "-", ends)), collapse = ", ")
		}
		zero <- split(tally$line[tally$value == 0], tally$filename[tally$value == 0])
		details <- c(details, "  Uncovered lines", sprintf("    %s: %s", names(zero), vapply(zero, ranges, "")))
		hits <- data.frame(file = tally$filename, line = tally$line, hits = tally$value)
		utils::write.csv(hits, report("coverage", "csv"), row.names = FALSE)
	}
	summary <- c(summary, sprintf("  Result: %s", if (any(bad)) "FAIL" else "PASS"))
	writeLines(c(summary, details), report("c_logs_tests", "txt"))
	cat(paste0("\n", paste(summary, collapse = "\n"), "\nReports in ", normalizePath(out_dir), "\n"))
	quit(status = if (any(bad)) 1L else 0L)
})
