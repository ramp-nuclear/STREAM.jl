"""
    Required

The answer of [`required`](@ref). Printing it gives one sentence per row. `labels` holds the
[`Label`](@ref) given to each reduced quantity, or `nothing` for one that is a value of its
quantity.
"""
struct Required{S<:Sweep} <: AbstractAnswer
    study::S
    rows::Vector{NamedTuple}
    quantities::Vector{Any}
    labels::Vector{Any}
    solve_for::Any
    versus::Any
    at::Vector{Pair}
    bound::Symbol
    sigma::Float64
end

"""
    required(study, quantities...; solve_for, versus=nothing, equals=nothing, at=Pair[],
             over=Pair[], sigma=1.0, bound=:nominal) -> Required
    required(sol, quantities...; solve_for=:time, equals, kwargs...) -> Required

The value of `solve_for` at which each quantity passes its limit, at every value of `versus`:
the power each limit allows at each flow, say, or the time a transient reaches a value.

Each case is first reduced to one number, as [`collapse`](@ref) does, and the place is found
by straight lines between the solved cases. [`binding`](@ref) then keeps the limit met first.

# Arguments
- `study`: a [`Sweep`](@ref)
- `sol`: a transient solution, as for [`profile`](@ref). It has no limits, so it needs `equals`
- `quantities`: each a quantity, `quantity => reducer` or `quantity => reducer => Label(...)`,
  as for [`collapse`](@ref). One with a label of its own needs `equals`
- `solve_for`: the parameter to solve for
- `versus`: the parameter to show the answer against. Every parameter `at` leaves free is
  kept, one row per value, whether it is named here or not
- `equals`: the value to meet in place of the declared limits: a number, or
  `quantity => number` pairs
- `at`: `parameter => value` pairs, as for [`profile`](@ref)
- `over`: `parameter => reducer` pairs, as for [`collapse`](@ref)
- `sigma`: how many standard deviations the band spans
- `bound`: the curve followed to the limit: the `:nominal` one, or the `:conservative`,
  `:lower` or `:upper` edge of each quantity's band, as for [`collapse`](@ref)

# Returns
A [`Required`](@ref). Each row is about the one curve `bound` names. A case with no result, or
whose value is not finite, is left out of the curve.
- `value`: where the curve passes from one side of `target` to the other, or `NaN`
- `safe`: which solved cases are safe. `:below` or `:above` the `value`, `:everywhere`,
  `:nowhere`, or `:mixed` when the curve passes the target more than once: `value` is then
  the lowest such place. `:unsolved` with no case to judge by, and `:unknown` for a quantity
  with no declared limit, or with a label of its own
- `crossings`: every place the curve meets `target`, one it only touches included
- `from`, `to`: the range of `solve_for` the curve covers, and `gaps`, the values of
  `solve_for` inside it at which a case is left out
- `across_hole`: whether one of those lies between the two cases `value` is read from
- `beyond`: for a curve that never meets the target, the side of the range it is heading to
  it on, `:below` or `:above`, or `:none`
- `nominal`, `lower`, `upper`: `value` for the nominal curve, and the smallest and largest of
  the values for it and the two edges of the band. `lower` and `upper` are `NaN` unless all
  three have one

# Throws
- `ArgumentError`: for a quantity with neither a reducer nor a limit, one with no limit, or a
  label of its own, and no `equals`, or an `at` that fixes `solve_for` or `versus`. Also for
  a steady solution in place of a study, which has no parameter to solve for
"""
function required(
    s::Sweep,
    quantities...;
    solve_for,
    versus=nothing,
    equals=nothing,
    at=Pair[],
    over=Pair[],
    sigma=1.0,
    bound=:nominal,
)
    s = _over(s, over)
    walk, fixed = _dimension(s, solve_for), _fixed(s, at)
    against = isnothing(versus) ? walk : _dimension(s, versus)
    isnothing(versus) || walk != against ||
        throw(ArgumentError("solve_for and versus are the same parameter"))
    any(in(keys(fixed)), (walk, against)) &&
        throw(ArgumentError("at fixes solve_for or versus, which the question leaves free"))
    specs, labels = _with_reducer.(Ref(s), quantities), _own_label.(quantities)
    _check_distinct(first.(specs))
    starts = [I for I in CartesianIndices(s.solutions)
              if I[walk] == 1 && all(I[d] in k for (d, k) in fixed)]
    others(I) = Base.structdiff(_case(s, I), NamedTuple{(_column(solve_for),)})
    limits = _result_limit.(Ref(s), first.(specs), labels)
    rows = NamedTuple[(; others(I)..., quantity=_column(q),
                       _meet(_curve(s, I, walk, q, reducer, sigma),
                             _edge(s, q, limit, bound), limit, _target(q, limit, equals))...)
                      for ((q, reducer), limit) in zip(specs, limits) for I in starts]
    return Required(s, rows, collect(Any, first.(specs)), collect(Any, labels), solve_for,
                    versus, _pairs(at), bound, float(sigma))
end

required(sol::ODESolution, quantities...; kwargs...) =
    required(_as_study(sol), quantities...; kwargs...)
