# Coefficient tables of transition regressions: one table, printed by origin
# state, drawn as ruled HTML in a document and as a coefficient plot.

#' Tabulate the Coefficients of a Transition Regression
#'
#' `coef_table()` puts the coefficients of a [transition_regression()] in one
#' table, with one row per coefficient and its standard error, confidence
#' interval, odds ratio and p-value. The table prints in blocks, one per origin
#' state, becomes a formatted table in an R Markdown or Quarto document, and can
#' be drawn as a figure. Use it to report a model in full.
#'
#' First read the results as probabilities with [transition_effects()]. A
#' coefficient compares two next states with each other, so its sign does not
#' say whether a transition becomes more or less likely; see *How to read a
#' coefficient*.
#'
#' @export
#' @family regression
#' @param x A fitted model from [transition_regression()], with or without
#'   `mixed = TRUE`. For the methods, the table that `coef_table()` returns.
#' @param intercept A `logical` value, whether to keep the intercepts. The
#'   default is `FALSE`. An intercept describes the case where every numeric
#'   covariate is 0 and every categorical one is at its reference level, which
#'   is often not of interest.
#' @param level A `numeric` value, the confidence level of the intervals. The
#'   default is 0.95.
#' @param adjust A `character` string, the correction of the p-values for the
#'   number of coefficients: a method of [stats::p.adjust()] such as `"holm"` or
#'   `"BH"`, or `"none"` (the default). It covers all rows of the table
#'   together, not each block on its own, and adds the column `p_adjusted`,
#'   which then decides the stars. The intervals are not adjusted. Without a
#'   correction, about 5% of the coefficients that are truly 0 have a star.
#' @param baseline A `character` string, the next state that the others are
#'   compared with in each block. The default `"first"` takes the first one in
#'   the order of the states of the model, however rare it is. The option
#'   `"common"` takes the most common next state of each origin state, which
#'   gives more precise comparisons when the first one is rare. The model stays
#'   the same; only the comparisons change.
#' @param min_count A `numeric` value, the number of times a transition must
#'   occur for its coefficients to be shown. The default is 0, which shows all.
#'   A coefficient of a transition that occurs a few times can be very large and
#'   still have a small p-value. When the baseline itself is rarer than this,
#'   the whole block is left out; `baseline = "common"` avoids that.
#' @param significant A `logical` value. The option `TRUE` keeps only the
#'   coefficients with a star. The default is `FALSE`. The p-values are those of
#'   the full table, and a coefficient that is left out is not shown to be 0.
#' @param style A `character` string, the look of the formatted table in an HTML
#'   document and of `print(html = TRUE)`. The default `"plain"` is one ruled
#'   table. The option `"bars"` groups the rows under a heading for each origin
#'   state, adds a bar for each estimate, blue above 0 and red below, and sets a
#'   separate table for each term. The longest bar of each table is its largest
#'   estimate, so bars cannot be compared between tables. Printing to the
#'   console and other document formats use the plain table.
#' @param digits An `integer`, the number of decimals that `print()` shows. The
#'   default is 2. The p-values always have three significant digits, and those
#'   below 0.001 are shown as `< 0.001`.
#' @param html A `logical` value. For `print()`, `TRUE` opens the table as a web
#'   page in the viewer or browser, from where it can be copied into a text. In
#'   a session that is not interactive the page is written and its location
#'   reported. The default is `FALSE`.
#' @param file A `character` string. For `print(html = TRUE)`, the file to
#'   write. The default `NULL` uses a temporary file.
#' @param title A `character` string, the title of the formatted table and of
#'   the figure. The default `NULL` names the model.
#' @param options For documents, the chunk options, which \pkg{knitr} supplies.
#' @param ... Not used.
#'
#' @return A `data.frame` of class `tna_coef_table` with one row per coefficient
#'   and the columns:
#'
#'   * `from`: The origin state.
#'   * `to`: The next state.
#'   * `baseline`: The next state that `to` is compared with, chosen with the
#'     argument `baseline`.
#'   * `term`: The covariate. For a categorical covariate the level is added to
#'     its name, so `AchieverLow` compares low achievers with the reference
#'     level.
#'   * `estimate`: The coefficient, which is the change in the log odds for one
#'     unit of the covariate, or for its level against the reference level.
#'   * `std_error`: The standard error of the coefficient. See *Standard
#'     errors*.
#'   * `statistic`: The estimate divided by its standard error.
#'   * `lower`, `upper`: The confidence interval of the estimate.
#'   * `odds_ratio`: The exponential of the estimate, the number the odds are
#'     multiplied by for one unit of the covariate. A value of 1 means no
#'     change. It is a ratio of odds and not of probabilities, so an odds ratio
#'     of 2 does not mean twice as likely.
#'   * `p`: The p-value of the test that the coefficient is 0.
#'   * `p_adjusted`: Only with `adjust`, the corrected p-value.
#'   * `stars`: `"***"` for a p-value below 0.001, `"**"` below 0.01, `"*"`
#'     below 0.05.
#'
#' The interval, the test and the stars are missing when the standard error
#' cannot be computed. `print()` returns the table invisibly and `plot()` a
#' `ggplot`.
#'
#' A model without covariates gives a table without rows, unless
#' `intercept = TRUE`. Another object raises an error of class
#' `tna_error_input`, and so does `plot()` of a table without rows.
#'
#' @section How to read a coefficient:
#' In the example, the reference level of `Achiever` is `High`. From discuss,
#' the coefficient of `AchieverLow` for the next state coregulate is -1.32 with
#' the baseline adapt, an odds ratio of 0.27. The odds that a low achiever moves
#' from discuss to coregulate rather than to adapt are about a quarter of those
#' of a high achiever.
#'
#' The sign alone can mislead. The negative coefficient seems to say that low
#' achievers move to coregulate less often. The predicted probability of this
#' move is in fact higher for them, 0.10 against 0.07. The coefficient is
#' negative only because the move to adapt, the baseline, is higher among them
#' by even more in proportion, 0.12 against 0.02. [transition_effects()] gives
#' such probabilities.
#'
#' Every row of a block is compared with the same baseline, so another baseline
#' would change all of them, although the model is the same.
#'
#' A coefficient without a star is not shown to be 0. Its interval gives the
#' values that fit the data.
#'
#' @section Standard errors:
#'
#'   * Without `actor`: The usual ones of a multinomial logit, which treat the
#'     transitions as independent. For a state fitted with the penalty they take
#'     it into account.
#'   * With `actor`: Clustered by actor (Liang & Zeger, 1986). The estimates are
#'     the same, and the standard errors allow for the likeness of one actor's
#'     transitions. They are often too small with few actors, and missing for a
#'     state that only one actor leaves, with a warning of class
#'     `tna_warning_few_actors`. When a next state never occurs at some value of
#'     a covariate, the actors cannot differ there and the clustered error
#'     becomes far too small. In an origin state fitted with `"penalized"` or
#'     `"firth"`, or where maximum likelihood has no finite estimate, the larger
#'     of the clustered and the usual one is therefore given.
#'   * With `mixed = TRUE`: Those of the fixed coefficients, which describe a
#'     typical actor. The random intercepts already allow for the likeness of
#'     one actor's sequences.
#'
#' The intervals and tests use the normal distribution.
#'
#' @section The figure:
#' `plot()` draws every estimate with its interval, in one panel per origin
#' state. The dotted line marks 0, no association. Estimates without a star are
#' faded. Color and shape show the term.
#'
#' @seealso [transition_effects()] for the same model as differences in
#'   probability.
#'
#' @references Liang, K.-Y., & Zeger, S. L. (1986). Longitudinal data analysis
#'   using generalized linear models. *Biometrika*, 73(1), 13-22.
#'   \doi{10.1093/biomet/73.1.13}
#' @examplesIf requireNamespace("nnet", quietly = TRUE)
#' prepared <- prepare_data(
#'   group_regulation_long,
#'   action = "Action",
#'   actor = "Actor",
#'   time = "Time"
#' )
#' model <- ftna(prepared)
#' # Does the next state depend on the achievement of the student?
#' fit <- transition_regression(model, covariates = "Achiever", actor = "Group")
#' # The first coefficients, against the first next state of the model
#' head(as.data.frame(coef_table(fit)))
#'
#' # Against the most common next state, only the coefficients with a star,
#' # with p-values corrected for all coefficients of the table
#' common <- coef_table(
#'   fit,
#'   adjust = "holm",
#'   baseline = "common",
#'   min_count = 50,
#'   significant = TRUE
#' )
#' common
#'
#' # The estimates with their intervals, one panel per origin state
#' plot(common)
#'
coef_table <- function(
  x,
  intercept = FALSE,
  level = 0.95,
  adjust = "none",
  baseline = c("first", "common"),
  min_count = 0,
  significant = FALSE,
  style = c("plain", "bars")
) {
  check_missing(x)
  stopifnot_(
    inherits(x, c("tna_transition_regression", "tna_transition_mixed")),
    "Argument {.arg x} must be a transition regression from
     {.fn transition_regression}.",
    class = "tna_error_input"
  )
  check_flag(intercept)
  tr_check_level(level)
  adjust <- check_match(adjust, c("none", stats::p.adjust.methods))
  baseline <- check_match(baseline, c("first", "common"))
  check_range(min_count, lower = 0)
  check_flag(significant)
  style <- check_match(style, c("plain", "bars"))
  parts <- ct_transition_rows(x, baseline, min_count)
  out <- parts$rows
  if (!isTRUE(intercept)) {
    out <- out[out$term != "(Intercept)", , drop = FALSE]
  }
  q <- stats::qnorm(1 - (1 - level) / 2)
  out$statistic <- out$estimate / out$std_error
  out$lower <- out$estimate - q * out$std_error
  out$upper <- out$estimate + q * out$std_error
  out$odds_ratio <- exp(out$estimate)
  out$p <- 2 * stats::pnorm(-abs(out$statistic))
  if (adjust != "none") {
    out$p_adjusted <- stats::p.adjust(out$p, method = adjust)
  }
  tested <- if (adjust != "none") out$p_adjusted else out$p
  out$stars <- as.character(ifelse(
    is.na(tested),
    "",
    ifelse(
      tested < 0.001,
      "***",
      ifelse(tested < 0.01, "**", ifelse(tested < 0.05, "*", ""))
    )
  ))
  # how many coefficients each displayed table of style "bars" was chosen from
  tested_rows <- table(factor(out$term, levels = unique(out$term)))
  if (significant) {
    out <- out[out$stars != "", , drop = FALSE]
  }
  rownames(out) <- NULL
  structure(
    out,
    class = c("tna_coef_table", "data.frame"),
    style = style,
    significant = significant,
    tested = tested_rows,
    headings = ct_headings(x$fits, names(tested_rows)),
    blocks = parts$blocks,
    model = parts$model,
    scale = parts$scale,
    level = level,
    adjust = adjust
  )
}

