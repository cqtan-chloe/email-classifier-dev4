# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: R port of emailclf/sources.py (mbox only). Behaviour follows the Python email
#       package (compat32 parser, decode_header/make_header, get_payload(decode=True)).
# WARNING: Read-only. mbox files are opened in binary read mode; nothing here may modify them.
# WARNING: Email content is kept in memory only. Do not cache emails to disk.
# GOTCHA: Takeout mbox stores labels in X-Gmail-Labels as a CSV line; labels that
#         contain commas are quoted, so it must be parsed as CSV, not split on ','.
# GOTCHA: Long headers are folded (CRLF + whitespace). Unfold before decoding, or a
#         folded X-Gmail-Labels line splits a label and the CSV parser drops the rest.
# NOTE: Input is explicit: one .mbox file, or a .txt list of .mbox paths (one per
#       line). The account name is the file name without .mbox, so two inputs with
#       the same file name are refused (their emails would merge into one account).
# GOTCHA: List files saved by Notepad may start with a BOM, and "Copy as path" in
#         Explorer wraps paths in quotes; both are handled.
# GOTCHA: Python skips a message whose From/Subject/Message-ID/List-Id/Date/X-Gmail-Labels
#         holds raw non-ASCII bytes (compat32 returns a Header object; .replace fails with
#         AttributeError). This port skips them the same way so both versions see the same
#         emails; this drops mail whose labels carry raw non-ASCII text (known issue).
# GOTCHA: Python crashes the whole run on an encoded word with bad base64 (HeaderParseError
#         is not caught). This port skips that message instead (logged as HeaderParseError).
# NOTE: Some senders put HTML in the text/plain part; .html_text() keeps only its visible text
#       (xml2 parser, network off). The text/html part is preferred over text/plain for every
#       sender; text/plain is used only when the HTML part is missing or has no visible text.
# NOTE: Messages are read line by line in chunks, so memory stays small for 1.5 GB files.
#       Lines end at LF or CRLF (readLines); a lone CR inside a body also ends a line.
# ===========================================

MBOX_SUFFIX <- ".mbox"
LIST_SUFFIX <- ".txt"
READ_CHUNK <- 100000L
# Signs that a plain-text body holds HTML: a known tag, or a character entity such as &amp;.
HTML_TAG_NAMES <- paste0(
	"(html|head|body|div|p|br|hr|table|thead|tbody|td|th|tr|span|a|img|font|style|script|meta|center|",
	"b|i|u|em|strong|ul|ol|li|h[1-6]|blockquote)"
)
HTML_TAG_PATTERN <- paste0("<", HTML_TAG_NAMES, "\\b[^>]*>")
# Opening or closing tag left in extracted text (e.g. HTML shown as text inside the HTML).
HTML_ANY_TAG_PATTERN <- paste0("</?", HTML_TAG_NAMES, "\\b[^<>]*>")
# Data tables (a table with a row of 2+ non-blank cells): cells joined by TABLE_CELL_SEP, rows by
# TABLE_ROW_SEP. The pipe is rare in mail text, and Excel neither splits on it by default nor reads
# it as a formula, date or number. Layout tables (one cell per row) are joined by spaces only,
# else every line of a templated email would be pipe-separated.
TABLE_CELL_SEP <- " "
TABLE_ROW_SEP <- " | "
# Block-level tags; text on either side of them is kept apart (see .space_tags).
BLOCK_TAG_PATTERN <- "(</?(p|div|li|ul|ol|h[1-6]|tr|td|th|table|thead|tbody|tfoot|blockquote|center|hr|br)\\b[^>]*>)"
# Web address with a query or fragment; group 1 is the address without it.
URL_QUERY_PATTERN <- "((?:https?|ftp)://[^\\s?#]*|www\\.[^\\s?#]*)[?#]\\S*"
# A part body without a transfer-encoding header that is base64 anyway: only base64 lines.
BASE64_LINE_PATTERN <- "^[ \\t]*[A-Za-z0-9+/]+={0,2}[ \\t]*$"
BASE64_MIN_CHARS <- 24L
BASE64_MIN_PRINTABLE <- 0.95
# Signs that an email was sent by a system, not typed by a person (see .is_automated).
AUTOMATED_HEADERS <- c("list-id", "list-unsubscribe", "feedback-id", "x-auto-response-suppress")
AUTOMATED_SENDER_PATTERN <- paste0(
	"^(no-?reply|do-?not-?reply|notifications?|notify|alerts?|mailer-daemon|postmaster|bounces?|",
	"news(letter)?s?|updates?|e-?statements?|statements?|receipts?|billing|invoices?|info|service|",
	"support|marketing|promotions?)([._+-].*)?$"
)
HTML_ENTITY_PATTERN <- "&(#[0-9]{1,7}|#x[0-9a-f]{1,6}|[a-z][a-z0-9]{1,31});"
# Takeout system labels; user labels are everything else.
MBOX_SYSTEM_LABELS <- c(
	"inbox", "sent", "important", "unread", "opened", "starred", "archived", "spam", "trash",
	"bin", # Trash in UK-English Gmail
	"chat", "drafts", "draft"
)
# Gmail inbox categories ("Category promotions", ...); Google adds new ones, so match the prefix.
MBOX_CATEGORY_PREFIX <- "category "
# Headers read for an Email; raw non-ASCII bytes in any of them skip the message (see GOTCHA).
EMAIL_HEADERS <- c("message-id", "from", "subject", "list-id", "x-gmail-labels", "date")

