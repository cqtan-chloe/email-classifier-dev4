# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# WARNING: TEST DATA ONLY. Made-up emails that mimic the label scheme (numbered top
#          labels, sender sub-labels, account-specific senders). Lives in tests/ so
#          the emailclf code cannot use it: results come from real mail only.
# NOTE: R port of tests/synthetic_data.py. Same scheme and structure, but R's random numbers
#       differ from Python's, so a seed gives different (equally valid) emails than in Python.
# NOTE: write_mbox() writes what Python's mailbox + EmailMessage write for ASCII text: CRLF
#       line ends on Windows (os.linesep), the same headers in the same order, ">From " escaping.
#       Non-ASCII or long-line bodies are written base64 (Python may pick quoted-printable).
# GOTCHA: Like Python's mailbox.mbox, an existing file is appended to, not replaced.
# GOTCHA: Needs R/main.R sourced first (new_emails, email_fields, log_simulated).
# NOTE: write_mbox() logs a WARNING with the file it wrote, so made-up mail is never taken for real;
#       appending to an existing file is logged as "adding N records to: <path>".
# ===========================================

# top label -> uses sender sub-label, senders (display name, domain, accounts), subjects
SCHEME <- list(
	"90 ads" = list(
		TRUE,
		list(c("Grab", "grab.com", "AB"), c("Etsy", "etsy.com", "AB"), c("Shopee", "shopee.sg", "AB"), c("DBS", "dbs.com", "A")),
		c("Big sale this weekend only", "{n}% off just for you", "New arrivals you will love", "Last chance: deals end tonight")
	),
	"80 receipts" = list(
		TRUE,
		list(c("Grab", "grab.com", "AB"), c("Shopee", "shopee.sg", "AB"), c("DBS", "dbs.com", "A"), c("OCBC", "ocbc.com", "B")),
		c("Your receipt for order {n}", "Payment of SGD {n}.00 received", "Your e-receipt", "Transaction confirmation {n}")
	),
	"70 notifications" = list(
		TRUE,
		list(c("OCBC", "ocbc.com", "B"), c("DBS", "dbs.com", "A"), c("AWS", "aws.amazon.com", "AB")),
		c("Your monthly statement is ready", "Notice: scheduled maintenance", "Your bill for this month", "Important update to your account")
	),
	"1 security: account activity" = list(
		FALSE,
		list(c("Google", "accounts.google.com", "AB"), c("Microsoft", "microsoft.com", "AB")),
		c("New sign-in on Windows device", "Security alert for your account", "Someone signed in from a new device")
	),
	"20 order status" = list(
		FALSE,
		list(c("Shopee", "shopee.sg", "AB"), c("Lazada", "lazada.sg", "AB")),
		c("Your order {n} has shipped", "Order {n} is out for delivery", "Your parcel has been delivered")
	),
	"19 convos enquiries" = list(
		FALSE,
		list(c("Alex Lim", "gmail.com", "AB"), c("Help Desk", "support.helpdesk-mail.org", "AB")),
		c("Question about your listing", "Enquiry regarding availability", "Re: can you tell me more?")
	)
)

.pick <- function(x) x[[sample.int(length(x), 1L)]]

generate <- function(n, seed = 0L, accounts = c("a@example.com", "b@example.com")) {
	# Keep the caller's random state: this is test data, not part of the run.
	old <- if (exists(".Random.seed", envir = globalenv())) get(".Random.seed", envir = globalenv())
	on.exit(if (is.null(old)) rm(".Random.seed", envir = globalenv()) else assign(".Random.seed", old, envir = globalenv()))
	set.seed(seed)
	tops <- names(SCHEME)
	acc <- sender <- subject <- body <- character(n)
	labels <- vector("list", n)
	for (i in seq_len(n)) {
		top <- .pick(tops)
		sc <- SCHEME[[top]]
		s <- .pick(sc[[2L]])
		name <- s[1L]
		dom <- s[2L]
		acc[i] <- if (.pick(strsplit(s[3L], "")[[1]]) == "A") accounts[1L] else accounts[2L]
		subject[i] <- sub("{n}", sample.int(9990L, 1L) + 9L, .pick(sc[[3L]]), fixed = TRUE)
		local <- if (dom == "gmail.com") gsub(" ", ".", tolower(name), fixed = TRUE) else .pick(c("no-reply", "info", "news"))
		sender[i] <- sprintf("%s <%s@%s>", name, local, dom)
		body[i] <- sprintf("%s. Hello, this is a message from %s.", subject[i], name)
		labels[[i]] <- if (sc[[1L]]) paste0(top, "/", name) else top
	}
	new_emails(
		account = acc, msg_id = sprintf("syn%d", seq_len(n) - 1L), sender = sender, subject = subject,
		body = body, labels = labels
	)
}