#' A transition regression: one block per origin state, a row per next state
#' and term.
#' @noRd
ct_transition_rows <- function(x, baseline = "first", min_count = 0) {
  mixed <- inherits(x, "tna_transition_mixed")
  rows <- stats::coef(x)
  counts <- table(
    from = as.character(x$transitions$from),
    to = as.character(x$transitions$to)
  )
  blocks <- lapply(unique(rows$from), function(s) {
    block <- rows[rows$from == s, , drop = FALSE]
    levels <- c(block$baseline[1L], unique(block$to))
    base <- if (baseline == "common") {
      levels[which.max(counts[s, levels])]
    } else {
      levels[1L]
    }
    block <- ct_rebase(block, base)
    se <- if (mixed) {
      ct_mixed_se(
        x$fits[[s]],
        x$transitions[x$transitions$from == s, , drop = FALSE],
        base
      )
    } else {
      ct_plain_se(x$fits[[s]], ct_clusters(x, s), base)
    }
    block$std_error <- unname(se[paste(block$to, block$term, sep = ":")])
    if (min_count > 0) {
      block <- block[
        pmin(counts[s, block$to], counts[s, base]) >= min_count,
        ,
        drop = FALSE
      ]
    }
    block
  })
  rows <- if (length(blocks)) {
    do.call(rbind, blocks)
  } else {
    cbind(rows, std_error = numeric(0))
  }
  if (!mixed && !is.null(x$actor) && !identical(x$actor, "sequence")) {
    one <- intersect(tr_single_actor(x$transitions, x$actor), rows$from)
    if (length(one)) {
      warning_(
        "All departures from {.val {one}} come from one {.var {x$actor}}:
         standard errors clustered by it cannot be computed.",
        class = "tna_warning_few_actors"
      )
    }
  }
  fitted <- summary(x)
  fitted <- fitted[fitted$from %in% rows$from, , drop = FALSE]
  two <- function(v) formatC(v, format = "f", digits = 2)
  compared <- rows$baseline[match(fitted$from, rows$from)]
  note <- sprintf("%d transitions; baseline %s", fitted$transitions, compared)
  note <- if (mixed) {
    paste0(
      note,
      sprintf(
        "; SD actor %s, unit %s",
        two(fitted$sd_actor),
        two(fitted$sd_unit)
      )
    )
  } else {
    paste0(
      note,
      ifelse(
        fitted$estimator %in% c("penalized", "firth"),
        sprintf("; %s estimator", fitted$estimator),
        ""
      )
    )
  }
  list(
    rows = rows,
    scale = if (baseline == "common") {
      "log odds against the baseline, the most common next state"
    } else {
      "log odds against the baseline next state"
    },
    blocks = data.frame(
      from = fitted$from,
      title = sprintf("From %s", fitted$from),
      note = note
    ),
    model = sprintf(
      "%stransition regression on %s",
      if (mixed) "mixed " else "",
      paste(x$covariates, collapse = ", ")
    )
  )
}