required(::NonlinearSolution, _...; _...) = throw(ArgumentError(
    "required needs a swept parameter to solve for: ask it of a sweep"))

"""
    _target(quantity, limit, equals) -> Float64

The value `quantity` has to meet: the one `equals` gives it, or its `limit`.
"""
_target(_, _, equals::Real) = float(equals)
_target(q, limit, ::Nothing) = _target(q, limit, Pair[])
_target(q, limit, equals::Pair) = _target(q, limit, _pairs(equals))
function _target(q, limit, equals)
    target = _lookup(equals, q, isnothing(limit) ? nothing : limit.value)
    isnothing(target) &&
        throw(ArgumentError(
        "$(_fullname(q)) has no limit to meet, or a label of its own: pass equals"))
    return float(target)
end

"""
    _curve(study, start, walk, quantity, reducer, sigma) -> (; x, nominal, lower, upper)

A reduced quantity and its band along dimension `walk` of the sweep, the other dimensions as
in `start`, with `NaN` where a case has no result.
"""
function _curve(s::Sweep, start, walk, q, reducer, sigma)
    bands = map(axes(s.solutions, walk)) do k
        I = CartesianIndex(Base.setindex(Tuple(start), k, walk))
        _ishole(s, I) ? (; nominal=NaN, lower=NaN, upper=NaN) :
        map(reducer, _read(s, I, q, sigma)[(:nominal, :lower, :upper)])
    end
    column(edge) = Float64[b[edge] for b in bands]
    return (; x=s.levels[walk], nominal=column(:nominal), lower=column(:lower),
            upper=column(:upper))
end

"""
    _meet(curve, edge, limit, target) -> NamedTuple

Where one edge of a [`_curve`](@ref) meets `target`: the columns of a [`Required`](@ref) row.
"""
function _meet(curve, edge, limit, target)
    kept = findall(isfinite, curve[edge])
    x, y = curve.x[kept], curve[edge][kept]
    (; value, safe) = _passing(x, y, limit, target)
    found = crossings(x, y, target)
    k = searchsortedlast(x, value)
    ends = map((:nominal, :lower, :upper)) do e
        finite = findall(isfinite, curve[e])
        _passing(curve.x[finite], curve[e][finite], limit, target).value
    end
    return (;
        target,
        bound=edge,
        value,
        safe,
        crossings=found,
        from=isempty(x) ? NaN : first(x),
        to=isempty(x) ? NaN : last(x),
        gaps=isempty(x) ? Float64[] : curve.x[setdiff(first(kept):last(kept), kept)],
        across_hole=!isnan(value) && x[k] < value && kept[k + 1] > kept[k] + 1,
        beyond=isempty(found) ? _heading(x, y, target) : :none,
        nominal=first(ends),
        lower=minimum(ends),
        upper=maximum(ends),
    )
end

"""
    crossings(x, y, target) -> Vector{Float64}

Every `x` at which `y` is `target`, by straight lines between the points. `x` is increasing.

# Examples
```jldoctest
julia> Studies.crossings([1, 2, 3], [0.0, 2.0, 0.0], 1.0)
2-element Vector{Float64}:
 1.5
 2.5
```
"""
function crossings(x, y, target)
    d = y .- target
    between = [x[k] + (x[k + 1] - x[k]) * d[k] / (d[k] - d[k + 1])
               for k in 1:(length(x) - 1) if d[k] * d[k + 1] < 0]
    return sort!([between; x[iszero.(d)]])
end

"""
    _passing(x, y, limit, target) -> (; value, safe)

Where `y` passes from one side of `target` to the other, and which points are safe, as the
columns `value` and `safe` of [`required`](@ref). A point on the target is safe and passes
nothing, so where `y` runs along the target the safe range reaches to the end of that run.
"""
function _passing(x, y, limit, target)
    isempty(x) && return (; value=NaN, safe=:unsolved)
    off = findall(!=(target), y)
    above = y[off] .> target
    turns = findall(above[1:(end - 1)] .!= above[2:end])
    ok = isnothing(limit) ? above : above .== (limit.safe === :above)
    value = NaN
    if !isempty(turns)
        a, b = off[first(turns)], off[first(turns) + 1]
        met = crossings(x[a:b], y[a:b], target)
        value = ok[first(turns)] ? last(met) : first(met)
    end
    isnothing(limit) && return (; value, safe=:unknown)
    isempty(turns) && return (; value, safe=all(ok) ? :everywhere : :nowhere)
    return (; value, safe=length(turns) > 1 ? :mixed : first(ok) ? :below : :above)
end

"""
    _heading(x, y, target) -> Symbol

The side of the solved range a curve that misses `target` is heading to it on: the end at
which carrying the last straight piece on would reach it soonest, or `:none`. The two sides of
a step, where an event changes a transient, are no piece to carry on.
"""
function _heading(x, y, target)
    isempty(x) && return :none
    before, after = findlast(!≈(last(x)), x), findfirst(!≈(first(x)), x)
    isnothing(before) && return :none
    reach(a, b) = (target - y[a]) * (x[a] - x[b]) / (y[a] - y[b])
    up, down = reach(lastindex(x), before), -reach(1, after)
    ahead(distance) = isfinite(distance) && distance > 0
    ahead(up) && !(ahead(down) && down < up) && return :above
    return ahead(down) ? :below : :none
