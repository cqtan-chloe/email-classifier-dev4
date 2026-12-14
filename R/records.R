# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: R port of emailclf/records.py. Emails are a data.frame (one row per email) with list
#       columns `labels` (user labels: what the model learns) and `all_labels` (every Gmail label,
#       system ones such as Inbox, Bin and Category included; R only, for inspection);
#       address, display_name and domain are added by email_fields().
# NOTE: Email holds what classification needs: headers and `body`, the whole text of the first
#       text/plain part with whitespace runs collapsed (the owner asked for whole bodies, not a
#       200-character snippet). Bodies reach disk only in main.R's PRIVATE_* outputs.
# GOTCHA: body is "" for mail whose text is only in HTML (no text/plain part, or an empty one).
# GOTCHA: Gmail ignores dots in addresses; sender keys are lower-cased but dots kept,
#         because other providers do not ignore them.
# GOTCHA: A message may carry several user labels (e.g. parent and child).
#         primary_label() picks the most specific one deterministically.
# GOTCHA: parse_addr() is a line-by-line port of Python 3.14 email.utils.parseaddr (strict
#         mode, AddrlistClass). Its quirks are deliberate: "Just A Name" -> ("", "Just"), two
#         addresses -> ("", ""), comments kept in the name. Change it only together with tests
#         against Python, or sender keys stop matching the Python version.
# GOTCHA: Strings are compared with method = "radix" (C-locale byte order), as Python does;
#         the default R sort follows the locale and would change tie-breaks.
# ===========================================

SEP <- "/"

new_emails <- function(account = character(), msg_id = character(), sender = character(), subject = character(),
	body = character(), list_id = character(), labels = list(), date = character(), all_labels = list(),
	automated = logical()) {
	n <- length(account)
	fill <- function(x) if (length(x) == n) x else rep_len(if (length(x)) x else "", n)
	df <- data.frame(
		account = account, msg_id = fill(msg_id), sender = fill(sender), subject = fill(subject),
		body = fill(body), list_id = fill(list_id), date = fill(date), stringsAsFactors = FALSE
	)
	df$labels <- if (length(labels) == n) labels else rep(list(character()), n)
	df$all_labels <- if (length(all_labels) == n) all_labels else df$labels
	df$automated <- if (length(automated) == n) automated else rep(FALSE, n)
	df
}

.ADDR_SPECIALS <- strsplit("()<>@,:;.\"[]", "", fixed = TRUE)[[1]]
.ADDR_LWS <- c(" ", "\t")
.ADDR_CR <- c("\r", "\n")
.ADDR_ATOMENDS <- c(.ADDR_SPECIALS, .ADDR_LWS, .ADDR_CR)
.ADDR_PHRASEENDS <- setdiff(.ADDR_ATOMENDS, ".")