#' One state's coefficients against another baseline: b(to) - b(baseline),
#' where the old baseline has the coefficient 0.
#' @noRd
ct_rebase <- function(block, base) {
  old <- block$baseline[1L]
  if (identical(base, old)) {
    return(block)
  }
  of_base <- block[block$to == base, , drop = FALSE]
  shift <- of_base$estimate[match(block$term, of_base$term)]
  moved <- block$to == base
  block$estimate <- ifelse(moved, -shift, block$estimate - shift)
  block$to[moved] <- old
  block$baseline <- base
  # the old baseline comes first, as it does among the states
  block[
    order(match(block$term, unique(block$term)), block$to != old),
    ,
    drop = FALSE
  ]
}

#' The same change as a matrix on the coefficients of one term: a row per next
#' state other than `base`, a column per next state other than the old baseline
#' levels[1].
#' @noRd
ct_contrast <- function(levels, base) {
  full <- rbind(0, diag(length(levels) - 1L))
  rownames(full) <- levels
  others <- setdiff(levels, base)
  full[others, , drop = FALSE] - full[rep(base, length(others)), , drop = FALSE]
}

#' Standard errors of a plain origin state's coefficients, named "to:term" as
#' `coef()` rows.
#' @noRd
ct_plain_se <- function(f, clusters = NULL, base = f$lev[1L]) {
  if (isTRUE(f$empty) || !is.null(f$single)) {
    return(numeric(0))
  }
  # on the standardized covariates of the fit, where a covariate far from 0 (a
  # year) is not collinear with the intercept, then to the original units, one
  # block per next state
  terms <- if (inherits(f, "brmultinom")) f$coefNames else f$vcoefnames
  back <- solve(tr_unit_matrix(
    terms,
    f$standardizer %||% list(center = numeric(0), scale = numeric(0))
  ))
  if (inherits(f, "brmultinom")) {
    loadNamespace("brglm2")
    v <- as.matrix(stats::vcov(f))
  } else {
    information <- ct_information(f, back)
    # the penalty decay * sum(beta^2) adds 2 * decay to every diagonal element
    if (isTRUE(f$decay > 0)) {
      diag(information) <- diag(information) + 2 * f$decay
    }
    # collinear covariates leave the information singular: its generalized
    # inverse still gives the coefficients that are determined, and the others
    # are blanked below
    v <- tryCatch(solve(information), error = function(e) {
      structure(
        tr_pseudo_inverse(information),
        dimnames = dimnames(information)
      )
    })
  }
  all_back <- kronecker(ct_contrast(f$lev, base), back)
  in_units <- function(v) sqrt(pmax(diag(all_back %*% v %*% t(all_back)), 0))
  se <- in_units(v)
  if (!is.null(clusters)) {
    clustered <- in_units(ct_by_actor(v, f, clusters, back))
    # a next state never reached at some covariate value leaves the actors
    # nothing to differ in, and the clustered error shrinks towards zero:
    # there the model's own is the least
    empty_cells <- inherits(f, "brmultinom") ||
      isTRUE(f$decay > 0) ||
      tr_separated(f)
    se <- if (empty_cells) pmax(clustered, se) else clustered
  }
  se[
    !rep(tr_estimable(stats::model.matrix(f)), times = length(f$lev) - 1L)
  ] <- NA_real_
  stats::setNames(
    se,
    as.vector(outer(
      gsub("`", "", terms, fixed = TRUE),
      setdiff(f$lev, base),
      function(term, to) paste(to, term, sep = ":")
    ))
  )
}

