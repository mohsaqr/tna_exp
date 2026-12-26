# rtna(): the multinomial logit of the next state per origin state, its coefficients, log-likelihood and
# deviance, the predicted networks, the probability changes of transition_effects() and the curves of
# transition_curve() with their bootstrap limits, and coef_table(). Against Nestimate's
# transition_regression() on the same model of group_regulation_long.
# The two packages share the numerical core: tna's R/transition_regression_core.R is written from
# Nestimate's file of that name (Nestimate's local_testing_and_equivalence/sync-rtna-core.R), so the same
# code runs on the same counts and, under one seed, on the same bootstrap draws. This file is the gate on
# the rest: what each package does before and after that core (the transitions and covariates it reads,
# the estimator of each state, the tables). Nestimate is internal (the owner's package): the rows are
# shown and not counted.
# Tolerance, fixed before the run: 1e-12 scaled (|a - e| / max(1, |e|)), since nothing but the order of
# floating-point operations in the tables can differ. A probe before the core was shared gave 0 on every
# number except the Firth coefficients (4e-10: tna then fitted one row per next state, Nestimate one row
# per covariate pattern).

rtna_model <- ftna(prepare_data(group_regulation_long, action = "Action", actor = "Actor", time = "Time"))
rtna_tolerance <- 1e-12

#' The same regression fitted by both packages
#'
#' @param ... Arguments of rtna() and Nestimate::transition_regression() after the model.
#' @return A list: `ours` (tna) and `theirs` (Nestimate).
rtna_pair <- function(...) {
  list(ours = rtna(rtna_model, actor = "Group", ...),
       theirs = Nestimate::transition_regression(rtna_model, actor = "Group", ...))
}

#' Compare the coefficients, log-likelihood and per-state rows of a pair of fits
#'
#' @param pair The result of rtna_pair().
#' @param label What was fitted, for the quantity.
#' @return `NULL`, invisibly; called for its expectations.
expect_same_fit <- function(pair, label) {
  expect_reference(subset(coef(pair$ours), select = c(from, to, term, estimate)),
                   subset(coef(pair$theirs), select = c(from, to, term, estimate)),
                   reference = "Nestimate", covers = c("rtna()", "coef.tna_transition_regression()"),
                   quantity = sprintf("coefficients, %s", label), tolerance = rtna_tolerance, measure = "scaled",
                   key = c("from", "to", "term"))
  expect_reference(as.numeric(logLik(pair$ours)), as.numeric(logLik(pair$theirs)), reference = "Nestimate",
                   covers = c("rtna()", "logLik.tna_transition_regression()"),
                   quantity = sprintf("log-likelihood, %s", label), tolerance = rtna_tolerance, measure = "scaled")
  rows <- c("from", "transitions", "targets", "parameters", "deviance")
  expect_reference(subset(summary(pair$ours), select = rows), subset(summary(pair$theirs), select = rows),
                   reference = "Nestimate", covers = c("rtna()", "summary.tna_transition_regression()"),
                   quantity = sprintf("transitions, next states, parameters and deviance per origin state, %s", label),
                   tolerance = rtna_tolerance, measure = "scaled", key = "from")
  expect_identical(summary(pair$ours)$estimator, summary(pair$theirs)$estimator)
  invisible(NULL)
}

test_that("coefficients, log-likelihood and deviance agree with Nestimate for every estimator", {
  skip_without_reference("Nestimate")
  # the penalised states make both packages warn that AIC and BIC are approximate
  suppressWarnings({
    expect_same_fit(rtna_pair(covariates = c("Achiever", "progress")), "automatic estimator")
    expect_same_fit(rtna_pair(covariates = c("Achiever", "progress"), estimator = "penalized"), "penalised")
    expect_same_fit(rtna_pair(covariates = c("Achiever", "progress"), estimator = "multinom"), "maximum likelihood")
    expect_same_fit(rtna_pair(covariates = "Achiever", estimator = "firth"), "Firth")
    expect_same_fit(rtna_pair(covariates = "progress", within_between = "progress"), "progress within and between groups")
    expect_same_fit(rtna_pair(covariates = c("Achiever", "progress"), standardize = FALSE), "covariates not standardized")
  })
})

