# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: Runs the testthat tests in tests/testthat, measures which lines of R/*.R they run (covr)
#       and writes four files to --out-dir (default ../out4/<dt>_run-tests, outside the repo):
#         session_info_<dt>.json written first, as in a pipeline run (R/main.R): code, R, libraries,
#                                packages, command line; input_args are the runner's own; infiles
#                                are the committed edge-case mailboxes (samples/*.mbox)
#         c_logs_tests_<dt>.txt  the test log, in the pipeline's log format ("YYYY-MM-DD HH:MM:SS
#                                LEVEL message", tags STEP, INFO, WARNING, ERROR): every test, failure
#                                messages, counts, coverage per file with the lines not run, result
#         tests_<dt>.xml         JUnit XML, the format CI tools read
#         coverage_<dt>.csv      hits per line of R/*.R
#       Usage: Rscript tests/run_tests.R [--out-dir DIR] [--no-coverage] [--filter NAME]
#       --filter runs only the test files whose name matches NAME (test-NAME.R), e.g. --filter edge-cases;
#       the default folder is then ../out4/<dt>_run-tests_NAME. Coverage counts only the tests run.
# NOTE: Exit code 0 when every test passes, 1 when a test fails or errors, 2 for bad arguments or
#       missing packages (testthat, covr).
# GOTCHA: The runner's own code stays inside local(): covr instruments every function in the global
#         environment, where R/main.R loads the classifier, so a global helper would be counted too.
# GOTCHA: The classifier is loaded with keep.source = TRUE before the tests: covr needs the source
#         references, and helper-emailclf.R does not load it again (that would undo the instrumenting).
# WARNING: Tests use synthetic mail only (tests/generate_ordinary_cases.R), never the mail in data\.
# ===========================================

