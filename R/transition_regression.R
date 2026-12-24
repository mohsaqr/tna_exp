# Transition regression: one multinomial logit of the next state per current
# state, with covariates. With no covariates the fitted probabilities are the
# relative TNA weights. Predicted networks average the fitted probabilities
# over each state's observed departures (g-computation); contrasts get
# cluster-bootstrap intervals.

# Fitting ---------------------------------------------------------------------

# normal(0, 5) prior: nnet's decay adds decay * sum(beta^2) to the negative
# log-likelihood
tr_penalty_decay <- 1 / (2 * 5^2)

#' Mean and standard deviation of each numeric covariate over one state's
#' departures. A factor's 0/1 columns have no units and stay as they are.
#' @noRd
tr_standardizer <- function(d, standardize = TRUE) {
  if (!standardize) {
    return(list(center = numeric(0), scale = numeric(0)))
  }
  numeric_vars <- names(d)[vapply(d, is.numeric, logical(1))]
  list(
    center = vapply(d[numeric_vars], mean, numeric(1)),
    scale = vapply(d[numeric_vars], stats::sd, numeric(1))
  )
}

#' The matrix taking coefficients in original units (intercept first) to those
#' on the standardized covariates: a slope is multiplied by the standard
#' deviation, and the intercept moves to the covariate means.
#' @noRd
tr_unit_matrix <- function(terms, map) {
  to <- diag(length(terms))
  dimnames(to) <- list(terms, terms)
  at <- match(names(map$center), gsub("`", "", terms, fixed = TRUE))
  to[cbind(at, at)] <- map$scale
  to[1L, at] <- map$center
  to
}

#' A fit on standardized covariates, its coefficients written in original
#' units. A multinom's weights written in original units. nnet stores one block
#' per output: an unused bias, then the coefficients.
#' @noRd
tr_original_units <- function(m, map) {
  if (inherits(m, "brmultinom")) {
    if (length(map$center)) {
      # one block per next state, the nuisance parameters aside
      back <- solve(tr_unit_matrix(m$coefNames, map))
      m$coefficients[m$ofInterest] <- back %*%
        matrix(m$coefficients[m$ofInterest], nrow = length(m$coefNames))
    }
    m$standardizer <- map
    return(m)
  }
  if (length(map$center)) {
    back <- solve(tr_unit_matrix(m$vcoefnames, map))
    blocks <- matrix(m$wts, nrow = length(m$vcoefnames) + 1L)
    blocks[-1L, ] <- back %*% blocks[-1L, , drop = FALSE]
    m$wts <- as.vector(blocks)
  }
  m$standardizer <- map
  m
}

tr_fit_rows <- function(trans, covariates, estimator, standardize = TRUE) {
  states <- levels(trans$from)
  if (length(estimator) == 1L) {
    estimator <- stats::setNames(rep(estimator, length(states)), states)
  }
  fits <- lapply(states, function(s) {
    d <- trans[trans$from == s, , drop = FALSE]
    if (nrow(d) == 0L) {
      return(list(empty = TRUE))
    } # state never left
    d$to <- droplevels(d$to)
    if (nlevels(d$to) < 2L) {
      return(list(single = levels(d$to)))
    }
    # a covariate with one value among this state's departures has no effect
    # to estimate
    used <- covariates[vapply(
      covariates,
      function(v) length(unique(d[[v]])) > 1L,
      logical(1)
    )]
    # a level that never occurs among these departures has no coefficient to
    # estimate
    d[used] <- lapply(d[used], function(v) {
      if (is.factor(v)) droplevels(v) else v
    })
    f <- stats::as.formula(paste(
      "to ~",
      if (length(used)) paste(sprintf("`%s`", used), collapse = " + ") else "1"
    ))
    environment(f) <- environment()
    # every level against the first one, whatever the session's contrasts
    # option
    categorical <- used[
      !vapply(used, function(v) is.numeric(d[[v]]), logical(1))
    ]
    coding <- if (length(categorical)) {
      stats::setNames(
        rep(list("contr.treatment"), length(categorical)),
        categorical
      )
    }
    # fitted on counts: one row per covariate pattern and next state, weighted
    # by its count. The counts are looked up in the data first, so their name
    # must not be a covariate's.
    counts <- stats::aggregate(
      list(.n = rep(1L, nrow(d))),
      unname(as.list(d[c("to", used)])),
      sum
    )
    .tna_counts <- counts$.n
    counts <- stats::setNames(counts[-length(counts)], c("to", used))
    # fitted on the standardized covariates and reported in the original
    # units: the prior, and the optimiser's path, then do not depend on a
    # covariate's units or origin (a year)
    map <- tr_standardizer(d[used], standardize)
    standardized <- counts
    standardized[names(map$center)] <- Map(
      function(v, m, s) (v - m) / s,
      counts[names(map$center)],
      map$center,
      map$scale
    )
    ml <- function(decay = 0) {
      m <- nnet::multinom(
        f,
        data = standardized,
        weights = .tna_counts,
        contrasts = coding,
        decay = decay,
        trace = FALSE,
        maxit = 5000,
        reltol = 1e-12
      )
      m$call$data <- quote(counts)
      tr_original_units(m, map)
    }
    switch(
      estimator[[s]],
      firth = tr_original_units(
        brglm2::brmultinom(
          f,
          data = standardized,
          weights = .tna_counts,
          contrasts = coding,
          type = "AS_mean"
        ),
        map
      ),
      penalized = ml(tr_penalty_decay),
      multinom = ml(),
      auto = {
        m <- ml()
        if (!identical(as.integer(m$convergence), 0L)) {
          ml(tr_penalty_decay)
        } else {
          m
        }
      }
    )
  })
  names(fits) <- states
  fits
}

tr_converged <- function(fits) {
  vapply(
    fits,
    function(f) {
      if (isTRUE(f$empty) || !is.null(f$single)) {
        return(TRUE)
      }
      if (inherits(f, "brmultinom")) {
        isTRUE(f$converged)
      } else {
        identical(as.integer(f$convergence), 0L)
      }
    },
    logical(1)
  )
}

#' Within-between decomposition (Curran & Bauer 2011; Bell & Jones 2015): each
#' column in `vars` becomes `<v>_between`, the mean of `v` over the actor's
#' departures from the row's origin state (the rows that origin's model fits),
#' and `<v>_within`, the deviation from that mean. The two replace `v` in
#' `covariates`, in its place. Computed once on the data that is fitted, so a
#' resampled actor keeps its mean and every refit reads the same columns.
#' @noRd
tr_within_between <- function(trans, covariates, vars, actor) {
  if (is.null(vars)) {
    return(list(transitions = trans, covariates = covariates))
  }
  if (!is.character(vars) || !length(vars) || anyDuplicated(vars)) {
    stop_(
      "{.arg within_between} must name covariates, each once.",
      class = "tna_error_input"
    )
  }
  outside <- setdiff(vars, covariates)
  if (length(outside)) {
    stop_(
      "{.arg within_between} names columns that are not in {.arg covariates}:
       {.val {outside}}.",
      class = "tna_error_input"
    )
  }
  numeric_vars <- vapply(vars, function(v) is.numeric(trans[[v]]), logical(1))
  if (!all(numeric_vars)) {
    stop_(
      "{.arg within_between} needs numeric covariates:
       {.val {vars[!numeric_vars]}} {?is/are} not.",
      class = "tna_error_input"
    )
  }
  new_names <- as.vector(rbind(
    paste0(vars, "_between"),
    paste0(vars, "_within")
  ))
  taken <- intersect(new_names, names(trans))
  if (length(taken)) {
    stop_(
      "{.arg within_between} would overwrite the column{?s} {.val {taken}};
       rename {?it/them} first.",
      class = "tna_error_input"
    )
  }
  # Centred over the rows each origin's model weights: the actor's departures
  # from that origin. Centring over sequences instead lets an actor whose
  # departure counts move with the covariate put a between-actor difference
  # into the within slope.
  actor_key <- as.character(trans[[actor]])
  origin_key <- as.character(trans$from)
  parts <- lapply(vars, function(v) {
    between <- stats::ave(trans[[v]], paste(actor_key, origin_key, sep = "\r"))
    list(between, trans[[v]] - between)
  })
  trans[new_names] <- unlist(parts, recursive = FALSE)
  expanded <- lapply(covariates, function(cv) {
    if (cv %in% vars) paste0(cv, c("_between", "_within")) else cv
  })
  list(transitions = trans, covariates = unlist(expanded))
}

