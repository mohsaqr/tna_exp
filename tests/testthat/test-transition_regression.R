skip_if_not_installed("nnet")

# Ten groups of high and ten of low achievers, 200 sequences
reg_data <- subset(group_regulation_long, Group %in% c(1:10, 101:110))
reg_prepared <- suppressMessages(
  prepare_data(reg_data, action = "Action", actor = "Actor", time = "Time")
)
reg_model <- ftna(reg_prepared)

# Twelve departures from A, the share of B being 1/4, 1/2 and 3/4 at x = 1, 2
# and 3, so the slope is log(3)
hand <- data.frame(
  sequence = 1:12,
  position = 1,
  from = "A",
  to = strsplit("AAABAABBABBB", "")[[1]],
  x = rep(1:3, each = 4)
)
slope <- function(fit) coef(fit)$estimate[2]

# Attribute-free weights
weights_of <- function(x) {
  matrix(x$weights, nrow(x$weights), dimnames = dimnames(x$weights))
}

# Transitions as a table ----

test_that("transitions are listed with their position and progress", {
  wide <- data.frame(
    t1 = c("A", NA),
    t2 = c("B", "A"),
    t3 = c(NA, "B"),
    t4 = c("A", "A"),
    score = c(5, 7)
  )
  out <- transition_data(ftna(prepare_data(
    data.frame(
      id = c(1, 1, 2, 2, 2),
      order = c(1, 2, 1, 2, 3),
      state = c("A", "B", "A", "B", "A"),
      score = c(5, 5, 7, 7, 7)
    ),
    action = "state", actor = "id", order = "order"
  )))
  expect_identical(as.character(out$from), c("A", "A", "B"))
  expect_identical(as.character(out$to), c("B", "B", "A"))
  expect_equal(out$sequence, c(1, 2, 2))
  expect_equal(out$position, c(1, 1, 2))
  expect_equal(out$progress, c(1, 0.5, 1))
  expect_equal(out$score, c(5, 7, 7))
  # No transition is counted across a missing position
  gap <- transition_data(ftna(wide, cols = paste0("t", 1:4)))
  expect_equal(gap$sequence, c(1, 2, 2))
  expect_equal(gap$position, c(1, 2, 3))
  expect_equal(gap$progress, c(1, 1, 1.5))
  expect_equal(gap$score, c(5, 7, 7))
})

test_that("the table counts the transitions of the model", {
  out <- transition_data(reg_model)
  expect_equal(
    unclass(table(out$from, out$to)),
    weights_of(reg_model),
    ignore_attr = TRUE
  )
  expect_identical(levels(out$from), reg_model$labels)
  expect_true(all(c("Achiever", "Group", "Course") %in% names(out)))
  expect_identical(transition_data(tna(reg_prepared)), out)
})

test_that("the group of a grouped model is a covariate", {
  grouped <- group_model(reg_prepared, group = "Achiever")
  out <- transition_data(grouped)
  expect_equal(nrow(out), nrow(transition_data(reg_model)))
  expect_false(anyDuplicated(unique(out[c("sequence", "Actor")])$sequence) > 0)
  a <- transition_regression(grouped, covariates = "Achiever")
  b <- transition_regression(reg_model, covariates = "Achiever")
  expect_equal(
    weights_of(predicted_network(a, "Achiever", "High")),
    weights_of(predicted_network(b, "Achiever", "High")),
    tolerance = 1e-4
  )
  plain <- transition_data(mock_group_tna)
  expect_setequal(as.character(plain$Cluster), c("Group 1", "Group 2"))
})

test_that("covariate data are joined by key, and bad keys are refused", {
  groups <- unique(reg_data$Group)
  own <- data.frame(Group = groups, size = seq_along(groups))
  out <- transition_data(reg_model, covariate_data = own, by = "Group")
  expect_equal(out$size, match(out$Group, groups))
  join <- function(data, by = "Group") {
    transition_data(reg_model, covariate_data = data, by = by)
  }
  expect_error(join(rbind(own, own[1, ])), class = "tna_error_duplicate_key")
  expect_error(join(own, "pupil"), class = "tna_error_key")
  expect_error(join(own, NULL), class = "tna_error_key")
  expect_error(
    join(transform(own, Course = "A")),
    class = "tna_error_column_clash"
  )
  expect_error(join(1), class = "tna_error_input")
  expect_message(join(own[-1, ]), "no row")
})

