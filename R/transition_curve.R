#' Estimate the Transition Probabilities Along a Numeric Covariate
#'
#' `transition_curve()` gives the probability of every transition at several
#' values of a numeric covariate, such as the progress of a session, as a
#' [rtna()] predicts it. The other covariates keep their
#' observed values. Each row of the result is one transition at one value, with
#' an interval from the same resamples as those of [transition_effects()].
#'
#' The covariate enters the model linearly on the log-odds scale, so each curve
#' is a smooth trend. It shows how far a transition moves across the range and
#' how uncertain that is. It cannot show a bend or a jump at a particular value.
#'
#' @export
#' @family regression
#' @param x A fitted model from [rtna()]. With `mixed = TRUE`,
#'   the probabilities are those of a typical actor and unit, and the intervals
#'   come from draws of the fixed effects, so `cores` is not used. For the
#'   `print()` and `plot()` methods, a curve from `transition_curve()`, or its
#'   `summary()` for `print()`.
#' @param term A `character` string, a numeric covariate of the model.
#' @param at A `numeric` vector of the values at which the probabilities are
#'   predicted. The default `NULL` takes round values across the observed range
#'   of `term`.
#'
#' @inheritParams transition_effects
#' @param object For the `summary()` method, a curve from `transition_curve()`.
#' @param top_n An `integer`. For the `plot()` method, the number of transitions
#'   drawn, those that change most. The default is 4.
#' @param type A `character` string. For the `plot()` method, the figure that is
#'   drawn:
#'
#'   * `"lines"`: The transitions in one panel (the default).
#'   * `"panels"`: One panel per transition, each on its own scale. A transition
#'     is blue and solid when its probability rises over the range, red and
#'     dashed when it falls, and grey and dotted when the interval of the change
#'     includes zero.
#'   * `"composition"`: For each origin state in `from`, where its departures go
#'     along the covariate, as stacked areas that sum to one. The seven most
#'     probable next states keep their own color and the rest are summed as
#'     "other".
#' @param from A `character` vector. For `type = "composition"`, the origin
#'   states drawn, one panel each. The default `NULL` takes the origin states of
#'   the `top_n` transitions that change most.
#' @param digits An `integer`, the number of decimals that `print()` shows. The
#'   default is 2.
#' @param ... Not used.
#'
#' @return A `data.frame` of class `tna_transition_curve` with one row per
#'   transition and value. Transitions that never occur in the data are left
#'   out. The columns are:
#'
#'   * `from`, `to`: The state the transition leaves and the state it enters.
#'   * `term`, `value`: The covariate and its value.
#'   * `probability`: The predicted probability of the transition at the value.
#'   * `lower`, `upper`: The interval of the probability.
#'
#' `summary()` returns a `data.frame` with one row per transition, sorted by the
#' size of the change: `term`, `from`, `to`, `start` and `end` (the probability
#' at the smallest and at the largest value of `at`), `change` (`end` minus
#' `start`), its interval `lower` and `upper` from the same resamples, and
#' `excludes_zero`, whether that interval lies entirely above or below zero.
#' `plot()` returns a `ggplot`.
#'
#' @seealso [transition_effects()] for the difference between two values.
#' @examplesIf requireNamespace("nnet", quietly = TRUE)
#' prepared <- prepare_data(
#'   group_regulation_long,
#'   action = "Action",
#'   actor = "Actor",
#'   time = "Time"
#' )
#' model <- ftna(prepared)
#' fit <- rtna(model, covariates = "progress", actor = "Group")
#' set.seed(1)
#' # 20 resamples for speed; use at least 200 in an analysis
#' curve <- transition_curve(fit, term = "progress", iter = 20)
#' # The change of each transition from the smallest to the largest value
#' head(summary(curve))
#' plot(curve)
#'
transition_curve <- function(
  x,
  term,
  at = NULL,
  iter = 200,
  level = 0.95,
  cores = 1L
) {
  # a mixed fit: intervals from draws of its fixed effects, no refitting, so
  # no cores
  mixed <- inherits(x, "tna_transition_mixed")
  if (!mixed) {
    tr_check_fit(x)
  }
  tr_check_cores(iter, if (mixed) 1L else cores, level)
  if (
    !is.character(term) ||
      length(term) != 1L ||
      !term %in% x$covariates ||
      !is.numeric(x$transitions[[term]])
  ) {
    stop_(
      "{.arg term} must be a numeric covariate of the model.",
      class = "tna_error_input"
    )
  }
  if (is.null(at)) {
    # round values across the observed range of the covariate
    observed <- range(x$transitions[[term]])
    at <- pretty(observed, n = 6)
    at <- at[at >= observed[1] & at <= observed[2]]
  }
  if (!is.numeric(at) || !length(at) || any(!is.finite(at))) {
    stop_(
      "{.arg at} must be numeric values of {.arg term}.",
      class = "tna_error_input"
    )
  }
  at <- unique(at)
  states <- levels(x$transitions$from)
  if (mixed) {
    curve <- tm_curve(x, term, at, iter)
    est <- curve$est
    boot <- curve$boot
  } else {
    curves <- function(fits, rows) {
      matrix(
        unlist(lapply(at, function(v) {
          as.vector(tr_marginal_matrix(
            fits,
            x$transitions,
            x$covariates,
            stats::setNames(list(v), term),
            rows
          ))
        })),
        nrow = length(states)^2
      )
    }
    est <- curves(x$fits, tr_state_rows(x$transitions))
    units <- tr_unit_rows(x$transitions, x$actor)
    draws <- tr_boot_draws(iter, cores, function() {
      rows <- tr_resample_rows(units)
      fits <- tr_fit_rows(
        x$transitions,
        x$covariates,
        x$estimator,
        isTRUE(x$standardize),
        rows
      )
      # a row whose refit did not converge contributes nothing to this draw;
      # the rows of `value` run over the origin states within each destination
      bad <- !tr_converged(fits)
      value <- curves(fits, rows)
      value[
        rep(states %in% names(bad)[bad], times = length(states)),
      ] <- NA_real_
      list(value = value, nonconverged = sum(bad))
    })
    boot <- array(
      unlist(lapply(draws, function(d) d$value)),
      dim = c(length(states)^2, length(at), iter)
    )
    # one actor gives the same estimate in every resample: that is not an
    # interval
    boot[
      rep(
        states %in% tr_single_actor(x$transitions, x$actor),
        times = length(states)
      ),
      ,
    ] <- NA_real_
  }
  a <- (1 - level) / 2
  # the change from the smallest to the largest value of `at`, per draw
  first <- which.min(at)
  last <- which.max(at)
  moved <- matrix(boot[, last, ] - boot[, first, ], nrow = length(states)^2)
  moved[
    rep(
      states %in% tr_constant_states(x$transitions, term),
      times = length(states)
    ),
  ] <- NA_real_
  change <- data.frame(
    from = rep(states, times = length(states)),
    to = rep(states, each = length(states)),
    lower = apply(moved, 1, tr_quantile, probs = a),
    upper = apply(moved, 1, tr_quantile, probs = 1 - a)
  )
  out <- data.frame(
    from = rep(rep(states, times = length(states)), times = length(at)),
    to = rep(rep(states, each = length(states)), times = length(at)),
    term = term,
    value = rep(at, each = length(states)^2),
    probability = as.vector(est),
    lower = as.vector(apply(boot, c(1, 2), tr_quantile, probs = a)),
    upper = as.vector(apply(boot, c(1, 2), tr_quantile, probs = 1 - a))
  )
  # transitions that never occur are left out, as transition_effects() leaves
  # them out
  observed <- table(x$transitions$from, x$transitions$to)
  out <- out[
    !is.na(out$probability) & observed[cbind(out$from, out$to)] > 0,
    ,
    drop = FALSE
  ]
  rownames(out) <- NULL
  attr(out, "at") <- at
  attr(out, "level") <- level
  attr(out, "change") <- change
  class(out) <- c("tna_transition_curve", "data.frame")
  out
}

