#' List the Transitions of a Model, One Row per Transition
#'
#' `transition_data()` turns a transition network model into a table with one
#' row per observed transition: the state it leaves, the state it enters, the
#' covariates of its sequence, and its position in the sequence. This is the
#' table that [transition_regression()] fits, and it is returned so that the
#' data the regression sees can be inspected, changed, or used elsewhere.
#'
#' A transition is a pair of adjacent observed states. A sequence with a
#' missing position therefore has fewer transitions than time points, and no
#' transition is counted across the gap.
#'
#' @export
#' @family regression
#' @param x A `tna` or a `group_tna` object that was built from sequence data
#'   and whose edge weights are the counts or the probabilities of adjacent
#'   transitions, i.e., from [tna()], [ftna()], [group_model()] or
#'   [group_ftna()] without scaling. A `tna_data` object from
#'   [prepare_data()], a `stslist` object, a clustering from
#'   [cluster_sequences()] and a mixture Markov model are also accepted. The
#'   covariates are the columns that are not sequence data, such as those kept
#'   by [prepare_data()], so a model built from sequences alone has none. For
#'   a grouped model, the group is also a covariate, in a column that has the
#'   name of the grouping variable, or `Cluster` when the groups were given as
#'   a vector.
#' @param covariate_data An optional `data.frame` of covariates that are not in
#'   the model, such as one row per student, joined to the transitions by `by`.
#'   The default `NULL` joins nothing.
#' @param by A `character` vector naming the key column or columns shared by
#'   the model's covariates and `covariate_data`. Each key must occur once in
#'   `covariate_data`, because a repeated key would copy transitions. A key
#'   without a row there gives missing covariates and a message.
#' @param session_progress An optional vector `c(session = , within = )` with
#'   the names of the session column and of the column of the unit that has the
#'   sessions, such as the student. It adds the column `session_progress`. The
#'   sessions are ordered by the number that ends their identifier, so every
#'   identifier must end in a number. The default `NULL` adds nothing.
#'
#' @return A `data.frame` with one row per transition and the columns:
#'
#'   * `sequence`: The number of the sequence. In a grouped model the numbering
#'     continues from one group to the next.
#'   * `position`: The time point of the state that the transition leaves.
#'   * `from`, `to`: The state the transition leaves and the state it enters,
#'     as factors over the states of the model.
#'   * The covariates of the model, and the columns of `covariate_data`.
#'   * `progress`: `position` divided by the number of transitions of the
#'     sequence. It runs up to 1 in a sequence without missing positions, and
#'     can exceed 1 otherwise. For example, the sequence `NA, A, B, A` gives
#'     two transitions, at positions 2 and 3, with `progress` 1 and 1.5.
#'   * `session_progress`: Only when requested, the position of the session
#'     among the sessions of its unit, divided by their number.
#'
#' @section Errors and warnings:
#'
#'   * `tna_error_sequences`: The model keeps no sequence data, as when it was
#'     built from a weight matrix.
#'   * `tna_error_transition_counts`: The edge weights are not the counts or
#'     the probabilities of the adjacent transitions, as in attention or
#'     co-occurrence models and in models with scaled weights or windows.
#'   * `tna_error_key`, `tna_error_duplicate_key`, `tna_error_column_clash`:
#'     `by` is missing or is not in both tables, a key occurs twice in
#'     `covariate_data`, or `covariate_data` has a column that the model
#'     already has.
#'   * `tna_error_input`: Any other argument that cannot be used.
#'   * `tna_warning_column_clash`: A covariate of the model is named
#'     `sequence`, `position`, `from`, `to` or `progress`, which the table
#'     computes itself. It is left out; rename it to keep it.
#'   * `tna_warning_pruning`: The model is pruned. Pruning removes edges and
#'     leaves the data as they are, so all transitions are used.
#'
#' @seealso [transition_regression()] to fit the table.
#' @examples
#' prepared <- prepare_data(
#'   group_regulation_long,
#'   action = "Action",
#'   actor = "Actor",
#'   time = "Time"
#' )
#' model <- ftna(prepared)
#' head(transition_data(model))
#'
transition_data <- function(
  x,
  covariate_data = NULL,
  by = NULL,
  session_progress = NULL
) {
  check_missing(x)
  x <- tr_model(x)
  out <- ifelse_(
    inherits(x, "group_tna"),
    tr_group_transitions(x),
    tr_model_transitions(x)
  )
  if (!is.null(covariate_data)) {
    out <- tr_join_covariates(out, covariate_data, by)
  }
  if (!is.null(session_progress)) {
    out <- tr_session_progress(out, session_progress)
  }
  rownames(out) <- NULL
  out
}

