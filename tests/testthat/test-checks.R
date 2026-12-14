# Tests of R/checks.R: shortening the bodies and the parsing check.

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
