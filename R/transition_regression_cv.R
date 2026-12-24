# Comparison of transition regressions on actors left out of the fit.

#' Compare Transition Regressions on Held-Out Actors
#'
#' `transition_cv()` compares transition regressions by how well they predict
#' the transitions of actors that were left out when the models were fitted.
#' Each row of the result is one model. `AIC()` and `BIC()` compare models on
#' the data they were fitted to and assume that the transitions are independent;
#' leaving out whole actors does neither.
#'
#' The actors are divided at random into `folds` groups of nearly equal size,
#' the same for every model. For each group, every model is fitted again on the
#' other groups and predicts the next state of every transition of the actors
#' that were left out. With `estimator = "auto"`, the estimator of each origin
#' state is chosen again in every fit, so the actors left out have no part in
#' it. Call `set.seed()` first to reproduce the division.
#'
#' The log loss of a model is the mean of minus the log of the probability that
#' it gave to the next state that occurred. Lower is better. A next state that a
#' model never saw after an origin state has probability zero, and so has every
#' next state at a level of a categorical covariate that it never saw there. A
#' probability below `epsilon` is raised to `epsilon`, because the log of zero
#' is infinite.
#'
#' The interval of a difference comes from resampling the actors with their
#' losses, without fitting the models again. It reflects how consistently one
#' model predicts better across actors. It treats the division into groups as
#' fixed, so another division can give a somewhat different result.
#'
#' @export
#' @family regression
#' @param ... Two or more fitted models from [transition_regression()], with or
#'   without `mixed = TRUE`, of the same transitions and with the same `actor`.
#'   Named arguments name the models in the result. The first model is the one
#'   that the others are compared with.
#' @param folds An `integer` between 2 and the number of actors, the number of
#'   groups. The default is 10.
#' @param iter An `integer`, the number of resamples of actors for the interval.
#'   The default is 2000.
#' @param level A `numeric` value, the confidence level of the interval. The
#'   default is 0.95.
#' @param epsilon A `numeric` value, the smallest predicted probability used in
#'   the log loss. The default is `1e-6`.
#'
#' @return A `data.frame` with one row per model and the columns:
#'
#'   * `model`: The name of the model.
#'   * `parameters`: The number of coefficients. For a mixed model, the fixed
#'     effects and the standard deviations.
#'   * `transitions`, `actors`: The number of transitions and of actors.
#'   * `log_loss`: The log loss per transition of the actors left out.
#'   * `floored`: The number of transitions whose predicted probability was
#'     raised to `epsilon`.
#'   * `difference`: The log loss minus that of the first model. A negative
#'     value means that the model predicts better than the first.
#'   * `lower`, `upper`: The interval of the difference, `NA` for the first
#'     model.
#'   * `excludes_zero`: Whether the interval lies entirely above or below zero.
#'
#' @section Mixed models:
#' The random intercepts of an actor who was left out are unknown. The
#' probabilities are therefore averaged over 1000 draws of the intercepts from
#' their fitted normal distribution. The mixed models that are compared share
#' these draws. In an origin state where no covariate varies among the
#' transitions of a fit, the proportions of those transitions are the
#' prediction. A coefficient that a fit cannot estimate is set to zero, with a
#' warning of class `tna_warning_collinear`.
#'
#' @section Errors:
#' An error of class `tna_error_input` is raised when fewer than two models are
#' given, when one of them is not a transition regression, or when they do not
#' share their transitions and `actor`.
#'
#' @seealso [transition_regression()] to fit the models, and
#'   [logLik()][logLik.tna_transition_regression] for `AIC()` and `BIC()`.
#'
#' @references Roberts, D. R., Bahn, V., Ciuti, S., et al. (2017).
#'   Cross-validation strategies for data with temporal, spatial, hierarchical,
#'   or phylogenetic structure. *Ecography*, 40(8), 913-929.
#'   \doi{10.1111/ecog.02881}
#' @examplesIf requireNamespace("nnet", quietly = TRUE)
#' prepared <- prepare_data(
#'   group_regulation_long,
#'   action = "Action",
#'   actor = "Actor",
#'   time = "Time"
#' )
#' model <- ftna(prepared)
#' plain <- transition_regression(model, actor = "Group")
#' timed <- transition_regression(model, covariates = "progress", actor = "Group")
#' set.seed(1)
#' # Does progress help to predict the transitions of new groups?
#' transition_cv(plain, timed, folds = 3, iter = 200)
#'
transition_cv <- function(
  ...,
  folds = 10L,
  iter = 2000L,
  level = 0.95,
  epsilon = 1e-6
) {
  fits <- list(...)
  labels <- tr_cv_labels(fits, as.list(substitute(list(...)))[-1L])
  tr_cv_check(fits, folds, iter, level, epsilon)
  first <- fits[[1L]]
  actor <- as.character(first$transitions[[first$actor]])
  ids <- unique(actor)
  # one assignment of actors to folds, shared by every model
  fold_of <- stats::setNames(sample(rep_len(seq_len(folds), length(ids))), ids)
  # one set of draws of the random effects serves every mixed model, so that
  # two equal models predict alike and their difference is not integration
  # noise
  mixed <- vapply(fits, inherits, logical(1), what = "tna_transition_mixed")
  z <- if (any(mixed)) {
    matrix(stats::rnorm(1000L * nlevels(first$transitions$from)), 1000L)
  } else {
    NULL
  }
  held_out <- lapply(
    fits,
    tr_cv_log_probability,
    fold = unname(fold_of[actor]),
    folds = folds,
    z = z
  )
  loss <- vapply(
    held_out,
    function(p) -log(pmax(p, epsilon)),
    numeric(length(actor))
  )
  per_actor <- rowsum(loss, actor, reorder = TRUE)
  sizes <- as.vector(rowsum(rep(1, length(actor)), actor, reorder = TRUE))
  gaps <- per_actor - per_actor[, 1L]
  draws <- tr_cv_draws(gaps, sizes, iter)
  a <- (1 - level) / 2
  lower <- apply(draws, 2L, stats::quantile, probs = a, names = FALSE)
  upper <- apply(draws, 2L, stats::quantile, probs = 1 - a, names = FALSE)
  reference <- seq_along(fits) == 1L
  data.frame(
    model = labels,
    parameters = vapply(
      fits,
      function(f) {
        if (inherits(f, "tna_transition_mixed")) {
          sum(tm_parameters(f))
        } else {
          sum(summary(f)$parameters)
        }
      },
      integer(1)
    ),
    transitions = length(actor),
    actors = length(ids),
    log_loss = colSums(per_actor) / sum(sizes),
    floored = as.integer(colSums(vapply(
      held_out,
      function(p) p < epsilon,
      logical(length(actor))
    ))),
    difference = colSums(gaps) / sum(sizes),
    lower = ifelse(reference, NA_real_, lower),
    upper = ifelse(reference, NA_real_, upper),
    excludes_zero = ifelse(reference, NA, lower > 0 | upper < 0),
    row.names = NULL
  )
}