# Sequence data of the package from which a model is built first
tr_sequence_classes <- c("tna_data", "stslist")
tr_cluster_classes <- c("tna_clustering", "tna_mmm", "mhmm")

#' Is `x` a Model, or Sequence Data that a Model is Built From?
#'
#' @param x An \R object.
#' @noRd
tr_is_model <- function(x) {
  inherits(x, c("tna", "group_tna", tr_sequence_classes, tr_cluster_classes))
}

#' The Model Whose Transitions are Listed
#'
#' @param x A `tna` or a `group_tna` object, or sequence data or a clustering
#' that such a model can be built from.
#' @return A `tna` or a `group_tna` object.
#' @noRd
tr_model <- function(x) {
  stopifnot_(
    tr_is_model(x),
    "Argument {.arg x} must be a {.cls tna} or a {.cls group_tna} object
     created from sequence data.",
    class = "tna_error_input"
  )
  if (inherits(x, tr_sequence_classes)) {
    return(ftna(x))
  }
  if (inherits(x, tr_cluster_classes)) {
    return(group_ftna(x))
  }
  x
}

#' Transitions of One Model as a Table
#'
#' @param x A `tna` object.
#' @param group The name of the group for the messages, or `NULL`.
#' @noRd
tr_model_transitions <- function(x, group = NULL) {
  which <- ifelse_(is.null(group), "", paste0(" of group ", group))
  stopifnot_(
    is.matrix(x$data),
    "The model{which} has no sequence data. Build it from sequences, for
     example with {.fn prepare_data} and {.fn ftna}.",
    class = "tna_error_sequences"
  )
  states <- x$labels
  seqs <- matrix(as.integer(x$data), nrow = nrow(x$data))
  n_pos <- ncol(seqs)
  from <- seqs[, -n_pos, drop = FALSE]
  to <- seqs[, -1L, drop = FALSE]
  keep <- !is.na(from) & !is.na(to)
  where <- which(keep, arr.ind = TRUE)
  meta <- attr(x$data, "meta") %||% data.frame(row.names = seq_len(nrow(seqs)))
  out <- data.frame(
    sequence = where[, "row"],
    position = where[, "col"],
    from = factor(states[from[keep]], levels = states),
    to = factor(states[to[keep]], levels = states)
  )
  taken <- intersect(names(meta), c(names(out), "progress"))
  if (length(taken) > 0L) {
    warning_(
      "The covariate{?s} {.val {taken}} of the model {?has/have} the name of
       a column that the table of transitions computes itself and {?is/are}
       left out. Rename {?it/them} to use {?it/them}.",
      class = "tna_warning_column_clash"
    )
  }
  kept <- setdiff(names(meta), c(".session_label", taken))
  out <- cbind(out, meta[out$sequence, kept, drop = FALSE])
  out <- out[order(out$sequence, out$position), , drop = FALSE]
  out$progress <- out$position /
    stats::ave(out$position, out$sequence, FUN = length)
  rownames(out) <- NULL
  tr_check_counts(x, out, which)
  out
}

