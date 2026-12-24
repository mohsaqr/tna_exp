# Bootstrap -------------------------------------------------------------------

#' Resample `actor` clusters with replacement. A cluster drawn twice becomes
#' two clusters: its sequence ids and actor ids get the draw number.
#' @noRd
tr_resample <- function(trans, actor) {
  idx <- split(seq_len(nrow(trans)), trans[[actor]], drop = TRUE)
  draw <- sample(length(idx), length(idx), replace = TRUE)
  rows <- unlist(idx[draw], use.names = FALSE)
  copy <- rep(seq_along(draw), lengths(idx[draw]))
  out <- trans[rows, , drop = FALSE]
  cols <- unique(c("sequence", actor))
  out[cols] <- lapply(out[cols], function(v) paste(copy, v))
  rownames(out) <- NULL
  out
}

#' Independent bootstrap draws, in parallel when cores > 1 (see
#' `tr_parallel()`); `set.seed()` before the call reproduces the draws for the
#' same `cores`. Warnings in a worker are counted there (a fork cannot pass
#' them back) and reported once.
#' @noRd
tr_boot_draws <- function(iter, cores, one) {
  counted <- function(i) {
    n_warn <- 0L
    out <- withCallingHandlers(one(), warning = function(w) {
      n_warn <<- n_warn + 1L
      invokeRestart("muffleWarning")
    })
    out$warnings <- n_warn
    out
  }
  draws <- if (cores > 1L) {
    tr_parallel(iter, cores, counted)
  } else {
    lapply(seq_len(iter), counted)
  }
  failed <- !vapply(draws, is.list, logical(1))
  if (any(failed)) {
    stop_(
      "{sum(failed)} of {iter} bootstrap draws failed:
       {format(draws[[which(failed)[1L]]])}",
      class = "tna_error_bootstrap"
    )
  }
  n_warn <- sum(vapply(draws, function(d) d$warnings, integer(1)))
  if (n_warn > 0L) {
    warning_(
      "{n_warn} warning{?s} {?was/were} raised while refitting the {iter}
       bootstrap draws.",
      class = "tna_warning_bootstrap"
    )
  }
  bad <- sum(vapply(draws, function(d) d$nonconverged, numeric(1)))
  if (bad > 0) {
    warning_(
      "{bad} bootstrap fit{?s} of an origin state did not converge.",
      class = "tna_warning_convergence"
    )
  }
  draws
}

#' Parallel draws need one independent stream per worker (L'Ecuyer-CMRG). The
#' streams are seeded from the caller's own generator, so `set.seed()` alone
#' makes the run reproducible; the caller's generator and its state are
#' restored afterwards, advanced by the one draw that seeded the streams.
#' @noRd
tr_parallel <- function(iter, cores, counted) {
  stream_seed <- sample.int(.Machine$integer.max, 1L)
  saved_seed <- get(".Random.seed", envir = globalenv())
  saved_kind <- RNGkind()
  on.exit(
    {
      RNGkind(saved_kind[1], saved_kind[2], saved_kind[3])
      assign(".Random.seed", saved_seed, envir = globalenv())
    },
    add = TRUE
  )
  RNGkind("L'Ecuyer-CMRG")
  set.seed(stream_seed)
  parallel::mclapply(
    seq_len(iter),
    counted,
    mc.cores = cores,
    mc.set.seed = TRUE
  )
}

tr_check_cores <- function(iter, cores, level) {
  check_range(iter, type = "integer", lower = 2)
  check_values(cores, strict = TRUE)
  tr_check_level(level)
}

#' Check that `level` is a Coverage Between 0 and 1, Neither Included
#'
#' @param level The coverage of an interval.
#' @noRd
tr_check_level <- function(level) {
  stopifnot_(
    checkmate::test_number(level) && level > 0 && level < 1,
    "Argument {.arg level} must be a single {.cls numeric} value between 0
     and 1."
  )
}

#' Percentile limits at rank (B + 1) p of B resamples, where each tail holds p
#' of the distribution (Davison & Hinkley 1997). R's default rank (B - 1) p + 1
#' lies further in: 94% for 95% at B = 200.
#' @noRd
tr_quantile <- function(v, probs) {
  v <- v[!is.na(v)]
  if (length(v)) {
    stats::quantile(v, probs = probs, names = FALSE, type = 6)
  } else {
    rep(NA_real_, length(probs))
  }
}

#' Two-sided bootstrap p-value: twice the smaller share of draws on either side
#' of zero, with one added to each count and to the number of draws.
#' @noRd
tr_boot_p <- function(v) {
  v <- v[!is.na(v)]
  if (!length(v)) {
    return(NA_real_)
  }
  if (all(abs(v) < 1e-12)) {
    return(1)
  }
  n <- length(v)
  min(1, 2 * min((sum(v <= 0) + 1) / (n + 1), (sum(v >= 0) + 1) / (n + 1)))
}

#' Storey's adaptive FDR: BH times pi0 = #(p > lambda) / ((1 - lambda) m),
#' capped at 1 (Storey 2002, lambda = 0.5). pi0 <= 1, so the adjusted values
#' are never larger than BH's. A missing p-value stays missing and is not
#' counted among the tests.
#' @noRd
tr_storey <- function(p, lambda = 0.5) {
  ok <- !is.na(p)
  q <- rep(NA_real_, length(p))
  if (!any(ok)) {
    return(q)
  }
  upper_tail <- sum(p[ok] > lambda)
  # Fall back to BH when the upper tail cannot estimate the null proportion.
  pi0 <- if (upper_tail == 0L) {
    1
  } else {
    min(1, upper_tail / ((1 - lambda) * sum(ok)))
  }
  q[ok] <- pmin(1, pi0 * stats::p.adjust(p[ok], method = "BH"))
  q
}

# Contrasts -------------------------------------------------------------------