#' Does the maximum-likelihood fit of one origin state show separation:
#' covariate values that predict a next state perfectly, so that no finite
#' estimate exists? The information on the separating direction then vanishes
#' and its standard error grows without limit. It is read on the standardized
#' covariates and divided by the inflation that collinear covariates alone
#' produce, which is not separation.
#' @noRd
tr_separated <- function(f, max_se = 10) {
  back <- solve(tr_unit_matrix(f$vcoefnames, f$standardizer))
  z <- stats::model.matrix(f) %*% back
  # collinear columns are left out first: with the others, only separation
  # removes information
  independent <- qr(z)
  kept <- sort(independent$pivot[seq_len(independent$rank)])
  if (length(kept) < 2L) {
    return(FALSE)
  }
  z <- z[, kept, drop = FALSE]
  in_model <- rep(seq_len(ncol(back)) %in% kept, times = length(f$lev) - 1L)
  information <- ct_information(f, back)[in_model, in_model, drop = FALSE]
  covariance <- tryCatch(solve(information, tol = 1e-14), error = function(e) {
    NULL
  })
  if (
    is.null(covariance) ||
      any(!is.finite(diag(covariance)) | diag(covariance) <= 0)
  ) {
    return(TRUE)
  }
  se <- matrix(sqrt(diag(covariance)), nrow = ncol(z))
  # the standard error each slope would have beside the others over that it
  # would have alone
  cross <- crossprod(sweep(
    z[, -1L, drop = FALSE],
    2L,
    colMeans(z[, -1L, drop = FALSE])
  ))
  inflation <- sqrt(pmax(diag(solve(cross, tol = 1e-14)) * diag(cross), 1))
  any(se[-1L, , drop = FALSE] / inflation > max_se)
}

#' The generalized inverse of a symmetric matrix: the inverse on the directions
#' it determines.
#' @noRd
tr_pseudo_inverse <- function(m, tol = 1e-12) {
  e <- eigen(m, symmetric = TRUE)
  kept <- e$values > tol * max(e$values, 0)
  e$vectors[, kept, drop = FALSE] %*%
    (t(e$vectors[, kept, drop = FALSE]) / e$values[kept])
}

#' Which columns of a design matrix have a coefficient of their own: those not
#' a linear combination of the others. Of two identical covariates neither has
#' one.
#' @noRd
tr_estimable <- function(z) {
  size <- sqrt(colSums(z^2))
  s <- svd(sweep(z, 2L, ifelse(size > 0, size, 1), `/`), nu = 0L, nv = ncol(z))
  null <- s$v[,
    c(s$d, rep(0, ncol(z) - length(s$d))) <= 1e-7 * max(s$d),
    drop = FALSE
  ]
  stats::setNames(rowSums(abs(null) > 1e-6) == 0L, colnames(z))
}

#' "auto": maximum likelihood, refitted penalized where it does not converge,
#' the data are separated (`tr_separated()`) or a slope exceeds `max_slope` in
#' absolute value, a numeric covariate's slope being taken per standard
#' deviation, so the choice does not depend on its units. Chosen once on the
#' full data and reused by every bootstrap refit.
#' @noRd
tr_fit_model <- function(
  trans,
  covariates,
  estimator,
  standardize = TRUE,
  max_slope = 10
) {
  states <- levels(trans$from)
  if (estimator != "auto") {
    estimators <- stats::setNames(rep(estimator, length(states)), states)
    return(list(
      fits = tr_fit_rows(trans, covariates, estimator, standardize),
      estimators = estimators
    ))
  }
  ml <- tr_fit_rows(trans, covariates, "multinom", standardize)
  broken <- vapply(
    states,
    function(s) {
      f <- ml[[s]]
      if (isTRUE(f$empty) || !is.null(f$single)) {
        return(FALSE)
      }
      cf <- stats::coef(f)
      if (is.null(dim(cf))) {
        cf <- matrix(cf, 1L, dimnames = list(NULL, names(cf)))
      }
      map <- tr_standardizer(
        trans[trans$from == s, covariates, drop = FALSE],
        standardize
      )
      per_sd <- match(
        names(map$center),
        gsub("`", "", colnames(cf), fixed = TRUE)
      )
      # A covariate constant among these departures is not in the model
      kept <- !is.na(per_sd)
      cf[, per_sd[kept]] <- sweep(
        cf[, per_sd[kept], drop = FALSE],
        2L,
        map$scale[kept],
        `*`
      )
      slopes <- cf[, colnames(cf) != "(Intercept)", drop = FALSE]
      !identical(as.integer(f$convergence), 0L) ||
        (length(slopes) > 0L && max(abs(slopes)) > max_slope) ||
        tr_separated(f)
    },
    logical(1)
  )
  estimators <- stats::setNames(ifelse(broken, "penalized", "auto"), states)
  if (any(broken)) {
    refit <- trans[trans$from %in% states[broken], , drop = FALSE]
    refit$from <- droplevels(refit$from)
    ml[broken] <- tr_fit_rows(refit, covariates, "penalized", standardize)
  }
  list(fits = ml, estimators = estimators)
}

tr_predict_row <- function(fit, newdata, targets) {
  out <- matrix(
    0,
    nrow(newdata),
    length(targets),
    dimnames = list(NULL, targets)
  )
  if (isTRUE(fit$empty)) {
    return(out * NA_real_)
  }
  if (!is.null(fit$single)) {
    out[, fit$single] <- 1
    return(out)
  }
  # predict() dispatches to nnet's (or brglm2's) method, which is registered
  # only once its namespace is loaded: a fit restored with readRDS() or from a
  # knitr cache in a new session would otherwise find no method
  loadNamespace(if (inherits(fit, "brmultinom")) "brglm2" else "nnet")
  p <- stats::predict(fit, newdata = newdata, type = "probs")
  # two next states: nnet gives the probability of the second only; brglm2
  # gives both, also for a single row
  one_each <- is.null(dim(p)) &&
    length(fit$lev) == 2L &&
    length(p) == nrow(newdata)
  p <- if (one_each) cbind(1 - p, p) else matrix(p, nrow = nrow(newdata))
  out[, fit$lev] <- p
  out
}

