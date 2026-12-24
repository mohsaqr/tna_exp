skip_if_not_installed("nnet")

# The share of B after A is 1/4, 1/2 and 3/4 at x = 1, 2 and 3
hand <- data.frame(
  sequence = 1:12,
  from = "A",
  to = strsplit("AAABAABBABBB", "")[[1]],
  x = rep(1:3, each = 4)
)

table_model <- ftna(suppressMessages(prepare_data(
  subset(group_regulation_long, Group %in% c(1:10, 101:110)),
  action = "Action", actor = "Actor", time = "Time"
)))
table_fit <- transition_regression(
  table_model,
  covariates = c("Achiever", "progress"),
  actor = "Group"
)

test_that("a table has the hand values of a logistic regression", {
  k <- coef_table(transition_regression(hand, "x"), intercept = TRUE)
  # Information matrix at the fitted shares 1/4, 1/2 and 3/4
  x <- cbind(1, hand$x)
  w <- c(3 / 16, 1 / 4, 3 / 16)[hand$x]
  se <- sqrt(diag(solve(crossprod(x * w, x))))
  expect_equal(k$estimate, c(-2, 1) * log(3), tolerance = 1e-4)
  expect_equal(k$std_error, se, tolerance = 1e-4)
  expect_equal(k$statistic, k$estimate / k$std_error)
  expect_equal(k$p, 2 * stats::pnorm(-abs(k$statistic)))
  expect_equal(k$upper, k$estimate + stats::qnorm(0.975) * k$std_error)
  expect_equal(k$odds_ratio, exp(k$estimate))
  expect_identical(k$baseline, c("A", "A"))
  expect_identical(coef_table(transition_regression(hand, "x"))$term, "x")
})

test_that("standard errors are clustered by actor", {
  d <- transform(hand, id = rep(1:6, 2))
  k <- coef_table(transition_regression(d, "x", "id"), intercept = TRUE)
  x <- cbind(1, d$x)
  p <- d$x / 4
  bread <- solve(crossprod(x * p * (1 - p), x))
  scores <- rowsum(x * ((d$to == "B") - p), d$id)
  se <- sqrt(diag(bread %*% crossprod(scores) %*% bread * 6 / 5))
  expect_equal(k$std_error, se, tolerance = 1e-4)
})

test_that("a clustered error is not below the usual one with an empty cell", {
  d <- data.frame(
    sequence = rep(1:30, each = 4),
    from = "A",
    to = c(rep(c("A", "B"), 40), rep("A", 40)),
    g = rep(c("p", "q"), c(80, 40))
  )
  d$id <- d$sequence
  clustered <- coef_table(transition_regression(d, "g", "id"))
  usual <- coef_table(
    transition_regression(transform(d, sequence = 1:120), "g")
  )
  expect_gte(clustered$std_error, usual$std_error - 1e-10)
})

test_that("a correction covers every row of the table", {
  all <- coef_table(table_fit)
  holm <- coef_table(table_fit, adjust = "holm")
  expect_equal(holm$p_adjusted, stats::p.adjust(all$p, "holm"))
  expect_identical(holm$stars != "", holm$p_adjusted < 0.05)
  expect_equal(
    coef_table(table_fit, adjust = "holm", significant = TRUE)$p_adjusted,
    holm$p_adjusted[holm$p_adjusted < 0.05]
  )
  wide <- coef_table(table_fit, level = 0.99)
  expect_true(all(wide$upper >= all$upper))
})

test_that("another baseline changes the comparison and not the model", {
  first <- coef_table(table_fit, intercept = TRUE)
  common <- coef_table(table_fit, intercept = TRUE, baseline = "common")
  expect_identical(nrow(first), nrow(common))
  n <- table_model$weights
  expect_equal(
    n[cbind(common$from, common$baseline)],
    unname(apply(n, 1, max)[common$from])
  )
  # The coefficient between the two baselines changes its sign only
  both <- merge(
    as.data.frame(first),
    as.data.frame(common),
    by.x = c("from", "to", "baseline", "term"),
    by.y = c("from", "baseline", "to", "term")
  )
  expect_gt(nrow(both), 0L)
  expect_equal(both$estimate.x, -both$estimate.y)
  expect_equal(both$std_error.x, both$std_error.y, tolerance = 1e-6)
})

