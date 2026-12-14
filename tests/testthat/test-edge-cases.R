# Edge cases: the mbox inputs in unusual formats written by tests/generate_edge_cases.R, read with
# read_mbox() as a run reads real mail. Every whole-email edge case lives there; the expected values
# are below. test-sources.R keeps only quick checks of single functions.

edge <- new.env()
sys.source(file.path(ROOT, "tests", "generate_edge_cases.R"), envir = edge)
edge_dir <- withr::local_tempdir("c_tmp_edge_", .local_envir = testthat::teardown_env())
edge_files <- edge$build(edge_dir)

# Reads every edge-case mailbox as one run would: account = file name without .mbox.
# The log lines are kept: cases 14 and 34 must be reported as skipped.
read_edge <- function() {
	em <- NULL
	read <- function(f) read_mbox(f, sub("\\.mbox$", "", basename(f)))
	lines <- utils::capture.output(em <- lapply(edge_files, read), type = "message")
	out <- email_fields(do.call(rbind, em))
	attr(out, "excluded") <- unlist(lapply(em, attr, "excluded"))
	attr(out, "log") <- lines
	out
}
edge_mail <- read_edge()
by_id <- function(id) edge_mail[edge_mail$msg_id == id, ]

# case, msg_id, what is unusual, expected fields (NA = not checked)
EXPECTED <- list(
	list("01", "<c01@sample>", "plain message with one sub-label", labels = "Shopping/StoreA", address = "deals@storea.example"),
	list("02", "<c02@sample>", "label line folded over two lines", labels = "Shopping/StoreA Weekly Deals"),
	list("03", "<c03@sample>", "label containing a comma (quoted)", labels = "Bills/Power, Water"),
	list("05", "<c05@sample>", "no subject and empty body", labels = "Notices", subject = "", body = ""),
	list("06", "<c06@sample>", "sender with a name but no address", labels = "People/Unknown", address = "", display_name = "Just A Name"),
	list("07", "<c07@sample>", "sender that exists only in account b", labels = "Bank/BankX", address = "alerts@bankx.example"),
	list("08", "<c08@sample>", "encoded subject (UTF-8, base64)", labels = "Travel/AirlineY", subject = "Flight booked"),
	list("09", "<c09@sample>", "one sender, two sub-labels (first)", labels = "Rides/RideZ Food"),
	list("10", "<c10@sample>", "one sender, two sub-labels (second)", labels = "Rides/RideZ Car"),
	list("11", "<c11@sample>", "body in a non-UTF-8 charset (ISO-8859-1)",
		labels = "People/Friend", address = "friend@example.net", body = "Caf\u00e9 tomorrow?"
	),
	list("12", "<c12@sample>", "body in base64, with non-ASCII text", labels = "Food/Bakery", body = "Cr\u00e8me br\u00fbl\u00e9e for two."),
	list("15", "<c15@sample>", "HTML-only body with a table and entities", labels = "Shopping/Shop", body = "Hello World A B | C D"),
	list("16", "<c16@sample>", "HTML body with a broken tag", labels = "Shopping/Shop", body = "broken tag"),
	list("17", "<c17@sample>", "link with a tracking query string", labels = "Shopping/Shop", body = "See https://x.example/a/b now"),
	list("18", "<c18@sample>", "subject in quoted-printable ISO-8859-1", labels = "People/Friend", subject = "caf\u00e9 au lait"),
	# Multipart mail
	list("19", "<c19@sample>", "multipart/alternative: text and HTML parts (the HTML part is read)",
		labels = "News/Paper", body = "HTML version of the news."
	),
	list("20", "<c20@sample>", "nested multipart with a PDF attachment", labels = "Shopping/Shop", body = "Your invoice is attached."),
	list("21", "<c21@sample>", "image attachment next to the text", labels = "People/Friend", body = "Here is the photo."),
	list("22", "<c22@sample>", "text part sent as a file is not the body", labels = "People/Friend", body = "My notes are attached."),
	list("23", "<c23@sample>", "quoted boundary, closing boundary missing", labels = "Clubs/Club", body = "Meeting at eight."),
	list("24", "<c24@sample>", "multipart with an image only", labels = "People/Friend", body = ""),
	# Encodings and character sets
	list("25", "<c25@sample>", "quoted-printable body with a soft line break",
		labels = "News/Paper", body = "This is a long line that is softwrapped, and 1+1=2."
	),
	list("26", "<c26@sample>", "body in Windows-1252", labels = "Shopping/Shop", body = "Price: \u20ac5, \u201cquoted\u201d"),
	list("27", "<c27@sample>", "body in GBK", labels = "People/Friend", body = "\u4f60\u597d"),
	list("28", "<c28@sample>", "body in Big5", labels = "People/Friend", body = "\u4f60\u597d"),
	list("29", "<c29@sample>", "body in Shift_JIS", labels = "People/Friend", body = "\u3053\u3093\u306b\u3061\u306f"),
	list("30", "<c30@sample>", "misspelled charset name utf8", labels = "People/Friend", body = "Caf\u00e9 again."),
	list("31", "<c31@sample>", "unknown charset name", labels = "People/Friend", body = "Plain words."),
	list("32", "<c32@sample>", "base64 body with a stray character and no padding", labels = "News/Paper", body = "Hello world!"),
	list("33", "<c33@sample>", "subject of two encoded words folded over two lines", labels = "News/Paper", subject = "Hello World"),
	list("49", "<c49@sample>", "encoded word whose base64 lacks its padding", labels = "News/Paper", subject = "Hello"),
	# Headers
	list("35", "<c35@sample>", "header names in lower case",
		labels = "Shopping/Shop", subject = "Lower case", address = "orders@shop.example"
	),
	list("36", "<c36@sample>", "two Subject headers: the first counts", labels = "Shopping/Shop", subject = "First subject"),
	list("37", "<c37@sample>", "sender with an encoded display name",
		labels = "People/Friend", address = "zoe@example.net", display_name = "Zo\u00eb Tan"
	),
	list("38", "<c38@sample>", "From with two addresses: no single address is taken",
		labels = "People/Friend", address = "", display_name = "Ann <ann@example.net>, Ben <ben@example.net>"
	),
	list("40", "<c40@sample>", "label line folded many times; system labels dropped",
		labels = c("Shopping/Shop", "Archive Box/2020", "Archive Box/2021")
	),
	# Labels
	list("41", "<c41@sample>", "label with non-ASCII letters, encoded", labels = "Re\u00e7us/Caf\u00e9"),
	list("42", "<c42@sample>", "deep label path", labels = "80 receipts/Grab/Food"),
	list("43", "<c43@sample>", "duplicate labels and blanks: blanks dropped, duplicates kept",
		labels = rep("Shopping/Shop", 3L)
	),
	list("44", "<c44@sample>", "user label that starts like a system label", labels = "Important stuff"),
	# The mbox file and bodies
	list("45", "<c45@sample>", "body line starting with >From stays in one email",
		labels = "News/Paper", body = "Hello. >From the team, with thanks. Bye."
	),
	list("46", "<c46@sample>", "very long body", labels = "News/Paper", body = paste(rep("word", 20000L), collapse = " ")),
	list("47", "<c47@sample>", "HTML with a script, a style and a comment", labels = "Shopping/Shop", body = "Visible text."),
	list("48", "<c48@sample>", "HTML with only an image", labels = "Shopping/Shop", body = ""),
	list("F1", "<f1@sample>", "mailbox file with LF line ends", labels = "Shopping/Shop", body = "Line ends are LF only."),
	list("F4", "<f4@sample>", "mailbox file starting with a BOM",
		labels = "Shopping/Shop", subject = "BOM first", body = "The file starts with a BOM."
	)
)
# Left out as unlabelled (04, 13, F3) and skipped as unreadable (14, 34): never among the emails read.
# F3's only message has no Message-ID, so it is named by file and position.
EXCLUDED <- c("<c04@sample>", "<c13@sample>", "sample_file_from_only.mbox:0")
SKIPPED <- c("<c14@sample>", "<c34@sample>")

