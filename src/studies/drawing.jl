"""
    Look(; changes...)
    Look(look; changes...)

How the figures of an answer are drawn: the colors, the sizes, and the settings of each layer
of `plot(answer)`. `Look(; changes...)` is the session's look, [`look`](@ref), with `changes`,
and `Look(look; changes...)` changes another. Needs a Makie backend, such as CairoMakie.jl, to
be loaded.

`plot` takes a look as `look`, and takes each entry below as a keyword too, which changes it
for that figure:

```julia
slide = Look(; scale=1.5, legend=(; position=:bottom))
plot(answer; look=slide, shade=true)
```

An entry that is a `NamedTuple` is merged into the one there, so `shade=(; alpha=0.15)` keeps
the rest of the shading. An entry is read as `look.shade.alpha`.

# Arguments
- `scale`: multiplies the size of the text and every width, marker size, gap and `fontsize`
  the look lists, which are given for a `scale` of 1, with text of size 13. The axes keep
  their size, so 1.5 suits a slide. An attribute passed on to Makie that the look does not
  list, such as `axis=(; xlabelsize=20)`, is taken as given
- `palette`: the colors that tell quantities apart
- `ramp`: the colormap of maps and fields, and of lines that differ by a number
- `ink`: the color of the text, and of the marks in the legend
- `caution`: the color of a limit and of the unsafe side, where color does not tell the
  quantities apart
- `linestyles`, `markers`: what tells lines apart once color is taken
- `color_linestyles`: the line styles that lines told apart by color take as well, in turn,
  while no parameter takes the line style. `[:solid]` tells them apart by color alone
- `size`: the size of the axes, `(width, height)`, of a figure of `lines` or a map, of a
  `field`, and of each `panel` of several
- `figure`, `axis`: attributes for Makie's `Figure` and `Axis`, which replace what the answer
  would write: `axis=(; title="Margin", yscale=log10)`. The figure is as large as its axes and
  its keys need. `figure=(; size)` fixes it, and the axes then keep their shape inside it.
  `figure=(; fontsize)` sizes the text alone

The other entries are the layers, one for each thing drawn. A layer takes `false` to be left
out, `true` to be drawn, or a `NamedTuple` of changes, which draws it as well. So a look that
only restyles `shade`, `across_hole` or `crossing` gives its change with `visible=false`, or
for `crossing` with `visible=Makie.automatic`, which draws it on a `Collapsed` alone.

| layer | without asking | what it draws |
|:--|:--|:--|
| `lines` | yes | the lines |
| `bridge` | yes | a dotted straight line across cases with no result, between solved ones; `(; plain=true)` draws the line through as if they were not swept |
| `band` | yes | the uncertainty band; `(; split=true)` shows its systematic part |
| `contour`, `cells` | yes | the body of a map and of a field. They take changes only |
| `limit` | yes | the declared limits, [`limit!`](@ref) |
| `shade` | no | the unsafe side, [`shade!`](@ref) |
| `crossing` | on a `Collapsed` | where each curve meets its limit, [`crossings!`](@ref); `(; label=true)` writes the value there |
| `unmet` | yes | limits not met in the solved range, [`unmet!`](@ref) |
| `across_hole` | no | which values were read across a case with no result, [`across_hole!`](@ref) |
| `holes` | yes | the part of a map with no result, [`holes!`](@ref) |
| `colorbar`, `legend` | yes | the keys. The legend's `position` is `:right`, `:bottom`, or `:lt`, `:lb`, `:rt` or `:rb` inside the axis; without one it is at the right of lines and under a map or a field |

`lines`, `contour`, `cells`, `colorbar` and `legend` pass their keywords on to Makie. A layer
that a figure does not have, such as `bridge` on a map, is left out of it.

# Throws
- `ArgumentError`: for an entry the look does not have, a keyword its layer does not take, or
  a layer given something other than `true`, `false` or a `NamedTuple`
"""
struct Look{E<:NamedTuple}
    entries::E
end

Base.getproperty(look::Look, name::Symbol) = getproperty(getfield(look, :entries), name)
Base.propertynames(look::Look) = keys(getfield(look, :entries))
Base.show(io::IO, look::Look) = print(io, "Look", getfield(look, :entries))

"""
    look() -> Look

The [`Look`](@ref) every figure of an answer starts from. Needs a Makie backend, such as
CairoMakie.jl, to be loaded.
"""
function look end

"""
    look!(; changes...)
    look!(look)

Change the look figures start from, for the rest of the session: to `Look(; changes...)`, or
to a [`Look`](@ref) given whole. `saved = look()` before and `look!(saved)` after put it back.
"""
function look! end

