"""
    AbstractAnswer

What a question asked of a [`Sweep`](@ref) returns: a [`Profile`](@ref), a
[`Collapsed`](@ref), a [`Field`](@ref) or a [`Required`](@ref). [`table`](@ref STREAM.UQ.table)
gives its rows.
"""
abstract type AbstractAnswer end

# A method of UQ's `table`, which gives the rows of an uncertainty result, so that one `table`
# reads every result in STREAM. Studies exports that same function.
"""
    table(answer) -> Vector{<:NamedTuple}

The rows of an answer, one per point: the case's parameter values, the `quantity`, its
`value`, and the `nominal`, `lower` and `upper` values of its band. `DataFrame(table(answer))`
reads them with DataFrames.jl.
"""
UQ.table(a::AbstractAnswer) = a.rows

"""
    _quantity(answer, column) -> quantity

The quantity whose name in the table is `column`.
"""
_quantity(a::AbstractAnswer, column) =
    a.quantities[findfirst(q -> _column(q) === column, a.quantities)]

"""
    Profile

The answer of [`profile`](@ref): quantities cell by cell.
"""
struct Profile{S<:Sweep} <: AbstractAnswer
    study::S
    rows::Vector{NamedTuple}
    quantities::Vector{Any}
    at::Vector{Pair}
    missed::Vector{NamedTuple}
    sigma::Float64
end

"""
    profile(study, quantities...; at=Pair[], over=Pair[], along=nothing, sigma=1.0) -> Profile
    profile(sol, quantities...; kwargs...) -> Profile

Quantities with one value per cell, in every case `at` selects, or in one solution.

# Arguments
- `study`: a [`Sweep`](@ref)
- `sol`: a solution from [`solve_steady`](@ref STREAM.solve_steady) or
  [`solve_transient`](@ref STREAM.solve_transient). It has no outputs, limits or labels: a
  [`sweep`](@ref) with nothing swept gives one steady case with them. A transient is a study of
  the parameter `:time`, with a case for each state it saved. An event saves two, and `at` its
  time picks the one after it. The end of the time span is a case with no result when the run
  was not saved up to it
- `quantities`: each a key of the sweep's outputs, a variable a solution can be indexed by,
  such as `ssys.ch.T`, or a function of the solution. A transient gives the function one saved
  time, read as a steady solution is, so `sol.t` and `sol(t)` are not available in it
- `at`: `parameter => value` pairs, at values that were solved, or `parameter => values` for
  several. A parameter left out keeps every value
- `over`: `parameter => reducer` pairs, each a parameter to reduce away, and the function that
  reduces it. `over=:time => maximum` gives the highest value each cell reaches. The reducer is
  given a cell's values in order of the parameter, those `at` selects, and its result counts as
  a value of the quantity. A parameter alone, as in `over=:time`, takes the reducer of each
  quantity's limit, as a quantity alone does in [`collapse`](@ref). A reducer sees the values
  solved, or the states saved, and nothing between them. Where any of those has no result,
  neither has the reduction, except that a run that stopped early is taken over the time it
  reached. The reducer is applied to each edge of a band by itself, so `lower`
  and `upper` bound the result of `minimum` and `maximum`, and not of a reducer that falls as its
  values rise
- `along`: the cells' positions, such as
  [`cell_centers(ssys.ch)`](@ref STREAM.Utilities.cell_centers). By default the cells are
  numbered
- `sigma`: how many standard deviations the band spans

# Returns
A [`Profile`](@ref), with `cell` and `along` in each row. Printing it, as any answer, gives the
reason of each case with no result.

# Throws
- `ArgumentError`: for an `at` with a value that was not solved, or with none
"""
function profile(s::Sweep, quantities...; at=Pair[], over=Pair[], along=nothing, sigma=1.0)
    s = _asked(s, at, over)
    solved, missed = _cases(s)
    _check_distinct(quantities)
    rows = NamedTuple[
        (; _case(s, I)..., quantity=_column(q), cell, along=position, value=e.nominal, e...)
        for I in solved for q in quantities
        for (cell, position, e) in _cells(_read(s, I, q, sigma), along)
    ]
    return Profile(s, rows, collect(Any, quantities), _pairs(at),
                   NamedTuple[_case(s, I) for I in missed], float(sigma))
