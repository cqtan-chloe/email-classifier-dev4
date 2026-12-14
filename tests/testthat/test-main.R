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
		"predictions.csv", "io_manifest.json"
	) %in% stem_names(out)))
})

test_that("session_info is the first file written and its hashes match the manifest", {
	info <- file.info(list.files(out, full.names = TRUE))
	first <- info$mtime[startsWith(basename(rownames(info)), "session_info_")]
	expect_true(all(first <= info$mtime))
	s <- jsonlite::fromJSON(list.files(out, "^session_info_", full.names = TRUE), simplifyVector = FALSE)
	expect_equal(names(s), c(
		"run", "code", "r", "math_libraries", "external_libraries", "locale", "time_zone", "packages",
		"command_line", "input_args", "infiles"
	))
	m <- jsonlite::fromJSON(list.files(out, "^io_manifest_", full.names = TRUE), simplifyVector = FALSE)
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

test_that("a stale lock of a dead process is taken over", {
	dir <- withr::local_tempdir("c_tmp_out_")
	lock <- .lock_path(file.path(dir, "o"))
	dir.create(lock)
	writeLines("999999999", file.path(lock, "pid"))
	expect_true(lock_acquire(lock, timeout = 0))
	lock_release(lock)
	expect_false(dir.exists(lock))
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
	expect_true("io_manifest.json" %in% stem_names(o))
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

test_that(".emit stamps every line of a message with the time and a padded level", {
	lines <- utils::capture.output(log_info("first\nsecond\n\n", "WARNING"), type = "message")
	expect_length(lines, 2L)
	expect_true(all(grepl(LOG_LINE_PATTERN, lines)))
	expect_equal(substring(lines, 21L), c("WARNING first", "WARNING second"))
	expect_equal(substring(utils::capture.output(log_info(""), type = "message"), 21L), "INFO    ")
	expect_equal(substring(utils::capture.output(log_info("100% %s"), type = "message"), 21L), "INFO    100% %s")
})

test_that("both mail generators log a WARNING naming every file they write", {
	dir <- withr::local_tempdir("c_tmp_sim_")
	f <- file.path(dir, "one.mbox")
	lines <- utils::capture.output(write_mbox(f, generate(2L, 1L)), type = "message")
	expect_equal(substring(lines, 21L), c(
		"WARNING fake data is being simulated", "WARNING the files generated is:", paste("WARNING", .show_path(f))
	))
	gen <- new.env()
	sys.source(file.path(ROOT, "tests", "generate_edge_cases.R"), envir = gen)
	written <- NULL
	lines <- utils::capture.output(written <- gen$build(dir), type = "message")
	expect_equal(substring(lines, 21L), c(
		"WARNING fake data is being simulated", "WARNING the files generated is:", paste("WARNING", .show_path(written))
	))
})

test_that("main() run inside an open log restores that log when it ends", {
	outer <- withr::local_tempfile(pattern = "c_tmp_outer_", fileext = ".txt")
	file.create(outer)
	old <- .log$path
	.log$path <- outer
	withr::defer(.log$path <- old)
	utils::capture.output(utils::capture.output(main("--help")), type = "message") # help text and return value kept off screen
	expect_equal(.log$path, outer)
	expect_equal(length(readLines(outer)), 0L)
})

test_that("split_train_test keeps 75% of each label in training, at least one", {
	withr::local_seed(1L)
	lab <- c(rep("a", 4L), "b", "c", "c")
	s <- split_train_test(lab)
	expect_equal(as.vector(tapply(s, lab, sum)), c(3L, 1L, 2L))
	withr::local_seed(1L)
	expect_equal(split_train_test(lab), s)
})

test_that(".shorten_bodies cuts by sender domain", {
	e <- new_emails(
		account = rep("a", 4L),
		sender = c("Grab <no-reply@grab.com>", "DBS <x@dbs.com.sg>", "Other <o@other.org>", "Sub <s@mail.grab.com>"),
		body = c("Your ride is done. Thanks for riding.", "dbs body kept in full", strrep("x", 150L), "No full stop here")
	)
	expect_equal(.shorten_bodies(e), c("Your ride is done.", "dbs body kept in full", strrep("x", OTHER_BODY_CHARS), "No full stop here"))
})

test_that(".check_bodies lists empty, HTML and short bodies of automated mail only", {
	dir <- withr::local_tempdir("c_tmp_chk_")
	e <- new_emails(
		account = rep("a", 5L), msg_id = as.character(1:5), sender = "S <s@shop.example>",
		body = c("", "<p>left over</p>", "too short", "A body that is long enough to pass the check.", ""),
		automated = c(TRUE, TRUE, TRUE, TRUE, FALSE)
	)
	e$sender[5L] <- "P <p@person.example>"
	n <- NULL
	local_no_log()
	lines <- utils::capture.output(n <- .check_bodies(e, file.path(dir, "predictions_x.csv")), type = "message")
	expect_equal(n, 2L)
	chk <- utils::read.csv(file.path(dir, "body_check_x.csv"))
	expect_equal(chk$problem, c("empty body", "html left", "short body"))
	expect_equal(sum(grepl("ERROR   Parsing check", lines, fixed = TRUE)), 2L)
	expect_equal(sum(grepl("WARNING Parsing check", lines, fixed = TRUE)), 1L)
})

test_that(".write_csv quotes fields so every row keeps its columns", {
	dir <- withr::local_tempdir("c_tmp_csv_")
	f <- file.path(dir, "t.csv")
	vals <- c("plain", "with, comma", "with \"quote\"", "back\\slash")
	expect_equal(.write_csv(f, c("id", "text"), list(as.character(seq_along(vals)), vals)), 0L)
	back <- utils::read.csv(f, stringsAsFactors = FALSE)
	expect_equal(back$text, sub("\\", "|", vals, fixed = TRUE))
	writeLines(c("a,b", "1,2,3"), f)
	n <- NULL
	local_no_log()
	lines <- utils::capture.output(n <- .check_csv_columns(f, 2L), type = "message")
	expect_equal(n, 1L)
	expect_match(lines, "CSV check: 1 of 2 rows")
})

test_that(".write_csv accepts a quoted field that holds a line break", {
	f <- file.path(withr::local_tempdir("c_tmp_csv_"), "t.csv")
	n <- NULL
	utils::capture.output(n <- .write_csv(f, c("id", "text"), list("1", "two\nlines")), type = "message")
	expect_equal(utils::read.csv(f)$text, "two\nlines")
	expect_equal(n, 0L)
})

test_that(".check_csv_columns counts rows by quotes, not by lines", {
	f <- file.path(withr::local_tempdir("c_tmp_csv_"), "t.csv")
	bad_rows <- function(text) {
		writeBin(charToRaw(text), f)
		n <- NULL
		local_no_log()
		utils::capture.output(n <- .check_csv_columns(f, 2L), type = "message")
		n
	}
	expect_equal(bad_rows("a,b\r\n1,\"x\ny\nz\"\r\n2,3\r\n"), 0L)
	expect_equal(bad_rows("a,b\r\n1,\"say \"\"hi, there\"\"\"\r\n"), 0L)
	expect_equal(bad_rows("a,b\r\n1,\"a,b\"\r\n2,3"), 0L)
	expect_equal(bad_rows("a,b\n1,2\n"), 0L)
	expect_equal(bad_rows("a,b\r\n1,\"x\ny\",9\r\n2,3\r\n"), 1L)
	expect_equal(bad_rows("a,b\r\n1,\"unclosed\r\n2,3\r\n"), 1L)
	expect_equal(bad_rows("a,b\r\n\r\n1,2\r\n"), 1L)
	expect_equal(bad_rows("a,b\r\n1\r\n2,3,4\r\n"), 2L)
	expect_equal(bad_rows(""), 0L)
})

test_that(".command_line quotes parts with spaces, quotes or nothing", {
	cl <- .command_line(c("in put.txt", "say \"hi\"", "", "plain"))
	expect_match(cl, " \"in put.txt\" \"say \\\\\"hi\\\\\"\" \"\" plain$")
})