#' Predicted transition matrix with the covariates in `values` (a named list)
#' fixed, the others at their observed values, averaged over each state's
#' departures (g-computation). A factor level absent among a state's departures
#' cannot be predicted: that row is NA.
#' @noRd
tr_marginal_matrix <- function(fits, trans, values = list()) {
  states <- levels(trans$from)
  rows <- lapply(states, function(s) {
    d <- trans[trans$from == s, , drop = FALSE]
    if (nrow(d) == 0L) {
      return(rep(NA_real_, length(states)))
    }
    for_level <- vapply(
      names(values),
      function(v) is.factor(trans[[v]]) || is.character(trans[[v]]),
      logical(1)
    )
    if (any(for_level)) {
      present <- vapply(
        names(values)[for_level],
        function(v) {
          as.character(values[[v]]) %in% as.character(d[[v]])
        },
        logical(1)
      )
      if (!all(present)) return(rep(NA_real_, length(states)))
    }
    d[names(values)] <- lapply(names(values), function(v) {
      if (is.factor(trans[[v]]) || is.character(trans[[v]])) {
        lev <- if (is.factor(trans[[v]])) {
          levels(trans[[v]])
        } else {
          sort(unique(trans[[v]]))
        }
        factor(rep(as.character(values[[v]]), nrow(d)), levels = lev)
      } else {
        rep(values[[v]], nrow(d))
      }
    })
    colMeans(tr_predict_row(fits[[s]], d, states))
  })
  matrix(
    unlist(rows),
    length(states),
    byrow = TRUE,
    dimnames = list(states, states)
  )
}