local({
	usage <- "usage: Rscript tests/run_tests.R [--out-dir DIR] [--no-coverage] [--filter NAME]"
	script <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE))
	root <- dirname(dirname(normalizePath(if (length(script)) script[1L] else "tests/run_tests.R", winslash = "/")))
	out_dir <- NULL
	coverage <- TRUE
	filter <- NULL
	argv <- commandArgs(TRUE)
	i <- 1L
	while (i <= length(argv)) {
		if (argv[i] == "--out-dir" && i < length(argv)) {
			out_dir <- argv[i + 1L]
			i <- i + 1L
		} else if (argv[i] == "--filter" && i < length(argv) && nzchar(argv[i + 1L])) {
			filter <- argv[i + 1L]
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
	if (is.null(out_dir)) {
		# The filter is part of the folder name, so characters a folder name cannot hold become "_".
		tag <- if (is.null(filter)) "" else paste0("_", gsub("[^A-Za-z0-9._-]", "_", filter))
		out_dir <- file.path(dirname(root), "out4", paste0(stamp, "_run-tests", tag))
	}
	dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)
	report <- function(name, ext) file.path(out_dir, sprintf("%s_%s.%s", name, stamp, ext))
	options(keep.source = TRUE)
	source(file.path(root, "R", "main.R"))
	if (coverage) suppressMessages(loadNamespace("covr"))

	# The test log is written by the pipeline's own logger (.step, log_info -> .emit): the same
	# "YYYY-MM-DD HH:MM:SS LEVEL message" lines and tags as c_logs_run_<dt>.txt. Lines before the
	# log opens are held, as in main().
	.log$pending <- character()
	.step("Session starts")
	log_info(paste("Run started:", .command_line(argv)))
	log_info(with(.git_state(root), sprintf(
		"Code: %s, git %s%s", root, git_commit, if (isTRUE(git_uncommitted_changes)) " + uncommitted changes" else ""
	)))
	log_info(sprintf(
		"R %s, testthat %s%s", getRversion(), utils::packageVersion("testthat"),
		if (coverage) paste(", covr", utils::packageVersion("covr")) else ""
	))
	if (!is.null(filter)) log_info(sprintf("Only the test files matching \"%s\" are run", filter))

	# Written before the tests run, so it is not counted as covered. Reuses the pipeline's record;
	# its input_args (made for main.R's arguments) are replaced with the runner's own.
	samples <- list.files(file.path(root, "samples"), "\\.mbox$", full.names = TRUE)
	info <- .session_info(stamp, argv, list(input = ""), started, stats::setNames(vapply(samples, sha256_file, ""), samples))
	info$input_args <- list(
		out_dir = normalizePath(out_dir, winslash = "/"), coverage = coverage, filter = filter,
		started = format(started, "%Y-%m-%d %H:%M:%S %Z"), working_dir = normalizePath(getwd(), winslash = "/")
	)
	.write_record(info, report("session_info", "json"), "Session info")
	.log_open(report("c_logs_tests", "txt"))

	# quit() does not run on.exit handlers, so every exit goes through here.
	finish <- function(code, status = sprintf("exit code %d", code)) {
		log_info(sprintf("Run finished: %s after %.0f s", status, as.numeric(difftime(Sys.time(), started, units = "secs"))))
		.step("Session is completed")
		.log$path <- NULL
		quit(status = code)
	}

	.step("Run the tests")
	# covr runs test files, not code: this one runs the whole testthat folder and hands back its results.
	results_env <- new.env()
	assign(".c_test_run", results_env, envir = globalenv())
	driver <- tempfile("c_tmp_driver_", fileext = ".R")
	writeLines(sprintf(
		paste0(
			".c_test_run$results <- testthat::test_dir(%s, filter = %s, reporter = testthat::MultiReporter$new(list(",
			"testthat::ProgressReporter$new(show_praise = FALSE), testthat::JunitReporter$new(file = %s))), ",
			"env = globalenv(), stop_on_failure = FALSE, stop_on_warning = FALSE, load_package = \"none\")"
		),
		deparse(file.path(root, "tests", "testthat")), deparse(filter), deparse(report("tests", "xml"))
	), driver)
	cov <- tryCatch(
		if (coverage) covr::environment_coverage(globalenv(), test_files = driver) else sys.source(driver, envir = new.env()),
		error = function(e) e
	)
	.log$pending <- NULL
	unlink(driver)
	rm(".c_test_run", envir = globalenv())
	if (inherits(cov, "error")) {
		log_info(paste("Test run stopped:", conditionMessage(cov)), "ERROR")
		finish(1L, "stopped by an error")
	}

	.step("Report the test results")
	res <- results_env$results
	df <- as.data.frame(res)
	bad <- df$failed > 0L | df$error
	for (k in seq_len(nrow(df))) {
		t <- res[[k]]
		level <- if (bad[k]) "ERROR" else if (df$skipped[k] || df$warning[k] > 0L) "WARNING" else "INFO"
		what <- if (bad[k]) "FAIL" else if (df$skipped[k]) "SKIP" else "PASS"
		note <- if (df$warning[k] > 0L) sprintf(", warnings: %d", df$warning[k]) else ""
		log_info(sprintf("%s %s: %s (%d expectations, %.2f s%s)", what, df$file[k], df$test[k], df$nb[k], df$real[k], note), level)
		for (e in t$results) {
			if (!inherits(e, "expectation_success")) log_info(paste0("  ", conditionMessage(e)), level)
		}
	}
	log_info(sprintf(
		"Tests: %d (passed %d, failed %d, skipped %d), expectations: %d",
		nrow(df), sum(!bad & !df$skipped), sum(bad), sum(df$skipped), sum(df$nb)
	), if (any(bad)) "ERROR" else "INFO")

	if (coverage) {
		.step("Report the coverage")
		tally <- covr::tally_coverage(cov, by = "line")
		tally$filename <- sub(paste0("^", root, "/"), "", normalizePath(tally$filename, winslash = "/"))
		tally <- tally[order(tally$filename, tally$line), ]
		per_file <- tapply(tally$value > 0, tally$filename, mean)
		pct <- 100 * mean(tally$value > 0)
		# A filtered run covers only what its tests reach: say so, so it is not read as a drop in coverage.
		log_info(if (is.null(filter)) {
			sprintf("Coverage: %.1f%% of %d lines", pct, nrow(tally))
		} else {
			sprintf("Coverage of the tests run (%s only): %.1f%% of %d lines; run without --filter for the full figure", filter, pct, nrow(tally))
		})
		ranges <- function(x) {
			starts <- x[c(TRUE, diff(x) > 1L)]
			ends <- x[c(diff(x) > 1L, TRUE)]
			paste(ifelse(starts == ends, starts, paste0(starts, "-", ends)), collapse = ", ")
		}
		zero <- split(tally$line[tally$value == 0], tally$filename[tally$value == 0])
		for (f in names(per_file)) {
			gaps <- if (f %in% names(zero)) paste0("; not run: lines ", ranges(zero[[f]])) else ""
			log_info(sprintf("Coverage of %s: %.1f%%%s", f, 100 * per_file[[f]], gaps))
		}
		hits <- data.frame(file = tally$filename, line = tally$line, hits = tally$value)
		utils::write.csv(hits, report("coverage", "csv"), row.names = FALSE)
		log_info(sprintf("Coverage per line saved in %s", basename(report("coverage", "csv"))))
	}
	log_info(sprintf("Test results saved in %s", basename(report("tests", "xml"))))
	log_info(sprintf("Result: %s; reports in %s", if (any(bad)) "FAIL" else "PASS", normalizePath(out_dir)), if (any(bad)) "ERROR" else "INFO")
	finish(if (any(bad)) 1L else 0L)
})