emailclf_error <- function(msg, class) structure(class = c(class, "error", "condition"), list(message = msg, call = NULL))

.file_suffix <- function(p) {
	b <- basename(p)
	i <- regexpr("\\.[^.]*$", b)
	if (i > 1L) tolower(substring(b, i)) else ""
}

.file_stem <- function(p) {
	b <- basename(p)
	i <- regexpr("\\.[^.]*$", b)
	if (i > 1L) substr(b, 1L, i - 1L) else b
}

.listed_files <- function(path) {
	if (!file.exists(path) || dir.exists(path)) stop(emailclf_error(sprintf("input list not found: %s", path), "emailclf_input_error"))
	lines <- readLines(path, encoding = "UTF-8", warn = FALSE)
	if (length(lines)) lines[1L] <- sub("^﻿", "", lines[1L])
	entries <- trimws(gsub("^\"|\"$", "", trimws(lines)))
	entries <- entries[nzchar(entries) & !startsWith(entries, "#")]
	vapply(entries, function(e) if (.is_absolute(e)) e else file.path(dirname(path), e), "", USE.NAMES = FALSE)
}

.is_absolute <- function(p) grepl("^([A-Za-z]:)?[/\\\\]", p)

.resolve <- function(p) normalizePath(p, winslash = "\\", mustWork = FALSE)

# The .mbox files named by `path`: the file itself, or every path listed in a .txt file.
input_files <- function(path) {
	suffix <- .file_suffix(path)
	if (suffix == MBOX_SUFFIX) {
		files <- path
	} else if (suffix == LIST_SUFFIX) {
		files <- .listed_files(path)
	} else {
		msg <- sprintf("input must be a %s file or a %s list of %s files: %s", MBOX_SUFFIX, LIST_SUFFIX, MBOX_SUFFIX, path)
		stop(emailclf_error(msg, "emailclf_input_error"))
	}
	seen <- character()
	accounts <- character()
	for (f in files) {
		full <- .resolve(f)
		if (full %in% seen) next
		if (.file_suffix(full) != MBOX_SUFFIX) stop(emailclf_error(sprintf("not a %s file: %s", MBOX_SUFFIX, f), "emailclf_input_error"))
		if (!file.exists(full) || dir.exists(full)) stop(emailclf_error(sprintf("input file not found: %s", f), "emailclf_input_error"))
		stem <- .file_stem(full)
		if (stem %in% names(accounts)) {
			stop(emailclf_error(sprintf("two inputs share the account name '%s': %s and %s", stem, accounts[[stem]], full), "emailclf_input_error"))
		}
		seen <- c(seen, full)
		accounts[stem] <- full
	}
	if (!length(seen)) stop(emailclf_error(sprintf("no input files listed in %s", path), "emailclf_input_error"))
	seen
}

.is_system_label <- function(x) {
	low <- tolower(x)
	low %in% MBOX_SYSTEM_LABELS | startsWith(low, MBOX_CATEGORY_PREFIX)
}

# ---------------- bytes and charsets ----------------
.CHARSET_ALIASES <- c(
	"latin-1" = "latin1", "latin_1" = "latin1", "iso_8859_1" = "iso-8859-1", "utf8" = "utf-8",
	"ascii" = "us-ascii", "ks_c_5601-1987" = "cp949", "ks_c_5601" = "cp949"
)

.charset_name <- function(cs) {
	cs <- tolower(cs)
	if (cs %in% names(.CHARSET_ALIASES)) .CHARSET_ALIASES[[cs]] else cs
}

# Bytes to UTF-8 text. strict = TRUE returns NA on bad bytes or an unknown charset
# (Python errors="strict"); otherwise bad bytes become U+FFFD (Python errors="replace").
.decode_bytes <- function(raw_bytes, charset, strict = FALSE) {
	if (!length(raw_bytes)) {
		return("")
	}
	cs <- .charset_name(charset)
	if (cs == "us-ascii") {
		# Windows iconv maps non-ASCII bytes to look-alikes ("e" for 0xe9); Python fails or uses U+FFFD.
		bad <- raw_bytes > as.raw(127L)
		if (!any(bad)) {
			return(.utf8_text(raw_bytes))
		}
		if (strict) {
			return(NA_character_)
		}
		return(.utf8_text(.replace_bytes(raw_bytes, bad)))
	}
	if (strict) {
		# toRaw output does not flag bad bytes, so validity is checked on the text form (without
		# NUL bytes, which that form cannot hold).
		ok <- tryCatch(
			!is.na(suppressWarnings(iconv(list(raw_bytes[raw_bytes != as.raw(0L)]), from = cs, to = "UTF-8", sub = NA))),
			error = function(e) FALSE
		)
		if (!ok) {
			return(NA_character_)
		}
	}
	out <- tryCatch(
		suppressWarnings(iconv(list(raw_bytes), from = cs, to = "UTF-8", sub = "\ufffd", toRaw = TRUE)[[1L]]),
		error = function(e) NULL
	)
	if (is.null(out)) NA_character_ else .utf8_text(out)
}