#' Model How the Transitions Between States Differ with Covariates
#'
#' `transition_regression()` relates the transitions of a transition network to
#' covariates, such as the achievement of a student or the progress of a
#' session. For every state it models which state comes next, given the
#' covariates of the sequence at that point. The result is one model per origin
#' state, the state a transition leaves, fitted on the transitions that leave
#' it.
#'
#' A transition network averages over everyone. Building one network per group
#' shows how groups differ, but it needs a categorical covariate and takes one
#' grouping at a time. The regression also takes numeric covariates, and it
#' takes several covariates together, so each is read with the others held
#' constant. Without covariates it gives the transition probabilities of
#' [tna()].
#'
#' The coefficients are associations. A covariate that goes with a transition
#' does not thereby cause it. They are log odds and hard to read directly:
#' [transition_effects()] turns them into differences in transition probability
#' with intervals, [predicted_network()] into the network expected at a value of
#' a covariate, and [transition_curve()] into the probabilities along a numeric
#' one.
#'
#' @order 1
#' @export
#' @family regression
#' @param x A `tna` or a `group_tna` object from [tna()], [ftna()],
#'   [group_model()] or [group_ftna()], built from sequence data, or a table
#'   from [transition_data()]. A model built with [prepare_data()] keeps the
#'   other columns of the data, which are the covariates. In a grouped model,
#'   the group is also a covariate. A `tna_data` object, a `stslist` object, a
#'   clustering from [cluster_sequences()] and a mixture Markov model are also
#'   accepted, as in [transition_data()]. For the `print()` and `plot()`
#'   methods, the fitted model.
#' @param covariates A `character` vector of the names of the covariates:
#'   columns of the data of the model, of `covariate_data`, or `progress` and
#'   `session_progress` (see [transition_data()]). A numeric covariate has one
#'   slope; a character or factor covariate has one coefficient for every level
#'   but the first, which is the reference. The default `NULL` fits the model
#'   without covariates.
#' @param actor A `character` string, the column that says who produced each
#'   sequence, such as the student of a session or the team of a student. The
#'   intervals of [transition_effects()] and [transition_curve()] and the
#'   standard errors of [coef_table()] then allow for the likeness of one
#'   actor's sequences. With the default `NULL` the first two resample
#'   sequences, and [coef_table()] treats the transitions as independent. The
#'   coefficients are the same either way, unless `within_between` or `mixed` is
#'   used. See *Nested data*.
#' @param estimator A `character` string, how the coefficients are estimated:
#'   `"auto"` (the default), `"penalized"`, `"firth"` or `"multinom"`. See
#'   *Estimators*.
#' @param drop_missing A `logical` value, what happens to transitions with a
#'   missing covariate. The default `FALSE` stops with their number; `TRUE`
#'   leaves them out and says how many. Leaving them out can bias the result
#'   when the missing values are not random.
#' @param covariate_data An optional `data.frame` of covariates that are not in
#'   the model, such as one row per student. It is joined to the transitions by
#'   `by`, and can be given only when `x` is a model and not a table. The
#'   default `NULL` joins nothing.
#' @param by A `character` vector, the key column or columns shared by the
#'   covariates of the model and `covariate_data`. Each key must occur once in
#'   `covariate_data`. A key without a row there gives missing covariates and a
#'   message.
#' @param session_progress An optional vector `c(session = , within = )` with
#'   the names of the session column and of the column of the unit that has the
#'   sessions, such as the student. It adds the covariate `session_progress`:
#'   the position of a session among the sessions of its unit, divided by their
#'   number. The sessions are ordered by the number that ends their identifier.
#'   The default `NULL` adds nothing.
#' @param mixed A `logical` value, whether to fit random intercepts for the
#'   actors and the units within them. The default `FALSE` fits the model
#'   without them. The value `TRUE` needs `covariates`, `actor` and the
#'   \pkg{glmmTMB} package (version 1.1.9 or later), and does not use
#'   `estimator`. See *Mixed model*.
#' @param unit A `character` string. With `mixed = TRUE`, the column of the
#'   level nested in `actor`, such as the chat of a student. The default `NULL`
#'   uses the sequence.
#' @param within_between A `character` vector of numeric covariates, also named
#'   in `covariates`, to split into a difference between actors and a change
#'   within an actor. The default `NULL` splits none. See *Between and within
#'   actors*.
#' @param standardize A `logical` value, whether numeric covariates are
#'   standardized while the model is fitted. The default is `TRUE`. The
#'   coefficients are reported in the original units either way. See *Units of
#'   numeric covariates*.
#' @param object For the `summary()` methods: the fitted model.
#' @param term,value For the `plot()` methods: the covariate, and the value or
#'   values it is set to, as in [predicted_network()]. With `term` and no
#'   `value`, a numeric covariate is drawn at its 25th and 75th percentile and a
#'   categorical one at each level. Without `term`, one network is drawn, with
#'   the covariates as observed.
#' @param ... For the `plot()` methods: further arguments of [cograph::splot()],
#'   and `nrow` or `ncol` to arrange several networks, of which up to four share
#'   a row. Not used by the other methods.
#'
#' @return A `tna_transition_regression` object, or a `tna_transition_mixed`
#'   object with `mixed = TRUE`. `print()` gives the number of transitions and
#'   states, the covariates, and how the states were fitted. `plot()` draws the
#'   predicted networks. `coef()` returns the coefficients and [coef_table()]
#'   adds their standard errors and tests.
#'
#' `summary()` returns a `data.frame` with one row per origin state, which shows
#' what the model of that state rests on:
#'
#'   * `from`: The origin state.
#'   * `transitions`: The number of transitions that leave it. A state with few
#'     transitions has imprecise coefficients.
#'   * `targets`: The number of different next states observed after it. A next
#'     state that was never observed after it has probability 0.
#'   * `parameters`: The number of coefficients, intercepts included.
#'   * `deviance`: Minus twice the log-likelihood, lower for a closer fit. It
#'     grows with the number of transitions, so it is not comparable between
#'     states. For a penalized state it includes the penalty; [logLik()] does
#'     not.
#'   * `estimator`: The estimator that was used: `"multinom"`, `"penalized"` or
#'     `"firth"`, or `"none"` for a state that is never left or always left to
#'     the same state, where there is nothing to estimate.
#'   * `converged`: Whether the estimation reached a solution. Do not interpret
#'     a state for which it is `FALSE`.
#'
#' For a mixed model the columns after `transitions` are:
#'
#'   * `units`: The number of units with a transition from the state.
#'   * `converged`: As above. It is `NA`, as are the columns below, for a state
#'     without a mixed model: one that is never left, is always left to the same
#'     state, or has no covariate that varies.
#'   * `warnings`: The number of warnings raised during the estimation.
#'   * `sd_actor`, `sd_unit`: The standard deviations of the random intercepts,
#'     in log odds: how much actors, and units of one actor, differ in their
#'     tendency to move to a given next state after the covariates are taken
#'     into account. `sd_unit` is `NA` when every actor has one unit.
#'   * `share_actor`, `share_unit`: The same as shares of the total variance,
#'     from 0 to 1. Near 0, actors or units are alike. The total is
#'     `sd_actor^2 + sd_unit^2 + pi^2 / 6`, the last term being the variance of
#'     the choice of one next state in a logit model.
#'
#' The object also holds:
#'
#'   * `fits`: The fitted model of every origin state.
#'   * `transitions`: The table that was fitted, one row per transition.
#'   * `covariates`, `actor`, `standardize`: The settings used, with covariates
#'     named in `within_between` replaced by their two parts, and `"sequence"`
#'     for an `actor` of `NULL`.
#'   * `estimator`: Only without `mixed`: the estimator each state is refitted
#'     with in the resamples of [transition_effects()].
#'   * `unit`, `within_between`: Only with `mixed`: the level nested in the
#'     actor and, when given, the covariates that were split.
#'   * `converged`: Whether each state converged.
#'   * `call`: The call, so `update(fit, covariates = "Course")` fits the model
#'     again with one argument changed.
#'
#' @section How to read the result:
#' Start with `summary()`: the number of transitions behind each origin state,
#' and whether it converged. Then read the effects as probabilities with
#' [transition_effects()]. In the example, a high achiever moves from discuss to
#' consensus with a probability of 0.42 and a low achiever with 0.21, so the
#' transition is about twice as likely among high achievers.
#'
#' The coefficients compare one next state with another, not with all of them.
#' The coefficient of a next state is the change in the log odds of moving there
#' rather than to the baseline, which is the first next state in the order of
#' the states of the model. A positive coefficient therefore does not mean that
#' the transition becomes more likely; the baseline may have become less likely.
#' [coef_table()] shows an example.
#'
#' The probabilities that leave one state sum to 1. When one of them rises,
#' others have to fall, so the effects of a covariate on the transitions from
#' one state are not separate findings.
#'
#' @section The model:
#' For origin state \eqn{i}, the probability of moving to state \eqn{j} with
#' covariates \eqn{z} is a multinomial logit:
#' \deqn{P(X_{t+1} = j \mid X_t = i, z) = \frac{\exp(\alpha_{ij} + \beta_{ij}^\top z)}{\sum_k \exp(\alpha_{ik} + \beta_{ik}^\top z)}.}
#' The sum runs over the next states observed after \eqn{i}, and \eqn{\alpha}
#' and \eqn{\beta} are 0 for the baseline. As in a transition network, the next
#' state depends on the present state and the covariates and not on the states
#' before it.
#'
#' A covariate that has only one value among the transitions from a state cannot
#' be related to where they go. It is left out of that state's model, and the
#' interval of its effect there is missing. A level of a categorical covariate
#' that never occurs among these transitions is left out too; when it is the
#' reference level, the next level that occurs takes its place in that state.
#'
#' @section Estimators:
#'
#'   * `"auto"`: Maximum likelihood, and `"penalized"` for the states where
#'     maximum likelihood fails: the estimation does not converge, a coefficient
#'     exceeds 10 in absolute value, or its standard error, after allowing for
#'     the correlation between covariates, exceeds 10 (for a numeric covariate,
#'     per standard deviation). This usually happens when a next state never
#'     occurs at some level of a covariate, because the estimate then grows
#'     without limit. In the example, high achievers never move from adapt to
#'     coregulate. The column `estimator` of `summary()` shows where the penalty
#'     was used.
#'   * `"penalized"`: The penalty for every state. It is a normal prior with
#'     mean 0 and standard deviation 5 on every coefficient, intercepts
#'     included. It keeps the estimates finite and changes a coefficient that
#'     the data determine well very little.
#'   * `"firth"`: Firth's (1993) bias reduction, from [brglm2::brmultinom()]. It
#'     also keeps the estimates finite and reduces their bias in small samples.
#'     It is slow with continuous covariates.
#'   * `"multinom"`: Maximum likelihood for every state, from
#'     [nnet::multinom()]. Choose it when no penalty may be used, and check for
#'     very large coefficients.
#'
#' Without covariates, `"auto"` and `"multinom"` reproduce the probabilities of
#' the transition network; the other two come very close to them.
#'
#' @section Units of numeric covariates:
#' A coefficient of a numeric covariate is the change in log odds for one unit
#' of it. A grade recorded from 0 to 1 therefore has a coefficient 100 times as
#' large as the same grade from 0 to 100, although the effect is the same.
#'
#' By default every numeric covariate is centered at its mean and divided by its
#' standard deviation over the transitions from the origin state while the model
#' is fitted, and the coefficients are converted back to the original units. The
#' penalty and the limit of 10 then treat all covariates alike, and the
#' predicted probabilities do not depend on whether a grade is out of 1 or 100,
#' or on a covariate that starts far from 0, such as a calendar year.
#' Categorical covariates are not changed.
#'
#' With `standardize = FALSE` the covariates are used as they are. The penalty
#' and the limit then depend on their units, and a covariate far from 0 can give
#' wrong estimates without a warning. Every refit, in the resamples of
#' [transition_effects()] and the folds of [transition_cv()], uses the same
#' setting.
#'
#' @section Between and within actors:
#' A numeric covariate that varies within an actor carries two questions: do
#' actors with higher values behave differently, and does an actor behave
#' differently when its own value is higher? One slope mixes the two answers,
#' which can even have opposite signs. `within_between` separates them (Curran &
#' Bauer, 2011; Bell & Jones, 2015) by replacing covariate `v` with two:
#'
#'   * `v_between`: The actor's mean of `v`. Its coefficient compares actors
#'     with each other.
#'   * `v_within`: The deviation from that mean. Its coefficient compares an
#'     actor with itself, so stable differences between actors do not affect it.
#'
#' The mean is taken over the actor's transitions from the origin state, the
#' rows that state's model is fitted on, so it can differ between origin states.
#' Without `actor`, the sequence takes its place. Use the new names, such as
#' `term = "v_within"`, in [transition_effects()], [predicted_network()] and
#' [transition_curve()].
#'
#' @section Nested data:
#' Transitions are often nested: a student has several sessions, or a team
#' several students, and sequences of one actor resemble each other. Treating
#' them as independent can make the intervals too narrow. There are two ways to
#' deal with this.
#'
#' With `actor`, the coefficients describe the average over all transitions, and
#' the uncertainty is computed over actors: [transition_effects()] resamples
#' whole actors, and [coef_table()] clusters its standard errors by actor. Both
#' need many actors to be accurate. An actor with more transitions counts more,
#' and stable differences between actors can be attributed to a covariate that
#' goes with them.
#'
#' With `mixed = TRUE`, every actor has its own tendencies, and the coefficients
#' describe a typical actor. It is the choice when the differences between
#' actors are of interest or when a few actors produced much of the data. It
#' takes longer and depends on more assumptions.
#'
#' @section Mixed model:
#' Each actor, and each unit within an actor, has a random intercept for every
#' next state. For each origin state, the number of moves \eqn{n_{sj}} of
#' sequence \eqn{s} to next state \eqn{j} has a Poisson model,
#' \deqn{\log E[n_{sj}] = \gamma_s + \alpha_j + \beta_j^\top z_s + a_{uj} + b_{vj},}
#' where \eqn{\gamma_s} is the intercept of the sequence, \eqn{a_{uj} \sim N(0,
#' \sigma_{actor}^2)} the random intercept of actor \eqn{u} and \eqn{b_{vj} \sim
#' N(0, \sigma_{unit}^2)} that of unit \eqn{v}. When every actor has one unit
#' among the transitions from a state, only the actor's intercept is fitted
#' there.
#'
#' The model describes how a sequence divides its moves over the next states, so
#' how many moves it makes should have no influence. The intercept
#' \eqn{\gamma_s} is therefore averaged over a very wide normal distribution
#' (standard deviation 20). This is how a multinomial logit with random
#' intercepts is fitted through a Poisson model (Baker, 1994; Chen & Kuo, 2001).
#'
#' *Accuracy.* In 1,000 simulated datasets with 50 to 200 actors, 500 to 1,000
#' sequences and up to 20 states per sequence, the 95% intervals of the
#' coefficients contained the true value in 95% of cases. The estimated
#' `sd_actor` was on average 0.18, 0.28 and 0.47 for a true 0.2, 0.3 and 0.5. It
#' is never exactly 0: for actors who did not differ at all it was 0.10 on
#' average and rarely above 0.17. A value of this size is not evidence that
#' actors differ. `sd_unit` needs many transitions per unit; with these data it
#' was 0.14 when the true value was 0.
#'
#' *Requirements.* Every sequence belongs to one actor and one unit, and the
#' covariates are constant within a sequence. The model counts the moves of a
#' whole sequence, so a covariate that changes inside it, such as `progress`,
#' belongs in a model with `mixed = FALSE`.
#'
#' *Estimation.* The estimates are the most probable values under weak priors:
#' normal with mean 0 and standard deviation 5 on the fixed coefficients, with
#' numeric covariates standardized unless `standardize = FALSE`, and gamma(1, 2)
#' on the standard deviations, which keeps them from being estimated as exactly
#' 0 (Chung et al., 2013).
#'
#' *Reading it.* [transition_effects()], [predicted_network()] and
#' [transition_curve()] give the probabilities of a typical actor and unit,
#' whose random intercepts are 0. The intervals come from the estimated
#' distribution of the fixed coefficients, not from resampled actors. They rely
#' on the random intercepts being specified correctly and are usually narrower.
#' A level of a categorical covariate that never occurs among the transitions
#' from a state has no estimate there. [transition_cv()] predicts an actor left
#' out of the fit by averaging over the random intercepts, and
#' [simulate()][simulate.tna_transition_regression] draws new ones. `logLik()`,
#' and so `AIC()` and `BIC()`, are not available, because the likelihood is on
#' another scale than that of a model without random intercepts; compare the two
#' with [transition_cv()].
#'
#' @section Errors and warnings:
#'
#'   * `tna_error_sequences`: The model keeps no sequence data, as when it was
#'     built from a weight matrix.
#'   * `tna_error_transition_counts`: The edge weights are not the counts or the
#'     probabilities of the adjacent transitions, as in attention or
#'     co-occurrence models and in models with scaled weights or windows.
#'   * `tna_error_missing_covariate`: A covariate is missing for some
#'     transitions and `drop_missing` is `FALSE`.
#'   * `tna_error_key`, `tna_error_duplicate_key`, `tna_error_column_clash`:
#'     `by` is missing or not in both tables, a key occurs twice in
#'     `covariate_data`, or `covariate_data` has a column that the model already
#'     has.
#'   * `tna_error_package`: The package that fits the model is not installed:
#'     \pkg{nnet}, \pkg{brglm2} for `estimator = "firth"`, or \pkg{glmmTMB} for
#'     `mixed = TRUE`.
#'   * `tna_error_input`: Any other argument that cannot be used, such as a
#'     covariate that is not a column, an `actor` that is also a covariate, a
#'     `unit` without `mixed`, a covariate that varies within a sequence with
#'     `mixed`, or a `within_between` covariate that is not numeric.
#'   * `tna_warning_convergence`: A warning that names the states whose model
#'     did not converge.
#'   * `tna_warning_collinear`: A warning that names coefficients that cannot be
#'     estimated separately, because one covariate repeats others among the
#'     transitions from a state.
#'
#' @references Baker, S. G. (1994). The multinomial-Poisson transformation. *The
#'   Statistician*, 43(4), 495-504. \doi{10.2307/2348134}
#'
#' Bell, A., & Jones, K. (2015). Explaining fixed effects: Random effects
#' modeling of time-series cross-sectional and panel data. *Political Science
#' Research and Methods*, 3(1), 133-153. \doi{10.1017/psrm.2014.7}
#'
#' Chen, Z., & Kuo, L. (2001). A note on the estimation of the multinomial logit
#' model with random effects. *The American Statistician*, 55(2), 89-95.
#' \doi{10.1198/000313001750358545}
#'
#' Chung, Y., Rabe-Hesketh, S., Dorie, V., Gelman, A., & Liu, J. (2013). A
#' nondegenerate penalized likelihood estimator for variance parameters in
#' multilevel models. *Psychometrika*, 78(4), 685-709.
#' \doi{10.1007/s11336-013-9328-2}
#'
#' Curran, P. J., & Bauer, D. J. (2011). The disaggregation of within-person and
#' between-person effects in longitudinal models of change. *Annual Review of
#' Psychology*, 62, 583-619. \doi{10.1146/annurev.psych.093008.100356}
#'
#' Firth, D. (1993). Bias reduction of maximum likelihood estimates.
#' *Biometrika*, 80(1), 27-38. \doi{10.1093/biomet/80.1.27}
#'
#' Saqr, M., López-Pernas, S., Törmänen, T., Kaliisa, R., Misiejuk, K., & Tikka,
#' S. (2025). Transition network analysis: A novel framework for modeling,
#' visualizing, and identifying the temporal patterns of learners and learning
#' processes. *Proceedings of LAK 2025*, 351-361. \doi{10.1145/3706468.3706513}
#'
#' @seealso [transition_effects()] for differences in probability with
#'   intervals; [predicted_network()] for the network at a value of a covariate;
#'   [transition_curve()] for the probabilities along a numeric covariate;
#'   [coef_table()] for the coefficients with their tests; [transition_cv()] to
#'   compare models by how well they predict; [transition_data()] for the table
#'   that is fitted; [permutation_test()] to compare two groups without a model.
#' @examplesIf requireNamespace("nnet", quietly = TRUE)
#' prepared <- prepare_data(
#'   group_regulation_long,
#'   action = "Action",
#'   actor = "Actor",
#'   time = "Time"
#' )
#' model <- ftna(prepared)
#' # Do high and low achievers move differently between the states?
#' fit <- transition_regression(model, covariates = "Achiever", actor = "Group")
#' summary(fit)
#'
#' # The predicted transitions of high achievers
#' predicted_network(fit, term = "Achiever", value = "High")
#'
#' # Progress split into differences between groups and changes within a group
#' transition_regression(
#'   model,
#'   covariates = "progress",
#'   actor = "Group",
#'   within_between = "progress"
#' )
#'
#' \donttest{
#' # Random intercepts per group and per sequence, on 30 groups for speed
#' if (requireNamespace("glmmTMB", quietly = TRUE)) {
#'   some <- subset(group_regulation_long, Group %in% c(1:15, 101:115))
#'   some_prepared <- prepare_data(
#'     some,
#'     action = "Action",
#'     actor = "Actor",
#'     time = "Time"
#'   )
#'   mixed <- transition_regression(
#'     ftna(some_prepared),
#'     covariates = "Achiever",
#'     actor = "Group",
#'     mixed = TRUE
#'   )
#'   summary(mixed)
#' }
#' }
#'
transition_regression <- function(
  x,
  covariates = NULL,
  actor = NULL,
  estimator = c("auto", "penalized", "firth", "multinom"),
  drop_missing = FALSE,
  covariate_data = NULL,
  by = NULL,
  session_progress = NULL,
  mixed = FALSE,
  unit = NULL,
  within_between = NULL,
  standardize = TRUE
) {
  check_missing(x)
  check_flag(mixed)
  check_flag(standardize)
  if (isFALSE(mixed) && !is.null(unit)) {
    stop_(
      "{.arg unit} is read only with {.code mixed = TRUE}.",
      class = "tna_error_input"
    )
  }
  if (isTRUE(mixed)) {
    fit <- tm_fit(
      x,
      covariates,
      actor,
      unit,
      drop_missing,
      covariate_data,
      by,
      session_progress,
      within_between,
      standardize
    )
    # the call is kept so that update(fit, covariates = ...) refits with one
    # argument changed
    fit$call <- match.call()
    return(fit)
  }
  estimator <- check_match(
    estimator,
    c("auto", "penalized", "firth", "multinom")
  )
  is_model <- tr_is_model(x)
  if (!is_model && !is.null(c(covariate_data, by, session_progress))) {
    stop_(
      "{.arg covariate_data}, {.arg by} and {.arg session_progress} are read
       only when {.arg x} is a model.",
      class = "tna_error_input"
    )
  }
  trans <- if (is_model) {
    transition_data(
      x,
      covariate_data = covariate_data,
      by = by,
      session_progress = session_progress
    )
  } else {
    x
  }
  if (
    !is.data.frame(trans) || !all(c("sequence", "from", "to") %in% names(trans))
  ) {
    stop_(
      "{.arg x} must be a {.cls tna} or a {.cls group_tna} object created
       from sequence data, or a table from {.fn transition_data}.",
      class = "tna_error_input"
    )
  }
  absent <- setdiff(covariates, names(trans))
  if (length(absent)) {
    stop_(
      "Covariate{?s} {.val {absent}} {?is/are} not {?a column/columns} of the
       transitions.",
      class = "tna_error_input"
    )
  }
  actor <- actor %||% "sequence"
  if (!actor %in% names(trans) || actor %in% covariates) {
    stop_(
      "{.arg actor} must name a column of the transitions that is not a
       covariate. A model built with {.fn prepare_data} keeps the columns of
       the data.",
      class = "tna_error_input"
    )
  }
  missing <- if (length(covariates)) {
    !stats::complete.cases(trans[covariates])
  } else {
    logical(nrow(trans))
  }
  if (any(missing)) {
    if (!isTRUE(drop_missing)) {
      stop_(
        "{sum(missing)} transition{?s} {?has/have} a missing covariate; use
         {.code drop_missing = TRUE} to leave {?it/them} out.",
        class = "tna_error_missing_covariate"
      )
    }
    message_(
      "Left out {sum(missing)} of {nrow(trans)} transitions
       ({length(unique(trans$sequence[missing]))} sequence{?s}) with a
       missing covariate."
    )
    trans <- trans[!missing, , drop = FALSE]
  }
  if (anyNA(trans[[actor]])) {
    stop_("{.arg actor} has missing ids.", class = "tna_error_input")
  }
  tr_check_names(covariates)
  trans[covariates] <- lapply(trans[covariates], tr_logical_levels)
  wb <- tr_within_between(trans, covariates, within_between, actor)
  trans <- wb$transitions
  covariates <- wb$covariates
  if (!nrow(trans) || anyNA(trans$from) || anyNA(trans$to)) {
    stop_(
      "The transition table must contain at least one row and no missing
       states.",
      class = "tna_error_input"
    )
  }
  states <- unique(c(
    if (is.factor(trans$from)) levels(trans$from) else as.character(trans$from),
    if (is.factor(trans$to)) levels(trans$to) else as.character(trans$to)
  ))
  trans$from <- factor(trans$from, levels = states)
  trans$to <- factor(trans$to, levels = states)
  check_package("nnet", "Transition regression")
  if (estimator == "firth") {
    check_package("brglm2", "Estimator {.val firth}")
  }
  model <- tr_fit_model(trans, covariates, estimator, standardize)
  fits <- model$fits
  conv <- tr_converged(fits)
  if (!all(conv)) {
    warning_(
      "The fit did not converge for {.val {names(conv)[!conv]}}.",
      class = "tna_warning_convergence"
    )
  }
  tr_warn_aliased(fits)
  # the call is kept so that update(fit, covariates = ...) refits with one
  # argument changed
  structure(
    list(
      fits = fits,
      transitions = trans,
      covariates = covariates,
      actor = actor,
      estimator = model$estimators,
      requested = estimator,
      converged = conv,
      standardize = standardize,
      within_between = within_between,
      call = match.call()
    ),
    class = "tna_transition_regression"
  )
}

