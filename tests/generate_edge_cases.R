# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: R port of samples/generate_samples.py. Single source of truth for the sample data:
#       writes sample_account_a.mbox and sample_account_b.mbox, mbox inputs in unusual formats,
#       and sample_file_*.mbox, whole mailbox files in unusual shapes (FILE_CASES).
#       Cases 01-11 come from the Python generator and are written byte-for-byte as it writes
#       them; cases 12 and later were added in R. tests/testthat/test-edge-cases.R checks them all.
# WARNING: Made-up data only. Labels and senders are generic (Shopping/StoreA,
#          Bank/BankX); never copy real labels or senders in here.
# GOTCHA: Messages are written as raw bytes with a fixed From_ line so the output is
#         byte-for-byte reproducible and edge cases (folded headers) stay exactly as written.
# GOTCHA: Line ends are CRLF, as Python's mailbox writes them on Windows (os.linesep).
# NOTE: build() logs a WARNING with the files it wrote (log_simulated in R/logger.R).
# NOTE: --delete-simulated deletes the mailboxes again once written (default FALSE: they are kept),
#       logging each full path; it refuses to delete the committed mailboxes in samples/.
# NOTE: Usage: Rscript tests/generate_edge_cases.R [OUT_DIR] [--delete-simulated]   (default: ../out4/<dt>_edge_cases,
#       outside the repo). To update the committed mailboxes: Rscript tests/generate_edge_cases.R samples
# NOTE: Run from the command line, it writes its log c_logs_edge_cases_<dt>.txt to ../out4/<dt>_edge_cases,
#       also when the mailboxes go elsewhere: a log in samples/ would be mixed with the committed files.
# ===========================================

FROM_LINE <- "From sample@example.invalid Thu Jan  1 00:00:00 1970"
LINESEP <- as.raw(c(0x0d, 0x0a))

.case <- function(file, msg_id, headers, body) list(file = file, msg_id = msg_id, headers = headers, body = body)

