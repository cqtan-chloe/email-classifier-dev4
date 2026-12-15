# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: Tests that FAIL ON PURPOSE, to show that the tests can fail and what a failure looks like in
#       the test log. Run only with: Rscript tests/run_tests.R --fail-on-purpose
#       (the run then ends with "Result: FAIL" and exit code 1, as a real failure would).
# NOTE: Nothing is faked: each test feeds real code a real test input, then checks the result against
#       the expected values of a DIFFERENT input. The code gives the right answer for its input, so
#       the check fails. Every expected value below is copied from the test that owns it.
# GOTCHA: Kept outside tests/testthat on purpose: testthat runs every test-*.R there, so a file there
#         would make every normal run fail.
# ===========================================

# The shared helpers (run_main, local_mail, local_sim_dir); run_tests.R sets emailclf.root.
source(file.path(getOption("emailclf.root"), "tests", "testthat", "helper-shared.R"), local = environment())

# The edge-case mailboxes, read as tests/testthat/test-edge-cases.R reads them.
edge <- new.env()
sys.source(file.path(ROOT, "tests", "generate_edge_cases.R"), envir = edge)
edge_dir <- local_sim_dir("c_tmp_edge_", testthat::teardown_env())
edge_mail <- local({
	em <- NULL
	read <- function(f) read_mbox(f, sub("\\.mbox$", "", basename(f)))
	utils::capture.output(em <- lapply(edge$build(edge_dir), read), type = "message")
	email_fields(do.call(rbind, em))
})
by_id <- function(id) edge_mail[edge_mail$msg_id == id, ]

test_that("demo 1: edge case 11's email (ISO-8859-1 body) checked against case 12's expected body", {
	got <- by_id("<c11@sample>")
	expect_equal(got$body, "Cr\u00e8me br\u00fbl\u00e9e for two.") # case 12's body, wrong on purpose
})

test_that("demo 2: edge case 05's email (no subject, empty body) checked against case 01's expected sender", {
	got <- by_id("<c05@sample>")
	expect_equal(got$address, "deals@storea.example") # case 01's sender, wrong on purpose
})

test_that("demo 3: a whole run on the edge-case mailboxes checked against the normal run's counts", {
	dir <- withr::local_tempdir("c_tmp_out_")
	lst <- file.path(dir, "infiles.txt")
	writeLines(file.path(ROOT, "samples", c("sample_account_a.mbox", "sample_account_b.mbox")), lst)
	run <- run_main(lst, "--out-dir", file.path(dir, "o"))
	expect_equal(run$code, 0L)
	# The counts of test-main.R's 200-email run (204 in, 4 without a label), wrong on purpose here.
	sp <- jsonlite::fromJSON(list.files(file.path(dir, "o"), "^split_", full.names = TRUE))
	expect_equal(sp$counts$emails_in, 204L)
	expect_equal(sp$counts$excluded, 4L)
})