end

"""
    binding(answer::Required) -> Required

Of several quantities, the one that limits `solve_for` first at each value: the lowest `value`
where the safe side is below it, the highest where it is above. Where one quantity is safe
nowhere, or has no case to judge by, that one. Where all are safe everywhere nothing binds,
and the row kept is the first quantity's, with `safe` still `:everywhere`. `from` and `to` become
the range every quantity was solved over, and `gaps` every value inside it at which one was
not: there, or past the range, one that was not solved might bind.

# Throws
- `ArgumentError`: when the safe range is not all on one side of one value: a quantity is
  `:mixed`, or two are safe on opposite sides. Also when a quantity has no declared limit, or a
  label of its own
"""
function binding(a::Required)
    any(r -> r.safe === :unknown, a.rows) && throw(ArgumentError(
        "binding needs the safe side of every quantity: declare a limit for each, and give " *
        "none a label of its own"))
    cases = _case_columns.(a.rows)
    groups = [a.rows[cases .== Ref(c)] for c in unique(cases)]
    rows = NamedTuple[_solved_by_all(_first_met(g), g) for g in groups]
    return Required(a.study, rows, a.quantities, a.labels, a.solve_for, a.versus, a.at,
                    a.bound, a.sigma)
end

"""
    _case_columns(row) -> NamedTuple

The parameter values of a row of an answer.
"""
_case_columns(row) = Base.structdiff(row, NamedTuple{_COLUMNS})

"""
    _solved_by_all(row, rows) -> NamedTuple

`row` with `from`, `to` and `gaps` those of the range every one of `rows` was solved over.
"""
function _solved_by_all(row, rows)
    from, to = maximum(r -> r.from, rows), minimum(r -> r.to, rows)
    gaps = sort!(unique(g for r in rows for g in r.gaps if from <= g <= to))
    return merge(row, (; from, to, gaps))
end

function _first_met(rows)
    blocked = findfirst(r -> r.safe in (:nowhere, :unsolved), rows)
    isnothing(blocked) || return rows[blocked]
    met = filter(r -> r.safe !== :everywhere, rows)
    isempty(met) && return first(rows)
    side = first(met).safe
    side !== :mixed && all(r -> r.safe === side, met) || throw(ArgumentError(
        "the safe range of $(join((r.quantity for r in met), ", ")) is not all on one side " *
        "of one value: read their crossings"))
    return side === :below ? argmin(r -> r.value, met) : argmax(r -> r.value, met)
end

"""
    _result_label(answer, column) -> Label

How the values in the rows of the quantity named `column` are named: by the label given to its
reducer, or as the quantity.
"""
_result_label(a::AbstractAnswer, column) = _label(a.study, _quantity(a, column))
function _result_label(a::Union{Collapsed,Required}, column)
    k = findfirst(q -> _column(q) === column, a.quantities)
    return something(a.labels[k], _label(a.study, a.quantities[k]))
end

function Base.show(io::IO, ::MIME"text/plain", a::Required)
    print(io, "Required ", _label(a.study, a.solve_for).text)
    isnothing(a.study.over) || print(io, ", ", _over_text(a.study))
    isempty(a.at) || print(io, " at ", _describe(a.study, a.at))
    foreach(r -> print(io, "\n  ", _sentence(a, r)), a.rows)
end

"""
    _sentence(answer, row) -> String

One row of a [`Required`](@ref) in words.
"""
function _sentence(a::Required, r)
    s, x = a.study, _label(a.study, a.solve_for)
    label = _result_label(a, r.quantity)
    case = [p => r[_column(p)] for p in s.parameters if haskey(r, _column(p))]
    head = label.text * (isempty(case) ? "" : " at " * _describe(s, case))
    r.safe === :unsolved && return "$head: no case solved"

    target = _in_unit(label, r.target; given=true)
    range = "$(_number(r.from * x.scale)) to $(_in_unit(x, r.to))"
    gaps = isempty(r.gaps) ? "" : "; no result at " * join(_in_unit.(Ref(x), r.gaps), ", ")
    if isnan(r.value)
        side = get(Dict(:everywhere => ", safe throughout", :nowhere => ", unsafe throughout"),
                   r.safe, "")
        beyond = r.beyond === :none ? "" : "; heading to it $(r.beyond) that range"
        return "$head: does not pass $target from $range$side$beyond$gaps"
    end
    edge = r.bound === :nominal ? "" : " on the $(r.bound) bound"
    side = r.safe in (:below, :above) ? ", safe $(r.safe)" :
           r.safe === :mixed ? ", and again: safe in parts of $range" : ""
    all_ = length(r.crossings) == 1 ? "" :
           "; meets it at $(join(_number.(r.crossings .* x.scale), ", "))"
    across = (r.across_hole ? "; read across a case with no result" : "") *
             (r.from <= r.value <= r.to ? "" : "; another quantity was solved only from $range")
    return "$head: passes $target at $(_in_unit(x, r.value))$edge$side$all_$across"
end
