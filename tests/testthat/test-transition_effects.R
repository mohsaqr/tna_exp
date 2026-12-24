skip_if_not_installed("nnet")

# Ten groups of high and ten of low achievers, 200 sequences
effects_data <- subset(group_regulation_long, Group %in% c(1:10, 101:110))
effects_model <- ftna(suppressMessages(
  prepare_data(effects_data, action = "Action", actor = "Actor", time = "Time")
))
effects_fit <- transition_regression(
  effects_model,
  covariates = c("Achiever", "progress"),
  actor = "Group"
)
set.seed(13)
effects_both <- transition_effects(effects_fit, iter = 12, sort = FALSE)

# The share of B after A is 1/4, 1/2 and 3/4 at x = 1, 2 and 3
hand <- data.frame(
  sequence = 1:12,
  position = 1,
  from = "A",
  to = strsplit("AAABAABBABBB", "")[[1]],
  x = rep(1:3, each = 4)
)

draw <- function(code) {
  grDevices::pdf(NULL)
  on.exit(grDevices::dev.off())
  force(code)
}

# Effects ----

test_that("an effect is the difference of two predicted probabilities", {
  fit <- transition_regression(hand, "x")
  set.seed(1)
  e <- transition_effects(fit, values = c(1, 3), iter = 10)
  b <- e[e$to == "B", ]
  expect_equal(b$prob_reference, 1 / 4, tolerance = 1e-5)
  expect_equal(b$prob_comparison, 3 / 4, tolerance = 1e-5)
  expect_equal(b$difference, 1 / 2, tolerance = 1e-5)
  expect_equal(b$ratio, 3, tolerance = 1e-4)
  expect_equal(b$pooled, 1 / 2)
  set.seed(1)
  swapped <- transition_effects(fit, values = c(3, 1), iter = 10)
  expect_equal(swapped$difference[swapped$to == "B"], -b$difference)
  expect_equal(swapped$lower[swapped$to == "B"], -b$upper)
})

test_that("quartiles and levels are compared by default", {
  d <- as.data.frame(effects_both)
  expect_identical(unique(d$term), c("Achiever", "progress"))
  expect_identical(unique(d$reference[d$term == "Achiever"]), "High")
  expect_identical(unique(d$comparison[d$term == "Achiever"]), "Low")
  expect_match(d$reference[d$term == "progress"], "p25")
  nets <- predicted_network(effects_fit, "progress")
  own <- d[d$term == "progress", ]
  expect_equal(
    own$difference,
    (nets[[2]]$weights - nets[[1]]$weights)[cbind(own$from, own$to)]
  )
  expect_true(all(d$pooled >= 0.05))
  expect_output(print(effects_both), "transitions tested")
})

test_that("the table is read as a plain data frame with directions", {
  d <- as.data.frame(effects_both)
  expect_identical(class(d), "data.frame")
  expect_identical(setdiff(names(d), names(effects_both)), "direction")
  expect_true(all(d$lower[d$direction == "rises"] > 0))
  expect_true(all(d$upper[d$direction == "falls"] < 0))
  s <- summary(effects_both, term = "Achiever")
  expect_true(all(s$term == "Achiever" & s$excludes_zero))
  expect_output(print(s), "Transition effects of Achiever")
  expect_error(summary(effects_both, term = "nope"), class = "tna_error_input")
  expect_error(
    as.data.frame(effects_both, term = "nope"),
    class = "tna_error_input"
  )
})

test_that("the support table counts what the intervals rest on", {
  support <- as.data.frame(effects_both, what = "support")
  expect_equal(sum(support$transitions), nobs(effects_fit))
  expect_true(all(support$actors <= 20L & support$min_resamples <= 12L))
  expect_equal(sum(support$tested) * 2, nrow(effects_both))
  expect_error(
    as.data.frame(
      subset(effects_both, term == "progress"),
      what = "support"
    ),
    class = "tna_error_input"
  )
})

