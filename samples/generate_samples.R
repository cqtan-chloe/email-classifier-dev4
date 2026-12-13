# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: R port of samples/generate_samples.py. Single source of truth for the sample data:
#       writes sample_account_a.mbox, sample_account_b.mbox and manifest.csv together, so they
#       cannot drift apart. The output is byte-for-byte the same as the Python generator's.
# WARNING: Made-up data only. Labels and senders are generic (Shopping/StoreA,
#          Bank/BankX); never copy real labels or senders in here.
# GOTCHA: Messages are written as raw bytes with a fixed From_ line so the output is
#         byte-for-byte reproducible and edge cases (folded headers) stay exactly as written.
# GOTCHA: Line ends are CRLF, as Python's mailbox writes them on Windows (os.linesep).
# NOTE: Usage: Rscript samples/generate_samples.R [OUT_DIR]   (default: this folder)
# ===========================================

FROM_LINE <- "From sample@example.invalid Thu Jan  1 00:00:00 1970"
MANIFEST_COLUMNS <- c("case", "file", "msg_id", "scenario", "requirement", "expected")
LINESEP <- as.raw(c(0x0d, 0x0a))

.case <- function(case, file, msg_id, scenario, requirement, expected, headers, body) {
	list(
		case = case, file = file, msg_id = msg_id, scenario = scenario, requirement = requirement, expected = expected,
		headers = headers, body = body
	)
}

# expected: ";"-separated key=value checks; labels are "|"-joined ("" = no user label).
CASES <- list(
	.case(
		"01", "a", "<c01@sample>", "plain message with one sub-label", "R4", "labels=Shopping/StoreA;address=deals@storea.example",
		"From: StoreA <deals@storea.example>\nSubject: Weekend sale\nX-Gmail-Labels: Inbox,Shopping/StoreA\n",
		charToRaw("Big weekend sale on everything.\n")
	),
	.case(
		"02", "a", "<c02@sample>", "label line folded over two lines", "R5", "labels=Shopping/StoreA Weekly Deals",
		"From: StoreA <news@storea.example>\nSubject: This week\nX-Gmail-Labels: Inbox,Opened,\n Shopping/StoreA Weekly\n Deals\n",
		charToRaw("Weekly deals.\n")
	),
	.case(
		"03", "a", "<c03@sample>", "label containing a comma (quoted)", "R5", "labels=Bills/Power, Water",
		"From: Utility <bills@utility.example>\nSubject: Your bill\nX-Gmail-Labels: \"Bills/Power, Water\",Important\n",
		charToRaw("Your monthly bill is ready.\n")
	),
	.case(
		"04", "a", "<c04@sample>", "Gmail system labels only (Inbox, Bin, Category ...)", "R5", "labels=",
		"From: Someone <someone@example.org>\nSubject: Hello\nX-Gmail-Labels: Inbox,Bin,Category purchases,Unread\n",
		charToRaw("Hi.\n")
	),
	.case(
		"05", "a", "<c05@sample>", "no subject and empty body", "R10", "labels=Notices;subject=",
		"From: Notices <notices@example.org>\nX-Gmail-Labels: Notices\n",
		raw()
	),
	.case(
		"06", "a", "<c06@sample>", "sender with a name but no address", "R10", "labels=People/Unknown;address=",
		"From: Just A Name\nSubject: Note\nX-Gmail-Labels: People/Unknown\n",
		charToRaw("A note.\n")
	),
	.case(
		"07", "b", "<c07@sample>", "sender that exists only in account b", "R4", "labels=Bank/BankX;address=alerts@bankx.example",
		"From: BankX <alerts@bankx.example>\nSubject: Statement ready\nX-Gmail-Labels: Bank/BankX\n",
		charToRaw("Your statement is ready.\n")
	),
	.case(
		"08", "b", "<c08@sample>", "encoded subject (UTF-8, base64)", "R10", "labels=Travel/AirlineY;subject=Flight booked",
		"From: AirlineY <trips@airliney.example>\nSubject: =?UTF-8?B?RmxpZ2h0IGJvb2tlZA==?=\nX-Gmail-Labels: Travel/AirlineY\n",
		charToRaw("Booking confirmed.\n")
	),
	.case(
		"09", "b", "<c09@sample>", "one sender, two sub-labels (first)", "R4", "labels=Rides/RideZ Food",
		"From: RideZ <receipts@ridez.example>\nSubject: Your food order receipt\nX-Gmail-Labels: Rides/RideZ Food\n",
		charToRaw("Thanks for your food order.\n")
	),
	.case(
		"10", "b", "<c10@sample>", "one sender, two sub-labels (second)", "R4", "labels=Rides/RideZ Car",
		"From: RideZ <receipts@ridez.example>\nSubject: Your car trip receipt\nX-Gmail-Labels: Rides/RideZ Car\n",
		charToRaw("Thanks for riding with us.\n")
	),
	.case(
		"11", "b", "<c11@sample>", "body in a non-UTF-8 charset (ISO-8859-1)", "R10", "labels=People/Friend;address=friend@example.net",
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

.csv_field <- function(x) {
	q <- grepl("[,\"\r\n]", x)
	x[q] <- paste0("\"", gsub("\"", "\"\"", x[q], fixed = TRUE), "\"")
	x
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
	manifest <- file.path(out_dir, "manifest.csv")
	rows <- vapply(CASES, function(cs) {
		fields <- c(cs$case, sprintf("sample_account_%s.mbox", cs$file), cs$msg_id, cs$scenario, cs$requirement, cs$expected)
		paste(.csv_field(fields), collapse = ",")
	}, "")
	con <- file(manifest, open = "wb")
	writeBin(charToRaw(paste0(paste(c(paste(MANIFEST_COLUMNS, collapse = ","), rows), collapse = "\n"), "\n")), con)
	close(con)
	c(written, manifest)
}

if (sys.nframe() == 0L) {
	args <- commandArgs(TRUE)
	here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])))
	for (p in build(if (length(args)) args[1L] else here)) cat(p, "\n", sep = "")
}
