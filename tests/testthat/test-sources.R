input_error <- function(expr) testthat::expect_error(expr, class = "emailclf_input_error")

test_that("input_files reads a .txt list: BOM, quotes, comments, blank lines, relative paths, duplicates", {
	dir <- withr::local_tempdir("c_tmp_in_")
	file.create(file.path(dir, c("a.mbox", "b.mbox")))
	lst <- file.path(dir, "list.txt")
	text <- paste0("\ufeff", paste(c("# comment", "", "  \"a.mbox\"  ", file.path(dir, "b.mbox"), "a.mbox"), collapse = "\n"))
	writeBin(charToRaw(enc2utf8(text)), lst)
	got <- input_files(lst)
	expect_equal(basename(got), c("a.mbox", "b.mbox"))
	expect_true(all(file.exists(got)))
})

test_that("input_files accepts a single .mbox", {
	dir <- withr::local_tempdir("c_tmp_in_")
	f <- file.path(dir, "only.mbox")
	file.create(f)
	expect_equal(basename(input_files(f)), "only.mbox")
})

test_that("input_files rejects bad input with an input error", {
	dir <- withr::local_tempdir("c_tmp_in_")
	file.create(file.path(dir, c("a.mbox", "notes.csv")))
	dir.create(file.path(dir, "sub"))
	file.create(file.path(dir, "sub", "a.mbox"))
	lst <- function(...) {
		f <- tempfile("c_tmp_list_", dir, ".txt")
		writeLines(as.character(c(...)), f)
		f
	}
	input_error(input_files(file.path(dir, "notes.csv")))
	input_error(input_files(file.path(dir, "missing.txt")))
	input_error(input_files(lst()))
	input_error(input_files(lst("", "  ", "# only a comment")))
	input_error(input_files(lst("notes.csv")))
	input_error(input_files(lst("missing.mbox")))
	input_error(input_files(lst("a.mbox", "sub/a.mbox")))
	expect_error(input_files(lst()), "no input files listed in")
	expect_error(input_files(lst("a.mbox", "sub/a.mbox")), "two inputs share the account name 'a'")
})

test_that("parse_gmail_labels drops system labels unless asked and keeps quoted commas", {
	v <- "Inbox,Important,\"Bills/Power, Water\",Category Promotions,80 receipts/Grab"
	expect_equal(parse_gmail_labels(v), c("Bills/Power, Water", "80 receipts/Grab"))
	expect_equal(parse_gmail_labels("Inbox,Opened", system = TRUE), c("Inbox", "Opened"))
	expect_equal(parse_gmail_labels(NA), character())
	expect_equal(parse_gmail_labels(""), character())
})

test_that(".decode_rfc2047 decodes base64 and quoted-printable words", {
	expect_equal(.decode_rfc2047("=?UTF-8?B?SGVsbG8gV29ybGQ=?="), "Hello World")
	expect_equal(.decode_rfc2047("=?iso-8859-1?Q?caf=E9_au_lait?="), "caf\u00e9 au lait")
	expect_equal(.decode_rfc2047("plain text"), "plain text")
})

test_that(".body_text turns HTML into text: entities, tables, tags, URL queries", {
	html <- "<p>Hello&nbsp;<b>World</b></p><table><tr><td>A</td><td>B</td></tr><tr><td>C</td><td>D</td></tr></table>"
	expect_equal(.body_text(html, html = TRUE), "Hello World A B | C D")
	expect_equal(.body_text("See https://x.com/a/b?utm=1&k=2 now"), "See https://x.com/a/b now")
	expect_equal(.body_text("Tom &amp; Jerry"), "Tom & Jerry")
	expect_equal(.body_text("a < b and c > d"), "a < b and c > d")
	expect_equal(.body_text("<div>broken <b>tag</div"), "broken tag")
	expect_equal(.body_text(""), "")
})

test_that("read_mbox leaves out mail without a user label before reading its body", {
	mail <- local_mail(n = 40L, unlabelled = 3L)
	em <- read_mbox(mail$files[1L], "a")
	ex <- attr(em, "excluded")
	expect_length(ex, 3L)
	expect_true(all(nzchar(vapply(em$labels, primary_label, ""))))
	expect_true(all(nzchar(em$body)))
	expect_true(all(em$account == "a"))
	expect_false(anyDuplicated(em$msg_id) > 0L)
})

test_that("read_mbox decodes a base64 body with non-ASCII text", {
	dir <- withr::local_tempdir("c_tmp_mbox_")
	f <- file.path(dir, "x.mbox")
	write_mbox(f, new_emails(
		account = "x", sender = "Cafe <cafe@example.com>", subject = "Menu",
		body = "Cr\u00e8me br\u00fbl\u00e9e for two.", labels = list("10 food")
	))
	em <- read_mbox(f, "x")
	expect_equal(em$body, "Cr\u00e8me br\u00fbl\u00e9e for two.")
	expect_equal(em$labels, list("10 food"))
})

test_that("read_mbox skips a message with raw non-ASCII bytes in a header, as Python does", {
	dir <- withr::local_tempdir("c_tmp_mbox_")
	f <- file.path(dir, "x.mbox")
	write_mbox(f, new_emails(
		account = c("x", "x"), sender = c("Caf\u00e9 <cafe@example.com>", "Plain <p@example.com>"),
		subject = c("Men\u00fc", "Hello"), body = "Some body text here.", labels = list("10 food", "10 food")
	))
	em <- NULL
	lines <- utils::capture.output(em <- read_mbox(f, "x"), type = "message")
	expect_equal(em$subject, "Hello")
	expect_match(lines, "Skipping unreadable message 0: AttributeError")
})