.replace_bytes <- function(r, which) {
	out <- as.list(r)
	out[which] <- list(as.raw(c(0xef, 0xbf, 0xbd)))
	unlist(out)
}

# UTF-8 bytes to a string. R strings cannot hold NUL (Python's can): NUL becomes U+FFFD, which,
# like NUL, is neither a word character nor whitespace, so tokens match Python.
.utf8_text <- function(r) {
	nul <- r == as.raw(0L)
	if (any(nul)) r <- .replace_bytes(r, nul)
	s <- rawToChar(r)
	Encoding(s) <- "UTF-8"
	s
}

.B64 <- c(LETTERS, letters, 0:9, "+", "/")

# Python binascii.a2b_base64 (non-strict): non-alphabet characters are skipped, decoding
# stops at the first "=". Returns NULL where Python raises: 1 data character left over, or
# (need_padding = TRUE) a last group of 2-3 characters without enough "=" after it.
# GOTCHA: header words need the padding (decode_header raises); bodies do not (decode_b
#         retries with "==" added).
.b64_decode <- function(text, need_padding = TRUE) {
	clean <- gsub("[^A-Za-z0-9+/=]", "", text)
	data <- sub("=.*$", "", clean)
	vals <- match(strsplit(data, "", fixed = TRUE)[[1]], .B64) - 1L
	n <- length(vals)
	rest <- n %% 4L
	if (rest == 1L) {
		return(NULL)
	}
	if (need_padding && rest > 1L) {
		pads <- nchar(gsub("[^=]", "", substring(clean, nchar(data) + 1L)))
		if (pads < 4L - rest) {
			return(NULL)
		}
	}
	full <- n %/% 4L * 4L
	out <- raw()
	if (full) {
		q <- matrix(vals[seq_len(full)], nrow = 4L)
		b <- rbind(
			bitwOr(bitwShiftL(q[1L, ], 2L), bitwShiftR(q[2L, ], 4L)),
			bitwAnd(bitwOr(bitwShiftL(q[2L, ], 4L), bitwShiftR(q[3L, ], 2L)), 255L),
			bitwAnd(bitwOr(bitwShiftL(q[3L, ], 6L), q[4L, ]), 255L)
		)
		out <- as.raw(as.vector(b))
	}
	rest <- n - full
	if (rest >= 2L) {
		v <- vals[(full + 1L):n]
		out <- c(out, as.raw(bitwOr(bitwShiftL(v[1L], 2L), bitwShiftR(v[2L], 4L))))
		if (rest == 3L) out <- c(out, as.raw(bitwAnd(bitwOr(bitwShiftL(v[2L], 4L), bitwShiftR(v[3L], 2L)), 255L)))
	}
	out
}

# =XX hex escapes to bytes; everything else unchanged (used by Q words and quoted-printable).
.unhex <- function(bytes_text) {
	r <- charToRaw(bytes_text)
	m <- gregexpr("=[0-9A-Fa-f]{2}", bytes_text, useBytes = TRUE)[[1]]
	if (m[1L] < 0L) {
		return(r)
	}
	keep <- rep(TRUE, length(r))
	keep[c(m + 1L, m + 2L)] <- FALSE
	r[m] <- as.raw(strtoi(substring(bytes_text, m + 1L, m + 2L), 16L))
	r[keep]
}

# ---------------- headers ----------------
.ECRE <- "=\\?([^?]*?)\\?([qQbB])\\?(.*?)\\?="

# ASCII-only copy of a raw header value: string functions such as tolower() refuse "bytes" strings.
.ascii <- function(x) gsub("[\x80-\xff]", "?", x, useBytes = TRUE)

.is_space <- function(x) nzchar(x) & grepl("(*UCP)^\\s+$", x, perl = TRUE)
.nonctext <- function(ch) .is_space(ch) | ch %in% c("(", ")", "\\")

