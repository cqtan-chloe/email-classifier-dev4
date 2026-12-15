# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: Split from R/main.R; loaded by it. This file: run records: session_info_<dt>.json and what goes
#       in it (code version, versions, command line).
# NOTE: session_info_<dt>.json is the first file a run writes, before the guard starts (so it is
#       not in check_for_data_safety_<dt>.json): git commit, R/library/package versions, locale, command line,
#       arguments and the input SHA-256s, which are reused as the guard's "before" hashes.
#       git missing or not a repo gives NA in "code", not an error.
# ===========================================

# Packages the code calls; their versions go in session_info_<dt>.json.
USED_PACKAGES <- c("Matrix", "jsonlite", "digest", "xml2")

# The argument values the run used, after defaults are filled in.
.args_record <- function(args, started) {
	list(
		input = args$input,
		input_full_path = normalizePath(args$input, winslash = "/", mustWork = FALSE),
		out_dir = args$out_dir,
		seed = args$seed,
		use_rules = args$use_rules,
		started = format(started, "%Y-%m-%d %H:%M:%S %Z"),
		working_dir = normalizePath(getwd(), winslash = "/")
	)
}

# Writes a JSON record; a write error is logged as a WARNING and the run goes on.
.write_record <- function(x, path, what) {
	tryCatch(
		{
			dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
			writeLines(jsonlite::toJSON(x, auto_unbox = TRUE, pretty = 2, null = "null", na = "null"), path, useBytes = TRUE)
			log_info(sprintf("%s saved in %s", what, basename(path)))
		},
		error = function(e) log_info(sprintf("Could not save the %s in %s: %s", tolower(what), basename(path), conditionMessage(e)), "WARNING")
	)
	invisible(path)
}

# The command line as one string: Rscript, the script as given with --file=, then the arguments.
# Parts holding a space or a quote are quoted, so the string can be pasted back into a shell.
.command_line <- function(argv) {
	q <- function(x) ifelse(grepl("[[:space:]\"]", x) | !nzchar(x), paste0("\"", gsub("\"", "\\\"", x, fixed = TRUE), "\""), x)
	rscript <- normalizePath(file.path(R.home(), "bin", "Rscript.exe"), winslash = "/", mustWork = FALSE)
	if (.Platform$OS.type != "windows") rscript <- file.path(R.home("bin"), "Rscript")
	script <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE))
	paste(q(c(rscript, gsub("\\", "/", script[seq_len(min(1L, length(script)))], fixed = TRUE), argv)), collapse = " ")
}

# Git commit of the code and how many files differ from it; NA when git or the repo is missing.
.git_state <- function(dir) {
	git <- function(...) {
		r <- tryCatch(suppressWarnings(system2("git", c("-C", shQuote(dir), ...), stdout = TRUE, stderr = FALSE)), error = function(e) NULL)
		if (is.null(r) || !is.null(attr(r, "status"))) NULL else r
	}
	commit <- git("rev-parse", "HEAD")
	dirty <- if (is.null(commit)) NULL else git("status", "--porcelain")
	n <- if (is.null(commit)) NA_integer_ else length(dirty)
	list(
		git_commit = if (is.null(commit)) NA_character_ else commit[1L],
		git_uncommitted_changes = if (is.na(n)) NA else n > 0L,
		git_uncommitted_files = n
	)
}

# "LC_COLLATE=x;LC_CTYPE=y;..." as named fields; a single-value locale such as "C" is kept as "all".
.locale_fields <- function(loc) {
	parts <- strsplit(loc, ";", fixed = TRUE)[[1L]]
	if (!length(parts) || !all(grepl("=", parts, fixed = TRUE))) {
		return(list(all = loc))
	}
	stats::setNames(as.list(sub("^[^=]*=", "", parts)), sub("=.*$", "", parts))
}

.pkg_versions <- function(pkgs) {
	# The version as the package states it (packageVersion() would turn "1.6-5" into "1.6.5").
	ver <- function(p) if (requireNamespace(p, quietly = TRUE)) utils::packageDescription(p, fields = "Version") else NA_character_
	stats::setNames(lapply(pkgs, ver), pkgs)
}

# SHA-256 of each mbox the input names, by path; none when the input is not usable (the run then
# stops with its usual input error after session_info is written).
.input_hashes <- function(input) {
	files <- tryCatch(input_files(input), error = function(e) character())
	stats::setNames(vapply(files, sha256_file, ""), files)
}

# Everything needed to reproduce a run: code commit, R and library versions, locale, time zone,
# packages, the command line and argument values, and the SHA-256 of each input mbox.
# hashes: SHA-256 of each input mbox, named by path (.input_hashes).
.session_info <- function(stamp, argv, args, started, hashes) {
	# Loading the used packages first lists their dependencies too, as a finished run would.
	used <- .pkg_versions(USED_PACKAGES)
	s <- utils::sessionInfo()
	ext <- extSoftVersion()
	libxml2 <- tryCatch(as.character(utils::getFromNamespace("libxml2_version", "xml2")()), error = function(e) NA_character_)
	loaded <- names(s$loadedOnly)
	deps <- setdiff(loaded, USED_PACKAGES)
	infile <- function(f) list(file = normalizePath(f, winslash = "/", mustWork = FALSE), sha256 = unname(hashes[[f]]))
	infiles <- lapply(names(hashes), infile)
	list(
		run = list(stamp = stamp),
		code = .git_state(dirname(.script_dir())),
		r = list(
			version = R.version.string, platform = s$platform, running = s$running,
			home = normalizePath(R.home(), winslash = "/", mustWork = FALSE)
		),
		math_libraries = list(
			matprod = s$matprod,
			blas = if (nzchar(s$BLAS)) s$BLAS else "R's built-in reference BLAS",
			lapack = if (nzchar(s$LAPACK)) s$LAPACK else "R's built-in LAPACK",
			lapack_version = La_version()
		),
		external_libraries = list(
			libxml2 = libxml2, pcre = ext[["PCRE"]], icu = ext[["ICU"]], iconv = ext[["iconv"]],
			zlib = ext[["zlib"]], bzlib = ext[["bzlib"]], xz = ext[["xz"]], tre = ext[["TRE"]]
		),
		locale = .locale_fields(s$locale),
		time_zone = list(tzone = s$tzone, tzcode_type = s$tzcode_type),
		packages = list(
			attached_base = s$basePkgs,
			used_by_code = used,
			loaded_as_dependencies = stats::setNames(lapply(s$loadedOnly[deps], function(p) p$Version), deps)
		),
		command_line = .command_line(argv),
		input_args = .args_record(args, started),
		infiles = infiles
	)
}