end
profile(sol::Union{NonlinearSolution,ODESolution}, quantities...; kwargs...) =
    profile(_as_study(sol), quantities...; kwargs...)

"""
    _check_distinct(quantities)

Throw an `ArgumentError` when two quantities would have the same name in the table.
"""
_check_distinct(quantities) = allunique(_column.(quantities)) || throw(ArgumentError(
    "a quantity is asked for twice: ask once for each reducer"))

"""
    _cells(band, along) -> iterator of (cell, position, edges)

A band over the cells, cell by cell.
"""
function _cells(band, along)
    cells = eachindex(band.nominal)
    positions = something(along, cells)
    length(positions) == length(cells) || throw(DimensionMismatch(
        "along has $(length(positions)) positions for $(length(cells)) cells"))
    return ((k, positions[k], map(v -> v[k], band)) for k in cells)
end

"""
    Collapsed

The answer of [`collapse`](@ref): one number per case. `labels` holds the [`Label`](@ref) given
to each result, or `nothing` for one that is a value of its quantity.
"""
struct Collapsed{S<:Sweep} <: AbstractAnswer
    study::S
    rows::Vector{NamedTuple}
    quantities::Vector{Any}
    reducers::Vector{Any}
    labels::Vector{Any}
    versus::Vector{Any}
    at::Vector{Pair}
    missed::Vector{NamedTuple}
    bound::Symbol
    sigma::Float64
end

"""
    collapse(study, quantities...; versus, at=Pair[], over=Pair[], sigma=1.0,
             bound=:nominal) -> Collapsed
    collapse(sol, quantities...; versus, kwargs...) -> Collapsed

One number per case: the smallest margin along a channel, say, against the power, or against
the time of a transient.

# Arguments
- `study`: a [`Sweep`](@ref)
- `sol`: a transient solution, as for [`profile`](@ref)
- `quantities`: each `quantity => reducer`, where the reducer is any function of the case's
  values: `:osv => minimum`, or `ssys.ch.T => last`. A quantity alone takes the reducer of its
  limit, `minimum` for [`at_least`](@ref) and `maximum` for [`at_most`](@ref). A reducer whose
  result is not a value of the quantity takes a [`Label`](@ref) of its own, as in
  `:wall => argmax => Label("Hottest cell")`, and is then not compared with the limit
- `versus`: the parameter to show it against, or a tuple of two for a map. A transient has one,
  `:time`
- `at`: `parameter => value` pairs, as for [`profile`](@ref)
- `over`: `parameter => reducer` pairs, as for [`profile`](@ref). `over` is applied first, to
  each cell; the quantity's own reducer then acts on the result
- `sigma`: how many standard deviations the band spans
- `bound`: the curve `value` holds. The `:nominal` one, the `:lower` or `:upper` edge of the
  uncertainty band, or the `:conservative` edge, the one nearer the quantity's limit. A
  result with a label of its own has no conservative edge

# Returns
A [`Collapsed`](@ref). The reducer is applied to each edge of a band by itself, so `lower`
and `upper` bound the result of `minimum` and `maximum`, and not of a reducer such as
`argmax`.

# Throws
- `ArgumentError`: for a quantity with neither a reducer nor a limit, or a `bound` on one with
  no band. Also for a steady solution in place of a study: it has no parameter to show it
  against
"""
function collapse(
    s::Sweep, quantities...; versus, at=Pair[], over=Pair[], sigma=1.0, bound=:nominal,
)
    s = _asked(s, at, over)
    solved, missed = _cases(s)
    specs, labels = _with_reducer.(Ref(s), quantities), _own_label.(quantities)
    _check_distinct(first.(specs))
    versus = versus isa Tuple ? collect(Any, versus) : Any[versus]
    length(versus) in (1, 2) || throw(ArgumentError("versus takes one parameter, or two"))
    foreach(p -> _dimension(s, p), versus)
    limits = _result_limit.(Ref(s), first.(specs), labels)
    rows = NamedTuple[(; _case(s, I)..., quantity=_column(q),
                       _reduce(reducer, _read(s, I, q, sigma), _edge(s, q, limit, bound))...)
                      for I in solved for ((q, reducer), limit) in zip(specs, limits)]
    return Collapsed(s, rows, collect(Any, first.(specs)), collect(Any, last.(specs)),
                     collect(Any, labels), versus, _pairs(at),
                     NamedTuple[_case(s, I) for I in missed], bound,
                     float(sigma))