# Python str(make_header(decode_header(v))). Returns NA where Python raises
# UnicodeDecodeError/LookupError (the caller then keeps the raw value), and signals
# emailclf_header_error where Python raises HeaderParseError.
.decode_rfc2047 <- function(v) {
	m <- gregexpr(.ECRE, v, perl = TRUE)[[1]]
	if (m[1L] < 0L) {
		return(v)
	}
	st <- attr(m, "capture.start")
	ln <- attr(m, "capture.length")
	words <- list()
	prev <- 1L
	add <- function(text, enc, cs) words[[length(words) + 1L]] <<- list(text = text, enc = enc, cs = cs)
	for (k in seq_along(m)) {
		unenc <- substr(v, prev, m[k] - 1L)
		if (k == 1L) unenc <- sub("(*UCP)^\\s+", "", unenc, perl = TRUE)
		if (nzchar(unenc)) add(unenc, NA_character_, NA_character_)
		cap <- function(g) substr(v, st[k, g], st[k, g] + ln[k, g] - 1L) # 1 charset, 2 encoding, 3 text
		add(cap(3L), tolower(cap(2L)), tolower(cap(1L)))
		prev <- m[k] + attr(m, "match.length")[k]
	}
	tail <- substr(v, prev, nchar(v))
	if (nzchar(tail)) add(tail, NA_character_, NA_character_)
	# Whitespace between two encoded words is dropped.
	enc <- vapply(words, function(w) w$enc, "")
	txt <- vapply(words, function(w) w$text, "")
	drop <- integer()
	for (i in seq_along(words)) {
		if (i > 2L && !is.na(enc[i]) && !is.na(enc[i - 2L]) && .is_space(txt[i - 1L])) drop <- c(drop, i - 1L)
	}
	if (length(drop)) words <- words[-drop]
	# Decode each word to bytes; collapse runs with the same charset.
	chunks <- list()
	for (w in words) {
		if (is.na(w$enc)) {
			b <- charToRaw(w$text)
		} else if (w$enc == "q") {
			b <- .unhex(gsub("_", " ", w$text, fixed = TRUE))
		} else {
			t <- w$text
			pad <- nchar(t) %% 4L
			if (pad) t <- paste0(t, substr("===", 1L, 4L - pad))
			b <- .b64_decode(t)
			if (is.null(b)) stop(emailclf_error("Base64 decoding error", "emailclf_header_error"))
		}
		last <- length(chunks)
		if (last && identical(chunks[[last]]$cs, w$cs)) {
			chunks[[last]]$b <- c(chunks[[last]]$b, if (is.na(w$cs)) charToRaw(" "), b)
		} else {
			chunks[[last + 1L]] <- list(b = b, cs = w$cs)
		}
	}
	# make_header: decode each chunk strictly; plain parts are us-ascii.
	strs <- character(length(chunks))
	css <- character(length(chunks))
	for (i in seq_along(chunks)) {
		cs <- if (is.na(chunks[[i]]$cs)) "us-ascii" else .charset_name(chunks[[i]]$cs)
		s <- .decode_bytes(chunks[[i]]$b, cs, strict = TRUE)
		if (is.na(s)) {
			return(NA_character_)
		}
		strs[i] <- s
		css[i] <- cs
	}
	# Header._normalize: neighbours with the same charset are joined with a space.
	keep <- c(TRUE, css[-1L] != css[-length(css)])
	grp <- cumsum(keep)
	strs <- vapply(split(strs, grp), paste, "", collapse = " ")
	css <- css[keep]
	# Header.__str__: a space between ASCII and non-ASCII chunks unless one is already there.
	out <- character()
	lastcs <- NA_character_
	lastspace <- FALSE
	plain <- function(cs) is.na(cs) || cs == "us-ascii"
	for (i in seq_along(strs)) {
		s <- strs[i]
		nextcs <- css[i]
		if (length(out)) {
			hasspace <- nzchar(s) && .nonctext(substr(s, 1L, 1L))
			if (!plain(lastcs)) {
				if (plain(nextcs) && !hasspace) {
					out <- c(out, " ")
					nextcs <- NA_character_
				}
			} else if (!plain(nextcs) && !lastspace) {
				out <- c(out, " ")
			}
		}
		lastspace <- nzchar(s) && .nonctext(substr(s, nchar(s), nchar(s)))
		lastcs <- nextcs
		out <- c(out, s)
	}
	paste(out, collapse = "")
}

.decode <- function(value) {
	if (is.na(value) || !nzchar(value)) {
		return("")
	}
	value <- gsub("[\r\n]", "", value)
	s <- .decode_rfc2047(value)
	if (is.na(s)) value else s
}

# Visible text of a body that holds HTML (tags or entities); other text is returned unchanged.
# With tags, a space goes before every tag so words in neighbouring cells or lines do not join.
# With entities only, "<" is escaped first so plain "<name@site.com>" is not taken for a tag.
# If the parser fails, the text is kept as it is.
# WARNING: Pass raw bytes to read_html(): a character string that looks like a URL or a file path
#          is fetched or opened instead of parsed.
# force = TRUE: the text came from a text/html part, so it is parsed even without a known tag.
.html_text <- function(text, force = FALSE) {
	tags <- force | grepl(HTML_TAG_PATTERN, text, ignore.case = TRUE, perl = TRUE)
	is_html <- tags | grepl(HTML_ENTITY_PATTERN, text, ignore.case = TRUE, perl = TRUE)
	for (k in which(is_html)) {
		src <- if (tags[k]) .space_tags(text[k]) else gsub("<", "&lt;", text[k], fixed = TRUE)
		out <- .visible_text(src)
		if (is.null(out)) out <- .visible_text(.drop_broken_tags(src))
		if (!is.null(out)) text[k] <- out
	}
	text
}

