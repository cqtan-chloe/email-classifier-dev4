# Tests of R/outputs.R: CSV writing and the column check after each write.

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