# Each case is one edge case of the mbox format, described in the comment above it.
CASES <- list(
	# 01 (R4): plain message with one sub-label
	.case(
		"a", "<c01@sample>",
		"From: StoreA <deals@storea.example>\nSubject: Weekend sale\nX-Gmail-Labels: Inbox,Shopping/StoreA\n",
		charToRaw("Big weekend sale on everything.\n")
	),
	# 02 (R5): label line folded over two lines
	.case(
		"a", "<c02@sample>",
		"From: StoreA <news@storea.example>\nSubject: This week\nX-Gmail-Labels: Inbox,Opened,\n Shopping/StoreA Weekly\n Deals\n",
		charToRaw("Weekly deals.\n")
	),
	# 03 (R5): label containing a comma (quoted)
	.case(
		"a", "<c03@sample>",
		"From: Utility <bills@utility.example>\nSubject: Your bill\nX-Gmail-Labels: \"Bills/Power, Water\",Important\n",
		charToRaw("Your monthly bill is ready.\n")
	),
	# 04 (R5): Gmail system labels only (Inbox, Bin, Category ...)
	.case(
		"a", "<c04@sample>",
		"From: Someone <someone@example.org>\nSubject: Hello\nX-Gmail-Labels: Inbox,Bin,Category purchases,Unread\n",
		charToRaw("Hi.\n")
	),
	# 05 (R10): no subject and empty body
	.case(
		"a", "<c05@sample>",
		"From: Notices <notices@example.org>\nX-Gmail-Labels: Notices\n",
		raw()
	),
	# 06 (R10): sender with a name but no address
	.case(
		"a", "<c06@sample>",
		"From: Just A Name\nSubject: Note\nX-Gmail-Labels: People/Unknown\n",
		charToRaw("A note.\n")
	),
	# 07 (R4): sender that exists only in account b
	.case(
		"b", "<c07@sample>",
		"From: BankX <alerts@bankx.example>\nSubject: Statement ready\nX-Gmail-Labels: Bank/BankX\n",
		charToRaw("Your statement is ready.\n")
	),
	# 08 (R10): encoded subject (UTF-8, base64)
	.case(
		"b", "<c08@sample>",
		"From: AirlineY <trips@airliney.example>\nSubject: =?UTF-8?B?RmxpZ2h0IGJvb2tlZA==?=\nX-Gmail-Labels: Travel/AirlineY\n",
		charToRaw("Booking confirmed.\n")
	),
	# 09 (R4): one sender, two sub-labels (first)
	.case(
		"b", "<c09@sample>",
		"From: RideZ <receipts@ridez.example>\nSubject: Your food order receipt\nX-Gmail-Labels: Rides/RideZ Food\n",
		charToRaw("Thanks for your food order.\n")
	),
	# 10 (R4): one sender, two sub-labels (second)
	.case(
		"b", "<c10@sample>",
		"From: RideZ <receipts@ridez.example>\nSubject: Your car trip receipt\nX-Gmail-Labels: Rides/RideZ Car\n",
		charToRaw("Thanks for riding with us.\n")
	),
	# 11 (R10): body in a non-UTF-8 charset (ISO-8859-1)
	.case(
		"b", "<c11@sample>",
		"From: Friend <friend@example.net>\nSubject: Coffee\nX-Gmail-Labels: People/Friend\nContent-Type: text/plain; charset=iso-8859-1\n",
		c(charToRaw("Caf"), as.raw(0xe9), charToRaw(" tomorrow?\n")) # "Cafe" with an acute e, in ISO-8859-1
	),
	# 12 (R10): body in base64, with non-ASCII text (UTF-8)
	.case(
		"a", "<c12@sample>",
		paste0(
			"From: Bakery <orders@bakery.example>\nSubject: Dessert\nX-Gmail-Labels: Food/Bakery\n",
			"Content-Type: text/plain; charset=utf-8\nContent-Transfer-Encoding: base64\n"
		),
		charToRaw("Q3LDqG1lIGJyw7tsw6llIGZvciB0d28uCg==\n") # "Creme brulee for two." with accents
	),
	# 13 (R5): no X-Gmail-Labels header at all
	.case(
		"a", "<c13@sample>",
		"From: Someone <someone@example.org>\nSubject: No labels\n",
		charToRaw("This email was never labelled.\n")
	),
	# 14 (R10): raw non-ASCII bytes in a header (not encoded); skipped as unreadable, as Python does
	.case(
		"a", "<c14@sample>",
		"From: Cafe <cafe@example.com>\nSubject: Men\u00fc\nX-Gmail-Labels: Food/Cafe\n",
		charToRaw("Today's menu.\n")
	),
	# 15 (R10): HTML-only body with a table and entities
	.case(
		"b", "<c15@sample>",
		"From: Shop <orders@shop.example>\nSubject: Your order\nX-Gmail-Labels: Shopping/Shop\nContent-Type: text/html; charset=utf-8\n",
		charToRaw(paste0(
			"<html><body><p>Hello&nbsp;<b>World</b></p>",
			"<table><tr><td>A</td><td>B</td></tr><tr><td>C</td><td>D</td></tr></table></body></html>\n"
		))
	),
	# 16 (R10): HTML body with a broken tag
	.case(
		"b", "<c16@sample>",
		"From: Shop <news@shop.example>\nSubject: News\nX-Gmail-Labels: Shopping/Shop\nContent-Type: text/html; charset=utf-8\n",
		charToRaw("<div>broken <b>tag</div\n")
	),
	# 17 (R10): link with a tracking query string
	.case(
		"b", "<c17@sample>",
		"From: Shop <deals@shop.example>\nSubject: Deals\nX-Gmail-Labels: Shopping/Shop\n",
		charToRaw("See https://x.example/a/b?utm=1&k=2 now\n")
	),
	# 18 (R10): subject in quoted-printable ISO-8859-1
	.case(
		"b", "<c18@sample>",
		"From: Friend <friend@example.net>\nSubject: =?iso-8859-1?Q?caf=E9_au_lait?=\nX-Gmail-Labels: People/Friend\n",
		charToRaw("Shall we?\n")
	),
	# ---- Multipart mail ----
	# 19 (R10): multipart/alternative with a text part and an HTML part
	.case(
		"a", "<c19@sample>",
		paste0(
			"From: News <news@paper.example>\nSubject: Morning news\nX-Gmail-Labels: News/Paper\n",
			"MIME-Version: 1.0\nContent-Type: multipart/alternative; boundary=ALT19\n"
		),
		charToRaw(paste0(
			"--ALT19\nContent-Type: text/plain; charset=utf-8\n\nPlain version of the news.\n",
			"--ALT19\nContent-Type: text/html; charset=utf-8\n\n<p>HTML version of the news.</p>\n--ALT19--\n"
		))
	),
	# 20 (R10): nested multipart: mixed, holding alternative and a PDF attachment
	.case(
		"a", "<c20@sample>",
		paste0(
			"From: Shop <orders@shop.example>\nSubject: Invoice\nX-Gmail-Labels: Shopping/Shop\n",
			"MIME-Version: 1.0\nContent-Type: multipart/mixed; boundary=MIX20\n"
		),
		charToRaw(paste0(
			"--MIX20\nContent-Type: multipart/alternative; boundary=ALT20\n\n",
			"--ALT20\nContent-Type: text/plain; charset=utf-8\n\nYour invoice is attached.\n",
			"--ALT20\nContent-Type: text/html; charset=utf-8\n\n<p>Your invoice is attached.</p>\n--ALT20--\n",
			"--MIX20\nContent-Type: application/pdf; name=\"invoice.pdf\"\nContent-Disposition: attachment; filename=\"invoice.pdf\"\n",
			"Content-Transfer-Encoding: base64\n\nJVBERi0xLjQKJcOkw7zDtsOf\n--MIX20--\n"
		))
	),
	# 21 (R10): an image attachment next to the text
	.case(
		"a", "<c21@sample>",
		paste0(
			"From: Friend <friend@example.net>\nSubject: Photo\nX-Gmail-Labels: People/Friend\n",
			"MIME-Version: 1.0\nContent-Type: multipart/mixed; boundary=MIX21\n"
		),
		charToRaw(paste0(
			"--MIX21\nContent-Type: text/plain; charset=utf-8\n\nHere is the photo.\n",
			"--MIX21\nContent-Type: image/png\nContent-Disposition: attachment; filename=\"photo.png\"\n",
			"Content-Transfer-Encoding: base64\n\n",
			"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==\n--MIX21--\n"
		))
	),
	# 22 (R10): a text part sent as a file (filename=) next to the real text
	.case(
		"a", "<c22@sample>",
		paste0(
			"From: Friend <friend@example.net>\nSubject: Notes\nX-Gmail-Labels: People/Friend\n",
			"MIME-Version: 1.0\nContent-Type: multipart/mixed; boundary=MIX22\n"
		),
		charToRaw(paste0(
			"--MIX22\nContent-Type: text/plain; charset=utf-8\n\nMy notes are attached.\n",
			"--MIX22\nContent-Type: text/plain; charset=utf-8; name=\"notes.txt\"\nContent-Disposition: attachment; filename=\"notes.txt\"\n\n",
			"Attached file text that is not the body.\n--MIX22--\n"
		))
	),
	# 23 (R10): boundary in quotes with unusual characters, and the closing boundary missing
	.case(
		"b", "<c23@sample>",
		paste0(
			"From: Club <club@club.example>\nSubject: Meeting\nX-Gmail-Labels: Clubs/Club\n",
			"MIME-Version: 1.0\nContent-Type: multipart/alternative; boundary=\"=_b23 x'(+)\"\n"
		),
		charToRaw("--=_b23 x'(+)\nContent-Type: text/plain; charset=utf-8\n\nMeeting at eight.\n")
	),
	# 24 (R10): multipart with an image only, no text part
	.case(
		"b", "<c24@sample>",
		paste0(
			"From: Friend <friend@example.net>\nSubject: Picture only\nX-Gmail-Labels: People/Friend\n",
			"MIME-Version: 1.0\nContent-Type: multipart/mixed; boundary=MIX24\n"
		),
		charToRaw(paste0(
			"--MIX24\nContent-Type: image/png\nContent-Disposition: attachment; filename=\"p.png\"\nContent-Transfer-Encoding: base64\n\n",
			"iVBORw0KGgo=\n--MIX24--\n"
		))
	),
	# ---- Encodings and character sets ----
	# 25 (R10): quoted-printable body with a soft line break and an encoded "="
	.case(
		"b", "<c25@sample>",
		paste0(
			"From: News <news@paper.example>\nSubject: Long line\nX-Gmail-Labels: News/Paper\n",
			"Content-Type: text/plain; charset=utf-8\nContent-Transfer-Encoding: quoted-printable\n"
		),
		charToRaw("This is a long line that is soft=\nwrapped, and 1+1=3D2.\n")
	),
	# 26 (R10): body in Windows-1252 (euro sign and curly quotes)
	.case(
		"b", "<c26@sample>",
		"From: Shop <orders@shop.example>\nSubject: Price\nX-Gmail-Labels: Shopping/Shop\nContent-Type: text/plain; charset=windows-1252\n",
		c(charToRaw("Price: "), as.raw(0x80), charToRaw("5, "), as.raw(0x93), charToRaw("quoted"), as.raw(0x94), charToRaw("\n"))
	),
	# 27 (R10): body in GBK (Chinese "ni hao")
	.case(
		"b", "<c27@sample>",
		"From: Friend <friend@example.net>\nSubject: Greeting GBK\nX-Gmail-Labels: People/Friend\nContent-Type: text/plain; charset=gbk\n",
		c(as.raw(c(0xc4, 0xe3, 0xba, 0xc3)), charToRaw("\n"))
	),
	# 28 (R10): body in Big5 (Chinese "ni hao")
	.case(
		"a", "<c28@sample>",
		"From: Friend <friend@example.net>\nSubject: Greeting Big5\nX-Gmail-Labels: People/Friend\nContent-Type: text/plain; charset=big5\n",
		c(as.raw(c(0xa7, 0x41, 0xa6, 0x6e)), charToRaw("\n"))
	),
	# 29 (R10): body in Shift_JIS (Japanese "konnichiwa")
	.case(
		"a", "<c29@sample>",
		paste0(
			"From: Friend <friend@example.net>\nSubject: Greeting SJIS\n",
			"X-Gmail-Labels: People/Friend\nContent-Type: text/plain; charset=shift_jis\n"
		),
		c(as.raw(c(0x82, 0xb1, 0x82, 0xf1, 0x82, 0xc9, 0x82, 0xbf, 0x82, 0xcd)), charToRaw("\n"))
	),
	# 30 (R10): misspelled charset name "utf8" on UTF-8 text
	.case(
		"a", "<c30@sample>",
		paste0(
			"From: Friend <friend@example.net>\nSubject: Misspelled charset\n",
			"X-Gmail-Labels: People/Friend\nContent-Type: text/plain; charset=utf8\n"
		),
		charToRaw("Caf\u00e9 again.\n")
	),
	# 31 (R10): unknown charset name
	.case(
		"a", "<c31@sample>",
		paste0(
			"From: Friend <friend@example.net>\nSubject: Unknown charset\n",
			"X-Gmail-Labels: People/Friend\nContent-Type: text/plain; charset=x-unknown\n"
		),
		charToRaw("Plain words.\n")
	),
	# 32 (R10): base64 body with a stray character, a space and no padding
	.case(
		"b", "<c32@sample>",
		paste0(
			"From: News <news@paper.example>\nSubject: Bad base64\nX-Gmail-Labels: News/Paper\n",
			"Content-Type: text/plain; charset=utf-8\nContent-Transfer-Encoding: base64\n"
		),
		charToRaw("SGVsbG8gd29y bGQh*\n")
	),
	# 33 (R10): subject made of two encoded words folded over two lines
	.case(
		"b", "<c33@sample>",
		"From: News <news@paper.example>\nSubject: =?UTF-8?B?SGVsbG8g?=\n =?UTF-8?B?V29ybGQ=?=\nX-Gmail-Labels: News/Paper\n",
		charToRaw("Two encoded words.\n")
	),
	# 34 (R10): encoded word whose base64 cannot be decoded (13 characters); Python crashes, this port skips the message
	.case(
		"b", "<c34@sample>",
		"From: News <news@paper.example>\nSubject: =?UTF-8?B?SGVsbG8gV?=\nX-Gmail-Labels: News/Paper\n",
		charToRaw("Bad encoded word.\n")
	),
	# ---- Headers ----
	# 35 (R10): header names in lower case
	.case(
		"a", "<c35@sample>",
		"from: Shop <orders@shop.example>\nsubject: Lower case\nx-gmail-labels: Shopping/Shop\n",
		charToRaw("Lower-case header names.\n")
	),
	# 36 (R10): two Subject headers; the first one counts
	.case(
		"a", "<c36@sample>",
		"From: Shop <orders@shop.example>\nSubject: First subject\nSubject: Second subject\nX-Gmail-Labels: Shopping/Shop\n",
		charToRaw("Two subjects.\n")
	),
	# 37 (R10): sender with an encoded display name
	.case(
		"b", "<c37@sample>",
		"From: =?UTF-8?B?Wm/DqyBUYW4=?= <zoe@example.net>\nSubject: Encoded name\nX-Gmail-Labels: People/Friend\n",
		charToRaw("Hi from Zoe.\n")
	),
	# 38 (R10): From with two addresses
	.case(
		"b", "<c38@sample>",
		"From: Ann <ann@example.net>, Ben <ben@example.net>\nSubject: Two senders\nX-Gmail-Labels: People/Friend\n",
		charToRaw("Hi from two people.\n")
	),
	# 39 (R10): no Message-ID header
	.case(
		"b", NA_character_,
		"From: Shop <orders@shop.example>\nSubject: No message id\nX-Gmail-Labels: Shopping/Shop\n",
		charToRaw("No Message-ID.\n")
	),
	# 40 (R5): many labels, the label line folded many times
	.case(
		"a", "<c40@sample>",
		paste0(
			"From: Shop <orders@shop.example>\nSubject: Many labels\nX-Gmail-Labels: Inbox,\n Shopping/Shop,\n",
			" Archive Box/2020,\n Archive Box/2021,\n Opened\n"
		),
		charToRaw("Many labels.\n")
	),
	# ---- Labels ----
	# 41 (R5): label with non-ASCII letters, as an encoded word
	.case(
		"b", "<c41@sample>",
		"From: Cafe <cafe@example.com>\nSubject: Receipt\nX-Gmail-Labels: =?UTF-8?Q?Re=C3=A7us/Caf=C3=A9?=\n",
		charToRaw("Thank you.\n")
	),
	# 42 (R5): deep label path; the sub-label holds a "/"
	.case(
		"b", "<c42@sample>",
		"From: Grab <no-reply@grab.com>\nSubject: Your food order\nX-Gmail-Labels: 80 receipts/Grab/Food\n",
		charToRaw("Your order is on its way. Enjoy.\n")
	),
	# 43 (R5): duplicate labels and blanks between commas
	.case(
		"a", "<c43@sample>",
		"From: Shop <orders@shop.example>\nSubject: Duplicates\nX-Gmail-Labels: Inbox, ,Shopping/Shop, Shopping/Shop ,Shopping/Shop\n",
		charToRaw("Duplicate labels.\n")
	),
	# 44 (R5): user label that starts like a system label
	.case(
		"a", "<c44@sample>",
		"From: Boss <boss@work.example>\nSubject: Read this\nX-Gmail-Labels: Important stuff,Inbox\n",
		charToRaw("Read this.\n")
	),
	# ---- The mbox file ----
	# 45 (R10): body line starting with ">From " (an escaped "From "); must stay one email
	.case(
		"b", "<c45@sample>",
		"From: News <news@paper.example>\nSubject: Escaped From\nX-Gmail-Labels: News/Paper\n",
		charToRaw("Hello.\n>From the team, with thanks.\nBye.\n")
	),
	# ---- Bodies ----
	# 46 (R10): very long body (100,000 characters)
	.case(
		"a", "<c46@sample>",
		"From: News <news@paper.example>\nSubject: Long body\nX-Gmail-Labels: News/Paper\n",
		charToRaw(paste0(strrep("word ", 20000L), "\n"))
	),
	# 47 (R10): HTML with a script, a style and a comment
	.case(
		"b", "<c47@sample>",
		"From: Shop <news@shop.example>\nSubject: Scripts\nX-Gmail-Labels: Shopping/Shop\nContent-Type: text/html; charset=utf-8\n",
		charToRaw(paste0(
			"<html><head><style>p { color: red; }</style><script>var hidden = 1;</script></head>",
			"<body><!-- a comment --><p>Visible text.</p></body></html>\n"
		))
	),
	# 48 (R10): HTML with only an image, no text
	.case(
		"b", "<c48@sample>",
		"From: Shop <news@shop.example>\nSubject: Image only\nX-Gmail-Labels: Shopping/Shop\nContent-Type: text/html; charset=utf-8\n",
		charToRaw("<html><body><img src=\"cid:banner\" alt=\"\"></body></html>\n")
	),
	# 49 (R10): encoded word whose base64 lacks its padding; tolerated, as Python does
	.case(
		"b", "<c49@sample>",
		"From: News <news@paper.example>\nSubject: =?UTF-8?B?SGVsbG8?=\nX-Gmail-Labels: News/Paper\n",
		charToRaw("Padding missing.\n")
	)
)