#' One state's departures and the actor of each. NULL when the fit names no
#' actor.
#' @noRd
ct_clusters <- function(x, state) {
  if (is.null(x$actor) || identical(x$actor, "sequence")) {
    return(NULL)
  }
  d <- x$transitions[x$transitions$from == state, , drop = FALSE]
  actor <- as.character(d[[x$actor]])
  list(data = d, actor = actor)
}

#' The covariance clustered by actor (Liang & Zeger 1986): v S v, S the sum
#' over actors of the outer product of the actor's score, times G / (G - 1) for
#' G actors.
#' @noRd
ct_by_actor <- function(v, f, clusters, back) {
  d <- clusters$data
  z <- stats::model.matrix(
    stats::delete.response(stats::terms(f)),
    d,
    xlev = f$xlevels,
    contrasts.arg = f$contrasts
  )
  z <- z %*% back
  others <- f$lev[-1L]
  p <- tr_predict_row(f, d, f$lev)
  scores <- do.call(
    cbind,
    lapply(others, function(to) z * ((as.character(d$to) == to) - p[, to]))
  )
  by_actor <- rowsum(scores, clusters$actor)
  g <- nrow(by_actor)
  # the differences between actors cannot be read from one actor
  if (g < 2L) {
    return(v * NA_real_)
  }
  structure(
    v %*% crossprod(by_actor) %*% v * g / (g - 1),
    dimnames = dimnames(v)
  )
}

#' The information of a multinomial logit fitted on counts, coefficients
#' ordered by next state (all terms of one, then the next), named "to:term".
#' @noRd
ct_information <- function(f, back = NULL) {
  loadNamespace("nnet")
  z <- stats::model.matrix(f)
  if (!is.null(back)) {
    z <- structure(z %*% back, dimnames = dimnames(z))
  }
  probs <- as.matrix(stats::fitted(f))
  # two next states: nnet gives the probability of the second only
  if (ncol(probs) == 1L) {
    probs <- cbind(1 - probs, probs)
  }
  w <- as.vector(f$weights)
  others <- f$lev[-1L]
  blocks <- lapply(seq_along(others), function(j) {
    do.call(
      cbind,
      lapply(seq_along(others), function(l) {
        crossprod(
          z * as.vector(w * probs[, j + 1L] * ((j == l) - probs[, l + 1L])),
          z
        )
      })
    )
  })
  information <- do.call(rbind, blocks)
  names <- as.vector(outer(colnames(z), others, function(term, to) {
    paste(to, term, sep = ":")
  }))
  dimnames(information) <- list(names, names)
  information
}

