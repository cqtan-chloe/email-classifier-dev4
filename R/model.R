# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: R port of emailclf/model.py. Two stages. (1) top-level label: TF-IDF + logistic
#       regression, or (with use_rules) the sender rule when the sender is consistent. (2) sub-label: per-account
#       lookup by sender address, then domain; otherwise suggest a new sender sub-label.
#       A sender that uses several sub-labels (e.g. Grab receipts) gets its
#       sub-label from a second text model, limited to that sender's sub-labels.
# NOTE: Top-level labels are learned across both accounts; sub-labels are per account
#       (e.g. DBS sub-labels exist only in the account linked to DBS).
# NOTE: Sender rules are always learned (m$rules, saved with the model) but applied only when
#       classifier_predict(use_rules = TRUE); by default every top-level label comes from the
#       text model, and source is "model".
# GOTCHA: Sender rules must be learned from training data only, never the test split,
#         or evaluation accuracy is inflated.
# NOTE: tfidf_*() follow scikit-learn TfidfVectorizer(sublinear_tf=True, ngram_range=(1, 2),
#       token_pattern=WORD_PATTERN, lowercase=True, min_df=MIN_DF): smooth idf ln((1+n)/(1+df))+1,
#       rows L2-normed; but single sender/domain/list tokens are kept below MIN_DF.
# WARNING: Whole email bodies give ~800k terms on the real mail, 75% of them in one email; without
#          MIN_DF the top model (terms x 34 labels) needs > 5 GB in L-BFGS-B and the run fails.
# NOTE: lr_fit() minimises the same objective as scikit-learn LogisticRegression(lbfgs, L2):
#       sum(w_i * loss_i)/sum(w) + ||W||^2/(2*C*sum(w)), intercept unpenalised; binary uses one
#       sigmoid, more classes a softmax. stats::optim L-BFGS-B with scipy's tolerances
#       (pgtol = 1e-4, factr = 64), so probabilities agree with Python to about 1e-3.
# GOTCHA: Ties keep Python's order: majority = first-seen value, classes sorted with method =
#         "radix" (code point order). Python picks among a sender's tied sub-label choices in
#         set order, which varies between runs; R takes the first in sorted order.
# ===========================================

RULE_MIN_COUNT <- 3L
RULE_MIN_SHARE <- 0.9
# A top label "uses sender sub-labels" when most of its messages have one.
SUB_USE_SHARE <- 0.5
# Keeps "@", "." and "-" inside tokens so prefixed sender tokens stay whole.
WORD_PATTERN <- "(*UCP)[\\w@.\\-]{2,}"
LR_C <- 30
LR_MAX_ITER <- 3000L
# Terms in fewer training emails are dropped (sender, domain and list tokens are always kept).
MIN_DF <- 2L
KEEP_TOKEN_PATTERN <- "^z(addr|dom|domp|list)_[^ ]*$"
KEY_SEP <- "\x1f"

features <- function(emails) {
	# Sender tokens are prefixed so they never collide with words in the subject.
	dom <- emails$domain
	list_tok <- ifelse(nzchar(emails$list_id), paste0("zlist_", gsub("^[<>]+|[<>]+$", "", emails$list_id)), "")
	# strsplit() drops a trailing empty piece that Python's split() keeps ("x.com." -> x, com, ""),
	# so it is put back before the last piece is dropped.
	pieces <- strsplit(dom, ".", fixed = TRUE)
	trail <- endsWith(dom, ".")
	pieces[trail] <- lapply(pieces[trail], c, "")
	domp <- vapply(pieces, function(p) {
		p <- p[-length(p)]
		p <- p[nzchar(p)]
		# paste0() on an empty vector still returns "zdomp_"; Python adds no token.
		if (length(p)) paste(paste0("zdomp_", p), collapse = " ") else ""
	}, "")
	# Same string as Python's " ".join([...]): no separator for an empty list of domain parts.
	head <- paste(paste0("zaddr_", emails$address), paste0("zdom_", dom), list_tok)
	head <- ifelse(nzchar(domp), paste(head, domp), head)
	paste(head, emails$display_name, emails$subject, emails$subject, emails$body)
}