end

collapse(sol::ODESolution, quantities...; kwargs...) =
    collapse(_as_study(sol), quantities...; kwargs...)
collapse(::NonlinearSolution, _...; _...) = throw(ArgumentError(
    "collapse needs a swept parameter to show a quantity against: ask it of a sweep"))

function _reduce(reducer, band, edge)
    reduced = map(reducer, band)
    return (; bound=edge, value=reduced[edge], reduced...)
end

_with_reducer(::Sweep, spec::Pair) = spec
_with_reducer(::Sweep, (q, (reducer, _))::Pair{<:Any,<:Pair}) = q => reducer
_with_reducer(s::Sweep, q) = q => _limit_reducer(s, q, q)

_own_label(_) = nothing
_own_label((_, (_, label))::Pair{<:Any,<:Pair}) = label

"""
    _result_limit(study, quantity, own) -> Limit or nothing

The limit a reduced quantity is compared with: none when it has a label `own`, since it is then
not a value of the quantity.
"""
_result_limit(s::Sweep, q, own) = isnothing(own) ? _limit(s, q) : nothing

"""
    _edge(study, quantity, limit, bound) -> Symbol

The edge of a quantity's band that `bound` names, given the `limit` it is compared with:
`:nominal`, `:lower` or `:upper`.
"""
function _edge(s::Sweep, q, limit, bound)
    bound in (:nominal, :lower, :upper, :conservative) || throw(ArgumentError(
        "bound is :nominal, :lower, :upper or :conservative, not :$bound"))
    bound === :nominal && return bound
    s.banded && q isa Symbol || throw(ArgumentError(
        "$(_fullname(q)) carries no uncertainty, so it has no $bound bound"))
    bound === :conservative || return bound
    isnothing(limit) && throw(ArgumentError(
        "$(_fullname(q)) has no limit, or a label of its own, so neither bound is the " *
        "conservative one: pass :lower or :upper"))
    return limit.safe === :above ? :lower : :upper
end

"""
    Field

The answer of [`field`](@ref): a quantity over the cells of a solid, with each cell's
`outlines` and the `axes` they are drawn on.
"""
struct Field{S<:Sweep,O} <: AbstractAnswer
    study::S
    rows::Vector{NamedTuple}
    quantities::Vector{Any}
    at::Vector{Pair}
    missed::Vector{NamedTuple}
    outlines::O
    axes::Tuple{Label,Label}
end