# Whole mailbox files in unusual shapes; each is its own account (the file name without .mbox).
FILE_CASES <- list(
	# F1 (R10): LF line ends instead of CRLF
	list(file = "sample_file_lf.mbox", bytes = charToRaw(paste0(
		FROM_LINE, "\nMessage-ID: <f1@sample>\nFrom: Shop <orders@shop.example>\nSubject: LF only\n",
		"X-Gmail-Labels: Shopping/Shop\n\nLine ends are LF only.\n\n"
	))),
	# F2 (R10): an empty mailbox file
	list(file = "sample_file_empty.mbox", bytes = raw()),
	# F3 (R10): a mailbox with only a "From " line
	list(file = "sample_file_from_only.mbox", bytes = charToRaw(paste0(FROM_LINE, "\r\n"))),
	# F4 (R10): a UTF-8 byte order mark before the first message
	list(file = "sample_file_bom.mbox", bytes = c(as.raw(c(0xef, 0xbb, 0xbf)), charToRaw(paste0(
		FROM_LINE, "\r\nMessage-ID: <f4@sample>\r\nFrom: Shop <orders@shop.example>\r\nSubject: BOM first\r\n",
		"X-Gmail-Labels: Shopping/Shop\r\n\r\nThe file starts with a BOM.\r\n\r\n"
	))))
)