test_that("predicted networks and coefficient tables agree with Nestimate", {
  skip_without_reference("Nestimate")
  pair <- rtna_pair(covariates = c("Achiever", "progress"))
  expect_reference(predicted_network(pair$ours, term = "Achiever", value = "High")$weights,
                   Nestimate::predicted_network(pair$theirs, term = "Achiever", value = "High")$weights,
                   reference = "Nestimate", covers = "predicted_network()",
                   quantity = "predicted transition probabilities of high achievers", tolerance = rtna_tolerance)
  expect_reference(predicted_network(pair$ours, term = "progress", value = 0.5)$weights,
                   Nestimate::predicted_network(pair$theirs, term = "progress", value = 0.5)$weights,
                   reference = "Nestimate", covers = "predicted_network()",
                   quantity = "predicted transition probabilities at progress 0.5", tolerance = rtna_tolerance)
  shown <- c("from", "to", "term", "estimate", "std_error", "statistic", "lower", "upper", "odds_ratio", "p")
  expect_reference(subset(as.data.frame(coef_table(pair$ours)), select = shown),
                   subset(as.data.frame(Nestimate::coef_table(pair$theirs)), select = shown),
                   reference = "Nestimate", covers = "coef_table()",
                   quantity = "estimates, standard errors, Wald limits, odds ratios and p-values",
                   tolerance = rtna_tolerance, measure = "scaled", key = c("from", "to", "term"))
})

test_that("probability changes and their bootstrap limits agree with Nestimate under one seed", {
  skip_without_reference("Nestimate")
  pair <- rtna_pair(covariates = c("Achiever", "progress"))
  set.seed(1)
  ours <- as.data.frame(transition_effects(pair$ours, term = "Achiever", iter = 50))
  set.seed(1)
  theirs <- as.data.frame(Nestimate::transition_effects(pair$theirs, term = "Achiever", iter = 50))
  shown <- c("from", "to", "prob_reference", "prob_comparison", "difference", "lower", "upper", "ratio",
             "ratio_lower", "ratio_upper", "resamples")
  expect_reference(subset(ours, select = shown), subset(theirs, select = shown), reference = "Nestimate",
                   covers = c("transition_effects()", "as.data.frame.tna_transition_effects()"),
                   quantity = "probability change from low to high achievers, percentile limits of 50 resamples of groups",
                   tolerance = rtna_tolerance, measure = "scaled", key = c("from", "to"))
  expect_identical(ours$excludes_zero, theirs$excludes_zero)
})

test_that("curves over a numeric covariate and their bootstrap limits agree with Nestimate under one seed", {
  skip_without_reference("Nestimate")
  pair <- rtna_pair(covariates = c("Achiever", "progress"))
  set.seed(1)
  ours <- summary(transition_curve(pair$ours, term = "progress", iter = 50))
  set.seed(1)
  theirs <- summary(Nestimate::transition_curve(pair$theirs, term = "progress", iter = 50))
  shown <- c("from", "to", "start", "end", "change", "lower", "upper")
  expect_reference(subset(data.frame(ours), select = shown), subset(data.frame(theirs), select = shown),
                   reference = "Nestimate", covers = c("transition_curve()", "summary.tna_transition_curve()"),
                   quantity = "transition probability at the start and end of progress, its change and limits",
                   tolerance = rtna_tolerance, measure = "scaled", key = c("from", "to"))
})

