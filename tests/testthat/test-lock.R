# Tests of R/lock.R: the lock against two runs. A run refused by a held lock (exit 3) is in test-main.R.

test_that("a stale lock of a dead process is taken over", {
	dir <- withr::local_tempdir("c_tmp_out_")
	lock <- .lock_path(file.path(dir, "o"))
	dir.create(lock)
	writeLines("999999999", file.path(lock, "pid"))
	expect_true(lock_acquire(lock, timeout = 0))
	lock_release(lock)
	expect_false(dir.exists(lock))
})