#' Check that the Transitions Recount the Weights of the Model
#'
#' The weights must be the counts of the transitions or, for a relative model,
#' their proportions within each origin state. Pruned edges are compared by
#' their original weights.
#'
#' @param x A `tna` object.
#' @param transitions The table of its transitions.
#' @param which The group of the model for the messages.
#' @noRd
tr_check_counts <- function(x, transitions, which) {
  pruning <- attr(x, "pruning")
  pruned <- isTRUE(pruning$active)
  weights <- ifelse_(pruned, pruning$original, x$weights)
  counts <- unclass(table(transitions$from, transitions$to))
  shares <- counts / pmax(rowSums(counts), 1)
  same <- function(y) {
    isTRUE(all.equal(y, unclass(weights), check.attributes = FALSE))
  }
  stopifnot_(
    length(attr(x, "scaling")) == 0L && (same(counts) || same(shares)),
    c(
      "The edge weights of the model{which} are neither the counts nor the
     probabilities of its adjacent transitions.",
      `i` = "Build it with {.fn tna} or {.fn ftna}, without scaling or windows."
    ),
    class = "tna_error_transition_counts"
  )
  if (pruned) {
    warning_(
      "The model{which} is pruned. Pruning removes edges and leaves the data
       as they are, so all transitions are used.",
      class = "tna_warning_pruning"
    )
  }
}

#' Transitions of a Grouped Model as One Table
#'
#' The groups are stacked, with the group as a covariate. Sequence numbers are
#' offset so that they stay unique.
#'
#' @param x A `group_tna` object.
#' @noRd
tr_group_transitions <- function(x) {
  group_col <- attr(x, "label") %||% "group"
  states <- sort(
    unique(unlist(lapply(x, function(y) y$labels), use.names = FALSE))
  )
  parts <- Map(
    function(y, group) {
      transitions <- tr_model_transitions(y, group)
      transitions$from <- factor(
        as.character(transitions$from),
        levels = states
      )
      transitions$to <- factor(as.character(transitions$to), levels = states)
      # A grouping column of the data is already among the covariates
      if (!group_col %in% names(transitions)) {
        transitions[[group_col]] <- rep(group, nrow(transitions))
      }
      transitions
    },
    x,
    names(x)
  )
  columns <- lapply(parts, names)
  stopifnot_(
    all(vapply(columns, function(y) setequal(y, columns[[1L]]), logical(1L))),
    "Every group of the model must have the same covariates.",
    class = "tna_error_input"
  )
  sizes <- vapply(x, function(y) nrow(y$data), numeric(1L))
  offset <- cumsum(c(0, sizes))[seq_along(parts)]
  parts <- Map(
    function(transitions, k) {
      transitions$sequence <- transitions$sequence + k
      transitions[columns[[1L]]]
    },
    parts,
    offset
  )
  do.call(rbind, unname(parts))
}

#' Join a covariate table by key. One row per key (a duplicate would copy
#' transitions); `match()` keeps the transitions' order. Each key part is
#' prefixed by its length, so two different keys never give the same string.
#' @noRd
tr_join_covariates <- function(out, covariate_data, by) {
  if (!is.data.frame(covariate_data)) {
    stop_(
      "{.arg covariate_data} must be a data frame.",
      class = "tna_error_input"
    )
  }
  if (!is.character(by) || length(by) < 1L) {
    stop_(
      "{.arg by} must name the key column(s) shared with
       {.arg covariate_data}.",
      class = "tna_error_key"
    )
  }
  absent <- unique(c(
    setdiff(by, names(out)),
    setdiff(by, names(covariate_data))
  ))
  if (length(absent)) {
    stop_(
      "{.arg by} column{?s} {.val {absent}} must be in both the metadata of
       the model and {.arg covariate_data}.",
      class = "tna_error_key"
    )
  }
  if (anyNA(out[by]) || anyNA(covariate_data[by])) {
    stop_(
      "A {.arg by} column has missing ids; a missing id cannot be matched.",
      class = "tna_error_key"
    )
  }
  clash <- setdiff(intersect(names(covariate_data), names(out)), by)
  if (length(clash)) {
    stop_(
      "{.arg covariate_data} column{?s} {.val {clash}} {?is/are} already in
       the metadata of the model.",
      class = "tna_error_column_clash"
    )
  }
  key <- function(d) {
    do.call(
      paste0,
      lapply(d[by], function(v) {
        v <- as.character(v)
        sprintf("%d:%s", nchar(v), v)
      })
    )
  }
  cov_key <- key(covariate_data)
  if (anyDuplicated(cov_key)) {
    stop_(
      "{.arg covariate_data} has {sum(duplicated(cov_key))} duplicated
       {.arg by} key{?s}; it needs one row per key.",
      class = "tna_error_duplicate_key"
    )
  }
  out_key <- key(out)
  at <- match(out_key, cov_key)
  unmatched <- unique(out_key[is.na(at)])
  if (length(unmatched)) {
    message_(
      "{length(unmatched)} of {length(unique(out_key))} {.arg by} keys have
       no row in {.arg covariate_data}; their covariates are {.val {NA}}."
    )
  }
  added <- setdiff(names(covariate_data), by)
  out[added] <- covariate_data[at, added, drop = FALSE]
  out
}

