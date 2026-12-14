# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: Split from R/main.R; loaded by it. This file: writing the output files (CSV and RDS) and checking every CSV after writing.
# NOTE: isNotExactly_<labelled|todo>_<dt>.csv list the emails whose predicted label is not exact
#       (IS_NOT_EXACTLY_COLS). They hold senders and subjects: owner only, like PRIVATE_* files.
# NOTE: Every CSV is checked after writing (.check_csv_columns); a row with the wrong number of
#       columns is logged as ERROR.
# NOTE: PRIVATE_model_<dt>.rds is classifier_fit()'s list (`m`), PRIVATE_p_<dt>.rds is
#       classifier_predict()'s data.frame for the test emails (`p`). PRIVATE_todo_* (test set) and
#       PRIVATE_labelled_* (training set), .rds and .csv, are the emails with their predictions
#       appended; the training set is predicted by the model trained on it, to see if it recreates
#       the labels. The file names are the owner's choice: keep them.
# GOTCHA: In the .csv copies the labels list columns are one field each in X-Gmail-Labels form
#         (labels joined with ",", each quoted when needed); parse_gmail_labels() reads it back.
# GOTCHA: PRIVATE_*.csv are made for Excel: UTF-8 with a BOM (else non-ASCII text is garbled),
#         line breaks in a field become spaces, and text longer than an Excel cell (32,767 UTF-16
#         units) is cut with EXCEL_CUT_MARK; Excel would spill the rest into other cells. The
#         .rds copies keep every value whole. In R read them with read.csv(fileEncoding = "UTF-8-BOM").
# NOTE: isExactly: predicted_label is the email's primary user label (what the model was trained
#       to give). isIn: it is one of the user labels. completelyWrong: its top-level label is the
#       top level of none of them.
# GOTCHA: The CSV is written like Python's csv module: CRLF line ends, fields quoted only when
#         they hold a comma, quote or line break; confidence with 3 decimals, new_sub True/False.
# ===========================================

EXCEL_CELL_MAX <- 32767L
EXCEL_CUT_MARK <- " [cut to fit an Excel cell; the .rds file has the whole text]"

# Columns of isNotExactly_<labelled|todo>_<dt>.csv: the emails whose predicted label is not exact.
IS_NOT_EXACTLY_COLS <- c("account", "msg_id", "sender", "subject", "labels", "predicted_label", "confidence")
IS_NOT_EXACTLY_LABEL_SEP <- " | "

# Lists the unlabelled emails left out while reading (written as soon as reading ends).
.write_excluded <- function(emails, path) {
	ex <- attr(emails, "excluded")
	ex_path <- .out_path(path, "excluded", "csv")
	guard_note_write(ex_path)
	.write_csv(ex_path, c("account", "msg_id"), list(ex$account, ex$msg_id))
	n_in <- nrow(emails) + nrow(ex)
	log_info(sprintf("Left out %d of %d emails without a user label (listed in %s)", nrow(ex), n_in, basename(ex_path)))
}

.csv_field <- function(x) {
	q <- grepl("[,\"\r\n]", x)
	x[q] <- paste0("\"", gsub("\"", "\"\"", x[q], fixed = TRUE), "\"")
	x
}

# GOTCHA: "\\" becomes "|" in every field (owner's choice): Excel and other readers can treat a
#         backslash before a quote as an escape and shift the columns. The .rds files keep it.
.write_csv <- function(path, header, cols, bom = FALSE) {
	cols <- lapply(cols, function(x) gsub("\\", "|", x, fixed = TRUE))
	rows <- do.call(paste, c(lapply(cols, .csv_field), sep = ","))
	text <- paste0(paste(c(paste(header, collapse = ","), rows), collapse = "\r\n"), "\r\n")
	con <- file(path, open = "wb")
	on.exit(close(con))
	if (bom) writeBin(as.raw(c(0xef, 0xbb, 0xbf)), con)
	writeBin(charToRaw(enc2utf8(text)), con)
	close(con)
	on.exit()
	invisible(.check_csv_columns(path, length(header)))
}