.lf_to_crlf <- function(r) {
	lf <- r == as.raw(0x0a)
	if (!any(lf)) {
		return(r)
	}
	out <- vector("list", length(r))
	out[!lf] <- as.list(r[!lf])
	out[lf] <- list(LINESEP)
	unlist(out)
}

build <- function(out_dir) {
	dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)
	written <- character()
	for (acc in c("a", "b")) {
		path <- file.path(out_dir, sprintf("sample_account_%s.mbox", acc))
		bytes <- list()
		for (cs in CASES) {
			if (cs$file != acc) next
			id_line <- if (is.na(cs$msg_id)) "" else sprintf("Message-ID: %s\n", cs$msg_id)
			msg <- c(charToRaw(paste0(id_line, cs$headers, "\n")), cs$body)
			if (length(msg) && msg[length(msg)] != as.raw(0x0a)) msg <- c(msg, as.raw(0x0a))
			bytes[[length(bytes) + 1L]] <- c(charToRaw(FROM_LINE), LINESEP, .lf_to_crlf(msg), LINESEP)
		}
		con <- file(path, open = "wb")
		writeBin(unlist(bytes), con)
		close(con)
		written <- c(written, path)
	}
	for (fc in FILE_CASES) {
		path <- file.path(out_dir, fc$file)
		writeBin(fc$bytes, path)
		written <- c(written, path)
	}
	log_simulated(written) # nolint: object_usage_linter. Defined in R/logger.R, loaded by R/main.R.
	written
}

