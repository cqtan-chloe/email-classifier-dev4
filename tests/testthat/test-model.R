test_that("tfidf keeps terms seen in at least min_df documents and rows have unit length", {
	docs <- c("apple banana", "apple cherry", "banana apple", "durian")
	vec <- tfidf_fit(docs)
	expect_setequal(vec$vocab, c("apple", "banana"))
	x <- tfidf_transform(vec, c("apple banana apple", "nothing known"))
	expect_equal(dim(x), c(2L, 2L))
	expect_equal(sqrt(sum(x[1L, ]^2)), 1)
	expect_equal(sum(x[2L, ]), 0)
})

test_that("lr_fit learns a separable problem and gives probabilities", {
	x <- Matrix::Matrix(rbind(c(1, 0), c(0.9, 0), c(0, 1), c(0, 0.8), c(0, 1)), sparse = TRUE)
	y <- c("a", "a", "b", "b", "c")
	m <- lr_fit(x, y)
	p <- lr_predict_proba(m, x)
	expect_equal(dim(p), c(5L, 3L))
	expect_equal(unname(rowSums(p)), rep(1, 5L), tolerance = 1e-9)
	expect_true(all(p >= 0 & p <= 1))
	expect_equal(m$classes[max.col(p)][1:2], c("a", "a"))
})

test_that("the classifier predicts known labels for every email", {
	em <- generate(200L, seed = 3L)
	m <- classifier_fit(em)
	p <- classifier_predict(m, em)
	expect_equal(nrow(p), nrow(em))
	truth <- vapply(em$labels, primary_label, "")
	expect_true(all(p$top %in% split_label(truth)$top))
	expect_true(all(p$confidence >= 0 & p$confidence <= 1))
	expect_gt(mean(p$label == truth), 0.8)
	expect_equal(nrow(classifier_predict(m, em[0L, ])), 0L)
})

test_that("the classifier refuses to train without labels", {
	em <- new_emails(account = "a", sender = "x@y.z", body = "hello")
	expect_error(classifier_fit(em), class = "emailclf_value_error")
})