.visible_text <- function(src) {
	tryCatch(
		{
			doc <- xml2::read_html(charToRaw(enc2utf8(src)), encoding = "UTF-8",
				options = c("RECOVER", "NOERROR", "NOWARNING", "NONET", "NOBLANKS"))
			xml2::xml_remove(xml2::xml_find_all(doc, "//script | //style | //head | //noscript | //comment()"))
			.flatten_tables(doc)
			xml2::xml_text(doc)
		},
		error = function(e) NULL
	)
}

# Each table becomes one line (see TABLE_ROW_SEP). Inner tables go first, so a nested table
# ends up inside its outer cell.
.flatten_tables <- function(doc) {
	tables <- xml2::xml_find_all(doc, "//table")
	if (!length(tables)) {
		return(invisible(NULL))
	}
	depth <- lengths(xml2::xml_find_all(tables, "ancestor::table", flatten = FALSE))
	for (tbl in tables[order(-depth)]) {
		rows <- lapply(xml2::xml_find_all(tbl, "./tr | ./thead/tr | ./tbody/tr | ./tfoot/tr"), function(tr) {
			cells <- .collapse(xml2::xml_text(xml2::xml_find_all(tr, "./td | ./th")))
			cells[nzchar(cells)]
		})
		rows <- rows[lengths(rows) > 0L]
		line <- if (any(lengths(rows) > 1L)) {
			paste(vapply(rows, paste, "", collapse = TABLE_CELL_SEP), collapse = TABLE_ROW_SEP)
		} else {
			paste(unlist(rows), collapse = " ")
		}
		# xml_text<- only replaces the first text child, so the children are removed first
		xml2::xml_remove(xml2::xml_contents(tbl))
		xml2::xml_text(tbl) <- paste0(" ", line, " ")
	}
	invisible(NULL)
}

# A space between adjacent tags and around block tags, so elements and blocks do not run together
# ("11 Aug</span><span>15:46"). Inline tags next to text get none: "link</a>, and" stays
# "link, and" and "S<b>GD</b>" stays "SGD" (as in investigate1/dbs_body_text.R).
.space_tags <- function(text) {
	s <- gsub(">(?=<)", "> ", text, perl = TRUE)
	gsub(BLOCK_TAG_PATTERN, " \\1 ", s, ignore.case = TRUE, perl = TRUE)
}

# Final body text: visible text only, no HTML tags, one line, web addresses without query.
.body_text <- function(text, html = FALSE) {
	s <- .html_text(text, force = html)
	s <- gsub(HTML_ANY_TAG_PATTERN, " ", s, ignore.case = TRUE, perl = TRUE)
	gsub(URL_QUERY_PATTERN, "\\1", .collapse(s), perl = TRUE)
}

# libxml2 fails ("Memory allocation failed") when the text ends inside a tag, e.g. after an
# attribute whose closing quote is missing (seen in tracking-pixel <img src="... /> tags).
# Tags with unpaired quotes and an unfinished tag at the very end are dropped before a retry.
.drop_broken_tags <- function(src) {
	m <- gregexpr("<[!/]?[A-Za-z][^<>]*>", src, perl = TRUE)
	t <- regmatches(src, m)[[1L]]
	odd <- function(q) lengths(regmatches(t, gregexpr(q, t, fixed = TRUE))) %% 2L == 1L
	regmatches(src, m)[[1L]] <- ifelse(odd("\"") | odd("'"), " ", t)
	sub("<[^<>]*$", "", src, perl = TRUE)
}
# Whole text: invisible format characters (soft hyphen, zero-width space/joiner, BOM) are removed,
# as they sit inside words; every run of whitespace or control characters (tabs, line breaks,
# no-break spaces) becomes one space; ends are trimmed.
.collapse <- function(text) {
	s <- gsub("(*UCP)\\p{Cf}+", "", text, perl = TRUE)
	s <- gsub("(*UCP)[\\s\\p{Cc}]+", " ", s, perl = TRUE)
	gsub("^ | $", "", s)
}

# One CSV row as Python csv.reader(skipinitialspace=True) reads it.
.csv_row <- function(s) {
	if (!grepl("\"", s, fixed = TRUE)) {
		return(sub("^ +", "", strsplit(s, ",", fixed = TRUE)[[1]]))
	}
	f <- strsplit(s, "", fixed = TRUE)[[1]]
	fields <- character()
	cur <- character()
	state <- "start"
	for (ch in f) {
		if (state == "start") {
			if (ch == " ") next
			if (ch == "\"") {
				state <- "quoted"
				next
			}
			state <- "plain"
		}
		if (state == "quoted") {
			if (ch == "\"") state <- "quote_in_quoted" else cur <- c(cur, ch)
		} else if (state == "quote_in_quoted") {
			if (ch == "\"") {
				cur <- c(cur, ch)
				state <- "quoted"
			} else if (ch == ",") {
				fields <- c(fields, paste(cur, collapse = ""))
				cur <- character()
				state <- "start"
			} else {
				cur <- c(cur, ch)
				state <- "plain"
			}
		} else if (ch == ",") {
			fields <- c(fields, paste(cur, collapse = ""))
			cur <- character()
			state <- "start"
		} else {
			cur <- c(cur, ch)
		}
	}
	c(fields, paste(cur, collapse = ""))
}