.terms <- function(docs) {
	toks <- regmatches(tolower(docs), gregexpr(WORD_PATTERN, tolower(docs), perl = TRUE))
	lapply(toks, function(t) if (length(t) > 1L) c(t, paste(t[-length(t)], t[-1L])) else t)
}

.tfidf_matrix <- function(terms, vocab, idf) {
	j <- lapply(terms, match, vocab)
	i <- rep(seq_along(terms), lengths(j))
	j <- unlist(j)
	ok <- !is.na(j)
	x <- Matrix::sparseMatrix(i = i[ok], j = j[ok], x = 1, dims = c(length(terms), length(vocab)))
	x@x <- (1 + log(x@x)) * idf[rep(seq_along(vocab), diff(x@p))]
	norm <- sqrt(Matrix::rowSums(x^2))
	norm[norm == 0] <- 1
	Matrix::Diagonal(x = 1 / norm) %*% x
}

# Like TfidfVectorizer(min_df = min_df), except single sender/domain/list tokens are kept even when
# rare: one training email from a sender is enough to recognise that sender's other mail.
tfidf_fit <- function(docs, min_df = MIN_DF) {
	terms <- .terms(docs)
	vocab <- unique(unlist(terms))
	df <- tabulate(match(unlist(lapply(terms, unique)), vocab), length(vocab))
	keep <- df >= min_df | grepl(KEEP_TOKEN_PATTERN, vocab)
	vocab <- vocab[keep]
	idf <- log((1 + length(docs)) / (1 + df[keep])) + 1
	list(vocab = vocab, idf = idf, x = .tfidf_matrix(terms, vocab, idf))
}

tfidf_transform <- function(vec, docs) .tfidf_matrix(.terms(docs), vec$vocab, vec$idf)

.log1pexp <- function(z) ifelse(z > 0, z + log1p(exp(-z)), log1p(exp(z)))

lr_fit <- function(x, y, balanced = FALSE, C = LR_C) {
	classes <- sort(unique(y), method = "radix")
	k <- length(classes)
	n <- nrow(x)
	d <- ncol(x)
	yi <- match(y, classes)
	sw <- if (balanced) (n / (k * tabulate(yi, k)))[yi] else rep(1, n)
	s <- sum(sw)
	reg <- 1 / (C * s)
	# Last point evaluated: optim calls fn and gr at the same point, so the products are reused.
	cache <- new.env() # nolint: object_usage_linter. Used inside the eval_at closures below.
	if (k == 2L) {
		t <- as.numeric(yi == 2L)
		eval_at <- function(p) {
			if (!identical(cache$p, p)) {
				z <- as.vector(x %*% p[seq_len(d)]) + p[d + 1L]
				cache$p <- p
				cache$z <- z
			}
			cache$z
		}
		fn <- function(p) sum(sw * (.log1pexp(eval_at(p)) - t * eval_at(p))) / s + reg * sum(p[seq_len(d)]^2) / 2
		gr <- function(p) {
			r <- sw * (stats::plogis(eval_at(p)) - t) / s
			c(as.vector(Matrix::crossprod(x, r)) + reg * p[seq_len(d)], sum(r))
		}
		npar <- d + 1L
	} else {
		ymat <- as.matrix(Matrix::sparseMatrix(i = seq_len(n), j = yi, x = 1, dims = c(n, k)))
		eval_at <- function(p) {
			if (!identical(cache$p, p)) {
				w <- matrix(p[seq_len(d * k)], d, k)
				z <- as.matrix(x %*% w) + rep(p[d * k + seq_len(k)], each = n)
				zmax <- apply(z, 1L, max)
				lse <- zmax + log(rowSums(exp(z - zmax)))
				cache$p <- p
				cache$z <- z
				cache$lse <- lse
			}
			cache
		}
		fn <- function(p) {
			e <- eval_at(p)
			sum(sw * (e$lse - e$z[cbind(seq_len(n), yi)])) / s + reg * sum(p[seq_len(d * k)]^2) / 2
		}
		gr <- function(p) {
			e <- eval_at(p)
			r <- sw * (exp(e$z - e$lse) - ymat) / s
			c(as.vector(as.matrix(Matrix::crossprod(x, r))) + reg * p[seq_len(d * k)], colSums(r))
		}
		npar <- (d + 1L) * k
	}
	opt <- stats::optim(rep(0, npar), fn, gr, method = "L-BFGS-B", control = list(maxit = LR_MAX_ITER, factr = 64, pgtol = 1e-4, lmm = 10L))
	list(classes = classes, binary = k == 2L, par = opt$par, d = d, converged = opt$convergence == 0L)
}