#' @rdname transition_regression
#' @export
print.tna_transition_regression <- function(x, ...) {
  s <- summary(x)
  cat(sprintf(
    "Transition regression: %d transitions from %d states\n",
    sum(s$transitions),
    nrow(s)
  ))
  cat(sprintf(
    "  Covariates: %s\n",
    if (length(x$covariates)) {
      paste(x$covariates, collapse = ", ")
    } else {
      "none (TNA)"
    }
  ))
  cat(sprintf("  Resampling unit: %s\n", x$actor))
  est <- table(s$estimator)
  cat(sprintf(
    "  Rows fitted: %s\n",
    paste(sprintf("%d %s", as.integer(est), names(est)), collapse = ", ")
  ))
  cat(sprintf("  Converged: %d of %d rows\n", sum(s$converged), nrow(s)))
  cat(
    "  summary() gives the fit of every row; transition_effects() and predicted_network() read the model.\n"
  )
  invisible(x)
}

#' The table's own state columns cannot be covariates of the model of the next
#' state.
#' @noRd
tr_check_names <- function(covariates) {
  states <- intersect(covariates, c("from", "to"))
  if (length(states)) {
    stop_(
      "{.val {states}} {?holds/hold} the states of a transition and cannot be
       {?a covariate/covariates}.",
      class = "tna_error_input"
    )
  }
}