# User labels only; with system = TRUE, Gmail's own labels (Inbox, Bin, Category ...) are kept too.
parse_gmail_labels <- function(value, system = FALSE) {
	if (is.na(value) || !nzchar(value)) {
		return(character())
	}
	x <- .py_strip(.csv_row(.decode(value)))
	x[nzchar(x) & (system | !.is_system_label(x))]
}

# ---------------- MIME ----------------
# Header lines as compat32 parses them: list(names = lower-case names, values = raw values),
# plus the body lines. A line that is not a header ends the header block.
.parse_part <- function(lines) {
	n <- length(lines)
	if (!n) {
		return(list(names = character(), values = character(), body = character()))
	}
	is_cont <- startsWith(lines, " ") | startsWith(lines, "\t")
	is_head <- grepl("^[!-9;-~]*:", lines, useBytes = TRUE)
	end <- n + 1L
	body_start <- n + 1L
	for (i in seq_len(n)) {
		if (!nzchar(lines[i])) {
			end <- i
			body_start <- i + 1L
			break
		}
		# A continuation line with no header before it is dropped, as Python does.
		if (!(is_head[i] || is_cont[i])) {
			end <- i
			body_start <- i
			break
		}
	}
	hl <- lines[seq_len(end - 1L)]
	starts <- which(!(startsWith(hl, " ") | startsWith(hl, "\t")))
	names <- character(length(starts))
	values <- character(length(starts))
	for (k in seq_along(starts)) {
		a <- starts[k]
		b <- if (k < length(starts)) starts[k + 1L] - 1L else length(hl)
		colon <- regexpr(":", hl[a], fixed = TRUE, useBytes = TRUE)
		names[k] <- tolower(.ascii(substr(hl[a], 1L, colon - 1L)))
		# Python compat32: join first-line remainder and continuation lines, then strip leading
		# whitespace and newlines, so a value that starts on a folded line has no leading space.
		joined <- paste(c(substring(hl[a], colon + 1L), if (b > a) hl[(a + 1L):b]), collapse = "\n")
		values[k] <- sub("^[ \t\r\n]+", "", joined, useBytes = TRUE)
	}
	list(names = names, values = values, body = if (body_start <= n) lines[body_start:n] else character())
}

.header <- function(part, name) {
	i <- match(name, part$names)
	if (is.na(i)) NA_character_ else part$values[i]
}

# Python email.message._parseparam + unquote: list of c(name, value) params after the type.
.params <- function(value) {
	s <- paste0(";", .ascii(value))
	out <- list()
	while (startsWith(s, ";")) {
		s <- substring(s, 2L)
		semis <- gregexpr(";", s, fixed = TRUE)[[1]]
		end <- nchar(s) + 1L
		for (e in semis[semis > 1L]) {
			pre <- substr(s, 1L, e - 1L)
			nq <- lengths(regmatches(pre, gregexpr("\"", pre, fixed = TRUE))) - lengths(regmatches(pre, gregexpr("\\\"", pre, fixed = TRUE)))
			if (nq %% 2L == 0L) {
				end <- e
				break
			}
		}
		f <- substr(s, 1L, end - 1L)
		eq <- regexpr("=", f, fixed = TRUE)
		if (eq > 0L) {
			out[[length(out) + 1L]] <- c(tolower(trimws(substr(f, 1L, eq - 1L))), trimws(substring(f, eq + 1L)))
		} else {
			out[[length(out) + 1L]] <- c(tolower(trimws(f)), "")
		}
		s <- substring(s, end)
	}
	out[-1L]
}

.unquote <- function(v) {
	if (nchar(v) > 1L && startsWith(v, "\"") && endsWith(v, "\"")) {
		return(gsub("\\\\(.)", "\\1", substr(v, 2L, nchar(v) - 1L)))
	}
	if (nchar(v) > 1L && startsWith(v, "<") && endsWith(v, ">")) {
		return(substr(v, 2L, nchar(v) - 1L))
	}
	v
}

# Value of parameter `name` (RFC 2231 forms name*, name*0, name*0* collapsed), or NA.
.param <- function(value, name) {
	if (is.na(value)) {
		return(NA_character_)
	}
	ps <- .params(value)
	keys <- vapply(ps, `[`, "", 1L)
	hit <- which(keys == name)
	if (length(hit)) {
		return(.unquote(ps[[hit[1L]]][2L]))
	}
	hit <- which(startsWith(keys, paste0(name, "*")))
	if (!length(hit)) {
		return(NA_character_)
	}
	v <- paste(vapply(ps[hit], function(p) .unquote(p[2L]), ""), collapse = "")
	sub("^[^']*'[^']*'", "", v)
}

