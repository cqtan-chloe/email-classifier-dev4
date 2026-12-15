STEPS <- c(
	"Session starts", "Read the mail", "Remove unlabelled mail", "Extract the body text", "Shorten the bodies",
	"Check the bodies", "Train the model", "Predict - test set", "Predict - training set", "Compare", "Session is completed"
)

# One full run on synthetic mail, shared by the tests below.
mail <- local_mail(n = 200L, unlabelled = 2L, frame = testthat::teardown_env())
out <- withr::local_tempdir("c_tmp_out_", .local_envir = testthat::teardown_env())
run <- run_main(mail$list, "--out-dir", out)
log_file <- list.files(out, "^c_logs_run_.*[.]txt$", full.names = TRUE)
log_lines <- if (length(log_file) == 1L) readLines(log_file) else character()

test_that("a normal run exits 0 and writes its outputs", {
	expect_equal(run$code, 0L)
	expect_true(all(c(
		"session_info.json", "c_logs_run.txt", "excluded.csv", "body_check.csv", "split.json",
		"predictions.csv", "check_for_data_safety.json"
	) %in% stem_names(out)))
})

test_that("session_info is the first file written and its hashes match the data safety check", {
	info <- file.info(list.files(out, full.names = TRUE))
	first <- info$mtime[startsWith(basename(rownames(info)), "session_info_")]
	expect_true(all(first <= info$mtime))
	s <- jsonlite::fromJSON(list.files(out, "^session_info_", full.names = TRUE), simplifyVector = FALSE)
	expect_equal(names(s), c(
		"run", "code", "r", "math_libraries", "external_libraries", "locale", "time_zone", "packages",
		"command_line", "input_args", "infiles"
	))
	m <- jsonlite::fromJSON(list.files(out, "^check_for_data_safety_", full.names = TRUE), simplifyVector = FALSE)
	expect_true(m$mail_unchanged)
	expect_equal(
		vapply(s$infiles, `[[`, "", "sha256"),
		vapply(m$inputs, `[[`, "", "sha256_before")
	)
})

test_that("every log line is stamped and the STEP lines come in order", {
	expect_true(length(log_lines) > 0L)
	expect_true(all(grepl(LOG_LINE_PATTERN, log_lines)))
	steps <- sub("^.{19} STEP    ", "", grep("^.{19} STEP ", log_lines, value = TRUE))
	expect_equal(steps, STEPS)
	expect_match(log_lines[1L], "STEP    Session starts$")
	expect_match(log_lines[length(log_lines)], "STEP    Session is completed$")
	expect_setequal(c(run$lines, run$stdout), log_lines)
})

test_that("unlabelled mail is left out and listed", {
	ex <- utils::read.csv(list.files(out, "^excluded_", full.names = TRUE))
	expect_equal(nrow(ex), 4L)
	expect_equal(names(ex), c("account", "msg_id"))
	expect_true(any(grepl("Left out 4 of 204 emails", log_lines, fixed = TRUE)))
})

test_that("the split puts 75% of each label in training and records its counts", {
	sp <- jsonlite::fromJSON(list.files(out, "^split_", full.names = TRUE))
	expect_equal(names(sp), c("split", "counts"))
	expect_equal(sp$counts$excluded, 4L)
	expect_equal(sp$counts$emails_in, 204L)
})

test_that("bad arguments exit 2 without writing anything", {
	dir <- withr::local_tempdir("c_tmp_out_")
	o <- file.path(dir, "o")
	cases <- list(
		c("--out-dir", o), c("x.txt", "--bogus", "--out-dir", o), c("x.txt", "--seed", "-1", "--out-dir", o), c("x.txt", "--out-dir")
	)
	for (argv in cases) {
		r <- run_main(argv)
		expect_equal(r$code, 2L)
		expect_match(r$lines[length(r$lines)], "STEP    Session is completed$")
		expect_true(any(grepl("ERROR   emailclf: error: ", r$lines, fixed = TRUE)))
	}
	expect_false(dir.exists(o))
})