#' Standard errors of a mixed origin state's fixed effects, named "to:term".
#' @noRd
ct_mixed_se <- function(f, departures, base = f$to_levels[1L]) {
  if (is.null(f$beta)) {
    return(numeric(0))
  }
  rows <- tm_coef_row(f)
  d <- data.frame(row.names = 1L)
  for (v in f$covariates) {
    d[[v]] <- if (v %in% names(f$xlevels)) {
      factor(f$xlevels[[v]][1L], levels = f$xlevels[[v]])
    } else {
      0
    }
  }
  columns <- paste0(
    "X",
    colnames(tm_design(f$to_levels[1L], d, f$covariates, f$to_levels))
  )
  terms <- unique(rows$term)
  change <- kronecker(diag(length(terms)), ct_contrast(f$to_levels, base))
  se <- sqrt(pmax(
    diag(change %*% f$vcov[columns, columns, drop = FALSE] %*% t(change)),
    0
  ))
  # a coefficient that collinear covariates leave undetermined has no standard
  # error
  estimable <- tr_estimable(tm_covariate_matrix(
    tm_as_levels(departures, f$xlevels),
    f$covariates
  ))
  se[!rep(estimable, each = length(f$to_levels) - 1L)] <- NA_real_
  stats::setNames(
    se,
    as.vector(outer(setdiff(f$to_levels, base), terms, paste, sep = ":"))
  )
}

ct_p <- function(p) {
  ifelse(
    is.na(p),
    "",
    ifelse(p < 0.001, "< 0.001", formatC(p, format = "fg", digits = 3))
  )
}

#' Numbers with a true minus sign, as in print.
#' @noRd
ct_number <- function(v, digits = 2L) {
  # rounded before the sign is read, so -0.004 is written 0.00, not -0.00
  r <- round(v, digits)
  r[!is.na(r) & r == 0] <- 0
  ifelse(
    is.na(v),
    "",
    gsub("-", "\u2212", formatC(r, format = "f", digits = digits), fixed = TRUE)
  )
}

ct_sentence <- function(v) paste0(toupper(substr(v, 1L, 1L)), substring(v, 2L))

ct_escape <- function(v) {
  v <- gsub("&", "&amp;", as.character(v), fixed = TRUE)
  v <- gsub("<", "&lt;", v, fixed = TRUE)
  gsub(">", "&gt;", v, fixed = TRUE)
}

ct_header <- function(x) {
  adjusted <- attr(x, "adjust") %||% "none"
  sprintf(
    "%s%% Wald intervals; * p < 0.05, ** p < 0.01, *** p < 0.001%s",
    format(100 * (attr(x, "level") %||% 0.95)),
    if (adjusted != "none") sprintf(" (%s-adjusted)", adjusted) else ""
  )
}

#' The displayed cells of every row, a character data frame with readable
#' headers.
#' @noRd
ct_cells <- function(x, digits = 2L) {
  d <- structure(x, class = "data.frame")
  shown <- stats::setNames(d[c("to", "term")], c("Next state", "Term"))
  shown$Estimate <- ct_number(d$estimate, digits)
  shown$SE <- ct_number(d$std_error, digits)
  shown[[sprintf("%s%% CI", format(100 * (attr(x, "level") %||% 0.95)))]] <-
    sprintf("[%s, %s]", ct_number(d$lower, digits), ct_number(d$upper, digits))
  if (!is.null(d$odds_ratio)) {
    shown[["Odds ratio"]] <- ct_number(d$odds_ratio, digits)
  }
  shown$p <- ct_p(d$p)
  if (!is.null(d$p_adjusted)) {
    shown[["p (adjusted)"]] <- ct_p(d$p_adjusted)
  }
  shown[[" "]] <- d$stars
  shown
}

#' @rdname coef_table
#' @export
print.tna_coef_table <- function(
  x,
  digits = 2L,
  html = FALSE,
  file = NULL,
  title = NULL,
  ...
) {
  if (isTRUE(html)) {
    file <- file %||% tempfile("coef_table", fileext = ".html")
    writeLines(
      enc2utf8(c(
        "<!DOCTYPE html>",
        '<html><head><meta charset="utf-8"><title>Coefficient table</title></head>',
        sprintf(
          "<body style=\"font-family: %s; margin: 2em;\">",
          if (identical(attr(x, "style"), "bars")) {
            "-apple-system, Helvetica, Arial, sans-serif"
          } else {
            "Georgia, 'Times New Roman', serif"
          }
        ),
        ct_html(x, title),
        "</body></html>"
      )),
      file,
      useBytes = TRUE
    )
    if (interactive()) {
      (getOption("viewer") %||% utils::browseURL)(file)
    } else {
      message_("Table written to {.file {file}}")
    }
    return(invisible(x))
  }
  cat(sprintf("Coefficients of the %s\n", attr(x, "model")))
  cat(sprintf("  %s; %s\n", attr(x, "scale"), ct_header(x)))
  if (!nrow(x)) {
    cat("\n  No coefficients to show.\n")
    return(invisible(x))
  }
  cells <- ct_cells(x, digits)
  block <- as.character(x$from)
  blocks <- attr(x, "blocks")
  lapply(unique(block), function(b) {
    info <- blocks[blocks$from == b, , drop = FALSE]
    cat(sprintf("\n%s (%s)\n", info$title, info$note))
    print(cells[block == b, , drop = FALSE], row.names = FALSE, right = TRUE)
  })
  invisible(x)
}

