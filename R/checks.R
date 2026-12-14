# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: Split from R/main.R; loaded by it. This file: checking the parsing: shortening the bodies and flagging bodies the parser got wrong.
# NOTE: Parsing check (.check_bodies): an automated email always has text, so an empty body, or
#       HTML left in a body, means the parser went wrong. It runs on the shortened labelled
#       bodies (owner's choice), so HTML past the kept text is not seen. Such emails are listed in
#       body_check_<dt>.csv and logged as ERROR, but the run goes on and writes its outputs.
# NOTE: Before the checks and the split, bodies are cut by sender (.shorten_bodies): Grab first sentence, DBS
#       whole, others OTHER_BODY_CHARS; the model trains on and the outputs hold the cut bodies.
# ===========================================

# A sender domain counts as automated when at least this share of its emails carries an automated
# sign (list/bulk headers, noreply-style address): banks and platforms also send from plain addresses.
AUTOMATED_DOMAIN_SHARE <- 0.5
# An automated body shorter than this is listed (WARNING): it may be a partly parsed body.
SHORT_BODY_CHARS <- 20L
# Body kept for training and output, by sender domain (owner's choice): Grab receipts keep their
# first sentence, DBS receipts the whole body, all other mail its first OTHER_BODY_CHARS characters.
GRAB_DOMAIN_PATTERN <- "(^|\\.)grab\\.com$"
DBS_DOMAIN_PATTERN <- "(^|\\.)dbs\\.(com|com\\.sg)$"
OTHER_BODY_CHARS <- 100L
# A sentence ends at . ! or ? followed by a space or the end of the text.
FIRST_SENTENCE_PATTERN <- "^.*?[.!?](?=\\s|$)"

# Logs (as ERROR) automated emails whose body is empty or still holds HTML, and (as WARNING) very
# short ones, and lists them in body_check_<dt>.csv; the run continues. Returns the number of errors.
.check_bodies <- function(emails, path) {
	dom <- email_fields(emails)$domain
	auto <- emails$automated
	if (length(auto)) auto <- auto | (nzchar(dom) & ave(as.numeric(auto), dom, FUN = mean) >= AUTOMATED_DOMAIN_SHARE)
	empty <- auto & !nzchar(emails$body)
	html <- auto & (grepl(HTML_ANY_TAG_PATTERN, emails$body, ignore.case = TRUE, perl = TRUE) |
		grepl(HTML_ENTITY_PATTERN, emails$body, ignore.case = TRUE, perl = TRUE))
	short <- auto & !empty & !html & nchar(emails$body) < SHORT_BODY_CHARS
	bad <- empty | html | short
	check_path <- .out_path(path, "body_check", "csv")
	guard_note_write(check_path)
	problem <- ifelse(empty[bad], "empty body", ifelse(html[bad], "html left", "short body"))
	.write_csv(check_path, c("account", "msg_id", "problem"), list(emails$account[bad], emails$msg_id[bad], problem))
	for (k in list(list(empty, "have an empty body"), list(html, "still contain HTML"))) {
		n <- sum(k[[1L]])
		if (n) {
			log_info(sprintf(
				"Parsing check: %d of %d automated emails %s; the parser went wrong for them (listed in %s)",
				n, sum(auto), k[[2L]], basename(check_path)
			), "ERROR")
		}
	}
	if (any(short)) {
		log_info(sprintf(
			"Parsing check: %d of %d automated emails have a body under %d characters; check them (listed in %s)",
			sum(short), sum(auto), SHORT_BODY_CHARS, basename(check_path)
		), "WARNING")
	}
	if (!any(bad)) log_info(sprintf("Parsing check: all %d automated emails have a body without HTML", sum(auto)))
	sum(empty | html)
}

# Bodies cut by sender (see GRAB_DOMAIN_PATTERN); run after .check_bodies, which needs the whole text.
.shorten_bodies <- function(emails) {
	dom <- email_fields(emails)$domain
	body <- emails$body
	grab <- grepl(GRAB_DOMAIN_PATTERN, dom)
	dbs <- grepl(DBS_DOMAIN_PATTERN, dom)
	other <- !grab & !dbs
	body[other] <- substr(body[other], 1L, OTHER_BODY_CHARS)
	hit <- regexpr(FIRST_SENTENCE_PATTERN, body[grab], perl = TRUE)
	body[grab][hit > 0L] <- regmatches(body[grab], hit)
	body
}