test_that("p-values are reported when they are asked for", {
  fit <- transition_regression(hand, "x")
  run <- function(adjust) {
    set.seed(3)
    transition_effects(fit, iter = 4, adjust = adjust)
  }
  expect_false(any(c("p", "p_adjusted") %in% names(run(FALSE))))
  expect_true("p" %in% names(run("none")))
  expect_false("p_adjusted" %in% names(run("none")))
  expect_true(all(c("p", "p_adjusted") %in% names(run(TRUE))))
  expect_identical(run(TRUE), run("storey"))
  expect_error(run("BH"), class = "tna_error_input")
  expect_error(run(NA), class = "tna_error_input")
})

test_that("p-values, their adjustment and the limits match hand values", {
  expect_equal(tr_boot_p(c(-1, 1, 2, 3)), 0.8)
  expect_equal(tr_boot_p(c(0, 0)), 1)
  expect_equal(
    tr_storey(c(0.01, 0.04, 0.20, 0.80)),
    c(0.02, 0.04, 0.2 / 1.5, 0.40)
  )
  # The value of rank r is exceeded with probability 1 - r / (B + 1)
  expect_equal(tr_quantile(1:200, c(0.025, 0.975)), c(0.025, 0.975) * 201)
  expect_identical(tr_quantile(c(NA, NA), 0.5), NA_real_)
})

test_that("the settings of the resampling are checked", {
  fit <- transition_regression(hand, "x")
  expect_error(transition_effects(fit, iter = 1), "iter")
  expect_error(transition_effects(fit, iter = 2.5), "iter")
  expect_error(transition_effects(fit, cores = 0), "cores")
  expect_error(transition_effects(fit, level = 1), "level")
  refuse <- function(...) {
    expect_error(transition_effects(...), class = "tna_error_input")
  }
  refuse(fit, iter = 4, min_resamples = 5)
  refuse(fit, "nope")
  refuse(fit, "x", values = 1)
  refuse(transition_regression(hand))
  refuse(1)
})

test_that("a parallel run is reproducible and restores the generator", {
  skip_on_cran()
  skip_on_os("windows")
  fit <- transition_regression(hand, "x")
  run <- function() {
    set.seed(9)
    transition_effects(fit, iter = 4, cores = 2)
  }
  kind <- RNGkind()
  first <- run()
  expect_identical(RNGkind(), kind)
  expect_identical(run(), first)
})

test_that("a single actor gives no interval", {
  fit <- transition_regression(transform(hand, id = 1), "x", "id")
  expect_warning(
    e <- transition_effects(fit, iter = 20),
    class = "tna_warning_few_resamples"
  )
  expect_true(all(is.na(e$lower)))
  expect_equal(e$difference[e$to == "B"], 0.5, tolerance = 1e-5)
  expect_true(all(is.na(transition_curve(fit, "x", iter = 5)$lower)))
  expect_warning(
    k <- coef_table(fit),
    class = "tna_warning_few_actors"
  )
  expect_true(is.na(k$std_error))
})

test_that("a table agrees with itself", {
  a <- effects_agreement(effects_both, effects_both)
  expect_identical(a$term, c("Achiever", "progress"))
  expect_equal(a$correlation, c(1, 1))
  expect_equal(a$same_verdict, c(1, 1))
  expect_equal(a$max_limit_diff, c(0, 0))
  expect_equal(a$opposite, c(0, 0))
  expect_output(print(a), "correlation of the differences")
  expect_error(effects_agreement(effects_both, 1), class = "tna_error_input")
})

# Curves ----