"""
    study_theme(look=look()) -> Makie.Theme

The Makie theme `plot(answer)` draws under, made from a [`Look`](@ref).
`with_theme(study_theme(slide)) do ... end` gives axes of your own the text, spines and legend
of a look, and `plot!(ax, answer; look=slide)` draws into them with the same one.
"""
function study_theme end

"""
    limit!(ax, drawn; color, linestyle, linewidth, label, inline, fontsize)

Draw the declared limits of what `drawn`, the result of `plot!(ax, answer)`, shows: a line
each on a profile or a curve, the limit's contour on a map, the edge of the cells past it on a
field. The legend says when a limit is met everywhere, or nowhere, on a map or a field, where
there is then no contour to see. A [`Required`](@ref) has no limit to draw, since its lines are
where the limits are met.

# Arguments
- `color`: by default a limit takes the color of its quantity when color tells the
  quantities apart
- `label`: `true` for the quantity and its value, `false`, or a text
- `inline`: on a profile or a curve, whether to write the label beside the line rather than
  in the legend
- `linestyle`, `linewidth`: as in Makie
- `fontsize`: of the label, `nothing` for that of the figure's text
"""
function limit! end

"""
    shade!(ax, drawn; color, alpha, hatch, spacing, linewidth, hatch_alpha)

Mark the unsafe side of the declared limits, with a tint of strength `alpha` and, unless
`hatch` is `false`, lines `spacing` apart.

On a [`Required`](@ref) what is left clear is known to be safe: every quantity was solved there
and is within its limit. Everything else is shaded: the values of `solve_for` past the range
that was solved, a value inside it with no result together with every value above it, or below
it when the quantities are safe above, and, where a quantity has no result at all or passes its
limit more than once, every value. Along `versus` the shading runs from the first value swept
to the last. The legend says "unsafe or not known", or "unsafe" alone when a quantity is safe
nowhere at every value of `versus`.

# Throws
- `ArgumentError`: when nothing drawn has a limit. Also for a `Required` at one value of its
  `versus`, or with no single unsafe side: its lines differ by more than the quantity, or are
  safe on opposite sides
"""
function shade! end

"""
    crossings!(ax, drawn; linestyle, linewidth, markersize, strokewidth, label, fontsize)

Mark where each curve of a [`Profile`](@ref) or a [`Collapsed`](@ref) meets its limit. `plot`
adds them to a `Collapsed` without asking, and to a `Profile` only when asked.

A dot marks each place, with a line down to the axis, and with `label` the value there is
written beside the line, in text of size `fontsize`, or of the figure's text for `nothing`. On a
`Required`, a map or a field it draws nothing.
"""
function crossings! end

"""
    unmet!(ax, drawn; markersize, strokewidth)

Mark the points of a [`Required`](@ref) that are not a plain crossing of the limit. The legend
names each:

- a triangle, at the end of the solved range, where the limit lies past that end
- a circle or a cross there, where every solved value is safe or unsafe and the curve is
  heading to the limit on neither side
- diamonds, at every crossing, where the limit is met more than once

A value of `versus` with no result at all has no mark, and the line is bridged there.
"""
function unmet! end

"""
    across_hole!(ax, drawn; markersize, strokewidth)

Mark with an open circle each value read across a case with no result, between the solved cases
on either side. `plot` adds the circles only when asked.

Such a value is a point of a [`Required`](@ref) whose `across_hole` is true in the
[`table`](@ref STREAM.UQ.table), or a place where the curve of a [`Collapsed`](@ref) meets its
limit. On a map or a field it draws nothing.
"""
function across_hole! end

"""
    holes!(ax, drawn; color, marker, markersize)

Fill the part of a map with no result with `color`: every cell of the grid with such a case at a
corner. `marker`, such as `:xcross`, also marks each of those cases. It draws
nothing on any other figure, where the `bridge` layer of `plot` crosses such a case.
"""
function holes! end

"""
    legend!(position, blocks; kwargs...) -> Legend or nothing

A Makie `Legend` of the [`legend_blocks`](@ref) at a grid position, such as `fig[1, 2]`, or
nothing for no blocks. `kwargs` go to `Legend`.
"""
function legend! end

"""
    legend_blocks(drawn...) -> Vector{<:NamedTuple}

The legend of what was drawn on one or more axes, in blocks `(; title, elements, texts)`: one
for each parameter told apart by a color, a line style or a marker, then one for the layers.
"""
function legend_blocks end
