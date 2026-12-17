"""
    STREAMMakieExt

`plot` and `plot!` for the answers of [`Studies`](@ref STREAM.Studies), and the layers they are
made of, loaded with a Makie backend such as CairoMakie.jl.
"""
module STREAMMakieExt

using Makie
using STREAM.Studies: Studies, AbstractAnswer, Collapsed, Field, Label, Profile, Required,
    crossings, crossings!, holes!, issafe, legend!, legend_blocks, limit!, look, look!, shade!,
    study_theme, unmet!
using STREAM.Studies: _as_given, _case_columns, _column, _describe, _dimension, _in_unit,
    _label, _limit, _lookup, _number, _quantity, _result_label, _result_limit,
    _same

include("look.jl")
include("plot.jl")
include("lines.jl")
include("surfaces.jl")

end
