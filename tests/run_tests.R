# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: Runs the testthat tests in tests/testthat, measures which lines of R/*.R they run (covr)
#       and writes five files to --out-dir (default ../out4/<dt>_run-tests, outside the repo):
#         session_info_<dt>.json written first, as in a pipeline run (R/main.R): code, R, libraries,
#                                packages, command line; input_args are the runner's own; infiles
#                                are the committed edge-case mailboxes (samples/*.mbox)
#         c_logs_tests_<dt>.txt  the test log, in the pipeline's log format ("YYYY-MM-DD HH:MM:SS
#                                LEVEL message", tags STEP, INFO, WARNING, ERROR): every test as it
#                                ends (LogReporter), failure messages, counts, coverage per file with the
#                                lines not run, result
#         tests_<dt>.xml         JUnit XML, the format CI tools read
#         coverage_<dt>.csv      hits per line of R/*.R
#         check_for_data_safety_<dt>.json  the files written, and every made-up mailbox the tests wrote with
#                                whether it was deleted afterwards (it should be: temporary folders)
#       Usage: Rscript tests/run_tests.R [--out-dir DIR] [--no-coverage] [--filter NAME] [--delete-simulated] [--fail-on-purpose]
#       The made-up mail the tests write always goes to <out-dir>/simulated. --delete-simulated deletes that
#       whole folder after the tests; by default (FALSE) it is left as it is. Every file is logged in full.
#       --filter runs only the test files whose name matches NAME (test-NAME.R), e.g. --filter edge-cases;
#       the default folder is then ../out4/<dt>_run-tests_NAME. Coverage counts only the tests run.
#       --fail-on-purpose runs only tests/fail_on_purpose.R, whose tests must fail (see that file), with
#       no coverage; the default folder is then ../out4/<dt>_run-tests_fail_on_purpose. Exit code 1.
# NOTE: One log line per test: "PASS test-x.R: (n expectations, t s) name". A name "LABEL: description"
#       (split at its first ": ") logs as "PASS test-x.R: LABEL: (n expectations, t s) description", so the
#       counts line up; use ": " in a test name only after such a label.
# NOTE: Exit code 0 when every test passes, 1 when a test fails or errors, 2 for bad arguments or
#       missing packages (testthat, covr).
# NOTE: The steps are at the end of local(), after the functions they call; each step is one call.
# GOTCHA: The runner's own code stays inside local(): covr instruments every function in the global
#         environment, where R/main.R loads the classifier, so a global helper would be counted too.
# GOTCHA: The classifier is loaded with keep.source = TRUE before the tests: covr needs the source
#         references, and helper-shared.R does not load it again (that would undo the instrumenting).
# WARNING: Tests use synthetic mail only (tests/generate_ordinary_cases.R), never the mail in data\.
# ===========================================