lr_predict_proba <- function(m, x) {
	d <- m$d
	if (m$binary) {
		p <- stats::plogis(as.vector(x %*% m$par[seq_len(d)]) + m$par[d + 1L])
		return(cbind(1 - p, p))
	}
	k <- length(m$classes)
	z <- as.matrix(x %*% matrix(m$par[seq_len(d * k)], d, k)) + rep(m$par[d * k + seq_len(k)], each = nrow(x))
	z <- exp(z - apply(z, 1L, max))
	z / rowSums(z)
}

# Most common value per key (first seen wins ties, as Counter.most_common): data.frame
# key, value, share, n.
.majority <- function(key, value) {
	pair <- paste(key, value, sep = KEY_SEP)
	up <- unique(pair)
	first <- match(up, pair)
	cnt <- tabulate(match(pair, up), length(up))
	k <- key[first]
	tot <- tabulate(match(key, unique(key)), length(unique(key)))[match(k, unique(key))]
	o <- order(k, -cnt, first, method = "radix")
	best <- o[!duplicated(k[o])]
	data.frame(key = k[best], value = value[first][best], share = cnt[best] / tot[best], n = tot[best], stringsAsFactors = FALSE)
}

.key <- function(...) paste(..., sep = KEY_SEP)

classifier_fit <- function(emails) {
	emails <- email_fields(emails)
	lab <- vapply(emails$labels, primary_label, "")
	keep <- nzchar(lab)
	if (!any(keep)) stop(emailclf_error("No labelled emails to train on", "emailclf_value_error"))
	data <- emails[keep, , drop = FALSE]
	sl <- split_label(lab[keep])
	tops <- sl$top
	subs <- sl$sub
	has_addr <- nzchar(data$address)
	has_dom <- nzchar(data$domain)

	m <- list()
	bs <- .majority(data$address[has_addr], tops[has_addr])
	ok <- bs$n >= RULE_MIN_COUNT & bs$share >= RULE_MIN_SHARE
	m$rules <- stats::setNames(bs$value[ok], bs$key[ok])
	addr_key <- .key(data$account, tops, data$address)
	dom_key <- .key(data$account, tops, data$domain)
	am <- .majority(addr_key[has_addr], subs[has_addr])
	m$sub_by_addr <- stats::setNames(am$value, am$key)
	dm <- .majority(dom_key[has_dom], subs[has_dom])
	m$sub_by_dom <- stats::setNames(dm$value, dm$key)
	choices <- tapply(subs[has_addr], addr_key[has_addr], function(v) sort(unique(v), method = "radix"), simplify = FALSE)
	m$sub_choices <- choices[lengths(choices) > 1L]
	share_sub <- tapply(nzchar(subs), tops, mean)
	m$sub_tops <- names(share_sub)[share_sub >= SUB_USE_SHARE]

	m$vec <- tfidf_fit(features(data))
	x <- m$vec$x
	# Logistic regression needs two classes; with one, every prediction is that class.
	m$single_top <- if (length(unique(tops)) == 1L) tops[1L] else NA_character_
	if (is.na(m$single_top)) m$clf <- lr_fit(x, tops, balanced = TRUE)
	rows <- which(addr_key %in% names(m$sub_choices) & has_addr)
	m$sub_model <- length(unique(subs[rows])) > 1L
	# Only the columns its rows use: other weights would end at 0 anyway (their gradient is just the
	# L2 term), and fitting them all needs memory for classes x the whole vocabulary.
	if (m$sub_model) {
		m$sub_cols <- which(Matrix::colSums(x[rows, , drop = FALSE] != 0) > 0)
		m$sub_clf <- lr_fit(x[rows, m$sub_cols, drop = FALSE], subs[rows])
	}
	m
}