test_that("sessions are ordered within their unit", {
  d <- data.frame(
    who = rep(1, 8),
    session = rep(c("s1", "s2", "s3", "s10"), each = 2),
    order = rep(1:2, 4),
    state = rep(c("A", "B"), 4)
  )
  model <- ftna(suppressMessages(prepare_data(
    d,
    action = "state", actor = "session", order = "order"
  )))
  out <- transition_data(
    model,
    session_progress = c(session = "session", within = "who")
  )
  expect_equal(
    out$session_progress[match(c("s1", "s2", "s3", "s10"), out$session)],
    c(0.25, 0.5, 0.75, 1)
  )
  expect_error(
    transition_data(model, session_progress = "session"),
    class = "tna_error_input"
  )
})

test_that("models that do not count adjacent transitions are refused", {
  expect_error(
    transition_data(atna(reg_prepared)),
    class = "tna_error_transition_counts"
  )
  expect_error(
    transition_data(mock_tna),
    class = "tna_error_sequences"
  )
  expect_error(transition_data(1), class = "tna_error_input")
  expect_warning(
    out <- transition_data(prune(tna(reg_prepared), threshold = 0.1)),
    class = "tna_warning_pruning"
  )
  expect_identical(out, transition_data(reg_model))
})

test_that("a covariate named like a computed column is announced", {
  d <- transform(reg_data[reg_data$Group == 1, ], progress = 1)
  model <- ftna(suppressMessages(
    prepare_data(d, action = "Action", actor = "Actor", time = "Time")
  ))
  expect_warning(
    out <- transition_data(model),
    class = "tna_warning_column_clash"
  )
  expect_true(all(out$progress > 0 & out$progress <= 1))
})

test_that("transitions are counted inside and across units", {
  events <- data.frame(
    chat = c(1, 1, 1, 1, 2, 2, 2),
    message = c(1, 1, 2, 3, 4, 5, 5),
    code = c("ask", "code", "explain", "ask", "ask", "explain", "example")
  )
  scope <- function(...) {
    transition_scope(events, "code", "chat", "message", ...)
  }
  all <- scope(by_edge = FALSE)
  expect_equal(all$transitions, 5L)
  expect_equal(all$within, 2L)
  expect_equal(sum(scope()$transitions), 5L)
  pick <- scope(
    edges = data.frame(from = c("explain", "ask"), to = c("example", "nope"))
  )
  expect_equal(pick$within, c(1L, 0L))
  expect_equal(pick$transitions, c(1L, 0L))
  expect_error(
    transition_scope(events, "code", "chat", "nope"),
    class = "tna_error_input"
  )
  log <- data.frame(
    id = c(1, 1, 1, NA),
    code = c("a", "b", "c", "d"),
    unit = 1:4,
    time = sprintf("2024-01-01 %d:00:00", c(12, 11, 10, 13))
  )
  timed <- transition_scope(log, "code", "id", "unit", time = "time")
  expect_setequal(paste(timed$from, timed$to), c("c b", "b a"))
})

# Fitting ----

test_that("the slope and the probabilities match hand values", {
  fit <- transition_regression(hand, "x")
  expect_equal(slope(fit), log(3), tolerance = 1e-5)
  expect_equal(
    unname(weights_of(predicted_network(fit, "x", 3))["A", "B"]),
    3 / 4,
    tolerance = 1e-5
  )
  # Log-likelihood of 1/4, 1/2 and 3/4
  expect_equal(
    as.numeric(logLik(fit)),
    6 * log(3 / 4) + 2 * log(1 / 4) + 4 * log(1 / 2),
    tolerance = 1e-6
  )
  expect_equal(attr(logLik(fit), "df"), 2)
  expect_identical(nobs(fit), 12L)
  expect_equal(AIC(fit), -2 * as.numeric(logLik(fit)) + 4)
})

test_that("without covariates the fit gives the weights of the model", {
  fit <- transition_regression(reg_model)
  expect_equal(
    weights_of(predicted_network(fit)),
    weights_of(tna(reg_prepared)),
    tolerance = 1e-4
  )
})

test_that("a categorical covariate gives the proportions of each level", {
  fit <- transition_regression(
    reg_model,
    covariates = "Achiever",
    estimator = "multinom"
  )
  d <- fit$transitions[fit$transitions$Achiever == "Low", ]
  expect_equal(
    weights_of(predicted_network(fit, "Achiever", "Low")),
    unclass(prop.table(table(d$from, d$to), 1)),
    tolerance = 1e-3,
    ignore_attr = TRUE
  )
})