#' Estimate How Much Each Transition Changes with a Covariate
#'
#' `transition_effects()` compares the networks that a [transition_regression()]
#' predicts at two values of a covariate, such as low and high achievement. Each
#' row of the result is one transition, with its probability at both values, the
#' difference between them, their ratio and 95% intervals.
#'
#' A coefficient of the regression compares one next state with a reference next
#' state on the log-odds scale, which is hard to read as a change in the
#' network. The difference is on the scale of the network itself: 0.10 means
#' that the transition is ten percentage points more likely at the second value.
#' An interval that excludes zero supports a change in that direction under the
#' fitted model. An interval that includes zero does not show that the
#' transition stays the same, because a small change can remain undetected. The
#' effects are associations and do not show that the covariate causes the
#' change.
#'
#' @export
#' @family regression
#' @param x A fitted model from [transition_regression()], also one with
#'   `mixed = TRUE` (see *Mixed models*). For the `print()` and `plot()`
#'   methods: a table from `transition_effects()`, or its `summary()` for
#'   `print()`.
#' @param term A `character` string, the covariate whose effect is reported; the
#'   other covariates keep their observed values. The default `NULL` reports
#'   every covariate of the model, each against its own reference value. For the
#'   `plot()`, `summary()` and `as.data.frame()` methods, the covariates whose
#'   contrasts are drawn or listed. The default `NULL` takes every covariate of
#'   the table.
#' @param values A vector of two values: the reference, then the comparison.
#'   Numbers for a numeric covariate, levels for a factor. By default a numeric
#'   covariate is compared at its 75th against its 25th percentile over the
#'   transitions the model is fitted on (the interquartile contrast; labelled
#'   `p75` and `p25`), and a factor level by level against its first level, one
#'   contrast per other level (with levels `A`, `B` and `C`: `B` against `A` and
#'   `C` against `A`). `values` is accepted only with a single `term`. The model
#'   is fitted once, so any two values can be read without refitting. Names
#'   given to the values label the table and the plots.
#' @param iter An `integer`, the number of bootstrap resamples, at least 2. The
#'   default is 200. More resamples make the limits of the intervals more stable
#'   from run to run. They do not make the intervals narrower.
#' @param level A `numeric` value, the confidence level of the intervals. The
#'   default is 0.95. See *Intervals*.
#' @param min_probability A `numeric` value. Only transitions whose pooled
#'   probability (the weight in a [tna()] model, covariates ignored) is at least
#'   this value are tested. The default is 0.05. Rare transitions have little
#'   data behind them. The choice depends on the overall probability and not on
#'   the size of the change, so it does not favour transitions that differ
#'   (Bourgon et al., 2010).
#' @param adjust A `logical` value or a `character` string, whether the table
#'   also holds p-values, and whether they are adjusted for the number of
#'   transitions tested. The intervals are the same with every choice.
#'   * `FALSE`: The intervals only (the default).
#'   * `"none"`: Also the unadjusted p-value `p`.
#'   * `TRUE` or `"storey"`: Also `p` and the adjusted p-value `p_adjusted`. See
#'     *P-values*.
#' @param min_resamples A `numeric` value between 1 and `iter`. An interval is
#'   reported only when at least this many bootstrap draws gave a usable value
#'   for the transition. The default is half of `iter`. A draw is not usable for
#'   an origin state that was absent from the resample or whose refit did not
#'   converge. With fewer usable draws the interval is missing, the direction is
#'   `"unavailable"`, and a warning of class `tna_warning_few_resamples` says
#'   how many transitions are concerned.
#' @param what For the `as.data.frame()` method, `"effects"` (the default) for
#'   the table of contrasts, or `"support"`, one row per origin state with what
#'   its intervals rest on: `transitions`, `actors` (the resampled units with a
#'   departure from the state), `estimator`, `converged`, `nonconverged_refits`
#'   (bootstrap refits of the state that did not converge and were left out),
#'   `tested` (transitions tested per contrast) and `min_resamples` (the fewest
#'   usable draws among them).
#' @param digits An `integer`, the number of decimals that `print()` shows. The
#'   default is 2.
#' @param sort A `logical` value. The default `TRUE` sorts by the size of the
#'   difference, and `FALSE` by transition.
#' @param cores An `integer`, the number of cores for the bootstrap. The default
#'   is 1. With more than one, `set.seed()` before the call reproduces the
#'   result only for the same number of cores, because each core has its own
#'   random numbers. Parallel draws use forked processes, which Windows does not
#'   have.
#' @param object For the `summary()` method, a table from
#'   `transition_effects()`.
#' @param alpha A `numeric` value. For the `summary()` method, the level at
#'   which adjusted p-values are counted. The default is 0.05.
#' @param type A `character` string. For the `plot()` method, `"network"` (the
#'   default) draws the change network with [cograph::splot()]; the others
#'   return a `ggplot`. `"bars"` draws the differences with their intervals.
#'   `"dumbbell"` draws one row per transition whose interval excludes zero,
#'   from its probability at the reference value (open circle) to its
#'   probability at the comparison value (filled circle), with the difference
#'   beside it; several contrasts are stacked on one probability scale.
#'   `"terms"` draws the same transitions under every covariate of the table,
#'   each difference with its interval, and needs at least two contrasts.
#' @param width For `type = "network"`: `"change"` (default) draws only the
#'   transitions whose interval excludes zero, with width by the size of the
#'   change; `"probability"` draws every transition, width by probability, the
#'   ones whose interval includes zero grey and dotted.
#' @param minimum A `numeric` value. For `type = "network"`, transitions below
#'   this probability at both values are not drawn. The default is 0.05.
#' @param show_top,label_top For `type = "network"`: the number of largest
#'   changes drawn and labelled (all by default).
#' @param label_with For `type = "network"`: what the edge labels show.
#'   `"difference"` (default) the signed difference in probability, comparison
#'   minus reference, such as `-0.13`; `"probabilities"` the two predicted
#'   probabilities, reference first, such as `0.24 -> 0.12`.
#' @param key A `logical` value. For `type = "network"`, the default `TRUE`
#'   draws a key under the network that says what the colors, the line types
#'   and the labels mean.
#' @param top_n For `type = "bars"`, `"dumbbell"` and `"terms"`: the number of
#'   largest differences drawn. The default is 20.
#' @param title For `type = "network"`: the title; by default the covariate and
#'   its two values.
#' @param ... For the `plot()` method with `type = "network"`: passed to
#'   [cograph::splot()]. Otherwise ignored.
#'
#' @return A `data.frame` of class `tna_transition_effects` with one row per
#'   tested transition of each contrast:
#'
#'   * `from`, `to`: The state the transition leaves and the state it enters.
#'   * `term`, `reference`, `comparison`: The covariate and the two values that
#'     are compared.
#'   * `pooled`: The probability of the transition with the covariates ignored,
#'     which is its weight in a [tna()] model.
#'   * `prob_reference`, `prob_comparison`: The predicted probabilities at the
#'     two values.
#'   * `difference`, `lower`, `upper`: The comparison probability minus the
#'     reference probability, and its interval. A positive value means that the
#'     transition is more likely at the comparison value.
#'   * `excludes_zero`: Whether the interval of the difference lies entirely
#'     above or below zero.
#'   * `ratio`, `ratio_lower`, `ratio_upper`: The comparison probability divided
#'     by the reference probability, and its interval from the same resamples. A
#'     ratio of 2 means twice as likely. A small difference can have a large
#'     ratio when both probabilities are low. It is `NA` when the reference
#'     probability is 0.
#'   * `p`, `p_adjusted`: The p-values, when `adjust` asks for them.
#'   * `resamples`: The number of draws in which the contrast could be
#'     calculated.
#'
#'   `print()` names the covariate and its values above the table, gives the
#'   number of transitions tested and how many intervals exclude zero, and
#'   rounds to `digits` decimals.
#'
#'   `summary()` returns only the transitions whose interval excludes zero, with
#'   the same columns. Its print also counts how many rise and fall and, with
#'   adjusted p-values, how many are below `alpha`.
#'
#'   `as.data.frame()` returns every tested transition as a plain data frame,
#'   with a further column `direction`: `"rises"` or `"falls"` when the interval
#'   lies above or below zero, `"unclear"` when it includes zero and
#'   `"unavailable"` when there is no interval.
#'
#'   `plot()` returns invisibly the drawn edges for `type = "network"` (`from`,
#'   `to`, `prob_reference`, `prob_comparison`, `difference`, `direction`), and
#'   a `ggplot` for the other types.
#'
#' @section Intervals:
#' The intervals come from a cluster bootstrap. Each resample draws the actors
#' of the model with replacement, together with all their transitions, refits
#' the model and calculates the difference and the ratio again. Drawing whole
#' actors allows for the likeness of one actor's sequences. Without an `actor`
#' in the model, whole sequences are drawn.
#'
#' The limits are percentiles of the resampled values. With \eqn{B} resamples
#' and a share \eqn{p} left out in each tail, they are the values of rank
#' \eqn{(B + 1) p} and \eqn{(B + 1)(1 - p)}, interpolated between neighbours
#' (Davison & Hinkley, 1997).
#'
#' @section P-values:
#' The p-value `p` is two-sided and counts how often the resampled difference
#' falls on the other side of zero. With \eqn{B} usable resamples, of which
#' \eqn{n_1} are at or below zero and \eqn{n_2} at or above it, it is
#' \eqn{\min(1, 2 (\min(n_1, n_2) + 1) / (B + 1))}, or 1 when every resampled
#' difference is zero. Its smallest possible value therefore depends on `iter`:
#' with 200 resamples it is 0.01.
#'
#' `p_adjusted` controls the expected share of false findings among the
#' transitions of one contrast that are declared significant (the false
#' discovery rate) with the method of Storey (2002). It is never larger than the
#' adjustment of Benjamini and Hochberg, which is used when no p-value lies
#' above 0.5. The probabilities that leave one state sum to one, so the tests
#' depend on each other and the adjusted values are approximate.
#'
#' @section Mixed models:
#' For a model fitted with `mixed = TRUE`, the probabilities are those of a
#' typical actor and unit, with the random effects at zero. The intervals and
#' p-values come from `iter` draws of the fixed effects from their estimated
#' sampling distribution and not from a bootstrap. `cores` and `min_resamples`
#' are not used.
#'
#' @section The change network:
#' `plot()` draws the transitions that change as a network. Blue solid edges are
#' more likely at the comparison value, and red dashed edges are less likely.
#' Each label gives the signed difference in probability or, with
#' `label_with = "probabilities"`, the two probabilities with the reference
#' first. Up to four contrasts are drawn in one row.
#'
#' @references Davison, A. C., & Hinkley, D. V. (1997). *Bootstrap Methods and
#'   Their Application*. Cambridge University Press.
#'   \doi{10.1017/CBO9780511802843}
#'
#' Bourgon, R., Gentleman, R., & Huber, W. (2010). Independent filtering
#' increases detection power for high-throughput experiments. *PNAS*, 107(21),
#' 9546-9551. \doi{10.1073/pnas.0914005107}
#'
#' Storey, J. D. (2002). A direct approach to false discovery rates. *Journal of
#' the Royal Statistical Society B*, 64(3), 479-498.
#' \doi{10.1111/1467-9868.00346}
#'
#' @seealso [transition_regression()] to fit the model; [predicted_network()]
#'   for the network at one value; [transition_curve()] for the change over many
#'   values of a numeric covariate; [effects_agreement()] to compare two tables
#'   of effects.
#' @examplesIf requireNamespace("nnet", quietly = TRUE)
#' prepared <- prepare_data(
#'   group_regulation_long,
#'   action = "Action",
#'   actor = "Actor",
#'   time = "Time"
#' )
#' model <- ftna(prepared)
#' fit <- transition_regression(
#'   model,
#'   covariates = c("Achiever", "progress"),
#'   actor = "Group"
#' )
#' set.seed(1)
#' # 20 resamples for speed; use at least 200 in an analysis
#' effects <- transition_effects(
#'   fit,
#'   term = "Achiever",
#'   values = c("Low", "High"),
#'   iter = 20
#' )
#' # The transitions whose interval excludes zero
#' summary(effects)
#' # The largest differences, with or without support
#' head(effects)
#' # The transitions that change, as a network
#' plot(effects)
#'
transition_effects <- function(
  x,
  term = NULL,
  values = NULL,
  iter = 200,
  level = 0.95,
  min_probability = 0.05,
  adjust = FALSE,
  sort = TRUE,
  cores = 1L,
  min_resamples = ceiling(iter / 2)
) {
  adjust <- tr_adjust(adjust)
  # a mixed fit: intervals from draws of its fixed effects, no refitting, so
  # no cores
  if (inherits(x, "tna_transition_mixed")) {
    tr_check_cores(iter, 1L, level)
    return(tm_effects(
      x,
      term,
      values,
      iter,
      level,
      min_probability,
      adjust,
      sort
    ))
  }
  tr_check_cores(iter, cores, level)
  tr_check_fit(x)
  if (
    !is.numeric(min_resamples) ||
      length(min_resamples) != 1L ||
      !is.finite(min_resamples) ||
      min_resamples < 1 ||
      min_resamples > iter
  ) {
    stop_(
      "{.arg min_resamples} must be a single number between 1 and
       {.arg iter}.",
      class = "tna_error_input"
    )
  }
  terms <- term %||% x$covariates
  if (!length(terms)) {
    stop_(
      "The model has no covariates, so there is no effect to report.",
      class = "tna_error_input"
    )
  }
  lapply(terms, tr_check_term, x = x)
  if (!is.null(values) && (length(terms) != 1L || length(values) != 2L)) {
    stop_(
      "{.arg values} must be two values of one {.arg term}, reference first.",
      class = "tna_error_input"
    )
  }
  specs <- tr_contrast_specs(x, terms, values)
  point <- lapply(specs, function(sp) {
    list(
      a = tr_marginal_matrix(x$fits, x$transitions, sp$ref),
      b = tr_marginal_matrix(x$fits, x$transitions, sp$cmp)
    )
  })
  # each resample is refitted once; every contrast is read from that refit
  draws <- tr_boot_draws(iter, cores, function() {
    tr <- tr_resample(x$transitions, x$actor)
    fits <- tr_fit_rows(tr, x$covariates, x$estimator, isTRUE(x$standardize))
    pairs <- lapply(specs, function(sp) {
      list(
        a = tr_marginal_matrix(fits, tr, sp$ref),
        b = tr_marginal_matrix(fits, tr, sp$cmp)
      )
    })
    # a row whose refit did not converge contributes nothing to this draw
    bad <- !tr_converged(fits)
    list(
      difference = lapply(pairs, function(pr) tr_blank_rows(pr$b - pr$a, bad)),
      ratio = lapply(pairs, function(pr) {
        tr_blank_rows(tr_ratio(pr$b, pr$a), bad)
      }),
      nonconverged = sum(bad),
      nonconverged_from = bad
    )
  })
  pooled <- prop.table(table(x$transitions$from, x$transitions$to), 1)
  states <- rownames(point[[1L]]$a)
  as_array <- function(m) {
    array(
      unlist(m),
      dim = c(length(states), length(states), iter),
      dimnames = list(states, states, NULL)
    )
  }
  single <- tr_single_actor(x$transitions, x$actor)
  parts <- Map(
    function(sp, pt, j) {
      boot <- as_array(lapply(draws, function(d) d$difference[[j]]))
      boot_ratio <- as_array(lapply(draws, function(d) d$ratio[[j]]))
      # one actor gives the same estimate in every resample, and a covariate
      # that never varies gives no difference: neither is an interval
      unknown <- states %in%
        c(single, tr_constant_states(x$transitions, sp$term))
      boot[unknown, , ] <- NA_real_
      boot_ratio[unknown, , ] <- NA_real_
      tr_contrast_rows(
        sp,
        pt,
        boot,
        boot_ratio,
        level,
        states,
        pooled,
        min_probability,
        j,
        adjust,
        min_resamples
      )
    },
    specs,
    point,
    seq_along(specs)
  )
  out <- do.call(rbind, unname(parts))
  # a contrast with no point estimate (a level absent from an origin state) is
  # unavailable by construction, not for want of draws
  few <- sum(out$resamples < min_resamples & !is.na(out$difference))
  if (few > 0L) {
    warning_(
      "{few} tested contrast{?s} {?rests/rest} on fewer than
       {as.integer(min_resamples)} usable bootstrap draws; their intervals
       are reported as unavailable. See
       {.code as.data.frame(x, what = \"support\")}.",
      class = "tna_warning_few_resamples"
    )
  }
  support <- tr_support(x, draws, out, states)
  out <- tr_effects_table(
    out,
    specs,
    adjust,
    sort,
    states,
    iter,
    x$actor,
    level
  )
  attr(out, "support") <- support
  out
}

#' Origin states whose departures all come from one actor.
#' @noRd
tr_single_actor <- function(trans, actor) {
  n <- tapply(as.character(trans[[actor]]), trans$from, function(v) {
    length(unique(v))
  })
  names(n)[!is.na(n) & n == 1L]
}

#' Origin states with several next states among whose departures `term` has one
#' value: its effect there is not estimated.
#' @noRd
tr_constant_states <- function(trans, term) {
  values <- tapply(as.character(trans[[term]]), trans$from, function(v) {
    length(unique(v))
  })
  targets <- tapply(as.character(trans$to), trans$from, function(v) {
    length(unique(v))
  })
  names(values)[!is.na(values) & values == 1L & targets > 1L]
}

#' `adjust` as the user gives it: FALSE (the interval only), TRUE (the default
#' adjustment, Storey's), or the name of what to report: "storey", "none" (the
#' unadjusted p-value) or "interval". Returned as one of the three names.
#' @noRd
tr_adjust <- function(adjust) {
  if (is.null(adjust) || isFALSE(adjust)) {
    return("interval")
  }
  if (isTRUE(adjust)) {
    return("storey")
  }
  types <- c("interval", "storey", "none")
  # a type may be abbreviated, as it could when the argument was matched
  # by match.arg()
  adjust <- if (
    is.character(adjust) && length(adjust) == 1L && !is.na(adjust)
  ) {
    types[pmatch(adjust, types)]
  } else {
    NA
  }
  if (is.na(adjust)) {
    stop_(
      "{.arg adjust} must be {.val {TRUE}}, {.val {FALSE}}, {.val storey} or
       {.val none}.",
      class = "tna_error_input"
    )
  }
  adjust
}

#' The finished effects table: ordered, with its columns in their documented
#' order and the attributes `print()`, `summary()` and `plot()` read.
#' @noRd
tr_effects_table <- function(
  out,
  specs,
  adjust,
  sort,
  states,
  iter,
  actor,
  level
) {
  reported <- switch(
    adjust,
    interval = character(0),
    none = "p",
    storey = c("p", "p_adjusted")
  )
  keys <- if (sort) {
    list(out$contrast, -abs(out$difference), out$from, out$to)
  } else {
    list(out$contrast, out$from, out$to)
  }
  out <- out[do.call(order, keys), , drop = FALSE]
  contrasts <- tr_contrast_table(specs, out)
  out <- out[c(
    "from",
    "to",
    "term",
    "reference",
    "comparison",
    "pooled",
    "prob_reference",
    "prob_comparison",
    "difference",
    "lower",
    "upper",
    "excludes_zero",
    "ratio",
    "ratio_lower",
    "ratio_upper",
    reported,
    "resamples"
  )]
  rownames(out) <- NULL
  attr(out, "states") <- states
  attr(out, "iter") <- iter
  attr(out, "actor") <- actor
  attr(out, "level") <- level
  # one row per contrast, with the whole table's counts: print() of head()
  # still reports them
  attr(out, "contrasts") <- contrasts
  class(out) <- c("tna_transition_effects", "data.frame")
  out
}

#' Rows (origin states) flagged in `bad` are set to missing: a refit that did
#' not converge gives no usable prediction for that state in that draw.
#' @noRd
tr_blank_rows <- function(m, bad) {
  drop <- intersect(names(bad)[bad], rownames(m))
  if (length(drop)) {
    m[drop, ] <- NA_real_
  }
  m
}

#' What the intervals of each origin state rest on: its transitions, the
#' resampled units (actors) that contribute a departure from it, its estimator,
#' the bootstrap refits that did not converge, and the fewest usable draws
#' among its tested transitions.
#' @noRd
tr_support <- function(x, draws, out, states) {
  fit <- summary(x)
  from <- as.character(x$transitions$from)
  actors <- vapply(
    states,
    function(s) length(unique(x$transitions[[x$actor]][from == s])),
    integer(1)
  )
  failed <- Reduce(
    `+`,
    lapply(draws, function(d) {
      as.integer(d$nonconverged_from[states] %in% TRUE)
    }),
    integer(length(states))
  )
  fewest <- vapply(
    states,
    function(s) {
      v <- out$resamples[out$from == s]
      if (length(v)) as.integer(min(v)) else NA_integer_
    },
    integer(1)
  )
  data.frame(
    from = states,
    transitions = fit$transitions[match(states, fit$from)],
    actors = actors,
    estimator = fit$estimator[match(states, fit$from)],
    converged = fit$converged[match(states, fit$from)],
    nonconverged_refits = failed,
    tested = as.integer(table(factor(out$from, levels = states))) %/%
      max(1L, length(unique(out$contrast))),
    min_resamples = fewest,
    row.names = NULL
  )
}

#' A probability of 0 at the reference has no ratio.
#' @noRd
tr_ratio <- function(b, a) ifelse(a > 0, b / a, NA_real_)

#' The contrasts to compute: for each term, its reference value against every
#' other value (one contrast for a numeric covariate or for given values; one
#' per level after the first for a factor).
#' @noRd
tr_contrast_specs <- function(x, terms, values) {
  unlist(
    lapply(terms, function(t) {
      ch <- tr_chosen_values(x, t, values)
      lapply(seq.int(2L, length(ch$values)), function(j) {
        list(
          term = t,
          ref = tr_values(x, t, ch$values[1L]),
          cmp = tr_values(x, t, ch$values[j]),
          reference = ch$labels[1L],
          comparison = ch$labels[j],
          reference_value = ch$shown[1L],
          comparison_value = ch$shown[j]
        )
      })
    }),
    recursive = FALSE
  )
}

tr_contrast_rows <- function(
  sp,
  pt,
  boot,
  boot_ratio,
  level,
  states,
  pooled,
  min_probability,
  j,
  adjust,
  min_resamples = 1
) {
  a <- (1 - level) / 2
  out <- data.frame(
    from = rep(states, times = length(states)),
    to = rep(states, each = length(states)),
    term = sp$term,
    reference = sp$reference,
    comparison = sp$comparison,
    prob_reference = as.vector(pt$a),
    prob_comparison = as.vector(pt$b),
    difference = as.vector(pt$b - pt$a),
    lower = as.vector(apply(boot, c(1, 2), tr_quantile, probs = a)),
    upper = as.vector(apply(boot, c(1, 2), tr_quantile, probs = 1 - a)),
    ratio = as.vector(tr_ratio(pt$b, pt$a)),
    ratio_lower = as.vector(apply(boot_ratio, c(1, 2), tr_quantile, probs = a)),
    ratio_upper = as.vector(apply(
      boot_ratio,
      c(1, 2),
      tr_quantile,
      probs = 1 - a
    )),
    resamples = as.vector(apply(!is.na(boot), c(1, 2), sum)),
    contrast = j
  )
  out$pooled <- as.vector(pooled[cbind(out$from, out$to)])
  tested <- which(out$pooled > 0 & out$pooled >= min_probability)
  out <- out[tested, , drop = FALSE]
  if (adjust != "interval") {
    out$p <- as.vector(apply(boot, c(1, 2), tr_boot_p))[tested]
  }
  # an interval on too few usable draws is not reported; a draw whose
  # reference probability is 0 has a difference but no ratio, so the ratios
  # are counted on their own
  few <- out$resamples < min_resamples
  out[few, c("lower", "upper")] <- NA_real_
  ratios <- as.vector(apply(!is.na(boot_ratio), c(1, 2), sum))[tested]
  out[few | ratios < min_resamples, c("ratio_lower", "ratio_upper")] <- NA_real_
  unavailable <- is.na(out$difference) | is.na(out$lower) | is.na(out$upper)
  out$excludes_zero <- ifelse(unavailable, NA, out$lower > 0 | out$upper < 0)
  # the false discovery rate is taken over the transitions of one contrast,
  # one network
  if (adjust != "interval") {
    out$p[unavailable] <- NA_real_
  }
  if (adjust == "storey") {
    out$p_adjusted <- tr_storey(out$p)
  }
  out
}

tr_contrast_table <- function(specs, out) {
  per <- split(out, factor(out$contrast, levels = seq_along(specs)))
  data.frame(
    term = vapply(specs, function(sp) sp$term, ""),
    reference = vapply(specs, function(sp) sp$reference, ""),
    comparison = vapply(specs, function(sp) sp$comparison, ""),
    reference_value = vapply(specs, function(sp) sp$reference_value, ""),
    comparison_value = vapply(specs, function(sp) sp$comparison_value, ""),
    tested = vapply(per, nrow, integer(1)),
    unavailable = vapply(
      per,
      function(d) sum(is.na(d$excludes_zero)),
      integer(1)
    ),
    excluding = vapply(
      per,
      function(d) sum(d$excludes_zero, na.rm = TRUE),
      integer(1)
    ),
    rises = vapply(
      per,
      function(d) sum(tr_direction(d) == "rises"),
      integer(1)
    ),
    falls = vapply(
      per,
      function(d) sum(tr_direction(d) == "falls"),
      integer(1)
    ),
    row.names = NULL
  )
}

#' The rows of an effects table split by contrast, in the order of its
#' contrasts attribute, each keeping the table's attributes and with the
#' matching contrast row as "contrast".
#' @noRd
tr_split_contrasts <- function(x) {
  d <- structure(x, class = "data.frame")
  info <- attr(x, "contrasts")
  key <- paste(d$term, d$reference, d$comparison, sep = "\r")
  info_key <- if (is.null(info)) {
    unique(key)
  } else {
    paste(info$term, info$reference, info$comparison, sep = "\r")
  }
  info_key <- info_key[info_key %in% key]
  lapply(info_key, function(k) {
    part <- x[key == k, , drop = FALSE]
    attr(part, "contrast") <- if (is.null(info)) {
      NULL
    } else {
      info[
        match(k, paste(info$term, info$reference, info$comparison, sep = "\r")),
      ]
    }
    part
  })
}

#' The rows of an effects table for the covariates in `term` (every row when
#' NULL). The contrasts attribute keeps the matching contrasts, so counts and
#' titles stay those of the full table; `[` keeps the other attributes and the
#' class.
#' @noRd
tr_select_terms <- function(x, term) {
  if (is.null(term)) {
    return(x)
  }
  d <- structure(x, class = "data.frame")
  info <- attr(x, "contrasts")
  known <- unique(c(info$term, d$term))
  if (
    !is.character(term) || !length(term) || anyNA(term) || !all(term %in% known)
  ) {
    stop_(
      "{.arg term} must be among the covariates of the table: {.val {known}}.",
      class = "tna_error_input"
    )
  }
  out <- x[d$term %in% term, , drop = FALSE]
  if (!is.null(info)) {
    info <- info[info$term %in% term, , drop = FALSE]
    rownames(info) <- NULL
    attr(out, "contrasts") <- info
  }
  out
}

#' "Transition effects of week: 12 against 1", with the values beside their
#' labels when they differ ("p75 (0.805) against p25 (0.364)").
#' @noRd
tr_effects_title <- function(part) {
  d <- structure(part, class = "data.frame")
  info <- attr(part, "contrast")
  labels <- c(d$reference[1], d$comparison[1])
  values <- if (is.null(info)) {
    labels
  } else {
    c(info$reference_value, info$comparison_value)
  }
  shown <- ifelse(labels == values, labels, sprintf("%s (%s)", labels, values))
  sprintf(
    "Transition effects of %s: %s against %s",
    d$term[1],
    shown[2],
    shown[1]
  )
}

tr_interval_note <- function(level) {
  sprintf(
    "  [%s interval]; * the interval of the difference excludes zero",
    if (is.null(level)) "percentile" else paste0(format(100 * level), "%")
  )
}

#' @rdname transition_effects
#' @export
print.tna_transition_effects <- function(x, digits = 2L, ...) {
  d <- structure(x, class = "data.frame")
  if (!nrow(d) || !all(tr_effect_columns %in% names(d))) {
    print(d, ...)
    return(invisible(x))
  }
  invisible(lapply(tr_split_contrasts(x), function(part) {
    info <- attr(part, "contrast")
    cat(tr_effects_title(part), "\n", sep = "")
    if (is.null(info)) {
      cat(sprintf(
        "  %d transitions, %d with an interval that excludes zero\n",
        nrow(part),
        sum(part$excludes_zero, na.rm = TRUE)
      ))
    } else {
      cat(sprintf(
        "  %d transitions tested, %d with an interval that excludes zero%s\n",
        info$tested,
        info$excluding,
        if (nrow(part) < info$tested) sprintf("; %d shown", nrow(part)) else ""
      ))
    }
    cat(tr_interval_note(attr(x, "level")), "\n\n", sep = "")
    print(
      tr_effects_display(
        structure(part, class = "data.frame"),
        digits,
        attr(x, "iter")
      ),
      row.names = FALSE,
      right = TRUE,
      ...
    )
    cat("\n")
  }))
  invisible(x)
}

tr_effect_columns <- c(
  "from",
  "to",
  "term",
  "reference",
  "comparison",
  "prob_reference",
  "prob_comparison",
  "difference",
  "lower",
  "upper",
  "excludes_zero",
  "ratio",
  "ratio_lower",
  "ratio_upper"
)

#' One printed line per transition: the two probabilities headed by their
#' values, each effect as "estimate [lower, upper]" with a star when the
#' interval of the difference excludes zero, p-values to 2 significant digits;
#' `resamples` only when some draws could not compute the contrast. The data
#' frame itself keeps every column.
#' @noRd
tr_effects_display <- function(d, digits, iter) {
  num <- function(v) formatC(round(v, digits), format = "f", digits = digits)
  with_interval <- function(v, lo, hi) {
    sprintf("%s [%s, %s]", num(v), num(lo), num(hi))
  }
  # headed by the values compared, whatever they are called
  shown <- stats::setNames(
    data.frame(d$from, d$to, num(d$prob_reference), num(d$prob_comparison)),
    c("from", "to", d$reference[1], d$comparison[1])
  )
  shown$difference <- paste0(
    with_interval(d$difference, d$lower, d$upper),
    ifelse(d$excludes_zero, " *", "  ")
  )
  shown$ratio <- with_interval(d$ratio, d$ratio_lower, d$ratio_upper)
  if ("p" %in% names(d)) {
    shown$p <- signif(d$p, 2)
  }
  if ("p_adjusted" %in% names(d)) {
    shown$p_adjusted <- signif(d$p_adjusted, 2)
  }
  if ("resamples" %in% names(d) && !is.null(iter) && any(d$resamples < iter)) {
    shown$resamples <- d$resamples
  }
  shown
}

#' @rdname transition_effects
#' @export
summary.tna_transition_effects <- function(
  object,
  alpha = 0.05,
  term = NULL,
  ...
) {
  object <- tr_select_terms(object, term)
  d <- structure(object, class = "data.frame")
  out <- object[which(d$excludes_zero), , drop = FALSE]
  info <- attr(object, "contrasts")
  if (!is.null(info) && "p_adjusted" %in% names(d)) {
    info$below_alpha <- vapply(
      seq_len(nrow(info)),
      function(i) {
        sum(
          d$p_adjusted[
            d$term == info$term[i] &
              d$reference == info$reference[i] &
              d$comparison == info$comparison[i]
          ] <
            alpha,
          na.rm = TRUE
        )
      },
      integer(1)
    )
  }
  attr(out, "contrasts") <- info
  attr(out, "alpha") <- alpha
  class(out) <- c("summary.tna_transition_effects", "data.frame")
  out
}

#' @rdname transition_effects
#' @export
print.summary.tna_transition_effects <- function(x, digits = 2L, ...) {
  info <- attr(x, "contrasts")
  d <- structure(x, class = "data.frame")
  # every contrast is reported, also one whose intervals all include zero
  rows <- if (is.null(info)) {
    unique(d[c("term", "reference", "comparison")])
  } else {
    info
  }
  invisible(lapply(seq_len(nrow(rows)), function(i) {
    r <- rows[i, , drop = FALSE]
    part <- x[
      d$term == r$term &
        d$reference == r$reference &
        d$comparison == r$comparison,
      ,
      drop = FALSE
    ]
    attr(part, "contrast") <- if (is.null(info)) NULL else r
    title <- if (nrow(part)) {
      tr_effects_title(part)
    } else {
      sprintf(
        "Transition effects of %s: %s against %s",
        r$term,
        r$comparison,
        r$reference
      )
    }
    cat(title, "\n", sep = "")
    below <- if ("below_alpha" %in% names(r)) {
      sprintf(
        "; %d below adjusted p %s",
        r$below_alpha,
        format(attr(x, "alpha"))
      )
    } else {
      ""
    }
    excluding <- if (is.null(info)) nrow(part) else r$excluding
    cat(sprintf(
      "  %s%d intervals exclude zero (%d rise, %d fall)%s%s\n",
      if (is.null(info)) "" else sprintf("%d transitions tested; ", r$tested),
      excluding,
      if (is.null(info)) sum(tr_direction(part) == "rises") else r$rises,
      if (is.null(info)) sum(tr_direction(part) == "falls") else r$falls,
      below,
      if (nrow(part) < excluding) sprintf("; %d shown", nrow(part)) else ""
    ))
    if (isTRUE(r$unavailable > 0L)) {
      cat(sprintf(
        "  Intervals unavailable for %d transitions.\n",
        r$unavailable
      ))
    }
    if (!nrow(part)) {
      cat("  No interval excludes zero.\n\n")
      return(invisible())
    }
    cat(
      sub("; \\*.*$", "", tr_interval_note(attr(x, "level"))),
      "\n\n",
      sep = ""
    )
    shown <- tr_effects_display(
      structure(part, class = "data.frame"),
      digits,
      attr(x, "iter")
    )
    shown$difference <- sub(" \\*$", "", shown$difference)
    print(shown, row.names = FALSE, right = TRUE, ...)
    cat("\n")
  }))
  invisible(x)
}

#' @rdname transition_effects
#' @export
plot.tna_transition_effects <- function(
  x,
  type = c("network", "bars", "dumbbell", "terms"),
  width = c("change", "probability"),
  minimum = 0.05,
  show_top = Inf,
  label_top = Inf,
  top_n = 20,
  title = NULL,
  term = NULL,
  label_with = c("difference", "probabilities"),
  key = TRUE,
  ...
) {
  type <- check_match(type, c("network", "bars", "dumbbell", "terms"))
  width <- check_match(width, c("change", "probability"))
  label_with <- check_match(label_with, c("difference", "probabilities"))
  check_flag(key)
  x <- tr_select_terms(x, term)
  parts <- tr_split_contrasts(x)
  if (identical(type, "bars")) {
    return(tr_plot_bars(parts, top_n))
  }
  if (identical(type, "dumbbell")) {
    return(tr_plot_dumbbell(parts, top_n))
  }
  if (identical(type, "terms")) {
    return(tr_plot_terms(parts, top_n))
  }
  if (length(parts) == 1L) {
    return(tr_plot_change(
      x,
      width = width,
      minimum = minimum,
      show_top = show_top,
      label_top = label_top,
      title = title,
      label_with = label_with,
      key = key,
      ...
    ))
  }
  # one change network per contrast, side by side; par() is restored
  # afterwards
  old <- graphics::par(mfrow = tr_grid(length(parts)))
  on.exit(graphics::par(old), add = TRUE)
  drawn <- lapply(parts, function(part) {
    if (identical(width, "change") && !any(part$excludes_zero, na.rm = TRUE)) {
      graphics::plot.new()
      graphics::title(
        main = sprintf(
          "%s: %s \u2192 %s",
          part$term[1],
          part$reference[1],
          part$comparison[1]
        )
      )
      graphics::text(0.5, 0.5, "No interval excludes zero")
      return(NULL)
    }
    e <- tr_plot_change(
      part,
      width = width,
      minimum = minimum,
      show_top = show_top,
      label_top = label_top,
      title = NULL,
      label_with = label_with,
      key = key,
      ...
    )
    if (nrow(e)) {
      cbind(
        term = part$term[1],
        reference = part$reference[1],
        comparison = part$comparison[1],
        e
      )
    }
  })
  invisible(do.call(rbind, drawn))
}

#' The verdict of each row of an effects table: "rises" or "falls" when the
#' interval of the difference lies above or below zero, "unclear" when it
#' includes zero, "unavailable" when no interval could be computed.
#' @noRd
tr_direction <- function(d) {
  ifelse(
    is.na(d$excludes_zero),
    "unavailable",
    ifelse(
      d$excludes_zero & d$lower > 0,
      "rises",
      ifelse(d$excludes_zero & d$upper < 0, "falls", "unclear")
    )
  )
}

#' @rdname transition_effects
#' @param row.names,optional For the `as.data.frame()` method: ignored; the
#'   rows are numbered.
#' @export
as.data.frame.tna_transition_effects <- function(
  x,
  row.names = NULL,
  optional = FALSE,
  term = NULL,
  what = c("effects", "support"),
  ...
) {
  what <- check_match(what, c("effects", "support"))
  if (identical(what, "support")) {
    support <- attr(x, "support")
    if (is.null(support)) {
      stop_(
        "This table carries no bootstrap support. Read it from the table as
         {.fn transition_effects} returned it, before {.fn subset}.",
        class = "tna_error_input"
      )
    }
    return(support)
  }
  x <- tr_select_terms(x, term)
  d <- structure(x, class = "data.frame")
  if (!all(tr_effect_columns %in% names(d))) {
    return(d)
  }
  after <- match("excludes_zero", names(d))
  out <- data.frame(
    d[seq_len(after)],
    direction = tr_direction(d),
    d[-seq_len(after)],
    row.names = NULL
  )
  attributes(out) <- attributes(out)[c("names", "row.names", "class")]
  out
}

#' Compare Two Tables of Transition Effects
#'
#' `effects_agreement()` measures how far two [transition_effects()] tables lead
#' to the same conclusions about the transitions they share. It answers two
#' common questions: whether the results depend on the random resamples, by
#' comparing two runs with different seeds, and whether they depend on how a
#' covariate is coded, for example as a score or in groups. Each row of the
#' result is one contrast.
#'
#' Good agreement shows as a correlation and a `same_verdict` close to 1, no
#' `opposite` transitions, and small differences between the limits. Two runs of
#' one model share their point estimates, so their correlation is 1, and only
#' the measures of the intervals are informative. Agreement shows that the
#' results are stable against that choice. It does not show that they are
#' correct.
#'
#' @export
#' @family regression
#' @param a,b Two tables from [transition_effects()]. Two tables of one contrast
#'   each are compared directly, also when their terms differ (one covariate
#'   coded two ways); otherwise each contrast of `a` is compared with the same
#'   term and values in `b`, one row per contrast, with `term`, `reference` and
#'   `comparison` first.
#'
#' @return A `data.frame` of class `tna_effects_agreement` with one row per
#'   contrast:
#'
#'   * `term`, `reference`, `comparison`: The covariate and its two values, when
#'     several contrasts are compared.
#'   * `compared`: The number of transitions present in both tables with a
#'     difference and an interval in both. All other columns use these.
#'   * `correlation`: The correlation between the differences of the two tables,
#'     from -1 to 1. It is `NA` when all differences of a table are equal.
#'   * `same_sign`: The share of transitions whose differences have the same
#'     sign, from 0 to 1.
#'   * `excludes_zero_a`, `excludes_zero_b`, `excludes_zero_both`: The number of
#'     transitions whose interval excludes zero in `a`, in `b` and in both.
#'   * `opposite`: The number of transitions whose intervals exclude zero in
#'     both tables but in opposite directions. Any value above 0 is a
#'     contradiction between the tables.
#'   * `same_verdict`: The share of transitions on which the tables agree
#'     whether the interval excludes zero, from 0 to 1.
#'   * `max_limit_diff`, `mean_limit_diff`: The largest and the mean absolute
#'     difference between the limits of the intervals, as probabilities.
#'
#'   `print()` shows one line per measure and one column per contrast, rounded
#'   to `digits` decimals.
#'
#' @seealso [transition_effects()] for the tables that are compared.
#' @examplesIf requireNamespace("nnet", quietly = TRUE)
#' prepared <- prepare_data(
#'   group_regulation_long,
#'   action = "Action",
#'   actor = "Actor",
#'   time = "Time"
#' )
#' model <- ftna(prepared)
#' fit <- transition_regression(model, covariates = "Achiever", actor = "Group")
#' # 20 resamples for speed
#' set.seed(1)
#' a <- transition_effects(fit, term = "Achiever", iter = 20)
#' set.seed(2)
#' b <- transition_effects(fit, term = "Achiever", iter = 20)
#' # Two seeds: only the limits of the intervals can differ
#' effects_agreement(a, b)
#'
effects_agreement <- function(a, b) {
  if (
    !inherits(a, "tna_transition_effects") ||
      !inherits(b, "tna_transition_effects")
  ) {
    stop_(
      "{.arg a} and {.arg b} must be tables from {.fn transition_effects}.",
      class = "tna_error_input"
    )
  }
  parts_a <- tr_split_contrasts(a)
  parts_b <- tr_split_contrasts(b)
  # two single contrasts are compared directly, whatever their terms (a
  # covariate coded two ways); otherwise each contrast of `a` is compared with
  # the same contrast of `b`
  if (length(parts_a) == 1L && length(parts_b) == 1L) {
    out <- tr_agreement_row(parts_a[[1L]], parts_b[[1L]])
  } else {
    key <- function(part) {
      paste(part$term[1], part$reference[1], part$comparison[1], sep = "\r")
    }
    keys_b <- vapply(parts_b, key, "")
    rows <- lapply(parts_a, function(part) {
      at <- match(key(part), keys_b)
      if (is.na(at)) {
        return(NULL)
      }
      cbind(
        term = part$term[1],
        reference = part$reference[1],
        comparison = part$comparison[1],
        tr_agreement_row(part, parts_b[[at]])
      )
    })
    out <- do.call(rbind, rows)
    if (is.null(out)) {
      stop_(
        "{.arg a} and {.arg b} share no contrast (term and values).",
        class = "tna_error_input"
      )
    }
  }
  rownames(out) <- NULL
  class(out) <- c("tna_effects_agreement", "data.frame")
  out
}

#' @rdname effects_agreement
#' @param x For the `print()` method: the result of `effects_agreement()`.
#' @param digits For the `print()` method: decimals shown. Default `2`.
#' @param ... Ignored.
#' @export
print.tna_effects_agreement <- function(x, digits = 2L, ...) {
  d <- structure(x, class = "data.frame")
  measures <- c(
    compared = "transitions compared",
    correlation = "correlation of the differences",
    same_sign = "share with the same sign",
    excludes_zero_a = "intervals excluding zero in a",
    excludes_zero_b = "intervals excluding zero in b",
    excludes_zero_both = "excluding zero in both",
    opposite = "of those, opposite signs",
    same_verdict = "share with the same verdict",
    max_limit_diff = "largest change of a limit",
    mean_limit_diff = "mean change of a limit"
  )
  # one line per measure, one column per compared contrast
  shown <- data.frame(measure = unname(measures), check.names = FALSE)
  labels <- if ("term" %in% names(d)) d$term else "a against b"
  labels <- make.unique(labels)
  values <- lapply(seq_len(nrow(d)), function(i) {
    vapply(
      names(measures),
      function(m) {
        v <- d[[m]][i]
        counts <- c(
          "compared",
          "excludes_zero_a",
          "excludes_zero_b",
          "excludes_zero_both",
          "opposite"
        )
        if (m %in% counts) {
          format(v)
        } else {
          formatC(v, format = "f", digits = digits)
        }
      },
      character(1)
    )
  })
  shown[labels] <- values
  cat("Agreement of two transition effects tables\n\n")
  print(shown, row.names = FALSE, right = FALSE, ...)
  invisible(x)
}

tr_agreement_row <- function(a, b) {
  a <- structure(a, class = "data.frame")
  b <- structure(b, class = "data.frame")
  at <- match(paste(a$from, a$to, sep = "\r"), paste(b$from, b$to, sep = "\r"))
  keep <- which(!is.na(at))
  keep <- keep[
    is.finite(a$difference[keep]) &
      is.finite(b$difference[at[keep]]) &
      !is.na(a$excludes_zero[keep]) &
      !is.na(b$excludes_zero[at[keep]])
  ]
  a <- a[keep, , drop = FALSE]
  b <- b[at[keep], , drop = FALSE]
  both <- a$excludes_zero & b$excludes_zero
  limits <- abs(c(a$lower - b$lower, a$upper - b$upper))
  variable <- function(v) length(unique(v)) > 1L
  share <- function(v) if (length(v)) mean(v) else NA_real_
  data.frame(
    compared = nrow(a),
    correlation = if (variable(a$difference) && variable(b$difference)) {
      stats::cor(a$difference, b$difference)
    } else {
      NA_real_
    },
    same_sign = share(sign(a$difference) == sign(b$difference)),
    excludes_zero_a = sum(a$excludes_zero),
    excludes_zero_b = sum(b$excludes_zero),
    excludes_zero_both = sum(both),
    opposite = sum(both & tr_direction(a) != tr_direction(b)),
    same_verdict = share(a$excludes_zero == b$excludes_zero),
    max_limit_diff = if (length(limits)) max(limits) else NA_real_,
    mean_limit_diff = share(limits)
  )
}