# list(classes, scores, sources). Sender-rule emails score 1 for their rule.
classifier_top_scores <- function(m, emails, x, use_rules = FALSE) {
	classes <- if (!is.na(m$single_top)) m$single_top else m$clf$classes
	scores <- matrix(0, nrow(emails), length(classes))
	sources <- rep("model", nrow(emails))
	if (!nrow(emails)) {
		return(list(classes = classes, scores = scores, sources = sources))
	}
	rule <- m$rules[match(emails$address, names(m$rules))]
	is_rule <- use_rules & !is.na(rule) & nzchar(emails$address)
	scores[cbind(which(is_rule), match(rule[is_rule], classes))] <- 1 # rule tops come from training
	sources[is_rule] <- "rule"
	need <- which(!is_rule)
	if (!is.na(m$single_top)) {
		scores[need, 1L] <- 1
	} else if (length(need)) {
		scores[need, ] <- lr_predict_proba(m$clf, x[need, , drop = FALSE])
	}
	list(classes = classes, scores = scores, sources = sources)
}

# data.frame label, top, confidence, source, new_sub (one row per email, in order).
# `x`: the emails' TF-IDF rows when already built, e.g. m$vec$x for the training emails (in the
# order classifier_fit() saw them); splitting long bodies into words is the slowest step.
# use_rules: apply the sender rules (m$rules) to the top-level label; off by default.
classifier_predict <- function(m, emails, x = NULL, use_rules = FALSE) {
	if (!nrow(emails)) {
		return(data.frame(label = character(), top = character(), confidence = numeric(), source = character(), new_sub = logical()))
	}
	emails <- email_fields(emails)
	if (is.null(x)) {
		x <- tfidf_transform(m$vec, features(emails))
	} else if (nrow(x) != nrow(emails)) {
		stop("classifier_predict: x has ", nrow(x), " rows for ", nrow(emails), " emails")
	}
	ts <- classifier_top_scores(m, emails, x, use_rules)
	best <- max.col(ts$scores, ties.method = "first")
	top <- ts$classes[best]
	conf <- ts$scores[cbind(seq_along(best), best)]
	key <- .key(emails$account, top, emails$address)
	sub <- rep("", length(top))
	new <- rep(FALSE, length(top))
	done <- rep(FALSE, length(top))
	multi <- which(key %in% names(m$sub_choices) & nzchar(emails$address))
	if (length(multi) && m$sub_model) {
		p <- lr_predict_proba(m$sub_clf, x[multi, m$sub_cols, drop = FALSE])
		for (r in seq_along(multi)) {
			ch <- m$sub_choices[[key[multi[r]]]]
			pr <- p[r, match(ch, m$sub_clf$classes)]
			pr[is.na(pr)] <- 0
			sub[multi[r]] <- ch[which.max(pr)]
			done[multi[r]] <- TRUE
		}
	}
	by_addr <- m$sub_by_addr[match(key, names(m$sub_by_addr))]
	by_dom <- m$sub_by_dom[match(.key(emails$account, top, emails$domain), names(m$sub_by_dom))]
	found <- ifelse(!is.na(by_addr), by_addr, by_dom)
	use <- !done & !is.na(found)
	sub[use] <- found[use]
	suggest <- !done & is.na(found) & top %in% m$sub_tops & nzchar(emails$display_name)
	sub[suggest] <- gsub(SEP, " ", emails$display_name[suggest], fixed = TRUE)
	new[suggest] <- TRUE
	data.frame(
		label = ifelse(nzchar(sub), paste0(top, SEP, sub), top), top = top, confidence = conf,
		source = ts$sources, new_sub = new, stringsAsFactors = FALSE
	)
}