#' The displayed cells as a document shows them: the origin state first, then
#' the columns of the `print()` method. Text is aligned left, intervals are
#' centered, numbers are aligned right, and the stars are a last column without
#' a header.
#' @noRd
ct_document_cells <- function(x) {
  cells <- cbind(From = as.character(x$from), ct_cells(x))
  align <- c(
    rep("l", 3L),
    ifelse(grepl("% CI$", names(cells)[-seq_len(3L)]), "c", "r")
  )
  align[length(align)] <- "l"
  list(cells = cells, labels = c(names(cells)[-ncol(cells)], ""), align = align)
}

#' The table as ruled HTML: rules above and below the table and under its
#' header, no vertical lines, font and colors of the page.
#' @noRd
ct_html <- function(x, title = NULL) {
  title <- title %||% paste("Coefficients of the", attr(x, "model"))
  if (!nrow(x)) {
    return(sprintf("<p>%s: no coefficients to show.</p>", ct_escape(title)))
  }
  if (identical(attr(x, "style"), "bars")) {
    return(ct_bars_html(x))
  }
  pieces <- ct_document_cells(x)
  side <- c(l = "left", c = "center", r = "right")[pieces$align]
  row_of <- function(values, tag) {
    paste0(
      "<tr>",
      paste0(
        sprintf(
          "<%s style=\"text-align:%s;\">%s</%s>",
          tag,
          side,
          ct_escape(values),
          tag
        ),
        collapse = ""
      ),
      "</tr>"
    )
  }
  body <- vapply(
    seq_len(nrow(pieces$cells)),
    function(i) {
      row_of(
        vapply(
          pieces$cells,
          function(column) as.character(column[i]),
          character(1)
        ),
        "td"
      )
    },
    character(1)
  )
  paste(
    c(
      ct_table_style(),
      "<div class=\"tna-table\">",
      "<table class=\"tna-table\">",
      sprintf("<caption>%s</caption>", ct_escape(title)),
      paste0("<thead>", row_of(pieces$labels, "th"), "</thead>"),
      "<tbody>",
      body,
      "</tbody>",
      "</table>",
      "</div>",
      sprintf(
        "<p class=\"tna-note\">%s; %s.</p>",
        ct_escape(ct_sentence(attr(x, "scale"))),
        ct_escape(ct_header(x))
      )
    ),
    collapse = "\n"
  )
}

#' The heading of each term's table: a level of a categorical covariate names
#' the level it is compared with. A term keeps its own name when the states do
#' not share that level.
#' @noRd
ct_headings <- function(fits, terms) {
  labels <- unlist(lapply(unname(fits), function(f) {
    unlist(unname(Map(
      function(covariate, levels) {
        stats::setNames(
          sprintf("%s: %s (against %s)", covariate, levels[-1L], levels[1L]),
          paste0(covariate, levels[-1L])
        )
      },
      names(f$xlevels),
      f$xlevels
    )))
  }))
  vapply(
    stats::setNames(nm = terms),
    function(term) {
      label <- unique(unname(labels[names(labels) == term]))
      if (length(label) == 1L) label else term
    },
    character(1L)
  )
}