#' A logical covariate as a factor, FALSE first, so that fitting, contrasts and
#' predictions read the same two levels.
#' @noRd
tr_logical_levels <- function(v) {
  if (is.logical(v)) factor(v, levels = c(FALSE, TRUE)) else v
}

#' Covariates that carry the same information among the departures from a
#' state: their coefficients cannot be told apart, though the fitted
#' probabilities are defined.
#' @noRd
tr_warn_aliased <- function(fits) {
  aliased <- vapply(
    fits,
    function(f) {
      if (isTRUE(f$empty) || !is.null(f$single)) {
        return("")
      }
      ok <- tr_estimable(stats::model.matrix(f))
      paste(gsub("`", "", names(ok)[!ok], fixed = TRUE), collapse = ", ")
    },
    character(1)
  )
  aliased <- aliased[nzchar(aliased)]
  if (length(aliased)) {
    which <- paste0(names(aliased), " (", aliased, ")", collapse = "; ")
    warning_(
      "Some coefficients cannot be estimated separately, because the
       covariates are collinear among the departures: {which}.",
      class = "tna_warning_collinear"
    )
  }
}

#' The unpenalized multinomial log-likelihood of each origin state at its
#' estimates: the sum over its transitions of the log fitted probability of the
#' destination that occurred. It is read from the predictions, so it means the
#' same under every estimator (the deviance nnet reports for a penalized row
#' includes the penalty).
#' @noRd
tr_loglik_rows <- function(x) {
  states <- levels(x$transitions$from)
  vapply(
    states,
    function(s) {
      d <- x$transitions[x$transitions$from == s, , drop = FALSE]
      if (!nrow(d) || isTRUE(x$fits[[s]]$empty)) {
        return(0)
      }
      p <- tr_predict_row(x$fits[[s]], d, states)
      sum(log(p[cbind(seq_len(nrow(d)), match(as.character(d$to), states))]))
    },
    numeric(1)
  )
}