test_that("the generator reproduces the committed sample mailboxes byte for byte", {
	for (f in edge_files) {
		committed <- file.path(ROOT, "samples", basename(f))
		expect_true(file.exists(committed), info = basename(f))
		expect_identical(
			readBin(f, "raw", file.size(f)), readBin(committed, "raw", file.size(committed)),
			info = paste(basename(f), "differs: rerun tests/generate_edge_cases.R")
		)
	}
})

for (cs in EXPECTED) {
	test_that(sprintf("edge case %s: %s", cs[[1L]], cs[[3L]]), {
		e <- by_id(cs[[2L]])
		expect_equal(nrow(e), 1L)
		expect_equal(e$labels[[1L]], cs$labels)
		for (field in setdiff(names(cs), c("", "labels"))) {
			expect_equal(e[[field]], cs[[field]], info = field)
		}
	})
}

test_that("edge cases 04, 13 and F3: system labels only, no label header, or an empty message, so left out", {
	expect_equal(attr(edge_mail, "excluded"), EXCLUDED)
	expect_false(any(EXCLUDED %in% edge_mail$msg_id))
})

test_that("edge cases 14 and 34: unreadable headers, so skipped and logged", {
	expect_false(any(SKIPPED %in% c(edge_mail$msg_id, attr(edge_mail, "excluded"))))
	log <- attr(edge_mail, "log")
	expect_equal(sum(grepl("WARNING Skipping unreadable message", log, fixed = TRUE)), 2L)
	expect_match(log, "Skipping unreadable message 8: AttributeError", all = FALSE)
	expect_match(log, "Skipping unreadable message 16: HeaderParseError", all = FALSE)
})

test_that("edge case 39: no Message-ID, so the email is named by its file and position", {
	e <- edge_mail[edge_mail$subject == "No message id", ]
	expect_equal(nrow(e), 1L)
	expect_equal(e$msg_id, "sample_account_b.mbox:19")
	expect_equal(e$labels[[1L]], "Shopping/Shop")
})

test_that("edge case F2: an empty mailbox file gives no emails and no error", {
	expect_false("sample_file_empty" %in% edge_mail$account)
	expect_true(any(basename(edge_files) == "sample_file_empty.mbox"))
})

test_that("every edge-case email is checked", {
	generated <- c(stats::na.omit(vapply(edge$CASES, `[[`, "", "msg_id")), "<f1@sample>", "<f4@sample>", "sample_file_from_only.mbox:0")
	expect_setequal(generated, c(vapply(EXPECTED, `[[`, "", 2L), EXCLUDED, SKIPPED))
	expect_equal(
		c(table(edge_mail$account)),
		c(sample_account_a = 20L, sample_account_b = 25L, sample_file_bom = 1L, sample_file_lf = 1L)
	)
})

test_that("a sub-label of one account is only a flagged suggestion in the other account", {
	m <- classifier_fit(edge_mail)
	bank <- by_id("<c07@sample>")
	other <- new_emails(account = "sample_account_a", sender = bank$sender, subject = bank$subject, body = bank$body)
	p <- classifier_predict(m, other)
	expect_true(p$new_sub)
	same <- classifier_predict(m, new_emails(account = "sample_account_b", sender = bank$sender, subject = bank$subject, body = bank$body))
	expect_equal(same$label, "Bank/BankX")
	expect_false(same$new_sub)
})