#' Style "bars": the rows under a heading per origin state, a bar per estimate,
#' one table per term.
#' @noRd
ct_bars_html <- function(x) {
  d <- structure(x, class = "data.frame")
  tested <- attr(x, "tested")
  info <- attr(x, "blocks")
  number <- function(v) ct_escape(ct_number(v))
  p_of <- function(p) {
    ifelse(
      is.na(p),
      "",
      ifelse(p < 0.001, "&lt; 0.001", formatC(p, format = "f", digits = 3))
    )
  }
  adjusted <- !is.null(d$p_adjusted)
  headers <- c(
    "Next state",
    "Estimate",
    "SE",
    sprintf("%s%% CI", format(100 * attr(x, "level"))),
    "Odds ratio",
    "p",
    if (adjusted) "p (adjusted)",
    "",
    ""
  )
  one <- function(g) {
    k <- d[as.character(d$term) == g, , drop = FALSE]
    count <- if (isTRUE(attr(x, "significant"))) {
      sprintf(
        "<p class=\"count\">%d of %d coefficients with %s &lt; 0.05</p>",
        nrow(k),
        tested[[match(g, names(tested))]],
        if (adjusted) "adjusted p" else "p"
      )
    } else {
      ""
    }
    heading <- ct_escape(attr(x, "headings")[[g]])
    if (!nrow(k)) {
      return(paste0("<p class=\"caption\">", heading, "</p>", count))
    }
    heading <- sprintf("<caption>%s</caption>", heading)
    size <- abs(k$estimate) / max(abs(k$estimate), na.rm = TRUE)
    width <- ifelse(is.finite(size), pmax(1, round(60 * size)), 0)
    below <- !is.na(k$estimate) & k$estimate < 0
    interval <- ifelse(
      is.na(k$lower),
      "",
      sprintf("[%s, %s]", number(k$lower), number(k$upper))
    )
    cells <- list(
      number(k$estimate),
      number(k$std_error),
      interval,
      number(k$odds_ratio),
      p_of(k$p),
      if (adjusted) p_of(k$p_adjusted)
    )
    cells <- do.call(
      paste0,
      lapply(Filter(Negate(is.null), cells), function(v) {
        sprintf("<td>%s</td>", v)
      })
    )
    rows <- sprintf(
      paste0(
        "<tr%s><td class=\"to\">&rarr; %s</td>%s<td class=\"star\">%s</td><td class=\"bar\">",
        "<span style=\"width:%dpx;margin-left:%dpx;background:%s\"></span></td></tr>"
      ),
      ifelse(k$stars == "", " class=\"ns\"", ""),
      ct_escape(k$to),
      cells,
      gsub("*", "&#42;", k$stars, fixed = TRUE),
      as.integer(width),
      as.integer(ifelse(below, 60 - width, 60)),
      ifelse(k$stars == "", "#c8c8c8", ifelse(below, "#D33F6A", "#4A6FE3"))
    )
    blocks <- as.character(k$from)
    body <- unlist(lapply(unique(blocks), function(b) {
      i <- info[as.character(info$from) == b, , drop = FALSE]
      note <- paste("baseline:", k$baseline[blocks == b][1L])
      c(
        sprintf(
          "<tr class=\"group\"><td colspan=\"%d\"><b>%s</b> <span>%s</span></td></tr>",
          length(headers),
          ct_escape(i$title),
          ct_escape(note)
        ),
        rows[blocks == b]
      )
    }))
    paste0(
      "<table>",
      heading,
      "<thead><tr>",
      paste0("<th>", headers, "</th>", collapse = ""),
      "</tr></thead><tbody>",
      paste(body, collapse = "\n"),
      "</tbody></table>",
      count
    )
  }
  paste(
    c(
      ct_bars_style(),
      "<div class=\"tna-coef\">",
      vapply(names(tested), one, ""),
      sprintf(
        "<p class=\"note\">%s; %s.</p>",
        ct_escape(ct_sentence(attr(x, "scale"))),
        gsub("*", "&#42;", ct_escape(ct_header(x)), fixed = TRUE)
      ),
      "</div>"
    ),
    collapse = "\n"
  )
}

ct_bars_style <- function() {
  paste(
    "<style>",
    ".tna-coef { overflow-x: auto; }",
    ".tna-coef table { border-collapse: collapse; font-size: 14px; font-variant-numeric: tabular-nums;",
    "margin: 1em 0 0.3em; border-top: 2px solid #222; border-bottom: 2px solid #222; width: auto; }",
    ".tna-coef caption, .tna-coef p.caption { caption-side: top; text-align: left; font-weight: 600;",
    "font-size: 1.2em; color: inherit; padding: 0 0 0.4em; }",
    ".tna-coef th { border-bottom: 2px solid #222; padding: 6px 12px; font-weight: 600; text-align: center; }",
    ".tna-coef th { min-width: 45px; }",
    ".tna-coef th:first-child { text-align: left; min-width: 150px; }",
    ".tna-coef th:nth-child(4) { min-width: 100px; }",
    ".tna-coef td { border-bottom: 1px solid #ccc; padding: 4px 12px; text-align: center; white-space: nowrap;",
    "font-weight: 600; }",
    ".tna-coef tr.ns td { color: #999; font-weight: 400; }",
    ".tna-coef tr.group td { text-align: left; background: #fafbfc; font-weight: 400; padding-top: 9px; }",
    ".tna-coef tr.group span { color: #666; font-size: 12px; margin-left: 8px; }",
    ".tna-coef td.to { text-align: left; padding-left: 22px; }",
    ".tna-coef td.star { text-align: left; padding: 4px 0; width: 30px; }",
    ".tna-coef td.bar { text-align: left; position: relative; padding: 4px 0; min-width: 121px; }",
    ".tna-coef td.bar span { display: inline-block; height: 10px; border-radius: 2px; }",
    ".tna-coef td.bar:before { content: \"\"; position: absolute; left: 60px; top: 4px; bottom: 4px;",
    "border-left: 1px solid #aaa; }",
    ".tna-coef p.count, .tna-coef p.note { color: #666; font-size: 13px; margin: 0 0 1.5em; }",
    "</style>",
    sep = "\n"
  )
}