test_that("min_count and significant only leave rows out", {
  all <- coef_table(table_fit)
  n <- table_model$weights
  enough <- pmin(
    n[cbind(all$from, all$to)],
    n[cbind(all$from, all$baseline)]
  ) >= 5
  kept <- coef_table(table_fit, min_count = 5)
  expect_identical(nrow(kept), sum(enough))
  expect_equal(kept$p, all$p[enough])
  stars <- coef_table(table_fit, significant = TRUE)
  expect_equal(stars$p, all$p[all$stars != ""])
  none <- coef_table(table_fit, min_count = 1e6, style = "bars")
  expect_identical(nrow(none), 0L)
  expect_output(print(none), "No coefficients to show")
  expect_match(ct_html(none), "no coefficients to show")
  expect_error(plot(none), class = "tna_error_input")
})

test_that("a table is printed, written and drawn", {
  k <- coef_table(table_fit)
  expect_output(print(k), "From plan")
  file <- tempfile(fileext = ".html")
  on.exit(unlink(file))
  expect_message(print(k, html = TRUE, file = file), "Table written")
  page <- paste(readLines(file, encoding = "UTF-8"), collapse = "")
  expect_match(page, "tna-table", fixed = TRUE)
  expect_identical(
    lengths(regmatches(page, gregexpr("<td style", page, fixed = TRUE))),
    nrow(k) * 9L
  )
  expect_identical(ct_escape("a<b&c"), "a&lt;b&amp;c")
  expect_identical(ct_number(c(-0.004, -1.5)), c("0.00", "\u22121.50"))
  bars <- ct_html(coef_table(table_fit, style = "bars"))
  expect_identical(lengths(regmatches(bars, gregexpr("<table>", bars))), 2L)
  skip_if_not_installed("knitr")
  expect_match(
    paste(knitr::knit_print(k), collapse = "\n"),
    "|From ",
    fixed = TRUE
  )
  expect_silent(ggplot2::ggplot_build(plot(k)))
})

test_that("other objects and options are refused", {
  expect_error(coef_table(table_model), class = "tna_error_input")
  expect_error(coef_table())
  expect_error(coef_table(table_fit, intercept = 1), "logical")
  expect_error(coef_table(table_fit, level = 2), "level")
  expect_error(coef_table(table_fit, adjust = "nope"))
  expect_error(coef_table(table_fit, baseline = "nope"))
  expect_error(coef_table(table_fit, min_count = -1), "min_count")
  expect_identical(nrow(coef_table(transition_regression(hand))), 0L)
})

test_that("a mixed model has a table and changes its baseline", {
  skip_on_cran()
  skip_if_not_installed("glmmTMB", "1.1.9")
  mixed <- transition_regression(
    table_model,
    covariates = "Achiever",
    actor = "Group",
    mixed = TRUE
  )
  first <- coef_table(mixed, intercept = TRUE)
  expect_equal(first$estimate, coef(mixed)$estimate)
  expect_output(print(first), "SD actor")
  common <- coef_table(mixed, intercept = TRUE, baseline = "common")
  both <- merge(
    as.data.frame(first),
    as.data.frame(common),
    by.x = c("from", "to", "baseline", "term"),
    by.y = c("from", "baseline", "to", "term")
  )
  expect_equal(both$estimate.x, -both$estimate.y)
})

test_that("the heading of a categorical covariate names the level it is compared with", {
  row <- function(...) list(xlevels = list(group = c(...)))
  terms <- c("grouplow", "progress")
  expect_identical(ct_headings(list(row("high", "low"), row("high", "low")), terms),
                   c(grouplow = "group: low (against high)", progress = "progress"))
  # states that compare the same level with different ones keep the name of the term
  expect_identical(ct_headings(list(row("high", "low"), row("a", "low")), "grouplow"), c(grouplow = "grouplow"))
})
