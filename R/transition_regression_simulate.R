# Sequences drawn from a fitted transition regression.

#' Simulate Sequences from a Transition Regression
#'
#' `simulate()` draws new sequences from a fitted [transition_regression()]. The
#' result is what the model says the data would look like. It serves to compare
#' simulated with observed sequences, which shows what the model does not
#' reproduce, and for simulation studies.
#'
#' Every simulated sequence keeps the first state, the length and the covariates
#' of an observed sequence. Each following state is drawn from the fitted
#' probabilities of the state the simulated sequence is in, at the covariates of
#' that step.
#'
#' A sequence stops early when it reaches a state that the model cannot leave: a
#' state that was never left in the data, or one that was never left at the
#' level that a categorical covariate has at that step. Where a sequence of the
#' data has a gap, because a state is missing or its transition was left out,
#' the simulated sequence starts again from the observed state after the gap.
#'
#' @export
#' @family regression
#' @param object A fitted model from [transition_regression()], with or without
#'   `mixed = TRUE`. The table that was fitted must have the column `position`
#'   of [transition_data()].
#' @param nsim An `integer`, the number of simulated copies of the data. The
#'   default is 1.
#' @param seed An `integer` passed to `set.seed()`. The random state of the
#'   session is restored afterwards. The default `NULL` continues from that
#'   state.
#' @param ... Not used.
#'
#' @return A `data.frame` with one row per simulated transition and the columns:
#'
#'   * `sim`: The number of the copy.
#'   * `sequence`, `position`: The sequence and the time point, as in the fit.
#'   * The column of the actor.
#'   * `from`, `to`: The state the transition leaves and the state it enters.
#'   * The covariates of the model.
#'
#' The attribute `seed` holds the random state that the draws started from.
#'
#' @section Mixed models and split covariates:
#' For a mixed model, every copy draws new random intercepts for every actor and
#' unit from their fitted normal distributions, so the actors of a copy differ
#' from each other as much as the model says.
#'
#' For a covariate named in `within_between`, the actor's mean is that of the
#' state the simulated sequence is in. A sequence stops in a state that its
#' actor never left in the data, because the mean does not exist there.
#'
#' @seealso [transition_regression()] to fit the model, and [transition_cv()] to
#'   compare models by how well they predict.
#' @examplesIf requireNamespace("nnet", quietly = TRUE)
#' prepared <- prepare_data(
#'   group_regulation_long,
#'   action = "Action",
#'   actor = "Actor",
#'   time = "Time"
#' )
#' model <- ftna(prepared)
#' fit <- transition_regression(model, covariates = "progress", actor = "Group")
#' # Two simulated copies of the data
#' drawn <- simulate(fit, nsim = 2, seed = 1)
#' head(drawn)
#'
simulate.tna_transition_regression <- function(
  object,
  nsim = 1,
  seed = NULL,
  ...
) {
  if (!inherits(object, "tna_transition_mixed")) {
    tr_check_fit(object)
  }
  check_values(nsim, strict = TRUE)
  if (!exists(".Random.seed", envir = globalenv(), inherits = FALSE)) {
    stats::runif(1)
  }
  if (!is.null(seed)) {
    saved <- get(".Random.seed", envir = globalenv())
    on.exit(assign(".Random.seed", saved, envir = globalenv()), add = TRUE)
    set.seed(seed)
  }
  started <- get(".Random.seed", envir = globalenv())
  trans <- object$transitions
  if (!"position" %in% names(trans)) {
    stop_(
      "{.fn simulate} needs the {.var position} of every transition within
       its sequence, as {.fn transition_data} gives it; the fitted table has
       no {.var position} column.",
      class = "tna_error_input"
    )
  }
  trans <- trans[order(trans$sequence, trans$position), , drop = FALSE]
  states <- levels(trans$from)
  mixed <- inherits(object, "tna_transition_mixed")
  if (mixed) {
    # new random intercepts for every copy, actor and unit (a unit is nested
    # in its actor)
    actor_id <- match(
      as.character(trans[[object$actor]]),
      unique(as.character(trans[[object$actor]]))
    )
    nested <- paste(trans[[object$actor]], trans[[object$unit]], sep = "\r")
    unit_id <- match(nested, unique(nested))
  }
  split <- tm_split_means(object)
  if (!mixed) {
    fixed <- lapply(states, function(s) {
      tr_cumulative(
        object$fits[[s]],
        tr_resplit(trans, s, object, split),
        states,
        trans[trans$from == s, , drop = FALSE],
        object$covariates
      )
    })
  }
  # a run is a stretch of consecutive transitions: a new one starts with every
  # sequence and after every gap in the positions
  n <- nrow(trans)
  follows <- c(
    FALSE,
    trans$sequence[-1L] == trans$sequence[-n] &
      trans$position[-1L] == trans$position[-n] + 1
  )
  step <- stats::ave(seq_len(n), cumsum(!follows), FUN = seq_along)
  keep <- unique(c("sequence", "position", object$actor, object$covariates))
  copies <- lapply(seq_len(nsim), function(i) {
    cumulative <- if (mixed) {
      lapply(states, function(s) {
        tm_cumulative(
          object$fits[[s]],
          trans,
          s,
          states,
          actor_id,
          unit_id,
          object,
          split
        )
      })
    } else {
      fixed
    }
    path <- tr_simulate_paths(trans, step, cumulative, states)
    if (length(split)) {
      trans <- tr_resplit(trans, states[path$from], object, split)
    }
    out <- data.frame(
      sim = i,
      trans[keep],
      from = factor(states[path$from], levels = states),
      to = factor(states[path$to], levels = states),
      check.names = FALSE
    )
    out <- out[
      !is.na(path$to),
      c(
        "sim",
        setdiff(keep, object$covariates),
        "from",
        "to",
        object$covariates
      ),
      drop = FALSE
    ]
    rownames(out) <- NULL
    out
  })
  out <- do.call(rbind, copies)
  attr(out, "seed") <- started
  out
}