# Logs an ERROR when a row of a written CSV does not have `n` fields; the run continues.
# GOTCHA: Rows are found from the bytes, not with count.fields(): that gives NA for every line of a
#         quoted field that holds a line break (a valid CSV row) and cannot tell it from a quote left
#         open. Here a newline or comma ends a row or field only outside quotes, i.e. after an even
#         number of quote characters ("" inside a field counts twice, so it stays even).
.check_csv_columns <- function(path, n) {
	r <- readBin(path, "raw", file.size(path))
	if (!length(r)) {
		return(0L)
	}
	quotes <- which(r == as.raw(0x22))
	outside <- function(pos) findInterval(pos, quotes) %% 2L == 0L
	ends <- which(r == as.raw(0x0a))
	ends <- ends[outside(ends)]
	if (!length(ends) || ends[length(ends)] < length(r)) ends <- c(ends, length(r) + 1L)
	commas <- which(r == as.raw(0x2c))
	counts <- tabulate(findInterval(commas[outside(commas)], ends) + 1L, length(ends)) + 1L
	bad <- which(counts != n)
	# A quote left open swallows the rest of the file into the last row.
	if (length(quotes) %% 2L) bad <- union(bad, length(counts))
	if (length(bad)) {
		log_info(sprintf(
			"CSV check: %d of %d rows of %s do not have %d columns (first: row %d)",
			length(bad), length(counts), basename(path), n, bad[1L]
		), "ERROR")
	}
	length(bad)
}

# Text that fits one Excel cell: line breaks become spaces; over EXCEL_CELL_MAX UTF-16 units
# (characters beyond U+FFFF, e.g. emoji, count twice) it is cut and marked.
.excel_text <- function(x) {
	x <- gsub("[\r\n]+", " ", x)
	long <- which(nchar(x) > (EXCEL_CELL_MAX - nchar(EXCEL_CUT_MARK)) %/% 2L)
	for (k in long) {
		u <- utf8ToInt(x[k])
		units <- cumsum(1L + (u > 0xFFFFL))
		if (units[length(units)] > EXCEL_CELL_MAX) {
			x[k] <- paste0(intToUtf8(u[units <= EXCEL_CELL_MAX - nchar(EXCEL_CUT_MARK)]), EXCEL_CUT_MARK)
		}
	}
	x
}

# File beside `path` (predictions_<dt>.csv) with the same <dt>: <name>_<dt>.<ext>.
.out_path <- function(path, name, ext) {
	file.path(dirname(path), sub("^predictions_(.*)\\.csv$", sprintf("%s_\\1.%s", name, ext), basename(path)))
}

.private_path <- function(path, name, ext) .out_path(path, paste0("PRIVATE_", name), ext)

.save_rds <- function(x, path) {
	guard_note_write(path)
	saveRDS(x, path)
}

# Not ifelse(): with no rows it returns logical(0), and the column would not be character.
.true_false <- function(x) c("False", "True")[x + 1L]

# Emails with their predictions appended, saved whole (.rds) and as CSV.
.save_with_predictions <- function(emails, p, path, name) {
	out <- emails
	out$predicted_label <- p$label
	out$confidence <- sprintf("%.3f", p$confidence)
	out$source <- p$source
	out$new_sub_label <- .true_false(p$new_sub)
	clean <- lapply(emails$labels, clean_labels)
	i <- seq_along(clean)
	out$isExactly <- .true_false(p$label == vapply(emails$labels, primary_label, "") & lengths(clean) > 0L)
	out$isIn <- .true_false(vapply(i, function(k) p$label[k] %in% clean[[k]], TRUE))
	out$completelyWrong <- .true_false(vapply(i, function(k) !(split_label(p$label[k])$top %in% split_label(clean[[k]])$top), TRUE))
	.save_rds(out, .private_path(path, name, "rds"))
	csv <- .private_path(path, name, "csv")
	guard_note_write(csv)
	cols <- lapply(out, function(col) if (is.list(col)) vapply(col, function(l) paste(.csv_field(l), collapse = ","), "") else col)
	.write_csv(csv, names(out), lapply(cols, .excel_text), bom = TRUE)
	isNotExactly <- out[out$isExactly == "False", IS_NOT_EXACTLY_COLS, drop = FALSE]
	isNotExactly[] <- lapply(isNotExactly, function(col) {
		if (is.list(col)) vapply(col, paste, "", collapse = IS_NOT_EXACTLY_LABEL_SEP) else col
	})
	isNotExactly_path <- .out_path(path, paste0("isNotExactly_", name), "csv")
	guard_note_write(isNotExactly_path)
	.write_csv(isNotExactly_path, names(isNotExactly), lapply(isNotExactly, .excel_text), bom = TRUE)
}