test_that("the fit is summarized, updated and printed", {
  fit <- transition_regression(reg_model, "Achiever", actor = "Group")
  s <- summary(fit)
  expect_identical(
    names(s),
    c(
      "from", "transitions", "targets", "parameters", "deviance", "estimator",
      "converged"
    )
  )
  expect_equal(sum(s$transitions), nobs(fit))
  expect_identical(nrow(coef(fit)), sum(s$parameters))
  expect_output(print(fit), "Resampling unit: Group")
  both <- update(fit, covariates = c("Achiever", "progress"))
  expect_identical(both$covariates, c("Achiever", "progress"))
  expect_identical(both$actor, "Group")
  # An added covariate cannot lower a maximized likelihood
  ml <- update(fit, estimator = "multinom")
  more <- update(ml, covariates = c("Achiever", "progress"))
  expect_gte(as.numeric(logLik(more)), as.numeric(logLik(ml)) - 1e-6)
})

test_that("separated data are penalized under auto", {
  rare <- data.frame(
    sequence = 1:9,
    from = "A",
    to = rep(c("A", "B"), c(8, 1)),
    x = rep(0:1, c(8, 1))
  )
  fit <- transition_regression(rare, "x")
  expect_identical(summary(fit)$estimator[1], "penalized")
  expect_warning(logLik(fit), class = "tna_warning_penalized_df")
  expect_identical(
    summary(transition_regression(hand, "x"))$estimator[1],
    "multinom"
  )
})

test_that("bias reduction gives the hand value of an intercept", {
  skip_if_not_installed("brglm2")
  # Firth adds half a transition to each of two next states: log(7.5 / 5.5)
  uneven <- transform(hand, to = rep(c("A", "B"), c(5, 7)))
  fit <- transition_regression(uneven, estimator = "firth")
  expect_equal(coef(fit)$estimate, log(7.5 / 5.5), tolerance = 1e-4)
})

test_that("the fit does not depend on the units of a covariate", {
  check <- function(u, estimator) {
    a <- transition_regression(hand, "x", estimator = estimator)
    b <- transition_regression(
      transform(hand, x = x * u[1] + u[2]),
      "x",
      estimator = estimator
    )
    expect_equal(slope(b) * u[1], slope(a), tolerance = 1e-4)
  }
  check(c(0.01, 0), "auto")
  check(c(100, 0), "penalized")
  check(c(1, 2025), "auto")
  raw <- transition_regression(hand, "x", standardize = FALSE)
  expect_equal(slope(raw), log(3), tolerance = 1e-4)
  expect_false(update(raw, drop_missing = TRUE)$standardize)
})

test_that("the name of a covariate does not change its coefficient", {
  named <- function(v) {
    d <- stats::setNames(hand, c("sequence", "position", "from", "to", v))
    transition_regression(d, v)
  }
  slopes <- vapply(
    c("x", "n", ".n", "counts", "X", "a b"),
    function(v) slope(named(v)),
    numeric(1L)
  )
  expect_equal(unname(slopes), rep(log(3), 6), tolerance = 1e-5)
  expect_identical(coef(named("a b"))$term, c("(Intercept)", "a b"))
})

test_that("only the coefficients that the data determine count", {
  unused <- transition_regression(
    transform(hand, x = factor(x, levels = 1:4)),
    "x"
  )
  used <- transition_regression(transform(hand, x = factor(x)), "x")
  expect_equal(AIC(unused), AIC(used))
  expect_warning(
    two <- transition_regression(
      transform(hand, y = x, z = rep(0:1, 6)),
      c("x", "y", "z")
    ),
    class = "tna_warning_collinear"
  )
  expect_equal(attr(logLik(two), "df"), 3)
})

test_that("missing covariates stop the fit unless they are dropped", {
  d <- transform(hand, x = replace(x, 1:3, NA))
  expect_error(
    transition_regression(d, "x"),
    class = "tna_error_missing_covariate"
  )
  expect_message(
    fit <- transition_regression(d, "x", drop_missing = TRUE),
    "Left out 3"
  )
  expect_identical(nobs(fit), 9L)
})