#' The names of the models: argument names where given, otherwise the
#' expressions.
#' @noRd
tr_cv_labels <- function(fits, calls) {
  given <- names(fits) %||% rep("", length(fits))
  written <- vapply(
    calls,
    function(e) paste(deparse(e), collapse = ""),
    character(1)
  )
  make.unique(ifelse(nzchar(given), given, written))
}

tr_cv_check <- function(fits, folds, iter, level, epsilon) {
  if (length(fits) < 2L) {
    stop_(
      "Give at least two transition regressions to compare.",
      class = "tna_error_input"
    )
  }
  if (
    !all(vapply(
      fits,
      inherits,
      logical(1),
      what = c("tna_transition_regression", "tna_transition_mixed")
    ))
  ) {
    stop_(
      "Every model must be a transition regression
       ({.fn transition_regression}).",
      class = "tna_error_input"
    )
  }
  first <- fits[[1L]]
  same <- vapply(
    fits,
    function(f) {
      identical(f$actor, first$actor) &&
        nrow(f$transitions) == nrow(first$transitions) &&
        identical(
          as.character(f$transitions$from),
          as.character(first$transitions$from)
        ) &&
        identical(
          as.character(f$transitions$to),
          as.character(first$transitions$to)
        ) &&
        identical(
          as.character(f$transitions[[f$actor]]),
          as.character(first$transitions[[first$actor]])
        )
    },
    logical(1)
  )
  if (!all(same)) {
    stop_(
      "The models must be fitted to the same transitions with the same
       {.arg actor}.",
      class = "tna_error_input"
    )
  }
  n_actors <- length(unique(first$transitions[[first$actor]]))
  stopifnot_(
    checkmate::test_int(folds, lower = 2, upper = n_actors),
    "Argument {.arg folds} must be a single {.cls integer} between 2 and the
     number of actors ({n_actors})."
  )
  check_range(iter, type = "integer", lower = 2)
  tr_check_level(level)
  stopifnot_(
    checkmate::test_number(epsilon) && epsilon > 0 && epsilon < 1,
    "Argument {.arg epsilon} must be a single {.cls numeric} value between 0
     and 1."
  )
}