tr_session_progress <- function(out, session_progress) {
  if (
    !is.character(session_progress) ||
      !all(c("session", "within") %in% names(session_progress)) ||
      !all(session_progress[c("session", "within")] %in% names(out))
  ) {
    stop_(
      "{.arg session_progress} must be c(session = , within = ), naming two
       columns of the transitions.",
      class = "tna_error_input"
    )
  }
  sess <- as.character(out[[session_progress[["session"]]]])
  if (!all(grepl("[0-9]+$", sess))) {
    stop_(
      "Session ids must end in a number, which orders them.",
      class = "tna_error_input"
    )
  }
  num <- as.numeric(sub(".*?([0-9]+)$", "\\1", sess))
  unit <- out[[session_progress[["within"]]]]
  sessions <- unique(data.frame(unit = unit, suffix = num, session = sess))
  if (anyNA(unit) || anyDuplicated(sessions[c("unit", "suffix")])) {
    stop_(
      "Session suffixes must uniquely order sessions within each non-missing
       unit.",
      class = "tna_error_input"
    )
  }
  out$session_progress <- stats::ave(num, unit, FUN = function(v) {
    match(v, sort(unique(v))) / length(unique(v))
  })
  out
}

# Inside a unit or across units -----------------------------------------------

#' Count Transitions Inside One Unit and Across Units
#'
#' `transition_scope()` counts, for every transition of an event log, how often
#' it joins two events of the same unit and how often it joins two units. When a
#' log has several codes per unit, such as several codes in one message, a
#' transition is either between two codes of one message or from the last code
#' of a message to the first code of the next. The first kind describes how a
#' message is composed, the second the move from one message to the next. A
#' transition network counts both together.
#'
#' @export
#' @family regression
#' @param data A `data.frame` of events, with one row per event.
#' @param action A `character` string, the column with the events.
#' @param actor A `character` string, the column that says to which sequence an
#'   event belongs. Events without an actor are left out.
#' @param unit A `character` string, the column whose equal consecutive values
#'   mark one unit, such as the identifier of a message.
#' @param time,order A `character` string each, the columns that sort the events
#'   within a sequence: by `time`, and events of the same time by `order`. With
#'   the default `NULL` for both, the order of the rows is kept. A time given as
#'   text is read as [prepare_data()] reads it.
#' @param edges An optional `data.frame` with the columns `from` and `to`, such
#'   as a table from [transition_effects()]. The result then has the rows for
#'   these transitions, in the same order. The default `NULL` gives all
#'   transitions.
#' @param by_edge A `logical` value. The default `TRUE` gives one row per
#'   transition, and `FALSE` one row for all transitions.
#'
#' @return A `data.frame` with one row per transition, sorted by `transitions`
#'   unless `edges` is given. With `by_edge = FALSE` it has one row, without
#'   `from` and `to`. The columns are:
#'
#'   * `from`, `to`: The state the transition leaves and the state it enters.
#'   * `transitions`: The number of times it occurs.
#'   * `within`: The number of times it joins two events of one unit.
#'   * `between`: The number of times it joins two units.
#'   * `share_within`: `within` divided by `transitions`.
#'
#' @seealso [transition_regression()] to relate transitions to covariates.
#' @examples
#' events <- data.frame(
#'   chat = c(1, 1, 1, 1, 2, 2, 2),
#'   message = c(1, 1, 2, 3, 4, 5, 5),
#'   code = c("ask", "code", "explain", "ask", "ask", "explain", "example")
#' )
#' transition_scope(
#'   events,
#'   action = "code",
#'   actor = "chat",
#'   unit = "message"
#' )
#' # All transitions together
#' transition_scope(
#'   events,
#'   action = "code",
#'   actor = "chat",
#'   unit = "message",
#'   by_edge = FALSE
#' )
#'
transition_scope <- function(
  data,
  action,
  actor,
  unit,
  time = NULL,
  order = NULL,
  edges = NULL,
  by_edge = TRUE
) {
  if (!is.data.frame(data)) {
    stop_("{.arg data} must be a data frame.", class = "tna_error_input")
  }
  roles <- c(
    action = action,
    actor = actor,
    unit = unit,
    time = time,
    order = order
  )
  if (
    !all(vapply(
      list(action, actor, unit),
      function(v) is.character(v) && length(v) == 1L,
      logical(1)
    )) ||
      !all(roles %in% names(data))
  ) {
    stop_(
      "{.arg action}, {.arg actor}, {.arg unit}, {.arg time} and {.arg order}
       must name columns of {.arg data}.",
      class = "tna_error_input"
    )
  }
  when <- if (is.null(time)) {
    NULL
  } else if (is.numeric(data[[time]])) {
    data[[time]]
  } else {
    as.numeric(suppressMessages(parse_time(
      data[[time]],
      custom_format = NULL,
      is_unix_time = FALSE,
      unix_time_unit = "seconds"
    )))
  }
  keys <- c(
    list(data[[actor]]),
    if (!is.null(when)) list(when),
    if (!is.null(order)) list(data[[order]]),
    list(seq_len(nrow(data)))
  )
  d <- data[do.call(base::order, keys), , drop = FALSE]
  d <- d[!is.na(d[[action]]), , drop = FALSE]
  n <- nrow(d)
  if (n < 2L) {
    pairs <- data.frame(
      from = character(0),
      to = character(0),
      within = logical(0)
    )
  } else {
    # an event without an actor belongs to no sequence
    same_actor <- (d[[actor]][-1] == d[[actor]][-n]) %in% TRUE
    pairs <- data.frame(
      from = as.character(d[[action]][-n]),
      to = as.character(d[[action]][-1]),
      within = d[[unit]][-1] == d[[unit]][-n]
    )[same_actor, , drop = FALSE]
  }
  if (!isTRUE(by_edge)) {
    return(data.frame(
      transitions = nrow(pairs),
      within = sum(pairs$within),
      between = sum(!pairs$within),
      share_within = if (nrow(pairs)) mean(pairs$within) else NA_real_
    ))
  }
  key <- paste(pairs$from, pairs$to, sep = "\r")
  n_all <- tapply(pairs$within, key, length)
  n_in <- tapply(pairs$within, key, sum)
  parts <- strsplit(names(n_all) %||% character(0), "\r", fixed = TRUE)
  out <- data.frame(
    from = vapply(parts, `[`, character(1), 1L),
    to = vapply(parts, `[`, character(1), 2L),
    transitions = as.integer(n_all),
    within = as.integer(n_in[names(n_all)])
  )
  if (!is.null(edges)) {
    if (!is.data.frame(edges) || !all(c("from", "to") %in% names(edges))) {
      stop_(
        "{.arg edges} must be a data frame with {.arg from} and {.arg to}
         columns.",
        class = "tna_error_input"
      )
    }
    at <- match(
      paste(edges$from, edges$to, sep = "\r"),
      paste(out$from, out$to, sep = "\r")
    )
    out <- data.frame(
      from = as.character(edges$from),
      to = as.character(edges$to),
      transitions = ifelse(is.na(at), 0L, out$transitions[at]),
      within = ifelse(is.na(at), 0L, out$within[at])
    )
  }
  out$between <- out$transitions - out$within
  out$share_within <- ifelse(
    out$transitions > 0,
    out$within / out$transitions,
    NA_real_
  )
  if (is.null(edges)) {
    out <- out[order(-out$transitions, out$from, out$to), , drop = FALSE]
  }
  rownames(out) <- NULL
  out
}
