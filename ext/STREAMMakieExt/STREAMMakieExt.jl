"""
    STREAMMakieExt

`plot` and `plot!` for the answers of [`Studies`](@ref STREAM.Studies), and the layers they are
made of, loaded with a Makie backend such as CairoMakie.jl.

The words a reader of a figure meets are defined under "The words of a study" in
`docs/src/reference/studies.md`. The files here use them, and the words of the code below.
Three of them matter most here:

- A case with no result, or hole, is a case of the sweep whose solve failed.
- The band of a line is the range around it from the uncertainties declared in the sweep.
- The bridge is the dotted line drawn across a case with no result, between the solved cases
  on either side.

A figure is one of three kinds, by its answer:

- A figure of lines, for a `Profile`, a `Collapsed` against one parameter and a `Required`
  (`lines.jl`).
- A map, for a `Collapsed` against two parameters: filled contours of the value over the two
  (`surfaces.jl`).
- A field, for a `Field`: the cells of a solid, each colored by its value (`surfaces.jl`).

`plot(answer)` makes a figure in five steps, all in `plot.jl`:

1. It makes the figure's `Look`, the look it is given with the changes its keywords make
   (`look.jl`). Everything below reads its colors and sizes from that one value.
2. It splits the answer's rows into panels, one axis each: a single panel, or one for each
   value of the parameter, or quantity, that `col` names.
3. In each axis `plot!` draws the body of the figure, which is its lines, its contours or its
   cells, and for lines their bands and bridges, and returns a `Drawn`.
4. Each of the other layers the look shows, those in `ADDED`, then reads the `Drawn`, so that
   it agrees with the body, adds its marks to the axis, and leaves its notes in the `Drawn`.
5. It adds a color bar, for a map or a field, and one legend for all the panels.

The words of the code:

- A `Drawn` is the record of what `plot!` drew in one axis, in the units of the axes:
  `DrawnLines`, `DrawnMap` or `DrawnField`. It keeps the answer and the look.
- The settings of a layer are its entry in the look, with its widths and sizes multiplied by
  the look's `scale`, as `_settings` gives them.
- A `Distinction` says how the lines that differ in one column of the rows are told apart: by
  one attribute of a line, its color, its line style or its marker.
- A note is a legend entry that a layer leaves in a `Drawn`: a mark and its text.
- A legend block is a titled group of legend entries. The legend has one for each column the
  lines are told apart by, then one for the notes.
"""
module STREAMMakieExt

using Makie
using STREAM.Studies: Studies, AbstractAnswer, Collapsed, Field, Label, Look, Profile,
    Required, across_hole!, crossings, crossings!, holes!, issafe, legend!, legend_blocks,
    limit!, look, look!, shade!, study_theme, unmet!
using STREAM.Studies: _as_given, _case_columns, _column, _describe, _dimension, _in_unit,
    _label, _limit, _lookup, _number, _over_text, _quantity, _reducer_text, _result_label,
    _result_limit

include("look.jl")
include("plot.jl")
include("lines.jl")
include("surfaces.jl")

end
