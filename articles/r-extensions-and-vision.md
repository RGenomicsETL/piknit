# R Extensions, Context Offloading, and Vision

This vignette is pre-compiled live against `openai-codex/gpt-5.6-sol`.
It shows how a live R session acts as a persistent compute, statistics,
and multimodal graphics backend for Pi.

## 1. Context offloading & statistical modeling (`pi_extension_workspace`)

Large datasets belong in R memory (or DuckDB), not serialized into
prompt tokens. Pre-populate an environment and attach it to a durable
host with
[`pi_extension_workspace()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension_workspace.md):

``` r

ws <- new.env(parent = globalenv())
set.seed(2026)
n <- 60
dose <- seq(0.5, 25, length.out = n)
response <- 3.2 * dose + 8 + rnorm(n, sd = 2.5)
response[c(18, 44)] <- c(155, 162)
ws$assay <- data.frame(
  sample_id = sprintf("S%02d", seq_len(n)),
  batch = rep(c("A", "B"), length.out = n),
  dose = dose,
  response = response
)

rext <- pi_extension_workspace(envir = ws, plot_dir = ".")
rext
#> <pi_extension:r-session>
#>   Persistent R session for context offloading and closed-loop vision graphics.
#>   tools:    r_ls, r_eval, r_plot
#>   commands: /r-ls
#>   sections: r_session
```

Start the durable host with `extensions = rext`. Pi inspects the
workspace with `r_ls`, runs statistical code in `envir` with `r_eval`,
and renders PNG plots directly into its vision context with `r_plot`:

``` r

host <- pi_durable_start(model = "openai-codex/gpt-5.6-sol", extensions = rext)
agent <- host$agent(document = "r-extensions-and-vision.Rmd")

# Local R slash command registered by pi_extension_workspace()
agent$slash("r-ls")
#> assay: data.frame [60x4]

# Turn 1: Fit OLS, render scatter + fit line, visually inspect the PNG
agent$ask(paste(
  "Inspect the workspace with r_ls, fit lm(response ~ dose + batch, data = assay) with r_eval,",
  "and render a scatter plot of response vs dose with the OLS line using",
  "r_plot(filename = 'assay-outliers.png').",
  "Inspect the returned image and report: (1) R-squared, dose slope, and batch p-value;",
  "(2) how many extreme outliers you see visually and their sample_ids."
))
#> 1. **OLS results**
#>    - R²: **0.5865**
#>    - Dose slope: **3.1663**
#>    - Batch p-value (`batchB`): **0.1244**
#> 
#> 2. **Visual outliers**
#>    - **2 extreme outliers**
#>    - Sample IDs: **S18** and **S44**
```

![plot of chunk show-plot-1](assay-outliers.png)

plot of chunk show-plot-1

## 2. Iterative statistical refinement in the same R session

Because `envir` persists across turns, Pi can filter the outliers, refit
the model, and verify the cleaned diagnostics visually:

``` r

agent$ask(paste(
  "Using r_eval, create `assay_clean` excluding the two extreme outliers, refit",
  "lm(response ~ dose + batch, data = assay_clean), and render a side-by-side",
  "scatter + residuals-vs-fitted plot with r_plot(filename = 'assay-clean.png').",
  "Look at the new plot and report the cleaned R-squared, slope, and residual check."
))
#> - **Cleaned R²:** 0.9901  
#> - **Dose slope:** 3.2145  
#> - **Residual check:** Residuals are generally centered near zero with roughly stable spread. The smooth curve shows mild curvature, suggesting a small nonlinear pattern, but no remaining extreme outliers or major heteroscedasticity.
```

![plot of chunk show-plot-2](assay-clean.png)

plot of chunk show-plot-2

Objects created by Pi remain live in your R session:

``` r

ls(ws)
#>  [1] "assay"          "assay_clean"    "assay_clean_lm" "assay_lm"      
#>  [5] "b"              "batch_rows"     "cn"             "nd"            
#>  [9] "op"             "s"
summary(lm(response ~ dose + batch, data = ws$assay_clean))$r.squared
#> [1] 0.9900712
```

``` r

agent$close()
pi_durable_stop(host)
```

## 3. Authoring custom Pi CLI extensions (`pi -e`) in R

Any
[`pi_extension()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension.md)
(custom
[`pi_tool()`](https://rgenomicsetl.github.io/piknit/reference/pi_tool.md),
[`pi_command()`](https://rgenomicsetl.github.io/piknit/reference/pi_command.md),
and `sections`) can also be served to the standalone Pi CLI (`pi -e`)
over `ducknng` NNG using
[`pi_extension_write_shim()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension_write_shim.md)
and
[`pi_extension_serve()`](https://rgenomicsetl.github.io/piknit/reference/pi_extension_serve.md):

``` r

ext <- pi_extension(
  name = "qc-tools",
  tools = pi_tool(
    fn = function(x) summary(as.numeric(x)),
    name = "r_summary",
    description = "Compute five-number summary in R",
    params = pi_type_object(x = pi_type_array(pi_type_number("Values")))
  ),
  commands = pi_command(
    fn = function(args) paste("R", getRversion(), args),
    name = "r-version",
    description = "Show the live R session version"
  )
)

url <- "ipc:///tmp/piknit-qc.ipc"
shim <- pi_extension_write_shim(ext, url = url)
# In one R session:
pi_extension_serve(ext, listen = url)
# From any terminal or R call:
# pi -e <shim>
```
