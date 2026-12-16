# Return a multimodal image block from an R tool

Encodes an image file (`png`, `jpg`/`jpeg`, `webp`, `gif`) as a base64
multimodal image block so vision-capable Pi models receive the rendered
image directly inside a tool result.

## Usage

``` r
pi_image(path, caption = NULL, mime_type = NULL)
```

## Arguments

- path:

  Path to an existing image file.

- caption:

  Optional text caption included alongside the image block.

- mime_type:

  Optional MIME type (inferred from `path` extension when `NULL`).

## Value

A `pi_image` object.