.content_type <- function(part, default = "text/plain") {
	v <- .header(part, "content-type")
	if (is.na(v)) {
		return(default)
	}
	ct <- tolower(trimws(sub(";.*$", "", .ascii(v))))
	if (lengths(regmatches(ct, gregexpr("/", ct, fixed = TRUE))) != 1L) "text/plain" else ct
}

.has_filename <- function(part) {
	f <- .param(.header(part, "content-disposition"), "filename")
	if (is.na(f)) f <- .param(.header(part, "content-type"), "name")
	!is.na(f) && nzchar(trimws(f))
}

# Body lines split into the parts of a multipart body (preamble and epilogue dropped).
.split_multipart <- function(body, boundary) {
	sep <- paste0("--", boundary)
	hit <- startsWith(body, sep)
	rest <- substring(body[hit], nchar(sep) + 1L)
	is_close <- startsWith(rest, "--") & grepl("^--[ \t]*$", rest)
	is_sep <- grepl("^[ \t]*$", rest)
	idx <- which(hit)
	marks <- idx[is_sep | is_close]
	kinds <- ifelse(is_close[is_sep | is_close], "close", "sep")
	parts <- list()
	for (k in seq_along(marks)) {
		if (kinds[k] == "close") break
		a <- marks[k] + 1L
		b <- if (k < length(marks)) marks[k + 1L] - 1L else length(body)
		parts[[length(parts) + 1L]] <- if (b >= a) body[a:b] else character()
	}
	parts
}

# First text/plain part without a filename, walking parts depth-first like Message.walk().
# First non-attachment part of type `want` (depth first); delivery reports count as text/plain.
.find_part <- function(part, want = "text/plain", default_type = "text/plain") {
	ct <- .content_type(part, default_type)
	main <- sub("/.*$", "", ct)
	if (main == "multipart") {
		boundary <- .param(.header(part, "content-type"), "boundary")
		if (!is.na(boundary)) {
			child_default <- if (ct == "multipart/digest") "message/rfc822" else "text/plain"
			for (sub_lines in .split_multipart(part$body, boundary)) {
				hit <- .find_part(.parse_part(sub_lines), want, child_default)
				if (!is.null(hit)) {
					return(hit)
				}
			}
			return(NULL)
		}
	} else if (main == "message") {
		if (ct == "message/delivery-status" && want == "text/plain") {
			blocks <- split(part$body, cumsum(!nzchar(part$body)))
			for (b in blocks) {
				b <- b[nzchar(b)]
				if (length(b)) {
					return(list(part = .parse_part(c(b, "")), type = "text/plain"))
				}
			}
			return(NULL)
		}
		return(.find_part(.parse_part(part$body), want))
	}
	if (ct == want && !.has_filename(part)) list(part = part, type = ct) else NULL
}

# Message.get_payload(decode=True) for a non-multipart part, as raw bytes.
.payload_bytes <- function(part) {
	text <- paste(part$body, collapse = "\n")
	cte <- tolower(trimws(.ascii(.header(part, "content-transfer-encoding"))))
	if (is.na(cte)) cte <- ""
	if (cte == "quoted-printable") {
		return(.unhex(gsub("=\n", "", text, fixed = TRUE)))
	}
	if (cte == "base64") {
		b <- .b64_decode(gsub("\n", "", text, fixed = TRUE), need_padding = FALSE)
		return(if (is.null(b)) charToRaw(text) else b)
	}
	b <- .unlabelled_base64(part$body)
	if (is.null(b)) charToRaw(text) else b
}

# Decoded bytes of a body that is base64 although no header says so; NULL unless the body is
# only base64 lines and decodes to valid UTF-8 text that is mostly printable.
# GOTCHA: body lines may hold raw non-UTF-8 bytes; nchar() and character-mode regex fail on them
#         (this once dropped 1,277 emails), so lines are checked byte-wise before anything else.
.unlabelled_base64 <- function(lines) {
	lines <- lines[grepl("[^ \t]", lines, useBytes = TRUE)]
	if (!length(lines) || !all(grepl(BASE64_LINE_PATTERN, lines, useBytes = TRUE))) {
		return(NULL)
	}
	data <- gsub("[ \t]", "", paste(lines, collapse = ""), useBytes = TRUE)
	if (nchar(data, type = "bytes") < BASE64_MIN_CHARS || nchar(data, type = "bytes") %% 4L) {
		return(NULL)
	}
	b <- .b64_decode(data)
	if (is.null(b) || !length(b) || any(b == as.raw(0L))) {
		return(NULL)
	}
	s <- rawToChar(b)
	if (!validUTF8(s)) {
		return(NULL)
	}
	u <- utf8ToInt(s)
	if (mean(u >= 32L | u %in% c(9L, 10L, 13L)) < BASE64_MIN_PRINTABLE) NULL else b
}