# Python email._parseaddr.AddrlistClass.getaddrlist: list of c(name, address).
.addr_list <- function(field) {
	f <- strsplit(field, "", fixed = TRUE)[[1]]
	n <- length(f)
	pos <- 1L
	comments <- character()

	getdelimited <- function(begin, ends, allowcomments) {
		if (f[pos] != begin) {
			return("")
		}
		out <- character()
		quoted <- FALSE
		pos <<- pos + 1L
		while (pos <= n) {
			ch <- f[pos]
			if (quoted) {
				out <- c(out, ch)
				quoted <- FALSE
			} else if (ch %in% ends) {
				pos <<- pos + 1L
				break
			} else if (allowcomments && ch == "(") {
				out <- c(out, getcomment())
				next
			} else if (ch == "\\") {
				quoted <- TRUE
			} else {
				out <- c(out, ch)
			}
			pos <<- pos + 1L
		}
		paste(out, collapse = "")
	}
	getquote <- function() getdelimited("\"", c("\"", "\r"), FALSE)
	getcomment <- function() getdelimited("(", c(")", "\r"), TRUE)
	getdomainliteral <- function() paste0("[", getdelimited("[", c("]", "\r"), FALSE), "]")
	getatom <- function(ends = .ADDR_ATOMENDS) {
		start <- pos
		while (pos <= n && !(f[pos] %in% ends)) pos <<- pos + 1L
		paste(f[seq_len(pos - start) + start - 1L], collapse = "")
	}
	gotonext <- function() {
		ws <- character()
		while (pos <= n) {
			ch <- f[pos]
			if (ch %in% c(.ADDR_LWS, "\n", "\r")) {
				if (!(ch %in% c("\n", "\r"))) ws <- c(ws, ch)
				pos <<- pos + 1L
			} else if (ch == "(") {
				comments <<- c(comments, getcomment())
			} else {
				break
			}
		}
		paste(ws, collapse = "")
	}
	getphraselist <- function() {
		pl <- character()
		while (pos <= n) {
			ch <- f[pos]
			if (ch %in% c(.ADDR_LWS, .ADDR_CR)) {
				pos <<- pos + 1L
			} else if (ch == "\"") {
				pl <- c(pl, getquote())
			} else if (ch == "(") {
				comments <<- c(comments, getcomment())
			} else if (ch %in% .ADDR_PHRASEENDS) {
				break
			} else {
				pl <- c(pl, getatom(.ADDR_PHRASEENDS))
			}
		}
		pl
	}
	getdomain <- function() {
		sd <- character()
		while (pos <= n) {
			ch <- f[pos]
			if (ch %in% .ADDR_LWS) {
				pos <<- pos + 1L
			} else if (ch == "(") {
				comments <<- c(comments, getcomment())
			} else if (ch == "[") {
				sd <- c(sd, getdomainliteral())
			} else if (ch == ".") {
				pos <<- pos + 1L
				sd <- c(sd, ".")
			} else if (ch == "@") {
				return("") # bpo-34155: two "@" in a domain
			} else if (ch %in% .ADDR_ATOMENDS) {
				break
			} else {
				sd <- c(sd, getatom())
			}
		}
		paste(sd, collapse = "")
	}
	blank_last <- function(x) length(x) && !nzchar(trimws(x[length(x)]))
	getaddrspec <- function() {
		as <- character()
		gotonext()
		while (pos <= n) {
			keep_ws <- TRUE
			ch <- f[pos]
			if (ch == ".") {
				if (blank_last(as)) as <- as[-length(as)]
				as <- c(as, ".")
				pos <<- pos + 1L
				keep_ws <- FALSE
			} else if (ch == "\"") {
				q <- gsub("\"", "\\\"", gsub("\\", "\\\\", getquote(), fixed = TRUE), fixed = TRUE)
				as <- c(as, paste0("\"", q, "\""))
			} else if (ch %in% .ADDR_ATOMENDS) {
				if (blank_last(as)) as <- as[-length(as)]
				break
			} else {
				as <- c(as, getatom())
			}
			ws <- gotonext()
			if (keep_ws && nzchar(ws)) as <- c(as, ws)
		}
		if (pos > n || f[pos] != "@") {
			return(paste(as, collapse = ""))
		}
		as <- c(as, "@")
		pos <<- pos + 1L
		gotonext()
		dom <- getdomain()
		if (!nzchar(dom)) {
			return("")
		}
		paste0(paste(as, collapse = ""), dom)
	}
	getrouteaddr <- function() {
		expect_route <- FALSE
		pos <<- pos + 1L
		gotonext()
		ad <- ""
		while (pos <= n) {
			if (expect_route) {
				getdomain()
				expect_route <- FALSE
			} else if (f[pos] == ">") {
				pos <<- pos + 1L
				break
			} else if (f[pos] == "@") {
				pos <<- pos + 1L
				expect_route <- TRUE
			} else if (f[pos] == ":") {
				pos <<- pos + 1L
			} else {
				ad <- getaddrspec()
				pos <<- pos + 1L
				break
			}
			gotonext()
		}
		ad
	}
	getaddress <- function() {
		comments <<- character()
		gotonext()
		oldpos <- pos
		pl <- getphraselist()
		gotonext()
		ret <- list()
		if (pos > n) {
			if (length(pl)) ret <- list(c(paste(comments, collapse = " "), pl[1L]))
		} else if (f[pos] %in% c(".", "@")) {
			# Python restores an alias of the same comment list, so comments read so far stay.
			pos <<- oldpos
			spec <- getaddrspec()
			ret <- list(c(paste(comments, collapse = " "), spec))
		} else if (f[pos] == ":") {
			pos <<- pos + 1L
			while (pos <= n) {
				gotonext()
				if (pos <= n && f[pos] == ";") {
					pos <<- pos + 1L
					break
				}
				ret <- c(ret, getaddress())
			}
		} else if (f[pos] == "<") {
			ra <- getrouteaddr()
			name <- paste(pl, collapse = " ")
			if (length(comments)) name <- paste0(name, " (", paste(comments, collapse = " "), ")")
			ret <- list(c(name, ra))
		} else if (length(pl)) {
			ret <- list(c(paste(comments, collapse = " "), pl[1L]))
		} else if (f[pos] %in% .ADDR_SPECIALS) {
			pos <<- pos + 1L
		}
		gotonext()
		if (pos <= n && f[pos] == ",") pos <<- pos + 1L
		ret
	}

	res <- list()
	while (pos <= n) {
		ad <- getaddress()
		res <- c(res, if (length(ad)) ad else list(c("", "")))
	}
	res
}