"""
    field(study, solid, quantity=solid.T; at=Pair[], over=Pair[], sigma=1.0) -> Field
    field(sol, solid, quantity=solid.T; kwargs...) -> Field

A quantity over the cells of a solid, in one case of a study, in one steady solution, or at
one time of a transient, on the solid's own geometry.

# Arguments
- `study`: a [`Sweep`](@ref)
- `sol`: a steady or a transient solution, as for [`profile`](@ref)
- `solid`: a [`HeatDiffusion`](@ref STREAM.Components.HeatDiffusion) of the swept system, such
  as `ssys.cell.fuel`
- `quantity`: as for [`profile`](@ref), with one value per cell of the solid
- `at`: `parameter => value` pairs that leave one case
- `over`: `parameter => reducer` pairs, as for [`profile`](@ref), over cases in which the solid
  has the same dimensions
- `sigma`: how many standard deviations the band spans

# Returns
A [`Field`](@ref), with the center of each cell in the columns `x` and `z`.

# Throws
- `ArgumentError`: when `at` and `over` leave more than one case, or one with no result
"""
function field(s::Sweep, solid, quantity=solid.T; at=Pair[], over=Pair[], sigma=1.0)
    s = _asked(s, at, over)
    solved, missed = _cases(s)
    n = length(solved) + length(missed)
    n == 1 || throw(ArgumentError("a field shows one case, and at leaves $n"))
    isempty(solved) && throw(ArgumentError(
        "that case has no result: $(s.solutions[only(missed)].reason)"))
    I = only(solved)
    outlines = _outlines(s.solutions[I], body(solid))
    band = _read(s, I, quantity, sigma)
    length(band.nominal) == length(outlines) || throw(DimensionMismatch(
        "$(_fullname(quantity)) has $(length(band.nominal)) values for the " *
        "$(length(outlines)) cells of $(nameof(solid))"))
    rows = NamedTuple[
        (; _case(s, I)..., quantity=_column(quantity), cell, x=mean(first, corners),
         z=mean(last, corners), value=band.nominal[cell], map(v -> v[cell], band)...)
        for (cell, corners) in enumerate(outlines)
    ]
    return Field(s, rows, Any[quantity], _pairs(at), NamedTuple[], outlines,
                 cell_axes(body(solid)))
end
field(sol::Union{NonlinearSolution,ODESolution}, solid, quantity=solid.T; kwargs...) =
    field(_as_study(sol), solid, quantity; kwargs...)

"""
    _outlines(case, body) -> Vector

The [`cell_outlines`](@ref) of a solid in a case, or the ones that all the cases of a reduction
share.
"""
_outlines(sol, body) = cell_outlines(sol, body)
function _outlines(cases::Vector, body)
    shapes = unique(_outlines.(cases, Ref(body)))
    length(shapes) == 1 || throw(ArgumentError(
        "the solid's dimensions change between the cases of over, so they share no cells"))
    return only(shapes)
end

"""
    cell_outlines(sol, body) -> Vector

The corners of every cell of a solid, as `(x, z)` pairs [m], in the order of the solid's `T`.
A [`field`](@ref) over a new kind of body needs this method and [`cell_axes`](@ref).

# Arguments
- `sol`: a solution, to read a dimension that is a design knob
- `body`: a [`Slab`](@ref STREAM.Components.Slab) or a [`Cylinder`](@ref
  STREAM.Components.Cylinder)
"""
cell_outlines(sol, b::Slab) = _grid_outlines(_value.(Ref(sol), b.x), _value.(Ref(sol), b.z))
cell_outlines(sol, b::Cylinder) =
    _grid_outlines(_value.(Ref(sol), b.r), _value.(Ref(sol), b.z))

_grid_outlines(x, z) =
    vec([[(x[j], z[i]), (x[j + 1], z[i]), (x[j + 1], z[i + 1]), (x[j], z[i + 1])]
         for i in 1:(length(z) - 1), j in 1:(length(x) - 1)])

function _value(sol, x)
    x = Symbolics.value(x)
    return x isa Real ? float(x) : sol.ps[x]
end

"""
    cell_axes(body) -> Tuple{Label,Label}

The [`Label`](@ref)s of the two directions [`cell_outlines`](@ref) are given in.
"""
cell_axes(::Slab) = (Label("Across the plate", "mm", 1e3), Label("Along the plate", "m"))
cell_axes(::Cylinder) = (Label("Radius", "mm", 1e3), Label("Along the cylinder", "m"))

function Base.show(io::IO, ::MIME"text/plain", a::AbstractAnswer)
    print(io, nameof(typeof(a)), " of ", join(_fullname.(a.quantities), ", "))
    isnothing(a.study.over) || print(io, ", ", _over_text(a.study))
    isempty(a.at) || print(io, " at ", _describe(a.study, a.at))
    print(io, ": $(length(a.rows)) rows")
    isempty(a.missed) || print(io, ", $(length(a.missed)) cases with no result left out")
    _show_stopped(io, a.study)
    _show_holes(io, a.study)
end