local({
	usage <- "usage: Rscript tests/run_tests.R [--out-dir DIR] [--no-coverage] [--filter NAME] [--delete-simulated] [--fail-on-purpose]"

	# The runner's options; quits with status 2 on an unknown or incomplete option.
	parse_args <- function(argv) {
		a <- list(out_dir = NULL, coverage = TRUE, filter = NULL, delete_simulated = FALSE, fail_on_purpose = FALSE)
		i <- 1L
		while (i <= length(argv)) {
			if (argv[i] == "--out-dir" && i < length(argv)) {
				a$out_dir <- argv[i + 1L]
				i <- i + 1L
			} else if (argv[i] == "--filter" && i < length(argv) && nzchar(argv[i + 1L])) {
				a$filter <- argv[i + 1L]
				i <- i + 1L
			} else if (argv[i] == "--no-coverage") {
				a$coverage <- FALSE
			} else if (argv[i] == "--delete-simulated") {
				a$delete_simulated <- TRUE
			} else if (argv[i] == "--fail-on-purpose") {
				a$fail_on_purpose <- TRUE
				a$coverage <- FALSE
			} else {
				message(usage)
				quit(status = 2L)
			}
			i <- i + 1L
		}
		a
	}

	check_packages <- function(coverage) {
		need <- c("testthat", if (coverage) "covr")
		missing <- need[!vapply(need, requireNamespace, TRUE, quietly = TRUE)]
		if (length(missing)) {
			message("Missing packages: ", paste(missing, collapse = ", "), ". Install them with install.packages().")
			quit(status = 2L)
		}
	}

	# The test log is written by the pipeline's own logger (.step, log_info -> .emit): the same
	# "YYYY-MM-DD HH:MM:SS LEVEL message" lines and tags as c_logs_run_<dt>.txt. Lines before the
	# log opens are held, as in main().
	start_session <- function() {
		.log$pending <- character()
		.step("Session starts")
		log_info(paste("Run started:", .command_line(argv)))
		log_info(with(.git_state(root), sprintf(
			"Code: %s, git %s%s", root, git_commit, if (isTRUE(git_uncommitted_changes)) " + uncommitted changes" else ""
		)))
		log_info(sprintf(
			"R %s, testthat %s%s", getRversion(), utils::packageVersion("testthat"),
			if (args$coverage) paste(", covr", utils::packageVersion("covr")) else ""
		))
		if (!is.null(args$filter)) log_info(sprintf("Only the test files matching \"%s\" are run", args$filter))
		if (args$fail_on_purpose) {
			log_info("Only tests/fail_on_purpose.R is run: its tests must FAIL, to show what a failure looks like", "WARNING")
		}
		# Written before the tests run, so it is not counted as covered. Reuses the pipeline's record;
		# its input_args (made for main.R's arguments) are replaced with the runner's own.
		samples <- list.files(file.path(root, "samples"), "\\.mbox$", full.names = TRUE)
		info <- .session_info(stamp, argv, list(input = ""), started, stats::setNames(vapply(samples, sha256_file, ""), samples))
		info$input_args <- list(
			out_dir = normalizePath(out_dir, winslash = "/"), coverage = args$coverage, filter = args$filter,
			delete_simulated = args$delete_simulated, fail_on_purpose = args$fail_on_purpose, started = format(started, "%Y-%m-%d %H:%M:%S %Z"),
			working_dir = normalizePath(getwd(), winslash = "/")
		)
		.write_record(info, report("session_info", "json"), "Session info")
		.log_open(report("c_logs_tests", "txt"))
	}

	# quit() does not run on.exit handlers, so every exit goes through here.
	finish <- function(code, status = sprintf("exit code %d", code)) {
		log_info(sprintf("Run finished: %s after %.0f s", status, as.numeric(difftime(Sys.time(), started, units = "secs"))))
		.step("Session is completed")
		.log$path <- NULL
		quit(status = code)
	}

	# Runs every test file (or those matching --filter); returns the testthat results and the coverage.
	run_tests <- function() {
		.step("Run the tests")
		# Read by local_sim_dir() in helper-shared.R: where the tests write their made-up mail.
		options(emailclf.simulated_dir = sim_dir)
		log_info(paste("Simulated mail is written to", sim_dir, if (args$delete_simulated) {
			"(the folder is deleted after the tests: --delete-simulated)"
		} else {
			"(kept; run with --delete-simulated to delete it)"
		}), "WARNING")
		# covr runs test files, not code: this one runs the whole testthat folder and hands back its results.
		results_env <- new.env()
		results_env$log_reporter <- LogReporter$new()
		assign(".c_test_run", results_env, envir = globalenv())
		driver <- tempfile("c_tmp_driver_", fileext = ".R")
		reporter <- sprintf(
			paste0(
				"testthat::MultiReporter$new(list(testthat::ProgressReporter$new(show_praise = FALSE), ",
				"testthat::JunitReporter$new(file = %s), .c_test_run$log_reporter))"
			),
			deparse(report("tests", "xml"))
		)
		common <- "env = globalenv(), stop_on_failure = FALSE, stop_on_warning = FALSE, load_package = \"none\""
		writeLines(if (args$fail_on_purpose) {
			sprintf(".c_test_run$results <- testthat::test_file(%s, reporter = %s, %s)",
				deparse(file.path(root, "tests", "fail_on_purpose.R")), reporter, common)
		} else {
			sprintf(".c_test_run$results <- testthat::test_dir(%s, filter = %s, reporter = %s, %s)",
				deparse(file.path(root, "tests", "testthat")), deparse(args$filter), reporter, common)
		}, driver)
		cov <- tryCatch(
			if (args$coverage) covr::environment_coverage(globalenv(), test_files = driver) else sys.source(driver, envir = new.env()),
			error = function(e) e
		)
		.log$pending <- NULL
		unlink(driver)
		rm(".c_test_run", envir = globalenv())
		if (inherits(cov, "error")) {
			log_info(paste("Test run stopped:", conditionMessage(cov)), "ERROR")
			finish(1L, "stopped by an error")
		}
		list(results = results_env$results, cov = cov)
	}

	# Logs one test with its failure messages; called by LogReporter as each test ends.
	log_test <- function(file, test, results, secs) {
		is <- function(cls) vapply(results, inherits, TRUE, cls)
		bad <- any(is("expectation_failure") | is("expectation_error"))
		skipped <- any(is("expectation_skip"))
		n_warn <- sum(is("expectation_warning"))
		level <- if (bad) "ERROR" else if (skipped || n_warn > 0L) "WARNING" else "INFO"
		what <- if (bad) "FAIL" else if (skipped) "SKIP" else "PASS"
		note <- if (n_warn > 0L) sprintf(", warnings: %d", n_warn) else ""
		# "LABEL: description" test names (e.g. "edge case 15: ...") keep the label before the counts.
		name <- regmatches(test, regexpr(": ", test, fixed = TRUE), invert = TRUE)[[1L]]
		label <- if (length(name) == 2L) paste0(name[1L], ": ") else ""
		counts <- sprintf("(%d expectations, %.2f s%s)", length(results), secs, note)
		log_info(trimws(sprintf("%s %s: %s%s %s", what, file, label, counts, name[length(name)]), "right"), level)
		for (e in results) {
			if (!inherits(e, "expectation_success")) log_info(gsub("(^|\n)", "\\1  ", conditionMessage(e)), level) # every line indented
		}
	}

	# A testthat reporter that logs each test the moment it ends, so the log follows the run as it
	# happens (and shows how far a run got if it crashes), instead of listing every test at the end.
	LogReporter <- R6::R6Class("LogReporter", inherit = testthat::Reporter, public = list(
		cur_file = NULL, t0 = NULL, got = NULL,
		start_file = function(filename) self$cur_file <- basename(filename),
		start_test = function(context, test) {
			self$t0 <- Sys.time()
			self$got <- list()
		},
		add_result = function(context, test, result) self$got[[length(self$got) + 1L]] <- result,
		end_test = function(context, test) {
			# Results outside any test (an error at the top of a file) have no test name: testthat reports those itself.
			if (!is.null(test)) log_test(self$cur_file, test, self$got, as.numeric(difftime(Sys.time(), self$t0, units = "secs")))
		}
	))

	# Logs the counts after the run; returns TRUE per failed test.
	report_results <- function(res) {
		.step("Report the test results")
		df <- as.data.frame(res)
		bad <- df$failed > 0L | df$error
		log_info(sprintf(
			"Tests: %d (passed %d, failed %d, skipped %d), expectations: %d",
			nrow(df), sum(!bad & !df$skipped), sum(bad), sum(df$skipped), sum(df$nb)
		), if (any(bad)) "ERROR" else "INFO")
		bad
	}

	# Every made-up mailbox the tests wrote (recorded by log_simulated) is checked: with --delete-simulated
	# the whole simulated/ folder is deleted first and all must be gone, otherwise all must still be there.
	# WARNING either way: it flags made-up mail. Returns TRUE per file that is gone.
	check_simulated <- function(sim) {
		if (args$delete_simulated) unlink(sim_dir, recursive = TRUE)
		gone <- !file.exists(sim)
		files <- function(label, which) if (any(which)) log_info(paste(c(label, sim[which]), collapse = "\n"), "WARNING")
		if (args$delete_simulated) {
			.step("Check that the simulated mail is deleted")
			left <- dir.exists(sim_dir)
			log_info(sprintf("Simulated mail folder %s %s", sim_dir, if (left) "is still on disk" else "is deleted"),
				if (left) "ERROR" else "WARNING")
			log_info(sprintf("Simulated mail files deleted: %d of %d", sum(gone), length(sim)), "WARNING")
			files("the files deleted are:", gone)
			files("the files still on disk are:", !gone)
		} else {
			.step("Check that the simulated mail is kept")
			log_info(sprintf("Simulated mail files kept: %d of %d, in %s", sum(!gone), length(sim), sim_dir), "WARNING")
			files("the files kept are:", !gone)
			files("the files missing are:", gone)
		}
		gone
	}

	# "1, 3-5, 9" from sorted line numbers.
	ranges <- function(x) {
		starts <- x[c(TRUE, diff(x) > 1L)]
		ends <- x[c(diff(x) > 1L, TRUE)]
		paste(ifelse(starts == ends, starts, paste0(starts, "-", ends)), collapse = ", ")
	}

	# Logs the coverage overall and per file, with the lines not run, and writes coverage_<dt>.csv.
	report_coverage <- function(cov) {
		.step("Report the coverage")
		tally <- covr::tally_coverage(cov, by = "line")
		tally$filename <- sub(paste0("^", root, "/"), "", normalizePath(tally$filename, winslash = "/"))
		tally <- tally[order(tally$filename, tally$line), ]
		per_file <- tapply(tally$value > 0, tally$filename, mean)
		pct <- 100 * mean(tally$value > 0)
		# A filtered run covers only what its tests reach: say so, so it is not read as a drop in coverage.
		log_info(if (is.null(args$filter)) {
			sprintf("Coverage: %.1f%% of %d lines", pct, nrow(tally))
		} else {
			sprintf(
				"Coverage of the tests run (%s only): %.1f%% of %d lines; run without --filter for the full figure",
				args$filter, pct, nrow(tally)
			)
		})
		zero <- split(tally$line[tally$value == 0], tally$filename[tally$value == 0])
		for (f in names(per_file)) {
			gaps <- if (f %in% names(zero)) paste0("; not run: lines ", ranges(zero[[f]])) else ""
			log_info(sprintf("Coverage of %s: %.1f%%%s", f, 100 * per_file[[f]], gaps))
		}
		hits <- data.frame(file = tally$filename, line = tally$line, hits = tally$value)
		utils::write.csv(hits, report("coverage", "csv"), row.names = FALSE)
		log_info(sprintf("Coverage per line saved in %s", basename(report("coverage", "csv"))))
	}

	# check_for_data_safety_<dt>.json: the files this run wrote and what became of each made-up mailbox.
	write_safety_check <- function(sim, gone) {
		written <- normalizePath(c(report("session_info", "json"), report("c_logs_tests", "txt"), report("tests", "xml"),
			if (args$coverage) report("coverage", "csv"), report("check_for_data_safety", "json")), winslash = "\\", mustWork = FALSE)
		safety_check <- list(
			files_written = I(written),
			delete_simulated = args$delete_simulated, simulated_dir = sim_dir, simulated_dir_deleted = !dir.exists(sim_dir),
			simulated_files = lapply(seq_along(sim), function(i) list(file = sim[i], deleted = gone[i])),
			simulated_written = length(sim), simulated_deleted = sum(gone), simulated_all_deleted = all(gone)
		)
		writeLines(
			jsonlite::toJSON(safety_check, auto_unbox = TRUE, pretty = 2, null = "null"), report("check_for_data_safety", "json"),
			useBytes = TRUE
		)
		log_info(sprintf("Files written and simulated mail deleted listed in %s", basename(report("check_for_data_safety", "json"))))
	}

	# ---- The steps ----
	argv <- commandArgs(TRUE)
	args <- parse_args(argv)
	check_packages(args$coverage)
	script <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE))
	root <- dirname(dirname(normalizePath(if (length(script)) script[1L] else "tests/run_tests.R", winslash = "/")))
	started <- Sys.time()
	stamp <- format(started, "%Y%m%d_%H%M%S")
	out_dir <- args$out_dir
	if (is.null(out_dir)) {
		# The filter is part of the folder name, so characters a folder name cannot hold become "_".
		tag <- if (args$fail_on_purpose) {
			"_fail_on_purpose"
		} else if (is.null(args$filter)) {
			""
		} else {
			paste0("_", gsub("[^A-Za-z0-9._-]", "_", args$filter))
		}
		out_dir <- file.path(dirname(root), "out4", paste0(stamp, "_run-tests", tag))
	}
	dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)
	report <- function(name, ext) file.path(out_dir, sprintf("%s_%s.%s", name, stamp, ext))
	sim_dir <- normalizePath(file.path(out_dir, "simulated"), winslash = "\\", mustWork = FALSE)
	options(keep.source = TRUE, emailclf.root = root)
	source(file.path(root, "R", "main.R"))
	if (args$coverage) suppressMessages(loadNamespace("covr"))

	start_session()
	run <- run_tests()
	bad <- report_results(run$results)
	sim <- .simulated$files
	gone <- check_simulated(sim)
	if (args$coverage) report_coverage(run$cov)
	log_info(sprintf("Test results saved in %s", basename(report("tests", "xml"))))
	write_safety_check(sim, gone)
	log_info(sprintf("Result: %s; reports in %s", if (any(bad)) "FAIL" else "PASS", normalizePath(out_dir)), if (any(bad)) "ERROR" else "INFO")
	finish(if (any(bad)) 1L else 0L)
})