.DAYS <- c("Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat")
.MONTHS <- c("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")

# Locale-independent English date parts of a POSIXlt (UTC).
.asctime <- function(t) {
	sprintf("%s %s %2d %02d:%02d:%02d %d", .DAYS[t$wday + 1L], .MONTHS[t$mon + 1L], t$mday, t$hour, t$min, as.integer(t$sec), t$year + 1900L)
}
.rfc2822 <- function(t) {
	date <- sprintf("%s, %02d %s %d", .DAYS[t$wday + 1L], t$mday, .MONTHS[t$mon + 1L], t$year + 1900L)
	sprintf("%s %02d:%02d:%02d +0000", date, t$hour, t$min, as.integer(t$sec))
}

.body_lines <- function(text) {
	if (!endsWith(text, "\n")) text <- paste0(text, "\n")
	lines <- strsplit(text, "\n", fixed = TRUE)[[1]]
	if (!grepl("[^ -~]", gsub("\n", "", text, fixed = TRUE)) && all(nchar(lines) <= 78L)) {
		return(list(cte = "7bit", lines = sub("^From ", ">From ", lines)))
	}
	b64 <- gsub("\n", "", jsonlite::base64_enc(charToRaw(enc2utf8(text))), fixed = TRUE)
	starts <- seq(1L, nchar(b64), 76L)
	list(cte = "base64", lines = substring(b64, starts, pmin(starts + 75L, nchar(b64))))
}

# Write made-up emails to an mbox for CLI tests (TEST DATA ONLY). realistic = TRUE gives each
# message its own Message-ID and Date; FALSE writes them as a careless generator would.
write_mbox <- function(path, emails, realistic = TRUE) {
	emails <- email_fields(emails)
	base <- as.POSIXct("2025-01-01 00:00:00", tz = "UTC")
	from_line <- paste("From MAILER-DAEMON", .asctime(as.POSIXlt(Sys.time(), tz = "UTC")))
	out <- character()
	for (i in seq_len(nrow(emails))) {
		e <- emails[i, ]
		h <- c(paste("From:", e$sender), paste("Subject:", e$subject))
		if (realistic) {
			digest_id <- digest::digest(sprintf("%s|%d|%s", basename(path), i - 1L, e$subject), algo = "sha1", serialize = FALSE)
			h <- c(h, sprintf("Message-ID: <%s@%s>", digest_id, if (nzchar(e$domain)) e$domain else "mail.local"))
			h <- c(h, paste("Date:", .rfc2822(as.POSIXlt(base + 37 * 60 * (i - 1L), tz = "UTC"))))
		} else {
			h <- c(h, sprintf("Message-ID: <%d@example.com>", i - 1L))
		}
		lab <- e$labels[[1L]]
		if (length(lab)) {
			quoted <- ifelse(grepl(",", lab, fixed = TRUE), paste0("\"", lab, "\""), lab)
			h <- c(h, paste("X-Gmail-Labels:", paste(quoted, collapse = ",")))
		}
		b <- .body_lines(if (nzchar(e$body)) e$body else "hello")
		h <- c(h, "Content-Type: text/plain; charset=\"utf-8\"", paste("Content-Transfer-Encoding:", b$cte), "MIME-Version: 1.0")
		out <- c(out, from_line, h, "", b$lines, "")
	}
	# Checked before opening: open = "ab" creates the file, so afterwards it always exists.
	appending <- file.exists(path)
	con <- file(path, open = "ab")
	on.exit(close(con))
	if (length(out)) writeBin(charToRaw(enc2utf8(paste0(paste(out, collapse = "\r\n"), "\r\n"))), con)
	log_simulated(path, if (appending) nrow(emails))
	invisible(path)
}
