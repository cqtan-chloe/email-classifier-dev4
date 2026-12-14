test_that("new_emails fills missing fields with blanks", {
	e <- new_emails(account = c("a", "b"), sender = "X <x@y.z>")
	expect_equal(nrow(e), 2L)
	expect_equal(e$sender, c("X <x@y.z>", "X <x@y.z>"))
	expect_equal(e$body, c("", ""))
	expect_equal(e$labels, list(character(), character()))
	expect_equal(e$automated, c(FALSE, FALSE))
	expect_equal(nrow(new_emails()), 0L)
})

test_that("parse_addr splits name and address", {
	expect_equal(parse_addr("Alice Smith <alice@example.com>"), c("Alice Smith", "alice@example.com"))
	expect_equal(parse_addr("bob@example.com"), c("", "bob@example.com"))
	expect_equal(parse_addr("Weird (x <a@b.c>"), c("", ""))
	expect_equal(parse_addr(""), c("", ""))
})

test_that("email_fields derives address, display name and domain", {
	e <- email_fields(new_emails(
		account = rep("a", 4L),
		sender = c("Alice <Alice@Example.COM>", "bob@example.com", "Just A Name", "Alice <Alice@Example.COM>")
	))
	expect_equal(e$address, c("alice@example.com", "bob@example.com", "", "alice@example.com"))
	expect_equal(e$display_name, c("Alice", "bob", "Just A Name", "Alice"))
	expect_equal(e$domain, c("example.com", "example.com", "", "example.com"))
})

test_that("clean_labels trims blanks and stray separators and drops duplicates", {
	expect_equal(clean_labels(c(" a/ ", "", "/b", "a")), c("a", "b"))
	expect_equal(clean_labels(character()), character())
})

test_that("primary_label picks the deepest label, then the first alphabetically", {
	expect_equal(primary_label(c("80 receipts", "80 receipts/Grab", " /90 ads/ ")), "80 receipts/Grab")
	expect_equal(primary_label(c("b/x", "a/y")), "a/y")
	expect_equal(primary_label(character()), "")
	expect_equal(primary_label(c(" ", "/")), "")
})

test_that("split_label splits at the first separator only", {
	expect_equal(
		split_label(c("80 receipts/Grab/Food", "90 ads", "")),
		list(top = c("80 receipts", "90 ads", ""), sub = c("Grab/Food", "", ""))
	)
})