tr_penalised_rows <- function(x) {
  fit <- summary(x)
  fit$from[fit$estimator %in% c("penalized", "firth")]
}

#' Extract the Likelihood and the Coefficients of a Transition Regression
#'
#' `logLik()` gives the log-likelihood of a fitted [transition_regression()],
#' `nobs()` the number of transitions, and `coef()` the coefficients as a table.
#' `AIC()` and `BIC()` use the first two.
#'
#' The log-likelihood is the sum, over all transitions, of the log of the fitted
#' probability of the next state that occurred. It leaves out the penalty of
#' every estimator, so models whose origin states use different estimators are
#' on one scale.
#'
#' `AIC()` and `BIC()` treat the transitions as independent, which those of one
#' actor are not. `BIC()` uses the number of transitions as the sample size,
#' which favors smaller models more than the number of actors would.
#' [transition_cv()] compares models on whole actors instead.
#'
#' @order 1
#' @export
#'
#' @importFrom stats logLik nobs coef
#' @family regression
#' @param object A fitted model from [transition_regression()].
#' @param ... Not used.
#'
#' @return `logLik()` returns a `logLik` object with the attributes `df`, the
#'   number of coefficients, and `nobs`, the number of transitions. A covariate
#'   that repeats another adds nothing to `df`. For an origin state fitted with
#'   the penalty or with bias reduction, `df` is larger than the freedom the
#'   model has, so `AIC()` and `BIC()` are approximate; a warning of class
#'   `tna_warning_penalized_df` names the states. For a model with
#'   `mixed = TRUE`, `logLik()` raises an error, because its likelihood is on
#'   another scale.
#'
#' `nobs()` returns an `integer`.
#'
#' `coef()` returns a `data.frame` with one row per coefficient and the columns:
#'
#'   * `from`: The origin state. A state with a single next state has no rows.
#'   * `to`: The next state.
#'   * `baseline`: The next state that `to` is compared with.
#'   * `term`: The covariate, with its level when it is categorical, or the
#'     intercept.
#'   * `estimate`: The coefficient, in log odds.
#'
#' @seealso [coef_table()] for the coefficients with their standard errors and
#'   tests.
#' @examplesIf requireNamespace("nnet", quietly = TRUE)
#' prepared <- prepare_data(
#'   group_regulation_long,
#'   action = "Action",
#'   actor = "Actor",
#'   time = "Time"
#' )
#' model <- ftna(prepared)
#' fit <- transition_regression(model, covariates = "progress", actor = "Group")
#' logLik(fit)
#' AIC(fit)
#' head(coef(fit))
#'
logLik.tna_transition_regression <- function(object, ...) {
  tr_check_fit(object)
  penalised <- tr_penalised_rows(object)
  if (length(penalised)) {
    warning_(
      "The degrees of freedom count every coefficient, also of the penalized
       origin state{?s} {.val {penalised}}: AIC and BIC are approximate.",
      class = "tna_warning_penalized_df"
    )
  }
  structure(
    sum(tr_loglik_rows(object)),
    df = sum(summary(object)$parameters),
    nobs = nrow(object$transitions),
    class = "logLik"
  )
}

#' @rdname logLik.tna_transition_regression
#' @export
nobs.tna_transition_regression <- function(object, ...) {
  tr_check_fit(object)
  nrow(object$transitions)
}

#' @rdname logLik.tna_transition_regression
#' @export
coef.tna_transition_regression <- function(object, ...) {
  tr_check_fit(object)
  rows <- lapply(names(object$fits), function(s) {
    f <- object$fits[[s]]
    if (isTRUE(f$empty) || !is.null(f$single)) {
      return(NULL)
    }
    cf <- tr_coef(f)
    # two destinations: a named vector for the second against the first
    if (is.null(dim(cf))) {
      cf <- matrix(cf, nrow = 1L, dimnames = list(f$lev[2L], names(cf)))
    }
    data.frame(
      from = s,
      to = rep(rownames(cf), times = ncol(cf)),
      baseline = f$lev[1L],
      term = rep(gsub("`", "", colnames(cf), fixed = TRUE), each = nrow(cf)),
      estimate = as.vector(cf)
    )
  })
  out <- do.call(rbind, rows)
  if (is.null(out)) {
    out <- data.frame(
      from = character(0),
      to = character(0),
      baseline = character(0),
      term = character(0),
      estimate = numeric(0)
    )
  }
  rownames(out) <- NULL
  out
}

#' `coef()` dispatches to nnet's (or brglm2's) method, which is registered only
#' once its namespace is loaded: for a fit restored with `readRDS()` or from a
#' knitr cache in a new session, stats::`coef()` would otherwise fall through
#' to the default and return NULL
#' @noRd
tr_coef <- function(fit) {
  loadNamespace(if (inherits(fit, "brmultinom")) "brglm2" else "nnet")
  stats::coef(fit)
}

#' @rdname transition_regression
#' @export
summary.tna_transition_regression <- function(object, ...) {
  fits <- object$fits
  # a fit read from a file in a new session needs the methods of the package
  # that made it
  loadNamespace("nnet")
  states <- names(fits)
  data.frame(
    from = states,
    transitions = vapply(
      states,
      function(s) sum(object$transitions$from == s),
      integer(1)
    ),
    targets = vapply(
      fits,
      function(f) {
        if (isTRUE(f$empty)) {
          0L
        } else if (!is.null(f$single)) {
          1L
        } else {
          length(f$lev)
        }
      },
      integer(1)
    ),
    # the coefficients the data determine: collinear covariates add none
    parameters = vapply(
      fits,
      function(f) {
        if (isTRUE(f$empty) || !is.null(f$single)) {
          0L
        } else {
          qr(stats::model.matrix(f))$rank * (length(f$lev) - 1L)
        }
      },
      integer(1)
    ),
    deviance = vapply(
      fits,
      function(f) {
        if (isTRUE(f$empty)) {
          NA_real_
        } else if (!is.null(f$single)) {
          0
        } else {
          f$deviance
        }
      },
      numeric(1)
    ),
    estimator = vapply(
      fits,
      function(f) {
        if (isTRUE(f$empty) || !is.null(f$single)) {
          "none"
        } else if (inherits(f, "brmultinom")) {
          "firth"
        } else if (isTRUE(f$decay > 0)) {
          "penalized"
        } else {
          "multinom"
        }
      },
      character(1)
    ),
    converged = unname(object$converged),
    row.names = NULL
  )
}

#' @rdname transition_regression
#' @export
plot.tna_transition_regression <- function(x, term = NULL, value = NULL, ...) {
  nets <- predicted_network(x, term = term, value = value)
  if (!inherits(nets, "group_tna")) {
    plot(nets, ...)
    return(invisible(x))
  }
  # Several networks share one row (up to four) unless the caller lays them out
  args <- list(...)
  n <- length(nets)
  grid <- tr_grid(n)
  if (!is.null(args$nrow) || !is.null(args$ncol)) {
    rows <- args$nrow %||% ceiling(n / args$ncol)
    grid <- c(rows, args$ncol %||% ceiling(n / rows))
  }
  args$nrow <- NULL
  args$ncol <- NULL
  op <- graphics::par(mfrow = grid)
  on.exit(graphics::par(op))
  do.call(plot, c(list(nets), args))
  invisible(x)
}