# Python email.utils._check_parenthesis: balanced parentheses outside quoted names.
.check_parenthesis <- function(s) {
	f <- strsplit(s, "", fixed = TRUE)[[1]]
	# A backslash escapes the next character; escaped characters never count.
	esc <- logical(length(f))
	i <- 1L
	while (i <= length(f)) {
		if (f[i] == "\\") {
			esc[i] <- TRUE
			if (i < length(f)) esc[i + 1L] <- TRUE
			i <- i + 2L
		} else {
			i <- i + 1L
		}
	}
	quotes <- which(f == "\"" & !esc)
	keep <- rep(TRUE, length(f))
	if (length(quotes) >= 2L) {
		pairs <- quotes[seq_len(length(quotes) %/% 2L * 2L)]
		for (k in seq(1L, length(pairs), by = 2L)) keep[pairs[k]:pairs[k + 1L]] <- FALSE
	}
	opens <- 0L
	for (i in which(keep & !esc)) {
		if (f[i] == "(") {
			opens <- opens + 1L
		} else if (f[i] == ")") {
			opens <- opens - 1L
			if (opens < 0L) {
				return(FALSE)
			}
		}
	}
	opens == 0L
}

parse_addr <- function(s) {
	if (!.check_parenthesis(s)) s <- "('', '')"
	addrs <- lapply(.addr_list(s), function(v) if (grepl("[", v[2L], fixed = TRUE)) c("", "") else v)
	if (length(addrs) != 1L) {
		return(c("", ""))
	}
	addrs[[1L]]
}

.py_strip <- function(x) gsub("(*UCP)^\\s+|\\s+$", "", x, perl = TRUE)

# address, display_name and domain for every sender; each distinct sender is parsed once.
email_fields <- function(emails) {
	u <- unique(emails$sender)
	parsed <- vapply(u, function(s) parse_addr(s), character(2L), USE.NAMES = FALSE)
	addr <- tolower(.py_strip(parsed[2L, ]))
	addr[!grepl("@", addr, fixed = TRUE)] <- ""
	name <- .py_strip(parsed[1L, ])
	local <- sub("@.*$", "", addr)
	disp <- ifelse(nzchar(name), name, ifelse(nzchar(addr), local, .py_strip(u)))
	dom <- ifelse(nzchar(addr), sub("^.*@", "", addr), "")
	idx <- match(emails$sender, u)
	emails$address <- addr[idx]
	emails$display_name <- disp[idx]
	emails$domain <- dom[idx]
	emails
}

# User labels without blanks or stray separators at either end.
clean_labels <- function(labels) {
	x <- gsub("^/+|/+$", "", .py_strip(labels))
	unique(x[nzchar(x)])
}

# Most specific user label: deepest path first, then alphabetical for stability.
primary_label <- function(labels) {
	clean <- clean_labels(labels)
	if (!length(clean)) {
		return("")
	}
	depth <- lengths(regmatches(clean, gregexpr(SEP, clean, fixed = TRUE)))
	clean[order(-depth, clean, method = "radix")[1L]]
}

# "80 receipts/Grab/Grab Food" -> c("80 receipts", "Grab/Grab Food").
split_label <- function(label) {
	i <- regexpr(SEP, label, fixed = TRUE)
	top <- ifelse(i > 0L, substr(label, 1L, i - 1L), label)
	sub <- ifelse(i > 0L, substr(label, i + 1L, nchar(label)), "")
	list(top = top, sub = sub)
}
