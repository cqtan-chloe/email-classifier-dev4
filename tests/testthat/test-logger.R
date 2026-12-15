# Tests of R/logger.R: the log line format and the simulated-mail WARNING lines.

test_that(".emit stamps every line of a message with the time and a padded level", {
	local_no_log() # its made-up lines would read as real warnings in the test log
	lines <-utils::capture.output(log_info("first\nsecond\n\n", "WARNING"), type = "message")
	expect_length(lines, 2L)
	expect_true(all(grepl(LOG_LINE_PATTERN, lines)))
	expect_equal(substring(lines, 21L), c("WARNING first", "WARNING second"))
	expect_equal(substring(utils::capture.output(log_info(""), type = "message"), 21L), "INFO    ")
	expect_equal(substring(utils::capture.output(log_info("100% %s"), type = "message"), 21L), "INFO    100% %s")
})

test_that("both mail generators log a WARNING naming every file they write", {
	dir <- local_sim_dir("c_tmp_sim_")
	f <- file.path(dir, "one.mbox")
	lines <- utils::capture.output(write_mbox(f, generate(2L, 1L)), type = "message")
	expect_equal(substring(lines, 21L), c(
		"WARNING fake data is being simulated", "WARNING the files generated is:",
		paste("WARNING", normalizePath(f, winslash = "\\"))
	))
	# Writing to the same file again appends: logged as an addition, not as a new file.
	lines <- utils::capture.output(write_mbox(f, generate(3L, 2L)), type = "message")
	expect_equal(substring(lines, 21L), paste("WARNING adding 3 records to:", normalizePath(f, winslash = "\\")))
	gen <- new.env()
	sys.source(file.path(ROOT, "tests", "generate_edge_cases.R"), envir = gen)
	written <- NULL
	lines <- utils::capture.output(written <- gen$build(dir), type = "message")
	expect_equal(substring(lines, 21L), c(
		"WARNING fake data is being simulated", "WARNING the files generated is:",
		paste("WARNING", normalizePath(written, winslash = "\\"))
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