# What follows is outside the shared core: the table of transitions, the scope of the transitions, the
# cross-validation, the simulation and the mixed models (fitted by glmmTMB in both packages).
# Tolerances, fixed before the run:
# - 1e-12 scaled for the tables, the cross-validation and the simulation: counts, words, shares and, under
#   one seed, the same folds and draws; only the order of floating-point operations can differ.
# - 1e-8 scaled for the mixed models: each package builds the Poisson table of an origin state itself and
#   hands it to glmmTMB, an iterative optimiser, so the estimates are equal only as far as the two tables
#   are the same rows in the same order; 1e-8 is far below the precision the optimiser stops at and would
#   show any difference in what is fitted.
rtna_mixed_tolerance <- 1e-8

# Six groups (60 sequences) for the tables that are compared row by row, 30 groups for the mixed models
rtna_small <- ftna(prepare_data(subset(group_regulation_long, Group %in% c(1:3, 101:103)),
                                action = "Action", actor = "Actor", time = "Time"))
rtna_thirty <- ftna(prepare_data(subset(group_regulation_long, Group %in% c(1:15, 101:115)),
                                 action = "Action", actor = "Actor", time = "Time"))
# A numeric covariate of the actor, constant within a sequence as a mixed model needs it
rtna_scores <- transform(unique(subset(group_regulation_long, select = Actor)), score = Actor %% 5)

test_that("the table of transitions agrees with Nestimate", {
  skip_without_reference("Nestimate")
  shown <- c("sequence", "position", "from", "to", "Actor", "Achiever", "Group", "Course", "progress")
  expect_reference(subset(transition_data(rtna_small), select = shown),
                   subset(Nestimate::transition_data(rtna_small), select = shown),
                   reference = "Nestimate", covers = "transition_data()",
                   quantity = "origin and next state, covariates and progress of every transition",
                   tolerance = rtna_tolerance, measure = "scaled", key = c("sequence", "position"))
  joined <- c("sequence", "position", "from", "to", "score", "progress")
  expect_reference(subset(transition_data(rtna_small, covariate_data = rtna_scores, by = "Actor"), select = joined),
                   subset(Nestimate::transition_data(rtna_small, covariate_data = rtna_scores, by = "Actor"),
                          select = joined),
                   reference = "Nestimate", covers = "transition_data()",
                   quantity = "transitions with a covariate joined by actor",
                   tolerance = rtna_tolerance, measure = "scaled", key = c("sequence", "position"))
})

test_that("the transitions within and between units agree with Nestimate", {
  skip_without_reference("Nestimate")
  events <- data.frame(chat = c(1, 1, 1, 1, 2, 2, 2), message = c(1, 1, 2, 3, 4, 5, 5),
                       code = c("ask", "code", "explain", "ask", "ask", "explain", "example"))
  expect_reference(transition_scope(events, action = "code", actor = "chat", unit = "message"),
                   Nestimate::transition_scope(events, action = "code", actor = "chat", unit = "message"),
                   reference = "Nestimate", covers = "transition_scope()",
                   quantity = "transitions within and between messages per edge",
                   tolerance = rtna_tolerance, measure = "scaled", key = c("from", "to"))
  expect_reference(
    unlist(transition_scope(group_regulation_long, action = "Action", actor = "Actor", unit = "Group",
                            time = "Time", by_edge = FALSE)),
    unlist(Nestimate::transition_scope(group_regulation_long, action = "Action", actor = "Actor",
                                       unit = "Group", time = "Time", by_edge = FALSE)),
    reference = "Nestimate", covers = "transition_scope()",
    quantity = "all transitions of the regulation data within and between groups",
    tolerance = rtna_tolerance, measure = "scaled")
})