#' The style of the ruled table.
#' @noRd
ct_table_style <- function() {
  paste(
    "<style>",
    "div.tna-table { overflow-x: auto; }",
    "table.tna-table { width: auto; max-width: 100%; margin: 1em 0; border-collapse: collapse;",
    "border-top: 2px solid currentColor; border-bottom: 2px solid currentColor;",
    "font-variant-numeric: tabular-nums; }",
    "table.tna-table caption { caption-side: top; text-align: left; font-style: italic;",
    "color: inherit; padding: 0 0 0.5em; }",
    "table.tna-table thead th { font-weight: normal; border: 0;",
    "border-bottom: 1px solid currentColor; }",
    "table.tna-table th, table.tna-table td { padding: 0.3em 0.8em; white-space: nowrap; }",
    "table.tna-table td { border: 0; background: none; }",
    "p.tna-note { margin-top: -0.5em; font-size: 0.9em; }",
    "</style>",
    sep = "\n"
  )
}

#' @rdname coef_table
#' @exportS3Method knitr::knit_print
knit_print.tna_coef_table <- function(x, options = NULL, title = NULL, ...) {
  if (!nrow(x)) {
    return(knitr::normal_print(x))
  }
  if (knitr::is_html_output(excludes = c("markdown", "gfm"))) {
    return(knitr::asis_output(paste0("\n\n", ct_html(x, title), "\n\n")))
  }
  pieces <- ct_document_cells(x)
  format <- if (knitr::is_latex_output()) "latex" else "pipe"
  table <- do.call(
    knitr::kable,
    c(
      list(
        pieces$cells,
        format,
        col.names = pieces$labels,
        align = pieces$align,
        row.names = FALSE,
        caption = title %||% paste("Coefficients of the", attr(x, "model"))
      ),
      if (identical(format, "latex")) list(booktabs = TRUE, linesep = "")
    )
  )
  knitr::asis_output(paste0("\n\n", paste(table, collapse = "\n"), "\n\n"))
}

#' @rdname coef_table
#' @export
plot.tna_coef_table <- function(x, title = NULL, ...) {
  d <- structure(x, class = "data.frame")
  if (!nrow(d)) {
    stop_("The table has no coefficients to draw.", class = "tna_error_input")
  }
  blocks <- attr(x, "blocks")
  d$panel <- factor(
    blocks$title[match(as.character(d$from), blocks$from)],
    levels = blocks$title
  )
  terms <- unique(d$term)
  label <- ifelse_(
    length(terms) > 1L,
    sprintf("%s (%s)", d$to, d$term),
    d$to
  )
  # one row per panel and label, the first at the top; the panel prefix keeps
  # each panel's rows its own and is stripped from the axis
  key <- paste(d$panel, label, sep = "\r")
  d$key <- factor(key, levels = rev(unique(key)))
  d$shown <- factor(d$term, levels = terms)
  d$significant <- d$stars != ""
  # Terms are told apart by colour and shape
  colours <- stats::setNames(rep_len(okabe_ito, length(terms)), terms)
  shapes <- stats::setNames(rep_len(tr_shapes, length(terms)), terms)
  ggplot2::ggplot(
    d,
    ggplot2::aes(
      !!rlang::sym("estimate"),
      !!rlang::sym("key"),
      colour = !!rlang::sym("shown"),
      shape = !!rlang::sym("shown")
    )
  ) +
    ggplot2::geom_vline(
      xintercept = 0,
      linetype = "dotted",
      colour = "#999999"
    ) +
    ggplot2::geom_segment(
      ggplot2::aes(
        x = !!rlang::sym("lower"),
        xend = !!rlang::sym("upper"),
        yend = !!rlang::sym("key"),
        alpha = !!rlang::sym("significant")
      ),
      linewidth = 0.8,
      show.legend = FALSE
    ) +
    ggplot2::geom_point(
      ggplot2::aes(alpha = !!rlang::sym("significant")),
      size = 2.8
    ) +
    ggplot2::scale_alpha_manual(
      values = c(`TRUE` = 1, `FALSE` = 0.3),
      guide = "none"
    ) +
    ggplot2::scale_colour_manual(
      values = colours
    ) +
    ggplot2::scale_shape_manual(
      values = shapes
    ) +
    ggplot2::scale_y_discrete(labels = function(v) sub("^.*\r", "", v)) +
    ggplot2::facet_wrap(
      ggplot2::vars(!!rlang::sym("panel")),
      scales = "free_y"
    ) +
    ggplot2::labs(
      x = sprintf(
        "%s with %s%% interval (faded: not significant)",
        ct_sentence(attr(x, "scale")),
        format(100 * (attr(x, "level") %||% 0.95))
      ),
      y = NULL,
      colour = NULL,
      shape = NULL,
      title = title %||% paste("Coefficients of the", attr(x, "model"))
    ) +
    ggplot2::theme_minimal(base_size = 12) +
    ggplot2::theme(
      legend.position = "top",
      panel.grid.minor = ggplot2::element_blank(),
      plot.title = ggplot2::element_text(size = 12)
    )
}
