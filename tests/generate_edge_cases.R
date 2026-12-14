# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: R port of samples/generate_samples.py. Single source of truth for the sample data:
#       writes sample_account_a.mbox and sample_account_b.mbox. The output is byte-for-byte the
#       same as the Python generator's.
# WARNING: Made-up data only. Labels and senders are generic (Shopping/StoreA,
#          Bank/BankX); never copy real labels or senders in here.
# GOTCHA: Messages are written as raw bytes with a fixed From_ line so the output is
#         byte-for-byte reproducible and edge cases (folded headers) stay exactly as written.
# GOTCHA: Line ends are CRLF, as Python's mailbox writes them on Windows (os.linesep).
# NOTE: Usage: Rscript tests/generate_edge_cases.R [OUT_DIR]   (default: samples/, where the
#       committed sample mailboxes live; the script itself lives in tests/)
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
	)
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
			msg <- c(charToRaw(sprintf("Message-ID: %s\n%s\n", cs$msg_id, cs$headers)), cs$body)
			if (length(msg) && msg[length(msg)] != as.raw(0x0a)) msg <- c(msg, as.raw(0x0a))
			bytes[[length(bytes) + 1L]] <- c(charToRaw(FROM_LINE), LINESEP, .lf_to_crlf(msg), LINESEP)
		}
		con <- file(path, open = "wb")
		writeBin(unlist(bytes), con)
		close(con)
		written <- c(written, path)
	}
	written
}

if (sys.nframe() == 0L) {
	args <- commandArgs(TRUE)
	here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])))
	for (p in build(if (length(args)) args[1L] else file.path(dirname(here), "samples"))) cat(p, "\n", sep = "")
}