#' The predicted probability of each transition's destination from a refit that
#' left its actor's fold out. An origin state absent from a training set
#' predicts nothing (zero).
#' @noRd
tr_cv_log_probability <- function(fit, fold, folds, z = NULL) {
  if (inherits(fit, "tna_transition_mixed")) {
    return(tm_cv_log_probability(fit, fold, folds, z))
  }
  trans <- fit$transitions
  states <- levels(trans$from)
  to <- match(as.character(trans$to), states)
  parts <- lapply(seq_len(folds), function(k) {
    test <- which(fold == k)
    train <- trans[fold != k, , drop = FALSE]
    # "auto" is decided again on the training actors: decided on all of them,
    # it would carry the outcomes of the left-out actors into the refit
    refit <- if (is.null(fit$requested)) {
      tr_fit_rows(train, fit$covariates, fit$estimator, isTRUE(fit$standardize))
    } else {
      tr_fit_model(
        train,
        fit$covariates,
        fit$requested,
        isTRUE(fit$standardize)
      )$fits
    }
    from <- as.character(trans$from[test])
    values <- lapply(states[states %in% from], function(s) {
      rows <- test[from == s]
      test_rows <- trans[rows, , drop = FALSE]
      known <- tm_supported(
        test_rows,
        train[train$from == s, , drop = FALSE],
        fit$covariates
      )
      predicted <- matrix(NA_real_, length(rows), length(states))
      if (any(known)) {
        predicted[known, ] <- tr_predict_row(
          refit[[s]],
          test_rows[known, , drop = FALSE],
          states
        )
      }
      probability <- predicted[cbind(seq_along(rows), to[rows])]
      data.frame(
        row = rows,
        probability = ifelse(is.na(probability), 0, probability)
      )
    })
    do.call(rbind, values)
  })
  all_rows <- do.call(rbind, parts)
  out <- numeric(nrow(trans))
  out[all_rows$row] <- all_rows$probability
  out
}

#' Resample actors: the difference in log loss per transition, per model, in
#' each draw.
#' @noRd
tr_cv_draws <- function(gaps, sizes, iter) {
  n <- length(sizes)
  picks <- matrix(sample.int(n, n * iter, replace = TRUE), nrow = iter)
  totals <- vapply(
    seq_len(ncol(gaps)),
    function(m) rowSums(matrix(gaps[picks, m], nrow = iter)),
    numeric(iter)
  )
  matrix(totals, nrow = iter) / rowSums(matrix(sizes[picks], nrow = iter))
}