test_that("arguments that cannot be used are refused", {
  refuse <- function(...) {
    expect_error(transition_regression(...), class = "tna_error_input")
  }
  refuse(hand, "nope")
  refuse(hand, "to")
  refuse(hand, "x", actor = "nope")
  refuse(hand, "x", actor = "x")
  refuse(hand, "x", unit = "sequence")
  refuse(hand, "x", mixed = TRUE)
  refuse(hand, "x", covariate_data = data.frame(a = 1), by = "a")
  refuse(1, "x")
  expect_error(transition_regression())
  expect_error(transition_regression(hand, "x", mixed = "yes"), "logical")
  expect_error(transition_regression(hand, "x", standardize = NA), "logical")
  expect_error(transition_regression(hand, "x", estimator = "ols"))
  expect_error(
    coef.tna_transition_regression(list()),
    class = "tna_error_input"
  )
})

test_that("a missing package is named", {
  local_mocked_bindings(has_package = function(package, version = NULL) FALSE)
  expect_error(transition_regression(hand, "x"), "nnet")
  expect_error(
    transition_regression(transform(hand, id = 1:12), "x", "id", mixed = TRUE),
    "glmmTMB",
    class = "tna_error_package"
  )
})

# Between and within actors ----

test_that("a covariate is split into the mean of the actor and the rest", {
  # s1 leaves A at z = 1 and z = 6 (mean 3.5) and B at z = 3; s2 at z = 5
  d <- data.frame(
    sequence = c(1, 1, 2, 3, 3),
    from = c("A", "B", "A", "A", "B"),
    to = c("B", "A", "B", "B", "A"),
    student = c("s1", "s1", "s1", "s2", "s2"),
    z = c(1, 3, 6, 5, 5)
  )
  out <- tr_within_between(d, c("g", "z"), "z", "student")
  expect_identical(out$covariates, c("g", "z_between", "z_within"))
  expect_equal(out$transitions$z_between, c(3.5, 3, 3.5, 5, 5))
  expect_equal(out$transitions$z_within, c(-2.5, 0, 2.5, 0, 0))
})

test_that("a difference between actors stays out of the within slope", {
  # Each actor goes to C at its own rate, 10% or 90%, whatever z is, but the
  # number of departures moves with z
  one <- function(sequence, actor, z, to_b, to_c) {
    data.frame(
      sequence = sequence,
      from = "A",
      to = rep(c("B", "C"), c(to_b, to_c)),
      actor = actor,
      z = z
    )
  }
  d <- rbind(
    one(1, "a1", 0, 81, 9),
    one(2, "a1", 1, 9, 1),
    one(3, "a2", 0, 1, 9),
    one(4, "a2", 1, 9, 81)
  )
  fit <- transition_regression(d, "z", "actor", within_between = "z")
  estimates <- coef(fit)
  expect_equal(
    estimates$estimate[estimates$term == "z_within"],
    0,
    tolerance = 1e-3
  )
  refuse <- function(...) {
    expect_error(transition_regression(...), class = "tna_error_input")
  }
  refuse(transform(d, z = letters[z + 1]), "z", "actor", within_between = "z")
  refuse(d, "z", "actor", within_between = "sequence")
  refuse(transform(d, z_within = 1), "z", "actor", within_between = "z")
})

# Predicted networks ----

test_that("predicted networks are tna models", {
  fit <- transition_regression(reg_model, c("Achiever", "progress"))
  one <- predicted_network(fit, "Achiever", "High")
  expect_s3_class(one, "tna")
  expect_equal(unname(rowSums(one$weights)), rep(1, 9), tolerance = 1e-8)
  expect_identical(one$labels, reg_model$labels)
  levels <- predicted_network(fit, "Achiever")
  expect_s3_class(levels, "group_tna")
  expect_identical(names(levels), c("Achiever = High", "Achiever = Low"))
  expect_equal(levels[[1]]$weights, one$weights)
  expect_length(predicted_network(fit, "progress"), 2L)
  expect_named(
    predicted_network(fit, "progress", c(early = 0.1, late = 0.9)),
    c("progress: early (0.1)", "progress: late (0.9)")
  )
  expect_output(print(one), "Transition Probability Matrix")
  expect_output(print(levels), "Achiever = Low")
  expect_true(is.data.frame(summary(one)))
  expect_error(predicted_network(fit, "nope"), class = "tna_error_input")
  expect_error(predicted_network(1), class = "tna_error_input")
})

test_that("predicted networks are drawn", {
  skip_on_cran()
  fit <- transition_regression(reg_model, "Achiever")
  grDevices::pdf(NULL)
  on.exit(grDevices::dev.off())
  before <- graphics::par("mfrow")
  expect_error(plot(fit), NA)
  expect_error(plot(fit, "Achiever", "High"), NA)
  expect_error(plot(fit, "Achiever", nrow = 2), NA)
  expect_error(plot(predicted_network(fit, "Achiever")), NA)
  expect_identical(graphics::par("mfrow"), before)
})

