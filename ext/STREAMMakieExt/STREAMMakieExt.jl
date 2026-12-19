"""
    STREAMMakieExt

`plot` and `plot!` for the answers of [`Studies`](@ref STREAM.Studies), and the layers they are
made of, loaded with a Makie backend such as CairoMakie.jl.

`plot(answer)` makes a figure in four steps, all in `plot.jl`:

1. It splits the answer's rows into panels, one axis each: a single panel, or one for each
   value of the parameter, or quantity, that `col` names.
2. In each axis `plot!` draws the body of the figure and returns a `Drawn`, which records what
   was drawn in the units of the axes. The body of a `Profile`, of a `Collapsed` against one
   parameter and of a `Required` is lines (`lines.jl`), that of a `Collapsed` against two
   parameters a filled contour map, and that of a `Field` the cells of the solid
   (`surfaces.jl`).
3. Each layer then reads the `Drawn`, so that it agrees with the body, adds its marks to the
   axis, and writes its legend entries into the `Drawn`'s notes.
4. It adds a color bar, for a map or a field, and one legend for all the panels. The legend is
   made of blocks, each a titled group of entries: one for each parameter the lines are told
   apart by, then one for the notes of every layer.

The words the code uses:

- A layer is one part of a figure that a keyword of `plot` leaves out, draws or changes, such as
  `limit`, `shade` or `bridge`. Its settings are its entry in the look (`look.jl`), merged with
  the changes the keyword gives.
- A channel is a way to tell lines apart, `:color`, `:linestyle` or `:marker`. A style gives
  each value of one column of the rows one value of one channel.
- A hole is a case of the sweep with no result. A line has a `NaN` there, which breaks it, and
  the bridge is the dotted line the `bridge` layer draws across it, between the solved points on
  either side.
"""
module STREAMMakieExt

using Makie
using STREAM.Studies: Studies, AbstractAnswer, Collapsed, Field, Label, Profile, Required,
    across_hole!, crossings, crossings!, holes!, issafe, legend!, legend_blocks, limit!, look,
    look!, shade!, study_theme, unmet!
using STREAM.Studies: _as_given, _case_columns, _column, _describe, _dimension, _in_unit,
    _label, _limit, _lookup, _number, _over_text, _quantity, _reducer_text, _result_label,
    _result_limit

include("look.jl")
include("plot.jl")
include("lines.jl")
include("surfaces.jl")

end