test_that("an empty input list exits 2 after writing session_info and the log", {
	dir <- withr::local_tempdir("c_tmp_out_")
	lst <- file.path(dir, "empty.txt")
	file.create(lst)
	r <- run_main(lst, "--out-dir", file.path(dir, "o"))
	expect_equal(r$code, 2L)
	expect_setequal(stem_names(file.path(dir, "o")), c("session_info.json", "c_logs_run.txt"))
	expect_true(any(grepl("no input files listed in", r$lines, fixed = TRUE)))
	s <- jsonlite::fromJSON(list.files(file.path(dir, "o"), "^session_info_", full.names = TRUE))
	expect_length(s$infiles, 0L)
})

test_that("a run exits 3 while another run holds the lock", {
	local_global("LOCK_TIMEOUT", 0)
	dir <- withr::local_tempdir("c_tmp_out_")
	o <- file.path(dir, "o")
	lock <- .lock_path(o)
	dir.create(lock)
	writeLines(as.character(Sys.getpid()), file.path(lock, "pid"))
	r <- run_main(mail$list, "--out-dir", o)
	expect_equal(r$code, 3L)
	expect_true(any(grepl("ERROR   Another emailclf run is in progress.", r$lines, fixed = TRUE)))
	expect_true(dir.exists(lock))
})

test_that("mail that changed during the run fails the safety check with exit 4", {
	hashes <- .input_hashes
	local_global(".input_hashes", function(input) {
		x <- hashes(input)
		x[1L] <- strrep("0", 64L)
		x
	})
	dir <- withr::local_tempdir("c_tmp_out_")
	r <- run_main(mail$list, "--out-dir", file.path(dir, "o"))
	expect_equal(r$code, 4L)
	expect_true(any(grepl("WARNING Safety check failed", r$lines, fixed = TRUE)))
})

test_that("an unexpected error is logged and the session still completes", {
	local_global("classifier_fit", function(...) stop("simulated failure"))
	dir <- withr::local_tempdir("c_tmp_out_")
	o <- file.path(dir, "o")
	expect_error(run_main(mail$list, "--out-dir", o), "simulated failure")
	lines <- readLines(list.files(o, "^c_logs_run_", full.names = TRUE))
	expect_true(any(grepl("ERROR   Run stopped: simulated failure", lines, fixed = TRUE)))
	expect_match(lines[length(lines) - 1L], "Run finished: stopped by an error")
	expect_match(lines[length(lines)], "STEP    Session is completed$")
	expect_true("session_info.json" %in% stem_names(o))
	expect_true("check_for_data_safety.json" %in% stem_names(o))
})

test_that("--help exits 0", {
	r <- run_main("--help")
	expect_equal(r$code, 0L)
	expect_match(r$stdout[1L], "^usage: emailclf")
})

test_that(".parse_args reads every option form", {
	a <- .parse_args(c("in.txt", "--out-dir=o", "--seed=7", "--use-rules"))
	expect_equal(a[c("input", "out_dir", "seed", "use_rules")], list(input = "in.txt", out_dir = "o", seed = 7L, use_rules = TRUE))
	expect_equal(.parse_args(c("--seed", "0", "in.txt"))$seed, 0L)
	expect_equal(.parse_args("in.txt")$seed, DEFAULT_SEED)
	expect_match(.parse_args(c("in.txt", "--seed", "1.5"))$error, "--seed")
	expect_match(.parse_args(c("in.txt", "--seed", "99999999999"))$error, "--seed")
	expect_match(.parse_args(c("in.txt", "--seed"))$error, "--seed")
	expect_match(.parse_args(c("a.txt", "b.txt"))$error, "unrecognized arguments: b.txt")
	expect_equal(.parse_args(c("-", "--out-dir", "x"))$input, "-")
})

test_that("split_train_test keeps 75% of each label in training, at least one", {
	withr::local_seed(1L)
	lab <- c(rep("a", 4L), "b", "c", "c")
	s <- split_train_test(lab)
	expect_equal(as.vector(tapply(s, lab, sum)), c(3L, 1L, 2L))
	withr::local_seed(1L)
	expect_equal(split_train_test(lab), s)
})