test_that("a level that a state never left at has no prediction there", {
  d <- data.frame(
    sequence = 1:12,
    from = rep(c("A", "B"), each = 6),
    to = rep(c("A", "B"), 6),
    group = rep(c("g1", "g2"), each = 6)
  )
  fit <- transition_regression(d, "group")
  expect_identical(
    attr(predicted_network(fit, "group", "g2"), "params")$unavailable_rows,
    "A"
  )
  effects <- transition_effects(fit, "group", iter = 2)
  expect_true(all(is.na(effects$excludes_zero)))
  expect_identical(nrow(summary(effects)), 0L)
  agreement <- effects_agreement(effects, effects)
  expect_equal(agreement$compared, 0L)
  expect_true(is.na(agreement$same_verdict))
})

test_that("logical covariates and a single next state are read", {
  flag <- transition_regression(transform(hand, x = x > 1), "x")
  expect_equal(
    unname(predicted_network(flag, "x")[["x = TRUE"]]$weights["A", "B"]),
    5 / 8,
    tolerance = 1e-5
  )
  only <- transition_regression(transform(hand, to = "A"), "x")
  expect_identical(nrow(coef_table(only)), 0L)
  expect_equal(transition_effects(only, iter = 5)$difference, 0)
})

# Cross-validation and simulation ----

test_that("models are scored on actors left out of the fit", {
  # Two actors with 1 of 4 and 3 of 4 moves to B: each predicts the other
  d <- data.frame(
    sequence = 1:8,
    from = "A",
    to = strsplit("AAABABBB", "")[[1]],
    x = rep(0:1, 4),
    id = rep(1:2, each = 4)
  )
  plain <- transition_regression(d, actor = "id", estimator = "multinom")
  set.seed(1)
  cv <- transition_cv(a = plain, b = plain, folds = 2, iter = 10)
  expect_equal(
    cv$log_loss[1],
    -(3 * log(1 / 4) + log(3 / 4)) / 4,
    tolerance = 1e-5
  )
  expect_identical(cv$model, c("a", "b"))
  expect_equal(cv$difference, c(0, 0))
  expect_true(is.na(cv$lower[1]))
  expect_false(cv$excludes_zero[2])
  refuse <- function(...) {
    expect_error(transition_cv(...), class = "tna_error_input")
  }
  refuse(plain)
  refuse(plain, 1)
  refuse(plain, transition_regression(d, actor = "x"))
  expect_error(transition_cv(plain, plain, folds = 3), "folds")
  expect_error(transition_cv(plain, plain, folds = 2, epsilon = 1), "epsilon")
})

test_that("a level that a training fold never saw is raised to epsilon", {
  d <- transform(hand, x = as.character(x), id = x)
  fit <- transition_regression(d, "x", "id")
  set.seed(1)
  cv <- transition_cv(fit, fit, folds = 3, iter = 10)
  expect_identical(cv$floored, c(12L, 12L))
  expect_equal(cv$log_loss[1], -log(1e-6))
})

test_that("simulated sequences follow the data and are reproducible", {
  fit <- transition_regression(reg_model, "progress", actor = "Group")
  set.seed(99)
  before <- stats::runif(1)
  set.seed(99)
  drawn <- simulate(fit, nsim = 2, seed = 5)
  expect_identical(stats::runif(1), before)
  expect_identical(drawn, simulate(fit, nsim = 2, seed = 5))
  one <- drawn[drawn$sim == 1L, ]
  observed <- fit$transitions
  observed <- observed[order(observed$sequence, observed$position), ]
  expect_identical(
    as.character(one$from[!duplicated(one$sequence)]),
    as.character(observed$from[!duplicated(observed$sequence)])
  )
  inside <- one$sequence[-1L] == one$sequence[-nrow(one)]
  expect_identical(
    as.character(one$to[-nrow(one)][inside]),
    as.character(one$from[-1L][inside])
  )
  expect_error(simulate(fit, nsim = 0), "nsim")
})

test_that("a simulated sequence starts again after a gap", {
  gap <- data.frame(
    sequence = rep(1:12, each = 2),
    position = c(1, 3),
    from = c("A", "B"),
    to = c("B", "A"),
    x = rep(1:3, 8)
  )
  drawn <- simulate(transition_regression(gap, "x"), seed = 1)
  expect_identical(as.character(drawn$from), rep(c("A", "B"), 12))
  gap$position <- NULL
  expect_error(
    simulate(transition_regression(gap, "x")),
    class = "tna_error_input"
  )
})