#' The transitions with the covariates split by `within_between` split again,
#' for origin state(s) `s` (one, or one per row): the between part is the
#' actor's mean over its departures from that state (`split`), missing when the
#' actor never left it.
#' @noRd
tr_resplit <- function(trans, s, object, split) {
  for (v in names(split)) {
    between <- unname(split[[v]][paste(trans[[object$actor]], s, sep = "\r")])
    trans[[paste0(v, "_between")]] <- between
    trans[[paste0(v, "_within")]] <- trans[[v]] - between
  }
  trans
}

#' Cumulative fitted probabilities of every destination, for every transition
#' row, were the sequence in the state this row model belongs to. Rows the
#' model cannot predict (a categorical value never seen among the departures
#' from that state, a state never left) are missing.
#' @noRd
tr_cumulative <- function(fit, trans, states, departures, covariates) {
  out <- matrix(NA_real_, nrow(trans), length(states))
  if (isTRUE(fit$empty)) {
    return(out)
  }
  known <- tm_supported(trans, departures, covariates) &
    stats::complete.cases(trans[covariates])
  if (!any(known)) {
    return(out)
  }
  p <- tr_predict_row(fit, trans[known, , drop = FALSE], states)
  out[known, ] <- t(apply(p, 1L, cumsum))
  out
}

#' One simulated copy: the state before and after every transition row, as
#' state indices.
#' @noRd
tr_simulate_paths <- function(trans, step, cumulative, states) {
  n <- nrow(trans)
  from <- rep(NA_integer_, n)
  to <- rep(NA_integer_, n)
  first <- step == 1L
  from[first] <- as.integer(trans$from)[first]
  draws <- stats::runif(n)
  # sequential by construction: the state at one step is the origin of the
  # next
  for (k in seq_len(max(step))) {
    rows <- which(step == k)
    if (k > 1L) {
      from[rows] <- to[rows - 1L]
    }
    live <- rows[!is.na(from[rows])]
    reached <- vapply(
      live,
      function(r) {
        cum <- cumulative[[from[r]]][r, ]
        if (anyNA(cum)) {
          NA_integer_
        } else {
          min(length(states), sum(draws[r] >= cum) + 1L)
        }
      },
      integer(1)
    )
    to[live] <- reached
  }
  list(from = from, to = to)
}

#' @rdname simulate.tna_transition_regression
#' @export
simulate.tna_transition_mixed <- function(object, nsim = 1, seed = NULL, ...) {
  simulate.tna_transition_regression(object, nsim = nsim, seed = seed, ...)
}