if (sys.nframe() == 0L) {
	argv <- commandArgs(TRUE)
	delete_simulated <- "--delete-simulated" %in% argv
	args <- argv[argv != "--delete-simulated"]
	if (length(args) > 1L || any(startsWith(args, "--"))) {
		message("usage: Rscript tests/generate_edge_cases.R [OUT_DIR] [--delete-simulated]")
		quit(status = 2L)
	}
	here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])))
	source(file.path(dirname(here), "R", "main.R"))
	stamp <- format(Sys.time(), "%Y%m%d_%H%M%S")
	default_dir <- file.path(dirname(dirname(here)), "out4", paste0(stamp, "_edge_cases"))
	.log$pending <- character()
	.step("Session starts")
	log_info(paste("Run started:", .command_line(argv)))
	out_dir <- normalizePath(if (length(args)) args[1L] else default_dir, winslash = "\\", mustWork = FALSE)
	if (delete_simulated && identical(out_dir, normalizePath(file.path(dirname(here), "samples"), winslash = "\\", mustWork = FALSE))) {
		log_info("Refusing --delete-simulated for samples/: those are the committed edge-case mailboxes", "ERROR")
		.step("Session is completed")
		quit(status = 2L)
	}
	.log_open(file.path(default_dir, sprintf("c_logs_edge_cases_%s.txt", stamp)))
	.step("Write the edge-case mailboxes")
	written <- normalizePath(build(out_dir), winslash = "\\")
	log_info(sprintf("Edge-case mailboxes written: %d; log in %s", length(written), .show_path(default_dir)))
	if (delete_simulated) {
		.step("Delete the edge-case mailboxes")
		unlink(written)
		gone <- !file.exists(written)
		log_info(sprintf("Simulated mail files deleted: %d of %d", sum(gone), length(written)), "WARNING")
		if (any(gone)) log_info(paste(c("the files deleted are:", written[gone]), collapse = "\n"), "WARNING")
		if (!all(gone)) log_info(paste(c("the files still on disk are:", written[!gone]), collapse = "\n"), "WARNING")
	} else {
		log_info(paste(c("Simulated mail files kept (run with --delete-simulated to delete them):", written), collapse = "\n"), "WARNING")
	}
	.step("Session is completed")
}