# Mixed models ----

test_that("random intercepts are fitted and read by the other functions", {
  skip_on_cran()
  skip_if_not_installed("glmmTMB", "1.1.9")
  fit <- transition_regression(
    reg_model,
    covariates = "Achiever",
    actor = "Group",
    mixed = TRUE
  )
  expect_s3_class(fit, "tna_transition_mixed")
  expect_output(print(fit), "Mixed transition regression")
  s <- summary(fit)
  expect_equal(sum(s$transitions), nobs(fit))
  expect_true(all(s$sd_actor >= 0 & s$share_actor + s$share_unit < 1))
  expect_equal(summary(update(fit, unit = "sequence")), s)
  nets <- predicted_network(fit, "Achiever")
  expect_s3_class(nets, "group_tna")
  expect_equal(unname(rowSums(nets[[1]]$weights)), rep(1, 9), tolerance = 1e-8)
  set.seed(4)
  forward <- transition_effects(fit, iter = 50, sort = FALSE)
  # The point estimates are those of the predicted networks
  expect_equal(
    forward$prob_comparison,
    nets[[2]]$weights[cbind(forward$from, forward$to)]
  )
  backward <- transition_effects(
    fit,
    "Achiever",
    values = c("Low", "High"),
    iter = 50,
    sort = FALSE
  )
  expect_equal(forward$difference, -backward$difference)
  expect_true(all(forward$lower <= forward$upper))
  expect_error(logLik(fit), class = "tna_error_input")
  drawn <- simulate(fit, seed = 1)
  expect_identical(drawn, simulate(fit, seed = 1))
  plain <- transition_regression(reg_model, "Achiever", actor = "Group")
  set.seed(1)
  cv <- transition_cv(plain, fit, fit, folds = 2, iter = 20)
  expect_true(all(is.finite(cv$log_loss)))
  expect_equal(cv$log_loss[2], cv$log_loss[3])
  # The covariates of a mixed model are constant within a sequence
  expect_error(
    transition_regression(reg_model, "progress", "Group", mixed = TRUE),
    class = "tna_error_input"
  )
  expect_error(
    transition_regression(
      reg_model, "Achiever", "Group",
      unit = "position", mixed = TRUE
    ),
    class = "tna_error_input"
  )
})

test_that("a mixed model reads small tables and split covariates", {
  skip_on_cran()
  skip_if_not_installed("glmmTMB", "1.1.9")
  d <- transform(hand, id = rep(1:6, 2))
  fit <- suppressWarnings(
    transition_regression(d, "x", "id", mixed = TRUE, within_between = "x")
  )
  expect_identical(fit$covariates, c("x_between", "x_within"))
  # One unit per actor: only the intercept of the actor
  single <- suppressWarnings(
    transition_regression(transform(hand, id = 1:12), "x", "id", mixed = TRUE)
  )
  expect_true(is.na(summary(single)$sd_unit[1]))
  curve <- transition_curve(single, "x", at = c(1, 3), iter = 20)
  expect_equal(nrow(curve), 4L)
  # One next state: nothing to fit
  lonely <- transition_regression(
    transform(d, to = "A"), "x", "id",
    mixed = TRUE
  )
  expect_equal(transition_effects(lonely, iter = 10)$difference, 0)
})

test_that("a saved fit is summarized in a new session", {
  skip_on_cran()
  fit <- transition_regression(hand, "x")
  method <- summary.tna_transition_regression
  environment(method) <- globalenv()
  files <- tempfile(
    c("fit", "script", "out"),
    fileext = c(".rds", ".R", ".rds")
  )
  on.exit(unlink(files))
  saveRDS(list(fit = fit, method = method), files[1])
  writeLines(
    c(
      "a <- commandArgs(TRUE)",
      "x <- readRDS(a[1])",
      "stopifnot(!isNamespaceLoaded('nnet'))",
      "saveRDS(x$method(x$fit), a[2])"
    ),
    files[2]
  )
  status <- system2(
    file.path(R.home("bin"), "Rscript"),
    shQuote(files[c(2, 1, 3)]),
    stdout = FALSE,
    stderr = FALSE
  )
  expect_identical(status, 0L)
  expect_equal(readRDS(files[3]), summary(fit))
})