#' @rdname transition_regression
#' @export
plot.tna_transition_mixed <- function(x, term = NULL, value = NULL, ...) {
  plot.tna_transition_regression(x, term = term, value = value, ...)
}

#' Predict the Transition Network at a Value of a Covariate
#'
#' `predicted_network()` returns the network that a [transition_regression()]
#' expects at a chosen value of a covariate, for example the network of students
#' with high achievement. The result is a model like that of [tna()] and can be
#' drawn and analyzed in the same way, except by methods that need the sequence
#' data.
#'
#' A network built only from the students with high achievement would also
#' reflect anything else in which they differ, such as the week of the course.
#' The predicted network holds the other covariates of the model at the values
#' that were observed for everyone. It allows only for covariates that are in
#' the model, and it carries no intervals; [transition_effects()] gives them.
#'
#' For each state, the covariate is set to the chosen value in every transition
#' that leaves the state, the model predicts the probabilities of the next
#' state, and these are averaged over the transitions. This is called
#' standardization or g-computation (Robins, 1986). Sequences with more
#' transitions weigh more in the average.
#'
#' @export
#' @family regression
#' @param x A fitted model from [transition_regression()]. With `mixed = TRUE`,
#'   the network is that of a typical actor and unit, whose random intercepts
#'   are zero.
#' @param term A `character` string, the covariate to set. The default `NULL`
#'   averages the fitted probabilities over the data, which for a model without
#'   covariates fitted by maximum likelihood is the network of [tna()].
#' @param value The value or values that `term` is set to: numbers for a numeric
#'   covariate, or levels for a categorical one. One value gives one network,
#'   and several give one network each. The default `NULL` sets a numeric
#'   covariate to its 25th and 75th percentile over the transitions the model is
#'   fitted on (named `p25` and `p75`), and a categorical one to each of its
#'   levels. The names of named values name the networks.
#'
#' @return For one value, or without `term`, a `tna` object whose weights are
#'   the predicted probabilities. For several values, a `group_tna` object with
#'   one such model per value, named for example `"Achiever = High"`.
#'   [plot()][plot.tna] draws either. The models have no initial probabilities
#'   and no sequence data. A state that is never left, or whose departures never
#'   have the requested level, has a row of zeros and is listed in
#'   `attr(x, "params")$unavailable_rows`.
#'
#' @seealso [transition_regression()] to fit the model, and
#'   [transition_effects()] for the differences between two values with
#'   intervals.
#'
#' @references Robins, J. (1986). A new approach to causal inference in
#'   mortality studies with a sustained exposure period. *Mathematical
#'   Modelling*, 7, 1393-1512. \doi{10.1016/0270-0255(86)90088-6}
#' @examplesIf requireNamespace("nnet", quietly = TRUE)
#' prepared <- prepare_data(
#'   group_regulation_long,
#'   action = "Action",
#'   actor = "Actor",
#'   time = "Time"
#' )
#' model <- ftna(prepared)
#' fit <- transition_regression(model, covariates = "Achiever", actor = "Group")
#' # The expected network if every sequence came from a high achiever
#' high <- predicted_network(fit, term = "Achiever", value = "High")
#' high
#' plot(high)
#'
predicted_network <- function(x, term = NULL, value = NULL) {
  mixed <- inherits(x, "tna_transition_mixed")
  if (!mixed) {
    tr_check_fit(x)
  }
  one <- function(v) {
    values <- tr_values(x, term, v)
    m <- if (mixed) {
      tm_marginal_matrix(x, values)
    } else {
      tr_marginal_matrix(x$fits, x$transitions, values)
    }
    unavailable <- rownames(m)[rowSums(is.na(m)) > 0L]
    m[is.na(m)] <- 0
    build_model_(
      weights = m,
      labels = rownames(m),
      type = "relative",
      params = list(term = term, value = v, unavailable_rows = unavailable)
    )
  }
  if (is.null(term)) {
    return(one(NULL))
  }
  tr_check_term(x, term)
  chosen <- tr_chosen_values(x, term, value)
  if (length(chosen$values) == 1L) {
    return(one(chosen$values))
  }
  nets <- lapply(chosen$values, one)
  names(nets) <- tr_value_names(term, chosen)
  structure(
    nets,
    label = term,
    levels = names(nets),
    type = "relative",
    scaling = character(0L),
    class = "group_tna"
  )
}

tr_check_fit <- function(x) {
  if (inherits(x, "tna_transition_mixed")) {
    stop_(
      "This function reads a transition regression fitted with
       {.code mixed = FALSE}.",
      class = "tna_error_input"
    )
  }
  if (!inherits(x, "tna_transition_regression")) {
    stop_(
      "{.arg x} must be a transition regression from
       {.fn transition_regression}.",
      class = "tna_error_input"
    )
  }
}

tr_check_term <- function(x, term) {
  if (!is.character(term) || length(term) != 1L || !term %in% x$covariates) {
    stop_(
      "{.arg term} must be one of the covariates of the model:
       {.val {x$covariates}}.",
      class = "tna_error_input"
    )
  }
}

#' The values of `term` to compare, with their labels. Without values: a
#' numeric covariate's 25th and 75th percentile over the transitions the model
#' is fitted on (the interquartile contrast), labelled p25 and p75; a factor's
#' levels, the first being the reference. Given values keep their names as
#' labels, or are labelled by themselves.
#' @noRd
tr_chosen_values <- function(x, term, values) {
  shown <- tr_shown_values
  if (is.null(values)) {
    v <- x$transitions[[term]]
    if (is.numeric(v)) {
      q <- stats::quantile(v, c(0.25, 0.75), names = FALSE)
      return(list(values = q, labels = c("p25", "p75"), shown = shown(q)))
    }
    lv <- if (is.factor(v)) levels(v) else sort(unique(as.character(v)))
    if (length(lv) < 2L) {
      stop_(
        "{.val {term}} has a single level; there is nothing to compare.",
        class = "tna_error_input"
      )
    }
    return(list(values = lv, labels = lv, shown = lv))
  }
  if (anyNA(values)) {
    stop_("{.arg values} must not be missing.", class = "tna_error_input")
  }
  named <- !is.null(names(values)) && all(nzchar(names(values)))
  list(
    values = unname(values),
    labels = if (named) names(values) else shown(unname(values)),
    shown = shown(unname(values))
  )
}

#' Values as text: three significant digits, but never fewer than the whole
#' part of a number (a year), and more where two different values would read
#' the same.
#' @noRd
tr_shown_values <- function(v) {
  if (!is.numeric(v)) {
    return(as.character(v))
  }
  written <- function(digits) {
    vapply(v, format, character(1), digits = digits, trim = TRUE)
  }
  distinct <- vapply(
    3:15,
    function(k) !anyDuplicated(written(k)[!duplicated(v)]),
    logical(1)
  )
  written(if (any(distinct)) (3:15)[which(distinct)[1L]] else 15L)
}

#' "achievement: p25 (0.268)" or, when a value is its own label, "week = 12".
#' @noRd
tr_value_names <- function(term, chosen) {
  ifelse(
    chosen$labels == chosen$shown,
    sprintf("%s = %s", term, chosen$shown),
    sprintf("%s: %s (%s)", term, chosen$labels, chosen$shown)
  )
}

tr_values <- function(x, term, value) {
  if (is.null(term)) {
    return(list())
  }
  tr_check_term(x, term)
  if (length(value) != 1L || is.na(value)) {
    stop_(
      "{.arg value} must be a single value of {.arg term}.",
      class = "tna_error_input"
    )
  }
  stats::setNames(list(value), term)
}
