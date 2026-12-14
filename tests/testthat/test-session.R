# Tests of R/session.R: the run record. session_info as a whole is checked on the shared run in test-main.R.

test_that(".command_line quotes parts with spaces, quotes or nothing", {
	cl <- .command_line(c("in put.txt", "say \"hi\"", "", "plain"))
	expect_match(cl, " \"in put.txt\" \"say \\\\\"hi\\\\\"\" \"\" plain$")
})