#' @rdname transition_curve
#' @export
print.tna_transition_curve <- function(x, digits = 2L, ...) {
  d <- structure(x, class = "data.frame")
  if (!nrow(d) || !all(c("term", "value") %in% names(d))) {
    print(d, ...)
    return(invisible(x))
  }
  at <- attr(x, "at") %||% unique(d$value)
  cat(sprintf(
    "Transition probabilities along %s at %d values (%s)\n",
    d$term[1],
    length(at),
    paste(format(at), collapse = ", ")
  ))
  d[c("probability", "lower", "upper")] <- lapply(
    d[c("probability", "lower", "upper")],
    round,
    digits
  )
  print(d[setdiff(names(d), "term")], row.names = FALSE, ...)
  invisible(x)
}

#' @rdname transition_curve
#' @export
summary.tna_transition_curve <- function(object, ...) {
  lo <- object[object$value == min(object$value), , drop = FALSE]
  hi <- object[object$value == max(object$value), , drop = FALSE]
  key <- function(d) paste(d$from, d$to, sep = "\r")
  hi <- hi[match(key(lo), key(hi)), , drop = FALSE]
  out <- data.frame(
    term = lo$term,
    from = lo$from,
    to = lo$to,
    start = lo$probability,
    end = hi$probability,
    change = hi$probability - lo$probability
  )
  interval <- attr(object, "change")
  grid <- attr(object, "at")
  if (!is.null(grid) && !identical(range(grid), range(object$value))) {
    interval <- NULL
  }
  at <- if (is.null(interval)) NA_integer_ else match(key(out), key(interval))
  out$lower <- if (is.null(interval)) NA_real_ else interval$lower[at]
  out$upper <- if (is.null(interval)) NA_real_ else interval$upper[at]
  out$excludes_zero <- !is.na(out$lower) &
    !is.na(out$upper) &
    (out$lower > 0 | out$upper < 0)
  out <- out[order(-abs(out$change), out$from, out$to), , drop = FALSE]
  rownames(out) <- NULL
  attr(out, "values") <- range(object$value)
  attr(out, "level") <- attr(object, "level")
  attr(out, "transitions") <- nrow(out)
  attr(out, "excluding") <- sum(out$excludes_zero)
  class(out) <- c("summary.tna_transition_curve", "data.frame")
  out
}