test_that("a curve gives the probabilities at every value", {
  fit <- transition_regression(hand, "x")
  set.seed(4)
  curve <- transition_curve(fit, "x", at = 1:3, iter = 5, level = 0.8)
  expect_equal(
    curve$probability[curve$to == "B"],
    c(1, 2, 3) / 4,
    tolerance = 1e-5
  )
  s <- summary(curve)
  expect_equal(s$change, s$end - s$start)
  expect_output(print(curve), "at 3 values")
  expect_output(print(s), "80% interval")
  expect_error(transition_curve(fit, "nope"), class = "tna_error_input")
  expect_error(
    transition_curve(fit, "x", at = "a"),
    class = "tna_error_input"
  )
  expect_error(
    transition_curve(effects_fit, "Achiever"),
    class = "tna_error_input"
  )
})

test_that("curves are drawn as lines, panels and compositions", {
  skip_on_cran()
  set.seed(4)
  curve <- transition_curve(
    effects_fit,
    "progress",
    at = c(0.2, 0.6, 1),
    iter = 4
  )
  expect_silent(ggplot2::ggplot_build(plot(curve, top_n = 10)))
  panels <- plot(curve, type = "panels", top_n = 3)
  expect_identical(nlevels(panels$data$edge), 3L)
  shares <- plot(curve, type = "composition", from = "plan")
  expect_equal(
    as.vector(tapply(shares$data$probability, shares$data$value, sum)),
    rep(1, length(unique(shares$data$value)))
  )
  expect_error(
    plot(curve, type = "composition", from = "nope"),
    class = "tna_error_input"
  )
})

# Plots of effects ----

test_that("the change network returns the edges it draws", {
  skip_on_cran()
  e <- subset(effects_both, term == "Achiever")
  draw({
    before <- graphics::par("mfrow")
    drawn <- plot(effects_both, term = "Achiever", width = "probability")
    other <- plot(
      effects_both,
      term = "Achiever",
      width = "probability",
      label_with = "probabilities",
      key = FALSE
    )
    plot(effects_both)
    after <- graphics::par("mfrow")
  })
  expect_identical(before, after)
  expect_equal(other, drawn)
  expect_true(all(
    c("prob_reference", "prob_comparison", "difference", "direction") %in%
      names(drawn)
  ))
  expect_error(plot(effects_both, key = "yes"), "logical")
  expect_error(plot(effects_both, term = "nope"), class = "tna_error_input")
})

test_that("bars, dumbbells and terms are drawn from the table", {
  skip_on_cran()
  bars <- plot(effects_both, type = "bars", term = "progress")
  expect_identical(unique(bars$data$term), "progress")
  expect_identical(bars$data$star == "*", bars$data$excludes_zero %in% TRUE)
  bell <- plot(effects_both, type = "dumbbell", top_n = Inf)
  expect_equal(nrow(bell$data), sum(effects_both$excludes_zero, na.rm = TRUE))
  terms <- plot(effects_both, type = "terms", top_n = 3)
  expect_identical(nlevels(droplevels(terms$data$edge)), 3L)
  expect_silent(ggplot2::ggplot_build(bars))
  expect_silent(ggplot2::ggplot_build(bell))
  expect_silent(ggplot2::ggplot_build(terms))
  expect_error(
    plot(effects_both, type = "terms", term = "progress"),
    class = "tna_error_input"
  )
  none <- effects_both
  none$excludes_zero <- FALSE
  expect_error(plot(none, type = "dumbbell"), class = "tna_error_input")
})

test_that("labels and layouts match hand values", {
  e <- data.frame(
    prob_reference = c(0.24, 0.21),
    prob_comparison = c(0.12, 0.29),
    difference = c(-0.12, 0.08)
  )
  expect_identical(tr_change_labels(e, "difference"), c("-0.12", "+0.08"))
  expect_identical(
    tr_change_labels(e, "probabilities"),
    c("0.24 \u2192 0.12", "0.21 \u2192 0.29")
  )
  expect_identical(tr_grid(4L), c(1, 4))
  expect_identical(tr_grid(5L), c(2, 3))
  expect_identical(tr_shown_values(c(2024, 2025)), c("2024", "2025"))
})