test_that("the number of transitions and the significant changes agree with Nestimate", {
  skip_without_reference("Nestimate")
  pair <- rtna_pair(covariates = c("Achiever", "progress"))
  expect_reference(nobs(pair$ours), nobs(pair$theirs), reference = "Nestimate",
                   covers = "nobs.tna_transition_regression()", quantity = "number of transitions fitted",
                   tolerance = rtna_tolerance)
  set.seed(1)
  ours <- transition_effects(pair$ours, term = "Achiever", iter = 50)
  set.seed(2)
  ours_again <- transition_effects(pair$ours, term = "Achiever", iter = 50)
  set.seed(1)
  theirs <- Nestimate::transition_effects(pair$theirs, term = "Achiever", iter = 50)
  set.seed(2)
  theirs_again <- Nestimate::transition_effects(pair$theirs, term = "Achiever", iter = 50)
  shown <- c("from", "to", "prob_reference", "prob_comparison", "difference", "lower", "upper")
  expect_reference(subset(data.frame(summary(ours)), select = shown),
                   subset(data.frame(summary(theirs)), select = shown),
                   reference = "Nestimate", covers = "summary.tna_transition_effects()",
                   quantity = "changes whose interval excludes zero, low to high achievers",
                   tolerance = rtna_tolerance, measure = "scaled", key = c("from", "to"))
  expect_reference(unlist(effects_agreement(ours, ours_again)),
                   unlist(Nestimate::effects_agreement(theirs, theirs_again)),
                   reference = "Nestimate", covers = "effects_agreement()",
                   quantity = "agreement of the changes under two seeds",
                   tolerance = rtna_tolerance, measure = "scaled")
})

test_that("cross-validation by groups agrees with Nestimate under one seed", {
  skip_without_reference("Nestimate")
  plain <- rtna_pair()
  timed <- rtna_pair(covariates = "progress")
  set.seed(1)
  ours <- transition_cv(plain = plain$ours, timed = timed$ours, folds = 5, iter = 200)
  set.seed(1)
  theirs <- Nestimate::transition_cv(plain = plain$theirs, timed = timed$theirs, folds = 5, iter = 200)
  shown <- c("model", "parameters", "transitions", "actors", "log_loss", "floored", "difference", "lower",
             "upper", "excludes_zero")
  expect_reference(subset(ours, select = shown), subset(theirs, select = shown), reference = "Nestimate",
                   covers = "transition_cv()",
                   quantity = "held-out log loss in 5 folds of groups, its difference and limits of 200 resamples",
                   tolerance = rtna_tolerance, measure = "scaled", key = "model")
})

test_that("simulated transitions agree with Nestimate under one seed", {
  skip_without_reference("Nestimate")
  ours <- rtna(rtna_small, covariates = "progress", actor = "Group")
  theirs <- Nestimate::transition_regression(rtna_small, covariates = "progress", actor = "Group")
  shown <- c("sim", "sequence", "position", "Group", "from", "to", "progress")
  expect_reference(subset(simulate(ours, nsim = 2, seed = 1), select = shown),
                   subset(simulate(theirs, nsim = 2, seed = 1), select = shown),
                   reference = "Nestimate", covers = "simulate.tna_transition_regression()",
                   quantity = "two simulated copies of the transitions of six groups",
                   tolerance = rtna_tolerance, measure = "scaled", key = c("sim", "sequence", "position"))
})