#' @rdname transition_curve
#' @export
print.summary.tna_transition_curve <- function(x, digits = 2L, ...) {
  d <- structure(x, class = "data.frame")
  values <- attr(x, "values")
  total <- attr(x, "transitions") %||% nrow(d)
  cat(sprintf(
    "Change along %s from %s to %s\n",
    d$term[1] %||% "the covariate",
    format(values[1] %||% NA),
    format(values[2] %||% NA)
  ))
  cat(sprintf(
    "  %d transitions, %d with an interval of the change that excludes zero%s\n",
    total,
    attr(x, "excluding") %||% sum(d$excludes_zero),
    if (nrow(d) < total) sprintf("; %d shown", nrow(d)) else ""
  ))
  level <- attr(x, "level")
  coverage <- if (is.null(level)) {
    "percentile"
  } else {
    paste0(format(100 * level), "%")
  }
  cat(sprintf(
    "  change [%s interval]; * the interval excludes zero\n\n",
    coverage
  ))
  num <- function(v) formatC(round(v, digits), format = "f", digits = digits)
  shown <- data.frame(from = d$from, to = d$to, check.names = FALSE)
  shown[[sprintf("%s %s", d$term[1], format(values[1]))]] <- num(d$start)
  shown[[sprintf("%s %s", d$term[1], format(values[2]))]] <- num(d$end)
  shown$change <- paste0(
    sprintf("%s [%s, %s]", num(d$change), num(d$lower), num(d$upper)),
    ifelse(d$excludes_zero, " *", "  ")
  )
  print(shown, row.names = FALSE, right = TRUE, ...)
  invisible(x)
}

#' @rdname transition_curve
#' @export
plot.tna_transition_curve <- function(
  x,
  top_n = 4,
  type = c("lines", "panels", "composition"),
  from = NULL,
  ...
) {
  type <- check_match(type, c("lines", "panels", "composition"))
  if (identical(type, "panels")) {
    return(tr_curve_panels(x, top_n))
  }
  if (identical(type, "composition")) {
    return(tr_curve_composition(x, from, top_n))
  }
  changes <- summary(x)
  edges <- utils::head(paste(changes$from, "\u2192", changes$to), top_n)
  d <- structure(x, class = "data.frame")
  d$edge <- paste(d$from, "\u2192", d$to)
  d <- d[d$edge %in% edges, , drop = FALSE]
  d$edge <- factor(d$edge, levels = edges)
  values <- sort(unique(d$value))
  axis_breaks <- if (length(values) <= 8L) {
    values
  } else {
    ticks <- pretty(values, n = 6)
    ticks[ticks >= min(values) & ticks <= max(values)]
  }
  # colours, shapes and line types are recycled at different lengths, so every
  # line of a long list keeps its own combination
  colours <- rep(
    okabe_ito[c(1, 2, 3, 5, 6, 7, 8, 9)],
    length.out = length(edges)
  )
  ggplot2::ggplot(
    d,
    ggplot2::aes(
      x = !!rlang::sym("value"),
      y = !!rlang::sym("probability"),
      colour = !!rlang::sym("edge"),
      linetype = !!rlang::sym("edge"),
      shape = !!rlang::sym("edge")
    )
  ) +
    ggplot2::geom_ribbon(
      ggplot2::aes(
        ymin = !!rlang::sym("lower"),
        ymax = !!rlang::sym("upper"),
        fill = !!rlang::sym("edge")
      ),
      alpha = 0.15,
      colour = NA
    ) +
    ggplot2::geom_line(linewidth = 0.8) +
    ggplot2::geom_point(size = 2) +
    ggplot2::scale_colour_manual(values = colours) +
    ggplot2::scale_fill_manual(values = colours, guide = "none") +
    ggplot2::scale_shape_manual(
      values = rep(tr_shapes, length.out = length(edges))
    ) +
    ggplot2::scale_linetype_manual(
      values = rep(tr_linetypes, length.out = length(edges))
    ) +
    ggplot2::scale_x_continuous(
      breaks = axis_breaks,
      expand = ggplot2::expansion(mult = 0.02)
    ) +
    ggplot2::labs(
      x = x$term[1],
      y = "Transition probability",
      colour = NULL,
      linetype = NULL,
      shape = NULL
    ) +
    ggplot2::guides(
      colour = ggplot2::guide_legend(ncol = 2),
      linetype = ggplot2::guide_legend(ncol = 2),
      shape = ggplot2::guide_legend(ncol = 2)
    ) +
    ggplot2::theme_minimal(base_size = 12) +
    ggplot2::theme(
      legend.position = "bottom",
      panel.grid.minor = ggplot2::element_blank()
    )
}
