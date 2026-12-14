# Edge cases: the unusual mail formats written by tests/generate_edge_cases.R, read with read_mbox().
# The expected values below replace the old samples/manifest.csv.

edge <- new.env()
sys.source(file.path(ROOT, "tests", "generate_edge_cases.R"), envir = edge)
edge_dir <- withr::local_tempdir("c_tmp_edge_", .local_envir = testthat::teardown_env())
edge_files <- edge$build(edge_dir)

# Reads both edge-case mailboxes as one run would: account = file name without .mbox.
read_edge <- function() {
	em <- lapply(edge_files, function(f) read_mbox(f, sub("\\.mbox$", "", basename(f))))
	out <- email_fields(do.call(rbind, em))
	attr(out, "excluded") <- unlist(lapply(em, attr, "excluded"))
	out
}
edge_mail <- read_edge()
by_id <- function(id) edge_mail[edge_mail$msg_id == id, ]

# case, msg_id, what is unusual, expected fields (NA = not checked)
EXPECTED <- list(
	list("01", "<c01@sample>", "plain message with one sub-label", labels = "Shopping/StoreA", address = "deals@storea.example"),
	list("02", "<c02@sample>", "label line folded over two lines", labels = "Shopping/StoreA Weekly Deals"),
	list("03", "<c03@sample>", "label containing a comma (quoted)", labels = "Bills/Power, Water"),
	list("05", "<c05@sample>", "no subject and empty body", labels = "Notices", subject = "", body = ""),
	list("06", "<c06@sample>", "sender with a name but no address", labels = "People/Unknown", address = "", display_name = "Just A Name"),
	list("07", "<c07@sample>", "sender that exists only in account b", labels = "Bank/BankX", address = "alerts@bankx.example"),
	list("08", "<c08@sample>", "encoded subject (UTF-8, base64)", labels = "Travel/AirlineY", subject = "Flight booked"),
	list("09", "<c09@sample>", "one sender, two sub-labels (first)", labels = "Rides/RideZ Food"),
	list("10", "<c10@sample>", "one sender, two sub-labels (second)", labels = "Rides/RideZ Car"),
	list("11", "<c11@sample>", "body in a non-UTF-8 charset (ISO-8859-1)",
		labels = "People/Friend", address = "friend@example.net", body = "Café tomorrow?"
	)
)

test_that("the generator reproduces the committed sample mailboxes byte for byte", {
	for (f in edge_files) {
		committed <- file.path(ROOT, "samples", basename(f))
		expect_true(file.exists(committed), info = basename(f))
		expect_identical(
			readBin(f, "raw", file.size(f)), readBin(committed, "raw", file.size(committed)),
			info = paste(basename(f), "differs: rerun tests/generate_edge_cases.R")
		)
	}
})

for (cs in EXPECTED) {
	test_that(sprintf("edge case %s: %s", cs[[1L]], cs[[3L]]), {
		e <- by_id(cs[[2L]])
		expect_equal(nrow(e), 1L)
		expect_equal(e$labels[[1L]], cs$labels)
		for (field in setdiff(names(cs), c("", "labels"))) {
			expect_equal(e[[field]], cs[[field]], info = field)
		}
	})
}

test_that("edge case 04: Gmail system labels only, so the email is left out as unlabelled", {
	expect_equal(attr(edge_mail, "excluded"), "<c04@sample>")
	expect_equal(nrow(by_id("<c04@sample>")), 0L)
})

test_that("every edge-case email is checked", {
	expect_setequal(
		c(edge_mail$msg_id, attr(edge_mail, "excluded")),
		c(vapply(EXPECTED, `[[`, "", 2L), "<c04@sample>")
	)
	expect_equal(as.vector(table(edge_mail$account)), c(5L, 5L))
})

test_that("a sub-label of one account is only a flagged suggestion in the other account", {
	m <- classifier_fit(edge_mail)
	bank <- by_id("<c07@sample>")
	other <- new_emails(account = "sample_account_a", sender = bank$sender, subject = bank$subject, body = bank$body)
	p <- classifier_predict(m, other)
	expect_true(p$new_sub)
	same <- classifier_predict(m, new_emails(account = "sample_account_b", sender = bank$sender, subject = bank$subject, body = bank$body))
	expect_equal(same$label, "Bank/BankX")
	expect_false(same$new_sub)
})