test_that("mixed models agree with Nestimate", {
  skip_without_reference(c("Nestimate", "glmmTMB"))
  ours <- rtna(rtna_thirty, covariates = c("Achiever", "score"), actor = "Group", covariate_data = rtna_scores,
               by = "Actor", mixed = TRUE)
  theirs <- Nestimate::transition_regression(rtna_thirty, covariates = c("Achiever", "score"), actor = "Group",
                                             covariate_data = rtna_scores, by = "Actor", mixed = TRUE)
  expect_reference(subset(coef(ours), select = c(from, to, term, estimate)),
                   subset(coef(theirs), select = c(from, to, term, estimate)),
                   reference = "Nestimate", covers = c("rtna()", "coef.tna_transition_mixed()"),
                   quantity = "coefficients, mixed model", tolerance = rtna_mixed_tolerance, measure = "scaled",
                   key = c("from", "to", "term"))
  expect_reference(summary(ours), summary(theirs), reference = "Nestimate",
                   covers = c("rtna()", "summary.tna_transition_mixed()"),
                   quantity = "units, convergence, standard deviations and shares of actors and sequences",
                   tolerance = rtna_mixed_tolerance, measure = "scaled", key = "from")
  expect_reference(nobs(ours), nobs(theirs), reference = "Nestimate", covers = "nobs.tna_transition_mixed()",
                   quantity = "number of transitions fitted, mixed model", tolerance = rtna_tolerance)
  expect_reference(predicted_network(ours, term = "Achiever", value = "High")$weights,
                   Nestimate::predicted_network(theirs, term = "Achiever", value = "High")$weights,
                   reference = "Nestimate", covers = "predicted_network()",
                   quantity = "predicted transition probabilities of high achievers, mixed model",
                   tolerance = rtna_mixed_tolerance)
  shown <- c("from", "to", "term", "estimate", "std_error", "statistic", "lower", "upper", "odds_ratio", "p")
  expect_reference(subset(as.data.frame(coef_table(ours)), select = shown),
                   subset(as.data.frame(Nestimate::coef_table(theirs)), select = shown),
                   reference = "Nestimate", covers = "coef_table()",
                   quantity = "estimates, standard errors, Wald limits, odds ratios and p-values, mixed model",
                   tolerance = rtna_mixed_tolerance, measure = "scaled", key = c("from", "to", "term"))
  set.seed(1)
  our_effects <- as.data.frame(transition_effects(ours, term = "Achiever", iter = 50))
  set.seed(1)
  their_effects <- as.data.frame(Nestimate::transition_effects(theirs, term = "Achiever", iter = 50))
  changes <- c("from", "to", "prob_reference", "prob_comparison", "difference", "lower", "upper", "ratio",
               "ratio_lower", "ratio_upper")
  expect_reference(subset(our_effects, select = changes), subset(their_effects, select = changes),
                   reference = "Nestimate",
                   covers = c("transition_effects()", "as.data.frame.tna_transition_effects()"),
                   quantity = "probability change from low to high achievers, mixed model, limits of 50 draws",
                   tolerance = rtna_mixed_tolerance, measure = "scaled", key = c("from", "to"))
  set.seed(1)
  our_curve <- summary(transition_curve(ours, term = "score", iter = 50))
  set.seed(1)
  their_curve <- summary(Nestimate::transition_curve(theirs, term = "score", iter = 50))
  ends <- c("from", "to", "start", "end", "change", "lower", "upper")
  expect_reference(subset(data.frame(our_curve), select = ends), subset(data.frame(their_curve), select = ends),
                   reference = "Nestimate", covers = c("transition_curve()", "summary.tna_transition_curve()"),
                   quantity = "transition probability at the lowest and highest score, mixed model, its change and limits",
                   tolerance = rtna_mixed_tolerance, measure = "scaled", key = c("from", "to"))
  drawn <- c("sim", "sequence", "position", "Group", "from", "to", "Achiever", "score")
  expect_reference(subset(simulate(ours, seed = 1), select = drawn), subset(simulate(theirs, seed = 1), select = drawn),
                   reference = "Nestimate", covers = "simulate.tna_transition_mixed()",
                   quantity = "one simulated copy of the transitions of 30 groups, mixed model",
                   tolerance = rtna_mixed_tolerance, measure = "scaled", key = c("sim", "sequence", "position"))
  our_plain <- rtna(rtna_thirty, covariates = "Achiever", actor = "Group")
  their_plain <- Nestimate::transition_regression(rtna_thirty, covariates = "Achiever", actor = "Group")
  set.seed(1)
  our_cv <- transition_cv(plain = our_plain, mixed = ours, folds = 3, iter = 200)
  set.seed(1)
  their_cv <- Nestimate::transition_cv(plain = their_plain, mixed = theirs, folds = 3, iter = 200)
  expect_reference(our_cv, their_cv, reference = "Nestimate", covers = "transition_cv()",
                   quantity = "held-out log loss of a mixed model beside a plain one, 3 folds of groups",
                   tolerance = rtna_mixed_tolerance, measure = "scaled", key = "model")
})