# Visible text of the text/html part (header, message and footer, as a reader sees it); the
# text/plain part only when there is no HTML part or it has no visible text. Many senders put
# a shortened or empty text/plain part next to the full HTML (as in investigate1/email_all_text.R).
# TRUE for mail sent by a system: a mailing-list or bulk header, Auto-Submitted other than "no",
# Precedence bulk/list/junk, or a sender address such as noreply@ or alerts@.
.is_automated <- function(msg, from) {
	h <- vapply(AUTOMATED_HEADERS, function(n) .header(msg, n), "")
	if (any(!is.na(h) & nzchar(trimws(h)))) {
		return(TRUE)
	}
	auto <- tolower(trimws(.ascii(.header(msg, "auto-submitted"))))
	prec <- tolower(trimws(.ascii(.header(msg, "precedence"))))
	if ((!is.na(auto) && nzchar(auto) && auto != "no") || (!is.na(prec) && prec %in% c("bulk", "list", "junk"))) {
		return(TRUE)
	}
	local <- sub("@.*$", "", tolower(parse_addr(from)[2L]))
	grepl(AUTOMATED_SENDER_PATTERN, local, perl = TRUE)
}

.plain_text <- function(msg) {
	s <- .body_text(.part_text(.find_part(msg, "text/html")), html = TRUE)
	if (!nzchar(s)) s <- .body_text(.part_text(.find_part(msg, "text/plain")))
	s
}

.part_text <- function(hit) {
	if (is.null(hit)) {
		return("")
	}
	cs <- .param(.header(hit$part, "content-type"), "charset")
	cs <- if (is.na(cs) || grepl("[^ -~]", cs)) "utf-8" else tolower(cs)
	s <- .decode_bytes(.payload_bytes(hit$part), cs)
	if (is.na(s)) s <- .decode_bytes(.payload_bytes(hit$part), "utf-8")
	if (is.na(s)) "" else s
}

# One parsed message (lines after the From_ line) to an Email row, an unlabelled message's id
# (list element "excluded"), or a skip reason.
# NOTE: Unlabelled mail is dropped from the headers alone, before its body text is extracted.
.message_to_email <- function(lines, account, fallback_id) {
	tryCatch(
		{
			msg <- .parse_part(lines)
			vals <- vapply(EMAIL_HEADERS, function(h) .header(msg, h), "")
			if (any(grepl("[\x80-\xff]", vals[!is.na(vals)], useBytes = TRUE))) {
				return(list(skip = "AttributeError"))
			}
			id <- .decode(vals[["message-id"]])
			id <- if (nzchar(id)) id else fallback_id
			labels <- parse_gmail_labels(vals[["x-gmail-labels"]])
			if (!nzchar(primary_label(labels))) {
				return(list(excluded = id))
			}
			list(email = new_emails(
				account = account,
				msg_id = id,
				sender = .decode(vals[["from"]]),
				subject = .decode(vals[["subject"]]),
				body = .plain_text(msg),
				list_id = .decode(vals[["list-id"]]),
				labels = list(labels),
				all_labels = list(parse_gmail_labels(vals[["x-gmail-labels"]], system = TRUE)),
				date = .decode(vals[["date"]]),
				automated = .is_automated(msg, .decode(vals[["from"]]))
			))
		},
		emailclf_header_error = function(e) list(skip = "HeaderParseError"),
		error = function(e) list(skip = paste0("Error: ", conditionMessage(e)))
	)
}

# Labelled emails in a Takeout mbox. Unreadable messages are logged and listed in attr "skipped";
# the ids of unlabelled ones are in attr "excluded".
read_mbox <- function(path, account) {
	guard_note_read(path)
	con <- file(path, open = "rb")
	on.exit(close(con))
	rows <- list()
	skipped <- character()
	excluded <- character()
	key <- -1L
	cur <- NULL
	flush_msg <- function() {
		if (is.null(cur)) {
			return(invisible())
		}
		r <- .message_to_email(cur, account, sprintf("%s:%d", basename(path), key))
		if (!is.null(r$excluded)) {
			excluded <<- c(excluded, r$excluded)
		} else if (is.null(r$email)) {
			log_info(sprintf("Skipping unreadable message %d: %s", key, r$skip), level = "WARNING")
			skipped <<- c(skipped, sprintf("%d: %s", key, sub(":.*$", "", r$skip)))
		} else {
			rows[[length(rows) + 1L]] <<- r$email
		}
	}
	repeat {
		chunk <- readLines(con, n = READ_CHUNK, warn = FALSE, encoding = "bytes", skipNul = TRUE)
		if (!length(chunk)) break
		starts <- which(startsWith(chunk, "From "))
		bounds <- c(starts, length(chunk) + 1L)
		if (!length(starts) || starts[1L] > 1L) {
			pre <- chunk[seq_len((if (length(starts)) starts[1L] else length(chunk) + 1L) - 1L)]
			if (!is.null(cur)) cur <- c(cur, pre)
		}
		for (k in seq_along(starts)) {
			flush_msg()
			key <- key + 1L
			a <- starts[k] + 1L
			b <- bounds[k + 1L] - 1L
			cur <- if (b >= a) chunk[a:b] else character()
		}
	}
	flush_msg()
	emails <- if (length(rows)) do.call(rbind, rows) else new_emails()
	attr(emails, "skipped") <- skipped
	attr(emails, "excluded") <- excluded
	emails
}
